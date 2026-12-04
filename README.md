# herdrtool

Tools for [Herdr](https://herdr.dev). Each tool is a verb, and each verb has a short name and a long one:

- `herdrtool cfg` (or `config`) opens a Herdr space from its own config: one command builds the space and its tabs, another closes it. Keep only the spaces you are working in open, instead of every project at once. And when you change a space by hand in Herdr, `discover` offers to write the change back.
- `herdrtool ctl` (or `control`) acts on many Herdr terminals with one command, for an LLM or a skill. It comes in a later release.

```
$ cd ~/Devel/prj/Molt
$ herdrtool cfg up            # build the space, or show it if it is already open
$ herdrtool cfg down          # close it (asks first if an agent is running in it)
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
- `roots`: folders `ls` and `discover --all` search for projects: each folder itself, and its children, that hold `.herdrtool/`.

On another machine, a folder is the same path under that machine's home, so it must sit under `$HOME` here.

## discover

`herdrtool cfg discover` compares an open space with its config and offers each difference, one question at a time:

- `+` a tab open in Herdr and in no config: add it, after the open tab before it, with its folder if that is not the root.
- `-` a configured tab not open: remove it from the config (default: keep).
- `~` the configured tabs in another order than Herdr's: take Herdr's.
- `.` a role tab not open: reported only. Role tabs come from `roles_cmd` and are never written.

It writes `tabs` whole, because lists replace rather than merge: to `.herdrtool/<user>.herdrtool` in a project (`--to dft` for the project's defaults), or to the `spaces/` file. `--dry-run` only reports; `--yes` accepts everything; with no terminal to ask on, it declines.

`herdrtool cfg discover --all` does this for every open space, and offers a new `spaces/` file for an open space no config describes: its folder is its first tab's, its tabs are Herdr's, each with its folder where that differs. A tab's folder is where its shell is now, which for an agent started from somewhere else may not be where it belongs: read what it proposes.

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
```

`~/Devel/prj/Molt/.herdrtool/dft.herdrtool`:

```yaml
space: devel/molt
```

`herdrtool cfg up` in Molt then opens `devel/molt` with tabs `vc dc cc ac sh outs`, each a shell in the Molt root, and `outs` running `intent expl outs`.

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

zsh, [jq](https://jqlang.org), [yq](https://github.com/mikefarah/yq) v4, and Herdr's `herdr-app` and `hc` on `PATH`. `HERDRTOOL_HERDR`, `HERDRTOOL_HC`, `HERDRTOOL_CONFIG` and `HERDRTOOL_SPACES` name others.

## Tests

```
$ zsh test/run.zsh
```

They run herdrtool against stand-ins for `herdr-app` and `hc`, and never touch a real window.

## Licence

MIT. See `LICENSE`.
