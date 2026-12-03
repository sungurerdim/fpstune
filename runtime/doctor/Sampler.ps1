# The doctor's sampler core (unit D1 of #131). Windows PowerShell 5.1; ASCII only.
#
# The doctor measures for about a minute while the user's own game runs. This
# file holds what every signal file under runtime/doctor/ shares:
#   - the one CIM read (Get-FpsDoctorCim): rows, or "unmeasured" with a reason
#     code; it never throws. Performance counters are read through the
#     Win32_PerfFormattedData_* classes only: their class and property names are
#     the same on every Windows language, a counter path is not.
#   - the list of CIM classes the doctor reads (each signal file registers its
#     own), so one check can read every class once on a machine.
#   - the game finder: the process with the highest 3D engine utilization, the
#     process id taken from the counter instance name. No window API.
#   - the sampling loop: every reader is asked once per tick and every answer
#     is kept. A measurement is the list of samples, never one number (C11).
#   - the result and finding shapes, and the statistics over a sample list.
#
# Nothing here or in a signal file changes the machine or writes a file: the
# sampler only reads, so a -NoFix run and a normal run sample the same way.
# The one exception is runtime/doctor/PresentMon.ps1 (decision D-36).
#
# Shapes. A reading or a sample: Ok (bool), Reason (code, '' when Ok), then
# its own fields. A result (one per signal, from its judge function):
#   Signal, Verdict, Reason, Measured (hashtable of numbers), Samples (every
#   sample the verdict was made from), Findings (list of New-FpsDoctorFinding).
# Reason codes and finding codes are ASCII words; the text a user reads comes
# from runtime/strings/ by these codes.

$script:FpsDoctorCimClasses = New-Object Collections.Generic.List[object]
$script:FpsDoctorEngineClass = 'Win32_PerfFormattedData_GPUPerformanceCounters_GPUEngine'
# Below this 3D utilization (percent of one engine, summed per process) nothing
# is rendering a game: the desktop compositor alone stays under it.
$script:FpsDoctorGameMinUtilization = 20

function Register-FpsDoctorCimClass {
    # Puts a CIM class the doctor reads, with the properties it reads, on the list.
    param([Parameter(Mandatory)][string]$ClassName, [string]$Namespace = 'root/cimv2', [string[]]$Properties = @())
    foreach ($known in $script:FpsDoctorCimClasses) {
        if ($known.ClassName -ceq $ClassName -and $known.Namespace -ceq $Namespace) {
            # Two signal files read the same class: the properties add up.
            $known.Properties = [string[]]@(@($known.Properties) + @($Properties) | Select-Object -Unique)
            return
        }
    }
    $script:FpsDoctorCimClasses.Add([pscustomobject]@{ Namespace = $Namespace; ClassName = $ClassName; Properties = [string[]]$Properties })
}

function New-FpsDoctorUnmeasured {
    # A reading that could not be taken: the reason code says why.
    param([Parameter(Mandatory)][string]$Reason)
    [pscustomobject]@{ Ok = $false; Reason = $Reason; Rows = @() }
}

function New-FpsDoctorFinding {
    # One thing the doctor found. Subject is the device or process it is about;
    # Measured holds the numbers it was measured as; Manual names a manual step
    # (a string key) when the finding carries advice the tool cannot apply.
    param(
        [Parameter(Mandatory)][string]$Code,
        [ValidateSet('info', 'warning', 'critical')][string]$Severity = 'warning',
        [string]$Subject = '',
        [hashtable]$Measured = @{},
        [string]$Manual = ''
    )
    [pscustomobject]@{ Code = $Code; Severity = $Severity; Subject = $Subject; Measured = $Measured; Manual = $Manual }
}

function New-FpsDoctorResult {
    # What a judge function answers for one signal.
    param(
        [Parameter(Mandatory)][string]$Signal,
        [Parameter(Mandatory)][string]$Verdict,
        [string]$Reason = '',
        [hashtable]$Measured = @{},
        [AllowNull()][AllowEmptyCollection()][object[]]$Samples = @(),
        [AllowNull()][AllowEmptyCollection()][object[]]$Findings = @()
    )
    [pscustomobject]@{
        Signal   = $Signal
        Verdict  = $Verdict
        Reason   = $Reason
        Measured = $Measured
        Samples  = [object[]]@($Samples | Where-Object { $null -ne $_ })
        Findings = [object[]]@($Findings | Where-Object { $null -ne $_ })
    }
}

function Get-FpsDoctorCimReason {
    # The reason code of a failed CIM read, from the numeric CIM error and never
    # from the message, which is in the system language.
    param($ErrorRecord)
    $code = ''
    try { $code = [string]$ErrorRecord.Exception.NativeErrorCode } catch { $code = '' }
    if ($code -ceq 'InvalidClass') { return 'class-missing' }
    if ($code -ceq 'InvalidNamespace') { return 'namespace-missing' }
    if ($code -ceq 'AccessDenied') { return 'access-denied' }
    'cim-failed'
}

function Get-FpsDoctorCim {
    <#
    .SYNOPSIS
      Reads one CIM class: Ok with Rows, or not Ok with a reason code. Never throws.
    .DESCRIPTION
      Reasons: class-missing, namespace-missing, access-denied, cim-failed,
      no-instance (the class is there and holds no row).
    #>
    param([Parameter(Mandatory)][string]$ClassName, [string]$Namespace = 'root/cimv2', [string]$Filter = '')
    try {
        $arguments = @{ ClassName = $ClassName; Namespace = $Namespace; ErrorAction = 'Stop' }
        if ($Filter.Length -gt 0) { $arguments.Filter = $Filter }
        $rows = [object[]]@(Get-CimInstance @arguments)
    }
    catch {
        return New-FpsDoctorUnmeasured (Get-FpsDoctorCimReason $_)
    }
    if ($rows.Count -eq 0) { return New-FpsDoctorUnmeasured 'no-instance' }
    [pscustomobject]@{ Ok = $true; Reason = ''; Rows = $rows }
}

function Test-FpsDoctorCimClasses {
    # Reads the definition of every registered class once and answers what is
    # missing: one object per class that is absent or lacks a property. An empty
    # answer means every class and property the doctor reads exists here.
    foreach ($entry in $script:FpsDoctorCimClasses) {
        $missing = @()
        try {
            $class = Get-CimClass -Namespace $entry.Namespace -ClassName $entry.ClassName -ErrorAction Stop
            $names = @($class.CimClassProperties | ForEach-Object { [string]$_.Name })
            foreach ($property in $entry.Properties) {
                $found = $false
                foreach ($name in $names) { if ([string]::Equals($name, $property, [StringComparison]::OrdinalIgnoreCase)) { $found = $true } }
                if (-not $found) { $missing += $property }
            }
        }
        catch { $missing = @('(class)') }
        if ($missing.Count -gt 0) {
            [pscustomobject]@{ Namespace = $entry.Namespace; ClassName = $entry.ClassName; Missing = [string[]]$missing }
        }
    }
}

function ConvertTo-FpsDoctorNumber {
    # A counter value as a double, or $null when it is absent or not a number.
    param($Value)
    if ($null -eq $Value) { return $null }
    if ($Value -is [string]) {
        $number = [double]0
        $style = [Globalization.NumberStyles]::Float
        if ([double]::TryParse($Value.Trim(), $style, [Globalization.CultureInfo]::InvariantCulture, [ref]$number)) { return $number }
        return $null
    }
    try { return [double]$Value } catch { return $null }
}

function Get-FpsDoctorStats {
    # Count, Min, Max, Median, P95 and P99 of a list of numbers, or $null for an
    # empty list. Percentiles are nearest-rank: each is a value that was measured.
    param([AllowNull()][AllowEmptyCollection()][object[]]$Values)
    $list = New-Object 'Collections.Generic.List[double]'
    foreach ($value in @($Values)) {
        $number = ConvertTo-FpsDoctorNumber $value
        if ($null -ne $number) { $list.Add($number) }
    }
    if ($list.Count -eq 0) { return $null }
    $list.Sort()
    $rank = {
        param([double]$Share)
        $index = [int][Math]::Ceiling($Share * $list.Count) - 1
        if ($index -lt 0) { $index = 0 }
        $list[$index]
    }
    [pscustomobject]@{
        Count  = $list.Count
        Min    = $list[0]
        Max    = $list[$list.Count - 1]
        Median = (& $rank 0.5)
        P95    = (& $rank 0.95)
        P99    = (& $rank 0.99)
    }
}

function ConvertFrom-FpsDoctorEngineName {
    # The parts of a GPU engine counter instance name, or $null. The name is
    # built by Windows from numbers and fixed words and is not translated:
    #   pid_1234_luid_0x00000000_0x0000C1A2_phys_0_eng_0_engtype_3D
    param([AllowNull()][string]$Name)
    if ([string]$Name -cnotmatch '^pid_(\d+)_luid_(0x[0-9A-Fa-f]+_0x[0-9A-Fa-f]+)_phys_(\d+)_eng_(\d+)_engtype_(.+)$') { return $null }
    [pscustomobject]@{
        ProcessId = [int]$Matches[1]
        Luid      = $Matches[2].ToUpperInvariant()
        Engine    = [int]$Matches[4]
        Type      = $Matches[5]
    }
}

function Find-FpsDoctorGame {
    <#
    .SYNOPSIS
      The process that renders the most, from GPU engine counter rows. Pure.
    .DESCRIPTION
      Sums the 3D engine utilization per process and adapter and answers the
      highest: Ok, ProcessId, Luid (the adapter it renders on), Utilization.
      When nothing reaches -MinUtilization the answer is not Ok with the reason
      'no-game'; rows that cannot be read as engine rows give 'no-engine-readings'.
    #>
    param(
        [AllowNull()][AllowEmptyCollection()][object[]]$EngineRows,
        [int[]]$ExcludeProcessId = @(),
        [double]$MinUtilization = $script:FpsDoctorGameMinUtilization
    )
    $sums = @{}
    $seen = 0
    foreach ($row in @($EngineRows)) {
        if ($null -eq $row) { continue }
        $parts = ConvertFrom-FpsDoctorEngineName ([string]$row.Name)
        if ($null -eq $parts) { continue }
        $seen++
        if ($parts.Type -cne '3D' -or $parts.ProcessId -le 4 -or $ExcludeProcessId -contains $parts.ProcessId) { continue }
        $value = ConvertTo-FpsDoctorNumber $row.UtilizationPercentage
        if ($null -eq $value) { continue }
        $key = "$($parts.ProcessId)|$($parts.Luid)"
        if (-not $sums.ContainsKey($key)) { $sums[$key] = [pscustomobject]@{ ProcessId = $parts.ProcessId; Luid = $parts.Luid; Utilization = [double]0 } }
        $sums[$key].Utilization += $value
    }
    if ($seen -eq 0) { return New-FpsDoctorUnmeasured 'no-engine-readings' }
    $best = $null
    foreach ($candidate in $sums.Values) {
        if ($null -eq $best -or $candidate.Utilization -gt $best.Utilization -or
            ($candidate.Utilization -eq $best.Utilization -and $candidate.ProcessId -lt $best.ProcessId)) { $best = $candidate }
    }
    if ($null -eq $best -or $best.Utilization -lt $MinUtilization) { return New-FpsDoctorUnmeasured 'no-game' }
    [pscustomobject]@{ Ok = $true; Reason = ''; ProcessId = $best.ProcessId; Luid = $best.Luid; Utilization = $best.Utilization; Name = '' }
}

function Read-FpsDoctorGame {
    # Finds the game on this machine: the engine counters, minus the desktop
    # compositor, then the process name for the screen. Never throws.
    $engines = Get-FpsDoctorCim -ClassName $script:FpsDoctorEngineClass
    if (-not $engines.Ok) { return New-FpsDoctorUnmeasured $engines.Reason }
    $exclude = @()
    $compositor = Get-FpsDoctorCim -ClassName 'Win32_Process' -Filter "Name='dwm.exe'"
    if ($compositor.Ok) { $exclude = [int[]]@($compositor.Rows | ForEach-Object { [int]$_.ProcessId }) }
    $game = Find-FpsDoctorGame -EngineRows $engines.Rows -ExcludeProcessId $exclude
    if (-not $game.Ok) { return $game }
    $process = Get-FpsDoctorCim -ClassName 'Win32_Process' -Filter "ProcessId=$($game.ProcessId)"
    if ($process.Ok) { $game.Name = [string]$process.Rows[0].Name }
    $game
}

function Get-FpsDoctorEvents {
    <#
    .SYNOPSIS
      The events of one provider since a moment: Ok with Events (Provider, Id,
      Time), or not Ok with a reason code. Never throws.
    .DESCRIPTION
      The query is by provider name and event id, both fixed; the message text,
      which is translated, is never read. "No event" is Ok with an empty list.
    #>
    param([Parameter(Mandatory)][string]$Provider, [int[]]$Id = @(), [Parameter(Mandatory)][datetime]$Since)
    $filter = @{ ProviderName = $Provider; StartTime = $Since }
    if ($Id.Count -gt 0) { $filter.Id = $Id }
    try {
        $events = @(Get-WinEvent -FilterHashtable $filter -ErrorAction Stop)
    }
    catch {
        # "Nothing matched" and "no such provider on this machine" both mean no event.
        $errorId = [string]$_.FullyQualifiedErrorId
        if ($errorId -clike 'NoMatchingEventsFound*' -or $errorId -clike 'NoMatchingProvidersFound*') {
            return [pscustomobject]@{ Ok = $true; Reason = ''; Events = @() }
        }
        return [pscustomobject]@{ Ok = $false; Reason = 'event-log-unreadable'; Events = @() }
    }
    $list = @($events | ForEach-Object { [pscustomobject]@{ Provider = $Provider; Id = [int]$_.Id; Time = $_.TimeCreated } })
    [pscustomobject]@{ Ok = $true; Reason = ''; Events = [object[]]$list }
}

function Invoke-FpsDoctorSampling {
    <#
    .SYNOPSIS
      Finds the game, then asks every reader once per tick and keeps every answer.
    .DESCRIPTION
      -Readers maps a signal name to a script block that takes the game
      (param($Game)) and answers one sample. A reader that throws gives the
      sample "not Ok, reader-failed" for that tick; the run goes on.
      Answer: Ok, Reason ('no-game' and the like when -RequireGame found none),
      Game, Seconds (measured length), Times (seconds from the start, one per
      tick) and Samples (signal name -> every sample, in tick order).
      -FindGame, -Sleep and -Clock exist so a test needs no machine and no wait.
    #>
    param(
        [Parameter(Mandatory)][Collections.IDictionary]$Readers,
        [int]$Seconds = 60,
        [int]$IntervalSeconds = 1,
        [bool]$RequireGame = $true,
        [scriptblock]$FindGame = { Read-FpsDoctorGame },
        [scriptblock]$Sleep = { param($Duration) Start-Sleep -Milliseconds ([int][Math]::Ceiling(1000 * [double]$Duration)) },
        [scriptblock]$Clock
    )
    if ($IntervalSeconds -lt 1) { $IntervalSeconds = 1 }
    if (-not $Clock) {
        $watch = [Diagnostics.Stopwatch]::StartNew()
        $Clock = { $watch.Elapsed.TotalSeconds }.GetNewClosure()
    }
    $samples = [ordered]@{}
    foreach ($name in $Readers.Keys) { $samples[$name] = New-Object Collections.Generic.List[object] }
    $times = New-Object Collections.Generic.List[double]

    $game = $null
    try { $game = & $FindGame } catch { $game = $null }
    if ($null -eq $game -or $null -eq $game.Ok) { $game = New-FpsDoctorUnmeasured 'game-finder-failed' }

    $ok = $true
    $reason = ''
    if (-not $game.Ok -and $RequireGame) { $ok = $false; $reason = [string]$game.Reason }

    $elapsed = [double]0
    if ($ok) {
        $maxTicks = [int][Math]::Ceiling($Seconds / [double]$IntervalSeconds)
        for ($tick = 0; $tick -lt $maxTicks; $tick++) {
            $elapsed = [double](& $Clock)
            if ($tick -gt 0 -and $elapsed -ge $Seconds) { break }
            $times.Add($elapsed)
            foreach ($name in $Readers.Keys) {
                $sample = $null
                try { $sample = & $Readers[$name] $game } catch { $sample = $null }
                if ($null -eq $sample) { $sample = New-FpsDoctorUnmeasured 'reader-failed' }
                $samples[$name].Add($sample)
            }
            # Only what is left of the interval: the reads themselves take time.
            $wait = (($tick + 1) * $IntervalSeconds) - [double](& $Clock)
            if ($wait -lt 0) { $wait = [double]0 }
            & $Sleep $wait
        }
        $elapsed = [double](& $Clock)
    }

    $kept = [ordered]@{}
    foreach ($name in $samples.Keys) { $kept[$name] = [object[]]$samples[$name].ToArray() }
    [pscustomobject]@{
        Ok      = $ok
        Reason  = $reason
        Game    = $game
        Seconds = $elapsed
        Times   = [double[]]$times.ToArray()
        Samples = $kept
    }
}

Register-FpsDoctorCimClass -ClassName $script:FpsDoctorEngineClass -Properties 'Name', 'UtilizationPercentage'
Register-FpsDoctorCimClass -ClassName 'Win32_Process' -Properties 'Name', 'ProcessId'
