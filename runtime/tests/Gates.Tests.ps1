# Catalogue gate: runtime/GateRules.ps1 and its wrapper runtime/gate.ps1
# (decisions D4 and D7 G2/G3).
#
# Contract pinned here:
#   powershell -NoProfile -File runtime/gate.ps1 [-Root <root>]
# <root> holds tweaks/<category>/<name>.json and runtime/*.ps1 (the repository
# root by default). Exit code 0 on a clean root, non-zero on any finding, and
# one line per finding: "<rule-id> <file>: <reason>".
#
# The rule cases call Invoke-GateRules in this process (a process start per
# case made the file take over twenty minutes, #134); the last Describe starts
# gate.ps1 itself to pin the command line, the printed lines and the exit code.
#
# Every case starts from a copy of fixtures/gate/clean in TestDrive and lays
# one rule's overlay folder (fixtures/gate/<rule>) on top, so a red case differs
# from the green catalogue by its one violation only. Turkish letters and the C9
# machine literals never appear in this file or in a committed fixture: they are
# built from code points or from parts at run time and replace a __TOKEN__.
BeforeAll {
    $script:gate = Join-Path (Split-Path -Parent $PSScriptRoot) 'gate.ps1'
    $script:repoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
    $script:fixtures = Join-Path $PSScriptRoot 'fixtures/gate'
    $script:utf8 = New-Object Text.UTF8Encoding($false)

    # The C4 letters, from code points: c-cedilla, g-breve, dotless i, dotted I,
    # o-umlaut, s-cedilla, u-umlaut and the upper-case c, g, o, s, u forms.
    $script:turkishCodes = @(0x00E7, 0x011F, 0x0131, 0x0130, 0x00F6, 0x015F, 0x00FC, 0x00C7, 0x011E, 0x00D6, 0x015E, 0x00DC)
    $script:turkish = -join ($script:turkishCodes | ForEach-Object { [char]$_ })

    function script:Copy-Tree([string]$From, [string]$To) {
        $fromFull = (Resolve-Path -LiteralPath $From).ProviderPath.TrimEnd('\', '/')
        $copied = @()
        foreach ($file in Get-ChildItem -LiteralPath $fromFull -Recurse -File) {
            $relative = $file.FullName.Substring($fromFull.Length + 1)
            $destination = Join-Path $To $relative
            $folder = Split-Path -Parent $destination
            if (-not (Test-Path -LiteralPath $folder)) { New-Item -ItemType Directory -Path $folder -Force | Out-Null }
            Copy-Item -LiteralPath $file.FullName -Destination $destination -Force
            $copied += $destination
        }
        $copied
    }

    function script:ConvertTo-JsonText([string]$Value) {
        $Value.Replace('\', '\\').Replace('"', '\"')
    }

    # Clean catalogue + optional overlay, tokens replaced in the overlay files,
    # then extra files written (UTF-8, no BOM) and listed paths removed.
    function script:New-GateRoot {
        param(
            [string]$Overlay,
            [hashtable]$Tokens = @{},
            [hashtable]$Files = @{},
            [string[]]$Remove = @()
        )
        $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $root | Out-Null
        Copy-Tree -From (Join-Path $script:fixtures 'clean') -To $root | Out-Null
        if ($Overlay) {
            foreach ($path in (Copy-Tree -From (Join-Path $script:fixtures $Overlay) -To $root)) {
                $text = [IO.File]::ReadAllText($path, $script:utf8)
                foreach ($key in $Tokens.Keys) {
                    $value = [string]$Tokens[$key]
                    if ($path -like '*.json') { $value = ConvertTo-JsonText $value }
                    $text = $text.Replace($key, $value)
                }
                [IO.File]::WriteAllText($path, $text, $script:utf8)
            }
        }
        foreach ($relative in $Files.Keys) {
            $path = Join-Path $root $relative
            $folder = Split-Path -Parent $path
            if (-not (Test-Path -LiteralPath $folder)) { New-Item -ItemType Directory -Path $folder -Force | Out-Null }
            $content = $Files[$relative]
            if ($content -is [byte[]]) { [IO.File]::WriteAllBytes($path, $content) }
            else { [IO.File]::WriteAllText($path, [string]$content, $script:utf8) }
        }
        foreach ($relative in $Remove) { Remove-Item -LiteralPath (Join-Path $root $relative) -Force }
        $root
    }

    # Parse one tweak file of a root, let $Edit change it, write it back.
    function script:Edit-GateJson([string]$Root, [string]$Relative, [scriptblock]$Edit) {
        $path = Join-Path $Root $Relative
        $data = [IO.File]::ReadAllText($path, $script:utf8) | ConvertFrom-Json
        & $Edit $data
        [IO.File]::WriteAllText($path, ($data | ConvertTo-Json -Depth 20), $script:utf8)
    }

    function script:Set-Field($Object, [string]$Name, $Value) {
        $Object | Add-Member -NotePropertyName $Name -NotePropertyValue $Value -Force
    }

    . (Join-Path (Split-Path -Parent $PSScriptRoot) 'Catalogue.ps1')
    . (Join-Path (Split-Path -Parent $PSScriptRoot) 'GateRules.ps1')

    function script:ConvertTo-GateResult([string[]]$Output, [int]$ExitCode) {
        $findings = @(foreach ($line in $Output) {
                if ($line -cmatch '^(?<rule>[A-Z]+[0-9]+) (?<file>.+?): (?<reason>\S.*)$') {
                    [pscustomobject]@{ Rule = $Matches.rule; File = $Matches.file; Leaf = (Split-Path -Leaf $Matches.file); Line = $line }
                }
            })
        [pscustomobject]@{ ExitCode = $ExitCode; Output = $Output; Findings = $findings; Text = ($Output -join [Environment]::NewLine) }
    }

    # The rules, in this process; the exit code is the one gate.ps1 derives.
    function script:Invoke-Gate([string]$Root) {
        $output = @((Invoke-GateRules -Root $Root).Findings)
        ConvertTo-GateResult $output ([int]($output.Count -gt 0))
    }

    # gate.ps1 itself, as a process (the command-line contract).
    function script:Invoke-GateProcess([string]$Root) {
        $arguments = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $script:gate)
        if ($Root) { $arguments += @('-Root', $Root) }
        $output = @(& powershell.exe @arguments 2>&1 | ForEach-Object { "$_" })
        ConvertTo-GateResult $output $LASTEXITCODE
    }

    # Red: non-zero exit, the rule names the expected file, and no other rule fires.
    function script:Assert-Finding($Result, [string]$Rule, [string]$Leaf) {
        $Result.ExitCode | Should -Not -Be 0 -Because $Result.Text
        @($Result.Findings | Where-Object { $_.Rule -eq $Rule -and $_.Leaf -eq $Leaf }).Count | Should -BeGreaterThan 0 -Because "a '${Rule} ${Leaf}: <reason>' line is expected in:`n$($Result.Text)"
        @($Result.Findings | Where-Object { $_.Rule -ne $Rule }).Count | Should -Be 0 -Because "the fixture breaks $Rule only:`n$($Result.Text)"
    }

    # Green: exit 0 and no finding line at all.
    function script:Assert-Clean($Result) {
        @($Result.Findings).Count | Should -Be 0 -Because $Result.Text
        $Result.ExitCode | Should -Be 0 -Because $Result.Text
    }
}

Describe 'gate.ps1 on the clean catalogue' {
    It 'exits 0 with no finding' {
        Assert-Clean (Invoke-Gate -Root (New-GateRoot))
    }

    It 'C4: allows Turkish letters in tr fields and in runtime/strings/tr.json' {
        $root = New-GateRoot -Overlay 'c4_ok' -Tokens @{ '__TR__' = $script:turkish }
        Assert-Clean (Invoke-Gate -Root $root)
    }

    It 'C8: allows several registry writes when the tweak names a compound' {
        $root = New-GateRoot -Overlay 'c8'
        Edit-GateJson $root 'tweaks/windows/two_writes.json' { param($d) Set-Field $d 'compound' 'mouse_acceleration' }
        Assert-Clean (Invoke-Gate -Root $root)
    }
}

Describe 'LN1 native exe output never feeds detect/applicable/target/instances' {
    It 'reports <File> (<Form>)' -ForEach @(
        @{ File = 'assigned.json'; Form = 'assigned in detect' }
        @{ File = 'piped.json'; Form = 'piped in applicable' }
        @{ File = 'expression.json'; Form = 'expression in target.command' }
        @{ File = 'instances.json'; Form = 'piped in instances' }
    ) {
        $root = New-GateRoot -Overlay 'ln1' -Remove @(
            @('assigned.json', 'piped.json', 'expression.json', 'instances.json') |
                Where-Object { $_ -ne $File } | ForEach-Object { "tweaks/windows/$_" })
        Assert-Finding (Invoke-Gate -Root $root) 'LN1' $File
    }

    It 'reports detect = <Command>' -ForEach @(
        @{ Command = '$s = & netsh.exe interface teredo show state; [string]$s.Count' }
        @{ Command = '[string]"$(powercfg /getactivescheme)".Length' }
    ) {
        $root = New-GateRoot -Overlay 'ln1' -Remove @('tweaks/windows/piped.json', 'tweaks/windows/expression.json', 'tweaks/windows/instances.json')
        Edit-GateJson $root 'tweaks/windows/assigned.json' { param($d) Set-Field $d 'detect' $Command }
        Assert-Finding (Invoke-Gate -Root $root) 'LN1' 'assigned.json'
    }
}

Describe 'LN2 human-text properties are never compared or parsed' {
    It 'reports the committed fixture (-clike on InterfaceDescription)' {
        Assert-Finding (Invoke-Gate -Root (New-GateRoot -Overlay 'ln2')) 'LN2' 'text_compare.json'
    }

    It 'reports <Field> = <Command>' -ForEach @(
        @{ Field = 'detect'; Command = '[string]@(Get-PnpDevice -Class Net | Where-Object { $_.FriendlyName -eq ''Ethernet'' }).Count' }
        @{ Field = 'detect'; Command = '[string]((Get-Service -Name Spooler).DisplayName -ne ''Print Spooler'')' }
        @{ Field = 'detect'; Command = '[string]((Get-CimInstance -ClassName Win32_OperatingSystem).Caption -match ''Pro'')' }
        @{ Field = 'detect'; Command = '[string]((Get-NetAdapterAdvancedProperty -Name ''*'').DisplayValue -contains ''Enabled'')' }
        @{ Field = 'detect'; Command = '[string](''Wired'' -in (Get-CimInstance -ClassName Win32_NetworkAdapter).Description)' }
        @{ Field = 'detect'; Command = '((Get-CimInstance -ClassName Win32_VideoController).Caption -split '' '')[0]' }
        @{ Field = 'detect'; Command = '(Get-WinEvent -LogName System -MaxEvents 1).Message -replace ''\s'', ''''' }
        @{ Field = 'detect'; Command = '[string]((Get-WinEvent -LogName System -MaxEvents 1).Message | Select-String -Pattern ''error'' -Quiet)' }
        @{ Field = 'detect'; Command = '[string](Select-String -InputObject (Get-CimInstance -ClassName Win32_OperatingSystem).Caption -Pattern ''Pro'' -Quiet)' }
        @{ Field = 'apply'; Command = '$a = Get-NetAdapter | Where-Object { $_.InterfaceDescription -match ''Realtek'' }; Set-NetAdapterRss -Name ([WildcardPattern]::Escape($a.Name)) -Enabled $true' }
    ) {
        $root = New-GateRoot -Overlay 'ln2'
        Edit-GateJson $root 'tweaks/windows/text_compare.json' {
            param($d)
            if ($Field -ne 'detect') { Set-Field $d 'detect' '[string](Get-ItemProperty -Path ''HKCU:\Software\FpsTuneFixture'' -Name Value -ErrorAction Stop).Value' }
            Set-Field $d $Field $Command
        }
        Assert-Finding (Invoke-Gate -Root $root) 'LN2' 'text_compare.json'
    }
}

Describe 'LN3 every command parses' {
    BeforeAll {
        $script:broken = '[string](Get-ItemProperty -Path ''HKCU:\Software\FpsTuneFixture'' -Name Value).Value)'
        $script:valid = '[string](Get-ItemProperty -Path ''HKCU:\Software\FpsTuneFixture'' -Name Value -ErrorAction Stop).Value'
    }

    It 'reports the committed fixture (detect)' {
        Assert-Finding (Invoke-Gate -Root (New-GateRoot -Overlay 'ln3')) 'LN3' 'broken.json'
    }

    It 'reports a broken <Field>' -ForEach @(
        @{ Field = 'applicable' }
        @{ Field = 'instances' }
        @{ Field = 'target.command' }
        @{ Field = 'apply' }
        @{ Field = 'revert' }
        @{ Field = 'detect (unclosed brace)' }
    ) {
        $root = New-GateRoot -Overlay 'ln3'
        Edit-GateJson $root 'tweaks/windows/broken.json' {
            param($d)
            Set-Field $d 'detect' $script:valid
            switch ($Field) {
                'target.command' { Set-Field $d 'target' ([pscustomobject]@{ command = $script:broken }) }
                'detect (unclosed brace)' { Set-Field $d 'detect' 'if ($true) { ''1''' }
                default { Set-Field $d $Field $script:broken }
            }
        }
        Assert-Finding (Invoke-Gate -Root $root) 'LN3' 'broken.json'
    }
}

Describe 'LN4 no case-insensitive pattern with an ASCII letter range or an i' {
    # The third locale defect class (after LN1 and LN2): -match, -notmatch,
    # -like, -notlike, -replace, -split (and their i- forms) and Select-String
    # without -CaseSensitive fold case by the thread culture, so under tr-TR
    # 'I' -match '[A-Z]' is False and 'I' -like 'i*' is False. In runtime/*.ps1
    # and in every command field, such a pattern holding an ASCII letter range
    # or the letter i/I is a finding; the c- forms and -CaseSensitive are allowed.
    BeforeAll {
        $script:ln4Valid = '[string](Get-ItemProperty -Path ''HKCU:\Software\FpsTuneFixture'' -Name Value -ErrorAction Stop).Value'
        function script:New-Ln4Runtime([string]$Line) {
            "# Gate fixture: one runtime pattern line for LN4.`r`nfunction Test-FixtureName([string]`$Name) {`r`n    $Line`r`n}`r`n"
        }
    }

    It 'reports the committed tweak fixture (-match ''^[A-Z]+$'' in detect)' {
        $root = New-GateRoot -Overlay 'ln4' -Remove @('runtime/Matcher.ps1')
        Assert-Finding (Invoke-Gate -Root $root) 'LN4' 'case_fold.json'
    }

    It 'reports the committed runtime fixture (-like ''id_*'')' {
        $root = New-GateRoot -Overlay 'ln4' -Remove @('tweaks/windows/case_fold.json')
        Assert-Finding (Invoke-Gate -Root $root) 'LN4' 'Matcher.ps1'
    }

    It 'reports <Field> = <Command>' -ForEach @(
        @{ Field = 'detect'; Command = '[string]((Get-ItemProperty -Path ''HKCU:\Software\FpsTuneFixture'' -Name Value -ErrorAction Stop).Value -notmatch ''[a-f0-9]'')' }
        @{ Field = 'detect'; Command = '[string]((Get-ItemProperty -Path ''HKCU:\Software\FpsTuneFixture'' -Name Value -ErrorAction Stop).Value -match "^[A-Z]")' }
        @{ Field = 'detect'; Command = '[string]((Get-ItemProperty -Path ''HKCU:\Software\FpsTuneFixture'' -Name Value -ErrorAction Stop).Value -like ''*I*'')' }
        @{ Field = 'detect'; Command = '[string]((Get-ItemProperty -Path ''HKCU:\Software\FpsTuneFixture'' -Name Value -ErrorAction Stop).Value -notlike ''min*'')' }
        @{ Field = 'detect'; Command = '(Get-ItemProperty -Path ''HKCU:\Software\FpsTuneFixture'' -Name Value -ErrorAction Stop).Value -replace ''i'', ''''' }
        @{ Field = 'detect'; Command = '((Get-ItemProperty -Path ''HKCU:\Software\FpsTuneFixture'' -Name Value -ErrorAction Stop).Value -split ''[A-Z]'')[0]' }
        @{ Field = 'detect'; Command = '[string]((Get-ItemProperty -Path ''HKCU:\Software\FpsTuneFixture'' -Name Value -ErrorAction Stop).Value -imatch ''min'')' }
        @{ Field = 'detect'; Command = '[string]((Get-ItemProperty -Path ''HKCU:\Software\FpsTuneFixture'' -Name Value -ErrorAction Stop).Value | Select-String -Pattern ''id'' -Quiet)' }
        @{ Field = 'detect'; Command = '[string](Select-String -InputObject (Get-ItemProperty -Path ''HKCU:\Software\FpsTuneFixture'' -Name Value -ErrorAction Stop).Value ''[a-z]'' -Quiet)' }
        @{ Field = 'applicable'; Command = '[bool]($env:PROCESSOR_ARCHITECTURE -match ''^[A-Z]'')' }
        @{ Field = 'instances'; Command = 'Get-ChildItem -Path ''HKCU:\Software\FpsTuneFixture'' | Where-Object { $_.PSChildName -like ''Item*'' } | ForEach-Object { [pscustomobject]@{ id = $_.PSChildName; label = $_.PSChildName } }' }
        @{ Field = 'target.command'; Command = '[string](''A1'' -replace ''[A-Z]'', '''')' }
        @{ Field = 'apply'; Command = 'if ($Target -match ''i'') { Set-ItemProperty -Path ''HKCU:\Software\FpsTuneFixture'' -Name Value -Value $Target }' }
        @{ Field = 'revert'; Command = 'if ($Target -notlike ''*I*'') { Remove-ItemProperty -Path ''HKCU:\Software\FpsTuneFixture'' -Name Value -ErrorAction SilentlyContinue }' }
    ) {
        $root = New-GateRoot -Overlay 'ln4' -Remove @('runtime/Matcher.ps1')
        Edit-GateJson $root 'tweaks/windows/case_fold.json' {
            param($d)
            Set-Field $d 'detect' $script:ln4Valid
            if ($Field -eq 'target.command') { Set-Field $d 'target' ([pscustomobject]@{ command = $Command }) }
            else { Set-Field $d $Field $Command }
        }
        Assert-Finding (Invoke-Gate -Root $root) 'LN4' 'case_fold.json'
    }

    It 'reports the runtime line <Line>' -ForEach @(
        @{ Line = '$Name -match ''^[A-Z]''' }
        @{ Line = '$Name -notmatch ''(?i)\.exe$''' }
        @{ Line = '$Name -notlike ''*I''' }
        @{ Line = '$Name -replace ''[a-z]'', ''''' }
        @{ Line = '$Name -split ''i''' }
        @{ Line = '$Name -imatch ''min''' }
        @{ Line = '$Name | Select-String -Pattern ''id'' -Quiet' }
        @{ Line = 'sls -InputObject $Name -Pattern ''[A-F]'' -Quiet' }
        @{ Line = '$Name -cmatch ''(?i)^abc''' }
        @{ Line = '$Name -cnotmatch ''(?i:abc)''' }
        @{ Line = '$Name -creplace ''(?mi)a'', ''''' }
        @{ Line = '$Name -csplit ''(?i)x''' }
        @{ Line = 'switch -Regex ($Name) { ''^[A-Z]'' { 1 } }' }
        @{ Line = 'switch -Wildcard ($Name) { ''id_*'' { 1 } }' }
        @{ Line = 'switch -Regex -File $Name { ''^[a-f]'' { 1 } }' }
        @{ Line = 'switch -Regex -CaseSensitive ($Name) { ''(?i)^abc'' { 1 } }' }
    ) {
        $root = New-GateRoot -Files @{ 'runtime/Matcher.ps1' = (New-Ln4Runtime $Line) }
        Assert-Finding (Invoke-Gate -Root $root) 'LN4' 'Matcher.ps1'
    }

    It 'allows detect = <Command>' -ForEach @(
        @{ Command = '[string]((Get-ItemProperty -Path ''HKCU:\Software\FpsTuneFixture'' -Name Value -ErrorAction Stop).Value -cmatch ''^[A-Z]+$'')' }
        @{ Command = '[string]((Get-ItemProperty -Path ''HKCU:\Software\FpsTuneFixture'' -Name Value -ErrorAction Stop).Value -cnotmatch ''[a-f0-9]'')' }
        @{ Command = '[string]((Get-ItemProperty -Path ''HKCU:\Software\FpsTuneFixture'' -Name Value -ErrorAction Stop).Value -clike ''*I*'')' }
        @{ Command = '(Get-ItemProperty -Path ''HKCU:\Software\FpsTuneFixture'' -Name Value -ErrorAction Stop).Value -creplace ''i'', ''''' }
        @{ Command = '((Get-ItemProperty -Path ''HKCU:\Software\FpsTuneFixture'' -Name Value -ErrorAction Stop).Value -csplit ''[A-Z]'')[0]' }
        @{ Command = '[string]((Get-ItemProperty -Path ''HKCU:\Software\FpsTuneFixture'' -Name Value -ErrorAction Stop).Value | Select-String -Pattern ''id'' -CaseSensitive -Quiet)' }
        @{ Command = '[string]((Get-ItemProperty -Path ''HKCU:\Software\FpsTuneFixture'' -Name Value -ErrorAction Stop).Value -match ''^\d+$'')' }
        @{ Command = '((Get-ItemProperty -Path ''HKCU:\Software\FpsTuneFixture'' -Name Value -ErrorAction Stop).Value -split '','')[0]' }
    ) {
        $root = New-GateRoot -Overlay 'ln4' -Remove @('runtime/Matcher.ps1')
        Edit-GateJson $root 'tweaks/windows/case_fold.json' { param($d) Set-Field $d 'detect' $Command }
        Assert-Clean (Invoke-Gate -Root $root)
    }

    It 'allows the runtime line <Line>' -ForEach @(
        @{ Line = '$Name -cmatch ''^[A-Z]''' }
        @{ Line = '$Name -clike ''id_*''' }
        @{ Line = '$Name -creplace ''[a-z]'', ''''' }
        @{ Line = '$Name -csplit ''i''' }
        @{ Line = '$Name | Select-String -Pattern ''id'' -CaseSensitive -Quiet' }
        @{ Line = '$Name -split ''[\\/]''' }
        @{ Line = '$Name -replace ''\s+'', '' ''' }
        @{ Line = '$Name -cmatch ''(?-i)^abc''' }
        @{ Line = '$Name -cmatch ''^[A-Z]+$''' }
        @{ Line = 'switch -Regex -CaseSensitive ($Name) { ''^[A-Z]'' { 1 } }' }
        @{ Line = 'switch -Wildcard -CaseSensitive ($Name) { ''id_*'' { 1 } }' }
        @{ Line = 'switch -Regex ($Name) { ''^\d+$'' { 1 } }' }
        @{ Line = 'switch ($Name) { ''abc'' { 1 } }' }
    ) {
        $root = New-GateRoot -Files @{ 'runtime/Matcher.ps1' = (New-Ln4Runtime $Line) }
        Assert-Clean (Invoke-Gate -Root $root)
    }
}

Describe 'C4 Turkish letters only in tr fields and runtime/strings/tr.json' {
    It 'reports U+<Hex> in a title.en' -ForEach @(
        foreach ($code in @(0x00E7, 0x011F, 0x0131, 0x0130, 0x00F6, 0x015F, 0x00FC, 0x00C7, 0x011E, 0x00D6, 0x015E, 0x00DC)) {
            @{ Code = $code; Hex = $code.ToString('X4') }
        }
    ) {
        $root = New-GateRoot -Overlay 'c4' -Tokens @{ '__TR_JSON__' = "x$([char]$Code)x"; '__TR_CMD__' = 'FpsTuneFixture'; '__TR_PS1__' = 'hello' }
        Assert-Finding (Invoke-Gate -Root $root) 'C4' 'en_text.json'
    }

    It 'reports Turkish letters inside a command' {
        $root = New-GateRoot -Overlay 'c4' -Tokens @{ '__TR_JSON__' = 'Fixture'; '__TR_CMD__' = $script:turkish; '__TR_PS1__' = 'hello' }
        Assert-Finding (Invoke-Gate -Root $root) 'C4' 'en_text.json'
    }

    It 'reports Turkish letters in a runtime .ps1 file' {
        $root = New-GateRoot -Overlay 'c4' -Tokens @{ '__TR_JSON__' = 'Fixture'; '__TR_CMD__' = 'FpsTuneFixture'; '__TR_PS1__' = $script:turkish }
        # Written with a BOM so Windows PowerShell 5.1 itself would read it right.
        $helper = Join-Path $root 'runtime/Helper.ps1'
        [IO.File]::WriteAllText($helper, [IO.File]::ReadAllText($helper, $script:utf8), (New-Object Text.UTF8Encoding($true)))
        # A Turkish letter in a .ps1 file is a non-ASCII byte too, so AS1 names the same file.
        $result = Invoke-Gate -Root $root
        @($result.Findings | Where-Object { $_.Rule -eq 'C4' -and $_.Leaf -eq 'Helper.ps1' }).Count | Should -BeGreaterThan 0 -Because $result.Text
        @($result.Findings | Where-Object { $_.Rule -notin 'C4', 'AS1' -or $_.Leaf -ne 'Helper.ps1' }).Count | Should -Be 0 -Because $result.Text
        $result.ExitCode | Should -Not -Be 0
    }

    It 'reports Turkish letters in runtime/strings/en.json' {
        $root = New-GateRoot -Overlay 'c4_strings' -Tokens @{ '__TR__' = $script:turkish }
        Assert-Finding (Invoke-Gate -Root $root) 'C4' 'en.json'
    }
}

Describe 'C8 one registry write per tweak unless it names a compound' {
    It 'reports the committed fixture (Set-ItemProperty + New-ItemProperty)' {
        Assert-Finding (Invoke-Gate -Root (New-GateRoot -Overlay 'c8')) 'C8' 'two_writes.json'
    }

    It 'reports apply = <Apply>' -ForEach @(
        @{ Apply = '& "$env:SystemRoot\System32\reg.exe" add HKCU\Software\FpsTuneFixture /v A /t REG_DWORD /d 1 /f; & "$env:SystemRoot\System32\reg.exe" add HKCU\Software\FpsTuneFixture /v B /t REG_DWORD /d 1 /f' }
        @{ Apply = 'Set-ItemProperty -Path ''HKCU:\Software\FpsTuneFixture'' -Name A -Value $Target; Set-ItemProperty -Path ''HKCU:\Software\FpsTuneFixture'' -Name B -Value $Target' }
        @{ Apply = 'Set-ItemProperty -Path ''HKCU:\Software\FpsTuneFixture'' -Name A -Value $Target; $reg = "$env:SystemRoot\System32\reg.exe"; & $reg add HKCU\Software\FpsTuneFixture /v B /t REG_DWORD /d 1 /f' }
    ) {
        $root = New-GateRoot -Overlay 'c8'
        Edit-GateJson $root 'tweaks/windows/two_writes.json' { param($d) Set-Field $d 'apply' $Apply }
        Assert-Finding (Invoke-Gate -Root $root) 'C8' 'two_writes.json'
    }
}

Describe 'C9 no machine literal in any command' {
    # Each literal is joined from parts here so this file never contains it.
    It 'reports the <Name> literal' -ForEach @(
        @{ Name = 'monitor model'; Parts = @('Q25G4', 'S') }
        @{ Name = 'account id'; Parts = @('41613607', '3') }
        @{ Name = 'user library folder'; Parts = @('Oyunla', 'r') }
        @{ Name = 'GPU model'; Parts = @('RTX 307', '0') }
        @{ Name = 'CPU model'; Parts = @('i7-11800', 'H') }
        @{ Name = 'user profile path'; Parts = @('C:\', 'Users', '\', 'alice\AppData\Local') }
        @{ Name = 'drive-letter Steam library'; Parts = @('D:\', 'SteamLibrary\steamapps\common\Game') }
        @{ Name = 'drive-letter game library'; Parts = @('E:\', 'Games\Battle.net') }
    ) {
        $root = New-GateRoot -Overlay 'c9' -Tokens @{ '__C9__' = (-join $Parts) }
        Assert-Finding (Invoke-Gate -Root $root) 'C9' 'machine.json'
    }
}

Describe 'C11 no number with %, ms or fps in title, why, fixed or riskNote' {
    It 'reports the committed fixture (why.en with %)' {
        Assert-Finding (Invoke-Gate -Root (New-GateRoot -Overlay 'c11')) 'C11' 'claim.json'
    }

    It 'reports <Field>.<Lang> = <Text>' -ForEach @(
        @{ Field = 'why'; Lang = 'en'; Text = 'Games run about 10 % faster.' }
        @{ Field = 'why'; Lang = 'en'; Text = 'Input reaches the game 5 ms sooner.' }
        @{ Field = 'why'; Lang = 'en'; Text = 'Input reaches the game 5ms sooner.' }
        @{ Field = 'why'; Lang = 'en'; Text = 'Frames arrive 2.5 ms sooner.' }
        @{ Field = 'why'; Lang = 'en'; Text = 'Games gain about 30 fps.' }
        @{ Field = 'why'; Lang = 'tr'; Text = 'Oyun %10 daha hizli calisir.' }
        @{ Field = 'fixed'; Lang = 'en'; Text = 'Input now arrives 20 ms sooner.' }
        @{ Field = 'fixed'; Lang = 'tr'; Text = 'Oyun artik 30 fps daha hizli.' }
        @{ Field = 'title'; Lang = 'en'; Text = 'Enable a 30 fps gain' }
        @{ Field = 'title'; Lang = 'tr'; Text = 'Gecikmeyi 5 ms azalt' }
        @{ Field = 'riskNote'; Lang = 'en'; Text = 'Battery life drops by about 10 %.' }
        @{ Field = 'riskNote'; Lang = 'tr'; Text = 'Pil omru %10 kisalir.' }
    ) {
        $root = New-GateRoot -Overlay 'c11'
        Edit-GateJson $root 'tweaks/windows/claim.json' {
            param($d)
            $d.why.en = 'C11 fixture: the copy claims no number.'
            if ($Field -eq 'riskNote') { Set-Field $d 'riskNote' ([pscustomobject]@{ en = 'Fixture note.'; tr = 'Fikstur notu.' }) }
            Set-Field $d.$Field $Lang $Text
        }
        Assert-Finding (Invoke-Gate -Root $root) 'C11' 'claim.json'
    }
}

Describe 'ID1 the path forms a valid id' {
    It 'reports the committed fixture (upper case name)' {
        Assert-Finding (Invoke-Gate -Root (New-GateRoot -Overlay 'id1')) 'ID1' 'CpuBoost.json'
    }

    It 'reports <Relative>' -ForEach @(
        @{ Relative = 'tweaks/power/cpu boost.json' }
        @{ Relative = 'tweaks/power/cpu-boost.json' }
        @{ Relative = 'tweaks/Display/refresh_rate.json' }
        @{ Relative = 'tweaks/my power/cpu_boost.json' }
    ) {
        $content = [IO.File]::ReadAllText((Join-Path $script:fixtures 'id1/tweaks/power/CpuBoost.json'), $script:utf8)
        $root = New-GateRoot -Files @{ $Relative = $content }
        Assert-Finding (Invoke-Gate -Root $root) 'ID1' (Split-Path -Leaf $Relative)
    }
}

Describe 'FS1 the runtime writes no file' {
    It 'reports the committed fixture (Set-Content)' {
        Assert-Finding (Invoke-Gate -Root (New-GateRoot -Overlay 'fs1')) 'FS1' 'Writer.ps1'
    }

    It 'reports <Write>' -ForEach @(
        @{ Write = '''x'' | Out-File -FilePath (Join-Path $env:TEMP ''fpstune-note.txt'')' }
        @{ Write = 'Add-Content -Path (Join-Path $env:TEMP ''fpstune-note.txt'') -Value ''x''' }
        @{ Write = 'New-Item -ItemType File -Path (Join-Path $env:TEMP ''fpstune-note.txt'') | Out-Null' }
        @{ Write = '[IO.File]::WriteAllText((Join-Path $env:TEMP ''fpstune-note.txt''), ''x'')' }
        @{ Write = '[System.IO.File]::WriteAllBytes((Join-Path $env:TEMP ''fpstune-note.txt''), [byte[]](1))' }
        @{ Write = '[IO.File]::WriteAllLines((Join-Path $env:TEMP ''fpstune-note.txt''), [string[]]@(''x''))' }
        @{ Write = '[System.IO.File]::AppendAllText((Join-Path $env:TEMP ''fpstune-note.txt''), ''x'')' }
        @{ Write = '$fileApi = [IO.File]; $fileApi::WriteAllBytes((Join-Path $env:TEMP ''fpstune-note.bin''), [byte[]](1))' }
        @{ Write = '$fileApi = [type]''System.IO.File''; $fileApi::AppendAllLines((Join-Path $env:TEMP ''fpstune-note.txt''), [string[]]@(''x''))' }
        @{ Write = '([IO.File])::WriteAllText((Join-Path $env:TEMP ''fpstune-note.txt''), ''x'')' }
        @{ Write = '[IO.File]::Create((Join-Path $env:TEMP ''fpstune-note.txt'')).Dispose()' }
        @{ Write = '[IO.File]::OpenWrite((Join-Path $env:TEMP ''fpstune-note.txt'')).Dispose()' }
        @{ Write = '$w = [IO.StreamWriter]::new((Join-Path $env:TEMP ''fpstune-note.txt'')); $w.Dispose()' }
        @{ Write = '$writerType = [IO.StreamWriter]; $w = $writerType::new((Join-Path $env:TEMP ''fpstune-note.txt'')); $w.Dispose()' }
        @{ Write = '$w = New-Object IO.StreamWriter (Join-Path $env:TEMP ''fpstune-note.txt''); $w.Dispose()' }
        @{ Write = '$w = New-Object -TypeName System.IO.StreamWriter -ArgumentList (Join-Path $env:TEMP ''fpstune-note.txt''); $w.Dispose()' }
        @{ Write = '$s = [IO.FileStream]::new((Join-Path $env:TEMP ''fpstune-note.txt''), [IO.FileMode]::Create); $s.Dispose()' }
        @{ Write = '$s = New-Object IO.FileStream (Join-Path $env:TEMP ''fpstune-note.txt''), ''OpenOrCreate'', ''Write''; $s.Dispose()' }
        @{ Write = '$doc = New-Object Xml.XmlDocument; $doc.LoadXml(''<a/>''); $doc.Save((Join-Path $env:TEMP ''fpstune-note.xml''))' }
        @{ Write = 'Copy-Item -LiteralPath $PSCommandPath -Destination (Join-Path $env:TEMP ''fpstune-copy.ps1'')' }
        @{ Write = 'Move-Item -LiteralPath (Join-Path $env:TEMP ''a.txt'') -Destination (Join-Path $env:TEMP ''b.txt'')' }
        @{ Write = 'Invoke-WebRequest -Uri ''https://example.invalid/a.exe'' -OutFile (Join-Path $env:TEMP ''a.exe'') -UseBasicParsing' }
        @{ Write = 'Invoke-RestMethod -Uri ''https://example.invalid/a.json'' -OutFile (Join-Path $env:TEMP ''a.json'')' }
        @{ Write = 'Start-BitsTransfer -Source ''https://example.invalid/a.exe'' -Destination (Join-Path $env:TEMP ''a.exe'')' }
    ) {
        $text = "# Gate fixture: a runtime file that writes a file.`r`nfunction Save-FixtureNote {`r`n    $Write`r`n}`r`n"
        $root = New-GateRoot -Files @{ 'runtime/Writer.ps1' = $text }
        Assert-Finding (Invoke-Gate -Root $root) 'FS1' 'Writer.ps1'
    }

    It 'reports the committed receiver fixture ($fileApi = [IO.File]; $fileApi::WriteAllBytes)' {
        Assert-Finding (Invoke-Gate -Root (New-GateRoot -Overlay 'fs1_receiver')) 'FS1' 'Writer.ps1'
    }

    It 'allows the read-only <Read>' -ForEach @(
        @{ Read = '$s = [IO.File]::OpenRead($PSCommandPath); $s.Dispose()' }
        @{ Read = '$s = [IO.FileStream]::new($PSCommandPath, [IO.FileMode]::Open, [IO.FileAccess]::Read); $s.Dispose()' }
        @{ Read = '$s = New-Object IO.FileStream $PSCommandPath, ''Open'', ''Read''; $s.Dispose()' }
        @{ Read = '$doc = New-Object Xml.XmlDocument; $doc.LoadXml(''<a/>''); $doc.OuterXml' }
        @{ Read = 'Remove-Item -LiteralPath (Join-Path $env:TEMP ''fpstune-note.txt'') -Force -ErrorAction SilentlyContinue' }
        @{ Read = '(Invoke-WebRequest -Uri ''https://example.invalid/a.json'' -UseBasicParsing).StatusCode' }
    ) {
        $text = "# Gate fixture: a runtime file that only reads.`r`nfunction Read-FixtureNote {`r`n    $Read`r`n}`r`n"
        $root = New-GateRoot -Files @{ 'runtime/Reader.ps1' = $text }
        Assert-Clean (Invoke-Gate -Root $root)
    }

    # Scope: FS1 binds the shipped runtime modules runtime/*.ps1. The dev files
    # runtime/gate.ps1 and runtime/test.ps1 stay at runtime/ by their contract
    # and are exempt by name; runtime/tools/** and runtime/tests/** are not scanned.
    It 'does not report the dev file runtime/<Leaf> writing a file' -ForEach @(
        @{ Leaf = 'gate.ps1' }
        @{ Leaf = 'test.ps1' }
        @{ Leaf = 'tools/build.ps1' }
    ) {
        $root = New-GateRoot -Overlay 'fs1_scope' -Remove @(
            @('gate.ps1', 'test.ps1', 'tools/build.ps1') | Where-Object { $_ -ne $Leaf } | ForEach-Object { "runtime/$_" })
        Assert-Clean (Invoke-Gate -Root $root)
    }

    It 'does not report runtime/GameConfig.ps1, the one module that writes a game file' {
        $text = [IO.File]::ReadAllText((Join-Path $script:fixtures 'fs1_scope/runtime/tools/build.ps1'), $script:utf8)
        $root = New-GateRoot -Files @{ 'runtime/GameConfig.ps1' = $text }
        Assert-Clean (Invoke-Gate -Root $root)
    }

    It 'reports runtime/Apply.ps1 making the write runtime/tools/build.ps1 makes' {
        $text = [IO.File]::ReadAllText((Join-Path $script:fixtures 'fs1_scope/runtime/tools/build.ps1'), $script:utf8)
        $root = New-GateRoot -Files @{ 'runtime/Apply.ps1' = $text }
        Assert-Finding (Invoke-Gate -Root $root) 'FS1' 'Apply.ps1'
    }

    # The doctor (runtime/doctor/*.ps1) ships in the bundle and is bound like
    # runtime/*.ps1. Decision D-36 allows one file there to write: PresentMon.ps1.
    It 'reports a write in a doctor file other than PresentMon.ps1 (<Leaf>)' -ForEach @(
        @{ Leaf = 'Other.ps1' }
        @{ Leaf = 'Sampler.ps1' }
        @{ Leaf = 'gate.ps1' }
        @{ Leaf = 'GameConfig.ps1' }
    ) {
        $text = "# Gate fixture: a doctor file that downloads a file.`r`nfunction Save-FixtureTool {`r`n    Invoke-WebRequest -Uri 'https://example.invalid/a.exe' -OutFile (Join-Path `$env:TEMP 'a.exe') -UseBasicParsing`r`n}`r`n"
        $root = New-GateRoot -Files @{ "runtime/doctor/$Leaf" = $text }
        $result = Invoke-Gate -Root $root
        Assert-Finding $result 'FS1' $Leaf
        @($result.Findings | Where-Object { $_.File -ceq "runtime/doctor/$Leaf" }).Count | Should -Be 1
    }

    It 'does not report runtime/doctor/PresentMon.ps1, the one doctor file that may write (D-36)' {
        $text = "# Gate fixture: the PresentMon download.`r`nfunction Save-FixtureTool {`r`n    New-Item -ItemType Directory -Path (Join-Path `$env:TEMP 'x') | Out-Null`r`n    Invoke-WebRequest -Uri 'https://example.invalid/a.exe' -OutFile (Join-Path `$env:TEMP 'x/a.exe') -UseBasicParsing`r`n}`r`n"
        $root = New-GateRoot -Files @{ 'runtime/doctor/PresentMon.ps1' = $text }
        Assert-Clean (Invoke-Gate -Root $root)
    }

    It 'reports runtime/PresentMon.ps1: the exemption is the path, not the name' {
        $text = "# Gate fixture.`r`nfunction Save-FixtureTool {`r`n    Invoke-WebRequest -Uri 'https://example.invalid/a.exe' -OutFile (Join-Path `$env:TEMP 'a.exe')`r`n}`r`n"
        $root = New-GateRoot -Files @{ 'runtime/PresentMon.ps1' = $text }
        Assert-Finding (Invoke-Gate -Root $root) 'FS1' 'PresentMon.ps1'
    }

    It 'binds a doctor file with the other runtime rules too (LN4)' {
        $text = "# Gate fixture: a case-insensitive match in a doctor file.`r`nfunction Test-FixtureName {`r`n    param([string]`$Name)`r`n    `$Name -match '^[A-Z]+`$'`r`n}`r`n"
        $root = New-GateRoot -Files @{ 'runtime/doctor/Other.ps1' = $text }
        Assert-Finding (Invoke-Gate -Root $root) 'LN4' 'Other.ps1'
    }
}

Describe 'AS1 every runtime .ps1 file is ASCII only' {
    It 'reports a non-ASCII character in run.ps1' {
        $root = New-GateRoot -Overlay 'as1' -Tokens @{ '__NONASCII__' = [string][char]0x00E9 }
        Assert-Finding (Invoke-Gate -Root $root) 'AS1' 'run.ps1'
    }

    It 'reports a byte order mark in run.ps1' {
        $bytes = [byte[]](@(0xEF, 0xBB, 0xBF) + [Text.Encoding]::ASCII.GetBytes("Write-Host 'run'`r`n"))
        $root = New-GateRoot -Files @{ 'runtime/run.ps1' = $bytes }
        Assert-Finding (Invoke-Gate -Root $root) 'AS1' 'run.ps1'
    }

    It 'reports a non-ASCII character in runtime/<Relative>' -ForEach @(
        @{ Relative = 'Detect.ps1' }
        @{ Relative = 'tools/build.ps1' }
        @{ Relative = 'tests/Some.Tests.ps1' }
        @{ Relative = 'tests/fixtures/deep/file.ps1' }
    ) {
        $bytes = [byte[]](@([Text.Encoding]::ASCII.GetBytes('# caf')) + @(0xC3, 0xA9, 0x0D, 0x0A))
        $root = New-GateRoot -Files @{ "runtime/$Relative" = $bytes }
        Assert-Finding (Invoke-Gate -Root $root) 'AS1' (Split-Path -Leaf $Relative)
    }

    It 'reports a byte order mark in runtime/tools/build.ps1' {
        $bytes = [byte[]](@(0xEF, 0xBB, 0xBF) + [Text.Encoding]::ASCII.GetBytes("Write-Host 'build'`r`n"))
        $root = New-GateRoot -Files @{ 'runtime/tools/build.ps1' = $bytes }
        Assert-Finding (Invoke-Gate -Root $root) 'AS1' 'build.ps1'
    }

    It 'reports run.ps1 even when it does not parse' {
        $bytes = [byte[]](@([Text.Encoding]::ASCII.GetBytes('if (')) + @(0xC3, 0xA9))
        $root = New-GateRoot -Files @{ 'runtime/run.ps1' = $bytes }
        $result = Invoke-Gate -Root $root
        @($result.Findings | Where-Object { $_.Rule -eq 'AS1' -and $_.Leaf -eq 'run.ps1' }).Count | Should -Be 1 -Because $result.Text
    }

    It 'does not scan the restored modules under runtime/.modules' {
        $bytes = [byte[]](@([Text.Encoding]::ASCII.GetBytes('# caf')) + @(0xC3, 0xA9, 0x0D, 0x0A))
        $root = New-GateRoot -Files @{ 'runtime/.modules/Pester/Pester.ps1' = $bytes }
        Assert-Clean (Invoke-Gate -Root $root)
    }

    It 'finds no AS1 in the real runtime/run.ps1' {
        if (-not (Test-Path -LiteralPath (Join-Path $script:repoRoot 'runtime/run.ps1'))) {
            Set-ItResult -Skipped -Because 'runtime/run.ps1 does not exist yet (U7)'
            return
        }
        $result = Invoke-Gate -Root $script:repoRoot
        @($result.Findings | Where-Object { $_.Rule -eq 'AS1' }).Count | Should -Be 0 -Because $result.Text
    }
}

Describe 'LD1 a catalogue that does not load, is missing or is empty' {
    It 'reports a tweak file that is not valid JSON' {
        $root = New-GateRoot -Files @{ 'tweaks/windows/broken.json' = "{`n  `"kind`": `"tweak`",`n  `"title`": {" }
        $result = Invoke-Gate -Root $root
        Assert-Finding $result 'LD1' 'tweaks'
        $result.Text | Should -Match 'broken\.json'
    }

    It 'reports a root with no tweaks folder' {
        $root = New-GateRoot
        Remove-Item -LiteralPath (Join-Path $root 'tweaks') -Recurse -Force
        Assert-Finding (Invoke-Gate -Root $root) 'LD1' 'tweaks'
    }

    It 'reports a tweaks folder with no row' {
        $root = New-GateRoot
        Remove-Item -LiteralPath (Join-Path $root 'tweaks') -Recurse -Force
        New-Item -ItemType Directory -Path (Join-Path $root 'tweaks/power') | Out-Null
        Assert-Finding (Invoke-Gate -Root $root) 'LD1' 'tweaks'
    }

    It 'counts the rows it checked' {
        (Invoke-GateRules -Root (New-GateRoot)).Rows | Should -Be 5
        (Invoke-GateRules -Root (New-GateRoot -Overlay 'c8')).Rows | Should -Be 6
        (Invoke-GateRules -Root (Join-Path $TestDrive 'no-such-root')).Rows | Should -Be 0
    }
}

Describe 'LN5 a read field runs only commands named in its text' {
    # applicable, instances, detect and target.command decide what the tool
    # believes about the machine. Invoke-Expression and a command name built at
    # run time hide what is read from every other rule, so both are findings there.
    BeforeAll {
        $script:ln5Valid = '[string](Get-ItemProperty -Path ''HKCU:\Software\FpsTuneFixture'' -Name Value -ErrorAction Stop).Value'
    }

    It 'reports the committed fixture (Invoke-Expression in detect)' {
        Assert-Finding (Invoke-Gate -Root (New-GateRoot -Overlay 'ln5')) 'LN5' 'dynamic.json'
    }

    It 'reports <Field> = <Command>' -ForEach @(
        @{ Field = 'detect'; Command = 'iex "[string]1"' }
        @{ Field = 'detect'; Command = '$c = ''Get-ItemProperty''; [string](& $c -Path ''HKCU:\Software\FpsTuneFixture'' -Name Value).Value' }
        @{ Field = 'detect'; Command = '[string](& (''Get-'' + ''Date'')).Year' }
        @{ Field = 'applicable'; Command = '$c = ''Test-Path''; [bool](. $c -LiteralPath ''HKCU:\Software\FpsTuneFixture'')' }
        @{ Field = 'applicable'; Command = '[bool](Invoke-Expression ''$true'')' }
        @{ Field = 'instances'; Command = '$c = ''Get-ChildItem''; & $c -Path ''HKCU:\Software\FpsTuneFixture'' | ForEach-Object { [pscustomobject]@{ id = $_.PSChildName; label = $_.PSChildName } }' }
        @{ Field = 'target.command'; Command = 'Invoke-Expression ''"1"''' }
        @{ Field = 'target.command'; Command = '& "Get-$($env:FPSTUNE_FIXTURE)"' }
    ) {
        $root = New-GateRoot -Overlay 'ln5'
        Edit-GateJson $root 'tweaks/windows/dynamic.json' {
            param($d)
            Set-Field $d 'detect' $script:ln5Valid
            if ($Field -eq 'target.command') { Set-Field $d 'target' ([pscustomobject]@{ command = $Command }) }
            else { Set-Field $d $Field $Command }
        }
        Assert-Finding (Invoke-Gate -Root $root) 'LN5' 'dynamic.json'
    }

    It 'allows <Field> = <Command>' -ForEach @(
        @{ Field = 'detect'; Command = '[string](& { (Get-ItemProperty -Path ''HKCU:\Software\FpsTuneFixture'' -Name Value -ErrorAction Stop).Value })' }
        @{ Field = 'detect'; Command = '[string](& ''Get-ItemProperty'' -Path ''HKCU:\Software\FpsTuneFixture'' -Name Value -ErrorAction Stop).Value' }
        @{ Field = 'apply'; Command = '$tool = "$env:SystemRoot\System32\powercfg.exe"; & $tool /setactive $Target' }
    ) {
        $root = New-GateRoot -Overlay 'ln5'
        Edit-GateJson $root 'tweaks/windows/dynamic.json' {
            param($d)
            Set-Field $d 'detect' $script:ln5Valid
            Set-Field $d $Field $Command
        }
        Assert-Clean (Invoke-Gate -Root $root)
    }
}

Describe 'LN2 a human-text property is never selected by name' {
    # Select-Object -ExpandProperty Description hands the text on without a
    # member access, so the comparison after it escapes the member rule.
    It 'reports <Field> = <Command>' -ForEach @(
        @{ Field = 'detect'; Command = '[string](Get-NetAdapter -Physical | Select-Object -ExpandProperty InterfaceDescription)' }
        @{ Field = 'detect'; Command = '[string](Get-NetAdapter -Physical | Select-Object -ExpandProperty:InterfaceDescription)' }
        @{ Field = 'detect'; Command = '[string]@(Get-PnpDevice -Class Net | Select-Object InstanceId, FriendlyName)[0]' }
        @{ Field = 'detect'; Command = '[string]@(Get-Service | Sort-Object -Property DisplayName)[0].Name' }
        @{ Field = 'detect'; Command = '[string]@(Get-CimInstance -ClassName Win32_VideoController | Group-Object Caption).Count' }
        @{ Field = 'detect'; Command = '[string]@(Get-CimInstance -ClassName Win32_NetworkAdapter | ForEach-Object Description)[0]' }
        @{ Field = 'detect'; Command = '[string]@(Get-CimInstance -ClassName Win32_NetworkAdapter | % -MemberName ''Description'')[0]' }
        @{ Field = 'applicable'; Command = '[bool](Get-WinEvent -LogName System -MaxEvents 1 | select -expand Message)' }
        @{ Field = 'instances'; Command = 'Get-NetAdapter -Physical | Select-Object @{ n = ''id''; e = { $_.InterfaceGuid } }, InterfaceDescription' }
        @{ Field = 'apply'; Command = '$n = Get-NetAdapter | Sort-Object InterfaceDescription | Select-Object -First 1; Set-NetAdapterRss -Name ([WildcardPattern]::Escape($n.Name)) -Enabled $true' }
    ) {
        $root = New-GateRoot -Overlay 'ln2'
        Edit-GateJson $root 'tweaks/windows/text_compare.json' {
            param($d)
            Set-Field $d 'detect' '[string](Get-ItemProperty -Path ''HKCU:\Software\FpsTuneFixture'' -Name Value -ErrorAction Stop).Value'
            Set-Field $d $Field $Command
        }
        Assert-Finding (Invoke-Gate -Root $root) 'LN2' 'text_compare.json'
    }

    It 'allows instances to show a human-text property as a label' {
        # The clean catalogue does exactly this: label = $_.InterfaceDescription.
        $root = New-GateRoot -Overlay 'ln2'
        Edit-GateJson $root 'tweaks/windows/text_compare.json' {
            param($d)
            Set-Field $d 'detect' '[string](Get-ItemProperty -Path ''HKCU:\Software\FpsTuneFixture'' -Name Value -ErrorAction Stop).Value'
            Set-Field $d 'instances' 'Get-NetAdapter -Physical | ForEach-Object { [pscustomobject]@{ id = $_.InterfaceGuid; label = $_.InterfaceDescription } }'
        }
        Assert-Clean (Invoke-Gate -Root $root)
    }
}

Describe 'RD1 a read field writes nothing' {
    BeforeAll {
        $script:rd1Valid = '[string](Get-ItemProperty -Path ''HKCU:\Software\FpsTuneFixture'' -Name Value -ErrorAction Stop).Value'
    }

    It 'reports the committed fixture (Set-ItemProperty in detect)' {
        Assert-Finding (Invoke-Gate -Root (New-GateRoot -Overlay 'rd1')) 'RD1' 'read_writes.json'
    }

    It 'reports <Field> = <Command>' -ForEach @(
        @{ Field = 'detect'; Command = 'New-ItemProperty -Path ''HKCU:\Software\FpsTuneFixture'' -Name Value -Value 1 -Force | Out-Null; ''1''' }
        @{ Field = 'detect'; Command = 'Remove-ItemProperty -Path ''HKCU:\Software\FpsTuneFixture'' -Name Value; ''1''' }
        @{ Field = 'detect'; Command = 'reg add HKCU\Software\FpsTuneFixture /v Value /t REG_DWORD /d 1 /f | Out-Null; ''1''' }
        @{ Field = 'detect'; Command = 'reg.exe delete HKCU\Software\FpsTuneFixture /v Value /f | Out-Null; ''1''' }
        @{ Field = 'detect'; Command = '''1'' | Out-File -FilePath (Join-Path $env:TEMP ''fpstune-note.txt''); ''1''' }
        @{ Field = 'detect'; Command = '[IO.File]::WriteAllText((Join-Path $env:TEMP ''fpstune-note.txt''), ''1''); ''1''' }
        @{ Field = 'detect'; Command = '''1'' > (Join-Path $env:TEMP ''fpstune-note.txt''); ''1''' }
        @{ Field = 'applicable'; Command = 'New-Item -Path ''HKCU:\Software\FpsTuneFixture'' -Force | Out-Null; $true' }
        @{ Field = 'volume'; Command = 'New-Item -Path ''HKCU:\Software\FpsTuneFixture'' -Force | Out-Null; ''D:''' }
        @{ Field = 'instances'; Command = 'Remove-Item -Path ''HKCU:\Software\FpsTuneFixture'' -Recurse; [pscustomobject]@{ id = ''a''; label = ''a'' }' }
        @{ Field = 'target.command'; Command = 'Set-ItemProperty -Path ''HKCU:\Software\FpsTuneFixture'' -Name Value -Value 1; ''1''' }
        @{ Field = 'target.command'; Command = 'Clear-ItemProperty -Path ''HKCU:\Software\FpsTuneFixture'' -Name Value; ''1''' }
    ) {
        $root = New-GateRoot -Overlay 'rd1'
        Edit-GateJson $root 'tweaks/windows/read_writes.json' {
            param($d)
            Set-Field $d 'detect' $script:rd1Valid
            if ($Field -eq 'target.command') { Set-Field $d 'target' ([pscustomobject]@{ command = $Command }) }
            else { Set-Field $d $Field $Command }
        }
        Assert-Finding (Invoke-Gate -Root $root) 'RD1' 'read_writes.json'
    }

    It 'allows a read that sends its noise to $null' {
        $root = New-GateRoot -Overlay 'rd1'
        Edit-GateJson $root 'tweaks/windows/read_writes.json' {
            param($d)
            Set-Field $d 'detect' '[string](Get-ItemProperty -Path ''HKCU:\Software\FpsTuneFixture'' -Name Value -ErrorAction Stop 2> $null).Value'
        }
        Assert-Clean (Invoke-Gate -Root $root)
    }
}

Describe 'GD1 a revert that repeats the apply marks a guard' {
    # A row whose apply restores the domain default has no other state to go
    # back to. It says so with guard: true and carries no revert; a revert that
    # is the apply text again would only look like a way back.
    It 'reports the committed fixture (revert equals apply)' {
        Assert-Finding (Invoke-Gate -Root (New-GateRoot -Overlay 'gd1')) 'GD1' 'same_revert.json'
    }

    It 'reports a revert that differs from the apply by outer white space only' {
        $root = New-GateRoot -Overlay 'gd1'
        Edit-GateJson $root 'tweaks/windows/same_revert.json' { param($d) Set-Field $d 'revert' ("  $($d.apply) ") }
        Assert-Finding (Invoke-Gate -Root $root) 'GD1' 'same_revert.json'
    }

    It 'reports a guard that still carries the apply text as its revert' {
        $root = New-GateRoot -Overlay 'gd1'
        Edit-GateJson $root 'tweaks/windows/same_revert.json' { param($d) Set-Field $d 'guard' $true }
        Assert-Finding (Invoke-Gate -Root $root) 'GD1' 'same_revert.json'
    }

    It 'allows a guard with no revert' {
        $root = New-GateRoot -Overlay 'gd1'
        Edit-GateJson $root 'tweaks/windows/same_revert.json' {
            param($d)
            Set-Field $d 'guard' $true
            $d.PSObject.Properties.Remove('revert')
        }
        Assert-Clean (Invoke-Gate -Root $root)
    }
}

Describe 'EX1 a tool exit code that means success is declared, not mapped' {
    BeforeAll { $script:ex1Row = 'tweaks/windows/mapped_exit.json' }

    It 'reports the committed fixture (an if that sets LASTEXITCODE to 0)' {
        Assert-Finding (Invoke-Gate -Root (New-GateRoot -Overlay 'ex1')) 'EX1' 'mapped_exit.json'
    }

    It 'reports okExit on a row that starts no native tool' {
        $root = New-GateRoot -Overlay 'ex1'
        Edit-GateJson $root $script:ex1Row { param($d) Set-Field $d 'apply' 'Set-ItemProperty -Path ''HKLM:\SOFTWARE\FpsTuneFixture'' -Name Value -Value 1'; Set-Field $d 'okExit' @(2) }
        Assert-Finding (Invoke-Gate -Root $root) 'EX1' 'mapped_exit.json'
    }

    It 'allows apply = <Command>' -ForEach @(
        @{ Command = '& "$env:SystemRoot\System32\verifier.exe" /reset | Out-Null' }
        @{ Command = '& "$env:SystemRoot\System32\verifier.exe" /reset | Out-Null; if ($LASTEXITCODE -ne 0) { throw ''failed'' }' }
        @{ Command = '$bad = 0; & "$env:SystemRoot\System32\wevtutil.exe" cl x | Out-Null; if ($LASTEXITCODE -ne 0) { $bad++ }; $global:LASTEXITCODE = 0' }
    ) {
        $root = New-GateRoot -Overlay 'ex1'
        Edit-GateJson $root $script:ex1Row { param($d) Set-Field $d 'apply' $Command; Set-Field $d 'okExit' @(2) }
        Assert-Clean (Invoke-Gate -Root $root)
    }
}

Describe 'GR1 a game row reverts to the game''s own default' {
    BeforeAll { $script:gr1Row = 'tweaks/game_title/same_default.json' }

    It 'reports the committed fixture (revert writes the target again)' {
        Assert-Finding (Invoke-Gate -Root (New-GateRoot -Overlay 'gr1')) 'GR1' 'same_default.json'
    }

    It 'reports <Case>' -ForEach @(
        @{ Case = 'a revert that writes $Target'; Revert = 'Set-FpsGameValue -Game title -Path (Get-FpsTitleFile) -Format line -Key Bloom -Value $Target' }
        @{ Case = 'a revert that writes another way'; Revert = 'Remove-ItemProperty -Path ''HKCU:\Software\FpsTuneFixture'' -Name Value' }
        @{ Case = 'a default no game-file source records'; Revert = 'Set-FpsGameValue -Path (Get-FpsTitleFile) -Format line -Key Bloom -Value ''1'' -Game title'; Sources = @('https://example.com/guide') }
    ) {
        $root = New-GateRoot -Overlay 'gr1'
        Edit-GateJson $root $script:gr1Row { param($d) Set-Field $d 'revert' $Revert; if ($Sources) { Set-Field $d 'sources' $Sources } }
        Assert-Finding (Invoke-Gate -Root $root) 'GR1' 'same_default.json'
    }

    It 'allows a revert that writes <Case>' -ForEach @(
        @{ Case = 'a recorded default other than the target'; Value = '''1''' }
        @{ Case = 'the default the file''s own comment states'; Value = '(Get-FpsTitleDefault -Key Bloom)' }
    ) {
        $root = New-GateRoot -Overlay 'gr1'
        Edit-GateJson $root $script:gr1Row { param($d) Set-Field $d 'revert' "Set-FpsGameValue -Path (Get-FpsTitleFile) -Format line -Key Bloom -Value $Value -Game title" }
        Assert-Clean (Invoke-Gate -Root $root)
    }

    It 'allows a guard: it restores the default and carries no revert' {
        $root = New-GateRoot -Overlay 'gr1'
        Edit-GateJson $root $script:gr1Row { param($d) Set-Field $d 'guard' $true; $d.PSObject.Properties.Remove('revert') }
        Assert-Clean (Invoke-Gate -Root $root)
    }
}

Describe 'VN1 a vendor row names its sibling or a gap for each other vendor (C10)' {
    BeforeAll {
        $script:vn1Row = 'tweaks/graphics/nvidia_only.json'
        $script:vn1Gap = [pscustomobject]@{ gap = 'This vendor exposes no such switch.' }
        function script:New-Vn1Root($Siblings, [string]$SiblingVendor) {
            $root = New-GateRoot -Overlay 'vn1'
            Edit-GateJson $root $script:vn1Row { param($d) Set-Field $d 'siblings' $Siblings }
            if ($SiblingVendor) {
                $text = [IO.File]::ReadAllText((Join-Path $root $script:vn1Row), $script:utf8)
                [IO.File]::WriteAllText((Join-Path $root 'tweaks/graphics/amd_twin.json'), $text, $script:utf8)
                Edit-GateJson $root 'tweaks/graphics/amd_twin.json' {
                    param($d)
                    Set-Field $d 'title' ([pscustomobject]@{ en = 'Check the twin row'; tr = 'Ikiz satiri denetle' })
                    if ($SiblingVendor -ceq 'none') { $d.PSObject.Properties.Remove('vendor'); $d.PSObject.Properties.Remove('siblings') }
                    else { Set-Field $d 'vendor' $SiblingVendor; Set-Field $d 'siblings' ([pscustomobject]@{ nvidia = 'graphics:nvidia_only'; intel = $script:vn1Gap }) }
                }
            }
            $root
        }
    }

    It 'reports the committed fixture (nothing said about Intel)' {
        Assert-Finding (Invoke-Gate -Root (New-GateRoot -Overlay 'vn1')) 'VN1' 'nvidia_only.json'
    }

    It 'reports <Case>' -ForEach @(
        @{ Case = 'a sibling id that is no row'; Siblings = @{ amd = 'graphics:amd_twin'; intel = @{ gap = 'Intel exposes no such switch.' } } }
        @{ Case = 'a sibling row of another vendor'; Siblings = @{ amd = 'graphics:amd_twin'; intel = @{ gap = 'Intel exposes no such switch.' } }; Twin = 'intel' }
        @{ Case = 'a sibling row with no vendor'; Siblings = @{ amd = 'graphics:amd_twin'; intel = @{ gap = 'Intel exposes no such switch.' } }; Twin = 'none' }
        @{ Case = 'a gap with no reason'; Siblings = @{ amd = @{ gap = 'n/a' }; intel = @{ gap = 'Intel exposes no such switch.' } } }
        @{ Case = 'its own vendor among the siblings'; Siblings = @{ amd = @{ gap = 'AMD exposes no such switch.' }; intel = @{ gap = 'Intel exposes no such switch.' }; nvidia = 'graphics:nvidia_only' } }
    ) {
        $root = New-Vn1Root ([pscustomobject]($Siblings | ConvertTo-Json -Depth 5 | ConvertFrom-Json)) $Twin
        $result = Invoke-Gate -Root $root
        @($result.Findings | Where-Object { $_.Rule -ceq 'VN1' -and $_.Leaf -ceq 'nvidia_only.json' }).Count | Should -BeGreaterThan 0 -Because $result.Text
        @($result.Findings | Where-Object { $_.Rule -cne 'VN1' }).Count | Should -Be 0 -Because $result.Text
    }

    It 'allows a sibling row of that vendor and a gap with a reason' {
        $root = New-Vn1Root ([pscustomobject]@{ amd = 'graphics:amd_twin'; intel = $script:vn1Gap }) 'amd'
        Assert-Clean (Invoke-Gate -Root $root)
    }

    It 'reports a row gated on a vendor''s GPU that names <Case>' -ForEach @(
        @{ Case = 'no vendor'; Vendor = $null }
        @{ Case = 'another vendor'; Vendor = 'intel' }
    ) {
        $root = New-GateRoot -Overlay 'vn1'
        Edit-GateJson $root $script:vn1Row {
            param($d)
            Set-Field $d 'applicable' 'Test-FpsRenderingVendor -Vendor ''nvidia'''
            $d.PSObject.Properties.Remove('siblings'); $d.PSObject.Properties.Remove('vendor')
            if ($Vendor) { Set-Field $d 'vendor' $Vendor; Set-Field $d 'siblings' ([pscustomobject]@{ nvidia = $script:vn1Gap; amd = $script:vn1Gap }) }
        }
        Assert-Finding (Invoke-Gate -Root $root) 'VN1' 'nvidia_only.json'
    }

    It 'reports siblings on a row that names no vendor' {
        $root = New-GateRoot -Overlay 'vn1'
        Edit-GateJson $root $script:vn1Row { param($d) $d.PSObject.Properties.Remove('vendor') }
        Assert-Finding (Invoke-Gate -Root $root) 'VN1' 'nvidia_only.json'
    }
}

Describe 'SR1 a game-file source belongs to a game folder and names no machine' {
    It 'reports the committed fixture (game-file source outside game_<title>)' {
        Assert-Finding (Invoke-Gate -Root (New-GateRoot -Overlay 'sr1')) 'SR1' 'game_source.json'
    }

    It 'reports gameFile = <GameFile> in a game folder' -ForEach @(
        @{ GameFile = 'C:\Games\Title\players\options.txt' }
        @{ GameFile = '\\server\share\options.txt' }
        @{ GameFile = '/players/options.txt' }
        @{ GameFile = '..\other\options.txt' }
        @{ GameFile = 'players/../../options.txt' }
    ) {
        $content = [IO.File]::ReadAllText((Join-Path $script:fixtures 'sr1/tweaks/windows/game_source.json'), $script:utf8)
        $root = New-GateRoot -Files @{ 'tweaks/game_title/game_source.json' = $content }
        Edit-GateJson $root 'tweaks/game_title/game_source.json' { param($d) $d.sources[0].gameFile = $GameFile }
        Assert-Finding (Invoke-Gate -Root $root) 'SR1' 'game_source.json'
    }

    It 'allows a relative game-file source in tweaks/game_<title>' {
        $content = [IO.File]::ReadAllText((Join-Path $script:fixtures 'sr1/tweaks/windows/game_source.json'), $script:utf8)
        $root = New-GateRoot -Files @{ 'tweaks/game_title/game_source.json' = $content }
        Assert-Clean (Invoke-Gate -Root $root)
    }
}

Describe 'SR2 a moderate or advanced risk names two sources' {
    It 'reports risk <Risk> with one source, and says how many are needed' -ForEach @(@{ Risk = 'moderate' }, @{ Risk = 'advanced' }) {
        $root = New-GateRoot
        Edit-GateJson $root 'tweaks/power/power_throttling.json' {
            param($d)
            Set-Field $d 'risk' $Risk
            Set-Field $d 'riskNote' ([pscustomobject]@{ en = 'Fixture note.'; tr = 'Fikstur notu.' })
        }
        $result = Invoke-Gate -Root $root
        Assert-Finding $result 'SR2' 'power_throttling.json'
        $result.Text | Should -BeLike "*risk is $Risk*needs at least 2 sources*has 1*"
    }

    It 'allows risk moderate with two sources, and risk low with one' {
        $root = New-GateRoot
        Edit-GateJson $root 'tweaks/power/power_throttling.json' { param($d) Set-Field $d 'risk' 'moderate'; Set-Field $d 'sources' @($d.sources[0], 'https://example.com/second') }
        Assert-Clean (Invoke-Gate -Root $root)
    }
}

Describe 'RK1 an advanced risk carries a risk note in en and tr' {
    It 'reports the committed fixture (advanced, no riskNote)' {
        Assert-Finding (Invoke-Gate -Root (New-GateRoot -Overlay 'rk1')) 'RK1' 'no_note.json'
    }

    It 'reports a riskNote of <Case>' -ForEach @(
        @{ Case = 'en only'; Note = [pscustomobject]@{ en = 'It can cost throughput.' } }
        @{ Case = 'tr only'; Note = [pscustomobject]@{ tr = 'Aktarim hizini dusurebilir.' } }
        @{ Case = 'a blank tr'; Note = [pscustomobject]@{ en = 'It can cost throughput.'; tr = ' ' } }
        @{ Case = 'a plain string'; Note = 'It can cost throughput.' }
    ) {
        $root = New-GateRoot -Overlay 'rk1'
        Edit-GateJson $root 'tweaks/windows/no_note.json' { param($d) Set-Field $d 'riskNote' $Note }
        Assert-Finding (Invoke-Gate -Root $root) 'RK1' 'no_note.json'
    }

    It 'allows an advanced risk with a note in both languages' {
        $root = New-GateRoot -Overlay 'rk1'
        Edit-GateJson $root 'tweaks/windows/no_note.json' {
            param($d)
            Set-Field $d 'riskNote' ([pscustomobject]@{ en = 'It can cost throughput.'; tr = 'Aktarim hizini dusurebilir.' })
        }
        Assert-Clean (Invoke-Gate -Root $root)
    }

    It 'asks no note of a <Risk> risk' -ForEach @(@{ Risk = 'safe' }, @{ Risk = 'low' }, @{ Risk = 'moderate' }) {
        $root = New-GateRoot -Overlay 'rk1'
        Edit-GateJson $root 'tweaks/windows/no_note.json' { param($d) $d.risk = $Risk }
        Assert-Clean (Invoke-Gate -Root $root)
    }
}

Describe 'CP copy rules (AGENTS.md C3 for the new tree)' {
    # One committed fixture, tweaks/windows/copy.json, is clean under every copy
    # rule; each case changes one or two of its strings so that one rule fires.
    # The steps cases edit the manual row of the clean catalogue.
    BeforeAll {
        function script:Set-Copy($Data, [string]$Field, $En, $Tr) {
            if ($null -ne $En) { Set-Field $Data.$Field 'en' $En }
            if ($null -ne $Tr) { Set-Field $Data.$Field 'tr' $Tr }
        }
        $script:copyRow = 'tweaks/windows/copy.json'
        $script:stepsRow = 'tweaks/firmware/xmp_expo.json'
    }

    It 'finds nothing in the committed fixture' {
        Assert-Clean (Invoke-Gate -Root (New-GateRoot -Overlay 'cp'))
    }

    It '<Rule>: reports <Field> with <Case>' -ForEach @(
        @{ Rule = 'CP1'; Field = 'title'; Case = 'a period at the end (en)'; En = 'Turn off the fixture switch.' }
        @{ Rule = 'CP1'; Field = 'title'; Case = 'a period at the end (tr)'; Tr = 'Fikstur anahtarini kapat.' }
        @{ Rule = 'CP1'; Field = 'title'; Case = 'a noun first (en)'; En = 'Fixture switch off' }
        @{ Rule = 'CP1'; Field = 'title'; Case = 'a verb outside the list (en)'; En = 'Keep the fixture switch off' }
        @{ Rule = 'CP1'; Field = 'title'; Case = 'a lower-case verb (en)'; En = 'turn off the fixture switch' }
        @{ Rule = 'CP2'; Field = 'title'; Case = '61 characters (en)'; En = ('Turn off ' + ('a' * 52)) }
        @{ Rule = 'CP2'; Field = 'title'; Case = '61 characters (tr)'; Tr = ('Kapat ' + ('a' * 55)) }
        @{ Rule = 'CP3'; Field = 'title'; Case = 'the en title of another row'; En = 'Turn off mouse acceleration' }
        @{ Rule = 'CP3'; Field = 'title'; Case = 'the tr title of another row'; Tr = 'Fare ivmesini kapat' }
        @{ Rule = 'CP4'; Field = 'why'; Case = 'three sentences'; En = 'It is slow. It is on. It can go.'; Tr = 'Yavastir. Aciktir. Kapanabilir.' }
        @{ Rule = 'CP4'; Field = 'why'; Case = '241 characters'; En = (('a' * 119) + '. ' + ('b' * 119) + '.') }
        @{ Rule = 'CP5'; Field = 'fixed'; Case = 'two sentences'; En = 'The switch is off. The game is faster.' }
        @{ Rule = 'CP5'; Field = 'fixed'; Case = 'no period at the end'; Tr = 'Fikstur anahtari artik kapali' }
        @{ Rule = 'CP5'; Field = 'fixed'; Case = '141 characters'; En = (('a' * 140) + '.') }
        @{ Rule = 'CP7'; Field = 'why'; Case = 'two sentences in en and one in tr'; Tr = 'Fikstur anahtari acikken oyunu yavaslatir.' }
        @{ Rule = 'CP8'; Field = 'riskNote'; Case = 'three sentences'; En = 'It saves power. It is small. It is safe.' }
        @{ Rule = 'CP8'; Field = 'riskNote'; Case = '201 characters'; Tr = (('a' * 200) + '.') }
        @{ Rule = 'CP10'; Field = 'why'; Case = 'a registry root'; En = 'The switch lives under HKLM and slows the game. Turning it off costs nothing.' }
        @{ Rule = 'CP10'; Field = 'why'; Case = 'a backslash path'; Tr = 'Anahtar System32\drivers altinda durur. Kapatmanin bir bedeli yoktur.' }
        @{ Rule = 'CP10'; Field = 'fixed'; Case = 'a cmdlet name'; En = 'Set-ItemProperty has turned the switch off.' }
        @{ Rule = 'CP11'; Field = 'why'; Case = 'processor for CPU'; En = 'The fixture switch takes processor time. Turning it off costs nothing.' }
        @{ Rule = 'CP11'; Field = 'fixed'; Case = "Windows' own for the Windows default"; En = "The fixture switch is back to Windows' own value." }
        @{ Rule = 'CP11'; Field = 'why'; Case = 'optimizer for another tool'; En = 'An optimizer can turn the fixture switch on. Turning it off costs nothing.' }
        @{ Rule = 'CP11'; Field = 'riskNote'; Case = 'firmware setup for BIOS/UEFI setup'; En = 'The firmware setup can turn it back on.' }
        @{ Rule = 'CP12'; Field = 'title'; Case = 'an exclamation mark'; En = 'Turn off the fixture switch now!' }
        @{ Rule = 'CP12'; Field = 'title'; Case = 'an arrow'; En = 'Turn the fixture switch -> off' }
        @{ Rule = 'CP12'; Field = 'riskNote'; Case = 'an ellipsis character'; En = "The switch saves a little power$([char]0x2026) while it is on." }
        @{ Rule = 'CP12'; Field = 'riskNote'; Case = 'a long dash'; En = "The switch saves power $([char]0x2014) a little." }
        @{ Rule = 'CP12'; Field = 'title'; Case = 'a curly apostrophe'; En = "Turn off the fixture$([char]0x2019)s switch" }
        @{ Rule = 'CP13'; Field = 'title'; Case = 'a leading space'; En = ' Turn off the fixture switch' }
        @{ Rule = 'CP13'; Field = 'title'; Case = 'a trailing space'; Tr = 'Fikstur anahtarini kapat ' }
        @{ Rule = 'CP13'; Field = 'fixed'; Case = 'a double space'; En = 'The fixture switch is  now off.' }
        @{ Rule = 'CP13'; Field = 'riskNote'; Case = 'a line break'; En = "The switch saves a little power`nwhile it is on." }
        @{ Rule = 'CP14'; Field = 'fixed'; Case = 'restart (en)'; En = 'Restart the PC and the fixture switch is off.' }
        @{ Rule = 'CP14'; Field = 'fixed'; Case = 'reboot (en)'; En = 'The fixture switch is off after a reboot.' }
        @{ Rule = 'CP14'; Field = 'fixed'; Case = 'restart (tr)'; Tr = "Bilgisayari yeniden ba$([char]0x015F)latinca anahtar kapanir." }
        @{ Rule = 'CP14'; Field = 'fixed'; Case = 'restart with a capital (tr)'; Tr = "Yeniden Ba$([char]0x015F)latma sonrasi anahtar kapanir." }
    ) {
        $root = New-GateRoot -Overlay 'cp'
        Edit-GateJson $root $script:copyRow { param($d) Set-Copy $d $Field $En $Tr }
        Assert-Finding (Invoke-Gate -Root $root) $Rule 'copy.json'
    }

    It '<Rule>: reports steps with <Case>' -ForEach @(
        @{ Rule = 'CP6'; Case = 'seven items'; En = @(1..7 | ForEach-Object { 'Open the setup.' }); Tr = @(1..7 | ForEach-Object { 'Ayarlari acin.' }) }
        @{ Rule = 'CP6'; Case = 'no item'; En = @(); Tr = @() }
        @{ Rule = 'CP6'; Case = 'an item of 161 characters'; En = @((('a' * 160) + '.'), 'Save.'); Tr = @('Ayarlari acin.', 'Kaydedin.') }
        @{ Rule = 'CP6'; Case = 'an item without a period'; En = @('Open the setup', 'Save.'); Tr = @('Ayarlari acin.', 'Kaydedin.') }
        @{ Rule = 'CP6'; Case = 'an item numbered 1.'; En = @('1. Open the setup.', 'Save.'); Tr = @('Ayarlari acin.', 'Kaydedin.') }
        @{ Rule = 'CP6'; Case = 'an item numbered 2)'; En = @('Open the setup.', 'Save.'); Tr = @('Ayarlari acin.', '2) Kaydedin.') }
        @{ Rule = 'CP7'; Case = 'three items in en and two in tr'; En = @('Open the setup.', 'Choose the profile.', 'Save.'); Tr = @('Ayarlari acin.', 'Kaydedin.') }
    ) {
        $root = New-GateRoot
        Edit-GateJson $root $script:stepsRow { param($d) Set-Field $d.steps 'en' $En; Set-Field $d.steps 'tr' $Tr }
        Assert-Finding (Invoke-Gate -Root $root) $Rule 'xmp_expo.json'
    }

    It 'allows <Field> with <Case>' -ForEach @(
        @{ Field = 'title'; Case = 'exactly 60 characters'; En = ('Turn off ' + ('a' * 51)); Tr = ('Kapat ' + ('a' * 54)) }
        @{ Field = 'why'; Case = 'exactly 240 characters and a hyphenated name'; En = ('Wi-Fi ' + ('a' * 114) + '. ' + ('b' * 117) + '.') }
        @{ Field = 'why'; Case = 'one sentence in both languages'; En = 'The fixture switch slows the game.'; Tr = 'Fikstur anahtari oyunu yavaslatir.' }
        @{ Field = 'riskNote'; Case = 'a quoted phrase, brackets and a question mark'; En = 'Is the switch (the "fixture" one; see BIOS/UEFI) on? It saves a little power.' }
        @{ Field = 'riskNote'; Case = 'a circumflex letter in tr'; Tr = "Anahtar acik oldugu h$([char]0x00E2)lde biraz guc tasarrufu saglar." }
    ) {
        $root = New-GateRoot -Overlay 'cp'
        Edit-GateJson $root $script:copyRow { param($d) Set-Copy $d $Field $En $Tr }
        Assert-Clean (Invoke-Gate -Root $root)
    }
}

Describe 'CP15 a tweak folder is in the closed category list' {
    BeforeAll {
        $script:cp15Content = [IO.File]::ReadAllText((Join-Path $script:fixtures 'cp15/tweaks/misc/unlisted.json'), $script:utf8)
    }

    It 'reports the committed fixture (tweaks/misc)' {
        Assert-Finding (Invoke-Gate -Root (New-GateRoot -Overlay 'cp15')) 'CP15' 'unlisted.json'
    }

    It 'reports tweaks/<Folder>' -ForEach @(
        @{ Folder = 'test' }
        @{ Folder = 'perf' }
        @{ Folder = 'system' }
        @{ Folder = 'gpu_hardware' }
        @{ Folder = 'game' }
        @{ Folder = 'game_' }
        @{ Folder = 'game_call_of_duty' }
        @{ Folder = 'games_mw4' }
        @{ Folder = 'bios' }
        @{ Folder = 'browsers' }
    ) {
        $root = New-GateRoot -Files @{ "tweaks/$Folder/unlisted.json" = $script:cp15Content }
        Assert-Finding (Invoke-Gate -Root $root) 'CP15' 'unlisted.json'
    }

    It 'allows tweaks/<Folder>' -ForEach @(
        foreach ($folder in 'power', 'graphics', 'display', 'audio', 'input', 'network', 'adapters', 'dns', 'storage', 'memory',
            'background', 'privacy', 'windows', 'firmware', 'conditions', 'cleanup', 'game_mw4', 'game_cs2') { @{ Folder = $folder } }
    ) {
        $root = New-GateRoot -Files @{ "tweaks/$Folder/unlisted.json" = $script:cp15Content }
        Assert-Clean (Invoke-Gate -Root $root)
    }

    It 'leaves a folder name that is not an id to ID1' {
        $root = New-GateRoot -Files @{ 'tweaks/My Folder/unlisted.json' = $script:cp15Content }
        Assert-Finding (Invoke-Gate -Root $root) 'ID1' 'unlisted.json'
    }

    It 'accepts the folder of every shipped row' {
        $result = Invoke-Gate -Root $script:repoRoot
        @($result.Findings | Where-Object { $_.Rule -eq 'CP15' }).Count | Should -Be 0 -Because $result.Text
    }
}

Describe 'CP16 every category has a display name in en and tr' {
    BeforeAll {
        $script:categoryNames = 'power', 'graphics', 'display', 'audio', 'input', 'network', 'adapters', 'dns', 'storage', 'memory',
        'background', 'privacy', 'windows', 'firmware', 'conditions', 'cleanup'
        function script:New-NameTable([string[]]$Without = @()) {
            $map = [ordered]@{ 'header.tagline' = 'x' }
            foreach ($name in $script:categoryNames) { if ($Without -cnotcontains $name) { $map["category.$name"] = "Name of $name" } }
            $map | ConvertTo-Json
        }
    }

    It 'is clean when both tables name every category' {
        $root = New-GateRoot -Files @{ 'runtime/strings/en.json' = (New-NameTable); 'runtime/strings/tr.json' = (New-NameTable) }
        Assert-Clean (Invoke-Gate -Root $root)
    }

    It 'reports <File> when it has no name for <Missing>' -ForEach @(
        @{ File = 'en.json'; Missing = 'adapters' }
        @{ File = 'tr.json'; Missing = 'power' }
    ) {
        $files = @{ 'runtime/strings/en.json' = (New-NameTable); 'runtime/strings/tr.json' = (New-NameTable) }
        $files["runtime/strings/$File"] = New-NameTable -Without $Missing
        $result = Invoke-Gate -Root (New-GateRoot -Files $files)
        Assert-Finding $result 'CP16' $File
        $result.Text | Should -Match "category\.$Missing"
    }

    It 'asks for the name of a game folder that holds a row' {
        $content = [IO.File]::ReadAllText((Join-Path $script:fixtures 'cp15/tweaks/misc/unlisted.json'), $script:utf8)
        $files = @{ 'runtime/strings/en.json' = (New-NameTable); 'runtime/strings/tr.json' = (New-NameTable); 'tweaks/game_mw4/unlisted.json' = $content }
        $result = Invoke-Gate -Root (New-GateRoot -Files $files)
        @($result.Findings | Where-Object { $_.Rule -eq 'CP16' }).Count | Should -Be 2 -Because $result.Text
        $result.Text | Should -Match 'category\.game_mw4'
    }

    It 'holds on the shipped tables' {
        $result = Invoke-Gate -Root $script:repoRoot
        @($result.Findings | Where-Object { $_.Rule -eq 'CP16' -or $_.Rule -eq 'CP15' }).Count | Should -Be 0 -Because $result.Text
    }
}

Describe 'AT1 no compiled or imported native code' {
    BeforeAll {
        $script:at1Row = 'tweaks/windows/type_definition.json'
        # Spelled in parts so this file never holds the words the rule looks for.
        $script:w = @{ Import = 'Dll' + 'Import'; Pinvoke = 'DefinePInvoke' + 'Method'; Calli = 'Emit' + 'Calli'; Dynamic = 'Dynamic' + 'Method' }
    }

    It 'reports the committed fixture (Add-Type -TypeDefinition in apply)' {
        Assert-Finding (Invoke-Gate -Root (New-GateRoot -Overlay 'at1')) 'AT1' 'type_definition.json'
    }

    It 'reports <Field> = <Command>' -ForEach @(
        @{ Field = 'apply'; Command = 'Add-Type -MemberDefinition $d -Name N -Namespace W' }
        @{ Field = 'apply'; Command = 'Add-Type $source' }
        @{ Field = 'apply'; Command = 'Add-Type -Path $file' }
        @{ Field = 'revert'; Command = 'add-type -typedef $source' }
        @{ Field = 'detect'; Command = "[string]('[' + 'IMPORT' + ']').Length" }
        @{ Field = 'apply'; Command = '$m = $type.PINVOKE($name)' }
        @{ Field = 'apply'; Command = '$il.CALLI($a)' }
        @{ Field = 'apply'; Command = '$m = New-Object Reflection.Emit.DYNAMIC($n)' }
    ) {
        $text = $Command.Replace('IMPORT', $script:w.Import).Replace('PINVOKE', $script:w.Pinvoke).Replace('CALLI', $script:w.Calli).Replace('DYNAMIC', $script:w.Dynamic)
        $root = New-GateRoot -Overlay 'at1'
        Edit-GateJson $root $script:at1Row { param($d) Set-Field $d 'apply' 'Set-ItemProperty -Path ''HKLM:\SOFTWARE\FpsTuneFixture'' -Name Value -Value 1'; Set-Field $d $Field $text }
        Assert-Finding (Invoke-Gate -Root $root) 'AT1' 'type_definition.json'
    }

    It 'allows loading an assembly that ships with Windows by name' {
        $root = New-GateRoot -Overlay 'at1'
        Edit-GateJson $root $script:at1Row { param($d) Set-Field $d 'apply' 'Add-Type -AssemblyName System.Windows.Forms; Set-ItemProperty -Path ''HKLM:\SOFTWARE\FpsTuneFixture'' -Name Value -Value 1' }
        Assert-Clean (Invoke-Gate -Root $root)
    }

    It 'reports runtime/<File> holding <Word>' -ForEach @(
        @{ File = 'Helper.ps1'; Word = 'Import' }
        @{ File = 'Helper.ps1'; Word = 'Pinvoke' }
        @{ File = 'Helper.ps1'; Word = 'Calli' }
        @{ File = 'tools/helper.ps1'; Word = 'Dynamic' }
        @{ File = 'Native.ps1'; Word = 'Import' }
    ) {
        $root = New-GateRoot -Files @{ "runtime/$File" = "function Get-Fixture { 'x' }`n# $($script:w[$Word])`n" }
        Assert-Finding (Invoke-Gate -Root $root) 'AT1' (Split-Path -Leaf $File)
    }

    It 'reports Add-Type with a type definition in a runtime file' {
        $root = New-GateRoot -Files @{ 'runtime/Helper.ps1' = "function Get-Fixture { Add-Type -TypeDefinition 'class X { }' }`n" }
        Assert-Finding (Invoke-Gate -Root $root) 'AT1' 'Helper.ps1'
    }

    It 'allows the in-memory call words in runtime/Native.ps1 only' {
        $root = New-GateRoot -Files @{ 'runtime/Native.ps1' = "function Get-Fixture { 'x' }`n# $($script:w.Calli) $($script:w.Dynamic)`n" }
        Assert-Clean (Invoke-Gate -Root $root)
    }

    It 'does not read the test folder' {
        $root = New-GateRoot -Files @{ 'runtime/tests/Some.Tests.ps1' = "# $($script:w.Import)`n" }
        Assert-Clean (Invoke-Gate -Root $root)
    }
}

Describe 'NX1 a native tool is called by its full System32 path' {
    BeforeAll {
        $script:nx1Row = 'tweaks/windows/bare_exe.json'
        $script:nx1Write = 'Set-ItemProperty -Path ''HKLM:\SOFTWARE\FpsTuneFixture'' -Name Value -Value 1'
    }

    It 'reports the committed fixture (powercfg.exe in apply)' {
        Assert-Finding (Invoke-Gate -Root (New-GateRoot -Overlay 'nx1')) 'NX1' 'bare_exe.json'
    }

    It 'reports <Field> = <Command>' -ForEach @(
        @{ Field = 'apply'; Command = 'powercfg /hibernate off' }
        @{ Field = 'apply'; Command = '& powercfg.exe /hibernate off' }
        @{ Field = 'apply'; Command = '& "powercfg.exe" /hibernate off' }
        @{ Field = 'apply'; Command = '& "$env:windir\system32\powercfg.exe" /hibernate off' }
        @{ Field = 'apply'; Command = '& "$env:SystemRoot\System32\..\powercfg.exe" /hibernate off' }
        @{ Field = 'apply'; Command = '& ''C:\Windows\System32\powercfg.exe'' /hibernate off' }
        @{ Field = 'apply'; Command = '$x = ''powercfg.exe''; & $x /hibernate off' }
        @{ Field = 'apply'; Command = '& $Target /hibernate off' }
        @{ Field = 'apply'; Command = 'Start-Process powercfg.exe -ArgumentList ''/hibernate off'' -Wait' }
        @{ Field = 'apply'; Command = 'Start-Process -FilePath $Target -Wait' }
        @{ Field = 'apply'; Command = '$t = Get-Command docker -ErrorAction Stop; & $t.Source system prune -f' }
        @{ Field = 'revert'; Command = 'bcdedit /deletevalue numproc' }
    ) {
        $root = New-GateRoot -Overlay 'nx1'
        Edit-GateJson $root $script:nx1Row { param($d) Set-Field $d 'apply' $script:nx1Write; Set-Field $d $Field $Command }
        Assert-Finding (Invoke-Gate -Root $root) 'NX1' 'bare_exe.json'
    }

    It 'allows apply = <Command>' -ForEach @(
        @{ Command = '& "$env:SystemRoot\System32\powercfg.exe" /hibernate off' }
        @{ Command = '$exe = "$env:SystemRoot\System32\powercfg.exe"; & $exe /hibernate off; if ($LASTEXITCODE -ne 0) { throw ''failed'' }' }
        @{ Command = 'Start-Process -FilePath "$env:SystemRoot\System32\powercfg.exe" -ArgumentList ''/hibernate off'' -Wait' }
        @{ Command = '& { Set-ItemProperty -Path ''HKLM:\SOFTWARE\FpsTuneFixture'' -Name Value -Value 1 }' }
    ) {
        $root = New-GateRoot -Overlay 'nx1'
        Edit-GateJson $root $script:nx1Row { param($d) Set-Field $d 'apply' $Command }
        Assert-Clean (Invoke-Gate -Root $root)
    }

    Context 'a cleanup row may call a tool it found with Get-Command' {
        BeforeAll {
            function script:Invoke-ToolCleanupGate([string]$Applicable, [string]$Apply) {
                $row = [ordered]@{
                    kind = 'cleanup'; title = @{ en = 'Remove unused container data'; tr = 'Kullanilmayan kapsayici verisini kaldir' }
                    why = @{ en = 'Fixture for a tool cleanup.'; tr = 'Arac temizligi icin fikstur.' }
                    risk = 'safe'; sources = @('https://docs.docker.com/reference/cli/docker/system/prune/'); gain = @('disk')
                    default = $false; group = 'containers'; detect = '-1'; apply = $Apply
                }
                if ($Applicable) { $row['applicable'] = $Applicable }
                Invoke-Gate -Root (New-GateRoot -Files @{ 'tweaks/cleanup/tool.json' = ($row | ConvertTo-Json -Depth 5) })
            }
        }

        It 'allows it when applicable looks the tool up too' {
            Assert-Clean (Invoke-ToolCleanupGate '[bool](Get-Command docker -ErrorAction SilentlyContinue)' '$t = Get-Command docker -ErrorAction Stop; & $t.Source system prune -f')
        }

        It 'reports it when the row has no applicable that looks the tool up' {
            Assert-Finding (Invoke-ToolCleanupGate '' '$t = Get-Command docker -ErrorAction Stop; & $t.Source system prune -f') 'NX1' 'tool.json'
            Assert-Finding (Invoke-ToolCleanupGate '$true' '$t = Get-Command docker -ErrorAction Stop; & $t.Source system prune -f') 'NX1' 'tool.json'
        }

        It 'still reports a bare tool name' {
            Assert-Finding (Invoke-ToolCleanupGate '[bool](Get-Command docker -ErrorAction SilentlyContinue)' 'docker system prune -f') 'NX1' 'tool.json'
        }
    }

    # The runtime's own scripts start a program too (run.ps1 starts the elevated
    # shell, U5r): by a path the script built, never by a name that the search
    # path or the current folder could answer with another file.
    Context 'a runtime script starts a program by a built path' {
        BeforeAll {
            function script:Invoke-StarterGate([string]$Call, [string]$Relative = 'runtime/Starter.ps1') {
                $text = "# Gate fixture: a runtime file that starts a program.`r`nfunction Start-FixtureShell {`r`n    `$shell = [Environment]::SystemDirectory + '\WindowsPowerShell\v1.0\powershell.exe'`r`n    $Call`r`n}`r`n"
                Invoke-Gate -Root (New-GateRoot -Files @{ $Relative = $text })
            }
        }

        It 'reports <Call>' -ForEach @(
            @{ Call = 'Start-Process -FilePath powershell -Verb RunAs -ArgumentList @(''-NoProfile'')' }
            @{ Call = 'Start-Process powershell.exe -Verb RunAs' }
            @{ Call = 'Start-Process -Verb RunAs -FilePath ''powershell.exe''' }
            @{ Call = 'Start-Process -FilePath "cmd.exe"' }
            @{ Call = 'saps powershell' }
            @{ Call = 'Start-Process -Verb RunAs' }
        ) {
            Assert-Finding (Invoke-StarterGate $Call) 'NX1' 'Starter.ps1'
        }

        It 'reports it in a doctor file too' {
            Assert-Finding (Invoke-StarterGate 'Start-Process -FilePath powershell' 'runtime/doctor/Starter.ps1') 'NX1' 'Starter.ps1'
        }

        It 'allows <Call>' -ForEach @(
            @{ Call = 'Start-Process -FilePath $shell -Verb RunAs -ArgumentList @(''-NoProfile'')' }
            @{ Call = 'Start-Process $shell' }
            @{ Call = 'Start-Process -FilePath "$env:SystemRoot\System32\powercfg.exe"' }
        ) {
            Assert-Clean (Invoke-StarterGate $Call)
        }

        It 'is clean on this repository''s run.ps1' {
            $text = [IO.File]::ReadAllText((Join-Path (Split-Path -Parent $PSScriptRoot) 'run.ps1'), $script:utf8)
            Assert-Clean (Invoke-Gate -Root (New-GateRoot -Files @{ 'runtime/run.ps1' = $text }))
        }
    }
}

Describe 'PU1 a row on the user''s own state is marked perUser' {
    BeforeAll { $script:pu1Row = 'tweaks/windows/unmarked_user.json' }

    It 'reports the committed fixture (HKCU in detect)' {
        Assert-Finding (Invoke-Gate -Root (New-GateRoot -Overlay 'pu1')) 'PU1' 'unmarked_user.json'
    }

    It 'reports <Field> = <Command>' -ForEach @(
        @{ Field = 'apply'; Command = 'Set-ItemProperty -Path ''hkcu:\Software\FpsTuneFixture'' -Name Value -Value 1' }
        @{ Field = 'revert'; Command = 'Remove-ItemProperty -Path ''Registry::HKEY_CURRENT_USER\Software\FpsTuneFixture'' -Name Value' }
        @{ Field = 'detect'; Command = '[string](Test-Path -LiteralPath (Join-Path $env:LOCALAPPDATA ''FpsTuneFixture''))' }
        @{ Field = 'detect'; Command = '[string](Test-Path -LiteralPath (Join-Path $env:APPDATA ''FpsTuneFixture''))' }
        @{ Field = 'detect'; Command = '[string](Test-Path -LiteralPath "$env:USERPROFILE\FpsTuneFixture")' }
        @{ Field = 'detect'; Command = '[string](Test-Path -LiteralPath "$HOME\FpsTuneFixture")' }
        @{ Field = 'detect'; Command = '[string](Test-Path -LiteralPath (Join-Path $env:TEMP ''FpsTuneFixture''))' }
        @{ Field = 'detect'; Command = '[string](Test-Path -LiteralPath ([Environment]::GetFolderPath(''MyDocuments'')))' }
        @{ Field = 'detect'; Command = '[string](Test-Path -LiteralPath (Join-Path @(Get-FpsSteamLibrary)[0] ''config''))' }
        @{ Field = 'apply'; Command = '$d = Get-FpsSteamAppDir -AppId ''730''; Set-ItemProperty -Path ''HKLM:\SOFTWARE\FpsTuneFixture'' -Name Value -Value $d' }
    ) {
        $root = New-GateRoot -Overlay 'pu1'
        Edit-GateJson $root $script:pu1Row {
            param($d)
            Set-Field $d 'detect' '[string](Get-ItemProperty -Path ''HKLM:\SOFTWARE\FpsTuneFixture'' -Name Value -ErrorAction Stop).Value'
            Set-Field $d $Field $Command
        }
        Assert-Finding (Invoke-Gate -Root $root) 'PU1' 'unmarked_user.json'
    }

    It 'reports perUser: false on such a row' {
        $root = New-GateRoot -Overlay 'pu1'
        Edit-GateJson $root $script:pu1Row { param($d) Set-Field $d 'perUser' $false }
        Assert-Finding (Invoke-Gate -Root $root) 'PU1' 'unmarked_user.json'
    }

    It 'is clean once the row says perUser: true' {
        $root = New-GateRoot -Overlay 'pu1'
        Edit-GateJson $root $script:pu1Row { param($d) Set-Field $d 'perUser' $true }
        Assert-Clean (Invoke-Gate -Root $root)
    }

    It 'leaves applicable alone: looking for an installed app is not the user''s setting' {
        $root = New-GateRoot -Overlay 'pu1'
        Edit-GateJson $root $script:pu1Row {
            param($d)
            Set-Field $d 'detect' '[string](Get-ItemProperty -Path ''HKLM:\SOFTWARE\FpsTuneFixture'' -Name Value -ErrorAction Stop).Value'
            Set-Field $d 'applicable' '[bool](Test-Path -LiteralPath ''HKCU:\Software\FpsTuneFixture'')'
        }
        Assert-Clean (Invoke-Gate -Root $root)
    }
}

Describe 'IN1 instances are keyed by a stable id (C5)' {
    BeforeAll { $script:in1Row = 'tweaks/adapters/by_guid.json' }

    It 'reports the committed fixture (an adapter keyed by InterfaceGuid)' {
        Assert-Finding (Invoke-Gate -Root (New-GateRoot -Overlay 'in1')) 'IN1' 'by_guid.json'
    }

    It 'reports an adapter row with instances = <Command>' -ForEach @(
        @{ Command = 'Get-NetAdapter -Physical | ForEach-Object { [pscustomobject]@{ id = $_.Name; label = $_.Name } }' }
        @{ Command = 'Get-NetAdapter -Physical | ForEach-Object { [pscustomobject]@{ id = [string]$_.ifIndex; label = $_.Name } }' }
        @{ Command = 'Get-NetAdapter -Physical | ForEach-Object { @{ id = $_.InterfaceIndex; label = $_.Name } }' }
        @{ Command = 'Get-NetAdapter -Physical | Select-Object @{ n = ''id''; e = { $_.DeviceID } }, @{ n = ''label''; e = { $_.Name } }' }
    ) {
        $root = New-GateRoot -Overlay 'in1'
        Edit-GateJson $root $script:in1Row { param($d) Set-Field $d 'instances' $Command }
        Assert-Finding (Invoke-Gate -Root $root) 'IN1' 'by_guid.json'
    }

    It 'is clean when the adapter is keyed by its PnP device id' {
        $root = New-GateRoot -Overlay 'in1'
        Edit-GateJson $root $script:in1Row { param($d) Set-Field $d 'instances' 'Get-NetAdapter -Physical -ErrorAction Stop | ForEach-Object { [pscustomobject]@{ id = $_.PnPDeviceID; label = $_.Name } }' }
        Assert-Clean (Invoke-Gate -Root $root)
    }

    It 'reports an order-dependent id in any category (<Member>)' -ForEach @(
        @{ Member = 'Index' }, @{ Member = 'Number' }, @{ Member = 'DiskNumber' }, @{ Member = 'ifIndex' }, @{ Member = 'InterfaceIndex' }
    ) {
        $root = New-GateRoot -Overlay 'pu1' -Remove @('tweaks/windows/unmarked_user.json') -Files @{
            'tweaks/storage/by_number.json' = [IO.File]::ReadAllText((Join-Path $script:fixtures 'in1/tweaks/adapters/by_guid.json'), $script:utf8)
        }
        Edit-GateJson $root 'tweaks/storage/by_number.json' { param($d) Set-Field $d 'instances' "Get-Disk | ForEach-Object { [pscustomobject]@{ id = `$_.$Member; label = `$_.Model } }" }
        Assert-Finding (Invoke-Gate -Root $root) 'IN1' 'by_number.json'
    }

    It 'allows a stable id outside the adapter folder' {
        $root = New-GateRoot -Files @{ 'tweaks/storage/by_number.json' = [IO.File]::ReadAllText((Join-Path $script:fixtures 'in1/tweaks/adapters/by_guid.json'), $script:utf8) }
        Edit-GateJson $root 'tweaks/storage/by_number.json' { param($d) Set-Field $d 'instances' 'Get-PhysicalDisk | ForEach-Object { [pscustomobject]@{ id = $_.UniqueId; label = $_.Model } }' }
        Assert-Clean (Invoke-Gate -Root $root)
    }
}

Describe 'CL1 a cleanup deletes what it measured and claims no size' {
    BeforeAll {
        $script:cl1List = '$files = @(Get-ChildItem -LiteralPath (Join-Path $env:SystemRoot ''Temp'') -File -Recurse -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -lt (Get-Date).AddHours(-24) })'
        function script:Invoke-Cl1([string]$Leaf, [scriptblock]$Edit) {
            $root = New-GateRoot -Overlay 'cl1_ok'
            Edit-GateJson $root "tweaks/cleanup/$Leaf" $Edit
            Invoke-Gate -Root $root
        }
    }

    It 'is clean on a file-list row and on a tool row' {
        Assert-Clean (Invoke-Gate -Root (New-GateRoot -Overlay 'cl1_ok'))
    }

    It 'reports the committed fixture <File> (<Class>)' -ForEach @(
        @{ File = 'other_list.json'; Class = 'file list: apply lists other files than detect measured' }
        @{ File = 'tool_size.json'; Class = 'tool: detect states a size the tool did not report' }
    ) {
        $other = @('other_list.json', 'tool_size.json') | Where-Object { $_ -ne $File } | ForEach-Object { "tweaks/cleanup/$_" }
        Assert-Finding (Invoke-Gate -Root (New-GateRoot -Overlay 'cl1' -Remove $other)) 'CL1' $File
    }

    It 'file list: reports apply = <Apply>' -ForEach @(
        @{ Apply = 'Get-ChildItem -LiteralPath (Join-Path $env:SystemRoot ''Temp'') -File -Recurse | Remove-Item -Force' }
        @{ Apply = 'LIST; $files | Where-Object { $_.Length -gt 0 } | Remove-Item -Force' }
        @{ Apply = 'LIST; $files | Remove-Item -Force; Remove-Item -LiteralPath (Join-Path $env:SystemRoot ''Temp\more'') -Recurse -Force' }
        @{ Apply = 'LIST; foreach ($f in $files) { $f.Delete() }' }
        @{ Apply = 'LIST; $files | Remove-Item -Force; Write-Host ''done''' }
    ) {
        $text = $Apply.Replace('LIST', $script:cl1List)
        Assert-Finding (Invoke-Cl1 'file_list.json' { param($d) Set-Field $d 'apply' $text }) 'CL1' 'file_list.json'
    }

    It 'file list: reports detect = <Detect>' -ForEach @(
        @{ Detect = '[long](Get-ChildItem -LiteralPath (Join-Path $env:SystemRoot ''Temp'') -File -Recurse | Measure-Object -Property Length -Sum).Sum' }
        @{ Detect = 'LIST; 1048576' }
    ) {
        $text = $Detect.Replace('LIST', $script:cl1List)
        Assert-Finding (Invoke-Cl1 'file_list.json' { param($d) Set-Field $d 'detect' $text }) 'CL1' 'file_list.json'
    }

    It 'tool: reports detect = <Detect>' -ForEach @(
        @{ Detect = '1048576' }
        @{ Detect = '[long](Get-Item -LiteralPath (Join-Path $env:SystemRoot ''Temp\cache.bin'')).Length' }
        @{ Detect = '$s = (Get-ChildItem -LiteralPath (Join-Path $env:SystemRoot ''Temp'') | Measure-Object -Property Length -Sum).Sum; if ($s) { -1 } else { 0 }' }
    ) {
        Assert-Finding (Invoke-Cl1 'tool.json' { param($d) Set-Field $d 'detect' $Detect }) 'CL1' 'tool.json'
    }

    It 'tool: allows a detect that says nothing to do (0) or size unknown (-1)' {
        Assert-Clean (Invoke-Cl1 'tool.json' { param($d) Set-Field $d 'detect' 'if (Test-Path -LiteralPath (Join-Path $env:SystemRoot ''SoftwareDistribution\Download'')) { -1 } else { 0 }' })
    }

    It 'reports a size in the copy (<Field>.<Lang>)' -ForEach @(
        @{ Field = 'title'; Lang = 'en'; Text = 'Remove up to 4 GB of temporary files' }
        @{ Field = 'why'; Lang = 'tr'; Text = 'Bu dosyalar 500 MB yer kaplar.' }
    ) {
        $result = Invoke-Cl1 'file_list.json' { param($d) Set-Field $d.$Field $Lang $Text }
        Assert-Finding $result 'CL1' 'file_list.json'
    }

    It 'leaves rows that are not a cleanup alone' {
        $result = Invoke-Gate -Root (New-GateRoot)
        @($result.Findings | Where-Object { $_.Rule -eq 'CL1' }).Count | Should -Be 0 -Because $result.Text
    }
}

Describe 'gate.ps1 command line' {
    It 'exits 0 and prints only the row count on the clean catalogue' {
        $result = Invoke-GateProcess -Root (New-GateRoot)
        $result.ExitCode | Should -Be 0 -Because $result.Text
        $result.Text | Should -BeExactly 'rows: 5'
    }

    It 'exits 1 and prints exactly the lines the rules return' {
        $root = New-GateRoot -Overlay 'c8' -Files @{
            'tweaks/power/CpuBoost.json' = [IO.File]::ReadAllText((Join-Path $script:fixtures 'id1/tweaks/power/CpuBoost.json'), $script:utf8)
        }
        $expected = @((Invoke-GateRules -Root $root).Findings)
        $expected.Count | Should -Be 2
        $result = Invoke-GateProcess -Root $root
        $result.ExitCode | Should -Be 1 -Because $result.Text
        $result.Text | Should -BeExactly (@($expected + 'rows: 7') -join [Environment]::NewLine)
    }

    It 'exits 1 with an LD1 line when the root folder does not exist' {
        $missing = Join-Path $TestDrive 'no-such-root'
        $result = Invoke-GateProcess -Root $missing
        $result.ExitCode | Should -Be 1 -Because $result.Text
        $result.Text | Should -BeExactly "LD1 ${missing}: root folder not found$([Environment]::NewLine)rows: 0"
    }

    It 'takes the repository root when -Root is not given' {
        $rules = Invoke-GateRules -Root $script:repoRoot
        $expected = @($rules.Findings)
        $result = Invoke-GateProcess
        $result.Text | Should -BeExactly (@($expected + "rows: $($rules.Rows)") -join [Environment]::NewLine)
        $result.ExitCode | Should -Be ([int]($expected.Count -gt 0))
    }
}
