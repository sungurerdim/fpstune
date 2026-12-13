# To do

Open work, one item per heading. Each item is meant to be picked up and done from
here alone: goal, where, steps, done when. When an item is finished, delete it here and
add it to `done.md` with its date and the PR that closed it. Issues keep the long
history and the evidence; this file is the list.

Last update: 2026-12-13.

## Owner (needs the owner's PC, account or decision)

### O1. Doctor run with a game open
- Goal: the doctor (#131) has never measured frame times against a running game.
- Steps: start a game, run the one line from `main` (or the bundle built by
  `runtime/tools/build.ps1 ... -Doctor`), answer the closing menu with the doctor,
  agree to the one PresentMon download (D-36). Before an agent runs it on the owner's PC,
  the owner writes in the thread: "run the doctor with the game open, I allow the
  PresentMon download" (the PC's permission check needs the action and target in the
  owner's own words).
- Done when: the doctor's screen is pasted on #131 and any defect it shows is an item here.

### O2. Verification round on the owner's PC
- Goal: prove the rows on real hardware before the release (STATUS.md "What is open").
- Steps: with Defender real-time protection on, run the one line and press Enter;
  check the game rows against a real install, the NVIDIA rows on the NVIDIA GPU and the
  `needs: native` rows. Paste the end-of-run report on #132 (R2).
- Done when: the report is on #132; every row that failed or read "could not read" has
  an item here.

### O3. Decide the pending-owner rows
- Goal: close the old-tree ids that wait on an answer. Each has a default; silence means
  the default after O2.
- List (full reasons in the last comment of each issue):
  - #128: `privacy:input_personalization` (drop), `privacy:windows_ads` (drop),
    `game:game_bar` (drop), `system:windows_update_mode` (drop).
  - #129: `mw3:mouse_monitor_distance_coeff` (read the value in the installed game),
    `mw4:ads_fov_scaling` (read the value in the game; guard or no row),
    `mw4:dlss_model` (guard at CNN or no row), `gpu-nvidia:bg_app_fps` (manual row: keep
    off, or turn on for heat).
  - #133: `cleanup:defender_cache`, `cleanup:prefetch`, `cleanup:wsl_compact`,
    `game_cleanup:cod_crash_reports`, `game_cleanup:mw3:crash_cleanup`,
    `game_cleanup:steam_webcache` (each: port as asked, or drop).
- Done when: each id is a row or a recorded drop (D-line or issue comment).

### O4. Second-machine run (#132 R3)
- Goal: one line and one Enter on a Windows 11 PC that is not the owner's, before the release.
- Steps: after T1, run the pre-release one line there; paste the report on #125 with
  the PC's UI language, GPU vendor and edition.
- Done when: the report shows no unhandled error and no row fixed without verify.

### O5. Publish the release (#132 P1) and decide D-39
- Goal: the first public release of the one-line tool; `releases/latest/download/run.ps1`
  stops answering 404 (the page already points to it).
- Steps: the owner publishes the release from T1's tag (notes from
  `docs/RELEASE-NOTES-DRAFT.md`); `pages.yml` deploys the page on publish. Decide D-39
  (how a bad release is withdrawn: proposed, the owner deletes its assets).
- Done when: `gh release view --json isPrerelease --jq .isPrerelease` prints `false`;
  D-39 has a decision line in DECISIONS.md.

## Agent

### T1. Pre-release candidate (#132 R1)
- Where: `runtime/tools/build.ps1`, `runtime/run.ps1`, `runtime/tests/Bootstrap.Tests.ps1`.
- Steps: build the bundle twice and compare the SHA-256; pin `run.ps1` to the tag, the
  bundle URL and the hash; hand the owner the files to publish as a GitHub pre-release.
- Done when: both builds print the same SHA-256;
  `runtime/test.ps1 -Path runtime/tests/Bootstrap.Tests.ps1 -Culture tr-TR` reports Failed: 0.

### T2. Security review of the published line (#132 R2r)
- After T1: review `run.ps1`, its pinning and its hash check; findings as a comment on #132.
- Done when: 0 blocking findings.

### T3. README rewrite (#132 X8)
- After O2 (it quotes a real run). Order and checks are in #132 X8: at most 120 lines,
  the `irm` line in the first 15, a text capture of a real run, a "Coming from the exe"
  section, `SHA-256` named, no old-tree words.
- Done when: the X8 checks in #132 pass.

### T4. Root layout (#132 X9)
- Move `CONTRIBUTING.md`, `SECURITY.md`, `CODE_OF_CONDUCT.md` to `.github/` and fix every
  link to them. Root keeps README, LICENSE, AGENTS.md, CLAUDE.md, DECISIONS.md,
  STATUS.md, SCOPE.md, todo.md, done.md, `tweaks/`, `schema/`, `runtime/`, `docs/`.
- Done when: `git ls-files | cut -d/ -f1 | sort -u` shows only that list plus `.github`
  and the dot-files; no broken link (`grep -rn "CONTRIBUTING.md\|SECURITY.md" --include=*.md .`).

### T5. Rows blocked on a runtime piece
Each needs runtime code first, then the row; all from the last comments of #128, #129, #133.
- Audio endpoint writer: `audio:device_format`, `audio:endpoint_enhancements`,
  `audio:endpoint_exclusive_mode` need a runtime function that opens the endpoint key with
  set-value rights only, a fake in `runtime/tests/rows/RowTest.ps1`, and C8 counting it.
- Compound pair: `mw3:texture_streaming` writes two keys; add the pair to the schema's
  compound list, then port it as a guard (limit 0, flag off).
- Cleanup size per volume: `cleanup:shadow_copy_reclaim` needs `Invoke-FpsCleanupRow`
  to measure the row's own volume (or print no size).
- INF default reader: `network:<adapter>:msi_mode` (and `gpu-hardware:msi_mode`) need a
  reader for the driver INF's default; nothing may write MSISupported before it (C1).
- Done when: each row ports with its row test green under tr-TR, or is dropped with the reason on its issue.

### T6. Rows waiting on a source
- `#77:wifi_background_scan` (Intel enum numbers), `system:driver_updates_protection`
  (Microsoft sentence on new-device driver search), `gpu-amd:shader_cache` (AMD page with
  the switch), `gpu-nvidia:nvapp_auto_optimize` and `gpu-nvidia:whisper_mode` (NVIDIA
  app menu path). Search the vendor's own pages once more; port or drop with the reason.
- Re-read the cited source of every row listed as "not re-read" in #128, #129 and #133.
- Done when: no row in those lists is left without a verdict.

### T7. Known defects from the first real-PC runs
- `dns:servers` lists the USB tethering adapter: it should not be an instance (C5/C10, capability check).
- One cleanup row changes class between two runs (cleanup vs already-right): find which with two detect runs on the same PC and make its detect stable.
- Done when: each has a row test that was red before the fix.

### T8. Gate speed (#134)
- GU1 is done (`runtime/GateRules.ps1` is the module, Pester 6.3.0 is pinned).
- Check GU3 (one bundle build per `Bootstrap.Tests.ps1` run) and GU1b (profile the gate over
  `tweaks/`, which is past 100 rows); fix what the profile shows, with no change to any finding.
- Done when: the #134 done criteria hold; close #134.

### T9. Close the umbrella issues
- #127 (F1) and #125 (R0) close when their children close: #127 when its done criteria are
  checked on `main`, #125 after O4.
