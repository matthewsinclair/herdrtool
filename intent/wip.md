---
verblock: "2026-12-05T04:19:14Z:v0.2: matts - DOING and TODO for the 0.5.0 cut"
---

# Work In Progress

DOING and TODO only; finished work lives in its commit, its closed issue or its satisfied criterion. Lead each focus item with its thread's id in bold, copied as Intent printed it, eg `ST3f9a2c1` or `ST0000`: the SessionStart hook shows the first such line as the session's `WIP:` line.

## DOING

**ST7a283c58654bba54: herdrtool 0.5.0, with `ctl`. Branch ctl (242d701, not pushed) holds ctl and the cfg fixes; 149 tests pass; AC .1 and AC .4 pass. The cut waits for the Desk's bounce.**

## TODO

- ST7a283c58654bba54/01947802: after the bounce, one live `cfg up` and `cfg down` on 242d701, then the cut (hv's decision 16, no further ask): VERSION 0.5.0, merge ctl, tag v0.5.0, push main and the tag, the tap formula with `lib/`, brew upgrade here (AC .2), the tag sha to the Desk, which routes AC .3.
