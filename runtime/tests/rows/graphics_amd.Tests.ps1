# AMD rows of tweaks/graphics (unit V4 of #129). ASCII only. The helper: RowTest.ps1.
#
# Every AMD row is a manual row: no AMD machine has confirmed which store the
# driver honours, so nothing is read and nothing is written. A row is listed
# only when games render on an AMD GPU; the real helper (runtime/VendorGate.ps1)
# answers that here from the adapter fixtures of its own tests.
BeforeDiscovery {
    $script:amdRows = @(Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot '../../../tweaks/graphics') -Filter 'amd_*.json' -File |
            Sort-Object Name | ForEach-Object { @{ Name = $_.BaseName; Path = $_.FullName } })
    $script:amdMachines = 'gpu_amd_only', 'gpu_amd_nvidia_disabled'
    $script:otherMachines = 'gpu_nvidia_only', 'gpu_intel_only', 'gpu_intel_nvidia_laptop', 'gpu_basic_display', 'gpu_arm64', 'gpu_two_vendors_same_memory', 'gpu_none'
    $script:shown = foreach ($r in $script:amdRows) { foreach ($m in $script:amdMachines) { @{ Name = $r.Name; Fixture = $m } } }
    $script:hidden = foreach ($r in $script:amdRows) { foreach ($m in $script:otherMachines) { @{ Name = $r.Name; Fixture = $m } } }
}

BeforeAll {
    . (Join-Path $PSScriptRoot 'RowTest.ps1')
    $script:gate = Join-Path $PSScriptRoot '../../VendorGate.ps1'
    $script:fixtures = Join-Path $PSScriptRoot '../fixtures/native'
    function New-GpuPc([string]$Fixture) {
        $text = [IO.File]::ReadAllText((Join-Path $script:fixtures "$Fixture.json"), (New-Object Text.UTF8Encoding($false)))
        New-FpsTestPc -State @{ Gate = $script:gate; Adapters = @($text | ConvertFrom-Json | ForEach-Object { $_ }) } -Commands @{
            'Test-FpsRenderingVendor' = { param($Vendor) . $FpsPc.State.Gate; Test-FpsRenderingVendor -Vendor $Vendor -Adapters $FpsPc.State.Adapters }
        }
    }
}

Describe 'graphics: AMD rows' {
    It 'has the rows of unit V4' -ForEach @(@{ Count = $script:amdRows.Count }) {
        $Count | Should -BeGreaterThan 0
    }

    It '<Name>: is a manual step on <Fixture> and runs nothing' -ForEach $script:shown {
        $pc = New-GpuPc $Fixture
        $r = Test-FpsRow "graphics:$Name" $pc
        $r.Before | Should -Be 'manual'
        $r.Applied | Should -BeNullOrEmpty
        $pc.Log.Count | Should -Be 0
    }

    It '<Name>: is not applicable on <Fixture>' -ForEach $script:hidden {
        $pc = New-GpuPc $Fixture
        $r = Test-FpsRow "graphics:$Name" $pc
        $r.Before | Should -Be 'not-applicable'
        $pc.Log.Count | Should -Be 0
    }

    It '<Name>: reads and writes nothing, and rests on AMD pages only' -ForEach $script:amdRows {
        $row = [IO.File]::ReadAllText($Path, (New-Object Text.UTF8Encoding($false))) | ConvertFrom-Json
        $row.kind | Should -BeExactly 'manual'
        $row.applicable | Should -BeExactly "Test-FpsRenderingVendor -Vendor 'amd'"
        foreach ($field in 'detect', 'apply', 'revert', 'target', 'instances') { $row.PSObject.Properties[$field] | Should -BeNullOrEmpty }
        foreach ($source in @($row.sources)) { $source | Should -BeLike 'https://www.amd.com/*' }
    }
}
