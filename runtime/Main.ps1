# Main flow (decision D3, unit U7c of #127): header, detect, summary, prompt,
# apply with one line per row, closing lines.
# Requires Catalogue.ps1, Detect.ps1, Summary.ps1, Journal.ps1 and Apply.ps1 to
# be dot-sourced first. From Apply it calls Invoke-FpsApply -Rows -Language
# [-OnRow] and Get-FpsRestoreCapability (enabled, disabled or unknown). From
# Summary it calls Format-FpsHeader, Format-FpsSummary, Format-FpsProgress and
# Format-FpsClosing, which return lines; only Write-FpsLine prints.
# Windows PowerShell 5.1 compatible; ASCII only; defines functions and two
# empty tables only; writes no file. All user text comes from strings/*.json.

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

function Get-FpsMainClass {
    # The class of a detect state: its State property, or Class on an older state.
    param($State)
    $p = $State.PSObject.Properties['State']
    if (-not $p) { $p = $State.PSObject.Properties['Class'] }
    if ($p) { [string]$p.Value } else { '' }
}

function Get-FpsMainText {
    # A state field that is plain text or an {en,tr} pair, as text in the UI language.
    param($Value, [string]$Language)
    if ($null -eq $Value) { return $null }
    if ($Value -is [string]) { return $Value }
    Get-FpsLocalText -Pair $Value -Language $Language
}

function Split-FpsByRisk {
    <#
    .SYNOPSIS
      The one place that decides what the first Enter covers.
    .DESCRIPTION
      Default: risk safe, low or moderate. Advanced: everything else, so a row
      with an unknown or missing risk is never applied by the first Enter.
    #>
    param([AllowEmptyCollection()][object[]]$Rows = @())
    $default = @($Rows | Where-Object { 'safe', 'low', 'moderate' -ccontains [string]$_.Risk })
    $advanced = @($Rows | Where-Object { 'safe', 'low', 'moderate' -cnotcontains [string]$_.Risk })
    [pscustomobject]@{ Default = $default; Advanced = $advanced }
}

function Confirm-FpsAdvanced {
    # Lists the advanced rows with their risk notes and asks for the word; $true only on that word.
    param([object[]]$Rows, $Strings, [string]$Language)
    $inv = [Globalization.CultureInfo]::InvariantCulture
    Write-FpsLine ''
    Write-FpsLine ([string]::Format($inv, $Strings.'main.advancedHeading', $Rows.Count))
    foreach ($row in $Rows) {
        $name = Get-FpsMainText $row.Title $Language
        if (-not $name) { $name = [string]$row.Id }
        if ($row.Label) { $name = "$name - $($row.Label)" }
        Write-FpsLine "- $name"
        $note = Get-FpsMainText $row.RiskNote $Language
        if ($note) { Write-FpsLine "  ! $note" }
    }
    $word = [string]$Strings.'main.advancedWord'
    $answer = [string](Read-Host ([string]::Format($inv, $Strings.'main.advancedPrompt', $Rows.Count, $word)))
    [string]::Equals($answer.Trim(), $word, [StringComparison]::OrdinalIgnoreCase)
}

function Invoke-FpsMainApply {
    <#
    .SYNOPSIS
      One Apply call that prints each row as it finishes, and adds to the run.
    .DESCRIPTION
      Rows are printed through Apply's -OnRow; an Apply without that parameter
      gets its lines printed after the call. Before the first call of a run it
      says a restore point is being made, unless none can be.
    #>
    param([object[]]$Rows, $Run, $Strings, [string]$Restore, [string]$Language)

    $expectPoint = -not $Run.Applied -and $Restore -cne 'disabled'
    if ($expectPoint) { Write-FpsLine $Strings.'main.restoreTaking' }

    # Named so that nothing in Apply can shadow it: the block below runs inside Apply.
    $fpsMainProgress = @{ Index = 0; Total = $Rows.Count; Language = $Language }
    $print = {
        param($Row)
        $fpsMainProgress.Index++
        Write-FpsLine (Format-FpsProgress -Row $Row -Index $fpsMainProgress.Index -Total $fpsMainProgress.Total -Language $fpsMainProgress.Language)
    }
    if ((Get-Command Invoke-FpsApply).Parameters.ContainsKey('OnRow')) {
        $result = Invoke-FpsApply -Rows $Rows -Language $Language -OnRow $print
    }
    else {
        $result = Invoke-FpsApply -Rows $Rows -Language $Language
        foreach ($item in @($result.Rows)) { & $print $item }
    }

    if ($expectPoint -and $null -eq $result.RestorePoint) { Write-FpsLine $Strings.'main.restoreNone' }
    $Run.Applied = $true
    $Run.Rows += @($result.Rows)
    if ($result.RebootNeeded) { $Run.RebootNeeded = $true }
}

function Invoke-FpsMain {
    <#
    .SYNOPSIS
      The whole run: detect every row, show the summary, ask, apply.
    .DESCRIPTION
      The first Enter applies the will-fix rows of Split-FpsByRisk's Default
      group. Advanced rows are then listed with their risk notes and applied
      only when the user types the confirmation word. Before the first
      prompt the screen says whether a restore point will be made. No phase
      is silent: header before detect, a line per applied row, closing lines.
    #>
    $language = Get-FpsLanguage
    $s = Get-FpsStrings -Language $language
    $inv = [Globalization.CultureInfo]::InvariantCulture

    # What the Apply calls of this run returned, for the closing lines.
    $run = @{ Applied = $false; Rows = @(); RebootNeeded = $false }

    Write-FpsLine (Format-FpsHeader -Language $language)
    $states = @(foreach ($row in @(Get-FpsCatalogue)) { Get-FpsRowState -Row $row })
    Write-FpsLine (Format-FpsSummary -Rows $states -Language $language)

    $fix = @($states | Where-Object { (Get-FpsMainClass $_) -ceq 'will-fix' })
    if ($fix.Count -eq 0) {
        Write-FpsLine (Format-FpsClosing -Rows @() -RebootNeeded $false -Language $language)
        return
    }
    $split = Split-FpsByRisk -Rows $fix

    # Said before any prompt, so the Enter that follows is an informed one.
    # System Protection is never turned on from here.
    $restore = [string](Get-FpsRestoreCapability)
    $promptKey = 'main.prompt'
    if ($restore -ceq 'enabled') { Write-FpsLine $s.'main.restoreEnabled' }
    elseif ($restore -ceq 'disabled') { Write-FpsLine $s.'main.restoreDisabled'; $promptKey = 'main.promptNoRestore' }
    else { Write-FpsLine $s.'main.restoreUnknown' }

    if ($split.Default.Count -gt 0) {
        $answer = Read-Host ([string]::Format($inv, $s.$promptKey, $split.Default.Count))
        if ($answer -cne '') { Write-FpsLine $s.'main.cancelled'; return }
        Invoke-FpsMainApply -Rows $split.Default -Run $run -Strings $s -Restore $restore -Language $language
    }

    if ($split.Advanced.Count -gt 0) {
        if (Confirm-FpsAdvanced -Rows $split.Advanced -Strings $s -Language $language) {
            Invoke-FpsMainApply -Rows $split.Advanced -Run $run -Strings $s -Restore $restore -Language $language
        }
        else {
            Write-FpsLine $s.'main.advancedSkipped'
        }
    }

    Write-FpsLine (Format-FpsClosing -Rows $run.Rows -RebootNeeded $run.RebootNeeded -Language $language)
}
