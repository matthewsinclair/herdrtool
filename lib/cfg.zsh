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
  herdrtool cfg down [target] [--yes]   close it (asks first when an agent runs in it)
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
               children holding .herdrtool/

On another machine a folder is the same path under that machine's home, so
it must sit under $HOME here.

discover writes `tabs` whole (lists replace, they do not merge): to the
user's file in a project unless --to dft, or to the spaces/ file. Role tabs
are never written; they come from roles_cmd. An open space no config
describes is offered a new spaces/ file.
EOF
}

# --- tabs --------------------------------------------------------------------

# A tab's folder as a path here: relative to the root, absolute, or ~/...
tab_path() {
  local f=${1:-}
  [[ -z $f ]] && { print -r -- $T_ROOT; return; }
  f=$(expand_home $f)
  [[ $f == /* ]] && print -r -- $f || print -r -- $T_ROOT/$f
}

# Tabs, one JSON object per line: {"name", "folder" (a path here), "argv"?, "role"?}.
tabs_jsonl() {
  local cfg=$1 role tab run_type line
  local -a words
  for role in ${(f)"$(roles_list $cfg)"}; do
    jq -cn --arg n $role --arg f $T_ROOT '{name: $n, folder: $f, role: true}'
  done
  jq -c '.tabs // [] | .[] | if type == "string" then {name: .} else . end' <<<$cfg |
    while IFS= read -r tab; do
      tab=$(jq -c --arg f "$(tab_path "$(jq -r '.folder // ""' <<<$tab)")" '.folder = $f' <<<$tab)
      run_type=$(jq -r '.run | type' <<<$tab)
      case $run_type in
        null)   jq -c '{name, folder}' <<<$tab ;;
        array)  jq -c '{name, folder, argv: .run}' <<<$tab ;;
        string)
          line=$(jq -r .run <<<$tab)
          words=(${(Q)${(z)line}})
          jq -c --argjson argv "$(json_words $words)" '{name, folder, argv: $argv}' <<<$tab ;;
        *) die "tab $(jq -r .name <<<$tab): run is a $run_type, not a command line or a list" ;;
      esac
    done
}

# --- machines ----------------------------------------------------------------

typeset -gA REMOTE_HOME

remote_home() {
  local m=$1
  if [[ -z ${REMOTE_HOME[$m]:-} ]]; then
    REMOTE_HOME[$m]=$($HC exec --on $m sh -c 'printf %s "$HOME"') || die "cannot reach $m"
  fi
  print -r -- $REMOTE_HOME[$m]
}

# A path here as the same path on the machine (unchanged for this one).
on_machine() {
  local p=$1 m=${2:-}
  [[ -z $m ]] && { print -r -- $p; return; }
  [[ $p == $HOME || $p == $HOME/* ]] || die "$p is not under $HOME, so it has no place on $m"
  print -r -- $(remote_home $m)${p#$HOME}
}

# A path on the machine as ~/... (or as is, outside its home).
machine_tilde() {
  local p=$1 m=${2:-} h
  [[ -z $m ]] && { tilde_home $p; return; }
  h=$(remote_home $m)
  [[ $p == $h || $p == $h/* ]] && print -r -- "~${p#$h}" || print -r -- $p
}

# --- Herdr -------------------------------------------------------------------

# herdr-app do, stopping with its error rather than carrying on half-built.
herdr_do() {
  local out
  if ! out=$($HERDR do "$@" 2>&1); then
    die "herdr-app do $1: $(jq -r '.error // .' <<<$out 2>/dev/null || print -r -- $out)"
  fi
  print -r -- $out
}

# The open space's JSON from herdr-app ls, or nothing.
open_space() {
  $HERDR ls | jq -c --arg n $1 'first(.spaces[] | select(.name == $n)) // empty'
}

# The live folder of a terminal (an address, machine/ prefixed when remote).
terminal_cwd() {
  $HC get $1 --json 2>/dev/null | jq -r '.cwd // empty'
}

# --- commands ----------------------------------------------------------------

cmd_show() {
  local cfg
  load_target "$@"
  cfg=$(config_json)
  print -r -- "space    $(space_name $cfg)"
  print -r -- "machine  $(jq -r '.machine // "this one"' <<<$cfg)"
  print -r -- "folder   $(tilde_home $T_ROOT)"
  [[ $T_KIND == space ]] && print -r -- "from     $(tilde_home $T_FILE)"
  tabs_jsonl $cfg | jq -r --arg root $T_ROOT --arg home $HOME '
    "tab      \(.name)"
    + (if .role then "  (role)" else "" end)
    + (if .folder != $root then "  in \(.folder | sub("^" + $home; "~"))" else "" end)
    + (if .argv then "  runs \(.argv | join(" "))" else "" end)'
}

cmd_up() {
  local cfg name machine space tab first
  local -a tabs args
  load_target "$@"
  cfg=$(config_json)
  name=$(space_name $cfg)
  space=$(open_space $name)
  if [[ -n $space ]]; then
    herdr_do space.select --id $(jq -r .id <<<$space) >/dev/null
    print -r -- "shown  $name (already open)"
    return
  fi
  tabs=(${(f)"$(tabs_jsonl $cfg)"})
  (( $#tabs )) || die "$name has no tabs: set roles_cmd or tabs"
  machine=$(jq -r '.machine // empty' <<<$cfg)

  first=$tabs[1]
  args=(--name $name --folder "$(on_machine "$(jq -r .folder <<<$first)" "$machine")" --tab $(jq -r .name <<<$first))
  [[ -n $machine ]] && args+=(--machine $machine)
  [[ $(jq 'has("argv")' <<<$first) == true ]] && args+=(--argv $(jq -c .argv <<<$first))
  space=$(herdr_do space.new $args | jq -r .space)

  for tab in $tabs[2,-1]; do
    args=(--space $space --name $(jq -r .name <<<$tab) --folder "$(on_machine "$(jq -r .folder <<<$tab)" "$machine")")
    [[ $(jq 'has("argv")' <<<$tab) == true ]] && args+=(--argv $(jq -c .argv <<<$tab))
    herdr_do tab.new $args >/dev/null
  done
  print -r -- "opened $name: ${(j: :)${(f)"$(print -l $tabs | jq -r .name)"}}"
  sort_spaces
}

# Every configured space that sets an order, as a JSON object: {"<space>": <order>}.
space_orders() {
  local item cfg o
  for item in ${(f)"$(all_targets)"}; do
    load_listed $item
    cfg=$(config_json)
    o=$(jq -r '.order // empty' <<<$cfg)
    [[ -z $o ]] && continue
    [[ $o == (-|)<-> ]] || die "$(space_name $cfg): order is $o, not a whole number"
    jq -cn --arg n "$(space_name $cfg)" --argjson o $o '{($n): $o}'
  done | jq -sc 'add // {}'
}

# Put each machine's open spaces in order: those with an order first, lowest
# first (ties keep Herdr's order), then the rest as Herdr has them. Herdr keeps
# each machine's spaces together, so each machine is sorted on its own.
sort_spaces() {
  local orders block id
  local -a cur want
  local -i i j
  orders=$(space_orders)
  for block in ${(f)"$($HERDR ls | jq -c --argjson o $orders '
      .spaces | to_entries | map(.value + {pos: .key}) | group_by(.machine // "")[] |
      {cur: map(.id),
       want: ((map(select($o[.name] != null)) | sort_by($o[.name], .pos)) + map(select($o[.name] == null)) | map(.id))}')"}; do
    cur=(${(f)"$(jq -r '.cur[]' <<<$block)"})
    want=(${(f)"$(jq -r '.want[]' <<<$block)"})
    for (( i = 1; i <= $#want; i++ )); do
      id=$want[i]
      [[ $cur[i] == $id ]] && continue
      herdr_do space.move --id $id --index $i >/dev/null
      j=$cur[(Ie)$id]
      cur[j]=()
      cur[i,i-1]=($id)
      print -r -- "moved  $($HERDR ls | jq -r --arg id $id 'first(.spaces[] | select(.id == $id) | .name) // $id') to $i"
    done
  done
}

cmd_sort() {
  sort_spaces
}

cmd_down() {
  local yes=0 cfg name space agents arg
  local -a rest
  for arg in "$@"; do
    case $arg in
      --yes|-y) yes=1 ;;
      *) rest+=$arg ;;
    esac
  done
  load_target $rest
  cfg=$(config_json)
  name=$(space_name $cfg)
  space=$(open_space $name)
  [[ -n $space ]] || { print -r -- "closed $name (was not open)"; return; }
  agents=$(jq -r '[.tabs[] | .name as $t | .terminals[] | select(.app != null) | "\($t): \(.app)"] | join(", ")' <<<$space)
  if [[ -n $agents && $yes == 0 ]]; then
    [[ -t 0 ]] || die "$name has agents running ($agents); pass --yes to close it anyway"
    read -q "?$name has agents running ($agents). Close it? [y/N] " || { print; die "left $name open"; }
    print
  fi
  herdr_do space.close --id $(jq -r .id <<<$space) --confirmed true >/dev/null
  print -r -- "closed $name"
}

cmd_ls() {
  local item name state
  local -a open
  open=(${(f)"$($HERDR ls | jq -r '.spaces[].name')"})
  for item in ${(f)"$(all_targets)"}; do
    load_listed $item
    name=$(space_name "$(config_json)")
    state=closed
    (( ${open[(Ie)$name]} )) && state=open
    printf '%-7s %-36s %s\n' $state $name "$(tilde_home ${T_FILE:-$T_ROOT})"
  done
}

cmd_init() {
  local dir=${1:-$PWD} f
  f=$dir/$CFG_DIR/dft$CFG_EXT
  [[ -e $f ]] && die "$f exists"
  mkdir -p $dir/$CFG_DIR
  cat >$f <<EOF
# $TOOL: this project's Herdr space (see $TOOL cfg --help)
space: ${(L)dir:A:t}
tabs:
  - sh
EOF
  print -r -- "wrote ${f/#$HOME/~}"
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
  local space=$1 tab addr
  jq -c '.tabs[] | {name, app: .terminals[0].app, terminal: .terminals[0].terminal}' <<<$space |
    while IFS= read -r tab; do
      addr=$(jq -r '.terminal // empty' <<<$tab)
      jq -c --arg cwd "$([[ -n $addr ]] && terminal_cwd $addr)" '{name, app, cwd: $cwd}' <<<$tab
    done
}

# Write tabs (a JSON array) whole into a config file, keeping its other keys.
write_tabs() {
  local file=$1 tabs=$2
  [[ -f $file ]] || { mkdir -p ${file:h}; print -r -- '{}' >$file; }
  TABS=$tabs yq -i '.tabs = (strenv(TABS) | from_json)' $file
  print -r -- "wrote  $(tilde_home $file)"
}

# Compare an open space with the loaded target's config, and offer each change.
discover_known() {
  local space=$1 cfg name machine root_t rt n entry prev i cwd
  local -a roles cfg_names run_names new_list changed
  cfg=$(config_json)
  name=$(space_name $cfg)
  machine=$(jq -r '.machine // empty' <<<$cfg)
  root_t=$(tilde_home $T_ROOT)

  roles=(${(f)"$(roles_list $cfg)"})
  # The configured tabs, normalised to objects, in order; and the running non-role tabs.
  local cfg_tabs=$(jq -c '[.tabs // [] | .[] | if type == "string" then {name: .} else . end]' <<<$cfg)
  cfg_names=(${(f)"$(jq -r '.[].name' <<<$cfg_tabs)"})
  local -a running=(${(f)"$(running_tabs $space)"})
  for rt in $running; do
    n=$(jq -r .name <<<$rt)
    (( ${roles[(Ie)$n]} )) || run_names+=$n
  done

  print -r -- "$name ($T_KIND, $(tilde_home ${T_FILE:-$T_ROOT}))"
  for n in $roles; do
    (( ${${(f)"$(jq -r .name <<<${(F)running})"}[(Ie)$n]} )) || print -r -- "  . role $n not open (from roles_cmd; nothing to write)"
  done

  new_list=(${(f)"$(jq -c '.[]' <<<$cfg_tabs)"})
  # Tabs open in Herdr and in no config: add each, after the open tab before it.
  for rt in $running; do
    n=$(jq -r .name <<<$rt)
    (( ${roles[(Ie)$n]} || ${cfg_names[(Ie)$n]} )) && continue
    cwd=$(jq -r '.cwd // ""' <<<$rt)
    entry=$(jq -cn --arg n $n '{name: $n}')
    if [[ -n $cwd ]]; then
      cwd=$(machine_tilde $cwd $machine)
      [[ $cwd != $root_t ]] && entry=$(jq -c --arg f $cwd '.folder = $f' <<<$entry)
    fi
    if ask "  + tab $n open in Herdr$(jq -r 'if .folder then " in \(.folder)" else "" end' <<<$entry), not in config: add it?"; then
      prev=$(( ${run_names[(Ie)$n]} - 1 ))
      i=0
      while (( prev > 0 )); do
        i=${${(f)"$(print -l $new_list | jq -r .name)"}[(Ie)$run_names[prev]]}
        (( i )) && break
        (( prev-- ))
      done
      new_list[i+1,i]=($entry)
      changed+=$n
    elif (( D_DRY )); then
      print -r -- "  + tab $n open in Herdr$(jq -r 'if .folder then " in \(.folder)" else "" end' <<<$entry), not in config"
    fi
  done

  # Configured tabs not open: keep them unless asked.
  for n in $cfg_names; do
    (( ${run_names[(Ie)$n]} )) && continue
    if ask "  - tab $n in config, not open in Herdr: remove it from config?"; then
      new_list=(${new_list:#*\"name\":\"$n\"*})
      changed+=-$n
    elif (( D_DRY )); then
      print -r -- "  - tab $n in config, not open in Herdr"
    fi
  done

  # Order: the configured tabs that are open, against Herdr's order.
  local -a cur_open want_open
  for n in ${(f)"$(print -l $new_list | jq -r .name)"}; do
    (( ${run_names[(Ie)$n]} )) && cur_open+=$n
  done
  for n in $run_names; do
    (( ${cur_open[(Ie)$n]} )) && want_open+=$n
  done
  if [[ ${(j: :)cur_open} != ${(j: :)want_open} ]]; then
    if ask "  ~ tab order: config has ${(j: :)cur_open}, Herdr has ${(j: :)want_open}: take Herdr's?"; then
      local -a ordered rest
      for n in $want_open; do
        ordered+=(${(M)new_list:#*\"name\":\"$n\"*})
      done
      for entry in $new_list; do
        n=$(jq -r .name <<<$entry)
        (( ${want_open[(Ie)$n]} )) || rest+=$entry
      done
      new_list=($ordered $rest)
      changed+=order
    elif (( D_DRY )); then
      print -r -- "  ~ tab order: config has ${(j: :)cur_open}, Herdr has ${(j: :)want_open}"
    fi
  fi

  if (( ! $#changed )); then
    (( D_DRY )) || print -r -- "  = nothing to write"
    return 0
  fi
  local target
  if [[ $T_KIND == space ]]; then
    target=$T_FILE
  elif [[ $D_TO == dft ]]; then
    target=$T_ROOT/$CFG_DIR/dft$CFG_EXT
  else
    target=$T_ROOT/$CFG_DIR/$USER$CFG_EXT
  fi
  write_tabs $target "$(print -l $new_list | jq -sc .)"
}

# An open space no config describes: offer a new spaces/ file.
discover_new() {
  local space=$1 name machine folder rt cwd file yaml
  local -a running tabs
  name=$(jq -r .name <<<$space)
  machine=$(jq -r '.machine // empty' <<<$space)
  running=(${(f)"$(running_tabs $space)"})
  folder=$(jq -r '.cwd // ""' <<<$running[1])
  [[ -n $folder ]] && folder=$(machine_tilde $folder $machine) || folder="~"
  for rt in $running; do
    cwd=$(jq -r '.cwd // ""' <<<$rt)
    [[ -n $cwd ]] && cwd=$(machine_tilde $cwd $machine)
    if [[ -n $cwd && $cwd != $folder ]]; then
      tabs+=$(jq -cn --arg n "$(jq -r .name <<<$rt)" --arg f $cwd '{name: $n, folder: $f}')
    else
      tabs+=$(jq -cn --arg n "$(jq -r .name <<<$rt)" '{name: $n}')
    fi
  done
  file=$SPACES_DIR/${name//\//_}$CFG_EXT
  yaml=$(jq -n --arg s "$name" --arg m "$machine" --arg f "$folder" --argjson t "$(print -l $tabs | jq -sc .)" \
    '{space: $s} + (if $m != "" then {machine: $m} else {} end) + {folder: $f, roles_cmd: "", tabs: $t}' | yq -P -o=yaml)
  print -r -- "$name (open, no config)"
  print -r -- $yaml | sed 's/^/    /'
  if [[ -e $file ]]; then
    print -r -- "  ! $(tilde_home $file) exists with another space name; not written"
    return 0
  fi
  if ask "  + write it as $(tilde_home $file)?"; then
    mkdir -p $SPACES_DIR
    print -r -- "# $TOOL: written by $TOOL cfg discover; edit freely (see $TOOL cfg --help)" >$file
    print -r -- $yaml >>$file
    print -r -- "wrote  $(tilde_home $file)"
  fi
}

cmd_discover() {
  local all=0 arg item space name
  local -a rest known_names known_items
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
  [[ $D_TO == (user|dft) ]] || die "--to takes user or dft, not $D_TO"

  if (( ! all )); then
    load_target $rest
    name=$(space_name "$(config_json)")
    space=$(open_space $name)
    [[ -n $space ]] || { print -r -- "$name is not open in Herdr: nothing to compare"; return; }
    discover_known $space
    return
  fi

  for item in ${(f)"$(all_targets)"}; do
    load_listed $item
    known_names+=$(space_name "$(config_json)")
    known_items+=$item
  done
  for space in ${(f)"$($HERDR ls | jq -c '.spaces[]')"}; do
    name=$(jq -r .name <<<$space)
    local i=${known_names[(Ie)$name]}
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
    '')        cfg_usage; exit 2 ;;
    *)         print -ru2 -- "$TOOL cfg: unknown command: $1"; cfg_usage >&2; exit 2 ;;
  esac
}
