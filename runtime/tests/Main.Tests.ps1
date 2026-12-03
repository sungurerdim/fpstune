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
    foreach ($module in 'Catalogue', 'Detect', 'Summary', 'doctor/Report', 'Journal', 'Apply', 'Main') { . (Join-Path $script:runtimeRoot "$module.ps1") }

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
    # The last line printed before the closing menu (a blank line leads it in),
    # or the last event when the menu was not shown.
    function script:Get-ClosingEnd {
        $at = $script:events.IndexOf("LINE $($script:s.'menu.heading')")
        if ($at -lt 0) { return $script:events[-1] }
        $script:events[$at - 2]
    }
    # The index of the Read-Host of the n-th closing menu (0 is the first), or -1.
    function script:Find-Menu([int]$Nth = 0) {
        $seen = -1
        for ($n = 0; $n -lt $script:events.Count; $n++) {
            if ($script:events[$n] -cne "PROMPT $($script:s.'menu.question')") { continue }
            $seen++
            if ($seen -eq $Nth) { return $n }
        }
        -1
    }
    # The words the n-th closing menu offers, in order.
    function script:Get-MenuWords([int]$Nth = 0) {
        $end = Find-Menu $Nth
        $words = @()
        for ($n = $end - 1; $n -ge 0 -and $script:events[$n] -cne "LINE $($script:s.'menu.heading')"; $n--) {
            if ($script:events[$n] -cmatch '^LINE   (\S+)') { $words = @($Matches[1]) + $words }
        }
        , $words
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
        # A question no test queued an answer for is answered with Enter.
        Mock Read-Host { $script:events.Add("PROMPT $Prompt"); if ($script:answers.Count -gt 0) { $script:answers.Dequeue() } else { '' } }
        Mock Copy-FpsReport { }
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
            $script:events | Should -Contain ('LINE ' + $script:s.'closing.nothing')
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

        It 'without advanced rows there is one prompt before the changes' {
            $script:states = @((New-State 'a:low'), (New-State 'a:mod' 'will-fix' 'moderate'))
            $script:answers.Enqueue('')
            Invoke-FpsMain
            (Get-Prompts).Count | Should -Be 2 -Because 'the fix question, then the closing menu'
            @(Get-Applied).Count | Should -Be 1
        }

        It 'anything but the word at the second prompt applies no advanced row and says so (<_>)' -ForEach @('', 'n', 'y', 'yess') {
            $script:states = @((New-State 'a:low'), (New-State 'a:adv' 'will-fix' 'advanced' 'NOTE-OF-ADV'))
            $script:answers.Enqueue(''); $script:answers.Enqueue($_)
            Invoke-FpsMain
            (Get-Prompts).Count | Should -Be 3 -Because 'the fix question, the advanced question, then the closing menu'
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
            (Get-ClosingEnd) | Should -BeExactly ('LINE ' + $script:s.'closing.undoNoSite')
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
            Mock Get-FpsRunningGames { 'abc' }
            $script:states = @((New-State 'game_abc:a'), (New-State 'power:b'))
            $script:answers.Enqueue('')
            Invoke-FpsMain
            $line = Find-Event 'LINE abc is running*'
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

        It 'a fixed per-device row prints its device, then its fixed sentence' {
            $script:states = @((New-State 'net:rss' 'will-fix' 'low' '' 'Ethernet 2'))
            $script:answers.Enqueue('')
            Invoke-FpsMain
            (Find-Event 'LINE  `[1/1`] ok * Ethernet 2: Fixed net:rss.') | Should -BeGreaterThan -1
        }

        It 'a per-device row that was not fixed is named with its device' {
            $script:states = @((New-State 'net:rss' 'will-fix' 'low' '' 'Ethernet 2'))
            $script:failing['net:rss@inst-1'] = 'apply-error'
            $script:answers.Enqueue('')
            Invoke-FpsMain
            (Find-Event 'LINE  `[1/1`] NOT FIXED * Title of net:rss - Ethernet 2') | Should -BeGreaterThan -1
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
            (Get-ClosingEnd) | Should -BeExactly ('LINE ' + (Format-One 'closing.site' 'https://example.invalid/fpstune'))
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

        It 'prints the steps of the manual settings last, however the run ends (<Name>)' -ForEach @(
            @{ Name = 'applied'; Fix = $true; Answer = ''; Before = 'closing.done' }
            @{ Name = 'cancelled'; Fix = $true; Answer = 'n'; Before = 'applyCancelled' }
            @{ Name = 'nothing to fix'; Fix = $false; Answer = $null; Before = 'closing.nothing' }
        ) {
            $script:states = @(New-State 'a:manual' 'manual')
            if ($Fix) { $script:states += New-State 'a:one' }
            if ($null -ne $Answer) { $script:answers.Enqueue($Answer) }
            Invoke-FpsMain
            $steps = Find-Event ('LINE ' + $script:s.'manual.stepsNote')
            $steps | Should -BeGreaterThan (Find-Event ('LINE ' + (Format-One $Before 1, 0)))
            $script:events[$steps - 1] | Should -BeExactly ('LINE ' + (Format-One 'summary.manualHeading' 1))
            $script:events[$steps + 1] | Should -BeExactly 'LINE  - Title of a:manual'
            (Get-ClosingEnd) | Should -BeExactly ('LINE     ' + $script:s.manualNoSteps)
            @($script:events | Where-Object { $_ -ceq ('LINE     ' + $script:s.manualNoSteps) }).Count | Should -Be 1 -Because 'the summary lists a manual setting by title only'
        }

        It 'hands Detect whether another account approved, so per-user settings are left alone (<Other>)' -ForEach @(@{ Other = $true }, @{ Other = $false }) {
            Mock Test-FpsOtherUser { $Other }.GetNewClosure()
            $script:states = @()
            Invoke-FpsMain
            Should -Invoke Get-FpsState -Times 1 -Exactly -ParameterFilter { [bool]$OtherUser -eq $Other }
        }
    }
}

Describe 'the report copy at the end of a run (#130 U3)' {
    BeforeEach {
        $script:events = New-Object 'Collections.Generic.List[string]'
        $script:answers = New-Object 'Collections.Generic.Queue[string]'
        $script:s = Get-FpsStrings -Language en
        $script:copied = $null
        $script:copyThrows = $false
        $script:failing = @{}
        $one = New-State 'a:one'; $one.Entry.Data | Add-Member -NotePropertyName revert -NotePropertyValue 'REVERT-COMMAND-OF-ONE'
        $two = New-State 'net:two' 'will-fix' 'low' '' 'Ethernet 2'; $two.Entry.Data | Add-Member -NotePropertyName revert -NotePropertyValue 'REVERT-COMMAND-OF-TWO $Instance'
        $bad = New-State 'a:bad'; $bad.Entry.Data | Add-Member -NotePropertyName revert -NotePropertyValue 'REVERT-COMMAND-OF-BAD'
        $script:states = @($one, $two, $bad, (New-State 'a:unread' 'unreadable'))
        $script:failing['a:bad'] = 'not-verified'
        Mock Get-FpsLanguage { 'en' }
        Mock Test-FpsOtherUser { $false }
        Mock Get-FpsState { $script:states }
        Mock Get-FpsRestoreCapability { 'enabled' }
        Mock Write-FpsLine { foreach ($l in @($Lines)) { $script:events.Add("LINE $l") } }
        Mock Read-Host { $script:events.Add("PROMPT $Prompt"); if ($script:answers.Count -gt 0) { $script:answers.Dequeue() } else { '' } }
        Mock Test-FpsCleanupOffered { $false }
        Mock Copy-FpsReport { if ($script:copyThrows) { throw 'clipboard is busy' }; $script:copied = @($Lines) }
        Mock Invoke-FpsApply {
            $out = foreach ($state in $Rows) {
                $reason = $script:failing[$state.RowId]
                $item = [pscustomobject]@{ RowId = $state.RowId; Status = $(if ($reason) { 'failed' } else { 'fixed' }); Message = "Fixed $($state.Id)."; Reason = $reason; Current = $null; Detail = 'RAW-EXCEPTION-TEXT' }
                & $OnRow $item
                $item
            }
            [pscustomobject]@{ Stopped = $false; RestorePointState = 'created'; RebootNeeded = $true; Rows = @($out) }
        }
        # The closing menu that offers the report, or -1.
        function script:Find-Copy {
            if ((Find-Menu) -ge 0 -and (Get-MenuWords) -ccontains $script:s.'main.copyWord') { return (Find-Menu) }
            -1
        }
    }

    It 'asks after the closing lines, and its word copies a report that holds every changed setting and its revert text (<_>)' -ForEach @('c', ' C ') {
        $script:answers.Enqueue(''); $script:answers.Enqueue($_)
        Invoke-FpsMain
        (Find-Copy) | Should -BeGreaterThan ($script:events.IndexOf('LINE ' + [string]::Format($script:s.'closing.done', 2, 1)))
        Should -Invoke Copy-FpsReport -Times 1 -Exactly
        $text = $script:copied -join "`n"
        foreach ($need in 'Title of a:one (a:one)', 'REVERT-COMMAND-OF-ONE', 'Title of net:two - Ethernet 2 (net:two)', 'REVERT-COMMAND-OF-TWO $Instance', 'inst-1', 'Title of a:bad (a:bad)', '[not-verified]', '(a:unread)', $script:s.applyReboot) {
            $text.Contains($need) | Should -BeTrue -Because $need
        }
        $text.Contains('REVERT-COMMAND-OF-BAD') | Should -BeFalse -Because 'a setting that was not changed has nothing to undo'
        $text.Contains('RAW-EXCEPTION-TEXT') | Should -BeFalse
        $script:events[-1] | Should -BeExactly ('LINE ' + $script:s.'main.copied')
        (Find-Menu 1) | Should -Be -1 -Because 'nothing else was on offer, so the run ends'
    }

    It 'ends the run with one question that offers the report, the cleanup and the doctor together' {
        Mock Test-FpsCleanupOffered { $true }
        Mock Test-FpsDoctorOffered { $true }
        Mock Invoke-FpsCleanup { $script:events.Add('CLEANUP') }
        Mock Invoke-FpsDoctor { $script:events.Add('DOCTOR') }
        $script:answers.Enqueue('')
        Invoke-FpsMain
        (Get-Prompts).Count | Should -Be 2 -Because 'the fix question, then one closing menu'
        (Get-MenuWords) | Should -Be @($script:s.'main.copyWord', $script:s.'main.cleanWord', $script:s.'doctor.word')
        (Find-Menu) | Should -Be ($script:events.Count - 1)
    }

    It 'measures first when the doctor word is typed at the fix question, then asks the same question again without that offer' {
        Mock Test-FpsDoctorOffered { $true }
        Mock Invoke-FpsDoctor { $script:events.Add("DOCTOR baseline=$([bool]$Baseline)") }
        foreach ($a in ' D ', 'd') { $script:answers.Enqueue($a) }
        Invoke-FpsMain
        @($script:events | Where-Object { $_ -ceq 'DOCTOR baseline=True' }).Count | Should -Be 1
        @($script:events | Where-Object { $_ -clike 'LINE To measure your game first*' }).Count | Should -Be 1 -Because 'the second question no longer offers it'
        @($script:events | Where-Object { $_ -clike 'APPLY *' }).Count | Should -Be 0 -Because 'the second d is not Enter, so nothing is fixed'
    }

    It 'does not offer to measure first in a bundle without the doctor' {
        $script:answers.Enqueue('')
        Invoke-FpsMain
        Get-Screen | Should -Not -Match ([regex]::Escape('measure your game first'))
    }

    It 'takes a used choice off the menu, and the doctor ends the run' {
        Mock Test-FpsCleanupOffered { $true }
        Mock Test-FpsDoctorOffered { $true }
        Mock Invoke-FpsCleanup { $script:events.Add('CLEANUP') }
        Mock Invoke-FpsDoctor { $script:events.Add('DOCTOR') }
        foreach ($a in '', 'c', ' Clean ', 'D') { $script:answers.Enqueue($a) }
        Invoke-FpsMain
        (Get-MenuWords 1) | Should -Be @($script:s.'main.cleanWord', $script:s.'doctor.word')
        (Get-MenuWords 2) | Should -Be @($script:s.'doctor.word')
        $script:events.IndexOf('CLEANUP') | Should -BeGreaterThan (Find-Menu 1)
        $script:events[-1] | Should -BeExactly 'DOCTOR'
        (Find-Menu 3) | Should -Be -1
    }

    It 'shows the menu again on an answer it does not know, and does nothing' {
        $script:answers.Enqueue(''); $script:answers.Enqueue('copy'); $script:answers.Enqueue('')
        Invoke-FpsMain
        (Find-Menu 1) | Should -BeGreaterThan (Find-Menu 0)
        (Get-MenuWords 1) | Should -Be (Get-MenuWords 0)
        Should -Invoke Copy-FpsReport -Times 0 -Exactly
    }

    It 'keeps the report on the menu when the clipboard refused, so it can be tried again' {
        $script:copyThrows = $true
        $script:answers.Enqueue(''); $script:answers.Enqueue('c'); $script:answers.Enqueue('')
        Invoke-FpsMain
        (Get-MenuWords 1) | Should -Be @($script:s.'main.copyWord')
    }

    It 'copies nothing on any other answer (<_>)' -ForEach @('', 'n', 'copy') {
        $script:answers.Enqueue(''); $script:answers.Enqueue($_)
        Invoke-FpsMain
        (Find-Copy) | Should -BeGreaterThan -1
        Should -Invoke Copy-FpsReport -Times 0 -Exactly
    }

    It 'says so when the clipboard refuses, and does not stop the run' {
        $script:copyThrows = $true
        $script:answers.Enqueue(''); $script:answers.Enqueue('c')
        { Invoke-FpsMain } | Should -Not -Throw
        $script:events | Should -Contain ('LINE ' + $script:s.'main.copyFailed')
    }

    It 'does not ask when nothing was applied (<Name>)' -ForEach @(@{ Name = 'cancelled'; Answer = 'n' }, @{ Name = 'nothing to fix'; Answer = $null }) {
        if ($null -eq $Answer) { $script:states = @(New-State 'a:right' 'already-right') } else { $script:answers.Enqueue($Answer) }
        Invoke-FpsMain
        (Find-Copy) | Should -Be -1
        Should -Invoke Copy-FpsReport -Times 0 -Exactly
    }

    It 'writes no file: the report goes to the clipboard only' {
        $ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $script:runtimeRoot 'Main.ps1'), [ref]$null, [ref]$null)
        $body = $ast.Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -ceq 'Copy-FpsReport' }, $true)
        $body | Should -Not -BeNullOrEmpty
        @($body.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] }, $true) | ForEach-Object { $_.GetCommandName() }) | Should -Be @('Set-Clipboard')
    }
}

Describe 'the cleanup offer and screen (#133 K1, K2)' {
    BeforeAll {
        function script:New-CleanState([string]$Name, [string]$Group, [string]$Bytes, [bool]$Default = $false, [string]$Caution) {
            $state = New-State "cleanup:$Name" 'cleanup' 'low'
            $state.Current = $Bytes
            $state.Entry.Data.kind = 'cleanup'
            $state.Entry.Data | Add-Member -NotePropertyName group -NotePropertyValue $Group
            $state.Entry.Data | Add-Member -NotePropertyName default -NotePropertyValue $Default
            if ($Caution) {
                $state.Entry.Data | Add-Member -NotePropertyName caution -NotePropertyValue $Caution
                $state.Entry.Data | Add-Member -NotePropertyName riskNote -NotePropertyValue ([pscustomobject]@{ en = "LOSS-OF-$Name."; tr = "KAYIP-$Name." })
            }
            $state
        }
        function script:Find-Caution([string]$Name) { Find-Event "LINE *LOSS-OF-$Name.*" }
    }
    BeforeEach {
        $script:events = New-Object 'Collections.Generic.List[string]'
        $script:answers = New-Object 'Collections.Generic.Queue[string]'
        $script:language = 'en'
        $script:s = Get-FpsStrings -Language en
        $script:hasCleanup = $true
        $script:cleanStates = @(
            (New-CleanState 'temp' 'system' '1288490188' $true)
            (New-CleanState 'thumbs' 'system' '94371840')
            (New-CleanState 'events' 'logs' '-1' $false 'evidence-erasing')
            (New-CleanState 'wer' 'logs' '15728640' $false 'evidence-erasing')
            (New-CleanState 'npm' 'developer' '1610612736')
            (New-CleanState 'docker' 'containers' '-1' $false 'destructive')
            (New-CleanState 'gone' 'developer' '0')
        )
        $script:cleanStates[-1].Class = 'already-right'
        $script:failing = @{}
        Mock Get-FpsLanguage { $script:language }
        Mock Test-FpsOtherUser { $false }
        Mock Test-FpsDoctorOffered { $false }
        Mock Get-FpsCatalogue { if ($script:hasCleanup) { [pscustomobject]@{ Id = 'cleanup:x'; Data = [pscustomobject]@{ kind = 'cleanup' } } }; [pscustomobject]@{ Id = 'power:x'; Data = [pscustomobject]@{ kind = 'tweak' } } }
        Mock Get-FpsState { if ($Kind -ceq 'cleanup') { $script:events.Add("MEASURE optional=$([bool]$IncludeOptionalCleanup)"); return $script:cleanStates }; @() }
        Mock Get-FpsRunningGames { }
        Mock Write-FpsLine { foreach ($l in @($Lines)) { $script:events.Add("LINE $l") } }
        Mock Read-Host { $script:events.Add("PROMPT $Prompt"); if ($script:answers.Count -gt 0) { $script:answers.Dequeue() } else { '' } }
        Mock Invoke-FpsApply {
            $script:events.Add("APPLY $(@($Rows | ForEach-Object { ([string]$_.Id).Split(':')[1] }) -join ',')")
            $out = foreach ($state in $Rows) {
                $bytes = [long]$state.Current
                $failed = $script:failing.ContainsKey($state.RowId)
                $item = [pscustomobject]@{ RowId = $state.RowId; Status = $(if ($failed) { 'failed' } else { 'fixed' }); Reason = $(if ($failed) { 'cleanup-none' })
                    Message = $(if ($failed) { Get-FpsReasonText -Code 'cleanup-none' -Language $Language } else { "FREED-LINE $($state.Id)" }); Freed = $(if ($bytes -gt 0 -and -not $failed) { $bytes } else { [long]0 }); Current = $null; Detail = $null }
                & $OnRow $item
                $item
            }
            [pscustomobject]@{ Stopped = $false; RestorePointState = 'not-needed'; RebootNeeded = $false; Rows = @($out) }
        }
        # The closing menu that offers the cleanup, or -1.
        function script:Find-Offer {
            if ((Find-Menu) -ge 0 -and (Get-MenuWords) -ccontains $script:s.'main.cleanWord') { return (Find-Menu) }
            -1
        }
    }

    It 'offers the cleanup once, after the settings, only when the catalogue has cleanup rows (<_>)' -ForEach @($true, $false) {
        $script:hasCleanup = $_
        Invoke-FpsMain
        if ($_) { (Find-Offer) | Should -BeGreaterThan (Find-Event ('LINE ' + $script:s.'closing.nothing')) } else { (Find-Offer) | Should -Be -1 }
        Should -Invoke Get-FpsState -Times 0 -Exactly -ParameterFilter { $Kind -ceq 'cleanup' } -Because 'nothing is measured before the user asks'
    }

    It 'any answer but the word skips it: nothing is measured and nothing is deleted (<_>)' -ForEach @('', 'n', 'yes', 'cleanup') {
        $script:answers.Enqueue($_)
        Invoke-FpsMain
        Should -Invoke Get-FpsState -Times 0 -Exactly -ParameterFilter { $Kind -ceq 'cleanup' }
        Should -Invoke Invoke-FpsApply -Times 0 -Exactly
    }

    It 'the word measures every cleanup row, the optional ones too, and shows the screen before any question' {
        $script:answers.Enqueue(' CLEAN ')
        Invoke-FpsMain
        $script:events | Should -Contain 'MEASURE optional=True'
        $measuring = Find-Event ('LINE ' + $script:s.'cleanup.measuring')
        $measuring | Should -BeGreaterThan (Find-Offer)
        $heading = Find-Event ('LINE ' + (Format-One 'cleanup.heading' 6))
        $heading | Should -BeGreaterThan $measuring
        (Find-Event "PROMPT $($script:s.'cleanup.question')") | Should -BeGreaterThan $heading
        (Get-Screen).Contains('Title of cleanup:gone') | Should -BeFalse -Because 'an item with nothing to remove is not listed'
        Should -Invoke Invoke-FpsApply -Times 0 -Exactly
        $script:events[-1] | Should -BeExactly ('LINE ' + $script:s.'cleanup.nothingDeleted')
    }

    It '"all" without a yes to any marked item runs no marked item' {
        foreach ($a in 'clean', 'all') { $script:answers.Enqueue($a) }
        Invoke-FpsMain
        @($script:events | Where-Object { $_ -clike 'APPLY *' }) | Should -Be @('APPLY temp,thumbs,npm')
        foreach ($name in 'events', 'wer', 'docker') { (Find-Caution $name) | Should -BeGreaterThan -1 -Because "$name has its own question" }
        @($script:events | Where-Object { $_ -ceq ('LINE ' + $script:s.'cleanup.kept') }).Count | Should -Be 3
    }

    It '"all" runs a marked item only after its own yes, and each one is asked before anything is deleted' {
        foreach ($a in 'clean', 'all', 'yes', '', 'YES') { $script:answers.Enqueue($a) }
        Invoke-FpsMain
        @($script:events | Where-Object { $_ -clike 'APPLY *' }) | Should -Be @('APPLY temp,thumbs,npm,events,docker')
        (Find-Caution 'docker') | Should -BeLessThan (Find-Event 'APPLY *')
    }

    It 'a wrong word at a marked item keeps it (<_>)' -ForEach @('y', 'all', 'evet', 'yes please') {
        foreach ($a in 'clean', '4', $_) { $script:answers.Enqueue($a) }
        Invoke-FpsMain
        Should -Invoke Invoke-FpsApply -Times 0 -Exactly
        $script:events | Should -Contain ('LINE ' + $script:s.'cleanup.kept')
        $script:events[-1] | Should -BeExactly ('LINE ' + $script:s.'cleanup.nothingDeleted')
    }

    It 'a group number runs that group only, and still asks about its marked items' {
        foreach ($a in 'clean', '2', 'yes', '') { $script:answers.Enqueue($a) }
        Invoke-FpsMain
        @($script:events | Where-Object { $_ -clike 'APPLY *' }) | Should -Be @('APPLY events')
        (Find-Caution 'docker') | Should -Be -1
    }

    It 'the basic word runs the default set only' {
        foreach ($a in 'clean', 'basic') { $script:answers.Enqueue($a) }
        Invoke-FpsMain
        @($script:events | Where-Object { $_ -clike 'APPLY *' }) | Should -Be @('APPLY temp')
        @($script:events | Where-Object { $_ -clike 'PROMPT *' }).Count | Should -Be 2
    }

    It 'prints one line per item as it finishes, then the counts and the total that was measured' {
        $script:failing['cleanup:thumbs'] = 'cleanup-none'
        foreach ($a in 'clean', 'all') { $script:answers.Enqueue($a) }
        Invoke-FpsMain
        (Find-Event 'LINE  `[1/3`] ok * FREED-LINE cleanup:temp') | Should -BeGreaterThan -1
        (Find-Event 'LINE  `[2/3`] NOT FIXED * Title of cleanup:thumbs') | Should -BeGreaterThan -1
        (Find-Event 'LINE  `[3/3`] ok * FREED-LINE cleanup:npm') | Should -BeGreaterThan -1
        $script:events | Should -Contain ('LINE ' + (Format-One 'cleanup.closing' 2, 1))
        $script:events[-1] | Should -BeExactly ('LINE ' + (Format-One 'cleanup.total' (Format-FpsSize -Bytes (1288490188 + 1610612736) -Language en)))
        (Get-Screen) | Should -Not -Match ([regex]::Escape($script:s.'progress.restoreTaking'))
    }

    It 'says so when nothing can be removed, and asks nothing more' {
        $script:cleanStates = @($script:cleanStates[-1])
        $script:answers.Enqueue('clean')
        Invoke-FpsMain
        $script:events[-1] | Should -BeExactly ('LINE ' + $script:s.'cleanup.nothingFound')
        @($script:events | Where-Object { $_ -clike 'PROMPT *' }).Count | Should -Be 1
    }

    It 'hands Detect whether another account approved the elevation' {
        Mock Test-FpsOtherUser { $true }
        $script:answers.Enqueue('clean')
        Invoke-FpsMain
        Should -Invoke Get-FpsState -Times 1 -Exactly -ParameterFilter { $Kind -ceq 'cleanup' -and $IncludeOptionalCleanup -and $OtherUser }
    }

    It 'keeps every line within 80 columns, questions included (<_>)' -ForEach @('en', 'tr') {
        $script:language = $_
        $s = Get-FpsStrings -Language $_
        foreach ($a in $s.'main.cleanWord', $s.'cleanup.wordAll', $s.'main.advancedWord', '', $s.'main.advancedWord') { $script:answers.Enqueue($a) }
        Invoke-FpsMain
        @($script:events | Where-Object { $_ -clike 'APPLY *' }) | Should -Be @('APPLY temp,thumbs,npm,events,docker')
        foreach ($event in $script:events) {
            if ($event -clike 'LINE *') { $event.Length - 5 | Should -BeLessOrEqual 80 -Because $event }
            if ($event -clike 'PROMPT *') { $event.Length - 7 + 2 | Should -BeLessOrEqual 80 -Because $event }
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

Describe 'the doctor offer at the end of Invoke-FpsMain' {
    BeforeEach {
        $script:events = New-Object 'Collections.Generic.List[string]'
        $script:answers = New-Object 'Collections.Generic.Queue[string]'
        $script:states = @()
        $script:s = Get-FpsStrings -Language en
        $script:savedLazy = $script:FpsLazyText
        $script:FpsLazyText = @{ Doctor = 'eA==' }
        Mock Get-FpsLanguage { 'en' }
        Mock Test-FpsOtherUser { $false }
        Mock Get-FpsState { $script:states }
        Mock Get-FpsRestoreCapability { 'enabled' }
        Mock Write-FpsLine { foreach ($l in @($Lines)) { $script:events.Add("LINE $l") } }
        Mock Read-Host { $script:events.Add("PROMPT $Prompt"); if ($script:answers.Count -gt 0) { $script:answers.Dequeue() } else { '' } }
        Mock Test-FpsCleanupOffered { $false }
        Mock Invoke-FpsApply { throw 'nothing is applied in these tests' }
        Mock Invoke-FpsDoctor { $script:events.Add('DOCTOR') }
    }
    AfterEach { $script:FpsLazyText = $script:savedLazy }

    It 'asks once, after the closing lines, and Enter ends the run' {
        $script:answers.Enqueue('')
        Invoke-FpsMain
        $offer = Find-Menu
        (Get-MenuWords) | Should -Be @($script:s.'doctor.word')
        $offer | Should -BeGreaterThan (Find-Event "LINE $(@(Format-FpsWrapped -Text $script:s.'closing.nothing')[0])*") -Because 'the offer is the last thing on the screen'
        $offer | Should -Be ($script:events.Count - 1)
        (Get-Prompts).Count | Should -Be 1
        Should -Invoke Invoke-FpsDoctor -Times 0 -Exactly
    }

    It 'starts the doctor on the word, in any letter case, with spaces around it' {
        $script:answers.Enqueue(' D ')
        Invoke-FpsMain
        Should -Invoke Invoke-FpsDoctor -Times 1 -Exactly
        $script:events[-1] | Should -BeExactly 'DOCTOR'
    }

    It 'does not start it on any other answer' -ForEach @(@{ Answer = 'dd' }, @{ Answer = 'yes' }, @{ Answer = 'doctor' }) {
        $script:answers.Enqueue($Answer)
        Invoke-FpsMain
        Should -Invoke Invoke-FpsDoctor -Times 0 -Exactly
    }

    It 'is offered when the user cancels the settings too' {
        $script:states = @(New-State 'a:fix')
        $script:answers.Enqueue('n'); $script:answers.Enqueue('d')
        Invoke-FpsMain
        Should -Invoke Invoke-FpsApply -Times 0 -Exactly
        Should -Invoke Invoke-FpsDoctor -Times 1 -Exactly
    }

    It 'is not offered by a bundle that carries no doctor' {
        $script:FpsLazyText = @{}
        Invoke-FpsMain
        (Get-Prompts).Count | Should -Be 0
        Get-Screen | Should -Not -Match 'measures this PC'
    }
}

Describe 'Invoke-FpsDoctor' {
    BeforeAll {
        foreach ($file in 'Sampler', 'Throttle', 'Gpu', 'Network', 'Process', 'Health', 'PresentMon', 'Findings', 'Repair') { . (Join-Path $script:runtimeRoot "doctor/$file.ps1") }
        . (Join-Path $PSScriptRoot 'doctor/DoctorFixture.ps1')
        function script:Get-Flat { (Get-Screen) -replace '\s+', ' ' }
        function script:Get-Text([string]$Key, [object[]]$Values = @()) { (Format-One $Key $Values) -replace '\s+', ' ' }
    }

    BeforeEach {
        $script:events = New-Object 'Collections.Generic.List[string]'
        $script:answers = New-Object 'Collections.Generic.Queue[string]'
        $script:language = 'en'
        $script:s = Get-FpsStrings -Language en
        $script:capability = 'enabled'
        $script:reads = New-DoctorFixtureReads
        $script:samples = New-DoctorFixtureSamples
        $script:tick = @{ cpu = 0; gpu = 0; gateway = 0; resolver = 0; processes = 0; pcie = 0 }
        $script:rowClass = 'cleanup'
        $script:loaded = $true
        Mock Get-FpsLanguage { $script:language }
        Mock Test-FpsOtherUser { $false }
        Mock Test-FpsDoctorLoaded { $script:loaded }
        Mock Write-FpsLine { foreach ($l in @($Lines)) { $script:events.Add("LINE $l") } }
        Mock Read-Host { $script:events.Add("PROMPT $Prompt"); $script:answers.Dequeue() }
        Mock Wait-FpsDoctor { if ($Seconds -gt 1) { $script:events.Add("WAIT $Seconds") } }
        Mock Get-FpsRestoreCapability { $script:capability }
        # The machine: every reader answers what the made-up PC would.
        Mock Read-FpsDoctorGame { $script:reads.Game }
        Mock Read-FpsDoctorCpuContext { $script:reads.CpuContext }
        Mock Read-FpsDoctorGpuContext { $script:reads.GpuContext }
        Mock Read-FpsDoctorPcieContext { [pscustomobject]@{ Ok = $true; Reason = ''; InstanceId = 'PCI\VEN_10DE' } }
        Mock Read-FpsDoctorNetworkTargets { [pscustomobject]@{ Ok = $true; Reason = ''; Gateway = '192.0.2.1'; Resolver = '192.0.2.53'; InterfaceIndex = 7 } }
        Mock Read-FpsDoctorCpuSample { $script:samples.cpu[$script:tick.cpu++] }
        Mock Read-FpsDoctorGpuSample { $script:samples.gpu[$script:tick.gpu++] }
        Mock Read-FpsDoctorPingSample { if ($Address -ceq '192.0.2.1') { $script:samples.gateway[$script:tick.gateway++] } else { $script:samples.resolver[$script:tick.resolver++] } }
        Mock Read-FpsDoctorProcessSample { $script:samples.processes[$script:tick.processes++] }
        Mock Read-FpsDoctorPcieSample { $script:samples.pcie[$script:tick.pcie++] }
        Mock Read-FpsDoctorFirmwareLimitEvents { $Context }
        Mock Read-FpsDoctorDrives { $script:reads.Drives }
        Mock Read-FpsDoctorHealthEvents { $script:events.Add("EVENTS $([int][Math]::Round(((Get-Date) - $Since).TotalDays))"); $script:reads.Events }
        Mock Read-FpsDoctorFreeSpace { $script:reads.Space }
        Mock Invoke-FpsDoctorPresentMon {
            $script:events.Add("FRAMES pid=$ProcessId seconds=$Seconds agreed=$(& $Confirm $Pin)")
            Get-FpsFrameTimeVerdict -Capture $script:reads.Frames
        }
        Mock Invoke-FpsDoctorRepair {
            $script:events.Add("REPAIR $Code")
            foreach ($step in 'component-store', 'system-files') {
                & $OnStep $step
                [pscustomobject]@{ Step = $step; ExitCode = $(if ($step -ceq 'system-files') { 1 } else { 0 }); Ok = ($step -cne 'system-files') }
            }
        }
        # The catalogue row a finding points at, and what Detect says of it.
        Mock Get-FpsCatalogue { foreach ($id in 'power:cpu_max_state', 'cleanup:dism_cleanup', 'other:row') { [pscustomobject]@{ Id = $id; Data = $null } } }
        Mock Get-FpsRowState { $script:events.Add("STATE $($Row.Id)"); New-State $Row.Id $script:rowClass 'safe' }
        Mock Invoke-FpsApply {
            $script:events.Add("APPLY $(@($Rows | ForEach-Object { $_.RowId }) -join ',') lang=$Language allow=$([bool]$AllowNoRestorePoint)")
            $out = foreach ($state in $Rows) {
                $item = [pscustomobject]@{ RowId = $state.RowId; Status = 'fixed'; Message = "Fixed $($state.Id)."; Reason = $null; Current = $null; Detail = '' }
                & $OnRow $item
                $item
            }
            [pscustomobject]@{ Stopped = $false; StopReason = $null; StopMessage = $null; RestorePointState = 'created'; RebootNeeded = $false; Rows = @($out) }
        }
    }

    It 'asks for the frame tool first, waits, counts the seconds, then shows what it found' {
        $script:answers.Enqueue('yes'); $script:answers.Enqueue(''); $script:answers.Enqueue('')
        Invoke-FpsDoctor
        $pin = Get-FpsPresentMonPin
        $consent = Find-Question (Format-One 'doctor.presentmon.consent' $pin.Version, (Format-FpsSize -Bytes ([long]$pin.Bytes) -Language en), 'yes')
        $consent | Should -BeGreaterThan -1
        $start = Find-Event "LINE $(Format-One 'doctor.start' 10)"
        $start | Should -BeGreaterThan $consent
        (Find-Event 'WAIT 10') | Should -BeGreaterThan $start
        $marks = @(15, 30, 45 | ForEach-Object { Find-Event "LINE $(Format-One 'doctor.progress' $_, 60)" })
        $marks[0] | Should -BeGreaterThan (Find-Event 'WAIT 10')
        $marks[1] | Should -BeGreaterThan $marks[0]
        $marks[2] | Should -BeGreaterThan $marks[1]
        (Find-Event "LINE $(Format-One 'doctor.progress' 60, 60)") | Should -Be -1 -Because 'the last second is followed by the next step, not by a count'
        $frames = Find-Event 'FRAMES pid=4242 seconds=30 agreed=True'
        $frames | Should -BeGreaterThan $marks[2]
        (Find-Event "LINE $(Format-One 'doctor.framesProgress' 30)") | Should -Be ($frames - 1)
        $reading = Find-Event "LINE $($script:s.'doctor.reading')"
        $reading | Should -BeGreaterThan $frames
        (Find-Event 'EVENTS 7') | Should -BeGreaterThan $reading
        $heading = Find-Event "LINE $($script:s.'doctor.heading')"
        $heading | Should -BeGreaterThan $reading
        @($script:events | Where-Object { $_ -clike 'LINE Processor:*' }).Count | Should -Be 1
        Get-Flat | Should -Match ([regex]::Escape('shooter.exe'))
        Get-Flat | Should -Match ([regex]::Escape('Fast NVMe 1TB'))
        Get-Flat | Should -Match ([regex]::Escape((Get-Text 'doctor.frames.measured' '5000', '6.9', '21.5')))
        Should -Invoke Read-FpsDoctorCpuSample -Times 60 -Exactly
    }

    Context 'before and after (decision D-41)' {
        BeforeEach { $script:FpsDoctorBaseline = $null }
        AfterEach { $script:FpsDoctorBaseline = $null }

        It 'keeps the first measurement, asks nothing after its screen and changes nothing' {
            $script:answers.Enqueue('yes')
            Invoke-FpsDoctor -Baseline
            (Get-Prompts).Count | Should -Be 1 -Because 'only the frame tool is asked for'
            Get-Flat | Should -Match ([regex]::Escape($script:s.'doctor.baseline.kept'))
            @($script:events | Where-Object { $_ -clike 'APPLY *' -or $_ -clike 'REPAIR *' -or $_ -clike 'STATE *' }).Count | Should -Be 0
            Get-Flat | Should -Not -Match ([regex]::Escape($script:s.'doctor.compare.heading'))
        }

        It 'says so when the first measurement has no frame times' {
            $script:answers.Enqueue('')
            Invoke-FpsDoctor -Baseline
            Get-Flat | Should -Match ([regex]::Escape($script:s.'doctor.baseline.none'))
            $script:FpsDoctorBaseline | Should -BeNullOrEmpty
        }

        It 'follows the second measurement of the same game with the comparison, and claims no change inside the noise' {
            $script:answers.Enqueue('yes')
            Invoke-FpsDoctor -Baseline
            $script:tick = @{ cpu = 0; gpu = 0; gateway = 0; resolver = 0; processes = 0; pcie = 0 }
            $script:events.Clear()
            foreach ($a in 'yes', '', '') { $script:answers.Enqueue($a) }
            Invoke-FpsDoctor
            $heading = Find-Event "LINE $($script:s.'doctor.compare.heading')"
            $heading | Should -BeGreaterThan (Find-Event "LINE $($script:s.'doctor.heading')")
            Get-Flat | Should -Match ([regex]::Escape((Get-Text 'doctor.compare.typical' '6.9', '6.9')))
            Get-Flat | Should -Match ([regex]::Escape((Get-Text 'doctor.compare.same' '0.0')))
            Get-Flat | Should -Match ([regex]::Escape($script:s.'doctor.compare.note'))
        }

        It 'does not compare measurements of two different games' {
            $script:answers.Enqueue('yes')
            Invoke-FpsDoctor -Baseline
            $script:FpsDoctorBaseline.Game = 'other.exe'
            $script:tick = @{ cpu = 0; gpu = 0; gateway = 0; resolver = 0; processes = 0; pcie = 0 }
            foreach ($a in 'yes', '', '') { $script:answers.Enqueue($a) }
            Invoke-FpsDoctor
            Get-Flat | Should -Match ([regex]::Escape($script:s.'doctor.compare.none'))
            Get-Flat | Should -Not -Match ([regex]::Escape('ms before'))
        }

        It 'shows no comparison when nothing was measured before' {
            foreach ($a in 'yes', '', '') { $script:answers.Enqueue($a) }
            Invoke-FpsDoctor
            Get-Flat | Should -Not -Match ([regex]::Escape($script:s.'doctor.compare.heading'))
        }
    }

    It 'asks one question per fix and per repair, after the screen, and changes nothing on Enter' {
        $script:answers.Enqueue(''); $script:answers.Enqueue(''); $script:answers.Enqueue('')
        Invoke-FpsDoctor
        $fix = Find-Question (Format-One 'doctor.fix.prompt' 'Title of cleanup:dism_cleanup', 'yes')
        $repair = Find-Question (Format-One 'doctor.repair.system-files.prompt' 'yes')
        $fix | Should -BeGreaterThan (Find-Event 'LINE FOUND (*')
        $repair | Should -BeGreaterThan $fix -Because 'the file repair is asked on its own, after the fixes (D-13)'
        (Get-Prompts).Count | Should -Be 3
        @($script:events | Where-Object { $_ -ceq "LINE $($script:s.'doctor.fix.skipped')" }).Count | Should -Be 2
        @($script:events | Where-Object { $_ -clike 'APPLY *' -or $_ -clike 'REPAIR *' -or $_ -clike 'FRAMES *' }).Count | Should -Be 0
        Get-Flat | Should -Match ([regex]::Escape((Get-Text 'doctor.frames.unmeasured' $script:s.'doctor.reason.declined')))
        @($script:events | Where-Object { $_ -clike 'STATE *' }) | Should -Be @('STATE cleanup:dism_cleanup') -Because 'only the row a finding names is read'
    }

    It 'runs a confirmed fix through the one apply path' {
        $script:answers.Enqueue(''); $script:answers.Enqueue('YES'); $script:answers.Enqueue('')
        Invoke-FpsDoctor
        @($script:events | Where-Object { $_ -clike 'APPLY *' }) | Should -Be @('APPLY cleanup:dism_cleanup lang=en allow=False')
        Get-Screen | Should -Match ([regex]::Escape('Fixed cleanup:dism_cleanup.'))
        Get-Screen | Should -Not -Match ([regex]::Escape($script:s.'progress.restoreTaking')) -Because 'a cleanup needs no restore point'
        @($script:events | Where-Object { $_ -clike 'REPAIR *' }).Count | Should -Be 0
    }

    It 'runs a confirmed repair, a line before each step and its result after it' {
        $script:language = 'tr'
        $script:s = Get-FpsStrings -Language tr
        $script:answers.Enqueue(''); $script:answers.Enqueue(''); $script:answers.Enqueue('evet')
        Invoke-FpsDoctor
        $ran = Find-Event 'REPAIR system-files'
        $ran | Should -BeGreaterThan -1
        $script:events[$ran + 1] | Should -BeExactly "LINE $($script:s.'doctor.repair.step.component-store')"
        $script:events[$ran + 2] | Should -BeExactly "LINE $($script:s.'doctor.repair.ok')"
        $script:events[$ran + 3] | Should -BeExactly "LINE $($script:s.'doctor.repair.step.system-files')"
        $script:events[$ran + 4] | Should -BeExactly "LINE $(Format-One 'doctor.repair.failed' 1)"
        @($script:events | Where-Object { $_ -clike 'APPLY *' }).Count | Should -Be 0
    }

    It 'takes only the exact word as a yes' -ForEach @(@{ Answer = 'y' }, @{ Answer = 'ok' }, @{ Answer = 'yes please' }) {
        $script:answers.Enqueue($Answer); $script:answers.Enqueue($Answer); $script:answers.Enqueue($Answer)
        Invoke-FpsDoctor
        @($script:events | Where-Object { $_ -clike 'APPLY *' -or $_ -clike 'REPAIR *' -or $_ -clike 'FRAMES *' }).Count | Should -Be 0
    }

    It 'with -NoFix shows the same screen, asks for no change and makes none' {
        $script:answers.Enqueue('yes')
        Invoke-FpsDoctor -NoFix
        (Get-Prompts).Count | Should -Be 1 -Because 'only the frame tool is asked for'
        (Find-Event 'LINE FOUND (*') | Should -BeGreaterThan -1
        $script:events[-1] | Should -BeExactly "LINE $($script:s.'doctor.noFix')"
        @($script:events | Where-Object { $_ -clike 'APPLY *' -or $_ -clike 'REPAIR *' -or $_ -clike 'STATE *' }).Count | Should -Be 0
        Should -Invoke Get-FpsRestoreCapability -Times 0 -Exactly
    }

    It 'does not offer a fix whose setting is already right on this PC' {
        $script:rowClass = 'already-right'
        $script:answers.Enqueue(''); $script:answers.Enqueue('')
        Invoke-FpsDoctor
        (Find-Question (Format-One 'doctor.fix.prompt' 'Title of cleanup:dism_cleanup', 'yes')) | Should -Be -1
        (Get-Prompts).Count | Should -Be 2
    }

    It 'says before the question that no restore point can be made, then applies without one' {
        $script:capability = 'disabled'
        $script:rowClass = 'will-fix'
        Mock Get-FpsDoctorFindings { [pscustomobject]@{ Code = 'cpu_power_limit'; Severity = 'warning'; Subject = 'cpu'; Measured = @{}; Manual = ''; Signal = 'cpu_throttle'; Fix = 'power:cpu_max_state'; Repair = ''; Rank = 0 } }
        $script:answers.Enqueue(''); $script:answers.Enqueue('yes')
        Invoke-FpsDoctor
        $said = Find-Event "LINE $(@(Format-FpsWrapped -Text $script:s.'main.restoreDisabled')[0])"
        $asked = Find-Question (Format-One 'doctor.fix.prompt' 'Title of power:cpu_max_state', 'yes')
        $said | Should -BeGreaterThan -1
        $asked | Should -BeGreaterThan $said
        @($script:events | Where-Object { $_ -clike 'APPLY *' }) | Should -Be @('APPLY power:cpu_max_state lang=en allow=True')
    }

    It 'says so and shows no screen when no game is running' {
        Mock Read-FpsDoctorGame { New-FpsDoctorUnmeasured 'no-game' }
        $script:answers.Enqueue('')
        Invoke-FpsDoctor
        Get-Flat | Should -Match ([regex]::Escape((Get-Text 'doctor.noGame')))
        (Find-Event "LINE $($script:s.'doctor.heading')") | Should -Be -1
        Should -Invoke Read-FpsDoctorDrives -Times 0 -Exactly
        (Get-Prompts).Count | Should -Be 1
    }

    It 'says why when the game cannot be looked for' {
        Mock Read-FpsDoctorGame { New-FpsDoctorUnmeasured 'class-missing' }
        $script:answers.Enqueue('')
        Invoke-FpsDoctor
        Get-Flat | Should -Match ([regex]::Escape((Get-Text 'doctor.failed' $script:s.'doctor.reason.class-missing')))
        (Find-Event "LINE $($script:s.'doctor.heading')") | Should -Be -1
    }

    It 'says so and asks nothing when the measuring part cannot load' {
        $script:loaded = $false
        Invoke-FpsDoctor
        Get-Flat | Should -Match ([regex]::Escape((Get-Text 'doctor.unavailable')))
        (Get-Prompts).Count | Should -Be 0
        Should -Invoke Read-FpsDoctorGame -Times 0 -Exactly
    }

    It 'keeps every line inside 80 columns in <Language>' -ForEach @(@{ Language = 'en' }, @{ Language = 'tr' }) {
        $script:language = $Language
        $word = (Get-FpsStrings -Language $Language).'main.advancedWord'
        $script:answers.Enqueue($word); $script:answers.Enqueue($word); $script:answers.Enqueue($word)
        Invoke-FpsDoctor
        @($script:events | Where-Object { $_ -clike 'APPLY *' -or $_ -clike 'REPAIR *' }).Count | Should -Be 2
        foreach ($event in $script:events) {
            if ($event -clike 'LINE *') { $event.Length - 5 | Should -BeLessOrEqual 80 -Because $event }
            if ($event -clike 'PROMPT *') { $event.Length - 7 | Should -BeLessOrEqual 78 -Because $event }
        }
    }
}

Describe 'the doctor loader' {
    BeforeEach { $script:savedLazy = $script:FpsLazyText; $script:savedLoaded = $script:FpsLazyLoaded }
    AfterEach { $script:FpsLazyText = $script:savedLazy; $script:FpsLazyLoaded = $script:savedLoaded }

    It 'is offered only when the bundle carries the doctor' {
        $script:FpsLazyText = @{ Native = 'eA==' }
        Test-FpsDoctorOffered | Should -BeFalse
        $script:FpsLazyText = @{ Doctor = 'eA==' }
        Test-FpsDoctorOffered | Should -BeTrue
    }

    It 'is not loaded when the bundle has no doctor, and loads the lazy module when it has' {
        $script:FpsLazyText = @{}; $script:FpsLazyLoaded = @{}
        # Another test file of the same run may have loaded the doctor already.
        Mock Get-Command { } -ParameterFilter { $Name -ceq 'Invoke-FpsDoctorSampling' }
        Test-FpsDoctorLoaded | Should -BeFalse
        Mock Import-FpsLazyModule { $true } -ParameterFilter { $Name -ceq 'Doctor' }
        Test-FpsDoctorLoaded | Should -BeTrue
        Mock Get-Command { 'found' } -ParameterFilter { $Name -ceq 'Invoke-FpsDoctorSampling' }
        Test-FpsDoctorLoaded | Should -BeTrue
        Should -Invoke Import-FpsLazyModule -Times 1 -Exactly -Because 'functions that are there are not loaded again'
    }
}

Describe 'doctor.* strings' {
    It 'every key is printed by Report.ps1 or Main.ps1' {
        $text = [IO.File]::ReadAllText((Join-Path $script:runtimeRoot 'Main.ps1')) + [IO.File]::ReadAllText((Join-Path $script:runtimeRoot 'doctor/Report.ps1'))
        $literal = @([regex]::Matches($text, "['""](doctor\.[A-Za-z.-]+)['""]") | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
        # A family is a key built from a code: "doctor.reason.$Code".
        $families = @([regex]::Matches($text, '"(doctor\.[A-Za-z.]+\.)\$') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
        $families.Count | Should -BeGreaterThan 3
        $unused = foreach ($key in @((Get-FpsStrings -Language en).PSObject.Properties.Name | Where-Object { $_ -clike 'doctor.*' })) {
            if ($literal -ccontains $key) { continue }
            if (@($families | Where-Object { $key.StartsWith($_, [StringComparison]::Ordinal) }).Count -gt 0) { continue }
            $key
        }
        @($unused) | Should -Be @() -Because 'a key nobody prints is a second copy waiting to drift'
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
