# herdrtool cfg: open and close Herdr spaces from their own config.
#
# A project holds .herdrtool/dft.herdrtool (its defaults) and, optionally,
# .herdrtool/<user>.herdrtool (one user's overrides). A space that is not a
# project (a machine's agents, say) is one file in ~/.config/herdrtool/spaces/.
# Both lie over the user's own config, ~/.config/herdrtool/config.yaml.
# herdrtool knows nothing about where roles come from: roles_cmd prints them,
# one per line. bin/herdrtool sources this file after lib/common.zsh. It
# defines things and does nothing.

cfg_usage() {
  cat <<'EOF'
herdrtool cfg: open a Herdr space from its own config

Usage:
  herdrtool cfg up [target]             open the space, or show it if open
  herdrtool cfg down [target] [--yes]   close it (asks first when Claude runs in it)
  herdrtool cfg show [target]           print the resolved space and tabs; change nothing
  herdrtool cfg ls                      every configured space, open or closed
  herdrtool cfg sort                    put open spaces in their configured order
  herdrtool cfg discover [target] [--all] [--dry-run] [--yes] [--to user|dft]
                                        compare what Herdr runs with the config, and
                                        offer each change; --all walks every open space
  herdrtool cfg init [dir]              write a starter .herdrtool/dft.herdrtool

config is the long name of cfg.

A target is a project folder (one holding .herdrtool/), or the name of a space
in ~/.config/herdrtool/spaces/. With none, the nearest folder at or above this
one holding .herdrtool/.

Config, each layer over the one before, lists replaced whole:
  ~/.config/herdrtool/config.yaml          the user's defaults (HERDRTOOL_CONFIG)
  then, for a project:
    <project>/.herdrtool/dft.herdrtool     the project's
    <project>/.herdrtool/$USER.herdrtool   one user's overrides
  or, for a space that is not a project:
    ~/.config/herdrtool/spaces/<name>.herdrtool   (HERDRTOOL_SPACES)

Keys:
  space        Herdr space name; default: the project folder's name, lowercased
  machine      Herdr machine the space lives on (hc machine ls); default: this one
  order        where the space sits in Herdr's list: lowest first, then spaces
               with no order; set on `up` and by `sort`
  folder       a spaces/ file's root folder; default: ~ (a project's is its folder)
  roles_cmd    shell command run in the root; prints one role per line, each
               becoming a tab of that name; "" for none
  roles_order  roles to put first, in this order; others follow as printed
  tabs         tabs after the roles: a name, or {name, run, folder}; run is a
               command line (split as the shell does, no pipes) or a list of
               words; folder is relative to the root, absolute, or ~/...
  roots        folders `ls` and `discover --all` search: each one and its
               children holding .herdrtool/; read from config.yaml only

On another machine a folder is the same path under that machine's home, so
it must sit under $HOME here.

discover writes `tabs` whole (lists replace, they do not merge): to the
user's file in a project unless --to dft, or to the spaces/ file. Role tabs
are never written; they come from roles_cmd. An open space no config
describes is offered a new spaces/ file.

A read that fails (roles_cmd, a config file, herdr-app or hc) stops cfg with
exit 1, before it changes anything. A usage error exits 2.
EOF
}

cfg_bad() { usage_error cfg_usage "$TOOL cfg" "$@"; }

# --- tabs --------------------------------------------------------------------

# The configured tabs as one JSON array, each one an object: the one filter
# that up, show and discover read the tabs through.
cfg_tabs() {
  jq -c '[.tabs // [] | .[] | if type == "string" then {name: .} else . end]' <<<$1 || die "tabs must be a list of tabs"
}

# A tab's folder as a path here: relative to the root, absolute, or ~/...
tab_path() {
  local f=${1:-}
  [[ -z $f ]] && { print -r -- $T_ROOT; return; }
  f=$(expand_home $f)
  [[ $f == /* ]] && print -r -- $f || print -r -- $T_ROOT/$f
}

# Tabs, one JSON object per line: {"name", "folder" (a path here), "argv"?, "role"?}.
tabs_jsonl() {
  local cfg=$1 roles_text tabs_text role tab name folder run_type line argv_json
  local -a words
  roles_text=$(roles_list $cfg)
  for role in ${(f)roles_text}; do
    jq -cn --arg n $role --arg f $T_ROOT '{name: $n, folder: $f, role: true}'
  done
  tabs_text=$(cfg_tabs $cfg | jq -c '.[]')
  for tab in ${(f)tabs_text}; do
    name=$(jq -r .name <<<$tab)
    folder=$(jq -r '.folder // ""' <<<$tab)
    folder=$(tab_path "$folder")
    run_type=$(jq -r '.run | type' <<<$tab)
    case $run_type in
      null)  jq -c --arg f $folder '{name, folder: $f}' <<<$tab ;;
      array) jq -c --arg f $folder '{name, folder: $f, argv: .run}' <<<$tab ;;
      string)
        line=$(jq -r .run <<<$tab)
        # (@) keeps an empty word, eg the '' in printf '%s|' a '' b.
        words=("${(@Q)${(z)line}}")
        argv_json=$(json_words "${words[@]}")
        jq -c --arg f $folder --argjson argv $argv_json '{name, folder: $f, argv: $argv}' <<<$tab ;;
      *) die "tab $name: run is a $run_type, not a command line or a list" ;;
    esac
  done
}

# --- machines ----------------------------------------------------------------

typeset -gA MACHINE_HOME

# machine_home <machine>: set REPLY to the machine's home folder, or to
# nothing for this machine. It asks hc once for each machine in a run, so call
# it in the main shell: a value read inside $(...) is lost with the subshell.
machine_home() {
  local m=${1:-} h
  REPLY=
  [[ -n $m ]] || return 0
  if [[ -z ${MACHINE_HOME[$m]:-} ]]; then
    h=$($HC exec --on $m sh -c 'printf %s "$HOME"') || die "cannot reach $m: hc exec failed"
    [[ -n $h ]] || die "$m gave no home folder"
    MACHINE_HOME[$m]=$h
  fi
  REPLY=$MACHINE_HOME[$m]
}

# on_machine <path> <machine> <home>: a path here as the same path on the
# machine whose home is given; the path as it is when no home is given.
on_machine() {
  local p=$1 m=${2:-} home=${3:-}
  if [[ -z $home ]]; then
    print -r -- $p
    return 0
  fi
  [[ $p == $HOME || $p == $HOME/* ]] || die "$p is not under $HOME, so it has no place on $m"
  print -r -- $home${p#$HOME}
}

# --- Herdr -------------------------------------------------------------------

# herdr-app do, stopping with its error rather than carrying on half-built.
herdr_do() {
  local out
  if ! out=$($HERDR do "$@" 2>&1); then
    # herdr-app's error is JSON; one that is not is shown as it came.
    die "herdr-app do $1: $(jq -r '.error // .' <<<$out 2>/dev/null || print -r -- $out)"
  fi
  print -r -- $out
}

# herdr-app ls's answer. cfg stops when herdr-app fails.
herdr_ls() {
  local out
  out=$($HERDR ls) || die "herdr-app ls failed"
  print -r -- $out
}

# The open space's JSON from herdr-app ls, or nothing.
open_space() {
  local ls_json
  ls_json=$(herdr_ls)
  jq -c --arg n $1 'first(.spaces[] | select(.name == $n)) // empty' <<<$ls_json || die "herdr-app ls: cannot read its spaces"
}

# The live folder of a terminal (an address, machine/ prefixed when remote).
# A terminal that hc cannot read stops cfg, with hc's own error on stderr.
terminal_cwd() {
  local out
  out=$($HC get $1 --json) || die "hc get $1 failed"
  jq -r '.cwd // empty' <<<$out || die "hc get $1: cannot read its answer"
}

# --- commands ----------------------------------------------------------------

cmd_show() {
  local cfg name machine root_t file_t tabs_text tab folder_t
  load_target "$@"
  cfg=$(config_json $T_FILES)
  name=$(space_name $cfg)
  machine=$(jq -r '.machine // "this one"' <<<$cfg)
  root_t=$(tilde_home $T_ROOT)
  tabs_text=$(tabs_jsonl $cfg)
  print -r -- "space    $name"
  print -r -- "machine  $machine"
  print -r -- "folder   $root_t"
  if [[ $T_KIND == space ]]; then
    file_t=$(tilde_home $T_FILE)
    print -r -- "from     $file_t"
  fi
  for tab in ${(f)tabs_text}; do
    folder_t=$(jq -r .folder <<<$tab)
    folder_t=$(tilde_home $folder_t)
    jq -r --arg root $T_ROOT --arg shown $folder_t '
      "tab      \(.name)"
      + (if .role then "  (role)" else "" end)
      + (if .folder != $root then "  in \($shown)" else "" end)
      + (if .argv then "  runs \(.argv | join(" "))" else "" end)' <<<$tab
  done
}

cmd_up() {
  local cfg name machine home space id tabs_text tab tab_name folder argv_json names_text
  local -a tabs args
  local -i i
  load_target "$@"
  cfg=$(config_json $T_FILES)
  name=$(space_name $cfg)
  space=$(open_space $name)
  if [[ -n $space ]]; then
    id=$(jq -r .id <<<$space)
    herdr_do space.select --id "$id" >/dev/null
    print -r -- "shown  $name (already open)"
    return
  fi
  tabs_text=$(tabs_jsonl $cfg)
  tabs=(${(f)tabs_text})
  (( $#tabs )) || die "$name has no tabs: set roles_cmd or tabs"
  machine=$(jq -r '.machine // empty' <<<$cfg)
  machine_home "$machine"
  home=$REPLY

  # Every folder is resolved before the first call, so a bad one opens nothing.
  local -a folders
  for tab in $tabs; do
    folder=$(jq -r .folder <<<$tab)
    folder=$(on_machine "$folder" "$machine" "$home")
    folders+=("$folder")
  done

  for (( i = 1; i <= $#tabs; i++ )); do
    tab=$tabs[i]
    tab_name=$(jq -r .name <<<$tab)
    if (( i == 1 )); then
      args=(--name "$name" --folder "$folders[i]" --tab "$tab_name")
      if [[ -n $machine ]]; then
        args+=(--machine "$machine")
      fi
    else
      args=(--space "$space" --name "$tab_name" --folder "$folders[i]")
    fi
    argv_json=$(jq -c '.argv // empty' <<<$tab)
    if [[ -n $argv_json ]]; then
      args+=(--argv "$argv_json")
    fi
    if (( i == 1 )); then
      space=$(herdr_do space.new "${args[@]}" | jq -r .space)
    else
      herdr_do tab.new "${args[@]}" >/dev/null
    fi
  done
  names_text=$(print -rl -- $tabs | jq -r .name)
  print -r -- "opened $name: ${(j: :)${(f)names_text}}"
  place_space "$name" "$machine"
}

# Every configured space that sets an order, as a JSON object: {"<space>": <order>}.
space_orders() {
  local items item cfg o name
  items=$(all_targets)
  for item in ${(f)items}; do
    load_listed $item
    cfg=$(config_json $T_FILES)
    o=$(jq -r '.order // empty' <<<$cfg)
    [[ -z $o ]] && continue
    name=$(space_name $cfg)
    [[ $o == (-|)<-> ]] || die "$name: order is $o, not a whole number"
    jq -cn --arg n $name --argjson o $o '{($n): $o}'
  done | jq -sc 'add // {}'
}

# How spaces are ordered, for sort_spaces and place_space alike. blocks: the
# open spaces of each machine, which Herdr keeps together. rank: the place a
# space wants in its block; a space with an order comes before one with none,
# and a lower order first. $o is the answer of space_orders.
SPACE_ORDER_JQ='def blocks: group_by(.machine // ""); def rank($o): if $o[.name] == null then [1, 0] else [0, $o[.name]] end;'

# Put each machine's open spaces in order: those with an order first, lowest
# first (ties keep Herdr's order), then the rest as Herdr has them. Herdr keeps
# each machine's spaces together, so each machine is sorted on its own.
sort_spaces() {
  local orders ls_json blocks block id moved
  local -a cur want
  local -i i j
  orders=$(space_orders)
  ls_json=$(herdr_ls)
  blocks=$(jq -c --argjson o $orders "$SPACE_ORDER_JQ"'
      .spaces | to_entries | map(.value + {pos: .key}) | blocks[] |
      {cur: map(.id),
       want: (sort_by(rank($o), .pos) | map(.id)),
       names: (map({(.id): .name}) | add)}' <<<$ls_json) || die "herdr-app ls: cannot read its spaces"
  for block in ${(f)blocks}; do
    cur=(${(f)"$(jq -r '.cur[]' <<<$block)"})
    want=(${(f)"$(jq -r '.want[]' <<<$block)"})
    for (( i = 1; i <= $#want; i++ )); do
      id=$want[i]
      [[ $cur[i] == $id ]] && continue
      herdr_do space.move --id "$id" --index $i >/dev/null
      j=$cur[(Ie)$id]
      cur[j]=()
      cur[i,i-1]=($id)
      moved=$(jq -r --arg id $id '.names[$id] // $id' <<<$block)
      print -r -- "moved  $moved to $i"
    done
  done
}

# Put the space that up has just opened in its place on its machine: before
# the first other open space that has no order or a higher one, else last.
# Every other space stays where it is: sort moves them. A space with no order
# stays where Herdr put it. place_space <name> <machine, or empty>.
place_space() {
  local name=$1 machine=$2 orders ls_json move
  orders=$(space_orders)
  ls_json=$(herdr_ls)
  move=$(jq -c --argjson o $orders --arg n "$name" --arg m "$machine" "$SPACE_ORDER_JQ"'
      def new: .name == $n and (.machine // "") == $m;
      .spaces | blocks[] | select(any(new)) | select($o[$n] != null) |
      (map(new) | index(true)) as $at | .[$at] as $sp | del(.[$at]) as $rest |
      ([$rest | to_entries[] | select((.value | rank($o)) > ($sp | rank($o))) | .key + 1] | .[0]
        // (($rest | length) + 1)) as $want |
      select($want != $at + 1) | {id: $sp.id, index: $want}' <<<$ls_json) || die "herdr-app ls: cannot read its spaces"
  [[ -n $move ]] || return 0
  herdr_do space.move --id "$(jq -r .id <<<$move)" --index "$(jq -r .index <<<$move)" >/dev/null
  print -r -- "moved  $name to $(jq -r .index <<<$move)"
}

cmd_sort() {
  sort_spaces
}

# The tabs of an open space where Claude runs, as "<tab>: claude-code",
# joined. Herdr's app field keeps claude-code after Claude ends, so hc, which
# names the program that runs now, decides. A terminal that hc does not list
# counts by Herdr's app field, on the safe side, and so does one that hc
# lists with no program. Herdr's terminal is hc's address, with the machine
# in front for a remote space (eg gyges/t16). hc is asked only when Herdr
# names Claude somewhere, as hc can only clear such a tab.
claude_tabs() {
  local space=$1 hc_json
  jq -e --arg c "$CTL_CLAUDE" 'any(.tabs[].terminals[]; .app == $c)' <<<$space >/dev/null || return 0
  hc_json=$($HC ls --json) || die "hc ls failed"
  jq -r --argjson h "$hc_json" --arg c "$CTL_CLAUDE" '
      ($h.terminals | map(select(.agent != null) | {(.address): .agent}) | add // {}) as $agent |
      [.tabs[] | .name as $t | .terminals[] |
        .terminal as $a | (if $agent | has($a) then $agent[$a] else .app end) as $p |
        select($p == $c) | "\($t): \($p)"] | join(", ")' <<<$space ||
    die "hc ls: cannot read its answer"
}

cmd_down() {
  local yes=0 cfg name space agents arg id
  local -a rest
  for arg in "$@"; do
    case $arg in
      --yes|-y) yes=1 ;;
      *) rest+=$arg ;;
    esac
  done
  load_target $rest
  cfg=$(config_json $T_FILES)
  name=$(space_name $cfg)
  space=$(open_space $name)
  if [[ -z $space ]]; then
    print -r -- "closed $name (was not open)"
    return
  fi
  agents=$(claude_tabs $space)
  if [[ -n $agents && $yes == 0 ]]; then
    [[ -t 0 ]] || die "$name has Claude running ($agents); pass --yes to close it anyway"
    read -q "?$name has Claude running ($agents). Close it? [y/N] " || { print; die "left $name open"; }
    print
  fi
  id=$(jq -r .id <<<$space)
  herdr_do space.close --id "$id" --confirmed true >/dev/null
  print -r -- "closed $name"
}

cmd_ls() {
  local ls_json open_text items item cfg name state shown
  local -a open
  ls_json=$(herdr_ls)
  open_text=$(jq -r '.spaces[].name' <<<$ls_json) || die "herdr-app ls: cannot read its spaces"
  open=(${(f)open_text})
  items=$(all_targets)
  for item in ${(f)items}; do
    load_listed $item
    cfg=$(config_json $T_FILES)
    name=$(space_name $cfg)
    state=closed
    (( ${open[(Ie)$name]} )) && state=open
    shown=$(tilde_home ${T_FILE:-$T_ROOT})
    printf '%-7s %-36s %s\n' $state $name $shown
  done
}

cmd_init() {
  local dir=${1:-$PWD} f shown
  f=$dir/$CFG_DIR/dft$CFG_EXT
  [[ -e $f ]] && die "$f exists"
  mkdir -p $dir/$CFG_DIR
  cat >$f <<EOF
# $TOOL: this project's Herdr space (see $TOOL cfg --help)
space: ${(L)dir:A:t}
tabs:
  - sh
EOF
  shown=$(tilde_home $f)
  print -r -- "wrote $shown"
}

# --- discover: its changes to a tab list ---------------------------------------
# Pure functions: each takes the list of configured tabs as a JSON array, and
# the names of the tabs open in Herdr in Herdr's order (no roles) as another,
# and prints the list it makes. discover_known asks, and calls them.

# tabs_add <list> <tab> <open names>: the list with the tab after the nearest
# tab before it in Herdr's order that the list holds; first when none is.
tabs_add() {
  jq -c --argjson t $2 --argjson run $3 '
    . as $list
    | ($list | map(.name)) as $have
    | [$run[: ($run | index($t.name))][] | . as $n | $have | index($n) | values] | last as $i
    | if $i == null then [$t] + $list else $list[: $i + 1] + [$t] + $list[$i + 1:] end' <<<$1
}

# tabs_remove <list> <name>: the list without the tab of that name.
tabs_remove() {
  jq -c --arg n $2 'map(select(.name != $n))' <<<$1
}

# tabs_open_order <list> <open names>: {cur, want, same}: the list's tabs that
# are open, in the list's order and in Herdr's, and whether the two agree.
tabs_open_order() {
  jq -c --argjson run $2 '
    [.[].name | select(IN($run[]))] as $cur
    | [$run[] | select(IN($cur[]))] as $want
    | {cur: $cur, want: $want, same: ($cur == $want)}' <<<$1
}

# tabs_order <list> <open names>: the list's open tabs in Herdr's order, then
# the rest as the list has them.
tabs_order() {
  jq -c --argjson run $2 '
    . as $list
    | [$run[] as $n | $list[] | select(.name == $n)] + [$list[] | select(.name | IN($run[]) | not)]' <<<$1
}

# --- discover ----------------------------------------------------------------

typeset -g D_DRY=0 D_YES=0 D_TO=user

# Ask, unless --yes (accept) or --dry-run, or no terminal to ask on (decline).
ask() {
  (( D_DRY )) && return 1
  (( D_YES )) && { print -r -- "$1 yes (--yes)"; return 0; }
  [[ -t 0 ]] || { print -r -- "$1 no (no terminal to ask on; --yes accepts)"; return 1; }
  read -q "?$1 [y/N] " && { print; return 0; }
  print
  return 1
}

# The running tabs of an open space, one JSON object per line: {"name", "app", "cwd"}.
running_tabs() {
  local space=$1 name tabs_text tab addr cwd
  name=$(jq -r '.name // "a space"' <<<$space)
  tabs_text=$(jq -c '.tabs[] | {name, app: .terminals[0].app, terminal: .terminals[0].terminal}' <<<$space) ||
    die "herdr-app ls: cannot read the tabs of $name"
  for tab in ${(f)tabs_text}; do
    addr=$(jq -r '.terminal // empty' <<<$tab)
    cwd=
    if [[ -n $addr ]]; then
      cwd=$(terminal_cwd $addr)
    fi
    jq -c --arg cwd "$cwd" '{name, app, cwd: $cwd}' <<<$tab
  done
}

# Write tabs (a JSON array) whole into a config file, keeping its other keys.
write_tabs() {
  local file=$1 tabs=$2 shown
  if [[ ! -f $file ]]; then
    mkdir -p ${file:h}
    print -r -- '{}' >$file
  fi
  shown=$(tilde_home $file)
  TABS=$tabs yq -i '.tabs = (strenv(TABS) | from_json)' $file || die "cannot write $shown"
  print -r -- "wrote  $shown"
}

# Compare an open space with the loaded target's config, and offer each change.
# It reads all it needs before it asks, and writes only what was accepted.
discover_known() {
  local space=$1 cfg name machine home root_t shown list roles_text running_text rt n cwd folder entry run_json open_order cur want same target
  local -a roles cfg_names running open_names run_names changed
  cfg=$(config_json $T_FILES)
  name=$(space_name $cfg)
  machine=$(jq -r '.machine // empty' <<<$cfg)
  machine_home "$machine"
  home=$REPLY
  root_t=$(tilde_home $T_ROOT)
  roles_text=$(roles_list $cfg)
  roles=(${(f)roles_text})
  list=$(cfg_tabs $cfg)
  cfg_names=(${(f)"$(jq -r '.[].name' <<<$list)"})
  running_text=$(running_tabs $space)
  running=(${(f)running_text})
  for rt in $running; do
    n=$(jq -r .name <<<$rt)
    open_names+=$n
    (( ${roles[(Ie)$n]} )) || run_names+=$n
  done
  run_json=$(json_words "${run_names[@]}")

  shown=$(tilde_home ${T_FILE:-$T_ROOT})
  print -r -- "$name ($T_KIND, $shown)"
  for n in $roles; do
    (( ${open_names[(Ie)$n]} )) || print -r -- "  . role $n not open (from roles_cmd; nothing to write)"
  done

  # Tabs open in Herdr and in no config: add each, after the open tab before it.
  for rt in $running; do
    n=$(jq -r .name <<<$rt)
    (( ${roles[(Ie)$n]} || ${cfg_names[(Ie)$n]} )) && continue
    cwd=$(jq -r '.cwd // ""' <<<$rt)
    folder=
    if [[ -n $cwd ]]; then
      folder=$(tilde_home "$cwd" "$home")
      if [[ $folder == $root_t ]]; then
        folder=
      fi
    fi
    entry=$(jq -cn --arg n $n --arg f "$folder" '{name: $n} + (if $f != "" then {folder: $f} else {} end)')
    shown=${folder:+ in $folder}
    if ask "  + tab $n open in Herdr$shown, not in config: add it?"; then
      list=$(tabs_add $list $entry $run_json)
      changed+=$n
    elif (( D_DRY )); then
      print -r -- "  + tab $n open in Herdr$shown, not in config"
    fi
  done

  # Configured tabs not open: keep them unless asked.
  for n in $cfg_names; do
    (( ${run_names[(Ie)$n]} )) && continue
    if ask "  - tab $n in config, not open in Herdr: remove it from config?"; then
      list=$(tabs_remove $list $n)
      changed+=-$n
    elif (( D_DRY )); then
      print -r -- "  - tab $n in config, not open in Herdr"
    fi
  done

  # Order: the configured tabs that are open, against Herdr's order.
  open_order=$(tabs_open_order $list $run_json)
  same=$(jq -r .same <<<$open_order)
  if [[ $same != true ]]; then
    cur=$(jq -r '.cur | join(" ")' <<<$open_order)
    want=$(jq -r '.want | join(" ")' <<<$open_order)
    if ask "  ~ tab order: config has $cur, Herdr has $want: take Herdr's?"; then
      list=$(tabs_order $list $run_json)
      changed+=order
    elif (( D_DRY )); then
      print -r -- "  ~ tab order: config has $cur, Herdr has $want"
    fi
  fi

  if (( ! $#changed )); then
    (( D_DRY )) || print -r -- "  = nothing to write"
    return 0
  fi
  if [[ $T_KIND == space ]]; then
    target=$T_FILE
  elif [[ $D_TO == dft ]]; then
    target=$T_ROOT/$CFG_DIR/dft$CFG_EXT
  else
    target=$T_ROOT/$CFG_DIR/$USER$CFG_EXT
  fi
  write_tabs $target $list
}

# An open space no config describes: offer a new spaces/ file.
discover_new() {
  local space=$1 name machine home running_text rt cwd folder tab tabs_json yaml file shown
  local -a running tabs
  name=$(jq -r .name <<<$space)
  machine=$(jq -r '.machine // empty' <<<$space)
  machine_home "$machine"
  home=$REPLY
  running_text=$(running_tabs $space)
  running=(${(f)running_text})
  # The space's folder is its first tab's; each other tab names its own where it differs.
  folder="~"
  if (( $#running )); then
    cwd=$(jq -r '.cwd // ""' <<<$running[1])
    if [[ -n $cwd ]]; then
      folder=$(tilde_home "$cwd" "$home")
    fi
  fi
  for rt in $running; do
    cwd=$(jq -r '.cwd // ""' <<<$rt)
    if [[ -n $cwd ]]; then
      cwd=$(tilde_home "$cwd" "$home")
    fi
    tab=$(jq -c --arg c "$cwd" --arg f "$folder" '{name} + (if $c != "" and $c != $f then {folder: $c} else {} end)' <<<$rt)
    tabs+=$tab
  done
  tabs_json=$(print -rl -- $tabs | jq -sc .)
  yaml=$(jq -n --arg s "$name" --arg m "$machine" --arg f "$folder" --argjson t $tabs_json \
    '{space: $s} + (if $m != "" then {machine: $m} else {} end) + {folder: $f, roles_cmd: "", tabs: $t}' | yq -P -o=yaml)
  file=$SPACES_DIR/${name//\//_}$CFG_EXT
  shown=$(tilde_home $file)
  print -r -- "$name (open, no config)"
  print -r -- $yaml | sed 's/^/    /'
  if [[ -e $file ]]; then
    print -r -- "  ! $shown exists with another space name; not written"
    return 0
  fi
  if ask "  + write it as $shown?"; then
    mkdir -p $SPACES_DIR
    print -r -- "# $TOOL: written by $TOOL cfg discover; edit freely (see $TOOL cfg --help)" >$file
    print -r -- $yaml >>$file
    print -r -- "wrote  $shown"
  fi
}

cmd_discover() {
  local all=0 arg item items cfg space spaces_text ls_json name
  local -a rest known_names known_items
  local -i i
  for arg in "$@"; do
    case $arg in
      --all)     all=1 ;;
      --dry-run) D_DRY=1 ;;
      --yes|-y)  D_YES=1 ;;
      --to=*)    D_TO=${arg#--to=} ;;
      --to)      D_TO=__next ;;
      *)
        if [[ $D_TO == __next ]]; then D_TO=$arg; else rest+=$arg; fi ;;
    esac
  done
  if [[ $D_TO == __next ]]; then
    cfg_bad "--to needs a value: user or dft"
  fi
  [[ $D_TO == (user|dft) ]] || cfg_bad "--to takes user or dft, not $D_TO"

  if (( ! all )); then
    load_target $rest
    cfg=$(config_json $T_FILES)
    name=$(space_name $cfg)
    space=$(open_space $name)
    if [[ -z $space ]]; then
      print -r -- "$name is not open in Herdr: nothing to compare"
      return
    fi
    discover_known $space
    return
  fi

  items=$(all_targets)
  for item in ${(f)items}; do
    load_listed $item
    cfg=$(config_json $T_FILES)
    name=$(space_name $cfg)
    known_names+=$name
    known_items+=$item
  done
  ls_json=$(herdr_ls)
  spaces_text=$(jq -c '.spaces[]' <<<$ls_json) || die "herdr-app ls: cannot read its spaces"
  for space in ${(f)spaces_text}; do
    name=$(jq -r .name <<<$space)
    i=${known_names[(Ie)$name]}
    if (( i )); then
      load_listed $known_items[i]
      discover_known $space
    else
      discover_new $space
    fi
  done
}

# --- the verb ----------------------------------------------------------------

cmd_cfg() {
  case ${1:-} in
    up)        shift; cmd_up "$@" ;;
    down)      shift; cmd_down "$@" ;;
    show)      shift; cmd_show "$@" ;;
    ls)        shift; cmd_ls "$@" ;;
    discover)  shift; cmd_discover "$@" ;;
    sort)      shift; cmd_sort "$@" ;;
    init)      shift; cmd_init "$@" ;;
    --help|-h) cfg_usage ;;
    '')        usage_error cfg_usage "$TOOL cfg" ;;
    *)         cfg_bad "unknown command: $1" ;;
  esac
}
