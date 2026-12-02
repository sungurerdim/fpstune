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
# Case-insensitive matching must not depend on the machine culture (Turkish I).
[Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::InvariantCulture
if (-not $Root) { $Root = Split-Path -Parent $PSScriptRoot }
if (-not (Test-Path -LiteralPath $Root -PathType Container)) {
    Write-Output "LD1 ${Root}: root folder not found"
    exit 1
}
. (Join-Path $PSScriptRoot 'Catalogue.ps1')
. (Join-Path $PSScriptRoot 'GateRules.ps1')

$rootFull = (Resolve-Path -LiteralPath $Root).ProviderPath.TrimEnd('\', '/')
$utf8 = New-Object Text.UTF8Encoding($false)
$findings = New-Object Collections.Generic.List[string]
$nativeCache = @{}

# ---- tweaks -----------------------------------------------------------------
$tweaksRoot = Join-Path $rootFull 'tweaks'
if (Test-Path -LiteralPath $tweaksRoot -PathType Container) {
    $rows = @()
    try { $rows = @(Get-FpsCatalogue -Root $tweaksRoot) }
    catch { Add-Finding 'LD1' 'tweaks' $_.Exception.Message }

    foreach ($row in $rows) {
        $file = Get-Rel $row.Path
        $data = $row.Data

        # ID1
        if ($row.Id -cnotmatch '^[a-z0-9_]+:[a-z0-9_]+$') {
            Add-Finding 'ID1' $file "path gives the id '$($row.Id)', which is not <category>:<name> in lower case letters, digits and underscore"
        }

        # C4 outside tr fields
        foreach ($text in @(Get-JsonStrings $data $true)) {
            if ($text -cmatch $turkishRe) { Add-Finding 'C4' $file 'Turkish letters outside a tr field'; break }
        }

        # C11 in why and fixed
        foreach ($name in 'why', 'fixed') {
            $property = $data.PSObject.Properties[$name]
            if (-not $property) { continue }
            foreach ($text in @(Get-JsonStrings $property.Value $false)) {
                if ($text.ToLowerInvariant() -cmatch '(\d\s*(%|ms\b|fps\b))|(%\s*\d)') { Add-Finding 'C11' $file "$name claims a measured number: '$text'"; break }
            }
        }

        # command rules
        $registryWrites = 0
        foreach ($item in @(Get-CommandFields $data)) {
            $field = $item.Field
            $text = $item.Text

            if ($text -cmatch $turkishRe) { Add-Finding 'C4' $file "Turkish letters in $field" }
            if ($text -match $c9Re -or $text -cmatch $c9ProfileRe -or $text -match $c9DriveRe) {
                Add-Finding 'C9' $file "machine-specific literal in $field"
            }

            $parsed = Read-Script $text
            if ($parsed.Errors.Count -gt 0) {
                Add-Finding 'LN3' $file "$field does not parse: $($parsed.Errors[0].Message)"
                continue
            }
            $ast = $parsed.Ast

            if ($field -in 'applicable', 'instances', 'detect', 'target.command') {
                foreach ($command in (Find-Ast $ast ([Management.Automation.Language.CommandAst]))) {
                    $name = $command.GetCommandName()
                    if ($name -and (Test-Native $name) -and (Test-OutputUsed $command)) {
                        Add-Finding 'LN1' $file "$field uses the output of the native command '$name'"
                    }
                }
            }

            $textUse = $false
            foreach ($member in (Find-Ast $ast ([Management.Automation.Language.MemberExpressionAst]))) {
                if ($member -is [Management.Automation.Language.InvokeMemberExpressionAst] -or $member.Static) { continue }
                if ($member.Member -isnot [Management.Automation.Language.StringConstantExpressionAst]) { continue }
                if ($humanProps -contains $member.Member.Value -and (Test-TextUse $member)) { $textUse = $true }
            }
            foreach ($command in (Find-Ast $ast ([Management.Automation.Language.CommandAst]))) {
                if (Test-TextWhereObject $command) { $textUse = $true }
            }
            if ($textUse) { Add-Finding 'LN2' $file "$field compares or parses a human-text property" }

            foreach ($reason in @(Get-CaseFoldFindings $ast)) { Add-Finding 'LN4' $file "$field $reason" }

            if ($field -eq 'apply') { $registryWrites = Get-RegistryWriteCount $ast }
        }

        # C8
        $compound = $data.PSObject.Properties['compound']
        $hasCompound = $compound -and $compound.Value -is [string] -and $compound.Value.Length -gt 0
        if ($registryWrites -gt 1 -and -not $hasCompound) {
            Add-Finding 'C8' $file "apply makes $registryWrites registry writes and the tweak names no compound"
        }
    }
}

# ---- runtime ----------------------------------------------------------------
$runtimeRoot = Join-Path $rootFull 'runtime'
if (Test-Path -LiteralPath $runtimeRoot -PathType Container) {
    foreach ($item in @(Get-ChildItem -LiteralPath $runtimeRoot -Filter '*.ps1' -File | Sort-Object Name)) {
        $file = Get-Rel $item.FullName
        $text = Read-Utf8 $item.FullName

        if ($text -cmatch $turkishRe) { Add-Finding 'C4' $file 'Turkish letters in a runtime script' }
        if ($text -match $c9Re -or $text -cmatch $c9ProfileRe -or $text -match $c9DriveRe) {
            Add-Finding 'C9' $file 'machine-specific literal in a runtime script'
        }

        $parsed = Read-Script $text
        if ($parsed.Errors.Count -gt 0) {
            Add-Finding 'LN3' $file "does not parse: $($parsed.Errors[0].Message)"
            continue
        }
        $ast = $parsed.Ast

        foreach ($reason in @(Get-CaseFoldFindings $ast)) { Add-Finding 'LN4' $file $reason }

        # runtime/gate.ps1 and runtime/test.ps1 are dev files: exempt from FS1 by name.
        $writes = @()
        if ($item.Name -cne 'gate.ps1' -and $item.Name -cne 'test.ps1') { $writes = @(Get-FileWrites $ast) }
        if ($writes.Count -gt 0) {
            Add-Finding 'FS1' $file "the runtime writes a file ($($writes -join ', '))"
        }

        if ($item.Name -ceq 'run.ps1') {
            $bytes = [IO.File]::ReadAllBytes($item.FullName)
            if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
                Add-Finding 'AS1' $file 'starts with a UTF-8 byte order mark'
            }
            else {
                for ($i = 0; $i -lt $bytes.Length; $i++) {
                    if ($bytes[$i] -gt 127) { Add-Finding 'AS1' $file "non-ASCII byte at offset $i"; break }
                }
            }
        }
    }

    # C4 in the runtime string tables: only tr.json may hold Turkish letters.
    $stringsRoot = Join-Path $runtimeRoot 'strings'
    if (Test-Path -LiteralPath $stringsRoot -PathType Container) {
        foreach ($item in @(Get-ChildItem -LiteralPath $stringsRoot -Filter '*.json' -File | Sort-Object Name)) {
            if ($item.Name -ceq 'tr.json') { continue }
            if ((Read-Utf8 $item.FullName) -cmatch $turkishRe) { Add-Finding 'C4' (Get-Rel $item.FullName) 'Turkish letters outside runtime/strings/tr.json' }
        }
    }
}

foreach ($line in $findings) { Write-Output $line }
if ($findings.Count -gt 0) { exit 1 }
exit 0
