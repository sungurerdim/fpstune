# Security

fpstune is started by one line that downloads a script and runs it as administrator.
You should know exactly what you are trusting before you run it. This page says what the
code does today, and marks what is only planned.

## Report a vulnerability

Report it privately with GitHub's
[private vulnerability reporting form](https://github.com/sungurerdim/fpstune/security/advisories/new).
Please do not open a public issue.

Say what you did, what happened and what you expected. Steps that reproduce it on a clean
Windows 11 install help most.

## Supported versions

| Version | Supported |
|---|---|
| The newest release of the one-line tool, and `main` | Yes |
| Older releases of the one-line tool | No: run the newest one |
| The old app (`fpstune.exe`, v0.2.2 and earlier) | No: it is frozen and gets no fixes |

No release of the one-line tool exists yet. Until the first one, report against `main`.

## What the one line does

The one line is:

```powershell
irm https://github.com/sungurerdim/fpstune/releases/latest/download/run.ps1 | iex
```

It downloads a small script, `run.ps1`, from the newest GitHub release of this repository
and runs it. In this order, `run.ps1`:

1. Checks the PC: Windows 11, 64-bit Windows PowerShell 5.1, no security policy that
   restricts scripts. If a check fails it prints one sentence and stops. Nothing else has
   happened at that point.
2. Asks for administrator rights (the Windows prompt), if it does not have them. It then
   starts the same release's `run.ps1` again as administrator. Nothing more is downloaded
   before you approve.
3. Downloads one file, the bundle, into memory. The bundle holds the runtime and every
   tweak.
4. Computes the SHA-256 of the bundle and compares it with the value written inside
   `run.ps1`. If they differ it refuses and runs nothing.
5. Runs the bundle.

The bundle then reads the PC, shows what it would change, and changes nothing until you
press Enter.

## What is pinned, and what that proves

Each released `run.ps1` carries three fixed values: its release tag, the address of that
release's bundle, and the bundle's SHA-256.

**What the hash check proves:** the bundle that runs is, byte for byte, the bundle that
was built together with that `run.ps1`. A damaged download, or a bundle swapped on its
own, is refused.

**What it does not prove:**

- It does not prove that `run.ps1` itself is genuine. `run.ps1` and the bundle come from
  the same place. Someone who could replace release files in this repository could
  replace both, with a matching hash.
- It is not a signature. The scripts are not code-signed.
- It does not prove the code is safe. It only ties the bundle to the `run.ps1` beside it.

So the trust you give is: GitHub's HTTPS, and the security of this repository and its
releases. Releases are published by hand by the repository owner.

**What you can check yourself:** the build is repeatable. `runtime/tools/build.ps1`
refuses files that are not committed, and the same commit with the same build arguments
gives the same bundle and the same SHA-256. The CI workflow
(`.github/workflows/runtime.yml`) builds the bundle twice and fails when the two hashes
differ. Publishing the build arguments of each release, so anyone can rebuild it and
compare, is planned.

## Read it before you run it

- Show the script without running it: run the one line and leave out `| iex`. Or open
  the same address in a browser.
- `run.ps1` names the bundle's address and its SHA-256 near the top. Download the bundle,
  read it, and compare with `Get-FileHash <file> -Algorithm SHA256`.
- Every tweak is a readable JSON file in [`tweaks/`](tweaks/), with the exact commands it
  uses to check, apply and revert, and its sources. A catalogue page that shows the same
  commands is planned.

## Why it asks for administrator rights

Most of what it tunes cannot be changed otherwise: system-wide registry values, services,
power settings, network adapter settings, and the Windows restore point. If you are not
comfortable with that, do not run it.

If a different account approves the administrator prompt, the tool notices and leaves
per-user settings alone, because it would change them for that account and not for yours.

## What it changes, and what it writes to disk

- **Settings.** Registry values and Windows settings, one per tweak. After each change it
  reads the setting again and reports "fixed" only when the new value is there. The first
  Enter applies only tweaks with risk safe, low or moderate. Advanced tweaks are listed
  apart with their cost and need a second, typed confirmation.
- **No file of its own.** The tool installs nothing and leaves no program, log or settings
  file behind. A gate rule in the repository (FS1) fails the build of any runtime code
  that writes a file.
- **A game's own config file.** A game tweak changes a value in a line that already exists
  in that game's config file. It never adds a line, and it refuses to write while the game
  or its launcher is running.
- **Cleanup tweaks delete files**, such as temporary files and caches. That is their
  purpose, and deleted files do not come back.
- **One exception: the doctor.** The doctor is the measuring mode a run offers; it is
  part of the bundle and starts only when you choose it. To read frame times it may
  download one pinned release of PresentMon, an open-source frame-time tool, checked
  against a fixed size and SHA-256. It asks before every download, and removes the file
  when it finishes. The main one line never downloads a program.

Network use is the two downloads above (`run.ps1` and the bundle). When you start the
doctor, it also sends echo requests (ping) to your router and to the DNS server your PC
uses while it measures, and downloads PresentMon if you agree. The tool has no telemetry,
no account and no update check, and sends nothing about you or your PC.

## Restore point

Before the first change, the tool asks Windows to make a restore point. If one was made
in the last 24 hours, that one is used instead.

- It never turns System Protection on. If it is off, the tool says so before you press
  Enter, and you choose whether to go on without a restore point.
- If Windows fails to make one, nothing has been changed yet, and you are asked again.
- A restore point covers Windows settings. It does not bring back files a cleanup
  deleted, and it is not a backup of your game config files.
- The other way back is the revert command of each tweak, which puts the Windows, driver
  or game default back. The tool stores no previous values.

## What it never touches

Secure Boot, core isolation (HVCI), driver signature enforcement, test-signing, hardware
identifiers, kernel drivers. It never turns off Microsoft Defender or UAC and never adds a
Defender exclusion. If your antivirus flags the script, do not turn the antivirus off:
report it in an issue.

## Withdrawing a bad release

A fixed process is not decided yet. What follows from the code: the one line always
fetches the newest release, so a bad release has to be deleted, or marked as a
pre-release, as a whole; the one line then fetches the newest release left. Once a
release's files are deleted from GitHub, a copy of its `run.ps1` someone saved earlier
downloads nothing and runs nothing: it fails at the download of the bundle.

## Out of scope

- Attacks that need an administrator account that is already compromised, or physical
  access to the PC.
- A tweak that did not improve performance on your PC. That is a bug report, not a
  security report.
