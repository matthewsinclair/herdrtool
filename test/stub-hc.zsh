#!/usr/bin/env zsh
# A stand-in for hc, for herdrtool's tests. It never touches a real terminal.
#
# Each terminal is a JSON file in $STUB_HC/terms/, named by its address with
# "+" for "/". The file holds what hc ls shows (address, agent, status,
# turn, where, cwd), the labels, the mode (claude or shell), the screen
# lines, the prompt's text, a dialog when one shows, and the stream of what
# the program printed. Each call goes to $STUB_HC/calls, one JSON array a
# line. The stand-in acts out what herdrtool needs from hc: Claude's prompt
# with /compact, /exit, /rc and other commands; a shell where ctl stages and
# starts a line; and the answers cfg reads (get's cwd, exec's home). As hc
# does, it writes an error as JSON to stderr.
#
# A terminal's file can also hold: placeholder (Claude Code's greyed-out
# text, which the prompt line shows while it holds no input), deaf (keys
# change nothing), finish_on_wait (a plain wait sets a working Claude to
# done), message_once (the next wait --output ends for a message to the
# caller), exit_wake and respawn. A plain wait, as hc's, waits for the next
# stop. So on a terminal that does not work, it ends with the reason timeout
# after its full timeout.
#
# exit_wake: after /exit, the shell reads no key for that many seconds, and
# draws no prompt. hc already names the shell. The terminal only echoes a
# key then (^C, ^L or ^U for those keys, a new line for Enter), and the key
# is lost: its hc name goes in the list lost. With respawn "claude", Claude
# takes the terminal when the shell wakes, as a program that starts there.
#
# menus and menu_on_submit: Claude's next Enter opens the menu of menus that
# menu_on_submit names, as Claude Code does when another claude.ai account
# started the session. The input waits in the prompt line above the menu.
# A menu has head lines, options, the option it selects first (at) and foot
# lines. The selected option shows as "  ❯ <text>", each other option as
# "    <text>". up and down move the selection one option, and stop at the
# ends; with stuck_menu, they change nothing. Enter picks the selected
# option and adds its text to the list picked. The option's then opens
# another menu, runs the input that waits (run), ends Claude (exit), or
# closes the menu. Escape closes the menu, and the menu takes no other key.

emulate -R zsh
setopt no_unset pipe_fail extended_glob
zmodload zsh/datetime

D=${STUB_HC:?}
print -rl -- "$@" | jq -R . | jq -sc . >>$D/calls

verb=$1
shift
typeset -a pos
output= label= timeout=2
while (( $# )); do
  case $1 in
    --json|--table|--all|--force|--wait) shift ;;
    --output)  output=$2; shift 2 ;;
    --label)   label=$2; shift 2 ;;
    --timeout) timeout=$2; shift 2 ;;
    --on|--if) shift 2 ;;
    --)        shift; pos+=("$@"); break ;;
    *)         pos+=$1; shift ;;
  esac
done

tf() { print -r -- $D/terms/${1//\//+}.json; }
not_found() { print -ru2 -- "{\"error\":{\"kind\":\"not_found\",\"message\":\"no terminal $1\"}}"; exit 3; }
# Change a terminal's file: jqw <file> <jq args>. ctl's worker can run a wait
# and a keys on one terminal at once, so each change holds the file's lock.
# It returns the status of the change, so that a jq filter that fails shows.
zmodload zsh/system
jqw() {
  local f=$1 fd rc
  shift
  print -n >>$f.lock && zsystem flock -f fd $f.lock || return
  jq "$@" $f >$f.new && mv $f.new $f
  rc=$?
  zsystem flock -u $fd
  return $rc
}

# The terminal's echo of the keys that a shell did not read, as lines.
ECHO_LINES='(if (.echo // "") == "" then [] else (.echo | split("\n")) end)'

# A shell that has slept for its exit_wake wakes: the echo stays on the
# screen, and the prompt comes. With respawn "claude", Claude takes the
# terminal then.
wake() {
  local f=$1 at
  at=$(jq -r '.wake_at // ""' $f)
  [[ -n $at ]] && (( EPOCHREALTIME >= at )) || return 0
  if [[ $(jq -r '.respawn // ""' $f) == claude ]]; then
    jqw $f ".lines += $ECHO_LINES"' | .echo = "" | .wake_at = null | .respawn = null
      | .mode = "claude" | .agent = "claude-code" | .status = "idle" | .input = ""'
  else
    jqw $f ".lines += $ECHO_LINES"' | .echo = "" | .wake_at = null'
  fi
}
asleep() { [[ $(jq -r '.wake_at // ""' $1) != "" ]]; }

# The terminal's file in f, after its shell wakes if its time has come.
# With no such terminal, the stand-in ends with hc's error. A wake that
# fails ends it too, with jq's error on stderr.
open_term() {
  f=$(tf $1)
  [[ -f $f ]] || not_found $1
  wake $f || exit 1
}

# The screen: the lines, then a dialog, a shell prompt, or Claude's prompt box.
# A shell that has not woken shows the echo, and no prompt. A menu shows
# below Claude's prompt box, whose line holds the input that waits.
render() {
  jq -r '
    def box($text): ["──── " + .address + " ──", "❯\u00a0" + $text, "────"];
    if .menu then
      .menu_at as $at | .menus[.menu] as $m |
      .lines + box(.pending // "") + ($m.head | map("  " + .))
        + [$m.options | to_entries[] | (if .key == $at then "  ❯ " else "    " end) + .value.text]
        + ($m.foot | map("  " + .))
    elif .dialog then .lines + [.dialog]
    elif .mode == "shell" and .wake_at != null then .lines + '"$ECHO_LINES"'
    elif .mode == "shell" then .lines + ["% " + .input]
    else .lines + box(if .input == "" then .placeholder // "" else .input end) end | .[]' $1
}

# Enter on a menu: pick its selected option, and do what the option's then says.
pick() {
  jqw $1 '.menus[.menu].options[.menu_at] as $o | .picked += [$o.text] |
    if $o.then == "run" then
      .menu = null | .lines += ["❯ " + .pending] | .stream += ["❯ " + .pending] | .pending = ""
        | .turn += 1 | .status = "done"
    elif $o.then == "exit" then .menu = null | .pending = "" | .mode = "shell" | .agent = "zsh" | .status = null
    elif .menus[$o.then // ""] then .menu = $o.then | .menu_at = .menus[$o.then].at
    else .menu = null | .pending = "" | .status = "idle" end'
}

# A key on a menu.
menu_key() {
  local f=$1 k=$2
  case $k in
    up)     jqw $f 'if .stuck_menu then . else .menu_at = ([.menu_at - 1, 0] | max) end' ;;
    down)   jqw $f 'if .stuck_menu then . else .menu_at = ([.menu_at + 1, (.menus[.menu].options | length) - 1] | min) end' ;;
    enter)  pick $f ;;
    escape) jqw $f '.menu = null | .pending = "" | .status = "idle"' ;;
  esac
}

# Enter: a dialog takes it; else Claude or the shell takes the prompt's text.
# Claude's input waits instead when menu_on_submit names a menu to open.
submit() {
  local f=$1 input
  input=$(jq -r .input $f)
  if [[ $(jq -r '.dialog // ""' $f) != "" ]]; then
    jqw $f '.dialog = null | .status = "idle" | .lines += ["(answered)"] | .stream += ["(answered)"]'
  elif [[ $(jq -r .mode $f) == claude && $(jq -r '.menu_on_submit // ""' $f) != "" ]]; then
    jqw $f '.menu = .menu_on_submit | .menu_on_submit = null | .menu_at = .menus[.menu].at
      | .pending = .input | .input = "" | .status = "blocked"'
  elif [[ $(jq -r .mode $f) == claude ]]; then
    case $input in
      /compact) jqw $f '.lines = ["⎿  Compacted (ctrl+o to see full summary)"] | .stream += .lines | .input = "" | .status = "idle"' ;;
      /exit)    jqw $f '.mode = "shell" | .agent = "zsh" | .status = null | .input = ""
                  | if (.exit_wake // 0) > 0 then .wake_at = (now + .exit_wake) | .echo = "" else . end' ;;
      /rc)      jqw $f '.dialog = "Connect this session to Remote Control?\n❯ Continue\n  Cancel" | .input = "" | .status = "blocked"' ;;
      /stuck)   ;;
      *)        jqw $f '.lines += ["❯ " + .input] | .stream += ["❯ " + .input] | .input = "" | .turn += 1 | .status = "done"' ;;
    esac
  else
    case $input in
      clear)                   jqw $f '.lines = [] | .input = ""' ;;
      "intent claude start "*) jqw $f '.mode = "claude" | .agent = "claude-code" | .status = "idle" | .lines = [] | .input = ""' ;;
      *)                       jqw $f '.lines += ["% " + .input] | .input = ""' ;;
    esac
  fi
}

# The marks that hc keys types as they are, as hc 0.1.23 does.
MARKS=(- = '[' ']' '\' ';' "'" , . / '`')

# The keys of hc keys that the stand-in acts out.
known_key() {
  [[ $1 == (enter|escape|backspace|space|up|down|ctrl+[celu]|shift+[a-z]|[a-z0-9]) ]] || (( ${MARKS[(Ie)$1]} ))
}

# A key that a shell that has not woken gets: the terminal echoes it, and
# it is lost.
echo_key() {
  local f=$1 k=$2 e
  case $k in
    enter)            e=$'\n' ;;
    ctrl+?)           e="^${(U)k#ctrl+}" ;;
    space)            e=' ' ;;
    escape|backspace) e= ;;
    shift+?)          e=${(U)k#shift+} ;;
    *)                e=$k ;;
  esac
  jqw $f --arg e "$e" --arg k $k '.echo = ((.echo // "") + $e) | .lost += [$k]'
}

# One key that known_key passed. The stand-in keeps the cursor at the end of
# the input, so Ctrl+E changes nothing, and up and down change nothing but
# a menu.
key() {
  local f=$1 k=$2
  [[ $(jq -r '.deaf // false' $f) == true ]] && return 0
  if [[ $(jq -r .mode $f) == shell ]] && asleep $f; then
    echo_key $f $k
    return
  fi
  if [[ $(jq -r '.menu // ""' $f) != "" ]]; then
    menu_key $f $k
    return
  fi
  case $k in
    up|down)   ;;
    enter)     submit $f ;;
    escape)    jqw $f 'if .dialog then .dialog = null | .status = "idle" elif .status == "working" then .status = "idle" else . end' ;;
    ctrl+c)    jqw $f 'if .mode == "shell" then .lines += ["% " + .input + "^C"] else . end | .input = ""' ;;
    ctrl+e)    ;;
    ctrl+l)    jqw $f 'if .mode == "shell" then .lines = [] else . end' ;;
    ctrl+u)    jqw $f '.input = ""' ;;
    space)     jqw $f '.input += " "' ;;
    backspace) jqw $f '.input |= .[:-1]' ;;
    shift+?)   jqw $f --arg c ${(U)k#shift+} '.input += $c' ;;
    *)         jqw $f --arg c $k '.input += $c' ;;
  esac
}

case $verb in
  ls)
    typeset -a files=($D/terms/*.json(N))
    if (( ! $#files )); then
      print -r -- '{"terminals":[],"machines":[],"hidden_finished":0}'
      exit 0
    fi
    for f in $files; do wake $f || exit 1; done
    jq -sc --arg label "$label" '
      def keep: if $label == "" then true
                else ($label | split("=")) as [$k, $v] | ((.labels // {})[$k] // "") == $v end;
      {terminals: [.[] | select(keep) | {address, agent, cwd, state: "live", status, turn, where}],
       machines: [], hidden_finished: 0}' $files ;;
  get)
    open_term $pos[1]
    jq -c '{address, cwd, labels: (.labels // {})}' $f ;;
  read)
    open_term $pos[1]
    jq -cn --arg t "$(render $f)" '{complete: true, how: "screen", text: $t}' ;;
  keys)
    open_term $pos[1]
    for k in $pos[2,-1]; do
      known_key $k || { print -ru2 -- "{\"error\":{\"kind\":\"invalid_params\",\"message\":\"unknown key $k\"}}"; exit 6; }
      key $f $k || exit 1
    done
    jq -c '{status, turn}' $f ;;
  send)
    open_term $pos[1]
    if [[ $(jq -r .status $f) == blocked ]]; then
      print -ru2 -- '{"error":{"kind":"blocked","message":"the program is blocked"}}'
      exit 1
    fi
    jqw $f --arg t $pos[2] '.lines += ["❯ " + $t] | .stream += ["❯ " + $t] | .turn += 1 | .status = "done"' || exit 1
    jq -c '{started: true, status: "idle", turn}' $f ;;
  wait)
    open_term $pos[1]
    if [[ -n $output ]]; then
      if [[ $(jq -r '.message_once // false' $f) == true ]]; then
        jqw $f '.message_once = false' || exit 1
        jq -c '{ended: false, reason: "message", status, turn}' $f
        exit 0
      fi
      integer base deadline=$(( EPOCHSECONDS + timeout ))
      base=$(jq '.stream | length' $f)
      while (( EPOCHSECONDS <= deadline )); do
        if jq -e --argjson b $base --arg o $output '.stream[$b:] | any(contains($o))' $f >/dev/null; then
          jq -c '{ended: true, reason: "output", status, turn}' $f
          exit 0
        fi
        sleep 0.1
      done
      jq -c '{ended: false, reason: "timeout", status, turn}' $f
    elif [[ $(jq -r .status $f) == working && $(jq -r '.finish_on_wait // false' $f) == true ]]; then
      jqw $f '.status = "done"' || exit 1
      jq -c '{ended: true, reason: "status", status, turn}' $f
    else
      # hc waits for the next stop, and none comes here: it waits its full
      # timeout, and exits 0 with the reason timeout, as hc 0.1.23 does.
      sleep $timeout
      jq -c '{ended: false, reason: "timeout", status, turn}' $f
    fi ;;
  label)
    open_term $pos[1]
    for kv in $pos[2,-1]; do
      if [[ -z ${kv#*=} ]]; then
        jqw $f --arg k ${kv%%=*} '.labels |= del(.[$k])' || exit 1
      else
        jqw $f --arg k ${kv%%=*} --arg v ${kv#*=} '.labels[$k] = $v' || exit 1
      fi
    done
    jq -c '{labels}' $f ;;
  exec)
    # STUB_HC_EXEC_FAIL acts out a machine that hc cannot reach.
    if [[ -n ${STUB_HC_EXEC_FAIL:-} ]]; then
      print -ru2 -- '{"error":{"kind":"unreachable","message":"cannot reach the machine"}}'
      exit 1
    fi
    print -rn -- ${STUB_HC_HOME:-/home/u} ;;
  _put)
    # Not hc's: the tests' term helper writes a terminal's file through it.
    cat >$(tf $pos[1]) ;;
  *)
    print -ru2 -- "{\"error\":{\"kind\":\"invalid_params\",\"message\":\"the stand-in has no verb $verb\"}}"
    exit 2 ;;
esac
