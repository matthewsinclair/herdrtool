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

| Recipe    | Precondition         | Act                               | Postcondition                  |
| --------- | -------------------- | --------------------------------- | ------------------------------ |
| `slash`   | Claude, idle         | type `/<cmd>` by keys, then Enter | the screen shows the result    |
| `compact` | Claude, idle         | type `/compact`, then Enter       | the screen shows `Compacted`   |
| `exit`    | Claude               | Escape, `/exit`, Enter            | the agent is not claude-code   |
| `stage`   | a shell              | `clear`, type a line, no Enter    | the line is on the screen      |
| `start`   | a shell, line staged | Enter                             | the agent is claude-code       |
| `message` | Claude               | `hc send`                         | the text is delivered          |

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
