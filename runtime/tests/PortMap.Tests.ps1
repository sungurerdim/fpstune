# Old-id map (unit G3 of #128). ASCII only.
#
# Every non-game id of the old tree (tests/test_settings/registered_ids.txt,
# every line that does not start with "game_config:") has exactly one entry in
# scripts/port_map/<stream>.json, so no old setting is lost without a decision.
#
# A map file:   { "stream": "<file name>", "ids": [ <entry>, ... ] }
# An entry:     { "id": "<old id>", "state": "<state>", ... }
#   ported         "row": "<category>:<name>"   tweaks/<category>/<name>.json exists
#   replaced       "by":  "<category>:<name>"   that file exists
#   moved          "to":  129 | 131 | 132 | 133 the issue that owns it now
#   dropped        "reason": "<why, with the source or the decision>"
#   pending-owner  "note": "<the open question>"   the owner decides
#   pending        not ported yet ("unit" names the unit of #128 that ports it)
# "unit" and "note" are free text on any entry.
#
# pending and pending-owner are allowed while the phase runs; this file prints
# how many are left. The phase-close unit S10 sets $allowOpen to $false.
BeforeAll {
    $script:allowOpen = $true

    $script:repoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
    $script:mapRoot = Join-Path $script:repoRoot 'scripts/port_map'
    $script:utf8 = New-Object Text.UTF8Encoding($false)

    function script:Read-PortMaps([string]$Root) {
        foreach ($file in @(Get-ChildItem -LiteralPath $Root -Filter '*.json' -File | Sort-Object Name)) {
            [pscustomobject]@{
                Name = [IO.Path]::GetFileNameWithoutExtension($file.Name)
                Data = ([IO.File]::ReadAllText($file.FullName, $script:utf8) | ConvertFrom-Json)
            }
        }
    }

    # One line per defect; empty when the maps cover $OldIds exactly once.
    function script:Get-PortMapFindings([string[]]$OldIds, [object[]]$Maps, [string]$TweaksRoot, [bool]$AllowOpen) {
        $known = New-Object 'Collections.Generic.HashSet[string]' ([StringComparer]::Ordinal)
        foreach ($id in $OldIds) { [void]$known.Add($id) }
        $seen = @{}
        foreach ($map in $Maps) {
            if ([string]$map.Data.stream -cne $map.Name) { "$($map.Name).json: its stream field is '$($map.Data.stream)', not the file name" }
            foreach ($entry in @($map.Data.ids)) {
                $id = [string]$entry.id
                $where = "$($map.Name).json $id"
                if (-not $known.Contains($id)) { "${where}: not an id of the old tree"; continue }
                if ($seen.ContainsKey($id)) { "${where}: already has a state in $($seen[$id]).json" } else { $seen[$id] = $map.Name }
                $state = [string]$entry.state
                $rowId = $null
                switch -CaseSensitive ($state) {
                    'ported' { $rowId = [string]$entry.row }
                    'replaced' { $rowId = [string]$entry.by }
                    'moved' { if (129, 131, 132, 133 -notcontains $entry.to) { "${where}: moved needs to = 129, 131, 132 or 133" } }
                    'dropped' { if (([string]$entry.reason).Trim().Length -lt 10) { "${where}: dropped needs a reason" } }
                    'pending-owner' { if (-not $AllowOpen) { "${where}: still waits for the owner" } }
                    'pending' { if (-not $AllowOpen) { "${where}: still pending" } }
                    default { "${where}: unknown state '$state'" }
                }
                if ($state -ceq 'ported' -or $state -ceq 'replaced') {
                    if ($rowId -cnotmatch '^[a-z0-9_]+:[a-z0-9_]+$') { "${where}: $state needs a row id <category>:<name>" }
                    else {
                        $parts = $rowId.Split(':')
                        $path = Join-Path (Join-Path $TweaksRoot $parts[0]) ($parts[1] + '.json')
                        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { "${where}: $state as $rowId, but tweaks/$($parts[0])/$($parts[1]).json does not exist" }
                    }
                }
            }
        }
        foreach ($id in $OldIds) { if (-not $seen.ContainsKey($id)) { "${id}: has no state in any map" } }
    }

    $script:oldIds = [string[]]@([IO.File]::ReadAllLines((Join-Path $script:repoRoot 'tests/test_settings/registered_ids.txt'), $script:utf8) |
            ForEach-Object { $_.Trim() } | Where-Object {
                # A game's ids count once its map file scripts/port_map/game_<title>.json exists (#129).
                $_ -and (-not $_.StartsWith('game_config:', [StringComparison]::Ordinal) -or
                    (Test-Path -LiteralPath (Join-Path $script:mapRoot ('game_' + $_.Split(':')[1] + '.json')) -PathType Leaf))
            })
    $script:maps = @(Read-PortMaps $script:mapRoot)

    function script:New-Map([string]$Name, [object[]]$Entries) {
        [pscustomobject]@{ Name = $Name; Data = [pscustomobject]@{ stream = $Name; ids = @($Entries | ForEach-Object { [pscustomobject]$_ }) } }
    }
}

Describe 'Old-id map' {
    It 'gives every non-game id of the old tree exactly one state' {
        $script:oldIds.Count | Should -BeGreaterThan 200
        $findings = @(Get-PortMapFindings $script:oldIds $script:maps (Join-Path $script:repoRoot 'tweaks') $script:allowOpen)
        $findings.Count | Should -Be 0 -Because ($findings -join "`n")

        $states = @{}
        foreach ($map in $script:maps) { foreach ($entry in @($map.Data.ids)) { $states[[string]$entry.state] = 1 + [int]$states[[string]$entry.state] } }
        $line = @('ported', 'replaced', 'moved', 'dropped', 'pending-owner', 'pending' | ForEach-Object { "$_ $([int]$states[$_])" }) -join ', '
        Write-Host "  port map: $($script:oldIds.Count) old ids: $line"
    }

    It 'catches <Case>' -ForEach @(
        @{ Case = 'an id with no state'; Maps = @(, @('a', @(@{ id = 'x:one'; state = 'pending' }))); Like = 'x:two: has no state*' }
        @{ Case = 'an id with two states'; Maps = @(@('a', @(@{ id = 'x:one'; state = 'pending' }, @{ id = 'x:two'; state = 'pending' })), @('b', @(@{ id = 'x:two'; state = 'dropped'; reason = 'Dropped for the test.' }))); Like = 'b.json x:two: already has a state in a.json' }
        @{ Case = 'ported with no file'; Maps = @(, @('a', @(@{ id = 'x:one'; state = 'ported'; row = 'power:no_such_row' }, @{ id = 'x:two'; state = 'pending' }))); Like = '*tweaks/power/no_such_row.json does not exist' }
        @{ Case = 'replaced with no file'; Maps = @(, @('a', @(@{ id = 'x:one'; state = 'replaced'; by = 'dns:no_such_row' }, @{ id = 'x:two'; state = 'pending' }))); Like = '*tweaks/dns/no_such_row.json does not exist' }
        @{ Case = 'dropped without a reason'; Maps = @(, @('a', @(@{ id = 'x:one'; state = 'dropped' }, @{ id = 'x:two'; state = 'pending' }))); Like = '*dropped needs a reason' }
        @{ Case = 'moved to an unknown issue'; Maps = @(, @('a', @(@{ id = 'x:one'; state = 'moved'; to = 7 }, @{ id = 'x:two'; state = 'pending' }))); Like = '*moved needs to*' }
        @{ Case = 'an unknown state'; Maps = @(, @('a', @(@{ id = 'x:one'; state = 'done' }, @{ id = 'x:two'; state = 'pending' }))); Like = "*unknown state 'done'" }
        @{ Case = 'an id the old tree never had'; Maps = @(, @('a', @(@{ id = 'x:one'; state = 'pending' }, @{ id = 'x:two'; state = 'pending' }, @{ id = 'x:three'; state = 'pending' }))); Like = '*x:three: not an id of the old tree' }
        @{ Case = 'a pending id once the phase closes'; Closed = $true; Maps = @(, @('a', @(@{ id = 'x:one'; state = 'pending' }, @{ id = 'x:two'; state = 'pending-owner' }))); Like = '*x:one: still pending' }
    ) {
        $maps = @($Maps | ForEach-Object { New-Map $_[0] $_[1] })
        $findings = @(Get-PortMapFindings @('x:one', 'x:two') $maps (Join-Path $script:repoRoot 'tweaks') (-not $Closed))
        @($findings | Where-Object { $_ -clike $Like }).Count | Should -Be 1 -Because ($findings -join "`n")
    }

    It 'accepts a map that is complete' {
        $maps = @(New-Map 'a' @(@{ id = 'x:one'; state = 'ported'; row = 'power:power_throttling' }, @{ id = 'x:two'; state = 'moved'; to = 129 }))
        @(Get-PortMapFindings @('x:one', 'x:two') $maps (Join-Path $script:repoRoot 'tweaks') $false).Count | Should -Be 0
    }
}
