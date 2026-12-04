---
node: hv
name: Hypervisor
role: hypervisor
session_id: none
heartbeat_at: 2026-12-04 07:56Z
status: paused
focus: ""
claims: []
---

# Hypervisor (hv)

## DOING

_(none)_

## TODO

_(none)_

## Holds

_(none)_

## Standing directives

- hv, to vc in live chat, 2026-12-04: "It'll be just you working here for now."
- hv, to vc in live chat, 2026-12-04: "We're building some utilities to make it easier for an LLM to work with Herdr." Then: "This used to be "hrdrcfg" but it's now "herdrtool", with a slightly wider remit."

## Watch-outs

_(none)_

## Decisions

- hv, in the Desk's window on 2026-12-04, between 07:50Z and 07:55Z by the Desk's handover; the Desk's wording. (1) Rename hrdrcfg to herdrtool, in every place. (2) herdrtool is the repo for all Herdr extension work. Its verbs are subcommands, `herdrtool cfg` and `herdrtool ctl`, and later verbs go beside them. (3) The design of `herdrtool ctl` in section 4 of the handover is agreed, except its open points 2 to 4. (4) Open a new steel thread for this work in this repo. On open point 1: ctl handles both a terminal and a seat (`--terminal`, `--seat`), and reports per terminal with the seat beside it.
- hv, to vc in live chat on 2026-12-04; hv's words: "Let's create and start two new steel threads: 1. "Move from hrdrcfg to herdrtool" - this should be obvious, it's all of the work to update the repo to the new name and get ready to support the two verbs cfg (or config) and ctl (or control). Both short and long names should work. 2. "Add ctl verb to help for LLM control of Herdr sessions" - which is the new work." vc made them: ST35d95d8e3c3813ca and ST7a283c58654bba54.
- hv, to vc in live chat on 2026-12-04; hv's words: "zsh, 1 yes, 2a, 3 yes". The questions, in vc's wording: zsh, not Rust, for now. 1: ctl's open points 2 to 4 as the Desk recommends (a terminal's role comes from its Herdr tab name; no ask to Herdr upstream now; the exclude list goes in ~/.config/herdrtool/config.yaml under exclude), and compact ends when the screen shows "Compacted", not on idle. 2a: the rename ships alone as herdrtool 0.4.0, in one cut-over window, in the order vc gave; ctl ships later as 0.5.0, by a plain brew upgrade. 3: vc commits today's Intent setup as one local commit, and declares the language shell.
- hv, to vc in live chat on 2026-12-04; hv's words: "3: No / 2: Ok, do this / 1: No". The question, in vc's wording: how ctl treats text in Claude's prompt line. Claude Code shows a greyed-out prompt suggestion there, and hc read gives no colour, so ctl cannot tell a suggestion from a person's draft. 1: keep the strict check, and refuse any text. 2: test with one key: ctl types the first key of its command and reads the prompt line; if the line holds only that key, the text was a suggestion and ctl goes on; if it holds more, the text was a draft, so ctl presses Backspace once to restore it, and refuses. The premise: a typed key removes a suggestion; vc tests it on a scratch Claude before ctl relies on it. 3: turn prompt suggestions off in every Claude session, in Molt-matts. hv chose 2.
- hv, in intent-vc's window just before 10:12Z on 2026-12-04, relayed by the Desk at 10:12Z; hv's words: "Ask teams to upgrade". The option hv chose, in intent-vc's words: "Through the Desk, ask each project team's vc to run `intent upgrade` in its own project and commit it." For Herdrtool: vc runs `intent upgrade` with brew's Intent 3.6.2 on main, commits exactly the paths it prints, and does not push.
- hv, in the Desk's window at 14:07Z on 2026-12-04, relayed by the Desk; hv's words: "Fix in 0.5.0". The question, in the Desk's words: vc's hold 4, the cfg faults: 0.5.0, 0.5.1, or issue only. The faults, which the shell critic found in code that hrdrcfg already has: cfg discover --yes can empty a user's tab file, each discover write changes backslash escapes, and cfg up splits a tab name that holds a space. For Herdrtool: vc fixes them on branch ctl, and herdrtool 0.5.0 carries the fixes.
- hv, in vc's window just before 14:42Z on 2026-12-04, to vc directly; hv's words: "push it all please". It is hv's word for a push under vc's watchout 1. For Herdrtool: vc pushes main and branch ctl to both remotes, local and upstream. No tag and no brew release goes with the push. upstream is a public repo on GitHub. This push puts the 0.4.0 rename, branch ctl and the intent/ tree on it for the first time. The push of the cut-over window's step 2 is then done. Its tag v0.4.0 and the tap's rename stay in the window.
- hv, in the Desk's window at 15:28Z on 2026-12-04, relayed by the Desk; hv's words: "now". The question, in the Desk's words: "herdrtool's cut-over window: open it now, or later today?" The Desk reported that devbin's cut ended green at 15:15Z. For Herdrtool: the cut-over window (ST35d95d8e3c3813ca/b6a55f7f) is open, in the order of the thread's design. vc's hold 3 is released, and vc starts with step 1.
- hv, in the Desk's window at 15:34Z on 2026-12-04, relayed by the Desk; hv's words: "Yes, vc does it (Recommended)". The question, in the Desk's words: "Herdrtool's cut-over window, step 2: may herdrtool-vc tag v0.4.0 on 270c296, push the tag, and rename the GitHub tap repo homebrew-hrdrcfg to homebrew-herdrtool with gh? (Otherwise you do both by hand.)" For Herdrtool: vc tags v0.4.0 on 270c296 and pushes the tag, renames the tap with gh, and pushes the tap's formula and README.
- hv, in the Desk's window at 15:38Z on 2026-12-04, relayed by the Desk; hv's words: "herdrtool-vc (Recommended)". The question, in the Desk's words: "Herdrtool window, step 4: Conflab, Gtools and Utilz have no live seat to rename their .hrdrcfg/dft.hrdrcfg file. Without the rename, herdrtool cfg ls misses those spaces. Who does it?" The option, in the Desk's words: git mv and line 1 in each, one commit of the two paths per repo, no push, Gtools' untracked docs/prez/ and its 7 commits left alone. For Herdrtool: vc makes the three changes.
- hv, in vc's window just before 18:09Z on 2026-12-04, to vc directly; hv's words: "ok  do the tap rename". It answers vc's question on the part of step 2 that vc's session refused: hv runs the four commands that rename the tap and push 3726ccf, or hv tells vc to run them. For Herdrtool: vc renames the GitHub tap repo homebrew-hrdrcfg to homebrew-herdrtool, sets its description to "Homebrew tap for herdrtool", points the clone at the new name, and pushes 3726ccf. Step 2 of the cut-over window (ST35d95d8e3c3813ca/b6a55f7f) is then done.
- hv, in vc's window just before 18:28Z on 2026-12-04, to vc directly, as a choice among vc's options; hv's choice: "Edit the tree, then push (Recommended)". The question was vc's hold 6: what vc does before main's next push, as two client names are on Herdrtool's public repo, one in the current tree's design record since today's push and one in history only, since hrdrcfg 0.1.0. The other options were to also rewrite main since 29d7ebc, to rewrite all history, and to leave it and push main. For Herdrtool: vc rewords the design line and vc's own hold so that they name no client, commits, and pushes main to both remotes. History keeps both names.
- hv, in vc's window just before 18:28Z on 2026-12-04, to vc directly, as a choice among vc's options; hv's choice: "Release it now (Recommended)". The question, in vc's words: "Hold 5, the herdrtool 0.5.0 release: branch ctl adds `herdrtool ctl` and the cfg fixes (8b04a9f). Its push, tag and brew release need your word. It pushes main, so it comes after the hold 6 choice. What do I do?" The option, in vc's words: "vc runs the two checks that must pass before the cut: cfg ls, show and discover --dry-run on your real config (AC .4, reads only), and each ctl recipe on scratch Claudes in ~/Devel/scratch (AC .1). If both pass, vc sets VERSION to 0.5.0, merges ctl, tags v0.5.0, pushes, updates the tap and runs brew upgrade here (AC .2). The Desk routes AC .3, the exclude list in Molt-matts' config.yaml. vc stops if a check fails." For Herdrtool: hold 5 is released, and vc runs the 0.5.0 release (ST7a283c58654bba54/01947802) in that order, after hold 6's push.
- hv, in vc's window just before 18:29Z on 2026-12-04, to vc directly, as a choice among vc's options; hv's choice: "Push with that file (Recommended)". The question, in vc's words, said that after hold 6's edits one file in the tree still names the client release: the whiteboard event that added hold 6 at 14:49Z (intent/.canon/events/2026/12/04/01M90RH2FMVHN9VEEBHFF1XPTZ.json), as Intent's event log only grows and no Intent verb removes text from an event. The other option was to keep main local until Intent has such a verb. For Herdrtool: vc pushes main to both remotes with that file, and then starts the 0.5.0 release.
- hv, in vc's window just before 18:40Z on 2026-12-04, to vc directly, as a choice among vc's options; hv's choice: "Find the cause first (Recommended)". The question, in vc's words, said that herdrtool 0.5.0 is stopped by decision 13, because the live ctl run failed once: on one scratch terminal, exit passed, and stage then typed its line into a new Claude that had started there. The other options were to re-run once and cut if clean, and to stop 0.5.0 for today. The option, in vc's words: "vc runs `exit then stage` again and again on new scratch terminals, and reads hc's events, until the cause is found. If it is ctl's fault, vc fixes stage with a test, eg stage waits until hc shows a shell and checks the prompt before it types, and runs the whole live run again. Then vc asks you again before the cut." For Herdrtool: the 0.5.0 cut waits for vc's finding and hv's next word. (edited)

---

_Generated by Intent v3 from the whiteboard model. Do not edit this file -- it is rendered from the model, and `intent doctor` reports any hand-edit as skew._
