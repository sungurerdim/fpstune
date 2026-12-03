# Hardware health (#131 H1): drives, the PCIe link and the event log, over
# made-up readings and mocked cmdlets. Nothing reads the machine outside the
# NeedsWindows block.
BeforeDiscovery {
    $script:onWindows = ($env:OS -ceq 'Windows_NT')
}

Describe 'Doctor hardware health' {
    BeforeAll {
        foreach ($name in 'Get-CimInstance', 'Get-WinEvent', 'Get-PhysicalDisk', 'Get-PnpDeviceProperty') {
            if (-not (Get-Command $name -ErrorAction SilentlyContinue)) { Set-Item -Path "function:global:$name" -Value { param($ClassName, $Namespace, $Filter, $FilterHashtable, $InstanceId, $KeyName) } }
        }
        . (Join-Path $PSScriptRoot '../../doctor/Sampler.ps1')
        . (Join-Path $PSScriptRoot '../../doctor/Health.ps1')
        # The Storage module's own Get-PhysicalDisk cannot be mocked on Windows
        # PowerShell 5.1: the stand-in Pester writes for it names a parameter
        # type with a hyphen and does not parse. This plain function shadows it
        # inside this block only, and the mocks replace it.
        function Get-PhysicalDisk { }

        function New-Drive([string]$Label, $Temperature, $Threshold, $Wear, [bool]$Ok = $true) {
            [pscustomobject]@{ Ok = $Ok; Reason = $(if ($Ok) { '' } else { 'reliability-unreadable' }); Id = "eui.$Label"; Label = $Label; TemperatureC = $Temperature; ThresholdC = $Threshold; WearPercent = $Wear }
        }
        function New-Drives([object[]]$Drives) { [pscustomobject]@{ Ok = $true; Reason = ''; Drives = $Drives } }
        function New-Link([bool]$Rendering, [int]$Speed = 4, [int]$Width = 16, [int]$Count = 1, [int]$SpeedMax = 4, [int]$WidthMax = 16) {
            1..$Count | ForEach-Object { [pscustomobject]@{ Ok = $true; Reason = ''; Rendering = $Rendering; SpeedCurrent = $Speed; SpeedMax = $SpeedMax; WidthCurrent = $Width; WidthMax = $WidthMax } }
        }
        function New-Events([object[]]$Events, [string[]]$Unread = @()) {
            [pscustomobject]@{ Ok = $true; Reason = ''; Events = $Events; Unread = $Unread; Since = [datetime]'2026-01-01' }
        }
        function New-Event([string]$Provider, [int]$Id) { [pscustomobject]@{ Provider = $Provider; Id = $Id; Time = [datetime]'2026-01-02' } }
        $script:game = [pscustomobject]@{ Ok = $true; Reason = ''; ProcessId = 700 }
        $script:noGame = [pscustomobject]@{ Ok = $false; Reason = 'no-game' }
    }

    Context 'drives' {
        It 'finds nothing on a cool, fresh drive and keeps what was read' {
            $result = Get-FpsDoctorDriveVerdict -Read (New-Drives @((New-Drive 'Fast NVMe' 45 70 3)))
            $result.Signal | Should -BeExactly 'drives'
            $result.Verdict | Should -BeExactly 'measured'
            $result.Findings.Count | Should -Be 0
            $result.Measured.Drives[0].TemperatureStatus | Should -BeExactly 'measured'
            $result.Measured.Drives[0].WearStatus | Should -BeExactly 'measured'
            $result.Samples.Count | Should -Be 1
        }
        It 'warns at the drive''s own threshold, named by label and carrying the id' {
            $result = Get-FpsDoctorDriveVerdict -Read (New-Drives @((New-Drive 'Cool' 40 70 1), (New-Drive 'Hot NVMe' 70 70 1)))
            $result.Findings.Count | Should -Be 1
            $result.Findings[0].Code | Should -BeExactly 'drive_temp_over_threshold'
            $result.Findings[0].Subject | Should -BeExactly 'Hot NVMe'
            $result.Findings[0].Measured.Id | Should -BeExactly 'eui.Hot NVMe'
            $result.Findings[0].Measured.TemperatureC | Should -Be 70
            $result.Findings[0].Measured.ThresholdC | Should -Be 70
        }
        It 'makes no temperature finding, with <Reason>, for threshold <Threshold> and temperature <Temperature>' -ForEach @(
            @{ Temperature = 95; Threshold = 0; Reason = 'limit-unreadable' }
            @{ Temperature = 95; Threshold = $null; Reason = 'limit-unreadable' }
            @{ Temperature = 0; Threshold = 70; Reason = 'temperature-unreadable' }
            @{ Temperature = $null; Threshold = 70; Reason = 'temperature-unreadable' }
        ) {
            $result = Get-FpsDoctorDriveVerdict -Read (New-Drives @((New-Drive 'Disk' $Temperature $Threshold 5)))
            $result.Findings.Count | Should -Be 0
            $result.Measured.Drives[0].TemperatureStatus | Should -BeExactly 'unmeasured'
            $result.Measured.Drives[0].TemperatureReason | Should -BeExactly $Reason
        }
        It 'reports wear <Wear> as <Severity>' -ForEach @(
            @{ Wear = 89; Severity = '' }
            @{ Wear = 90; Severity = 'warning' }
            @{ Wear = 100; Severity = 'critical' }
            @{ Wear = 0; Severity = '' }
        ) {
            $result = Get-FpsDoctorDriveVerdict -Read (New-Drives @((New-Drive 'Disk' 40 70 $Wear)))
            $found = @($result.Findings | Where-Object { $_.Code -ceq 'drive_wear_high' })
            if ($Severity) { $found[0].Severity | Should -BeExactly $Severity; $found[0].Measured.WearPercent | Should -Be $Wear }
            else { $found.Count | Should -Be 0 }
        }
        It 'says wear is unreadable when the drive does not report it' {
            $result = Get-FpsDoctorDriveVerdict -Read (New-Drives @((New-Drive 'Disk' 40 70 $null)))
            $result.Measured.Drives[0].WearStatus | Should -BeExactly 'unmeasured'
            $result.Measured.Drives[0].WearReason | Should -BeExactly 'wear-unreadable'
        }
        It 'judges the readable drive and keeps the reason of the other' {
            $result = Get-FpsDoctorDriveVerdict -Read (New-Drives @((New-Drive 'Closed' $null $null $null -Ok $false), (New-Drive 'Open' 80 70 95)))
            $result.Verdict | Should -BeExactly 'measured'
            @($result.Findings | ForEach-Object { $_.Subject }) | Should -Be @('Open', 'Open')
            $result.Measured.Drives[0].TemperatureReason | Should -BeExactly 'reliability-unreadable'
        }
        It 'is unmeasured when no drive could be read: <Reason>' -ForEach @(
            @{ Reason = 'reliability-unreadable'; Read = [pscustomobject]@{ Ok = $true; Reason = ''; Drives = @([pscustomobject]@{ Ok = $false; Reason = 'reliability-unreadable'; Id = 'a'; Label = 'A' }) } }
            @{ Reason = 'storage-unreadable'; Read = [pscustomobject]@{ Ok = $false; Reason = 'storage-unreadable'; Drives = @() } }
            @{ Reason = 'no-samples'; Read = $null }
        ) {
            $result = Get-FpsDoctorDriveVerdict -Read $Read
            $result.Verdict | Should -BeExactly 'unmeasured'
            $result.Reason | Should -BeExactly $Reason
            $result.Findings.Count | Should -Be 0
        }
        It 'reads each disk with its counters, keyed by UniqueId' {
            Mock Get-PhysicalDisk { @([pscustomobject]@{ UniqueId = 'eui.0001'; FriendlyName = 'Fast NVMe' }, [pscustomobject]@{ UniqueId = 'eui.0002'; FriendlyName = 'Old disk' }) }
            Mock Read-FpsDoctorReliability {
                if ($Disk.UniqueId -ceq 'eui.0002') { throw 'not supported' }
                [pscustomobject]@{ Temperature = 51; TemperatureMax = 70; Wear = 4 }
            }
            $read = Read-FpsDoctorDrives
            $read.Ok | Should -BeTrue
            $read.Drives.Count | Should -Be 2
            $read.Drives[0].Id | Should -BeExactly 'eui.0001'
            $read.Drives[0].Label | Should -BeExactly 'Fast NVMe'
            $read.Drives[0].TemperatureC | Should -Be 51
            $read.Drives[0].ThresholdC | Should -Be 70
            $read.Drives[0].WearPercent | Should -Be 4
            $read.Drives[1].Ok | Should -BeFalse
            $read.Drives[1].Reason | Should -BeExactly 'reliability-unreadable'
        }
        It 'answers the reason when the disks cannot be listed, or there is none' {
            Mock Get-PhysicalDisk { throw 'denied' }
            (Read-FpsDoctorDrives).Reason | Should -BeExactly 'storage-unreadable'
            Mock Get-PhysicalDisk { }
            (Read-FpsDoctorDrives).Reason | Should -BeExactly 'no-drive'
        }
    }

    Context 'the PCIe link' {
        It 'makes no finding for an idle, downshifted link when no game is rendering' {
            $result = Get-FpsDoctorPcieVerdict -Samples (New-Link -Rendering $false -Speed 1 -Width 16 -Count 60)
            $result.Signal | Should -BeExactly 'pcie_link'
            $result.Verdict | Should -BeExactly 'unmeasured'
            $result.Reason | Should -BeExactly 'not-rendering'
            $result.Findings.Count | Should -Be 0
            @($result.Findings | Where-Object { $_.Code -ceq 'pcie_link_below_capability' }).Count | Should -Be 0
            $result.Samples.Count | Should -Be 60
        }
        It 'is ok when the link runs at the card''s own maximum while rendering' {
            $result = Get-FpsDoctorPcieVerdict -Samples (New-Link -Rendering $true -Count 30)
            $result.Verdict | Should -BeExactly 'ok'
            $result.Findings.Count | Should -Be 0
            $result.Measured.SpeedMax | Should -Be 4
        }
        It 'finds a link that stays under its <What> while the game renders' -ForEach @(
            @{ What = 'speed'; Speed = 3; Width = 16 }
            @{ What = 'width'; Speed = 4; Width = 8 }
        ) {
            $result = Get-FpsDoctorPcieVerdict -Samples (New-Link -Rendering $true -Speed $Speed -Width $Width -Count 30)
            $result.Verdict | Should -BeExactly 'below_capability'
            $result.Findings[0].Code | Should -BeExactly 'pcie_link_below_capability'
            $result.Findings[0].Measured.SpeedCurrent.Max | Should -Be $Speed
            $result.Findings[0].Measured.WidthCurrent.Max | Should -Be $Width
            $result.Findings[0].Measured.WidthMax | Should -Be 16
        }
        It 'judges only the samples taken while rendering' {
            $samples = @(New-Link -Rendering $false -Speed 1 -Count 20) + @(New-Link -Rendering $true -Count 20)
            $result = Get-FpsDoctorPcieVerdict -Samples $samples
            $result.Verdict | Should -BeExactly 'ok'
            $result.Measured.Samples | Should -Be 20
        }
        It 'does not find a link that reached its maximum at any time while rendering' {
            $samples = @(New-Link -Rendering $true -Speed 1 -Count 5) + @(New-Link -Rendering $true -Count 25)
            (Get-FpsDoctorPcieVerdict -Samples $samples).Verdict | Should -BeExactly 'ok'
        }
        It 'is unmeasured with the reader''s reason' {
            $result = Get-FpsDoctorPcieVerdict -Samples @([pscustomobject]@{ Ok = $false; Reason = 'adapter-ambiguous' })
            $result.Verdict | Should -BeExactly 'unmeasured'
            $result.Reason | Should -BeExactly 'adapter-ambiguous'
            (Get-FpsDoctorPcieVerdict -Samples $null).Reason | Should -BeExactly 'no-samples'
        }
        It 'reads the link of the one adapter and marks whether a game renders' {
            Mock Get-CimInstance { [pscustomobject]@{ PNPDeviceID = 'PCI\VEN_1002&DEV_73BF&SUBSYS_1' } }
            Mock Get-PnpDeviceProperty {
                $data = switch -CaseSensitive ($KeyName) {
                    'DEVPKEY_PciDevice_CurrentLinkSpeed' { 3 }
                    'DEVPKEY_PciDevice_MaxLinkSpeed' { 4 }
                    default { 16 }
                }
                [pscustomobject]@{ Data = $data }
            }
            $context = Read-FpsDoctorPcieContext
            $context.AdapterCount | Should -Be 1
            $sample = Read-FpsDoctorPcieSample -Game $script:game -Context $context
            $sample.Ok | Should -BeTrue
            $sample.Rendering | Should -BeTrue
            $sample.SpeedCurrent | Should -Be 3
            $sample.SpeedMax | Should -Be 4
            $sample.WidthCurrent | Should -Be 16
            (Read-FpsDoctorPcieSample -Game $script:noGame -Context $context).Rendering | Should -BeFalse
            Should -Invoke Get-PnpDeviceProperty -ParameterFilter { $InstanceId -ceq 'PCI\VEN_1002&DEV_73BF&SUBSYS_1' }
        }
        It 'is unmeasured with <Reason>' -ForEach @(
            @{ Reason = 'adapter-ambiguous'; Ids = @('PCI\VEN_8086&DEV_1', 'PCI\VEN_10DE&DEV_2'); Data = 16 }
            @{ Reason = 'no-pcie-adapter'; Ids = @('ROOT\BASICDISPLAY\0000'); Data = 16 }
            @{ Reason = 'link-unreadable'; Ids = @('PCI\VEN_8086&DEV_1'); Data = $null }
            @{ Reason = 'link-unreadable'; Ids = @('PCI\VEN_8086&DEV_1'); Data = 'throw' }
        ) {
            Mock Get-CimInstance { $Ids | ForEach-Object { [pscustomobject]@{ PNPDeviceID = $_ } } }
            Mock Get-PnpDeviceProperty { if ($Data -is [string]) { throw 'no such property' }; [pscustomobject]@{ Data = $Data } }
            $sample = Read-FpsDoctorPcieSample -Game $script:game -Context (Read-FpsDoctorPcieContext)
            $sample.Ok | Should -BeFalse
            $sample.Reason | Should -BeExactly $Reason
        }
        It 'answers the reason when the adapters cannot be listed' {
            Mock Get-CimInstance { throw 'gone' }
            (Read-FpsDoctorPcieSample -Game $script:game -Context (Read-FpsDoctorPcieContext)).Reason | Should -BeExactly 'cim-failed'
        }
    }

    Context 'events' {
        It 'answers none for a quiet window' {
            $result = Get-FpsDoctorEventVerdict -Read (New-Events @())
            $result.Signal | Should -BeExactly 'events'
            $result.Verdict | Should -BeExactly 'none'
            $result.Findings.Count | Should -Be 0
        }
        It 'reports corrected hardware errors as a warning, with count and ids' {
            $result = Get-FpsDoctorEventVerdict -Read (New-Events @((New-Event 'Microsoft-Windows-WHEA-Logger' 19), (New-Event 'Microsoft-Windows-WHEA-Logger' 19), (New-Event 'Microsoft-Windows-WHEA-Logger' 17)))
            $result.Verdict | Should -BeExactly 'events'
            $result.Findings[0].Code | Should -BeExactly 'whea_errors'
            $result.Findings[0].Severity | Should -BeExactly 'warning'
            $result.Findings[0].Measured.Count | Should -Be 3
            $result.Findings[0].Measured.Ids | Should -Be @(17, 19)
        }
        It 'is critical when a hardware error was not corrected' {
            $result = Get-FpsDoctorEventVerdict -Read (New-Events @((New-Event 'Microsoft-Windows-WHEA-Logger' 19), (New-Event 'Microsoft-Windows-WHEA-Logger' 18)))
            $result.Findings[0].Severity | Should -BeExactly 'critical'
            $result.Findings[0].Measured.Uncorrected | Should -Be 1
        }
        It 'reports display driver resets and unexpected shutdowns, each with its count' {
            $result = Get-FpsDoctorEventVerdict -Read (New-Events @((New-Event 'Display' 4101), (New-Event 'Display' 4101), (New-Event 'Microsoft-Windows-Kernel-Power' 41), (New-Event 'Display' 1), (New-Event 'Microsoft-Windows-Kernel-Power' 42)))
            @($result.Findings | ForEach-Object { $_.Code }) | Should -Be @('display_driver_reset', 'unexpected_shutdown')
            $result.Findings[0].Measured.Count | Should -Be 2
            $result.Findings[1].Measured.Count | Should -Be 1
            $result.Samples.Count | Should -Be 5
        }
        It 'names the provider it could not read and judges the rest' {
            $result = Get-FpsDoctorEventVerdict -Read (New-Events @((New-Event 'Display' 4101)) -Unread 'Microsoft-Windows-WHEA-Logger')
            $result.Verdict | Should -BeExactly 'events'
            $result.Measured.Unread | Should -Be @('Microsoft-Windows-WHEA-Logger')
        }
        It 'is unmeasured when the log could not be read' {
            $result = Get-FpsDoctorEventVerdict -Read ([pscustomobject]@{ Ok = $false; Reason = 'event-log-unreadable'; Events = @(); Unread = @('a', 'b', 'c') })
            $result.Verdict | Should -BeExactly 'unmeasured'
            $result.Reason | Should -BeExactly 'event-log-unreadable'
            (Get-FpsDoctorEventVerdict -Read $null).Reason | Should -BeExactly 'no-samples'
        }
        It 'queries the three providers by name and id since the moment asked' {
            Mock Get-WinEvent {
                if ($FilterHashtable.ProviderName -ceq 'Display') { return [pscustomobject]@{ Id = 4101; TimeCreated = [datetime]'2026-01-02' } }
                if ($FilterHashtable.ProviderName -ceq 'Microsoft-Windows-Kernel-Power') { throw 'denied' }
                Write-Error -Message 'translated' -ErrorId 'NoMatchingEventsFound' -ErrorAction Stop
            }
            $read = Read-FpsDoctorHealthEvents -Since ([datetime]'2026-01-01')
            $read.Ok | Should -BeTrue
            $read.Events.Count | Should -Be 1
            $read.Events[0].Provider | Should -BeExactly 'Display'
            $read.Unread | Should -Be @('Microsoft-Windows-Kernel-Power')
            Should -Invoke Get-WinEvent -Times 1 -ParameterFilter { $FilterHashtable.ProviderName -ceq 'Display' -and $FilterHashtable.Id -contains 4101 -and $FilterHashtable.StartTime -eq [datetime]'2026-01-01' }
            Should -Invoke Get-WinEvent -Times 1 -ParameterFilter { $FilterHashtable.ProviderName -ceq 'Microsoft-Windows-WHEA-Logger' -and -not $FilterHashtable.ContainsKey('Id') }
        }
        It 'is not Ok when no provider could be read' {
            Mock Get-WinEvent { throw 'denied' }
            $read = Read-FpsDoctorHealthEvents -Since ([datetime]'2026-01-01')
            $read.Ok | Should -BeFalse
            $read.Reason | Should -BeExactly 'event-log-unreadable'
        }
    }
}

Describe 'Doctor hardware health on this machine' -Tag 'NeedsWindows' -Skip:(-not $script:onWindows) {
    BeforeAll {
        . (Join-Path $PSScriptRoot '../../doctor/Sampler.ps1')
        . (Join-Path $PSScriptRoot '../../doctor/Health.ps1')
    }
    It 'reads drives, the link and the events without throwing, and judges them' {
        (Get-FpsDoctorDriveVerdict -Read (Read-FpsDoctorDrives)).Signal | Should -BeExactly 'drives'
        $sample = Read-FpsDoctorPcieSample -Game ([pscustomobject]@{ Ok = $false; Reason = 'no-game' }) -Context (Read-FpsDoctorPcieContext)
        (Get-FpsDoctorPcieVerdict -Samples @($sample)).Verdict | Should -BeExactly 'unmeasured'
        (Get-FpsDoctorEventVerdict -Read (Read-FpsDoctorHealthEvents -Since ([datetime]::Now.AddHours(-1)))).Signal | Should -BeExactly 'events'
    }
}
