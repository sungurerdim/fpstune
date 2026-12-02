# Console summary: counts, manual steps, optional sections, en/tr strings (D2/D3).
# Pure functions only: nothing here touches the machine.
BeforeAll {
    . (Join-Path $PSScriptRoot '../Summary.ps1')

    $script:stringsRoot = Join-Path $PSScriptRoot '../strings'
    $script:utf8 = New-Object System.Text.UTF8Encoding($false)

    function script:New-Row([string]$Id, [string]$Class, $Instance, $Entry) {
        $rowId = if ($null -ne $Instance) { "$Id@$Instance" } else { $Id }
        [pscustomobject]@{ RowId = $rowId; Id = $Id; Instance = $Instance; Label = $null; Class = $Class; Current = $null; Target = $null; Error = $null; Entry = $Entry }
    }

    # A will-fix state as Detect exposes it: plain properties, no catalogue entry needed.
    function script:New-FixRow([string]$Id, $Title, [string]$Risk = 'low', $RiskNote, [string]$Restart = 'none', $Instance, $Label) {
        $row = New-Row $Id 'will-fix' $Instance
        $row.Label = $Label
        $row | Add-Member -NotePropertyName Title -NotePropertyValue $Title
        $row | Add-Member -NotePropertyName Risk -NotePropertyValue $Risk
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
    It 'keeps every summary line within 80 columns (<_>)' -ForEach 'en', 'tr' {
        $lines = @(Format-FpsSummary -Rows $script:realStates -Language $_)
        $lines.Count | Should -BeGreaterThan 10
        foreach ($line in $lines) { $line.Length | Should -BeLessOrEqual 80 -Because $line }
    }
}

Describe 'Format-FpsSummary totals' {
    It 'counts every class from the rows (en)' {
        $text = Get-Text (Format-FpsSummary -Rows $script:rows -Language en)
        $text | Should -MatchExactly 'Checked 9 '
        $text | Should -MatchExactly 'already right 2'
        $text | Should -MatchExactly 'will fix 3'
        $text | Should -MatchExactly 'manual 1'
    }
    It 'counts every class from the rows (tr)' {
        $tr = Read-Strings 'tr'
        $expected = [string]::Format([Globalization.CultureInfo]::InvariantCulture, $tr.totals, 9, 2, 3, 1)
        $lines = @(Format-FpsSummary -Rows $script:rows -Language tr)
        $lines | Should -Contain $expected
    }
    It 'derives the counts, not a fixed number' {
        $one = @(New-Row 'power:a' 'will-fix' $null)
        $text = Get-Text (Format-FpsSummary -Rows $one -Language en)
        $text | Should -MatchExactly 'Checked 1 '
        $text | Should -MatchExactly 'will fix 1'
        $text | Should -MatchExactly 'already right 0'
        $text | Should -MatchExactly 'manual 0'
    }
    It 'formats numbers the same under a comma-decimal culture' {
        $old = [Threading.Thread]::CurrentThread.CurrentCulture
        try {
            [Threading.Thread]::CurrentThread.CurrentCulture = New-Object Globalization.CultureInfo('fr-FR')
            $text = Get-Text (Format-FpsSummary -Rows $script:rows -Language en)
            $text | Should -MatchExactly 'Checked 9 '
        }
        finally { [Threading.Thread]::CurrentThread.CurrentCulture = $old }
    }
    It 'returns lines and prints nothing' {
        $out = @(Format-FpsSummary -Rows $script:rows -Language en 6>&1)
        @($out | Where-Object { $_ -is [System.Management.Automation.InformationRecord] }).Count | Should -Be 0
        $out.Count | Should -BeGreaterThan 2
    }
    It 'handles an empty row set' {
        $text = Get-Text (Format-FpsSummary -Rows @() -Language en)
        $text | Should -MatchExactly 'Checked 0 '
    }
}

Describe 'Format-FpsSummary manual rows' {
    It 'prints the steps as a numbered list, one step per line (en)' {
        $lines = @(Format-FpsSummary -Rows $script:rows -Language en)
        $at = [Array]::IndexOf($lines, '    1. Open the BIOS.')
        $at | Should -BeGreaterThan 0
        $lines[$at - 1] | Should -MatchExactly 'Turn on the memory profile'
        $lines[$at + 1] | Should -BeExactly '    2. Enable the memory profile.'
        $lines[$at + 2] | Should -BeExactly '    3. Save.'
    }
    It 'prints the steps as a numbered list in Turkish' {
        $lines = @(Format-FpsSummary -Rows $script:rows -Language tr)
        $lines | Should -Contain ('    2. Bellek profilini etkinle' + [char]0x015F + 'tir.')
        $lines | Should -Contain '    3. Kaydet.'
    }
    It 'still prints steps given as one string' {
        $row = New-Row 'hardware:xmp' 'manual' $null
        $row | Add-Member -NotePropertyName Steps -NotePropertyValue ([pscustomobject]@{ en = 'Do the thing.'; tr = 'Yap.' })
        @(Format-FpsSummary -Rows @($row) -Language en) | Should -Contain '    1. Do the thing.'
    }
    It 'shows the steps in Turkish and not the English text' {
        $text = Get-Text (Format-FpsSummary -Rows $script:rows -Language tr)
        $text | Should -MatchExactly ('Bellek profilini etkinle' + [char]0x015F + 'tir')
        $text | Should -Not -MatchExactly 'Open the BIOS'
    }
    It 'names the catalogue id and says so when no title and no steps are known' {
        $en = Read-Strings 'en'
        $lines = @(Format-FpsSummary -Rows @(New-Row 'hardware:xmp' 'manual' $null) -Language en)
        $lines | Should -Contain ' - hardware:xmp'
        $lines | Should -Contain ('    ' + $en.manualNoSteps)
    }
    It 'omits the manual section at 0' {
        $en = Read-Strings 'en'
        $text = Get-Text (Format-FpsSummary -Rows @(New-Row 'power:a' 'will-fix' $null) -Language en)
        $text | Should -Not -MatchExactly ([regex]::Escape($en.manualHeading))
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
        $lines[$head + 1] | Should -BeExactly '  1. Restore the CPU boost mode'
        (Find-Line $lines '  2. Turn off power throttling') | Should -BeGreaterThan $head
        $lines | Should -Contain '  3. Restore the Teredo setting'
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
        $lines[$title + 1] | Should -BeExactly '     ! Raises heat on a laptop.'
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
        $lines | Should -Contain '     ! Etki yok.'
        (Get-Text $lines) | Should -Not -MatchExactly 'The effect is not measured'
    }
    It 'reads title, risk and restart from the catalogue entry when the state has none' {
        $entry = [pscustomobject]@{ Id = 'power:x'; Data = [pscustomobject]@{
                kind = 'tweak'; risk = 'advanced'; restart = 'reboot'
                title = [pscustomobject]@{ en = 'Entry title'; tr = 'Baslik' }
                riskNote = [pscustomobject]@{ en = 'Entry note.'; tr = 'Not.' } } }
        $lines = @(Format-FpsSummary -Rows @(New-Row 'power:x' 'will-fix' $null $entry) -Language en)
        $head = Find-Line $lines 'ADVANCED'
        $head | Should -BeGreaterOrEqual 0
        $lines[$head + 2] | Should -BeExactly ('  1. Entry title ' + $script:en.'summary.restartTag')
        $lines[$head + 3] | Should -BeExactly '     ! Entry note.'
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
        $text | Should -Not -MatchExactly 'COULD NOT READ'
        $text | Should -Not -MatchExactly 'do not apply'
    }
    It 'lists each unreadable one by name under its heading' {
        $en = Read-Strings 'en'
        $lines = @(Format-FpsSummary -Rows $script:rows -Language en)
        $head = [Array]::IndexOf($lines, [string]::Format($en.'summary.unreadableHeading', 2))
        $head | Should -BeGreaterThan 0
        $lines[$head + 1] | Should -BeExactly $en.'summary.unreadableNote'
        $lines[$head + 2] | Should -BeExactly ' - Turn off the power throttle'
        $lines[$head + 3] | Should -BeExactly ' - network:rss'
        (Get-Text $lines) | Should -MatchExactly '1 does not apply'
    }
    It 'is present in Turkish' {
        $text = Get-Text (Format-FpsSummary -Rows $script:rows -Language tr)
        $text | Should -MatchExactly ('OKUNAMADI \(2\)')
        $text | Should -Not -MatchExactly 'COULD NOT READ'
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
        $lines | Should -Contain '  1. Limit receive queues - Ethernet'
        $lines | Should -Contain '  1. Limit receive queues - Wi-Fi'
        $lines | Should -Contain ' - Limit receive queues - Ethernet 2'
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

Describe 'Format-FpsSummary copy' {
    BeforeAll {
        $script:u = @{
            i = [string][char]0x0131; I2 = [string][char]0x0130; g = [string][char]0x011F; s = [string][char]0x015F
            c = [string][char]0x00E7; o = [string][char]0x00F6; u = [string][char]0x00FC
        }
        function script:Get-CountRows([int]$Unreadable, [int]$NotApplicable) {
            $list = @()
            for ($n = 1; $n -le $Unreadable; $n++) { $list += New-Row "power:u$n" 'unreadable' $null }
            for ($n = 1; $n -le $NotApplicable; $n++) { $list += New-Row "power:n$n" 'not-applicable' $null }
            , $list
        }
    }

    It 'labels the manual total "elle yapilacak" in Turkish' {
        $expected = 'elle yap' + $script:u.i + 'lacak 1'
        $lines = @(Format-FpsSummary -Rows @(New-Row 'hardware:xmp' 'manual' $null) -Language tr)
        (Get-Text $lines) | Should -MatchExactly ([regex]::Escape($expected))
    }

    It 'says "does not apply" for one row and "do not apply" for <Count> (en)' -ForEach @(
        @{ Count = 1; Expected = '1 does not apply to this PC.' }
        @{ Count = 2; Expected = '2 do not apply to this PC.' }
    ) {
        $lines = @(Format-FpsSummary -Rows (Get-CountRows 0 $Count) -Language en)
        $lines | Should -Contain $Expected
    }

    It 'states the not-applicable count <Count> in Turkish' -ForEach @(
        @{ Count = 1 }
        @{ Count = 2 }
    ) {
        $expected = "$Count bu bilgisayara uygun de" + $script:u.g + 'il.'
        @(Format-FpsSummary -Rows (Get-CountRows 0 $Count) -Language tr) | Should -Contain $expected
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
