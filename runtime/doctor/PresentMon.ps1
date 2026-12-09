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
#   2. One pinned release is downloaded into a new folder. The pin is the
#      version, the address, the byte count and the SHA-256 below; a file with
#      another size or hash is never started.
#      The doctor runs elevated, and the folder is where a file is verified
#      and then started, so code of the same account that is NOT elevated must
#      not be able to reach it (a DLL beside the program, or another file in
#      its place between the hash check and the start):
#        - it is made under the Windows temp folder, not the user's: there a
#          user may add entries but cannot rename or delete another's;
#        - its name carries 128 random bits, and a path that already exists
#          is refused, never reused and never removed;
#        - the call that creates it gives it its owner (Administrators) and a
#          protected ACL of Administrators and SYSTEM only, by well-known SID,
#          so it never exists with an inherited ACL; the ACL is read back and
#          anything else is refused;
#        - the verified file is held open, shared for reading only, from
#          before the hash check until the program has ended.
#   3. PresentMon runs for the asked number of seconds on the game's process
#      id, under an ETW session name of this tool's own, writing CSV to its
#      standard output. No capture file exists. A run that outlives its
#      timeout is ended: only the process this file started.
#   4. In "finally", whatever happened (a refusal, an error, Ctrl+C): the
#      session of this tool's own name is stopped and the folder this run made
#      is removed, entry by entry: a link in it is removed as a link and what
#      it points at is never entered.
#
# The CSV is read by column name. Column names are fixed English words in
# every PresentMon build; numbers use a point and are parsed with the
# invariant culture. Every frame time is kept: the percentiles are read from
# the list, and the list is in the result (C11).
#
# Pin source: the asset of release v2.6.1 at
# github.com/GameTechDev/PresentMon, downloaded on 2026-12-09; byte count and
# SHA-256 computed over those bytes and equal to the release's own digest.
# 2.5.0 was withdrawn and is never pinned. The flags used below are all in
# that release's PresentMon/CommandLine.cpp. To move the pin, change
# the four values together and run the PresentMon tests.

$script:FpsPresentMonPin = @{
    Version = '2.6.1'
    Url     = 'https://github.com/GameTechDev/PresentMon/releases/download/v2.6.1/PresentMon-2.6.1-x64.exe'
    Bytes   = 980320
    Sha256  = '809c339627136cb618b1c702a330045614d90bed42a9a4c74f0d817d8142845a'
}
# The ETW session of this tool. PresentMon's own default name is the one a
# user's own copy runs under; stopping that would end somebody else's capture.
$script:FpsPresentMonSession = 'fpstune-doctor'
# The frame time column, by build: 2.x default, 2.x with the older metric
# names, 1.x. The first one the header has is read.
$script:FpsPresentMonFrameColumns = 'FrameTime', 'MsBetweenPresents', 'msBetweenPresents'
# Fewer frames than this cannot carry a 99th percentile.
$script:FpsPresentMonMinFrames = 100
# A comparison (decision D-41) cuts each capture into this many equal lengths
# of time; a part with fewer frames than the minimum is not compared.
$script:FpsFrameCompareParts = 3
# How long past the capture length the process may take to end on its own.
$script:FpsPresentMonGraceSeconds = 30
# Who may enter the folder the program is started in: Administrators and
# SYSTEM, by SID. A group's name is translated; its SID is not.
$script:FpsPresentMonFolderSids = 'S-1-5-32-544', 'S-1-5-18'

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

function Get-FpsFrameParts {
    # Count, Median and P99 of each of -Parts equal lengths of time of one
    # capture, in order; nothing when any part holds too few frames. Pure.
    param([AllowNull()][AllowEmptyCollection()][object[]]$FrameTimesMs, [int]$Parts = $script:FpsFrameCompareParts)
    $times = New-Object 'Collections.Generic.List[double]'
    $total = [double]0
    foreach ($value in @($FrameTimesMs)) {
        $number = ConvertTo-FpsDoctorNumber $value
        if ($null -ne $number -and $number -gt 0) { $times.Add($number); $total += $number }
    }
    if ($times.Count -eq 0) { return }
    $buckets = @(for ($i = 0; $i -lt $Parts; $i++) { , (New-Object 'Collections.Generic.List[object]') })
    $elapsed = [double]0
    foreach ($time in $times) {
        $index = [int][Math]::Floor($Parts * $elapsed / $total)
        if ($index -ge $Parts) { $index = $Parts - 1 }
        $buckets[$index].Add($time)
        $elapsed += $time
    }
    foreach ($bucket in $buckets) { if ($bucket.Count -lt $script:FpsPresentMonMinFrames) { return } }
    foreach ($bucket in $buckets) { Get-FpsDoctorStats -Values $bucket.ToArray() }
}

function Compare-FpsFrameTimes {
    <#
    .SYNOPSIS
      Two captures of the same game compared, with the noise of the
      measurement itself (decision D-41). Pure.
    .DESCRIPTION
      Each capture is cut into equal lengths of time. For the typical frame
      (Median) and the slowest 1 in 100 (P99): Before and After are the mean
      of the parts, Noise is the larger spread between the parts of either
      capture, and Verdict is 'faster' or 'slower' only when the difference
      is larger than that noise; else 'same'. Ok is false with Reason
      too-few-frames when a part of either capture holds too few frames.
    #>
    param([AllowNull()][AllowEmptyCollection()][object[]]$Before, [AllowNull()][AllowEmptyCollection()][object[]]$After)
    $partsBefore = @(Get-FpsFrameParts -FrameTimesMs $Before)
    $partsAfter = @(Get-FpsFrameParts -FrameTimesMs $After)
    if ($partsBefore.Count -eq 0 -or $partsAfter.Count -eq 0) { return [pscustomobject]@{ Ok = $false; Reason = 'too-few-frames'; Metrics = @{} } }
    $metrics = @{}
    foreach ($name in 'Median', 'P99') {
        $side = foreach ($parts in @($partsBefore, $partsAfter)) {
            $sum = [double]0; $low = [double]::MaxValue; $high = [double]::MinValue
            foreach ($part in $parts) {
                $value = [double]$part.$name
                $sum += $value
                if ($value -lt $low) { $low = $value }
                if ($value -gt $high) { $high = $value }
            }
            [pscustomobject]@{ Mean = $sum / $parts.Count; Spread = $high - $low }
        }
        $noise = [Math]::Max($side[0].Spread, $side[1].Spread)
        $delta = $side[1].Mean - $side[0].Mean
        $verdict = 'same'
        if ([Math]::Abs($delta) -gt $noise) { if ($delta -lt 0) { $verdict = 'faster' } else { $verdict = 'slower' } }
        $metrics[$name] = [pscustomobject]@{ Before = $side[0].Mean; After = $side[1].Mean; Delta = $delta; Noise = $noise; Verdict = $verdict }
    }
    [pscustomobject]@{ Ok = $true; Reason = ''; Metrics = $metrics }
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

function Get-FpsPresentMonTempRoot {
    # <Windows>\Temp, or '' when Windows names no such folder. Not the user's
    # temp folder: the user owns that one and can rename or replace anything
    # in it, whatever ACL the entry itself carries.
    $windows = [Environment]::GetFolderPath([Environment+SpecialFolder]::Windows)
    if (-not $windows) { return '' }
    Join-Path $windows 'Temp'
}

function New-FpsPresentMonFolderName {
    # A name nobody can know before the folder exists: 128 bits from the
    # system's cryptographic generator, as hex.
    $bytes = New-Object byte[] 16
    $generator = [Security.Cryptography.RandomNumberGenerator]::Create()
    try { $generator.GetBytes($bytes) } finally { $generator.Dispose() }
    'fpstune-presentmon-' + [BitConverter]::ToString($bytes).Replace('-', '')
}

function Test-FpsPresentMonFolderAcl {
    # True when a folder's security is the one New-FpsPresentMonFolder asks
    # for: owned by Administrators or SYSTEM, nothing inherited, and no entry
    # for anybody else. SIDs as text. Pure.
    param([AllowEmptyString()][string]$Owner, [bool]$Protected, [AllowEmptyCollection()][string[]]$Sids = @())
    if (-not $Protected) { return $false }
    if ($script:FpsPresentMonFolderSids -cnotcontains $Owner) { return $false }
    if (@($Sids).Count -eq 0) { return $false }
    foreach ($sid in $Sids) { if ($script:FpsPresentMonFolderSids -cnotcontains $sid) { return $false } }
    $true
}

function New-FpsPresentMonFolder {
    <#
    .SYNOPSIS
      Makes -Path as a folder only Administrators and SYSTEM may enter. Throws
      when it cannot, and then removes nothing.
    .DESCRIPTION
      Owner and ACL are handed to the call that creates the folder, so it
      never exists with the ACL of its parent. That call does not fail for a
      folder that is already there, so the security is read back: a folder
      somebody else made first has another owner and is refused.
      Windows PowerShell 5.1 as an administrator only (the .NET Framework call).
    #>
    param([Parameter(Mandatory)][string]$Path)
    $security = New-Object Security.AccessControl.DirectorySecurity
    $security.SetAccessRuleProtection($true, $false)
    $inherit = [Security.AccessControl.InheritanceFlags]'ContainerInherit, ObjectInherit'
    foreach ($kind in [Security.Principal.WellKnownSidType]::BuiltinAdministratorsSid, [Security.Principal.WellKnownSidType]::LocalSystemSid) {
        $sid = New-Object Security.Principal.SecurityIdentifier($kind, $null)
        if ($kind -eq [Security.Principal.WellKnownSidType]::BuiltinAdministratorsSid) { $security.SetOwner($sid) }
        $rule = New-Object Security.AccessControl.FileSystemAccessRule($sid, [Security.AccessControl.FileSystemRights]::FullControl, $inherit, [Security.AccessControl.PropagationFlags]::None, [Security.AccessControl.AccessControlType]::Allow)
        $security.AddAccessRule($rule)
    }
    [void][IO.Directory]::CreateDirectory($Path, $security)

    $made = New-Object IO.DirectoryInfo($Path)
    if (($made.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'The folder is a link.' }
    $found = $made.GetAccessControl()
    $owner = [string]$found.GetOwner([Security.Principal.SecurityIdentifier]).Value
    $sids = [string[]]@($found.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier]) | ForEach-Object { [string]$_.IdentityReference.Value })
    if (-not (Test-FpsPresentMonFolderAcl -Owner $owner -Protected ([bool]$found.AreAccessRulesProtected) -Sids $sids)) { throw 'The folder does not carry the security it was made with.' }
    if (@($made.GetFileSystemInfos()).Count -ne 0) { throw 'The folder is not empty.' }
}

function Remove-FpsPresentMonFolder {
    # Removes the folder and what is in it without entering a link: a link (a
    # junction, a symbolic link), in it or in its place, is removed as the
    # link it is, and what it points at is left alone. Never the recursive
    # delete of a cmdlet, which decides that by its own rules.
    param([Parameter(Mandatory)][string]$Path)
    $folder = New-Object IO.DirectoryInfo($Path)
    if (-not $folder.Exists) { return }
    if (($folder.Attributes -band [IO.FileAttributes]::ReparsePoint) -eq 0) {
        foreach ($entry in @($folder.GetFileSystemInfos())) {
            if ($entry -is [IO.DirectoryInfo]) { Remove-FpsPresentMonFolder -Path $entry.FullName }
            else { $entry.Delete() }
        }
    }
    $folder.Delete()
}

function Save-FpsPresentMon {
    # Downloads -Url to -Path. Throws when it cannot, also when no answer
    # comes within the time limit: left out, the limit is 0, which Windows
    # PowerShell 5.1 reads as none, and the doctor would wait for ever.
    param([Parameter(Mandatory)][string]$Url, [Parameter(Mandatory)][string]$Path)
    $previous = $ProgressPreference
    $ProgressPreference = 'SilentlyContinue'
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        Invoke-WebRequest -Uri $Url -OutFile $Path -UseBasicParsing -TimeoutSec 60 -ErrorAction Stop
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
    # Its own folder, not the folder the shell happens to stand in.
    $info.WorkingDirectory = [IO.Path]::GetDirectoryName($ExePath)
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
      "temp-failed" also stands for a folder that was already there or
      could not be made with its ACL: nothing is downloaded then.
      -Download, -Run and -StopSession exist so a test needs no network, no
      program and no ETW session; -NewFolder and -FolderName so a test needs
      no Windows ACL and can name the folder.
    #>
    param(
        [Parameter(Mandatory)][int]$ProcessId,
        [Parameter(Mandatory)][scriptblock]$Confirm,
        [int]$Seconds = 60,
        $Pin = $script:FpsPresentMonPin,
        [string]$TempRoot = (Get-FpsPresentMonTempRoot),
        [string]$FolderName = (New-FpsPresentMonFolderName),
        [scriptblock]$NewFolder = { param($Path) New-FpsPresentMonFolder -Path $Path },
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

    $folder = ''
    $exe = ''
    # Only a folder this call made is this call's to remove.
    $made = $false
    $held = $null
    $result = $null
    try {
        try {
            if (-not $TempRoot -or -not $FolderName) { throw 'There is no place for the folder.' }
            $folder = Join-Path $TempRoot $FolderName
            if (Test-Path -LiteralPath $folder) { throw 'The folder is already there.' }
            $null = & $NewFolder $folder
            $made = $true
            $exe = Join-Path $folder 'PresentMon.exe'
        }
        catch { $result = & $refuse 'temp-failed' }
        if ($null -eq $result) {
            try { $null = & $Download ([string]$Pin.Url) $exe } catch { $result = & $refuse 'download-failed' }
        }
        if ($null -eq $result) {
            # Held open, shared for reading only, until the program has ended:
            # the file that is hashed is the file that is started.
            try { $held = [IO.File]::Open($exe, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read) } catch { $result = & $refuse 'hash-mismatch' }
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
        if ($null -ne $held) { $held.Dispose() }
        if ($made) { try { Remove-FpsPresentMonFolder -Path $folder } catch { $agreed = $false } }
    }
    if ($null -eq $result) { $result = & $refuse 'run-failed' }
    $result.Measured['TempRemoved'] = ((-not $made) -or (-not (Test-Path -LiteralPath $folder)))
    $result.Measured['Version'] = [string]$Pin.Version
    $result
}

function Get-FpsPresentMonPin {
    # A copy of the pinned release, so the flow can ask for the download
    # before the run starts.
    $script:FpsPresentMonPin.Clone()
}
