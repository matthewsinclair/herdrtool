#!/usr/bin/env zsh
# herdrtool ctl's worker: the run on one terminal. lib/ctl.zsh starts one for
# each selected terminal, under xargs -P, with a JSON job as its one
# argument. The worker runs the job's steps in order, and stops at the first
# step that is refused or fails. Refused: a step's precondition does not
# hold, so the step typed nothing. Failed: the step acted, and its
# postcondition did not come in time. The worker writes one JSON result to
# the file that the job names, and always exits 0.

emulate -R zsh
setopt no_unset pipe_fail extended_glob
zmodload zsh/datetime

HERDRTOOL_HOME=${0:A:h:h}
source $HERDRTOOL_HOME/lib/common.zsh
source $HERDRTOOL_HOME/lib/ctl.zsh

JOB=$1
T=$(jq -r .terminal <<<$JOB)
OUT=$(jq -r .out <<<$JOB)
DRY=$(jq -r 'if .dry_run then 1 else 0 end' <<<$JOB)
WHEN=$(jq -r '.when // ""' <<<$JOB)
LIMIT_ALL=$(jq -r '.timeout // ""' <<<$JOB)
DIALOGS=$(jq -c '.dialogs // []' <<<$JOB)

# What the run knows now: its step, the passed steps, the terminal's hc ls
# line, its screen, hc's answer to the last keys, and the keys for a text.
STEP= ROW= SCREEN= PRESSED= WAIT_JOB= WAIT_FILE=
typeset -a DONE KEYS ANSWERED

# Write the result and end the run: finish <result> <why>.
finish() {
  local result=$1 why=${2:-}
  local -a detail=($DONE)
  [[ -n $why ]] && detail+=("${STEP:+$STEP: }$why")
  [[ -n $WAIT_JOB ]] && kill $WAIT_JOB 2>/dev/null
  [[ -n $WAIT_FILE ]] && rm -f $WAIT_FILE
  jq -c --arg r $result --arg s "$STEP" --arg d "${(j:; :)detail}" --arg at "$(date -u +%H:%M:%SZ)" \
    '{team, seat, terminal, ok: ($r == "ok" or $r == "would"), result: $r,
      step: (if $r == "refused" or $r == "failed" then $s else "" end), detail: $d, at: $at}' <<<$JOB >$OUT
  exit 0
}
refuse() { finish refused $1; }
fail() { finish failed $1; }
passed() { DONE+=("$STEP: $1"); }

step_limit() { print -r -- ${LIMIT_ALL:-$CTL_RECIPE_LIMIT[$1]}; }

# --- what hc says --------------------------------------------------------------

# hc's error message from its JSON answer, or the answer as it came.
hc_error() {
  local msg
  msg=$(jq -r '.error.message // empty' <<<$1 2>/dev/null)
  print -r -- ${msg:-${1:-no answer}}
}

# The terminal's line from hc ls, in ROW. It fails when the terminal is not live.
read_row() {
  local out
  out=$($HC ls --json 2>&1) || fail "hc ls: $(hc_error $out)"
  ROW=$(jq -c --arg t $T 'first(.terminals[] | select(.address == $t)) // empty' <<<$out)
  [[ -n $ROW ]]
}
row_field() { jq -r --arg k $1 '.[$k] // ""' <<<$ROW; }

read_screen() {
  local out
  out=$($HC read --json -- $T 2>&1) || fail "hc read: $(hc_error $out)"
  SCREEN=$(jq -r '.text // ""' <<<$out)
}

# Press keys, with hc's answer in PRESSED.
press() {
  PRESSED=$($HC keys --json -- $T "$@" 2>&1) || fail "hc keys $*: $(hc_error $PRESSED)"
}

# --- what the screen shows -----------------------------------------------------

# The text in Claude's prompt: what follows ❯ on the last line whose line
# above starts with a rule of ─ (the rule can end with the session's name).
# Claude puts a no-break space after ❯; it counts as a space. The patterns
# are byte sequences, so they work in any locale. It fails when the screen
# shows no prompt line.
prompt_text() {
  local -a lines=("${(@f)1}")
  local text= i found=0
  for (( i = 2; i <= $#lines; i++ )); do
    [[ $lines[i] == [[:space:]]#❯* && $lines[i-1] == [[:space:]]#(─)(─)##* ]] || continue
    found=1
    text=${lines[i]#*❯}
  done
  (( found )) || return 1
  text=${text//$'\xc2\xa0'/ }
  text=${text##[[:space:]]#}
  print -r -- ${text%%[[:space:]]#}
}

# The last line of a screen that is not blank.
last_line() {
  local -a lines=(${(f)1})
  lines=(${lines:#[[:space:]]#})
  print -r -- ${lines[-1]:-}
}

# Why no key may go in now, or nothing when keys may go in.
held_why() {
  if [[ $(row_field status) == blocked ]]; then
    print -r -- "a dialog waits for an answer (hc shows blocked), and ctl never answers it"
  elif [[ $SCREEN == *"Do you want to proceed?"* ]]; then
    print -r -- "a permission prompt is on the screen, and ctl never answers it"
  fi
}

# The keys that type a text, in KEYS. It fails on a character hc keys cannot type.
can_type() {
  local c
  KEYS=()
  for c in ${(s::)1}; do
    if [[ $c == ' ' ]]; then
      KEYS+=space
    elif [[ $c == [a-z0-9] ]]; then
      KEYS+=$c
    elif [[ $c == [A-Z] ]]; then
      KEYS+=shift+${(L)c}
    elif (( ${CTL_MARKS[(Ie)$c]} )); then
      KEYS+=$c
    else
      return 1
    fi
  done
}
cannot_type() { print -r -- "cannot type '$1' by keys: only letters, digits, spaces and ${(j: :)CTL_MARKS}"; }

# Answer a dialog on the screen when config.yaml's dialogs list holds its
# exact text, at most once in a step. It fails when there is none to answer.
answer_dialog() {
  local -i i n
  local match name
  local -a keys
  n=$(jq length <<<$DIALOGS)
  for (( i = 0; i < n; i++ )); do
    (( ${ANSWERED[(Ie)$i]} )) && continue
    match=$(jq -r --argjson i $i '.[$i].match // ""' <<<$DIALOGS)
    [[ -n $match && $SCREEN == *"$match"* ]] || continue
    keys=(${(f)"$(jq -r --argjson i $i '.[$i].keys // [] | .[]' <<<$DIALOGS)"})
    (( $#keys )) || continue
    name=$(jq -r --argjson i $i '.[$i].name // ""' <<<$DIALOGS)
    ANSWERED+=$i
    press $keys
    passed "answered the dialog ${name:-$match}"
    return 0
  done
  return 1
}

# --- preconditions -------------------------------------------------------------

# Wait until Claude stops working. A message to ctl's caller also ends hc
# wait, so a wait that ends for a message starts again.
wait_idle() {
  local -i limit=${LIMIT_ALL:-$CTL_IDLE_LIMIT} deadline left
  local out reason
  deadline=$(( EPOCHSECONDS + limit ))
  while :; do
    left=$(( deadline - EPOCHSECONDS ))
    (( left > 0 )) || refuse "Claude still works after ${limit}s (--when idle)"
    out=$($HC wait --json --timeout $left -- $T 2>&1) || refuse "hc wait: $(hc_error $out)"
    reason=$(jq -r '.reason // ""' <<<$out)
    case $reason in
      message) continue ;;
      timeout) refuse "Claude still works after ${limit}s (--when idle)" ;;
      *)       return 0 ;;
    esac
  done
}

# Claude, with no dialog that holds it. ready: idle or done, with an empty
# prompt. any: any status, with an empty prompt. send: hc send waits for a
# person's draft itself, so the prompt is not read.
need_claude() {
  local mode=$1 why st text
  if [[ $WHEN == idle ]]; then
    read_row || refuse "no live terminal $T"
    if [[ $(row_field agent) == claude-code ]]; then
      if (( DRY )); then [[ $mode == ready ]] && mode=any; else wait_idle; fi
    fi
  fi
  read_row || refuse "no live terminal $T"
  [[ $(row_field agent) == claude-code ]] || refuse "the program is $(row_field agent), not Claude"
  read_screen
  why=$(held_why)
  [[ -z $why ]] || refuse $why
  [[ $mode == send ]] && return 0
  st=$(row_field status)
  [[ $mode == ready && $st != (idle|done) ]] && refuse "Claude is ${st:-without a status}, not ready (--when idle waits)"
  text=$(prompt_text $SCREEN) || refuse "Claude's prompt is not on the screen"
  [[ -z $text ]] || refuse "the prompt holds text, maybe a person's draft: $text"
  return 0
}

need_shell() {
  local ag
  read_row || refuse "no live terminal $T"
  ag=$(row_field agent)
  (( ${CTL_SHELLS[(Ie)$ag]} )) || refuse "the program is ${ag:-unknown}, not a shell"
}

# Type a text into Claude's empty prompt by keys, then check that the prompt
# shows it. Enter comes only after this check.
type_into_claude() {
  local text=$1 shown
  can_type $text || refuse "$(cannot_type $text)"
  press $KEYS
  read_screen
  shown=$(prompt_text $SCREEN) || fail "typed $text, but Claude's prompt is not on the screen; Enter not pressed"
  [[ $shown == $text ]] || fail "typed $text, but the prompt shows '$shown'; Enter not pressed"
}

# --- recipes -------------------------------------------------------------------

step_slash() {
  local cmd=/$1 why shown
  local -i limit=$(step_limit slash) deadline turn0 turn
  need_claude ready
  can_type $cmd || refuse "$(cannot_type $cmd)"
  (( DRY )) && return 0
  type_into_claude $cmd
  turn0=$(jq -r '.turn // 0' <<<$PRESSED)
  press enter
  deadline=$(( EPOCHSECONDS + limit ))
  while :; do
    read_row || fail "the terminal is gone"
    read_screen
    why=$(held_why)
    [[ -z $why ]] || fail $why
    answer_dialog && continue
    turn=$(row_field turn)
    if [[ $(row_field status) == working ]] || (( turn > turn0 )); then
      passed "Claude started a turn"
      return 0
    fi
    if shown=$(prompt_text $SCREEN); then
      if [[ $shown != *$cmd* ]]; then
        passed "Claude took it"
        return 0
      fi
      (( EPOCHSECONDS < deadline )) || fail "$cmd is still in the prompt after ${limit}s"
    else
      (( EPOCHSECONDS < deadline )) || fail "Claude's prompt has not come back after ${limit}s: a dialog that ctl does not know may wait on the screen"
    fi
    sleep 1
  done
}

# compact ends on the screen line Compacted, not on idle: a wait for idle
# returns while /compact runs. The wait starts before the Enter, so the line
# cannot come first. hc wait --output is for programs, not agents, so a
# screen that shows a new Compacted line also passes.
step_compact() {
  local reason out seen_before=0
  local -i limit=$(step_limit compact) deadline left
  need_claude ready
  (( DRY )) && return 0
  [[ $SCREEN == *Compacted* ]] && seen_before=1
  type_into_claude /compact
  WAIT_FILE=$(mktemp "${TMPDIR:-/tmp}/$TOOL-wait.XXXXXX")
  deadline=$(( EPOCHSECONDS + limit ))
  $HC wait --json --output Compacted --timeout $limit -- $T >$WAIT_FILE 2>&1 &
  WAIT_JOB=$!
  press enter
  while :; do
    wait $WAIT_JOB
    WAIT_JOB=
    out=$(<$WAIT_FILE)
    reason=$(jq -r '.reason // ""' <<<$out 2>/dev/null)
    if [[ $reason == output ]]; then
      passed Compacted
      return 0
    fi
    read_screen
    if (( ! seen_before )) && [[ $SCREEN == *Compacted* ]]; then
      passed "Compacted (on the screen)"
      return 0
    fi
    left=$(( deadline - EPOCHSECONDS ))
    if [[ $reason == message ]] && (( left > 0 )); then
      $HC wait --json --output Compacted --timeout $left -- $T >$WAIT_FILE 2>&1 &
      WAIT_JOB=$!
      continue
    fi
    fail "no Compacted line (hc wait: ${reason:-$(hc_error $out)})"
  done
}

step_exit() {
  local ag
  local -i limit=$(step_limit exit) deadline
  need_claude any
  (( DRY )) && return 0
  press escape
  type_into_claude /exit
  press enter
  deadline=$(( EPOCHSECONDS + limit ))
  while :; do
    if ! read_row; then
      passed "Claude stopped, and its terminal ended"
      return 0
    fi
    ag=$(row_field agent)
    if [[ $ag != claude-code ]]; then
      passed "Claude stopped; ${ag:-no program} runs now"
      return 0
    fi
    (( EPOCHSECONDS < deadline )) || fail "Claude still runs after ${limit}s"
    sleep 2
  done
}

step_stage() {
  local line=$1 out
  local -i limit=$(step_limit stage) deadline
  local -a line_keys
  need_shell
  can_type $line || refuse "$(cannot_type $line)"
  line_keys=($KEYS)
  (( DRY )) && return 0
  press ctrl+c
  press c l e a r enter
  press $line_keys
  deadline=$(( EPOCHSECONDS + limit ))
  while :; do
    read_screen
    if [[ $(last_line $SCREEN) == *"$line"* ]]; then
      out=$($HC label --json -- $T "$CTL_STAGED=1" "$CTL_LINE=$line" 2>&1) ||
        fail "the line is on the screen, but hc label failed: $(hc_error $out)"
      passed "staged '$line'"
      return 0
    fi
    (( EPOCHSECONDS < deadline )) || fail "the line is not on the screen after ${limit}s"
    sleep 1
  done
}

step_start() {
  local out line why
  local -i limit=$(step_limit start) deadline
  need_shell
  out=$($HC get --json -- $T 2>&1) || refuse "hc get: $(hc_error $out)"
  [[ $(jq -r --arg k $CTL_STAGED '.labels[$k] // ""' <<<$out) == 1 ]] || refuse "ctl stage typed no line here"
  line=$(jq -r --arg k $CTL_LINE '.labels[$k] // ""' <<<$out)
  read_screen
  [[ $(last_line $SCREEN) == *"$line"* ]] || refuse "the line that stage typed, '$line', is not on the screen now"
  (( DRY )) && return 0
  press enter
  out=$($HC label --json -- $T "$CTL_STAGED=" "$CTL_LINE=" 2>&1) ||
    passed "Enter pressed, but hc label left the stage labels on: $(hc_error $out)"
  deadline=$(( EPOCHSECONDS + limit ))
  while :; do
    read_row || fail "the terminal is gone"
    read_screen
    why=$(held_why)
    [[ -z $why ]] || fail $why
    answer_dialog && continue
    if [[ $(row_field agent) == claude-code ]]; then
      passed "Claude runs ($line)"
      return 0
    fi
    (( EPOCHSECONDS < deadline )) || fail "no Claude after ${limit}s"
    sleep 2
  done
}

step_message() {
  local text=$1 out
  need_claude send
  (( DRY )) && return 0
  out=$($HC send --json -- $T $text 2>&1) || fail "hc send: $(hc_error $out)"
  passed "delivered$(jq -r 'if .started == true then ", and Claude works on it" else "" end' <<<$out 2>/dev/null)"
}

# --- the run -------------------------------------------------------------------

typeset -i n i
n=$(jq '.steps | length' <<<$JOB)
for (( i = 0; i < n; i++ )); do
  recipe=$(jq -r --argjson i $i '.steps[$i].recipe' <<<$JOB)
  arg=$(jq -r --argjson i $i '.steps[$i].arg' <<<$JOB)
  ANSWERED=()
  case $recipe in
    slash)   STEP="slash /$arg"; step_slash $arg ;;
    compact) STEP=compact; step_compact ;;
    exit)    STEP=exit; step_exit ;;
    stage)   STEP=stage; step_stage $arg ;;
    start)   STEP=start; step_start ;;
    message) STEP=message; step_message $arg ;;
    *)       STEP=$recipe; fail "no such recipe" ;;
  esac
  if (( DRY )); then
    STEP=
    finish would "would $(jq -r '[.steps[] | .recipe + (if .arg == "" then "" elif .recipe == "slash" then " /" + .arg else " '" + .arg + "'" end)] | join(", then ")' <<<$JOB)"
  fi
done
STEP=
finish ok
