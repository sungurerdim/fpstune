# The rendering-GPU helper (#129 N2): a vendor row applies only when the GPU
# games render on is that vendor's and runs that vendor's driver. Adapter
# lists come from fixtures; only the NeedsWindows test reads the machine.
BeforeDiscovery {
    $script:onWindows = ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT)
    $script:vendors = 'nvidia', 'amd', 'intel'
    $script:machines = @(
        @{ Fixture = 'gpu_nvidia_only'; Vendor = 'nvidia' }
        @{ Fixture = 'gpu_amd_only'; Vendor = 'amd' }
        @{ Fixture = 'gpu_intel_only'; Vendor = 'intel' }
        @{ Fixture = 'gpu_intel_nvidia_laptop'; Vendor = 'nvidia' }
        @{ Fixture = 'gpu_basic_display'; Vendor = $null }
        @{ Fixture = 'gpu_arm64'; Vendor = $null }
        @{ Fixture = 'gpu_nvidia_without_driver'; Vendor = $null }
        @{ Fixture = 'gpu_amd_nvidia_disabled'; Vendor = 'amd' }
        @{ Fixture = 'gpu_two_vendors_same_memory'; Vendor = $null }
        @{ Fixture = 'gpu_none'; Vendor = $null }
    )
    $script:rowCases = foreach ($m in $script:machines) {
        foreach ($v in $script:vendors) { @{ Fixture = $m.Fixture; Row = $v; Expected = ($m.Vendor -ceq $v) } }
    }
}

Describe 'VendorGate' {
    BeforeAll {
        . (Join-Path $PSScriptRoot '../VendorGate.ps1')
        $script:fixtures = Join-Path $PSScriptRoot 'fixtures/native'
        function Read-Adapters([string]$Name) {
            $text = [IO.File]::ReadAllText((Join-Path $script:fixtures "$Name.json"), (New-Object Text.UTF8Encoding($false)))
            # Windows PowerShell 5.1 hands a JSON array over as one object; unroll it.
            , @($text | ConvertFrom-Json | ForEach-Object { $_ })
        }
    }
    BeforeEach { Clear-FpsGpuAdapters }

    Context 'vendor of an adapter id' {
        It 'reads <Expected> from <Id>' -ForEach @(
            @{ Id = 'PCI\VEN_10DE&DEV_2484&SUBSYS_00000000&REV_A1\4&1A2B3C4D&0&0008'; Expected = 'nvidia' }
            @{ Id = 'pci\ven_10de&dev_2484'; Expected = 'nvidia' }
            @{ Id = 'PCI\VEN_1002&DEV_73BF'; Expected = 'amd' }
            @{ Id = 'PCI\VEN_8086&DEV_9A49'; Expected = 'intel' }
            @{ Id = 'ROOT\BASICDISPLAY\0000'; Expected = 'other' }
            @{ Id = 'ACPI\VEN_QCOM&DEV_0C36'; Expected = 'other' }
            @{ Id = 'PCI\VEN_1414&DEV_008E'; Expected = 'other' }
            @{ Id = 'USB\VID_10DE&PID_0001'; Expected = 'other' }
            @{ Id = ''; Expected = 'other' }
        ) {
            Get-FpsGpuVendor $Id | Should -BeExactly $Expected
        }
    }

    Context 'the rendering GPU' {
        It '<Fixture> renders on <Vendor>' -ForEach $script:machines {
            $gpu = Get-FpsRenderingGpu -Adapters (Read-Adapters $Fixture)
            if ($null -eq $Vendor) { $gpu | Should -BeNullOrEmpty }
            else { $gpu.Vendor | Should -BeExactly $Vendor }
        }
        It 'does not depend on the order of the adapters' {
            $adapters = Read-Adapters 'gpu_intel_nvidia_laptop'
            [Array]::Reverse($adapters)
            (Get-FpsRenderingGpu -Adapters $adapters).Vendor | Should -BeExactly 'nvidia'
        }
        It 'picks the same card of two from one vendor in either order' {
            $a = [pscustomobject]@{ PnpDeviceId = 'PCI\VEN_10DE&DEV_2484\B'; Service = 'nvlddmkm'; Working = $true; DedicatedBytes = 8589934592 }
            $b = [pscustomobject]@{ PnpDeviceId = 'PCI\VEN_10DE&DEV_2484\A'; Service = 'nvlddmkm'; Working = $true; DedicatedBytes = 8589934592 }
            (Get-FpsRenderingGpu -Adapters @($a, $b)).PnpDeviceId | Should -BeExactly 'PCI\VEN_10DE&DEV_2484\A'
            (Get-FpsRenderingGpu -Adapters @($b, $a)).PnpDeviceId | Should -BeExactly 'PCI\VEN_10DE&DEV_2484\A'
        }
        It 'ignores an adapter whose record is missing a field' {
            $broken = [pscustomobject]@{ PnpDeviceId = $null }
            Get-FpsRenderingGpu -Adapters @($broken, $null) | Should -BeNullOrEmpty
        }
    }

    Context 'a vendor row' {
        It 'on <Fixture> the <Row> row applies: <Expected>' -ForEach $script:rowCases {
            $result = $null
            { $script:answer = Test-FpsRenderingVendor -Vendor $Row -Adapters (Read-Adapters $Fixture) } | Should -Not -Throw
            $script:answer | Should -BeOfType ([bool])
            $script:answer | Should -Be $Expected
        }
        It 'reads not applicable, without throwing, when the adapters cannot be read' {
            Mock Read-FpsGpuAdapters { throw 'CIM is not available' }
            foreach ($vendor in 'nvidia', 'amd', 'intel') {
                { $script:answer = Test-FpsRenderingVendor -Vendor $vendor } | Should -Not -Throw
                $script:answer | Should -BeFalse
            }
        }
        It 'reads not applicable for a vendor name it does not know' {
            Test-FpsRenderingVendor -Vendor 'NVIDIA' -Adapters (Read-Adapters 'gpu_nvidia_only') | Should -BeFalse
            Test-FpsRenderingVendor -Vendor 'other' -Adapters (Read-Adapters 'gpu_arm64') | Should -BeFalse
            Test-FpsRenderingVendor -Vendor '' -Adapters (Read-Adapters 'gpu_nvidia_only') | Should -BeFalse
        }
        It 'reads the machine once for many rows' {
            $script:laptop = Read-Adapters 'gpu_intel_nvidia_laptop'
            Mock Read-FpsGpuAdapters { $script:laptop }
            Test-FpsRenderingVendor -Vendor 'nvidia' | Should -BeTrue
            Test-FpsRenderingVendor -Vendor 'intel' | Should -BeFalse
            Test-FpsRenderingVendor -Vendor 'amd' | Should -BeFalse
            Should -Invoke Read-FpsGpuAdapters -Times 1 -Exactly
        }
        It 'does not remember a failed read' {
            $script:laptop = Read-Adapters 'gpu_intel_nvidia_laptop'
            Mock Read-FpsGpuAdapters { throw 'not yet' }
            Test-FpsRenderingVendor -Vendor 'nvidia' | Should -BeFalse
            Mock Read-FpsGpuAdapters { $script:laptop }
            Test-FpsRenderingVendor -Vendor 'nvidia' | Should -BeTrue
        }
    }

    Context 'this machine' -Tag 'NeedsWindows' {
        It 'reads the adapters and answers for every vendor' -Skip:(-not $script:onWindows) {
            $adapters = @(Read-FpsGpuAdapters)
            foreach ($adapter in $adapters) {
                $adapter.PnpDeviceId | Should -Not -BeNullOrEmpty
                $adapter.Working | Should -BeOfType ([bool])
                [long]$adapter.DedicatedBytes | Should -BeGreaterOrEqual 0
            }
            $applies = @('nvidia', 'amd', 'intel' | Where-Object { Test-FpsRenderingVendor -Vendor $_ })
            $applies.Count | Should -BeLessOrEqual 1
        }
    }
}
