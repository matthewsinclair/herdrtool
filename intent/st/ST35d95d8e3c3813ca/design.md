# Design: the move to herdrtool

hv ruled on 2026-12-04: the rename ships alone as herdrtool 0.4.0, in one cut-over window, and ctl follows as 0.5.0 (ST7a283c58654bba54). The language stays zsh.

## In this repo

vc committed this part as 270c296 on 2026-12-04, with no push.

- `bin/hrdrcfg` becomes `bin/herdrtool`, and it takes a verb. Each verb has a short name and a long name:
  - `cfg` or `config`: today's commands, up, down, show, ls, sort, discover and init.
  - `ctl` or `control`: in 0.4.0 it stops with "ctl is not in this release" and exit code 2. ST7a283c58654bba54 builds it.
  - `herdrtool --version` and `herdrtool --help` stay at the top level.
- The new names replace the old ones, with no shim:
  - `.hrdrcfg/` becomes `.herdrtool/`, and the suffix `.hrdrcfg` becomes `.herdrtool`, eg `.herdrtool/dft.herdrtool`.
  - `~/.config/hrdrcfg/` becomes `~/.config/herdrtool/`.
  - `HRDRCFG_HERDR`, `HRDRCFG_HC`, `HRDRCFG_CONFIG` and `HRDRCFG_SPACES` become `HERDRTOOL_HERDR`, `HERDRTOOL_HC`, `HERDRTOOL_CONFIG` and `HERDRTOOL_SPACES`.
- The code stays one file in 0.4.0, so the release in the window holds only the rename and the verbs. ST7a283c58654bba54 splits the file when ctl comes.
- test/run.zsh, README.md, the formula (`packaging/homebrew/herdrtool.rb`, with its homepage and url at matthewsinclair/herdrtool) and the logo's file name follow the new name. VERSION becomes 0.4.0.

## The cut-over window

The release reads only the new names. So the release, the Molt-matts config and the 8 projects change in one window. hv agreed this order on 2026-12-04.

The window opens on hv's word, after the cuts of Intent 3.6.2 and devbin 0.1.40 end: until each cut ends, no Intent or Devbin seat may write. It also waits for the cut of Molt 1.5.5, below. The Desk says when the cuts have ended, and routes each project's part to its vc.

Step 5 depends on a Molt release. rhadamanth runs Molt from brew, and the installed herdr liberator links `~/.config/hrdrcfg` by name. So `molt upgrade` makes the new link only when the installed Molt has the liberator change. molt-vc found this on 2026-12-04. hv ruled on it in molt-vc's window, as Molt's decision 76: Molt cuts 1.5.5, with the liberator change, after devbin's cut and before a client project's next release. In the window, after the brew swap, hv runs one `molt upgrade`.

hrdrcfg is installed only on rhadamanth, by brew from the tap matthewsinclair/hrdrcfg. kovacs and gyges have no hrdrcfg on the PATH and no `~/.config/hrdrcfg` (vc checked by ssh on 2026-12-04). Molt links the config only on rhadamanth: the herdr liberator is enabled only in rhadamanth's molt.toml, and gyges is later. The spaces on kovacs and gyges are built from rhadamanth, through `hc` and the `machine` key. So steps 1, 5 and 6 run on rhadamanth only.

1. Before the window: vc builds and commits the rename here, with no push. vc records the output of `hrdrcfg ls` on rhadamanth.
2. hv pushes, tags v0.4.0, and renames the tap to matthewsinclair/homebrew-herdrtool. vc edits the tap's formula and README.
3. After step 1, molt-vc changes Molt-matts and Molt's own space file:
   - Molt-matts: `config/hrdrcfg/` becomes `config/herdrtool/`, and `spaces/*.hrdrcfg` become `spaces/*.herdrtool`; `config/git/gitignore_global` lines 37 to 40 name `.herdrtool/*` and `!.herdrtool/dft.herdrtool`; `instances/rhadamanth/molt.toml` line 61.
   - Molt: its own `.herdrtool/dft.herdrtool`. The liberator change is not in the window: `liberators/herdr.sh` links `~/.config/herdrtool`, with its bats test, README.md, CHANGELOG.md and intent/llm/MODULES.md, in Molt 1.5.5.
4. Each other project's vc runs `git mv .hrdrcfg/dft.hrdrcfg .herdrtool/dft.herdrtool`, and changes "hrdrcfg" in the file's comment line to "herdrtool cfg": Conflab, Devbin, Gtools, Intent, Laksa and Utilz. laksa-vc also moves the ones in two worktrees of Laksa: Laksa-dc, which is laksa-dc's, and Laksa-dc18, on branch dc-18.
5. hv, on rhadamanth: `brew uninstall hrdrcfg`, `brew untap matthewsinclair/hrdrcfg`, `brew tap matthewsinclair/herdrtool` and `brew install herdrtool`. Then hv runs one `molt upgrade`, which asks for sudo once, and removes the old `~/.config/hrdrcfg` link by hand.
6. The window's check, on rhadamanth: `herdrtool cfg ls` lists the same spaces, open or closed, as the recorded `hrdrcfg ls`.
7. After the window:
   - rhadamanth-sysadm updates its memory notes herdr-keys-and-spaces.md, ignore-dev-project-fleet-orders.md and emacs-not-in-herdr.md.
   - The Desk updates its memory note on Herdr if that note names hrdrcfg. desk-notes.md is the Desk's running log: its old lines stay as written, and its new lines use herdrtool.
   - Archived notes stay as they are. A Herdr space takes its new name at its next `herdrtool cfg up`.

The estate-fold skill names no hrdrcfg, so the window does not change it. Its scripts become calls to `herdrtool ctl` after 0.5.0, by the skill's owner. Its source is Molt-matts config/claude/skills/estate-fold.

## The window, as run

hv opened the window at 15:28Z on 2026-12-04, as hv's decision 8, relayed by the Desk. The push of step 2 came before the window, on hv's decision 7.

### Step 1

vc ran `hrdrcfg ls` on rhadamanth at 15:30Z, with hrdrcfg 0.3.0. It exited 0 and listed 14 spaces, 13 open and 1 closed. Step 6 compares `herdrtool cfg ls` with this list.

```
open    devel/conflab                        ~/Devel/prj/Conflab
open    devel/devbin                         ~/Devel/prj/Devbin
open    devel/gtools                         ~/Devel/prj/Gtools
open    devel/intent                         ~/Devel/prj/Intent
open    devel/laksa                          ~/Devel/prj/Laksa
open    devel/laksa                          ~/Devel/prj/Laksa-dc
open    devel/laksa                          ~/Devel/prj/Laksa-dc18
open    devel/laksa                          ~/Devel/prj/Laksa-dcp10
open    devel/molt                           ~/Devel/prj/Molt
open    devel/utilz                          ~/Devel/prj/Utilz
closed  estate                               ~/.config/hrdrcfg/spaces/estate.hrdrcfg
open    matts@gyges                          ~/.config/hrdrcfg/spaces/matts@gyges.hrdrcfg
open    matts@kovacs                         ~/.config/hrdrcfg/spaces/matts@kovacs.hrdrcfg
open    matts@rhadamanth                     ~/.config/hrdrcfg/spaces/matts@rhadamanth.hrdrcfg
```

The list has a worktree of Laksa that step 4 does not name: `~/Devel/prj/Laksa-dcp10`, on branch dc-p10, with a tracked `.hrdrcfg/dft.hrdrcfg`. The Desk routes it to laksa-vc with the other three Laksa folders. Each listed folder holds only its tracked `dft.hrdrcfg`, so one `git mv` covers each.

Step 4 names each project's own vc. Conflab, Gtools and Utilz have no live seat on 2026-12-04, so the Desk puts to hv who changes them.

### Step 2

vc pushed main and branch ctl before the window, on hv's decision 7. On hv's decision 9, vc tagged v0.4.0 on 270c296 at 15:41Z and pushed the tag to both remotes. GitHub resolves the tag to 270c2960a919b70ce6a333004fba5477eeb06f7a, the revision in the tap's formula.

The tap's change is ready as 3726ccf in a clone at `~/Devel/scratch/homebrew-herdrtool`. `Formula/herdrtool.rb` takes the place of `Formula/hrdrcfg.rb`, and the README names the new tap. vc's session refused the command that renames the tap repo and pushes 3726ccf, so that part went to hv. On hv's decision 11, vc ran it. By 18:10Z the tap was `matthewsinclair/homebrew-herdrtool`, with the description "Homebrew tap for herdrtool", and its main was 3726ccf. Its two files have the same blobs as the clone. GitHub redirects the old name to the new one. Step 2 is done.

### Step 4

On hv's decision 10, vc moved the config file in the three projects with no live seat: Conflab (886f1796), Gtools (8ec3618f) and Utilz (6ddd82ef). Each commit holds only the two paths, and line 1 names `herdrtool cfg`. None is pushed. Gtools keeps its untracked `docs/prez/`.

Line 1 is a YAML comment. So herdrtool reads a file the same way when line 1 still has the old text.

The Desk routed the other projects to their vcs. Laksa (81294c92f), Devbin (8829ad41) and Intent (63da49d65) are done. Laksa-dc takes the rename by `git reset --keep`, and Laksa-dc18 by a commit from laksa-dc. Laksa-dcp10 is a landed worktree that laksa-dc removes, so it drops out of `herdrtool cfg ls` on purpose. Step 6 then expects 13 spaces: the 14 of step 1 less Laksa-dcp10.

The Desk reported step 4 complete at 15:45Z. Laksa-dc is on 81294c92f, Laksa-dc18 is on 5c66df2e9, and Laksa-dcp10 is removed.

### Step 3

molt-vc renamed `config/hrdrcfg` to `config/herdrtool` in Molt-matts (6232553), and moved Molt's own space file (594875e9). So `~/.config/hrdrcfg` points at a folder that is gone, and hrdrcfg finds no config until step 5. Nobody uses hrdrcfg in that gap.

### Step 5

hv was away from 15:45Z. hv gave decision 11 in vc's window just before 18:09Z, and step 2 closed.

hv ran `brew uninstall hrdrcfg` in vc's window, which removed hrdrcfg 0.3.0. hv sent the next commands to vc as messages, and vc ran them: `brew untap matthewsinclair/hrdrcfg`, then `brew tap matthewsinclair/herdrtool`. The install then stopped, because this Homebrew refuses a formula from a tap that it does not trust. The plan did not have this step. vc's session refused `brew trust`. hv then sent vc `brew trust --formula matthewsinclair/herdrtool/herdrtool` and `brew install herdrtool`, and vc ran them. This trusts the one formula, the same way as hv's other formulae, eg `matthewsinclair/devbin/devbin`. By 18:16Z herdrtool 0.4.0 was installed, `brew test herdrtool` passed, and hrdrcfg was not on the PATH.

hv then ran `molt upgrade && rm ~/.config/hrdrcfg`, as the Desk reported. Molt went from 1.5.4 to 1.5.5, and its herdr liberator linked `~/.config/herdrtool` to Molt-matts' `config/herdrtool`. At 18:21Z vc found the new link, and `~/.config/hrdrcfg` was gone.

### Step 6

vc ran `herdrtool cfg ls` on rhadamanth at 18:21Z, with herdrtool 0.4.0 from brew. It exited 0 and listed 13 lines:

```
open    devel/conflab                        ~/Devel/prj/Conflab
open    devel/devbin                         ~/Devel/prj/Devbin
open    devel/gtools                         ~/Devel/prj/Gtools
open    devel/intent                         ~/Devel/prj/Intent
open    devel/laksa                          ~/Devel/prj/Laksa
open    devel/laksa                          ~/Devel/prj/Laksa-dc
open    devel/laksa                          ~/Devel/prj/Laksa-dc18
open    devel/molt                           ~/Devel/prj/Molt
open    devel/utilz                          ~/Devel/prj/Utilz
closed  estate                               ~/.config/herdrtool/spaces/estate.herdrtool
open    matts@gyges                          ~/.config/herdrtool/spaces/matts@gyges.herdrtool
open    matts@kovacs                         ~/.config/herdrtool/spaces/matts@kovacs.herdrtool
open    matts@rhadamanth                     ~/.config/herdrtool/spaces/matts@rhadamanth.herdrtool
```

vc made the expected list from step 1's record: its lines less Laksa-dcp10, with each spaces/ file under `~/.config/herdrtool/spaces/` and with the suffix `.herdrtool`. The output is the same as that list, byte for byte. The 11 spaces, and the state of each, are the same as in step 1. The one line that is gone is Laksa-dcp10, a folder of devel/laksa that step 4 removed. So AC-b6a55f7f.1 is satisfied, and the window is closed.

Step 7 comes after the window, and it is for rhadamanth-sysadm and the Desk.
