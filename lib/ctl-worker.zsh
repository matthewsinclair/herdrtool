#!/usr/bin/env zsh
# herdrtool ctl's worker: the run on one terminal. lib/ctl.zsh starts one for
# each selected terminal, under xargs -P, with a JSON job as its one
# argument. The worker runs the job's steps in order, and stops at the first
# step that is refused or fails. Refused: a step's precondition does not
# hold, so the step did not act. (The test of text in the prompt line types
# one key, and takes it out again before a refusal.) Failed: the step acted,
# and its postcondition did not come in time. The worker writes one JSON
# result to the file that the job names, and always exits 0.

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
# line, its screen, hc's answer to the last keys, the keys for a text, and
# the prompt line that prompt_is read last (SEEN is 0 when there was none).
STEP= ROW= SCREEN= PRESSED= WAIT_JOB= WAIT_FILE= SHOWN=
typeset -i SEEN=0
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

# Read the screen until Claude's prompt line passes a test, for up to
# CTL_SETTLE seconds: Claude can draw a key some time after hc keys pressed
# it. prompt_is <eq|ne> <text>: the line is the text, or it is not. The line
# goes in SHOWN. It fails when the test has not passed in time.
prompt_is() {
  local op=$1 want=$2
  local -F deadline=$(( EPOCHREALTIME + CTL_SETTLE ))
  while :; do
    read_screen
    if SHOWN=$(prompt_text $SCREEN); then
      SEEN=1
      [[ $op == eq && $SHOWN == "$want" ]] && return 0
      [[ $op == ne && $SHOWN != "$want" ]] && return 0
    else
      SEEN=0 SHOWN=
    fi
    (( EPOCHREALTIME < deadline )) || return 1
    sleep 0.1
  done
}

# The last line of a screen that is not blank.
last_line() {
  local -a lines=(${(f)1})
  lines=(${lines:#[[:space:]]#})
  print -r -- ${lines[-1]:-}
}

# Wait until the screen stays the same for CTL_SETTLE seconds, for up to
# <limit> seconds. A program that has just ended can still draw, and a shell
# can lose keys that come then: right after Claude's /exit, the shell lost
# stage's Enter, and took the same keys once its screen was still.
wait_quiet() {
  local -i limit=$1
  local before
  local -F deadline=$(( EPOCHREALTIME + limit ))
  read_screen
  while :; do
    before=$SCREEN
    sleep $CTL_SETTLE
    read_screen
    [[ $SCREEN == "$before" ]] && return 0
    (( EPOCHREALTIME < deadline )) || return 1
  done
}

# Claude asks for a permission on the screen.
permission_prompt() { [[ $SCREEN == *"Do you want to proceed?"* ]]; }

# Why no key may go in before an act, or nothing when keys may go in.
held_why() {
  if permission_prompt; then
    print -r -- "a permission prompt is on the screen, and ctl never answers it"
  elif [[ $(row_field status) == blocked ]]; then
    print -r -- "a dialog waits for an answer (hc shows blocked), and ctl answers no dialog that it did not cause"
  fi
}

# After an act, a dialog can come up. ctl answers one whose text is in
# config.yaml's dialogs list. It fails the step on a permission prompt,
# whatever the list holds, and on any other dialog that holds Claude. It
# returns 0 when it answered a dialog, and 1 when there is none.
handle_dialog() {
  permission_prompt && fail "a permission prompt is on the screen, and ctl never answers it"
  answer_dialog && return 0
  [[ $(row_field status) == blocked ]] && fail "a dialog waits for an answer (hc shows blocked), and config.yaml's dialogs list does not hold its text"
  return 1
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
# exact text, at most once in a step. ctl waits CTL_DIALOG_WAIT seconds
# first, and answers only if the dialog is still there. It returns 0 when
# the caller must read the screen again: it answered the dialog, or the
# dialog went while it waited. It fails when there is no dialog to answer.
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
    sleep $CTL_DIALOG_WAIT
    read_screen
    [[ $SCREEN == *"$match"* ]] || return 0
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

# Text in Claude's prompt line is a person's draft, or Claude Code's
# greyed-out placeholder: a suggested prompt after a turn, or "Try ..." in a
# new session. hc read gives no colour, so one key tells them apart (hv's
# decision 4). A placeholder gives way to a typed /, and a draft keeps it.
# Backspace takes the / out again either way. ctl goes on after a
# placeholder, and refuses a draft. When the line does not change after the
# /, ctl presses nothing more: a Backspace then could take a character from
# a draft.
test_prompt() {
  local text=$1
  press /
  if ! prompt_is ne $text; then
    (( SEEN )) || fail "pressed / to test the text in the prompt line, '$text', and Claude's prompt left the screen; pressed nothing more"
    fail "pressed / to test the text in the prompt line, '$text', and the line did not change in ${CTL_SETTLE}s; pressed nothing more"
  fi
  if [[ $SHOWN == / ]]; then
    press backspace
    prompt_is ne / || fail "the text in the prompt line was a placeholder, '$text', but the / that tested it is not gone after Backspace"
    passed "the text in the prompt line was Claude Code's placeholder, not a draft: $text"
    return 0
  fi
  press backspace
  prompt_is eq $text || fail "the prompt line held a person's draft, '$text'; after / and Backspace it shows '$SHOWN'"
  refuse "the prompt line holds a person's draft: $text"
}

# Claude, with no dialog that holds it, and no draft in its prompt line.
# ready: idle or done. any: any status. A dry run presses no key, so it
# notes text in the prompt line and does not test it.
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
  st=$(row_field status)
  [[ $mode == ready && $st != (idle|done) ]] && refuse "Claude is ${st:-without a status}, not ready (--when idle waits)"
  text=$(prompt_text $SCREEN) || refuse "Claude's prompt is not on the screen"
  [[ -n $text ]] || return 0
  if (( DRY )); then
    passed "the prompt line holds text, and a real run tests it with one key first: $text"
    return 0
  fi
  test_prompt $text
}

need_shell() {
  local ag
  read_row || refuse "no live terminal $T"
  ag=$(row_field agent)
  (( ${CTL_SHELLS[(Ie)$ag]} )) || refuse "the program is ${ag:-unknown}, not a shell"
}

# Type a text into Claude's empty prompt by keys, then check that the prompt
# line shows it. Enter comes only after this check.
type_into_claude() {
  local text=$1
  can_type $text || refuse "$(cannot_type $text)"
  press $KEYS
  if ! prompt_is eq $text; then
    (( SEEN )) || fail "typed $text, but Claude's prompt is not on the screen; Enter not pressed"
    fail "typed $text, but the prompt shows '$SHOWN'; Enter not pressed"
  fi
}

# --- recipes -------------------------------------------------------------------

step_slash() {
  local cmd=/$1 shown
  local -i limit=$(step_limit slash) deadline turn0 turn
  can_type $cmd || refuse "$(cannot_type $cmd)"
  need_claude ready
  (( DRY )) && return 0
  type_into_claude $cmd
  turn0=$(jq -r '.turn // 0' <<<$PRESSED)
  press enter
  deadline=$(( EPOCHSECONDS + limit ))
  while :; do
    read_row || fail "the terminal is gone"
    read_screen
    handle_dialog && continue
    turn=$(row_field turn)
    if [[ $(row_field status) == working ]] || (( turn > turn0 )); then
      passed "Claude started a turn"
      return 0
    fi
    if shown=$(prompt_text $SCREEN); then
      if [[ $shown != *"$cmd"* ]]; then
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
  wait_quiet $limit || fail "the screen did not stay still for ${CTL_SETTLE}s within ${limit}s; pressed no key"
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
  local out line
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
    handle_dialog && continue
    if [[ $(row_field agent) == claude-code ]]; then
      if prompt_text $SCREEN >/dev/null; then
        passed "Claude runs, and its prompt is on the screen ($line)"
        return 0
      fi
      (( EPOCHSECONDS < deadline )) || fail "Claude runs, but its prompt is not on the screen after ${limit}s: a dialog that ctl does not know may wait there"
    else
      (( EPOCHSECONDS < deadline )) || fail "no Claude after ${limit}s"
    fi
    sleep 1
  done
}

step_message() {
  local text=$1 out
  need_claude any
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
    finish would "would $(jq -r '[.steps[] | .recipe + (if .arg == "" then "" elif .recipe == "slash" then " /" + .arg else " \u0027" + .arg + "\u0027" end)] | join(", then ")' <<<$JOB)"
  fi
done
STEP=
finish ok
