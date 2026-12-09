# Frame pacing (#129 P1, decision D-8): the cap formula, what a panel's EDID
# says about VRR, and which panels count for a vendor. Panels are made up
# here; nothing reads the machine.
Describe 'FramePacing' {
    BeforeAll {
        . (Join-Path $PSScriptRoot '../VendorGate.ps1')
        . (Join-Path $PSScriptRoot '../FramePacing.ps1')

        function New-Panel([string]$Vendor, [int]$Hz, [bool]$Vrr) {
            [pscustomobject]@{ Id = "DISPLAY\TST0001\$Vendor$Hz"; AdapterVendor = $Vendor; MaxRefreshHz = $Hz; Vrr = $Vrr }
        }

        # A 128-byte EDID base block (256 with -FreeSync) with a valid checksum.
        function New-Edid([int]$Low = 0, [int]$High = 0, [switch]$Continuous, [switch]$FreeSync, [int]$Offsets = 0) {
            $size = 128
            if ($FreeSync) { $size = 256 }
            $b = New-Object byte[] $size
            1..6 | ForEach-Object { $b[$_] = 255 }
            if ($Continuous) { $b[24] = 1 }
            if ($High -gt 0) { $b[75] = 0xFD; $b[76] = $Offsets; $b[77] = $Low; $b[78] = $High }
            if ($FreeSync) {
                $b[126] = 1
                $b[128] = 2; $b[129] = 3; $b[130] = 12
                $b[132] = 0x42; $b[133] = 1; $b[134] = 2          # another block, two bytes
                $b[135] = 0x65; $b[136] = 0x1A; $b[137] = 0; $b[138] = 0
            }
            $sum = 0
            for ($i = 0; $i -lt 127; $i++) { $sum += $b[$i] }
            $b[127] = (256 - ($sum % 256)) % 256
            , $b
        }
    }
    BeforeEach { Clear-FpsPanels }

    Context 'the cap' {
        It 'caps a <Hz> Hz panel at <Cap>' -ForEach @(
            @{ Hz = 60; Cap = 57 }
            @{ Hz = 75; Cap = 72 }
            @{ Hz = 120; Cap = 116 }
            @{ Hz = 144; Cap = 138 }
            @{ Hz = 165; Cap = 157 }
            @{ Hz = 240; Cap = 224 }
            @{ Hz = 360; Cap = 324 }
            @{ Hz = 480; Cap = 416 }
        ) {
            Get-FpsFrameCap -RefreshHz $Hz | Should -Be $Cap
        }
        It 'agrees with min(hz - 3, floor(hz - hz * hz / 3600)) from 4 to 1000 Hz' {
            foreach ($hz in 4..1000) {
                $expected = [int][Math]::Min($hz - 3, [Math]::Floor($hz - ($hz * $hz) / 3600.0))
                Get-FpsFrameCap -RefreshHz $hz | Should -Be $expected -Because "$hz Hz"
            }
        }
        It 'gives no cap for an unknown rate (<Hz>)' -ForEach @(@{ Hz = 0 }, @{ Hz = -1 }, @{ Hz = 3 }) {
            Get-FpsFrameCap -RefreshHz $Hz | Should -Be 0
        }
        It 'is the same number under <Culture>' -ForEach @(@{ Culture = 'tr-TR' }, @{ Culture = 'fr-FR' }) {
            $before = [Threading.Thread]::CurrentThread.CurrentCulture
            try {
                [Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo($Culture)
                Get-FpsFrameCap -RefreshHz 144 | Should -Be 138
            }
            finally { [Threading.Thread]::CurrentThread.CurrentCulture = $before }
        }
    }

    Context 'what the EDID says' {
        It 'reads a continuous-frequency panel with a wide range as VRR' {
            $e = ConvertFrom-FpsEdid -Bytes (New-Edid -Low 48 -High 144 -Continuous)
            $e.Vrr | Should -BeTrue
            $e.VrrMaxHz | Should -Be 144
        }
        # EDID 1.4, range descriptor byte 4: bit 0 adds 255 to the lowest rate,
        # bit 1 to the highest. A panel above 255 Hz sets bit 1 alone.
        It 'adds 255 to the highest rate when the descriptor offsets it alone' {
            $e = ConvertFrom-FpsEdid -Bytes (New-Edid -Low 48 -High 105 -Continuous -Offsets 2)
            $e.Vrr | Should -BeTrue
            $e.VrrMaxHz | Should -Be 360
        }
        It 'reads a 280 Hz panel, whose stored highest rate is under its lowest, as VRR' {
            $e = ConvertFrom-FpsEdid -Bytes (New-Edid -Low 48 -High 25 -Continuous -Offsets 2)
            $e.Vrr | Should -BeTrue
            $e.VrrMaxHz | Should -Be 280
        }
        It 'adds 255 to both rates when the descriptor offsets both' {
            (ConvertFrom-FpsEdid -Bytes (New-Edid -Low 1 -High 105 -Continuous -Offsets 3)).VrrMaxHz | Should -Be 360
            # 355 to 360 Hz is a narrow range: no VRR window.
            (ConvertFrom-FpsEdid -Bytes (New-Edid -Low 100 -High 105 -Continuous -Offsets 3)).Vrr | Should -BeFalse
        }
        It 'reads a fixed-rate panel with a narrow range as not VRR' {
            $e = ConvertFrom-FpsEdid -Bytes (New-Edid -Low 56 -High 61 -Continuous)
            $e.Vrr | Should -BeFalse
            $e.VrrMaxHz | Should -Be 0
        }
        It 'does not believe a wide range without the continuous-frequency bit' {
            (ConvertFrom-FpsEdid -Bytes (New-Edid -Low 48 -High 144)).Vrr | Should -BeFalse
        }
        It 'reads the AMD FreeSync block of the extension as VRR' {
            (ConvertFrom-FpsEdid -Bytes (New-Edid -FreeSync)).Vrr | Should -BeTrue
        }
        It 'answers nothing for <Case>' -ForEach @(
            @{ Case = 'no block'; Make = { $null } }
            @{ Case = 'a short block'; Make = { , (New-Object byte[] 64) } }
            @{ Case = 'a wrong header'; Make = { $b = New-Edid -Low 48 -High 144 -Continuous; $b[0] = 1; $b[127] = ($b[127] + 255) % 256; , $b } }
            @{ Case = 'a bad checksum'; Make = { $b = New-Edid -Low 48 -High 144 -Continuous; $b[127] = ($b[127] + 1) % 256; , $b } }
        ) {
            ConvertFrom-FpsEdid -Bytes (& $Make) | Should -BeNullOrEmpty
        }
    }

    Context 'which panels count' {
        It 'gives an NVIDIA desktop with a 144 Hz VRR panel a cap of 138' {
            $p = Get-FpsFramePacing -Vendor 'nvidia' -Panels @(New-Panel 'nvidia' 144 $true)
            $p.Applicable | Should -BeTrue
            $p.EveryPanel | Should -BeTrue
            $p.RefreshHz | Should -Be 144
            $p.Cap | Should -Be 138
        }
        It 'has no cap and no V-Sync answer without a VRR panel' {
            $panels = @(New-Panel 'nvidia' 144 $false)
            $p = Get-FpsFramePacing -Vendor 'nvidia' -Panels $panels
            $p.Applicable | Should -BeFalse
            $p.Cap | Should -Be 0
            Test-FpsVrrPanel -Vendor 'nvidia' -Panels $panels | Should -BeFalse
            Test-FpsVrrPanel -Vendor 'nvidia' -Every -Panels $panels | Should -BeFalse
            { Get-FpsVrrFrameCap -Vendor 'nvidia' -Panels $panels } | Should -Throw
        }
        It 'leaves the discrete GPU of a hybrid laptop out: the integrated GPU drives the panel' {
            $panels = @(New-Panel 'intel' 165 $true)
            Test-FpsVrrPanel -Vendor 'nvidia' -Panels $panels | Should -BeFalse
            Test-FpsVrrPanel -Vendor 'intel' -Panels $panels | Should -BeTrue
            (Get-FpsFramePacing -Vendor 'intel' -Panels $panels).Cap | Should -Be 157
        }
        It 'counts the external VRR panel a hybrid laptop drives from its discrete GPU' {
            $panels = @((New-Panel 'intel' 60 $false), (New-Panel 'nvidia' 240 $true))
            Test-FpsVrrPanel -Vendor 'nvidia' -Panels $panels | Should -BeTrue
            Test-FpsVrrPanel -Vendor 'nvidia' -Every -Panels $panels | Should -BeFalse -Because 'V-Sync forced on would also hold frames on the fixed panel'
            Get-FpsVrrFrameCap -Vendor 'nvidia' -Panels $panels | Should -Be 224
        }
        It 'takes the cap from the fastest VRR panel, so no panel loses frames' {
            $panels = @((New-Panel 'amd' 60 $true), (New-Panel 'amd' 240 $true))
            Get-FpsVrrFrameCap -Vendor 'amd' -Panels $panels | Should -Be 224
            Test-FpsVrrPanel -Vendor 'amd' -Every -Panels $panels | Should -BeTrue
        }
        It 'is not capped when the VRR panel does not say its refresh rate' {
            $panels = @(New-Panel 'nvidia' 0 $true)
            Test-FpsVrrPanel -Vendor 'nvidia' -Panels $panels | Should -BeTrue
            Test-FpsVrrPanel -Vendor 'nvidia' -Capped -Panels $panels | Should -BeFalse
        }
        It 'answers false, never an error, for <Case>' -ForEach @(
            @{ Case = 'no panel'; Vendor = 'nvidia'; Panels = @() }
            @{ Case = 'an unknown vendor'; Vendor = 'matrox'; Panels = @([pscustomobject]@{ AdapterVendor = 'matrox'; MaxRefreshHz = 144; Vrr = $true }) }
            @{ Case = 'a vendor in another case'; Vendor = 'NVIDIA'; Panels = @([pscustomobject]@{ AdapterVendor = 'nvidia'; MaxRefreshHz = 144; Vrr = $true }) }
            @{ Case = 'a null in the list'; Vendor = 'nvidia'; Panels = @($null) }
        ) {
            Test-FpsVrrPanel -Vendor $Vendor -Panels $Panels | Should -BeFalse
        }
        It 'answers false when the panels cannot be read' {
            Mock Read-FpsPanels { throw 'no WMI' }
            Test-FpsVrrPanel -Vendor 'nvidia' | Should -BeFalse
        }
        It 'reads the panels once per run' {
            Mock Read-FpsPanels { [pscustomobject]@{ Id = 'DISPLAY\TST0001\1'; AdapterVendor = 'nvidia'; MaxRefreshHz = 144; Vrr = $true } }
            Test-FpsVrrPanel -Vendor 'nvidia' | Should -BeTrue
            Get-FpsVrrFrameCap -Vendor 'nvidia' | Should -Be 138
            Should -Invoke Read-FpsPanels -Times 1 -Exactly
        }
    }

    Context 'which layer holds what' {
        It 'names <Mode> as the latency mode of <Vendor> and puts the cap in the <Cap>' -ForEach @(
            @{ Vendor = 'nvidia'; Mode = 'Reflex'; Cap = 'driver' }
            @{ Vendor = 'amd'; Mode = 'Anti-Lag 2'; Cap = 'driver' }
            @{ Vendor = 'intel'; Mode = 'XeLL'; Cap = 'game' }
        ) {
            $p = Get-FpsFramePacing -Vendor $Vendor -Panels @()
            $p.LatencyMode | Should -BeExactly $Mode
            $p.CapLayer | Should -BeExactly $Cap
            $p.Latency | Should -BeExactly 'game'
            $p.Vrr | Should -BeExactly 'driver'
            $p.VSync | Should -BeExactly 'driver'
        }
    }

    Context 'reading the machine' {
        It 'builds a panel from WMI, the EDID in the registry and the adapter above it' {
            $script:edid = New-Edid -Low 48 -High 165 -Continuous
            # Functions, not mocks: they shadow the cmdlets and also exist where Windows' own are absent.
            function Get-CimInstance {
                param($Namespace, $ClassName, $ErrorAction)
                if ($Namespace -cne 'root\wmi') { throw "unexpected namespace $Namespace" }
                if ($ClassName -ceq 'WmiMonitorListedSupportedSourceModes') {
                    [pscustomobject]@{ InstanceName = 'DISPLAY\TST0001\5&1&0&UID1_0'; MonitorSourceModes = @(
                            [pscustomobject]@{ VerticalRefreshRateNumerator = 60000; VerticalRefreshRateDenominator = 1001 }
                            [pscustomobject]@{ VerticalRefreshRateNumerator = 143981; VerticalRefreshRateDenominator = 1000 }
                            [pscustomobject]@{ VerticalRefreshRateNumerator = 1; VerticalRefreshRateDenominator = 0 }) }
                }
                elseif ($ClassName -ceq 'WmiMonitorBasicDisplayParams') {
                    [pscustomobject]@{ InstanceName = 'DISPLAY\TST0001\5&1&0&UID1_0'; Active = $true }
                    [pscustomobject]@{ InstanceName = 'DISPLAY\TST0002\5&1&0&UID2_0'; Active = $false }
                }
            }
            function Get-ItemProperty {
                param($LiteralPath, $Name, $ErrorAction)
                if ($LiteralPath -cne 'HKLM:\SYSTEM\CurrentControlSet\Enum\DISPLAY\TST0001\5&1&0&UID1\Device Parameters' -or $Name -cne 'EDID') { throw "unexpected read $LiteralPath $Name" }
                [pscustomobject]@{ EDID = $script:edid }
            }
            function Get-PnpDeviceProperty { param($InstanceId, $KeyName, $ErrorAction) [pscustomobject]@{ Data = 'PCI\VEN_10DE&DEV_2484&SUBSYS_00000000&REV_A1\4&1A2B3C4D&0&0008' } }

            $panels = @(Read-FpsPanels)
            $panels.Count | Should -Be 1
            $panels[0].Id | Should -BeExactly 'DISPLAY\TST0001\5&1&0&UID1'
            $panels[0].AdapterVendor | Should -BeExactly 'nvidia'
            $panels[0].Vrr | Should -BeTrue
            $panels[0].MaxRefreshHz | Should -Be 165 -Because 'the VRR window reaches higher than the listed modes'
        }
        It 'reads a panel whose EDID or adapter cannot be read as no VRR on an unknown adapter' {
            function Get-CimInstance {
                param($Namespace, $ClassName, $ErrorAction)
                if ($ClassName -ceq 'WmiMonitorBasicDisplayParams') { [pscustomobject]@{ InstanceName = 'DISPLAY\TST0001\5&1&0&UID1_0'; Active = $true } }
            }
            function Get-ItemProperty { throw 'no key' }
            function Get-PnpDeviceProperty { throw 'no device' }
            $panels = @(Read-FpsPanels)
            $panels[0].Vrr | Should -BeFalse
            $panels[0].AdapterVendor | Should -BeExactly 'other'
            $panels[0].MaxRefreshHz | Should -Be 0
        }
    }
}
