# Main flow (decision D3, unit U7c of #127): header, detect, summary, prompt,
# apply with one line per row, closing lines.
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
        $text = [string]$Row.Message
        $detail = ''
        if ($Row.Status -cne 'fixed' -or -not $text -or $state.Label) {
            $text = Get-FpsRowName -Row $state -Language $p.Language
            if ($Row.Status -cne 'fixed') { $detail = [string]$Row.Message }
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
        $Run.Counts[[string]$item.Status]++
        if ($item.Status -ceq 'fixed') { $Run.FixedRows += $names[[string]$item.RowId] }
        if ($item.Status -ceq 'failed') {
            $Run.FailedNames += "$(Get-FpsRowName -Row $names[[string]$item.RowId] -Language $Language) ($($item.RowId))"
        }
    }
    if ($result.RebootNeeded) { $Run.RebootNeeded = $true }
}

function Invoke-FpsMain {
    <#
    .SYNOPSIS
      The whole run: detect every row, show the summary, ask, apply.
    .DESCRIPTION
      The first Enter applies the will-fix rows of Split-FpsByRisk's Default
      group (decision D-27). Advanced rows are applied only when the user
      types the confirmation word at a second prompt. When no restore point
      can be made the screen says so before any prompt. No phase is silent:
      header before detect, a line per applied row, closing lines.
    #>
    $language = Get-FpsLanguage
    $s = Get-FpsStrings -Language $language

    # What the Apply calls of this run did, for the closing lines.
    $run = @{
        Applied = $false; RebootNeeded = $false; FailedNames = @(); FixedRows = @()
        Counts = @{ fixed = 0; failed = 0; skipped = 0 }
        NoPointOk = $false; NoPoint = $false; PointSaid = $false
    }

    Write-FpsLine (Format-FpsHeader -Version $script:FpsReleaseTag -SiteUrl $script:FpsSiteUrl -Language $language)
    # Settings marked perUser are not read or changed for another account (C9).
    $otherUser = [bool](Test-FpsOtherUser)
    if ($otherUser) { Write-FpsLine (Format-FpsWrapped -Text $s.'main.otherUser') }
    $states = @(Get-FpsState -Language $language -OtherUser:$otherUser)
    Write-FpsLine ''
    # Preflight: a running game or launcher gets one line, and Apply skips its settings.
    Write-FpsLine (Format-FpsSummary -Rows $states -Language $language -RunningGames @(Get-FpsRunningGames -Rows $states))

    # Detect hands over cleanup rows of the default set only (decision D-22).
    $split = Split-FpsByRisk -Rows @($states | Where-Object { $_.Class -ceq 'will-fix' -or $_.Class -ceq 'cleanup' })
    if (($split.Default.Count + $split.Advanced.Count) -eq 0) {
        Write-FpsLine (Format-FpsClosing -SiteUrl $script:FpsSiteUrl -Language $language)
        return
    }

    # Said before any prompt, so the answer that follows is an informed one.
    # System Protection is never turned on from here.
    $restore = [string](Get-FpsRestoreCapability)
    if ($restore -ceq 'disabled') { Write-FpsLine ''; Write-FpsLine (Format-FpsWrapped -Text $s.'main.restoreDisabled') }
    elseif ($restore -cne 'enabled') { Write-FpsLine ''; Write-FpsLine (Format-FpsWrapped -Text $s.'main.restoreUnknown') }

    if ($split.Default.Count -gt 0) {
        $answer = Read-FpsAnswer -Lines (Format-FpsPrompt -Count $split.Default.Count -Language $language -NoRestorePoint:($restore -ceq 'disabled'))
        if ($answer -cne '') { Write-FpsLine $s.applyCancelled; return }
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

    if (-not $run.Applied) { Write-FpsLine ''; Write-FpsLine $s.applyCancelled; return }
    Write-FpsLine (Format-FpsClosing -Fixed $run.Counts.fixed -Failed $run.Counts.failed -Skipped $run.Counts.skipped -FailedNames $run.FailedNames -FixedRows $run.FixedRows -RebootNeeded:$run.RebootNeeded -NoRestorePoint:$run.NoPoint -SiteUrl $script:FpsSiteUrl -Language $language)
}
