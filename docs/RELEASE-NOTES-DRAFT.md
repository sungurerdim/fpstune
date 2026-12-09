# Release notes (draft)

Draft for the first release of the one-line tool. The owner cuts the release by hand and
fills in the placeholder `<tag>` (a version above 0.2.2). The one line is the
newest-release address (D-40). Remove this paragraph when publishing.

---

## fpstune `<tag>`

fpstune is no longer an app you download. It is one line you paste into Windows
PowerShell. It checks your Windows 11 PC, shows what it would fix, and changes nothing
until you press Enter.

```powershell
irm https://github.com/sungurerdim/fpstune/releases/latest/download/run.ps1 | iex
```

Open **Windows PowerShell** from the Start menu, paste the line, press Enter, and approve
the administrator prompt.

## Coming from the exe

If you used `fpstune.exe` (v0.2.2 or earlier), this release replaces it.

- **There is no exe any more.** This release has no `fpstune.exe`, and none will follow.
  The update button of the old app cannot install this release, because the release has
  no exe; that is expected.
- **Nothing is installed.** The one line downloads the tool into memory, runs it, and
  leaves no program or settings file behind. Run the same line again whenever you want.
- **The old app gets no more fixes.** Please remove it (next section).
- **Settings the old app changed stay as they are.** The new tool reads your PC again and
  lists what it would fix. Where an old tweak turned out to do harm, the new tool puts the
  Windows default back.

### Added

- One line to run; no download, no installer, no window to keep open.
- English and Turkish, chosen from your Windows display language.
- Every tweak is a readable file in the repository with its sources and the exact
  commands it uses to check, apply and revert.
- Each change is checked after it is made. A change is reported as fixed only when the
  new value is really there.

### Changed

- **The first Enter applies only the safe, low and moderate risk fixes.** Advanced fixes
  are listed apart, each with its cost, and are applied only if you type the confirmation
  word at a second question.
- **Restore point when Windows allows it.** Before the first change the tool asks Windows
  for a restore point (one made in the last 24 hours is reused). If System Protection is
  off, the tool says so before you press Enter and does not turn it on for you.
- **No "reset" button.** To undo, use Windows System Restore, or the revert command of a
  tweak, which puts the Windows, driver or game default back.
- **No promised numbers.** The tool shows no gain in percent, milliseconds or frames per
  second that it did not measure on your PC.

### Removed

- `fpstune.exe`, the browser window, the Measure tab and its benchmark downloads, and the
  update button.
- The "FPS Balanced" power plan. The new tool works on the Windows Balanced plan.
- The firewall rules of the old Call of Duty port tweak (see below).

## Remove the old app

1. Close the old app.
2. Remove its power plan, if it made one: open Control Panel, then Hardware and Sound,
   then Power Options. If a plan named "FPS Balanced" is listed, select the Balanced plan
   first, then choose "Change plan settings" next to FPS Balanced and "Delete this plan".
3. Delete `fpstune.exe` from wherever you saved it (for example Desktop or Downloads).
   If a file named `fpstune.exe.old` sits beside it, delete that too.
4. Delete the folder named `.fpstune` in your user folder. It holds the old app's logs,
   measurements and downloaded test tools. The new tool uses none of them.

The old app was a single file. It has no uninstaller and no entry in "Installed apps".

### What the new tool cleans up for you

| Leftover | What happens |
|---|---|
| Firewall rules of the old Call of Duty port tweak | Removed by the first Enter. The old tweak opened those ports for every program on every network; Windows has no such rules by default. Rules you made yourself for one program are not touched. |
| The "FPS Balanced" power plan | Not removed for you. While the `.fpstune` folder still exists, the tool shows the steps of step 2 above as a manual item. While that plan is active, the tool cannot compare your power settings with the Windows default, so run the one line again after you delete it. |
| The `.fpstune` folder and `fpstune.exe.old` | Delete them by hand (steps 3 and 4 above). The first Enter does not delete them. A cleanup entry for them is in the catalogue, and the separate cleanup tool that will run it is planned. |

## Check what you run

`run.ps1` carries the SHA-256 of the one file it downloads and refuses to run anything
else. What that does and does not prove, and how to read the script before running it,
is in [SECURITY.md](https://github.com/sungurerdim/fpstune/blob/main/SECURITY.md).

## Requirements

Windows 11, 64-bit, Windows PowerShell 5.1 (part of Windows), and an administrator
account to approve the prompt.
