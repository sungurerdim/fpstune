# SCOPE

Purpose: "Tune every point of a Windows 11 machine to the ceiling of *that* hardware and *that* internet line." (AGENTS.md, Product Goal)
Done when: #125 closes: the one-line tool is released and a second real machine ran it (#132 R3, P1).
Budget: units ≤ 27 · deps ≤ 52 · docs ≤ 237 KB
Rules reviewed: 2026-12-09 (fbbc86a)

A new unit gets a row here first. The budget is the size measured on
2026-12-09 (22 units, 43 dependencies, 197 KB of docs) plus 20 %, the
margin the owner approved in #157; `tweaks/` and `schema/` are data, not
code units, and are T0 with `runtime`. The old tree (D-21) stays T2 until #132
deletes it; its rows go with it, and the budget is measured again then.

| Unit | Tier | Serves | Evidence |
|---|---|---|---|
| runtime | T0 | the engine: catalogue, detect, apply, verify, the one line | AGENTS.md Project Map |
| runtime/doctor | T1 | measuring frame times, heat, network (#131) | D-6, D-36, D-41 |
| runtime/tools | T1 | build, page, Pester restore; not shipped | AGENTS.md Tools |
| runtime/tests | T1 | the Pester suite that holds every rule | AGENTS.md C1 to C11 |
| . | T1 | root files: README, AGENTS.md, decisions, status | AGENTS.md Start here |
| src/fpstune | T2 | frozen old app, read only as the source a row is ported from | D-21; deleted by #132 X5 |
| frontend | T2 | frozen old UI | D-21; deleted by #132 X3 |
| frontend/src | T2 | frozen old UI | D-21; deleted by #132 X3 |
| frontend/scripts | T2 | frozen old UI tooling | D-21; deleted by #132 X3 |
| frontend/e2e | T2 | frozen old UI tests | D-21; deleted by #132 X3 |
| scripts | T2 | port maps (read by runtime/tests/PortMap.Tests.ps1) and the diff budget | D-23; deleted by #132 X6 |
| tests | T2 | frozen old tests | D-21; deleted by #132 X4 |
| tests/test_api | T2 | frozen old tests | D-21; deleted by #132 X4 |
| tests/test_benchmark | T2 | frozen old tests | D-21; deleted by #132 X4 |
| tests/test_cli | T2 | frozen old tests | D-21; deleted by #132 X4 |
| tests/test_core | T2 | frozen old tests | D-21; deleted by #132 X4 |
| tests/test_executors | T2 | frozen old tests | D-21; deleted by #132 X4 |
| tests/test_health | T2 | frozen old tests | D-21; deleted by #132 X4 |
| tests/test_safety | T2 | frozen old tests | D-21; deleted by #132 X4 |
| tests/test_settings | T2 | frozen old tests | D-21; deleted by #132 X4 |
| tests/test_utils | T2 | frozen old tests | D-21; deleted by #132 X4 |
| tests/test_windows_contract | T2 | frozen old tests | D-21; deleted by #132 X4 |
