# Main flow (decision D3, unit U7c of #127): header, detect, summary, prompt,
# apply with one line per row, closing lines, one closing menu.
# Requires Catalogue.ps1, Detect.ps1, Summary.ps1, Journal.ps1 and Apply.ps1 to
# be dot-sourced first. From Apply it calls Invoke-FpsApply -Rows -Language
# -OnRow [-AllowNoRestorePoint] and Get-FpsRestoreCapability (enabled, disabled
# or unknown). Every line comes from a Format-* function of Summary.ps1, which
# returns lines; only Write-FpsLine prints.
# Windows PowerShell 5.1 compatible; ASCII only; defines functions, two empty
# tables and two empty texts only; writes no file. All user text comes from
# strings/*.json.

# The release tag and the catalogue site of a bundle (build.ps1 -Tag and
# -SiteUrl set them after this module). Empty outside a release: the header
# and the closing lines then leave them out.
$script:FpsReleaseTag = ''
$script:FpsSiteUrl = ''

# Lazily loaded modules of a bundle: name -> Base64 of the UTF-8 module text
# (build.ps1 -LazyModule fills it), and name -> whether it loaded.
$script:FpsLazyText = @{}
$script:FpsLazyLoaded = @{}

function Import-FpsLazyModule {
    <#
    .SYNOPSIS
      Compiles one lazily loaded module as its own script block; $false when it cannot load.
    .DESCRIPTION
      The module text is data until this call, so a machine that refuses it
      (an antimalware block, a parse or load error) loses only the rows that
      need it. The result is remembered; a module is tried once per run.
    #>
    param([Parameter(Mandatory)][string]$Name)
    if ($script:FpsLazyLoaded.ContainsKey($Name)) { return $script:FpsLazyLoaded[$Name] }
    $loaded = $false
    try {
        if (-not $script:FpsLazyText.ContainsKey($Name)) { throw "No lazy module named '$Name'." }
        $text = (New-Object Text.UTF8Encoding($false)).GetString([Convert]::FromBase64String($script:FpsLazyText[$Name]))
        $null = New-Module -Name "FpsLazy$Name" -ScriptBlock ([scriptblock]::Create($text)) -ErrorAction Stop
        $loaded = $true
    }
    catch {
        $loaded = $false
    }
    $script:FpsLazyLoaded[$Name] = $loaded
    $loaded
}

function Write-FpsLine {
    # The one place the flow prints: tests replace it to read the screen in order.
    param([AllowNull()][AllowEmptyCollection()][AllowEmptyString()][string[]]$Lines)
    foreach ($line in @($Lines)) { Write-Host $line }
}

function Get-FpsUserSid {
    # The SID of the account this process runs as.
    [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
}

function Test-FpsOtherUser {
    <#
    .SYNOPSIS
      True when another account approved the elevation than the user who started fpstune.
    .DESCRIPTION
      run.ps1 passes the starting user's SID in $env:FPSTUNE_USER_SID across
      the elevated re-launch. When it differs from this process, HKCU and the
      user profile here belong to the approving account, so a per-user row
      must not be read or written. False when no SID was passed (the run
      started in a shell that was already elevated).
    #>
    $started = [string]$env:FPSTUNE_USER_SID
    if (-not $started) { return $false }
    $started -cne [string](Get-FpsUserSid)
}

function Read-FpsAnswer {
    # Prints the lines before a question, then asks it; returns the answer as typed.
    param([string[]]$Lines)
    $Lines = @($Lines)
    if ($Lines.Count -gt 1) { Write-FpsLine $Lines[0..($Lines.Count - 2)] }
    [string](Read-Host $Lines[-1])
}

function Confirm-FpsAdvanced {
    # Asks for the word that applies the advanced rows; $true only on that word.
    # -Relist shows them again with their risk notes, when other lines came
    # between the summary and this question.
    param([object[]]$Rows, $Strings, [string]$Language, [switch]$Relist)
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $lines = @('')
    if ($Relist) {
        $lines += [string]::Format($inv, $Strings.'summary.advancedHeading', $Rows.Count)
        $lines += @(Format-FpsFixList -Rows $Rows -Strings $Strings -Language $Language)
        $lines += ''
    }
    $word = [string]$Strings.'main.advancedWord'
    # 78: Read-Host adds a colon and a space.
    # "these too" only when the first Enter fixed something before this question.
    $question = if ($Relist) { $Strings.'main.advancedPrompt' } else { $Strings.'main.advancedPromptOnly' }
    $lines += @(Format-FpsWrapped -Text ([string]::Format($inv, $question, $Rows.Count, $word)) -Width 78)
    $answer = Read-FpsAnswer -Lines $lines
    [string]::Equals($answer.Trim(), $word, [StringComparison]::OrdinalIgnoreCase)
}

function Invoke-FpsMainApply {
    <#
    .SYNOPSIS
      One Apply call that prints each row as it finishes, and adds to the run.
    .DESCRIPTION
      Before the first call of a run it says a restore point is being made,
      and says it is there before the first row line. -AllowNoRestorePoint is
      passed only when $Run.NoPointOk is set, which happens in two places: the
      user answered a prompt that said no restore point can be made, or Apply
      stopped for want of one and the user then pressed Enter to go on.
    #>
    param([object[]]$Rows, $Run, $Strings, [string]$Language)
    $inv = [Globalization.CultureInfo]::InvariantCulture

    $names = @{}
    foreach ($state in $Rows) { $names[[string]$state.RowId] = $state }
    # Named so that nothing in Apply can shadow it: the block below runs inside Apply.
    $fpsMainProgress = @{ Index = 0; Total = $Rows.Count; Language = $Language; States = $names; Run = $Run; SayPoint = $false }
    $print = {
        param($Row)
        $p = $fpsMainProgress
        # A row that ran means the point is there: without it Apply skips every row.
        if ($p.SayPoint -and 'no-restore-point', 'no-entry' -cnotcontains [string]$Row.Reason) {
            Write-FpsLine (Format-FpsRestorePoint -Stage done -Language $p.Language)
            $p.SayPoint = $false
        }
        $p.Index++
        $state = $p.States[[string]$Row.RowId]
        # Fixed: the setting's own sentence, after its device when it has one.
        # Anything else: its name, and the reason under it.
        $text = [string]$Row.Message
        $detail = ''
        if ($Row.Status -cne 'fixed' -or -not $text) {
            $text = Get-FpsRowName -Row $state -Language $p.Language
            if ($Row.Status -cne 'fixed') { $detail = [string]$Row.Message }
        }
        else {
            $label = Get-FpsRowLabel -Row $state
            if ($label) { $text = "${label}: $text" }
        }
        Write-FpsLine (Format-FpsProgressLine -Index $p.Index -Total $p.Total -Status $Row.Status -Text $text -Detail $detail -Language $p.Language)
    }

    Write-FpsLine ''
    # A cleanup needs no restore point: a deleted file is not in one.
    $needsPoint = @($Rows | Where-Object { $_.Class -cne 'cleanup' }).Count -gt 0
    if ($needsPoint -and -not $Run.NoPointOk -and -not $Run.PointSaid) {
        Write-FpsLine (Format-FpsRestorePoint -Stage taking -Language $Language)
        $Run.PointSaid = $true
        $fpsMainProgress.SayPoint = $true
    }
    if ($Run.NoPointOk) { $result = Invoke-FpsApply -Rows $Rows -Language $Language -OnRow $print -AllowNoRestorePoint }
    else { $result = Invoke-FpsApply -Rows $Rows -Language $Language -OnRow $print }

    if ($result.Stopped) {
        # Nothing was written. Going on without a restore point is the user's call.
        Write-FpsLine (Format-FpsWrapped -Text ([string]::Format($inv, $Strings.applyStopped, $result.StopMessage)))
        $answer = Read-FpsAnswer -Lines (Format-FpsPrompt -Count $Rows.Count -Language $Language -NoRestorePoint)
        if ($answer -cne '') { return }
        $Run.NoPointOk = $true
        $fpsMainProgress.Index = 0
        $fpsMainProgress.SayPoint = $false
        Write-FpsLine ''
        $result = Invoke-FpsApply -Rows $Rows -Language $Language -OnRow $print -AllowNoRestorePoint
    }

    if ($result.RestorePointState -ceq 'unavailable') { $Run.NoPoint = $true }
    $Run.Applied = $true
    foreach ($item in @($result.Rows)) {
        $state = $names[[string]$item.RowId]
        $Run.Counts[[string]$item.Status]++
        $Run.Results += [pscustomobject]@{ State = $state; Status = [string]$item.Status; Reason = [string]$item.Reason }
        if ($item.Status -ceq 'fixed') { $Run.FixedRows += $state }
        # What a cleanup was measured to free, for the total of the cleanup screen.
        if ($item.PSObject.Properties['Freed']) { $Run.Freed = [long]$Run.Freed + [long]$item.Freed }
        # The catalogue id, for a bug report; never the device id.
        if ($item.Status -ceq 'failed') { $Run.FailedNames += "$(Get-FpsRowName -Row $state -Language $Language) ($($state.Id))" }
    }
    if ($result.RebootNeeded) { $Run.RebootNeeded = $true }
}

function Copy-FpsReport {
    # The one place the report leaves the screen: the clipboard, never a file.
    param([string[]]$Lines)
    Set-Clipboard -Value ($Lines -join "`r`n") -ErrorAction Stop
}

function Invoke-FpsMain {
    <#
    .SYNOPSIS
      The whole run: the settings, then one closing menu.
    .DESCRIPTION
      The run ends with one question (Format-FpsClosingMenu) that lists what
      is on offer: the report of a run that applied something (Format-FpsReport:
      what changed, with the command that undoes each change) copied to the
      clipboard; the cleanup screen (Invoke-FpsCleanup), when the catalogue
      has cleanup rows; the doctor (#131), only by a bundle that carries it.
      A choice that was used leaves the menu, and the menu is asked again
      while something is left. The doctor is the last thing a run does.
      Enter ends the run; an answer that is none of the words asks again.
    #>
    $language = Get-FpsLanguage
    $settings = Invoke-FpsMainSettings
    # Last, so the list of what was changed is not pushed off the screen by them.
    $steps = @(Format-FpsManualSteps -Rows @($settings.States) -Language $language)
    if ($steps.Count -gt 0) { Write-FpsLine $steps }
    $s = Get-FpsStrings -Language $language
    $ignoreCase = [StringComparison]::OrdinalIgnoreCase
    $offer = @{ Copy = [bool]$settings.Run.Applied; Clean = [bool](Test-FpsCleanupOffered); Doctor = [bool](Test-FpsDoctorOffered) }
    while ($offer.Copy -or $offer.Clean -or $offer.Doctor) {
        $answer = (Read-FpsAnswer -Lines (Format-FpsClosingMenu -Copy:$offer.Copy -Clean:$offer.Clean -Doctor:$offer.Doctor -Language $language)).Trim()
        if ($answer -ceq '') { return }
        if ($offer.Copy -and [string]::Equals($answer, [string]$s.'main.copyWord', $ignoreCase)) {
            $unreadable = @($settings.States | Where-Object { $_.Class -ceq 'unreadable' })
            $report = @(Format-FpsReport -Results $settings.Run.Results -Unreadable $unreadable -Version $script:FpsReleaseTag -RebootNeeded:$settings.Run.RebootNeeded -Language $language)
            # A clipboard that refused keeps the choice on the menu.
            try { Copy-FpsReport -Lines $report; Write-FpsLine $s.'main.copied'; $offer.Copy = $false }
            catch { Write-FpsLine (Format-FpsWrapped -Text $s.'main.copyFailed') }
        }
        elseif ($offer.Clean -and [string]::Equals($answer, [string]$s.'main.cleanWord', $ignoreCase)) {
            Invoke-FpsCleanup
            $offer.Clean = $false
        }
        elseif ($offer.Doctor -and [string]::Equals($answer, [string]$s.'doctor.word', $ignoreCase)) {
            Invoke-FpsDoctor
            return
        }
    }
}

function Invoke-FpsMainSettings {
    <#
    .SYNOPSIS
      The settings part: detect every row, show the summary, ask, apply.
    .DESCRIPTION
      The first Enter applies the will-fix rows of Split-FpsByRisk's Default
      group (decision D-27). Advanced rows are applied only when the user
      types the confirmation word at a second prompt. When no restore point
      can be made the screen says so before any prompt. No phase is silent:
      header before detect, a line per applied row, closing lines.
    .OUTPUTS
      States (every detect state) and Run (what the Apply calls did),
      however the run ended.
    #>
    $language = Get-FpsLanguage
    $s = Get-FpsStrings -Language $language

    # What the Apply calls of this run did, for the closing lines.
    $run = @{
        Applied = $false; RebootNeeded = $false; FailedNames = @(); FixedRows = @(); Results = @()
        Counts = @{ fixed = 0; failed = 0; skipped = 0 }
        NoPointOk = $false; NoPoint = $false; PointSaid = $false
    }

    Write-FpsLine (Format-FpsHeader -Version $script:FpsReleaseTag -SiteUrl $script:FpsSiteUrl -Language $language)
    # Settings marked perUser are not read or changed for another account (C9).
    $otherUser = [bool](Test-FpsOtherUser)
    if ($otherUser) { Write-FpsLine (Format-FpsWrapped -Text $s.'main.otherUser') }
    $states = @(Get-FpsState -Language $language -OtherUser:$otherUser)
    $done = [pscustomobject]@{ States = $states; Run = $run }
    Write-FpsLine ''
    # Preflight: a running game or launcher gets one line, and Apply skips its settings.
    Write-FpsLine (Format-FpsSummary -Rows $states -Language $language -RunningGames @(Get-FpsRunningGames -Rows $states))

    # Detect hands over cleanup rows of the default set only (decision D-22).
    $split = Split-FpsByRisk -Rows @($states | Where-Object { $_.Class -ceq 'will-fix' -or $_.Class -ceq 'cleanup' })
    if (($split.Default.Count + $split.Advanced.Count) -eq 0) {
        Write-FpsLine (Format-FpsClosing -SiteUrl $script:FpsSiteUrl -Language $language)
        return $done
    }

    # Said before any prompt, so the answer that follows is an informed one.
    # System Protection is never turned on from here.
    $restore = [string](Get-FpsRestoreCapability)
    if ($restore -ceq 'disabled') { Write-FpsLine ''; Write-FpsLine (Format-FpsWrapped -Text $s.'main.restoreDisabled') }
    elseif ($restore -cne 'enabled') { Write-FpsLine ''; Write-FpsLine (Format-FpsWrapped -Text $s.'main.restoreUnknown') }

    if ($split.Default.Count -gt 0) {
        # The doctor's word here measures the game first (decision D-41), once, and asks again.
        $measureFirst = [bool](Test-FpsDoctorOffered)
        while ($true) {
            $answer = Read-FpsAnswer -Lines (Format-FpsPrompt -Count $split.Default.Count -Language $language -NoRestorePoint:($restore -ceq 'disabled') -MeasureFirst:$measureFirst)
            if (-not $measureFirst -or -not [string]::Equals($answer.Trim(), [string]$s.'doctor.word', [StringComparison]::OrdinalIgnoreCase)) { break }
            Invoke-FpsDoctor -Baseline
            $measureFirst = $false
        }
        if ($answer -cne '') { Write-FpsLine $s.applyCancelled; return $done }
        $run.NoPointOk = $restore -ceq 'disabled'
        Invoke-FpsMainApply -Rows $split.Default -Run $run -Strings $s -Language $language
    }

    if ($split.Advanced.Count -gt 0) {
        if (Confirm-FpsAdvanced -Rows $split.Advanced -Strings $s -Language $language -Relist:($split.Default.Count -gt 0)) {
            if ($restore -ceq 'disabled') { $run.NoPointOk = $true }
            Invoke-FpsMainApply -Rows $split.Advanced -Run $run -Strings $s -Language $language
        }
        else {
            Write-FpsLine $s.'main.advancedSkipped'
        }
    }

    if (-not $run.Applied) { Write-FpsLine ''; Write-FpsLine $s.applyCancelled; return $done }
    Write-FpsLine (Format-FpsClosing -Fixed $run.Counts.fixed -Failed $run.Counts.failed -Skipped $run.Counts.skipped -FailedNames $run.FailedNames -FixedRows $run.FixedRows -RebootNeeded:$run.RebootNeeded -NoRestorePoint:$run.NoPoint -SiteUrl $script:FpsSiteUrl -Language $language)
    $done
}

# ---- The cleanup screen (#133, units K1 and K2) ----

function Test-FpsCleanupOffered {
    # The cleanup screen is offered only when the catalogue carries cleanup rows.
    try { @(Get-FpsCatalogue | Where-Object { [string]$_.Data.kind -ceq 'cleanup' }).Count -gt 0 } catch { $false }
}

function Invoke-FpsCleanup {
    <#
    .SYNOPSIS
      The cleanup screen: measure every cleanup row, list what can be
      removed by group, ask what to clean, delete, say what was freed.
    .DESCRIPTION
      This is the one caller of Get-FpsState -IncludeOptionalCleanup, so the
      cleanup rows outside the default set are reachable only from here
      (decision D-22). The answer chooses a group, the basic set or
      everything (Select-FpsCleanup). Whatever was chosen, an item with a
      caution is deleted only after its own question was answered with the
      confirmation word; "everything" never includes one by itself. A
      cleanup needs no restore point: a deleted file is not in one.
    #>
    $language = Get-FpsLanguage
    $s = Get-FpsStrings -Language $language
    Write-FpsLine ''
    Write-FpsLine (Format-FpsWrapped -Text $s.'cleanup.measuring')
    $states = @(Get-FpsState -Language $language -IncludeOptionalCleanup -Kind cleanup -OtherUser:([bool](Test-FpsOtherUser)) | Where-Object { $_.Class -ceq 'cleanup' })
    if ($states.Count -eq 0) { Write-FpsLine $s.'cleanup.nothingFound'; return }

    Write-FpsLine (Format-FpsCleanupScreen -Rows $states -Language $language)
    $answer = Read-FpsAnswer -Lines (Format-FpsCleanupPrompt -Rows $states -Language $language)
    $chosen = @(Select-FpsCleanup -Rows $states -Answer $answer -Language $language)
    $rows = @($chosen | Where-Object { -not (Get-FpsCleanupField -State $_ -Name 'caution') })
    # Every question comes before the first deletion, so the user is not asked mid-run.
    foreach ($state in @($chosen | Where-Object { Get-FpsCleanupField -State $_ -Name 'caution' })) {
        $yes = Read-FpsAnswer -Lines (Format-FpsCautionPrompt -Row $state -Language $language)
        if ([string]::Equals($yes.Trim(), [string]$s.'main.advancedWord', [StringComparison]::OrdinalIgnoreCase)) { $rows += $state }
        else { Write-FpsLine $s.'cleanup.kept' }
    }
    if ($rows.Count -eq 0) { Write-FpsLine $s.'cleanup.nothingDeleted'; return }

    $run = @{
        Applied = $false; RebootNeeded = $false; FailedNames = @(); FixedRows = @(); Results = @(); Freed = [long]0
        Counts = @{ fixed = 0; failed = 0; skipped = 0 }
        NoPointOk = $false; NoPoint = $false; PointSaid = $false
    }
    Invoke-FpsMainApply -Rows $rows -Run $run -Strings $s -Language $language
    Write-FpsLine (Format-FpsCleanupClosing -Cleaned $run.Counts.fixed -Failed ($run.Counts.failed + $run.Counts.skipped) -FreedBytes $run.Freed -Language $language)
}

# ---- The doctor (#131, units F1 and E1) ----
# The measuring functions live in the lazy module Doctor (build.ps1 -Doctor);
# the screen lines come from doctor/Report.ps1. This part is the flow only.

# The frame times measured before the fixes of this run (decision D-41): memory only.
$script:FpsDoctorBaseline = $null

function Test-FpsDoctorOffered {
    # The doctor is offered only by a bundle that carries it.
    $script:FpsLazyText.ContainsKey('Doctor')
}

function Test-FpsDoctorLoaded {
    # True when the measuring functions are there, loading the lazy module once.
    if (Get-Command -Name 'Invoke-FpsDoctorSampling' -CommandType Function -ErrorAction SilentlyContinue) { return $true }
    [bool](Import-FpsLazyModule -Name 'Doctor')
}

function Wait-FpsDoctor {
    # The one place the doctor waits: tests replace it.
    param([double]$Seconds)
    if ($Seconds -gt 0) { Start-Sleep -Milliseconds ([int][Math]::Ceiling(1000 * $Seconds)) }
}

function Read-FpsDoctorRun {
    <#
    .SYNOPSIS
      Measures the running game once and judges it: Run and Results.
    .DESCRIPTION
      Samples every signal once a second for -Seconds with a progress line
      every 15 seconds, then (only when -Frames) captures frame times for
      -FrameSeconds, then reads what is read once: the firmware limit events
      of the sampling, the drives, the error records of the last -Days days
      and the free space. Reads only. When no game is found, Run.Ok is false
      and there are no results.
    #>
    param([int]$Seconds, [int]$FrameSeconds, [int]$Days, [bool]$Frames, [string]$Language)
    $started = Get-Date
    # Named so that nothing in the doctor module can shadow it: the blocks below run inside it.
    $fpsDoctorRun = @{
        Cpu = Read-FpsDoctorCpuContext; Gpu = Read-FpsDoctorGpuContext; Pcie = Read-FpsDoctorPcieContext
        Net = Read-FpsDoctorNetworkTargets; Waited = 0; Seconds = $Seconds; Language = $Language
    }
    $readers = [ordered]@{
        cpu       = { param($Game) Read-FpsDoctorCpuSample -Game $Game }
        gpu       = { param($Game) Read-FpsDoctorGpuSample -Game $Game -Context $fpsDoctorRun.Gpu }
        gateway   = { param($Game) Read-FpsDoctorPingSample -Address ([string]$fpsDoctorRun.Net.Gateway) }
        resolver  = { param($Game) Read-FpsDoctorPingSample -Address ([string]$fpsDoctorRun.Net.Resolver) }
        processes = { param($Game) Read-FpsDoctorProcessSample -Game $Game }
        pcie      = { param($Game) Read-FpsDoctorPcieSample -Game $Game -Context $fpsDoctorRun.Pcie }
    }
    $sleep = {
        param($Duration)
        Wait-FpsDoctor -Seconds $Duration
        $p = $fpsDoctorRun
        # One call per one-second tick; the wait itself is what the reads left of it.
        $p.Waited += 1
        if ($p.Waited % 15 -eq 0 -and $p.Waited -lt $p.Seconds) { Write-FpsLine (Format-FpsDoctorProgress -Elapsed $p.Waited -Total $p.Seconds -Language $p.Language) }
    }
    $run = Invoke-FpsDoctorSampling -Readers $readers -Seconds $Seconds -Sleep $sleep
    if (-not $run.Ok) { return [pscustomobject]@{ Run = $run; Results = @() } }

    # Frame times while the game is still being played; the answer was given before the run.
    if ($Frames) {
        Write-FpsLine (Format-FpsDoctorLine -Key 'doctor.framesProgress' -Values @($FrameSeconds) -Language $Language)
        $frameResult = Invoke-FpsDoctorPresentMon -ProcessId ([int]$run.Game.ProcessId) -Seconds $FrameSeconds -Confirm { param($Pin) $true }
    }
    else { $frameResult = New-FpsDoctorResult -Signal 'frame_times' -Verdict 'unmeasured' -Reason 'declined' }

    Write-FpsLine (Format-FpsDoctorLine -Key 'doctor.reading' -Language $Language)
    $cpuContext = Read-FpsDoctorFirmwareLimitEvents -Context $fpsDoctorRun.Cpu -Since $started
    $results = @(
        (Get-FpsDoctorThrottleVerdict -Samples $run.Samples['cpu'] -Context $cpuContext)
        (Get-FpsDoctorGpuVerdict -Samples $run.Samples['gpu'] -Context $fpsDoctorRun.Gpu)
        $frameResult
        (Get-FpsDoctorNetworkVerdict -Target gateway -Address ([string]$fpsDoctorRun.Net.Gateway) -Samples $run.Samples['gateway'])
        (Get-FpsDoctorNetworkVerdict -Target resolver -Address ([string]$fpsDoctorRun.Net.Resolver) -Samples $run.Samples['resolver'])
        (Get-FpsDoctorProcessVerdict -Samples $run.Samples['processes'] -GameProcessId ([int]$run.Game.ProcessId))
        (Get-FpsDoctorDriveVerdict -Read (Read-FpsDoctorDrives))
        (Get-FpsDoctorPcieVerdict -Samples $run.Samples['pcie'])
        (Get-FpsDoctorEventVerdict -Read (Read-FpsDoctorHealthEvents -Since $started.AddDays(-$Days)))
        (Get-FpsDoctorDiskSpaceVerdict -Read (Read-FpsDoctorFreeSpace))
    )
    [pscustomobject]@{ Run = $run; Results = $results }
}

function Get-FpsDoctorFixStates {
    # The states of one catalogue row that can be fixed now; none when the row
    # is already right, does not apply here, cannot be read or is not there.
    param([string]$RowId, [string]$Language)
    try {
        $other = [bool](Test-FpsOtherUser)
        foreach ($row in @(Get-FpsCatalogue)) {
            if ([string]$row.Id -cne $RowId) { continue }
            Get-FpsRowState -Row $row -Language $Language -OtherUser:$other | Where-Object { $_.Class -ceq 'will-fix' -or $_.Class -ceq 'cleanup' }
        }
    }
    catch { return }
}

function Invoke-FpsDoctor {
    <#
    .SYNOPSIS
      The doctor: measure the running game, show what was found, offer each fix.
    .DESCRIPTION
      Asks first whether the frame tool may be downloaded (decision D-36),
      because the user is in the game afterwards. Then a lead-in wait, the
      sampling, and the findings screen. After the screen one question per
      fix and one per repair: a fix is a catalogue row applied through
      Invoke-FpsMainApply (restore point, apply, verify), a repair is the
      Windows file repair, which has its own question (decision D-13). Only
      the exact confirmation word is a yes. With -NoFix nothing is asked
      after the screen and nothing is changed.
      Before and after (decision D-41): with -Baseline the frame times are
      kept in memory for this run and nothing is asked or changed; a later
      measurement of the same game is then followed by the comparison.
    #>
    param([switch]$NoFix, [switch]$Baseline, [int]$Seconds = 60, [int]$FrameSeconds = 30, [int]$LeadSeconds = 10, [int]$Days = 7)
    if ($Baseline) { $NoFix = $true }
    $language = Get-FpsLanguage
    $s = Get-FpsStrings -Language $language
    if (-not (Test-FpsDoctorLoaded)) { Write-FpsLine (Format-FpsDoctorLine -Key 'doctor.unavailable' -Language $language); return }

    $word = [string]$s.'main.advancedWord'
    $answer = Read-FpsAnswer -Lines (Format-FpsDoctorConsent -Pin (Get-FpsPresentMonPin) -Language $language)
    $frames = [string]::Equals($answer.Trim(), $word, [StringComparison]::OrdinalIgnoreCase)

    Write-FpsLine ''
    Write-FpsLine (Format-FpsDoctorLine -Key 'doctor.start' -Values @($LeadSeconds) -Language $language)
    Wait-FpsDoctor -Seconds $LeadSeconds
    $measured = Read-FpsDoctorRun -Seconds $Seconds -FrameSeconds $FrameSeconds -Days $Days -Frames $frames -Language $language
    if (-not $measured.Run.Ok) {
        if ([string]$measured.Run.Reason -ceq 'no-game') { Write-FpsLine (Format-FpsDoctorLine -Key 'doctor.noGame' -Language $language) }
        else { Write-FpsLine (Format-FpsDoctorLine -Key 'doctor.failed' -Values @((Get-FpsDoctorReasonText -Code ([string]$measured.Run.Reason) -Language $language)) -Language $language) }
        return
    }

    $findings = @(Get-FpsDoctorFindings -Results $measured.Results)
    $unmeasured = @(Get-FpsDoctorUnmeasured -Results $measured.Results)
    # Named so that nothing in the doctor module can shadow it: the blocks below run inside it.
    $fpsDoctorFix = @{
        States = @{}; Language = $language; Strings = $s; Word = $word; Restore = ''
        Run = @{
            Applied = $false; RebootNeeded = $false; FailedNames = @(); FixedRows = @(); Results = @()
            Counts = @{ fixed = 0; failed = 0; skipped = 0 }
            NoPointOk = $false; NoPoint = $false; PointSaid = $false
        }
    }
    if (-not $NoFix) {
        # A fix is offered only when the row has something to fix on this PC.
        foreach ($entry in $findings) {
            $rowId = [string]$entry.Fix
            if (-not $rowId) { continue }
            if (-not $fpsDoctorFix.States.ContainsKey($rowId)) { $fpsDoctorFix.States[$rowId] = @(Get-FpsDoctorFixStates -RowId $rowId -Language $language) }
            if ($fpsDoctorFix.States[$rowId].Count -eq 0) { $entry.Fix = '' }
        }
    }
    Write-FpsLine (Format-FpsDoctorReport -Run $measured.Run -Results $measured.Results -Findings $findings -Unmeasured $unmeasured -Days $Days -Language $language)
    $frameResult = @($measured.Results | Where-Object { $null -ne $_ -and [string]$_.Signal -ceq 'frame_times' -and [string]$_.Verdict -ceq 'measured' })
    if ($Baseline) {
        Write-FpsLine ''
        if ($frameResult.Count -gt 0) {
            $script:FpsDoctorBaseline = @{ Game = [string]$measured.Run.Game.Name; Frames = [object[]]@($frameResult[0].Samples) }
            Write-FpsLine (Format-FpsDoctorLine -Key 'doctor.baseline.kept' -Language $language)
        }
        else { Write-FpsLine (Format-FpsDoctorLine -Key 'doctor.baseline.none' -Language $language) }
        return
    }
    if ($null -ne $script:FpsDoctorBaseline) {
        $comparison = $null
        if ($frameResult.Count -gt 0 -and [string]::Equals([string]$script:FpsDoctorBaseline.Game, [string]$measured.Run.Game.Name, [StringComparison]::OrdinalIgnoreCase)) {
            $comparison = Compare-FpsFrameTimes -Before $script:FpsDoctorBaseline.Frames -After @($frameResult[0].Samples)
        }
        Write-FpsLine (Format-FpsDoctorComparison -Comparison $comparison -Language $language)
    }
    if ($NoFix) {
        Write-FpsLine ''
        Write-FpsLine (Format-FpsDoctorLine -Key 'doctor.noFix' -Language $language)
        return
    }

    $confirm = {
        param($Entry, $Kind)
        $p = $fpsDoctorFix
        if ($Kind -ceq 'fix') {
            $states = @($p.States[[string]$Entry.Fix])
            # Said before the question, so the answer is an informed one. A cleanup needs no restore point.
            if (-not $p.Restore -and @($states | Where-Object { $_.Class -cne 'cleanup' }).Count -gt 0) {
                $p.Restore = [string](Get-FpsRestoreCapability)
                if ($p.Restore -ceq 'disabled') { Write-FpsLine ''; Write-FpsLine (Format-FpsWrapped -Text $p.Strings.'main.restoreDisabled') }
                elseif ($p.Restore -cne 'enabled') { Write-FpsLine ''; Write-FpsLine (Format-FpsWrapped -Text $p.Strings.'main.restoreUnknown') }
            }
            $lines = @(Format-FpsDoctorFixPrompt -Name (Get-FpsRowName -Row $states[0] -Language $p.Language) -Language $p.Language)
        }
        else { $lines = @(Format-FpsDoctorRepairPrompt -Code ([string]$Entry.Repair) -Language $p.Language) }
        if ($lines.Count -eq 0) { return $false }
        $yes = [string]::Equals((Read-FpsAnswer -Lines $lines).Trim(), $p.Word, [StringComparison]::OrdinalIgnoreCase)
        if (-not $yes) { Write-FpsLine ([string]$p.Strings.'doctor.fix.skipped') }
        $yes
    }
    $apply = {
        param($RowId)
        $p = $fpsDoctorFix
        if ($p.Restore -ceq 'disabled') { $p.Run.NoPointOk = $true }
        Invoke-FpsMainApply -Rows @($p.States[[string]$RowId]) -Run $p.Run -Strings $p.Strings -Language $p.Language
    }
    $repair = {
        param($Code)
        $p = $fpsDoctorFix
        Write-FpsLine ''
        Invoke-FpsDoctorRepair -Code $Code -OnStep { param($Step) Write-FpsLine (Format-FpsDoctorRepairStep -Step $Step -Language $fpsDoctorFix.Language) } | ForEach-Object {
            Write-FpsLine (Format-FpsDoctorRepairResult -Steps @($_) -Language $p.Language)
        }
    }
    $null = Invoke-FpsDoctorFixes -Findings $findings -Confirm $confirm -Apply $apply -Repair $repair
}
