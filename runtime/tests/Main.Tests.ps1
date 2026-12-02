# Main flow contract (unit U7c of #127). ASCII only.
#
# Main.ps1 is the flow only: detect, summary, prompt, apply, result lines.
# Everything it calls in another module is a stand-in here, so the suite needs
# no registry and no Windows:
#   Get-FpsCatalogue, Get-FpsRowState -Row            (Catalogue, Detect)
#   Format-FpsSummary -Rows -Language                 (Summary)
#   Invoke-FpsApply -Rows -Language                   (Apply)
# A state exposes State (will-fix, already-right, manual, not-applicable,
# unreadable), Id, Title, Risk, RiskNote. Strings are the real string files.

BeforeAll {
    $script:runtimeRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).ProviderPath
    . (Join-Path $script:runtimeRoot 'Summary.ps1')

    function script:Get-FpsCatalogue { throw 'stub: mock the catalogue' }
    function script:Get-FpsRowState { param($Row) throw 'stub: mock detect' }
    function script:Invoke-FpsApply { param([object[]]$Rows, [string]$Language) throw 'stub: mock apply' }

    . (Join-Path $script:runtimeRoot 'Main.ps1')

    function script:New-State([string]$Id, [string]$State = 'will-fix', [string]$Risk = 'low', [string]$RiskNote) {
        [pscustomobject]@{ Id = $Id; RowId = $Id; Title = "Title of $Id"; State = $State; Risk = $Risk; RiskNote = $RiskNote; Restart = $null; Label = $null; TargetValue = '1' }
    }
    function script:New-ApplyResult([object[]]$Rows) {
        [pscustomobject]@{
            Stopped = $false; StopReason = $null; RestorePoint = $null; RebootNeeded = $false
            Rows = @($Rows | ForEach-Object { [pscustomobject]@{ RowId = $_.Id; Status = 'fixed'; Message = "done $($_.Id)"; Reason = $null } })
        }
    }
    # The states the mocked detect hands out, one per catalogue row.
    function script:Set-States([object[]]$States) {
        $script:states = @{}
        foreach ($s in $States) { $script:states[$s.Id] = $s }
        $script:catalogue = @($States | ForEach-Object { [pscustomobject]@{ Id = $_.Id } })
    }
}

Describe 'Invoke-FpsMain' {
    BeforeEach {
        $script:lines = New-Object 'Collections.Generic.List[string]'
        $script:applied = New-Object 'Collections.Generic.List[object]'
        Mock Get-FpsLanguage { 'en' }
        Mock Get-FpsCatalogue { $script:catalogue }
        Mock Get-FpsRowState { $script:states[$Row.Id] }
        Mock Format-FpsSummary { 'SUMMARY' }
        Mock Write-FpsLine { foreach ($l in $Lines) { $script:lines.Add($l) } }
        Mock Invoke-FpsApply { $script:applied.Add([pscustomobject]@{ Ids = @($Rows | ForEach-Object { $_.Id }); Language = $Language }); New-ApplyResult $Rows }
    }

    It 'Enter applies exactly the will-fix rows and passes the language to Apply' {
        Set-States @((New-State 'a:fix'), (New-State 'a:right' 'already-right'), (New-State 'a:manual' 'manual'), (New-State 'b:fix'))
        Mock Get-FpsLanguage { 'tr' }
        Mock Read-Host { '' }
        Invoke-FpsMain
        Should -Invoke Read-Host -Times 1 -Exactly
        $script:applied.Count | Should -Be 1
        $script:applied[0].Ids | Should -Be @('a:fix', 'b:fix')
        $script:applied[0].Language | Should -BeExactly 'tr'
        Should -Invoke Format-FpsSummary -Times 1 -Exactly -ParameterFilter { $Language -ceq 'tr' -and @($Rows).Count -eq 4 }
    }

    It 'any other input cancels and says nothing was changed (<_>)' -ForEach @('n', 'y', ' ', 'no thanks') {
        Set-States @((New-State 'a:fix'))
        $answer = $_
        Mock Read-Host { $answer }.GetNewClosure()
        Invoke-FpsMain
        Should -Invoke Invoke-FpsApply -Times 0 -Exactly
        $script:lines | Should -Contain (Get-FpsStrings -Language en).applyCancelled
    }

    It 'with nothing to fix it asks nothing and applies nothing' {
        Set-States @((New-State 'a:right' 'already-right'), (New-State 'a:manual' 'manual'), (New-State 'a:na' 'not-applicable'), (New-State 'a:bad' 'unreadable'))
        Mock Read-Host { throw 'must not prompt' }
        Invoke-FpsMain
        Should -Invoke Invoke-FpsApply -Times 0 -Exactly
        $script:lines | Should -Contain 'SUMMARY'
    }

    It 'reads the class from Class when a state has no State property' {
        $old = [pscustomobject]@{ Id = 'a:old'; RowId = 'a:old'; Class = 'will-fix'; Risk = 'low' }
        Set-States @($old)
        Mock Read-Host { '' }
        Invoke-FpsMain
        $script:applied[0].Ids | Should -Be @('a:old')
    }
}
