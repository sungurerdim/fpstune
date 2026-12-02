# Findings and repairs (#131 F1): the ordered list, what could not be measured,
# the free-space reading, which finding maps to which catalogue row, and the
# rule that nothing is changed without a confirmation. Nothing reads the machine.
Describe 'Doctor findings' {
    BeforeAll {
        if (-not (Get-Command Get-CimInstance -ErrorAction SilentlyContinue)) { function global:Get-CimInstance { param($ClassName, $Namespace, $Filter) } }
        if (-not (Get-Command Get-WinEvent -ErrorAction SilentlyContinue)) { function global:Get-WinEvent { param($FilterHashtable) } }
        . (Join-Path $PSScriptRoot '../../doctor/Sampler.ps1')
        . (Join-Path $PSScriptRoot '../../doctor/Findings.ps1')
        . (Join-Path $PSScriptRoot '../../doctor/Repair.ps1')
        $script:repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '../../..')).ProviderPath

        function New-Result([string]$Signal, [string]$Verdict = 'measured', [string]$Reason = '', [hashtable]$Measured = @{}, [object[]]$Findings = @()) {
            New-FpsDoctorResult -Signal $Signal -Verdict $Verdict -Reason $Reason -Measured $Measured -Findings $Findings
        }
        function New-Space([double]$Free, [double]$Size) {
            [pscustomobject]@{ Ok = $true; Reason = ''; Drive = 'S:'; FreeBytes = $Free; SizeBytes = $Size }
        }
    }

    Context 'the ordered list' {
        It 'puts the gravest first, then follows the signal order, and keeps what was measured' {
            $results = @(
                (New-Result 'events' 'events' -Findings @(New-FpsDoctorFinding -Code 'whea_errors' -Severity critical -Subject 'hardware' -Measured @{ Count = 3 }))
                (New-Result 'processes' -Findings @(
                        (New-FpsDoctorFinding -Code 'peripheral_suite' -Severity info -Subject 'Some Suite' -Measured @{ Process = 'suite' })
                        (New-FpsDoctorFinding -Code 'background_cpu' -Subject 'updater' -Measured @{ ProcessId = 42 })))
                (New-Result 'cpu_throttle' 'cpu_thermal' -Findings @(New-FpsDoctorFinding -Code 'cpu_thermal' -Subject 'cpu' -Measured @{ LimitedWindows = 4 }))
                $null
                (New-Result 'network_gateway' 'ok')
            )
            $list = @(Get-FpsDoctorFindings -Results $results)
            @($list | ForEach-Object { $_.Code }) | Should -Be @('whea_errors', 'cpu_thermal', 'background_cpu', 'peripheral_suite')
            $list[1].Signal | Should -BeExactly 'cpu_throttle'
            $list[1].Subject | Should -BeExactly 'cpu'
            $list[1].Measured.LimitedWindows | Should -Be 4
            $list[2].Subject | Should -BeExactly 'updater'
            $list[2].Measured.ProcessId | Should -Be 42
        }

        It 'is empty when nothing was found' {
            @(Get-FpsDoctorFindings -Results @((New-Result 'gpu' 'none'), (New-Result 'cpu_throttle' 'unmeasured' 'class-missing'))).Count | Should -Be 0
            @(Get-FpsDoctorFindings -Results @()).Count | Should -Be 0
        }

        It 'maps <Code> to <Fix><Repair> and nothing else to a change' -ForEach @(
            @{ Code = 'cpu_power_limit'; Fix = 'power:cpu_max_state'; Repair = '' }
            @{ Code = 'disk_space_low'; Fix = 'cleanup:dism_cleanup'; Repair = '' }
            @{ Code = 'unexpected_shutdown'; Fix = ''; Repair = 'system-files' }
            @{ Code = 'cpu_thermal'; Fix = ''; Repair = '' }
            @{ Code = 'whea_errors'; Fix = ''; Repair = '' }
            @{ Code = 'background_cpu'; Fix = ''; Repair = '' }
        ) {
            $entry = @(Get-FpsDoctorFindings -Results @(New-Result 'x' -Findings @(New-FpsDoctorFinding -Code $Code)))[0]
            $entry.Fix | Should -BeExactly $Fix
            $entry.Repair | Should -BeExactly $Repair
        }

        It 'maps a fix only to a row that is in the catalogue' {
            $script:FpsDoctorFixRows.Count | Should -BeGreaterThan 0
            foreach ($id in $script:FpsDoctorFixRows.Values) {
                $parts = ([string]$id).Split(':')
                Test-Path -LiteralPath (Join-Path $script:repoRoot "tweaks/$($parts[0])/$($parts[1]).json") -PathType Leaf | Should -BeTrue -Because "$id must be a catalogue row"
            }
        }
    }

    Context 'what could not be measured' {
        It 'names every unmeasured signal with its reason' {
            $results = @(
                (New-Result 'cpu_throttle' 'unmeasured' 'class-missing')
                (New-Result 'frame_times' 'unmeasured' 'declined')
                (New-Result 'network_gateway' 'ok')
            )
            $list = @(Get-FpsDoctorUnmeasured -Results $results)
            @($list | ForEach-Object { "$($_.Signal)=$($_.Reason)" }) | Should -Be @('cpu_throttle=class-missing', 'frame_times=declined')
        }

        It 'names the part of a measured signal that could not be read' {
            $gpu = New-Result 'gpu' 'unmeasured' 'vendor-gap-amd' -Measured @{
                Temperature = @{ Status = 'unmeasured'; Reason = 'vendor-gap-amd' }
                Vram        = @{ Status = 'measured'; Reason = '' }
            }
            $processes = New-Result 'processes' -Measured @{
                Dpc    = @{ Status = 'unmeasured'; Reason = 'access-denied' }
                Memory = @{ Status = 'measured'; Reason = '' }
            }
            $drives = New-Result 'drives' -Measured @{ Drives = @(
                    [pscustomobject]@{ Label = 'Disk One'; TemperatureStatus = 'unmeasured'; TemperatureReason = 'limit-unreadable'; WearStatus = 'measured'; WearReason = '' }
                    [pscustomobject]@{ Label = 'Disk Two'; TemperatureStatus = 'measured'; TemperatureReason = ''; WearStatus = 'unmeasured'; WearReason = 'wear-unreadable' }) }
            $events = New-Result 'events' 'none' -Measured @{ Unread = [string[]]@('Display') }
            $list = @(Get-FpsDoctorUnmeasured -Results @($gpu, $processes, $drives, $events))
            @($list | ForEach-Object { "$($_.Signal)|$($_.Subject)|$($_.Reason)" }) | Should -Be @(
                'gpu||vendor-gap-amd'
                'gpu_temperature||vendor-gap-amd'
                'dpc||access-denied'
                'drive_temperature|Disk One|limit-unreadable'
                'drive_wear|Disk Two|wear-unreadable'
                'events||event-log-partly-unreadable'
            )
        }

        It 'gives a reason even when the signal gave none' {
            @(Get-FpsDoctorUnmeasured -Results @(New-Result 'pcie_link' 'unmeasured' ''))[0].Reason | Should -BeExactly 'no-samples'
        }
    }

    Context 'free space on the system drive' {
        It 'reads the system drive through CIM, by its device id' {
            $kept = $env:SystemDrive
            try {
                $env:SystemDrive = 'S:'
                Mock Get-CimInstance { [pscustomobject]@{ DeviceID = 'S:'; FreeSpace = [uint64]30GB; Size = [uint64]500GB } } -ParameterFilter { $ClassName -ceq 'Win32_LogicalDisk' -and $Filter -ceq "DeviceID='S:'" }
                $read = Read-FpsDoctorFreeSpace
                $read.Ok | Should -BeTrue
                $read.Drive | Should -BeExactly 'S:'
                $read.FreeBytes | Should -Be 30GB
                $read.SizeBytes | Should -Be 500GB
            }
            finally { $env:SystemDrive = $kept }
        }

        It 'is unmeasured with a reason when <Case>' -ForEach @(
            @{ Case = 'no system drive is named'; Drive = ''; Row = $null; Reason = 'no-system-drive' }
            @{ Case = 'the name is not a drive'; Drive = "S:' OR '1'='1"; Row = $null; Reason = 'no-system-drive' }
            @{ Case = 'the class holds no such drive'; Drive = 'S:'; Row = $null; Reason = 'no-instance' }
            @{ Case = 'the drive reports no size'; Drive = 'S:'; Row = @{ FreeSpace = $null; Size = $null }; Reason = 'counter-missing' }
        ) {
            $kept = $env:SystemDrive
            try {
                $env:SystemDrive = $Drive
                $script:diskRow = $Row
                Mock Get-CimInstance { if ($null -ne $script:diskRow) { [pscustomobject]$script:diskRow } }
                $read = Read-FpsDoctorFreeSpace
                $read.Ok | Should -BeFalse
                $read.Reason | Should -BeExactly $Reason
                (Get-FpsDoctorDiskSpaceVerdict -Read $read).Verdict | Should -BeExactly 'unmeasured'
                (Get-FpsDoctorDiskSpaceVerdict -Read $read).Reason | Should -BeExactly $Reason
            }
            finally { $env:SystemDrive = $kept }
        }

        It 'is <Verdict> with <FreeGb> GB free of <SizeGb> GB' -ForEach @(
            @{ FreeGb = 19; SizeGb = 100; Verdict = 'low' }
            @{ FreeGb = 40; SizeGb = 500; Verdict = 'low' }
            @{ FreeGb = 20; SizeGb = 100; Verdict = 'ok' }
            @{ FreeGb = 100; SizeGb = 500; Verdict = 'ok' }
        ) {
            $result = Get-FpsDoctorDiskSpaceVerdict -Read (New-Space ($FreeGb * 1GB) ($SizeGb * 1GB))
            $result.Signal | Should -BeExactly 'disk_space'
            $result.Verdict | Should -BeExactly $Verdict
            if ($Verdict -ceq 'low') {
                $result.Findings.Count | Should -Be 1
                $result.Findings[0].Code | Should -BeExactly 'disk_space_low'
                $result.Findings[0].Subject | Should -BeExactly 'S:'
                $result.Findings[0].Measured.FreeBytes | Should -Be ($FreeGb * 1GB)
                $result.Findings[0].Measured.SizeBytes | Should -Be ($SizeGb * 1GB)
            }
            else { $result.Findings.Count | Should -Be 0 }
        }

        It 'registers the class it reads' {
            @($script:FpsDoctorCimClasses | Where-Object { $_.ClassName -ceq 'Win32_LogicalDisk' }).Count | Should -Be 1
        }
    }

    Context 'fixes and repairs run only after a confirmation' {
        BeforeEach {
            $script:calls = New-Object 'Collections.Generic.List[string]'
            $script:answer = $true
            $script:confirm = { param($Entry, $Kind) $script:calls.Add("CONFIRM $Kind $($Entry.Code)"); $script:answer }
            $script:apply = { param($RowId) $script:calls.Add("APPLY $RowId"); 'fixed' }
            $script:repair = { param($Code) $script:calls.Add("REPAIR $Code"); @([pscustomobject]@{ Step = 'sfc'; ExitCode = 0; Ok = $true }) }
            $script:found = @(Get-FpsDoctorFindings -Results @(
                    (New-Result 'cpu_throttle' 'cpu_power_limit' -Findings @(New-FpsDoctorFinding -Code 'cpu_power_limit' -Subject 'cpu'))
                    (New-Result 'processes' -Findings @(New-FpsDoctorFinding -Code 'background_cpu' -Subject 'updater'))
                    (New-Result 'events' 'events' -Findings @(New-FpsDoctorFinding -Code 'unexpected_shutdown' -Subject 'system'))
                    (New-Result 'disk_space' 'low' -Findings @(New-FpsDoctorFinding -Code 'disk_space_low' -Subject 'S:'))))
        }

        It '-NoFix asks nothing, applies nothing and repairs nothing' {
            $out = @(Invoke-FpsDoctorFixes -Findings $script:found -NoFix -Confirm $script:confirm -Apply $script:apply -Repair $script:repair)
            $script:calls.Count | Should -Be 0
            @($out | ForEach-Object { $_.Outcome } | Sort-Object -Unique) | Should -Be @('no-fix')
            $out.Count | Should -Be 3
        }

        It 'asks once per change, a repair apart from a fix, and does only what was confirmed' {
            $out = @(Invoke-FpsDoctorFixes -Findings $script:found -Confirm $script:confirm -Apply $script:apply -Repair $script:repair)
            $script:calls | Should -Be @(
                'CONFIRM fix cpu_power_limit', 'APPLY power:cpu_max_state'
                'CONFIRM fix disk_space_low', 'APPLY cleanup:dism_cleanup'
                'CONFIRM repair unexpected_shutdown', 'REPAIR system-files'
            )
            @($out | ForEach-Object { "$($_.Kind) $($_.Target) $($_.Outcome)" }) | Should -Be @(
                'fix power:cpu_max_state done', 'fix cleanup:dism_cleanup done', 'repair system-files done')
            $out[0].Result | Should -BeExactly 'fixed'
            $out[2].Result[0].Step | Should -BeExactly 'sfc'
        }

        It 'changes nothing when the answer is <Name>' -ForEach @(
            @{ Name = 'false'; Answer = $false }
            @{ Name = 'nothing'; Answer = $null }
            @{ Name = 'a word that is not a yes'; Answer = 'yes' }
            @{ Name = 'a number'; Answer = 1 }
        ) {
            $script:answer = $Answer
            $out = @(Invoke-FpsDoctorFixes -Findings $script:found -Confirm $script:confirm -Apply $script:apply -Repair $script:repair)
            @($script:calls | Where-Object { $_ -cnotlike 'CONFIRM *' }).Count | Should -Be 0
            @($out | ForEach-Object { $_.Outcome } | Sort-Object -Unique) | Should -Be @('declined')
        }

        It 'changes nothing when the question itself fails' {
            $out = @(Invoke-FpsDoctorFixes -Findings $script:found -Confirm { throw 'no console' } -Apply $script:apply -Repair $script:repair)
            $script:calls.Count | Should -Be 0
            @($out | ForEach-Object { $_.Outcome } | Sort-Object -Unique) | Should -Be @('declined')
        }

        It 'offers one row once, however many findings name it' {
            $twice = @(Get-FpsDoctorFindings -Results @(New-Result 'x' -Findings @((New-FpsDoctorFinding -Code 'disk_space_low' -Subject 'S:'), (New-FpsDoctorFinding -Code 'disk_space_low' -Subject 'S:'))))
            $null = Invoke-FpsDoctorFixes -Findings $twice -Confirm $script:confirm -Apply $script:apply -Repair $script:repair
            @($script:calls | Where-Object { $_ -clike 'APPLY *' }).Count | Should -Be 1
        }

        It 'reports a fix that throws as failed and goes on' {
            $out = @(Invoke-FpsDoctorFixes -Findings $script:found -Confirm $script:confirm -Apply { param($RowId) throw 'boom' } -Repair $script:repair)
            @($out | ForEach-Object { $_.Outcome }) | Should -Be @('failed', 'failed', 'done')
        }
    }

    Context 'the Windows file repair (D-13)' {
        BeforeEach {
            $script:runs = New-Object 'Collections.Generic.List[string]'
            $script:keptRoot = $env:SystemRoot
            $env:SystemRoot = Join-Path ([IO.Path]::GetTempPath()) 'fps-root'
        }
        AfterEach { $env:SystemRoot = $script:keptRoot }

        It 'runs the component store repair, then the system file check, each by its full path' {
            $steps = @(Invoke-FpsDoctorRepair -Code 'system-files' -Run { param($Path, $Arguments) $script:runs.Add("$Path $($Arguments -join ' ')"); 0 })
            $system32 = Join-Path $env:SystemRoot 'System32'
            $script:runs | Should -Be @(
                "$(Join-Path $system32 'Dism.exe') /Online /Cleanup-Image /RestoreHealth /NoRestart"
                "$(Join-Path $system32 'sfc.exe') /scannow"
            )
            @($steps | ForEach-Object { "$($_.Step) $($_.ExitCode) $($_.Ok)" }) | Should -Be @('component-store 0 True', 'system-files 0 True')
        }

        It 'never schedules a repair for the next start' {
            $null = Invoke-FpsDoctorRepair -Code 'system-files' -Run { param($Path, $Arguments) $script:runs.Add("$Path $($Arguments -join ' ')"); 0 }
            ($script:runs -join "`n") | Should -Not -Match '(?i)boot|chkdsk|offwindir|/f\b|/r\b'
        }

        It 'reads the result from the exit code: <Code> is <Ok>' -ForEach @(
            @{ Code = 0; Ok = $true }, @{ Code = 3010; Ok = $true }, @{ Code = 1; Ok = $false }, @{ Code = 87; Ok = $false }
        ) {
            $code = $Code
            $steps = @(Invoke-FpsDoctorRepair -Code 'system-files' -Run { param($Path, $Arguments) $code }.GetNewClosure())
            $steps[0].Ok | Should -Be $Ok
            $steps[0].ExitCode | Should -Be $Code
            $steps.Count | Should -Be 2 -Because 'the file check runs whatever the first step answered'
        }

        It 'reports a tool that could not start, and never throws' {
            $steps = @(Invoke-FpsDoctorRepair -Code 'system-files' -Run { param($Path, $Arguments) throw 'not found' })
            @($steps | ForEach-Object { "$($_.Ok) $($_.ExitCode)" }) | Should -Be @('False -1', 'False -1')
        }

        It 'does nothing for a repair it does not know' {
            @(Invoke-FpsDoctorRepair -Code 'something-else' -Run { param($Path, $Arguments) $script:runs.Add('RUN'); 0 }).Count | Should -Be 0
            $script:runs.Count | Should -Be 0
        }

        It 'calls the step hook before each step' {
            $seen = New-Object 'Collections.Generic.List[string]'
            $null = Invoke-FpsDoctorRepair -Code 'system-files' -Run { param($Path, $Arguments) 0 } -OnStep { param($Step) $seen.Add($Step) }.GetNewClosure()
            $seen | Should -Be @('component-store', 'system-files')
        }
    }
}
