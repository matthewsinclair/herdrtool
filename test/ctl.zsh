# herdrtool's tests for ctl. test/run.zsh sources this file: it gives
# $HERDRTOOL, $TMP, the check helpers, and the stand-in for hc with its term
# helper. demo writes a fresh set of stand-in terminals for each group.

# The caller's own terminal, so that no test depends on where it runs.
export HC_TERMINAL_ID=t0

# A config of its own: roles vc, cc and dc; one project; an exclude glob; and
# one dialog that ctl may answer.
C=$TMP/ctl
mkdir -p $C/prj/Demo/.herdrtool $C/spaces
export HERDRTOOL_CONFIG=$C/config.yaml HERDRTOOL_SPACES=$C/spaces
cat >$HERDRTOOL_CONFIG <<EOF
roles_cmd: printf 'vc\ncc\ndc\n'
roots: [$C/prj]
exclude: ['estate*']
dialogs:
  - name: remote control
    match: Connect this session to Remote Control?
    keys: [enter]
EOF
print -r -- 'space: devel/demo' >$C/prj/Demo/.herdrtool/dft.herdrtool
print -r -- $'space: me@box\nmachine: box\nroles_cmd: ""\ntabs: [box-sysadm]' >$C/spaces/box.herdrtool

# Claude at the seats vc, cc, dc and ic of devel/demo (ic is not a role in the
# config), a shell, an excluded place, another machine, and the caller's own.
demo() {
  rm -f $STUB_HC/terms/*.json(N) $STUB_HC/calls
  term t1 '{"where": "devel/demo / vc"}'
  term t2 '{"where": "devel/demo / cc", "status": "done"}'
  term t3 '{"where": "devel/demo / dc", "status": "working"}'
  term t4 '{"where": "devel/demo / ic"}'
  term t5 '{"where": "devel/demo / sh", "agent": "zsh", "status": null, "mode": "shell"}'
  term t6 '{"where": "estate / estate-x"}'
  term box/t7 '{"where": "me@box / box-sysadm"}'
  term t0 '{"where": "devel/demo / 1"}'
}
# The terminals in a table, in its order.
terms_of() { awk 'NR > 1 {print $3}' | paste -sd ' ' -; }
# What ctl did to a terminal: each hc keys, send or label call that names it.
acts() {
  [[ -f $STUB_HC/calls ]] || return 0
  jq -r --arg t $1 'select(.[0] | test("^(keys|send|label)$")) | select(index($t)) |
    .[0] + " " + (.[index($t) + 1:] | join(" "))' $STUB_HC/calls | paste -sd '|' -
}
# The last line on a stand-in terminal's screen.
screen_end() { $HERDRTOOL_HC read $1 | jq -r .text | tail -1; }
# What a stand-in terminal's prompt holds as typed input.
input_of() { jq -r .input $STUB_HC/terms/${1//\//+}.json; }
# The keys that a stand-in shell lost before it read keys, each name once.
lost_of() { jq -r '.lost // [] | unique | join(" ")' $STUB_HC/terms/${1//\//+}.json; }
# Each plain hc wait (a wait for Claude to stop, not for output) that names a terminal.
plain_waits() {
  [[ -f $STUB_HC/calls ]] || return 0
  jq -r --arg t $1 'select(.[0] == "wait" and index($t) and (index("--output") | not)) | join(" ")' \
    $STUB_HC/calls | paste -sd '|' -
}
# A run's JSON lines as "<terminal> <result>", joined.
results() { jq -r '.terminal + " " + .result' | paste -sd '|' -; }

# --- the verb ----------------------------------------------------------------

$HERDRTOOL ctl >/dev/null 2>&1
check "ctl: with no recipe, a usage error" 2 $?
check "control is the long name of ctl" "$($HERDRTOOL ctl --help)" "$($HERDRTOOL control --help)"
$HERDRTOOL ctl compact exit >/dev/null 2>&1
check "ctl: two recipes need then between them" 2 $?
$HERDRTOOL ctl ls then compact >/dev/null 2>&1
check "ctl: ls stands alone" 2 $?
$HERDRTOOL ctl dance >/dev/null 2>&1
check "ctl: an unknown recipe is a usage error" 2 $?
$HERDRTOOL ctl message '' >/dev/null 2>&1
check "ctl: an empty word after a recipe is a usage error" 2 $?

# --- the selection -------------------------------------------------------------

demo
check "ls: the Claude terminals here, less the excluded and the caller's own" "t2 t3 t4 t1" "$($HERDRTOOL ctl ls | terms_of)"
check "ls --agent any: the shell too" "t2 t3 t4 t5 t1" "$($HERDRTOOL ctl ls --agent any | terms_of)"
check "ls --machine: that machine's terminals" "box/t7" "$($HERDRTOOL ctl ls --machine box | terms_of)"
check "ls --where: a zsh glob on the place" "t2" "$($HERDRTOOL ctl ls --where 'devel/demo / c*' | terms_of)"
check "ls --role: a seat that the config lists as a role" "t1" "$($HERDRTOOL ctl ls --role vc | terms_of)"
check "ls --role: a seat that the config does not list is left out" "" "$($HERDRTOOL ctl ls --role ic | terms_of)"
check "--seat: a project's name finds its team through its config" "t1" "$($HERDRTOOL ctl ls --seat demo/vc | terms_of)"
check "--seat: a Herdr space's name finds the team too" "t1" "$($HERDRTOOL ctl ls --seat devel/demo/vc | terms_of)"
got=$($HERDRTOOL ctl ls --seat demo/ic 2>&1 >/dev/null); rc=$?
check "--seat: a seat that is not a role is refused" "herdrtool ctl: devel/demo ic: ic is not a role in the config of devel/demo, exit 1" "$got, exit $rc"
got=$($HERDRTOOL ctl ls --terminal t6 2>&1 >/dev/null)
check "--terminal: an excluded place is refused" "herdrtool ctl: estate estate-x t6: the exclude glob estate* leaves it out" "$got"
got=$($HERDRTOOL ctl ls --terminal t0 2>&1 >/dev/null)
check "--terminal: the caller's own terminal is refused" "herdrtool ctl: devel/demo 1 t0: it is the caller's own terminal" "$got"
print -r -- $'# a comment\n\ndevel/demo / c*' >$C/exclude
check "--exclude-file: its globs leave places out" "t3 t4 t1" "$($HERDRTOOL ctl ls --exclude-file $C/exclude | terms_of)"
check "--json: one object a line" "t2 t3 t4 t1" "$($HERDRTOOL ctl ls --json | jq -r .terminal | paste -sd ' ' -)"
got=$($HERDRTOOL ctl ls --seat /vc,demo/ 2>&1 >/dev/null); rc=$?
check "--seat: a seat with no team or no seat name is refused" \
  "herdrtool ctl: /vc: write a seat as <team>/<seat>, not /vc|herdrtool ctl: demo/: write a seat as <team>/<seat>, not demo/, exit 1" \
  "$(paste -sd '|' - <<<$got), exit $rc"
$HERDRTOOL ctl ls --exclude-file $C/no-such-file >/dev/null 2>&1
check "--exclude-file: a file that cannot be read is a usage error, so ctl takes no terminal" 2 $?
$HERDRTOOL ctl ls --where 'nowhere*' >/dev/null 2>&1
check "ls: no terminal matches, exit 0" 0 $?
got=$($HERDRTOOL ctl compact --where 'nowhere*' 2>&1); rc=$?
check "an act that matches no terminal: it says so, exit 1" "herdrtool ctl: no terminal matches the selection, exit 1" "$got, exit $rc"

# --- compact -------------------------------------------------------------------

demo
out=$($HERDRTOOL ctl compact --terminal t1 --timeout 5 --json); rc=$?
check "compact: passes on the Compacted line, exit 0" "ok, exit 0" "$(jq -r .result <<<$out), exit $rc"
check "compact: types /compact, then Enter" "keys / c o m p a c t|keys enter" "$(acts t1)"
out=$($HERDRTOOL ctl compact --terminal t3 --timeout 5 --json); rc=$?
check "compact: a working Claude is refused, exit 1" "refused, exit 1" "$(jq -r .result <<<$out), exit $rc"
check "compact: no key goes into a working Claude" "" "$(acts t3)"
term t3 '{"where": "devel/demo / dc", "status": "working", "finish_on_wait": true}'
out=$($HERDRTOOL ctl compact --terminal t3 --when idle --timeout 5 --json)
check "compact --when idle: waits for Claude, then compacts" "ok" "$(jq -r .result <<<$out)"
check "compact --when idle: a working Claude gets a wait for its stop" yes "$([[ -n $(plain_waits t3) ]] && print yes)"
# hc wait waits for the next stop, so on a ready Claude it waits its full timeout.
out=$($HERDRTOOL ctl compact --terminal t2 --when idle --timeout 5 --json)
check "compact --when idle: a ready Claude goes on at once, with no wait for a stop" \
  "ok|" "$(jq -r .result <<<$out)|$(plain_waits t2)"
term t3 '{"where": "devel/demo / dc", "status": "working"}'
rm -f $STUB_HC/calls
out=$($HERDRTOOL ctl compact --terminal t3 --when idle --timeout 1 --json)
check "compact --when idle: a Claude that still works at the limit is refused, and gets no key" \
  "refused: compact: Claude is not ready after 1s: hc shows working (--when idle)|" \
  "$(jq -r '.result + ": " + .detail' <<<$out)|$(acts t3)"
term t3 '{"where": "devel/demo / dc", "status": "blocked"}'
out=$($HERDRTOOL ctl exit --terminal t3 --when idle --timeout 1 --json)
check "--when idle: a dialog holds Claude until the limit, and then ctl refuses it, with no key" \
  "refused: exit: Claude is not ready after 1s: hc shows blocked (--when idle)|" \
  "$(jq -r '.result + ": " + .detail' <<<$out)|$(acts t3)"
term t1 '{"where": "devel/demo / vc", "message_once": true}'
out=$($HERDRTOOL ctl compact --terminal t1 --timeout 5 --json); rc=$?
check "compact: a wait that a message ends does not fail it" "ok" "$(jq -r .result <<<$out)"

# --- safety --------------------------------------------------------------------

# Each of these shows Claude's prompt line, so the permission check alone refuses it.
demo
term t1 '{"where": "devel/demo / vc", "status": "blocked"}'
term t2 '{"where": "devel/demo / cc", "lines": ["Bash command", "Do you want to proceed?"]}'
out=$($HERDRTOOL ctl exit --terminal t1,t2 --json)
check "hc shows blocked: refused" \
  "refused: exit: a dialog waits for an answer (hc shows blocked), and ctl answers no dialog that it did not cause" \
  "$(jq -r 'select(.terminal == "t1") | .result + ": " + .detail' <<<$out)"
check "a permission prompt on the screen: refused" \
  "refused: exit: a permission prompt is on the screen, and ctl never answers it" \
  "$(jq -r 'select(.terminal == "t2") | .result + ": " + .detail' <<<$out)"
check "a permission prompt: no key goes in" "" "$(acts t1)$(acts t2)"
# Here the prompt shows in place of Claude's prompt line, as it does in Claude.
term t3 '{"where": "devel/demo / dc", "status": "blocked", "dialog": "Bash command\nDo you want to proceed?\n❯ 1. Yes\n  2. No"}'
out=$($HERDRTOOL ctl message hello --terminal t3 --json)
check "message: refused at a permission prompt too, and nothing is sent" "refused:" "$(jq -r .result <<<$out):$(acts t3)"

demo
out=$($HERDRTOOL ctl stage 'echo hi' --terminal t2 --json)
check "stage: never types a line into a running Claude" "refused:" "$(jq -r .result <<<$out):$(acts t2)"
out=$($HERDRTOOL ctl exit --terminal t5 --json)
check "exit: never types /exit into a shell" "refused:" "$(jq -r .result <<<$out):$(acts t5)"
term t4 '{"where": "devel/demo / ic", "deaf": true}'
out=$($HERDRTOOL ctl compact --terminal t4 --timeout 5 --json)
check "the prompt does not show what ctl typed: it fails, and presses no Enter" \
  "failed|keys / c o m p a c t" "$(jq -r .result <<<$out)|$(acts t4)"

# Text in the prompt line is a person's draft, or Claude Code's greyed-out
# placeholder. ctl tells them apart with one key, /, and Backspace takes it out.
demo
term t1 '{"where": "devel/demo / vc", "input": "half a thought"}'
out=$($HERDRTOOL ctl slash in-session --terminal t1 --json)
check "a draft in the prompt line: refused, and it says why" \
  "refused: slash /in-session: the prompt line holds a person's draft: half a thought" "$(jq -r '.result + ": " + .detail' <<<$out)"
check "a draft: the test key goes in and comes out again, and nothing more" "keys /|keys backspace" "$(acts t1)"
check "a draft: the prompt line holds what the person left there" "half a thought" "$(input_of t1)"
term t2 '{"where": "devel/demo / cc", "placeholder": "carry on"}'
out=$($HERDRTOOL ctl compact --terminal t2 --timeout 5 --json)
# hc wait can miss a line that came before it watched; the screen then passes compact.
check "a placeholder in the prompt line: the test passes, and compact goes on" \
  "ok: compact: the text in the prompt line was Claude Code's placeholder, not a draft: carry on; compact: Compacted" \
  "$(jq -r '.result + ": " + (.detail | sub(" \\(on the screen\\)$"; ""))' <<<$out)"
check "a placeholder: /, Backspace, then the command" "keys /|keys backspace|keys / c o m p a c t|keys enter" "$(acts t2)"
term t3 '{"where": "devel/demo / dc", "input": "half a thought"}'
out=$($HERDRTOOL ctl message hello --terminal t3 --json)
check "message: a draft in the prompt line is refused too, and nothing is sent" \
  "refused|keys /|keys backspace|half a thought" "$(jq -r .result <<<$out)|$(acts t3)|$(input_of t3)"
term t4 '{"where": "devel/demo / ic", "input": "half a thought", "deaf": true}'
out=$($HERDRTOOL ctl compact --terminal t4 --json)
check "the test key does not show: it fails, and presses no Backspace" "failed|keys /" "$(jq -r .result <<<$out)|$(acts t4)"
demo
term t1 '{"where": "devel/demo / vc", "placeholder": "carry on"}'
out=$($HERDRTOOL ctl compact --terminal t1 --dry-run --json)
check "--dry-run: text in the prompt line is noted, and no key goes in" \
  "would: compact: the prompt line holds text, and a real run tests it with one key first: carry on; would compact|" \
  "$(jq -r '.result + ": " + .detail' <<<$out)|$(acts t1)"

# --- slash ---------------------------------------------------------------------

demo
out=$($HERDRTOOL ctl slash in-session --terminal t2 --json)
check "slash: Claude takes it" "ok" "$(jq -r .result <<<$out)"
check "slash: types /<cmd> by keys, then Enter" "keys / i n - s e s s i o n|keys enter" "$(acts t2)"
out=$($HERDRTOOL ctl slash in_session --terminal t1 --json)
check "slash: a character hc keys cannot type is refused before any key" "refused:" "$(jq -r .result <<<$out):$(acts t1)"
out=$($HERDRTOOL ctl slash rc --terminal t1 --json)
check "slash: a dialog that config.yaml lists is answered" \
  "ok: slash /rc: answered the dialog remote control; slash /rc: Claude took it" "$(jq -r '.result + ": " + .detail' <<<$out)"
demo
yq 'del(.dialogs)' $HERDRTOOL_CONFIG >$C/no-dialogs.yaml
out=$(HERDRTOOL_CONFIG=$C/no-dialogs.yaml $HERDRTOOL ctl slash rc --terminal t1 --timeout 1 --json)
check "slash: a dialog that config.yaml does not list is left alone, and the step fails" \
  "failed|keys / r c|keys enter" "$(jq -r .result <<<$out)|$(acts t1)"

# --- exit, stage and start -----------------------------------------------------

demo
out=$($HERDRTOOL ctl exit then stage 'intent claude start {role}' --terminal t1 --json)
check "exit then stage: Claude stops, and the start line waits in the shell" "ok" "$(jq -r .result <<<$out)"
check "exit, then stage: the keys, then the labels for start" \
  "keys escape|keys / e x i t|keys enter|keys ctrl+l|keys ctrl+e ctrl+u|keys i n t e n t space c l a u d e space s t a r t space v c|label herdrtool.staged=1 herdrtool.line=intent claude start vc" \
  "$(acts t1)"
check "stage: the line is on the screen, not run" "% intent claude start vc" "$(screen_end t1)"
rm -f $STUB_HC/calls
out=$($HERDRTOOL ctl start --json)
check "start: takes the shell that stage left, and Claude runs" "t1 ok" "$(results <<<$out)"
check "start: Enter, then the stage labels come off" "keys enter|label herdrtool.staged= herdrtool.line=" "$(acts t1)"
out=$($HERDRTOOL ctl start --terminal t5 --json)
check "start: a shell with no line from stage is refused" "refused:" "$(jq -r .result <<<$out):$(acts t5)"
out=$($HERDRTOOL ctl stage 'intent claude start {role}' --terminal t5 --json)
check "stage {role}: a seat that is not a role is refused before any key" "refused:" "$(jq -r .result <<<$out):$(acts t5)"
out=$($HERDRTOOL ctl stage 'echo a\c' --dry-run --json); rc=$?
check "stage: a line with a backslash takes the shells, and is quoted whole" \
  "t5 would: would stage 'echo a\c', exit 0" "$(jq -r '.terminal + " " + .result + ": " + .detail' <<<$out), exit $rc"

# After /exit, hc names the shell at once, and the shell reads keys only
# some seconds later. Until then, the terminal echoes a key and loses it.
demo
term t1 '{"where": "devel/demo / vc", "exit_wake": 3}'
out=$($HERDRTOOL ctl exit then stage 'intent claude start {role}' --terminal t1 --json)
check "stage: after /exit, the line goes in once the shell reads keys" \
  "ok|intent claude start vc" "$(jq -r .result <<<$out)|$(input_of t1)"
check "stage: the shell lost no key but Ctrl+L" "ctrl+l" "$(lost_of t1)"
out=$($HERDRTOOL ctl start --terminal t1 --json)
check "start: then takes that line, and Claude runs" "t1 ok" "$(results <<<$out)"
demo
term t1 '{"where": "devel/demo / vc", "exit_wake": 3, "respawn": "claude"}'
out=$($HERDRTOOL ctl exit then stage 'intent claude start {role}' --terminal t1 --json)
check "stage: a program that starts before the shell reads keys fails the step" \
  "failed: exit: Claude stopped; zsh runs now; stage: the program is claude-code now, not a shell; pressed only Ctrl+L" \
  "$(jq -r '.result + ": " + .detail' <<<$out)"
check "stage: that program gets no key but Ctrl+L, and no label goes on" \
  "keys ctrl+l|" "$(acts t1 | tr '|' '\n' | sed '1,/^keys enter$/d' | sort -u | paste -sd '|' -)|$(input_of t1)"
# stage learns from Ctrl+L that a shell reads keys, so it takes only a shell
# whose Ctrl+L clears the screen.
term t9 '{"where": "devel/demo / d9", "agent": "dash", "status": null, "mode": "shell"}'
out=$($HERDRTOOL ctl stage 'echo hi' --terminal t9 --json)
check "stage: a shell whose Ctrl+L does not clear the screen is refused before any key" \
  "refused: stage: the shell is dash, and stage needs one whose Ctrl+L clears the screen: zsh, bash, fish, tcsh, nu|" \
  "$(jq -r '.result + ": " + .detail' <<<$out)|$(acts t9)"
# hc can name no program for a terminal.
term t9 '{"where": "devel/demo / d9", "agent": null, "status": null, "mode": "shell"}'
out=$($HERDRTOOL ctl stage 'echo hi' --terminal t9 --json 2>$TMP/ctl.err)
check "stage: a terminal with no program is refused, with no zsh error" \
  "refused: stage: the program is unknown, not a shell|" "$(jq -r '.result + ": " + .detail' <<<$out)|$(<$TMP/ctl.err)"
got=$($HERDRTOOL ctl stage 'echo hi' --dry-run --json 2>&1 >/dev/null)
check "stage: the selection leaves out a terminal with no program, with no zsh error" "" "$got"

# hc can put a notice on stderr and exit 0. This stand-in for hc drops
# Enter, so Claude stays. After that, each call puts a notice on stderr,
# and with WRAP_MODE=garbled, hc ls answers with text that is not JSON.
WRAP=$TMP/hc-wrap
cat >$WRAP <<EOF
#!/usr/bin/env zsh
if [[ \$1 == keys && \${@[-1]} == enter ]]; then
  touch $TMP/hc-wrap.on
  print -r -- '{"status":"idle","turn":1}'
  exit 0
fi
if [[ -f $TMP/hc-wrap.on ]]; then
  print -ru2 -- "hc: a newer hc is out"
  [[ \$1 == ls && \$WRAP_MODE == garbled ]] && { print -r -- "not JSON"; exit 0; }
fi
exec $HERDRTOOL_HC "\$@"
EOF
chmod +x $WRAP
demo
rm -f $TMP/hc-wrap.on
out=$(HERDRTOOL_HC=$WRAP WRAP_MODE=notice $HERDRTOOL ctl exit --terminal t1 --timeout 2 --json 2>/dev/null)
check "exit: a notice on hc's stderr does not read as the end of the terminal" \
  "failed: exit: Claude still runs after 2s" "$(jq -r '.result + ": " + .detail' <<<$out)"
rm -f $TMP/hc-wrap.on
out=$(HERDRTOOL_HC=$WRAP WRAP_MODE=garbled $HERDRTOOL ctl exit --terminal t2 --timeout 2 --json 2>/dev/null)
check "exit: an answer from hc ls that is not JSON fails the step" \
  "failed: exit: hc ls: cannot read its answer" "$(jq -r '.result + ": " + .detail' <<<$out)"

# --- message, --dry-run and the table ------------------------------------------

demo
out=$($HERDRTOOL ctl message 'look at {team} now' --terminal t2 --json)
check "message: delivered" "ok" "$(jq -r .result <<<$out)"
check "message: hc send, with the fields filled in" "send look at devel/demo now" "$(acts t2)"
term t8 '{"where": ""}'
out=$($HERDRTOOL ctl message 'hi {role}' --terminal t8 --json)
check "{role}: a terminal in no Herdr space is refused, and nothing is sent" \
  "refused: {role}: t8 is in no Herdr space|" "$(jq -r '.result + ": " + .detail' <<<$out)|$(acts t8)"
out=$($HERDRTOOL ctl compact --terminal t1,t9 --dry-run --json)
check "--json: a refusal has the keys of any other result" \
  "team seat terminal ok result step detail at|team seat terminal ok result step detail at" \
  "$(jq -r 'keys_unsorted | join(" ")' <<<$out | paste -sd '|' -)"

demo
out=$($HERDRTOOL ctl compact then slash in-session --dry-run --json); rc=$?
check "--dry-run: a ready Claude would run the chain; a working one is refused, exit 1" \
  "t2 would|t3 refused|t4 would|t1 would, exit 1" "$(results <<<$out), exit $rc"
check "--dry-run: it says what would run" "would compact, then slash /in-session" "$(jq -r 'select(.terminal == "t1") | .detail' <<<$out)"
check "--dry-run: no key goes in anywhere" "" "$(acts t1)$(acts t2)$(acts t3)$(acts t4)"
out=$($HERDRTOOL ctl exit then stage 'intent claude start {role}' --terminal t1 --dry-run --json)
check "--dry-run: it quotes each text, with its fields filled in" \
  "would exit, then stage 'intent claude start vc'" "$(jq -r .detail <<<$out)"

demo
check "the table: a header, then a line for each terminal" \
  "TEAM        SEAT  TERMINAL  RESULT  DETAIL|devel/demo  cc    t2        ok      slash /in-session: Claude started a turn" \
  "$($HERDRTOOL ctl slash in-session --terminal t2 | cut -c1-200 | paste -sd '|' -)"
