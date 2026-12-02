# Catalogue gate (decisions F1-D4 and F1-D7 G2/G3). Windows PowerShell 5.1.
#
#   powershell -NoProfile -File runtime/gate.ps1 [-Root <root>]
#
# <root> holds tweaks/<category>/<name>.json and runtime/*.ps1 (default: the
# repository root). One line per violation: "<rule-id> <file>: <reason>", then
# the line "rows: <n>" with the number of catalogue rows checked.
# Exit code 0 on a clean root, 1 on any finding.
#
# The rules and their list are in runtime/GateRules.ps1.
param([string]$Root)

$ErrorActionPreference = 'Stop'
if (-not $Root) { $Root = Split-Path -Parent $PSScriptRoot }
. (Join-Path $PSScriptRoot 'Catalogue.ps1')
. (Join-Path $PSScriptRoot 'GateRules.ps1')

$result = Invoke-GateRules -Root $Root
foreach ($line in $result.Findings) { Write-Output $line }
Write-Output "rows: $($result.Rows)"
if ($result.Findings.Count -gt 0) { exit 1 }
exit 0
