# Main flow (decision D3, unit U7c of #127): detect, summary, prompt, apply.
# Requires Catalogue.ps1, Detect.ps1, Summary.ps1, Journal.ps1 and Apply.ps1 to
# be dot-sourced first. From Apply it calls Invoke-FpsApply -Rows -Language and
# Get-FpsRestoreCapability (enabled, disabled or unknown). Windows PowerShell 5.1 compatible; ASCII only; defines
# functions only; writes no file. All user text comes from strings/*.json.

function Write-FpsLine {
    # The one place the flow prints: tests replace it to read the screen in order.
    param([AllowNull()][AllowEmptyCollection()][AllowEmptyString()][string[]]$Lines)
    foreach ($line in @($Lines)) { Write-Host $line }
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

function Write-FpsMainResult {
    # Prints what one Apply call returned.
    param($Result, $Strings)
    $inv = [Globalization.CultureInfo]::InvariantCulture
    foreach ($item in @($Result.Rows)) {
        $label = switch -CaseSensitive ([string]$item.Status) {
            'fixed' { $Strings.statusFixed }
            'failed' { $Strings.statusFailed }
            'skipped' { $Strings.statusSkipped }
            default { [string]$item.Status }
        }
        $line = "[$label] $($item.RowId)"
        if ($item.Message) { $line += " - $($item.Message)" }
        Write-FpsLine $line
    }
    if ($Result.Stopped) { Write-FpsLine ([string]::Format($inv, $Strings.applyStopped, $Result.StopReason)) }
    if ($Result.RebootNeeded) { Write-FpsLine $Strings.applyReboot }
}

function Invoke-FpsMain {
    <#
    .SYNOPSIS
      The whole run: detect every row, show the summary, ask, apply.
    .DESCRIPTION
      The first Enter applies the will-fix rows of Split-FpsByRisk's Default
      group. Advanced rows are then listed with their risk notes and applied
      only when the user types the confirmation word. Before the first
      prompt the screen says whether a restore point will be made.
    #>
    $language = Get-FpsLanguage
    $s = Get-FpsStrings -Language $language
    $inv = [Globalization.CultureInfo]::InvariantCulture

    $states = @(foreach ($row in @(Get-FpsCatalogue)) { Get-FpsRowState -Row $row })
    Write-FpsLine (Format-FpsSummary -Rows $states -Language $language)

    $fix = @($states | Where-Object { (Get-FpsMainClass $_) -ceq 'will-fix' })
    if ($fix.Count -eq 0) { return }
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
        Write-FpsMainResult -Result (Invoke-FpsApply -Rows $split.Default -Language $language) -Strings $s
    }

    if ($split.Advanced.Count -gt 0) {
        if (Confirm-FpsAdvanced -Rows $split.Advanced -Strings $s -Language $language) {
            Write-FpsMainResult -Result (Invoke-FpsApply -Rows $split.Advanced -Language $language) -Strings $s
        }
        else {
            Write-FpsLine $s.'main.advancedSkipped'
        }
    }
}
