# FPSTune Project Rules

## Start here

This file is the one entry point; `CLAUDE.md` holds one line (`@AGENTS.md`). Facts name
their owner: read the owner for the current number, never copy it.

### What is happening
- A rewrite replaces the Python, React and exe app with JSON tweaks and a Windows
  PowerShell 5.1 runtime, started by one line (`irm <release asset> | iex`). The plan
  is issue #125; each phase is a sub-issue with its units and verify lines.
- New tree, where all work happens: `tweaks/`, `schema/`, `runtime/` (tests in `runtime/tests/`).
- Old tree: `src/`, `frontend/`, `tests/` and the Python scripts in `scripts/`. It is
  frozen (D-21) and never edited; phase F6 (#132) deletes it. Until then it is read only
  as the source a row is ported from. Its rules (C2, C6 and C7 as written for it, the
  principle catalogue, its project map and profile) are in git history:
  `git show 29aed8a:AGENTS.md`.
- Old tests still read this file: gate headings stay `### C<n> —`, numbered without a
  hole, and a file path in backticks outside a code block must exist.

### Read first, in this order
This file; STATUS.md (where the work stands, what is open); the open issues
(`gh issue list --state open`, then `gh issue view <n>` for the ones you touch);
DECISIONS.md (why things are as they are); `docs/PORTING.md` before you add or change a row.
Scope: `SCOPE.md` (purpose, unit tiers, size budget) — a new unit gets a row first.

STATUS.md and DECISIONS.md are hand-written; DECISIONS.md only gains lines, and `D-<n>`
is the only decision numbering. The design decisions of phase F1 are F1-D1 to F1-D7 in
the body of #127. There is no task file: the open issues are the task list.

### Tools and exact commands
Run each script as `powershell -NoProfile -ExecutionPolicy Bypass -File <script> [args]`
(Windows PowerShell 5.1, the engine a user has). Where only PowerShell 7 exists, use
`pwsh -NoProfile -File <script>` and say in your report that 5.1 did not run it.

- `runtime/tools/restore.ps1` restores the pinned Pester into `runtime/.modules` (once per checkout).
- `runtime/test.ps1 [-Path <file or folder>] [-Culture en-US|tr-TR|fr-FR] [-Shard <i>/<n>]` runs Pester; the exit code is the failed count. `-Shard` runs one of n equal parts (CI runs three side by side).
- `runtime/gate.ps1 [-Root <dir>]` checks the catalogue and the runtime rules: one line per finding, then `rows: <n>`; exit 1 on any finding.
- `runtime/tools/build.ps1 -Out <bundle.ps1> -LazyModule runtime/Native.ps1,runtime/Wlan.ps1 -Doctor [-RunOut <run.ps1> -Tag <tag> -BundleUrl <url>]` builds the deterministic bundle, the doctor included, and prints its SHA-256.
- `runtime/tools/site.ps1 -Out <folder>` writes the static catalogue page (en and tr) from `tweaks/`.
  `.github/workflows/pages.yml` deploys it to https://sungurerdim.github.io/fpstune/ on a published release or `gh workflow run pages.yml`.

CI is `.github/workflows/runtime.yml` (D-26), on a Windows runner: the gate, the bundle built twice, Pester
under en-US, tr-TR and fr-FR, the page's markup and accessibility. STATUS.md says whether it runs today.

Issues: use the owner's tool when it is present (`python3 $HOME/.agents/araclar/issue.py
ac|guncelle`), otherwise `gh` with the same sections: Problem (first line `Severity: ... ·
Affected: ...`), Scope, To do (`task — verify: check → signal`), Verification, Done criteria, Links.

### Working rules learned (each with its reason)
- `.ps1` files are ASCII only (gate AS1). Windows PowerShell 5.1 reads a BOM-less file
  as ANSI and corrupts any other byte. Turkish text lives in JSON read with explicit UTF-8.
- 5.1 syntax only: no ternary, no `?.` or `??`, no `&&` or `||` between commands.
- Use `-cmatch`, `-clike`, `-ceq`, `-creplace` for exact matching (gate LN4). `-match` is
  case-insensitive and culture-sensitive: under tr-TR `'I' -match '[A-Z]'` is False.
- Read `[CultureInfo]::CurrentCulture`; in 5.1 `Get-Culture` ignores a later thread culture.
- Never parse the human-language output of a Windows tool (gates LN1, LN2). Numeric enums,
  GUIDs, registry values and cmdlet objects only: the same row must work on every language.
- Every row works on every Windows 11 language and edition, and four gate rules hold it.
  LN6: a read field compares a property to a quoted word only when the property is on the
  identifier list in `runtime/GateRules.ps1` or is cast to a number. LN7: an adapter's
  `.Name` reaches `-Name` only through `[WildcardPattern]::Escape()`. LN8: no `-f`, no
  `.ToString()` without an argument, no `Get-Date -Format`, no `[datetime]` cast of text,
  no `.ToLower()`/`.ToUpper()`, no `Parse`/`TryParse` and no one-argument
  `[Convert]::To*` of a fraction, date or string without a culture. ED1: a row that
  writes under `HKLM:\SOFTWARE\Policies\` reads `EditionID` in `applicable`. A row that
  cannot satisfy LN6 or ED1 says why in its `gateNote` field (schema); the gate fails a
  note with nothing to excuse.
- The tool leaves no file of its own (gate FS1). A game's own config file, written only by
  `runtime/GameConfig.ps1`, and the Windows restore point are the two things it writes.
  One exception, D-36: the doctor may download one pinned PresentMon release
  (`runtime/doctor/PresentMon.ps1`), only after the user agrees at each first use, into a
  temp folder it removes when it ends. The main one line never downloads anything.
- The owner's PC is tr-TR. A test that is green only under en-US is red.
- A rule is enforced by a gate rule or a test, not by prose; each is seen red once first.

### Commit and language rules
- Conventional Commits: subject at most 50 characters, body lines at most 72. The trailer
  is `Refs sungurerdim/fpstune#<n>`. Write the message to a file and `git commit -F <file>`.
- Agents work in parallel in one tree: stage nothing broadly; `git add -N <new files>`,
  then `git commit --only -- <your paths>`.
- A commit holds at most 12 files and 800 lines (`scripts/diff_budget.py`; deletions of the
  old tree are exempt, D-23). Split the commit; never bypass a hook, never `--no-verify`.
- Work is pushed the day it is written (D-26).
- Reply to the owner in Turkish. Everything in the repo is English, except the `tr` fields
  of `tweaks/` and the Turkish file in `runtime/strings/`.

## Product Goal

Tune every point of a Windows 11 machine to the ceiling of *that* hardware and
*that* internet line. Not a preset, not a generic checklist. Six consequences:

1. **Derive from the hardware, never assume.** The right value is what the device
   reports: the panel's own max refresh, the adapter's `ValidRegistryValues`, the driver's
   own keyword spelling. A hardcoded constant is a bug waiting for hardware that disagrees:
   `1024` buffers, `1Gbps_Full` on 2.5GbE and `*AdvancedEEE` on Realtek all shipped wrong.
2. **Leaving a default alone, and undoing, are legitimate answers.** A guard row
   (`guard: true`, its target is the default) detects a change made by another tool, a
   guide or an earlier fpstune release and puts the machine back.
3. **A tweak that can lower the ceiling is not a tweak** (C1 with teeth). Forcing link
   speed breaks auto-negotiation; a background frame cap can cap the foreground game.
4. **Heat is a performance category, not a comfort one.** Thermal throttling decays frame
   rate in minute forty. Anything that cuts heat or wear *without costing performance when
   it is wanted* is in scope, with the gain kind `thermal`, never `fps`. Mirror: `Minimum
   processor state = 100` and NVIDIA "Prefer maximum performance" buy zero frames and cost
   heat all session, so undoing them is a tweak (consequence 2).
5. **Frame rate is priority one; the minimum is the default answer, and only information
   earns more.** This holds for every setting, not only game config files. The default
   for anything that costs frames is its lowest tier; raising it is the exception and
   must be argued in the row's own copy, which the player reads.
   - **Spend only headroom you have measured.** The doctor (#131, D-6) measures
     frame times, but no row reads its result, so a row that costs frames is never applied
     by the first Enter: it is `advanced`, with the cost in its `riskNote` (D-27).
   - **An information channel has its own minimum, and that minimum is the answer.** Ask
     *what is the lowest tier at which this still says what it says*, and stop there: a
     shadow at `Low` still gives a corner away.
   - **Minimum is not zero.** `SoundSampleRate=22050` in a shipped config is a functional
     loss, and raising it is a *tweak*. The rule cuts upward as often as down.

   The line runs between **information and decoration**, not high and low:

   | Functional — keep, raise if lowered | Decorative — spend it |
   |---|---|
   | Model and texture detail on enemies | Bloom, depth of field, motion blur |
   | Ability and spell effects (a cast is *announced* by its particles) | Cloth, ragdoll, debris physics |
   | Audio sample rate and channel count (footstep direction is information) | Cinematics, 3D portraits, water reflections |
   | Anything that changes what the player can *see coming* | Ambient occlusion, shadow softness where shadows carry nothing |

   Risk follows the side: an imperceptible cost goes with the first Enter; a row that
   changes what the player sees or hears is `advanced`, cost written in the copy, offered
   and never assumed. The side is decided **per game**: shadows are decoration in an
   isometric MOBA, information in a shooter where one is cast around a corner.
6. **Retiring a harmful tweak means guaranteeing its harmless value.** Machines already
   carrying it keep carrying it, so deleting the row hides the harm: a guard row arrives
   whose target is the harmless state, derived like every value (the scheme's own default,
   the driver's default, Windows stock). Mirror: an item dropped as "not a tweak" whose
   *active* state is the beneficial one ships as a recommendation. Two limits: no guards
   for no-ops (a key Windows 11 ignores), and no way back for tweaks whose harm was the
   point (a security-costing switch stays retired; its guard restores the mitigation).

## 11 Quality Gates

Each gate names what enforces it. Rule ids are listed in the header of `runtime/GateRules.ps1`,
with red fixtures in `runtime/tests/Gates.Tests.ps1`; "schema" is `schema/`, checked by
`runtime/tests/Schema.Tests.ps1`. A clause with no binding names the issue that gives it one.

### C1 — Zero-risk tweaks
Every tweak is safe on any compatible system: no crash, no data loss, no broken app.
An `advanced` row carries a `riskNote` in en and tr (RK1, schema). A `moderate` or
`advanced` row needs two sources (schema). What the tool cannot do safely is a
`kind: manual` row with steps and no command (schema). The evidence rule is in `docs/PORTING.md`.

### C2 — Gain kinds, never numbers
Numeric impact scores are retired (D-5). A row carries `gain`, kinds from a closed list (schema).

### C3 — Copy format
Title: a command, verb first, no period. `why`: one or two sentences. `fixed`: one
sentence shown after a verified apply. `steps`: one to six items. en and tr have the
same shape; no command text and no restart wording in copy. Bound by the CP rules.

### C4 — English in code; the product ships en + tr
Code, comments, identifiers and docs are English. User text exists in English and
Turkish; Turkish letters appear only in `tr` fields and the Turkish strings file (C4,
AS1). Every category has a display name in both languages (CP16).

### C5 — Stable hardware ids
An instance is keyed by an immutable, order-independent id, never an index or a name
(IN1): adapters by `PnPDeviceID`, disks by `UniqueId`, a GPU by its PnP id, a monitor by
its device id. The screen shows the instance label, never the id (`runtime/tests/Summary.Tests.ps1`).

### C6 — Apply, verify, way back
Apply is followed by the row's own detect; a row is "fixed" only when that verify passes
(`runtime/tests/Apply.Tests.ps1`). `revert` writes the domain's own default (Windows stock,
the driver's default, the game's default); no previous value is stored anywhere (D-4).
A guard row has no revert, and a revert never repeats apply (GD1, schema). The restore
point is best-effort: a missing one is said on screen and does not stop the run.

### C7 — Caching
Retired with the old tree: the runtime is one run and keeps no cache.

### C8 — One setting per tweak
A row makes one registry write unless it names one of the compounds the schema lists (one
concept in several values, such as a DNS server pair). Bound by C8 and the schema's list.

### C9 — Machine-neutral
Nothing about the machine or account it was written on: no user name, drive letter,
library path, model, resolution or account id in a command (C9). A row on the user's own
state says `perUser: true` (PU1) and is not applicable when another account approved the
elevation. A game-file source names a path inside the game's own folders (SR1). In a game
file, match the stable part of a key and copy the volatile part through; the file's own range
comment beats a constant (`runtime/GameConfig.ps1`, `runtime/tests/GameConfig.Tests.ps1`).

### C10 — Vendor and platform complete
A vendor-specific concept ships for NVIDIA, AMD and Intel or the gap is on record.
Not-applicable is a first-class answer: `applicable` and `instances` decide it from
capability, never from a model list, and the row is then not shown as fixable
(`runtime/tests/Detect.Tests.ps1`). Editions and form factors (Home, laptop) are capability
checks too. No gate rule yet: #129 adds the vendor-sibling rule; known gaps are #64.

### C11 — Measured, or not claimed
A number a user sees was produced by an instrument on that machine, or it is not shown.
Copy holds no number with %, ms or fps (C11). A cleanup states no size; the runtime prints
the free-space difference it measured, or none (CL1). A sum of claims is not a measurement.
Frame, latency and thermal numbers come only from the doctor (#131), which owns the rest:
samples with a noise floor, "could not measure" with its reason, a vendor-neutral instrument.

## Risk Taxonomy

Every row carries `risk` (schema) and every row is shown. The split is D-27, bound by
`runtime/tests/Main.Tests.ps1`; a row with an unknown risk is never in the first set.

| Level | Meaning | Flow |
|---|---|---|
| `safe` | No side effects, proven on all hardware | first Enter |
| `low` | Well understood, rare edge case | first Enter |
| `moderate` | Two reputable sources, measurable benefit, some hardware variance | first Enter |
| `advanced` | Experimental, hardware-specific, or a perceptible cost | listed apart with its `riskNote`; second confirmation |

**There is no expert mode.** A setting whose cost is security, not frames (a Control Flow
Guard opt-out, a Defender exclusion, a mitigation switch) is never shipped on evidence
from another machine; it may be offered only after a gain was measured on this machine,
which needs the doctor (#131), and then as `advanced`. Red lines stay red under every rule: Secure Boot, HVCI /
core isolation, driver signature enforcement, test-signing, hardware-ID changes, kernel
drivers, Defender off and UAC off. No gate rule checks the red lines; review does.

## Project Map

Categories are a closed list (CP15): power, graphics, display, audio, input, network,
adapters, dns, storage, memory, background, privacy, windows, firmware, conditions,
cleanup, and one `game_<title>` folder per game. A folder is part of every row id and
page address; adding one is an owner decision.

```
tweaks/<category>/<name>.json   one row, the single source: copy, sources, commands.
                                The id is <category>:<name>, from the path.
schema/tweak.schema.json        the closed row shape; an unknown field fails.
runtime/
  Catalogue.ps1   loads rows (folder or bundle); the one command invoker.
  Detect.ps1      classifies each row: already-right, will-fix, cleanup, manual,
                  not-applicable, unreadable. A throw is unreadable, never right.
  Summary.ps1     pure Format-* functions for every screen line, 80 columns.
  Apply.ps1       restore point, apply, verify by re-detect, revert; reason codes.
  Journal.ps1     this run's record, in memory; never a setting value.
  Main.ps1        the flow: detect, summary, Enter, advanced question, closing menu
                  (report copy, cleanup, doctor).
  GameConfig.ps1  the one reader and writer of a game's own config file.
  Native.ps1      the one in-memory caller of a system library export (D-24); a
                  lazy module, loaded only for a row that says needs: native.
  Wlan.ps1        the Wi-Fi link in wlanapi.dll's numbers (signal, cipher, band),
                  through Native.ps1; never the text of netsh.
  VendorGate.ps1  Test-FpsRenderingVendor: which vendor's GPU games render on,
                  from driver and memory, never a model list.
  Nvidia.ps1      reads, writes and restores one NVIDIA driver setting of the
                  global profile, through Native.ps1.
  FramePacing.ps1 VRR panels and the frame cap derived from the panel's own
                  refresh rate (D-8).
  doctor/         the measuring half (#131), one lazy module (build.ps1 -Doctor):
                  Sampler (shared core, the one CIM read), Throttle (processor held
                  back by heat or power), Gpu (load, memory, temperature limits),
                  Network (ping, jitter, loss), Process (background load, DPC, memory
                  pressure), Health (drive heat and wear, PCIe link, hardware error
                  events), PresentMon (frame times, D-36; before and after, D-41), Findings
                  (orders findings, asks before every fix), Repair (the Windows file
                  repair), Report (the screen lines; in the bundle, not the module).
  GateRules.ps1   every gate rule and its list; gate.ps1 is the command line.
  run.ps1         bootstrap template: preflight, elevation, download, hash check.
  test.ps1        the one Pester entry.
  strings/        en.json, tr.json: every line the runtime prints.
  tools/          restore.ps1 + pester.pin.ps1, build.ps1, site.ps1 + site/. Not shipped.
  tests/          <Module>.Tests.ps1 per module; rows/<category>.Tests.ps1 per folder
                  through rows/RowTest.ps1 (a made-up PC in memory); fixtures/.
scripts/port_map/<stream>.json  every old-tree id and what became of it
                                (runtime/tests/PortMap.Tests.ps1).
.github/workflows/runtime.yml   CI for the new tree.
docs/PORTING.md                 how to port or add a row.
```

Invariants: a read field (`applicable`, `instances`, `detect`, `target.command`) reads;
only `apply` and `revert` write, and a native tool is called by its full System32 path
(NX1). No compiled or imported native code (AT1); a row that needs the native invoker
says `needs: native` (D-24). Values are compared in one canonical, invariant-culture form
(`runtime/Detect.ps1`). Every user string comes from `runtime/strings/`. The same commit
builds the same bundle, byte for byte.
