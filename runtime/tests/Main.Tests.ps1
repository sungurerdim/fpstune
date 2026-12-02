# Main flow contract (unit U7c of #127). ASCII only.
#
# Main.ps1 is the flow only: header, detect, summary, prompt, apply, closing.
# Everything it calls in another module is a stand-in here, so the suite needs
# no registry and no Windows:
#   Get-FpsCatalogue, Get-FpsRowState -Row            (Catalogue, Detect)
#   Format-FpsSummary -Rows -Language                 (Summary)
#   Format-FpsHeader -Language                        (Summary)
#   Format-FpsProgress -Row -Index -Total -Language   (Summary; Row = one Apply result row)
#   Format-FpsClosing -Rows -RebootNeeded -Language   (Summary; Rows = all Apply result rows)
#   Invoke-FpsApply -Rows -Language [-OnRow {param($Row)}]   (Apply)
#   Get-FpsRestoreCapability -> enabled | disabled | unknown   (Apply)
# A state exposes State (will-fix, already-right, manual, not-applicable,
# unreadable), Id, Title, Risk, RiskNote. Strings are the real string files.

BeforeAll {
    $script:runtimeRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).ProviderPath
    # Formatters the flow calls by contract; Summary.ps1 replaces a stand-in it already has.
    function script:Format-FpsHeader { param([string]$Language) throw 'stub: mock the header' }
    function script:Format-FpsProgress { param($Row, [int]$Index, [int]$Total, [string]$Language) throw 'stub: mock the progress line' }
    function script:Format-FpsClosing { param([object[]]$Rows, [bool]$RebootNeeded, [string]$Language) throw 'stub: mock the closing' }
    . (Join-Path $script:runtimeRoot 'Summary.ps1')

    function script:Get-FpsCatalogue { throw 'stub: mock the catalogue' }
    function script:Get-FpsRowState { param($Row) throw 'stub: mock detect' }
    function script:Invoke-FpsApply { param([object[]]$Rows, [string]$Language, [scriptblock]$OnRow) throw 'stub: mock apply' }
    function script:Get-FpsRestoreCapability { throw 'stub: mock the restore point capability' }

    . (Join-Path $script:runtimeRoot 'Main.ps1')

    function script:New-State([string]$Id, [string]$State = 'will-fix', [string]$Risk = 'low', [string]$RiskNote) {
        [pscustomobject]@{ Id = $Id; RowId = $Id; Title = "Title of $Id"; State = $State; Risk = $Risk; RiskNote = $RiskNote; Restart = $null; Label = $null; TargetValue = '1' }
    }
    function script:New-ApplyResult([object[]]$Rows) {
        [pscustomobject]@{
            Stopped = $false; StopReason = $null; RestorePoint = [pscustomobject]@{ Reused = $false }; RebootNeeded = $false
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
        Mock Format-FpsHeader { 'HEADER' }
        Mock Format-FpsProgress { "ROW $($Row.RowId) $Index/$Total" }
        Mock Format-FpsClosing { 'CLOSING ' + (@($Rows | ForEach-Object { $_.RowId }) -join ',') + " reboot=$RebootNeeded" }
        Mock Get-FpsRestoreCapability { 'enabled' }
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
        $script:lines | Should -Contain (Get-FpsStrings -Language en).'main.cancelled'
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

Describe 'Risk split (the first Enter never applies an advanced row)' {
    BeforeEach {
        $script:lines = New-Object 'Collections.Generic.List[string]'
        $script:applied = New-Object 'Collections.Generic.List[object]'
        $script:prompts = New-Object 'Collections.Generic.List[string]'
        $script:answers = New-Object 'Collections.Generic.Queue[string]'
        Mock Get-FpsLanguage { 'en' }
        Mock Get-FpsCatalogue { $script:catalogue }
        Mock Get-FpsRowState { $script:states[$Row.Id] }
        Mock Format-FpsSummary { 'SUMMARY' }
        Mock Format-FpsHeader { 'HEADER' }
        Mock Format-FpsProgress { "ROW $($Row.RowId) $Index/$Total" }
        Mock Format-FpsClosing { 'CLOSING ' + (@($Rows | ForEach-Object { $_.RowId }) -join ',') + " reboot=$RebootNeeded" }
        Mock Get-FpsRestoreCapability { 'enabled' }
        Mock Write-FpsLine { foreach ($l in $Lines) { $script:lines.Add($l) } }
        Mock Read-Host { $script:prompts.Add([string]$Prompt); $script:answers.Dequeue() }
        Mock Invoke-FpsApply { $script:applied.Add([pscustomobject]@{ Ids = @($Rows | ForEach-Object { $_.Id }) }); New-ApplyResult $Rows }
        $script:en = Get-FpsStrings -Language en
    }

    It 'Split-FpsByRisk puts safe, low and moderate in Default and everything else in Advanced' {
        $rows = @((New-State 'a:safe' 'will-fix' 'safe'), (New-State 'a:low' 'will-fix' 'low'), (New-State 'a:mod' 'will-fix' 'moderate'),
            (New-State 'a:adv' 'will-fix' 'advanced'), (New-State 'a:odd' 'will-fix' 'Safe'), (New-State 'a:none' 'will-fix' ''))
        $split = Split-FpsByRisk -Rows $rows
        @($split.Default | ForEach-Object { $_.Id }) | Should -Be @('a:safe', 'a:low', 'a:mod')
        @($split.Advanced | ForEach-Object { $_.Id }) | Should -Be @('a:adv', 'a:odd', 'a:none')
    }

    It 'without advanced rows there is one prompt and no second one' {
        Set-States @((New-State 'a:low' 'will-fix' 'low'), (New-State 'a:mod' 'will-fix' 'moderate'))
        $script:answers.Enqueue('')
        Invoke-FpsMain
        $script:prompts.Count | Should -Be 1
        $script:applied.Count | Should -Be 1
        $script:applied[0].Ids | Should -Be @('a:low', 'a:mod')
    }

    It 'anything but the word at the second prompt applies no advanced row and says so (<_>)' -ForEach @('', 'n', 'y', 'yess') {
        Set-States @((New-State 'a:low' 'will-fix' 'low'), (New-State 'a:adv' 'will-fix' 'advanced' 'NOTE-OF-ADV'))
        $script:answers.Enqueue('')
        $script:answers.Enqueue($_)
        Invoke-FpsMain
        $script:prompts.Count | Should -Be 2
        $script:applied.Count | Should -Be 1
        $script:applied[0].Ids | Should -Be @('a:low')
        $script:lines | Should -Contain $script:en.'main.advancedSkipped'
    }

    It 'the confirmation word applies only the advanced rows, after showing each with its risk note (<_>)' -ForEach @('yes', 'YES', ' yes ') {
        Set-States @((New-State 'a:low' 'will-fix' 'low'), (New-State 'a:adv' 'will-fix' 'advanced' 'NOTE-OF-ADV'), (New-State 'b:adv' 'will-fix' 'advanced' 'NOTE-OF-B'))
        $script:answers.Enqueue('')
        $script:answers.Enqueue($_)
        Invoke-FpsMain
        $script:applied.Count | Should -Be 2
        $script:applied[0].Ids | Should -Be @('a:low')
        $script:applied[1].Ids | Should -Be @('a:adv', 'b:adv')
        $shown = $script:lines -join "`n"
        foreach ($text in 'Title of a:adv', 'NOTE-OF-ADV', 'Title of b:adv', 'NOTE-OF-B') { $shown.Contains($text) | Should -BeTrue -Because "$text is on screen" }
        $shown.Contains('Title of a:low') | Should -BeFalse -Because 'only advanced rows are listed for the second prompt'
        $script:prompts[1].Contains('yes') | Should -BeTrue -Because 'the prompt names the word to type'
    }

    It 'in Turkish the confirmation word is the Turkish one' {
        Mock Get-FpsLanguage { 'tr' }
        $word = (Get-FpsStrings -Language tr).'main.advancedWord'
        $word | Should -Not -BeExactly 'yes'
        Set-States @((New-State 'a:adv' 'will-fix' 'advanced' 'NOTE'))
        $script:answers.Enqueue($word.ToUpperInvariant())
        Invoke-FpsMain
        $script:applied.Count | Should -Be 1
    }

    It 'with only advanced rows the first prompt is skipped and Enter applies nothing' {
        Set-States @((New-State 'a:adv' 'will-fix' 'advanced' 'NOTE'))
        $script:answers.Enqueue('')
        Invoke-FpsMain
        $script:prompts.Count | Should -Be 1
        $script:applied.Count | Should -Be 0
    }

    It 'cancelling the first prompt never reaches the advanced rows' {
        Set-States @((New-State 'a:low' 'will-fix' 'low'), (New-State 'a:adv' 'will-fix' 'advanced' 'NOTE'))
        $script:answers.Enqueue('n')
        Invoke-FpsMain
        $script:prompts.Count | Should -Be 1
        $script:applied.Count | Should -Be 0
    }

    It 'shows the title in the UI language when a state carries an en and tr pair' {
        $state = New-State 'a:adv' 'will-fix' 'advanced'
        $state.Title = [pscustomobject]@{ en = 'EN-TITLE'; tr = 'TR-TITLE' }
        $state.RiskNote = [pscustomobject]@{ en = 'EN-NOTE'; tr = 'TR-NOTE' }
        $state.Label = 'Ethernet'
        Set-States @($state)
        Mock Get-FpsLanguage { 'tr' }
        $script:answers.Enqueue('')
        Invoke-FpsMain
        $shown = $script:lines -join "`n"
        $shown.Contains('TR-TITLE - Ethernet') | Should -BeTrue
        $shown.Contains('TR-NOTE') | Should -BeTrue
        $shown.Contains('EN-TITLE') | Should -BeFalse
    }
}

Describe 'Restore point before the prompt' {
    BeforeEach {
        $script:events = New-Object 'Collections.Generic.List[string]'
        Mock Get-FpsLanguage { 'en' }
        Mock Get-FpsCatalogue { $script:catalogue }
        Mock Get-FpsRowState { $script:states[$Row.Id] }
        Mock Format-FpsSummary { 'SUMMARY' }
        Mock Format-FpsHeader { 'HEADER' }
        Mock Format-FpsProgress { "ROW $($Row.RowId) $Index/$Total" }
        Mock Format-FpsClosing { 'CLOSING ' + (@($Rows | ForEach-Object { $_.RowId }) -join ',') + " reboot=$RebootNeeded" }
        Mock Get-FpsRestoreCapability { 'enabled' }
        Mock Write-FpsLine { foreach ($l in $Lines) { $script:events.Add("LINE $l") } }
        Mock Read-Host { $script:events.Add("PROMPT $Prompt"); '' }
        Mock Invoke-FpsApply { $script:events.Add('APPLY ' + (@($Rows | ForEach-Object { $_.Id }) -join ',')); New-ApplyResult $Rows }
        $script:en = Get-FpsStrings -Language en
        Set-States @((New-State 'a:low' 'will-fix' 'low'))
    }

    It 'says before the prompt what will happen when the capability is <Capability>' -ForEach @(
        @{ Capability = 'enabled'; Line = 'main.restoreEnabled'; Prompt = 'main.prompt' },
        @{ Capability = 'disabled'; Line = 'main.restoreDisabled'; Prompt = 'main.promptNoRestore' },
        @{ Capability = 'unknown'; Line = 'main.restoreUnknown'; Prompt = 'main.prompt' },
        @{ Capability = 'something-new'; Line = 'main.restoreUnknown'; Prompt = 'main.prompt' }
    ) {
        Mock Get-FpsRestoreCapability { $Capability }
        Invoke-FpsMain
        $line = $script:events.IndexOf('LINE ' + $script:en.$Line)
        $prompt = $script:events.IndexOf('PROMPT ' + [string]::Format($script:en.$Prompt, 1))
        $line | Should -BeGreaterThan -1 -Because "the screen says: $($script:en.$Line)"
        $prompt | Should -BeGreaterThan $line -Because 'the user reads it before answering'
        $script:events.IndexOf('APPLY a:low') | Should -BeGreaterThan $prompt -Because 'the same Enter still applies'
    }

    It 'the three sentences and the two prompts are different texts' {
        $texts = @('main.restoreEnabled', 'main.restoreDisabled', 'main.restoreUnknown', 'main.prompt', 'main.promptNoRestore' | ForEach-Object { $script:en.$_ })
        @($texts | Sort-Object -Unique).Count | Should -Be 5
    }

    It 'with System Protection off, typing anything still cancels' {
        Mock Get-FpsRestoreCapability { 'disabled' }
        Mock Read-Host { 'n' }
        Invoke-FpsMain
        Should -Invoke Invoke-FpsApply -Times 0 -Exactly
    }

    It 'with only advanced rows the sentence still comes before their prompt' {
        Set-States @((New-State 'a:adv' 'will-fix' 'advanced' 'NOTE'))
        Mock Get-FpsRestoreCapability { 'disabled' }
        Invoke-FpsMain
        $line = $script:events.IndexOf('LINE ' + $script:en.'main.restoreDisabled')
        $line | Should -BeGreaterThan -1
        @($script:events | Where-Object { $_ -clike 'PROMPT *' }).Count | Should -Be 1
        $script:events.FindIndex([Predicate[string]] { param($e) $e -clike 'PROMPT *' }) | Should -BeGreaterThan $line
    }

    It 'does not ask for the capability when there is nothing to fix' {
        Set-States @((New-State 'a:right' 'already-right'))
        Invoke-FpsMain
        Should -Invoke Get-FpsRestoreCapability -Times 0 -Exactly
    }

    It 'never turns System Protection on itself' {
        $ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $script:runtimeRoot 'Main.ps1'), [ref]$null, [ref]$null)
        $commands = @($ast.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] }, $true) | ForEach-Object { $_.GetCommandName() })
        $commands | Should -Not -Contain 'Enable-ComputerRestore'
        $commands | Should -Not -Contain 'Checkpoint-Computer'
    }
}

Describe 'Phases are not silent' {
    BeforeEach {
        $script:events = New-Object 'Collections.Generic.List[string]'
        $script:answers = New-Object 'Collections.Generic.Queue[string]'
        $script:reboot = $false
        $script:restorePoint = [pscustomobject]@{ Reused = $false }
        Mock Get-FpsLanguage { 'tr' }
        Mock Get-FpsCatalogue { $script:catalogue }
        Mock Get-FpsRowState { $script:events.Add("DETECT $($Row.Id)"); $script:states[$Row.Id] }
        Mock Get-FpsRestoreCapability { 'enabled' }
        Mock Format-FpsSummary { 'SUMMARY' }
        Mock Format-FpsHeader { "HEADER $Language" }
        Mock Format-FpsProgress { "ROW $($Row.RowId) $Index/$Total $Language" }
        Mock Format-FpsClosing { 'CLOSING ' + (@($Rows | ForEach-Object { $_.RowId }) -join ',') + " reboot=$RebootNeeded $Language" }
        Mock Write-FpsLine { foreach ($l in $Lines) { $script:events.Add("LINE $l") } }
        Mock Read-Host { $script:events.Add('PROMPT'); $script:answers.Dequeue() }
        # Apply as the contract has it: each row is reported through -OnRow as it finishes.
        Mock Invoke-FpsApply {
            $result = New-ApplyResult $Rows
            $result.RebootNeeded = $script:reboot
            $result.RestorePoint = $script:restorePoint
            foreach ($item in $result.Rows) {
                $script:events.Add("APPLY $($item.RowId)")
                if ($OnRow) { & $OnRow $item }
            }
            $result
        }
        $script:tr = Get-FpsStrings -Language tr
    }

    It 'prints header, restore point line, one line per row as it is applied, then the closing' {
        Set-States @((New-State 'a:one'), (New-State 'a:right' 'already-right'), (New-State 'a:two'))
        $script:answers.Enqueue('')
        Invoke-FpsMain
        $script:events | Should -Be @(
            'LINE HEADER tr',
            'DETECT a:one', 'DETECT a:right', 'DETECT a:two',
            'LINE SUMMARY',
            ('LINE ' + $script:tr.'main.restoreEnabled'),
            'PROMPT',
            ('LINE ' + $script:tr.'main.restoreTaking'),
            'APPLY a:one', 'LINE ROW a:one 1/2 tr',
            'APPLY a:two', 'LINE ROW a:two 2/2 tr',
            'LINE CLOSING a:one,a:two reboot=False tr'
        )
    }

    It 'the closing covers both Apply calls and carries the restart need' {
        Set-States @((New-State 'a:low'), (New-State 'a:adv' 'will-fix' 'advanced' 'NOTE'))
        $script:reboot = $true
        $script:answers.Enqueue('')
        $script:answers.Enqueue($script:tr.'main.advancedWord')
        Invoke-FpsMain
        $script:events[-1] | Should -BeExactly 'LINE CLOSING a:low,a:adv reboot=True tr'
        @($script:events | Where-Object { $_ -ceq ('LINE ' + $script:tr.'main.restoreTaking') }).Count | Should -Be 1 -Because 'the second Apply call reuses the restore point'
        $script:events | Should -Contain 'LINE ROW a:adv 1/1 tr'
    }

    It 'with nothing to fix it still ends with the closing lines' {
        Set-States @((New-State 'a:right' 'already-right'))
        Invoke-FpsMain
        $script:events | Should -Be @('LINE HEADER tr', 'DETECT a:right', 'LINE SUMMARY', 'LINE CLOSING  reboot=False tr')
    }

    It 'with System Protection off it does not announce a restore point' {
        Set-States @((New-State 'a:one'))
        Mock Get-FpsRestoreCapability { 'disabled' }
        $script:restorePoint = $null
        $script:answers.Enqueue('')
        Invoke-FpsMain
        $script:events | Should -Not -Contain ('LINE ' + $script:tr.'main.restoreTaking')
        $script:events | Should -Not -Contain ('LINE ' + $script:tr.'main.restoreNone')
    }

    It 'says so when a restore point was expected and Apply reports none' {
        Set-States @((New-State 'a:one'))
        Mock Get-FpsRestoreCapability { 'unknown' }
        $script:restorePoint = $null
        $script:answers.Enqueue('')
        Invoke-FpsMain
        $none = $script:events.IndexOf('LINE ' + $script:tr.'main.restoreNone')
        $none | Should -BeGreaterThan $script:events.IndexOf('LINE ROW a:one 1/1 tr')
        $none | Should -BeLessThan ($script:events.Count - 1) -Because 'the closing stays last'
    }
}

Describe 'An Apply without -OnRow' {
    BeforeAll {
        function script:Invoke-FpsApply { param([object[]]$Rows, [string]$Language) throw 'stub: mock apply' }
    }

    It 'still gets one line per row, printed after the call' {
        $script:events = New-Object 'Collections.Generic.List[string]'
        Mock Get-FpsLanguage { 'en' }
        Mock Get-FpsCatalogue { $script:catalogue }
        Mock Get-FpsRowState { $script:states[$Row.Id] }
        Mock Get-FpsRestoreCapability { 'enabled' }
        Mock Format-FpsSummary { 'SUMMARY' }
        Mock Format-FpsHeader { 'HEADER' }
        Mock Format-FpsProgress { "ROW $($Row.RowId) $Index/$Total" }
        Mock Format-FpsClosing { 'CLOSING' }
        Mock Write-FpsLine { foreach ($l in $Lines) { $script:events.Add("LINE $l") } }
        Mock Read-Host { '' }
        Mock Invoke-FpsApply { New-ApplyResult $Rows }
        Set-States @((New-State 'a:one'), (New-State 'a:two'))
        Invoke-FpsMain
        $script:events | Should -Contain 'LINE ROW a:one 1/2'
        $script:events | Should -Contain 'LINE ROW a:two 2/2'
        $script:events[-1] | Should -BeExactly 'LINE CLOSING'
    }
}

Describe 'main.* strings' {
    It 'en and tr hold the same main.* keys with the same placeholders' {
        $en = Get-FpsStrings -Language en
        $tr = Get-FpsStrings -Language tr
        $keys = @($en.PSObject.Properties.Name | Where-Object { $_ -clike 'main.*' })
        $keys.Count | Should -BeGreaterThan 0
        @($tr.PSObject.Properties.Name | Where-Object { $_ -clike 'main.*' }) | Should -Be $keys
        $used = @([regex]::Matches([IO.File]::ReadAllText((Join-Path $script:runtimeRoot 'Main.ps1')), "'(main\.[A-Za-z]+)'") | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
        $used.Count | Should -BeGreaterThan 0
        foreach ($key in $used) { $keys | Should -Contain $key -Because "Main.ps1 prints $key" }
        foreach ($key in $keys) {
            $a = @([regex]::Matches($en.$key, '\{[0-9]\}') | ForEach-Object { $_.Value } | Sort-Object -Unique)
            $b = @([regex]::Matches($tr.$key, '\{[0-9]\}') | ForEach-Object { $_.Value } | Sort-Object -Unique)
            $b | Should -Be $a -Because "$key takes the same values in both languages"
            $tr.$key | Should -Not -BeNullOrEmpty
        }
    }
}

Describe 'Test-FpsOtherUser (elevation approved by another account)' {
    BeforeEach {
        $script:savedSid = $env:FPSTUNE_USER_SID
        Mock Get-FpsUserSid { 'S-1-5-21-1-2-3-500' }
    }
    AfterEach {
        if ($null -eq $script:savedSid) { Remove-Item Env:\FPSTUNE_USER_SID -ErrorAction SilentlyContinue } else { $env:FPSTUNE_USER_SID = $script:savedSid }
    }

    It 'is <Expected> when the bootstrap passed <Name>' -ForEach @(
        @{ Name = 'no SID (started already elevated)'; Passed = $null; Expected = $false },
        @{ Name = 'the same SID'; Passed = 'S-1-5-21-1-2-3-500'; Expected = $false },
        @{ Name = 'the SID of another account'; Passed = 'S-1-5-21-1-2-3-1001'; Expected = $true }
    ) {
        if ($null -eq $Passed) { Remove-Item Env:\FPSTUNE_USER_SID -ErrorAction SilentlyContinue } else { $env:FPSTUNE_USER_SID = $Passed }
        $result = Test-FpsOtherUser
        $result | Should -BeOfType [bool]
        $result | Should -Be $Expected
    }
}
