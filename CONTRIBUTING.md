# Contributing to fpstune

fpstune is a set of JSON files (one per tweak) and a small Windows PowerShell 5.1
runtime that reads them. Most contributions add or change one tweak file.

The old Python and React app (the `src`, `frontend` and `tests` folders) is frozen
until it is removed: no changes are accepted there.

## Before you start

- For a new tweak, open a "tweak proposal" issue first. A tweak needs a primary source
  (Microsoft Learn, the vendor's own documentation, or the game's own file). Forum posts,
  guides and other tools are not sources.
- Read [`AGENTS.md`](AGENTS.md) for the project rules: what counts as a tweak, the risk
  levels, and what fpstune never touches.
- A security problem is reported privately: see [`SECURITY.md`](SECURITY.md).

## What you need

- Windows 11 with Windows PowerShell 5.1 (it is part of Windows; nothing to install).
- git.

Run every script with the same engine a user has:

```
powershell -NoProfile -ExecutionPolicy Bypass -File <script> [arguments]
```

| Script | What it does |
|---|---|
| `runtime/tools/restore.ps1` | Downloads the pinned test framework (Pester) into `runtime/.modules`, checked against a pinned hash. Run it once per checkout. No arguments. |
| `runtime/test.ps1 [-Path <file or folder>] [-Culture <name>]` | Runs the tests. The exit code is the number of failed tests. `-Culture tr-TR` runs them as a Turkish PC would. |
| `runtime/gate.ps1 [-Root <folder>]` | Checks every tweak file and the runtime rules. Prints one line per problem, then `rows: <n>`. Exit code 1 on any problem. |

## Add or change a tweak

A tweak is one file: `tweaks/<category>/<name>.json`.
[`docs/PORTING.md`](docs/PORTING.md) is the full guide: the shapes a row can take, the
rules for its commands, and how to test it. In short:

1. Copy the nearest existing row in the same folder and change it.
2. Give it a primary source you have read yourself, and a risk level. When in doubt,
   pick the higher risk.
3. Write the text in English and Turkish (the copy guide below).
4. Add its test to `runtime/tests/rows/<category>.Tests.ps1`. Break the expected value
   once and see the test fail before you trust it.
5. Run the checks below.

Do not work around a rule. If a row needs a new schema field, a new category or a gate
change, stop and raise it in the issue.

## Copy guide

The player reads this text in a console, often in a hurry. Write for someone who has
never opened the registry.

Every text field has an `en` and a `tr` form with the same shape: the same number of
sentences and the same number of steps.

| Field | What it is | Example (en / tr) |
|---|---|---|
| `title` | A command to the tool. Verb first, short, no period at the end. | "Turn off power throttling" / "Güç kısıtlamasını kapat" |
| `why` | One or two sentences: what Windows does, and what that costs the player. | "Windows slows processes it treats as background work to save power, which can delay a game's audio." |
| `fixed` | One sentence shown after the change was checked. It says what is true now. | "Power throttling is now off, so a game's background threads keep their full clock speed." |
| `steps` | For a manual row: one to six things the player does, in order. Each ends with a period and has no number of its own. | "Open Control Panel, then Hardware and Sound, then Power Options." |
| `riskNote` | One or two sentences naming the cost. | "Power draw and heat rise; on a laptop this shortens battery life." |

Rules for both languages:

- Plain words. One word per idea: if the row says "CPU", it does not also say
  "processor".
- No command text: no registry path, no cmdlet name, no file path.
- No number with %, ms or fps. fpstune shows no number it did not measure.
- A side effect the player will see (for example a browser showing "managed by your
  organization") goes in the second sentence of `why`.
- `fixed` never mentions a restart; the tool adds that itself.
- Plain characters only: no arrows, long dashes, emoji or exclamation marks.

Turkish:

- A title uses the bare command form: "kapat", "kaldır", "geri yükle".
- A sentence that speaks to the player uses the polite form: "açın", "seçin", "basın".
- `fixed` uses the present tense, like the existing rows: "... artık kapalı",
  "... artık kullanıyor".
- Write real Turkish, not a word-for-word translation. Keep product and menu names as
  Windows shows them on a Turkish PC.
- Turkish text lives only in `tr` fields and `runtime/strings/tr.json`, never in a
  `.ps1` file.

The exact limits (lengths, sentence counts, the verb list, the word list) are checked by
the gate. It prints the rule you broke.

## Check your change

```
runtime/gate.ps1                                                       exit 0, only "rows: <n>"
runtime/test.ps1 -Path runtime/tests/Schema.Tests.ps1                  Failed: 0
runtime/test.ps1 -Path runtime/tests/rows/<category>.Tests.ps1 -Culture tr-TR   Failed: 0
```

The schema file needs PowerShell 7 (`pwsh`) on PATH: Windows PowerShell 5.1 has no
`Test-Json`. Without it the run warns and counts every schema test as `Skipped`, which is
not a pass; the pull request's CI run checks the schema then.

For a change to the runtime itself, run the whole suite, once plain and once with
`-Culture tr-TR`: `runtime/test.ps1`. A test that passes only on an English PC counts as
failing.

Runtime code (`runtime/*.ps1`) follows a few hard rules; `AGENTS.md` gives the reason for
each:

- ASCII only, and only syntax that Windows PowerShell 5.1 understands.
- Exact matching with `-cmatch`, `-ceq`, `-clike`, `-creplace`.
- Never read the human-language output of a Windows tool. Use numbers, GUIDs and objects.
- The runtime writes no file.

## Commits

- [Conventional Commits](https://www.conventionalcommits.org/): `feat:`, `fix:`, `docs:`,
  `test:`, `refactor:`, `ci:`, `chore:`. Use `feat` only when a user can do something new,
  and `fix` only when something a user saw broken now works.
- Subject at most 50 characters; body lines at most 72.
- End the message with `Refs sungurerdim/fpstune#<issue number>`.
- Keep commits small: at most 12 files and 800 changed lines, and at most 8 tweak rows
  with their tests. Split a larger change.
- Never skip the hooks with `--no-verify`.

## Pull requests

Branch from `main`. One purpose per pull request. The description must show:

- **What and why**, with the issue number.
- **The commands you ran and what they printed**: the `rows: <n>` line of the gate and
  the `Failed: 0` line of each test run, including the `-Culture tr-TR` run. "Tests pass"
  is not enough.
- **For a tweak**: the sources, the risk level and why, and whether you tried it on a real
  PC (say which Windows edition and language, and which hardware when the row is about a
  device). Say so plainly if you did not.
- **For a bug fix**: a test that fails without the fix.

Everything in the repository is written in English, except the Turkish `tr` fields and
`runtime/strings/tr.json`.

## Conduct and licence

Be kind; the [Code of Conduct](CODE_OF_CONDUCT.md) applies. Your contribution is released
under the repository's [licence](LICENSE).
