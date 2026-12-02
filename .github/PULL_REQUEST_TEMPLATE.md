<!--
Title should follow Conventional Commits: feat: / fix: / refactor: / docs: / ci: / test:
Use `feat` only when a user can do something they could not before, and `fix`
only when something user-visible that was broken now works.
Work happens in the new tree only: tweaks/, schema/, runtime/. The old tree
(src/, frontend/, tests/) is frozen and is not edited.
-->

## What and why

<!-- What changed, and what problem it solves. Link the issue with #N if there is one. -->

## How it was verified

<!--
The command you ran and what it printed, not "tests pass". Say which engine
ran it: Windows PowerShell 5.1 (`powershell`) is the one a user has; if only
PowerShell 7 (`pwsh`) ran it, say so. If the change is hardware-specific, say
which hardware you ran it on, because that is the part CI cannot cover.
-->

```
```

## Checklist

Run each script as `powershell -NoProfile -ExecutionPolicy Bypass -File <script> [args]`.

- [ ] `runtime/gate.ps1` ends with `rows: <n>`, prints no finding and exits 0
- [ ] `runtime/test.ps1 -Culture tr-TR` prints `Failed: 0`; the suites the change
      touches also print `Failed: 0` under `-Culture en-US` and `-Culture fr-FR`
- [ ] Behaviour or interface changed: README, AGENTS.md and docs say the same
- [ ] Bug fix: a regression test that was seen red without the fix
- [ ] New rule: a gate rule or a test enforces it, with a red fixture seen red first
- [ ] `.ps1` files are ASCII and use Windows PowerShell 5.1 syntax only
- [ ] The diff is one purpose; each commit holds at most 12 files and 800 lines

## For a new or changed row

<!-- Delete this section if the PR touches no file under tweaks/. Read docs/PORTING.md first. -->

- [ ] The row's primary source was re-read for this PR; a `moderate` or `advanced` row
      names two sources
- [ ] `runtime/test.ps1 -Path runtime/tests/rows -Culture tr-TR` prints `Failed: 0`,
      with cases for the row: already right, will fix, not applicable, and unreadable
      where the read can fail
- [ ] `runtime/test.ps1 -Path runtime/tests/Schema.Tests.ps1` and
      `runtime/test.ps1 -Path runtime/tests/PortMap.Tests.ps1` print `Failed: 0`
- [ ] Every Windows language: the row compares numbers, GUIDs and identifiers, never
      display or enum text (gate LN1, LN2, LN6 to LN8); a `gateNote.LN6` gives the reason
      when no number is documented
- [ ] Every Windows edition: a row that writes a machine policy reads `EditionID` in
      `applicable`, or its `gateNote.ED1` says why the policy works on Home (gate ED1)
- [ ] Values the hardware can report are read from it, not written as a constant
- [ ] The row cannot lower the machine's ceiling in any configuration; a cost the
      player can see or hear makes it `advanced`, with the cost in `riskNote` (en and tr)
- [ ] Copy exists in en and tr with the same shape and states no number
- [ ] Apply, verify and revert were run on a real Windows 11 machine, or the PR says
      plainly that they were not
