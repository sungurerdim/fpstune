# STATUS

Hand-written. Last update: 2026-12-13 (task list moved to todo.md). Plan: #125; phases are the
sub-issues #127-#134.

## Where the work stands

- The catalogue is in `tweaks/`: Windows, power, network, adapters, the GPU vendor
  rows, launchers, cleanup and three games. `runtime/gate.ps1` prints the row count
  (`rows: <n>`). Each folder has its row test.
- Windows PowerShell 5.1 runs the suite: `runtime.yml` (D-26) is green on `main` on a
  Windows runner, and the owner's PC runs it under tr-TR (first run: PR #150).
- The runtime runs end to end: detect, summary, Enter, the advanced question, the
  closing lines, then the offer to measure a game.
- The doctor (#131) works end to end in the bundle: it samples while the game runs,
  judges each signal, lists what it could not measure with the reason, and asks before
  every fix or repair. Frame times need the one PresentMon download (D-36).
- Locale and edition rules are in the gate (LN6, LN7, LN8, ED1), with `gateNote` for a
  row that has a reason; `docs/PORTING.md` shows the wrong and the right form of each.
- The catalogue page was redesigned (`runtime/tools/site.ps1`): English and Turkish,
  one file each, nothing loaded from another host. `runtime.yml` builds it and checks
  its markup and accessibility.
- The page is live at https://sungurerdim.github.io/fpstune/ (D-45, D-46): `pages.yml`
  deploys it when a release is published, or by hand.
- The old tree is deleted (D-47); its last state is the tag `old-tree-final`, and the
  v0.2.2 exe stays on the releases page. No local hook runs (D-48).

## What is open

The list is `todo.md`; finished work is in `done.md`.

## Live configuration

- Runtime engine: Windows PowerShell 5.1. Owner's host: Windows 11 Pro, tr-TR.
- Pester 6.3.0, pinned by hash in `runtime/tools/pester.pin.ps1`, restored into the
  git-ignored `runtime/.modules/`.
