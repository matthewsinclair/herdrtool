# Design: the move to herdrtool

hv ruled on 2026-12-04: the rename ships alone as herdrtool 0.4.0, in one cut-over window, and ctl follows as 0.5.0 (ST7a283c58654bba54). The language stays zsh.

## In this repo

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

The window opens on hv's word, after the cuts of Intent 3.6.2 and devbin 0.1.40 end: until each cut ends, no Intent or Devbin seat may write. The Desk says when both have ended, and routes each project's part to its vc.

1. Before the window: vc builds and commits the rename here, with no push. Each Mac records the output of `hrdrcfg ls`. vc records rhadamanth's.
2. In the window, on hv's word:
   - hv pushes, tags v0.4.0, and renames the tap to matthewsinclair/homebrew-herdrtool. vc edits the tap's formula and README.
   - molt-vc changes Molt-matts (config/herdrtool/, the suffix of the spaces/ files, gitignore_global and molt.toml) and Molt (liberators/herdr.sh, its bats test, README.md, CHANGELOG.md, intent/llm/MODULES.md and .herdrtool/dft.herdrtool).
   - Each other project's vc moves `.hrdrcfg/dft.hrdrcfg` to `.herdrtool/dft.herdrtool`: Conflab, Devbin, Gtools, Intent, Laksa and Utilz. laksa-vc also moves the one in Laksa-dc, which is laksa-dc's worktree of Laksa.
   - hv, on each Mac: uninstall hrdrcfg, untap the old tap, tap the new one, install herdrtool, and run Molt's herdr liberator to link `~/.config/herdrtool`.
3. The window's check, on each Mac: `herdrtool cfg ls` lists the same spaces, open or closed, as the recorded `hrdrcfg ls`.
4. After the window: each owner updates its notes. A Herdr space takes its new name at its next `herdrtool cfg up`.
