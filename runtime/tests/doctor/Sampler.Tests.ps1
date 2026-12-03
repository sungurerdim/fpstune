# The doctor's sampler core (#131 D1): the one CIM read, the game finder, the
# sampling loop and the statistics. CIM is mocked; nothing reads the machine
# except the block tagged NeedsWindows, which is skipped elsewhere.
BeforeDiscovery {
    $script:onWindows = ($env:OS -ceq 'Windows_NT')
}

Describe 'Doctor sampler' {
    BeforeAll {
        # The CIM and event cmdlets do not exist off Windows; a mock needs a command.
        if (-not (Get-Command Get-CimInstance -ErrorAction SilentlyContinue)) { function global:Get-CimInstance { param($ClassName, $Namespace, $Filter) } }
        if (-not (Get-Command Get-CimClass -ErrorAction SilentlyContinue)) { function global:Get-CimClass { param($ClassName, $Namespace) } }
        if (-not (Get-Command Get-WinEvent -ErrorAction SilentlyContinue)) { function global:Get-WinEvent { param($FilterHashtable) } }
        $script:doctorRoot = Join-Path $PSScriptRoot '../../doctor'
        . (Join-Path $script:doctorRoot 'Sampler.ps1')

        function New-Engine([int]$ProcessId, [string]$Type, [double]$Utilization, [string]$Luid = '0x00000000_0x0000C1A2', [int]$Engine = 0) {
            [pscustomobject]@{ Name = "pid_${ProcessId}_luid_${Luid}_phys_0_eng_${Engine}_engtype_$Type"; UtilizationPercentage = $Utilization }
        }
        function New-CimError([string]$Code) {
            $exception = New-Object Exception 'text in the system language'
            $exception | Add-Member -NotePropertyName NativeErrorCode -NotePropertyValue $Code
            $exception
        }
    }

    Context 'the CIM read' {
        It 'answers the rows of a class' {
            Mock Get-CimInstance { [pscustomobject]@{ Name = '_Total' } }
            $read = Get-FpsDoctorCim -ClassName 'Win32_Any'
            $read.Ok | Should -BeTrue
            $read.Rows.Count | Should -Be 1
        }
        It 'passes the filter and the namespace on' {
            Mock Get-CimInstance { [pscustomobject]@{ Name = 'x' } }
            $null = Get-FpsDoctorCim -ClassName 'Win32_Any' -Namespace 'root/wmi' -Filter "Name='x'"
            Should -Invoke Get-CimInstance -Times 1 -ParameterFilter { $ClassName -ceq 'Win32_Any' -and $Namespace -ceq 'root/wmi' -and $Filter -ceq "Name='x'" }
        }
        It 'answers <Reason> for the CIM error <Code> and does not throw' -ForEach @(
            @{ Code = 'InvalidClass'; Reason = 'class-missing' }
            @{ Code = 'InvalidNamespace'; Reason = 'namespace-missing' }
            @{ Code = 'AccessDenied'; Reason = 'access-denied' }
            @{ Code = 'Failed'; Reason = 'cim-failed' }
        ) {
            $failure = New-CimError $Code
            Mock Get-CimInstance { throw $failure }
            $read = Get-FpsDoctorCim -ClassName 'Win32_Any'
            $read.Ok | Should -BeFalse
            $read.Reason | Should -BeExactly $Reason
            $read.Rows.Count | Should -Be 0
        }
        It 'answers no-instance for a class with no row' {
            Mock Get-CimInstance { }
            (Get-FpsDoctorCim -ClassName 'Win32_Any').Reason | Should -BeExactly 'no-instance'
        }
        It 'reports a class or a property that is missing, and nothing when all are there' {
            $before = $script:FpsDoctorCimClasses.Count
            Register-FpsDoctorCimClass -ClassName 'Win32_Here' -Properties 'A', 'B'
            Register-FpsDoctorCimClass -ClassName 'Win32_Here' -Properties 'A', 'B'
            $script:FpsDoctorCimClasses.Count | Should -Be ($before + 1)
            Register-FpsDoctorCimClass -ClassName 'Win32_Twice' -Properties 'A'
            Register-FpsDoctorCimClass -ClassName 'Win32_Twice' -Properties 'A', 'C'
            @($script:FpsDoctorCimClasses | Where-Object { $_.ClassName -ceq 'Win32_Twice' })[0].Properties | Should -Be @('A', 'C')
            $script:FpsDoctorCimClasses.RemoveAt($script:FpsDoctorCimClasses.Count - 1)
            Mock Get-CimClass { [pscustomobject]@{ CimClassProperties = @([pscustomobject]@{ Name = 'Name' }, [pscustomobject]@{ Name = 'UtilizationPercentage' }, [pscustomobject]@{ Name = 'ProcessId' }, [pscustomobject]@{ Name = 'A' }) } }
            $missing = @(Test-FpsDoctorCimClasses)
            $missing.Count | Should -Be 1
            $missing[0].ClassName | Should -BeExactly 'Win32_Here'
            $missing[0].Missing | Should -Be @('B')
            Mock Get-CimClass { throw 'no such class' }
            @(Test-FpsDoctorCimClasses | Where-Object { $_.Missing -ccontains '(class)' }).Count | Should -Be ($before + 1)
        }
    }

    Context 'numbers and statistics' {
        It 'runs under the culture the run asked for' {
            if ($env:FPSTUNE_TEST_CULTURE) { [Globalization.CultureInfo]::CurrentCulture.Name | Should -BeExactly $env:FPSTUNE_TEST_CULTURE }
        }
        It 'reads a number the same way under every culture' {
            ConvertTo-FpsDoctorNumber '12.5' | Should -Be 12.5
            ConvertTo-FpsDoctorNumber 7 | Should -Be 7
            ConvertTo-FpsDoctorNumber 'NA' | Should -BeNullOrEmpty
            ConvertTo-FpsDoctorNumber $null | Should -BeNullOrEmpty
        }
        It 'answers values that were measured' {
            $stats = Get-FpsDoctorStats -Values (1..100)
            $stats.Count | Should -Be 100
            $stats.Min | Should -Be 1
            $stats.Max | Should -Be 100
            $stats.Median | Should -Be 50
            $stats.P95 | Should -Be 95
            $stats.P99 | Should -Be 99
        }
        It 'skips what is not a number and answers nothing for no number' {
            (Get-FpsDoctorStats -Values @(3, $null, 'x', 1)).Count | Should -Be 2
            Get-FpsDoctorStats -Values @() | Should -BeNullOrEmpty
            Get-FpsDoctorStats -Values $null | Should -BeNullOrEmpty
        }
    }

    Context 'the game finder' {
        It 'reads the parts of an engine instance name' {
            $parts = ConvertFrom-FpsDoctorEngineName 'pid_1234_luid_0x00000000_0x0000c1a2_phys_0_eng_3_engtype_VideoDecode'
            $parts.ProcessId | Should -Be 1234
            $parts.Luid | Should -BeExactly '0X00000000_0X0000C1A2'
            $parts.Engine | Should -Be 3
            $parts.Type | Should -BeExactly 'VideoDecode'
            ConvertFrom-FpsDoctorEngineName 'something else' | Should -BeNullOrEmpty
        }
        It 'picks the process with the highest 3D utilization, summed over its engines' {
            $rows = @(
                (New-Engine 500 '3D' 30), (New-Engine 500 'VideoDecode' 90),
                (New-Engine 700 '3D' 40 -Engine 0), (New-Engine 700 '3D' 35 -Engine 1),
                (New-Engine 900 'Copy' 99)
            )
            $game = Find-FpsDoctorGame -EngineRows $rows
            $game.Ok | Should -BeTrue
            $game.ProcessId | Should -Be 700
            $game.Utilization | Should -Be 75
        }
        It 'does not take the excluded process' {
            $rows = @((New-Engine 500 '3D' 60), (New-Engine 700 '3D' 30))
            (Find-FpsDoctorGame -EngineRows $rows -ExcludeProcessId 500).ProcessId | Should -Be 700
        }
        It 'says no-game when nothing renders enough' {
            $game = Find-FpsDoctorGame -EngineRows @((New-Engine 500 '3D' 4), (New-Engine 700 '3D' 2))
            $game.Ok | Should -BeFalse
            $game.Reason | Should -BeExactly 'no-game'
        }
        It 'says no-engine-readings when no row is an engine row' {
            (Find-FpsDoctorGame -EngineRows @([pscustomobject]@{ Name = 'x'; UtilizationPercentage = 99 })).Reason | Should -BeExactly 'no-engine-readings'
            (Find-FpsDoctorGame -EngineRows $null).Reason | Should -BeExactly 'no-engine-readings'
        }
        It 'reads the game from mocked CIM, without the compositor, with its name' {
            Mock Get-CimInstance {
                if ($ClassName -clike '*GPUEngine') { return @((New-Engine 300 '3D' 80), (New-Engine 700 '3D' 55)) }
                if ($Filter -ceq "Name='dwm.exe'") { return [pscustomobject]@{ ProcessId = 300; Name = 'dwm.exe' } }
                [pscustomobject]@{ ProcessId = 700; Name = 'game.exe' }
            }
            $game = Read-FpsDoctorGame
            $game.ProcessId | Should -Be 700
            $game.Name | Should -BeExactly 'game.exe'
        }
        It 'answers the reason when the engine class cannot be read' {
            $failure = New-CimError 'InvalidClass'
            Mock Get-CimInstance { throw $failure }
            $game = Read-FpsDoctorGame
            $game.Ok | Should -BeFalse
            $game.Reason | Should -BeExactly 'class-missing'
        }
    }

    Context 'the sampling loop' {
        BeforeEach {
            $script:now = 0
            $script:slept = 0
            $script:clock = { $script:now }
            $script:sleep = { param($Duration) $script:now += $Duration; $script:slept += $Duration }
            $script:found = { [pscustomobject]@{ Ok = $true; Reason = ''; ProcessId = 700; Name = 'game.exe' } }
        }
        It 'keeps every sample of every reader for the whole minute' {
            $script:calls = 0
            $readers = [ordered]@{
                a = { param($Game) $script:calls++; [pscustomobject]@{ Ok = $true; Reason = ''; Value = $script:calls; ProcessId = $Game.ProcessId } }
                b = { [pscustomobject]@{ Ok = $true; Reason = ''; Value = 1 } }
            }
            $run = Invoke-FpsDoctorSampling -Readers $readers -FindGame $script:found -Sleep $script:sleep -Clock $script:clock
            $run.Ok | Should -BeTrue
            $run.Samples['a'].Count | Should -Be 60
            $run.Samples['b'].Count | Should -Be 60
            $run.Times.Count | Should -Be 60
            $run.Seconds | Should -Be 60
            $run.Samples['a'][59].Value | Should -Be 60
            $run.Samples['a'][0].ProcessId | Should -Be 700
            $script:slept | Should -Be 60
        }
        It 'stops at the length asked for when a tick takes longer than its interval' {
            $slow = { $script:now += 3; [pscustomobject]@{ Ok = $true } }
            $run = Invoke-FpsDoctorSampling -Readers @{ a = $slow } -Seconds 9 -FindGame $script:found -Sleep $script:sleep -Clock $script:clock
            $run.Samples['a'].Count | Should -Be 3
        }
        It 'keeps the interval when the readers themselves take time' {
            # Seen on a real PC: reads took over a second, a full sleep was added, and a
            # one-second interval became more than two. The sleep is only what is left.
            $busy = { $script:now += 0.4; [pscustomobject]@{ Ok = $true; Reason = '' } }
            $run = Invoke-FpsDoctorSampling -Readers @{ a = $busy } -Seconds 10 -FindGame $script:found -Sleep $script:sleep -Clock $script:clock
            $run.Samples['a'].Count | Should -Be 10
            [Math]::Round($script:slept, 3) | Should -Be 6
        }
        It 'records a reader that throws as not measured and goes on' {
            $readers = [ordered]@{ bad = { throw 'boom' }; good = { [pscustomobject]@{ Ok = $true; Reason = '' } } }
            $run = Invoke-FpsDoctorSampling -Readers $readers -Seconds 3 -FindGame $script:found -Sleep $script:sleep -Clock $script:clock
            $run.Samples['bad'].Count | Should -Be 3
            $run.Samples['bad'][0].Ok | Should -BeFalse
            $run.Samples['bad'][0].Reason | Should -BeExactly 'reader-failed'
            $run.Samples['good'].Count | Should -Be 3
        }
        It 'takes no sample and says why when there is no game' {
            $none = { [pscustomobject]@{ Ok = $false; Reason = 'no-game' } }
            $run = Invoke-FpsDoctorSampling -Readers @{ a = { throw 'must not run' } } -FindGame $none -Sleep $script:sleep -Clock $script:clock
            $run.Ok | Should -BeFalse
            $run.Reason | Should -BeExactly 'no-game'
            $run.Samples['a'].Count | Should -Be 0
            $script:slept | Should -Be 0
        }
        It 'samples without a game when the caller allows it' {
            $none = { [pscustomobject]@{ Ok = $false; Reason = 'no-game' } }
            $run = Invoke-FpsDoctorSampling -Readers @{ a = { [pscustomobject]@{ Ok = $true } } } -Seconds 2 -RequireGame $false -FindGame $none -Sleep $script:sleep -Clock $script:clock
            $run.Ok | Should -BeTrue
            $run.Game.Reason | Should -BeExactly 'no-game'
            $run.Samples['a'].Count | Should -Be 2
        }
        It 'does not throw when the game finder throws' {
            $run = Invoke-FpsDoctorSampling -Readers @{ a = { 1 } } -FindGame { throw 'boom' } -Sleep $script:sleep -Clock $script:clock
            $run.Ok | Should -BeFalse
            $run.Reason | Should -BeExactly 'game-finder-failed'
        }
    }

    Context 'events' {
        It 'answers provider, id and time, and never the message' {
            Mock Get-WinEvent { [pscustomobject]@{ Id = 37; TimeCreated = [datetime]'2026-01-01'; Message = 'translated' } }
            $read = Get-FpsDoctorEvents -Provider 'P' -Id 37 -Since ([datetime]'2025-12-31')
            $read.Ok | Should -BeTrue
            $read.Events.Count | Should -Be 1
            $read.Events[0].Id | Should -Be 37
            $read.Events[0].PSObject.Properties.Name | Should -Not -Contain 'Message'
        }
        It 'counts "nothing matched" as no event, by its error id' {
            Mock Get-WinEvent { Write-Error -Message 'translated' -ErrorId 'NoMatchingEventsFound' -ErrorAction Stop }
            $read = Get-FpsDoctorEvents -Provider 'P' -Since ([datetime]'2025-12-31')
            $read.Ok | Should -BeTrue
            $read.Events.Count | Should -Be 0
        }
        It 'says the log is unreadable for any other failure' {
            Mock Get-WinEvent { throw 'denied' }
            $read = Get-FpsDoctorEvents -Provider 'P' -Since ([datetime]'2025-12-31')
            $read.Ok | Should -BeFalse
            $read.Reason | Should -BeExactly 'event-log-unreadable'
        }
    }

    Context 'the doctor only reads' {
        # -NoFix: no signal file may change the machine. PresentMon.ps1 is the one
        # file with a download and a process of its own (decision D-36), and
        # Repair.ps1 the one that starts a Windows repair tool, only after the
        # user confirmed that repair (decision D-13).
        It 'calls no command that changes the machine in <_>' -ForEach @(
            Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot '../../doctor') -Filter '*.ps1' -File |
                Where-Object { 'PresentMon.ps1', 'Repair.ps1' -cnotcontains $_.Name } | ForEach-Object { $_.Name }
        ) {
            $errors = $null
            $ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $script:doctorRoot $_), [ref]$null, [ref]$errors)
            $errors.Count | Should -Be 0
            $commands = @($ast.FindAll({ param($node) $node -is [Management.Automation.Language.CommandAst] }, $true) | ForEach-Object { $_.GetCommandName() } | Where-Object { $_ })
            $writers = '^(Set|Stop|Remove|Restart|Start|Clear|Disable|Enable|Rename|Move|Copy|Out|Add|Export|Suspend|Resume|Kill|Invoke-Expression|Invoke-WebRequest|Invoke-RestMethod|New-Item|Get-Counter|taskkill)'
            $bad = @($commands | Where-Object { $_ -cmatch $writers -and $_ -cne 'Start-Sleep' -and $_ -cne 'Add-Member' })
            $bad | Should -BeNullOrEmpty
            $members = @($ast.FindAll({ param($node) $node -is [Management.Automation.Language.InvokeMemberExpressionAst] }, $true) | ForEach-Object { [string]$_.Member.Extent.Text })
            @($members | Where-Object { $_ -cmatch '^(Kill|Delete|Write\w*|Create\w*|SetValue)$' }) | Should -BeNullOrEmpty
        }
    }
}

Describe 'Doctor sampler on this machine' -Tag 'NeedsWindows' -Skip:(-not $script:onWindows) {
    BeforeAll {
        $root = Join-Path $PSScriptRoot '../../doctor'
        foreach ($file in @(Get-ChildItem -LiteralPath $root -Filter '*.ps1' -File | Sort-Object { $_.Name -cne 'Sampler.ps1' }, Name)) { . $file.FullName }
    }
    It 'finds every CIM class and property the doctor reads, under this UI language' {
        $missing = @(Test-FpsDoctorCimClasses | ForEach-Object { "$($_.Namespace):$($_.ClassName) [$($_.Missing -join ',')]" })
        $missing | Should -BeNullOrEmpty
    }
    It 'looks for the game without throwing' {
        $game = Read-FpsDoctorGame
        $game.Ok | Should -BeOfType [bool]
    }
}
