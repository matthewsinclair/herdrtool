# herdrtool ctl: act on many Herdr terminals at once.
#
# It reads `hc ls` once and selects the terminals. Then it starts
# lib/ctl-worker.zsh for each one, at most --jobs at a time, under xargs -P.
# Each worker runs the recipes in order on its terminal, stops at the first
# one that is refused or fails, and writes one JSON line. ctl prints those
# lines as a table or as JSON. bin/herdrtool and lib/ctl-worker.zsh source
# this file after lib/common.zsh. It defines things and does nothing.

# The recipes, and the number of words each takes after its name.
typeset -gA CTL_RECIPE_WORDS=(ls 0 slash 1 compact 0 exit 0 stage 1 start 0 message 1)
# Each recipe's own limit for its postcondition, in seconds.
typeset -gA CTL_RECIPE_LIMIT=(slash 60 compact 900 exit 60 stage 30 start 120 message 120)
# How long --when idle waits for Claude to be ready, in seconds.
CTL_IDLE_LIMIT=900
CTL_JOBS=8
# The programs, as hc ls names them, that are shells.
CTL_SHELLS=(zsh bash sh dash ksh mksh fish tcsh csh nu)
# The marks hc keys can type. It types letters (capitals with shift),
# digits and spaces too, and nothing else.
CTL_MARKS=(- = '[' ']' '\' ';' "'" , . / '`')
# The labels stage puts on a terminal, for start to find its line.
CTL_STAGED=herdrtool.staged
CTL_LINE=herdrtool.line
# How long Claude's screen gets to show a key that hc keys pressed, in seconds.
CTL_SETTLE=2
# How long a dialog shows before ctl answers it, in seconds. A dialog can
# draw before it takes keys: Claude Code's folder-trust dialog lost a key
# that came at once, and took the same keys 2 s later.
CTL_DIALOG_WAIT=2

ctl_usage() {
  cat <<'EOF'
herdrtool ctl: act on many Herdr terminals at once

Usage:
  herdrtool ctl <recipe> [then <recipe>]... [selectors] [options]

Recipes: what each needs first, what it does, and what it checks after.
  ls              list the selected terminals; act on nothing
  slash <cmd>     Claude, ready: type /<cmd>, then Enter; Claude takes it
  compact         Claude, ready: type /compact, then Enter; the screen shows
                  Compacted
  exit            Claude: Escape, type /exit, Enter; Claude has stopped
  stage <line>    a shell: Ctrl+C, clear, type the line, no Enter; the line
                  is on the screen
  start           a shell with a line from stage: Enter; Claude runs, and
                  its prompt is on the screen
  message <text>  Claude: hc send; hc delivered the text

Ready means hc ls shows idle or done. Each terminal runs the recipes in
order, and stops at the first one that is refused or fails. A <cmd>, <line>
or <text> can hold the fields {terminal}, {team}, {seat} and {role}. {role}
is the seat, and only where the team's config lists the seat as a role.
slash and stage type by keys: their text can hold only letters, digits,
spaces and the marks - = [ ] \ ; ' , . / `

Selectors: a terminal must match every one that is given.
  --terminal <t>[,<t>...]      these terminals: t4q, or kovacs/t12
  --seat <team>/<seat>[,...]   these seats. The team is a project folder's
                               name in lowercase, a spaces/ file's name or
                               a Herdr space. The seat is a role that the
                               team's config lists.
  --where <glob>               Herdr's place for the terminal,
                               "<team> / <seat>", matches this zsh glob
  --role <role>[,...]          the seat is this role, and the team's config
                               lists it
  --agent <name>|any           the program hc ls shows; default claude-code,
                               or a shell when the first recipe is stage or
                               start
  --machine <name>             that machine's terminals, not this one's
  --exclude-file <file>        more globs to leave out, one a line

With no --terminal and no --seat, ctl takes the Claude terminals on this
machine. For start, it takes the shells where stage typed a line.

ctl never takes its caller's own terminal ($HC_TERMINAL_ID), or a place that
matches a glob in config.yaml's exclude list or in an --exclude-file. When
--terminal or --seat names such a terminal, ctl refuses it.

Options:
  --when idle     before each act, wait until Claude is ready
  --dry-run       check what each terminal needs first; act on nothing
  --json          one JSON object a line, not a table
  --jobs <n>      terminals at once (default 8)
  --timeout <s>   every limit, in seconds (default: each recipe's own)

Exit status: 0 when every terminal passes, 1 when a terminal is refused or
fails, 2 for a usage error.

ctl never answers a permission prompt, never types /exit into a shell and
never types a line into a running Claude. It answers a dialog only when the
screen shows the exact text of an entry in config.yaml's dialogs list.

When Claude's prompt line holds text, ctl tests it with one key before it
acts. The text can be a person's draft, or Claude Code's greyed-out
placeholder. ctl presses / and reads the line: a placeholder gives way to
the /, and a draft keeps it. ctl then presses Backspace to take the / out
again. It goes on after a placeholder, and refuses a draft.

control is the long name of ctl.

Examples:
  herdrtool ctl ls
  herdrtool ctl compact then slash in-session --seat laksa/vc
  herdrtool ctl exit then stage 'intent claude start {role}' --where 'devel/*'
  herdrtool ctl start --dry-run
EOF
}

ctl_bad() {
  print -ru2 -- "$TOOL ctl: $*"
  print -ru2 -- "($TOOL ctl --help shows the usage)"
  exit 2
}

# The globs in a file, one a line, less blank lines and # comments.
read_globs() {
  [[ -r $1 ]] || ctl_bad "cannot read $1"
  grep -v -e '^[[:space:]]*#' -e '^[[:space:]]*$' $1 || true
}

# --- teams and roles -----------------------------------------------------------
# A team is a Herdr space that a config describes. ctl maps each one to its
# target once, and reads a team's roles only when it needs them.

typeset -gA CTL_TEAM_ITEM CTL_TEAM_MACHINE CTL_TEAM_ROLES CTL_SHORT_TEAM
typeset -gi CTL_MAPPED=0

ctl_map_teams() {
  (( CTL_MAPPED )) && return 0
  local item cfg team short
  for item in ${(f)"$(all_targets)"}; do
    load_listed $item
    cfg=$(config_json)
    team=$(space_name $cfg)
    [[ -n ${CTL_TEAM_ITEM[$team]:-} ]] && continue
    CTL_TEAM_ITEM[$team]=$item
    CTL_TEAM_MACHINE[$team]=$(jq -r '.machine // ""' <<<$cfg)
    case $item in
      project:*) short=${(L)${item#project:}:t} ;;
      space:*)   short=${${item#space:}:t:r} ;;
    esac
    [[ -n ${CTL_SHORT_TEAM[$short]:-} ]] || CTL_SHORT_TEAM[$short]=$team
  done
  CTL_MAPPED=1
}

# Set reply to the roles a team's config lists. It fails when no config
# describes the team.
team_roles() {
  local team=$1
  ctl_map_teams
  [[ -n ${CTL_TEAM_ITEM[$team]:-} ]] || return 1
  if (( ! ${+CTL_TEAM_ROLES[$team]} )); then
    load_listed $CTL_TEAM_ITEM[$team]
    CTL_TEAM_ROLES[$team]=$(roles_list "$(config_json)")
  fi
  reply=(${(f)CTL_TEAM_ROLES[$team]})
}

is_role() {
  team_roles $1 || return 1
  (( ${reply[(Ie)$2]} ))
}

# --- the verb ----------------------------------------------------------------

# Add a refusal of a terminal or a seat that --terminal or --seat names to
# cmd_ctl's refused list: refuse_row <team> <seat> <terminal> <why>.
refuse_row() {
  refused+=("$(jq -cn --arg team "$1" --arg seat "$2" --arg t "$3" --arg d "$4" \
    '{team: $team, seat: $seat, terminal: $t, ok: false, result: "refused", step: "", detail: $d}')")
}

cmd_ctl() {
  local -a steps names seats wheres roles excludes picked rows jobs_in results
  local agent= machine= when= timeout= recipe word first expect=recipe
  local -i dry=0 json=0 jobs=$CTL_JOBS i n
  while (( $# )); do
    case $1 in
      --help|-h) ctl_usage; return 0 ;;
      --dry-run) dry=1; shift ;;
      --json)    json=1; shift ;;
      --terminal|--seat|--where|--role|--agent|--machine|--exclude-file|--when|--jobs|--timeout)
        (( $# >= 2 )) || ctl_bad "$1 needs a value"
        case $1 in
          --terminal)     names+=(${(s:,:)2}) ;;
          --seat)         seats+=(${(s:,:)2}) ;;
          --where)        wheres+=$2 ;;
          --role)         roles+=(${(s:,:)2}) ;;
          --agent)        agent=$2 ;;
          --machine)      machine=$2 ;;
          --exclude-file) excludes+=(${(f)"$(read_globs $2)"}) ;;
          --when)         [[ $2 == idle ]] || ctl_bad "--when takes idle, not $2"; when=$2 ;;
          --jobs)         [[ $2 == <1-> ]] || ctl_bad "--jobs takes a whole number above 0, not $2"; jobs=$2 ;;
          --timeout)      [[ $2 == <1-> ]] || ctl_bad "--timeout takes a whole number of seconds above 0, not $2"; timeout=$2 ;;
        esac
        shift 2 ;;
      -*) ctl_bad "unknown option: $1" ;;
      *)
        if [[ $expect == then ]]; then
          [[ $1 == then ]] || ctl_bad "put 'then' between two recipes, not '$1'"
          expect=recipe
          shift
          continue
        fi
        recipe=$1
        shift
        (( ${+CTL_RECIPE_WORDS[$recipe]} )) || ctl_bad "unknown recipe: $recipe"
        n=$CTL_RECIPE_WORDS[$recipe]
        (( $# >= n )) || ctl_bad "$recipe takes a word after it"
        word=
        if (( n )); then
          word=$1
          shift
        fi
        steps+=("$(jq -cn --arg r $recipe --arg w "$word" '{recipe: $r, arg: $w}')")
        expect=then ;;
    esac
  done
  (( $#steps )) || { ctl_usage >&2; exit 2; }
  [[ $expect == then ]] || ctl_bad "'then' needs a recipe after it"
  local -a recipes=(${(f)"$(print -l $steps | jq -r .recipe)"})
  first=$recipes[1]
  if (( $#recipes > 1 && ${recipes[(Ie)ls]} )); then
    ctl_bad "ls stands alone"
  fi

  # From the user's config, before any target is loaded: the places to
  # leave out (with each --exclude-file's), and the dialogs ctl may answer.
  local user_cfg dialogs
  user_cfg=$(config_json)
  excludes+=(${(f)"$(jq -r '.exclude // [] | .[]' <<<$user_cfg)"})
  dialogs=$(jq -c '.dialogs // []' <<<$user_cfg)

  # Herdr's terminals, from one hc ls: address, agent, status, team, seat, place.
  local ls_json
  local -a label_args
  [[ $first == start ]] && (( ! $#names && ! $#seats )) && label_args=(--label $CTL_STAGED=1)
  ls_json=$($HC ls --json $label_args) || die "hc ls failed"
  typeset -A live
  local t ag st team seat where
  while IFS=$'\x1f' read -r t ag st team seat where; do
    live[$t]=$ag$'\x1f'$st$'\x1f'$team$'\x1f'$seat$'\x1f'$where
  done < <(jq -r '.terminals[] | (.where // "") as $w | ($w | split(" / ")) as $p |
      [.address, (.agent // ""), (.status // ""),
       (if ($p | length) > 1 then $p[:-1] | join(" / ") else "" end),
       (if ($p | length) > 1 then $p[-1] else "" end), $w] | join("\u001f")' <<<$ls_json)

  local -a refused

  # The candidates: the named terminals and seats, else every live one.
  local -a candidates
  local -i explicit=0 hit
  local s mach
  if (( $#names || $#seats )); then
    explicit=1
    for t in $names; do
      if (( ${+live[$t]} )); then candidates+=$t; else refuse_row "" "" $t "no live terminal $t"; fi
    done
    for s in $seats; do
      if [[ $s != */* ]]; then refuse_row "" $s "" "write a seat as <team>/<seat>, not $s"; continue; fi
      team=${s%/*} seat=${s##*/}
      ctl_map_teams
      [[ -n ${CTL_TEAM_ITEM[$team]:-} ]] || team=${CTL_SHORT_TEAM[$team]:-$team}
      if [[ -z ${CTL_TEAM_ITEM[$team]:-} ]]; then refuse_row ${s%/*} $seat "" "no config describes the team ${s%/*}"; continue; fi
      if ! is_role $team $seat; then refuse_row $team $seat "" "$seat is not a role in the config of $team"; continue; fi
      mach=$CTL_TEAM_MACHINE[$team]
      hit=0
      for t in ${(k)live}; do
        [[ ${live[$t]##*$'\x1f'} == "$team / $seat" ]] || continue
        if [[ -n $mach ]]; then [[ $t == $mach/* ]] || continue; else [[ $t != */* ]] || continue; fi
        (( ${candidates[(Ie)$t]} )) || candidates+=$t
        hit=1
      done
      (( hit )) || refuse_row $team $seat "" "no live terminal at $team / $seat"
    done
  else
    candidates=(${(k)live})
  fi

  # Each candidate against the selectors: a named one that fails one is refused, any other is left out.
  local why g
  local -a fields
  for t in $candidates; do
    fields=("${(@ps:\x1f:)live[$t]}")
    ag=${fields[1]:-} st=${fields[2]:-} team=${fields[3]:-} seat=${fields[4]:-} where=${fields[5]:-}
    why=
    if [[ $t == ${HC_TERMINAL_ID:-} ]]; then
      why="it is the caller's own terminal"
    else
      for g in $excludes; do
        [[ $where == ${~g} ]] && { why="the exclude glob $g leaves it out"; break; }
      done
    fi
    if [[ -z $why ]]; then
      if [[ -n $machine ]]; then
        [[ $t == $machine/* ]] || why="it is not on $machine"
      elif (( ! explicit )) && [[ $t == */* ]]; then
        why="it is on another machine"
      fi
    fi
    if [[ -z $why ]] && (( ! explicit )) && [[ -z $where ]]; then
      why="it is in no Herdr space"
    fi
    if [[ -z $why && $#wheres -gt 0 ]]; then
      why="no --where glob matches $where"
      for g in $wheres; do
        [[ $where == ${~g} ]] && { why=; break; }
      done
    fi
    if [[ -z $why && $#roles -gt 0 ]]; then
      if (( ! ${roles[(Ie)$seat]} )); then
        why="its seat $seat is not one of the roles asked for"
      elif ! is_role $team $seat; then
        why="$seat is not a role in the config of $team"
      fi
    fi
    if [[ -z $why ]]; then
      if [[ -n $agent ]]; then
        [[ $agent == any || $ag == $agent ]] || why="the program is ${ag:-unknown}, not $agent"
      elif (( ! explicit )); then
        case $first in
          stage|start) (( ${CTL_SHELLS[(Ie)$ag]} )) || why="the program is ${ag:-unknown}, not a shell" ;;
          *)           [[ $ag == claude-code ]] || why="the program is ${ag:-unknown}, not Claude" ;;
        esac
      fi
    fi
    if [[ -n $why ]]; then
      (( explicit )) && refuse_row "$team" "$seat" $t $why
      continue
    fi
    picked+=$t
  done

  # ls: the selection, with each terminal's program and status.
  if [[ $first == ls ]]; then
    for t in $picked; do
      fields=("${(@ps:\x1f:)live[$t]}")
      rows+=("$(jq -cn --arg t $t --arg ag "${fields[1]:-}" --arg st "${fields[2]:-}" --arg team "${fields[3]:-}" --arg seat "${fields[4]:-}" \
        '{team: $team, seat: $seat, terminal: $t, agent: $ag, status: $st}')")
    done
    if (( $#rows )); then
      if (( json )); then print -rl -- $rows | jq -c -s 'sort_by(.team, .seat, .terminal) | .[]'
      else print -rl -- $rows | jq -c -s 'sort_by(.team, .seat, .terminal) | .[]' | ctl_table team seat terminal agent status; fi
    fi
    for s in $refused; do
      print -ru2 -- "$TOOL ctl: $(jq -r '[.team, .seat, .terminal] | map(select(. != "")) | join(" ")' <<<$s): $(jq -r .detail <<<$s)"
    done
    (( ! $#refused ))
    return
  fi

  # One job for each picked terminal, its fields filled in each recipe's word.
  local run step arg role
  local -a filled
  run=$(mktemp -d "${TMPDIR:-/tmp}/$TOOL-ctl.XXXXXX")
  i=0
  for t in $picked; do
    fields=("${(@ps:\x1f:)live[$t]}")
    team=${fields[3]:-} seat=${fields[4]:-}
    filled=()
    why=
    for step in $steps; do
      arg=$(jq -r .arg <<<$step)
      if [[ $arg == *'{role}'* ]]; then
        if is_role $team $seat; then role=$seat; else why="{role}: $seat is not a role in the config of $team"; break; fi
      fi
      arg=${arg//\{terminal\}/$t}
      arg=${arg//\{team\}/$team}
      arg=${arg//\{seat\}/$seat}
      arg=${arg//\{role\}/${role:-}}
      filled+=("$(jq -c --arg a "$arg" '.arg = $a' <<<$step)")
    done
    if [[ -n $why ]]; then
      refuse_row "$team" "$seat" $t $why
      continue
    fi
    (( ++i ))
    jobs_in+=("$(jq -cn --arg out $run/$i.json --arg t $t --arg team "$team" --arg seat "$seat" \
      --argjson steps "[${(j:,:)filled}]" --arg when "$when" --arg timeout "$timeout" \
      --argjson dry $dry --argjson dialogs $dialogs \
      '{out: $out, terminal: $t, team: $team, seat: $seat, steps: $steps, when: $when,
        timeout: $timeout, dry_run: ($dry == 1), dialogs: $dialogs}')")
  done

  if (( $#jobs_in )); then
    # A worker always exits 0, and a job with no result shows as failed below.
    print -rN -- $jobs_in | xargs -0 -n 1 -P $jobs zsh -f $HERDRTOOL_HOME/lib/ctl-worker.zsh ||
      print -ru2 -- "$TOOL ctl: xargs reported a failure"
  fi
  for (( i = 1; i <= $#jobs_in; i++ )); do
    if [[ -s $run/$i.json ]]; then
      results+=("$(<$run/$i.json)")
    else
      results+=("$(jq -c '{team, seat, terminal, ok: false, result: "failed", step: "", detail: "its worker wrote no result"}' <<<$jobs_in[i])")
    fi
  done
  rm -rf $run

  rows=($refused $results)
  if (( ! $#rows )); then
    print -ru2 -- "$TOOL ctl: no terminal matches the selection"
    return 0
  fi
  if (( json )); then
    print -rl -- $rows | jq -c -s 'sort_by(.team, .seat, .terminal) | .[]'
  else
    print -rl -- $rows | jq -c -s 'sort_by(.team, .seat, .terminal) | .[]' | ctl_table team seat terminal result detail
  fi
  [[ $(print -rl -- $rows | jq -s 'all(.ok)') == true ]]
}

# JSON objects, one a line, as a table: a header, then a line for each. The
# arguments are the keys, one a column.
ctl_table() {
  jq -rs --args '
    def pad($n): . + ([range(0; $n)] | map(" ") | add // "");
    $ARGS.positional as $keys |
    ([$keys | map(ascii_upcase)] + map(. as $r | [$keys[] as $k | ($r[$k] // "") | tostring])) as $all |
    [range(0; $keys | length) as $i | [$all[] | .[$i] | length] | max] as $w |
    $all[] | [range(0; $keys | length) as $i | .[$i] | pad($w[$i] - length)] | join("  ") | sub(" +$"; "")
  ' "$@"
}
