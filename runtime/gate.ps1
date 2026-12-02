# Catalogue gate (decisions D4 and D7 G2/G3). Windows PowerShell 5.1.
#
#   powershell -NoProfile -File runtime/gate.ps1 [-Root <root>]
#
# <root> holds tweaks/<category>/<name>.json and runtime/*.ps1 (default: the
# repository root). One line per violation: "<rule-id> <file>: <reason>".
# Exit code 0 on a clean root, 1 on any finding.
#
# Rules: LN1 native exe output never feeds applicable/detect/target/instances,
# LN2 human-text properties are never compared or parsed, LN3 every command
# parses, LN4 a pattern holding the letter i or an ASCII letter range is matched
# case-sensitively, C4 Turkish letters only in tr fields, C8 one registry write per tweak
# unless a compound is named, C9 no machine literal, C11 no number with %, ms or
# fps in why/fixed, ID1 the path forms a valid id, FS1 the runtime writes no
# file (cmdlet, .NET method by type or by name, writer, redirection), AS1 runtime/run.ps1 is plain ASCII, LD1 the catalogue does not load.
param([string]$Root)

$ErrorActionPreference = 'Stop'
if (-not $Root) { $Root = Split-Path -Parent $PSScriptRoot }
. (Join-Path $PSScriptRoot 'Catalogue.ps1')
. (Join-Path $PSScriptRoot 'GateRules.ps1')

$result = Invoke-GateRules -Root $Root
foreach ($line in $result.Findings) { Write-Output $line }
if ($result.Findings.Count -gt 0) { exit 1 }
exit 0
