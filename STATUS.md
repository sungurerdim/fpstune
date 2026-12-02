# STATUS

Hand-written. Last update: 2026-12-02. Plan: #125, phases F1-F7 as sub-issues
#127-#133. Current phase: F1, #127.

## What works

- Old tree (`src/`, `frontend/`, `tests/`): frozen by D-21, no further fixes; it is
  the released v0.2.2.
- New tree at main: schema, Catalogue, Detect, Summary, Apply, Journal, the
  language-neutral gate (`runtime/gate.ps1`), the bootstrap (`runtime/run.ps1`) and
  the bundle builder (`runtime/tools/build.ps1`); 10 tweaks in `tweaks/`.
- Measured 2026-12-02 on Linux with PowerShell 7.4 (not the user's engine): Gates,
  Schema, Summary and Runner suites Failed 0; Bootstrap Failed 1; Detect and Apply
  cannot run there because they use the registry.

## What is broken or open

- The work of 2026-10-29/30 was lost before it was pushed (D-25). Issue bodies
  written on those days quote commits, counts and decisions that do not exist.
- No Windows run of the suites since 2026-10-28. `runtime.yml` (D-26) runs them on
  pull requests once GitHub Actions is enabled for the repository.
- Open F1 units: U4b, U5b, U6c, U7c, U3c, U11, U12 and A1 (verify lines in #127).
- No live round-trip has run on a disposable Windows 11 machine (D-19). Windows
  Sandbox is not installed on the owner's PC.
- Rows that need a native API go through an in-memory Emit invoker (D-24); not
  built yet (#129), and not yet proven under `irm | iex` with Defender on.
- One Enter applies rows of every risk level and a missing restore point stops
  every apply; both are being changed in F1.
- `start.bat` double-click opens no window; not fixed by decision D-21.
- Commit 3e5e2cd carries Apply/Journal files under a test-author's message; the
  content is correct, the message is not.
- TODO.md and ARCHIVE.md are stale projections of the issue list (#134 is missing).

## Live configuration

- Runtime engine: Windows PowerShell 5.1. Owner's host: Windows 11 Pro, tr-TR.
- Pester 5.9.1, pinned with its SHA-512 in `runtime/tools/pester.pin.ps1`, restored
  into the git-ignored `runtime/.modules/`.
- lefthook: pre-commit runs ruff check --fix, ruff format and eslint --fix on
  staged files with `stage_fixed`; pre-push runs `scripts/quality.sh` check-only.
  Neither is installed in the owner's current clone.
- `scripts/controls.py` registers 28 controls.
