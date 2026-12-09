# Intel rows of tweaks/graphics (unit V5 of #129). ASCII only.
#
# No Intel row ships yet: no Intel page gave a menu path in Intel Graphics
# Software, and no Intel Arc machine confirmed a store. Until the C10 gate rule
# (#129 N3) exists, this file holds the unit's promise: every AMD row has an
# Intel row or one recorded gap with its reason in
# runtime/tests/rows/graphics_intel.gaps.json, and an Intel row applies nothing.
BeforeDiscovery {
    $repo = Join-Path $PSScriptRoot '../../..'
    $utf8 = New-Object Text.UTF8Encoding($false)
    $graphics = Join-Path $repo 'tweaks/graphics'
    $map = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'graphics_intel.gaps.json'), $utf8) | ConvertFrom-Json
    $script:concepts = @(Get-ChildItem -LiteralPath $graphics -Filter 'amd_*.json' -File | Sort-Object Name | ForEach-Object {
            $concept = $_.BaseName.Substring(4)
            @{
                Concept = $concept
                HasRow  = (Test-Path -LiteralPath (Join-Path $graphics "intel_$concept.json"))
                Reasons = [string[]]@($map.gaps | Where-Object { $_.concept -ceq $concept } | ForEach-Object { [string]$_.reason })
            }
        })
    $script:intelRows = @(Get-ChildItem -LiteralPath $graphics -Filter 'intel_*.json' -File | ForEach-Object { @{ Name = $_.BaseName; Path = $_.FullName } })
}

Describe 'graphics: Intel rows and gaps' {
    It '<Concept>: has an Intel row or one recorded gap with a reason' -ForEach $script:concepts {
        if ($HasRow) { $Reasons.Count | Should -Be 0 }
        else {
            $Reasons.Count | Should -Be 1
            $Reasons[0].Trim().Length | Should -BeGreaterThan 20
        }
    }

    # Empty while no Intel row ships (see the header); then nothing is checked.
    It '<Name>: applies nothing' -ForEach $script:intelRows -AllowNullOrEmptyForEach {
        $row = [IO.File]::ReadAllText($Path, (New-Object Text.UTF8Encoding($false))) | ConvertFrom-Json
        $row.kind | Should -BeExactly 'manual'
        $row.applicable | Should -BeExactly "Test-FpsRenderingVendor -Vendor 'intel'"
    }
}
