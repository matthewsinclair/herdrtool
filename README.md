# herdrtool

Tools for [Herdr](https://herdr.dev). Each tool is a verb, and each verb has a short name and a long one:

- `herdrtool cfg` (or `config`) opens a Herdr space from its own config: one command builds the space and its tabs, another closes it. Keep only the spaces you are working in open, instead of every project at once. And when you change a space by hand in Herdr, `discover` offers to write the change back.
- `herdrtool ctl` (or `control`) acts on many Herdr terminals with one command. It compacts a team of Claude Code sessions, gives them a slash command, stops them and starts them again, or sends them a message. It checks each terminal before it acts, and checks the result after. An LLM, a skill or a person can use it.

```
$ cd ~/Devel/prj/Molt
$ herdrtool cfg up            # build the space, or show it if it is already open
$ herdrtool cfg down          # close it (asks first if Claude is running in it)
$ herdrtool cfg show          # print the space and tabs it would build; change nothing
$ herdrtool cfg ls            # every configured space, open or closed
$ herdrtool cfg sort          # put the open spaces in their configured order
$ herdrtool cfg discover      # compare what Herdr runs with the config; offer each change
$ herdrtool cfg init          # write a starter .herdrtool/dft.herdrtool
$ herdrtool cfg up matts@box  # a space that is not a project, by name
```

## Two kinds of space

- **A project** holds its config in `.herdrtool/` at its root, committed with it. `up`, `down`, `show` and `discover` find it the way git finds a repository: the nearest folder at or above the current one that holds `.herdrtool/`. Or name the folder.
- **A space that is not a project** (a machine's agents, say) is one file in `~/.config/herdrtool/spaces/`, named for the space (`matts@box.herdrtool`; a `/` in the name becomes `_`). Name it to `up`, `down`, `show` or `discover`.

## Config

YAML layers, each laid over the one before (maps merge, lists are replaced whole):

| File                                          | Whose                    | Holds                                                    |
| --------------------------------------------- | ------------------------ | -------------------------------------------------------- |
| `~/.config/herdrtool/config.yaml`             | the user's               | defaults for every space, and `roots`                    |
| `<project>/.herdrtool/dft.herdrtool`          | the project's, committed | the project's own settings                               |
| `<project>/.herdrtool/<user>.herdrtool`       | one user's, committed    | that user's overrides (`<user>` is `$USER`)              |
| `~/.config/herdrtool/spaces/<name>.herdrtool` | the user's               | a space that is not a project, in place of the two above |

Keys:

- `space`: the Herdr space name. Default: the project folder's name, lowercased.
- `machine`: the Herdr machine the space lives on (`hc machine ls`). Default: this one.
- `order`: a whole number, the space's place in Herdr's list of spaces. Lowest first, then spaces with no order, as Herdr has them. `up` puts a new space in its place, and `sort` puts every open space in its place. Herdr keeps each machine's spaces together, this one's first, so the order applies within each machine.
- `folder`: a `spaces/` file's root folder. Default: `~`. A project's root is its own folder.
- `roles_cmd`: a shell command, run in the root, that prints one role per line. Each role becomes a tab of that name, before `tabs`. `""` for none. herdrtool does not know or care where roles come from.
- `roles_order`: roles to put first, in this order; any others follow in the order printed.
- `tabs`: tabs after the roles. Each is a name (a shell in the root), or `{name, run, folder}`: `run` is a command line (split as the shell splits words; no pipes) or a list of words; `folder` is relative to the root, absolute, or `~/...`.
- `roots`: in `config.yaml` only. The folders that `ls` and `discover --all` search for projects: each folder itself, and its children, that hold `.herdrtool/`.
- `exclude`: for ctl, in `config.yaml` only. zsh globs that ctl matches against a terminal's place in Herdr, `<team> / <seat>`. ctl never acts on a terminal whose place matches one.
- `dialogs`: for ctl, in `config.yaml` only. The dialogs that ctl may answer, as a list of `{name, match, keys}` or `{name, match, choose}`. When the screen holds an entry's `match` text, ctl presses its `keys` (`hc keys` names, eg `enter`), or chooses the option of the dialog's menu that the zsh glob `choose` matches. Default: none.
- `project`: for ctl, in a team's config. The value of the field `{project}`. Default: a project's folder name, lowercased. A `spaces/` file has none unless it sets one.

On another machine, a folder is the same path under that machine's home, so it must sit under `$HOME` here.

## discover

`herdrtool cfg discover` compares an open space with its config and offers each difference, one question at a time:

- `+` a tab open in Herdr and in no config: add it, after the open tab before it, with its folder if that is not the root.
- `-` a configured tab not open: remove it from the config (default: keep).
- `~` the configured tabs in another order than Herdr's: take Herdr's.
- `.` a role tab not open: reported only. Role tabs come from `roles_cmd` and are never written.

It writes `tabs` whole, because lists replace rather than merge: to `.herdrtool/<user>.herdrtool` in a project (`--to dft` for the project's defaults), or to the `spaces/` file. `--dry-run` only reports; `--yes` accepts everything; with no terminal to ask on, it declines.

`herdrtool cfg discover --all` does this for every open space, and offers a new `spaces/` file for an open space no config describes: its folder is its first tab's, its tabs are Herdr's, each with its folder where that differs. A tab's folder is where its shell is now, which for an agent started from somewhere else may not be where it belongs: read what it proposes.

## Errors

A read that fails stops cfg with exit 1, and puts the reason on stderr. The reads are a `roles_cmd`, a config file, and the answers of `herdr-app` and `hc`. `up` reads every tab before it opens the space, and `discover` reads all that it compares before it asks. So neither acts on part of a read. A usage error exits 2, with the reason on stderr.

## ctl

```
$ herdrtool ctl ls                                # the Claude terminals on this machine
$ herdrtool ctl compact --seat molt/vc            # compact one seat
$ herdrtool ctl compact then slash in-session --where 'devel/*'
$ herdrtool ctl exit then stage 'intent claude start {role}' --where 'devel/molt / *'
$ herdrtool ctl start                             # press Enter where stage left a line
$ herdrtool ctl message 'fold now' --where 'devel/molt / *' --when idle
$ herdrtool ctl compact --dry-run                 # say what would happen; act on nothing
$ herdrtool ctl slash in-session then slash 'rename {project}-{seat}' then slash rc
```

The last line is for a change of the claude.ai account that Claude Code is signed in with. The first input to each session then opens a menu, which two `dialogs` entries answer (see Safety). The copy gives the session a new name and turns Remote Control off, so the line names the session again and starts Remote Control.

### Teams and seats

Herdr shows each terminal's place as `<space> / <tab>`. ctl calls the space a team and the tab a seat. A seat is a role when the team's config lists it, through `roles_cmd`. `--seat` takes a team by one of three names: a project folder's name in lowercase (`molt`), a `spaces/` file's name, or the Herdr space (`devel/molt`).

### Which terminals

With no `--terminal` and no `--seat`, ctl takes every Claude Code terminal on this machine. For `start`, it takes each shell where `stage` typed a line. A selector narrows the set, and a terminal must match each selector that is given:

| Selector                     | Takes                                                               |
| ---------------------------- | ------------------------------------------------------------------- |
| `--terminal <t>[,<t>...]`    | these terminals: `t4q`, or `kovacs/t12` on another machine          |
| `--seat <team>/<seat>[,...]` | these seats; each seat must be a role in its team's config          |
| `--where <glob>`             | the terminals whose place, `<team> / <seat>`, matches this zsh glob |
| `--role <role>[,...]`        | the seats that are this role in their team's config                 |
| `--agent <name>\|any`        | the program that `hc ls` shows, or `any`                            |
| `--machine <name>`           | that machine's terminals, in place of this machine's                |
| `--exclude-file <file>`      | more globs to leave out, one a line                                 |

`--agent` defaults to `claude-code`, or to a shell when the first recipe is `stage` or `start`. A terminal that `--terminal` or `--seat` names is taken whatever program it runs, and the recipe then checks the program.

ctl never takes its caller's own terminal (`$HC_TERMINAL_ID`), or a terminal whose place matches a glob in `exclude` or in an `--exclude-file`. When `--terminal` or `--seat` names one of these, ctl refuses it and says why.

### Recipes

A recipe is one act on a terminal. Join recipes with `then`: each terminal runs them in order, and stops at the first one that is refused or fails. ctl works on 8 terminals at once (`--jobs <n>`).

| Recipe           | Needs first                      | Does                                                                                                 | Checks after                                 | Limit |
| ---------------- | -------------------------------- | ---------------------------------------------------------------------------------------------------- | -------------------------------------------- | ----- |
| `ls`             | nothing                          | lists the selected terminals, and acts on none                                                       |                                              |       |
| `slash <cmd>`    | Claude, ready                    | types `/<cmd>`, then presses Enter                                                                   | Claude takes it                              | 60 s  |
| `compact`        | Claude, ready                    | types `/compact`, then presses Enter                                                                 | the screen shows `Compacted`                 | 900 s |
| `exit`           | Claude                           | presses Escape, types `/exit`, then presses Enter                                                    | Claude has stopped                           | 60 s  |
| `stage <line>`   | zsh, bash, fish, tcsh or nu      | presses Ctrl+L until the shell reads keys, then Ctrl+E and Ctrl+U, then types the line with no Enter | the line is on the screen                    | 30 s  |
| `start`          | a shell with a line from `stage` | presses Enter                                                                                        | Claude runs, and its prompt is on the screen | 120 s |
| `message <text>` | Claude                           | sends the text with `hc send`                                                                        | `hc` delivered it                            | 120 s |

Ready means that `hc ls` shows `idle` or `done`. ctl refuses a Claude that is not ready. With `--when idle`, it waits up to 900 s for Claude to be ready before each act. `--timeout <s>` sets every limit.

A `<cmd>`, `<line>` or `<text>` can hold the fields `{terminal}`, `{team}`, `{seat}`, `{role}` and `{project}`. `{role}` is the seat, and ctl fills it in only where the team's config lists the seat as a role. So `stage 'intent claude start {role}'` stages each seat's own start line.

`{project}` is the team's project folder's name in lowercase: `laksa` for `devel/laksa`. Where a team's sessions take another name, the team's config sets it with the key `project`, eg `project: papillon` in the project's `.herdrtool/dft.herdrtool`. ctl refuses a terminal whose team no config describes, and a terminal whose team is a `spaces/` file with no `project` key. So `slash 'rename {project}-{seat}'` gives each seat its session's name, eg `laksa-vc`.

`slash`, `compact`, `exit` and `stage` type with `hc keys`, which types only letters, digits, spaces and the marks `` - = [ ] \ ; ' , . / ` ``. ctl refuses a text with another character before it presses a key.

`stage` and `start` work as a pair. `stage` presses Ctrl+L to learn that the shell reads keys, so it takes only a shell whose Ctrl+L clears the screen, and refuses another shell before any key. `stage` types the line into the shell, does not press Enter, and puts the labels `herdrtool.staged` and `herdrtool.line` on the terminal. `start` presses Enter only in a labelled terminal whose screen still shows the line, and then takes the labels off. So `exit then stage` stops a team and leaves each start line ready, and a later `start` starts the team again.

### Safety

ctl does not act on a terminal when:

- a permission prompt or another dialog waits for an answer: `hc` shows `blocked`, or the screen shows "Do you want to proceed?";
- Claude's prompt line holds a person's draft;
- the terminal runs the wrong program for the recipe. ctl never types `/exit` into a shell, and never types a line into a running Claude.

Text in Claude's prompt line can be a person's draft, or Claude Code's greyed-out placeholder: a suggested prompt after a turn, or `Try "..."` in a new session. `hc read` gives the screen with no colour, so ctl tests the text with one key before it acts. ctl presses `/` and reads the line. A placeholder gives way to the `/`, and a draft keeps it. ctl then presses Backspace to take the `/` out again. It goes on after a placeholder, and refuses a draft. If the line does not change after the `/`, ctl presses nothing more and the step fails, because a Backspace then could take a character from a draft.

Before it presses Enter, ctl checks that the prompt line holds exactly the text it typed. If it does not, ctl does not press Enter, and the step fails.

ctl answers a dialog only when the screen holds the `match` text of an entry in `dialogs`, at most once in each step. An entry presses its `keys`, or chooses an option of the dialog's menu by its text with `choose`, a zsh glob. An entry takes one of the two, not both:

```yaml
dialogs:
  - name: a name for the result's detail
    match: the exact words the dialog shows
    keys: [enter]
  - name: another account
    match: This session belongs to another account
    choose: Copy to * and continue
  - name: copy this session
    match: Copy this session to
    choose: Continue
```

Claude Code shows the last two dialogs at the first input to a session that another claude.ai account started. The first entry copies the session to the account that is signed in now. The second confirms the copy, as its menu selects "Go Back" first. The first selection of the account menu differs from session to session, and can be "Exit Claude Code", so a fixed Enter does not serve.

For a `choose` entry, ctl reads the menu below the last line that holds the `match` text, and only where that line is below Claude's prompt line: the prompt line starts with `❯` too, and text above it is on the screen, not in a dialog. Claude marks the selected option with `❯`. ctl presses up or down one key at a time, reads the menu after each key, and presses Enter only when the option that the glob matches is selected. When no option matches, or more than one, the step fails and ctl presses nothing on the menu. When the selection does not move after a key, the step fails and ctl presses nothing more.

ctl never answers a permission prompt. `--dry-run` checks what each terminal needs first, and says what ctl would do. It presses no key.

### Output

ctl prints a table with a line for each terminal: its team, seat, terminal, result and detail, sorted by team and seat. The result is `ok`, `refused` or `failed`, or `would` in a dry run. `ls` prints the team, seat, terminal, agent and status of each terminal, and puts each refusal on stderr. `--json` prints one JSON object a line in place of the table. Each object has the keys `team`, `seat`, `terminal`, `ok`, `result`, `step`, `detail` and `at`, the time of the result in UTC.

The exit status is 0 when every terminal passes. It is 1 when a terminal is refused or fails, and when a recipe that acts matches no terminal. It is 2 for a usage error.

## Example

`~/.config/herdrtool/config.yaml`, with roles from [Intent](https://github.com/matthewsinclair/intent)'s whiteboard:

```yaml
roles_cmd: intent wb status --json 2>/dev/null | jq -r '.[] | select(.moniker != "hv") | .moniker'
roles_order: [vc, dc, ic, cc, ac]
tabs:
  - sh
  - name: outs
    run: intent expl outs
roots: [~/Devel/prj, ~/Devel/client/acme, ~/Devel/client/acme/initiatives]
exclude: ["estate/*", "matts@*"]
```

`~/Devel/prj/Molt/.herdrtool/dft.herdrtool`:

```yaml
space: devel/molt
```

`herdrtool cfg up` in Molt then opens `devel/molt` with tabs `vc dc cc ac sh outs`, each a shell in the Molt root, and `outs` running `intent expl outs`. `herdrtool ctl` acts on the Claude terminals in those tabs, and never on a space whose name starts with `estate/` or `matts@`.

`~/.config/herdrtool/spaces/matts@box.herdrtool`, a machine's agents:

```yaml
space: matts@box
machine: box
folder: ~/Devel/agt
roles_cmd: ""
tabs:
  - name: box-sysadm
    folder: box-sysadm
  - term
```

## Requirements

zsh, [jq](https://jqlang.org), [yq](https://github.com/mikefarah/yq) v4, and Herdr's `herdr-app` and `hc` on `PATH`. ctl was built against `hc` 0.1.23. `HERDRTOOL_HERDR`, `HERDRTOOL_HC`, `HERDRTOOL_CONFIG` and `HERDRTOOL_SPACES` name others.

## Tests

```
$ zsh test/run.zsh
```

They run herdrtool against stand-ins for `herdr-app` and `hc`, and never touch a real window or terminal. `test/cfg.zsh` holds the tests for cfg, and `test/ctl.zsh` the tests for ctl.

## Licence

MIT. See `LICENSE`.
