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
# done), and message_once (the next wait --output ends for a message to the
# caller).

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
zmodload zsh/system
jqw() {
  local f=$1 fd
  shift
  print -n >>$f.lock
  zsystem flock -f fd $f.lock
  jq "$@" $f >$f.new && mv $f.new $f
  zsystem flock -u $fd
}

# The screen: the lines, then a dialog, a shell prompt, or Claude's prompt box.
render() {
  jq -r '
    if .dialog then .lines + [.dialog]
    elif .mode == "shell" then .lines + ["% " + .input]
    else .lines + ["──── " + .address + " ──", "❯ " + (if .input == "" then .placeholder // "" else .input end), "────"] end | .[]' $1
}

# Enter: a dialog takes it; else Claude or the shell takes the prompt's text.
submit() {
  local f=$1 input
  input=$(jq -r .input $f)
  if [[ $(jq -r '.dialog // ""' $f) != "" ]]; then
    jqw $f '.dialog = null | .status = "idle" | .lines += ["(answered)"] | .stream += ["(answered)"]'
  elif [[ $(jq -r .mode $f) == claude ]]; then
    case $input in
      /compact) jqw $f '.lines = ["⎿  Compacted (ctrl+o to see full summary)"] | .stream += .lines | .input = "" | .status = "idle"' ;;
      /exit)    jqw $f '.mode = "shell" | .agent = "zsh" | .status = null | .input = ""' ;;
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

# One key. It fails on a key that hc keys does not know.
key() {
  local f=$1 k=$2
  [[ $(jq -r '.deaf // false' $f) == true ]] && return 0
  case $k in
    enter)   submit $f ;;
    escape)  jqw $f 'if .dialog then .dialog = null | .status = "idle" elif .status == "working" then .status = "idle" else . end' ;;
    ctrl+c)  jqw $f 'if .mode == "shell" then .lines += ["% " + .input + "^C"] else . end | .input = ""' ;;
    space)     jqw $f '.input += " "' ;;
    backspace) jqw $f '.input |= .[:-1]' ;;
    shift+?)   jqw $f --arg c ${(U)k#shift+} '.input += $c' ;;
    *)
      [[ $k == [a-z0-9] ]] || (( ${MARKS[(Ie)$k]} )) || return 1
      jqw $f --arg c $k '.input += $c' ;;
  esac
}

case $verb in
  ls)
    typeset -a files=($D/terms/*.json(N))
    if (( ! $#files )); then
      print -r -- '{"terminals":[],"machines":[],"hidden_finished":0}'
      exit 0
    fi
    jq -sc --arg label "$label" '
      def keep: if $label == "" then true
                else ($label | split("=")) as [$k, $v] | ((.labels // {})[$k] // "") == $v end;
      {terminals: [.[] | select(keep) | {address, agent, cwd, state: "live", status, turn, where}],
       machines: [], hidden_finished: 0}' $files ;;
  get)
    f=$(tf $pos[1]); [[ -f $f ]] || not_found $pos[1]
    jq -c '{address, cwd, labels: (.labels // {})}' $f ;;
  read)
    f=$(tf $pos[1]); [[ -f $f ]] || not_found $pos[1]
    jq -cn --arg t "$(render $f)" '{complete: true, how: "screen", text: $t}' ;;
  keys)
    f=$(tf $pos[1]); [[ -f $f ]] || not_found $pos[1]
    for k in $pos[2,-1]; do
      key $f $k || { print -ru2 -- "{\"error\":{\"kind\":\"invalid_params\",\"message\":\"unknown key $k\"}}"; exit 6; }
    done
    jq -c '{status, turn}' $f ;;
  send)
    f=$(tf $pos[1]); [[ -f $f ]] || not_found $pos[1]
    if [[ $(jq -r .status $f) == blocked ]]; then
      print -ru2 -- '{"error":{"kind":"blocked","message":"the program is blocked"}}'
      exit 1
    fi
    jqw $f --arg t $pos[2] '.lines += ["❯ " + $t] | .stream += ["❯ " + $t] | .turn += 1 | .status = "done"'
    jq -c '{started: true, status: "idle", turn}' $f ;;
  wait)
    f=$(tf $pos[1]); [[ -f $f ]] || not_found $pos[1]
    if [[ -n $output ]]; then
      if [[ $(jq -r '.message_once // false' $f) == true ]]; then
        jqw $f '.message_once = false'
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
    elif [[ $(jq -r .status $f) == working ]]; then
      if [[ $(jq -r '.finish_on_wait // false' $f) == true ]]; then
        jqw $f '.status = "done"'
        jq -c '{ended: true, reason: "status", status, turn}' $f
      else
        jq -c '{ended: false, reason: "timeout", status, turn}' $f
      fi
    else
      jq -c '{ended: true, reason: "status", status, turn}' $f
    fi ;;
  label)
    f=$(tf $pos[1]); [[ -f $f ]] || not_found $pos[1]
    for kv in $pos[2,-1]; do
      if [[ -z ${kv#*=} ]]; then
        jqw $f --arg k ${kv%%=*} '.labels |= del(.[$k])'
      else
        jqw $f --arg k ${kv%%=*} --arg v ${kv#*=} '.labels[$k] = $v'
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
