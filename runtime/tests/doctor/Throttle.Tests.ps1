# CPU throttle verdict (#131 D2): one fixture per verdict, the windows, and the
# reads over mocked CIM. Nothing reads the machine outside the NeedsWindows block.
BeforeDiscovery {
    $script:onWindows = ($env:OS -ceq 'Windows_NT')
}

Describe 'Doctor CPU throttle' {
    BeforeAll {
        if (-not (Get-Command Get-CimInstance -ErrorAction SilentlyContinue)) { function global:Get-CimInstance { param($ClassName, $Namespace, $Filter) } }
        if (-not (Get-Command Get-WinEvent -ErrorAction SilentlyContinue)) { function global:Get-WinEvent { param($FilterHashtable) } }
        . (Join-Path $PSScriptRoot '../../doctor/Sampler.ps1')
        . (Join-Path $PSScriptRoot '../../doctor/Throttle.ps1')

        # $Passive $null = the thermal zone could not be read.
        function New-Cpu([double]$Limit, $Passive = 100, [int]$Count = 1) {
            1..$Count | ForEach-Object {
                [pscustomobject]@{
                    Ok = $true; Reason = ''; PerformanceLimit = $Limit; FrequencyPercent = 80; FrequencyMhz = 3600
                    ThermalOk = ($null -ne $Passive); ThermalReason = ''; PassiveLimit = $Passive; ZoneKelvin = 350.0
                }
            }
        }
        function New-Context($PlanCap = 100, [bool]$OnBattery = $false, $Events = 0) {
            [pscustomobject]@{ OnBattery = $OnBattery; PlanCap = $PlanCap; PlanCapReason = ''; FirmwareLimitEvents = $Events; EventReason = '' }
        }
    }

    Context 'one fixture per verdict' {
        It 'none: the limit stayed at 100' {
            $result = Get-FpsDoctorThrottleVerdict -Samples (New-Cpu 100 -Count 60) -Context (New-Context)
            $result.Signal | Should -BeExactly 'cpu_throttle'
            $result.Verdict | Should -BeExactly 'none'
            $result.Findings.Count | Should -Be 0
            $result.Samples.Count | Should -Be 60
            $result.Measured.Windows.Count | Should -Be 6
        }
        It 'cpu_thermal: limited while a thermal zone was cooling' {
            $samples = @(New-Cpu 100 -Count 20) + @(New-Cpu 71.5 -Passive 80 -Count 40)
            $result = Get-FpsDoctorThrottleVerdict -Samples $samples -Context (New-Context)
            $result.Verdict | Should -BeExactly 'cpu_thermal'
            $result.Measured.LimitedWindows | Should -Be 4
            $result.Measured.Windows[0].Verdict | Should -BeExactly 'none'
            $result.Measured.Windows[2].Verdict | Should -BeExactly 'cpu_thermal'
            $result.Measured.PerformanceLimit.Min | Should -Be 71.5
            $result.Findings[0].Code | Should -BeExactly 'cpu_thermal'
            $result.Findings[0].Subject | Should -BeExactly 'cpu'
        }
        It 'cpu_power_limit: limited, no zone cooling, and the plan caps the processor' {
            $result = Get-FpsDoctorThrottleVerdict -Samples (New-Cpu 80 -Count 60) -Context (New-Context -PlanCap 80)
            $result.Verdict | Should -BeExactly 'cpu_power_limit'
            $result.Reason | Should -BeExactly 'plan-cap'
            $result.Measured.PlanCap | Should -Be 80
        }
        It 'limited_cause_unknown: limited and nothing shows why' {
            $result = Get-FpsDoctorThrottleVerdict -Samples (New-Cpu 60 -Count 60) -Context (New-Context)
            $result.Verdict | Should -BeExactly 'limited_cause_unknown'
            $result.Reason | Should -BeExactly ''
            $result.Findings[0].Code | Should -BeExactly 'limited_cause_unknown'
        }
        It 'unmeasured: no sample could be read, with the reader''s reason' {
            $samples = 1..30 | ForEach-Object { [pscustomobject]@{ Ok = $false; Reason = 'class-missing' } }
            $result = Get-FpsDoctorThrottleVerdict -Samples $samples -Context (New-Context)
            $result.Verdict | Should -BeExactly 'unmeasured'
            $result.Reason | Should -BeExactly 'class-missing'
            $result.Findings.Count | Should -Be 0
        }
        It 'unmeasured: no sample at all' {
            foreach ($none in @($null, @())) {
                $result = Get-FpsDoctorThrottleVerdict -Samples $none -Context $null
                $result.Verdict | Should -BeExactly 'unmeasured'
                $result.Reason | Should -BeExactly 'no-samples'
            }
        }
    }

    Context 'no guess' {
        It 'does not call a limit on the battery a power limit: the cause stays unknown' {
            $result = Get-FpsDoctorThrottleVerdict -Samples (New-Cpu 60 -Count 20) -Context (New-Context -OnBattery $true)
            $result.Verdict | Should -BeExactly 'limited_cause_unknown'
            $result.Measured.OnBattery | Should -BeTrue
        }
        It 'says the thermal zone was unreadable when it was, and still does not guess' {
            $result = Get-FpsDoctorThrottleVerdict -Samples (New-Cpu 60 -Passive $null -Count 20) -Context (New-Context)
            $result.Verdict | Should -BeExactly 'limited_cause_unknown'
            $result.Reason | Should -BeExactly 'thermal-zone-unreadable'
        }
        It 'works without a context' {
            (Get-FpsDoctorThrottleVerdict -Samples (New-Cpu 60 -Count 20) -Context $null).Verdict | Should -BeExactly 'limited_cause_unknown'
        }
        It 'does not count one low sample in a window as a limit' {
            $samples = @(New-Cpu 100 -Count 9) + @(New-Cpu 50 -Passive 50)
            (Get-FpsDoctorThrottleVerdict -Samples $samples -Context (New-Context)).Verdict | Should -BeExactly 'none'
        }
        It 'does not read a zone that cools while the processor is not limited as throttling' {
            (Get-FpsDoctorThrottleVerdict -Samples (New-Cpu 100 -Passive 90 -Count 20) -Context (New-Context)).Verdict | Should -BeExactly 'none'
        }
        It 'turns none into limited_cause_unknown when the firmware logged a limit' {
            $result = Get-FpsDoctorThrottleVerdict -Samples (New-Cpu 100 -Count 20) -Context (New-Context -Events 2)
            $result.Verdict | Should -BeExactly 'limited_cause_unknown'
            $result.Reason | Should -BeExactly 'firmware-event'
            $result.Measured.FirmwareLimitEvents | Should -Be 2
        }
        It 'answers the gravest window and keeps a window it could not measure' {
            $samples = @(1..10 | ForEach-Object { [pscustomobject]@{ Ok = $false; Reason = 'cim-failed' } }) + @(New-Cpu 100 -Count 10) + @(New-Cpu 70 -Count 10)
            $result = Get-FpsDoctorThrottleVerdict -Samples $samples -Context (New-Context)
            $result.Verdict | Should -BeExactly 'limited_cause_unknown'
            $result.Measured.Windows[0].Verdict | Should -BeExactly 'unmeasured'
            $result.Measured.Windows[0].Reason | Should -BeExactly 'cim-failed'
        }
        It 'keeps fractional readings as numbers under this culture' {
            $result = Get-FpsDoctorThrottleVerdict -Samples (New-Cpu 99.5 -Count 10) -Context (New-Context)
            $result.Measured.PerformanceLimit.Median | Should -Be 99.5
            $result.Verdict | Should -BeExactly 'limited_cause_unknown'
        }
    }

    Context 'the plan cap' {
        BeforeAll {
            $script:plans = @(
                [pscustomobject]@{ InstanceID = 'Microsoft:PowerPlan\{381B4222-F694-41F0-9685-FF5BB260DF2E}'; IsActive = $true }
                [pscustomobject]@{ InstanceID = 'Microsoft:PowerPlan\{8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c}'; IsActive = $false }
            )
            $script:settings = @(
                [pscustomobject]@{ InstanceID = 'Microsoft:PowerSettingDataIndex\{381b4222-f694-41f0-9685-ff5bb260df2e}\AC\{BC5038F7-23E0-4960-96DA-33ABAF5935EC}'; SettingIndexValue = 100 }
                [pscustomobject]@{ InstanceID = 'Microsoft:PowerSettingDataIndex\{381b4222-f694-41f0-9685-ff5bb260df2e}\DC\{bc5038f7-23e0-4960-96da-33abaf5935ec}'; SettingIndexValue = 70 }
                [pscustomobject]@{ InstanceID = 'Microsoft:PowerSettingDataIndex\{8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c}\AC\{bc5038f7-23e0-4960-96da-33abaf5935ec}'; SettingIndexValue = 5 }
            )
        }
        It 'reads the active plan''s value for the power source in use, whatever the letter case' {
            Get-FpsDoctorPlanCap -Plans $script:plans -Settings $script:settings -OnBattery $false | Should -Be 100
            Get-FpsDoctorPlanCap -Plans $script:plans -Settings $script:settings -OnBattery $true | Should -Be 70
        }
        It 'answers nothing when no plan is active or the setting is absent' {
            Get-FpsDoctorPlanCap -Plans @() -Settings $script:settings -OnBattery $false | Should -BeNullOrEmpty
            Get-FpsDoctorPlanCap -Plans $script:plans -Settings @() -OnBattery $false | Should -BeNullOrEmpty
        }
        It 'builds the context from mocked CIM' {
            Mock Get-CimInstance {
                if ($ClassName -ceq 'Win32_Battery') { return [pscustomobject]@{ BatteryStatus = 1 } }
                if ($ClassName -ceq 'Win32_PowerPlan') { return $script:plans }
                $script:settings
            }
            $context = Read-FpsDoctorCpuContext
            $context.OnBattery | Should -BeTrue
            $context.PlanCap | Should -Be 70
        }
        It 'says why the cap is unknown when the power namespace cannot be read' {
            Mock Get-CimInstance { throw 'denied' }
            $context = Read-FpsDoctorCpuContext
            $context.OnBattery | Should -BeFalse
            $context.PlanCap | Should -BeNullOrEmpty
            $context.PlanCapReason | Should -BeExactly 'cim-failed'
        }
    }

    Context 'the sample' {
        It 'reads the limit and the coolest passive limit of the zones' {
            Mock Get-CimInstance {
                if ($ClassName -clike '*ProcessorInformation') { return [pscustomobject]@{ Name = '_Total'; PercentPerformanceLimit = 85; PercentofMaximumFrequency = 70; ProcessorFrequency = 2900 } }
                @(
                    [pscustomobject]@{ Name = 'a'; PercentPassiveLimit = 100; Temperature = 340; HighPrecisionTemperature = 3402 }
                    [pscustomobject]@{ Name = 'b'; PercentPassiveLimit = 90; Temperature = 360; HighPrecisionTemperature = 0 }
                )
            }
            $sample = Read-FpsDoctorCpuSample
            $sample.Ok | Should -BeTrue
            $sample.PerformanceLimit | Should -Be 85
            $sample.FrequencyMhz | Should -Be 2900
            $sample.ThermalOk | Should -BeTrue
            $sample.PassiveLimit | Should -Be 90
            $sample.ZoneKelvin | Should -Be 360
        }
        It 'keeps the processor reading when the thermal zones cannot be read' {
            Mock Get-CimInstance {
                if ($ClassName -clike '*ProcessorInformation') { return [pscustomobject]@{ Name = '_Total'; PercentPerformanceLimit = 100 } }
                throw 'no zones'
            }
            $sample = Read-FpsDoctorCpuSample
            $sample.Ok | Should -BeTrue
            $sample.ThermalOk | Should -BeFalse
            $sample.ThermalReason | Should -BeExactly 'cim-failed'
        }
        It 'is unmeasured when the class has no limit counter' {
            Mock Get-CimInstance { [pscustomobject]@{ Name = '_Total' } }
            $sample = Read-FpsDoctorCpuSample
            $sample.Ok | Should -BeFalse
            $sample.Reason | Should -BeExactly 'counter-missing'
        }
        It 'writes the firmware events of the run into the context' {
            Mock Get-WinEvent { [pscustomobject]@{ Id = 37; TimeCreated = [datetime]'2026-01-01' } }
            $context = Read-FpsDoctorFirmwareLimitEvents -Context (New-Context -Events $null) -Since ([datetime]'2025-12-31')
            $context.FirmwareLimitEvents | Should -Be 1
            Mock Get-WinEvent { throw 'denied' }
            $context = Read-FpsDoctorFirmwareLimitEvents -Context (New-Context) -Since ([datetime]'2025-12-31')
            $context.FirmwareLimitEvents | Should -BeNullOrEmpty
            $context.EventReason | Should -BeExactly 'event-log-unreadable'
        }
    }
}

Describe 'Doctor CPU throttle on this machine' -Tag 'NeedsWindows' -Skip:(-not $script:onWindows) {
    BeforeAll {
        . (Join-Path $PSScriptRoot '../../doctor/Sampler.ps1')
        . (Join-Path $PSScriptRoot '../../doctor/Throttle.ps1')
    }
    It 'reads a sample and a context without throwing, and judges them' {
        $sample = Read-FpsDoctorCpuSample
        $sample.Ok | Should -BeOfType [bool]
        $context = Read-FpsDoctorFirmwareLimitEvents -Context (Read-FpsDoctorCpuContext) -Since ([datetime]::Now.AddMinutes(-1))
        $result = Get-FpsDoctorThrottleVerdict -Samples @($sample) -Context $context
        $result.Verdict | Should -BeIn @('cpu_thermal', 'cpu_power_limit', 'limited_cause_unknown', 'none', 'unmeasured')
    }
}
