# Findings and repairs (unit F1 of #131). Windows PowerShell 5.1; ASCII only.
# Needs runtime/doctor/Sampler.ps1.
#
# The judges answer one result per signal. This file turns them into what the
# user reads and may act on:
#   - the ordered list of findings (gravest first), each still naming its
#     device or process and carrying the numbers it was measured as;
#   - the list of what could not be measured, each with its reason code, so a
#     missing reading is never silent and never a number (C11);
#   - the free space of the system drive, read through CIM;
#   - which finding can be fixed by which catalogue row, and which one
#     proposes the Windows file repair.
#
# Nothing here changes the machine on its own. Invoke-FpsDoctorFixes asks the
# caller's -Confirm block before every single change and does it only on
# $true; with -NoFix it asks nothing and changes nothing. A fix is a catalogue
# row, applied by the caller's -Apply block through the one apply path (restore
# point, apply, verify). The file repair (decision D-13) is the two Windows
# tools run now, in this session, after its own confirmation: it is never
# scheduled for the next start.

# The order findings of one severity are listed in.
$script:FpsDoctorSignalOrder = 'cpu_throttle', 'gpu', 'frame_times', 'network_gateway', 'network_resolver', 'processes', 'drives', 'pcie_link', 'events', 'disk_space'
$script:FpsDoctorSeverityOrder = 'critical', 'warning', 'info'
# Finding code -> the catalogue row that fixes it. The row's own applicable and
# detect still decide whether there is anything to fix on this machine.
$script:FpsDoctorFixRows = @{
    cpu_power_limit = 'power:cpu_max_state'
    disk_space_low  = 'cleanup:dism_cleanup'
}
# Finding code -> the repair it proposes. An unclean power-off is how system
# files get damaged.
$script:FpsDoctorRepairs = @{
    unexpected_shutdown = 'system-files'
}
# The same two limits the row cleanup:dism_cleanup uses for "nearly full".
$script:FpsDoctorLowSpaceBytes = 20GB
$script:FpsDoctorLowSpaceShare = 0.1

function Read-FpsDoctorFreeSpace {
    # Free and total bytes of the system drive. Never throws.
    # Answer: Ok, Reason, Drive (as Windows names it), FreeBytes, SizeBytes.
    $drive = [string]$env:SystemDrive
    $answer = [pscustomobject]@{ Ok = $false; Reason = 'no-system-drive'; Drive = ''; FreeBytes = $null; SizeBytes = $null }
    if ($drive -cnotmatch '^[A-Za-z]:$') { return $answer }
    $answer.Drive = $drive
    $read = Get-FpsDoctorCim -ClassName 'Win32_LogicalDisk' -Filter "DeviceID='$drive'"
    if (-not $read.Ok) { $answer.Reason = $read.Reason; return $answer }
    $free = ConvertTo-FpsDoctorNumber $read.Rows[0].FreeSpace
    $size = ConvertTo-FpsDoctorNumber $read.Rows[0].Size
    if ($null -eq $free -or $null -eq $size -or $size -le 0) { $answer.Reason = 'counter-missing'; return $answer }
    $answer.Ok = $true
    $answer.Reason = ''
    $answer.FreeBytes = $free
    $answer.SizeBytes = $size
    $answer
}

function Get-FpsDoctorDiskSpaceVerdict {
    # Verdict low or ok from a Read-FpsDoctorFreeSpace answer, or unmeasured
    # with its reason. Finding: disk_space_low, naming the drive. Pure.
    param($Read)
    if ($null -eq $Read -or $Read.Ok -ne $true) {
        $reason = 'no-samples'
        if ($null -ne $Read -and $Read.Reason) { $reason = [string]$Read.Reason }
        return New-FpsDoctorResult -Signal 'disk_space' -Verdict 'unmeasured' -Reason $reason
    }
    $free = [double]$Read.FreeBytes
    $size = [double]$Read.SizeBytes
    $measured = @{ Drive = [string]$Read.Drive; FreeBytes = $free; SizeBytes = $size }
    if ($free -lt $script:FpsDoctorLowSpaceBytes -or $free -lt $size * $script:FpsDoctorLowSpaceShare) {
        $finding = New-FpsDoctorFinding -Code 'disk_space_low' -Severity 'warning' -Subject ([string]$Read.Drive) -Measured $measured
        return New-FpsDoctorResult -Signal 'disk_space' -Verdict 'low' -Measured $measured -Samples @($Read) -Findings @($finding)
    }
    New-FpsDoctorResult -Signal 'disk_space' -Verdict 'ok' -Measured $measured -Samples @($Read)
}

function Get-FpsDoctorFindings {
    <#
    .SYNOPSIS
      Every finding of every result as one ordered list. Pure.
    .DESCRIPTION
      Order: critical, warning, info; inside one severity the fixed signal
      order; inside one signal the judge's own order. An entry is the finding
      (Code, Severity, Subject, Measured, Manual) plus Signal, Fix (a catalogue
      row id or '') and Repair (a repair code or '').
    #>
    param([AllowNull()][AllowEmptyCollection()][object[]]$Results)
    $entries = New-Object Collections.Generic.List[object]
    foreach ($result in @($Results)) {
        if ($null -eq $result) { continue }
        foreach ($finding in @($result.Findings)) {
            if ($null -eq $finding) { continue }
            $code = [string]$finding.Code
            $severity = [Array]::IndexOf($script:FpsDoctorSeverityOrder, [string]$finding.Severity)
            if ($severity -lt 0) { $severity = $script:FpsDoctorSeverityOrder.Count }
            $signal = [Array]::IndexOf($script:FpsDoctorSignalOrder, [string]$result.Signal)
            if ($signal -lt 0) { $signal = $script:FpsDoctorSignalOrder.Count }
            $fix = ''
            if ($script:FpsDoctorFixRows.ContainsKey($code)) { $fix = [string]$script:FpsDoctorFixRows[$code] }
            $repair = ''
            if ($script:FpsDoctorRepairs.ContainsKey($code)) { $repair = [string]$script:FpsDoctorRepairs[$code] }
            $entries.Add([pscustomobject]@{
                    Code = $code; Severity = [string]$finding.Severity; Subject = [string]$finding.Subject
                    Measured = $finding.Measured; Manual = [string]$finding.Manual
                    Signal = [string]$result.Signal; Fix = $fix; Repair = $repair
                    Rank = ($severity * 1000000) + ($signal * 10000) + $entries.Count
                })
        }
    }
    @($entries | Sort-Object -Property Rank)
}

function Get-FpsDoctorUnmeasured {
    <#
    .SYNOPSIS
      What could not be measured, each with its reason code. Pure.
    .DESCRIPTION
      One entry (Signal, Subject, Reason) per result whose verdict is
      unmeasured, and one per part of a result that carries its own status:
      gpu_temperature, gpu_vram, dpc, memory, drive_temperature and drive_wear
      (Subject is the drive's label), and events when a log could not be read.
    #>
    param([AllowNull()][AllowEmptyCollection()][object[]]$Results)
    $new = {
        param([string]$Signal, [string]$Reason, [string]$Subject = '')
        if (-not $Reason) { $Reason = 'no-samples' }
        [pscustomobject]@{ Signal = $Signal; Subject = $Subject; Reason = $Reason }
    }
    foreach ($result in @($Results)) {
        if ($null -eq $result) { continue }
        $signal = [string]$result.Signal
        if ([string]$result.Verdict -ceq 'unmeasured') { & $new $signal ([string]$result.Reason) }
        $measured = $result.Measured
        if ($null -eq $measured) { continue }
        $parts = @()
        if ($signal -ceq 'gpu') { $parts = @(@{ Key = 'Temperature'; Signal = 'gpu_temperature' }, @{ Key = 'Vram'; Signal = 'gpu_vram' }) }
        elseif ($signal -ceq 'processes') { $parts = @(@{ Key = 'Dpc'; Signal = 'dpc' }, @{ Key = 'Memory'; Signal = 'memory' }) }
        foreach ($part in $parts) {
            $state = $measured[$part.Key]
            if ($null -ne $state -and [string]$state.Status -ceq 'unmeasured') { & $new $part.Signal ([string]$state.Reason) }
        }
        if ($signal -ceq 'drives') {
            foreach ($drive in @($measured['Drives'])) {
                if ($null -eq $drive) { continue }
                if ([string]$drive.TemperatureStatus -ceq 'unmeasured') { & $new 'drive_temperature' ([string]$drive.TemperatureReason) ([string]$drive.Label) }
                if ([string]$drive.WearStatus -ceq 'unmeasured') { & $new 'drive_wear' ([string]$drive.WearReason) ([string]$drive.Label) }
            }
        }
        if ($signal -ceq 'events' -and [string]$result.Verdict -cne 'unmeasured' -and @($measured['Unread'] | Where-Object { $_ }).Count -gt 0) {
            & $new 'events' 'event-log-partly-unreadable'
        }
    }
}

function Start-FpsDoctorTool {
    # Runs a Windows tool with its own output on the screen (it shows its own
    # progress; that text is never read here) and answers its exit code.
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string[]]$Arguments)
    $global:LASTEXITCODE = 0
    & $Path @Arguments | Out-Host
    [int]$LASTEXITCODE
}

function Invoke-FpsDoctorRepair {
    <#
    .SYNOPSIS
      Runs one repair now and answers its steps. Never throws.
    .DESCRIPTION
      'system-files': Windows repairs its component store, then checks its
      system files against it. Both tools run in this session by their full
      System32 path; nothing is scheduled for the next start (decision D-13).
      A step is Step, ExitCode and Ok, read from the exit code only (the
      component store tool answers 3010 when it is done and wants a restart).
      A tool that could not start is ExitCode -1. An unknown code runs nothing.
      -OnStep is called with the step name before each step.
    #>
    param(
        [Parameter(Mandatory)][string]$Code,
        [scriptblock]$Run = { param($Path, $Arguments) Start-FpsDoctorTool -Path $Path -Arguments $Arguments },
        [scriptblock]$OnStep
    )
    if ($Code -cne 'system-files') { return }
    $system32 = Join-Path ([string]$env:SystemRoot) 'System32'
    $steps = @(
        @{ Step = 'component-store'; Tool = 'Dism.exe'; Arguments = [string[]]@('/Online', '/Cleanup-Image', '/RestoreHealth', '/NoRestart'); OkExit = @(0, 3010) }
        @{ Step = 'system-files'; Tool = 'sfc.exe'; Arguments = [string[]]@('/scannow'); OkExit = @(0) }
    )
    foreach ($step in $steps) {
        $exit = -1
        # A hook that fails (no console) does not stop the repair that was confirmed.
        if ($OnStep) { try { $null = & $OnStep $step.Step } catch { $exit = -1 } }
        try { $exit = [int](@(& $Run (Join-Path $system32 $step.Tool) $step.Arguments)[-1]) } catch { $exit = -1 }
        [pscustomobject]@{ Step = $step.Step; ExitCode = $exit; Ok = ($step.OkExit -contains $exit) }
    }
}

function Invoke-FpsDoctorFixes {
    <#
    .SYNOPSIS
      Offers each fix and each repair of the findings, one question each, and
      does only what was confirmed.
    .DESCRIPTION
      -Findings is the Get-FpsDoctorFindings list. Fixes come first, in list
      order, then repairs; a row or a repair named by several findings is
      offered once. -Confirm is called with the entry and the kind ('fix' or
      'repair') and must answer exactly $true. -Apply gets the catalogue row
      id, -Repair the repair code; what each answers is the outcome's Result.
      With -NoFix none of the three blocks is called.
      Answer: one outcome per offer: Code, Kind, Target, Outcome (no-fix,
      declined, done, failed), Result.
    #>
    param(
        [AllowNull()][AllowEmptyCollection()][object[]]$Findings,
        [switch]$NoFix,
        [scriptblock]$Confirm,
        [scriptblock]$Apply,
        [scriptblock]$Repair = { param($Code) Invoke-FpsDoctorRepair -Code $Code }
    )
    $offers = New-Object Collections.Generic.List[object]
    foreach ($kind in 'fix', 'repair') {
        $seen = @{}
        foreach ($entry in @($Findings)) {
            if ($null -eq $entry) { continue }
            $target = [string]$entry.Fix
            if ($kind -ceq 'repair') { $target = [string]$entry.Repair }
            if (-not $target -or $seen.ContainsKey($target)) { continue }
            $seen[$target] = $true
            $offers.Add([pscustomobject]@{ Code = [string]$entry.Code; Kind = $kind; Target = $target; Outcome = 'no-fix'; Result = $null; Entry = $entry })
        }
    }
    foreach ($offer in $offers) {
        if (-not $NoFix) {
            $agreed = $false
            if ($Confirm) {
                # Exactly $true: a word, a number or several answers are not a yes.
                try { $answer = & $Confirm $offer.Entry $offer.Kind; $agreed = ($answer -is [bool] -and $answer) } catch { $agreed = $false }
            }
            $offer.Outcome = 'declined'
            if ($agreed) {
                try {
                    if ($offer.Kind -ceq 'fix') { $offer.Result = & $Apply $offer.Target } else { $offer.Result = & $Repair $offer.Target }
                    $offer.Outcome = 'done'
                }
                catch { $offer.Outcome = 'failed' }
            }
        }
        [pscustomobject]@{ Code = $offer.Code; Kind = $offer.Kind; Target = $offer.Target; Outcome = $offer.Outcome; Result = $offer.Result }
    }
}

Register-FpsDoctorCimClass -ClassName 'Win32_LogicalDisk' -Properties 'DeviceID', 'FreeSpace', 'Size'
