# CPU throttle verdict (unit D2 of #131). Windows PowerShell 5.1; ASCII only.
# Needs runtime/doctor/Sampler.ps1.
#
# The question: was the processor held below its full performance while the
# game ran, and if so, by what? Five answers, one per window of samples:
#   cpu_thermal           limited, and an ACPI thermal zone was passively
#                         cooling at that time (its passive limit under 100)
#   cpu_power_limit       limited, no thermal zone was cooling, and the active
#                         power plan caps the processor below 100 percent
#   limited_cause_unknown limited, and neither of the two is shown. Most
#                         desktops end here: telling a firmware power limit
#                         from a thermal one needs model-specific register
#                         reads, which this tool never does. No guess (C11).
#   none                  not limited
#   unmeasured            the counter could not be read; the reason says why
#
# "Limited" is the processor's own counter: percent performance limit under
# 100. The frequency is kept in every sample and never decides the verdict: an
# idle core clocks down on its own.
#
# What is read (numbers only, the same on every Windows language):
#   Win32_PerfFormattedData_Counters_ProcessorInformation, instance _Total
#   Win32_PerfFormattedData_Counters_ThermalZoneInformation
#   root/cimv2/power: Win32_PowerPlan, Win32_PowerSettingDataIndex
#   Win32_Battery (BatteryStatus 1 = running on the battery)
#   Kernel-Processor-Power event 37 (the firmware limited the processor)

$script:FpsDoctorProcessorClass = 'Win32_PerfFormattedData_Counters_ProcessorInformation'
$script:FpsDoctorThermalZoneClass = 'Win32_PerfFormattedData_Counters_ThermalZoneInformation'
# "Maximum processor state" of the processor power settings subgroup.
$script:FpsDoctorMaxProcessorStateGuid = 'bc5038f7-23e0-4960-96da-33abaf5935ec'
$script:FpsDoctorProcessorPowerProvider = 'Microsoft-Windows-Kernel-Processor-Power'
$script:FpsDoctorThrottleWindow = 10
$script:FpsDoctorThrottleOrder = 'cpu_thermal', 'cpu_power_limit', 'limited_cause_unknown', 'none'

function Read-FpsDoctorCpuSample {
    # One sample of the processor's limit counters and the thermal zones. Never throws.
    param($Game)
    $processor = Get-FpsDoctorCim -ClassName $script:FpsDoctorProcessorClass -Filter "Name='_Total'"
    if (-not $processor.Ok) { return New-FpsDoctorUnmeasured $processor.Reason }
    $row = $processor.Rows[0]
    $limit = ConvertTo-FpsDoctorNumber $row.PercentPerformanceLimit
    if ($null -eq $limit) { return New-FpsDoctorUnmeasured 'counter-missing' }

    $passive = $null
    $kelvin = $null
    $zones = Get-FpsDoctorCim -ClassName $script:FpsDoctorThermalZoneClass
    $thermalReason = $zones.Reason
    if ($zones.Ok) {
        foreach ($zone in $zones.Rows) {
            $value = ConvertTo-FpsDoctorNumber $zone.PercentPassiveLimit
            if ($null -ne $value -and ($null -eq $passive -or $value -lt $passive)) { $passive = $value }
            # Tenths of a kelvin when the zone has the precise counter, else kelvin.
            $precise = ConvertTo-FpsDoctorNumber $zone.HighPrecisionTemperature
            $plain = ConvertTo-FpsDoctorNumber $zone.Temperature
            $reading = $null
            if ($null -ne $precise -and $precise -gt 0) { $reading = $precise / 10 }
            elseif ($null -ne $plain -and $plain -gt 0) { $reading = $plain }
            if ($null -ne $reading -and ($null -eq $kelvin -or $reading -gt $kelvin)) { $kelvin = $reading }
        }
        if ($null -eq $passive) { $thermalReason = 'counter-missing' }
    }
    [pscustomobject]@{
        Ok               = $true
        Reason           = ''
        PerformanceLimit = $limit
        FrequencyPercent = (ConvertTo-FpsDoctorNumber $row.PercentofMaximumFrequency)
        FrequencyMhz     = (ConvertTo-FpsDoctorNumber $row.ProcessorFrequency)
        ThermalOk        = ($null -ne $passive)
        ThermalReason    = $thermalReason
        PassiveLimit     = $passive
        ZoneKelvin       = $kelvin
    }
}

function Get-FpsDoctorPlanCap {
    # The active plan's "maximum processor state" for the power source in use,
    # from rows of Win32_PowerPlan and Win32_PowerSettingDataIndex. Pure.
    # $null when the rows do not say.
    param([AllowNull()][object[]]$Plans, [AllowNull()][object[]]$Settings, [bool]$OnBattery)
    $plan = ''
    foreach ($row in @($Plans)) {
        if ($null -ne $row -and $row.IsActive -eq $true -and ([string]$row.InstanceID) -cmatch '\{([0-9A-Fa-f-]{36})\}') { $plan = $Matches[1].ToLowerInvariant() }
    }
    if ($plan.Length -eq 0) { return $null }
    $source = 'ac'
    if ($OnBattery) { $source = 'dc' }
    $wanted = ('{' + $plan + '}\' + $source + '\{' + $script:FpsDoctorMaxProcessorStateGuid + '}')
    foreach ($row in @($Settings)) {
        if ($null -eq $row) { continue }
        $id = ([string]$row.InstanceID).ToLowerInvariant()
        if ($id.EndsWith($wanted, [StringComparison]::Ordinal)) { return (ConvertTo-FpsDoctorNumber $row.SettingIndexValue) }
    }
    $null
}

function Read-FpsDoctorCpuContext {
    # What does not change during the run: the power source and the plan's cap.
    # Read once. Never throws; what cannot be read is $null with its reason.
    $onBattery = $false
    $battery = Get-FpsDoctorCim -ClassName 'Win32_Battery'
    if ($battery.Ok) {
        foreach ($row in $battery.Rows) { if ([int]$row.BatteryStatus -eq 1) { $onBattery = $true } }
    }
    $cap = $null
    $capReason = ''
    $plans = Get-FpsDoctorCim -ClassName 'Win32_PowerPlan' -Namespace 'root/cimv2/power'
    if (-not $plans.Ok) { $capReason = $plans.Reason }
    else {
        $settings = Get-FpsDoctorCim -ClassName 'Win32_PowerSettingDataIndex' -Namespace 'root/cimv2/power'
        if (-not $settings.Ok) { $capReason = $settings.Reason }
        else {
            $cap = Get-FpsDoctorPlanCap -Plans $plans.Rows -Settings $settings.Rows -OnBattery $onBattery
            if ($null -eq $cap) { $capReason = 'plan-cap-unreadable' }
        }
    }
    [pscustomobject]@{ OnBattery = $onBattery; PlanCap = $cap; PlanCapReason = $capReason; FirmwareLimitEvents = $null; EventReason = '' }
}

function Read-FpsDoctorFirmwareLimitEvents {
    # How many times the firmware limited the processor since -Since (event 37),
    # written into the context after the sampling. $null when the log is unreadable.
    param([Parameter(Mandatory)]$Context, [Parameter(Mandatory)][datetime]$Since)
    $read = Get-FpsDoctorEvents -Provider $script:FpsDoctorProcessorPowerProvider -Id 37 -Since $Since
    if ($read.Ok) { $Context.FirmwareLimitEvents = $read.Events.Count }
    else { $Context.FirmwareLimitEvents = $null; $Context.EventReason = $read.Reason }
    $Context
}

function Get-FpsDoctorThrottleWindowVerdict {
    # The verdict of one window of samples. Pure.
    param([AllowEmptyCollection()][object[]]$Samples, $Context)
    $measured = @($Samples | Where-Object { $null -ne $_ -and $_.Ok -eq $true -and $null -ne $_.PerformanceLimit })
    if ($measured.Count -eq 0) {
        $reason = 'no-samples'
        foreach ($sample in @($Samples)) { if ($null -ne $sample -and $sample.Reason) { $reason = [string]$sample.Reason; break } }
        return [pscustomobject]@{ Verdict = 'unmeasured'; Reason = $reason; Count = 0; Limited = 0; MinLimit = $null }
    }
    $limited = @($measured | Where-Object { $_.PerformanceLimit -lt 100 })
    $minLimit = (Get-FpsDoctorStats -Values @($measured | ForEach-Object { $_.PerformanceLimit })).Min
    $verdict = 'none'
    $reason = ''
    # Sustained: at least half of the window. One low sample is a blip.
    if ($limited.Count * 2 -ge $measured.Count) {
        $cooling = @($limited | Where-Object { $_.ThermalOk -eq $true -and $_.PassiveLimit -lt 100 })
        $cap = $null
        if ($null -ne $Context) { $cap = $Context.PlanCap }
        if ($cooling.Count -gt 0) { $verdict = 'cpu_thermal' }
        elseif ($null -ne $cap -and $cap -lt 100) { $verdict = 'cpu_power_limit'; $reason = 'plan-cap' }
        else {
            $verdict = 'limited_cause_unknown'
            if (@($limited | Where-Object { $_.ThermalOk -eq $true }).Count -eq 0) { $reason = 'thermal-zone-unreadable' }
        }
    }
    [pscustomobject]@{ Verdict = $verdict; Reason = $reason; Count = $measured.Count; Limited = $limited.Count; MinLimit = $minLimit }
}

function Get-FpsDoctorThrottleVerdict {
    <#
    .SYNOPSIS
      The CPU throttle verdict over the samples of a run, window by window. Pure.
    .DESCRIPTION
      -Samples are Read-FpsDoctorCpuSample answers in order; -Context is the
      Read-FpsDoctorCpuContext answer (or $null). The result's Verdict is the
      gravest window verdict; Measured.Windows holds every window's own verdict.
      A firmware limit event during the run turns "none" into
      limited_cause_unknown with the reason 'firmware-event'.
    #>
    param([AllowNull()][AllowEmptyCollection()][object[]]$Samples, $Context, [int]$WindowSize = $script:FpsDoctorThrottleWindow)
    $all = [object[]]@($Samples | Where-Object { $null -ne $_ })
    if ($WindowSize -lt 1) { $WindowSize = 1 }
    $windows = New-Object Collections.Generic.List[object]
    for ($start = 0; $start -lt $all.Count; $start += $WindowSize) {
        $end = [Math]::Min($start + $WindowSize, $all.Count) - 1
        $window = Get-FpsDoctorThrottleWindowVerdict -Samples ([object[]]@($all[$start..$end])) -Context $Context
        $window | Add-Member -NotePropertyName Index -NotePropertyValue $windows.Count
        $windows.Add($window)
    }
    if ($windows.Count -eq 0) { return New-FpsDoctorResult -Signal 'cpu_throttle' -Verdict 'unmeasured' -Reason 'no-samples' }

    $verdict = 'unmeasured'
    $reason = [string]$windows[0].Reason
    foreach ($candidate in $script:FpsDoctorThrottleOrder) {
        $hit = @($windows | Where-Object { $_.Verdict -ceq $candidate })
        if ($hit.Count -gt 0) { $verdict = $candidate; $reason = [string]$hit[0].Reason; break }
    }
    $events = $null
    $onBattery = $null
    $cap = $null
    if ($null -ne $Context) { $events = $Context.FirmwareLimitEvents; $onBattery = $Context.OnBattery; $cap = $Context.PlanCap }
    if ($verdict -ceq 'none' -and $null -ne $events -and $events -gt 0) { $verdict = 'limited_cause_unknown'; $reason = 'firmware-event' }

    $measured = @{
        Windows             = [object[]]$windows.ToArray()
        PerformanceLimit    = (Get-FpsDoctorStats -Values @($all | ForEach-Object { $_.PerformanceLimit }))
        FrequencyPercent    = (Get-FpsDoctorStats -Values @($all | ForEach-Object { $_.FrequencyPercent }))
        PassiveLimit        = (Get-FpsDoctorStats -Values @($all | ForEach-Object { $_.PassiveLimit }))
        ZoneKelvin          = (Get-FpsDoctorStats -Values @($all | ForEach-Object { $_.ZoneKelvin }))
        LimitedWindows      = @($windows | Where-Object { $_.Verdict -cne 'none' -and $_.Verdict -cne 'unmeasured' }).Count
        FirmwareLimitEvents = $events
        OnBattery           = $onBattery
        PlanCap             = $cap
    }
    $findings = @()
    if ($verdict -cne 'none' -and $verdict -cne 'unmeasured') {
        $findings = @(New-FpsDoctorFinding -Code $verdict -Severity 'warning' -Subject 'cpu' -Measured $measured)
    }
    New-FpsDoctorResult -Signal 'cpu_throttle' -Verdict $verdict -Reason $reason -Measured $measured -Samples $all -Findings $findings
}

Register-FpsDoctorCimClass -ClassName $script:FpsDoctorProcessorClass -Properties 'Name', 'PercentPerformanceLimit', 'PercentofMaximumFrequency', 'ProcessorFrequency', 'PercentDPCTime'
Register-FpsDoctorCimClass -ClassName $script:FpsDoctorThermalZoneClass -Properties 'Name', 'PercentPassiveLimit', 'Temperature', 'HighPrecisionTemperature'
Register-FpsDoctorCimClass -ClassName 'Win32_Battery' -Properties 'BatteryStatus'
Register-FpsDoctorCimClass -ClassName 'Win32_PowerPlan' -Namespace 'root/cimv2/power' -Properties 'InstanceID', 'IsActive'
Register-FpsDoctorCimClass -ClassName 'Win32_PowerSettingDataIndex' -Namespace 'root/cimv2/power' -Properties 'InstanceID', 'SettingIndexValue'
