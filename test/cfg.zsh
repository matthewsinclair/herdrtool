# herdrtool's tests for cfg. test/run.zsh sources this file: it gives $HERDRTOOL,
# $TMP, the check helpers, and the stand-in for hc with its term helper.

# The stand-in: logs `do` calls one per line as JSON, answers `ls` from $STUB_LS.
# After a space.new, it answers from $STUB_LS_NEW when that file exists: the
# list with the new space where Herdr puts it.
STUB=$TMP/herdr-app
cat >$STUB <<'EOF'
#!/usr/bin/env zsh
case $1 in
  ls)
    if [[ -f ${STUB_LS_NEW:-} && -f $STUB_LOG ]] && jq -e 'select(.[0] == "space.new")' $STUB_LOG >/dev/null; then
      cat $STUB_LS_NEW
    else
      cat $STUB_LS
    fi ;;
  do)
    shift
    print -rl -- "$@" | jq -R . | jq -sc . >>$STUB_LOG
    case $1 in
      space.new) print '{"space":"sp-new","tab":"tb-1","terminal":"t1"}' ;;
      tab.new)   print '{"tab":"tb-n","terminal":"tn"}' ;;
      *)         print '{"ok":true}' ;;
    esac ;;
esac
EOF
chmod +x $STUB
export HERDRTOOL_HERDR=$STUB STUB_LOG=$TMP/calls STUB_LS=$TMP/ls.json
# Never the real ~/.config/herdrtool/spaces.
export HERDRTOOL_SPACES=$TMP/spaces

# A project, the user's config, and one user's override.
PROJ=$TMP/prj/Demo
mkdir -p $PROJ/.herdrtool
export HERDRTOOL_CONFIG=$TMP/config.yaml
cat >$HERDRTOOL_CONFIG <<'EOF'
roles_cmd: printf 'cc\nhv\nvc\nzz\ndc\n' | grep -v '^hv$'
roles_order: [vc, dc, ic, cc]
tabs:
  - sh
roots: [ROOTS]
EOF
sed -i '' "s|ROOTS|$TMP/prj|" $HERDRTOOL_CONFIG 2>/dev/null || sed -i "s|ROOTS|$TMP/prj|" $HERDRTOOL_CONFIG
print 'space: devel/demo' >$PROJ/.herdrtool/dft.herdrtool
cat >$PROJ/.herdrtool/$USER.herdrtool <<'EOF'
tabs:
  - sh
  - name: outs
    run: intent expl outs
EOF

no_spaces() { print '{"spaces":[]}' >$STUB_LS; }
open_demo() {
  jq -n '{spaces: [{id: "sp-demo", name: "devel/demo", tabs: [
    {name: "vc", terminals: [{terminal: "t1", app: '"$1"'}]},
    {name: "sh", terminals: [{terminal: "t2", app: null}]}]}]}' >$STUB_LS
}
calls() { [[ -f $STUB_LOG ]] && jq -r ".[0]" $STUB_LOG; }
reset() { rm -f $STUB_LOG; }

# Roles in roles_order first, then the rest as printed; the user's tabs replace the list whole.
want_tabs=(vc dc cc zz sh outs)
got=$(cd $PROJ && $HERDRTOOL cfg show | awk '$1 == "tab" {print $2}')
check "show: roles ordered, then tabs; user file layered over dft" "${(F)want_tabs}" "$got"

check "show: space name from dft" "devel/demo" "$(cd $PROJ && $HERDRTOOL cfg show | awk '$1 == "space" {print $2}')"

# Found from a subfolder, as git finds its root.
mkdir -p $PROJ/sub/deeper
check "show: root found from a subfolder" "devel/demo" "$(cd $PROJ/sub/deeper && $HERDRTOOL cfg show | awk '$1 == "space" {print $2}')"

# up on a closed space: space.new with the first tab, then tab.new for each of the rest, in order.
no_spaces; reset
(cd $PROJ && $HERDRTOOL cfg up >/dev/null)
first=$(jq -r 'select(.[0] == "space.new") | .[index("--tab") + 1]' $STUB_LOG)
rest=$(jq -r 'select(.[0] == "tab.new") | .[index("--name") + 1]' $STUB_LOG)
check "up: space.new carries the first tab" $want_tabs[1] "$first"
check "up: tab.new for every other tab, in order" "${(F)want_tabs[2,-1]}" "$rest"
check "up: every tab starts in the project root" "$PROJ" \
  "$(jq -r '.[index("--folder") + 1]' $STUB_LOG | sort -u)"
check "up: run line becomes argv words" '["intent","expl","outs"]' \
  "$(jq -c 'select(.[0] == "tab.new" and .[index("--name") + 1] == "outs") | .[index("--argv") + 1] | fromjson' $STUB_LOG)"

# up on an open space: shown, nothing built.
open_demo null; reset
(cd $PROJ && $HERDRTOOL cfg up >/dev/null)
check "up: an open space is only selected" "space.select" "$(calls)"

# down with Claude running: refused without --yes when not asked on a tty, closed with it.
open_demo '"claude-code"'; reset
term t1 '{"where": "devel/demo / vc"}'
(cd $PROJ && $HERDRTOOL cfg down </dev/null >/dev/null 2>&1)
check "down: refuses while an agent runs" "" "$(calls)"
(cd $PROJ && $HERDRTOOL cfg down --yes >/dev/null)
check "down: --yes closes it" "space.close" "$(calls)"

open_demo null; reset
term t1 '{"where": "devel/demo / vc", "agent": "zsh", "status": null, "mode": "shell"}'
(cd $PROJ && $HERDRTOOL cfg down </dev/null >/dev/null)
check "down: no agents, closes without asking" "space.close" "$(calls)"

# Herdr's app field keeps claude-code after Claude ends; hc names the shell.
open_demo '"claude-code"'; reset
term t1 '{"where": "devel/demo / vc", "agent": "zsh", "status": null, "mode": "shell"}'
(cd $PROJ && $HERDRTOOL cfg down </dev/null >/dev/null)
check "down: Claude has ended, though Herdr's app field still names it: closes without asking" "space.close" "$(calls)"
# A terminal that hc does not list counts by Herdr's app field.
open_demo '"claude-code"'; reset
rm -f $STUB_HC/terms/t1.json
(cd $PROJ && $HERDRTOOL cfg down </dev/null >/dev/null 2>&1)
check "down: a terminal that hc does not list counts by Herdr's app field" "" "$(calls)"
open_demo '"claude-code"'; reset
term t1 '{"where": "devel/demo / vc", "agent": null, "status": null, "mode": "shell"}'
(cd $PROJ && $HERDRTOOL cfg down </dev/null >/dev/null 2>&1)
check "down: a terminal that hc lists with no program counts by Herdr's app field" "" "$(calls)"
# A remote space: Herdr's terminal is hc's address, with the machine in front.
jq -n '{spaces: [{id: "box/sp-demo", name: "devel/demo", machine: "box", tabs: [
  {name: "vc", terminals: [{terminal: "box/t1", app: "claude-code"}]}]}]}' >$STUB_LS
reset
term box/t1 '{"where": "devel/demo / vc", "agent": "zsh", "status": null, "mode": "shell"}'
(cd $PROJ && $HERDRTOOL cfg down </dev/null >/dev/null)
check "down: a remote terminal where Claude has ended closes without asking" "space.close" "$(calls)"
rm -f $STUB_HC/terms/box+t1.json

# ls: every project under the roots, open or closed.
open_demo null
mkdir -p $TMP/prj/Other/.herdrtool
got=$($HERDRTOOL cfg ls | awk '{print $1, $2}' | sort)
check "ls: projects under roots, with state" $'closed other\nopen devel/demo' "$got"

# A run that is neither a line nor a list is refused.
cat >$PROJ/.herdrtool/$USER.herdrtool <<'EOF'
tabs:
  - name: bad
    run: {not: a command}
EOF
(cd $PROJ && $HERDRTOOL cfg show >/dev/null 2>&1) && fail "show: a malformed run is refused" || pass "show: a malformed run is refused"

# init writes a starter that show can read.
INIT=$TMP/prj/Fresh
mkdir -p $INIT
(cd $INIT && $HERDRTOOL cfg init >/dev/null)
check "init: starter names the space after the folder" "fresh" "$(cd $INIT && $HERDRTOOL cfg show | awk '$1 == "space" {print $2}')"

check "--version reads VERSION" "herdrtool $(<$HERE:h/VERSION)" "$($HERDRTOOL --version)"

# --- 0.4.0: verbs, each by its short name and its long one --------------------

check "config is the long name of cfg" "$(cd $INIT && $HERDRTOOL cfg show)" "$(cd $INIT && $HERDRTOOL config show)"

# --- 0.2.0: spaces/ files, a folder per tab, another machine, discover -----------

# discover reads a terminal's folder from hc get, and the stand-in answers it
# from its terminal files; hc exec gives the remote home, /home/u.
# cwds <address> <folder>...: stand-in terminals in those folders.
cwds() { while (( $# >= 2 )); do term $1 "$(jq -cn --arg c $2 '{cwd: $c}')"; shift 2; done; }
mkdir -p $HERDRTOOL_SPACES

# A space that is not a project, on another machine, with a folder for one tab.
cat >$HERDRTOOL_SPACES/box.herdrtool <<'EOF'
space: me@box
machine: box
folder: ~/agt
roles_cmd: ""
tabs:
  - name: box-sysadm
    folder: box-sysadm
  - term
EOF
no_spaces; reset
$HERDRTOOL cfg up me@box >/dev/null
check "up: a spaces/ file is found by its space name" "me@box" "$(jq -r 'select(.[0] == "space.new") | .[index("--name") + 1]' $STUB_LOG)"
check "up: a remote space lives on its machine" "box" "$(jq -r 'select(.[0] == "space.new") | .[index("--machine") + 1]' $STUB_LOG)"
check "up: a tab's folder, under the machine's home" "/home/u/agt/box-sysadm" \
  "$(jq -r 'select(.[0] == "space.new") | .[index("--folder") + 1]' $STUB_LOG)"
check "up: a tab without one starts in the space's folder" "/home/u/agt" \
  "$(jq -r 'select(.[0] == "tab.new") | .[index("--folder") + 1]' $STUB_LOG)"
check "up: roles_cmd \"\" in a spaces/ file means no role tabs" "box-sysadm term" \
  "$($HERDRTOOL cfg show me@box | awk '$1 == "tab" {printf "%s%s", sep, $2; sep = " "}')"
check "ls: lists spaces/ files beside projects" "closed me@box" "$($HERDRTOOL cfg ls | awk '$2 == "me@box" {print $1, $2}')"

# discover on a project: an extra tab open, a configured one closed.
cat >$PROJ/.herdrtool/$USER.herdrtool <<'EOF'
tabs:
  - sh
  - name: outs
    run: intent expl outs
EOF
mkdir -p $PROJ/sub
jq -n '{spaces: [{id: "sp-demo", name: "devel/demo", tabs: [
  {name: "vc", terminals: [{terminal: "t1", app: null}]},
  {name: "review", terminals: [{terminal: "t2", app: "claude-code"}]},
  {name: "sh", terminals: [{terminal: "t3", app: null}]}]}]}' >$STUB_LS
cwds t1 $PROJ t2 $PROJ/sub t3 $PROJ
before=$(<$PROJ/.herdrtool/$USER.herdrtool)
(cd $PROJ && $HERDRTOOL cfg discover --dry-run >$TMP/dry.out)
check "discover --dry-run writes nothing" "$before" "$(<$PROJ/.herdrtool/$USER.herdrtool)"
has "discover --dry-run reports the extra tab" $TMP/dry.out "+ tab review"
has "discover --dry-run reports the closed tab" $TMP/dry.out "- tab outs"
has "discover: a closed role is reported, not written" $TMP/dry.out "role dc not open"
(cd $PROJ && $HERDRTOOL cfg discover --yes >/dev/null)
check "discover --yes: tabs follow Herdr, roles left out" "review sh" "$(yq -r '.tabs[].name' $PROJ/.herdrtool/$USER.herdrtool | paste -sd ' ' -)"
check "discover: a new tab keeps its own folder" "$PROJ/sub" "$(yq -r '.tabs[] | select(.name == "review") | .folder' $PROJ/.herdrtool/$USER.herdrtool)"
check "discover: it wrote the user's file, not dft" "space: devel/demo" "$(grep -v '^#' $PROJ/.herdrtool/dft.herdrtool)"

# discover --all: an open space no config describes gets a spaces/ file.
jq -n '{spaces: [{id: "sp-l", name: "loose", machine: null, tabs: [
  {name: "agent", terminals: [{terminal: "t8", app: "claude-code"}]},
  {name: "term", terminals: [{terminal: "t9", app: null}]}]}]}' >$STUB_LS
cwds t8 $HOME/agt/agent t9 $HOME
$HERDRTOOL cfg discover --all --yes >/dev/null
f=$HERDRTOOL_SPACES/loose.herdrtool
check "discover --all: writes a spaces/ file for an unconfigured space" "loose" "$(yq -r .space $f 2>/dev/null)"
check "discover --all: its folder is the first tab's, as ~" "~/agt/agent" "$(yq -r .folder $f)"
check "discover --all: tabs in Herdr's order, folders where they differ" "agent: term:~" \
  "$(yq -r '.tabs[] | .name + ":" + (.folder // "")' $f | paste -sd ' ' -)"
no_spaces; reset
$HERDRTOOL cfg up loose >/dev/null
check "up: a discovered space builds again" "agent term" "$(jq -r 'select(.[0] | test("space.new|tab.new")) | if .[0] == "space.new" then .[index("--tab") + 1] else .[index("--name") + 1] end' $STUB_LOG | paste -sd ' ' -)"

# --- 0.3.0: order -----------------------------------------------------------------

# Three ordered spaces (one on another machine), and two without an order.
for s in first:1 second:2 third:3; do
  print -r -- "space: ${s%%:*}"$'\n'"order: ${s##*:}"$'\n'"tabs: [sh]" >$HERDRTOOL_SPACES/${s%%:*}.herdrtool
done
print -r -- $'space: far\nmachine: box\norder: 1\ntabs: [sh]' >$HERDRTOOL_SPACES/far.herdrtool
jq -n '{spaces: [
  {id: "sp-l", name: "loose", machine: null, tabs: []},
  {id: "sp-3", name: "third", machine: null, tabs: []},
  {id: "sp-d", name: "devel/demo", machine: null, tabs: []},
  {id: "sp-1", name: "first", machine: null, tabs: []},
  {id: "sp-2", name: "second", machine: null, tabs: []},
  {id: "box/sp-b", name: "me@box", machine: "box", tabs: []},
  {id: "box/sp-f", name: "far", machine: "box", tabs: []}]}' >$STUB_LS
reset
$HERDRTOOL cfg sort >/dev/null
# Replay the moves on the list as Herdr would (index counts from 1), each inside its machine's block.
got=$(jq -rn --slurpfile ls $STUB_LS --slurpfile moves $STUB_LOG '
  def move($id; $i): (map(select(. != $id))) as $r | $r[:$i - 1] + [$id] + $r[$i - 1:];
  $ls[0].spaces | group_by(.machine // "") | map(map(.id)) as $blocks |
  reduce ($moves[] | {id: .[index("--id") + 1], i: (.[index("--index") + 1] | tonumber)}) as $m
    ($blocks; map(if index($m.id) then move($m.id; $m.i) else . end)) | flatten | join(" ")')
check "sort: ordered spaces first, lowest first, the rest kept in Herdr's order" \
  "sp-1 sp-2 sp-3 sp-l sp-d box/sp-f box/sp-b" "$got"
reset
jq -n '{spaces: [{id: "sp-1", name: "first", machine: null, tabs: []}, {id: "sp-l", name: "loose", machine: null, tabs: []}]}' >$STUB_LS
$HERDRTOOL cfg sort >/dev/null
check "sort: an ordered list is left alone" "" "$(calls)"
print -r -- $'space: bad\norder: soon\ntabs: [sh]' >$HERDRTOOL_SPACES/bad.herdrtool
check "sort: an order that is not a number is refused" "herdrtool: bad: order is soon, not a whole number" "$($HERDRTOOL cfg sort 2>&1)"
rm $HERDRTOOL_SPACES/bad.herdrtool

# up puts only the new space in its place, and moves no other space. Here
# third stands before first, out of order, and second opens last.
jq -n '{spaces: [
  {id: "sp-3", name: "third", machine: null, tabs: []},
  {id: "sp-1", name: "first", machine: null, tabs: []},
  {id: "sp-l", name: "loose", machine: null, tabs: []}]}' >$STUB_LS
jq '.spaces += [{id: "sp-new", name: "second", machine: null, tabs: []}]' $STUB_LS >$TMP/ls-new.json
reset
STUB_LS_NEW=$TMP/ls-new.json $HERDRTOOL cfg up second >/dev/null
check "up: the new space goes before the first space with a higher order, and no other space moves" \
  "sp-new 1" "$(jq -r 'select(.[0] == "space.move") | .[index("--id") + 1] + " " + .[index("--index") + 1]' $STUB_LOG | paste -sd '|' -)"
reset
jq -n '{spaces: [{id: "sp-1", name: "first", machine: null, tabs: []}]}' >$STUB_LS
jq '.spaces += [{id: "sp-new", name: "second", machine: null, tabs: []}]' $STUB_LS >$TMP/ls-new.json
STUB_LS_NEW=$TMP/ls-new.json $HERDRTOOL cfg up second >/dev/null
check "up: a new space already in its place does not move" "" "$(jq -r 'select(.[0] == "space.move") | .[0]' $STUB_LOG)"

# --- 0.5.0: the shell critic's findings in cfg ------------------------------------

# Crit: a project with no roles, whose tabs hold spaces and a backslash.
CP=$TMP/prj/Crit
mkdir -p $CP/.herdrtool
cat >$CP/.herdrtool/dft.herdrtool <<'EOF'
space: crit
roles_cmd: ""
tabs:
  - name: my tab
  - name: two words
    run: printf 'a b'
EOF

# Values stay whole.
no_spaces; reset
(cd $CP && $HERDRTOOL cfg up >/dev/null 2>&1)
check "up: a tab name that holds a space reaches herdr-app whole" "my tab" \
  "$(jq -r 'select(.[0] == "space.new") | .[index("--tab") + 1]' $STUB_LOG)"
check "up: tab.new gets a name that holds a space whole" "two words" \
  "$(jq -r 'select(.[0] == "tab.new") | .[index("--name") + 1]' $STUB_LOG)"
check "up: an argv word that holds a space stays one word" '["printf","a b"]' \
  "$(jq -c 'select(.[0] == "tab.new") | .[index("--argv") + 1] | fromjson' $STUB_LOG 2>/dev/null)"
cat >$HERDRTOOL_SPACES/emptyarg.herdrtool <<'EOF'
space: empty-arg
roles_cmd: ""
tabs:
  - name: e
    run: "printf '%s|' a '' b"
EOF
no_spaces; reset
$HERDRTOOL cfg up empty-arg >/dev/null 2>&1
check "up: an empty argv word is kept" '["printf","%s|","a","","b"]' \
  "$(jq -c 'select(.[0] == "space.new") | .[index("--argv") + 1] | fromjson' $STUB_LOG 2>/dev/null)"
rm $HERDRTOOL_SPACES/emptyarg.herdrtool

# Crit open in Herdr with one tab, esc, in the terminal c1.
open_crit() {
  jq -n '{spaces: [{id: "sp-c", name: "crit", tabs: [{name: "esc", terminals: [{terminal: "c1", app: null}]}]}]}' >$STUB_LS
}
open_crit
cwds c1 $CP
cat >$CP/.herdrtool/$USER.herdrtool <<'EOF'
tabs:
  - name: esc
    run: printf 'a\tb'
  - gone
EOF
before=$(yq -r '.tabs[] | select(.name == "esc") | .run' $CP/.herdrtool/$USER.herdrtool)
(cd $CP && $HERDRTOOL cfg discover --yes >/dev/null 2>&1)
check "discover: a value that holds a backslash is written back unchanged" "$before" \
  "$(yq -r '.tabs[] | select(.name == "esc") | .run' $CP/.herdrtool/$USER.herdrtool)"

print -r -- $'tabs:\n  - esc\n  - \'say "hi"\'' >$CP/.herdrtool/$USER.herdrtool
(cd $CP && $HERDRTOOL cfg discover --yes >/dev/null 2>&1)
check "discover: a tab whose name holds a quote is found by its name" "esc" \
  "$(yq -r '.tabs[].name' $CP/.herdrtool/$USER.herdrtool | paste -sd ' ' -)"

# A failed read stops cfg, and discover writes nothing after one.
print -r -- $'tabs:\n  - esc\n  - keep' >$CP/.herdrtool/$USER.herdrtool
before=$(<$CP/.herdrtool/$USER.herdrtool)
jq -n '{spaces: [{id: "sp-c", name: "crit", tabs: [
  {name: "esc", terminals: [{terminal: "c1", app: null}]},
  {name: "keep", terminals: [{terminal: "c-none", app: null}]}]}]}' >$STUB_LS
(cd $CP && $HERDRTOOL cfg discover --yes >/dev/null 2>&1)
check "discover: a failed hc get stops it" 1 $?
check "discover: a failed hc get writes nothing" "$before" "$(<$CP/.herdrtool/$USER.herdrtool)"

jq -n '{spaces: [{id: "sp-c", name: "crit", tabs: "?"}]}' >$STUB_LS
(cd $CP && $HERDRTOOL cfg discover --yes >/dev/null 2>&1)
check "discover: an answer it cannot read stops it" 1 $?
check "discover: an answer it cannot read leaves the user's tabs" "$before" "$(<$CP/.herdrtool/$USER.herdrtool)"

RF=$TMP/prj/Rolefail
mkdir -p $RF/.herdrtool
print -r -- $'space: rolefail\nroles_cmd: "exit 3"\ntabs: [sh]' >$RF/.herdrtool/dft.herdrtool
(cd $RF && $HERDRTOOL cfg show >/dev/null 2>&1)
check "show: a failed roles_cmd stops it" 1 $?
no_spaces; reset
(cd $RF && $HERDRTOOL cfg up >/dev/null 2>&1)
check "up: a failed roles_cmd opens nothing" "" "$(calls)"
rm -rf $RF

print -r -- 'roots: [unclosed' >$TMP/bad.yaml
HERDRTOOL_CONFIG=$TMP/bad.yaml $HERDRTOOL cfg ls >/dev/null 2>&1
check "ls: a config it cannot read stops it" 1 $?
open_crit
spaces_before=$(ls $HERDRTOOL_SPACES | paste -sd ' ' -)
HERDRTOOL_CONFIG=$TMP/bad.yaml $HERDRTOOL cfg discover --all --yes >/dev/null 2>&1
check "discover --all: a config it cannot read writes no spaces/ file" "$spaces_before" \
  "$(ls $HERDRTOOL_SPACES | paste -sd ' ' -)"
rm -f $HERDRTOOL_SPACES/crit.herdrtool

print -r -- 'space: [unclosed' >$HERDRTOOL_SPACES/broken.herdrtool
$HERDRTOOL cfg ls >/dev/null 2>$TMP/ls.err
check "ls: a spaces/ file it cannot read stops it" 1 $?
has "ls: the error names the file it cannot read" $TMP/ls.err "broken.herdrtool"
rm $HERDRTOOL_SPACES/broken.herdrtool

STUB_LS=$TMP/no-such.json $HERDRTOOL cfg sort >/dev/null 2>&1
check "sort: a failed herdr-app ls stops it" 1 $?

no_spaces; reset
STUB_HC_EXEC_FAIL=1 $HERDRTOOL cfg up me@box >/dev/null 2>&1
check "up: a machine that hc cannot reach opens nothing" "" "$(calls)"

print -r -- $'space: far-out\nmachine: box\nfolder: /opt/x\nroles_cmd: ""\ntabs: [a, b]' >$HERDRTOOL_SPACES/farout.herdrtool
no_spaces; reset
$HERDRTOOL cfg up far-out >/dev/null 2>&1
check "up: a folder outside \$HOME on another machine opens nothing" "" "$(calls)"
rm $HERDRTOOL_SPACES/farout.herdrtool

# Each concern has one home.
out=$($HERDRTOOL 2>/dev/null)
check "herdrtool: with no verb, a usage error" 2 $?
check "herdrtool: a usage error writes nothing on stdout" "" "$out"
out=$($HERDRTOOL cfg 2>/dev/null)
check "cfg: with no command, a usage error" 2 $?
check "cfg: a usage error writes nothing on stdout" "" "$out"
(cd $CP && $HERDRTOOL cfg discover --to x >/dev/null 2>&1)
check "cfg discover: --to x is a usage error" 2 $?

mkdir -p $TMP/h $TMP/hfoo/Proj
check "init: a path beside the home folder is not shown in ~ form" "wrote $TMP/hfoo/Proj/.herdrtool/dft.herdrtool" \
  "$(HOME=$TMP/h $HERDRTOOL cfg init $TMP/hfoo/Proj)"

no_spaces; reset
rm -f $STUB_HC/calls
$HERDRTOOL cfg up me@box >/dev/null
check "up: reads a machine's home once for the run" "" \
  "$(jq -c 'select(.[0] == "exec")' $STUB_HC/calls | sort | uniq -d)"

# A project layer's roots do not change the targets whose orders up reads.
# rooted (order 2) opens after loose; it goes after ord (order 1) only when
# up finds ord's order through the user's roots.
mkdir -p $TMP/prj/Ord/.herdrtool $TMP/prj/Rooted/.herdrtool
print -r -- $'space: ord\norder: 1\nroles_cmd: ""\ntabs: [sh]' >$TMP/prj/Ord/.herdrtool/dft.herdrtool
print -r -- "space: rooted"$'\n'"order: 2"$'\n'"roles_cmd: \"\""$'\n'"tabs: [sh]"$'\n'"roots: [$TMP/nowhere]" >$TMP/prj/Rooted/.herdrtool/dft.herdrtool
jq -n '{spaces: [{id: "sp-o", name: "ord", machine: null, tabs: []}, {id: "sp-x", name: "loose", machine: null, tabs: []}]}' >$STUB_LS
jq '.spaces += [{id: "sp-r", name: "rooted", machine: null, tabs: []}]' $STUB_LS >$TMP/ls-new.json
reset
(cd $TMP/prj/Rooted && STUB_LS_NEW=$TMP/ls-new.json $HERDRTOOL cfg up >/dev/null)
check "up: the orders it reads come from the user's roots alone" "sp-r 2" \
  "$(jq -r 'select(.[0] == "space.move") | .[index("--id") + 1] + " " + .[index("--index") + 1]' $STUB_LOG)"
rm -rf $TMP/prj/Ord $TMP/prj/Rooted
