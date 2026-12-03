# Console summary: counts, manual steps, optional sections, en/tr strings (D2/D3).
# Pure functions only: nothing here touches the machine.
BeforeAll {
    . (Join-Path $PSScriptRoot '../Summary.ps1')

    $script:stringsRoot = Join-Path $PSScriptRoot '../strings'
    $script:utf8 = New-Object System.Text.UTF8Encoding($false)

    function script:New-Row([string]$Id, [string]$Class, $Instance, $Entry) {
        $rowId = if ($null -ne $Instance) { "$Id@$Instance" } else { $Id }
        [pscustomobject]@{ RowId = $rowId; Id = $Id; Instance = $Instance; Label = $null; Class = $Class; Current = $null; Target = $null; Risk = 'low'; Error = $null; Entry = $Entry }
    }

    # A will-fix state as Detect exposes it: plain properties, no catalogue entry needed.
    function script:New-FixRow([string]$Id, $Title, [string]$Risk = 'low', $RiskNote, [string]$Restart = 'none', $Instance, $Label) {
        $row = New-Row $Id 'will-fix' $Instance
        $row.Label = $Label
        $row | Add-Member -NotePropertyName Title -NotePropertyValue $Title
        $row.Risk = $Risk
        $row | Add-Member -NotePropertyName RiskNote -NotePropertyValue $RiskNote
        $row | Add-Member -NotePropertyName Restart -NotePropertyValue $Restart
        $row
    }

    function script:Read-Strings([string]$Name) {
        [IO.File]::ReadAllText((Join-Path $script:stringsRoot "$Name.json"), $script:utf8) | ConvertFrom-Json
    }

    $script:unreadableEntry = [pscustomobject]@{
        Id   = 'power:e'
        Data = [pscustomobject]@{ kind = 'tweak'; title = [pscustomobject]@{ en = 'Turn off the power throttle'; tr = 'G' + [char]0x00FC + [char]0x00E7 + ' k' + [char]0x0131 + 's' + [char]0x0131 + 'tlamas' + [char]0x0131 + 'n' + [char]0x0131 + ' kapat' } }
    }
    # steps is an array per language, as in schema/tweak.schema.json (stepList).
    $trSteps = @(('BIOS ayar' + [char]0x0131 + 'n' + [char]0x0131 + ' a' + [char]0x00E7 + '.'), ('Bellek profilini etkinle' + [char]0x015F + 'tir.'), 'Kaydet.')
    $script:catalogue = @(
        [pscustomobject]@{
            Id   = 'hardware:xmp'
            Data = [pscustomobject]@{
                kind  = 'manual'
                title = [pscustomobject]@{ en = 'Turn on the memory profile'; tr = 'Bellek profilini a' + [char]0x00E7 }
                steps = [pscustomobject]@{ en = @('Open the BIOS.', 'Enable the memory profile.', 'Save.'); tr = $trSteps }
            }
        }
    )

    # 2 already right, 3 will fix (one row has two instances), 1 manual, 1 not applicable,
    # 2 unreadable: 9 states in all.
    $script:rows = @(
        (New-Row 'power:a' 'already-right' $null)
        (New-Row 'power:b' 'already-right' $null)
        (New-Row 'power:c' 'will-fix' $null)
        (New-Row 'network:rss' 'will-fix' 'eth0')
        (New-Row 'network:rss' 'will-fix' 'eth1')
        (New-Row 'hardware:xmp' 'manual' $null $script:catalogue[0])
        (New-Row 'power:d' 'not-applicable' $null)
        (New-Row 'power:e' 'unreadable' $null $script:unreadableEntry)
        (New-Row 'network:rss' 'unreadable' 'eth2')
    )
    $script:rowsClean = @($script:rows | Where-Object { $_.Class -ne 'unreadable' -and $_.Class -ne 'not-applicable' })

    function script:Get-Text($Lines) { (@($Lines) | ForEach-Object { [string]$_ }) -join "`n" }
}

Describe 'Get-FpsLanguage' {
    It 'returns tr for a Turkish UI culture' {
        Mock Get-UICulture { [Globalization.CultureInfo]::GetCultureInfo('tr-TR') }
        Get-FpsLanguage | Should -Be 'tr'
    }
    It 'returns en for a French UI culture' {
        Mock Get-UICulture { [Globalization.CultureInfo]::GetCultureInfo('fr-FR') }
        Get-FpsLanguage | Should -Be 'en'
    }
    It 'returns en for an English UI culture' {
        Mock Get-UICulture { [Globalization.CultureInfo]::GetCultureInfo('en-US') }
        Get-FpsLanguage | Should -Be 'en'
    }
}

Describe 'Strings files' {
    It 'have identical key sets in en and tr' {
        $enKeys = @((Read-Strings 'en').PSObject.Properties.Name | Sort-Object)
        $trKeys = @((Read-Strings 'tr').PSObject.Properties.Name | Sort-Object)
        $enKeys.Count | Should -BeGreaterThan 0
        ($enKeys -join ',') | Should -Be ($trKeys -join ',')
    }
    It 'have no empty value' {
        foreach ($name in 'en', 'tr') {
            foreach ($p in (Read-Strings $name).PSObject.Properties) { [string]$p.Value | Should -Not -BeNullOrEmpty }
        }
    }
    It 'keep Turkish letters only in tr.json' {
        $enText = [IO.File]::ReadAllText((Join-Path $script:stringsRoot 'en.json'), $script:utf8)
        $trText = [IO.File]::ReadAllText((Join-Path $script:stringsRoot 'tr.json'), $script:utf8)
        $turkish = '[' + [char]0x0131 + [char]0x0130 + [char]0x011F + [char]0x011E + [char]0x015F + [char]0x015E + [char]0x00E7 + [char]0x00C7 + [char]0x00F6 + [char]0x00D6 + [char]0x00FC + [char]0x00DC + ']'
        $enText | Should -Not -MatchExactly $turkish
        $trText | Should -MatchExactly $turkish
    }
}

Describe 'Format-FpsWrapped' {
    It 'breaks on word boundaries and never passes the width' {
        $text = ('word ' * 40).Trim()
        $lines = @(Format-FpsWrapped -Text $text -Width 80)
        $lines.Count | Should -Be 3
        foreach ($line in $lines) {
            $line.Length | Should -BeLessOrEqual 80
            $line | Should -MatchExactly '^word( word)*$'
        }
        ($lines -join ' ') | Should -BeExactly $text
    }
    It 'puts the prefix on the first line and indents the rest under the text' {
        $lines = @(Format-FpsWrapped -Text 'aaaa bbbb cccc dddd' -Prefix '  1. ' -Width 14)
        $lines | Should -Be @('  1. aaaa bbbb', '     cccc dddd')
    }
    It 'counts Turkish letters as one column each' {
        $word = ([string][char]0x015F) * 10
        $lines = @(Format-FpsWrapped -Text "$word $word $word" -Width 21)
        $lines | Should -Be @("$word $word", $word)
    }
    It 'splits a word that is longer than the width' {
        $lines = @(Format-FpsWrapped -Text ('x' * 25) -Prefix '- ' -Width 12)
        $lines | Should -Be @('- xxxxxxxxxx', '  xxxxxxxxxx', '  xxxxx')
    }
    It 'returns one line for empty text' {
        @(Format-FpsWrapped -Text '' -Prefix '- ').Count | Should -Be 1
    }
}

Describe 'Line width with the real catalogue' {
    BeforeAll {
        . (Join-Path $PSScriptRoot '../Catalogue.ps1')
        $script:real = @(Get-FpsCatalogue -Root (Join-Path $PSScriptRoot '../../tweaks'))
        $guid = '{6F9A2C1E-0000-0000-0000-000000000000}'
        # Every row in every class a tweak can take, so each printed shape is covered.
        $script:realStates = @(foreach ($entry in $script:real) {
                if ($entry.Data.kind -ceq 'manual') { New-Row $entry.Id 'manual' $null $entry }
                else {
                    foreach ($class in 'will-fix', 'unreadable', 'already-right', 'not-applicable') {
                        $state = New-Row $entry.Id $class $guid $entry
                        $state.Label = 'Intel(R) Ethernet Controller (3) I225-V'
                        $state
                    }
                }
            })
    }
    It 'reads the shipped rows' {
        $script:real.Count | Should -BeGreaterThan 5
        @($script:realStates | Where-Object { $_.Class -ceq 'manual' }).Count | Should -BeGreaterThan 0
    }
    It 'keeps every progress line of a shipped fixed sentence within 80 columns (<_>)' -ForEach 'en', 'tr' {
        $seen = 0
        foreach ($entry in $script:real) {
            if (-not $entry.Data.PSObject.Properties['fixed']) { continue }
            $seen++
            foreach ($status in 'fixed', 'failed', 'skipped') {
                foreach ($line in @(Format-FpsProgressLine -Index 340 -Total 340 -Status $status -Text $entry.Data.fixed.$_ -Language $_)) {
                    $line.Length | Should -BeLessOrEqual 80 -Because $line
                }
            }
        }
        $seen | Should -BeGreaterThan 5
    }
    It 'keeps every summary line within 80 columns (<_>)' -ForEach 'en', 'tr' {
        $lines = @(Format-FpsSummary -Rows $script:realStates -Language $_)
        $lines.Count | Should -BeGreaterThan 10
        foreach ($line in $lines) { $line.Length | Should -BeLessOrEqual 80 -Because $line }
    }
}

Describe 'Format-FpsSummary counts' {
    BeforeAll {
        # The count lines: two spaces, a label, then the number at the end of the line.
        function script:Get-Counts($Lines) {
            $map = [ordered]@{}
            foreach ($line in $Lines) {
                $m = [regex]::Match([string]$line, '^  (\S.*?) +(\d+)$')
                if ($m.Success) { $map[$m.Groups[1].Value] = [int]$m.Groups[2].Value }
            }
            $map
        }
        $script:allClasses = @($script:rows) + @(New-FixRow 'network:adv' 'Advanced one' 'advanced' 'Note.')
    }
    It 'states the number checked on the first line' {
        @(Format-FpsSummary -Rows $script:rows -Language en)[0] | Should -BeExactly 'Checked 9 settings.'
        @(Format-FpsSummary -Rows @(New-Row 'power:a' 'will-fix' $null) -Language en)[0] | Should -BeExactly 'Checked 1 setting.'
        @(Format-FpsSummary -Rows @() -Language en)[0] | Should -BeExactly 'Checked 0 settings.'
    }
    It 'counts a will-fix row with an unknown or missing risk as advanced (<_>)' -ForEach @('', 'Safe', 'new-level') {
        $counts = Get-Counts @(Format-FpsSummary -Rows @((New-FixRow 'a:odd' 'Odd one' $_), (New-FixRow 'a:low' 'Low one')) -Language en)
        $counts['Will fix'] | Should -Be 1
        $counts['Advanced'] | Should -Be 1
    }
    It 'prints one count per class, by its plain name (en)' {
        $counts = Get-Counts @(Format-FpsSummary -Rows $script:allClasses -Language en)
        $counts['Already right'] | Should -Be 2
        $counts['Will fix'] | Should -Be 3
        $counts['Advanced'] | Should -Be 1
        $counts['Needs you'] | Should -Be 1
        $counts['Not on this PC'] | Should -Be 1
        $counts['Could not read'] | Should -Be 2
    }
    It 'prints counts that add up to the number checked (<_>)' -ForEach 'en', 'tr' {
        foreach ($set in @($script:allClasses, $script:rows, $script:rowsClean, @())) {
            $lines = @(Format-FpsSummary -Rows $set -Language $_)
            $sum = 0
            foreach ($value in (Get-Counts $lines).Values) { $sum += $value }
            $sum | Should -Be @($set).Count
            $lines[0] | Should -MatchExactly ('\b' + @($set).Count + '\b')
        }
    }
    It 'lines the numbers up in one column' {
        $ends = @(@(Format-FpsSummary -Rows $script:allClasses -Language tr) | Where-Object { $_ -cmatch '^  \S.* \d+$' } | ForEach-Object { $_.Length } | Sort-Object -Unique)
        $ends.Count | Should -Be 1
    }
    It 'leaves out a class at 0, except already right and will fix' {
        $counts = Get-Counts @(Format-FpsSummary -Rows @(New-Row 'hardware:xmp' 'manual' $null) -Language en)
        @($counts.Keys) | Should -Be @('Already right', 'Will fix', 'Needs you')
    }
    It 'labels the manual count "Elle yapilacak" in Turkish' {
        $counts = Get-Counts @(Format-FpsSummary -Rows @(New-Row 'hardware:xmp' 'manual' $null) -Language tr)
        $counts[('Elle yap' + [char]0x0131 + 'lacak')] | Should -Be 1
    }
    It 'formats numbers the same under a comma-decimal culture' {
        $old = [Threading.Thread]::CurrentThread.CurrentCulture
        try {
            [Threading.Thread]::CurrentThread.CurrentCulture = New-Object Globalization.CultureInfo('fr-FR')
            @(Format-FpsSummary -Rows $script:rows -Language en)[0] | Should -BeExactly 'Checked 9 settings.'
        }
        finally { [Threading.Thread]::CurrentThread.CurrentCulture = $old }
    }
    It 'returns lines and prints nothing' {
        $out = @(Format-FpsSummary -Rows $script:rows -Language en 6>&1)
        @($out | Where-Object { $_ -is [System.Management.Automation.InformationRecord] }).Count | Should -Be 0
        $out.Count | Should -BeGreaterThan 2
    }
}

Describe 'Plain words' {
    It 'keeps "row", "change(s)" and "satir" out of the user strings' {
        $enText = [IO.File]::ReadAllText((Join-Path $script:stringsRoot 'en.json'), $script:utf8)
        $trText = [IO.File]::ReadAllText((Join-Path $script:stringsRoot 'tr.json'), $script:utf8)
        $enText.ToLowerInvariant() | Should -Not -MatchExactly '\brows?\b|change\(s\)'
        $trText.ToLowerInvariant() | Should -Not -MatchExactly ('sat' + [char]0x0131 + 'r')
    }
}

Describe 'Format-FpsPrompt' {
    It 'says what Enter does, with the count (en)' {
        $lines = @(Format-FpsPrompt -Count 14 -Language en)
        $lines[-1] | Should -BeExactly 'Press Enter to fix 14 settings. To change nothing, type n and press Enter'
        @(Format-FpsPrompt -Count 1 -Language en)[-1] | Should -MatchExactly '^Press Enter to fix 1 setting\. '
    }
    It 'says a restore point is made when it can be, and what Enter does not do' {
        $en = Read-Strings 'en'
        $text = (@(Format-FpsPrompt -Count 3 -Language en) -join ' ')
        $text | Should -MatchExactly 'restore point is made first when Windows allows it'
        $text | Should -MatchExactly ([regex]::Escape($en.'prompt.scope'))
        $en.'prompt.scope' | Should -MatchExactly 'Nothing else is changed'
    }
    It 'leaves the last line for Read-Host, which adds the colon (<_>)' -ForEach 'en', 'tr' {
        $lines = @(Format-FpsPrompt -Count 14 -Language $_)
        $lines[-1] | Should -MatchExactly '[^.:\s]$'
        $lines[-1].Length | Should -BeLessOrEqual 78
        $lines[0] | Should -BeExactly ''
    }
    It 'keeps every line within 80 columns (<_>)' -ForEach 'en', 'tr' {
        foreach ($count in 1, 14, 340) {
            foreach ($line in @(Format-FpsPrompt -Count $count -Language $_)) { $line.Length | Should -BeLessOrEqual 80 -Because $line }
        }
    }
    It 'prints nothing' {
        $out = @(Format-FpsPrompt -Count 2 -Language tr 6>&1)
        @($out | Where-Object { $_ -isnot [string] }).Count | Should -Be 0
    }
}

Describe 'Format-FpsHeader' {
    It 'names the tool, the version and the site, then says nothing changes yet (en)' {
        $lines = @(Format-FpsHeader -Version 'v1.0.0' -SiteUrl 'https://example.invalid/fpstune/' -Language en)
        $lines[0] | Should -BeExactly 'fpstune v1.0.0   Windows 11 tuning   https://example.invalid/fpstune/'
        $lines[1] | Should -BeExactly 'Nothing is changed until you press Enter.'
        $lines[2] | Should -BeExactly ''
        $lines[3] | Should -BeExactly 'Checking this PC ...'
    }
    It 'works with no version and no site' {
        @(Format-FpsHeader -Language en)[0] | Should -BeExactly 'fpstune   Windows 11 tuning'
    }
    It 'moves a long address to its own line' {
        $url = 'https://example.invalid/' + ('a' * 50)
        $lines = @(Format-FpsHeader -Version 'v1.0.0' -SiteUrl $url -Language tr)
        $lines[1] | Should -BeExactly $url
        $lines[0] | Should -Not -MatchExactly 'https'
    }
}

Describe 'Format-FpsPrompt -MeasureFirst (decision D-41)' {
    It 'adds one line that names the doctor word, before the question (<_>)' -ForEach 'en', 'tr' {
        $plain = @(Format-FpsPrompt -Count 3 -Language $_)
        $offer = @(Format-FpsPrompt -Count 3 -Language $_ -MeasureFirst)
        $offer.Count | Should -BeGreaterThan $plain.Count
        $offer[-1] | Should -BeExactly $plain[-1] -Because 'the question itself does not change'
        @($offer | Where-Object { ([string]$_).Length -gt 80 }).Count | Should -Be 0
    }
    It 'says what to type (en)' {
        (@(Format-FpsPrompt -Count 3 -Language en -MeasureFirst) -join ' ') | Should -BeLike '*To measure your game first, so that the difference can be shown afterwards, type d and press Enter.*'
    }
}

Describe 'Format-FpsRestorePoint' {
    It 'has a line for before and a line for after (<_>)' -ForEach 'en', 'tr' {
        $before = @(Format-FpsRestorePoint -Stage taking -Language $_)
        $after = @(Format-FpsRestorePoint -Stage done -Language $_)
        $before.Count | Should -Be 1
        $after.Count | Should -Be 1
        $before[0] | Should -Not -BeExactly $after[0]
    }
    It 'says a restore point is being made (en)' {
        @(Format-FpsRestorePoint -Stage taking -Language en)[0] | Should -BeExactly 'Making sure there is a restore point ...'
    }
}

Describe 'Format-FpsProgressLine' {
    It 'prints the position, the status word and the text (en)' {
        $lines = @(Format-FpsProgressLine -Index 1 -Total 14 -Status fixed -Text 'Power throttling is now off.' -Language en)
        $lines | Should -Be @(' [ 1/14] ok         Power throttling is now off.')
    }
    It 'starts the text in the same column for every status (<_>)' -ForEach 'en', 'tr' {
        $columns = @(@(foreach ($status in 'fixed', 'failed', 'skipped') {
                @(Format-FpsProgressLine -Index 3 -Total 9 -Status $status -Text 'XYZ' -Language $_)[0].IndexOf('XYZ')
            }) | Sort-Object -Unique)
        $columns.Count | Should -Be 1
    }
    It 'tells the three states apart by a word, with no colour' {
        $words = @(foreach ($status in 'fixed', 'failed', 'skipped') {
                @(Format-FpsProgressLine -Index 1 -Total 1 -Status $status -Text 'XYZ' -Language en)[0].Replace('XYZ', '').Trim()
            })
        @($words | Sort-Object -Unique).Count | Should -Be 3
        $words[1] | Should -BeExactly '[1/1] NOT FIXED'
    }
    It 'wraps the text and the detail under the text column' {
        $lines = @(Format-FpsProgressLine -Index 3 -Total 14 -Status failed -Text ('word ' * 20).Trim() -Detail 'The value read back did not match.' -Language en)
        $lines.Count | Should -Be 3
        $column = $lines[0].IndexOf('word')
        $lines[1].IndexOf('word') | Should -Be $column
        $lines[2] | Should -BeExactly ((' ' * $column) + 'The value read back did not match.')
        foreach ($line in $lines) { $line.Length | Should -BeLessOrEqual 80 }
    }
}

Describe 'Format-FpsClosing' {
    It 'prints the totals, the ones not fixed, the restart line, the undo line and the site (en)' {
        $en = Read-Strings 'en'
        $lines = @(Format-FpsClosing -Fixed 13 -Failed 1 -FailedNames @('Limit receive queues - Ethernet (network:rss_queues)') -RebootNeeded -SiteUrl 'https://example.invalid/fpstune/' -Language en)
        $lines[0] | Should -BeExactly ''
        $lines[1] | Should -BeExactly 'Done: 13 fixed, 1 not fixed.'
        $lines[2] | Should -BeExactly 'Not fixed: Limit receive queues - Ethernet (network:rss_queues)'
        $lines[3] | Should -BeExactly $en.applyReboot
        $lines[4] | Should -MatchExactly '^To undo: Windows System Restore'
        $lines[-1] | Should -MatchExactly 'https://example\.invalid/fpstune/$'
    }
    It 'adds the skipped count only above 0' {
        @(Format-FpsClosing -Fixed 2 -Failed 0 -Skipped 3 -Language en)[1] | Should -BeExactly 'Done: 2 fixed, 0 not fixed, 3 skipped.'
        @(Format-FpsClosing -Fixed 2 -Failed 0 -Language en)[1] | Should -BeExactly 'Done: 2 fixed, 0 not fixed.'
    }
    It 'has no restart line unless one is needed, and no undo line when nothing was fixed' {
        $en = Read-Strings 'en'
        $text = Get-Text (Format-FpsClosing -Fixed 0 -Failed 2 -Language en)
        $text | Should -Not -MatchExactly ([regex]::Escape($en.applyReboot))
        $text | Should -Not -MatchExactly 'To undo'
    }
    It 'prints no address when no site is given' {
        (Get-Text (Format-FpsClosing -Fixed 1 -Failed 0 -Language en)) | Should -Not -MatchExactly 'http|\{0\}'
    }
    It 'says so when there was nothing to fix (<_>)' -ForEach 'en', 'tr' {
        $s = Read-Strings $_
        $lines = @(Format-FpsClosing -Fixed 0 -Failed 0 -Language $_)
        ($lines -join ' ').Trim() | Should -BeExactly $s.'closing.nothing'
    }
    It 'is Turkish under tr' {
        $text = Get-Text (Format-FpsClosing -Fixed 13 -Failed 1 -Language tr)
        $text | Should -MatchExactly ('Bitti: 13 d' + [char]0x00FC + 'zeltildi')
        $text | Should -Not -MatchExactly 'Done'
    }
}

Describe 'Format-FpsReport (the text that is copied, #130 U3)' {
    BeforeAll {
        function script:New-Result([string]$Id, [string]$Status, [string]$Reason, $Data, $Label) {
            $entry = [pscustomobject]@{ Id = $Id; Data = $Data }
            $state = New-Row $Id 'will-fix' $(if ($Label) { '{6F9A2C1E-0000-0000-0000-000000000001}' }) $entry
            $state.Label = $Label
            $state.Error = 'RAW error text of detect'
            [pscustomobject]@{ State = $state; Status = $Status; Reason = $Reason; Detail = 'RAW-EXCEPTION' }
        }
        $t = { param($en, $tr) [pscustomobject]@{ en = $en; tr = $tr } }
        $script:reportResults = @(
            (New-Result 'power:boost' 'fixed' '' ([pscustomobject]@{ kind = 'tweak'; title = (& $t 'Restore boost' 'Geri al'); revert = 'Set-ItemProperty -Path HKLM:\X -Name Boost -Value 2 -Type DWord' }))
            (New-Result 'adapters:eee' 'fixed' '' ([pscustomobject]@{ kind = 'tweak'; title = (& $t 'Turn off EEE' 'Kapat'); revert = 'Reset-NetAdapterAdvancedProperty -Name $Instance -RegistryKeyword EEE' }) 'Ethernet 2')
            (New-Result 'network:guard' 'fixed' '' ([pscustomobject]@{ kind = 'tweak'; guard = $true; title = (& $t 'Restore Teredo' 'Teredo') }))
            (New-Result 'cleanup:temp' 'fixed' '' ([pscustomobject]@{ kind = 'cleanup'; title = (& $t 'Remove temp files' 'Sil') }))
            (New-Result 'power:bad' 'failed' 'not-verified' ([pscustomobject]@{ kind = 'tweak'; title = (& $t 'Turn off throttling' 'Kis'); revert = 'REVERT-OF-A-ROW-THAT-DID-NOT-CHANGE' }))
            (New-Result 'game_mw4:x' 'skipped' 'game-running' ([pscustomobject]@{ kind = 'tweak'; title = (& $t 'Lower shadows' 'Golge'); revert = 'REVERT-OF-A-SKIPPED-ROW' }))
        )
        $script:reportUnreadable = @((New-Result 'audio:enh' 'x' '' ([pscustomobject]@{ kind = 'tweak'; title = (& $t 'Turn off enhancements' 'Ses') })).State)
    }
    It 'holds the revert command of every changed setting, verbatim and on one line (<_>)' -ForEach 'en', 'tr' {
        $lines = @(Format-FpsReport -Results $script:reportResults -Language $_)
        foreach ($result in @($script:reportResults | Where-Object { $_.Status -ceq 'fixed' -and $_.State.Entry.Data.PSObject.Properties['revert'] })) {
            @($lines | Where-Object { $_.EndsWith([string]$result.State.Entry.Data.revert, [StringComparison]::Ordinal) }).Count | Should -Be 1 -Because $result.State.Id
        }
    }
    It 'names each changed setting with its device and its id, and the device id a per-device command needs' {
        $en = Read-Strings 'en'
        $lines = @(Format-FpsReport -Results $script:reportResults -Language en)
        $lines | Should -Contain ([string]::Format($en.'report.fixed', 4))
        $at = [Array]::IndexOf($lines, ' - Turn off EEE - Ethernet 2 (adapters:eee)')
        $at | Should -BeGreaterThan 0
        $lines[$at + 1] | Should -BeExactly ('   ' + [string]::Format($en.'report.instance', '{6F9A2C1E-0000-0000-0000-000000000001}'))
        $lines[$at + 2] | Should -BeExactly ('   ' + [string]::Format($en.'report.undo', 'Reset-NetAdapterAdvancedProperty -Name $Instance -RegistryKeyword EEE'))
    }
    It 'says there is nothing to undo for a guard, and that a cleanup cannot be undone' {
        $en = Read-Strings 'en'
        $lines = @(Format-FpsReport -Results $script:reportResults -Language en)
        $lines[[Array]::IndexOf($lines, ' - Restore Teredo (network:guard)') + 1] | Should -BeExactly ('   ' + $en.'apply.reason.no-revert')
        $lines[[Array]::IndexOf($lines, ' - Remove temp files (cleanup:temp)') + 1] | Should -BeExactly ('   ' + $en.'report.cleanupNoUndo')
    }
    It 'lists what was not fixed and what was skipped with the reason sentence and its code, and no revert of theirs' {
        $en = Read-Strings 'en'
        $lines = @(Format-FpsReport -Results $script:reportResults -Language en)
        $lines | Should -Contain ([string]::Format($en.'report.failed', 1))
        $lines | Should -Contain " - Turn off throttling (power:bad): $($en.'apply.reason.not-verified') [not-verified]"
        $lines | Should -Contain ([string]::Format($en.'report.skipped', 1))
        $lines | Should -Contain " - Lower shadows (game_mw4:x): $($en.'apply.reason.game-running') [game-running]"
        (Get-Text $lines) | Should -Not -MatchExactly 'REVERT-OF'
    }
    It 'starts with the release, the totals and the restart need, and lists the unreadable ones by id' {
        $en = Read-Strings 'en'
        $lines = @(Format-FpsReport -Results $script:reportResults -Unreadable $script:reportUnreadable -Version 'v1.2.3' -RebootNeeded -Language en)
        $lines[0] | Should -BeExactly ([string]::Format($en.'report.heading', 'fpstune v1.2.3'))
        $lines[1] | Should -BeExactly 'Done: 4 fixed, 1 not fixed, 1 skipped.'
        $lines[2] | Should -BeExactly $en.applyReboot
        $lines | Should -Contain ([string]::Format($en.'report.unreadable', 1))
        $lines | Should -Contain ' - Turn off enhancements (audio:enh)'
    }
    It 'never carries raw error text, and leaves out a section at 0' {
        $text = Get-Text (Format-FpsReport -Results @($script:reportResults[0]) -Unreadable @() -Language en)
        $text | Should -Not -MatchExactly 'RAW'
        $text | Should -Not -MatchExactly 'NOT FIXED|SKIPPED|COULD NOT READ'
    }
    It 'is Turkish under tr' {
        (Get-Text (Format-FpsReport -Results $script:reportResults -Language tr)) | Should -Not -MatchExactly 'Done|NOT FIXED|Restore boost'
    }
}

Describe 'Preflight: a running game or launcher (#113)' {
    BeforeAll {
        $steam = [pscustomobject]@{ Id = 'background:steam_x'; Data = [pscustomobject]@{ kind = 'tweak'; game = 'steam'; title = [pscustomobject]@{ en = 'Steam x'; tr = 'Steam x' } } }
        $script:gameRows = @(
            (New-FixRow 'game_abc:a' 'A')
            (New-FixRow 'game_abc:b' 'B')
            (New-FixRow 'game_hots:c' 'C')
            (New-Row 'game_cs2:d' 'already-right' $null)
            (New-Row 'background:steam_x' 'will-fix' $null $steam)
            (New-FixRow 'power:e' 'E')
        )
    }

    It 'names the game of a state: the folder title, else the game field, else nothing' {
        ($script:gameRows | ForEach-Object { [string](Get-FpsRowGame -State $_) }) -join ',' | Should -BeExactly 'abc,abc,hots,cs2,steam,'
    }

    It 'prints one line per running game or launcher that has a setting to fix (<_>)' -ForEach @('en', 'tr') {
        $s = Read-Strings $_
        $start = { param($name) ([string]::Format($s.'summary.gameRunning', $name, 0)).Split('(')[0] }
        $lines = @(Format-FpsSummary -Rows $script:gameRows -Language $_ -RunningGames @('abc', 'steam', 'cs2', 'abc'))
        $text = Get-Text $lines
        @($lines | Where-Object { $_.StartsWith('abc ', [StringComparison]::Ordinal) }).Count | Should -Be 1
        @($lines | Where-Object { $_.StartsWith('steam ', [StringComparison]::Ordinal) }).Count | Should -Be 1
        @($lines | Where-Object { $_.StartsWith('cs2 ', [StringComparison]::Ordinal) -or $_.StartsWith('hots ', [StringComparison]::Ordinal) }).Count | Should -Be 0
        ($text -replace '\s+', ' ') | Should -BeLike ('*' + ([string]::Format($s.'summary.gameRunning', 'abc', 2)) + '*')
        @($lines | Where-Object { $_.Length -gt 80 }).Count | Should -Be 0
    }

    It 'names the game by its display name when the strings carry one' {
        $s = Read-Strings 'en'
        $lines = @(Format-FpsSummary -Rows @(New-FixRow 'game_mw4:a' 'A') -Language en -RunningGames @('mw4'))
        @($lines | Where-Object { $_.StartsWith("$($s.'category.game_mw4') is running", [StringComparison]::Ordinal) }).Count | Should -Be 1
    }

    It 'prints no such line when no game runs' {
        $with = @(Format-FpsSummary -Rows $script:gameRows -Language en -RunningGames @())
        (Get-Text $with) | Should -Not -Match 'is running'
    }
}

Describe 'Benefit summary by gain kind' {
    BeforeAll {
        function script:New-GainRow([string]$Id, [string[]]$Gain, [string]$Class = 'will-fix') {
            $row = New-FixRow $Id "Title $Id"
            $row.Class = $Class
            $row | Add-Member -NotePropertyName Gain -NotePropertyValue $Gain
            $row
        }
        $script:gainRows = @(
            (New-GainRow 'power:a' @('fps', 'latency'))
            (New-GainRow 'power:b' @('fps'))
            (New-GainRow 'power:c' @('thermal'))
            (New-GainRow 'privacy:d' @('privacy'))
            (New-GainRow 'cleanup:e' @('experience') 'cleanup')
        )
    }

    It 'counts a setting under each of its kinds, in the fixed order, zero kinds left out' {
        $counts = @(Get-FpsGainCounts -Rows $script:gainRows)
        ($counts | ForEach-Object { "$($_.Kind)=$($_.Count)" }) -join ' ' | Should -BeExactly 'fps=2 latency=1 thermal=1 disk=1 privacy=1 experience=1'
    }

    It 'closing: a heading and one line per kind, singular and plural (en)' {
        $lines = @(Format-FpsClosing -Fixed 5 -Failed 0 -FixedRows $script:gainRows -Language en)
        $at = [array]::IndexOf($lines, 'What you improved:')
        $at | Should -Be 2
        $lines[($at + 1)..($at + 6)] | Should -BeExactly @('  Frame rate: 2 settings', '  Response time: 1 setting', '  Heat and power: 1 setting', '  Disk space: 1 setting', '  Privacy: 1 setting', '  Ease of use: 1 setting')
    }

    It 'closing: the same block in Turkish' {
        $tr = Read-Strings 'tr'
        $lines = @(Format-FpsClosing -Fixed 5 -Failed 0 -FixedRows $script:gainRows -Language tr)
        $lines | Should -Contain $tr.'closing.gainHeading'
        $lines | Should -Contain "  $($tr.'gain.fps'): 2 ayar"
        $lines | Should -Contain "  $($tr.'gain.thermal'): 1 ayar"
    }

    It 'closing: no block when nothing was fixed' {
        $lines = @(Format-FpsClosing -Fixed 0 -Failed 2 -FailedNames @('A (x:a)', 'B (x:b)') -Language en)
        $lines | Should -Not -Contain 'What you improved:'
        (Get-Text $lines) | Should -Not -Match 'Frame rate'
    }

    It 'summary: one line under the list names the kinds of the settings Enter fixes (<Language>)' -ForEach @(
        @{ Language = 'en'; Like = 'These fixes are for: Frame rate (2), Response time (1), Heat and power (1), Disk*' }
        @{ Language = 'tr'; Like = '*(2), *(1), *' }
    ) {
        $s = Read-Strings $Language
        $advanced = New-GainRow 'power:z' @('network')
        $advanced.Risk = 'advanced'
        $lines = @(Format-FpsSummary -Rows (@($script:gainRows) + $advanced) -Language $Language)
        $start = ([string]$s.'summary.gainLine').Split('{')[0]
        $hit = @($lines | Where-Object { $_.StartsWith($start, [StringComparison]::Ordinal) })
        $hit.Count | Should -Be 1
        $hit[0] | Should -BeLike $Like
        (Get-Text $lines) | Should -Not -Match ([regex]::Escape($s.'gain.network'))
        @($lines | Where-Object { $_.Length -gt 80 }).Count | Should -Be 0
    }

    It 'summary: no such line when nothing will be fixed' {
        $s = Read-Strings 'en'
        (Get-Text (Format-FpsSummary -Rows @(New-Row 'power:a' 'already-right' $null) -Language en)) | Should -Not -Match 'These fixes are for'
    }

    It 'has a label for every gain kind of the schema, in en and tr' {
        $schema = [IO.File]::ReadAllText((Join-Path $PSScriptRoot '../../schema/tweak.schema.json'), $script:utf8) | ConvertFrom-Json
        $kinds = @($schema.properties.gain.items.enum)
        ($kinds | Sort-Object) -join ',' | Should -BeExactly (($script:FpsGainOrder | Sort-Object) -join ',')
        foreach ($name in 'en', 'tr') {
            $s = Read-Strings $name
            foreach ($kind in $kinds) { [string]$s."gain.$kind" | Should -Not -BeNullOrEmpty }
        }
    }

    It 'claims no result: no number unit and no outcome verb in the gain strings (C11)' {
        foreach ($name in 'en', 'tr') {
            foreach ($p in (Read-Strings $name).PSObject.Properties) {
                if ($p.Name -cnotmatch '^(gain\.|closing\.gain|summary\.gainLine)') { continue }
                ([string]$p.Value -creplace '\{[0-9]\}', '') | Should -Not -Match '%|\d|\bms\b|\bfps\b|increas|reduc|faster|lower|higher|art[tm]|azal|d[u\u00fc][s\u015f][tm]'
            }
        }
        $all = (@(Format-FpsClosing -Fixed 5 -FixedRows $script:gainRows -Language en) + @(Format-FpsSummary -Rows $script:gainRows -Language en)) -join ' '
        $all | Should -Not -Match '\d\s*(%|ms\b|fps\b)'
    }
}

Describe 'Phase lines' {
    It 'never pass 80 columns and never print (<_>)' -ForEach 'en', 'tr' {
        $long = ('word ' * 30).Trim()
        $out = @(
            Format-FpsHeader -Version 'v10.20.30' -SiteUrl 'https://sungurerdim.github.io/fpstune/' -Language $_
            Format-FpsRestorePoint -Stage taking -Language $_
            Format-FpsRestorePoint -Stage done -Language $_
            Format-FpsProgressLine -Index 7 -Total 340 -Status failed -Text $long -Detail $long -Language $_
            Format-FpsClosing -Fixed 300 -Failed 20 -Skipped 20 -FailedNames @($long, 'x') -RebootNeeded -SiteUrl 'https://sungurerdim.github.io/fpstune/' -Language $_
            Format-FpsClosing -Fixed 0 -Failed 0 -Language $_
        ) 6>&1
        @($out | Where-Object { $_ -isnot [string] }).Count | Should -Be 0
        foreach ($line in $out) { $line.Length | Should -BeLessOrEqual 80 -Because $line }
    }
}

Describe 'Format-FpsSummary manual rows' {
    It 'lists each one by title under its category, without its steps' {
        $en = Read-Strings 'en'
        $lines = @(Format-FpsSummary -Rows $script:rows -Language en)
        $head = [Array]::IndexOf($lines, 'NEEDS YOU (1)')
        $head | Should -BeGreaterThan 0
        $lines[$head + 1] | Should -BeExactly $en.'summary.manualNote'
        $lines[$head + 2] | Should -BeExactly ' hardware'
        $lines[$head + 3] | Should -BeExactly '   - Turn on the memory profile'
        (Get-Text $lines) | Should -Not -MatchExactly 'Open the BIOS'
    }
    It 'omits the manual section at 0' {
        $text = Get-Text (Format-FpsSummary -Rows @(New-Row 'power:a' 'will-fix' $null) -Language en)
        $text | Should -Not -MatchExactly 'NEEDS YOU'
    }
}

Describe 'Format-FpsManualSteps' {
    It 'prints the steps as a numbered list, one step per line (en)' {
        $en = Read-Strings 'en'
        $lines = @(Format-FpsManualSteps -Rows $script:rows -Language en)
        $at = [Array]::IndexOf($lines, '    1. Open the BIOS.')
        $at | Should -BeGreaterThan 0
        $lines[$at - 1] | Should -BeExactly ' - Turn on the memory profile'
        $lines[$at - 2] | Should -BeExactly $en.'manual.stepsNote'
        $lines[$at - 3] | Should -BeExactly 'NEEDS YOU (1)'
        $lines[$at + 1] | Should -BeExactly '    2. Enable the memory profile.'
        $lines[$at + 2] | Should -BeExactly '    3. Save.'
    }
    It 'prints the steps in Turkish and not the English text' {
        $lines = @(Format-FpsManualSteps -Rows $script:rows -Language tr)
        $lines | Should -Contain ('    2. Bellek profilini etkinle' + [char]0x015F + 'tir.')
        $lines | Should -Contain '    3. Kaydet.'
        (Get-Text $lines) | Should -Not -MatchExactly 'Open the BIOS'
    }
    It 'still prints steps given as one string' {
        $row = New-Row 'hardware:xmp' 'manual' $null
        $row | Add-Member -NotePropertyName Steps -NotePropertyValue ([pscustomobject]@{ en = 'Do the thing.'; tr = 'Yap.' })
        @(Format-FpsManualSteps -Rows @($row) -Language en) | Should -Contain '    1. Do the thing.'
    }
    It 'names the catalogue id and says so when no title and no steps are known' {
        $en = Read-Strings 'en'
        $lines = @(Format-FpsManualSteps -Rows @(New-Row 'hardware:xmp' 'manual' $null) -Language en)
        $lines | Should -Contain ' - hardware:xmp'
        $lines | Should -Contain ('    ' + $en.manualNoSteps)
    }
    It 'returns nothing when no state is manual' {
        @(Format-FpsManualSteps -Rows @(New-Row 'power:a' 'will-fix' $null) -Language en).Count | Should -Be 0
    }
    It 'keeps every line of the shipped manual rows within 80 columns (<_>)' -ForEach 'en', 'tr' {
        . (Join-Path $PSScriptRoot '../Catalogue.ps1')
        $states = @(Get-FpsCatalogue -Root (Join-Path $PSScriptRoot '../../tweaks') | Where-Object { $_.Data.kind -ceq 'manual' } | ForEach-Object { New-Row $_.Id 'manual' $null $_ })
        $lines = @(Format-FpsManualSteps -Rows $states -Language $_)
        $lines.Count | Should -BeGreaterThan $states.Count
        foreach ($line in $lines) { $line.Length | Should -BeLessOrEqual 80 -Because $line }
    }
}

Describe 'Summary at catalogue scale (#130 U2)' {
    BeforeAll {
        . (Join-Path $PSScriptRoot '../Catalogue.ps1')
        $real = @(Get-FpsCatalogue -Root (Join-Path $PSScriptRoot '../../tweaks'))
        $tweaks = @($real | Where-Object { $_.Data.kind -ceq 'tweak' })
        $manuals = @($real | Where-Object { $_.Data.kind -ceq 'manual' })
        # 300 states: 40 to fix (every third one on a named device), 6 manual,
        # 4 unreadable, 20 not on this PC, 230 already right. No row is in two classes.
        $script:scale = @(
            for ($n = 0; $n -lt 40; $n++) {
                $state = New-Row $tweaks[$n * 4].Id 'will-fix' $null $tweaks[$n * 4]
                if ($n % 3 -eq 0) { $state.Instance = "dev$n"; $state.RowId = "$($state.Id)@dev$n"; $state.Label = 'Intel(R) Ethernet Controller (3) I225-V' }
                $state.Risk = $null
                $state
            }
            for ($n = 0; $n -lt 6; $n++) { New-Row $manuals[$n].Id 'manual' $null $manuals[$n] }
            for ($n = 0; $n -lt 4; $n++) { New-Row $tweaks[$n * 4 + 1].Id 'unreadable' $null $tweaks[$n * 4 + 1] }
            for ($n = 0; $n -lt 20; $n++) { New-Row $tweaks[$n * 4 + 2].Id 'not-applicable' $null $tweaks[$n * 4 + 2] }
            for ($n = 0; $n -lt 230; $n++) { $e = $tweaks[($n % 40) * 4 + 3]; New-Row $e.Id 'already-right' "i$n" $e }
        )
    }
    It 'holds 300 states and every line within 80 columns (<_>)' -ForEach 'en', 'tr' {
        $script:scale.Count | Should -Be 300
        foreach ($line in @(Format-FpsSummary -Rows $script:scale -Language $_)) { $line.Length | Should -BeLessOrEqual 80 -Because $line }
    }
    It 'prints class counts that add up to the number of states (<_>)' -ForEach 'en', 'tr' {
        $sum = 0
        foreach ($line in @(Format-FpsSummary -Rows $script:scale -Language $_)) {
            $m = [regex]::Match([string]$line, '^  \S.*? +(\d+)$')
            if ($m.Success) { $sum += [int]$m.Groups[1].Value }
        }
        $sum | Should -Be 300
    }
    It 'lists every will-fix, advanced and manual one by title under the display name of its category (<_>)' -ForEach 'en', 'tr' {
        $s = Read-Strings $_
        $heading = ''
        $seen = @{}
        foreach ($line in @(Format-FpsSummary -Rows $script:scale -Language $_)) {
            if ($line -cmatch '^ (\S.*)$') { $heading = $Matches[1]; continue }
            if ($line -cmatch '^ +(\d+\.|-) (.+)$') { $seen["$heading|$($Matches[2])"] = $true }
        }
        $listed = @($script:scale | Where-Object { $_.Class -ceq 'will-fix' -or $_.Class -ceq 'manual' })
        $listed.Count | Should -Be 46
        foreach ($state in $listed) {
            $category = [string]$s."category.$(([string]$state.Id).Split(':')[0])"
            $category | Should -Not -BeNullOrEmpty
            $name = Get-FpsRowName -Row $state -Language $_
            $first = @(Format-FpsWrapped -Text $name -Width 50)[0]
            @($seen.Keys | Where-Object { $_.StartsWith("$category|$first", [StringComparison]::Ordinal) }).Count | Should -BeGreaterThan 0 -Because "$name under $category"
        }
    }
    It 'names the device of a per-device one' {
        $text = (Get-Text (Format-FpsSummary -Rows $script:scale -Language en)) -replace '\s+', ' '
        [regex]::Matches($text, ' - Intel\(R\) Ethernet Controller \(3\) I225-V').Count | Should -Be 14
    }
    It 'prints no title of a state that is already right, not on this PC or unreadable (<_>)' -ForEach 'en', 'tr' {
        $text = (Get-Text (Format-FpsSummary -Rows $script:scale -Language $_)) -replace '\s+', ' '
        $hidden = @($script:scale | Where-Object { $_.Class -cne 'will-fix' -and $_.Class -cne 'manual' })
        $hidden.Count | Should -Be 254
        foreach ($state in $hidden) {
            $title = [string]$state.Entry.Data.title.$_
            $text.Contains($title) | Should -BeFalse -Because $state.Id
        }
    }
    It 'prints no steps, so the screen stays short (<_>)' -ForEach 'en', 'tr' {
        @(Format-FpsSummary -Rows $script:scale -Language $_).Count | Should -BeLessThan 140
    }
}

Describe 'Format-FpsSummary will-fix list and risk' {
    BeforeAll {
        $script:fixRows = @(
            (New-FixRow 'power:boost' ([pscustomobject]@{ en = 'Restore the CPU boost mode'; tr = 'Mod geri' }))
            (New-FixRow 'network:rss' ([pscustomobject]@{ en = 'Limit receive queues'; tr = 'Kuyruk' }) 'advanced' ([pscustomobject]@{ en = 'The effect is not measured.'; tr = 'Etki yok.' }))
            (New-FixRow 'power:throttle' ([pscustomobject]@{ en = 'Turn off power throttling'; tr = 'Kapat' }) 'moderate' ([pscustomobject]@{ en = 'Raises heat on a laptop.'; tr = 'Isi artar.' }) 'reboot')
            (New-FixRow 'network:teredo' 'Restore the Teredo setting')
        )
        $script:en = Read-Strings 'en'
        function script:Find-Line($Lines, [string]$Text) {
            for ($n = 0; $n -lt $Lines.Count; $n++) { if (([string]$Lines[$n]).Contains($Text)) { return $n } }
            -1
        }
    }
    It 'lists each will-fix title, numbered, under the will-fix heading' {
        $lines = @(Format-FpsSummary -Rows $script:fixRows -Language en)
        $head = [Array]::IndexOf($lines, [string]::Format($script:en.'summary.fixHeading', 3))
        $head | Should -BeGreaterOrEqual 0
        $lines[$head + 1] | Should -BeExactly ' Power'
        $lines[$head + 2] | Should -BeExactly '   1. Restore the CPU boost mode'
        (Find-Line $lines '   2. Turn off power throttling') | Should -BeGreaterThan $head
        $lines | Should -Contain ' Network'
        $lines | Should -Contain '   3. Restore the Teredo setting'
    }
    It 'puts advanced ones in their own block, after the will-fix block' {
        $lines = @(Format-FpsSummary -Rows $script:fixRows -Language en)
        $head = [Array]::IndexOf($lines, [string]::Format($script:en.'summary.advancedHeading', 1))
        $lastNormal = Find-Line $lines 'Restore the Teredo setting'
        $head | Should -BeGreaterThan $lastNormal
        $lines[$head - 1] | Should -BeExactly ''
        $lines | Should -Contain $script:en.'summary.advancedNote'
        (Find-Line $lines 'Limit receive queues') | Should -BeGreaterThan $head
        (Find-Line $lines 'The effect is not measured.') | Should -Be ((Find-Line $lines 'Limit receive queues') + 1)
    }
    It 'prints the risk note of a moderate one under its title, inside the will-fix block' {
        $lines = @(Format-FpsSummary -Rows $script:fixRows -Language en)
        $title = Find-Line $lines 'Turn off power throttling'
        $lines[$title + 1] | Should -BeExactly '      ! Raises heat on a laptop.'
        $title | Should -BeLessThan (Find-Line $lines 'ADVANCED')
    }
    It 'tags the one that needs a restart and no other' {
        $lines = @(Format-FpsSummary -Rows $script:fixRows -Language en)
        $tagged = @($lines | Where-Object { $_.Contains($script:en.'summary.restartTag') })
        $tagged.Count | Should -Be 1
        $tagged[0] | Should -MatchExactly 'Turn off power throttling'
    }
    It 'uses the Turkish title and note' {
        $lines = @(Format-FpsSummary -Rows $script:fixRows -Language tr)
        $lines | Should -Contain '      ! Etki yok.'
        (Get-Text $lines) | Should -Not -MatchExactly 'The effect is not measured'
    }
    It 'reads title, risk and restart from the catalogue entry when the state has none' {
        $entry = [pscustomobject]@{ Id = 'power:x'; Data = [pscustomobject]@{
                kind = 'tweak'; risk = 'advanced'; restart = 'reboot'
                title = [pscustomobject]@{ en = 'Entry title'; tr = 'Baslik' }
                riskNote = [pscustomobject]@{ en = 'Entry note.'; tr = 'Not.' } } }
        $state = New-Row 'power:x' 'will-fix' $null $entry
        $state.Risk = $null
        $lines = @(Format-FpsSummary -Rows @($state) -Language en)
        $head = Find-Line $lines 'ADVANCED'
        $head | Should -BeGreaterOrEqual 0
        $lines[$head + 2] | Should -BeExactly ' Power'
        $lines[$head + 3] | Should -BeExactly ('   1. Entry title ' + $script:en.'summary.restartTag')
        $lines[$head + 4] | Should -BeExactly '      ! Entry note.'
    }
    It 'has no will-fix or advanced block at 0' {
        $text = Get-Text (Format-FpsSummary -Rows @(New-Row 'power:a' 'already-right' $null) -Language en)
        $text | Should -Not -MatchExactly 'WILL FIX \('
        $text | Should -Not -MatchExactly 'ADVANCED \('
    }
}

Describe 'Format-FpsSummary unreadable and not applicable' {
    It 'is absent at 0' {
        $text = Get-Text (Format-FpsSummary -Rows $script:rowsClean -Language en)
        $text | Should -Not -MatchExactly 'Could not read'
        $text | Should -Not -MatchExactly 'Not on this PC'
    }
    It 'counts the unreadable ones and lists none of them' {
        $lines = @(Format-FpsSummary -Rows $script:rows -Language en)
        $lines | Should -Contain '  Could not read     2'
        $lines | Should -Contain '  Not on this PC     1'
        (Get-Text $lines) | Should -Not -MatchExactly 'Turn off the power throttle'
    }
}

Describe 'Display names' {
    BeforeAll {
        $script:guidA = '{6F9A2C1E-1111-2222-3333-000000000001}'
        $script:guidB = '{6F9A2C1E-1111-2222-3333-000000000002}'
        $title = [pscustomobject]@{ en = 'Limit receive queues'; tr = 'Kuyruk' }
        $script:deviceRows = @(
            (New-FixRow 'network:rss' $title 'low' $null 'none' $script:guidA 'Ethernet')
            (New-FixRow 'network:rss' $title 'advanced' 'Note.' 'none' $script:guidB 'Wi-Fi')
        )
        $unreadable = New-FixRow 'network:rss' $title 'low' $null 'none' '{6F9A2C1E-1111-2222-3333-000000000003}' 'Ethernet 2'
        $unreadable.Class = 'unreadable'
        # Detect falls back to the instance id when a device reports no label.
        $noLabel = New-FixRow 'audio:enh' 'Turn off enhancements' 'low' $null 'none' $script:guidA $script:guidA
        $noTitle = New-Row 'power:x' 'will-fix' $script:guidB
        $script:deviceRows += @($unreadable, $noLabel, $noTitle)
    }
    It 'names a per-device one by title and device label' {
        Get-FpsRowName -Row $script:deviceRows[0] -Language en | Should -BeExactly 'Limit receive queues - Ethernet'
        Get-FpsRowName -Row $script:deviceRows[0] -Language tr | Should -BeExactly 'Kuyruk - Ethernet'
    }
    It 'gives two devices two different names' {
        $lines = @(Format-FpsSummary -Rows $script:deviceRows -Language en)
        $lines | Should -Contain '   1. Limit receive queues - Ethernet'
        $lines | Should -Contain '   1. Limit receive queues - Wi-Fi'
    }
    It 'drops a label that is only the instance id' {
        Get-FpsRowName -Row $script:deviceRows[3] -Language en | Should -BeExactly 'Turn off enhancements'
    }
    It 'falls back to the catalogue id, never the instance' {
        Get-FpsRowName -Row $script:deviceRows[4] -Language en | Should -BeExactly 'power:x'
    }
    It 'prints no GUID and no instance id on any line (<_>)' -ForEach 'en', 'tr' {
        foreach ($line in @(Format-FpsSummary -Rows ($script:deviceRows + $script:rows) -Language $_)) {
            $line | Should -Not -MatchExactly '\{?[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}\}?'
            $line | Should -Not -MatchExactly '@'
            $line | Should -Not -MatchExactly 'eth[0-9]'
        }
    }
}

Describe 'No colour, plain glyphs' {
    BeforeAll {
        function script:Get-Screen([string]$Language) {
            $rows = @($script:rows) + @(New-FixRow 'network:adv' 'Advanced one' 'advanced' 'Note.' 'reboot')
            @(
                Format-FpsHeader -Version 'v1.0.0' -SiteUrl 'https://example.invalid/' -Language $Language
                Format-FpsSummary -Rows $rows -Language $Language
                Format-FpsPrompt -Count 3 -Language $Language
                Format-FpsRestorePoint -Stage taking -Language $Language
                Format-FpsRestorePoint -Stage done -Language $Language
                foreach ($status in 'fixed', 'failed', 'skipped') { Format-FpsProgressLine -Index 1 -Total 3 -Status $status -Text 'Text.' -Language $Language }
                Format-FpsClosing -Fixed 1 -Failed 1 -Skipped 1 -FailedNames @('Name (id)') -RebootNeeded -SiteUrl 'https://example.invalid/' -Language $Language
            )
        }
    }
    It 'uses ASCII only in English, so conhost on any code page shows it' {
        foreach ($line in (Get-Screen 'en')) { $line | Should -MatchExactly '^[\x20-\x7E]*$' }
    }
    It 'adds only Turkish letters to ASCII in Turkish' {
        $letters = -join @(0x0131, 0x0130, 0x011F, 0x011E, 0x015F, 0x015E, 0x00E7, 0x00C7, 0x00F6, 0x00D6, 0x00FC, 0x00DC | ForEach-Object { [char]$_ })
        foreach ($line in (Get-Screen 'tr')) { $line | Should -MatchExactly ('^[\x20-\x7E' + $letters + ']*$') }
    }
    It 'emits no escape sequence, with or without NO_COLOR' {
        $old = $env:NO_COLOR
        try {
            foreach ($value in $null, '1') {
                $env:NO_COLOR = $value
                foreach ($lang in 'en', 'tr') {
                    (Get-Screen $lang) -join "`n" | Should -Not -MatchExactly ([string][char]27)
                }
            }
        }
        finally { $env:NO_COLOR = $old }
    }
    It 'sets no colour in Summary.ps1' {
        $source = [IO.File]::ReadAllText((Join-Path $PSScriptRoot '../Summary.ps1'))
        $source | Should -Not -MatchExactly 'ForegroundColor|BackgroundColor|\[char\]27|\[char\]0x1[Bb]'
    }
    It 'marks each block with a word, so no state depends on colour' {
        $en = Read-Strings 'en'
        $text = (Get-Screen 'en') -join "`n"
        foreach ($key in 'summary.fixHeading', 'summary.advancedHeading', 'summary.manualHeading') {
            $text | Should -MatchExactly ([regex]::Escape(($en.$key -creplace ' ?\(\{0\}\)', '')))
        }
        @($en.statusFixed, $en.statusFailed, $en.statusSkipped | Sort-Object -Unique).Count | Should -Be 3
    }
}

Describe 'Format-FpsSummary claims' {
    It 'has no line with a number followed by %, ms or fps' {
        foreach ($lang in 'en', 'tr') {
            foreach ($set in @($script:rows, $script:rowsClean)) {
                foreach ($line in @(Format-FpsSummary -Rows $set -Language $lang)) {
                    ([string]$line).ToLowerInvariant() | Should -Not -MatchExactly '\d\s*(%|ms\b|fps\b)'
                }
            }
        }
    }
}

Describe 'Cleanup rows in the summary' {
    BeforeAll {
        function script:New-CleanState([string]$Id, [string]$Bytes, [string]$Risk = 'safe') {
            $row = New-FixRow $Id "Delete $Id" $Risk
            $row.Class = 'cleanup'
            $row.Current = $Bytes
            $row
        }
    }
    It 'lists a cleanup under WILL FIX with its measured size, and counts it there' {
        $lines = @(Format-FpsSummary -Rows @((New-CleanState 'cleanup:temp' '1610612736'), (New-FixRow 'a:b' 'Turn it off')) -Language en)
        $lines | Should -Contain '  Will fix           2'
        $lines | Should -Contain '   1. Delete cleanup:temp (1.5 GB)'
        @($lines | Where-Object { $_ -cmatch 'COULD NOT READ' }).Count | Should -Be 0
    }
    It 'shows no size when it is not known beforehand' {
        @(Format-FpsSummary -Rows @(New-CleanState 'cleanup:dism' '-1') -Language en) | Should -Contain '   1. Delete cleanup:dism'
    }
    It 'formats <Bytes> bytes as <Text> under any culture' -ForEach @(
        @{ Bytes = 1610612736; Text = '1.5 GB' }, @{ Bytes = 209715200; Text = '200 MB' }, @{ Bytes = 1048575; Text = 'under 1 MB' }
    ) {
        $old = [Threading.Thread]::CurrentThread.CurrentCulture
        try {
            [Threading.Thread]::CurrentThread.CurrentCulture = New-Object Globalization.CultureInfo('tr-TR')
            Format-FpsSize -Bytes $Bytes -Language en | Should -BeExactly $Text
        }
        finally { [Threading.Thread]::CurrentThread.CurrentCulture = $old }
    }
}

Describe 'The cleanup screen (#133 K1)' {
    BeforeAll {
        function script:New-Clean([string]$Name, [string]$Group, [string]$Bytes, [bool]$Default = $false, [string]$Caution, $RiskNote) {
            $data = [pscustomobject]@{ kind = 'cleanup'; group = $Group; default = $Default; risk = 'low'; title = [pscustomobject]@{ en = "Remove $Name"; tr = "$Name sil" } }
            if ($Caution) { $data | Add-Member -NotePropertyName caution -NotePropertyValue $Caution }
            if ($RiskNote) { $data | Add-Member -NotePropertyName riskNote -NotePropertyValue $RiskNote }
            $state = New-Row "cleanup:$Name" 'cleanup' $null ([pscustomobject]@{ Id = "cleanup:$Name"; Data = $data })
            $state.Current = $Bytes
            $state
        }
        $note = [pscustomobject]@{ en = 'Every recorded error is erased.'; tr = 'Her hata silinir.' }
        # In catalogue order, which is not the order of the groups on the screen.
        $script:clean = @(
            (New-Clean 'browser' 'browsers' '2254857830')
            (New-Clean 'docker' 'containers' '-1' $false 'destructive')
            (New-Clean 'events' 'logs' '-1' $false 'evidence-erasing' $note)
            (New-Clean 'npm' 'developer' '1610612736')
            (New-Clean 'temp' 'system' '1288490188' $true)
            (New-Clean 'thumbs' 'system' '94371840')
            (New-Clean 'wer' 'logs' '15728640' $false 'evidence-erasing' $note)
        )
        $script:en = Read-Strings 'en'
    }

    It 'has a display name for every group of the schema, in both languages' {
        $schema = [IO.File]::ReadAllText((Join-Path $PSScriptRoot '../../schema/tweak.schema.json'), $script:utf8) | ConvertFrom-Json
        $groups = @($schema.properties.group.enum)
        $groups.Count | Should -BeGreaterThan 5
        ($script:FpsCleanupGroupOrder -join ',') | Should -BeExactly ($groups -join ',')
        foreach ($name in 'en', 'tr') {
            $s = Read-Strings $name
            foreach ($group in $groups) { [string]$s."cleanup.group.$group" | Should -Not -BeNullOrEmpty -Because "$name cleanup.group.$group" }
        }
    }

    It 'numbers the groups in the fixed order, each with the sum of what was measured in it' {
        $groups = @(Get-FpsCleanupGroups -Rows $script:clean)
        ($groups | ForEach-Object { $_.Key }) -join ',' | Should -BeExactly 'system,logs,browsers,developer,containers'
        ($groups | ForEach-Object { $_.Rows.Count }) -join ',' | Should -BeExactly '2,2,1,1,1'
        $groups[0].Bytes | Should -Be (1288490188 + 94371840)
        $groups[1].Bytes | Should -Be 15728640 -Because 'a size that is not known beforehand adds nothing'
        $groups[4].Bytes | Should -Be 0
    }

    It 'lists every item under its group with its measured size, and marks the basic set and the ones that ask first' {
        $lines = @(Format-FpsCleanupScreen -Rows $script:clean -Language en)
        $lines[0] | Should -BeExactly ''
        $lines[1] | Should -BeExactly ([string]::Format($script:en.'cleanup.heading', 7))
        $at = [Array]::IndexOf($lines, " 1. $($script:en.'cleanup.group.system') (1.3 GB)")
        $at | Should -BeGreaterThan 1
        $lines[$at + 1] | Should -BeExactly '    * Remove temp (1.2 GB)'
        $lines[$at + 2] | Should -BeExactly '    - Remove thumbs (90 MB)'
        $lines[$at + 3] | Should -BeExactly " 2. $($script:en.'cleanup.group.logs') (15 MB)"
        $lines[$at + 4] | Should -BeExactly '    ! Remove events'
        $lines[$at + 5] | Should -BeExactly '    ! Remove wer (15 MB)'
        $lines | Should -Contain " 5. $($script:en.'cleanup.group.containers')"
        $lines | Should -Contain '    ! Remove docker'
        (Get-Text $lines).Contains($script:en.'cleanup.legendBasic') | Should -BeTrue
        (Get-Text $lines).Contains(@(Format-FpsWrapped -Text $script:en.'cleanup.legendCaution' -Prefix '  ')[0]) | Should -BeTrue
    }

    It 'explains a mark only when an item carries it' {
        $text = Get-Text (Format-FpsCleanupScreen -Rows @($script:clean[0]) -Language en)
        $text.Contains($script:en.'cleanup.legendBasic') | Should -BeFalse
        $text.Contains('  ! ') | Should -BeFalse
    }

    It 'states no size that was not measured: an item at -1 shows none, and no line carries a percentage' {
        $lines = @(Format-FpsCleanupScreen -Rows $script:clean -Language en)
        $lines | Should -Contain '    ! Remove events'
        (Get-Text $lines) | Should -Not -MatchExactly '%'
    }

    It 'offers a group number, the basic set and everything; the basic set only when it has an item' {
        $with = @(Format-FpsCleanupPrompt -Rows $script:clean -Language en)
        $text = Get-Text $with
        $text | Should -MatchExactly '1 to 5'
        $text.Contains("  $($script:en.'cleanup.wordBasic')") | Should -BeTrue
        $text.Contains("  $($script:en.'cleanup.wordAll')") | Should -BeTrue
        $with[-1] | Should -BeExactly $script:en.'cleanup.question'
        $without = Get-Text (Format-FpsCleanupPrompt -Rows @($script:clean | Where-Object { -not $_.Entry.Data.default }) -Language en)
        $without.Contains("  $($script:en.'cleanup.wordBasic')") | Should -BeFalse
    }

    It 'chooses <Expected> for the answer "<Answer>"' -ForEach @(
        @{ Answer = '1'; Expected = 'temp,thumbs' }, @{ Answer = ' 2 '; Expected = 'events,wer' }, @{ Answer = '5'; Expected = 'docker' }
        @{ Answer = 'basic'; Expected = 'temp' }, @{ Answer = 'BASIC'; Expected = 'temp' }
        @{ Answer = 'all'; Expected = 'temp,thumbs,events,wer,browser,npm,docker' }, @{ Answer = ' All'; Expected = 'temp,thumbs,events,wer,browser,npm,docker' }
        @{ Answer = ''; Expected = '' }, @{ Answer = '0'; Expected = '' }, @{ Answer = '6'; Expected = '' }, @{ Answer = 'yes'; Expected = '' }
        @{ Answer = '1 2'; Expected = '' }, @{ Answer = '-1'; Expected = '' }, @{ Answer = 'everything'; Expected = '' }
    ) {
        $chosen = @(Select-FpsCleanup -Rows $script:clean -Answer $Answer -Language en)
        (($chosen | ForEach-Object { ([string]$_.Id).Split(':')[1] }) -join ',') | Should -BeExactly $Expected
    }

    It 'takes the Turkish words under tr, also under a Turkish culture' {
        $tr = Read-Strings 'tr'
        $old = [Threading.Thread]::CurrentThread.CurrentCulture
        try {
            [Threading.Thread]::CurrentThread.CurrentCulture = New-Object Globalization.CultureInfo('tr-TR')
            @(Select-FpsCleanup -Rows $script:clean -Answer $tr.'cleanup.wordAll' -Language tr).Count | Should -Be 7
            @(Select-FpsCleanup -Rows $script:clean -Answer $tr.'cleanup.wordBasic' -Language tr).Count | Should -Be 1
            @(Select-FpsCleanup -Rows $script:clean -Answer 'all' -Language tr).Count | Should -Be 0
        }
        finally { [Threading.Thread]::CurrentThread.CurrentCulture = $old }
    }

    It 'asks about a marked item with its own question: its name, what is lost, and the word to type (<_>)' -ForEach 'en', 'tr' {
        $s = Read-Strings $_
        $lines = @(Format-FpsCautionPrompt -Row $script:clean[2] -Language $_)
        $text = (Get-Text $lines) -replace '\s+', ' '
        $text.Contains((Get-FpsRowName -Row $script:clean[2] -Language $_)) | Should -BeTrue
        $text.Contains([string]$script:clean[2].Entry.Data.riskNote.$_) | Should -BeTrue
        $text.Contains([string]$s.'cleanup.noWayBack') | Should -BeTrue
        $text.Contains(" $($s.'main.advancedWord') ") | Should -BeTrue
        foreach ($line in $lines) { $line.Length | Should -BeLessOrEqual 78 }
    }

    It 'says what kind of loss it is when the row has no note of its own (<_>)' -ForEach 'destructive', 'evidence-erasing' {
        $row = New-Clean 'x' 'logs' '5' $false $_
        ((Get-Text (Format-FpsCautionPrompt -Row $row -Language en)) -replace '\s+', ' ').Contains([string]$script:en."cleanup.caution.$_") | Should -BeTrue
    }

    It 'closes with the counts and the measured total, and with no total when nothing was measured' {
        $lines = @(Format-FpsCleanupClosing -Cleaned 3 -Failed 1 -FreedBytes 1610612736 -Language en)
        $lines[0] | Should -BeExactly ''
        $lines[1] | Should -BeExactly ([string]::Format($script:en.'cleanup.closing', 3, 1))
        $lines[2] | Should -BeExactly ([string]::Format($script:en.'cleanup.total', '1.5 GB'))
        @(Format-FpsCleanupClosing -Cleaned 1 -Failed 0 -FreedBytes 0 -Language en).Count | Should -Be 2
    }

    It 'keeps every line of the shipped cleanup rows within 80 columns (<_>)' -ForEach 'en', 'tr' {
        . (Join-Path $PSScriptRoot '../Catalogue.ps1')
        $states = @(Get-FpsCatalogue -Root (Join-Path $PSScriptRoot '../../tweaks') | Where-Object { $_.Data.kind -ceq 'cleanup' } | ForEach-Object {
                $state = New-Row $_.Id 'cleanup' $null $_
                $state.Current = '123456789012'
                $state
            })
        $states.Count | Should -BeGreaterThan 20
        $lines = @(Format-FpsCleanupScreen -Rows $states -Language $_) + @(Format-FpsCleanupPrompt -Rows $states -Language $_)
        foreach ($state in @($states | Where-Object { $_.Entry.Data.PSObject.Properties['caution'] })) { $lines += @(Format-FpsCautionPrompt -Row $state -Language $_) }
        $lines += @(Format-FpsCleanupClosing -Cleaned 25 -Failed 25 -FreedBytes 123456789012 -Language $_)
        $lines.Count | Should -BeGreaterThan 40
        foreach ($line in $lines) { $line.Length | Should -BeLessOrEqual 80 -Because $line }
        @(Get-FpsCleanupGroups -Rows $states | ForEach-Object { $_.Rows.Count } | Measure-Object -Sum).Sum | Should -Be $states.Count -Because 'every row has a group on the screen'
    }
}

Describe 'Format-FpsClosingMenu (one closing question)' {
    It 'returns nothing when nothing is offered' {
        @(Format-FpsClosingMenu -Language en).Count | Should -Be 0
    }

    It 'lists each offered choice once, its word first, and ends in the question (<_>)' -ForEach @('en', 'tr') {
        $s = Read-Strings $_
        $lines = @(Format-FpsClosingMenu -Copy -Clean -Doctor -Seconds 60 -Language $_)
        $lines[0] | Should -BeExactly ''
        $lines[1] | Should -BeExactly $s.'menu.heading'
        $lines[-1] | Should -BeExactly $s.'menu.question'
        $starts = @($lines | Where-Object { $_ -cmatch '^  \S' } | ForEach-Object { ($_.Trim() -split '\s+')[0] })
        $starts | Should -Be @($s.'main.copyWord', $s.'main.cleanWord', $s.'doctor.word')
        ($lines -join ' ').Contains('60') | Should -BeTrue -Because 'the choice says how long the measurement takes'
    }

    It 'leaves out what is not offered' {
        $s = Read-Strings 'en'
        $lines = @(Format-FpsClosingMenu -Doctor -Language en)
        @($lines | Where-Object { $_ -cmatch '^  \S' }).Count | Should -Be 1
        $lines[2] | Should -BeLike "  $($s.'doctor.word')  *"
    }

    It 'starts every description in the same column, and wrapped lines hang under it (<_>)' -ForEach @('en', 'tr') {
        $s = Read-Strings $_
        $lines = @(Format-FpsClosingMenu -Copy -Clean -Doctor -Language $_)
        $column = 2 + (@($s.'main.copyWord', $s.'main.cleanWord', $s.'doctor.word') | ForEach-Object { $_.Length } | Measure-Object -Maximum).Maximum + 2
        $body = @($lines[2..($lines.Count - 2)])
        $body.Count | Should -BeGreaterThan 3 -Because 'a description is longer than one line'
        foreach ($line in $body) {
            $line.Substring($column, 1) | Should -Not -BeExactly ' ' -Because $line
            $line.Substring($column - 2, 2) | Should -BeExactly '  ' -Because $line
        }
    }

    It 'keeps every line within 80 columns and the question within 78 (<_>)' -ForEach @('en', 'tr') {
        $lines = @(Format-FpsClosingMenu -Copy -Clean -Doctor -Language $_)
        foreach ($line in $lines) { $line.Length | Should -BeLessOrEqual 80 -Because $line }
        $lines[-1].Length | Should -BeLessOrEqual 78
    }
}

Describe 'Summary.ps1 surface' {
    It 'has no function that prints: Main owns the one Write-FpsLine' {
        Get-Command Show-FpsSummary -ErrorAction SilentlyContinue | Should -BeNullOrEmpty
        [IO.File]::ReadAllText((Join-Path $PSScriptRoot '../Summary.ps1')) | Should -Not -Match 'Write-Host'
    }
}
