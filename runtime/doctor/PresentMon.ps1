# Frame times through PresentMon (unit P1 of #131, decision D-36).
# Windows PowerShell 5.1; ASCII only. Needs runtime/doctor/Sampler.ps1.
#
# This is the one file of the runtime that downloads a program and runs it,
# and the one doctor file that writes: D-36 allows exactly this, and the gate's
# FS1 rule exempts this file by name. Nothing else here or elsewhere may.
#
# What happens, in order, and what each step refuses:
#   1. The caller's -Confirm block asks the user. Anything but $true: nothing
#      is downloaded ("declined"). It is asked on every call; no answer is kept.
#   2. One pinned release is downloaded into a new folder under the temp
#      folder. The pin is the version, the address, the byte count and the
#      SHA-256 below; a file with another size or hash is never started.
#   3. PresentMon runs for the asked number of seconds on the game's process
#      id, under an ETW session name of this tool's own, writing CSV to its
#      standard output. No capture file exists. A run that outlives its
#      timeout is ended: only the process this file started.
#   4. In "finally", whatever happened (a refusal, an error, Ctrl+C): the
#      session of this tool's own name is stopped and the folder is removed.
#
# The CSV is read by column name. Column names are fixed English words in
# every PresentMon build; numbers use a point and are parsed with the
# invariant culture. Every frame time is kept: the percentiles are read from
# the list, and the list is in the result (C11).
#
# Pin source: the asset of release v2.5.1 at
# github.com/GameTechDev/PresentMon, downloaded on 2026-12-02; byte count and
# SHA-256 computed over those bytes. 2.5.0 was withdrawn and is never pinned.
# The flags used below are all present in that binary. To move the pin, change
# the four values together and run the PresentMon tests.

$script:FpsPresentMonPin = @{
    Version = '2.5.1'
    Url     = 'https://github.com/GameTechDev/PresentMon/releases/download/v2.5.1/PresentMon-2.5.1-x64.exe'
    Bytes   = 956768
    Sha256  = '9bec3083069f58f911e6a512f4806db51a27bd096103087bc1d05ef54c80a191'
}
# The ETW session of this tool. PresentMon's own default name is the one a
# user's own copy runs under; stopping that would end somebody else's capture.
$script:FpsPresentMonSession = 'fpstune-doctor'
# The frame time column, by build: 2.x default, 2.x with the older metric
# names, 1.x. The first one the header has is read.
$script:FpsPresentMonFrameColumns = 'FrameTime', 'MsBetweenPresents', 'msBetweenPresents'
# Fewer frames than this cannot carry a 99th percentile.
$script:FpsPresentMonMinFrames = 100
# How long past the capture length the process may take to end on its own.
$script:FpsPresentMonGraceSeconds = 30

function Test-FpsPresentMonPin {
    # True when a pin is complete and well formed. A pin that is not is never used.
    param($Pin)
    if ($null -eq $Pin) { return $false }
    if ([string]$Pin.Version -cnotmatch '^\d+\.\d+\.\d+$' -or [string]$Pin.Version -ceq '2.5.0') { return $false }
    if ([string]$Pin.Url -cnotmatch '^https://') { return $false }
    if ([string]$Pin.Sha256 -cnotmatch '^[0-9A-Fa-f]{64}$') { return $false }
    $bytes = [long]0
    if (-not [long]::TryParse([string]$Pin.Bytes, [ref]$bytes) -or $bytes -le 0) { return $false }
    $true
}

function Get-FpsPresentMonArguments {
    # The command line of one capture: this process, this long, CSV to
    # standard output, under this tool's own session name. Pure.
    param([Parameter(Mandatory)][int]$ProcessId, [Parameter(Mandatory)][int]$Seconds)
    [string[]]@(
        '--process_id', [string]$ProcessId
        '--output_stdout'
        '--no_console_stats'
        '--session_name', $script:FpsPresentMonSession
        '--stop_existing_session'
        '--timed', [string]$Seconds
        '--terminate_after_timed'
        '--terminate_on_proc_exit'
    )
}

function ConvertFrom-FpsPresentMonCsv {
    <#
    .SYNOPSIS
      The frame times of one process from PresentMon's CSV text. Pure.
    .DESCRIPTION
      Answer: Ok, Reason (no-header, no-frame-column), Column (the one read),
      FrameTimesMs (every frame, in order), Skipped (rows that were not a frame
      of this process or held no number). Lines before the header (a warning
      the program printed) are passed over.
    #>
    param([AllowNull()][string]$Text, [int]$ProcessId = -1)
    $empty = [double[]]@()
    $lines = @(([string]$Text) -split "`n" | ForEach-Object { $_.TrimEnd("`r") })
    $header = $null
    $start = -1
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $fields = @($lines[$i].Split(','))
        if ($fields -ccontains 'Application' -and $fields -ccontains 'ProcessID') { $header = $fields; $start = $i + 1; break }
    }
    if ($null -eq $header) { return [pscustomobject]@{ Ok = $false; Reason = 'no-header'; Column = ''; FrameTimesMs = $empty; Skipped = 0 } }
    $column = ''
    foreach ($name in $script:FpsPresentMonFrameColumns) { if ($header -ccontains $name) { $column = $name; break } }
    if ($column.Length -eq 0) { return [pscustomobject]@{ Ok = $false; Reason = 'no-frame-column'; Column = ''; FrameTimesMs = $empty; Skipped = 0 } }
    $frameIndex = [Array]::IndexOf($header, $column)
    $idIndex = [Array]::IndexOf($header, 'ProcessID')
    $wanted = [string]$ProcessId
    $times = New-Object 'Collections.Generic.List[double]'
    $skipped = 0
    $style = [Globalization.NumberStyles]::Float
    $invariant = [Globalization.CultureInfo]::InvariantCulture
    for ($i = $start; $i -lt $lines.Count; $i++) {
        if ($lines[$i].Length -eq 0) { continue }
        $fields = $lines[$i].Split(',')
        if ($fields.Length -ne $header.Count) { $skipped++; continue }
        if ($ProcessId -ge 0 -and $fields[$idIndex].Trim() -cne $wanted) { $skipped++; continue }
        $value = [double]0
        if (-not [double]::TryParse($fields[$frameIndex].Trim(), $style, $invariant, [ref]$value)) { $skipped++; continue }
        if ([double]::IsNaN($value) -or [double]::IsInfinity($value) -or $value -le 0) { $skipped++; continue }
        $times.Add($value)
    }
    [pscustomobject]@{ Ok = $true; Reason = ''; Column = $column; FrameTimesMs = [double[]]$times.ToArray(); Skipped = $skipped }
}

function Get-FpsFrameTimeVerdict {
    <#
    .SYNOPSIS
      The frame-time result from a parsed capture. Pure.
    .DESCRIPTION
      Verdict 'measured' with Measured.FrameTimeMs (Count, Min, Max, Median,
      P95, P99) and every frame time in Samples; or 'unmeasured' with the
      capture's reason, or too-few-frames.
    #>
    param($Capture)
    if ($null -eq $Capture -or $Capture.Ok -ne $true) {
        $reason = 'no-samples'
        if ($null -ne $Capture -and $Capture.Reason) { $reason = [string]$Capture.Reason }
        return New-FpsDoctorResult -Signal 'frame_times' -Verdict 'unmeasured' -Reason $reason
    }
    $times = [object[]]@($Capture.FrameTimesMs)
    $measured = @{ Frames = $times.Count; Skipped = $Capture.Skipped; Column = [string]$Capture.Column; FrameTimeMs = (Get-FpsDoctorStats -Values $times) }
    if ($times.Count -lt $script:FpsPresentMonMinFrames) {
        return New-FpsDoctorResult -Signal 'frame_times' -Verdict 'unmeasured' -Reason 'too-few-frames' -Measured $measured -Samples $times
    }
    New-FpsDoctorResult -Signal 'frame_times' -Verdict 'measured' -Measured $measured -Samples $times
}

function Test-FpsPresentMonFile {
    # '' when the file at -Path is the pinned one; else size-mismatch or hash-mismatch.
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)]$Pin)
    try {
        $item = Get-Item -LiteralPath $Path -ErrorAction Stop
        if ([long]$item.Length -ne [long]$Pin.Bytes) { return 'size-mismatch' }
        $hash = [string](Get-FileHash -LiteralPath $Path -Algorithm SHA256 -ErrorAction Stop).Hash
    }
    catch { return 'hash-mismatch' }
    if (-not [string]::Equals($hash, [string]$Pin.Sha256, [StringComparison]::OrdinalIgnoreCase)) { return 'hash-mismatch' }
    ''
}

function Save-FpsPresentMon {
    # Downloads -Url to -Path. Throws when it cannot.
    param([Parameter(Mandatory)][string]$Url, [Parameter(Mandatory)][string]$Path)
    $previous = $ProgressPreference
    $ProgressPreference = 'SilentlyContinue'
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        Invoke-WebRequest -Uri $Url -OutFile $Path -UseBasicParsing -ErrorAction Stop
    }
    finally { $ProgressPreference = $previous }
}

function Start-FpsPresentMonCapture {
    # Runs the downloaded program and waits for it: ExitCode, TimedOut, Output
    # (its standard output). A run past the timeout is ended; only the process
    # started here is touched.
    param([Parameter(Mandatory)][string]$ExePath, [Parameter(Mandatory)][string[]]$Arguments, [Parameter(Mandatory)][int]$TimeoutSeconds)
    $info = New-Object Diagnostics.ProcessStartInfo
    $info.FileName = $ExePath
    $info.Arguments = ($Arguments -join ' ')
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $process = New-Object Diagnostics.Process
    $process.StartInfo = $info
    try {
        [void]$process.Start()
        $output = $process.StandardOutput.ReadToEndAsync()
        $errors = $process.StandardError.ReadToEndAsync()
        $timedOut = -not $process.WaitForExit($TimeoutSeconds * 1000)
        if ($timedOut) {
            try { $process.Kill() } catch { $timedOut = $true }
            [void]$process.WaitForExit(5000)
        }
        $text = ''
        if ($output.Wait(5000)) { $text = [string]$output.Result }
        [void]$errors.Wait(1000)
        $code = -1
        if ($process.HasExited) { $code = [int]$process.ExitCode }
        [pscustomobject]@{ ExitCode = $code; TimedOut = $timedOut; Output = $text }
    }
    finally {
        # Reached on Ctrl+C too: the program must not outlive the doctor.
        try { if (-not $process.HasExited) { $process.Kill(); [void]$process.WaitForExit(5000) } } catch { $timedOut = $true }
        $process.Dispose()
    }
}

function Stop-FpsPresentMonSession {
    # Stops the ETW session of this tool's own name, if one is left. Never
    # throws, and never takes another name.
    $name = $script:FpsPresentMonSession
    try {
        if (Get-Command -Name 'Stop-EtwTraceSession' -ErrorAction SilentlyContinue) {
            Stop-EtwTraceSession -Name $name -ErrorAction Stop | Out-Null
            return
        }
        $logman = Join-Path (Join-Path $env:SystemRoot 'System32') 'logman.exe'
        if (Test-Path -LiteralPath $logman -PathType Leaf) { & $logman stop $name -ets | Out-Null }
    }
    catch { $name = '' }
}

function Invoke-FpsDoctorPresentMon {
    <#
    .SYNOPSIS
      Measures the game's frame times with the pinned PresentMon, after the
      user agreed. Answers the frame_times result; never throws.
    .DESCRIPTION
      -Confirm is called with the pin (Version, Url, Bytes) and must answer
      $true for anything to be downloaded. Unmeasured reasons: no-game,
      pin-invalid, declined, temp-failed, download-failed, size-mismatch,
      hash-mismatch, run-failed, timeout, no-header, no-frame-column,
      too-few-frames. Measured.TempRemoved says whether the temp folder is gone.
      -Download, -Run and -StopSession exist so a test needs no network, no
      program and no ETW session.
    #>
    param(
        [Parameter(Mandatory)][int]$ProcessId,
        [Parameter(Mandatory)][scriptblock]$Confirm,
        [int]$Seconds = 60,
        $Pin = $script:FpsPresentMonPin,
        [string]$TempRoot = [IO.Path]::GetTempPath(),
        [scriptblock]$Download = { param($Url, $Path) Save-FpsPresentMon -Url $Url -Path $Path },
        [scriptblock]$Run = { param($ExePath, $Arguments, $TimeoutSeconds) Start-FpsPresentMonCapture -ExePath $ExePath -Arguments $Arguments -TimeoutSeconds $TimeoutSeconds },
        [scriptblock]$StopSession = { Stop-FpsPresentMonSession }
    )
    $refuse = { param($Reason) New-FpsDoctorResult -Signal 'frame_times' -Verdict 'unmeasured' -Reason $Reason }
    if ($ProcessId -le 0) { return (& $refuse 'no-game') }
    if (-not (Test-FpsPresentMonPin $Pin)) { return (& $refuse 'pin-invalid') }
    $agreed = $false
    try { $agreed = ((& $Confirm $Pin) -eq $true) } catch { $agreed = $false }
    if (-not $agreed) { return (& $refuse 'declined') }

    $folder = Join-Path $TempRoot ('fpstune-presentmon-' + [guid]::NewGuid().ToString('N'))
    $result = $null
    try {
        try { $null = New-Item -ItemType Directory -Path $folder -ErrorAction Stop } catch { $result = & $refuse 'temp-failed' }
        $exe = Join-Path $folder 'PresentMon.exe'
        if ($null -eq $result) {
            try { $null = & $Download ([string]$Pin.Url) $exe } catch { $result = & $refuse 'download-failed' }
        }
        if ($null -eq $result) {
            $mismatch = Test-FpsPresentMonFile -Path $exe -Pin $Pin
            if ($mismatch) { $result = & $refuse $mismatch }
        }
        if ($null -eq $result) {
            $ended = $null
            try { $ended = & $Run $exe (Get-FpsPresentMonArguments -ProcessId $ProcessId -Seconds $Seconds) ($Seconds + $script:FpsPresentMonGraceSeconds) } catch { $ended = $null }
            if ($null -eq $ended) { $result = & $refuse 'run-failed' }
            elseif ($ended.TimedOut -eq $true) { $result = & $refuse 'timeout' }
            elseif ([int]$ended.ExitCode -ne 0) { $result = & $refuse 'run-failed' }
            else { $result = Get-FpsFrameTimeVerdict -Capture (ConvertFrom-FpsPresentMonCsv -Text ([string]$ended.Output) -ProcessId $ProcessId) }
        }
    }
    finally {
        try { $null = & $StopSession } catch { $agreed = $false }
        if (Test-Path -LiteralPath $folder) { Remove-Item -LiteralPath $folder -Recurse -Force -ErrorAction SilentlyContinue }
    }
    if ($null -eq $result) { $result = & $refuse 'run-failed' }
    $result.Measured['TempRemoved'] = (-not (Test-Path -LiteralPath $folder))
    $result.Measured['Version'] = [string]$Pin.Version
    $result
}

function Get-FpsPresentMonPin {
    # A copy of the pinned release, so the flow can ask for the download
    # before the run starts.
    $script:FpsPresentMonPin.Clone()
}
