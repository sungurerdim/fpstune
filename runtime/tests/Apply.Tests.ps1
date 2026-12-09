# Apply, verify, restore point and journal (decision D3, unit U6 of #127).
#
# Contract pinned here:
# - Invoke-FpsApply -Rows <detect results>: each detect state carries Entry,
#   the catalogue entry object Get-FpsCatalogue returns, and row data is read
#   from it (no -Catalogue). A state without Entry fails closed: Status failed,
#   Reason no-entry, nothing applied. Only rows classed will-fix are applied;
#   already-right, manual, not-applicable and unreadable rows never are.
#   Apply has no risk filter: the caller decides which rows to hand over.
# - Before the first write: a restore point. If the newest restore point is
#   less than 24 h old it is reused and its time is reported; otherwise
#   Checkpoint-Computer runs and success is confirmed by a new sequence number.
#   If creation fails or cannot be confirmed, RestorePointState is unavailable
#   with a reason code; no apply command runs (Stopped, StopReason) unless the
#   caller passed -AllowNoRestorePoint. Apply never enables System Protection.
#   Get-FpsRestoreCapability says enabled / disabled / unknown before a prompt.
# - Per row: apply runs with $Target (the raw TargetValue, type kept) and
#   $Instance, then detect runs again (= verify). Equal -> Status fixed and
#   the row's fixed sentence in -Language (en or tr; the UI culture is never
#   read here). Not equal -> Status failed, Reason not-verified, Current = the
#   read value. Apply throws -> failed, Reason apply-error; native exit code
#   not 0 -> failed, Reason native-exit. A failure never stops the other rows.
#   A fixed restart=reboot row sets RebootNeeded on the result.
# - Every failed, skipped or stopped outcome has a reason code, and its
#   Message is runtime/strings key apply.reason.<code> in -Language; raw error
#   text is only in Detail.
# - Invoke-FpsRevert runs a row's revert command and reads the row again;
#   a row without a revert field is skipped with no-revert, not failed.
# - "after" is respected: a row runs after the rows it names.
# - Journal (result.Journal): memory only; each entry has Id, Phase, Outcome,
#   DurationMs, Reason and no field holding a previous or current value.
#   Apply/Journal write nothing to disk.
#
# Rows under fixtures/apply act only on a throwaway HKCU key that this file
# creates and removes; its path reaches the fixture commands through
# $env:FPSTUNE_TEST_KEY. Get-ComputerRestorePoint and Checkpoint-Computer are
# always mocked: no real restore point is ever created. This file is ASCII
# only; Turkish text is built from code points.
#
# Without the HKCU: drive (PowerShell on Linux) the registry-backed block is
# skipped under the tag NeedsWindows; every other block runs everywhere.
BeforeDiscovery {
    $script:noRegistry = -not (Test-Path -LiteralPath 'HKCU:\')
}

BeforeAll {
    . (Join-Path $PSScriptRoot '../Catalogue.ps1')
    . (Join-Path $PSScriptRoot '../Detect.ps1')
    . (Join-Path $PSScriptRoot '../Summary.ps1')
    . (Join-Path $PSScriptRoot '../Journal.ps1')
    . (Join-Path $PSScriptRoot '../Apply.ps1')

    # Mock needs the commands to exist (they are absent on PowerShell 7).
    if (-not (Get-Command Get-ComputerRestorePoint -ErrorAction SilentlyContinue)) {
        function script:Get-ComputerRestorePoint { param($RestorePoint, [switch]$LastStatus) }
    }
    if (-not (Get-Command Checkpoint-Computer -ErrorAction SilentlyContinue)) {
        function script:Checkpoint-Computer { param($Description, $RestorePointType) }
    }

    $script:fixtureRoot = Join-Path $PSScriptRoot 'fixtures/apply'
    $script:catalogue = @(Get-FpsCatalogue -Root $script:fixtureRoot)
    $script:testKeyParent = 'HKCU:\Software\FpsTuneTest'
    $script:testKey = $script:testKeyParent + [char]92 + [guid]::NewGuid().ToString("N")
    $env:FPSTUNE_TEST_KEY = $script:testKey

    function script:Reset-TestKey {
        Remove-Item -LiteralPath $script:testKey -Recurse -Force -ErrorAction SilentlyContinue
        New-Item -Path $script:testKey -Force | Out-Null
        $start = [ordered]@{ Level = 7340; Mismatch = 9876; Thrower = 0; Exiter = 0; Boot = 0; OrdA = 0; OrdB = 0; OrdC = 0; Gate = 1; Guard = 0 }
        foreach ($name in $start.Keys) {
            New-ItemProperty -LiteralPath $script:testKey -Name $name -Value $start[$name] -PropertyType DWord -Force | Out-Null
        }
        New-ItemProperty -LiteralPath $script:testKey -Name Order -Value '' -PropertyType String -Force | Out-Null
        foreach ($i in 'a', 'b') {
            $item = Join-Path (Join-Path $script:testKey 'Items') $i
            New-Item -Path $item -Force | Out-Null
            New-ItemProperty -LiteralPath $item -Name On -Value 0 -PropertyType DWord -Force | Out-Null
        }
    }
    function script:Set-TestValue([string]$Name, $Value) {
        New-ItemProperty -LiteralPath $script:testKey -Name $Name -Value $Value -PropertyType DWord -Force | Out-Null
    }
    function script:Get-TestValue([string]$Name, [string]$Sub) {
        $path = if ($Sub) { Join-Path $script:testKey $Sub } else { $script:testKey }
        $p = Get-ItemProperty -LiteralPath $path -Name $Name -ErrorAction SilentlyContinue
        if ($p) { $p.$Name } else { $null }
    }
    function script:Get-TestRows([string[]]$Names) {
        $states = foreach ($n in $Names) {
            $row = $script:catalogue | Where-Object { $_.Id -eq "test:$n" }
            if (-not $row) { throw "No fixture row test:$n." }
            Get-FpsRowState -Row $row
        }
        , @($states)
    }
    function script:Invoke-TestApply([string[]]$Names, [string]$Language = 'en') {
        Invoke-FpsApply -Rows (Get-TestRows $Names) -Language $Language
    }
    function script:Get-ResultRow($Result, [string]$RowId) {
        @($Result.Rows) | Where-Object { $_.RowId -eq $RowId }
    }
    function script:Get-FixedText([string]$Name, [string]$Lang) {
        ($script:catalogue | Where-Object { $_.Id -eq "test:$Name" }).Data.fixed.$Lang
    }
    function script:New-TestRestorePoint([int]$Sequence, [datetime]$Time) {
        [pscustomobject]@{
            SequenceNumber   = [uint32]$Sequence
            CreationTime     = [Management.ManagementDateTimeConverter]::ToDmtfDateTime($Time)
            Description      = 'fixture point'
            RestorePointType = 0
            EventType        = 100
        }
    }
    # The folders a run could spill files into, by environment variable.
    $script:spillVars = 'TEMP', 'TMP', 'USERPROFILE', 'HOME', 'LOCALAPPDATA', 'APPDATA'
}

AfterAll {
    if (Test-Path -LiteralPath 'HKCU:\') {
        if ($script:testKey) { Remove-Item -LiteralPath $script:testKey -Recurse -Force -ErrorAction SilentlyContinue }
        $left = @(Get-ChildItem -LiteralPath 'HKCU:\Software\FpsTuneTest' -ErrorAction SilentlyContinue)
        if ($left.Count -eq 0) { Remove-Item -LiteralPath 'HKCU:\Software\FpsTuneTest' -Force -ErrorAction SilentlyContinue }
    }
    Remove-Item Env:\FPSTUNE_TEST_KEY -ErrorAction SilentlyContinue
}

Describe 'Invoke-FpsApply' -Tag 'NeedsWindows' -Skip:$script:noRegistry {
    BeforeEach {
        Reset-TestKey
        $script:probe = @{ Created = $false; LevelAtCheckpoint = $null }
        $script:rpTime = (Get-Date).AddHours(-2)
        $script:rpList = @(New-TestRestorePoint 41 $script:rpTime)
        Mock Get-ComputerRestorePoint { $script:rpList }
        Mock Checkpoint-Computer { throw 'Checkpoint-Computer must not run in this test.' }
        Mock Get-FpsRegistryNumber { $null }    # capability: unknown, whatever this PC says
    }

    Context 'which rows are applied' {
        It 'applies a will-fix row' {
            (Get-TestRows ok)[0].Class | Should -Be 'will-fix'
            $r = Invoke-TestApply ok
            (Get-ResultRow $r 'test:ok').Status | Should -Be 'fixed'
            Get-TestValue Level | Should -Be 1
        }

        It 'never applies a <Class> row' -ForEach @(
            @{ Class = 'already-right'; Gate = 1; Guard = 1 }
            @{ Class = 'not-applicable'; Gate = 0; Guard = 0 }
            @{ Class = 'unreadable'; Gate = 1; Guard = $null }
        ) {
            Set-TestValue Gate $Gate
            if ($null -eq $Guard) { Remove-ItemProperty -LiteralPath $script:testKey -Name Guard } else { Set-TestValue Guard $Guard }
            (Get-TestRows untouched)[0].Class | Should -Be $Class
            $r = Invoke-TestApply untouched, ok
            Get-TestValue Touched | Should -BeNullOrEmpty
            @(Get-ResultRow $r 'test:untouched' | Where-Object { $_.Status -in 'fixed', 'failed' }).Count | Should -Be 0
            (Get-ResultRow $r 'test:ok').Status | Should -Be 'fixed'
        }

        It 'reads row data from the detect state Entry' {
            $s = (Get-TestRows ok)[0]
            $s.Entry | Should -Not -BeNullOrEmpty
            $s.Entry.Id | Should -Be 'test:ok'
            $s.Entry.Data.apply | Should -Not -BeNullOrEmpty
        }

        It 'fails closed for a will-fix state without Entry' {
            $bare = (Get-TestRows ok)[0] | Select-Object -Property * -ExcludeProperty Entry
            $bare.PSObject.Properties['Entry'] | Should -BeNullOrEmpty
            $bare.Class | Should -Be 'will-fix'
            $r = Invoke-FpsApply -Rows @($bare)
            $row = Get-ResultRow $r 'test:ok'
            $row.Status | Should -Be 'failed'
            $row.Reason | Should -Be 'no-entry'
            Get-TestValue Level | Should -Be 7340
        }

        It 'never applies a manual row' {
            (Get-TestRows manual)[0].Class | Should -Be 'manual'
            $r = Invoke-TestApply manual, ok
            @(Get-ResultRow $r 'test:manual' | Where-Object { $_.Status -in 'fixed', 'failed' }).Count | Should -Be 0
            (Get-ResultRow $r 'test:ok').Status | Should -Be 'fixed'
        }
    }

    Context 'restore point' {
        It 'reuses the newest point when it is less than 24 h old and reports its time' {
            $script:rpList = @(
                New-TestRestorePoint 40 ((Get-Date).AddHours(-30))
                New-TestRestorePoint 41 $script:rpTime
            )
            $r = Invoke-TestApply ok
            Should -Invoke Checkpoint-Computer -Times 0 -Exactly
            $r.Stopped | Should -BeFalse
            $r.RestorePoint.Reused | Should -BeTrue
            [int]$r.RestorePoint.SequenceNumber | Should -Be 41
            $r.RestorePoint.Time | Should -BeOfType [datetime]
            [math]::Abs(($r.RestorePoint.Time - $script:rpTime).TotalSeconds) | Should -BeLessThan 2
            Get-TestValue Level | Should -Be 1
        }

        It 'creates one before the first write when the newest is <Hours> h old, confirmed by a new sequence number' -ForEach @(
            @{ Hours = 25 }
            @{ Hours = 200 }
        ) {
            $script:rpList = @(New-TestRestorePoint 41 ((Get-Date).AddHours(-$Hours)))
            Mock Get-ComputerRestorePoint {
                if ($script:probe.Created) { @($script:rpList) + @(New-TestRestorePoint 42 (Get-Date)) } else { $script:rpList }
            }
            Mock Checkpoint-Computer {
                $script:probe.LevelAtCheckpoint = Get-TestValue Level
                $script:probe.Created = $true
            }
            $r = Invoke-TestApply ok
            Should -Invoke Checkpoint-Computer -Times 1 -Exactly
            $script:probe.LevelAtCheckpoint | Should -Be 7340
            $r.Stopped | Should -BeFalse
            $r.RestorePoint.Reused | Should -BeFalse
            [int]$r.RestorePoint.SequenceNumber | Should -Be 42
            (Get-ResultRow $r 'test:ok').Status | Should -Be 'fixed'
        }

        It 'creates one when there is no restore point at all' {
            Mock Get-ComputerRestorePoint { if ($script:probe.Created) { New-TestRestorePoint 1 (Get-Date) } }
            Mock Checkpoint-Computer { $script:probe.Created = $true }
            $r = Invoke-TestApply ok
            Should -Invoke Checkpoint-Computer -Times 1 -Exactly
            $r.Stopped | Should -BeFalse
            [int]$r.RestorePoint.SequenceNumber | Should -Be 1
            Get-TestValue Level | Should -Be 1
        }

        It 'runs no apply command and says why when creation fails' {
            $script:rpList = @(New-TestRestorePoint 41 ((Get-Date).AddHours(-48)))
            Mock Checkpoint-Computer { throw 'The restore point could not be created.' }
            $r = Invoke-TestApply ok, reboot, order_c, instances
            Should -Invoke Checkpoint-Computer -Times 1 -Exactly
            $r.Stopped | Should -BeTrue
            $r.StopReason | Should -Be 'restore-point-failed'
            Get-TestValue Level | Should -Be 7340
            Get-TestValue Boot | Should -Be 0
            Get-TestValue OrdC | Should -Be 0
            Get-TestValue Order | Should -BeNullOrEmpty
            Get-TestValue On 'Items\a' | Should -Be 0
            @(@($r.Rows) | Where-Object { $_.Status -eq 'fixed' }).Count | Should -Be 0
        }

        It 'runs no apply command and says why when creation cannot be confirmed' {
            $script:rpList = @(New-TestRestorePoint 41 ((Get-Date).AddHours(-48)))
            Mock Checkpoint-Computer { $script:probe.Created = $true }
            $r = Invoke-TestApply ok, reboot
            Should -Invoke Checkpoint-Computer -Times 1 -Exactly
            $r.Stopped | Should -BeTrue
            $r.StopReason | Should -Be 'restore-point-unconfirmed'
            Get-TestValue Level | Should -Be 7340
            Get-TestValue Boot | Should -Be 0
            @(@($r.Rows) | Where-Object { $_.Status -eq 'fixed' }).Count | Should -Be 0
        }

        It 'runs no apply command when the restore points cannot be read' {
            Mock Get-ComputerRestorePoint { throw 'System Restore is turned off.' }
            Mock Checkpoint-Computer { throw 'System Restore is turned off.' }
            $r = Invoke-TestApply ok
            $r.Stopped | Should -BeTrue
            $r.StopReason | Should -Not -BeNullOrEmpty
            Get-TestValue Level | Should -Be 7340
        }
    }

    Context 'apply and verify per row' {
        It 'runs apply with $Target, verifies by detect and reports the en fixed sentence' {
            $r = Invoke-TestApply ok
            $row = Get-ResultRow $r 'test:ok'
            $row.Status | Should -Be 'fixed'
            $row.Message | Should -BeExactly (Get-FixedText ok 'en')
            $row.Reason | Should -BeNullOrEmpty
            Get-TestValue Level | Should -Be 1
        }

        It 'reports the tr fixed sentence when the language is tr' {
            $expected = 'Test d' + [char]0x00FC + 'zeyi art' + [char]0x0131 + 'k do' + [char]0x011F + 'ru.'
            (Get-FixedText ok 'tr') | Should -BeExactly $expected
            $r = Invoke-TestApply ok -Language tr
            (Get-ResultRow $r 'test:ok').Message | Should -BeExactly $expected
        }

        It 'reports the en fixed sentence whatever the UI culture is (<Ui>)' -ForEach @(
            @{ Ui = 'tr-TR' }
            @{ Ui = 'fr-FR' }
        ) {
            Mock Get-UICulture { New-Object Globalization.CultureInfo $Ui }
            $r = Invoke-TestApply ok -Language en
            (Get-ResultRow $r 'test:ok').Message | Should -BeExactly (Get-FixedText ok 'en')
        }

        It 'runs apply with each $Instance and its own $Target' {
            $r = Invoke-TestApply instances
            (Get-ResultRow $r 'test:instances@a').Status | Should -Be 'fixed'
            (Get-ResultRow $r 'test:instances@b').Status | Should -Be 'fixed'
            Get-TestValue On 'Items\a' | Should -Be 3
            Get-TestValue On 'Items\b' | Should -Be 4
        }

        It 'is failed with reason not-verified and the read value when detect still differs' {
            $r = Invoke-TestApply noverify
            $row = Get-ResultRow $r 'test:noverify'
            $row.Status | Should -Be 'failed'
            $row.Reason | Should -Be 'not-verified'
            $row.Current | Should -Be '4321'
            $row.Message | Should -Not -Be (Get-FixedText noverify 'en')
        }

        It 'is failed with reason apply-error when apply throws' {
            $r = Invoke-TestApply throws
            $row = Get-ResultRow $r 'test:throws'
            $row.Status | Should -Be 'failed'
            $row.Reason | Should -Be 'apply-error'
            Get-TestValue Thrower | Should -Be 0
        }

        It 'is failed with reason native-exit when a native command exits non-zero' {
            $r = Invoke-TestApply exitcode
            $row = Get-ResultRow $r 'test:exitcode'
            $row.Status | Should -Be 'failed'
            $row.Reason | Should -Be 'native-exit'
        }

        # U6b: the reason comes from a typed error of the Catalogue invoker
        # (error id FpsNativeExit), never from the wording of its message, which
        # is free text and may be localised or imitated by a command.
        It 'raises a typed FpsNativeExit error with the exit code when a native command exits non-zero' {
            $caught = $null
            try { $null = Invoke-FpsCommand -Command 'cmd.exe /c exit 5' } catch { $caught = $_ }
            $caught | Should -Not -BeNullOrEmpty
            $caught.FullyQualifiedErrorId | Should -BeExactly 'FpsNativeExit'
            $caught.Exception.Data['ExitCode'] | Should -Be 5
        }

        It 'is native-exit for the typed error whatever its message says' {
            $typed = New-Object Management.Automation.ErrorRecord (
                (New-Object InvalidOperationException 'Anderer Wortlaut, Code 7.'), 'FpsNativeExit', [Management.Automation.ErrorCategory]::NotSpecified, $null)
            # Pester 6: a call no filter matches fails, so other calls go to the real invoker.
            $script:realInvoke = ${function:Invoke-FpsCommand}
            Mock Invoke-FpsCommand { & $script:realInvoke @PesterBoundParameters }
            Mock Invoke-FpsCommand { throw $typed } -ParameterFilter { $Command -clike '*missing-item*' }
            $row = Get-ResultRow (Invoke-TestApply throws) 'test:throws'
            $row.Status | Should -Be 'failed'
            $row.Reason | Should -Be 'native-exit'
        }

        It 'is apply-error, not native-exit, for an untyped error that imitates the exit message' {
            $script:realInvoke = ${function:Invoke-FpsCommand}
            Mock Invoke-FpsCommand { & $script:realInvoke @PesterBoundParameters }
            Mock Invoke-FpsCommand { throw 'A native command exited with code 9.' } -ParameterFilter { $Command -clike '*missing-item*' }
            $row = Get-ResultRow (Invoke-TestApply throws) 'test:throws'
            $row.Status | Should -Be 'failed'
            $row.Reason | Should -Be 'apply-error'
        }

        It 'keeps applying the other rows after a failure' {
            $r = Invoke-TestApply throws, exitcode, noverify, ok, reboot
            (Get-ResultRow $r 'test:throws').Status | Should -Be 'failed'
            (Get-ResultRow $r 'test:exitcode').Status | Should -Be 'failed'
            (Get-ResultRow $r 'test:noverify').Status | Should -Be 'failed'
            (Get-ResultRow $r 'test:ok').Status | Should -Be 'fixed'
            (Get-ResultRow $r 'test:reboot').Status | Should -Be 'fixed'
            Get-TestValue Level | Should -Be 1
            Get-TestValue Boot | Should -Be 1
        }

        It 'sets RebootNeeded when a restart=reboot row is applied' {
            $r = Invoke-TestApply ok, reboot
            (Get-ResultRow $r 'test:reboot').Status | Should -Be 'fixed'
            $r.RebootNeeded | Should -BeTrue
        }

        It 'leaves RebootNeeded false when no restart=reboot row is applied' {
            $r = Invoke-TestApply ok
            $r.RebootNeeded | Should -BeFalse
        }
    }

    Context 'after ordering' {
        It 'runs each row after the rows it names (input <Names>)' -ForEach @(
            @{ Names = @('order_a', 'order_b', 'order_c') }
            @{ Names = @('order_b', 'order_a', 'order_c') }
        ) {
            $r = Invoke-TestApply $Names
            Get-TestValue Order | Should -BeExactly 'cba'
            foreach ($n in 'a', 'b', 'c') { (Get-ResultRow $r "test:order_$n").Status | Should -Be 'fixed' }
        }

        It 'still runs a row whose named row is not being applied' {
            Set-TestValue OrdB 1
            (Get-TestRows order_b)[0].Class | Should -Be 'already-right'
            $r = Invoke-TestApply order_a, order_b, order_c
            (Get-ResultRow $r 'test:order_a').Status | Should -Be 'fixed'
            (Get-ResultRow $r 'test:order_c').Status | Should -Be 'fixed'
            ((Get-TestValue Order).ToCharArray() | Sort-Object) -join '' | Should -BeExactly 'ac'
        }
    }

    Context 'journal' {
        It 'records the restore point first, then apply and verify per row' {
            $r = Invoke-TestApply ok, noverify
            $entries = @($r.Journal)
            $entries.Count | Should -BeGreaterThan 0
            $entries[0].Phase | Should -Be 'restore-point'
            foreach ($id in 'test:ok', 'test:noverify') {
                @($entries | Where-Object { $_.Id -eq $id -and $_.Phase -eq 'apply' }).Count | Should -Be 1
                @($entries | Where-Object { $_.Id -eq $id -and $_.Phase -eq 'verify' }).Count | Should -Be 1
            }
        }

        It 'gives every entry Id, Phase, Outcome, DurationMs and Reason' {
            $r = Invoke-TestApply ok, throws
            foreach ($e in @($r.Journal)) {
                $names = @($e.PSObject.Properties | ForEach-Object { $_.Name })
                foreach ($required in 'Id', 'Phase', 'Outcome', 'DurationMs', 'Reason') { $names | Should -Contain $required }
                $e.DurationMs | Should -BeOfType [System.ValueType]
                [double]$e.DurationMs | Should -BeGreaterOrEqual 0
            }
        }

        It 'carries the reason class of a failure' {
            $r = Invoke-TestApply ok, noverify, throws, exitcode
            $entries = @($r.Journal)
            ($entries | Where-Object { $_.Id -eq 'test:ok' -and $_.Phase -eq 'verify' }).Outcome | Should -Be 'ok'
            ($entries | Where-Object { $_.Id -eq 'test:noverify' -and $_.Phase -eq 'verify' }).Outcome | Should -Be 'failed'
            ($entries | Where-Object { $_.Id -eq 'test:noverify' -and $_.Phase -eq 'verify' }).Reason | Should -Be 'not-verified'
            ($entries | Where-Object { $_.Id -eq 'test:throws' -and $_.Phase -eq 'apply' }).Reason | Should -Be 'apply-error'
            ($entries | Where-Object { $_.Id -eq 'test:exitcode' -and $_.Phase -eq 'apply' }).Reason | Should -Be 'native-exit'
        }

        It 'holds no previous or current value' {
            $r = Invoke-TestApply ok, noverify
            $entries = @($r.Journal)
            $entries.Count | Should -BeGreaterThan 0
            foreach ($e in $entries) {
                foreach ($p in $e.PSObject.Properties) {
                    # Folded with the invariant culture: a case-insensitive regex would
                    # miss an upper-case I under tr-TR.
                    $p.Name.ToLowerInvariant() | Should -Not -MatchExactly 'value|previous|prev|old|before|current|target'
                    $text = "$($p.Value)"
                    foreach ($sentinel in '7340', '9876', '4321') { $text | Should -Not -Match $sentinel }
                }
            }
        }

        # Hermetic: TEMP, TMP, USERPROFILE, HOME, LOCALAPPDATA and APPDATA point at
        # fresh empty folders of this test only, so parallel runs and other tools
        # cannot touch what is asserted. The repository is not listed here: the
        # static gate rule FS1 (runtime/gate.ps1) binds "the runtime writes no file".
        It 'writes no file to TEMP, TMP, USERPROFILE, HOME, LOCALAPPDATA or APPDATA during a run' {
            $saved = @{}
            $folders = @{}
            foreach ($name in $script:spillVars) {
                $saved[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
                $folder = Join-Path $TestDrive ("spill-$name-" + [guid]::NewGuid().ToString('N'))
                New-Item -ItemType Directory -Path $folder | Out-Null
                $folders[$name] = $folder
            }
            try {
                foreach ($name in $script:spillVars) { [Environment]::SetEnvironmentVariable($name, $folders[$name], 'Process') }
                $r = Invoke-TestApply ok, noverify, throws, reboot, instances
            }
            finally {
                foreach ($name in $script:spillVars) { [Environment]::SetEnvironmentVariable($name, $saved[$name], 'Process') }
            }
            @($r.Journal).Count | Should -BeGreaterThan 0
            foreach ($name in $script:spillVars) {
                $left = @(Get-ChildItem -LiteralPath $folders[$name] -Recurse -Force -ErrorAction Stop | ForEach-Object { $_.FullName })
                $left | Should -BeNullOrEmpty -Because "`$env:$name pointed at $($folders[$name]) during the run"
            }
        }
    }
}

# Rows built in memory: their commands touch only $global:FpsMem, so these
# tests need no registry and run on every PowerShell. The restore-point
# cmdlets and the registry reader behind Get-FpsRestoreCapability are mocked.
Describe 'Apply and revert of in-memory rows' {
    BeforeAll {
        # A row named N reads and writes $global:FpsMem[N]; target 1, revert 0.
        function script:New-MemRow([string]$Name, [hashtable]$Data = @{}) {
            $base = @{
                kind   = 'tweak'
                title  = @{ en = "Row $Name"; tr = "Row $Name tr" }
                fixed  = @{ en = "Fixed $Name."; tr = "Tamam $Name." }
                risk   = 'safe'
                detect = "`$global:FpsMem['$Name']"
                target = @{ value = 1 }
                apply  = "`$global:FpsMem['$Name'] = `$Target"
                revert = "`$global:FpsMem['$Name'] = 0"
            }
            foreach ($key in $Data.Keys) {
                if ($null -eq $Data[$key]) { $base.Remove($key) } else { $base[$key] = $Data[$key] }
            }
            [pscustomobject]@{
                Id = "mem:$Name"; Category = 'mem'; Name = $Name; Path = $null
                Data = ($base | ConvertTo-Json -Depth 6 | ConvertFrom-Json)
            }
        }
        function script:Get-MemStates([object[]]$Entries) {
            , @(foreach ($e in $Entries) { Get-FpsRowState -Row $e })
        }
        function script:Get-MemResult($Result, [string]$Name) {
            @($Result.Rows) | Where-Object { $_.RowId -ceq "mem:$Name" }
        }
        function script:Get-ReasonString([string]$Language, [string]$Code) {
            $path = Join-Path $PSScriptRoot "../strings/$Language.json"
            $json = [IO.File]::ReadAllText($path, (New-Object Text.UTF8Encoding($false))) | ConvertFrom-Json
            $p = $json.PSObject.Properties["apply.reason.$Code"]
            if ($p) { [string]$p.Value } else { $null }
        }
    }
    BeforeEach {
        $global:FpsMem = @{}
        $script:probe = @{ Created = $false }
        $script:rpList = @([pscustomobject]@{ SequenceNumber = [uint32]41; CreationTime = (Get-Date).AddHours(-2) })
        Mock Get-ComputerRestorePoint { $script:rpList }
        Mock Checkpoint-Computer { throw 'Checkpoint-Computer must not run in this test.' }
        Mock Get-FpsRegistryNumber { $null }    # capability: unknown
    }
    AfterAll { Remove-Variable -Name FpsMem -Scope Global -ErrorAction SilentlyContinue }

    Context 'reason codes and their text' {
        It 'has an en and a tr sentence for the code <_>' -ForEach @(
            'no-entry', 'apply-error', 'native-exit', 'not-verified', 'after-cycle', 'no-restore-point',
            'restore-point-disabled', 'restore-point-failed', 'restore-point-unconfirmed',
            'no-revert', 'revert-error', 'revert-unreadable', 'revert-no-change', 'cleanup-none', 'game-running'
        ) {
            $script:FpsApplyReasonCodes | Should -Contain $_
            $en = Get-ReasonString en $_
            $tr = Get-ReasonString tr $_
            $en | Should -Not -BeNullOrEmpty
            $tr | Should -Not -BeNullOrEmpty
            $tr | Should -Not -BeExactly $en
            Get-FpsReasonText -Code $_ -Language en | Should -BeExactly $en
            Get-FpsReasonText -Code $_ -Language tr | Should -BeExactly $tr
        }

        It 'declares exactly the codes the strings carry, in both languages' {
            foreach ($language in 'en', 'tr') {
                $path = Join-Path $PSScriptRoot "../strings/$language.json"
                $json = [IO.File]::ReadAllText($path, (New-Object Text.UTF8Encoding($false))) | ConvertFrom-Json
                $keys = @($json.PSObject.Properties | ForEach-Object { $_.Name } | Where-Object { $_.StartsWith('apply.reason.', [StringComparison]::Ordinal) })
                $codes = @($keys | ForEach-Object { $_.Substring('apply.reason.'.Length) } | Sort-Object)
                ($codes -join ',') | Should -BeExactly ((@($script:FpsApplyReasonCodes) | Sort-Object) -join ',')
            }
        }

        It 'emits no reason code that is not declared' {
            # Every -Reason '<code>' and Reason = '<code>' literal in Apply.ps1.
            $text = [IO.File]::ReadAllText((Join-Path $PSScriptRoot '../Apply.ps1'))
            $found = @([regex]::Matches($text, "(?:-Reason|Reason\s*=|-ErrorReason)\s+'([a-z-]+)'") | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
            $found.Count | Should -BeGreaterThan 8
            foreach ($code in $found) { $script:FpsApplyReasonCodes | Should -Contain $code }
        }
    }

    Context 'preflight: a running game or launcher (#113)' {
        BeforeAll {
            # GameConfig.ps1 is not loaded here: the seam is the one function Apply calls.
            function script:Get-FpsGameRunState { param([string]$Game) }
            function script:Get-GameStates {
                foreach ($n in 'a', 'b', 'c', 'd') { $global:FpsMem[$n] = 0 }
                $mw4 = New-MemRow 'a'; $mw4.Id = 'game_mw4:a'
                $steam = New-MemRow 'b' @{ game = 'steam' }
                $hots = New-MemRow 'c'; $hots.Id = 'game_hots:c'
                Get-MemStates @($mw4, $steam, $hots, (New-MemRow 'd'))
            }
        }

        It 'skips the settings of what runs with the reason game-running, writes nothing for them, fixes the rest' {
            Mock Get-FpsGameRunState { [pscustomobject]@{ State = $(if ($Game -ceq 'mw4' -or $Game -ceq 'steam') { 'running' } else { 'not-running' }) } }
            $result = Invoke-FpsApply -Rows (Get-GameStates) -Language tr
            foreach ($id in 'game_mw4:a', 'mem:b') {
                $row = @($result.Rows | Where-Object { $_.RowId -ceq $id })[0]
                $row.Status | Should -BeExactly 'skipped'
                $row.Reason | Should -BeExactly 'game-running'
                $row.Message | Should -BeExactly (Get-ReasonString tr 'game-running')
            }
            $global:FpsMem['a'] | Should -Be 0
            $global:FpsMem['b'] | Should -Be 0
            @($result.Rows | Where-Object { $_.Status -ceq 'fixed' } | ForEach-Object { $_.RowId }) | Should -Be @('game_hots:c', 'mem:d')
            @($result.Journal | Where-Object { $_.Reason -ceq 'game-running' }).Count | Should -Be 2
        }

        It 'does not skip a game that is closed or whose state cannot be told (the writer decides)' {
            Mock Get-FpsGameRunState { if ($Game -ceq 'mw4') { throw 'no process list' }; [pscustomobject]@{ State = 'unknown' } }
            $result = Invoke-FpsApply -Rows (Get-GameStates) -Language en
            @($result.Rows | Where-Object { $_.Status -ceq 'fixed' }).Count | Should -Be 4
        }

        It 'takes no restore point when every setting to fix is skipped' {
            Mock Get-FpsGameRunState { [pscustomobject]@{ State = 'running' } }
            $all = Get-GameStates
            $states = @($all | Where-Object { $_.Id -cne 'mem:d' })
            $result = Invoke-FpsApply -Rows $states -Language en
            $result.RestorePointState | Should -BeExactly 'not-needed'
            Should -Invoke Get-ComputerRestorePoint -Times 0
        }

        It 'asks about no process when no setting belongs to a game' {
            Mock Get-FpsGameRunState { throw 'must not be asked' }
            $global:FpsMem['d'] = 0
            (Invoke-FpsApply -Rows (Get-MemStates @(New-MemRow 'd')) -Language en).Rows[0].Status | Should -BeExactly 'fixed'
            Should -Invoke Get-FpsGameRunState -Times 0
        }
    }

    Context 'cleanup rows' {
        BeforeAll {
            # A cleanup row named N: detect reads $global:FpsMem[N] (bytes), apply sets it to 0.
            function script:New-CleanRow([string]$Name, [hashtable]$Data = @{}) {
                $all = @{ kind = 'cleanup'; default = $true; target = $null; revert = $null; fixed = $null; apply = "`$global:FpsMem['$Name'] = 0" }
                foreach ($key in $Data.Keys) { $all[$key] = $Data[$key] }
                New-MemRow $Name $all
            }
        }
        BeforeEach { Mock Get-FpsFreeBytes { 100 } }

        It 'deletes, measures again and says how much was freed (<Language>)' -ForEach @(
            @{ Language = 'en'; Text = 'Row c: 1.5 GB freed.' }, @{ Language = 'tr'; Text = 'Row c tr: 1.5 GB bo' + [char]0x015F + 'alt' + [char]0x0131 + 'ld' + [char]0x0131 + '.' }
        ) {
            $global:FpsMem['c'] = 1610612736
            $r = Invoke-FpsApply -Rows (Get-MemStates @(New-CleanRow c)) -Language $Language
            $row = Get-MemResult $r c
            $row.Status | Should -BeExactly 'fixed'
            $row.Message | Should -BeExactly $Text
            $global:FpsMem['c'] | Should -Be 0
        }

        It 'reports the difference, not the first reading, when some files stay' {
            $global:FpsMem['c'] = 300MB
            $r = Invoke-FpsApply -Rows (Get-MemStates @(New-CleanRow c @{ apply = "`$global:FpsMem['c'] = 100MB" }))
            (Get-MemResult $r c).Message | Should -BeExactly 'Row c: 200 MB freed.'
        }

        It 'carries the measured bytes on the result, and none when nothing was measured' {
            $global:FpsMem['c'] = 300MB
            $r = Invoke-FpsApply -Rows (Get-MemStates @(New-CleanRow c @{ apply = "`$global:FpsMem['c'] = 100MB" }))
            (Get-MemResult $r c).Freed | Should -Be 200MB
            # A tool did the work and the free space did not grow: no size is claimed.
            $r = Invoke-FpsApply -Rows (Get-MemStates @(New-CleanRow t @{ detect = '-1'; apply = '$unused = 1' }))
            (Get-MemResult $r t).Status | Should -BeExactly 'fixed'
            (Get-MemResult $r t).Freed | Should -Be 0
            $global:FpsMem['a'] = 0
            (Get-MemResult (Invoke-FpsApply -Rows (Get-MemStates @(New-MemRow a))) a).Freed | Should -Be 0
        }

        It 'takes no restore point for cleanup rows alone' {
            $global:FpsMem['c'] = 5MB
            $r = Invoke-FpsApply -Rows (Get-MemStates @(New-CleanRow c))
            Should -Invoke Get-ComputerRestorePoint -Times 0 -Exactly
            $r.RestorePointState | Should -BeExactly 'not-needed'
        }

        It 'is not fixed with cleanup-none when nothing could be deleted' {
            $global:FpsMem['c'] = 5MB
            $r = Invoke-FpsApply -Rows (Get-MemStates @(New-CleanRow c @{ apply = '$unused = 1' })) -Language tr
            $row = Get-MemResult $r c
            $row.Status | Should -BeExactly 'failed'
            $row.Reason | Should -BeExactly 'cleanup-none'
            $row.Message | Should -BeExactly (Get-ReasonString tr 'cleanup-none')
        }

        It 'reports the free-space difference of the volume for a row that cannot measure first (-1)' {
            $script:free = 1000
            Mock Get-FpsFreeBytes { $script:free }
            $r = Invoke-FpsApply -Rows (Get-MemStates @(New-CleanRow t @{ detect = '-1'; apply = '$script:free = 1000 + 2GB' }))
            (Get-MemResult $r t).Status | Should -BeExactly 'fixed'
            (Get-MemResult $r t).Message | Should -BeExactly 'Row t: 2.0 GB freed.'
        }

        It 'measures the gain on the row''s own volume when the row names one' {
            $script:freeOn = @{ 'C:' = 1000; 'D:' = 5000 }
            $env:SystemDrive = 'C:'
            Mock Get-FpsFreeBytes { $script:freeOn[$Drive] }
            $row = New-CleanRow t @{ detect = '-1'; volume = '''D:'''; apply = '$script:freeOn[''D:''] += 3GB' }
            $r = Invoke-FpsApply -Rows (Get-MemStates @($row))
            (Get-MemResult $r t).Message | Should -BeExactly 'Row t: 3.0 GB freed.'
            Should -Invoke Get-FpsFreeBytes -Times 2 -Exactly -ParameterFilter { $Drive -ceq 'D:' }
            Should -Invoke Get-FpsFreeBytes -Times 0 -Exactly -ParameterFilter { $Drive -cne 'D:' }
        }

        It 'prints no size, and still runs, when the row''s volume cannot be told' {
            Mock Get-FpsFreeBytes { 1000 }
            $row = New-CleanRow t @{ detect = '-1'; volume = 'throw ''no volume'''; apply = '$unused = 1' }
            $r = Invoke-FpsApply -Rows (Get-MemStates @($row))
            (Get-MemResult $r t).Status | Should -BeExactly 'fixed'
            (Get-MemResult $r t).Message | Should -BeExactly 'Row t: done.'
            Should -Invoke Get-FpsFreeBytes -Times 0 -Exactly
        }

        It 'prints no size when none was measured' {
            Mock Get-FpsFreeBytes { $null }
            $r = Invoke-FpsApply -Rows (Get-MemStates @(New-CleanRow t @{ detect = '-1'; apply = '$unused = 1' }))
            (Get-MemResult $r t).Status | Should -BeExactly 'fixed'
            (Get-MemResult $r t).Message | Should -BeExactly 'Row t: done.'
        }

        It 'is never touched by revert' {
            $global:FpsMem['c'] = 0
            $global:FpsMem['d'] = 9
            $s = Get-MemStates @((New-CleanRow c), (New-CleanRow d))
            ($s | ForEach-Object { $_.Class }) | Should -Be @('already-right', 'cleanup')
            @((Invoke-FpsRevert -Rows $s).Rows).Count | Should -Be 0
        }
    }

    Context 'which rows run' {
        It 'calls -OnRow once per result row, as each one finishes, in result order' {
            $global:FpsMem['a'] = 0
            $global:FpsMem['b'] = 0
            $bad = New-MemRow 'bad' @{ apply = 'throw "boom"' }
            $global:FpsMem['bad'] = 0
            $script:seen = New-Object 'Collections.Generic.List[string]'
            $onRow = { param($Row) $script:seen.Add("$($Row.RowId)=$($Row.Status) b=$($global:FpsMem['b'])") }
            $r = Invoke-FpsApply -Rows (Get-MemStates @((New-MemRow 'a'), $bad, (New-MemRow 'b'))) -OnRow $onRow
            $script:seen | Should -Be @('mem:a=fixed b=0', 'mem:bad=failed b=0', 'mem:b=fixed b=1')
            @($r.Rows | ForEach-Object { $_.RowId }) | Should -Be @('mem:a', 'mem:bad', 'mem:b')
        }

        It 'calls -OnRow for the rows a missing restore point skipped' {
            $global:FpsMem['a'] = 0
            $script:rpList = @()
            Mock Checkpoint-Computer { throw 'off' }
            $script:seen = New-Object 'Collections.Generic.List[string]'
            $r = Invoke-FpsApply -Rows (Get-MemStates @((New-MemRow 'a'))) -OnRow { param($Row) $script:seen.Add("$($Row.RowId)=$($Row.Status)") }
            $r.Stopped | Should -BeTrue
            $script:seen | Should -Be @('mem:a=skipped')
        }

        # Contract: Apply does not choose by risk. It applies every will-fix row
        # it is handed. The main flow decides what to hand over: safe, low and
        # moderate rows first, advanced rows only after a second confirmation.
        It 'applies a will-fix row of every risk level it is handed' {
            $entries = foreach ($risk in 'safe', 'low', 'moderate', 'advanced') {
                $global:FpsMem[$risk] = 0
                $extra = @{ risk = $risk }
                if ($risk -ceq 'advanced') { $extra['riskNote'] = @{ en = 'Note.'; tr = 'Not.' } }
                New-MemRow $risk $extra
            }
            $r = Invoke-FpsApply -Rows (Get-MemStates $entries)
            foreach ($risk in 'safe', 'low', 'moderate', 'advanced') {
                (Get-MemResult $r $risk).Status | Should -BeExactly 'fixed'
                $global:FpsMem[$risk] | Should -Be 1
            }
            @($r.Rows).Count | Should -Be 4
        }

        It 'applies only the rows it is handed' {
            $global:FpsMem['a'] = 0
            $global:FpsMem['b'] = 0
            $states = Get-MemStates @((New-MemRow a), (New-MemRow b @{ risk = 'advanced'; riskNote = @{ en = 'N.'; tr = 'N tr.' } }))
            $r = Invoke-FpsApply -Rows @($states | Where-Object { $_.Risk -cne 'advanced' })
            @($r.Rows).Count | Should -Be 1
            $global:FpsMem['a'] | Should -Be 1
            $global:FpsMem['b'] | Should -Be 0
        }

        It 'leaves an already-right row alone' {
            $global:FpsMem['a'] = 1
            $r = Invoke-FpsApply -Rows (Get-MemStates @(New-MemRow a @{ apply = "`$global:FpsMem['touched'] = 1" }))
            @($r.Rows).Count | Should -Be 0
            $global:FpsMem.ContainsKey('touched') | Should -BeFalse
            $r.RestorePointState | Should -BeExactly 'not-needed'
            Should -Invoke Get-ComputerRestorePoint -Times 0 -Exactly
        }

        It 'fails closed for a will-fix state without <Property>' -ForEach @(
            @{ Property = 'Entry' }, @{ Property = 'TargetValue' }
        ) {
            $global:FpsMem['a'] = 0
            $bare = (Get-MemStates @(New-MemRow a))[0] | Select-Object -Property * -ExcludeProperty $Property
            $r = Invoke-FpsApply -Rows @($bare)
            (Get-MemResult $r a).Status | Should -BeExactly 'failed'
            (Get-MemResult $r a).Reason | Should -BeExactly 'no-entry'
            $global:FpsMem['a'] | Should -Be 0
        }
    }

    Context 'the target reaches the commands with its type' {
        It 'hands a false target to apply as a bool' {
            $global:FpsMem['flag'] = $true
            $s = Get-MemStates @(New-MemRow flag @{ target = @{ value = $false } })
            $s[0].Class | Should -BeExactly 'will-fix'
            $r = Invoke-FpsApply -Rows $s
            (Get-MemResult $r flag).Status | Should -BeExactly 'fixed'
            $global:FpsMem['flag'] | Should -BeOfType [bool]
            $global:FpsMem['flag'] | Should -BeFalse
        }

        It 'hands a false target to revert as a bool' {
            $global:FpsMem['flag'] = $false
            $s = Get-MemStates @(New-MemRow flag @{ target = @{ value = $false }; revert = "`$global:FpsMem['seen'] = `$Target; `$global:FpsMem['flag'] = `$true" })
            $null = Invoke-FpsRevert -Rows $s
            $global:FpsMem['seen'] | Should -BeOfType [bool]
            $global:FpsMem['seen'] | Should -BeFalse
        }

        It 'hands a numeric target to apply as a number' {
            $global:FpsMem['n'] = 0
            $null = Invoke-FpsApply -Rows (Get-MemStates @(New-MemRow n @{ target = @{ value = 7 } }))
            $global:FpsMem['n'] | Should -Not -BeOfType [string]
            $global:FpsMem['n'] | Should -Be 7
        }
    }

    Context 'language comes in as -Language' {
        It 'has no Get-FpsApplyLanguage and never asks for the UI culture' {
            Get-Command Get-FpsApplyLanguage -ErrorAction SilentlyContinue | Should -BeNullOrEmpty
            Mock Get-UICulture { throw 'Apply must not read the UI culture.' }
            $global:FpsMem['a'] = 0
            $r = Invoke-FpsApply -Rows (Get-MemStates @(New-MemRow a)) -Language tr
            (Get-MemResult $r a).Status | Should -BeExactly 'fixed'
        }

        It 'reports the fixed sentence in <Language>' -ForEach @(
            @{ Language = 'en'; Expected = 'Fixed a.' }
            @{ Language = 'tr'; Expected = 'Tamam a.' }
        ) {
            $global:FpsMem['a'] = 0
            $r = Invoke-FpsApply -Rows (Get-MemStates @(New-MemRow a)) -Language $Language
            (Get-MemResult $r a).Message | Should -BeExactly $Expected
            (Get-MemResult $r a).Reason | Should -BeNullOrEmpty
        }

        It 'defaults to English' {
            $global:FpsMem['a'] = 0
            (Get-MemResult (Invoke-FpsApply -Rows (Get-MemStates @(New-MemRow a))) a).Message | Should -BeExactly 'Fixed a.'
        }
    }

    Context 'every failure carries a code and its sentence, never the error text' {
        It 'is <Code> in <Language> when <Case>' -ForEach @(
            @{ Case = 'apply throws'; Code = 'apply-error'; Language = 'en'; Data = @{ apply = 'throw "secret exception text"' } }
            @{ Case = 'apply throws'; Code = 'apply-error'; Language = 'tr'; Data = @{ apply = 'throw "secret exception text"' } }
            @{ Case = 'the row has no apply'; Code = 'apply-error'; Language = 'en'; Data = @{ apply = $null } }
            @{ Case = 'detect still differs'; Code = 'not-verified'; Language = 'tr'; Data = @{ apply = '$unused = 1' } }
            @{ Case = 'detect throws after apply'; Code = 'not-verified'; Language = 'en'; Data = @{ apply = "`$global:FpsMem['a'] = `$null; `$global:FpsMem['boom'] = 1"; detect = "if (`$global:FpsMem['boom']) { throw 'secret exception text' }; `$global:FpsMem['a']" } }
        ) {
            $global:FpsMem['a'] = 0
            $r = Invoke-FpsApply -Rows (Get-MemStates @(New-MemRow a $Data)) -Language $Language
            $row = Get-MemResult $r a
            $row.Status | Should -BeExactly 'failed'
            $row.Reason | Should -BeExactly $Code
            $row.Message | Should -BeExactly (Get-ReasonString $Language $Code)
            $row.Message | Should -Not -Match 'secret'
        }

        It 'is native-exit for the typed error of the invoker' {
            $typed = New-Object Management.Automation.ErrorRecord (
                (New-Object InvalidOperationException 'secret exception text'), 'FpsNativeExit', [Management.Automation.ErrorCategory]::NotSpecified, $null)
            $global:FpsMem['a'] = 0
            $s = Get-MemStates @(New-MemRow a @{ apply = 'NATIVE' })
            Mock Invoke-FpsCommand { throw $typed } -ParameterFilter { $Command -ceq 'NATIVE' }
            $row = Get-MemResult (Invoke-FpsApply -Rows $s -Language tr) a
            $row.Reason | Should -BeExactly 'native-exit'
            $row.Message | Should -BeExactly (Get-ReasonString tr 'native-exit')
        }

        It 'keeps the raw error apart, in Detail' {
            $global:FpsMem['a'] = 0
            $r = Invoke-FpsApply -Rows (Get-MemStates @(New-MemRow a @{ apply = 'throw "secret exception text"' }))
            (Get-MemResult $r a).Detail | Should -Match 'secret exception text'
        }

        It 'is after-cycle for rows whose order can never be met, and still applies the rest' {
            foreach ($n in 'a', 'b', 'c') { $global:FpsMem[$n] = 0 }
            $s = Get-MemStates @((New-MemRow a @{ after = @('mem:b') }), (New-MemRow b @{ after = @('mem:a') }), (New-MemRow c))
            $r = Invoke-FpsApply -Rows $s -Language tr
            (Get-MemResult $r c).Status | Should -BeExactly 'fixed'
            foreach ($n in 'a', 'b') {
                (Get-MemResult $r $n).Reason | Should -BeExactly 'after-cycle'
                (Get-MemResult $r $n).Message | Should -BeExactly (Get-ReasonString tr 'after-cycle')
                $global:FpsMem[$n] | Should -Be 0
            }
        }

        It 'keeps the journal free of error text and values' {
            $global:FpsMem['a'] = 0
            $r = Invoke-FpsApply -Rows (Get-MemStates @(New-MemRow a @{ apply = 'throw "secret exception text"' }))
            foreach ($e in @($r.Journal)) {
                foreach ($p in $e.PSObject.Properties) { "$($p.Value)" | Should -Not -Match 'secret' }
            }
            (@($r.Journal) | Where-Object { $_.Id -ceq 'mem:a' }).Reason | Should -BeExactly 'apply-error'
        }
    }

    Context 'no success on failure (#130 U4)' {
        It 'a compound that threw after its first write is not fixed (<_>)' -ForEach 'en', 'tr' {
            $global:FpsMem['p'] = 0; $global:FpsMem['q'] = 0
            $row = New-MemRow pq @{
                restart = 'reboot'
                detect = "'' + `$global:FpsMem['p'] + ',' + `$global:FpsMem['q']"; target = @{ value = '1,1' }
                apply = "`$global:FpsMem['p'] = 1; throw 'secret exception text'; `$global:FpsMem['q'] = 1"
            }
            $r = Invoke-FpsApply -Rows (Get-MemStates @($row)) -Language $_
            $out = Get-MemResult $r pq
            $out.Status | Should -BeExactly 'failed'
            $out.Reason | Should -BeExactly 'apply-error'
            $out.Message | Should -BeExactly (Get-ReasonString $_ 'apply-error')
            $r.RebootNeeded | Should -BeFalse -Because 'a setting that was not fixed asks for no restart'
        }

        It 'a compound that wrote only one of its values is not fixed, and says what it reads now' {
            $global:FpsMem['p'] = 0; $global:FpsMem['q'] = 0
            $row = New-MemRow pq @{
                detect = "'' + `$global:FpsMem['p'] + ',' + `$global:FpsMem['q']"; target = @{ value = '1,1' }
                apply = "`$global:FpsMem['p'] = 1"
            }
            $out = Get-MemResult (Invoke-FpsApply -Rows (Get-MemStates @($row)) -Language tr) pq
            $out.Status | Should -BeExactly 'failed'
            $out.Reason | Should -BeExactly 'not-verified'
            $out.Message | Should -BeExactly (Get-ReasonString tr 'not-verified')
            $out.Current | Should -BeExactly '1,0'
        }

        It 'a tool that exits with an error code is not fixed, even when the value then reads right' {
            $global:FpsMem['a'] = 0
            $row = New-MemRow a @{ apply = "`$global:FpsMem['a'] = `$Target; `$global:LASTEXITCODE = 5" }
            $out = Get-MemResult (Invoke-FpsApply -Rows (Get-MemStates @($row)) -Language tr) a
            $global:FpsMem['a'] | Should -Be 1
            $out.Status | Should -BeExactly 'failed'
            $out.Reason | Should -BeExactly 'native-exit'
            $out.Message | Should -BeExactly (Get-ReasonString tr 'native-exit')
        }

        It 'a setting whose detect threw is unreadable, and Apply never touches it' {
            $global:FpsMem['a'] = 0
            $states = Get-MemStates @(New-MemRow a @{ detect = "throw 'secret exception text'" })
            $states[0].Class | Should -BeExactly 'unreadable'
            $r = Invoke-FpsApply -Rows $states -Language en
            @($r.Rows).Count | Should -Be 0
            $global:FpsMem['a'] | Should -Be 0
        }

        It 'an unexpected error inside one setting fails that setting only (<_>)' -ForEach 'en', 'tr' {
            $global:FpsMem['a'] = 0; $global:FpsMem['b'] = 0
            $states = Get-MemStates @((New-MemRow a), (New-MemRow b))
            $seen = New-Object 'Collections.Generic.List[string]'
            $script:realReadAgain = ${function:Read-FpsRowAgain}
            Mock Read-FpsRowAgain { & $script:realReadAgain @PesterBoundParameters }
            Mock Read-FpsRowAgain { throw 'secret exception text' } -ParameterFilter { $State.RowId -ceq 'mem:a' }
            $r = Invoke-FpsApply -Rows $states -Language $_ -OnRow { param($Row) $seen.Add("$($Row.RowId)=$($Row.Status)") }.GetNewClosure()
            $bad = Get-MemResult $r a
            $bad.Status | Should -BeExactly 'failed'
            $bad.Reason | Should -BeExactly 'apply-error'
            $bad.Message | Should -BeExactly (Get-ReasonString $_ 'apply-error')
            $bad.Message | Should -Not -Match 'secret'
            (Get-MemResult $r b).Status | Should -BeExactly 'fixed'
            $seen | Should -Be @('mem:a=failed', 'mem:b=fixed')
            (@($r.Journal) | Where-Object { $_.Id -ceq 'mem:a' -and $_.Outcome -ceq 'failed' }).Reason | Should -BeExactly 'apply-error'
        }
    }

    Context 'restore-point capability, known before any prompt' {
        It 'is <Expected> when the policy value is <Policy> and the session interval is <Interval>' -ForEach @(
            @{ Policy = $null; Interval = 1; Expected = 'enabled' }
            @{ Policy = 0; Interval = 1; Expected = 'enabled' }
            @{ Policy = $null; Interval = 0; Expected = 'disabled' }
            @{ Policy = 1; Interval = 1; Expected = 'disabled' }
            @{ Policy = 1; Interval = $null; Expected = 'disabled' }
            @{ Policy = $null; Interval = $null; Expected = 'unknown' }
        ) {
            Mock Get-FpsRegistryNumber { $Policy } -ParameterFilter { $Name -ceq 'DisableSR' }
            Mock Get-FpsRegistryNumber { $Interval } -ParameterFilter { $Name -ceq 'RPSessionInterval' }
            Get-FpsRestoreCapability | Should -BeExactly $Expected
        }

        It 'creates nothing and enables nothing while it looks' {
            Mock Get-FpsRegistryNumber { 0 }
            $null = Get-FpsRestoreCapability
            Should -Invoke Checkpoint-Computer -Times 0 -Exactly
            Should -Invoke Get-ComputerRestorePoint -Times 0 -Exactly
        }
    }

    Context 'restore point during apply' {
        BeforeEach { $global:FpsMem['a'] = 0 }

        It 'reuses a point under 24 h old' {
            $r = Invoke-FpsApply -Rows (Get-MemStates @(New-MemRow a))
            Should -Invoke Checkpoint-Computer -Times 0 -Exactly
            $r.Stopped | Should -BeFalse
            $r.RestorePointState | Should -BeExactly 'reused'
            $r.RestorePointReason | Should -BeNullOrEmpty
            $r.RestorePoint.Reused | Should -BeTrue
            [int]$r.RestorePoint.SequenceNumber | Should -Be 41
            $global:FpsMem['a'] | Should -Be 1
        }

        It 'creates one before the first write when the newest is 25 h old' {
            $script:rpList = @([pscustomobject]@{ SequenceNumber = [uint32]41; CreationTime = (Get-Date).AddHours(-25) })
            Mock Get-ComputerRestorePoint {
                if ($script:probe.Created) { @($script:rpList) + @([pscustomobject]@{ SequenceNumber = [uint32]42; CreationTime = (Get-Date) }) } else { $script:rpList }
            }
            Mock Checkpoint-Computer { $script:probe.ValueAtCheckpoint = $global:FpsMem['a']; $script:probe.Created = $true }
            $r = Invoke-FpsApply -Rows (Get-MemStates @(New-MemRow a))
            Should -Invoke Checkpoint-Computer -Times 1 -Exactly
            $script:probe.ValueAtCheckpoint | Should -Be 0
            $r.RestorePointState | Should -BeExactly 'created'
            [int]$r.RestorePoint.SequenceNumber | Should -Be 42
            $global:FpsMem['a'] | Should -Be 1
        }

        It 'stops with <Reason> and applies nothing when no point can be made and the caller did not allow going on' -ForEach @(
            @{ Reason = 'restore-point-failed'; Capability = 'unknown'; Creates = $false }
            @{ Reason = 'restore-point-failed'; Capability = 'enabled'; Creates = $false }
            @{ Reason = 'restore-point-unconfirmed'; Capability = 'unknown'; Creates = $true }
            @{ Reason = 'restore-point-disabled'; Capability = 'disabled'; Creates = $false }
            @{ Reason = 'restore-point-disabled'; Capability = 'disabled'; Creates = $true }
        ) {
            $script:rpList = @()
            Mock Get-FpsRestoreCapability { $Capability }
            if ($Creates) { Mock Checkpoint-Computer { } } else { Mock Checkpoint-Computer { throw 'secret exception text' } }
            $r = Invoke-FpsApply -Rows (Get-MemStates @(New-MemRow a)) -Language tr
            $r.Stopped | Should -BeTrue
            $r.StopReason | Should -BeExactly $Reason
            $r.StopMessage | Should -BeExactly (Get-ReasonString tr $Reason)
            $r.RestorePointState | Should -BeExactly 'unavailable'
            $r.RestorePointReason | Should -BeExactly $Reason
            $r.RestorePoint | Should -BeNullOrEmpty
            $row = Get-MemResult $r a
            $row.Status | Should -BeExactly 'skipped'
            $row.Reason | Should -BeExactly 'no-restore-point'
            $row.Message | Should -BeExactly (Get-ReasonString tr 'no-restore-point')
            $global:FpsMem['a'] | Should -Be 0
        }

        It 'stops when the restore points cannot even be listed' {
            Mock Get-ComputerRestorePoint { throw 'secret exception text' }
            $r = Invoke-FpsApply -Rows (Get-MemStates @(New-MemRow a))
            $r.Stopped | Should -BeTrue
            $r.StopReason | Should -BeExactly 'restore-point-failed'
            $global:FpsMem['a'] | Should -Be 0
        }

        It 'goes on without a point, and says so, when the caller allowed it (<Capability>)' -ForEach @(
            @{ Capability = 'disabled'; Reason = 'restore-point-disabled' }
            @{ Capability = 'unknown'; Reason = 'restore-point-failed' }
        ) {
            $script:rpList = @()
            Mock Get-FpsRestoreCapability { $Capability }
            Mock Checkpoint-Computer { throw 'System Restore is off.' }
            $r = Invoke-FpsApply -Rows (Get-MemStates @(New-MemRow a)) -AllowNoRestorePoint
            $r.Stopped | Should -BeFalse
            $r.StopReason | Should -BeNullOrEmpty
            $r.RestorePointState | Should -BeExactly 'unavailable'
            $r.RestorePointReason | Should -BeExactly $Reason
            $r.RestorePoint | Should -BeNullOrEmpty
            (Get-MemResult $r a).Status | Should -BeExactly 'fixed'
            $global:FpsMem['a'] | Should -Be 1
            $entry = @($r.Journal)[0]
            $entry.Phase | Should -BeExactly 'restore-point'
            $entry.Outcome | Should -BeExactly 'failed'
            $entry.Reason | Should -BeExactly $Reason
        }

        It 'still takes the point when it can, even if the caller allowed going on without one' {
            $script:rpList = @()
            Mock Get-ComputerRestorePoint { if ($script:probe.Created) { [pscustomobject]@{ SequenceNumber = [uint32]1; CreationTime = (Get-Date) } } }
            Mock Checkpoint-Computer { $script:probe.Created = $true }
            $r = Invoke-FpsApply -Rows (Get-MemStates @(New-MemRow a)) -AllowNoRestorePoint
            Should -Invoke Checkpoint-Computer -Times 1 -Exactly
            $r.RestorePointState | Should -BeExactly 'created'
            [int]$r.RestorePoint.SequenceNumber | Should -Be 1
        }

        It 'tries to take the point even when the capability reads disabled' {
            Mock Get-FpsRestoreCapability { 'disabled' }
            $r = Invoke-FpsApply -Rows (Get-MemStates @(New-MemRow a))
            $r.RestorePointState | Should -BeExactly 'reused'
        }

        It 'never turns System Protection on itself' {
            $text = [IO.File]::ReadAllText((Join-Path $PSScriptRoot '../Apply.ps1'))
            $tokens = $null
            $null = [Management.Automation.Language.Parser]::ParseInput($text, [ref]$tokens, [ref]$null)
            $words = @($tokens | ForEach-Object { $_.Text })
            $words | Should -Contain 'Checkpoint-Computer'
            foreach ($banned in 'Enable-ComputerRestore', 'Disable-ComputerRestore', 'vssadmin', 'vssadmin.exe', 'Set-ItemProperty', 'New-ItemProperty') {
                $words | Should -Not -Contain $banned
            }
        }
    }

    Context 'revert' {
        It 'round-trips: detect, apply, verify, revert, re-detect' {
            $global:FpsMem['a'] = 0
            $entry = New-MemRow a
            $s = Get-MemStates @($entry)
            $s[0].Class | Should -BeExactly 'will-fix'
            (Get-MemResult (Invoke-FpsApply -Rows $s) a).Status | Should -BeExactly 'fixed'
            (Get-MemStates @($entry))[0].Class | Should -BeExactly 'already-right'

            $r = Invoke-FpsRevert -Rows $s -Language tr
            $row = Get-MemResult $r a
            $row.Status | Should -BeExactly 'reverted'
            $row.Reason | Should -BeNullOrEmpty
            $row.Current | Should -BeExactly '0'
            $global:FpsMem['a'] | Should -Be 0
            (Get-MemStates @($entry))[0].Class | Should -BeExactly 'will-fix'
        }

        It 'runs revert with $Instance and $Target, then reads the row again (mocked invoker)' {
            $script:calls = New-Object System.Collections.Generic.List[object]
            $script:value = 1
            Mock Invoke-FpsCommand {
                $script:calls.Add([pscustomobject]@{ Command = $Command; Instance = $Instance; Target = $Target })
                if ($Command -ceq 'INSTANCES') { return [pscustomobject]@{ id = 'nic0'; label = 'Ethernet' } }
                if ($Command -ceq 'DETECT') { return $script:value }
                if ($Command -ceq 'REVERT') { $script:value = 0 }
            }
            $s = Get-MemStates @(New-MemRow m @{ instances = 'INSTANCES'; detect = 'DETECT'; apply = 'APPLY'; revert = 'REVERT' })
            $s[0].Class | Should -BeExactly 'already-right'
            $script:calls.Clear()

            $r = Invoke-FpsRevert -Rows $s
            @($r.Rows)[0].RowId | Should -BeExactly 'mem:m@nic0'
            @($r.Rows)[0].Status | Should -BeExactly 'reverted'
            ($script:calls | ForEach-Object { $_.Command }) -join ',' | Should -BeExactly 'REVERT,DETECT'
            $script:calls[0].Instance | Should -BeExactly 'nic0'
            $script:calls[0].Target | Should -Be 1
            $script:calls[1].Instance | Should -BeExactly 'nic0'
        }

        It 'reports a guard row (no revert field) as skipped with no-revert, not as failed' {
            $global:FpsMem['g'] = 1
            $r = Invoke-FpsRevert -Rows (Get-MemStates @(New-MemRow g @{ revert = $null })) -Language tr
            $row = Get-MemResult $r g
            $row.Status | Should -BeExactly 'skipped'
            $row.Reason | Should -BeExactly 'no-revert'
            $row.Message | Should -BeExactly (Get-ReasonString tr 'no-revert')
            $global:FpsMem['g'] | Should -Be 1
            @(@($r.Rows) | Where-Object { $_.Status -ceq 'failed' }).Count | Should -Be 0
        }

        It 'is <Status> with <Code> when <Case>' -ForEach @(
            @{ Case = 'revert throws'; Status = 'failed'; Code = 'revert-error'; Revert = 'throw "secret exception text"' }
            @{ Case = 'the row cannot be read afterwards'; Status = 'failed'; Code = 'revert-unreadable'; Revert = "`$global:FpsMem.Remove('a')" }
            @{ Case = 'the row still reads the target'; Status = 'unchanged'; Code = 'revert-no-change'; Revert = '$unused = 1' }
        ) {
            $global:FpsMem['a'] = 1
            $r = Invoke-FpsRevert -Rows (Get-MemStates @(New-MemRow a @{ revert = $Revert })) -Language tr
            $row = Get-MemResult $r a
            $row.Status | Should -BeExactly $Status
            $row.Reason | Should -BeExactly $Code
            $row.Message | Should -BeExactly (Get-ReasonString tr $Code)
            $row.Message | Should -Not -Match 'secret'
        }

        It 'leaves manual, not-applicable and unreadable rows alone' {
            $s = Get-MemStates @(
                (New-MemRow man @{ kind = 'manual' }),
                (New-MemRow gone @{ applicable = '$false' }),
                (New-MemRow dark @{ detect = 'throw "x"' })
            )
            $r = Invoke-FpsRevert -Rows $s
            @($r.Rows).Count | Should -Be 0
        }

        It 'undoes in the reverse of the apply order' {
            foreach ($n in 'a', 'b') { $global:FpsMem[$n] = 1 }
            $global:FpsMem['log'] = ''
            $s = Get-MemStates @(
                (New-MemRow a @{ after = @('mem:b'); revert = "`$global:FpsMem['a'] = 0; `$global:FpsMem['log'] += 'a'" }),
                (New-MemRow b @{ revert = "`$global:FpsMem['b'] = 0; `$global:FpsMem['log'] += 'b'" })
            )
            $null = Invoke-FpsRevert -Rows $s
            $global:FpsMem['log'] | Should -BeExactly 'ab'
        }

        It 'takes no restore point and journals revert then verify' {
            $global:FpsMem['a'] = 1
            $r = Invoke-FpsRevert -Rows (Get-MemStates @(New-MemRow a))
            Should -Invoke Get-ComputerRestorePoint -Times 0 -Exactly
            Should -Invoke Checkpoint-Computer -Times 0 -Exactly
            (@($r.Journal) | ForEach-Object { $_.Phase }) -join ',' | Should -BeExactly 'revert,verify'
            foreach ($e in @($r.Journal)) { $e.Outcome | Should -BeExactly 'ok' }
        }

        It 'sets RebootNeeded when a restart=reboot row is reverted' {
            $global:FpsMem['a'] = 1
            (Invoke-FpsRevert -Rows (Get-MemStates @(New-MemRow a @{ restart = 'reboot' }))).RebootNeeded | Should -BeTrue
            $global:FpsMem['a'] = 1
            (Invoke-FpsRevert -Rows (Get-MemStates @(New-MemRow a))).RebootNeeded | Should -BeFalse
        }
    }
}
