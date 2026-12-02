# fpstune

Windows 11 Gaming Performance Optimization Tool

> **Rewrite in progress.** The released version is v0.2.2 and this page still
> describes it. The next version replaces the app with one PowerShell line and
> a catalogue of plain JSON tweaks you can read. Plan and progress: issue
> [#125](https://github.com/sungurerdim/fpstune/issues/125).

## Philosophy

| Criterion | Rule |
|-----------|------|
| **Zero-Risk** | All tweaks are safe, reversible, and tested on real hardware |
| **Frames First** | The minimum tier is the default answer; only information earns more |
| **Concrete Benefit** | Every setting has a measurable numeric impact score |
| **Measured, or Not Claimed** | A number you are shown was produced by an instrument on your machine |
| **Verified** | Apply → detect → verify cycle for every change |
| **English Only** | All strings in English; no locale-sensitive commands |

**Frames first, in full.** In a competitive game the frame rate is the point, so
the burden of proof runs the other way: every setting's default answer is its
lowest tier, and raising one has to be argued as *something the player reads*.
Enough visual detail to tell an opponent apart, enough audio to hear where a
sound came from — and not a tier above that, because everything above it is
spectacle and spectacle is what gets spent for frames.

Two things that are easy to get backwards. A quality tier is bought with frames,
so a machine that has not reached its own target has nothing to buy with; what
your games actually achieve is measured rather than assumed, and below target the
answer is the minimum tier that still carries the information. And minimum is not
zero — a preset that flattens spell effects buys frames and loses the fight, so
this rule raises a setting as readily as it lowers one.

**What we exclude:** placebo tweaks, kernel-mode drivers, Defender-disable, UAC-disable, firmware changes, registry hacks without benchmarks.

**What we include:** timer (HPET, dynamic tick, TSC sync), GPU vendor profiles (NVIDIA/AMD), power management, TCP/IP stack tuning, per-game config files.

---

## Tweaks Overview

**422 settings across 13 categories**, plus per-adapter network settings discovered from your own hardware at runtime. Every setting carries a `risk_level` (`safe` / `low` / `moderate` / `advanced`). Advanced tweaks are shown alongside the rest and surface an inline `risk_warning`.

| Category | Count | Highlights |
|----------|------:|------------|
| Game Configs | 200 | Per-game config file optimization (MW3, MW4, CS2, Heroes of the Storm, Fortnite, Apex Legends, Overwatch 2, Rainbow Six Siege) |
| System | 65 | Services, privacy, telemetry, scheduler, memory compression, startup apps |
| Maintenance | 39 | SFC, DISM, SSD retrim, temp/cache cleanup |
| GPU | 30 | NVIDIA driver settings (through NVAPI, nothing downloaded) and AMD profile optimizations |
| Network | 26 | TCP/IP, DNS, QoS — plus per-adapter driver keywords |
| Power | 30 | CPU clock behaviour under load and at idle, core parking, ceiling guards (max frequency, throttle states), USB suspend, disk timeout |
| Launchers | 9 | Steam, Battle.net overlay/GPU/shader settings |
| Core | 4 | Priority separation and MMCSS, held at Windows' own values |
| Game | 5 | Game Mode, Game Bar, HAGS |
| Audio | 4 | Per-output effects, sample rate, exclusive access, voice ducking |
| Visual | 2 | Animations, transparency |
| Storage | 4 | NVMe, disk timeout, write caching, Windows update reserve |
| Timer | 4 | Timer resolution, plus guards that remove a forced HPET clock, constant tick or TSC sync policy |

Counts are the static registry. On a real machine the network total is higher: each adapter contributes its own settings, and their choices come from that adapter's driver — a NIC that offers sixteen RSS queues is offered sixteen, not a number written into this repo.

---

## Installation

### Windows Executable

Prebuilt executables are published on the [Releases](https://github.com/sungurerdim/fpstune/releases) page. **There is no published release yet** — until the first tag lands, install from source.

Once a release exists, it is a single `.exe` with the UI bundled inside it. No
installer, no runtime to install, nothing written outside `%USERPROFILE%\.fpstune`.

#### Windows will warn you, and here is exactly why

SmartScreen shows *"Windows protected your PC"* for this executable. The reason
is mundane: the binary is **not code-signed**. A certificate that clears
SmartScreen immediately costs several hundred dollars a year, and since 2024
even an EV certificate no longer buys instant reputation — it accrues over
downloads. For an unfunded open-source tool the honest trade is to stay unsigned
and make the binary verifiable instead.

So verify it rather than trusting it:

```powershell
# 1. The hash of the file you downloaded
Get-FileHash .\fpstune.exe -Algorithm SHA256

# 2. Compare against fpstune.exe.sha256 on the same release page
```

Every release also carries a **GitHub build provenance attestation**, which is a
stronger claim than a hash: it says which commit, which workflow and which
runner produced that exact file. Check it with:

```bash
gh attestation verify fpstune.exe --repo sungurerdim/fpstune
```

That is not a signature and does not silence SmartScreen. It does mean nobody
can substitute a different binary for the one this repository built.

#### It will ask for Administrator

fpstune reads and writes registry keys under `HKLM`, power scheme values, and
network adapter driver properties. None of that is readable — let alone
writable — from a normal user token, so the executable requests elevation at
launch and Windows shows a UAC prompt.

Started without elevation, it relaunches itself elevated and the original window
exits. If you decline the prompt, nothing happens and nothing is changed.

### From Source

Needs only [uv](https://docs.astral.sh/uv/) (`winget install --id astral-sh.uv -e`):
it installs Python 3.12 and, through the dev extra, Node.js into the project.

```bash
git clone https://github.com/sungurerdim/fpstune.git
cd fpstune
start.bat                       # or: uv run fpstune serve
```

The first start builds the UI once; after that `serve` behaves exactly like the
executable — one process, the UI served from `frontend/dist`, elevation requested
by fpstune itself. `uv run fpstune serve --dev` runs Vite with live reload instead.

If a double-clicked `start.bat` window closes without the UI opening, the launcher
writes the reason to `%TEMP%\fpstune-start.log` and fpstune writes each start step
to `%USERPROFILE%\.fpstune\logs\serve.log` (the failure message prints the first
path too). Elevation has one owner — fpstune itself — so Windows asks once and the
launcher window closes while the elevated one stays open.

Starting fpstune while another copy is running closes the running one — a graceful
stop, asked for over loopback HTTP, that waits for an apply or measurement in progress —
and takes its place. A copy that no longer answers (crashed or hung, still holding the
single-instance lock) is ended after that: only processes whose executable and command line
show fpstune, with their own fpstune children and supervising parent, and each one is logged;
any other program is never touched. If the lock still does not come free, the new start
stops and says what it tried.

---

## Quick Start

### Web UI

```bash
fpstune     # starts the backend and opens the browser
```

This is the path that applies settings, because it is the path that shows what
each change costs as well as what it gains, and verifies afterwards that the
change actually took effect.

For development, with live reload:
```bash
uv run fpstune serve --dev   # API plus Vite, both reloading on edit
```

### CLI

The command line reports and measures; it does not apply. A second apply path
that skipped the verification step would be a way to believe a machine had been
tuned when it had not.

```bash
fpstune status       # what this machine is set to, and what is left to do
fpstune gpu          # how this GPU is configured, and what would change
fpstune nvidia-dump  # save every NVIDIA global driver setting to a file, for diagnosis
fpstune cleanup      # free disk space
fpstune bios         # reboot straight into BIOS/UEFI setup (--cancel to abort)
fpstune serve        # start the web UI by hand (--port, --no-browser; --dev from source)
fpstune update       # check whether a newer release exists
fpstune -v status    # any command, with the full log
```

Three commands are measurement trees of their own, each with `list` and
`compare` subcommands: `fpstune fps` (PresentMon capture — see below),
`fpstune network-bench` (latency and jitter against named targets) and
`fpstune dpc-bench` (DPC latency and timer resolution). `--help` on any of them
lists the rest of its tree.

---

## Development

### Tasks ([Taskfile](https://taskfile.dev/))

```bash
task                # list all tasks
task install        # Python, Node.js and the UI's node_modules, all through uv
task serve          # start from source (UI built first when stale)
task dev            # API plus Vite with live reload
task test-fast      # pytest without coverage
task test-frontend  # vitest run
task lint           # ruff + mypy
task build          # dist\fpstune.exe, the way CI builds it
task lock           # regenerate uv.lock
```

### Without the Taskfile

```bash
uv sync --locked --extra dev
uv run fpstune serve --dev
uv run pytest -x --tb=short
uv run ruff check src tests
```

---

## Settings API

| Endpoint | Method | Description |
|----------|--------|-------------|
| `/api/settings/definitions` | GET | All setting definitions. Includes the per-adapter settings discovered from your hardware, so the registry is built once at startup in the background — the request itself is instant unless it beats that warm-up |
| `/api/settings/detect` | POST | Parallel detection of all settings (empty body). Each id answers with one state object: `current`, `applicable`, `recommended`, `default`, `default_source` (whose stock the default is), plus `error` and `finding` when there are any |
| `/api/settings/{id}/apply` | POST | Apply a value, detect, verify; answers with the same state object under `state`. Reset is this call with the setting's own default (Windows, driver or game) as the value |
| `/api/settings/bulk/stream-apply` | POST | The one bulk path: body `{"settings": {id: value}}`, SSE per-setting events (started, applied, verified, failed, done). A bulk reset sends each row's `default` |

The settings surface is the largest, not the whole API. The other groups, all
under `/api`, exist so the UI never has to shell out for anything:

| Surface | What it covers |
|---------|----------------|
| Display | `/display/refresh`, `/display/{index}/auto` and `/display/{index}/confirm` |
| Network | `/network/refresh`, plus per-adapter enable/disable and connection toggle |
| Audio | `/audio/refresh`, per-device enable/disable, and per-device loudness EQ |
| Storage | `/storage/{drive}/optimize` — trim or defragment one drive |
| Hardware and status | `/system`, `/hardware`, `/activity`, `/self-check` |
| Safety | `/restore-point` — create a System Restore point |
| Updates | `/update/check` and `/update/install` — the published release, checksum-verified before it replaces the exe |

With `FPSTUNE_DEBUG=1` the interactive API docs are served at `/docs`; a normal run serves none.

---

## Did it actually do anything?

Every setting carries an `impact_scores` claim — `{"fps": "+3-5%"}`,
`{"latency_ms": -15.0}`. None of those numbers came from *your* machine. They
came from vendor documentation, community benchmarks, somebody else's hardware.

So there is an engine that compares them to yours, and most of its rules exist
to stop it flattering itself:

- **A shared measurement is not per-setting evidence.** Apply forty settings,
  measure once, and you have learned what forty settings did together. Splitting
  that credit forty ways would be inventing data, so a round knows how many
  settings changed and only a one-setting round produces per-setting verdicts.
- **Noise is not a result.** Two runs of the same measurement on an idle machine
  differ. Every round measures its own noise first and refuses to call anything
  smaller than that a change.
- **"Not checked" is never reported as "no effect."** A frame-rate claim cannot
  be checked without a game running. That is a limit of the measurement, not a
  fact about the setting.
- **A sum of claims is not a measurement.** Adding every setting's claimed gain
  together produces a headline number no instrument could ever confirm. It has
  been shipped here three times and removed three times; it is now a rule.

### The instrument is fixed, the load varies

[PresentMon](https://github.com/GameTechDev/PresentMon) measures anything that
renders — any vendor, D3D9/11/12, OpenGL, Vulkan — so whatever we put in front
of it (your game, or a scene fpstune draws itself) comes back in the same
vocabulary: frame time, CPU busy, GPU time, GPU wait, input-to-photon latency.
That is what makes "max settings here, low settings there" one comparison on one
axis instead of two unrelated scores.

The corollary is that a stress test is not a performance test. A power-virus
stress test answers "how hot, how stable"; it does not answer "what does this
machine reach", so it is not part of fpstune at all.

| Endpoint | Method | Description |
|----------|--------|-------------|
| `/api/benchmark/verify/coverage` | POST | Which of these settings' claims are measurable here, which are not, and why — answered *before* anything runs |
| `/api/benchmark/verify/sources` | GET | The instruments themselves: what each can measure, and what each requires |
| `/api/benchmark/verify/sample` | POST | Take one measurement sample now, for a before/after pair |
| `/api/benchmark/verify/round` | POST | Judge a before/after pair and return the verdict — nothing is written to disk |
| `/api/benchmark/headroom` | GET | What each known game last reached on this machine, against what the display could show |
| `/api/benchmark/headroom/measure` | POST | Measure now, on a game that is running |
| `/api/benchmark/suite` | GET | Which benches exist, which can run here, what each costs, and why the rest cannot |
| `/api/benchmark/suite/run` | POST | Run them, streaming one event per bench (SSE) |
| `/api/benchmark/suite/compare` | POST | Judge two runs metric by metric — nothing is stored |

The suite is six instruments, and none of them needs a game running:

| Bench | Measures |
|-------|----------|
| Frame pacing | Whether the machine holds a cadence — interval, p99, p999, jitter, missed frames |
| Timer and scheduling | Timer resolution, sleep accuracy, timing jitter |
| Memory | Bandwidth, and dependent-load latency |
| Disk | Sequential MB/s, 4K random IOPS and p99 latency, past the file cache |
| Latency on an idle line | Round trip and jitter with nothing else on the line — the baseline the loaded number is judged against |
| Throughput and load | Download rate, and what the round trip does while the line is busy |

The last two are separate entries on purpose: latency at idle and latency under
load answer different questions, and `GET /api/benchmark/suite` returns them
separately.

"Run everything" does not mean every bench. The throughput one downloads about
25 MB, so it runs when you name it — a button that spends your data because you
pressed the broad one is a button that gets pressed once.

Coverage over the shipped registry today: **324 of 664 claims are measurable**
(151 via network latency, 151 via PresentMon, 6 via timer jitter, 3 via disk
I/O, 1 via memory bandwidth, 1 via throughput). The rest are listed with a
reason rather than dropped, and they are not one pile.
109 are not the kind of claim an instrument settles at all — privacy, whether
a footstep is audible — and filing those as gaps would invent a to-do list
nothing can ever close. The real shortfall is 231: 198 name the instrument
this build lacks (68 need a GPU/CPU-bound split, 35 a CPU-time sampler, 29 a
memory or VRAM sampler), 23 state no number at all, and 10 state a ceiling
that cannot be scored as a gain in either direction.

That second number is the point. A tool reporting "4 of 4 claims verified" after
silently discarding fifty-six is saying something false with true arithmetic.

---

## Safety

1. **System Restore Points** — created before any operation that writes: apply and reset alike
2. **Verify after Apply** — every apply is followed by detection to confirm the change took effect, so a write that silently failed is reported rather than assumed
3. **One way back: reset to default** — each setting returns to its own domain's default: Windows stock for system settings, the driver's own default for hardware, the game's own default for game settings. The button says which and shows the value; a default that cannot be derived is not invented.
4. **Protected Services** — critical services cannot be disabled
5. **Applicability checks** — NVIDIA tweaks hidden on AMD systems; a setting whose feature is absent from your hardware is not offered at all
6. **Advanced tweaks** show alongside the rest with an inline `risk_warning` badge

fpstune stores no previous values and keeps no history: the way back is one reset
to each setting's own default, and start-up deletes the `originals.json` and
`history.json` that earlier releases kept.

There is no file-level backup manifest — earlier versions of this README
described one, and it was never implemented.

---

## FPS Benchmarking

fpstune integrates [PresentMon](https://github.com/GameTechDev/PresentMon) for real-game FPS capture:

```bash
fpstune fps install                        # auto-download PresentMon
fpstune fps start --game "game.exe"        # start capture
fpstune fps stop --name "before"           # save session
fpstune fps list                           # saved sessions
fpstune fps analyze                        # metrics for one session
fpstune fps compare --before b --after a   # before/after diff
```

Metrics: avg FPS, 1% low, 0.1% low, frame time std-dev, stutter count.

---

## Architecture

```
src/fpstune/
  api/              FastAPI backend
    routes/         settings.py + settings_stream.py (detect, apply, SSE bulk apply),
                    system*.py, display.py, benchmark*.py, safety.py, updates.py
  settings/         Settings engine
    definitions/    16 category files producing the 422 settings in 13 categories —
                    the file count and category count differ because the game-config
                    files generate most of their settings from per-game tables
                    rather than writing each out as a literal
    executors/      Registry, PowerShell, Netsh, POWERCFG, NvProfile, game config writers
    detection.py    Parallel detection (ThreadPoolExecutor)
    applicability.py  HardwareContext filtering + values_equal()
    base.py         SettingExecutor schema (risk_level, evidence_level, impact_scores)
  core/             DISM, NVIDIA driver settings (NVAPI)
  safety/           System Restore points; deletes the files earlier releases kept
  benchmark/        PresentMon, DPC latency, the suite, claim verification
  commands/         the CLI surface (status, gpu, fps, cleanup, ...)
  utils/            Hardware detection, admin check, logging, PowerShell runner

frontend/src/       React + Vite + TypeScript + Tailwind
  components/       TabNavigation (Optimize, Cleanup, Measure), OptimizeTab,
                    DiskCleanupTab, BenchmarksTab, CategorySection/CategoryApply,
                    TweakRow/TweakRowList/TweakDetail, SelectionToolbar (SSE bulk),
                    hardware/ device cards, SuitePanel, VerifyPanel, HeadroomPanel,
                    MeasuredLedger, ActivityLog
  store/            Zustand (settings state + selection) and store-aware services
                    (detection manager, action runner, notifications)
  lib/              API client, tweakDomain predicates, pure formatting helpers
```

The 56-principle catalogue this repository is built against is applied in
[`docs/PRINCIPLES.md`](docs/PRINCIPLES.md): for every principle, what it means
here, whether the catalogue's profile applies to a local Windows 11 desktop tool,
and what fails when it is broken.

**Data flow:** React UI → `POST /api/settings/{id}/apply` → `CommandExecutor.apply()` → PowerShell/registry → `_finalize_apply_response()` → detect+verify → Zustand update → UI refresh.

**Bulk SSE flow:** SelectionToolbar → `bulkStreamApply` (a reset sends each row's `defaultValue`) → `/bulk/stream-apply` → per-setting `asyncio.to_thread` → streamed events → row status badges.

---

## Requirements

- **Windows 11**, any edition and display language
- Administrator privileges required
- From source: only uv (Python 3.12 and Node.js come with it). CI runs the
  backend suite on Python 3.12, the interpreter the executable ships with

---

## Building

```bash
build_exe.bat                   # or: task build — UI first, then PyInstaller; dist\fpstune.exe
```

The CI `package` job builds the same way, then starts the exe and checks that it
serves its UI and its settings before keeping it as an artifact.

---

## License

MIT — see LICENSE.

## Disclaimer

This software modifies Windows system settings. All changes are reversible. Use at your own risk and always verify with a system restore point.
