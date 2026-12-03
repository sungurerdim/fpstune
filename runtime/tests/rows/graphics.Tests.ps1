# NVIDIA laptop rows of tweaks/graphics (unit V3 of #129). ASCII only. The helper: RowTest.ps1.
#
# Neither setting has an id in NVIDIA's public NvApiDriverSettings.h, so both
# rows are manual: nothing is read from the driver and nothing is written. A
# row is listed only on a PC with a battery whose games render on an NVIDIA
# GPU; the real helper (runtime/VendorGate.ps1) answers the second half here
# from the adapter fixtures of its own tests.
BeforeDiscovery {
    $script:laptopRows = 'nvidia_dynamic_boost', 'nvidia_display_mode'
    $script:nvidiaMachines = 'gpu_intel_nvidia_laptop', 'gpu_nvidia_only'
    $script:otherMachines = 'gpu_amd_only', 'gpu_amd_nvidia_disabled', 'gpu_intel_only', 'gpu_basic_display', 'gpu_nvidia_without_driver', 'gpu_two_vendors_same_memory', 'gpu_none'
    $script:shown = foreach ($r in $script:laptopRows) { foreach ($m in $script:nvidiaMachines) { @{ Name = $r; Fixture = $m } } }
    $script:hidden = foreach ($r in $script:laptopRows) { foreach ($m in $script:otherMachines) { @{ Name = $r; Fixture = $m } } }
    $script:files = foreach ($r in $script:laptopRows) { @{ Name = $r } }
}

BeforeAll {
    . (Join-Path $PSScriptRoot 'RowTest.ps1')
    $script:gate = Join-Path $PSScriptRoot '../../VendorGate.ps1'
    $script:fixtures = Join-Path $PSScriptRoot '../fixtures/native'
    $script:graphics = Join-Path $PSScriptRoot '../../../tweaks/graphics'
    function New-LaptopPc([string]$Fixture, [bool]$Battery = $true) {
        $text = [IO.File]::ReadAllText((Join-Path $script:fixtures "$Fixture.json"), (New-Object Text.UTF8Encoding($false)))
        New-FpsTestPc -State @{ Gate = $script:gate; Adapters = @($text | ConvertFrom-Json | ForEach-Object { $_ }); Battery = $Battery } -Commands @{
            'Get-CimInstance'         = { if ($FpsPc.State.Battery) { [pscustomobject]@{ BatteryStatus = 2 } } }
            'Test-FpsRenderingVendor' = { param($Vendor) . $FpsPc.State.Gate; Test-FpsRenderingVendor -Vendor $Vendor -Adapters $FpsPc.State.Adapters }
        }
    }
}

Describe 'graphics: NVIDIA laptop rows' {
    It '<Name>: is a manual step on a laptop like <Fixture> and writes nothing' -ForEach $script:shown {
        $pc = New-LaptopPc $Fixture
        $r = Test-FpsRow "graphics:$Name" $pc
        $r.Before | Should -Be 'manual'
        $r.Applied | Should -BeNullOrEmpty
        $r.Writes | Should -BeNullOrEmpty
    }

    It '<Name>: is not applicable on <Fixture> without a battery' -ForEach $script:shown {
        (Test-FpsRow "graphics:$Name" (New-LaptopPc $Fixture $false)).Before | Should -Be 'not-applicable'
    }

    It '<Name>: is not applicable on a laptop like <Fixture>' -ForEach $script:hidden {
        (Test-FpsRow "graphics:$Name" (New-LaptopPc $Fixture)).Before | Should -Be 'not-applicable'
    }

    It '<Name>: has no command but applicable, and its first source is an NVIDIA help page' -ForEach $script:files {
        $row = [IO.File]::ReadAllText((Join-Path $script:graphics "$Name.json"), (New-Object Text.UTF8Encoding($false))) | ConvertFrom-Json
        $row.kind | Should -BeExactly 'manual'
        $row.applicable | Should -BeExactly "(@(Get-CimInstance -ClassName Win32_Battery -ErrorAction SilentlyContinue).Count -gt 0) -and (Test-FpsRenderingVendor -Vendor 'nvidia')"
        foreach ($field in 'detect', 'apply', 'revert', 'target', 'instances', 'needs') { $row.PSObject.Properties[$field] | Should -BeNullOrEmpty }
        @($row.sources)[0] | Should -BeLike 'https://www.nvidia.com/content/Control-Panel-Help/*'
    }
}
