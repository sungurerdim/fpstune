# Porting or adding a row

A row is one file, `tweaks/<category>/<name>.json`. Its id is `<category>:<name>`, taken
from the path (lower case letters, digits, `_`); it is never a field. The schema
(`schema/tweak.schema.json`) is closed: an unknown field fails. `AGENTS.md` holds the rules
this page applies (Product Goal, C1-C11, Risk Taxonomy); the gate's rule list is the header
of `runtime/GateRules.ps1`.

## 1. Decide before you write

The old tree (`src/fpstune/settings/definitions/` and the executors it calls) is the source
to read, never to edit. For each old setting, read what it detects, what it writes, its
default, its applicability and its copy, then pick exactly one answer:

| Answer | When |
|---|---|
| tweak | a primary source supports the key, the value and its effect on current Windows 11 |
| guard (`guard: true`, no `revert`) | the right value is the Windows or driver default; the row detects drift and restores it. Also the way to retire a harmful old tweak (Product Goal 6) |
| manual (`kind: manual`) | the tool cannot do it safely; the user gets numbered steps |
| dropped | no primary source, a key Windows 11 ignores (no guards for no-ops), a tweak that can lower the ceiling, a security-costing switch or a red line |

Evidence rule: every row needs a primary source that you re-read: Microsoft Learn, the
vendor's own driver or INF documentation, or the game's own file. Old-tree text, forums,
guides and other tools are not sources. A `moderate` or `advanced` row needs two sources (rule SR2, and the schema).
A row ported on the old tree's word alone is listed in STATUS.md for a re-check, never
passed off as verified.

Risk: `safe` or `low` only for a well-understood row with no perceptible cost. A visible
cost, hardware variance or thin evidence is `advanced` with the cost in `riskNote` (en and
tr), or dropped. When in doubt, the higher risk or drop.

## 2. The five shapes

Copy the nearest existing row and change it.

| Shape | Example | What marks it |
|---|---|---|
| Plain registry row | `tweaks/power/power_throttling.json` | `detect`, `target.value`, `apply`, `revert` |
| Guard row | `tweaks/network/teredo.json` | `guard: true`, no `revert`; the target is the default |
| Derived target | `tweaks/power/cpu_boost.json` | `target.command` reads the default from the machine |
| Per-device row | `tweaks/adapters/rss_queues.json` | `instances` returns `{ id; label }` objects; commands get `$Instance` |
| Manual row | `tweaks/firmware/xmp_expo.json` | `steps`; no `apply`, `revert`, `target`, `fixed` or `restart` |

Field notes:

- `detect` returns exactly one scalar. A missing value reads as the Windows default, never
  as an error. A throw means "unreadable", never "already right".
- `applicable` returns exactly one boolean. No instance means not applicable.
- `apply` and `revert` receive `$Target` and, on a per-device row, `$Instance`.
- `revert` writes the domain's own default (the Windows stock value, or removal of a policy
  value that is absent by default). It never restores a stored previous value.
- An instance id is stable (C5): `PnPDeviceID` for adapters, `UniqueId` for disks; never an
  index, a name or `ifIndex`.
- `perUser: true` when any command names `HKCU` or a profile folder.
- `compound` names one of the schema's listed compounds; it is the only way to make more
  than one registry write (C8).
- `after: ["<category>:<name>"]` orders apply. `restart` is `none` or `reboot`.
- `needs: ["native"]` marks a row that calls the native invoker (D-24).
- `okExit: [<code>, ...]` lists the exit codes, besides 0, with which the native tool of
  `apply` or `revert` reports success (`verifier.exe /reset` answers 2, Dism answers 3010
  for "restart needed"). Any other non-zero code fails the row.
- `game: "<name>"` names the game or launcher whose own file the row writes, when the
  folder does not say it (a Steam row under `tweaks/background`). A row under
  `tweaks/game_<title>` needs no `game` field. While that program runs, the row is skipped.
- `vendor` (`nvidia`, `amd` or `intel`) marks a row for one GPU vendor, and such a row must
  carry `siblings`: for each of the other two vendors, the id of the row that does the same
  thing there, or `{ "gap": "<the reason no such row ships>" }` (C10). Neither field is
  allowed without the other.
- `volume` (cleanup rows only) is a read command that returns the drive, for example `D:`,
  on which the row frees space when that is not the system drive. A row whose detect
  answers -1 is then measured by the free space of that drive.
- `gateNote`: see "Every language and edition" in section 3.
- Cleanup rows (`kind: cleanup`, with `default`, `group`, optional `caution`) have detect
  (bytes) and apply, no revert; see rule CL1 before writing one.

## 3. Command rules

Windows PowerShell 5.1 syntax only: no ternary, `?.`, `??`, `&&` or `||`.

- Read fields (`applicable`, `instances`, `detect`, `target.command`) never write (RD1),
  never use a native tool's output (LN1) and never compare or select a human-text property
  such as a display name (LN2). Numbers, GUIDs, enums and registry values only.
- `-cmatch`, `-ceq`, `-clike`, `-creplace`; never `-match` or `-like` on letters (LN4).
  No `Invoke-Expression` (LN5).
- A native tool only in `apply` or `revert`, only as
  `& "$env:SystemRoot\System32\<name>.exe" <args>` (NX1); check `$LASTEXITCODE`.
  No `Add-Type`, no P/Invoke (AT1).
- Nothing about one machine: no user name, drive letter, model or resolution (C9). Derive
  the value from the device; never write a value the hardware could reject.
- Name every parameter (`-Path`, `-Name`, `-Value`, `-Type`). Create a key only when
  `Test-Path` says it is missing: `New-Item -Force` on an existing key empties it.
- A row writes no file. Only a cleanup row deletes; only a game row, through
  `runtime/GameConfig.ps1`, changes a game's own config file.

### Every language and edition

A row runs on every Windows 11 language and edition. Four rules hold that:

| Rule | Wrong | Right |
|---|---|---|
| LN6: a read field compares no enum or display text | `$a.InterfaceOperationalStatus -ceq 'Up'` | `[int]$a.InterfaceOperationalStatus -eq 1` (cast to a number), or a property on the identifier list in `runtime/GateRules.ps1` (`PnPDeviceID`, `RegistryKeyword`, ...) |
| LN7: an adapter's `.Name` reaches `-Name` of a `*-NetAdapter*` cmdlet only escaped | `Get-NetAdapterRss -Name $a.Name` | `Get-NetAdapterRss -Name ([WildcardPattern]::Escape($a.Name))` |
| LN8: nothing is formatted or parsed by the thread culture | `'{0}' -f $v`, `$v.ToString()`, `$s.ToLower()`, `[int]::TryParse($s, [ref]$n)`, `Get-Date -Format`, `[datetime]$s` | `[string]$v`, `$s.ToLowerInvariant()`, `[int]::TryParse($s, [Globalization.NumberStyles]::Integer, [Globalization.CultureInfo]::InvariantCulture, [ref]$n)`, a date built from its numbers |
| ED1: a row whose `apply` writes under `HKLM:\SOFTWARE\Policies\` reads `EditionID` in `applicable` | no `applicable`, or one that never reads the edition | `[string](Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction Stop).EditionID -cnotmatch '^Core'` |

`gateNote` is a row's answer to a rule it cannot satisfy: an object keyed by the rule id,
each value the reason, at least 20 characters. Only LN6 and ED1 accept one; LN7 and LN8
have no excuse.

- `"gateNote": { "LN6": "..." }`: the row compares enum text because no numeric value is
  documented (`tweaks/network/congestion_provider.json`).
- `"gateNote": { "ED1": "..." }`: the row writes a machine policy and does not check the
  edition because the policy works on Home (`tweaks/background/edge_startup_boost.json`).

The gate fails a note shorter than that, and a note on a row that has nothing to excuse.

## 4. Copy rules (en and tr, same shape)

Plain words a non-technical player understands; Turkish only inside `tr` fields.

- Title: a command to the tool, verb first (the verb list is in `runtime/GateRules.ps1`),
  no final period, short, unique in its language.
- `why`: one or two sentences: what Windows does and what it costs.
- `fixed`: one sentence shown after a verified apply; it never mentions a restart.
- `steps`: one to six items, each ends with a period and carries no number of its own.
- `riskNote`: one or two sentences naming the cost.
- No command text (registry root, backslash path, cmdlet name), no number with %, ms or
  fps (C11), no size in a cleanup row. One word per idea: the glossary is in the gate.
- The exact limits are rules CP1-CP16; the gate prints the one you broke.

## 5. Row tests

One file per folder: `runtime/tests/rows/<category>.Tests.ps1`. Read the comment block at
the top of `runtime/tests/rows/RowTest.ps1` (a complete example) and copy the nearest file:
power (registry and a System32 tool), network or memory (cmdlets with state), adapters
(instances), input (per-user, compound), firmware (manual). The helper runs the real row
against a made-up PC in memory: detect, apply, detect, revert, detect.

Every row needs at least:

- one will-fix reading with the exact `Writes` (path, name, value, type) and `RevertWrites`;
- one already-right reading with no write;
- not-applicable when the row has `applicable` or `instances`.

A guard row gives `Reverted = 'skipped'`. Never use `GetNewClosure` in a fake. See each new
test red once (break the expected value) before trusting it.

## 6. Port map

`scripts/port_map/<stream>.json` holds every old id of a stream. Each entry ends in exactly
one state; never add or remove an id:

- `{ "id": "...", "state": "ported", "row": "<category>:<name>" }`
- `{ "state": "replaced", "by": "<category>:<name>" }` (several old ids, one new row)
- `{ "state": "moved", "to": <issue number> }`
- `{ "state": "dropped", "reason": "why, with the source or the decision" }`
- `{ "state": "pending-owner", "note": "the open question" }` (never guess an owner decision)

`runtime/tests/PortMap.Tests.ps1` fails on an id without an entry and prints the counts.

## 7. Before every commit

With Windows PowerShell 5.1: `powershell -NoProfile -ExecutionPolicy Bypass -File <script>`.

```
runtime/gate.ps1                                                    exit 0, only "rows: <n>"
runtime/test.ps1 -Path runtime/tests/Schema.Tests.ps1               Failed: 0
runtime/test.ps1 -Path runtime/tests/rows/<category>.Tests.ps1 -Culture tr-TR   Failed: 0
runtime/test.ps1 -Path runtime/tests/PortMap.Tests.ps1              Failed: 0
```

The schema file needs PowerShell 7 (`pwsh`) on PATH; without it every schema test is
`Skipped`, which is not a pass, and the pull request's CI run checks the schema.

At most 8 rows per commit, with their tests and port-map lines. If a row needs a schema
field, a gate change, a new fake in the helper or a new category: stop and raise it; do not
work around it.
