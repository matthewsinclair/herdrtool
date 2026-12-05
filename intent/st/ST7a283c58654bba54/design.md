# Design: herdrtool ctl

The source is section 4 of gladstone-desk's handover of 2026-12-04. hv agreed it, and on the same day ruled on its open points and on vc's correction to `compact`. The language is zsh (hv, 2026-12-04). vc brings Rust back to hv if ctl needs `hc`'s live API (`hc connect`, `hc events`) for timing that polling cannot give, or if real runs show races.

herdrtool 0.5.0 ships ctl, after the rename ships alone as 0.4.0 (ST35d95d8e3c3813ca).

## The split

- `hc` (herdr-core) keeps its single-terminal verbs: ls, read, keys, send and wait.
- `herdrtool ctl <recipe> [selectors] [--dry-run]` selects the terminals and runs the recipe on each. Its behaviour is deterministic.
- Skills such as /estate-fold keep the policy: whom to act on, when and why. They call `herdrtool ctl`.

## Selectors

- `--where <glob>`, `--role`, `--agent`, `--exclude-file` and `--machine`.
- `--terminal t4q,t55` and `--seat laksa/vc`: hv's answer to open point 1. ctl resolves a seat to its terminals, and reports per terminal with the seat beside it.
- The default is the Claude terminals on this machine, less the exclude list. A remote machine needs `--machine`.
- ctl never selects its caller's own terminal (`$HC_TERMINAL_ID`).

## Recipes

Each recipe has a precondition, a postcondition and a timeout. The `compact` row has vc's correction (review item 1), which hv agreed on 2026-12-04.

| Recipe    | Precondition         | Act                               | Postcondition                |
| --------- | -------------------- | --------------------------------- | ---------------------------- |
| `slash`   | Claude, idle         | type `/<cmd>` by keys, then Enter | the screen shows the result  |
| `compact` | Claude, idle         | type `/compact`, then Enter       | the screen shows `Compacted` |
| `exit`    | Claude               | Escape, `/exit`, Enter            | the agent is not claude-code |
| `stage`   | a shell              | `clear`, type a line, no Enter    | the line is on the screen    |
| `start`   | a shell, line staged | Enter                             | the agent is claude-code     |
| `message` | Claude               | `hc send`                         | the text is delivered        |

## Output

One line per terminal, as a table or as JSON. The exit code is not zero if any terminal fails. Runs go in parallel, with a bound.

## Safety

- Refuse a terminal that shows a permission prompt ("Do you want to proceed?"). Never answer one.
- Answer only known dialogs, by an exact screen match, eg Remote Control's "Continue".
- Check the program first: never type `/exit` into a shell, and never type a start line into a running Claude.
- `--when idle` waits for idle before it acts.

## hv's rulings on the open points

hv ruled on 2026-12-04 in vc's live chat ("1 yes"), and agreed the Desk's recommendation on each point. Point 1 is under Selectors.

2. A terminal's role comes from its Herdr tab name, read live. `herdrtool cfg up` names the tabs from `roles_cmd`, so the config stays the one source. ctl refuses a tab name that the space's config does not list as a role.
3. Make no ask to Herdr upstream for a selector on `hc keys` now. `hc` stays single-terminal, and ctl loops. Ask upstream only if the loop is too slow or racy.
4. The exclude list lives in herdrtool's own config, `~/.config/herdrtool/config.yaml`, under an `exclude` key. Molt-matts holds it, as it holds the spaces. Skills add to it only with `--exclude-file`. The estate-fold skill's `exclude.conf` goes away.

## vc's review, 2026-12-04

Read against the Desk's scripts and `hc` 0.1.23.

1. `compact` ends on the screen line `Compacted`, not on idle. compact-cycle.zsh records why: a wait for idle returns while /compact runs, and the next command then queues in the prompt (issue Ic25b945, as the script cites it). The wait starts before the Enter, so the line cannot come first. `hc wait --output` is documented "for programs, not agents", so the script uses behaviour that `hc` does not promise. A screen match by `hc read` is the fallback.
2. A script becomes one call only if one call can run recipes in sequence on each terminal: compact, then `/in-session` (compact-cycle.zsh); exit, then stage (exit-stage.zsh). A terminal stops at its first failed step, and the others go on.
3. `stage` types a different line on each terminal, eg `intent claude start <role>`. The line takes fields of its terminal, eg `{role}` and `{seat}`.
4. `hc ls` shows a Claude terminal as `done` after its turn ends, and other ready ones as `idle`. ctl takes both as ready. `hc send --if idle` types only when the status is exactly `idle`, so it is not ctl's only check.
5. teams.zsh lists the selection and acts on nothing. ctl does the same with a recipe that has no act, eg `ctl ls`, with the columns team, seat and terminal.
6. `hc ls` gives each terminal's `agent` and `status`. The precondition comes from these, and ctl reads the screen only to find a dialog.
7. vc proposes that a seat resolves through cfg: the project's folder under `roots`, its config's `space`, then the tab whose name is the seat's moniker.
8. vc proposes zsh, with one worker process per terminal under `xargs -P` for the bound. Each worker prints one JSON line, and ctl builds the table or the JSON from these lines.

## As built, 2026-12-04

vc built ctl on the branch `ctl`, for herdrtool 0.5.0. This section says where the build differs from the design above, and what it adds.

- The syntax is `herdrtool ctl <recipe> [arg] [then <recipe> [arg]]... [selectors] [options]` (review item 2). `ls` stands alone.
- A team is a Herdr space, and a seat is one of its tabs. `--seat <team>/<seat>` takes a team by a project folder's name in lowercase, a `spaces/` file's name, or the Herdr space. The seat must be a role in the team's config (point 2).
- A text can hold the fields `{terminal}`, `{team}`, `{seat}` and `{role}` (review item 3). ctl fills in `{role}` only for a seat that is a role.
- With no `--terminal` and no `--seat`, ctl takes the Claude terminals on this machine. For a chain that starts with `stage` or `start`, it takes shells, and for `start` only the shells that `stage` labelled. A terminal that `--terminal` or `--seat` names is taken whatever program it runs, and the recipe checks the program.
- The exclude list is zsh globs on `<team> / <seat>`, in `config.yaml`'s `exclude` key and in each `--exclude-file` (point 4). ctl refuses an excluded terminal that `--terminal` or `--seat` names.
- Ready means that `hc ls` shows `idle` or `done` (review item 4). The precondition reads the screen too (this changes review item 6): it refuses a permission prompt, and it tests text in Claude's prompt line.
- `slash`, `compact`, `exit` and `stage` type with `hc keys`. It types only letters, digits, spaces and the marks `` - = [ ] \ ; ' , . / ` ``, so ctl refuses a text with another character before it presses a key.
- ctl presses Enter only after the prompt line shows exactly the typed text. It waits up to 2 s for Claude to draw the keys.
- Text in Claude's prompt line gets the one-key test of hv's decision 4. Claude Code shows greyed-out placeholder text there: "Try ..." in a new session, and a suggested prompt after a turn. ctl presses `/` and reads the line. A placeholder gives way to the `/`, and a draft keeps it. Backspace takes the `/` out again. ctl goes on after a placeholder, and refuses a draft. If the line does not change, ctl presses nothing more, and the step fails.
- `stage` puts the labels `herdrtool.staged` and `herdrtool.line` on the terminal. `start` presses Enter only where the labels are and the line is still on the screen, and then takes the labels off.
- `stage` waits until the screen has not changed for 2 s before its first key. In the live run, right after Claude's `/exit`, the shell lost the keys of `clear` and Enter.
- `start` passes only when Claude runs and its prompt line is on the screen. Until then it answers a listed dialog.
- Dialogs: `config.yaml`'s `dialogs` list holds `{name, match, keys}` entries, and none ships, because the exact text of Remote Control's dialog is not known (safety item 2). After an act, a permission prompt fails the step, a listed dialog gets its keys, and any other dialog that `hc` shows as `blocked` fails the step. ctl waits 2 s after a listed dialog shows before it answers. In the live run, the folder-trust dialog lost a key that came at once. Before an act, ctl answers no dialog.
- The results are `ok`, `refused` (a precondition does not hold), `failed` (ctl acted, and the postcondition did not come in time) and `would` (a dry run). The exit status is 0 when every terminal passes, and 2 for a usage error. It is 1 when a terminal is refused or fails, and when a recipe that acts matches no terminal: an act that did nothing does not pass. `ls` that matches no terminal exits 0. The table has the columns team, seat, terminal, result and detail. `--json` gives one line for each terminal: `{team, seat, terminal, ok, result, step, detail, at}`. One function makes every result, so a refusal has the same keys.
- The limits are: `slash` 60 s, `compact` 900 s, `exit` 60 s, `stage` 30 s, `start` 120 s, `message` 120 s, and 900 s for `--when idle`. `--timeout` sets every limit. `--jobs` (default 8) is the bound.
- `hc send` wraps a message as `<hc from="<the caller's terminal>">...</hc>`, so the receiving Claude can see who sent it.
- test/ctl.zsh runs ctl against test/stub-hc.zsh, a stand-in for `hc`. vc also ran every recipe on scratch Claudes in `~/Devel/scratch`, and each one passed after three fixes: the 2 s dialog wait, the prompt line in `start`'s postcondition, and the still-screen wait in `stage`.
- The worker keeps `hc`'s stderr apart from its JSON answer, and an answer that it cannot read fails the step. The shell critic found the fault, and vc reproduced it: when `hc` put a notice on stderr, `exit` reported "Claude stopped" while Claude still ran.
- A zsh error in a worker gives a failed result that says so. The worker's EXIT trap writes it.
- `cmd_ctl` calls one function for each step (IN-AG-THIN-COORD-001). `ctl_why` holds the rules of the selection, and reads no terminal.
- The live run found two races, and a wait in zsh fixed each of them. So vc does not bring Rust back to hv now.

## cfg's critic pass, 2026-12-04

hv's decision 6 put the fixes of the shell critic's findings in cfg into 0.5.0. vc made them on branch `ctl` as 8b04a9f, in package 3d242c5c. This section lists each finding and its fix.

- A failed read went on with empty data. err_return does not see the status of a `for` word list, a nested `$(...)`, a `local x=$(...)`, or an earlier substitution in an array assignment. Each substitution is now an assignment on its own line. Each read of roles_cmd, yq, herdr-app or hc stops cfg with exit 1 and a reason. The reads were in tabs_jsonl, all_targets, space_orders, cmd_ls, cmd_discover, sort_spaces, space_file, load_space, running_tabs and terminal_cwd.
- `discover --yes` could empty a user's tab file. A failed running_tabs left no open tabs, so every configured tab looked closed. discover now stops before it asks.
- `up` split a tab name or an argv word that holds a space, dropped an empty argv word, and passed an empty folder when on_machine failed. Each value is now quoted, `"${args[@]}"` keeps an empty word, and `up` resolves every folder before its first call to herdr-app.
- `print -l` without `-r` changed each backslash in the JSON that discover wrote back. discover now changes the tab list only through jq, and finds a tab by its name, not by the text of its JSON.
- discover_new's `A && B || C` gave `folder: ~` when hc could not reach the machine. It is an `if` now, and machine_home stops cfg first.
- Each concern has one home. usage_error in lib/common.zsh reports a usage error for every verb, on stderr with exit 2; `cfg discover --to x` exited 1 before. cfg_tabs is the one tab filter. tilde_home, with an optional home, replaces five copies of the `~` form, two of which did not check for the `/` after the home.
- PFIC: tabs_add, tabs_remove, tabs_open_order and tabs_order are pure jq functions on the tab list. discover_known asks and writes.
- config_json takes its layers as arguments. all_targets passes none, so a project's own `roots` no longer changes what the sort after `up` sees.
- The REMOTE_HOME cache never kept a value, because remote_home ran inside `$(...)`. machine_home runs in the main shell, so cfg asks hc for a machine's home once in a run.
- test/cfg.zsh has 27 new tests. test/run.zsh gives 131 passed, 0 failed at 8b04a9f.

## The checks before the cut, 2026-12-04

hv's decision 13 starts the release. vc runs AC-01947802.4 and AC-01947802.1 on the code that ships, and stops if a check fails. The code that ships is ctl at 8b04a9f, because main has no change outside `intent/` since ctl branched.

AC-01947802.4 passes. At 18:31Z vc ran the installed 0.4.0 and 8b04a9f in adjacent pairs on rhadamanth's real config and Herdr: `cfg ls`, `cfg show` on each of the 13 listed targets, and `cfg discover --all --dry-run`. All 15 pairs exit 0 with the same output.

AC-01947802.1 fails. vc made `~/Devel/scratch/herdrtool-live`, with a config for the space scratch/herdrtool-live, the role tabs s1 and s2, and `tabs: []`. The `cfg up` of 8b04a9f opened it at 18:33Z, with the shells t10b and t10c. It also moved the space matts@rhadamanth to place 1, because `up` sorts the spaces. Each ctl call named `--terminal t10b,t10c`, and `ctl ls` showed only those two.

- From 18:34Z each recipe passed on both terminals: `stage claude`, `start`, `ls --json`, `message` with `--jobs 1`, the chain `compact then slash clear` with `--when idle`, and `exit`. After `exit`, `ls` showed the two shells again.
- vc then ran `stage claude then start`, which passed. Then vc ran the chain `exit then stage claude then start then exit` with `--when idle`, to test `stage` right after `/exit`. t10c passed it. On t10b, `exit` passed with "Claude stopped; zsh runs now", and then `stage` failed with "the line is not on the screen after 30s". hc then showed claude-code in t10b, and its screen showed a new Claude session with `claude` in Claude's prompt line.
- So `stage` typed into a running Claude, and ctl's help says that ctl never does that. Before its keys, `stage` checks only that hc names a shell. It then presses Ctrl+C, `clear`, Enter and the line. vc has not found what started the new Claude. In `stage`, ctl presses no Enter after the line, and the chain stopped at `stage` on t10b.
- At 18:37:44Z and 18:37:47Z the two shells exited with code 0, and the space was gone from Herdr. vc sent nothing to them after 18:35Z, so someone else closed them.

The cut stops here, by decision 13.

### The cause, 2026-12-04

hv's decision 15 has vc find the cause before the cut. vc opened scratch/herdrtool-live again at 18:41Z, with the shells t10f and t10g. No other person or seat touched them. vc followed each one with `hc events`, and found two faults in ctl.

- `stage` types before the shell reads input. The fault came again in the first round, on t10g. `exit` passed, and `stage` failed after 30 s. The screen showed `^Cclear`, then `claud%`, then the shell's prompt with `de`. hc names the shell as the foreground program as soon as Claude's process ends. hc gives no sign of when the shell starts to read input. In three runs, the empty prompt came 2.3 s, 1.0 s and 1.9 s after `exit` passed. `stage` waits only until the screen is still for 2 s, and the screen is still in that gap. So the keys can come while the terminal is in its cooked mode. The terminal then echoes them, and the interrupt of Ctrl+C drops some of them. The new Claude in t10b is another result of the same race, but vc has not repeated its exact course.
- `--when idle` waits the full limit on a Claude that is already ready. `hc wait` waits for the next time that a Claude stops working. On an idle Claude, `hc wait --timeout 5` came back after 5.01 s, with the reason timeout and the status idle. `wait_idle` calls `hc wait` without a check of the status first. So on a ready Claude it waits 900 s, and then it refuses with "Claude still works". At 18:45Z a `ctl exit --when idle` waited for more than 5 minutes. Each earlier pass with `--when idle` came while Claude still worked.

The first space's two shells ended at 18:37:44Z and 18:37:47Z with the reason "exited" and the code 0. `cfg down` ends a terminal with the reason "killed" and the code 1, as at 18:54Z. So a person or a program closed those two shells by hand. The Desk says that it did not.

The fix, on branch ctl, with tests in test/ctl.zsh against the stand-in for `hc`:

- `wait_idle` reads the status first, and goes on at once when it is idle or done. It waits for `hc` in short steps, and reads the status again after each step, so that it does not miss a stop that comes before `hc wait` starts.
- `stage` types nothing until the shell reads input. hc gives no direct sign of this, so `stage` presses a key that the shell's line editor and the terminal's cooked mode show in different ways, eg Ctrl+L, and types the line only after the line editor has answered it.
- Then vc runs the whole live run again, with `exit then stage` many times, and asks hv again before the cut.

### The fix, 2026-12-04

The fix is two commits on branch ctl, cd36e00 and 3a1e4ba. They are not pushed.

- `stage` presses Ctrl+L, and waits until the screen is still. When that screen shows no `^L`, the shell reads keys: the terminal echoes `^L`, and a line editor clears the screen and draws its prompt again. Otherwise `stage` presses Ctrl+L again, while `hc` still names a shell. Then it presses Ctrl+E and Ctrl+U, and types the line.
- `stage` takes only zsh, bash, fish, tcsh and nu, the shells whose Ctrl+L clears the screen. It refuses another shell before any key.
- `wait_idle` reads the status first. It goes on when Claude is idle or done, or when the terminal runs another program. Otherwise it waits with `hc wait` in steps of at most 10 s, and reads the status again after each step. A dialog holds Claude until the limit, as before. `hc wait` 0.1.23 exits 0 at the end of a step, with the reason timeout.
- The stand-in for `hc` acts out a shell that reads keys some seconds after `/exit`, and a program that starts there first. Its plain wait takes its full timeout when no stop comes, as `hc`'s does.

The suite gives 143 passed and 0 failed. On 8b04a9f, 9 of the new and changed checks fail. On cd36e00, the 3 checks that 3a1e4ba adds fail. The shell critic reviewed cd36e00, and then the change after it. vc acted on each finding.

### The second live run, 2026-12-04

AC-01947802.1 passes. vc opened scratch/herdrtool-live again, and named only its two shells in each ctl call. The run was the first run's recipe sequence: `stage claude`, `start`, `message` with `--jobs 1`, `compact then slash clear` with `--when idle`, `exit`, `stage claude then start`, and `exit then stage claude then start then exit` with `--when idle`. Then it ran rounds of `stage claude then start` and `exit then stage claude` with `--when idle`.

- On cd36e00, from 19:39:29Z to 19:44:11Z on t10h and t10j, 15 rounds: all 38 ctl calls exited 0, with each terminal ok. That is 32 stages right after `/exit` with no fault.
- On 3a1e4ba, from 19:51:29Z to 19:53:04Z on t10k and t10m, 3 rounds: all 14 calls exited 0, with each terminal ok.
- Each call with `--when idle` took 7 to 16 s. The times come in steps of about 2 s, one for each wait for a still screen.
- Each scratch Claude ended with `/exit` by keys, and `cfg down` closed the space, at 19:47Z and 19:53Z.

### Two cfg faults, 2026-12-04

The live runs showed two faults in `cfg`. Both are in 0.4.0, which runs now, so 0.5.0 does not make them worse.

- `cfg up` moves every open space to its configured place. The README, and hrdrcfg 0.3.0's commit da9c289, say that `up` puts only the new space in its place, and that `sort` moves every open space. `cmd_up` calls `sort_spaces`. So each `cfg up` can change hv's Herdr layout. At 18:33Z it moved matts@rhadamanth to place 1.
- `cfg down` asks for `--yes` when only shells run. It reads the `app` field of `herdr-app ls`, and Herdr keeps `claude-code` there after Claude ends. `hc ls` names the shell.

hv's decision 16 has vc fix both before the cut. On branch ctl, 00e79ec and 242d701 fix them: `up` now moves only the new space, before the first other open space of its machine with no order or a higher one, and `down` asks only where `hc` names Claude. The suite gives 149 passed and 0 failed, and the 4 new behaviour checks fail on the code before. On 00e79ec, AC .4 passes again (16 of 16 pairs). A live `cfg up` left every other space in its order, and `cfg down` closed the space with no `--yes` after Claude ended, at 04:04Z on 2026-12-05.
