# Main flow contract (unit U7c of #127). ASCII only.
#
# Main.ps1 is the flow only: header, detect, summary, prompt, apply, closing.
# The real modules are loaded, so every mock has the real parameters, and the
# Summary formatters are the real ones (they are pure). What touches a machine
# is mocked, so the suite needs no registry and no Windows:
#   Get-FpsState -Language                                            (Detect)
#   Invoke-FpsApply -Rows -Language -OnRow [-AllowNoRestorePoint]     (Apply)
#   Get-FpsRestoreCapability -> enabled | disabled | unknown          (Apply)
#   Read-Host, Write-FpsLine, Get-FpsLanguage, Test-FpsOtherUser

BeforeAll {
    $script:runtimeRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).ProviderPath
    foreach ($module in 'Catalogue', 'Detect', 'Summary', 'Journal', 'Apply', 'Main') { . (Join-Path $script:runtimeRoot "$module.ps1") }

    # A state as Get-FpsRowState returns it; the title comes from the entry.
    function script:New-State([string]$Id, [string]$Class = 'will-fix', [string]$Risk = 'low', [string]$RiskNote, [string]$Label, [string]$Restart = 'none') {
        $data = [pscustomobject]@{
            kind = 'tweak'; risk = $Risk; restart = $Restart
            title = [pscustomobject]@{ en = "Title of $Id"; tr = "Baslik $Id" }
            fixed = [pscustomobject]@{ en = "Fixed $Id."; tr = "Tamam $Id." }
        }
        $instance = if ($Label) { 'inst-1' } else { $null }
        $rowId = if ($Label) { "$Id@inst-1" } else { $Id }
        [pscustomobject]@{
            RowId = $rowId; Id = $Id; Instance = $instance; Label = $(if ($Label) { $Label } else { $null }); Class = $Class
            Current = '0'; Target = '1'; TargetValue = 1; Risk = $Risk; RiskNote = $(if ($RiskNote) { $RiskNote } else { $null })
            Restart = $Restart; Error = $null; Entry = [pscustomobject]@{ Id = $Id; Data = $data }
        }
    }
    function script:Format-One([string]$Key, [object[]]$Values) {
        [string]::Format([Globalization.CultureInfo]::InvariantCulture, [string]$script:s.$Key, $Values)
    }
    function script:Get-Screen { ($script:events | Where-Object { $_ -clike 'LINE *' } | ForEach-Object { $_.Substring(5) }) -join "`n" }
    function script:Get-Applied { @($script:events | Where-Object { $_ -clike 'APPLY *' }) }
    function script:Get-Prompts { , @($script:events | Where-Object { $_ -clike 'PROMPT *' } | ForEach-Object { $_.Substring(7) }) }
    # The index of the Read-Host that asked this question, or -1. A question is
    # wrapped: its last line is the Read-Host prompt, the lines before it are printed.
    function script:Find-Question([string]$Text) {
        $wrapped = @(Format-FpsWrapped -Text $Text -Width 78)
        for ($n = $wrapped.Count - 1; $n -lt $script:events.Count; $n++) {
            if ($script:events[$n] -cne "PROMPT $($wrapped[-1])") { continue }
            $ok = $true
            for ($k = 0; $k -lt $wrapped.Count - 1; $k++) {
                if ($script:events[$n - ($wrapped.Count - 1) + $k] -cne "LINE $($wrapped[$k])") { $ok = $false }
            }
            if ($ok) { return $n }
        }
        -1
    }
    function script:Find-Event([string]$Like) {
        for ($n = 0; $n -lt $script:events.Count; $n++) { if ($script:events[$n] -clike $Like) { return $n } }
        -1
    }
}

Describe 'Invoke-FpsMain' {
    BeforeEach {
        $script:events = New-Object 'Collections.Generic.List[string]'
        $script:answers = New-Object 'Collections.Generic.Queue[string]'
        $script:states = @()
        $script:language = 'en'
        $script:capability = 'enabled'
        $script:pointFails = $false      # Apply cannot make a restore point
        $script:failing = @{}            # RowId -> reason code of a row that fails
        $script:reboot = $false
        $script:s = Get-FpsStrings -Language en
        Mock Get-FpsLanguage { $script:language }
        Mock Test-FpsOtherUser { $false }
        Mock Get-FpsState { $script:events.Add("DETECT $Language"); $script:states }
        Mock Get-FpsRestoreCapability { $script:capability }
        Mock Write-FpsLine { foreach ($l in @($Lines)) { $script:events.Add("LINE $l") } }
        Mock Read-Host { $script:events.Add("PROMPT $Prompt"); $script:answers.Dequeue() }
        # Apply as the contract has it: each row is reported through -OnRow as it finishes.
        Mock Invoke-FpsApply {
            $ids = @($Rows | ForEach-Object { $_.RowId }) -join ','
            $script:events.Add("APPLY $ids lang=$Language allow=$([bool]$AllowNoRestorePoint)")
            $stopped = $script:pointFails -and -not $AllowNoRestorePoint
            $out = foreach ($state in $Rows) {
                $status = 'fixed'; $reason = $null; $message = "Fixed $($state.Id)."
                if ($stopped) { $status = 'skipped'; $reason = 'no-restore-point' }
                elseif ($script:failing.ContainsKey($state.RowId)) { $status = 'failed'; $reason = $script:failing[$state.RowId] }
                if ($reason) { $message = Get-FpsReasonText -Code $reason -Language $Language }
                $item = [pscustomobject]@{ RowId = $state.RowId; Status = $status; Message = $message; Reason = $reason; Current = $null; Detail = 'RAW-EXCEPTION-TEXT' }
                $script:events.Add("ROW $($state.RowId)")
                & $OnRow $item
                $item
            }
            $pointState = if ($script:pointFails) { 'unavailable' } else { 'created' }
            [pscustomobject]@{
                Stopped = $stopped; StopReason = $(if ($stopped) { 'restore-point-failed' })
                StopMessage = $(if ($stopped) { Get-FpsReasonText -Code 'restore-point-failed' -Language $Language })
                RestorePointState = $pointState; RebootNeeded = ($script:reboot -and -not $stopped); Rows = @($out)
            }
        }
    }

    Context 'cleanup rows of the default set' {
        It 'runs them on the first Enter, with the settings to fix' {
            $clean = New-State 'cleanup:temp' 'cleanup' 'safe'
            $script:states = @((New-State 'a:fix'), $clean)
            $script:answers.Enqueue('')
            Invoke-FpsMain
            Get-Applied | Should -Be @('APPLY a:fix,cleanup:temp lang=en allow=False')
            (Find-Question (Format-One 'applyPrompt' 2)) | Should -BeGreaterThan -1
        }

        It 'does not announce a restore point when only cleanup rows run' {
            $script:states = @(New-State 'cleanup:temp' 'cleanup' 'safe')
            $script:answers.Enqueue('')
            Invoke-FpsMain
            (Get-Applied).Count | Should -Be 1
            Get-Screen | Should -Not -Match ([regex]::Escape($script:s.'progress.restoreTaking'))
        }

        It 'asks Detect for the default set only' {
            $script:states = @()
            Invoke-FpsMain
            Should -Invoke Get-FpsState -Times 1 -Exactly -ParameterFilter { -not $IncludeOptionalCleanup }
        }
    }

    Context 'the first Enter' {
        It 'applies exactly the will-fix rows that are not advanced, in the UI language' {
            $script:states = @((New-State 'a:fix'), (New-State 'a:right' 'already-right'), (New-State 'a:manual' 'manual'), (New-State 'b:fix' 'will-fix' 'moderate'), (New-State 'c:adv' 'will-fix' 'advanced' 'NOTE'))
            $script:language = 'tr'
            $script:answers.Enqueue(''); $script:answers.Enqueue('')
            Invoke-FpsMain
            $script:events | Should -Contain 'DETECT tr'
            Get-Applied | Should -Be @('APPLY a:fix,b:fix lang=tr allow=False')
        }

        It 'asks with the number of rows that Enter fixes, advanced ones not counted (<Count>)' -ForEach @(
            @{ Count = 1; Key = 'applyPromptOne' }, @{ Count = 2; Key = 'applyPrompt' }
        ) {
            $script:states = @(@(1..$Count | ForEach-Object { New-State "a:fix$_" }) + @(New-State 'c:adv' 'will-fix' 'advanced' 'NOTE'))
            $script:answers.Enqueue('n')
            Invoke-FpsMain
            (Find-Question (Format-One $Key $Count)) | Should -BeGreaterThan -1
        }

        It 'any other input cancels and says nothing was changed (<_>)' -ForEach @('n', 'y', ' ', 'no thanks') {
            $script:states = @((New-State 'a:fix'), (New-State 'c:adv' 'will-fix' 'advanced' 'NOTE'))
            $script:answers.Enqueue($_)
            Invoke-FpsMain
            Should -Invoke Invoke-FpsApply -Times 0 -Exactly
            (Get-Prompts).Count | Should -Be 1 -Because 'a cancel never reaches the advanced rows'
            $script:events[-1] | Should -BeExactly ('LINE ' + $script:s.applyCancelled)
        }

        It 'with nothing to fix it asks nothing, applies nothing and still ends with a closing line' {
            $script:states = @((New-State 'a:right' 'already-right'), (New-State 'a:manual' 'manual'), (New-State 'a:na' 'not-applicable'), (New-State 'a:bad' 'unreadable'))
            Invoke-FpsMain
            Should -Invoke Read-Host -Times 0 -Exactly
            Should -Invoke Invoke-FpsApply -Times 0 -Exactly
            Should -Invoke Get-FpsRestoreCapability -Times 0 -Exactly
            $script:events[-1] | Should -BeExactly ('LINE ' + $script:s.'closing.nothing')
        }
    }

    Context 'advanced rows (decision D-27)' {
        It 'Split-FpsByRisk puts safe, low and moderate in Default and everything else in Advanced' {
            $rows = @((New-State 'a:safe' 'will-fix' 'safe'), (New-State 'a:low' 'will-fix' 'low'), (New-State 'a:mod' 'will-fix' 'moderate'),
                (New-State 'a:adv' 'will-fix' 'advanced'), (New-State 'a:odd' 'will-fix' 'Safe'), (New-State 'a:none' 'will-fix' ''))
            $split = Split-FpsByRisk -Rows $rows
            @($split.Default | ForEach-Object { $_.Id }) | Should -Be @('a:safe', 'a:low', 'a:mod')
            @($split.Advanced | ForEach-Object { $_.Id }) | Should -Be @('a:adv', 'a:odd', 'a:none')
        }

        It 'without advanced rows there is one prompt' {
            $script:states = @((New-State 'a:low'), (New-State 'a:mod' 'will-fix' 'moderate'))
            $script:answers.Enqueue('')
            Invoke-FpsMain
            (Get-Prompts).Count | Should -Be 1
            @(Get-Applied).Count | Should -Be 1
        }

        It 'anything but the word at the second prompt applies no advanced row and says so (<_>)' -ForEach @('', 'n', 'y', 'yess') {
            $script:states = @((New-State 'a:low'), (New-State 'a:adv' 'will-fix' 'advanced' 'NOTE-OF-ADV'))
            $script:answers.Enqueue(''); $script:answers.Enqueue($_)
            Invoke-FpsMain
            (Get-Prompts).Count | Should -Be 2
            Get-Applied | Should -Be @('APPLY a:low lang=en allow=False')
            $script:events | Should -Contain ('LINE ' + $script:s.'main.advancedSkipped')
        }

        It 'the word applies only the advanced rows, shown again with their notes before the question (<_>)' -ForEach @('yes', 'YES', ' yes ') {
            $script:states = @((New-State 'a:low'), (New-State 'a:adv' 'will-fix' 'advanced' 'NOTE-OF-ADV'), (New-State 'b:adv' 'will-fix' 'advanced' 'NOTE-OF-B'))
            $script:answers.Enqueue(''); $script:answers.Enqueue($_)
            Invoke-FpsMain
            Get-Applied | Should -Be @('APPLY a:low lang=en allow=False', 'APPLY a:adv,b:adv lang=en allow=False')
            $between = @($script:events[((Find-Event 'ROW a:low') + 1)..((Find-Event 'APPLY a:adv*') - 1)]) -join "`n"
            foreach ($text in 'Title of a:adv', 'NOTE-OF-ADV', 'Title of b:adv', 'NOTE-OF-B') { $between.Contains($text) | Should -BeTrue -Because "$text is on screen again" }
            (Find-Question (Format-One 'main.advancedPrompt' 2, 'yes')) | Should -BeGreaterThan (Find-Event 'ROW a:low')
        }

        It 'in Turkish the confirmation word is the Turkish one' {
            $script:language = 'tr'
            $word = (Get-FpsStrings -Language tr).'main.advancedWord'
            $word | Should -Not -BeExactly 'yes'
            $script:states = @((New-State 'a:adv' 'will-fix' 'advanced' 'NOTE'))
            $script:answers.Enqueue($word.ToUpperInvariant())
            Invoke-FpsMain
            @(Get-Applied).Count | Should -Be 1
        }

        It 'with only advanced rows the first prompt is skipped and Enter applies nothing' {
            $script:states = @((New-State 'a:adv' 'will-fix' 'advanced' 'NOTE'))
            $script:answers.Enqueue('')
            Invoke-FpsMain
            (Get-Prompts).Count | Should -Be 1
            Should -Invoke Invoke-FpsApply -Times 0 -Exactly
            $script:events[-1] | Should -BeExactly ('LINE ' + $script:s.applyCancelled)
        }
    }

    Context 'restore point' {
        It 'with System Protection on or unknown, Apply is never told to go on without a point (<_>)' -ForEach @('enabled', 'unknown', 'something-new') {
            $script:capability = $_
            $script:states = @((New-State 'a:low'), (New-State 'a:adv' 'will-fix' 'advanced' 'NOTE'))
            $script:answers.Enqueue(''); $script:answers.Enqueue('yes')
            Invoke-FpsMain
            Get-Applied | Should -Be @('APPLY a:low lang=en allow=False', 'APPLY a:adv lang=en allow=False')
            $told = (Get-Screen).Contains($script:s.'main.restoreUnknown'.Substring(0, 40))
            $told | Should -Be ($_ -cne 'enabled')
        }

        It 'with System Protection off the screen says so, the question says so, and only then Apply may go on' {
            $script:capability = 'disabled'
            $script:pointFails = $true
            $script:states = @((New-State 'a:low'), (New-State 'b:low'))
            $script:answers.Enqueue('')
            Invoke-FpsMain
            $said = Find-Event ('LINE ' + $script:s.'main.restoreDisabled'.Substring(0, 40) + '*')
            $said | Should -BeGreaterThan -1
            (Find-Question (Format-One 'prompt.noRestore' 2)) | Should -BeGreaterThan $said
            Get-Applied | Should -Be @('APPLY a:low,b:low lang=en allow=True')
            $screen = Get-Screen
            $screen.Contains($script:s.'prompt.restore'.Substring(0, 30)) | Should -BeFalse -Because 'no point is promised'
            $screen.Contains($script:s.'progress.restoreTaking') | Should -BeFalse
            $screen.Contains($script:s.'closing.undoNoPoint'.Substring(0, 30)) | Should -BeTrue
            $screen.Contains('System Restore, or') | Should -BeFalse -Because 'there is no point to restore to'
        }

        It 'with System Protection off, anything typed still cancels' {
            $script:capability = 'disabled'
            $script:states = @((New-State 'a:low'))
            $script:answers.Enqueue('n')
            Invoke-FpsMain
            Should -Invoke Invoke-FpsApply -Times 0 -Exactly
        }

        It 'with System Protection off and only advanced rows, the sentence comes before their question' {
            $script:capability = 'disabled'
            $script:pointFails = $true
            $script:states = @((New-State 'a:adv' 'will-fix' 'advanced' 'NOTE'))
            $script:answers.Enqueue('yes')
            Invoke-FpsMain
            (Find-Event 'PROMPT *') | Should -BeGreaterThan (Find-Event ('LINE ' + $script:s.'main.restoreDisabled'.Substring(0, 40) + '*'))
            Get-Applied | Should -Be @('APPLY a:adv lang=en allow=True')
        }

        It 'when the point fails unannounced, nothing is forced: it says why and asks again' {
            $script:pointFails = $true
            $script:states = @((New-State 'a:low'))
            $script:answers.Enqueue(''); $script:answers.Enqueue('')
            Invoke-FpsMain
            Get-Applied | Should -Be @('APPLY a:low lang=en allow=False', 'APPLY a:low lang=en allow=True')
            $stop = Find-Event ('LINE ' + (Format-One 'applyStopped' (Get-FpsReasonText -Code 'restore-point-failed')))
            $stop | Should -BeGreaterThan -1
            (Find-Question (Format-One 'prompt.noRestore' 1)) | Should -BeGreaterThan $stop
            $screen = Get-Screen
            $screen.Contains($script:s.'progress.restoreDone') | Should -BeFalse
            $screen | Should -MatchExactly ([regex]::Escape((Format-One 'closing.done' 1, 0)))
            $screen.Contains($script:s.'closing.undoNoPoint'.Substring(0, 30)) | Should -BeTrue
        }

        It 'when the point fails and the user declines, Apply is not called again and nothing was changed' {
            $script:pointFails = $true
            $script:states = @((New-State 'a:low'))
            $script:answers.Enqueue(''); $script:answers.Enqueue('n')
            Invoke-FpsMain
            Get-Applied | Should -Be @('APPLY a:low lang=en allow=False')
            $script:events[-1] | Should -BeExactly ('LINE ' + $script:s.applyCancelled)
        }

        It 'never turns System Protection on itself' {
            $ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $script:runtimeRoot 'Main.ps1'), [ref]$null, [ref]$null)
            $commands = @($ast.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] }, $true) | ForEach-Object { $_.GetCommandName() })
            $commands | Should -Not -Contain 'Enable-ComputerRestore'
            $commands | Should -Not -Contain 'Checkpoint-Computer'
        }
    }

    Context 'no phase is silent' {
        It 'prints header, summary, question, restore point, one line per row as it finishes, closing' {
            $script:states = @((New-State 'a:one'), (New-State 'a:right' 'already-right'), (New-State 'a:two'))
            $script:answers.Enqueue('')
            Invoke-FpsMain
            $order = @(
                'LINE fpstune*', ('LINE ' + $script:s.'header.checking'), 'DETECT en', 'LINE Checked 3 settings.', ('LINE ' + (Format-One 'summary.fixHeading' 2)),
                'PROMPT *', ('LINE ' + $script:s.'progress.restoreTaking'), 'APPLY a:one,a:two*', 'ROW a:one', ('LINE ' + $script:s.'progress.restoreDone'),
                'LINE  `[1/2`] ok * Fixed a:one.', 'ROW a:two', 'LINE  `[2/2`] ok * Fixed a:two.', ('LINE ' + (Format-One 'closing.done' 2, 0)), ('LINE ' + $script:s.'closing.undoNoSite')
            )
            $at = -1
            foreach ($like in $order) {
                $next = Find-Event $like
                $next | Should -BeGreaterThan $at -Because "'$like' comes next; screen was:`n$($script:events -join "`n")"
                $at = $next
            }
            $script:events[-1] | Should -BeExactly ('LINE ' + $script:s.'closing.undoNoSite')
        }

        It 'the closing counts by gain kind only the settings that were fixed' {
            $a = New-State 'power:a'; $a.Entry.Data | Add-Member -NotePropertyName gain -NotePropertyValue @('fps', 'latency')
            $b = New-State 'power:b'; $b.Entry.Data | Add-Member -NotePropertyName gain -NotePropertyValue @('fps')
            $c = New-State 'privacy:c'; $c.Entry.Data | Add-Member -NotePropertyName gain -NotePropertyValue @('privacy')
            $script:states = @($a, $b, $c)
            $script:failing['privacy:c'] = 'not-verified'
            $script:answers.Enqueue('')
            Invoke-FpsMain
            $screen = Get-Screen
            $screen | Should -Match "What you improved:\n  Frame rate: 2 settings\n  Response time: 1 setting\n"
            ($screen -split 'Done:')[1] | Should -Not -MatchExactly 'Privacy:'
        }

        It 'says before the question which game runs, from the same states it hands to Apply' {
            Mock Get-FpsRunningGames { 'mw4' }
            $script:states = @((New-State 'game_mw4:a'), (New-State 'power:b'))
            $script:answers.Enqueue('')
            Invoke-FpsMain
            $line = Find-Event 'LINE mw4 is running*'
            $line | Should -BeGreaterThan -1
            $line | Should -BeLessThan (Find-Event 'PROMPT *')
        }

        It 'a row that was not fixed is named with its reason, never with the raw error text' {
            $script:states = @((New-State 'a:one'), (New-State 'a:bad'))
            $script:failing['a:bad'] = 'not-verified'
            $script:answers.Enqueue('')
            Invoke-FpsMain
            $at = Find-Event 'LINE  `[2/2`] NOT FIXED * Title of a:bad'
            $at | Should -BeGreaterThan -1
            $script:events[$at + 1].Substring(5).Trim() | Should -BeExactly (Get-FpsReasonText -Code 'not-verified')
            $screen = Get-Screen
            $screen.Contains((Format-One 'closing.done' 1, 1)) | Should -BeTrue
            $screen.Contains((Format-One 'closing.failedName' 'Title of a:bad (a:bad)')) | Should -BeTrue
            $screen.Contains('RAW-EXCEPTION-TEXT') | Should -BeFalse
        }

        It 'a per-device row is named with its device' {
            $script:states = @((New-State 'net:rss' 'will-fix' 'low' '' 'Ethernet 2'))
            $script:answers.Enqueue('')
            Invoke-FpsMain
            (Find-Event 'LINE  `[1/1`] ok * Title of net:rss - Ethernet 2') | Should -BeGreaterThan -1
        }

        It 'the closing covers both Apply calls and carries the restart need' {
            $script:states = @((New-State 'a:low'), (New-State 'a:adv' 'will-fix' 'advanced' 'NOTE'))
            $script:reboot = $true
            $script:answers.Enqueue(''); $script:answers.Enqueue('yes')
            Invoke-FpsMain
            $screen = Get-Screen
            $screen.Contains((Format-One 'closing.done' 2, 0)) | Should -BeTrue
            $screen.Contains($script:s.applyReboot) | Should -BeTrue
            @($script:events | Where-Object { $_ -ceq ('LINE ' + $script:s.'progress.restoreTaking') }).Count | Should -Be 1 -Because 'the second Apply call reuses the restore point'
            (Find-Event 'LINE  `[1/1`] ok * Fixed a:adv.') | Should -BeGreaterThan -1
        }

        It 'asks about advanced settings without "too" when Enter had nothing to fix' {
            $script:states = @((New-State 'c:adv' 'will-fix' 'advanced' 'NOTE'))
            $script:answers.Enqueue('yes')
            Invoke-FpsMain
            (Find-Question (Format-One 'main.advancedPromptOnly' 1, 'yes')) | Should -BeGreaterThan -1
            (Find-Question (Format-One 'main.advancedPrompt' 1, 'yes')) | Should -Be -1
            Get-Applied | Should -Be @('APPLY c:adv lang=en allow=False')
        }

        It 'prints the version and the site the bundle carries: header, undo line and site line' {
            $script:FpsReleaseTag = 'v9.8.7'
            $script:FpsSiteUrl = 'https://example.invalid/fpstune'
            try {
                $script:states = @((New-State 'a:one'))
                $script:answers.Enqueue('')
                Invoke-FpsMain
            }
            finally { $script:FpsReleaseTag = ''; $script:FpsSiteUrl = '' }
            $script:events[0] | Should -BeLikeExactly 'LINE fpstune v9.8.7 *https://example.invalid/fpstune'
            $script:events | Should -Contain ('LINE ' + @(Format-FpsWrapped -Text $script:s.'closing.undo')[0])
            $script:events[-1] | Should -BeExactly ('LINE ' + (Format-One 'closing.site' 'https://example.invalid/fpstune'))
        }

        It 'says once that another account approved the elevation, only when it did (<_>)' -ForEach @($true, $false) {
            $other = $_
            Mock Test-FpsOtherUser { $other }.GetNewClosure()
            $script:states = @((New-State 'a:right' 'already-right'))
            Invoke-FpsMain
            $lines = @(Format-FpsWrapped -Text $script:s.'main.otherUser')
            @($script:events | Where-Object { $_ -ceq "LINE $($lines[0])" }).Count | Should -Be ([int]$other)
        }

        It 'keeps every line within 80 columns, question included (<_>)' -ForEach @('en', 'tr') {
            $script:language = $_
            $script:capability = 'unknown'
            Mock Test-FpsOtherUser { $true }
            $long = 'A note that is long enough to need a second line on an eighty column console, and then some more words.'
            $script:states = @((New-State 'a:one'), (New-State 'net:rss' 'will-fix' 'low' '' 'Ethernet 2'), (New-State 'a:bad' 'will-fix' 'moderate' '' '' 'reboot'),
                (New-State 'a:adv' 'will-fix' 'advanced' $long), (New-State 'a:manual' 'manual'), (New-State 'a:right' 'already-right'))
            $script:failing['a:bad'] = 'native-exit'
            $script:reboot = $true
            $script:answers.Enqueue(''); $script:answers.Enqueue((Get-FpsStrings -Language $_).'main.advancedWord')
            Invoke-FpsMain
            @(Get-Applied).Count | Should -Be 2
            foreach ($event in $script:events) {
                if ($event -clike 'LINE *') { $event.Length - 5 | Should -BeLessOrEqual 80 -Because $event }
                if ($event -clike 'PROMPT *') { $event.Length - 7 + 2 | Should -BeLessOrEqual 80 -Because "$event (Read-Host adds a colon and a space)" }
            }
        }

        It 'hands Detect whether another account approved, so per-user settings are left alone (<Other>)' -ForEach @(@{ Other = $true }, @{ Other = $false }) {
            Mock Test-FpsOtherUser { $Other }.GetNewClosure()
            $script:states = @()
            Invoke-FpsMain
            Should -Invoke Get-FpsState -Times 1 -Exactly -ParameterFilter { [bool]$OtherUser -eq $Other }
        }
    }
}

Describe 'main.* strings' {
    It 'en and tr hold the same main.* keys with the same placeholders, and Main.ps1 uses each' {
        $en = Get-FpsStrings -Language en
        $tr = Get-FpsStrings -Language tr
        $keys = @($en.PSObject.Properties.Name | Where-Object { $_ -clike 'main.*' })
        $keys.Count | Should -BeGreaterThan 0
        @($tr.PSObject.Properties.Name | Where-Object { $_ -clike 'main.*' }) | Should -Be $keys
        $used = @([regex]::Matches([IO.File]::ReadAllText((Join-Path $script:runtimeRoot 'Main.ps1')), "'(main\.[A-Za-z]+)'") | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
        $used | Should -Be @($keys | Sort-Object) -Because 'a key nobody prints is a second copy waiting to drift'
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
