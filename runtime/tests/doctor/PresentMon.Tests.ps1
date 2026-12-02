# Frame times through PresentMon (#131 P1, decision D-36): the pin, the CSV
# reader, the percentiles, and the download-verify-run-clean-up flow against a
# fake release. No network, no program and no ETW session: the download, the
# run and the session stop are passed in. The temp folder is a test folder.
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
            $result = Invoke-FpsDoctorPresentMon -ProcessId 700 -Confirm { throw 'must not ask' } -Pin $Pin -TempRoot $script:temp -Download { throw 'must not download' } -Run { throw 'must not run' } -StopSession $script:stop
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

    Context 'the run against a fake release' {
        It 'asks, downloads the pinned address, verifies, runs, measures, and leaves nothing' {
            $result = Invoke-FpsDoctorPresentMon -ProcessId 700 -Confirm $script:yes -Seconds 20 -Pin $script:fakePin -TempRoot $script:temp -Download $script:goodDownload -Run $script:goodRun -StopSession $script:stop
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
            $result = Invoke-FpsDoctorPresentMon -ProcessId 700 -Confirm $Confirm -Pin $script:fakePin -TempRoot $script:temp -Download { throw 'must not download' } -Run { throw 'must not run' } -StopSession $script:stop
            $result.Verdict | Should -BeExactly 'unmeasured'
            $result.Reason | Should -BeExactly 'declined'
            (Get-Leftovers).Count | Should -Be 0
        }
        It 'refuses a download whose hash is not the pinned one, never runs it, and leaves nothing' {
            $tampered = { param($Url, $Path) $bytes = [byte[]](1..64); $bytes[10] = 0; [IO.File]::WriteAllBytes($Path, $bytes) }
            $result = Invoke-FpsDoctorPresentMon -ProcessId 700 -Confirm $script:yes -Pin $script:fakePin -TempRoot $script:temp -Download $tampered -Run { throw 'must not run' } -StopSession $script:stop
            $result.Verdict | Should -BeExactly 'unmeasured'
            $result.Reason | Should -BeExactly 'hash-mismatch'
            $result.Measured.TempRemoved | Should -BeTrue
            (Get-Leftovers).Count | Should -Be 0
        }
        It 'refuses a download of another size' {
            $short = { param($Url, $Path) [IO.File]::WriteAllBytes($Path, [byte[]](1..10)) }
            $result = Invoke-FpsDoctorPresentMon -ProcessId 700 -Confirm $script:yes -Pin $script:fakePin -TempRoot $script:temp -Download $short -Run { throw 'must not run' } -StopSession $script:stop
            $result.Reason | Should -BeExactly 'size-mismatch'
            (Get-Leftovers).Count | Should -Be 0
        }
        It 'refuses when the download wrote no file at all' {
            $result = Invoke-FpsDoctorPresentMon -ProcessId 700 -Confirm $script:yes -Pin $script:fakePin -TempRoot $script:temp -Download { } -Run { throw 'must not run' } -StopSession $script:stop
            $result.Reason | Should -BeExactly 'hash-mismatch'
        }
        It 'says download-failed when the download fails, and leaves nothing' {
            $result = Invoke-FpsDoctorPresentMon -ProcessId 700 -Confirm $script:yes -Pin $script:fakePin -TempRoot $script:temp -Download { throw 'offline' } -Run { throw 'must not run' } -StopSession $script:stop
            $result.Reason | Should -BeExactly 'download-failed'
            $script:stopped | Should -Be 1
            (Get-Leftovers).Count | Should -Be 0
        }
        It 'leaves no temp folder and stops its session when the run is killed' {
            $killed = { param($ExePath) $script:folderDuringRun = Split-Path -Parent $ExePath; throw 'killed' }
            $result = Invoke-FpsDoctorPresentMon -ProcessId 700 -Confirm $script:yes -Pin $script:fakePin -TempRoot $script:temp -Download $script:goodDownload -Run $killed -StopSession $script:stop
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
                        Invoke-FpsDoctorPresentMon -ProcessId 700 -Confirm { $true } -Pin $Pin -TempRoot $Temp -Download $download -Run $run -StopSession $stop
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
            $result = Invoke-FpsDoctorPresentMon -ProcessId 700 -Confirm $script:yes -Pin $script:fakePin -TempRoot $script:temp -Download $script:goodDownload -Run $Run -StopSession $script:stop
            $result.Verdict | Should -BeExactly 'unmeasured'
            $result.Reason | Should -BeExactly $Reason
            $script:stopped | Should -Be 1
            (Get-Leftovers).Count | Should -Be 0
        }
        It 'does not start without a game' {
            $result = Invoke-FpsDoctorPresentMon -ProcessId 0 -Confirm { throw 'must not ask' } -Pin $script:fakePin -TempRoot $script:temp -Download { throw 'no' } -Run { throw 'no' } -StopSession $script:stop
            $result.Reason | Should -BeExactly 'no-game'
        }
        It 'still cleans up when stopping the session fails' {
            $result = Invoke-FpsDoctorPresentMon -ProcessId 700 -Confirm $script:yes -Pin $script:fakePin -TempRoot $script:temp -Download $script:goodDownload -Run $script:goodRun -StopSession { throw 'no such session' }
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
            @($commands | Where-Object { $_ -ceq 'Remove-Item' }).Count | Should -Be 1
            $stops = @($ast.FindAll({ param($node) $node -is [Management.Automation.Language.CommandAst] -and $node.GetCommandName() -ceq 'Stop-EtwTraceSession' }, $true))
            $stops.Count | Should -Be 1
            $stops[0].Extent.Text | Should -BeLike 'Stop-EtwTraceSession -Name $name *'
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
