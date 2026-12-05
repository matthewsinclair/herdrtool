#!/usr/bin/env zsh
# herdrtool's tests. They run bin/herdrtool against stand-ins for herdr-app
# and hc, in a throwaway folder, and never touch a real window or terminal.
# cfg.zsh holds the tests for cfg, and ctl.zsh the tests for ctl.

emulate -R zsh
setopt no_unset pipe_fail

HERE=${0:A:h}
HERDRTOOL=$HERE:h/bin/herdrtool
TMP=${$(mktemp -d):A}
trap 'rm -rf $TMP' EXIT

passed=0 failed=0
pass() { (( passed++ )); print -r -- "ok    $1"; }
fail() { (( failed++ )); print -r -- "FAIL  $1"; [[ -n ${2:-} ]] && print -r -- "      $2"; }
check() { local name=$1 want=$2 got=$3; [[ $got == $want ]] && pass $name || fail $name "want: ${(q+)want}  got: ${(q+)got}"; }
# has <name> <file> <text>: the file has a line that holds the text.
has() { grep -q -F -- $3 $2 && pass $1 || fail $1 "no line in $2 holds: $3"; }

# The stand-in for hc: a JSON file for each terminal, in $STUB_HC/terms.
export HERDRTOOL_HC=$HERE/stub-hc.zsh STUB_HC=$TMP/hc
mkdir -p $STUB_HC/terms
# term <address> [json]: write a stand-in terminal, the JSON over its defaults.
term() {
  local patch=${2:-}
  [[ -n $patch ]] || patch='{}'
  jq -n --arg a $1 --argjson p $patch '{address: $a, agent: "claude-code", status: "idle", turn: 1,
    where: "", cwd: "/tmp", mode: "claude", input: "", lines: [], stream: [], labels: {}, dialog: null} + $p' |
    $HERDRTOOL_HC _put $1
}

source $HERE/cfg.zsh
source $HERE/ctl.zsh

print -r -- "$passed passed, $failed failed"
(( failed == 0 ))
