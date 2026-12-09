# STATUS

Hand-written. Last update: 2026-12-09 (after PR #154). Plan: #125; phases are the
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
- Old ids: `runtime/tests/PortMap.Tests.ps1` prints how many are ported, dropped,
  pending and waiting for the owner; the notes are in `scripts/port_map/`.
- Old tree (`src/`, `frontend/`, `tests/`): frozen by D-21; it is the released v0.2.2.

## What is open

- The verification round on the owner's PC: the one line with Defender on, the game
  rows against a real install, the NVIDIA rows on NVIDIA hardware, the native rows, and
  the doctor against a running game.
- Rows whose cited source was not re-read are listed per stream in the open issues
  (#128, #129, #133); a row ported on the old tree's word alone is not verified.
- Owner questions: every id in state `pending-owner` in `scripts/port_map/`, each with
  its question in the note. Ids in state `pending` name what blocks them.
- The README still describes the exe. Its rewrite waits for the deletion of the old
  tree (#132), with the other docs of that phase.
- The run on a second machine that is not the owner's (#132 R3) comes before anything
  is deleted.
- The release is published by the owner by hand (#132 R1, P1). D-39 is open.

## Next

1. The owner-PC verification round; fix what it finds.
2. Pre-release, second-machine run, deletion of the old tree, README, release (#132).

## Live configuration

- Runtime engine: Windows PowerShell 5.1. Owner's host: Windows 11 Pro, tr-TR.
- Pester 6.3.0, pinned by hash in `runtime/tools/pester.pin.ps1`, restored into the
  git-ignored `runtime/.modules/`.
- lefthook (old-tree hooks and the diff budget) is not installed in the owner's clone.
