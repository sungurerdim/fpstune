# STATUS

Hand-written. Last update: 2026-12-02. Plan: #125; phases are the sub-issues #127-#134.

## Where the work stands

- Wave 0 and 0.5 (the foundation) are merged: PR #141 (CI workflow), #142
  (console screen, risk split, best-effort restore point), #143 (row test helper, port
  map, catalogue page).
- Wave 1 (rows) is in PR #144: 145 rows in `tweaks/` across 14 category folders, each
  with a row test, plus the game config module (`runtime/GameConfig.ps1`). No game row
  and no GPU vendor row exists yet.
- Old-id map on 2026-12-02 (`runtime/tests/PortMap.Tests.ps1` prints it): 222 old ids:
  ported 104, replaced 2, moved 39, dropped 58, pending-owner 11, pending 8.
- Old tree (`src/`, `frontend/`, `tests/`): frozen by D-21; it is the released v0.2.2.

## What is open

- Windows PowerShell 5.1 has never run the suite. GitHub Actions is disabled on the
  repository, so `runtime.yml` (D-26) has not run once. Everything was run with
  PowerShell 7.4 on Linux, where the registry-backed parts of Detect and Apply are
  skipped. Until a Windows run is green, no row counts as proven on the user's engine.
- No run on a real Windows 11 PC, no live round-trip on a disposable machine (D-19),
  and the one line has not been tried with Defender on.
- Rows awaiting a source re-check. They were ported with a cited page that was not
  re-read, or on the old tree's word alone (`docs/PORTING.md`, evidence rule):
  - power: the processor-policy rows whose only source is an SDK constant or an unread
    Learn page; the autonomous-mode condition needs a real machine.
  - adapters: Intel Wi-Fi keyword spellings (transmit power, channel width, roaming,
    U-APSD, fat-channel intolerant).
  - network: congestion provider, ACK frequency, QoS bandwidth value name.
  - background: MMCSS and search-indexing stock start types, background apps, telemetry
    task paths, Brave background mode.
  - privacy, storage, display, audio: delete notification, swap-effect upgrade, ducking
    preference, defrag last-run key, memory compression default.
  - windows: the shutdown guards, priority separation, the BCD element ids, the
    process-mitigation defaults, reserved storage.
  - cleanup: most rows cite a source that was not re-read.
- Owner questions (state `pending-owner` in `scripts/port_map/`): 11 ids, among them the
  FPS Balanced plan, Game Bar, Windows Update mode, four cleanup rows without a primary
  source and two game crash-report cleanups.
- Pending rows blocked on a missing piece: three audio endpoint rows and
  `perf:accessibility_popups` (native invoker, #129), `display:mpo_disable` (two values),
  `cleanup:shadow_copy_reclaim`, `system:driver_updates_protection` (no source).
- Game rows (#129): the config writer exists; every row still needs its key read from a
  real install before it is written. The native invoker (D-24) is not built.
- Open F1 leftovers (#127): `runtime/gate.ps1` and `runtime/test.ps1` have not moved to
  `runtime/tools/`; no test yet checks that every rule id AGENTS.md names exists in the gate.
- `start.bat` double-click opens no window; not fixed, by D-21.

## Next

1. Enable GitHub Actions and get `runtime.yml` green on PR #144 (owner).
2. Rest of Wave 1: games, launchers, GPU vendor rows, frame pacing (#129); summary at
   catalogue scale and the published page (#130); the source re-checks above (#128, #133).
3. Wave 2: the doctor (#131).
4. Wave 3: pre-release, second-machine run, deletion of the old tree, README, release (#132).

## Live configuration

- Runtime engine: Windows PowerShell 5.1. Owner's host: Windows 11 Pro, tr-TR.
- Pester 5.9.1, pinned by hash in `runtime/tools/pester.pin.ps1`, restored into the
  git-ignored `runtime/.modules/`.
- lefthook (old-tree hooks and the diff budget) is not installed in the owner's clone.
