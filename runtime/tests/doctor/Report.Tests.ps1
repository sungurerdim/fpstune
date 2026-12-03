# The doctor's screen (#131 E1): pure formatters over a made-up run that the
# real judges judged, and the en/tr strings behind them. Nothing reads the machine.
Describe 'Doctor report' {
    BeforeAll {
        if (-not (Get-Command Get-CimInstance -ErrorAction SilentlyContinue)) { function global:Get-CimInstance { param($ClassName, $Namespace, $Filter) } }
        if (-not (Get-Command Get-WinEvent -ErrorAction SilentlyContinue)) { function global:Get-WinEvent { param($FilterHashtable) } }
        $script:runtimeRoot = (Resolve-Path (Join-Path $PSScriptRoot '../..')).ProviderPath
        $script:doctorFiles = 'Sampler', 'Throttle', 'Gpu', 'Network', 'Process', 'Health', 'PresentMon', 'Findings', 'Repair'
        foreach ($name in $script:doctorFiles) { . (Join-Path $script:runtimeRoot "doctor/$name.ps1") }
        . (Join-Path $script:runtimeRoot 'Summary.ps1')
        . (Join-Path $script:runtimeRoot 'doctor/Report.ps1')
        . (Join-Path $PSScriptRoot 'DoctorFixture.ps1')
        $script:utf8 = New-Object Text.UTF8Encoding($false)
        $script:fixture = New-DoctorFixture
        $script:quiet = New-DoctorFixture -Quiet
        function Get-Report($Fixture, [string]$Language = 'en') {
            @(Format-FpsDoctorReport -Run $Fixture.Run -Results $Fixture.Results -Findings $Fixture.Findings -Unmeasured $Fixture.Unmeasured -Days $Fixture.Days -Language $Language)
        }
        # The lines as one text, without the wrap: for sentences longer than a line.
        function Get-Flat([object[]]$Lines) { (@($Lines | ForEach-Object { ([string]$_).Trim() }) -join ' ') }
        function Get-Strings([string]$Language) {
            [IO.File]::ReadAllText((Join-Path $script:runtimeRoot "strings/$Language.json"), $script:utf8) | ConvertFrom-Json
        }
    }

    Context 'before and after (decision D-41)' {
        BeforeAll {
            function New-Comparison([string]$Verdict) {
                [pscustomobject]@{ Ok = $true; Reason = ''; Metrics = @{
                        Median = [pscustomobject]@{ Before = 10.24; After = 8.11; Delta = -2.13; Noise = 0.4; Verdict = $Verdict }
                        P99    = [pscustomobject]@{ Before = 21.5; After = 21.9; Delta = 0.4; Noise = 1.26; Verdict = 'same' }
                    }
                }
            }
        }
        It 'prints both numbers and the verdict against the noise (en)' {
            $flat = Get-Flat (Format-FpsDoctorComparison -Comparison (New-Comparison 'faster') -Language en)
            $flat | Should -BeLike '*BEFORE AND AFTER*A typical frame: 10.2 ms before, 8.1 ms now. That is faster by more than the measurement itself varies (0.4 ms).*'
            $flat | Should -BeLike '*The slowest 1 in 100 frames: 21.5 ms before, 21.9 ms now. The difference is smaller than the measurement itself varies (1.3 ms), so no change can be claimed.*'
            $flat | Should -BeLike '*same scene of the same game*'
        }
        It 'has a sentence for <_> in both languages' -ForEach 'faster', 'slower', 'same' {
            foreach ($language in 'en', 'tr') {
                $lines = @(Format-FpsDoctorComparison -Comparison (New-Comparison $_) -Language $language)
                @($lines | Where-Object { ([string]$_).Length -gt 80 }).Count | Should -Be 0
                (Get-Flat $lines) | Should -Match ([regex]::Escape(([string](Get-Strings $language)."doctor.compare.$_").Split('{')[0].Trim()))
            }
        }
        It 'prints one sentence and no number when the two cannot be compared' {
            $flat = Get-Flat (Format-FpsDoctorComparison -Comparison ([pscustomobject]@{ Ok = $false; Reason = 'too-few-frames'; Metrics = @{} }) -Language en)
            $flat | Should -BeLike '*cannot be compared*'
            $flat | Should -Not -Match '\d'
        }
    }

    Context 'the findings screen' {
        It 'opens with the game, one processor verdict line and the frame times' {
            $lines = Get-Report $script:fixture
            $lines[0] | Should -BeExactly ''
            $lines[1] | Should -BeExactly 'WHAT FPSTUNE MEASURED'
            $lines[2] | Should -BeExactly 'Game: shooter.exe. Measured for 60 seconds.'
            $lines[3] | Should -BeExactly 'Processor: slowed down by heat.'
            @($lines | Where-Object { $_ -clike 'Processor: slowed*' -or $_ -clike 'Processor: it was not*' -or $_ -clike 'Processor slowdown:*' }).Count | Should -Be 1
            ($lines -join ' ') | Should -BeLike '*Frame times: 5000 frames measured; a typical frame took 6.9 ms, and the slowest 1 in 100 took 21.5 ms or more.*'
            ($lines -join ' ') | Should -BeLike '*DNS server: typical answer time 18 ms; 0 of 60 test signals got no answer.*'
        }

        It 'lists every finding once, gravest first, each naming its device or process' {
            $lines = Get-Report $script:fixture
            $lines | Should -Contain "FOUND ($($script:fixture.Findings.Count))"
            $text = $lines -join "`n"
            foreach ($expected in @(
                    ' !  Processor: It got too hot and slowed itself down to 71% of its speed.'
                    ' !  Graphics card: It stayed close to its own heat limit in 40 of 60'
                    '    By hand: in the card maker''s own tool, set a fan curve that speeds the'
                    ' !  Graphics card: Its memory was almost full in 60 of 60 readings (7.8 of'
                    ' !  Your router: 3 of 60 test signals got no answer.'
                    ' !  updater: This app used 8% of the processor while you played.'
                    ' !  Processor core 0,3: 6.5% of its time went to device drivers.'
                    ' !  Memory: 93% of the memory Windows can hand out was in use. shooter holds'
                    ' !  Drive Fast NVMe 1TB: It is at 71 '
                    ' !  Graphics card: Its slot connection ran below what the card can do: speed'
                    ' !  Windows: The PC lost power or froze without shutting down properly in'
                    ' !  Drive C:: Only 14.2 GB of 476 GB is free.'
                    ' -  Logitech G HUB: This lighting or device app was running and used 2.5%'
                )) {
                $text.Contains($expected) | Should -BeTrue -Because "the screen should hold: $expected`n$text"
            }
            $text.IndexOf(' -  Logitech') | Should -BeGreaterThan $text.IndexOf(' !  Drive C::') -Because 'a note comes after every warning'
        }

        It 'says what could not be measured, each with its reason, and no number for it' {
            $lines = Get-Report $script:fixture
            $text = $lines -join "`n"
            $text.Contains(' -  Heat of drive Old SATA 500GB: The drive does not report its temperature.') | Should -BeTrue -Because $text
            $text.Contains(' -  Wear of drive Old SATA 500GB: The drive does not report its wear.') | Should -BeTrue
            $lines | Should -Contain 'NOT MEASURED (2)'
        }

        It 'a run that could read nothing prints every reason and not one measured value (C11)' {
            $lines = Get-Report $script:quiet
            $text = Get-Flat $lines
            $text | Should -BeLike '*Processor slowdown: not measured. Windows on this PC does not provide this reading.*'
            $lines | Should -Contain 'Frame times: not measured. You chose not to download PresentMon.'
            $lines | Should -Contain 'FOUND (0)'
            $lines | Should -Contain 'Nothing that slows the game down was found in this measurement.'
            foreach ($entry in $script:quiet.Unmeasured) {
                $reason = Get-FpsDoctorReasonText -Code $entry.Reason -Language en
                $text.Contains($reason) | Should -BeTrue -Because "$($entry.Signal) must say why: $reason"
            }
            # The length of the run is the one number: it was measured.
            ($text -creplace 'Measured for \d+ seconds|\(\d+\)', '') | Should -Not -Match '\d'
        }

        It 'keeps every line within 80 columns (<_>)' -ForEach @('en', 'tr') {
            foreach ($fixture in $script:fixture, $script:quiet) {
                foreach ($line in (Get-Report $fixture $_)) { $line.Length | Should -BeLessOrEqual 80 -Because $line }
            }
        }

        It 'prints the Turkish screen from tr.json, with invariant digits' {
            $tr = Get-Strings 'tr'
            $lines = Get-Report $script:fixture 'tr'
            $lines[1] | Should -BeExactly $tr.'doctor.heading'
            ($lines -join ' ') | Should -BeLike '*6.9 ms*'
            ($lines -join ' ') | Should -Not -BeLike '*6,9 ms*'
            $lines | Should -Contain ([string]::Format([Globalization.CultureInfo]::InvariantCulture, $tr.'doctor.foundHeading', $script:fixture.Findings.Count))
        }

        It 'formats every finding code the judges can raise, and never throws on missing numbers' {
            $codes = @()
            foreach ($name in $script:doctorFiles) {
                $source = [IO.File]::ReadAllText((Join-Path $script:runtimeRoot "doctor/$name.ps1"), $script:utf8)
                $codes += @([regex]::Matches($source, "-Code '([a-z_]+)'") | ForEach-Object { $_.Groups[1].Value })
            }
            $codes += 'cpu_thermal', 'cpu_power_limit', 'limited_cause_unknown', 'gpu_thermal', 'gpu_power_limit', 'gpu_limited_cause_unknown'
            $codes = @($codes | Sort-Object -Unique)
            $codes.Count | Should -BeGreaterThan 20
            $generic = (Get-Strings 'en').'doctor.finding.generic'
            foreach ($code in $codes) {
                $entry = [pscustomobject]@{ Code = $code; Severity = 'warning'; Subject = 'gateway'; Measured = @{}; Manual = ''; Signal = 'x'; Fix = ''; Repair = '' }
                $lines = @(Format-FpsDoctorFinding -Entry $entry -Days 7 -Language en)
                # A suite that only ran has a sentence of its own, which states no number.
                if ($code -ceq 'peripheral_suite') { (Get-Flat $lines) | Should -Not -Match '\d'; continue }
                (Get-Flat $lines) | Should -BeLike "*$generic" -Because "$code has no numbers here"
            }
            foreach ($entry in $script:fixture.Findings) {
                (Get-Flat @(Format-FpsDoctorFinding -Entry $entry -Days 7 -Language en)) | Should -Not -BeLike "*$generic*" -Because "$($entry.Code) was measured"
            }
        }

        It 'marks the severity with a word-free sign that reads without colour' {
            $entry = [pscustomobject]@{ Code = 'whea_errors'; Severity = 'critical'; Subject = 'hardware'; Measured = @{ Count = 4; Uncorrected = 1 }; Manual = ''; Signal = 'events'; Fix = ''; Repair = '' }
            @(Format-FpsDoctorFinding -Entry $entry -Days 7 -Language en)[0] | Should -BeExactly ' !! Hardware: Windows recorded hardware errors in the last 7 days: 4 in all, 1'
        }
    }

    Context 'the questions and the progress lines' {
        It 'asks before the PresentMon download with its version and its measured size (<_>)' -ForEach @('en', 'tr') {
            $pin = @{ Version = '2.5.1'; Url = 'https://example.invalid/p.exe'; Bytes = 956768; Sha256 = 'x' }
            $lines = @(Format-FpsDoctorConsent -Pin $pin -Language $_)
            $text = $lines -join ' '
            $text | Should -BeLike '*PresentMon 2.5.1*'
            $text | Should -BeLike "*$(Format-FpsSize -Bytes 956768 -Language $_)*"
            $text | Should -BeLike "*$((Get-Strings $_).'main.advancedWord')*"
            foreach ($line in $lines) { $line.Length | Should -BeLessOrEqual 78 }
        }

        It 'counts the seconds on the progress line' {
            Format-FpsDoctorProgress -Elapsed 15 -Total 60 -Language en | Should -BeExactly 'Measuring: 15 of 60 seconds ...'
        }

        It 'asks before a fix with the name of the setting, and before the repair on its own' {
            $fix = @(Format-FpsDoctorFixPrompt -Name 'Remove superseded Windows components' -Language en) -join ' '
            $fix | Should -BeLike '*fpstune can do this for you: Remove superseded Windows components. To do it now, type yes and press Enter.*'
            $repair = @(Format-FpsDoctorRepairPrompt -Code 'system-files' -Language en) -join ' '
            $repair | Should -BeLike '*the PC is not restarted*type yes and press Enter*'
            @(Format-FpsDoctorRepairPrompt -Code 'no-such-repair' -Language en).Count | Should -Be 0
        }

        It 'reports each repair step from its exit code' {
            $steps = @([pscustomobject]@{ Step = 'component-store'; ExitCode = 0; Ok = $true }, [pscustomobject]@{ Step = 'system-files'; ExitCode = 1; Ok = $false })
            @(Format-FpsDoctorRepairResult -Steps $steps -Language en) | Should -Be @('Windows finished this check.', 'Windows could not finish this check (code 1).')
            Format-FpsDoctorRepairStep -Step 'system-files' -Language en | Should -BeExactly 'Windows is checking its system files ...'
        }
    }

    Context 'doctor.* strings' {
        It 'en and tr hold the same doctor.* keys with the same placeholders' {
            $en = Get-Strings 'en'
            $tr = Get-Strings 'tr'
            $enKeys = @($en.PSObject.Properties.Name | Where-Object { $_ -clike 'doctor.*' } | Sort-Object)
            $trKeys = @($tr.PSObject.Properties.Name | Where-Object { $_ -clike 'doctor.*' } | Sort-Object)
            $enKeys.Count | Should -BeGreaterThan 100
            (Compare-Object $enKeys $trKeys -CaseSensitive) | Should -BeNullOrEmpty
            foreach ($key in $enKeys) {
                $a = @([regex]::Matches([string]$en.$key, '\{\d\}') | ForEach-Object { $_.Value } | Sort-Object -Unique) -join ''
                $b = @([regex]::Matches([string]$tr.$key, '\{\d\}') | ForEach-Object { $_.Value } | Sort-Object -Unique) -join ''
                $b | Should -BeExactly $a -Because $key
            }
        }

        It 'has a sentence for every reason code a doctor file can give' {
            $en = Get-Strings 'en'
            # Hyphenated words in quotes that are not reason codes.
            $other = 'fan-curve', 'fpstune-doctor', 'system-files', 'component-store', 'no-fix'
            $codes = @()
            foreach ($name in $script:doctorFiles) {
                $source = [IO.File]::ReadAllText((Join-Path $script:runtimeRoot "doctor/$name.ps1"), $script:utf8)
                $codes += @([regex]::Matches($source, "'([a-z]+(?:-[a-z0-9]+)+)'") | ForEach-Object { $_.Groups[1].Value })
            }
            $codes = @($codes | Sort-Object -Unique | Where-Object { $other -cnotcontains $_ })
            $codes.Count | Should -BeGreaterThan 40
            foreach ($code in $codes) {
                $en.PSObject.Properties["doctor.reason.$code"] | Should -Not -BeNullOrEmpty -Because "the reason '$code' needs the string doctor.reason.$code"
            }
            Get-FpsDoctorReasonText -Code 'vendor-gap-amd' -Language en | Should -BeExactly $en.'doctor.reason.vendor-gap-amd'
            Get-FpsDoctorReasonText -Code 'a-code-from-the-future' -Language en | Should -BeExactly $en.'doctor.reason.unknown'
            Get-FpsDoctorReasonText -Code '' -Language en | Should -BeExactly $en.'doctor.reason.unknown'
        }

        It 'has a name for every signal that can be unmeasured' {
            $en = Get-Strings 'en'
            foreach ($signal in @($script:FpsDoctorSignalOrder) + @('gpu_temperature', 'gpu_vram', 'dpc', 'memory', 'drive_temperature', 'drive_wear')) {
                $en.PSObject.Properties["doctor.signal.$signal"] | Should -Not -BeNullOrEmpty -Because $signal
            }
        }

        It 'states a measured value only through a placeholder: no digit before a unit in the strings (C11)' {
            foreach ($language in 'en', 'tr') {
                foreach ($property in (Get-Strings $language).PSObject.Properties) {
                    if ($property.Name -cnotlike 'doctor.*') { continue }
                    [string]$property.Value | Should -Not -Match '\d\s*(%|ms\b|fps\b|GB\b)|%\d' -Because $property.Name
                }
            }
        }
    }
}
