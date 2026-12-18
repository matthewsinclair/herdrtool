#!/usr/bin/env zsh
# herdrtool ctl's worker: the run on one terminal. lib/ctl.zsh starts one for
# each selected terminal, under xargs -P, with a JSON job as its one
# argument. The worker runs the job's steps in order, and stops at the first
# step that is refused or fails. Refused: a step's precondition does not
# hold, so the step did not act. (The test of text in the prompt line types
# one key, and takes it out again before a refusal.) Failed: the step acted,
# and its postcondition did not come in time. The worker writes one JSON
# result to the file that the job names, and exits 0.

emulate -R zsh
# No err_exit: each step checks what it runs, and the worker must write a
# result however a step ends. A zsh error can still end the worker before
# finish, so the EXIT trap below writes a failed result then.
setopt no_unset pipe_fail extended_glob
zmodload zsh/datetime

HERDRTOOL_HOME=${0:A:h:h}
source $HERDRTOOL_HOME/lib/common.zsh
source $HERDRTOOL_HOME/lib/ctl.zsh

# The job. A worker that cannot read it cannot write a result, and ctl shows
# that terminal as failed: its worker wrote no result.
JOB=$1
if ! job_fields=$(jq -r '[.terminal, .out, .team, .seat, (if .dry_run then "1" else "0" end),
    (.when // ""), (.timeout // "")] | join("\u001f")' <<<$JOB) ||
  ! DIALOGS=$(jq -c '.dialogs // []' <<<$JOB); then
  print -ru2 -- "$TOOL ctl: a worker cannot read its job: $JOB"
  exit 0
fi
IFS=$'\x1f' read -r T OUT TEAM SEAT DRY WHEN LIMIT_ALL <<<$job_fields
# hc's stderr for the last hc call, kept apart from its answer, which is JSON.
ERR=${OUT%.json}.err

# What the run knows now: its step, the passed steps, the terminal's hc ls
# line, its screen, hc's last answer, hc's answer to the last keys, the keys
# for a text, the prompt line that prompt_is read last (SEEN is 0 when there
# was none), and the options of the menu that read_menu read last, with the
# place of the selected one in AT.
STEP= ROW= SCREEN= ANSWER= PRESSED= WAIT_JOB= WAIT_FILE= SHOWN=
typeset -i SEEN=0 FINISHED=0 AT=0
typeset -a DONE KEYS ANSWERED MENU

# Write the result to OUT: write_result <result> [why]. The detail is each
# step that passed, then the reason, with its step.
write_result() {
  local result=$1 why=${2:-}
  local -a detail=($DONE)
  [[ -n $why ]] && detail+=("${STEP:+$STEP: }$why")
  ctl_row "$TEAM" "$SEAT" "$T" $result "$STEP" "${(j:; :)detail}" >$OUT
}

# Write the result and end the run: finish <result> [why].
finish() {
  FINISHED=1
  # The wait for Compacted can have ended already, and then kill fails.
  [[ -n $WAIT_JOB ]] && kill $WAIT_JOB 2>/dev/null
  write_result "$@"
  exit 0
}
refuse() { finish refused "$1"; }
fail() { finish failed "$1"; }
passed() { DONE+=("$STEP: $1"); }

# A zsh error ends the worker without finish. zsh runs this trap then, and
# not in a $(...): a TRAPEXIT function would run in each one.
trap '(( FINISHED )) || write_result failed "the worker stopped at a zsh error, which ctl prints above the results"; exit 0' EXIT

step_limit() { print -r -- ${LIMIT_ALL:-$CTL_RECIPE_LIMIT[$1]}; }

# --- what hc says --------------------------------------------------------------

# Run hc, with its answer in ANSWER: hc_run <hc args>. hc's stderr goes to
# the file ERR, so that a notice there cannot spoil the answer.
hc_run() { ANSWER=$($HC "$@" 2>$ERR); }

# hc's error message, from the file that holds its stderr (ERR by default):
# the message in hc's JSON error, else the text as it came.
hc_why() {
  local text msg
  text=$(<${1:-$ERR})
  # Text that is not JSON shows as it came, so jq's own error is not wanted.
  msg=$(jq -r '.error.message // empty' <<<$text 2>/dev/null)
  print -r -- ${msg:-${text:-no answer}}
}

# The terminal's line from hc ls, in ROW. It fails when hc's answer does not
# list the terminal. When hc fails, or its answer is not JSON, the step
# fails: a broken answer must not read as a terminal that has ended.
read_row() {
  hc_run ls --json || fail "hc ls: $(hc_why)"
  ROW=$(jq -c --arg t $T 'first(.terminals[] | select(.address == $t)) // empty' <<<$ANSWER) ||
    fail "hc ls: cannot read its answer"
  [[ -n $ROW ]]
}
row_field() { jq -r --arg k $1 '.[$k] // ""' <<<$ROW; }

# The terminal's screen, in SCREEN. An answer with no text fails the step.
read_screen() {
  hc_run read --json -- $T || fail "hc read: $(hc_why)"
  SCREEN=$(jq -er '.text | strings' <<<$ANSWER) || fail "hc read: cannot read its answer"
}

# Press keys, with hc's answer in PRESSED.
press() {
  hc_run keys --json -- $T "$@" || fail "hc keys $*: $(hc_why)"
  PRESSED=$ANSWER
}

# --- what the screen shows -----------------------------------------------------

# The place of Claude's prompt line among a screen's lines, in REPLY: the
# last line that starts with ❯ and whose line above starts with a rule of ─
# (the rule can end with the session's name). The patterns are byte
# sequences, so they work in any locale. REPLY is 0 when the screen shows no
# prompt line.
prompt_line() {
  local -a lines=("${(@f)1}")
  local -i i
  REPLY=0
  for (( i = 2; i <= $#lines; i++ )); do
    [[ $lines[i] == [[:space:]]#❯* && $lines[i-1] == [[:space:]]#(─)(─)##* ]] && REPLY=$i
  done
  return 0
}

# The text in Claude's prompt: what follows ❯ on its prompt line. Claude puts
# a no-break space after ❯; it counts as a space. It fails when the screen
# shows no prompt line.
prompt_text() {
  local -a lines=("${(@f)1}")
  local text
  prompt_line $1
  (( REPLY )) || return 1
  text=${lines[REPLY]#*❯}
  text=${text//$'\xc2\xa0'/ }
  text=${text##[[:space:]]#}
  print -r -- ${text%%[[:space:]]#}
}

# The menu of a dialog on the screen: the options below the last line that
# holds the dialog's text, in MENU, and the place of the selected one in AT.
# read_menu <text>. Claude marks the selected option with ❯, and puts two
# spaces in place of ❯ and its space on each other option. So the options
# are the selected one and the lines next to it that start with its indent
# and two spaces. Claude's prompt line above a dialog starts with ❯ too, so
# ctl looks only below the dialog's text. And it takes the text only below
# the prompt line: text above it is on the screen, not in a dialog. It fails
# when there is no such menu.
read_menu() {
  local want=$1 indent line
  local -a lines
  local -i i top=0 sel=0 first last
  lines=("${(@f)${SCREEN//$'\xc2\xa0'/ }}")
  for (( i = 1; i <= $#lines; i++ )); do
    [[ $lines[i] == *"$want"* ]] && top=$i
  done
  (( top )) || return 1
  prompt_line $SCREEN
  (( REPLY < top )) || return 1
  for (( i = top + 1; i <= $#lines; i++ )); do
    if [[ $lines[i] == [[:space:]]#❯[[:space:]]* ]]; then
      sel=$i
      break
    fi
  done
  (( sel )) || return 1
  indent=${lines[sel]%%❯*}
  first=$sel last=$sel
  while (( first - 1 > top )) && [[ $lines[first-1] == "$indent  "[^[:space:]]* ]]; do
    first=$(( first - 1 ))
  done
  while (( last < $#lines )) && [[ $lines[last+1] == "$indent  "[^[:space:]]* ]]; do
    last=$(( last + 1 ))
  done
  MENU=()
  for (( i = first; i <= last; i++ )); do
    if (( i == sel )); then
      line=${lines[i]#*❯}
      line=${line##[[:space:]]#}
    else
      line=${lines[i]#"$indent  "}
    fi
    MENU+=("${line%%[[:space:]]#}")
  done
  AT=$(( sel - first + 1 ))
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
# <limit> seconds, with the screen in SCREEN. A still screen does not show
# that a shell reads keys: see shell_reads.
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
# exact text, at most once in a step. An entry presses its keys, or chooses
# an option of the dialog's menu by its text (choose_option). ctl waits
# CTL_DIALOG_WAIT seconds first, and answers only if the dialog is still
# there. It returns 0 when the caller must read the screen again: it
# answered the dialog, or the dialog went while it waited. It fails when
# there is no dialog to answer.
answer_dialog() {
  local -i i n
  local text glob name
  local -a keys
  n=$(jq length <<<$DIALOGS)
  for (( i = 0; i < n; i++ )); do
    (( ${ANSWERED[(Ie)$i]} )) && continue
    text=$(jq -r --argjson i $i '.[$i].match // ""' <<<$DIALOGS)
    glob=$(jq -r --argjson i $i '.[$i].choose // ""' <<<$DIALOGS)
    keys=(${(f)"$(jq -r --argjson i $i '.[$i].keys // [] | .[]' <<<$DIALOGS)"})
    [[ -n $glob ]] || (( $#keys )) || continue
    dialog_shows "$text" "$glob" || continue
    name=$(jq -r --argjson i $i '.[$i].name // ""' <<<$DIALOGS)
    sleep $CTL_DIALOG_WAIT
    read_screen
    dialog_shows "$text" "$glob" || return 0
    ANSWERED+=$i
    if [[ -n $glob ]]; then
      choose_option "$text" "$glob" "${name:-$text}"
    else
      press $keys
      passed "answered the dialog ${name:-$text}"
    fi
    return 0
  done
  return 1
}

# The screen shows the dialog of an entry: dialog_shows <text> <glob>. The
# screen holds its text, and for an entry that chooses, read_menu also finds
# a menu below that text.
dialog_shows() {
  [[ -n $1 && $SCREEN == *"$1"* ]] || return 1
  [[ -z $2 ]] || read_menu "$1"
}

# Choose the one option of a dialog's menu that a glob matches:
# choose_option <text> <glob> <name>, after read_menu has read the menu.
# ctl presses up or down one key at a time, reads the menu after each key,
# and presses Enter only when that option is selected. When no option
# matches, or more than one, the step fails, and no key goes to the menu.
# When the selection does not move after a key, the step fails, and no more
# keys go in.
choose_option() {
  local text=$1 glob=$2 name=$3 want key
  local -a hits
  local -i presses=0 to
  hits=(${(M)MENU:#${~glob}})
  (( $#hits )) || fail "the dialog $name has no option that matches '$glob' (${(j:, :)MENU}); pressed nothing on it"
  (( $#hits == 1 )) || fail "more than one option of the dialog $name matches '$glob' (${(j:, :)hits}); pressed nothing on it"
  want=$hits[1]
  while [[ $MENU[AT] != "$want" ]]; do
    to=${MENU[(ie)$want]}
    (( to <= $#MENU )) || fail "the dialog $name no longer shows '$want'; pressed nothing more"
    (( presses < $#MENU )) || fail "pressed up or down $presses times, and '$want' is not selected; pressed nothing more"
    if (( to > AT )); then key=down; else key=up; fi
    press $key
    presses=$(( presses + 1 ))
    menu_moved "$text" $key
  done
  press enter
  passed "answered the dialog $name: chose $want"
}

# Read the screen after a key on a menu until its selection moves, for up to
# CTL_SETTLE seconds: menu_moved <text> <key>. It fails the step when the
# selection has not moved in time, or the menu has left the screen.
menu_moved() {
  local text=$1 key=$2 why
  local -i before=$AT
  local -F deadline=$(( EPOCHREALTIME + CTL_SETTLE ))
  while :; do
    read_screen
    if read_menu "$text"; then
      (( AT != before )) && return 0
      why="the selection did not move"
    else
      why="the menu is not on the screen"
    fi
    (( EPOCHREALTIME < deadline )) || fail "pressed $key, and $why in ${CTL_SETTLE}s; pressed nothing more"
    sleep 0.1
  done
}

# --- preconditions -------------------------------------------------------------

# Wait until Claude is ready, or the terminal runs another program, for up to
# the limit. A dialog holds Claude until a person answers it. hc wait waits
# for the next time that Claude stops working: on a Claude that does not
# work, it waits its full timeout, and exits 0 with the reason timeout. So
# the status comes first, and each hc wait is at most CTL_WAIT_STEP seconds,
# with the status read again after it. A stop can come just before hc wait
# starts, an answer to a dialog need not end hc wait, and a message to ctl's
# caller ends it too.
wait_idle() {
  local -i limit=${LIMIT_ALL:-$CTL_IDLE_LIMIT} deadline left
  local st
  deadline=$(( EPOCHSECONDS + limit ))
  while :; do
    read_row || refuse "no live terminal $T"
    [[ $(row_field agent) == $CTL_CLAUDE ]] || return 0
    st=$(row_field status)
    [[ $st == (idle|done) ]] && return 0
    left=$(( deadline - EPOCHSECONDS ))
    (( left > 0 )) || refuse "Claude is not ready after ${limit}s: hc shows ${st:-no status} (--when idle)"
    hc_run wait --json --timeout $(( left < CTL_WAIT_STEP ? left : CTL_WAIT_STEP )) -- $T ||
      refuse "hc wait: $(hc_why)"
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
    if [[ $(row_field agent) == $CTL_CLAUDE ]]; then
      if (( DRY )); then [[ $mode == ready ]] && mode=any; else wait_idle; fi
    fi
  fi
  read_row || refuse "no live terminal $T"
  [[ $(row_field agent) == $CTL_CLAUDE ]] || refuse "the program is $(row_field agent), not Claude"
  read_screen
  why=$(held_why)
  [[ -z $why ]] || refuse "$why"
  st=$(row_field status)
  if [[ $mode == ready && $st != (idle|done) ]]; then
    # With --when idle, the status changed after wait_idle read it.
    [[ $WHEN == idle ]] && refuse "Claude is ${st:-without a status}, not ready"
    refuse "Claude is ${st:-without a status}, not ready (--when idle waits)"
  fi
  text=$(prompt_text $SCREEN) || refuse "Claude's prompt is not on the screen"
  [[ -n $text ]] || return 0
  if (( DRY )); then
    passed "the prompt line holds text, and a real run tests it with one key first: $text"
    return 0
  fi
  test_prompt "$text"
}

need_shell() {
  local ag
  read_row || refuse "no live terminal $T"
  ag=$(row_field agent)
  is_shell "$ag" || refuse "the program is ${ag:-unknown}, not a shell"
}

# The program that hc names now is a shell. stage checks it after each
# Ctrl+L: another program fails the step, and no other key goes in.
still_shell() {
  local ag
  read_row || fail "the terminal is gone; pressed only Ctrl+L"
  ag=$(row_field agent)
  is_shell "$ag" || fail "the program is ${ag:-unknown} now, not a shell; pressed only Ctrl+L"
}

# The whole seconds left before a deadline, at least 1.
secs_left() {
  local -i left=$(( $1 - EPOCHREALTIME ))
  print -r -- $(( left > 0 ? left : 1 ))
}

# Wait until the shell reads keys, for up to <limit> seconds, in a terminal
# where need_shell has just found a shell. hc names the shell as soon as the
# program before it ends, and the shell can draw its prompt seconds later:
# after Claude's /exit, up to 2.3 s later in the live run. Until then, the
# terminal echoes each key, and the key can be lost, or go to a program that
# starts there. Ctrl+L tells the two apart, and it changes nothing that
# matters in either. The terminal echoes it as ^L. A shell's line editor
# clears the screen, and draws its prompt again. So the shell reads keys
# when the screen is still after a Ctrl+L, and shows no ^L. A screen that
# shows ^L from before only takes one more Ctrl+L. The next Ctrl+L goes in
# only while hc names a shell.
shell_reads() {
  local -i limit=$1
  local -F deadline=$(( EPOCHREALTIME + limit ))
  while :; do
    press ctrl+l
    wait_quiet "$(secs_left $deadline)" ||
      fail "the screen did not stay still for ${CTL_SETTLE}s after Ctrl+L within ${limit}s; pressed only Ctrl+L"
    [[ $SCREEN == *'^L'* ]] || return 0
    (( EPOCHREALTIME < deadline )) ||
      fail "the screen still shows ^L after ${limit}s of Ctrl+L, so the shell does not read keys; pressed only Ctrl+L"
    still_shell
  done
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
# returns while /compact runs. hc wait --output starts before the Enter, but
# it can begin to watch after the line came, and it is for programs, not
# agents. So a screen that shows a new Compacted line also passes. The wait
# writes its answer and its stderr to files beside the result.
step_compact() {
  local reason out seen_before=0
  local -i limit=$(step_limit compact) deadline left
  need_claude ready
  (( DRY )) && return 0
  [[ $SCREEN == *Compacted* ]] && seen_before=1
  WAIT_FILE=${OUT%.json}.wait
  type_into_claude /compact
  deadline=$(( EPOCHSECONDS + limit ))
  $HC wait --json --output Compacted --timeout $limit -- $T >$WAIT_FILE 2>$WAIT_FILE.err &
  WAIT_JOB=$!
  press enter
  while :; do
    wait $WAIT_JOB
    WAIT_JOB=
    out=$(<$WAIT_FILE)
    # A wait that failed has no answer. Its stderr says why, below.
    reason=$(jq -r '.reason // ""' <<<$out) || reason=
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
      $HC wait --json --output Compacted --timeout $left -- $T >$WAIT_FILE 2>$WAIT_FILE.err &
      WAIT_JOB=$!
      continue
    fi
    fail "no Compacted line (hc wait: ${reason:-$(hc_why $WAIT_FILE.err)})"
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
    if [[ $ag != $CTL_CLAUDE ]]; then
      passed "Claude stopped; ${ag:-no program} runs now"
      return 0
    fi
    (( EPOCHSECONDS < deadline )) || fail "Claude still runs after ${limit}s"
    sleep 2
  done
}

step_stage() {
  local line=$1
  local -i limit=$(step_limit stage) deadline
  local -a line_keys
  need_shell
  (( ${CTL_STAGE_SHELLS[(Ie)$(row_field agent)]} )) ||
    refuse "the shell is $(row_field agent), and stage needs one whose Ctrl+L clears the screen: ${(j:, :)CTL_STAGE_SHELLS}"
  can_type $line || refuse "$(cannot_type $line)"
  line_keys=($KEYS)
  (( DRY )) && return 0
  shell_reads $limit
  still_shell
  # Ctrl+E then Ctrl+U takes out any text in the shell's line: Ctrl+U alone
  # keeps the text after the cursor in bash and fish.
  press ctrl+e ctrl+u
  press $line_keys
  deadline=$(( EPOCHSECONDS + limit ))
  while :; do
    read_screen
    if [[ $(last_line $SCREEN) == *"$line"* ]]; then
      hc_run label --json -- $T "$CTL_STAGED=1" "$CTL_LINE=$line" ||
        fail "the line is on the screen, but hc label failed: $(hc_why)"
      passed "staged '$line'"
      return 0
    fi
    (( EPOCHSECONDS < deadline )) || fail "the line is not on the screen after ${limit}s"
    sleep 1
  done
}

step_start() {
  local labels line
  local -i limit=$(step_limit start) deadline
  need_shell
  hc_run get --json -- $T || refuse "hc get: $(hc_why)"
  labels=$(jq -c '.labels // {}' <<<$ANSWER) || refuse "hc get: cannot read its answer"
  [[ $(jq -r --arg k $CTL_STAGED '.[$k] // ""' <<<$labels) == 1 ]] || refuse "ctl stage typed no line here"
  line=$(jq -r --arg k $CTL_LINE '.[$k] // ""' <<<$labels)
  read_screen
  [[ $(last_line $SCREEN) == *"$line"* ]] || refuse "the line that stage typed, '$line', is not on the screen now"
  (( DRY )) && return 0
  press enter
  hc_run label --json -- $T "$CTL_STAGED=" "$CTL_LINE=" ||
    passed "Enter pressed, but hc label left the stage labels on: $(hc_why)"
  deadline=$(( EPOCHSECONDS + limit ))
  while :; do
    read_row || fail "the terminal is gone"
    read_screen
    handle_dialog && continue
    if [[ $(row_field agent) == $CTL_CLAUDE ]]; then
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
  local text=$1
  need_claude any
  (( DRY )) && return 0
  hc_run send --json -- $T "$text" || fail "hc send: $(hc_why)"
  # hc delivered the text. An answer that jq cannot read loses only the note
  # that Claude works on it, and jq's error shows on stderr.
  if [[ $(jq -r '.started // false' <<<$ANSWER) == true ]]; then
    passed "delivered, and Claude works on it"
  else
    passed delivered
  fi
}

# --- the run -------------------------------------------------------------------

typeset -i n i
n=$(jq '.steps | length' <<<$JOB)
for (( i = 0; i < n; i++ )); do
  recipe=$(jq -r --argjson i $i '.steps[$i].recipe' <<<$JOB)
  arg=$(jq -r --argjson i $i '.steps[$i].arg' <<<$JOB)
  ANSWERED=()
  case $recipe in
    slash)   STEP="slash /$arg"; step_slash "$arg" ;;
    compact) STEP=compact; step_compact ;;
    exit)    STEP=exit; step_exit ;;
    stage)   STEP=stage; step_stage "$arg" ;;
    start)   STEP=start; step_start ;;
    message) STEP=message; step_message "$arg" ;;
    *)       STEP=$recipe; fail "no such recipe" ;;
  esac
  if (( DRY )); then
    STEP=
    finish would "would $(jq -r '[.steps[] | .recipe + (if .arg == "" then "" elif .recipe == "slash" then " /" + .arg else " \u0027" + .arg + "\u0027" end)] | join(", then ")' <<<$JOB)"
  fi
done
STEP=
finish ok
