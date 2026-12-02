# Main flow (decision D3, unit U7c of #127): detect, summary, prompt, apply.
# Requires Catalogue.ps1, Detect.ps1, Summary.ps1, Journal.ps1 and Apply.ps1 to
# be dot-sourced first. Windows PowerShell 5.1 compatible; ASCII only; defines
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

function Invoke-FpsMain {
    <#
    .SYNOPSIS
      The whole run: detect every row, show the summary, ask once, apply.
    #>
    $language = Get-FpsLanguage
    $s = Get-FpsStrings -Language $language
    $inv = [Globalization.CultureInfo]::InvariantCulture

    $states = @(foreach ($row in @(Get-FpsCatalogue)) { Get-FpsRowState -Row $row })
    Write-FpsLine (Format-FpsSummary -Rows $states -Language $language)

    $fix = @($states | Where-Object { (Get-FpsMainClass $_) -ceq 'will-fix' })
    if ($fix.Count -eq 0) { return }

    $answer = Read-Host ([string]::Format($inv, $s.applyPrompt, $fix.Count))
    if ($answer -cne '') { Write-FpsLine $s.applyCancelled; return }

    $result = Invoke-FpsApply -Rows $fix -Language $language
    foreach ($item in @($result.Rows)) {
        $label = switch -CaseSensitive ([string]$item.Status) {
            'fixed' { $s.statusFixed }
            'failed' { $s.statusFailed }
            'skipped' { $s.statusSkipped }
            default { [string]$item.Status }
        }
        $line = "[$label] $($item.RowId)"
        if ($item.Message) { $line += " - $($item.Message)" }
        Write-FpsLine $line
    }
    if ($result.Stopped) { Write-FpsLine ([string]::Format($inv, $s.applyStopped, $result.StopReason)) }
    if ($result.RebootNeeded) { Write-FpsLine $s.applyReboot }
}
