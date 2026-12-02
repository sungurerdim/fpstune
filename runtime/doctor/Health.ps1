# Hardware health (unit H1 of #131, from #107). Windows PowerShell 5.1; ASCII only.
# Needs runtime/doctor/Sampler.ps1.
#
# Three signals, each with its own read and its own judge:
#
#   drives  temperature against the drive's own highest operating temperature,
#           and wear (the percentage of rated endurance used, which is what an
#           NVMe drive reports as "percentage used"), both from
#           Get-StorageReliabilityCounter. A drive is keyed by its UniqueId and
#           shown by its label (C5). A drive that does not report a threshold
#           gets no temperature finding, and the reason says so.
#
#   pcie    the graphics card's PCIe link (speed and width) against what the
#           card can do, from the device's own PnP properties: numbers, every
#           vendor. Judged only from samples taken while the game renders: an
#           idle link drops to a lower speed to save power and would read as a
#           fault. With more than one display adapter the tool cannot tell here
#           which one the game renders on (that needs the adapter's LUID, a
#           native call), so the answer is "unmeasured, adapter-ambiguous".
#
#   events  hardware error reports (WHEA), display driver resets and
#           unexpected shutdowns in the window, by provider and event id. The
#           message text is never read.

$script:FpsDoctorWheaProvider = 'Microsoft-Windows-WHEA-Logger'
$script:FpsDoctorDisplayProvider = 'Display'
$script:FpsDoctorKernelPowerProvider = 'Microsoft-Windows-Kernel-Power'
# WHEA event ids that report an error the hardware corrected. Any other id of
# the provider is an error that was not.
$script:FpsDoctorWheaCorrectedIds = 17, 19, 47
# Percent of rated endurance used from which wear is reported, and at which
# the drive has used all of it.
$script:FpsDoctorWearWarning = 90
$script:FpsDoctorWearCritical = 100
$script:FpsDoctorPcieKeys = @{
    SpeedCurrent = 'DEVPKEY_PciDevice_CurrentLinkSpeed'
    SpeedMax     = 'DEVPKEY_PciDevice_MaxLinkSpeed'
    WidthCurrent = 'DEVPKEY_PciDevice_CurrentLinkWidth'
    WidthMax     = 'DEVPKEY_PciDevice_MaxLinkWidth'
}

# ---- drives --------------------------------------------------------------------

function Read-FpsDoctorReliability {
    # The reliability counters of one physical disk (the storage cmdlet's object).
    param([Parameter(Mandatory)]$Disk)
    $Disk | Get-StorageReliabilityCounter -ErrorAction Stop | Select-Object -First 1
}

function Read-FpsDoctorDrives {
    # Every physical disk with its reliability counters. Never throws.
    # Answer: Ok, Reason ('storage-unreadable'), Drives (Ok, Reason, Id, Label,
    # TemperatureC, ThresholdC, WearPercent).
    try { $disks = @(Get-PhysicalDisk -ErrorAction Stop) }
    catch { return [pscustomobject]@{ Ok = $false; Reason = 'storage-unreadable'; Drives = @() } }
    $drives = New-Object Collections.Generic.List[object]
    foreach ($disk in $disks) {
        $drive = [pscustomobject]@{
            Ok = $false; Reason = 'reliability-unreadable'; Id = [string]$disk.UniqueId; Label = [string]$disk.FriendlyName
            TemperatureC = $null; ThresholdC = $null; WearPercent = $null
        }
        try {
            $counter = Read-FpsDoctorReliability -Disk $disk
            if ($null -ne $counter) {
                $drive.TemperatureC = ConvertTo-FpsDoctorNumber $counter.Temperature
                $drive.ThresholdC = ConvertTo-FpsDoctorNumber $counter.TemperatureMax
                $drive.WearPercent = ConvertTo-FpsDoctorNumber $counter.Wear
                $drive.Ok = $true
                $drive.Reason = ''
            }
        }
        catch { $drive.Ok = $false }
        $drives.Add($drive)
    }
    if ($drives.Count -eq 0) { return [pscustomobject]@{ Ok = $false; Reason = 'no-drive'; Drives = @() } }
    [pscustomobject]@{ Ok = $true; Reason = ''; Drives = [object[]]$drives.ToArray() }
}

function Get-FpsDoctorDriveVerdict {
    <#
    .SYNOPSIS
      Drive temperature and wear against the drive's own numbers. Pure.
    .DESCRIPTION
      -Read is the Read-FpsDoctorDrives answer. Verdict 'measured', or
      'unmeasured' with a reason when no drive could be read. Measured.Drives
      holds per drive what was read and, for temperature and wear each, a
      Status and a Reason (limit-unreadable, temperature-unreadable,
      wear-unreadable). Findings: drive_temp_over_threshold (warning),
      drive_wear_high (warning; critical when all rated endurance is used).
    #>
    param($Read)
    if ($null -eq $Read -or $Read.Ok -ne $true) {
        $reason = 'no-samples'
        if ($null -ne $Read -and $Read.Reason) { $reason = [string]$Read.Reason }
        return New-FpsDoctorResult -Signal 'drives' -Verdict 'unmeasured' -Reason $reason
    }
    $rows = New-Object Collections.Generic.List[object]
    $findings = New-Object Collections.Generic.List[object]
    $readable = 0
    foreach ($drive in @($Read.Drives)) {
        if ($null -eq $drive) { continue }
        $row = [pscustomobject]@{
            Id = [string]$drive.Id; Label = [string]$drive.Label
            TemperatureC = $drive.TemperatureC; ThresholdC = $drive.ThresholdC; WearPercent = $drive.WearPercent
            TemperatureStatus = 'unmeasured'; TemperatureReason = [string]$drive.Reason
            WearStatus = 'unmeasured'; WearReason = [string]$drive.Reason
        }
        if ($drive.Ok -eq $true) {
            $readable++
            # A drive that reports no temperature answers 0, like one with no threshold.
            if ($null -eq $drive.TemperatureC -or $drive.TemperatureC -le 0) { $row.TemperatureReason = 'temperature-unreadable' }
            elseif ($null -eq $drive.ThresholdC -or $drive.ThresholdC -le 0) { $row.TemperatureReason = 'limit-unreadable' }
            else {
                $row.TemperatureStatus = 'measured'
                $row.TemperatureReason = ''
                if ($drive.TemperatureC -ge $drive.ThresholdC) {
                    $findings.Add((New-FpsDoctorFinding -Code 'drive_temp_over_threshold' -Severity 'warning' -Subject $row.Label -Measured @{ Id = $row.Id; TemperatureC = $drive.TemperatureC; ThresholdC = $drive.ThresholdC }))
                }
            }
            if ($null -eq $drive.WearPercent) { $row.WearReason = 'wear-unreadable' }
            else {
                $row.WearStatus = 'measured'
                $row.WearReason = ''
                if ($drive.WearPercent -ge $script:FpsDoctorWearWarning) {
                    $severity = 'warning'
                    if ($drive.WearPercent -ge $script:FpsDoctorWearCritical) { $severity = 'critical' }
                    $findings.Add((New-FpsDoctorFinding -Code 'drive_wear_high' -Severity $severity -Subject $row.Label -Measured @{ Id = $row.Id; WearPercent = $drive.WearPercent }))
                }
            }
        }
        $rows.Add($row)
    }
    if ($readable -eq 0) {
        return New-FpsDoctorResult -Signal 'drives' -Verdict 'unmeasured' -Reason 'reliability-unreadable' -Measured @{ Drives = [object[]]$rows.ToArray() } -Samples @($Read.Drives)
    }
    New-FpsDoctorResult -Signal 'drives' -Verdict 'measured' -Measured @{ Drives = [object[]]$rows.ToArray() } -Samples @($Read.Drives) -Findings $findings.ToArray()
}

# ---- PCIe link -----------------------------------------------------------------

function Read-FpsDoctorPcieContext {
    # The display adapters, read once: how many there are and the PnP id of
    # those on a PCI bus. Never throws.
    $adapters = Get-FpsDoctorCim -ClassName 'Win32_VideoController'
    if (-not $adapters.Ok) { return [pscustomobject]@{ Ok = $false; Reason = $adapters.Reason; AdapterCount = 0; InstanceIds = [string[]]@() } }
    $ids = [string[]]@($adapters.Rows | ForEach-Object { [string]$_.PNPDeviceID } | Where-Object { $_.ToUpperInvariant().StartsWith('PCI\', [StringComparison]::Ordinal) })
    [pscustomobject]@{ Ok = $true; Reason = ''; AdapterCount = $adapters.Rows.Count; InstanceIds = $ids }
}

function Read-FpsDoctorPcieLink {
    # The four link numbers of one device, or $null when it reports none (a
    # device that is not on a PCIe link answers with empty properties).
    param([Parameter(Mandatory)][string]$InstanceId)
    $link = @{}
    foreach ($name in $script:FpsDoctorPcieKeys.Keys) {
        $property = Get-PnpDeviceProperty -InstanceId $InstanceId -KeyName $script:FpsDoctorPcieKeys[$name] -ErrorAction Stop
        $value = ConvertTo-FpsDoctorNumber $property.Data
        if ($null -eq $value -or $value -le 0) { return $null }
        $link[$name] = $value
    }
    [pscustomobject]$link
}

function Read-FpsDoctorPcieSample {
    # One sample of the graphics card's link. Rendering says whether a game was
    # found: only those samples are judged. Never throws.
    param($Game, $Context)
    if ($null -eq $Context -or $Context.Ok -ne $true) {
        $reason = 'no-adapter'
        if ($null -ne $Context -and $Context.Reason) { $reason = [string]$Context.Reason }
        return New-FpsDoctorUnmeasured $reason
    }
    if ($Context.AdapterCount -ne 1) { return New-FpsDoctorUnmeasured 'adapter-ambiguous' }
    if (@($Context.InstanceIds).Count -ne 1) { return New-FpsDoctorUnmeasured 'no-pcie-adapter' }
    $link = $null
    try { $link = Read-FpsDoctorPcieLink -InstanceId $Context.InstanceIds[0] } catch { $link = $null }
    if ($null -eq $link) { return New-FpsDoctorUnmeasured 'link-unreadable' }
    [pscustomobject]@{
        Ok = $true; Reason = ''; Rendering = ($null -ne $Game -and $Game.Ok -eq $true)
        SpeedCurrent = $link.SpeedCurrent; SpeedMax = $link.SpeedMax; WidthCurrent = $link.WidthCurrent; WidthMax = $link.WidthMax
    }
}

function Get-FpsDoctorPcieVerdict {
    <#
    .SYNOPSIS
      The PCIe link verdict over the samples of a run. Pure.
    .DESCRIPTION
      Verdict: below_capability (every sample taken while rendering showed a
      speed or a width under the card's own maximum), ok, or unmeasured with
      the reason not-rendering (no sample was taken while a game rendered), or
      the reader's own. Speeds are the Windows link speed numbers (the PCIe
      generation), not a transfer rate.
    #>
    param([AllowNull()][AllowEmptyCollection()][object[]]$Samples)
    $all = [object[]]@($Samples | Where-Object { $null -ne $_ })
    $ok = @($all | Where-Object { $_.Ok -eq $true })
    if ($ok.Count -eq 0) {
        $reason = 'no-samples'
        foreach ($sample in $all) { if ($sample.Reason) { $reason = [string]$sample.Reason; break } }
        return New-FpsDoctorResult -Signal 'pcie_link' -Verdict 'unmeasured' -Reason $reason -Samples $all
    }
    $rendering = @($ok | Where-Object { $_.Rendering -eq $true })
    if ($rendering.Count -eq 0) {
        return New-FpsDoctorResult -Signal 'pcie_link' -Verdict 'unmeasured' -Reason 'not-rendering' -Samples $all
    }
    $below = @($rendering | Where-Object { $_.SpeedCurrent -lt $_.SpeedMax -or $_.WidthCurrent -lt $_.WidthMax })
    $measured = @{
        Samples      = $rendering.Count
        Below        = $below.Count
        SpeedCurrent = (Get-FpsDoctorStats -Values @($rendering | ForEach-Object { $_.SpeedCurrent }))
        SpeedMax     = $rendering[0].SpeedMax
        WidthCurrent = (Get-FpsDoctorStats -Values @($rendering | ForEach-Object { $_.WidthCurrent }))
        WidthMax     = $rendering[0].WidthMax
    }
    if ($below.Count -eq $rendering.Count) {
        $finding = New-FpsDoctorFinding -Code 'pcie_link_below_capability' -Severity 'warning' -Subject 'gpu' -Measured $measured
        return New-FpsDoctorResult -Signal 'pcie_link' -Verdict 'below_capability' -Measured $measured -Samples $all -Findings @($finding)
    }
    New-FpsDoctorResult -Signal 'pcie_link' -Verdict 'ok' -Measured $measured -Samples $all
}

# ---- events --------------------------------------------------------------------

function Read-FpsDoctorHealthEvents {
    # The hardware error, display driver reset and unexpected shutdown events
    # since -Since. Never throws. Unread lists the providers whose log could
    # not be read; Ok is false only when none could.
    param([Parameter(Mandatory)][datetime]$Since)
    $events = New-Object Collections.Generic.List[object]
    $unread = @()
    $queries = @(
        @{ Provider = $script:FpsDoctorWheaProvider; Id = @() },
        @{ Provider = $script:FpsDoctorDisplayProvider; Id = @(4101) },
        @{ Provider = $script:FpsDoctorKernelPowerProvider; Id = @(41) }
    )
    foreach ($query in $queries) {
        $read = Get-FpsDoctorEvents -Provider $query.Provider -Id $query.Id -Since $Since
        if ($read.Ok) { foreach ($entry in $read.Events) { $events.Add($entry) } }
        else { $unread += $query.Provider }
    }
    $ok = ($unread.Count -lt $queries.Count)
    $reason = ''
    if (-not $ok) { $reason = 'event-log-unreadable' }
    [pscustomobject]@{ Ok = $ok; Reason = $reason; Events = [object[]]$events.ToArray(); Unread = [string[]]$unread; Since = $Since }
}

function Get-FpsDoctorEventVerdict {
    <#
    .SYNOPSIS
      What the event log showed in the window. Pure.
    .DESCRIPTION
      -Read is the Read-FpsDoctorHealthEvents answer. Verdict: events, none, or
      unmeasured. Findings: whea_errors (critical when any was not corrected by
      the hardware), display_driver_reset, unexpected_shutdown; each with its
      count. Measured.Unread names the providers that could not be read.
    #>
    param($Read)
    if ($null -eq $Read -or $Read.Ok -ne $true) {
        $reason = 'no-samples'
        if ($null -ne $Read -and $Read.Reason) { $reason = [string]$Read.Reason }
        return New-FpsDoctorResult -Signal 'events' -Verdict 'unmeasured' -Reason $reason
    }
    $events = @($Read.Events | Where-Object { $null -ne $_ })
    $findings = New-Object Collections.Generic.List[object]

    $whea = @($events | Where-Object { $_.Provider -ceq $script:FpsDoctorWheaProvider })
    if ($whea.Count -gt 0) {
        $uncorrected = @($whea | Where-Object { $script:FpsDoctorWheaCorrectedIds -notcontains [int]$_.Id })
        $severity = 'warning'
        if ($uncorrected.Count -gt 0) { $severity = 'critical' }
        $ids = [int[]]@($whea | ForEach-Object { [int]$_.Id } | Sort-Object -Unique)
        $findings.Add((New-FpsDoctorFinding -Code 'whea_errors' -Severity $severity -Subject 'hardware' -Measured @{ Count = $whea.Count; Uncorrected = $uncorrected.Count; Ids = $ids }))
    }
    $resets = @($events | Where-Object { $_.Provider -ceq $script:FpsDoctorDisplayProvider -and [int]$_.Id -eq 4101 })
    if ($resets.Count -gt 0) {
        $findings.Add((New-FpsDoctorFinding -Code 'display_driver_reset' -Severity 'warning' -Subject 'gpu' -Measured @{ Count = $resets.Count }))
    }
    $shutdowns = @($events | Where-Object { $_.Provider -ceq $script:FpsDoctorKernelPowerProvider -and [int]$_.Id -eq 41 })
    if ($shutdowns.Count -gt 0) {
        $findings.Add((New-FpsDoctorFinding -Code 'unexpected_shutdown' -Severity 'warning' -Subject 'system' -Measured @{ Count = $shutdowns.Count }))
    }
    $verdict = 'none'
    if ($findings.Count -gt 0) { $verdict = 'events' }
    $measured = @{ Whea = $whea.Count; DisplayDriverResets = $resets.Count; UnexpectedShutdowns = $shutdowns.Count; Unread = [string[]]@($Read.Unread); Since = $Read.Since }
    New-FpsDoctorResult -Signal 'events' -Verdict $verdict -Measured $measured -Samples $events -Findings $findings.ToArray()
}

Register-FpsDoctorCimClass -ClassName 'Win32_VideoController' -Properties 'PNPDeviceID'
