# Catalogue loader, command invoker and detect classification (D2/D3).
#
# Rows under fixtures/detect act only on a throwaway HKCU key that this file
# creates and removes; its path reaches the fixture commands through
# $env:FPSTUNE_TEST_KEY. No real setting is ever read or written.
#
# Without the HKCU: drive (PowerShell on Linux) the registry-backed blocks are
# skipped under the tag NeedsWindows; every other block runs everywhere.
BeforeDiscovery {
    $script:noRegistry = -not (Test-Path -LiteralPath 'HKCU:\')
}

BeforeAll {
    . (Join-Path $PSScriptRoot '../Catalogue.ps1')
    . (Join-Path $PSScriptRoot '../Detect.ps1')

    $script:fixtureRoot = Join-Path $PSScriptRoot 'fixtures/detect'
    $script:testKeyParent = 'HKCU:\Software\FpsTuneTest'
    $script:testKey = $script:testKeyParent + [char]92 + [guid]::NewGuid().ToString("N")
    $script:hasRegistry = Test-Path -LiteralPath 'HKCU:\'
    if ($script:hasRegistry) { New-Item -Path $script:testKey -Force | Out-Null }
    $env:FPSTUNE_TEST_KEY = $script:testKey

    function script:Set-TestValue([string]$Name, $Value) {
        New-ItemProperty -LiteralPath $script:testKey -Name $Name -Value $Value -PropertyType DWord -Force | Out-Null
    }
    function script:Clear-TestValue([string]$Name) {
        Remove-ItemProperty -LiteralPath $script:testKey -Name $Name -ErrorAction SilentlyContinue
    }
    function script:Get-TestState([string]$Name) {
        $catalogue = Get-FpsCatalogue -Root $script:fixtureRoot
        $row = $catalogue | Where-Object { $_.Id -eq "test:$Name" }
        , @(Get-FpsRowState -Row $row)
    }
}

AfterAll {
    if ($script:hasRegistry) {
        Remove-Item -LiteralPath $script:testKey -Recurse -Force -ErrorAction SilentlyContinue
        $left = @(Get-ChildItem -LiteralPath $script:testKeyParent -ErrorAction SilentlyContinue)
        if ($left.Count -eq 0) { Remove-Item -LiteralPath $script:testKeyParent -Force -ErrorAction SilentlyContinue }
    }
    Remove-Item Env:\FPSTUNE_TEST_KEY, Env:\FPSTUNE_TEST_TEXT -ErrorAction SilentlyContinue
}

Describe 'Catalogue loader' {
    It 'derives category:name ids from the path' {
        $ids = @(Get-FpsCatalogue -Root $script:fixtureRoot | ForEach-Object { $_.Id })
        $ids | Should -Contain 'test:value'
        $ids | Should -Contain 'test:manual'
        $ids | Should -Not -Contain 'value'
    }

    It 'exposes the parsed content, category and name' {
        $row = Get-FpsCatalogue -Root $script:fixtureRoot | Where-Object { $_.Id -eq 'test:value' }
        $row.Category | Should -Be 'test'
        $row.Name | Should -Be 'value'
        $row.Data.kind | Should -Be 'tweak'
        $row.Data.title.tr | Should -Be ('Test sat' + [char]0x0131 + 'r' + [char]0x0131 + ' value')  # ASCII-only source
    }

    It 'rejects a file that does not parse and names the file' {
        $dir = Join-Path $TestDrive 'broken/power'
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $dir 'bad_one.json') -Value '{ "kind": ' -Encoding UTF8
        { Get-FpsCatalogue -Root (Join-Path $TestDrive 'broken') } | Should -Throw -ExpectedMessage '*bad_one.json*'
    }

    It 'rejects a file that is not directly under a category folder' {
        $dir = Join-Path $TestDrive 'shallow'
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $dir 'loose.json') -Value '{}' -Encoding UTF8
        { Get-FpsCatalogue -Root $dir } | Should -Throw -ExpectedMessage '*loose.json*'
    }

    It 'fails when the root folder is missing' {
        { Get-FpsCatalogue -Root (Join-Path $TestDrive 'nope') } | Should -Throw
    }

    # A hidden file is a row like any other: skipping it would drop a row silently.
    It 'lists a hidden file, so a broken hidden row is named and not dropped' {
        $dir = Join-Path $TestDrive 'hidden/power'
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $file = Join-Path $dir '.hidden_one.json'    # a dot name is hidden on Linux
        Set-Content -LiteralPath $file -Value '{ "kind": ' -Encoding UTF8
        if ($env:OS -ceq 'Windows_NT') { [IO.File]::SetAttributes($file, [IO.FileAttributes]::Hidden) }
        { Get-FpsCatalogue -Root (Join-Path $TestDrive 'hidden') } | Should -Throw -ExpectedMessage '*hidden_one.json*'
    }

    Context 'embedded catalogue (bundle)' {
        BeforeEach {
            $script:FpsEmbeddedCatalogue = @([pscustomobject]@{ Id = 'mem:one'; Category = 'mem'; Name = 'one'; Data = [pscustomobject]@{ kind = 'manual' } })
        }
        AfterEach {
            $script:FpsEmbeddedCatalogue = $null
            $script:FpsEmbeddedSchemaVersion = $null
        }

        It 'returns the embedded rows when the bundle carries the schema version this runtime reads' {
            $script:FpsSchemaVersion | Should -BeOfType [int]
            $script:FpsEmbeddedSchemaVersion = $script:FpsSchemaVersion
            $rows = @(Get-FpsCatalogue)
            $rows.Count | Should -Be 1
            $rows[0].Id | Should -BeExactly 'mem:one'
        }

        It 'refuses an embedded catalogue of another schema version' {
            $script:FpsEmbeddedSchemaVersion = $script:FpsSchemaVersion + 1
            { Get-FpsCatalogue } | Should -Throw -ExpectedMessage '*schema version*'
        }

        It 'refuses an embedded catalogue that carries no schema version' {
            $script:FpsEmbeddedSchemaVersion = $null
            { Get-FpsCatalogue } | Should -Throw -ExpectedMessage '*schema version*'
        }

        It 'refuses a schema version that is the right number as text' {
            $script:FpsEmbeddedSchemaVersion = [string]$script:FpsSchemaVersion
            { Get-FpsCatalogue } | Should -Throw -ExpectedMessage '*schema version*'
        }
    }
}

Describe 'Command invoker' {
    It 'passes $Instance and $Target as parameters' {
        $out = @(Invoke-FpsCommand -Command '"$Instance|$Target"' -Instance 'eth0' -Target 5)
        $out | Should -Be 'eth0|5'
    }

    It 'returns nothing for a command with no output' {
        @(Invoke-FpsCommand -Command '$unused = 1').Count | Should -Be 0
    }

    It 'turns a non-terminating error into a failure' {
        { Invoke-FpsCommand -Command 'Get-Item -LiteralPath (Join-Path $env:FPSTUNE_TEST_KEY "missing-item")' } | Should -Throw
    }

    It 'throws when the command does not parse' {
        { Invoke-FpsCommand -Command 'if (' } | Should -Throw
    }

    It 'counts a non-zero native exit code as failure' -Tag 'NeedsWindows' -Skip:$script:noRegistry {
        { Invoke-FpsCommand -Command 'cmd.exe /c exit 3' } | Should -Throw -ExpectedMessage '*3*'
    }

    It 'accepts a native command that exits with zero' -Tag 'NeedsWindows' -Skip:$script:noRegistry {
        { Invoke-FpsCommand -Command 'cmd.exe /c exit 0' } | Should -Not -Throw
    }

    It 'accepts an exit code the caller names in -OkExit, and no other' {
        { Invoke-FpsCommand -Command '$global:LASTEXITCODE = 2' -OkExit 2, 3010 } | Should -Not -Throw
        $caught = $null
        try { Invoke-FpsCommand -Command '$global:LASTEXITCODE = 5' -OkExit 2, 3010 } catch { $caught = $_ }
        $caught.FullyQualifiedErrorId | Should -BeExactly 'FpsNativeExit'
        $caught.Exception.Data['ExitCode'] | Should -Be 5
    }

    It 'does not reuse an exit code left by an earlier native call' -Tag 'NeedsWindows' -Skip:$script:noRegistry {
        cmd.exe /c exit 7
        { Invoke-FpsCommand -Command '1' } | Should -Not -Throw
    }
}

Describe 'Canonical comparison form' {
    It 'writes <Value> as <Expected>' -ForEach @(
        @{ Value = $true; Expected = 'true' }
        @{ Value = $false; Expected = 'false' }
        @{ Value = 1; Expected = '1' }
        @{ Value = [double]1.5; Expected = '1.5' }
        @{ Value = [decimal]2.50; Expected = '2.5' }
        @{ Value = [long]123456789012; Expected = '123456789012' }
        @{ Value = '  padded  '; Expected = 'padded' }
        @{ Value = 'I'; Expected = 'I' }
    ) {
        ConvertTo-FpsCanonical $Value | Should -BeExactly $Expected
    }

    It 'refuses a value that is not a scalar' {
        { ConvertTo-FpsCanonical @{ a = 1 } } | Should -Throw
        { ConvertTo-FpsCanonical $null } | Should -Throw
    }

    It 'reads a value that came out of a pipeline (PowerShell wraps it)' {
        $number = @(4, 2 | Sort-Object)[0]
        $text = @('b', 'a' | Sort-Object)[0]
        ConvertTo-FpsCanonical $number | Should -BeExactly '2'
        ConvertTo-FpsCanonical $text | Should -BeExactly 'a'
        { ConvertTo-FpsCanonical ([pscustomobject]@{ a = 1 }) } | Should -Throw
    }

    It 'compares ordinally and case-sensitively whatever the thread culture' {
        Test-FpsEqual 'I' 'I' | Should -BeTrue
        Test-FpsEqual 'i' 'I' | Should -BeFalse
        Test-FpsEqual ([string][char]0x0131) 'I' | Should -BeFalse   # dotless i
        Test-FpsEqual ([string][char]0x0130) 'I' | Should -BeFalse   # dotted capital I
        Test-FpsEqual 'TITLE' 'title' | Should -BeFalse
        Test-FpsEqual 'Fix' 'Fix' | Should -BeTrue
    }
}

Describe 'Detect classification' -Tag 'NeedsWindows' -Skip:$script:noRegistry {
    Context 'registry value row' {
        It 'is already-right when the value matches the target' {
            Set-TestValue Level 1
            $s = Get-TestState value
            $s.Count | Should -Be 1
            $s[0].Class | Should -Be 'already-right'
            $s[0].RowId | Should -Be 'test:value'
            $s[0].Current | Should -Be '1'
            $s[0].Target | Should -Be '1'
        }

        It 'is will-fix when the value differs' {
            Set-TestValue Level 0
            (Get-TestState value)[0].Class | Should -Be 'will-fix'
        }

        It 'is unreadable, never already-right, when detect throws' {
            Clear-TestValue Level
            $s = (Get-TestState value)[0]
            $s.Class | Should -Be 'unreadable'
            $s.Class | Should -Not -Be 'already-right'
            $s.Error | Should -Not -BeNullOrEmpty
        }
    }

    Context 'manual row' {
        It 'is manual and runs no command' {
            $s = Get-TestState manual
            $s.Count | Should -Be 1
            $s[0].Class | Should -Be 'manual'
            $s[0].RowId | Should -Be 'test:manual'
        }
    }

    Context 'applicable gate' {
        It 'is not-applicable when applicable returns false' {
            Set-TestValue Gate 0
            Set-TestValue Level 0
            (Get-TestState gated)[0].Class | Should -Be 'not-applicable'
        }

        It 'continues to detect when applicable returns true' {
            Set-TestValue Gate 1
            Set-TestValue Level 0
            (Get-TestState gated)[0].Class | Should -Be 'will-fix'
            Set-TestValue Level 1
            (Get-TestState gated)[0].Class | Should -Be 'already-right'
        }

        It 'is unreadable when applicable throws' {
            Clear-TestValue Gate
            (Get-TestState gated)[0].Class | Should -Be 'unreadable'
        }
    }

    Context 'per-instance row' {
        BeforeAll {
            $items = Join-Path $script:testKey 'Items'
            foreach ($i in 'a', 'b', 'c') { New-Item -Path (Join-Path $items $i) -Force | Out-Null }
            New-ItemProperty -LiteralPath (Join-Path $items 'a') -Name On -Value 1 -PropertyType DWord | Out-Null
            New-ItemProperty -LiteralPath (Join-Path $items 'b') -Name On -Value 1 -PropertyType DWord | Out-Null
            # instance c has no On value: unreadable
        }

        It 'returns one state per instance with ids <id>@<instance>' {
            $s = Get-TestState instances
            $s.Count | Should -Be 3
            ($s | ForEach-Object { $_.RowId } | Sort-Object) | Should -Be @('test:instances@a', 'test:instances@b', 'test:instances@c')
        }

        It 'classifies each instance on its own, with a per-instance target' {
            $s = Get-TestState instances
            ($s | Where-Object { $_.Instance -eq 'a' }).Class | Should -Be 'already-right'
            ($s | Where-Object { $_.Instance -eq 'b' }).Class | Should -Be 'will-fix'
            ($s | Where-Object { $_.Instance -eq 'c' }).Class | Should -Be 'unreadable'
            ($s | Where-Object { $_.Instance -eq 'b' }).Target | Should -Be '2'
        }

        It 'carries the instance label' {
            ((Get-TestState instances) | Where-Object { $_.Instance -eq 'a' }).Label | Should -Be 'Item a'
        }

        It 'is a single not-applicable row when there are no instances' {
            Remove-Item -LiteralPath (Join-Path $script:testKey 'Items') -Recurse -Force
            New-Item -Path (Join-Path $script:testKey 'Items') -Force | Out-Null
            $s = Get-TestState instances
            $s.Count | Should -Be 1
            $s[0].Class | Should -Be 'not-applicable'
            $s[0].RowId | Should -Be 'test:instances'
        }

        It 'is a single unreadable row when the instances command throws' {
            Remove-Item -LiteralPath (Join-Path $script:testKey 'Items') -Recurse -Force
            $s = Get-TestState instances
            $s.Count | Should -Be 1
            $s[0].Class | Should -Be 'unreadable'
        }
    }

    Context 'unreadable target and detect shapes' {
        It 'is unreadable when the target command throws' {
            (Get-TestState target_throws)[0].Class | Should -Be 'unreadable'
        }

        It 'is unreadable when detect returns nothing' {
            (Get-TestState detect_empty)[0].Class | Should -Be 'unreadable'
        }

        It 'is unreadable when detect returns more than one value' {
            (Get-TestState detect_many)[0].Class | Should -Be 'unreadable'
        }
    }

    Context 'invariant, ordinal comparison under the thread culture' {
        It 'treats a double detect value and a string target as equal' {
            (Get-TestState decimal_num)[0].Class | Should -Be 'already-right'
        }

        It 'treats a string detect value and a numeric target as equal' {
            (Get-TestState decimal_str)[0].Class | Should -Be 'already-right'
        }

        It 'treats a boolean detect value and a boolean target as equal' {
            (Get-TestState bool)[0].Class | Should -Be 'already-right'
        }

        It 'compares text <Text> against I as <Class>' -ForEach @(
            @{ Text = 'I'; Class = 'already-right' }
            @{ Text = ' I '; Class = 'already-right' }
            @{ Text = 'i'; Class = 'will-fix' }
            @{ Text = ([string][char]0x0131); Class = 'will-fix' }
            @{ Text = ([string][char]0x0130); Class = 'will-fix' }
        ) {
            $env:FPSTUNE_TEST_TEXT = $Text
            (Get-TestState text)[0].Class | Should -Be $Class
        }
    }

    Context 'whole catalogue' {
        It 'classifies every fixture row without throwing' {
            Set-TestValue Gate 1
            Set-TestValue Level 1
            $rows = @(Get-FpsState -Root $script:fixtureRoot)
            $rows.Count | Should -BeGreaterThan 8
            foreach ($r in $rows) {
                $r.Class | Should -BeIn @('already-right', 'will-fix', 'manual', 'not-applicable', 'unreadable')
            }
        }
    }
}

# Rows built in memory: their commands touch nothing outside the process, so
# these tests need no registry and run on every PowerShell.
Describe 'Detect classification of in-memory rows' {
    BeforeAll {
        function script:New-MemRow([string]$Name, [hashtable]$Data) {
            $base = @{
                kind  = 'tweak'
                title = @{ en = "Row $Name"; tr = "Row $Name tr" }
                risk  = 'safe'
            }
            foreach ($key in $Data.Keys) { $base[$key] = $Data[$key] }
            [pscustomobject]@{
                Id = "mem:$Name"; Category = 'mem'; Name = $Name; Path = $null
                Data = ($base | ConvertTo-Json -Depth 6 | ConvertFrom-Json)
            }
        }
        function script:Get-MemState([string]$Name, [hashtable]$Data, [string]$Language = 'en') {
            , @(Get-FpsRowState -Row (New-MemRow $Name $Data) -Language $Language)
        }
    }

    Context 'applicable comes before the manual class' {
        It 'does not list a manual row whose applicable is false' {
            $s = Get-MemState advisory @{ kind = 'manual'; applicable = '$false' }
            $s.Count | Should -Be 1
            $s[0].Class | Should -BeExactly 'not-applicable'
        }

        It 'lists a manual row whose applicable is true' {
            (Get-MemState advisory @{ kind = 'manual'; applicable = '$true' })[0].Class | Should -BeExactly 'manual'
        }

        It 'lists a manual row that has no applicable command' {
            (Get-MemState advisory @{ kind = 'manual' })[0].Class | Should -BeExactly 'manual'
        }

        It 'is unreadable, never hidden, when the applicable of a manual row throws' {
            $s = (Get-MemState advisory @{ kind = 'manual'; applicable = 'throw "no sensor"' })[0]
            $s.Class | Should -BeExactly 'unreadable'
            $s.Error | Should -Not -BeNullOrEmpty
        }
    }

    Context 'unreadable shapes' {
        It 'is unreadable when applicable returns <Name>' -ForEach @(
            @{ Name = 'a string'; Command = "'true'" }
            @{ Name = 'a number'; Command = '1' }
            @{ Name = 'two values'; Command = '$true, $true' }
            @{ Name = 'nothing'; Command = '$unused = 1' }
        ) {
            $s = Get-MemState shape @{ applicable = $Command; detect = '1'; target = @{ value = 1 } }
            $s.Count | Should -Be 1
            $s[0].Class | Should -BeExactly 'unreadable'
        }

        It 'is one unreadable row when an instance id is <Name>' -ForEach @(
            @{ Name = 'empty'; Command = "[pscustomobject]@{ id = 'a' }, [pscustomobject]@{ id = '' }" }
            @{ Name = 'blank'; Command = "[pscustomobject]@{ id = '  ' }" }
            @{ Name = 'missing'; Command = "[pscustomobject]@{ label = 'no id' }" }
            @{ Name = 'repeated'; Command = "[pscustomobject]@{ id = 'a' }, [pscustomobject]@{ id = 'b' }, [pscustomobject]@{ id = 'a' }" }
        ) {
            $s = Get-MemState inst @{ instances = $Command; detect = '1'; target = @{ value = 1 } }
            $s.Count | Should -Be 1
            $s[0].Class | Should -BeExactly 'unreadable'
            $s[0].RowId | Should -BeExactly 'mem:inst'
        }
    }

    Context 'TargetValue keeps the raw target beside the canonical text' {
        It 'keeps a false JSON target a bool' {
            $s = (Get-MemState flag @{ detect = '$true'; target = @{ value = $false } })[0]
            $s.Class | Should -BeExactly 'will-fix'
            $s.Target | Should -BeExactly 'false'
            $s.TargetValue | Should -BeOfType [bool]
            $s.TargetValue | Should -BeFalse
        }

        It 'keeps a numeric JSON target a number' {
            $s = (Get-MemState num @{ detect = '5'; target = @{ value = 5 } })[0]
            $s.Class | Should -BeExactly 'already-right'
            $s.Target | Should -BeExactly '5'
            $s.TargetValue | Should -Not -BeOfType [string]
            $s.TargetValue | Should -Be 5
        }

        It 'keeps the value a target command returned, per instance' {
            $s = Get-MemState cmd @{
                instances = "[pscustomobject]@{ id = 'a' }, [pscustomobject]@{ id = 'b' }"
                detect    = '0'
                target    = @{ command = "if (`$Instance -ceq 'b') { `$false } else { 7 }" }
            }
            $a = $s | Where-Object { $_.Instance -ceq 'a' }
            $b = $s | Where-Object { $_.Instance -ceq 'b' }
            $a.TargetValue | Should -Be 7
            $a.Target | Should -BeExactly '7'
            $b.TargetValue | Should -BeOfType [bool]
            $b.Target | Should -BeExactly 'false'
        }

        It 'has no TargetValue when the target could not be read' {
            $s = (Get-MemState bad @{ detect = '1'; target = @{ command = 'throw "x"' } })[0]
            $s.Class | Should -BeExactly 'unreadable'
            $s.PSObject.Properties['TargetValue'] | Should -Not -BeNullOrEmpty
            $s.TargetValue | Should -BeNullOrEmpty
        }
    }

    Context 'risk, restart and label on the state' {
        BeforeAll {
            $script:noteTr = 'Dikkat: ba' + [char]0x011F + 'lant' + [char]0x0131 + ' kesilir.'
            $script:risky = @{
                risk     = 'advanced'
                riskNote = @{ en = 'The adapter restarts.'; tr = $script:noteTr }
                restart  = 'reboot'
                detect   = '0'
                target   = @{ value = 1 }
            }
        }

        It 'exposes Risk for a <Risk> row' -ForEach @(
            @{ Risk = 'safe' }, @{ Risk = 'low' }, @{ Risk = 'moderate' }, @{ Risk = 'advanced' }
        ) {
            (Get-MemState r @{ risk = $Risk; detect = '0'; target = @{ value = 1 } })[0].Risk | Should -BeExactly $Risk
        }

        It 'exposes RiskNote in the requested language' {
            (Get-MemState risky $script:risky 'en')[0].RiskNote | Should -BeExactly 'The adapter restarts.'
            (Get-MemState risky $script:risky 'tr')[0].RiskNote | Should -BeExactly $script:noteTr
        }

        It 'defaults to the English RiskNote' {
            (Get-FpsRowState -Row (New-MemRow risky $script:risky)).RiskNote | Should -BeExactly 'The adapter restarts.'
        }

        It 'has a null RiskNote when the row has none' {
            $s = (Get-MemState plain @{ detect = '0'; target = @{ value = 1 } } 'tr')[0]
            $s.PSObject.Properties['RiskNote'] | Should -Not -BeNullOrEmpty
            $s.RiskNote | Should -BeNullOrEmpty
        }

        It 'exposes Restart, and none when the row does not say' {
            (Get-MemState risky $script:risky)[0].Restart | Should -BeExactly 'reboot'
            (Get-MemState plain @{ detect = '0'; target = @{ value = 1 } })[0].Restart | Should -BeExactly 'none'
        }

        It 'carries risk on every class, a manual row included' {
            $s = (Get-MemState advisory @{ kind = 'manual'; risk = 'low' })[0]
            $s.Risk | Should -BeExactly 'low'
            $s.Restart | Should -BeExactly 'none'
            (Get-MemState gone @{ risk = 'moderate'; applicable = '$false' })[0].Risk | Should -BeExactly 'moderate'
        }

        It 'carries the instance label, or the id when there is no label' {
            $s = Get-MemState inst @{
                instances = "[pscustomobject]@{ id = '{0A}'; label = 'Ethernet 2' }, [pscustomobject]@{ id = '{0B}' }"
                detect    = '0'
                target    = @{ value = 1 }
            }
            ($s | Where-Object { $_.Instance -ceq '{0A}' }).Label | Should -BeExactly 'Ethernet 2'
            ($s | Where-Object { $_.Instance -ceq '{0B}' }).Label | Should -BeExactly '{0B}'
            ($s | Where-Object { $_.Instance -ceq '{0A}' }).RowId | Should -BeExactly 'mem:inst@{0A}'
        }

        It 'has a null Label on a row without instances' {
            (Get-MemState plain @{ detect = '0'; target = @{ value = 1 } })[0].Label | Should -BeNullOrEmpty
        }
    }

    Context 'Get-FpsState' {
        AfterEach {
            $script:FpsEmbeddedCatalogue = $null
            $script:FpsEmbeddedSchemaVersion = $null
        }

        It 'classifies the embedded catalogue when no -Root is given, in the given language' {
            $script:FpsEmbeddedCatalogue = @(New-MemRow risky @{
                    risk = 'advanced'; riskNote = @{ en = 'Note.'; tr = 'Not tr.' }; detect = '0'; target = @{ value = 1 } })
            $script:FpsEmbeddedSchemaVersion = $script:FpsSchemaVersion
            $s = @(Get-FpsState -Language tr)
            $s.Count | Should -Be 1
            $s[0].Class | Should -BeExactly 'will-fix'
            $s[0].RiskNote | Should -BeExactly 'Not tr.'
        }
    }
}

Describe 'Cleanup rows (kind: cleanup)' {
    BeforeAll {
        function script:New-CleanRow([string]$Name, [hashtable]$Data) {
            $base = @{ kind = 'cleanup'; title = @{ en = "Clean $Name"; tr = "Temizle $Name" }; risk = 'safe'; default = $true; apply = '$unused = 1' }
            foreach ($key in $Data.Keys) { $base[$key] = $Data[$key] }
            [pscustomobject]@{ Id = "cleanup:$Name"; Category = 'cleanup'; Name = $Name; Path = $null; Data = ($base | ConvertTo-Json -Depth 6 | ConvertFrom-Json) }
        }
    }
    AfterEach {
        $script:FpsEmbeddedCatalogue = $null
        $script:FpsEmbeddedSchemaVersion = $null
    }

    It 'has its own class and carries the measured bytes, never will-fix' {
        $s = @(Get-FpsRowState -Row (New-CleanRow a @{ detect = '2048' }))
        $s.Count | Should -Be 1
        $s[0].Class | Should -BeExactly 'cleanup'
        $s[0].Current | Should -BeExactly '2048'
    }

    It 'takes the sum a Measure-Object returns (a double)' {
        (Get-FpsRowState -Row (New-CleanRow a @{ detect = '[double]3221225472' })).Current | Should -BeExactly '3221225472'
    }

    It 'is already right with nothing to delete' {
        (Get-FpsRowState -Row (New-CleanRow a @{ detect = '0' })).Class | Should -BeExactly 'already-right'
    }

    It 'stays a cleanup when the size is not known beforehand (-1)' {
        (Get-FpsRowState -Row (New-CleanRow a @{ detect = '-1' })).Class | Should -BeExactly 'cleanup'
    }

    It 'is unreadable when detect returns <_>' -ForEach @("'much'", '1.5', 'throw "x"') {
        (Get-FpsRowState -Row (New-CleanRow a @{ detect = $_ })).Class | Should -BeExactly 'unreadable'
    }

    It 'is not applicable when applicable is false' {
        (Get-FpsRowState -Row (New-CleanRow a @{ detect = '5'; applicable = '$false' })).Class | Should -BeExactly 'not-applicable'
    }

    It 'Get-FpsState leaves out a cleanup row outside the default set, unless asked' {
        $script:FpsEmbeddedCatalogue = @((New-CleanRow in @{ detect = '5' }), (New-CleanRow out @{ detect = '5'; default = $false }))
        $script:FpsEmbeddedSchemaVersion = $script:FpsSchemaVersion
        @(Get-FpsState | ForEach-Object { $_.Id }) | Should -Be @('cleanup:in')
        @(Get-FpsState -IncludeOptionalCleanup | ForEach-Object { $_.Id }) | Should -Be @('cleanup:in', 'cleanup:out')
    }
}

Describe 'Get-FpsState -Kind (the cleanup screen reads cleanup rows only)' {
    AfterEach {
        $script:FpsEmbeddedCatalogue = $null
        $script:FpsEmbeddedSchemaVersion = $null
        Remove-Variable -Name FpsKindRan -Scope Global -ErrorAction SilentlyContinue
    }
    It 'classifies only the rows of that kind, and runs no command of another row' {
        $clean = { param($Name, $Default) [pscustomobject]@{ Id = "cleanup:$Name"; Category = 'cleanup'; Name = $Name; Path = $null
                Data = ([pscustomobject]@{ kind = 'cleanup'; default = $Default; risk = 'low'; title = [pscustomobject]@{ en = $Name; tr = $Name }; detect = '5'; apply = '$x = 1' }) } }
        $tweak = [pscustomobject]@{ Id = 'power:x'; Category = 'power'; Name = 'x'; Path = $null
            Data = ([pscustomobject]@{ kind = 'tweak'; risk = 'low'; title = [pscustomobject]@{ en = 'x'; tr = 'x' }; detect = '$global:FpsKindRan = 1; 0'; target = [pscustomobject]@{ value = 1 } }) }
        $script:FpsEmbeddedCatalogue = @((& $clean 'in' $true), $tweak, (& $clean 'out' $false))
        $script:FpsEmbeddedSchemaVersion = $script:FpsSchemaVersion
        @(Get-FpsState -IncludeOptionalCleanup -Kind cleanup | ForEach-Object { $_.Id }) | Should -Be @('cleanup:in', 'cleanup:out')
        $global:FpsKindRan | Should -BeNullOrEmpty
        @(Get-FpsState -Kind cleanup | ForEach-Object { $_.Id }) | Should -Be @('cleanup:in')
        @(Get-FpsState -IncludeOptionalCleanup | ForEach-Object { $_.Id }) | Should -Be @('cleanup:in', 'power:x', 'cleanup:out')
    }
}

Describe 'Per-user rows when another account approved the elevation (U15)' {
    BeforeAll {
        function script:New-UserRow([hashtable]$Data) {
            $base = @{ kind = 'tweak'; title = @{ en = 'Row'; tr = 'Row tr' }; risk = 'safe'; detect = '0'; target = @{ value = 1 } }
            foreach ($key in $Data.Keys) { $base[$key] = $Data[$key] }
            [pscustomobject]@{ Id = 'mem:user'; Category = 'mem'; Name = 'user'; Path = $null; Data = ($base | ConvertTo-Json -Depth 6 | ConvertFrom-Json) }
        }
    }
    AfterEach {
        $script:FpsEmbeddedCatalogue = $null
        $script:FpsEmbeddedSchemaVersion = $null
    }

    It 'is not applicable, with the reason other-user, and runs none of its commands' {
        $s = @(Get-FpsRowState -Row (New-UserRow @{ perUser = $true; applicable = 'throw "must not run"'; detect = 'throw "must not run"' }) -OtherUser)
        $s.Count | Should -Be 1
        $s[0].Class | Should -BeExactly 'not-applicable'
        $s[0].Reason | Should -BeExactly 'other-user'
    }

    Context 'a row that needs the native module (needs: native)' {
        BeforeAll {
            # Main.ps1 owns the loader; here it is a stand-in that says what was asked.
            function script:Import-FpsLazyModule { param([string]$Name) $script:asked += $Name; $script:loads -ccontains $Name }
        }
        BeforeEach { $script:asked = @(); $script:loads = @('Native', 'Wlan') }

        It 'loads Native before any command of the row runs, and reads the row as usual' {
            $s = @(Get-FpsRowState -Row (New-UserRow @{ needs = @('native'); applicable = '$script:asked -ccontains ''Native''' }))
            $s[0].Class | Should -BeExactly 'will-fix'
            $script:asked | Should -Be @('Native')
        }

        It 'is not applicable, with the reason native-unavailable, when Native cannot load' {
            $script:loads = @()
            $s = @(Get-FpsRowState -Row (New-UserRow @{ needs = @('native'); applicable = 'throw "must not run"'; detect = 'throw "must not run"' }))
            $s.Count | Should -Be 1
            $s[0].Class | Should -BeExactly 'not-applicable'
            $s[0].Reason | Should -BeExactly 'native-unavailable'
            $s[0].Error | Should -BeNullOrEmpty
        }

        It 'loads Wlan too for a row whose commands ask the Wi-Fi reader' {
            $s = @(Get-FpsRowState -Row (New-UserRow @{ needs = @('native'); kind = 'manual'; applicable = '$false -and (Get-FpsWlanLinks)' }))
            $s[0].Class | Should -BeExactly 'not-applicable'
            $s[0].Reason | Should -BeNullOrEmpty
            $script:asked | Should -Be @('Native', 'Wlan')
        }

        It 'is not applicable when Wlan cannot load and the row asks the Wi-Fi reader' {
            $script:loads = @('Native')
            $s = @(Get-FpsRowState -Row (New-UserRow @{ needs = @('native'); applicable = 'Get-FpsWlanLinks; throw "must not run"' }))
            $s[0].Class | Should -BeExactly 'not-applicable'
            $s[0].Reason | Should -BeExactly 'native-unavailable'
        }

        It 'asks for no module for a row that needs none' {
            (Get-FpsRowState -Row (New-UserRow @{ applicable = '$true' })).Class | Should -BeExactly 'will-fix'
            $script:asked.Count | Should -Be 0
        }
    }

    It 'covers a manual per-user row too' {
        (Get-FpsRowState -Row (New-UserRow @{ kind = 'manual'; perUser = $true }) -OtherUser).Class | Should -BeExactly 'not-applicable'
    }

    It 'reads a per-user row as usual for the same account' {
        $s = Get-FpsRowState -Row (New-UserRow @{ perUser = $true })
        $s.Class | Should -BeExactly 'will-fix'
        $s.Reason | Should -BeNullOrEmpty
    }

    It 'reads a row that is not per-user as usual under another account' {
        (Get-FpsRowState -Row (New-UserRow @{}) -OtherUser).Class | Should -BeExactly 'will-fix'
        (Get-FpsRowState -Row (New-UserRow @{ perUser = $false }) -OtherUser).Class | Should -BeExactly 'will-fix'
    }

    It 'Get-FpsState hands -OtherUser to every row' {
        $script:FpsEmbeddedCatalogue = @(New-UserRow @{ perUser = $true })
        $script:FpsEmbeddedSchemaVersion = $script:FpsSchemaVersion
        (Get-FpsState -OtherUser).Class | Should -BeExactly 'not-applicable'
        (Get-FpsState).Class | Should -BeExactly 'will-fix'
    }
}
