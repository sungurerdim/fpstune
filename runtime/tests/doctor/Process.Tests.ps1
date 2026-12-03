# Processes and memory (#131 D5): the sample over mocked CIM and the findings
# over made-up samples. Nothing reads the machine outside the NeedsWindows block.
BeforeDiscovery {
    $script:onWindows = ($env:OS -ceq 'Windows_NT')
}

Describe 'Doctor processes and memory' {
    BeforeAll {
        if (-not (Get-Command Get-CimInstance -ErrorAction SilentlyContinue)) { function global:Get-CimInstance { param($ClassName, $Namespace, $Filter) } }
        . (Join-Path $PSScriptRoot '../../doctor/Sampler.ps1')
        . (Join-Path $PSScriptRoot '../../doctor/Process.ps1')
        $script:gib = [double]1073741824

        function New-Proc([string]$Name, [int]$Id, [double]$Cpu, [double]$Gib = 0.1) {
            [pscustomobject]@{ Name = $Name; ProcessId = $Id; Cpu = $Cpu; PrivateBytes = $Gib * $script:gib }
        }
        # 8 logical processors: a Cpu of 80 is 10 percent of the machine.
        function New-Sample {
            param([object[]]$Processes, [double]$Commit = 50, [double]$Pages = 0, [hashtable]$Dpc = @{ '0,0' = 0.5; '0,1' = 0.2 }, [int]$Count = 1, [bool]$MemoryOk = $true)
            1..$Count | ForEach-Object {
                [pscustomobject]@{
                    Ok = $true; Reason = ''; Processes = $Processes; LogicalProcessors = 8
                    Memory = [pscustomobject]@{ Ok = $MemoryOk; Reason = $(if ($MemoryOk) { '' } else { 'class-missing' }); CommitPercent = $Commit; CommittedBytes = 1; CommitLimit = 34359738368; PagesInput = $Pages }
                    Dpc = $Dpc; DpcReason = ''
                }
            }
        }
        $script:quiet = @((New-Proc 'game' 700 400 6), (New-Proc 'explorer' 300 8), (New-Proc 'System' 4 4))
    }

    Context 'the sample' {
        BeforeEach {
            Mock Get-CimInstance {
                if ($ClassName -clike '*PerfProc_Process') {
                    return @(
                        [pscustomobject]@{ Name = '_Total'; IDProcess = 0; PercentProcessorTime = 800; PrivateBytes = 9 }
                        [pscustomobject]@{ Name = 'Idle'; IDProcess = 0; PercentProcessorTime = 300; PrivateBytes = 0 }
                        [pscustomobject]@{ Name = 'game'; IDProcess = 700; PercentProcessorTime = 412; PrivateBytes = 6000000000 }
                        [pscustomobject]@{ Name = 'chrome#3'; IDProcess = 910; PercentProcessorTime = 12; PrivateBytes = 300000000 }
                    )
                }
                if ($ClassName -clike '*PerfOS_Memory') { return [pscustomobject]@{ PercentCommittedBytesInUse = 61; CommittedBytes = 100; CommitLimit = 164; PagesInputPersec = 3 } }
                @(
                    [pscustomobject]@{ Name = '0,0'; PercentDPCTime = 1 }
                    [pscustomobject]@{ Name = '0,1'; PercentDPCTime = 7 }
                    [pscustomobject]@{ Name = '0,_Total'; PercentDPCTime = 4 }
                    [pscustomobject]@{ Name = '_Total'; PercentDPCTime = 4 }
                )
            }
        }
        It 'keeps every real process by id, without the sums and the idle process' {
            $sample = Read-FpsDoctorProcessSample
            $sample.Ok | Should -BeTrue
            @($sample.Processes | ForEach-Object { $_.Name }) | Should -Be @('game', 'chrome')
            $sample.Processes[1].ProcessId | Should -Be 910
            $sample.Processes[0].Cpu | Should -Be 412
            $sample.Processes[0].PrivateBytes | Should -Be 6000000000
        }
        It 'reads memory and the DPC share of each logical processor, not of the sums' {
            $sample = Read-FpsDoctorProcessSample
            $sample.Memory.Ok | Should -BeTrue
            $sample.Memory.CommitPercent | Should -Be 61
            $sample.Memory.PagesInput | Should -Be 3
            $sample.LogicalProcessors | Should -Be 2
            $sample.Dpc.Count | Should -Be 2
            $sample.Dpc['0,1'] | Should -Be 7
        }
        It 'keeps the processes when the memory and processor classes cannot be read' {
            Mock Get-CimInstance { throw 'gone' } -ParameterFilter { $ClassName -cnotlike '*PerfProc_Process' }
            $sample = Read-FpsDoctorProcessSample
            $sample.Ok | Should -BeTrue
            $sample.Processes.Count | Should -Be 2
            $sample.Memory.Ok | Should -BeFalse
            $sample.Memory.Reason | Should -BeExactly 'cim-failed'
            $sample.DpcReason | Should -BeExactly 'cim-failed'
            $sample.LogicalProcessors | Should -Be ([Environment]::ProcessorCount)
        }
        It 'is unmeasured when the process class cannot be read' {
            Mock Get-CimInstance { throw 'gone' }
            $sample = Read-FpsDoctorProcessSample
            $sample.Ok | Should -BeFalse
            $sample.Reason | Should -BeExactly 'cim-failed'
        }
    }

    Context 'a quiet machine' {
        It 'finds nothing and keeps every sample and every process' {
            $result = Get-FpsDoctorProcessVerdict -Samples (New-Sample -Processes $script:quiet -Count 60) -GameProcessId 700
            $result.Signal | Should -BeExactly 'processes'
            $result.Verdict | Should -BeExactly 'measured'
            $result.Findings.Count | Should -Be 0
            $result.Samples.Count | Should -Be 60
            $result.Measured.Processes.Count | Should -Be 3
            $game = @($result.Measured.Processes | Where-Object { $_.IsGame })[0]
            $game.Name | Should -BeExactly 'game'
            $game.CpuShare.Median | Should -Be 50
            $result.Measured.Memory.Status | Should -BeExactly 'measured'
            $result.Measured.Dpc.Status | Should -BeExactly 'measured'
        }
    }

    Context 'the background process' {
        It 'names the process that kept costing processor time, and never the game' {
            $processes = $script:quiet + @((New-Proc 'indexer' 880 96), (New-Proc 'updater' 881 44))
            $result = Get-FpsDoctorProcessVerdict -Samples (New-Sample -Processes $processes -Count 30) -GameProcessId 700
            $found = @($result.Findings | Where-Object { $_.Code -ceq 'background_cpu' })
            @($found | ForEach-Object { $_.Subject }) | Should -Be @('indexer', 'updater')
            $found[0].Measured.CpuShare.Median | Should -Be 12
            $found[0].Measured.ProcessId | Should -Be 880
        }
        It 'does not name a process for a short burst' {
            $samples = @(New-Sample -Processes ($script:quiet + @((New-Proc 'burst' 880 400))) -Count 5) + @(New-Sample -Processes ($script:quiet + @((New-Proc 'burst' 880 1))) -Count 25)
            @((Get-FpsDoctorProcessVerdict -Samples $samples -GameProcessId 700).Findings | Where-Object { $_.Code -ceq 'background_cpu' }).Count | Should -Be 0
        }
        It 'does not count a process that was there for less than half of the run' {
            $samples = @(New-Sample -Processes ($script:quiet + @((New-Proc 'gone' 880 400))) -Count 10) + @(New-Sample -Processes $script:quiet -Count 20)
            $result = Get-FpsDoctorProcessVerdict -Samples $samples -GameProcessId 700
            $result.Findings.Count | Should -Be 0
            @($result.Measured.Processes | Where-Object { $_.Name -ceq 'gone' }).Count | Should -Be 0
        }
        It 'names at most three, the costliest first' {
            $processes = $script:quiet + @((New-Proc 'a' 1001 50), (New-Proc 'b' 1002 90), (New-Proc 'c' 1003 70), (New-Proc 'd' 1004 60))
            $found = @((Get-FpsDoctorProcessVerdict -Samples (New-Sample -Processes $processes -Count 10) -GameProcessId 700).Findings | Where-Object { $_.Code -ceq 'background_cpu' })
            @($found | ForEach-Object { $_.Subject }) | Should -Be @('b', 'c', 'd')
        }
        It 'tells two processes of one name apart by id' {
            $processes = $script:quiet + @((New-Proc 'chrome' 1001 90), (New-Proc 'chrome' 1002 1))
            $result = Get-FpsDoctorProcessVerdict -Samples (New-Sample -Processes $processes -Count 10) -GameProcessId 700
            @($result.Findings | Where-Object { $_.Code -ceq 'background_cpu' }).Count | Should -Be 1
            $result.Findings[0].Measured.ProcessId | Should -Be 1001
        }
    }

    Context 'RGB and peripheral suites' {
        It 'names a running suite by its product, as information, with what it cost' {
            $processes = $script:quiet + @((New-Proc 'iCUE' 1200 8), (New-Proc 'lghub_agent' 1201 0))
            $found = @((Get-FpsDoctorProcessVerdict -Samples (New-Sample -Processes $processes -Count 10) -GameProcessId 700).Findings | Where-Object { $_.Code -ceq 'peripheral_suite' } | Sort-Object Subject)
            @($found | ForEach-Object { $_.Subject }) | Should -Be @('Corsair iCUE', 'Logitech G HUB')
            $found[0].Severity | Should -BeExactly 'info'
            $found[0].Measured.Process | Should -BeExactly 'iCUE'
            $found[0].Measured.CpuShare.Median | Should -Be 1
        }
        It 'names a suite once when it runs as several processes, by its costliest one' {
            $processes = $script:quiet + @((New-Proc 'iCUE' 1200 0), (New-Proc 'iCUE' 1201 8), (New-Proc 'iCUE' 1202 0))
            $found = @((Get-FpsDoctorProcessVerdict -Samples (New-Sample -Processes $processes -Count 10) -GameProcessId 700).Findings | Where-Object { $_.Code -ceq 'peripheral_suite' })
            $found.Count | Should -Be 1
            $found[0].Measured.ProcessId | Should -Be 1201
        }
        It 'warns once, as the suite, when the suite is also the costly process' {
            $processes = $script:quiet + @((New-Proc 'SignalRgb' 1200 120))
            $result = Get-FpsDoctorProcessVerdict -Samples (New-Sample -Processes $processes -Count 10) -GameProcessId 700
            $result.Findings.Count | Should -Be 1
            $result.Findings[0].Code | Should -BeExactly 'peripheral_suite'
            $result.Findings[0].Severity | Should -BeExactly 'warning'
        }
        It 'knows every suite name in lower case, as the lookup needs' {
            foreach ($name in $script:FpsDoctorPeripheralSuites.Keys) { $name | Should -BeExactly $name.ToLowerInvariant() }
        }
        It 'has no command that ends a process' {
            $text = [IO.File]::ReadAllText((Join-Path $PSScriptRoot '../../doctor/Process.ps1'))
            $text | Should -Not -Match 'Stop-Process|taskkill|\.Kill\(|Stop-Service'
        }
    }

    Context 'DPC time' {
        It 'reports the processor, with its reading, and blames no process' {
            $result = Get-FpsDoctorProcessVerdict -Samples (New-Sample -Processes $script:quiet -Dpc @{ '0,0' = 0.5; '0,3' = 12.5 } -Count 20) -GameProcessId 700
            $found = @($result.Findings | Where-Object { $_.Code -ceq 'dpc_high' })
            $found.Count | Should -Be 1
            $found[0].Subject | Should -BeExactly '0,3'
            $found[0].Measured.DpcShare.Median | Should -Be 12.5
            $found[0].Measured.Keys | Should -Be @('DpcShare')
            $result.Measured.Dpc.Processors['0,0'].Max | Should -Be 0.5
        }
        It 'does not report a spike' {
            $samples = @(New-Sample -Processes $script:quiet -Dpc @{ '0,0' = 40 } -Count 3) + @(New-Sample -Processes $script:quiet -Count 20)
            @((Get-FpsDoctorProcessVerdict -Samples $samples -GameProcessId 700).Findings | Where-Object { $_.Code -ceq 'dpc_high' }).Count | Should -Be 0
        }
        It 'says why when no processor reading came' {
            $samples = New-Sample -Processes $script:quiet -Dpc @{} -Count 5
            $samples | ForEach-Object { $_.DpcReason = 'class-missing' }
            $result = Get-FpsDoctorProcessVerdict -Samples $samples -GameProcessId 700
            $result.Measured.Dpc.Status | Should -BeExactly 'unmeasured'
            $result.Measured.Dpc.Reason | Should -BeExactly 'class-missing'
        }
    }

    Context 'memory pressure' {
        It 'names the process holding the most memory when commit is near its limit' {
            $processes = $script:quiet + @((New-Proc 'browser' 950 3 14))
            $result = Get-FpsDoctorProcessVerdict -Samples (New-Sample -Processes $processes -Commit 96.5 -Count 20) -GameProcessId 700
            $found = @($result.Findings | Where-Object { $_.Code -ceq 'memory_pressure' })
            $found.Count | Should -Be 1
            $found[0].Subject | Should -BeExactly 'browser'
            $found[0].Measured.NearLimit | Should -BeTrue
            $found[0].Measured.HardFaults | Should -BeFalse
            $found[0].Measured.CommitPercent.Median | Should -Be 96.5
            $found[0].Measured.PrivateBytes.Median | Should -Be (14 * $script:gib)
            $found[0].Measured.IsGame | Should -BeFalse
        }
        It 'says so when the process holding the most is the game itself' {
            $result = Get-FpsDoctorProcessVerdict -Samples (New-Sample -Processes $script:quiet -Pages 2400 -Count 20) -GameProcessId 700
            $found = @($result.Findings | Where-Object { $_.Code -ceq 'memory_pressure' })[0]
            $found.Subject | Should -BeExactly 'game'
            $found.Measured.IsGame | Should -BeTrue
            $found.Measured.HardFaults | Should -BeTrue
        }
        It 'does not report a short burst of hard faults or commit under the line' {
            $samples = @(New-Sample -Processes $script:quiet -Pages 9000 -Commit 89 -Count 4) + @(New-Sample -Processes $script:quiet -Commit 89 -Count 20)
            @((Get-FpsDoctorProcessVerdict -Samples $samples -GameProcessId 700).Findings | Where-Object { $_.Code -ceq 'memory_pressure' }).Count | Should -Be 0
        }
        It 'says why when memory could not be read, and still judges the processes' {
            $processes = $script:quiet + @((New-Proc 'indexer' 880 96))
            $result = Get-FpsDoctorProcessVerdict -Samples (New-Sample -Processes $processes -Commit 99 -MemoryOk $false -Count 10) -GameProcessId 700
            $result.Measured.Memory.Status | Should -BeExactly 'unmeasured'
            $result.Measured.Memory.Reason | Should -BeExactly 'class-missing'
            @($result.Findings | ForEach-Object { $_.Code }) | Should -Be @('background_cpu')
        }
    }

    Context 'nothing to judge' {
        It 'is unmeasured with the reader''s reason, or no-samples' {
            $result = Get-FpsDoctorProcessVerdict -Samples @([pscustomobject]@{ Ok = $false; Reason = 'access-denied' })
            $result.Verdict | Should -BeExactly 'unmeasured'
            $result.Reason | Should -BeExactly 'access-denied'
            (Get-FpsDoctorProcessVerdict -Samples $null).Reason | Should -BeExactly 'no-samples'
        }
    }
}

Describe 'Doctor processes on this machine' -Tag 'NeedsWindows' -Skip:(-not $script:onWindows) {
    BeforeAll {
        . (Join-Path $PSScriptRoot '../../doctor/Sampler.ps1')
        . (Join-Path $PSScriptRoot '../../doctor/Process.ps1')
    }
    It 'reads a sample with processes, memory and processors, and judges it' {
        $sample = Read-FpsDoctorProcessSample
        $sample.Ok | Should -BeTrue
        $sample.Processes.Count | Should -BeGreaterThan 5
        $sample.Memory.Ok | Should -BeTrue
        $sample.Dpc.Count | Should -BeGreaterThan 0
        (Get-FpsDoctorProcessVerdict -Samples @($sample)).Verdict | Should -BeExactly 'measured'
    }
}
