# Gate rules for language and edition independence: LN6, LN7, LN8 and ED1 of
# runtime/GateRules.ps1, and the gateNote field a row answers LN6 or ED1 with.
# The owner's rule: every tweak works without error on every Windows 11
# language and edition.
#
# Same method as Gates.Tests.ps1: each case copies fixtures/gate/clean to
# TestDrive, lays one overlay folder (fixtures/gate/<rule>) on top, and calls
# Invoke-GateRules in this process. A red case differs from the green
# catalogue by its one violation only.
BeforeDiscovery {
    $script:noPwsh = -not (Get-Command pwsh -ErrorAction SilentlyContinue)
}

BeforeAll {
    $script:fixtures = Join-Path $PSScriptRoot 'fixtures/gate'
    $script:schemaPath = Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'schema/tweak.schema.json'
    $script:utf8 = New-Object Text.UTF8Encoding($false)
    $script:reason = 'No numeric value is documented for it.'

    . (Join-Path (Split-Path -Parent $PSScriptRoot) 'Catalogue.ps1')
    . (Join-Path (Split-Path -Parent $PSScriptRoot) 'GateRules.ps1')

    function script:Copy-Tree([string]$From, [string]$To) {
        $fromFull = (Resolve-Path -LiteralPath $From).ProviderPath.TrimEnd('\', '/')
        foreach ($file in Get-ChildItem -LiteralPath $fromFull -Recurse -File) {
            $destination = Join-Path $To $file.FullName.Substring($fromFull.Length + 1)
            $folder = Split-Path -Parent $destination
            if (-not (Test-Path -LiteralPath $folder)) { New-Item -ItemType Directory -Path $folder -Force | Out-Null }
            Copy-Item -LiteralPath $file.FullName -Destination $destination -Force
        }
    }

    function script:New-GateRoot([string]$Overlay) {
        $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $root | Out-Null
        Copy-Tree -From (Join-Path $script:fixtures 'clean') -To $root
        if ($Overlay) { Copy-Tree -From (Join-Path $script:fixtures $Overlay) -To $root }
        $root
    }

    function script:Set-Field($Object, [string]$Name, $Value) {
        $Object | Add-Member -NotePropertyName $Name -NotePropertyValue $Value -Force
    }

    # Parse one tweak file of a root, let $Edit change it, write it back.
    function script:Edit-GateJson([string]$Root, [string]$Relative, [scriptblock]$Edit) {
        $path = Join-Path $Root $Relative
        $data = [IO.File]::ReadAllText($path, $script:utf8) | ConvertFrom-Json
        & $Edit $data
        [IO.File]::WriteAllText($path, ($data | ConvertTo-Json -Depth 20), $script:utf8)
    }

    # The overlay row with one field replaced ('target.command' sets target).
    function script:New-EditedRoot([string]$Overlay, [string]$Relative, [string]$Field, $Value) {
        $root = New-GateRoot $Overlay
        Edit-GateJson $root $Relative {
            param($d)
            if ($Field -ceq 'target.command') { Set-Field $d 'target' ([pscustomobject]@{ command = $Value }) }
            elseif ($Field) { Set-Field $d $Field $Value }
        }
        $root
    }

    function script:Invoke-Gate([string]$Root) {
        @((Invoke-GateRules -Root $Root).Findings | ForEach-Object {
                if ($_ -cmatch '^(?<rule>[A-Z]+[0-9]+) (?<file>.+?): (?<reason>\S.*)$') {
                    [pscustomobject]@{ Rule = $Matches.rule; Leaf = (Split-Path -Leaf $Matches.file); Line = $_ }
                }
            })
    }

    # Red: the rule names the expected file, and no other rule fires.
    function script:Assert-Finding($Findings, [string]$Rule, [string]$Leaf) {
        $text = @($Findings | ForEach-Object { $_.Line }) -join [Environment]::NewLine
        @($Findings | Where-Object { $_.Rule -ceq $Rule -and $_.Leaf -ceq $Leaf }).Count | Should -BeGreaterThan 0 -Because "a '${Rule} ${Leaf}: <reason>' line is expected in:`n$text"
        @($Findings | Where-Object { $_.Rule -cne $Rule }).Count | Should -Be 0 -Because "the fixture breaks $Rule only:`n$text"
    }

    # No finding at all ($null is what an empty list arrives as).
    function script:Assert-Clean($Findings) {
        $lines = @($Findings | Where-Object { $null -ne $_ } | ForEach-Object { $_.Line })
        $lines.Count | Should -Be 0 -Because ($lines -join [Environment]::NewLine)
    }

    # Test-Json (PowerShell 7 only) in a child pwsh, as in Schema.Tests.ps1.
    function script:Test-RowSchema($Row) {
        $path = Join-Path $TestDrive ([guid]::NewGuid().ToString('N') + '.json')
        [IO.File]::WriteAllText($path, ($Row | ConvertTo-Json -Depth 20), $script:utf8)
        $env:FPSTUNE_SCHEMA_JSON = $path
        $env:FPSTUNE_SCHEMA_FILE = $script:schemaPath
        try {
            $command = 'Test-Json -Path $env:FPSTUNE_SCHEMA_JSON -SchemaFile $env:FPSTUNE_SCHEMA_FILE -ErrorAction SilentlyContinue'
            $lines = @(& pwsh -NoProfile -NonInteractive -Command $command 2>&1 | ForEach-Object { "$_" })
        }
        finally { Remove-Item Env:\FPSTUNE_SCHEMA_JSON, Env:\FPSTUNE_SCHEMA_FILE -ErrorAction SilentlyContinue }
        $lines -ccontains 'True'
    }

    $script:registryRead = '(Get-ItemProperty -Path ''HKLM:\SOFTWARE\FpsTuneFixture'' -Name Value -ErrorAction Stop).Value'
}

Describe 'LN6 a read field compares no enum or display text' {
    BeforeAll { $script:ln6Row = 'tweaks/windows/enum_text.json' }

    It 'reports the committed fixture (CongestionProvider -ceq a word in detect)' {
        Assert-Finding (Invoke-Gate (New-GateRoot 'ln6')) 'LN6' 'enum_text.json'
    }

    It 'reports <Field> = <Command>' -ForEach @(
        @{ Field = 'detect'; Command = '[string]((Get-PhysicalDisk | Select-Object -First 1).MediaType -ceq ''SSD'')' }
        @{ Field = 'detect'; Command = '[string]((Get-PhysicalDisk | Select-Object -First 1).MediaType -eq ''SSD'')' }
        @{ Field = 'detect'; Command = '[string]((Get-PhysicalDisk | Select-Object -First 1).MediaType -cne "Unspecified")' }
        @{ Field = 'detect'; Command = '[string](@(''SSD'', ''Unspecified'') -ccontains [string](Get-PhysicalDisk | Select-Object -First 1).MediaType)' }
        @{ Field = 'detect'; Command = '[string]((Get-PhysicalDisk | Select-Object -First 1).MediaType -cin ''SSD'', ''Unspecified'')' }
        @{ Field = 'detect'; Command = '[string]((Get-PhysicalDisk | Select-Object -First 1).MediaType.Trim() -cmatch ''^SSD$'')' }
        @{ Field = 'detect'; Command = '[string]((Get-Volume | Select-Object -First 1).DriveType -clike ''Fix*'')' }
        @{ Field = 'detect'; Command = '[string]@(Get-Volume | Where-Object { $_.DriveType -ceq ''Fixed'' }).Count' }
        @{ Field = 'detect'; Command = '[string]@(Get-Volume | Where-Object DriveType -eq ''Fixed'').Count' }
        @{ Field = 'detect'; Command = '$d = @(Get-PhysicalDisk); switch ($d[0].MediaType) { ''SSD'' { ''1'' } default { ''0'' } }' }
        @{ Field = 'detect'; Command = '$m = Get-ProcessMitigation -System; [string]@(@($m.DEP.Enable, $m.CFG.Enable) | Where-Object { [string]$_ -ceq ''OFF'' }).Count' }
        @{ Field = 'detect'; Command = '[string]((Get-NetAdapter -Physical | Select-Object -First 1).Name -ceq ''Ethernet'')' }
        @{ Field = 'applicable'; Command = '(Get-NetTCPSetting -SettingName Internet).AutoTuningLevelLocal -cne ''Disabled''' }
        @{ Field = 'instances'; Command = 'Get-PhysicalDisk | Where-Object { $_.MediaType -ceq ''SSD'' } | ForEach-Object { [pscustomobject]@{ id = $_.UniqueId; label = $_.UniqueId } }' }
        @{ Field = 'target.command'; Command = 'if ((Get-NetOffloadGlobalSetting).ReceiveSideScaling -ceq ''Enabled'') { ''1'' } else { ''0'' }' }
    ) {
        $root = New-GateRoot 'ln6'
        Edit-GateJson $root $script:ln6Row {
            param($d)
            Set-Field $d 'detect' ('[string]' + $script:registryRead)
            if ($Field -ceq 'target.command') { Set-Field $d 'target' ([pscustomobject]@{ command = $Command }) }
            else { Set-Field $d $Field $Command }
        }
        Assert-Finding (Invoke-Gate $root) 'LN6' 'enum_text.json'
    }

    It 'allows <Field> = <Command>' -ForEach @(
        @{ Field = 'detect'; Command = '[string]([int](Get-CimInstance -Namespace ''root\Microsoft\Windows\Storage'' -ClassName MSFT_PhysicalDisk | Select-Object -First 1).MediaType -eq 4)' }
        @{ Field = 'detect'; Command = '[string]([int](Get-PhysicalDisk | Select-Object -First 1).MediaType -ceq ''4'')' }
        @{ Field = 'detect'; Command = '[string]((Get-PhysicalDisk | Select-Object -First 1).MediaType -eq 4)' }
        @{ Field = 'detect'; Command = '[string]((Get-PhysicalDisk | Select-Object -First 1).MediaType -cmatch ''^\d+$'')' }
        @{ Field = 'detect'; Command = '$e = (Get-ItemProperty -Path ''HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'' -ErrorAction Stop); [string]($e.EditionID -clike ''Core*'')' }
        @{ Field = 'detect'; Command = '[string]@(Get-NetAdapterAdvancedProperty -AllProperties | Where-Object { $_.RegistryKeyword -ceq ''*EEE'' }).Count' }
        @{ Field = 'detect'; Command = '[string]@(Get-NetAdapterAdvancedProperty -AllProperties | Where-Object RegistryKeyword -eq ''*EEE'').Count' }
        @{ Field = 'detect'; Command = '[string]@(Get-Service | Where-Object { $_.Name -ceq ''SysMain'' }).Count' }
        @{ Field = 'detect'; Command = '[string]@(Get-ChildItem -LiteralPath $env:SystemRoot -File | Where-Object { $_.Extension -ceq ''.dmp'' }).Count' }
        @{ Field = 'detect'; Command = '[string](' + '(Get-ItemProperty -Path ''HKLM:\SOFTWARE\FpsTuneFixture'' -Name Value -ErrorAction Stop).Value' + ' -ceq ''on'')' }
        @{ Field = 'detect'; Command = '[string]($Instance -ceq ''one'')' }
        @{ Field = 'apply'; Command = 'if ((Get-PhysicalDisk | Select-Object -First 1).MediaType -ceq ''SSD'') { Set-ItemProperty -Path ''HKLM:\SOFTWARE\FpsTuneFixture'' -Name Value -Value $Target }' }
    ) {
        $root = New-GateRoot 'ln6'
        Edit-GateJson $root $script:ln6Row {
            param($d)
            Set-Field $d 'detect' ('[string]' + $script:registryRead)
            Set-Field $d $Field $Command
        }
        Assert-Clean (Invoke-Gate $root)
    }

    It 'leaves a human-text property to LN2' {
        $root = New-EditedRoot 'ln6' $script:ln6Row 'detect' '[string]((Get-NetAdapter -Physical | Select-Object -First 1).InterfaceDescription -ceq ''Fixture'')'
        Assert-Finding (Invoke-Gate $root) 'LN2' 'enum_text.json'
    }

    It 'is clean once the row gives its reason in gateNote.LN6' {
        $root = New-EditedRoot 'ln6' $script:ln6Row 'gateNote' ([pscustomobject]@{ LN6 = $script:reason })
        Assert-Clean (Invoke-Gate $root)
    }

    It 'reports a gateNote.LN6 that is <Case>' -ForEach @(
        @{ Case = 'too short to be a reason'; Note = 'no number' }
        @{ Case = 'blank'; Note = '                         ' }
        @{ Case = 'not text'; Note = $true }
    ) {
        $root = New-EditedRoot 'ln6' $script:ln6Row 'gateNote' ([pscustomobject]@{ LN6 = $Note })
        Assert-Finding (Invoke-Gate $root) 'LN6' 'enum_text.json'
    }

    It 'reports a gateNote.LN6 on a row that compares no enum text' {
        $root = New-GateRoot 'ln6'
        Edit-GateJson $root $script:ln6Row {
            param($d)
            Set-Field $d 'detect' ('[string]' + $script:registryRead)
            Set-Field $d 'gateNote' ([pscustomobject]@{ LN6 = $script:reason })
        }
        Assert-Finding (Invoke-Gate $root) 'LN6' 'enum_text.json'
    }
}

Describe 'LN7 an adapter name reaches -Name only escaped' {
    BeforeAll {
        $script:ln7Row = 'tweaks/adapters/wild_name.json'
        $script:ln7Find = '$a = Get-NetAdapter -Physical | Where-Object { $_.PnPDeviceID -ceq $Instance }; '
    }

    It 'reports the committed fixture (-Name $a.Name in detect)' {
        Assert-Finding (Invoke-Gate (New-GateRoot 'ln7')) 'LN7' 'wild_name.json'
    }

    It 'reports <Field> = ... <Command>' -ForEach @(
        @{ Field = 'detect'; Command = '[string][int](Get-NetAdapterAdvancedProperty -Name $a.Name -RegistryKeyword ''*EEE'' -ErrorAction Stop).RegistryValue[0]' }
        @{ Field = 'detect'; Command = '[string][int](Get-NetAdapterRss -Name:$a.Name -ErrorAction Stop).NumberOfReceiveQueues' }
        @{ Field = 'detect'; Command = '[string][int](Get-NetAdapterRss -name ($a.Name) -ErrorAction Stop).NumberOfReceiveQueues' }
        @{ Field = 'detect'; Command = '[string][int](Get-NetAdapterRss -Name "$($a.Name)" -ErrorAction Stop).NumberOfReceiveQueues' }
        @{ Field = 'detect'; Command = '[string][int](Get-NetAdapterRss -Name ([string]$a.Name).Trim() -ErrorAction Stop).NumberOfReceiveQueues' }
        @{ Field = 'apply'; Command = 'Set-NetAdapterRss -Name $a.Name -NumberOfReceiveQueues ([int]$Target)' }
        @{ Field = 'apply'; Command = 'Disable-NetAdapter -Name $a.Name -Confirm:$false' }
        @{ Field = 'revert'; Command = 'Reset-NetAdapterAdvancedProperty -Name $a.Name -RegistryKeyword ''*NumRssQueues''' }
    ) {
        $root = New-GateRoot 'ln7'
        Edit-GateJson $root $script:ln7Row {
            param($d)
            Set-Field $d 'detect' ($script:ln7Find + '[string][int](Get-NetAdapterRss -Name ([WildcardPattern]::Escape($a.Name)) -ErrorAction Stop).NumberOfReceiveQueues')
            Set-Field $d $Field ($script:ln7Find + $Command)
        }
        Assert-Finding (Invoke-Gate $root) 'LN7' 'wild_name.json'
    }

    It 'allows detect = ... <Command>' -ForEach @(
        @{ Command = '[string][int](Get-NetAdapterRss -Name ([WildcardPattern]::Escape($a.Name)) -ErrorAction Stop).NumberOfReceiveQueues' }
        @{ Command = '[string][int](Get-NetAdapterRss -Name ([System.Management.Automation.WildcardPattern]::Escape([string]$a.Name)) -ErrorAction Stop).NumberOfReceiveQueues' }
        @{ Command = '[string][int](Get-NetAdapterRss -InterfaceDescription $a.InterfaceDescription -ErrorAction Stop).NumberOfReceiveQueues' }
        @{ Command = '[string]@(Get-Service -Name $a.Name -ErrorAction SilentlyContinue).Count' }
    ) {
        $root = New-EditedRoot 'ln7' $script:ln7Row 'detect' ($script:ln7Find + $Command)
        Assert-Clean (Invoke-Gate $root)
    }
}

Describe 'ED1 a machine policy row answers for the edition' {
    BeforeAll {
        $script:ed1Row = 'tweaks/windows/policy_row.json'
        $script:ed1Edition = '[string](Get-ItemProperty -Path ''HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'' -ErrorAction Stop).EditionID -cnotmatch ''^Core'''
    }

    It 'reports the committed fixture (a policy write and no applicable)' {
        Assert-Finding (Invoke-Gate (New-GateRoot 'ed1')) 'ED1' 'policy_row.json'
    }

    It 'reports apply = <Command>' -ForEach @(
        @{ Command = 'Set-ItemProperty -Path ''hklm:\software\policies\FpsTuneFixture'' -Name Value -Value $Target' }
        @{ Command = 'Set-ItemProperty -Path ''Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows\FpsTuneFixture'' -Name Value -Value $Target' }
        @{ Command = '& "$env:SystemRoot\System32\reg.exe" add ''HKLM\SOFTWARE\Policies\FpsTuneFixture'' /v Value /t REG_DWORD /d 1 /f | Out-Null' }
        @{ Command = 'Remove-ItemProperty -Path ''HKLM:\SOFTWARE\Policies\FpsTuneFixture'' -Name Value -ErrorAction Stop' }
    ) {
        $root = New-EditedRoot 'ed1' $script:ed1Row 'apply' $Command
        Assert-Finding (Invoke-Gate $root) 'ED1' 'policy_row.json'
    }

    It 'reports an applicable that does not read the edition' {
        $root = New-EditedRoot 'ed1' $script:ed1Row 'applicable' '[bool](Test-Path -LiteralPath ''HKLM:\SOFTWARE\FpsTuneFixture'')'
        Assert-Finding (Invoke-Gate $root) 'ED1' 'policy_row.json'
    }

    It 'is clean once applicable reads EditionID' {
        $root = New-EditedRoot 'ed1' $script:ed1Row 'applicable' $script:ed1Edition
        Assert-Clean (Invoke-Gate $root)
    }

    It 'is clean once the row says in gateNote.ED1 why the policy works on Home' {
        $root = New-EditedRoot 'ed1' $script:ed1Row 'gateNote' ([pscustomobject]@{ ED1 = 'The app reads this key itself on every edition.' })
        Assert-Clean (Invoke-Gate $root)
    }

    It 'reports a gateNote.ED1 with no reason' {
        $root = New-EditedRoot 'ed1' $script:ed1Row 'gateNote' ([pscustomobject]@{ ED1 = 'works' })
        Assert-Finding (Invoke-Gate $root) 'ED1' 'policy_row.json'
    }

    It 'reports a gateNote.ED1 on a row that <Case>' -ForEach @(
        @{ Case = 'already reads the edition'; Field = 'applicable'; Value = '[string](Get-ItemProperty -Path ''HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'' -ErrorAction Stop).EditionID -cnotmatch ''^Core''' }
        @{ Case = 'writes no policy'; Field = 'apply'; Value = 'Set-ItemProperty -Path ''HKLM:\SOFTWARE\FpsTuneFixture'' -Name Value -Value $Target' }
    ) {
        $root = New-GateRoot 'ed1'
        Edit-GateJson $root $script:ed1Row {
            param($d)
            Set-Field $d $Field $Value
            Set-Field $d 'gateNote' ([pscustomobject]@{ ED1 = 'The app reads this key itself on every edition.' })
        }
        Assert-Finding (Invoke-Gate $root) 'ED1' 'policy_row.json'
    }

    It 'leaves a write outside the policy branch alone' {
        $root = New-EditedRoot 'ed1' $script:ed1Row 'apply' 'Set-ItemProperty -Path ''HKLM:\SOFTWARE\FpsTuneFixture\Policies'' -Name Value -Value $Target'
        Assert-Clean (Invoke-Gate $root)
    }
}

Describe 'LN8 no command formats or parses by the thread culture' {
    BeforeAll { $script:ln8Row = 'tweaks/windows/culture_call.json' }

    It 'reports the committed fixture (-f in detect)' {
        Assert-Finding (Invoke-Gate (New-GateRoot 'ln8')) 'LN8' 'culture_call.json'
    }

    It 'reports <Field> = <Command>' -ForEach @(
        @{ Field = 'detect'; Command = '([double]' + '(Get-ItemProperty -Path ''HKLM:\SOFTWARE\FpsTuneFixture'' -Name Value -ErrorAction Stop).Value' + ').ToString()' }
        @{ Field = 'detect'; Command = '(Get-Date).ToString()' }
        @{ Field = 'detect'; Command = '$v = 1.5; $v.ToString()' }
        @{ Field = 'detect'; Command = 'Get-Date -Format ''yyyy-MM-dd''' }
        @{ Field = 'detect'; Command = 'Get-Date -UFormat ''%Y''' }
        @{ Field = 'detect'; Command = '[string]([datetime]''2026-01-02'').Year' }
        @{ Field = 'detect'; Command = '$t = [string]' + '(Get-ItemProperty -Path ''HKLM:\SOFTWARE\FpsTuneFixture'' -Name Value -ErrorAction Stop).Value' + '; [string]([DateTime]$t).Year' }
        @{ Field = 'detect'; Command = '[string](''2026-01-02'' -as [datetime]).Year' }
        @{ Field = 'detect'; Command = '([string]' + '(Get-ItemProperty -Path ''HKLM:\SOFTWARE\FpsTuneFixture'' -Name Value -ErrorAction Stop).Value' + ').ToLower()' }
        @{ Field = 'detect'; Command = '([string]' + '(Get-ItemProperty -Path ''HKLM:\SOFTWARE\FpsTuneFixture'' -Name Value -ErrorAction Stop).Value' + ').ToUpper()' }
        @{ Field = 'detect'; Command = '[string][int]::Parse(''1'')' }
        @{ Field = 'detect'; Command = '$n = 0; [string][int]::TryParse(''1'', [ref]$n)' }
        @{ Field = 'detect'; Command = '[string][double]::Parse(''1.5'')' }
        @{ Field = 'detect'; Command = '[string][decimal]::Parse(''1.5'')' }
        @{ Field = 'detect'; Command = '[string][datetime]::Parse(''2026-01-02'').Year' }
        @{ Field = 'detect'; Command = '[string][DateTime]::ParseExact(''2026'', ''yyyy'', $null).Year' }
        @{ Field = 'detect'; Command = '[string][Convert]::ToDouble(''1.5'')' }
        @{ Field = 'detect'; Command = '[string][System.Convert]::ToDecimal(''1.5'')' }
        @{ Field = 'detect'; Command = '[string][Convert]::ToDateTime(''2026-01-02'').Year' }
        @{ Field = 'detect'; Command = '[Convert]::ToString(1.5)' }
        @{ Field = 'applicable'; Command = '[bool](''{0:N1}'' -f 1.5)' }
        @{ Field = 'instances'; Command = '1, 2 | ForEach-Object { [pscustomobject]@{ id = $_.ToString(); label = ''x'' } }' }
        @{ Field = 'target.command'; Command = '(1.5).ToString()' }
        @{ Field = 'apply'; Command = 'Set-ItemProperty -Path ''HKLM:\SOFTWARE\FpsTuneFixture'' -Name Value -Value (''{0}'' -f $Target)' }
        @{ Field = 'revert'; Command = 'Set-ItemProperty -Path ''HKLM:\SOFTWARE\FpsTuneFixture'' -Name Value -Value ([int]::Parse(''0''))' }
    ) {
        $root = New-GateRoot 'ln8'
        Edit-GateJson $root $script:ln8Row {
            param($d)
            Set-Field $d 'detect' ('[string]' + $script:registryRead)
            if ($Field -ceq 'target.command') { Set-Field $d 'target' ([pscustomobject]@{ command = $Command }) }
            else { Set-Field $d $Field $Command }
        }
        Assert-Finding (Invoke-Gate $root) 'LN8' 'culture_call.json'
    }

    It 'allows detect = <Command>' -ForEach @(
        @{ Command = '[string]' + '(Get-ItemProperty -Path ''HKLM:\SOFTWARE\FpsTuneFixture'' -Name Value -ErrorAction Stop).Value' }
        @{ Command = '(1.5).ToString([Globalization.CultureInfo]::InvariantCulture)' }
        @{ Command = '(255).ToString(''X2'', [Globalization.CultureInfo]::InvariantCulture)' }
        @{ Command = '''abc''.ToString()' }
        @{ Command = '([string]' + '(Get-ItemProperty -Path ''HKLM:\SOFTWARE\FpsTuneFixture'' -Name Value -ErrorAction Stop).Value' + ').ToLowerInvariant()' }
        @{ Command = '([string]' + '(Get-ItemProperty -Path ''HKLM:\SOFTWARE\FpsTuneFixture'' -Name Value -ErrorAction Stop).Value' + ').ToUpperInvariant()' }
        @{ Command = '[string][int]::Parse(''1'', [Globalization.CultureInfo]::InvariantCulture)' }
        @{ Command = '$n = 0; [string][int]::TryParse(''1'', [Globalization.NumberStyles]::Integer, [Globalization.CultureInfo]::InvariantCulture, [ref]$n)' }
        @{ Command = '[string][double]::Parse(''1.5'', [cultureinfo]::InvariantCulture)' }
        @{ Command = '[string][Convert]::ToDouble(''1.5'', [Globalization.CultureInfo]::InvariantCulture)' }
        @{ Command = '[Convert]::ToString(255, 16)' }
        @{ Command = '[string][Convert]::ToInt32(''ff'', 16)' }
        @{ Command = '[string](Get-Date).Year' }
        @{ Command = '[string](New-Object -TypeName datetime -ArgumentList @(2026, 1, 2)).Year' }
        @{ Command = '[string]([datetime]638000000000000000).Year' }
        @{ Command = '[string][int]''12''' }
        @{ Command = '@(''1'', ''2'') -join '',''' }
    ) {
        $root = New-EditedRoot 'ln8' $script:ln8Row 'detect' $Command
        Assert-Clean (Invoke-Gate $root)
    }
}

Describe 'gateNote in the schema' -Skip:$script:noPwsh {
    BeforeAll {
        function script:Get-NotedRow($Note) {
            $row = [IO.File]::ReadAllText((Join-Path $script:fixtures 'ln6/tweaks/windows/enum_text.json'), $script:utf8) | ConvertFrom-Json
            if ($null -ne $Note) { Set-Field $row 'gateNote' $Note }
            $row
        }
    }

    It 'accepts the fixture row without a note (the schema is read)' {
        Test-RowSchema (Get-NotedRow $null) | Should -BeTrue
    }

    It 'accepts a reason for <Rule>' -ForEach @(@{ Rule = 'LN6' }, @{ Rule = 'ED1' }) {
        Test-RowSchema (Get-NotedRow ([pscustomobject]@{ $Rule = $script:reason })) | Should -BeTrue
    }

    It 'rejects <Case>' -ForEach @(
        @{ Case = 'a reason under 20 characters'; Note = [pscustomobject]@{ LN6 = 'no number' } }
        @{ Case = 'a rule that takes no note'; Note = [pscustomobject]@{ LN8 = 'No numeric value is documented for it.' } }
        @{ Case = 'an empty note'; Note = [pscustomobject]@{} }
        @{ Case = 'a note that is plain text'; Note = 'No numeric value is documented for it.' }
        @{ Case = 'a reason that is not text'; Note = [pscustomobject]@{ ED1 = $true } }
    ) {
        Test-RowSchema (Get-NotedRow $Note) | Should -BeFalse
    }
}

Describe 'The shipped catalogue and LN6, LN7, LN8, ED1' {
    BeforeAll {
        $script:repoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
        $script:shipped = @(Get-FpsCatalogue -Root (Join-Path $script:repoRoot 'tweaks'))
    }

    It 'has no finding of these rules' {
        $lines = @(foreach ($row in $script:shipped) {
                foreach ($reason in @(Get-EnumTextFindings $row.Data)) { "LN6 $($row.Id): $reason" }
                foreach ($reason in @(Get-WildcardNameFindings $row.Data)) { "LN7 $($row.Id): $reason" }
                foreach ($reason in @(Get-CultureCallFindings $row.Data)) { "LN8 $($row.Id): $reason" }
                foreach ($reason in @(Get-EditionFindings $row.Data)) { "ED1 $($row.Id): $reason" }
            })
        $lines.Count | Should -Be 0 -Because ($lines -join [Environment]::NewLine)
    }

    It 'keeps enum text only in the rows that say why' {
        $noted = @($script:shipped | Where-Object { $_.Data.PSObject.Properties['gateNote'] -and $_.Data.gateNote.PSObject.Properties['LN6'] } | ForEach-Object { $_.Id } | Sort-Object)
        # The game rows compare words the game's own config file or the frame
        # pacing helper writes, never a word Windows translates.
        $expected = @('game_hots:vsync', 'game_mw3:vsync', 'game_mw4:nvidia_reflex', 'game_mw4:vsync', 'network:congestion_provider', 'windows:exploit_protection')
        @($noted | Where-Object { $expected -cnotcontains $_ }) -join ' ' | Should -Be ''
        @($expected | Where-Object { $noted -cnotcontains $_ }) -join ' ' | Should -Be ''
    }
}
