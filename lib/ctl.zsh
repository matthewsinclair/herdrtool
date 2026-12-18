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
# The longest one hc wait of --when idle, in seconds. hc wait waits for the
# next time that Claude stops, so ctl reads the status again after each one.
CTL_WAIT_STEP=10
CTL_JOBS=8
# The program, as hc ls names it, that is Claude Code.
CTL_CLAUDE=claude-code
# What splits Herdr's place for a terminal, "<space> / <tab>". The space is
# the team, and the tab is the seat.
CTL_PLACE_SEP=' / '
# The programs, as hc ls names them, that are shells.
CTL_SHELLS=(zsh bash sh dash ksh mksh fish tcsh csh nu)
# The program, as hc ls names it, is a shell: is_shell <program>.
is_shell() { (( ${CTL_SHELLS[(Ie)${1:-}]} )); }
# The shells whose line editor clears the screen and draws its prompt again
# on Ctrl+L. stage learns from this that a shell reads keys, so it takes only
# these. dash, mksh, ksh93 and csh leave ^L on the screen, or draw the line
# again with no clear. sh is dash on some systems.
CTL_STAGE_SHELLS=(zsh bash fish tcsh nu)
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
  stage <line>    zsh, bash, fish, tcsh or nu: Ctrl+L until the shell
                  reads keys, Ctrl+E, Ctrl+U, type the line, no Enter; the
                  line is on the screen
  start           a shell with a line from stage: Enter; Claude runs, and
                  its prompt is on the screen
  message <text>  Claude: hc send; hc delivered the text

Ready means hc ls shows idle or done. Each terminal runs the recipes in
order, and stops at the first one that is refused or fails. A <cmd>, <line>
or <text> can hold the fields {terminal}, {team}, {seat}, {role} and
{project}. {role} is the seat, and only where the team's config lists the
seat as a role. {project} is the team's project folder's name in lowercase,
or the project key of the team's config. slash and stage type by keys: their
text can hold only letters, digits, spaces and the marks - = [ ] \ ; ' , . / `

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

Exit status: 0 when every terminal passes. 1 when a terminal is refused or
fails, or when no terminal matches a recipe that acts. 2 for a usage error.

ctl never answers a permission prompt, never types /exit into a shell and
never types a line into a running Claude. It answers a dialog only when the
screen shows the exact text of an entry in config.yaml's dialogs list. The
entry presses its keys, or chooses the option of the dialog's menu that its
choose glob matches: ctl presses up or down one key at a time, and presses
Enter only when that option is selected.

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
  herdrtool ctl slash in-session then slash 'rename {project}-{seat}' then slash rc
EOF
}

ctl_bad() { usage_error ctl_usage "$TOOL ctl" "$@"; }

# The globs in a file, one a line, less blank lines and # comments. It fails
# when the file cannot be read.
read_globs() {
  [[ -r $1 ]] || return 1
  # grep exits 1 when every line is blank or a comment: no globs, and no error.
  grep -v -e '^[[:space:]]*#' -e '^[[:space:]]*$' -- $1 || (( $? == 1 ))
}

# --- teams and roles -----------------------------------------------------------
# A team is a Herdr space that a config describes. ctl maps each one to its
# target once, and reads a team's roles only when it needs them.

typeset -gA CTL_TEAM_ITEM CTL_TEAM_MACHINE CTL_TEAM_PROJECT CTL_TEAM_ROLES CTL_SHORT_TEAM
typeset -gi CTL_MAPPED=0

# Each team's target, machine and project, and the team for each short name.
# A project's short name is its folder's name in lowercase, and it is the
# team's project unless the team's config sets the key project. A spaces/
# file has a project only when it sets that key.
ctl_map_teams() {
  (( CTL_MAPPED )) && return 0
  local items item cfg team short project
  items=$(all_targets) || die "cannot list the targets that the config describes"
  for item in ${(f)items}; do
    load_listed $item
    cfg=$(config_json $T_FILES) || die "cannot read the config of $item"
    team=$(space_name $cfg) || die "cannot read the space name of $item"
    [[ -n ${CTL_TEAM_ITEM[$team]:-} ]] && continue
    CTL_TEAM_ITEM[$team]=$item
    CTL_TEAM_MACHINE[$team]=$(jq -r '.machine // ""' <<<$cfg) || die "cannot read the machine of $item"
    project=$(jq -r '.project // ""' <<<$cfg) || die "cannot read the project key of $item"
    case $item in
      project:*) short=${(L)${item#project:}:t} ;;
      space:*)   short=${${item#space:}:t:r} ;;
    esac
    [[ -n ${CTL_SHORT_TEAM[$short]:-} ]] || CTL_SHORT_TEAM[$short]=$team
    [[ -n $project || $item != project:* ]] || project=$short
    CTL_TEAM_PROJECT[$team]=$project
  done
  CTL_MAPPED=1
}

# The value of {project} for a team, in REPLY. It fails, with the reason in
# REPLY, when no config describes the team, or when the team has no project.
team_project() {
  local team=$1
  ctl_map_teams
  if [[ -z ${CTL_TEAM_ITEM[$team]:-} ]]; then
    REPLY="no config describes the team $team"
    return 1
  fi
  REPLY=$CTL_TEAM_PROJECT[$team]
  [[ -z $REPLY ]] || return 0
  REPLY="the team $team is not a project, and its config sets no project key"
  return 1
}

# Set reply to the roles a team's config lists. It fails when no config
# describes the team, and stops ctl when that config cannot be read.
team_roles() {
  local team=$1 cfg roles
  [[ -n $team ]] || return 1
  ctl_map_teams
  [[ -n ${CTL_TEAM_ITEM[$team]:-} ]] || return 1
  if (( ! ${+CTL_TEAM_ROLES[$team]} )); then
    load_listed $CTL_TEAM_ITEM[$team]
    cfg=$(config_json $T_FILES) || die "cannot read the config of $team"
    roles=$(roles_list $cfg) || die "cannot read the roles of $team (roles_cmd)"
    CTL_TEAM_ROLES[$team]=$roles
  fi
  reply=(${(f)CTL_TEAM_ROLES[$team]})
}

# is_role <team> <seat>: the team's config lists the seat as a role.
is_role() {
  team_roles "$1" || return 1
  (( ${reply[(Ie)$2]} ))
}

# --- results -----------------------------------------------------------------

# One result, as a line of JSON: ctl_row <team> <seat> <terminal> <result>
# <step> <detail>. ok is true for the results ok and would. step is kept for
# refused and failed only. at is the time of the result, in UTC. ctl and its
# worker make every result here, so each one has the same keys.
ctl_row() {
  jq -cn --arg team "$1" --arg seat "$2" --arg t "$3" --arg r "$4" --arg s "$5" --arg d "$6" \
    --arg at "$(date -u +%H:%M:%SZ)" \
    '{team: $team, seat: $seat, terminal: $t, ok: ($r == "ok" or $r == "would"), result: $r,
      step: (if $r == "refused" or $r == "failed" then $s else "" end), detail: $d, at: $at}'
}

# Lines of JSON on stdin, sorted by team, seat and terminal: as JSON lines
# when <json> is 1, else as a table of the columns. ctl_render <json> <column>...
ctl_render() {
  local -i as_json=$1
  shift
  if (( as_json )); then
    jq -c -s 'sort_by(.team, .seat, .terminal) | .[]'
  else
    jq -c -s 'sort_by(.team, .seat, .terminal) | .[]' | ctl_table "$@"
  fi
}

# --- the verb ----------------------------------------------------------------
# cmd_ctl calls the steps below in order. They share its locals through zsh's
# dynamic scope, and each step's comment names what it sets. bin/herdrtool
# sets err_return, so a step returns 0 unless its failure must end cmd_ctl.

# Add a refusal to the refused list: refuse_row <team> <seat> <terminal>
# <why>. ctl refuses a terminal or a seat that --terminal or --seat names, and
# a terminal for which a field in a recipe's word cannot be filled in.
refuse_row() { refused+=("$(ctl_row "$1" "$2" "$3" refused "" "$4")"); }

# The arguments, as the plan. Sets steps and recipes, first, the selectors
# (names, seats, wheres, roles, agent, machine) and excludes from each
# --exclude-file, and the options (when, timeout, dry, json, jobs). It ends
# ctl with the usage for --help, and with a usage error for an argument
# that it cannot take.
ctl_parse() {
  local recipe word globs expect=recipe
  local -i n
  while (( $# )); do
    case $1 in
      --help|-h) ctl_usage; exit 0 ;;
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
          --exclude-file)
            globs=$(read_globs "$2") || ctl_bad "cannot read the exclude file '$2'"
            excludes+=(${(f)globs}) ;;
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
          [[ -n $word ]] || ctl_bad "$recipe takes a word that is not empty"
        fi
        steps+=("$(jq -cn --arg r $recipe --arg w "$word" '{recipe: $r, arg: $w}')")
        recipes+=$recipe
        expect=then ;;
    esac
  done
  (( $#steps )) || usage_error ctl_usage "$TOOL ctl"
  [[ $expect == then ]] || ctl_bad "'then' needs a recipe after it"
  first=$recipes[1]
  if (( $#recipes > 1 && ${recipes[(Ie)ls]} )); then
    ctl_bad "ls stands alone"
  fi
}

# From the user's config, before any target is loaded: the places to leave
# out, which join each --exclude-file's, and the dialogs ctl may answer. An
# entry of the dialogs list takes keys, or a choose glob, and not both. Sets
# excludes and dialogs.
ctl_user_config() {
  local user_cfg globs
  user_cfg=$(config_json) || die "cannot read the user's config"
  globs=$(jq -r '.exclude // [] | .[]' <<<$user_cfg) || die "config.yaml: exclude must be a list of globs"
  excludes+=(${(f)globs})
  dialogs=$(jq -c '.dialogs // []' <<<$user_cfg) || die "config.yaml: cannot read its dialogs list"
  jq -e 'type == "array" and all(.[]; type == "object" and ((has("keys") and has("choose")) | not)
      and ((has("choose") | not) or (.choose | type == "string" and . != "")))' <<<$dialogs >/dev/null ||
    die "config.yaml: dialogs must be a list of entries, each with keys or a choose glob, not both"
}

# Herdr's terminals, from one hc ls. Sets live: for each address, its agent,
# status, team, seat and place, split by \x1f. For start with no --terminal
# and no --seat, hc gives only the terminals where stage typed a line.
ctl_live() {
  local ls_json live_lines line t ag st team seat where
  local -a label_args
  [[ $first == start ]] && (( ! $#names && ! $#seats )) && label_args=(--label $CTL_STAGED=1)
  ls_json=$($HC ls --json $label_args) || die "hc ls failed"
  live_lines=$(jq -r --arg sep $CTL_PLACE_SEP '.terminals[] | (.where // "") as $w | ($w | split($sep)) as $p |
      [.address, (.agent // ""), (.status // ""),
       (if ($p | length) > 1 then $p[:-1] | join($sep) else "" end),
       (if ($p | length) > 1 then $p[-1] else "" end), $w] | join("\u001f")' <<<$ls_json) ||
    die "hc ls: cannot read its answer"
  for line in ${(f)live_lines}; do
    IFS=$'\x1f' read -r t ag st team seat where <<<$line
    live[$t]=$ag$'\x1f'$st$'\x1f'$team$'\x1f'$seat$'\x1f'$where
  done
}

# The candidates: the terminals that --terminal and --seat name, else every
# live one. ctl refuses a name or a seat that has no live terminal. Sets
# candidates, and explicit when --terminal or --seat named them.
ctl_candidates() {
  local t s team seat mach
  local -i hit
  if (( ! $#names && ! $#seats )); then
    candidates=(${(k)live})
    return 0
  fi
  explicit=1
  for t in $names; do
    if (( ${+live[$t]} )); then candidates+=$t; else refuse_row "" "" "$t" "no live terminal $t"; fi
  done
  for s in $seats; do
    team=${s%/*} seat=${s##*/}
    if [[ $s != */* || -z $team || -z $seat ]]; then refuse_row "" "$s" "" "write a seat as <team>/<seat>, not $s"; continue; fi
    ctl_map_teams
    [[ -n ${CTL_TEAM_ITEM[$team]:-} ]] || team=${CTL_SHORT_TEAM[$team]:-$team}
    if [[ -z ${CTL_TEAM_ITEM[$team]:-} ]]; then refuse_row "${s%/*}" "$seat" "" "no config describes the team ${s%/*}"; continue; fi
    if ! is_role "$team" "$seat"; then refuse_row "$team" "$seat" "" "$seat is not a role in the config of $team"; continue; fi
    mach=$CTL_TEAM_MACHINE[$team]
    hit=0
    for t in ${(k)live}; do
      [[ ${live[$t]##*$'\x1f'} == "$team$CTL_PLACE_SEP$seat" ]] || continue
      if [[ -n $mach ]]; then [[ $t == $mach/* ]] || continue; else [[ $t != */* ]] || continue; fi
      (( ${candidates[(Ie)$t]} )) || candidates+=$t
      hit=1
    done
    (( hit )) || refuse_row "$team" "$seat" "" "no live terminal at $team$CTL_PLACE_SEP$seat"
  done
  return 0
}

# The rules of the selection: why a terminal is left out, in REPLY, or an
# empty REPLY when ctl takes it. It reads the plan, and reads no terminal.
# Only --role reads a team's config. ctl_why <terminal> <agent> <team>
# <seat> <place>.
ctl_why() {
  local t=$1 ag=$2 team=$3 seat=$4 where=$5 g
  REPLY=
  if [[ $t == ${HC_TERMINAL_ID:-} ]]; then
    REPLY="it is the caller's own terminal"
    return 0
  fi
  for g in $excludes; do
    if [[ $where == ${~g} ]]; then
      REPLY="the exclude glob $g leaves it out"
      return 0
    fi
  done
  if [[ -n $machine && $t != $machine/* ]]; then
    REPLY="it is not on $machine"
    return 0
  fi
  if [[ -z $machine ]] && (( ! explicit )) && [[ $t == */* ]]; then
    REPLY="it is on another machine"
    return 0
  fi
  if (( ! explicit )) && [[ -z $where ]]; then
    REPLY="it is in no Herdr space"
    return 0
  fi
  if (( $#wheres )); then
    REPLY="no --where glob matches $where"
    for g in $wheres; do
      if [[ $where == ${~g} ]]; then
        REPLY=
        break
      fi
    done
    [[ -n $REPLY ]] && return 0
  fi
  if (( $#roles )); then
    if (( ! ${roles[(Ie)$seat]} )); then
      REPLY="its seat $seat is not one of the roles asked for"
      return 0
    fi
    if ! is_role "$team" "$seat"; then
      REPLY="$seat is not a role in the config of $team"
      return 0
    fi
  fi
  if [[ -n $agent ]]; then
    [[ $agent == any || $ag == $agent ]] || REPLY="the program is ${ag:-unknown}, not $agent"
  elif (( ! explicit )); then
    case $first in
      stage|start) is_shell "$ag" || REPLY="the program is ${ag:-unknown}, not a shell" ;;
      *)           [[ $ag == $CTL_CLAUDE ]] || REPLY="the program is ${ag:-unknown}, not Claude" ;;
    esac
  fi
  return 0
}

# Each candidate against the rules. ctl refuses a terminal that --terminal or
# --seat named when a rule leaves it out, and leaves any other out without a
# word. Sets picked.
ctl_select() {
  local t
  local -a fields
  for t in $candidates; do
    fields=("${(@ps:\x1f:)live[$t]}")
    ctl_why "$t" "${fields[1]:-}" "${fields[3]:-}" "${fields[4]:-}" "${fields[5]:-}"
    if [[ -n $REPLY ]]; then
      (( explicit )) && refuse_row "${fields[3]:-}" "${fields[4]:-}" "$t" "$REPLY"
      continue
    fi
    picked+=$t
  done
  return 0
}

# ls: the picked terminals, each with its program and status, then each
# refusal on stderr. It fails when ctl refused a terminal or a seat.
ctl_list() {
  local t s
  local -a fields rows
  for t in $picked; do
    fields=("${(@ps:\x1f:)live[$t]}")
    rows+=("$(jq -cn --arg t $t --arg ag "${fields[1]:-}" --arg st "${fields[2]:-}" --arg team "${fields[3]:-}" --arg seat "${fields[4]:-}" \
      '{team: $team, seat: $seat, terminal: $t, agent: $ag, status: $st}')")
  done
  if (( $#rows )); then
    print -rl -- $rows | ctl_render $json team seat terminal agent status
  fi
  for s in $refused; do
    print -ru2 -- "$TOOL ctl: $(jq -r '[.team, .seat, .terminal] | map(select(. != "")) | join(" ")' <<<$s): $(jq -r .detail <<<$s)"
  done
  (( ! $#refused ))
}

# A recipe's word with its fields filled in, in REPLY: ctl_fill <word>
# <terminal> <team> <seat> <role> <project>.
ctl_fill() {
  REPLY=$1
  REPLY=${REPLY//\{terminal\}/$2}
  REPLY=${REPLY//\{team\}/$3}
  REPLY=${REPLY//\{seat\}/$4}
  REPLY=${REPLY//\{role\}/$5}
  REPLY=${REPLY//\{project\}/$6}
  return 0
}

# One job for each picked terminal, with the fields filled in each recipe's
# word. ctl refuses a terminal whose {role} or {project} it cannot fill in.
# Sets run (a new folder for the results), jobs_in, and job_team, job_seat
# and job_term for each job.
ctl_jobs() {
  local t team seat where step arg role project why
  local -a fields filled
  local -i i=0
  run=$(mktemp -d "${TMPDIR:-/tmp}/$TOOL-ctl.XXXXXX") || die "cannot make a folder for the results"
  for t in $picked; do
    fields=("${(@ps:\x1f:)live[$t]}")
    team=${fields[3]:-} seat=${fields[4]:-} where=${fields[5]:-}
    filled=()
    role= project= why=
    for step in $steps; do
      arg=$(jq -r .arg <<<$step)
      if [[ $arg == *'{role}'* ]]; then
        if [[ -z $where ]]; then
          why="{role}: $t is in no Herdr space"
          break
        elif [[ -z $team || -z $seat ]]; then
          why="{role}: $t has no seat in its Herdr place, $where"
          break
        elif is_role "$team" "$seat"; then
          role=$seat
        else
          why="{role}: $seat is not a role in the config of $team"
          break
        fi
      fi
      if [[ $arg == *'{project}'* ]]; then
        if [[ -z $where ]]; then
          why="{project}: $t is in no Herdr space"
          break
        elif [[ -z $team ]]; then
          why="{project}: $t has no team in its Herdr place, $where"
          break
        elif ! team_project "$team"; then
          why="{project}: $REPLY"
          break
        fi
        project=$REPLY
      fi
      ctl_fill "$arg" "$t" "$team" "$seat" "$role" "$project"
      filled+=("$(jq -c --arg a "$REPLY" '.arg = $a' <<<$step)")
    done
    if [[ -n $why ]]; then
      refuse_row "$team" "$seat" "$t" "$why"
      continue
    fi
    (( ++i ))
    job_team+=("$team") job_seat+=("$seat") job_term+=("$t")
    jobs_in+=("$(jq -cn --arg out $run/$i.json --arg t $t --arg team "$team" --arg seat "$seat" \
      --argjson steps "[${(j:,:)filled}]" --arg when "$when" --arg timeout "$timeout" \
      --argjson dry $dry --argjson dialogs $dialogs \
      '{out: $out, terminal: $t, team: $team, seat: $seat, steps: $steps, when: $when,
        timeout: $timeout, dry_run: ($dry == 1), dialogs: $dialogs}')")
  done
  return 0
}

# A worker for each job, at most --jobs at a time, then each job's result. A
# job with no result shows as failed. Sets results, and removes run.
ctl_run() {
  local -i i
  if (( $#jobs_in )); then
    # A worker exits 0, so a failure here is xargs' own.
    print -rN -- $jobs_in | xargs -0 -n 1 -P $jobs zsh -f $HERDRTOOL_HOME/lib/ctl-worker.zsh ||
      print -ru2 -- "$TOOL ctl: xargs reported a failure"
  fi
  for (( i = 1; i <= $#jobs_in; i++ )); do
    if [[ -s $run/$i.json ]]; then
      results+=("$(<$run/$i.json)")
    else
      results+=("$(ctl_row "$job_team[i]" "$job_seat[i]" "$job_term[i]" failed "" "its worker wrote no result")")
    fi
  done
  rm -rf $run
}

# Print every result. It passes when each one passed. An act that matches no
# terminal did nothing, so it does not pass.
ctl_report() {
  local -a rows=($refused $results)
  if (( ! $#rows )); then
    print -ru2 -- "$TOOL ctl: no terminal matches the selection"
    return 1
  fi
  print -rl -- $rows | ctl_render $json team seat terminal result detail
  [[ $(print -rl -- $rows | jq -s 'all(.ok)') == true ]]
}

# ctl: read the plan, the user's config and Herdr's terminals; select; then
# list the selection, or run the recipes and report.
cmd_ctl() {
  local -a steps recipes names seats wheres roles excludes candidates picked refused
  local -a jobs_in job_team job_seat job_term results
  local agent= machine= when= timeout= first= dialogs= run=
  local -i dry=0 json=0 jobs=$CTL_JOBS explicit=0
  local -A live
  ctl_parse "$@"
  ctl_user_config
  ctl_live
  ctl_candidates
  ctl_select
  if [[ $first == ls ]]; then
    ctl_list
    return
  fi
  ctl_jobs
  ctl_run
  ctl_report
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
