# The doctor's screen (unit E1 of #131). Windows PowerShell 5.1; ASCII only.
# Needs runtime/Summary.ps1 (Get-FpsStrings, Format-FpsWrapped, Format-FpsSize).
#
# Unlike the other files of runtime/doctor/, this one is part of the bundle
# itself, not of the lazily loaded Doctor module: it calls the bundle's string
# and wrap functions, which a lazy module cannot reach. It reads only the
# shapes the doctor answers (results, findings, reason codes), never the machine.
#
# Every function is pure: it returns lines of at most 80 columns and prints
# nothing. All text comes from strings/*.json by code:
#   doctor.finding.<code>   one sentence: what was measured, then what to do
#   doctor.reason.<code>    why a reading could not be taken
#   doctor.signal.<signal>  the name of a reading in the NOT MEASURED list
#   doctor.subject.<kind>   the device a finding is about
# A number is printed only from the finding's own Measured values, with
# invariant digits. A finding whose numbers are missing gets the sentence
# doctor.finding.generic: a number is never made up (C11).

$script:FpsDoctorSeverityMark = @{ critical = ' !! '; warning = ' !  '; info = ' -  ' }
# Printed at the top of the screen, so not repeated under NOT MEASURED.
$script:FpsDoctorTopSignals = 'cpu_throttle', 'frame_times'

function Get-FpsDoctorString {
    # The string of a key with its values, or '' when the key is not there.
    param($Strings, [string]$Key, [object[]]$Values = @())
    $property = $Strings.PSObject.Properties[$Key]
    if (-not $property -or -not $property.Value) { return '' }
    # A string that asks for more values than it was given is not printed half-filled.
    try { [string]::Format([Globalization.CultureInfo]::InvariantCulture, [string]$property.Value, $Values) } catch { '' }
}

function ConvertTo-FpsDoctorText {
    # A measured number as text with a fixed number of decimals and invariant
    # digits, or $null when there is no number.
    param($Value, [int]$Decimals = 0)
    if ($null -eq $Value) { return $null }
    $number = [double]0
    try { $number = [double]$Value } catch { return $null }
    if ([double]::IsNaN($number) -or [double]::IsInfinity($number)) { return $null }
    $format = '0'
    if ($Decimals -gt 0) { $format = '0.' + ('0' * $Decimals) }
    $number.ToString($format, [Globalization.CultureInfo]::InvariantCulture)
}

function Get-FpsDoctorValue {
    # One value out of a finding's Measured by a dotted path ('Latency.Median'),
    # through hashtables and objects alike; $null when any step is missing.
    param($From, [string]$Path)
    $node = $From
    foreach ($name in $Path.Split('.')) {
        if ($null -eq $node) { return $null }
        if ($node -is [Collections.IDictionary]) { $node = $node[$name] }
        elseif ($node.PSObject.Properties[$name]) { $node = $node.PSObject.Properties[$name].Value }
        else { return $null }
    }
    $node
}

function Get-FpsDoctorReasonText {
    <#
    .SYNOPSIS
      The sentence for a reason code; the general one for a code with no sentence.
    #>
    param([AllowEmptyString()][string]$Code = '', [ValidateSet('en', 'tr')][string]$Language = 'en')
    $s = Get-FpsStrings -Language $Language
    $text = ''
    if ($Code) { $text = Get-FpsDoctorString -Strings $s -Key "doctor.reason.$Code" }
    if (-not $text) { $text = [string]$s.'doctor.reason.unknown' }
    $text
}

function Get-FpsDoctorSubjectText {
    # The device or process a finding is about, as the user reads it.
    param($Entry, $Strings)
    $subject = [string]$Entry.Subject
    $code = [string]$Entry.Code
    $kind = ''
    if ('cpu_thermal', 'cpu_power_limit', 'limited_cause_unknown' -ccontains $code) { $kind = 'cpu' }
    elseif ($code -clike 'gpu_*' -or 'pcie_link_below_capability', 'display_driver_reset' -ccontains $code) { $kind = 'gpu' }
    elseif ($code -ceq 'whea_errors') { $kind = 'hardware' }
    elseif ($code -ceq 'unexpected_shutdown') { $kind = 'system' }
    elseif ($code -ceq 'memory_pressure') { $kind = 'memory' }
    elseif ($code -ceq 'dpc_high') { $kind = 'core' }
    elseif ($code -clike 'drive_*' -or $code -ceq 'disk_space_low') { $kind = 'drive' }
    elseif ($code -clike 'net_*' -and 'gateway', 'resolver' -ccontains $subject) { $kind = $subject }
    $text = ''
    if ($kind) { $text = Get-FpsDoctorString -Strings $Strings -Key "doctor.subject.$kind" -Values @($subject) }
    if (-not $text) { $text = $subject }
    if (-not $text) { $text = $code }
    $text
}

function Get-FpsDoctorFindingText {
    # The sentence of one finding from its own measured values. Each candidate
    # is a string key with the values it needs; the first one whose values are
    # all there is used, else the general sentence.
    param($Entry, $Strings, $Days)
    $m = $Entry.Measured
    $code = [string]$Entry.Code
    $n = { param([string]$Path, [int]$Decimals = 0) ConvertTo-FpsDoctorText (Get-FpsDoctorValue $m $Path) $Decimals }
    $gb = { param([string]$Path, [int]$Decimals = 1) $bytes = Get-FpsDoctorValue $m $Path; if ($null -eq $bytes) { return $null }; ConvertTo-FpsDoctorText ([double]$bytes / 1GB) $Decimals }
    $days = ConvertTo-FpsDoctorText $Days
    $candidates = @()
    switch -CaseSensitive ($code) {
        'cpu_thermal' { $candidates = @(, @($code, (& $n 'PerformanceLimit.Min'))) }
        'cpu_power_limit' { $candidates = @(, @($code, (& $n 'PlanCap'))) }
        'limited_cause_unknown' {
            $low = Get-FpsDoctorValue $m 'PerformanceLimit.Min'
            if ($null -ne $low -and $low -lt 100) { $candidates = @(, @($code, (& $n 'PerformanceLimit.Min'))) }
            else { $candidates = @(, @("$code.firmware", (& $n 'FirmwareLimitEvents'))) }
        }
        'gpu_thermal' { $candidates = @(, @($code, (& $n 'Thermal'), (& $n 'Samples'))) }
        'gpu_power_limit' { $candidates = @(, @($code, (& $n 'Power'), (& $n 'Samples'))) }
        'gpu_limited_cause_unknown' { $candidates = @(, @($code, (& $n 'Unknown'), (& $n 'Samples'))) }
        'gpu_temp_at_limit' {
            $candidates = @(@($code, (& $n 'AtLimit'), (& $n 'Samples'), (& $n 'Temperature.Max')), @("$code.plain", (& $n 'AtLimit'), (& $n 'Samples')))
        }
        'gpu_temp_near_limit' {
            $hot = $null
            if ($null -ne (Get-FpsDoctorValue $m 'Near') -and $null -ne (Get-FpsDoctorValue $m 'AtLimit')) { $hot = ConvertTo-FpsDoctorText ([double]$m['Near'] + [double]$m['AtLimit']) }
            $candidates = @(@($code, $hot, (& $n 'Samples'), (& $n 'Temperature.Max')), @("$code.plain", $hot, (& $n 'Samples')))
        }
        'gpu_vram_near_full' { $candidates = @(, @($code, (& $n 'Full'), (& $n 'Samples'), (& $gb 'UsedBytes.Median'), (& $gb 'TotalBytes'))) }
        'net_loss' { $candidates = @(, @("$code.$($Entry.Subject)", (& $n 'Lost'), (& $n 'Sent'))) }
        'net_jitter' { $candidates = @(, @($code, (& $n 'JitterMs' 1), (& $n 'Latency.Median'))) }
        'background_cpu' { $candidates = @(, @($code, (& $n 'CpuShare.Median'))) }
        'peripheral_suite' { $candidates = @(@($code, (& $n 'CpuShare.Median' 1)), @("$code.plain")) }
        'dpc_high' { $candidates = @(, @($code, (& $n 'DpcShare.Median' 1))) }
        'memory_pressure' {
            if ((Get-FpsDoctorValue $m 'NearLimit') -eq $true) { $candidates = @(, @("$code.full", (& $n 'CommitPercent.Median'))) }
            else { $candidates = @(, @("$code.paging", (& $n 'PagesInput.Median'))) }
        }
        'drive_temp_over_threshold' { $candidates = @(, @($code, (& $n 'TemperatureC'), (& $n 'ThresholdC'))) }
        'drive_wear_high' { $candidates = @(, @($code, (& $n 'WearPercent'))) }
        'pcie_link_below_capability' { $candidates = @(, @($code, (& $n 'SpeedCurrent.Min'), (& $n 'SpeedMax'), (& $n 'WidthCurrent.Min'), (& $n 'WidthMax'))) }
        'whea_errors' { $candidates = @(, @($code, (& $n 'Count'), $days, (& $n 'Uncorrected'))) }
        'display_driver_reset' { $candidates = @(, @($code, (& $n 'Count'), $days)) }
        'unexpected_shutdown' { $candidates = @(, @($code, (& $n 'Count'), $days)) }
        'disk_space_low' { $candidates = @(, @($code, (& $gb 'FreeBytes'), (& $gb 'SizeBytes' 0))) }
    }
    $text = ''
    foreach ($candidate in $candidates) {
        $values = @($candidate | Select-Object -Skip 1)
        if (@($values | Where-Object { $null -eq $_ }).Count -gt 0) { continue }
        $text = Get-FpsDoctorString -Strings $Strings -Key "doctor.finding.$($candidate[0])" -Values $values
        if ($text) { break }
    }
    if (-not $text) { return [string]$Strings.'doctor.finding.generic' }
    if ($code -ceq 'memory_pressure') {
        # Who holds the most, when that was read, then what to do.
        $holder = [string]$Entry.Subject
        $held = & $gb 'PrivateBytes.Median'
        if ($holder -and $null -ne $held) { $text = "$text $(Get-FpsDoctorString -Strings $Strings -Key 'doctor.finding.memory_pressure.holder' -Values @($holder, $held))" }
        $text = "$text $($Strings.'doctor.finding.memory_pressure.do')"
    }
    $text
}

function Format-FpsDoctorFinding {
    <#
    .SYNOPSIS
      One finding: ' !  <device>: <what was measured, what to do>'. Pure.
    .DESCRIPTION
      -Entry is one entry of Get-FpsDoctorFindings. The sign in front is the
      severity (!! critical, ! warning, - a note). A finding that carries a
      manual step gets it on the lines under it. -Days is the length of the
      event window, for the findings that count events.
    #>
    param([Parameter(Mandatory)]$Entry, $Days, [ValidateSet('en', 'tr')][string]$Language = 'en')
    $s = Get-FpsStrings -Language $Language
    $mark = $script:FpsDoctorSeverityMark[[string]$Entry.Severity]
    if (-not $mark) { $mark = $script:FpsDoctorSeverityMark['warning'] }
    $subject = Get-FpsDoctorSubjectText -Entry $Entry -Strings $s
    Format-FpsWrapped -Text "${subject}: $(Get-FpsDoctorFindingText -Entry $Entry -Strings $s -Days $Days)" -Prefix $mark
    if ($Entry.Manual) {
        $manual = Get-FpsDoctorString -Strings $s -Key "doctor.manual.$($Entry.Manual)"
        if ($manual) { Format-FpsWrapped -Text $manual -Prefix (' ' * $mark.Length) }
    }
}

function Format-FpsDoctorReport {
    <#
    .SYNOPSIS
      The findings screen of one doctor run. Pure: returns lines.
    .DESCRIPTION
      Top: the game and the measured length, exactly one processor verdict
      line, the frame times (or why there are none) and the answer time of
      each network target that answered. Then FOUND, gravest first, and NOT
      MEASURED, each reading with its reason.
    .PARAMETER Run
      The Invoke-FpsDoctorSampling answer (Game, Seconds).
    .PARAMETER Findings
      The Get-FpsDoctorFindings list.
    .PARAMETER Unmeasured
      The Get-FpsDoctorUnmeasured list.
    #>
    param(
        [Parameter(Mandatory)]$Run,
        [AllowNull()][AllowEmptyCollection()][object[]]$Results = @(),
        [AllowNull()][AllowEmptyCollection()][object[]]$Findings = @(),
        [AllowNull()][AllowEmptyCollection()][object[]]$Unmeasured = @(),
        $Days,
        [ValidateSet('en', 'tr')][string]$Language = 'en'
    )
    $s = Get-FpsStrings -Language $Language
    $bySignal = @{}
    foreach ($result in @($Results)) { if ($null -ne $result) { $bySignal[[string]$result.Signal] = $result } }
    $found = @($Findings | Where-Object { $null -ne $_ })
    $missing = @($Unmeasured | Where-Object { $null -ne $_ -and $script:FpsDoctorTopSignals -cnotcontains [string]$_.Signal })

    ''
    [string]$s.'doctor.heading'
    $seconds = ConvertTo-FpsDoctorText $Run.Seconds
    $name = [string]$Run.Game.Name
    if ($name) { Format-FpsWrapped -Text (Get-FpsDoctorString -Strings $s -Key 'doctor.game' -Values @($name, $seconds)) }
    else { Format-FpsWrapped -Text (Get-FpsDoctorString -Strings $s -Key 'doctor.gameUnnamed' -Values @((ConvertTo-FpsDoctorText $Run.Game.ProcessId), $seconds)) }

    # Exactly one processor line, whatever was or was not read.
    $cpu = $bySignal['cpu_throttle']
    $verdict = 'unmeasured'
    $reason = 'no-samples'
    if ($null -ne $cpu) { $verdict = [string]$cpu.Verdict; $reason = [string]$cpu.Reason }
    $line = Get-FpsDoctorString -Strings $s -Key "doctor.verdict.cpu.$verdict" -Values @((Get-FpsDoctorReasonText -Code $reason -Language $Language))
    if (-not $line) { $line = Get-FpsDoctorString -Strings $s -Key 'doctor.verdict.cpu.unmeasured' -Values @((Get-FpsDoctorReasonText -Code '' -Language $Language)) }
    Format-FpsWrapped -Text $line

    $frames = $bySignal['frame_times']
    if ($null -ne $frames) {
        $stats = Get-FpsDoctorValue $frames.Measured 'FrameTimeMs'
        if ([string]$frames.Verdict -ceq 'measured' -and $null -ne $stats) {
            Format-FpsWrapped -Text (Get-FpsDoctorString -Strings $s -Key 'doctor.frames.measured' -Values @((ConvertTo-FpsDoctorText $stats.Count), (ConvertTo-FpsDoctorText $stats.Median 1), (ConvertTo-FpsDoctorText $stats.P99 1)))
        }
        else {
            Format-FpsWrapped -Text (Get-FpsDoctorString -Strings $s -Key 'doctor.frames.unmeasured' -Values @((Get-FpsDoctorReasonText -Code ([string]$frames.Reason) -Language $Language)))
        }
    }
    foreach ($target in 'gateway', 'resolver') {
        $network = $bySignal["network_$target"]
        if ($null -eq $network -or [string]$network.Verdict -ceq 'unmeasured') { continue }
        $typical = ConvertTo-FpsDoctorText (Get-FpsDoctorValue $network.Measured 'Latency.Median')
        $lost = ConvertTo-FpsDoctorText (Get-FpsDoctorValue $network.Measured 'Lost')
        $sent = ConvertTo-FpsDoctorText (Get-FpsDoctorValue $network.Measured 'Sent')
        if ($null -eq $typical -or $null -eq $lost -or $null -eq $sent) { continue }
        Format-FpsWrapped -Text (Get-FpsDoctorString -Strings $s -Key 'doctor.network.measured' -Values @([string]$s."doctor.subject.$target", $typical, $lost, $sent))
    }

    ''
    Get-FpsDoctorString -Strings $s -Key 'doctor.foundHeading' -Values @($found.Count)
    if ($found.Count -eq 0) { Format-FpsWrapped -Text $s.'doctor.foundNone' }
    foreach ($entry in $found) { Format-FpsDoctorFinding -Entry $entry -Days $Days -Language $Language }

    if ($missing.Count -gt 0) {
        ''
        Get-FpsDoctorString -Strings $s -Key 'doctor.unmeasuredHeading' -Values @($missing.Count)
        foreach ($entry in $missing) {
            $label = Get-FpsDoctorString -Strings $s -Key "doctor.signal.$($entry.Signal)" -Values @([string]$entry.Subject)
            if (-not $label) { $label = [string]$entry.Signal }
            Format-FpsWrapped -Text "${label}: $(Get-FpsDoctorReasonText -Code ([string]$entry.Reason) -Language $Language)" -Prefix $script:FpsDoctorSeverityMark['info']
        }
    }
}

function Format-FpsDoctorComparison {
    <#
    .SYNOPSIS
      The before-and-after block (decision D-41) from Compare-FpsFrameTimes'
      answer. Pure: returns lines.
    .DESCRIPTION
      One sentence pair for the typical frame and one for the slowest 1 in
      100: the two measured numbers, then whether the difference is larger
      than the measurement itself varies. A comparison that is not Ok is one
      sentence and no number.
    #>
    param($Comparison, [ValidateSet('en', 'tr')][string]$Language = 'en')
    $s = Get-FpsStrings -Language $Language
    ''
    [string]$s.'doctor.compare.heading'
    if ($null -eq $Comparison -or $Comparison.Ok -ne $true) { Format-FpsWrapped -Text ([string]$s.'doctor.compare.none'); return }
    foreach ($pair in @(@('Median', 'doctor.compare.typical'), @('P99', 'doctor.compare.slowest'))) {
        $metric = $Comparison.Metrics[$pair[0]]
        if ($null -eq $metric) { continue }
        $numbers = Get-FpsDoctorString -Strings $s -Key $pair[1] -Values @((ConvertTo-FpsDoctorText $metric.Before 1), (ConvertTo-FpsDoctorText $metric.After 1))
        $key = @{ faster = 'doctor.compare.faster'; slower = 'doctor.compare.slower'; same = 'doctor.compare.same' }[[string]$metric.Verdict]
        $verdict = Get-FpsDoctorString -Strings $s -Key ([string]$key) -Values @((ConvertTo-FpsDoctorText $metric.Noise 1))
        Format-FpsWrapped -Text ($numbers + ' ' + $verdict)
    }
    Format-FpsWrapped -Text ([string]$s.'doctor.compare.note')
}

function Format-FpsDoctorLine {
    # One plain doctor sentence by its key, wrapped. Pure.
    param([Parameter(Mandatory)][string]$Key, [object[]]$Values = @(), [ValidateSet('en', 'tr')][string]$Language = 'en')
    Format-FpsWrapped -Text (Get-FpsDoctorString -Strings (Get-FpsStrings -Language $Language) -Key $Key -Values $Values)
}

function Format-FpsDoctorQuestion {
    # An empty line, then a question whose last line goes to Read-Host (which
    # adds a colon and a space, so 78 columns).
    param([AllowEmptyString()][string]$Text)
    if (-not $Text) { return }
    ''
    Format-FpsWrapped -Text $Text -Width 78
}

function Format-FpsDoctorConsent {
    <#
    .SYNOPSIS
      The question before the PresentMon download: its version and size, that
      it is deleted afterwards, and the word that agrees. Pure.
    #>
    param([Parameter(Mandatory)]$Pin, [ValidateSet('en', 'tr')][string]$Language = 'en')
    $s = Get-FpsStrings -Language $Language
    $size = Format-FpsSize -Bytes ([long]$Pin.Bytes) -Language $Language
    Format-FpsDoctorQuestion -Text (Get-FpsDoctorString -Strings $s -Key 'doctor.presentmon.consent' -Values @([string]$Pin.Version, $size, [string]$s.'main.advancedWord'))
}

function Format-FpsDoctorProgress {
    # The line that counts the seconds of the measurement. Pure.
    param([Parameter(Mandatory)][int]$Elapsed, [Parameter(Mandatory)][int]$Total, [ValidateSet('en', 'tr')][string]$Language = 'en')
    Format-FpsDoctorLine -Key 'doctor.progress' -Values @($Elapsed, $Total) -Language $Language
}

function Format-FpsDoctorFixPrompt {
    # The question before one fix: the setting by its name, and the word. Pure.
    param([Parameter(Mandatory)][string]$Name, [ValidateSet('en', 'tr')][string]$Language = 'en')
    $s = Get-FpsStrings -Language $Language
    Format-FpsDoctorQuestion -Text (Get-FpsDoctorString -Strings $s -Key 'doctor.fix.prompt' -Values @($Name, [string]$s.'main.advancedWord'))
}

function Format-FpsDoctorRepairPrompt {
    # The question before one repair, asked on its own (decision D-13). No
    # lines for a repair without a question: it is then never offered. Pure.
    param([Parameter(Mandatory)][string]$Code, [ValidateSet('en', 'tr')][string]$Language = 'en')
    $s = Get-FpsStrings -Language $Language
    Format-FpsDoctorQuestion -Text (Get-FpsDoctorString -Strings $s -Key "doctor.repair.$Code.prompt" -Values @([string]$s.'main.advancedWord'))
}

function Format-FpsDoctorRepairStep {
    # The line printed before a repair step starts. Pure.
    param([Parameter(Mandatory)][string]$Step, [ValidateSet('en', 'tr')][string]$Language = 'en')
    Format-FpsDoctorLine -Key "doctor.repair.step.$Step" -Language $Language
}

function Format-FpsDoctorRepairResult {
    # One line per finished repair step, from its exit code. Pure.
    param([AllowNull()][AllowEmptyCollection()][object[]]$Steps = @(), [ValidateSet('en', 'tr')][string]$Language = 'en')
    foreach ($step in @($Steps)) {
        if ($null -eq $step) { continue }
        if ($step.Ok -eq $true) { Format-FpsDoctorLine -Key 'doctor.repair.ok' -Language $Language }
        else { Format-FpsDoctorLine -Key 'doctor.repair.failed' -Values @($step.ExitCode) -Language $Language }
    }
}
