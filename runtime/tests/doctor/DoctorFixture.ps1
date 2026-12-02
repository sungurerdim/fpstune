# One made-up doctor run for the report tests: samples a machine could have
# given, judged by the real judges. Dot-source after the doctor files.
# New-DoctorFixture answers Run, Results, Findings, Unmeasured and Days.
# -Quiet gives a run in which nothing was found and nothing could be read.

function New-DoctorFixtureSamples {
    $cpu = @(1..20 | ForEach-Object { [pscustomobject]@{ Ok = $true; Reason = ''; PerformanceLimit = 100.0; FrequencyPercent = 98; FrequencyMhz = 4400; ThermalOk = $true; ThermalReason = ''; PassiveLimit = 100; ZoneKelvin = 345.0 } })
    $cpu += @(1..40 | ForEach-Object { [pscustomobject]@{ Ok = $true; Reason = ''; PerformanceLimit = 71.0; FrequencyPercent = 70; FrequencyMhz = 3100; ThermalOk = $true; ThermalReason = ''; PassiveLimit = 80; ZoneKelvin = 371.0 } })

    $gpu = @(1..60 | ForEach-Object {
            $margin = 8
            $temperature = 79
            if ($_ -gt 20) { $margin = 2; $temperature = 86 }
            [pscustomobject]@{
                Ok = $true; Reason = ''; Engines = @{ '3D' = 96.0 }; Utilization3D = 96.0
                AdapterDedicatedBytes = [double](7.8 * 1GB); GameDedicatedBytes = [double](6.9 * 1GB)
                TemperatureC = $temperature; MarginC = $margin; ThrottleBits = 0; CardUtilization = 97
                VramTotalBytes = [double](8 * 1GB); NvidiaReason = ''
            }
        })

    $gateway = @(1..60 | ForEach-Object {
            $status = 0
            if ($_ % 20 -eq 0) { $status = 11010 }
            $ms = 2
            if ($_ % 2 -eq 0) { $ms = 14 }
            [pscustomobject]@{ Ok = $true; Reason = ''; Status = $status; Ms = [double]$ms }
        })
    $resolver = @(1..60 | ForEach-Object { [pscustomobject]@{ Ok = $true; Reason = ''; Status = 0; Ms = 18.0 } })

    $processes = @(1..60 | ForEach-Object {
            [pscustomobject]@{
                Ok = $true; Reason = ''; LogicalProcessors = 12
                Processes = @(
                    [pscustomobject]@{ Name = 'shooter'; ProcessId = 4242; Cpu = 410.0; PrivateBytes = [double](9.4 * 1GB) }
                    [pscustomobject]@{ Name = 'updater'; ProcessId = 900; Cpu = 96.0; PrivateBytes = [double](0.4 * 1GB) }
                    [pscustomobject]@{ Name = 'lghub'; ProcessId = 901; Cpu = 30.0; PrivateBytes = [double](0.3 * 1GB) }
                )
                Memory = [pscustomobject]@{ Ok = $true; Reason = ''; CommitPercent = 93.0; CommittedBytes = [double](29.8 * 1GB); CommitLimit = [double](32 * 1GB); PagesInput = 40.0 }
                Dpc = @{ '0,0' = 0.4; '0,3' = 6.5 }
                DpcReason = ''
            }
        })

    $pcie = @(1..60 | ForEach-Object { [pscustomobject]@{ Ok = $true; Reason = ''; Rendering = $true; SpeedCurrent = 3.0; SpeedMax = 4.0; WidthCurrent = 16.0; WidthMax = 16.0 } })
    @{ cpu = $cpu; gpu = $gpu; gateway = $gateway; resolver = $resolver; processes = $processes; pcie = $pcie }
}

function New-DoctorFixture {
    param([switch]$Quiet)
    $days = 7
    $since = (Get-Date).AddDays(-$days)
    $game = [pscustomobject]@{ Ok = $true; Reason = ''; ProcessId = 4242; Luid = '0X00000000_0X0000C1A2'; Utilization = 96.0; Name = 'shooter.exe' }
    $run = [pscustomobject]@{ Ok = $true; Reason = ''; Game = $game; Seconds = 60.2 }
    if ($Quiet) {
        $results = @(
            (Get-FpsDoctorThrottleVerdict -Samples @(New-FpsDoctorUnmeasured 'class-missing') -Context $null)
            (Get-FpsDoctorGpuVerdict -Samples @(New-FpsDoctorUnmeasured 'access-denied') -Context $null)
            (New-FpsDoctorResult -Signal 'frame_times' -Verdict 'unmeasured' -Reason 'declined')
            (Get-FpsDoctorNetworkVerdict -Target gateway -Samples @(New-FpsDoctorUnmeasured 'no-address'))
            (Get-FpsDoctorNetworkVerdict -Target resolver -Samples @(New-FpsDoctorUnmeasured 'no-address'))
            (Get-FpsDoctorProcessVerdict -Samples @(New-FpsDoctorUnmeasured 'class-missing') -GameProcessId 4242)
            (Get-FpsDoctorDriveVerdict -Read ([pscustomobject]@{ Ok = $false; Reason = 'storage-unreadable'; Drives = @() }))
            (Get-FpsDoctorPcieVerdict -Samples @(New-FpsDoctorUnmeasured 'adapter-ambiguous'))
            (Get-FpsDoctorEventVerdict -Read ([pscustomobject]@{ Ok = $false; Reason = 'event-log-unreadable'; Events = @(); Unread = @(); Since = $since }))
            (Get-FpsDoctorDiskSpaceVerdict -Read ([pscustomobject]@{ Ok = $false; Reason = 'no-system-drive' }))
        )
    }
    else {
        $samples = New-DoctorFixtureSamples
        $cpuContext = [pscustomobject]@{ OnBattery = $false; PlanCap = 100; PlanCapReason = ''; FirmwareLimitEvents = 0; EventReason = '' }
        $gpuContext = [pscustomobject]@{ Vendors = [string[]]@('nvidia'); Vendor = 'nvidia'; NvidiaSmi = 'nvidia-smi.exe'; Index = 0; LimitKind = 'margin'; LimitC = $null; LimitReason = ''; VramTotalBytes = $null }
        $drives = [pscustomobject]@{ Ok = $true; Reason = ''; Drives = @(
                [pscustomobject]@{ Ok = $true; Reason = ''; Id = 'eui.0001'; Label = 'Fast NVMe 1TB'; TemperatureC = 71; ThresholdC = 70; WearPercent = 12 }
                [pscustomobject]@{ Ok = $true; Reason = ''; Id = 'eui.0002'; Label = 'Old SATA 500GB'; TemperatureC = 0; ThresholdC = 0; WearPercent = $null }) }
        $events = [pscustomobject]@{ Ok = $true; Reason = ''; Unread = [string[]]@(); Since = $since; Events = @(
                [pscustomobject]@{ Provider = 'Microsoft-Windows-Kernel-Power'; Id = 41; Time = $since }
                [pscustomobject]@{ Provider = 'Microsoft-Windows-Kernel-Power'; Id = 41; Time = $since }) }
        $frames = [pscustomobject]@{ Ok = $true; Reason = ''; Column = 'FrameTime'; Skipped = 0; FrameTimesMs = [double[]]@(1..5000 | ForEach-Object { if ($_ % 50 -eq 0) { 21.5 } else { 6.9 } }) }
        $results = @(
            (Get-FpsDoctorThrottleVerdict -Samples $samples.cpu -Context $cpuContext)
            (Get-FpsDoctorGpuVerdict -Samples $samples.gpu -Context $gpuContext)
            (Get-FpsFrameTimeVerdict -Capture $frames)
            (Get-FpsDoctorNetworkVerdict -Target gateway -Address '192.0.2.1' -Samples $samples.gateway)
            (Get-FpsDoctorNetworkVerdict -Target resolver -Address '192.0.2.53' -Samples $samples.resolver)
            (Get-FpsDoctorProcessVerdict -Samples $samples.processes -GameProcessId 4242)
            (Get-FpsDoctorDriveVerdict -Read $drives)
            (Get-FpsDoctorPcieVerdict -Samples $samples.pcie)
            (Get-FpsDoctorEventVerdict -Read $events)
            (Get-FpsDoctorDiskSpaceVerdict -Read ([pscustomobject]@{ Ok = $true; Reason = ''; Drive = 'C:'; FreeBytes = [double](14.2 * 1GB); SizeBytes = [double](476 * 1GB) }))
        )
    }
    [pscustomobject]@{
        Run        = $run
        Results    = $results
        Findings   = @(Get-FpsDoctorFindings -Results $results)
        Unmeasured = @(Get-FpsDoctorUnmeasured -Results $results)
        Days       = $days
    }
}
