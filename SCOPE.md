# SCOPE

Purpose: "Tune every point of a Windows 11 machine to the ceiling of *that* hardware and *that* internet line." (AGENTS.md, Product Goal)
Done when: #125 closes: the one-line tool is released and a second real machine ran it (#132 R3, P1).
Budget: units ≤ 27 · deps ≤ 52 · docs ≤ 237 KB
Rules reviewed: 2026-12-09 (fbbc86a)

A new unit gets a row here first. The budget is the size measured on
2026-12-09 (22 units, 43 dependencies, 197 KB of docs) plus 20 %, the
margin the owner approved in #157; `tweaks/` and `schema/` are data, not
code units, and are T0 with `runtime`. The old tree (D-21) left with #132
(D-46); its last state is the tag `old-tree-final`.

| Unit | Tier | Serves | Evidence |
|---|---|---|---|
| runtime | T0 | the engine: catalogue, detect, apply, verify, the one line | AGENTS.md Project Map |
| runtime/doctor | T1 | measuring frame times, heat, network (#131) | D-6, D-36, D-41 |
| runtime/tools | T1 | build, page, Pester restore; not shipped | AGENTS.md Tools |
| runtime/tests | T1 | the Pester suite that holds every rule | AGENTS.md C1 to C11 |
| . | T1 | root files: README, AGENTS.md, decisions, status | AGENTS.md Start here |
