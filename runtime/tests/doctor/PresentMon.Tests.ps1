# Frame times through PresentMon (#131 P1, decision D-36): the pin, the CSV
# reader, the percentiles, and the download-verify-run-clean-up flow against a
# fake release. No network, no program and no ETW session: the download, the
# run and the session stop are passed in. The temp folder is a test folder,
# and it is made by a plain stand-in (-NewFolder): the real maker sets a
# Windows ACL, which only the NeedsWindows tests at the end can run.
Describe 'Doctor PresentMon' {
    BeforeAll {
        . (Join-Path $PSScriptRoot '../../doctor/Sampler.ps1')
        . (Join-Path $PSScriptRoot '../../doctor/PresentMon.ps1')

        function New-Csv([double[]]$FrameTimes, [int]$ProcessId = 700, [string]$Column = 'FrameTime') {
            $lines = @("Application,ProcessID,SwapChainAddress,PresentMode,CPUStartTime,$Column,GPUBusy")
            $n = 0
            foreach ($time in $FrameTimes) {
                $n++
                $lines += ('game.exe,{0},0x1,Hardware: Independent Flip,{1},{2},3.5' -f $ProcessId, $n, $time.ToString('R', [Globalization.CultureInfo]::InvariantCulture))
            }
            $lines -join "`r`n"
        }
        # The fake release: a few bytes, and the pin that names exactly them.
        $script:fakeBytes = [byte[]](1..64)
        $sha = [Security.Cryptography.SHA256]::Create()
        $script:fakePin = @{
            Version = '9.9.9'; Url = 'https://example.invalid/PresentMon-9.9.9-x64.exe'; Bytes = 64
            Sha256  = (-join ($sha.ComputeHash($script:fakeBytes) | ForEach-Object { $_.ToString('x2') }))
        }
        $sha.Dispose()
        $script:goodDownload = { param($Url, $Path) $script:downloaded = $Url; [IO.File]::WriteAllBytes($Path, $script:fakeBytes) }
        $script:steady = New-Csv -FrameTimes (@(6.9) * 400)
        $script:goodRun = { param($ExePath, $Arguments, $TimeoutSeconds) $script:ran = @{ Exe = $ExePath; Arguments = $Arguments; Timeout = $TimeoutSeconds; ExeWasThere = (Test-Path -LiteralPath $ExePath) }; [pscustomobject]@{ ExitCode = 0; TimedOut = $false; Output = $script:steady } }
        function Get-Leftovers { @(Get-ChildItem -LiteralPath $script:temp -Force) }
        $script:plainFolder = { param($Path) $null = New-Item -ItemType Directory -Path $Path -ErrorAction Stop }
        function New-DirLink([string]$Path, [string]$Target) {
            $type = 'SymbolicLink'
            if ($env:OS -ceq 'Windows_NT') { $type = 'Junction' }
            $null = New-Item -ItemType $type -Path $Path -Target $Target
        }
        $script:onWindows = ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT)
        # The ACL tests need the engine the runtime ships for, and administrator rights.
        $script:canAcl = $false
        if ($script:onWindows -and [string]$PSVersionTable.PSEdition -ceq 'Desktop') {
            $principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
            $script:canAcl = [bool]$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
        }
    }
    BeforeEach {
        $script:temp = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $null = New-Item -ItemType Directory -Path $script:temp
        $script:downloaded = $null
        $script:ran = $null
        $script:stopped = 0
        $script:stop = { $script:stopped++ }
        $script:yes = { param($Pin) $script:asked = $Pin; $true }
        $script:asked = $null
    }

    Context 'the pin' {
        It 'names one release of the official repository, with its size and SHA-256' {
            $pin = $script:FpsPresentMonPin
            Test-FpsPresentMonPin $pin | Should -BeTrue
            $pin.Version | Should -Not -Be '2.5.0'
            $pin.Url | Should -BeExactly "https://github.com/GameTechDev/PresentMon/releases/download/v$($pin.Version)/PresentMon-$($pin.Version)-x64.exe"
            $pin.Sha256 | Should -MatchExactly '^[0-9a-f]{64}$'
            $pin.Bytes | Should -BeGreaterThan 0
        }
        It 'refuses a pin that <Why>' -ForEach @(
            @{ Why = 'has no hash'; Pin = @{ Version = '2.5.1'; Url = 'https://x/y.exe'; Bytes = 1; Sha256 = '' } }
            @{ Why = 'has a short hash'; Pin = @{ Version = '2.5.1'; Url = 'https://x/y.exe'; Bytes = 1; Sha256 = 'abc123' } }
            @{ Why = 'is not https'; Pin = @{ Version = '2.5.1'; Url = 'http://x/y.exe'; Bytes = 1; Sha256 = ('a' * 64) } }
            @{ Why = 'names the withdrawn release'; Pin = @{ Version = '2.5.0'; Url = 'https://x/y.exe'; Bytes = 1; Sha256 = ('a' * 64) } }
            @{ Why = 'has no size'; Pin = @{ Version = '2.5.1'; Url = 'https://x/y.exe'; Bytes = 0; Sha256 = ('a' * 64) } }
            @{ Why = 'is "latest"'; Pin = @{ Version = 'latest'; Url = 'https://x/y.exe'; Bytes = 1; Sha256 = ('a' * 64) } }
            @{ Why = 'is missing'; Pin = $null }
        ) {
            Test-FpsPresentMonPin $Pin | Should -BeFalse
            $result = Invoke-FpsDoctorPresentMon -ProcessId 700 -Confirm { throw 'must not ask' } -Pin $Pin -TempRoot $script:temp -NewFolder $script:plainFolder -Download { throw 'must not download' } -Run { throw 'must not run' } -StopSession $script:stop
            $result.Verdict | Should -BeExactly 'unmeasured'
            $result.Reason | Should -BeExactly 'pin-invalid'
            (Get-Leftovers).Count | Should -Be 0
        }
    }

    Context 'the command line' {
        It 'captures one process, to standard output, under this tool''s own session' {
            $arguments = Get-FpsPresentMonArguments -ProcessId 700 -Seconds 60
            ($arguments -join ' ') | Should -BeExactly '--process_id 700 --output_stdout --no_console_stats --session_name fpstune-doctor --stop_existing_session --timed 60 --terminate_after_timed --terminate_on_proc_exit'
            $arguments | Should -Not -Contain '--output_file'
            $script:FpsPresentMonSession | Should -Not -Be 'PresentMon'
        }
    }

    Context 'the CSV' {
        It 'reads the frame column by name, wherever it stands, keeping every frame' {
            $capture = ConvertFrom-FpsPresentMonCsv -Text (New-Csv -FrameTimes @(6.944, 7.1, 16.67)) -ProcessId 700
            $capture.Ok | Should -BeTrue
            $capture.Column | Should -BeExactly 'FrameTime'
            $capture.FrameTimesMs | Should -Be @(6.944, 7.1, 16.67)
            $capture.Skipped | Should -Be 0
        }
        It 'parses a decimal point under this culture' {
            if ($env:FPSTUNE_TEST_CULTURE) { [Globalization.CultureInfo]::CurrentCulture.Name | Should -BeExactly $env:FPSTUNE_TEST_CULTURE }
            (ConvertFrom-FpsPresentMonCsv -Text "Application,ProcessID,FrameTime`n g.exe,700,1.5`n" -ProcessId 700).FrameTimesMs | Should -Be @(1.5)
        }
        It 'reads the column <Column> of another build' -ForEach @(
            @{ Column = 'MsBetweenPresents' }, @{ Column = 'msBetweenPresents' }
        ) {
            $capture = ConvertFrom-FpsPresentMonCsv -Text (New-Csv -FrameTimes @(5, 6) -Column $Column) -ProcessId 700
            $capture.Column | Should -BeExactly $Column
            $capture.FrameTimesMs | Should -Be @(5, 6)
        }
        It 'passes over a warning before the header and rows that are not frames of the game' {
            $text = "warning: something the program said`r`n" + (New-Csv -FrameTimes @(7, 8)) + "`r`ngame.exe,700,0x1,Composed: Flip,3,NA,1`r`nother.exe,900,0x1,Composed: Flip,4,9.5,1`r`nbroken,line`r`ngame.exe,700,0x1,x,5,-1,1`r`n"
            $capture = ConvertFrom-FpsPresentMonCsv -Text $text -ProcessId 700
            $capture.FrameTimesMs | Should -Be @(7, 8)
            $capture.Skipped | Should -Be 4
        }
        It 'says no-header for text that is not a capture, and no-frame-column for a header without one' {
            (ConvertFrom-FpsPresentMonCsv -Text "error: access denied`n" -ProcessId 700).Reason | Should -BeExactly 'no-header'
            (ConvertFrom-FpsPresentMonCsv -Text $null -ProcessId 700).Reason | Should -BeExactly 'no-header'
            (ConvertFrom-FpsPresentMonCsv -Text "Application,ProcessID,Other`ng.exe,700,1`n" -ProcessId 700).Reason | Should -BeExactly 'no-frame-column'
        }
    }

    Context 'the percentiles' {
        It 'answers values that were measured, and keeps every frame time' {
            $capture = ConvertFrom-FpsPresentMonCsv -Text (New-Csv -FrameTimes (1..200)) -ProcessId 700
            $result = Get-FpsFrameTimeVerdict -Capture $capture
            $result.Signal | Should -BeExactly 'frame_times'
            $result.Verdict | Should -BeExactly 'measured'
            $result.Samples.Count | Should -Be 200
            $result.Measured.Frames | Should -Be 200
            $result.Measured.FrameTimeMs.Median | Should -Be 100
            $result.Measured.FrameTimeMs.P95 | Should -Be 190
            $result.Measured.FrameTimeMs.P99 | Should -Be 198
            $result.Measured.FrameTimeMs.Max | Should -Be 200
            $result.Measured.Column | Should -BeExactly 'FrameTime'
        }
        It 'does not make percentiles from too few frames' {
            $result = Get-FpsFrameTimeVerdict -Capture (ConvertFrom-FpsPresentMonCsv -Text (New-Csv -FrameTimes (1..99)) -ProcessId 700)
            $result.Verdict | Should -BeExactly 'unmeasured'
            $result.Reason | Should -BeExactly 'too-few-frames'
            $result.Measured.Frames | Should -Be 99
        }
        It 'carries the capture''s reason' {
            (Get-FpsFrameTimeVerdict -Capture ([pscustomobject]@{ Ok = $false; Reason = 'no-header' })).Reason | Should -BeExactly 'no-header'
            (Get-FpsFrameTimeVerdict -Capture $null).Reason | Should -BeExactly 'no-samples'
        }
    }

    Context 'before and after (decision D-41)' {
        BeforeAll {
            # 900 frames: three equal lengths of time, each steady at its own frame time.
            function New-Run([double[]]$Thirds) { [double[]]@(foreach ($t in $Thirds) { $n = [int][Math]::Round(3000 / $t); @($t) * $n }) }
        }
        It 'calls a change faster only when it is larger than the measurement itself varies' {
            $r = Compare-FpsFrameTimes -Before (New-Run 10, 10.4, 10.2) -After (New-Run 8, 8.2, 8.1)
            $r.Ok | Should -BeTrue
            $r.Metrics['Median'].Verdict | Should -BeExactly 'faster'
            [Math]::Round($r.Metrics['Median'].Before, 2) | Should -Be 10.2
            [Math]::Round($r.Metrics['Median'].After, 2) | Should -Be 8.1
            [Math]::Round($r.Metrics['Median'].Noise, 2) | Should -Be 0.4
        }
        It 'calls it slower the same way' {
            (Compare-FpsFrameTimes -Before (New-Run 8, 8.2, 8.1) -After (New-Run 10, 10.4, 10.2)).Metrics['Median'].Verdict | Should -BeExactly 'slower'
        }
        It 'claims nothing when the difference is inside the noise' {
            $r = Compare-FpsFrameTimes -Before (New-Run 10, 11, 10.5) -After (New-Run 10.2, 10.1, 10.6)
            $r.Metrics['Median'].Verdict | Should -BeExactly 'same'
            $r.Metrics['P99'].Verdict | Should -BeExactly 'same'
        }
        It 'takes the noise from the more restless of the two measurements' {
            $r = Compare-FpsFrameTimes -Before (New-Run 10, 10, 10) -After (New-Run 9, 12, 9.5)
            [Math]::Round($r.Metrics['Median'].Noise, 2) | Should -Be 3
            $r.Metrics['Median'].Verdict | Should -BeExactly 'same'
        }
        It 'does not compare a measurement with too few frames in a part' {
            $r = Compare-FpsFrameTimes -Before (New-Run 10, 10, 10) -After ([double[]](@(10) * 120))
            $r.Ok | Should -BeFalse
            $r.Reason | Should -BeExactly 'too-few-frames'
        }
    }

    Context 'the run against a fake release' {
        It 'asks, downloads the pinned address, verifies, runs, measures, and leaves nothing' {
            $result = Invoke-FpsDoctorPresentMon -ProcessId 700 -Confirm $script:yes -Seconds 20 -Pin $script:fakePin -TempRoot $script:temp -NewFolder $script:plainFolder -Download $script:goodDownload -Run $script:goodRun -StopSession $script:stop
            $result.Verdict | Should -BeExactly 'measured'
            $result.Samples.Count | Should -Be 400
            $result.Measured.FrameTimeMs.P99 | Should -Be 6.9
            $result.Measured.TempRemoved | Should -BeTrue
            $result.Measured.Version | Should -BeExactly '9.9.9'
            $script:asked.Version | Should -BeExactly '9.9.9'
            $script:downloaded | Should -BeExactly $script:fakePin.Url
            $script:ran.ExeWasThere | Should -BeTrue
            $script:ran.Exe | Should -BeLike (Join-Path $script:temp 'fpstune-presentmon-*')
            ($script:ran.Arguments -join ' ') | Should -BeLike '--process_id 700 *--timed 20 *'
            $script:ran.Timeout | Should -Be 50
            $script:stopped | Should -Be 1
            (Get-Leftovers).Count | Should -Be 0
        }
        It 'downloads nothing when the user says <Answer>' -ForEach @(
            @{ Answer = 'no'; Confirm = { $false } }
            @{ Answer = 'nothing'; Confirm = { } }
            @{ Answer = 'a word that is not yes'; Confirm = { 'yes' } }
            @{ Answer = 'an error'; Confirm = { throw 'closed' } }
        ) {
            $result = Invoke-FpsDoctorPresentMon -ProcessId 700 -Confirm $Confirm -Pin $script:fakePin -TempRoot $script:temp -NewFolder $script:plainFolder -Download { throw 'must not download' } -Run { throw 'must not run' } -StopSession $script:stop
            $result.Verdict | Should -BeExactly 'unmeasured'
            $result.Reason | Should -BeExactly 'declined'
            (Get-Leftovers).Count | Should -Be 0
        }
        It 'refuses a download whose hash is not the pinned one, never runs it, and leaves nothing' {
            $tampered = { param($Url, $Path) $bytes = [byte[]](1..64); $bytes[10] = 0; [IO.File]::WriteAllBytes($Path, $bytes) }
            $result = Invoke-FpsDoctorPresentMon -ProcessId 700 -Confirm $script:yes -Pin $script:fakePin -TempRoot $script:temp -NewFolder $script:plainFolder -Download $tampered -Run { throw 'must not run' } -StopSession $script:stop
            $result.Verdict | Should -BeExactly 'unmeasured'
            $result.Reason | Should -BeExactly 'hash-mismatch'
            $result.Measured.TempRemoved | Should -BeTrue
            (Get-Leftovers).Count | Should -Be 0
        }
        It 'refuses a download of another size' {
            $short = { param($Url, $Path) [IO.File]::WriteAllBytes($Path, [byte[]](1..10)) }
            $result = Invoke-FpsDoctorPresentMon -ProcessId 700 -Confirm $script:yes -Pin $script:fakePin -TempRoot $script:temp -NewFolder $script:plainFolder -Download $short -Run { throw 'must not run' } -StopSession $script:stop
            $result.Reason | Should -BeExactly 'size-mismatch'
            (Get-Leftovers).Count | Should -Be 0
        }
        It 'refuses when the download wrote no file at all' {
            $result = Invoke-FpsDoctorPresentMon -ProcessId 700 -Confirm $script:yes -Pin $script:fakePin -TempRoot $script:temp -NewFolder $script:plainFolder -Download { } -Run { throw 'must not run' } -StopSession $script:stop
            $result.Reason | Should -BeExactly 'hash-mismatch'
        }
        It 'says download-failed when the download fails, and leaves nothing' {
            $result = Invoke-FpsDoctorPresentMon -ProcessId 700 -Confirm $script:yes -Pin $script:fakePin -TempRoot $script:temp -NewFolder $script:plainFolder -Download { throw 'offline' } -Run { throw 'must not run' } -StopSession $script:stop
            $result.Reason | Should -BeExactly 'download-failed'
            $script:stopped | Should -Be 1
            (Get-Leftovers).Count | Should -Be 0
        }
        It 'leaves no temp folder and stops its session when the run is killed' {
            $killed = { param($ExePath) $script:folderDuringRun = Split-Path -Parent $ExePath; throw 'killed' }
            $result = Invoke-FpsDoctorPresentMon -ProcessId 700 -Confirm $script:yes -Pin $script:fakePin -TempRoot $script:temp -NewFolder $script:plainFolder -Download $script:goodDownload -Run $killed -StopSession $script:stop
            $result.Verdict | Should -BeExactly 'unmeasured'
            $result.Reason | Should -BeExactly 'run-failed'
            $script:folderDuringRun | Should -Not -BeNullOrEmpty
            Test-Path -LiteralPath $script:folderDuringRun | Should -BeFalse
            $script:stopped | Should -Be 1
            (Get-Leftovers).Count | Should -Be 0
        }
        It 'cleans up in finally when the whole call is stopped from outside' {
            # The call runs in its own runspace and is stopped while the capture
            # is under way, as Ctrl+C would: only "finally" can clean up then.
            $marker = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
            $null = New-Item -ItemType Directory -Path $marker
            $shell = [powershell]::Create()
            try {
                $null = $shell.AddScript({
                        param($Root, $Pin, $Bytes, $Temp, $Marker)
                        . (Join-Path $Root 'Sampler.ps1')
                        . (Join-Path $Root 'PresentMon.ps1')
                        $download = { param($Url, $Path) [IO.File]::WriteAllBytes($Path, $Bytes) }.GetNewClosure()
                        $run = { param($ExePath) [IO.File]::WriteAllText((Join-Path $Marker 'running'), (Split-Path -Parent $ExePath)); Start-Sleep -Seconds 120 }.GetNewClosure()
                        $stop = { [IO.File]::WriteAllText((Join-Path $Marker 'stopped'), '1') }.GetNewClosure()
                        Invoke-FpsDoctorPresentMon -ProcessId 700 -Confirm { $true } -Pin $Pin -TempRoot $Temp -NewFolder { param($Path) $null = New-Item -ItemType Directory -Path $Path -ErrorAction Stop } -Download $download -Run $run -StopSession $stop
                    }).AddArgument((Join-Path $PSScriptRoot '../../doctor')).AddArgument($script:fakePin).AddArgument($script:fakeBytes).AddArgument($script:temp).AddArgument($marker)
                $async = $shell.BeginInvoke()
                $running = Join-Path $marker 'running'
                $watch = [Diagnostics.Stopwatch]::StartNew()
                while (-not (Test-Path -LiteralPath $running) -and $watch.Elapsed.TotalSeconds -lt 60) { [Threading.Thread]::Sleep(50) }
                Test-Path -LiteralPath $running | Should -BeTrue
                $folder = [IO.File]::ReadAllText($running)
                Test-Path -LiteralPath $folder | Should -BeTrue
                $shell.Stop()
                [void]$async.AsyncWaitHandle.WaitOne(30000)
                Test-Path -LiteralPath $folder | Should -BeFalse
                Test-Path -LiteralPath (Join-Path $marker 'stopped') | Should -BeTrue
                (Get-Leftovers).Count | Should -Be 0
            }
            finally { $shell.Dispose() }
        }
        It 'says <Reason> for a run that <Why>' -ForEach @(
            @{ Reason = 'timeout'; Why = 'outlived its timeout'; Run = { [pscustomobject]@{ ExitCode = -1; TimedOut = $true; Output = '' } } }
            @{ Reason = 'run-failed'; Why = 'exited with an error'; Run = { [pscustomobject]@{ ExitCode = 3; TimedOut = $false; Output = 'Application,ProcessID,FrameTime' } } }
            @{ Reason = 'no-header'; Why = 'printed no capture'; Run = { [pscustomobject]@{ ExitCode = 0; TimedOut = $false; Output = '' } } }
            @{ Reason = 'too-few-frames'; Why = 'saw a game in a menu'; Run = { [pscustomobject]@{ ExitCode = 0; TimedOut = $false; Output = "Application,ProcessID,FrameTime`ng.exe,700,7.0`n" } } }
        ) {
            $result = Invoke-FpsDoctorPresentMon -ProcessId 700 -Confirm $script:yes -Pin $script:fakePin -TempRoot $script:temp -NewFolder $script:plainFolder -Download $script:goodDownload -Run $Run -StopSession $script:stop
            $result.Verdict | Should -BeExactly 'unmeasured'
            $result.Reason | Should -BeExactly $Reason
            $script:stopped | Should -Be 1
            (Get-Leftovers).Count | Should -Be 0
        }
        It 'does not start without a game' {
            $result = Invoke-FpsDoctorPresentMon -ProcessId 0 -Confirm { throw 'must not ask' } -Pin $script:fakePin -TempRoot $script:temp -NewFolder $script:plainFolder -Download { throw 'no' } -Run { throw 'no' } -StopSession $script:stop
            $result.Reason | Should -BeExactly 'no-game'
        }
        It 'still cleans up when stopping the session fails' {
            $result = Invoke-FpsDoctorPresentMon -ProcessId 700 -Confirm $script:yes -Pin $script:fakePin -TempRoot $script:temp -NewFolder $script:plainFolder -Download $script:goodDownload -Run $script:goodRun -StopSession { throw 'no such session' }
            $result.Verdict | Should -BeExactly 'measured'
            (Get-Leftovers).Count | Should -Be 0
        }
    }

    Context 'the only doctor file that writes' {
        It 'stops only the session of its own name and ends only its own process' {
            $errors = $null
            $ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot '../../doctor/PresentMon.ps1'), [ref]$null, [ref]$errors)
            $errors.Count | Should -Be 0
            $commands = @($ast.FindAll({ param($node) $node -is [Management.Automation.Language.CommandAst] }, $true) | ForEach-Object { $_.GetCommandName() } | Where-Object { $_ })
            $commands | Should -Not -Contain 'Stop-Process'
            $commands | Should -Not -Contain 'taskkill'
            $commands | Should -Not -Contain 'Invoke-Expression'
            $commands | Should -Not -Contain 'Start-Process'
            @($commands | Where-Object { $_ -ceq 'Invoke-WebRequest' }).Count | Should -Be 1
            # The clean-up never deletes by a recursive cmdlet (P2-2).
            $commands | Should -Not -Contain 'Remove-Item'
            $stops = @($ast.FindAll({ param($node) $node -is [Management.Automation.Language.CommandAst] -and $node.GetCommandName() -ceq 'Stop-EtwTraceSession' }, $true))
            $stops.Count | Should -Be 1
            $stops[0].Extent.Text | Should -BeLike 'Stop-EtwTraceSession -Name $name *'
        }
    }

    Context 'the download' {
        It 'gives up when no answer comes, instead of waiting for ever' {
            # Left out, -TimeoutSec is 0, which Windows PowerShell 5.1 reads as no limit.
            Mock Invoke-WebRequest { }
            Save-FpsPresentMon -Url 'https://example.invalid/PresentMon.exe' -Path 'unused.exe'
            Should -Invoke Invoke-WebRequest -Times 1 -Exactly -ParameterFilter { $TimeoutSec -gt 0 }
        }
    }

    Context 'the folder the program is verified and started in (P2 of the security review)' {
        It 'refuses a folder that is already there, downloads nothing and leaves it alone' {
            $planted = Join-Path $script:temp 'fpstune-presentmon-known'
            $null = New-Item -ItemType Directory -Path $planted
            [IO.File]::WriteAllText((Join-Path $planted 'tdh.dll'), 'planted')
            $result = Invoke-FpsDoctorPresentMon -ProcessId 700 -Confirm $script:yes -Pin $script:fakePin -TempRoot $script:temp -FolderName 'fpstune-presentmon-known' -NewFolder { throw 'must not make a folder' } -Download { throw 'must not download' } -Run { throw 'must not run' } -StopSession $script:stop
            $result.Verdict | Should -BeExactly 'unmeasured'
            $result.Reason | Should -BeExactly 'temp-failed'
            Test-Path -LiteralPath (Join-Path $planted 'tdh.dll') | Should -BeTrue -Because 'a folder this run did not make is not this run''s to remove'
        }
        It 'says temp-failed, downloads nothing and removes nothing when the folder cannot be made (<Why>)' -ForEach @(
            @{ Why = 'the maker throws'; Here = $true; Maker = { throw 'access denied' } }
            @{ Why = 'there is no temp root'; Here = $false; Maker = { throw 'must not be asked' } }
        ) {
            $root = ''
            if ($Here) { $root = $script:temp }
            $result = Invoke-FpsDoctorPresentMon -ProcessId 700 -Confirm $script:yes -Pin $script:fakePin -TempRoot $root -NewFolder $Maker -Download { throw 'must not download' } -Run { throw 'must not run' } -StopSession $script:stop
            $result.Reason | Should -BeExactly 'temp-failed'
            (Get-Leftovers).Count | Should -Be 0
        }
        It 'names the folder with 128 random bits, another name on every call' {
            $names = @(1..20 | ForEach-Object { New-FpsPresentMonFolderName })
            $names | ForEach-Object { $_ | Should -MatchExactly '^fpstune-presentmon-[0-9A-F]{32}$' }
            @($names | Select-Object -Unique).Count | Should -Be 20
            (Get-Command New-FpsPresentMonFolderName).Definition | Should -Match 'RandomNumberGenerator'
        }
        It 'does not make its folder under the user''s temp folder' {
            $text = [IO.File]::ReadAllText((Join-Path $PSScriptRoot '../../doctor/PresentMon.ps1'))
            $text | Should -Not -Match 'GetTempPath'
            $text | Should -Not -Match '\$env:(TEMP|TMP|LOCALAPPDATA|USERPROFILE)\b'
            (Get-Command Get-FpsPresentMonTempRoot).Definition | Should -Match 'SpecialFolder\]::Windows'
        }
        It 'answers the Windows temp folder, which is not the user''s' -Tag 'NeedsWindows' -Skip:(-not $script:onWindows) {
            $root = Get-FpsPresentMonTempRoot
            $root | Should -BeExactly (Join-Path ([Environment]::GetFolderPath([Environment+SpecialFolder]::Windows)) 'Temp')
            Test-Path -LiteralPath $root -PathType Container | Should -BeTrue
            $root.StartsWith([Environment]::GetFolderPath([Environment+SpecialFolder]::UserProfile), [StringComparison]::OrdinalIgnoreCase) | Should -BeFalse
        }
        It 'keeps the verified file open while it runs, so it cannot be swapped' {
            $script:swap = $null
            $run = {
                param($ExePath)
                try { $stream = [IO.File]::Open($ExePath, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None); $stream.Dispose(); $script:swap = 'opened' }
                catch { $script:swap = 'refused' }
                [pscustomobject]@{ ExitCode = 0; TimedOut = $false; Output = $script:steady }
            }
            $result = Invoke-FpsDoctorPresentMon -ProcessId 700 -Confirm $script:yes -Pin $script:fakePin -TempRoot $script:temp -NewFolder $script:plainFolder -Download $script:goodDownload -Run $run -StopSession $script:stop
            $result.Verdict | Should -BeExactly 'measured'
            $script:swap | Should -BeExactly 'refused'
            (Get-Leftovers).Count | Should -Be 0
        }
        It 'accepts only a folder that Administrators or SYSTEM own, with nothing inherited and nobody else in it (<Why>)' -ForEach @(
            @{ Why = 'the one it makes'; Owner = 'S-1-5-32-544'; Protected = $true; Sids = @('S-1-5-32-544', 'S-1-5-18'); Ok = $true }
            @{ Why = 'owned by SYSTEM'; Owner = 'S-1-5-18'; Protected = $true; Sids = @('S-1-5-18', 'S-1-5-32-544'); Ok = $true }
            @{ Why = 'owned by a user'; Owner = 'S-1-5-21-1-2-3-1001'; Protected = $true; Sids = @('S-1-5-32-544', 'S-1-5-18'); Ok = $false }
            @{ Why = 'inheriting from its parent'; Owner = 'S-1-5-32-544'; Protected = $false; Sids = @('S-1-5-32-544', 'S-1-5-18'); Ok = $false }
            @{ Why = 'with Users in it'; Owner = 'S-1-5-32-544'; Protected = $true; Sids = @('S-1-5-32-544', 'S-1-5-18', 'S-1-5-32-545'); Ok = $false }
            @{ Why = 'with a user in it'; Owner = 'S-1-5-32-544'; Protected = $true; Sids = @('S-1-5-21-1-2-3-1001'); Ok = $false }
            @{ Why = 'with nobody in it'; Owner = 'S-1-5-32-544'; Protected = $true; Sids = @(); Ok = $false }
            @{ Why = 'with no owner read'; Owner = ''; Protected = $true; Sids = @('S-1-5-32-544'); Ok = $false }
        ) {
            Test-FpsPresentMonFolderAcl -Owner $Owner -Protected $Protected -Sids $Sids | Should -Be $Ok
        }
        It 'starts the program with its own folder as the working folder' {
            $shell = (Get-Process -Id $PID).Path
            $ended = Start-FpsPresentMonCapture -ExePath $shell -Arguments @('-NoProfile', '-Command', '[Environment]::CurrentDirectory') -TimeoutSeconds 60
            $ended.ExitCode | Should -Be 0
            $ended.Output.Trim() | Should -BeExactly (Split-Path -Parent $shell)
        }
    }

    Context 'the clean-up deletes its own folder and follows no link' {
        BeforeEach {
            $script:outside = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
            $null = New-Item -ItemType Directory -Path (Join-Path $script:outside 'deep')
            [IO.File]::WriteAllText((Join-Path $script:outside 'keep.txt'), 'keep')
            [IO.File]::WriteAllText((Join-Path $script:outside 'deep/keep.txt'), 'keep')
            $script:own = Join-Path $script:temp 'own'
            $null = New-Item -ItemType Directory -Path (Join-Path $script:own 'sub')
            [IO.File]::WriteAllText((Join-Path $script:own 'PresentMon.exe'), 'x')
            [IO.File]::WriteAllText((Join-Path $script:own 'sub/log.txt'), 'x')
        }
        It 'removes the folder with the files and folders in it' {
            Remove-FpsPresentMonFolder -Path $script:own
            Test-Path -LiteralPath $script:own | Should -BeFalse
        }
        It 'removes a link planted in the folder as a link: what it points at stays' {
            New-DirLink (Join-Path $script:own 'planted') $script:outside
            New-DirLink (Join-Path $script:own 'sub/planted') (Join-Path $script:outside 'deep')
            Remove-FpsPresentMonFolder -Path $script:own
            Test-Path -LiteralPath $script:own | Should -BeFalse
            Test-Path -LiteralPath (Join-Path $script:outside 'keep.txt') | Should -BeTrue
            Test-Path -LiteralPath (Join-Path $script:outside 'deep/keep.txt') | Should -BeTrue
        }
        It 'removes only the link when the folder itself was swapped for one' {
            Remove-Item -LiteralPath $script:own -Recurse -Force
            New-DirLink $script:own $script:outside
            Remove-FpsPresentMonFolder -Path $script:own
            Test-Path -LiteralPath $script:own | Should -BeFalse
            Test-Path -LiteralPath (Join-Path $script:outside 'keep.txt') | Should -BeTrue
            Test-Path -LiteralPath (Join-Path $script:outside 'deep/keep.txt') | Should -BeTrue
        }
        It 'does nothing for a folder that is not there' {
            { Remove-FpsPresentMonFolder -Path (Join-Path $script:temp 'never') } | Should -Not -Throw
        }
        It 'the run leaves what a planted link points at alone' {
            $run = { param($ExePath) New-DirLink (Join-Path (Split-Path -Parent $ExePath) 'planted') $script:outside; [pscustomobject]@{ ExitCode = 0; TimedOut = $false; Output = $script:steady } }
            Remove-Item -LiteralPath $script:own -Recurse -Force
            $result = Invoke-FpsDoctorPresentMon -ProcessId 700 -Confirm $script:yes -Pin $script:fakePin -TempRoot $script:temp -NewFolder $script:plainFolder -Download $script:goodDownload -Run $run -StopSession $script:stop
            $result.Measured.TempRemoved | Should -BeTrue
            (Get-Leftovers).Count | Should -Be 0
            Test-Path -LiteralPath (Join-Path $script:outside 'deep/keep.txt') | Should -BeTrue
        }
    }

    # The real folder maker: Windows PowerShell 5.1 as an administrator only.
    Context 'New-FpsPresentMonFolder on Windows' -Tag 'NeedsWindows' {
        BeforeEach {
            $script:aclPath = $null
            if ($script:canAcl) { $script:aclPath = Join-Path (Get-FpsPresentMonTempRoot) (New-FpsPresentMonFolderName) }
        }
        AfterEach {
            if ($script:aclPath -and (Test-Path -LiteralPath $script:aclPath)) { Remove-FpsPresentMonFolder -Path $script:aclPath }
        }
        It 'makes a folder that only Administrators and SYSTEM may enter, with nothing inherited' -Skip:(-not $script:canAcl) {
            New-FpsPresentMonFolder -Path $script:aclPath
            $acl = (New-Object IO.DirectoryInfo($script:aclPath)).GetAccessControl()
            $acl.AreAccessRulesProtected | Should -BeTrue
            $acl.GetOwner([Security.Principal.SecurityIdentifier]).Value | Should -BeExactly 'S-1-5-32-544'
            $rules = @($acl.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier]))
            @($rules | ForEach-Object { $_.IdentityReference.Value } | Sort-Object) | Should -Be @('S-1-5-18', 'S-1-5-32-544')
            @($rules | Where-Object { $_.IsInherited }).Count | Should -Be 0
            # A file written into it gets the same two entries and no other.
            $file = Join-Path $script:aclPath 'PresentMon.exe'
            [IO.File]::WriteAllBytes($file, $script:fakeBytes)
            $inside = @((New-Object IO.FileInfo($file)).GetAccessControl().GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier]) | ForEach-Object { $_.IdentityReference.Value } | Sort-Object -Unique)
            $inside | Should -Be @('S-1-5-18', 'S-1-5-32-544')
        }
        It 'refuses a folder that was there first and leaves it' -Skip:(-not $script:canAcl) {
            $null = [IO.Directory]::CreateDirectory($script:aclPath)
            { New-FpsPresentMonFolder -Path $script:aclPath } | Should -Throw
            Test-Path -LiteralPath $script:aclPath | Should -BeTrue
        }
        It 'runs the whole flow in a folder of its own making' -Skip:(-not $script:canAcl) {
            $script:aclSeen = $null
            $run = {
                param($ExePath)
                $acl = (New-Object IO.DirectoryInfo((Split-Path -Parent $ExePath))).GetAccessControl()
                $script:aclSeen = @{ Protected = $acl.AreAccessRulesProtected; Folder = (Split-Path -Parent $ExePath) }
                [pscustomobject]@{ ExitCode = 0; TimedOut = $false; Output = $script:steady }
            }
            $result = Invoke-FpsDoctorPresentMon -ProcessId 700 -Confirm $script:yes -Pin $script:fakePin -Download $script:goodDownload -Run $run -StopSession $script:stop
            $result.Verdict | Should -BeExactly 'measured'
            $script:aclSeen.Protected | Should -BeTrue
            $script:aclSeen.Folder | Should -BeLike (Join-Path (Get-FpsPresentMonTempRoot) 'fpstune-presentmon-*')
            Test-Path -LiteralPath $script:aclSeen.Folder | Should -BeFalse
        }
    }

    Context 'Get-FpsPresentMonPin' {
        It 'answers a copy of the pin, so a caller cannot move it' {
            $pin = Get-FpsPresentMonPin
            Test-FpsPresentMonPin $pin | Should -BeTrue
            $pin.Bytes | Should -Be $script:FpsPresentMonPin.Bytes
            $pin.Url = 'https://example.invalid/other.exe'
            (Get-FpsPresentMonPin).Url | Should -BeExactly $script:FpsPresentMonPin.Url
            $script:FpsPresentMonPin.Url | Should -Not -BeExactly $pin.Url
        }
    }
}
