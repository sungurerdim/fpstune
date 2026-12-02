# GPU and component limits (#131 D3): the nvidia-smi line and report readers,
# the context and sample over mocked CIM and a mocked nvidia-smi, and the
# verdict. Nothing reads the machine outside the NeedsWindows block.
BeforeDiscovery {
    $script:onWindows = ($env:OS -ceq 'Windows_NT')
}

Describe 'Doctor GPU' {
    BeforeAll {
        if (-not (Get-Command Get-CimInstance -ErrorAction SilentlyContinue)) { function global:Get-CimInstance { param($ClassName, $Namespace, $Filter) } }
        . (Join-Path $PSScriptRoot '../../doctor/Sampler.ps1')
        . (Join-Path $PSScriptRoot '../../doctor/Gpu.ps1')

        $script:luid = '0X00000000_0X0000C1A2'
        $script:game = [pscustomobject]@{ Ok = $true; Reason = ''; ProcessId = 700; Luid = $script:luid; Name = 'game.exe' }
        $script:gib = [double]1073741824

        function New-Sample {
            param($Bits = 0, $Temperature = 60, $Margin = $null, $Card = 97, [double]$Used = 4, $Total = 8, [int]$Count = 1, [double]$Util = 96)
            1..$Count | ForEach-Object {
                $totalBytes = $null
                if ($null -ne $Total) { $totalBytes = $Total * $script:gib }
                [pscustomobject]@{
                    Ok = $true; Reason = ''; Engines = @{ '3D' = $Util; 'Copy' = 2.5 }; Utilization3D = $Util
                    AdapterDedicatedBytes = $Used * $script:gib; GameDedicatedBytes = ($Used - 1) * $script:gib
                    TemperatureC = $Temperature; MarginC = $Margin; ThrottleBits = $Bits; CardUtilization = $Card
                    VramTotalBytes = $totalBytes; NvidiaReason = ''
                }
            }
        }
        function New-Context([string]$Vendor = 'nvidia', [string]$Kind = 'absolute', $Limit = 90, [string]$Reason = '') {
            [pscustomobject]@{ Vendors = @($Vendor); Vendor = $Vendor; NvidiaSmi = 'smi'; Index = 0; LimitKind = $Kind; LimitC = $Limit; LimitReason = $Reason; VramTotalBytes = $null }
        }
    }

    Context 'reading nvidia-smi' {
        It 'reads a numeric line, the bitmask as hexadecimal' {
            $row = ConvertFrom-FpsDoctorSmiLine -Line '0, 97, 71, 0x0000000000000044, 6123, 8192' -Fields $script:FpsDoctorSmiFields
            $row['index'] | Should -Be 0
            $row['utilization.gpu'] | Should -Be 97
            $row['temperature.gpu'] | Should -Be 71
            $row['clocks_throttle_reasons.active'] | Should -Be 0x44
            $row['memory.total'] | Should -Be 8192
        }
        It 'reads a field that is not a number as absent, and a decimal point under this culture' {
            $row = ConvertFrom-FpsDoctorSmiLine -Line '[N/A], 12.5' -Fields 'a', 'b'
            $row.ContainsKey('a') | Should -BeTrue
            $row['a'] | Should -BeNullOrEmpty
            $row['b'] | Should -Be 12.5
        }
        It 'refuses a line with another field count' {
            ConvertFrom-FpsDoctorSmiLine -Line 'Field "x" is not a valid field to query.' -Fields 'a', 'b' | Should -BeNullOrEmpty
            ConvertFrom-FpsDoctorSmiLine -Line $null -Fields 'a', 'b' | Should -BeNullOrEmpty
        }
        It 'reads the maximum operating temperature from the report' {
            $xml = @'
<?xml version="1.0" ?>
<!DOCTYPE nvidia_smi_log SYSTEM "nvsmi_device_v12.dtd">
<nvidia_smi_log><gpu id="00000000:01:00.0"><temperature>
<gpu_temp>52 C</gpu_temp><gpu_temp_max_threshold>98 C</gpu_temp_max_threshold>
<gpu_temp_slow_threshold>95 C</gpu_temp_slow_threshold><gpu_temp_max_gpu_threshold>93 C</gpu_temp_max_gpu_threshold>
</temperature></gpu></nvidia_smi_log>
'@
            ConvertFrom-FpsDoctorSmiXml -Text $xml | Should -Be 93
        }
        It 'answers nothing for a report without the threshold, or that is not XML' {
            ConvertFrom-FpsDoctorSmiXml -Text '<nvidia_smi_log><gpu><temperature><gpu_temp_max_gpu_threshold>N/A</gpu_temp_max_gpu_threshold></temperature></gpu></nvidia_smi_log>' | Should -BeNullOrEmpty
            ConvertFrom-FpsDoctorSmiXml -Text 'not xml <' | Should -BeNullOrEmpty
            ConvertFrom-FpsDoctorSmiXml -Text $null | Should -BeNullOrEmpty
        }
        It 'knows the three vendors by PCI id' {
            Get-FpsDoctorGpuVendor 'PCI\VEN_10DE&DEV_2484' | Should -BeExactly 'nvidia'
            Get-FpsDoctorGpuVendor 'pci\ven_1002&dev_73bf' | Should -BeExactly 'amd'
            Get-FpsDoctorGpuVendor 'PCI\VEN_8086&DEV_9A49' | Should -BeExactly 'intel'
            Get-FpsDoctorGpuVendor 'ROOT\BASICDISPLAY\0000' | Should -BeExactly 'other'
        }
    }

    Context 'the context' {
        BeforeEach {
            Mock Read-FpsDoctorVramTotalBytes { $null }
            Mock Find-FpsDoctorNvidiaSmi { 'smi' }
            Mock Get-CimInstance { [pscustomobject]@{ PNPDeviceID = 'PCI\VEN_10DE&DEV_2484' } }
        }
        It 'takes the busiest card and the margin field when the driver has it' {
            Mock Invoke-FpsDoctorNvidiaSmi {
                $query = [string]$Arguments[0]
                if ($query -ceq '--query-gpu=index,utilization.gpu') { return [pscustomobject]@{ ExitCode = 0; Lines = @('0, 3', '1, 98') } }
                if ($query -ceq '--query-gpu=temperature.gpu.tlimit') { return [pscustomobject]@{ ExitCode = 0; Lines = @('21') } }
                throw "unexpected: $query"
            }
            $context = Read-FpsDoctorGpuContext
            $context.Vendor | Should -BeExactly 'nvidia'
            $context.NvidiaSmi | Should -BeExactly 'smi'
            $context.Index | Should -Be 1
            $context.LimitKind | Should -BeExactly 'margin'
            $context.LimitReason | Should -BeExactly ''
            Should -Invoke Invoke-FpsDoctorNvidiaSmi -Times 1 -ParameterFilter { $Arguments -ccontains '--id=1' }
        }
        It 'falls back to the report when the driver does not know the margin field' {
            Mock Invoke-FpsDoctorNvidiaSmi {
                $query = [string]$Arguments[0]
                if ($query -ceq '--query-gpu=index,utilization.gpu') { return [pscustomobject]@{ ExitCode = 0; Lines = @('0, 98') } }
                if ($query -ceq '-q') { return [pscustomobject]@{ ExitCode = 0; Lines = @('<nvidia_smi_log><gpu><temperature>', '<gpu_temp_max_gpu_threshold>91 C</gpu_temp_max_gpu_threshold>', '</temperature></gpu></nvidia_smi_log>') } }
                [pscustomobject]@{ ExitCode = 2; Lines = @('Field "temperature.gpu.tlimit" is not a valid field to query.') }
            }
            $context = Read-FpsDoctorGpuContext
            $context.LimitKind | Should -BeExactly 'absolute'
            $context.LimitC | Should -Be 91
        }
        It 'says the limit is unreadable when neither source has it' {
            Mock Invoke-FpsDoctorNvidiaSmi {
                if ([string]$Arguments[0] -ceq '--query-gpu=index,utilization.gpu') { return [pscustomobject]@{ ExitCode = 0; Lines = @('0, 98') } }
                [pscustomobject]@{ ExitCode = 0; Lines = @('[N/A]') }
            }
            $context = Read-FpsDoctorGpuContext
            $context.NvidiaSmi | Should -BeExactly 'smi'
            $context.LimitKind | Should -BeExactly ''
            $context.LimitReason | Should -BeExactly 'limit-unreadable'
        }
        It 'does not trust a failed nvidia-smi: <Reason>' -ForEach @(
            @{ Reason = 'nvidia-smi-failed'; Path = 'smi' }
            @{ Reason = 'nvidia-smi-missing'; Path = '' }
        ) {
            Mock Find-FpsDoctorNvidiaSmi { $Path }
            Mock Invoke-FpsDoctorNvidiaSmi { [pscustomobject]@{ ExitCode = 9; Lines = @('0, 98') } }
            $context = Read-FpsDoctorGpuContext
            $context.NvidiaSmi | Should -BeExactly ''
            $context.LimitReason | Should -BeExactly $Reason
        }
        It 'records the gap on <Vendor> and never asks nvidia-smi' -ForEach @(
            @{ Vendor = 'amd'; Id = 'PCI\VEN_1002&DEV_73BF' }
            @{ Vendor = 'intel'; Id = 'PCI\VEN_8086&DEV_56A0' }
        ) {
            Mock Get-CimInstance { [pscustomobject]@{ PNPDeviceID = $Id } }
            Mock Invoke-FpsDoctorNvidiaSmi { throw 'must not run' }
            Mock Read-FpsDoctorVramTotalBytes { 8589934592 }
            $context = Read-FpsDoctorGpuContext
            $context.Vendor | Should -BeExactly $Vendor
            $context.LimitReason | Should -BeExactly "vendor-gap-$Vendor"
            $context.VramTotalBytes | Should -Be 8589934592
            $script:FpsDoctorGpuGaps[$Vendor] | Should -Not -BeNullOrEmpty
        }
        It 'does not name one vendor on a machine with two' {
            Mock Get-CimInstance { @([pscustomobject]@{ PNPDeviceID = 'PCI\VEN_8086&DEV_9A49' }, [pscustomobject]@{ PNPDeviceID = 'PCI\VEN_1002&DEV_73BF' }) }
            $context = Read-FpsDoctorGpuContext
            $context.Vendor | Should -BeExactly 'unknown'
            $context.VramTotalBytes | Should -BeNullOrEmpty
            Should -Invoke Read-FpsDoctorVramTotalBytes -Times 0
        }
    }

    Context 'the sample' {
        BeforeEach {
            Mock Get-CimInstance {
                if ($ClassName -clike '*GPUEngine') {
                    return @(
                        [pscustomobject]@{ Name = 'pid_700_luid_0x00000000_0x0000C1A2_phys_0_eng_0_engtype_3D'; UtilizationPercentage = 90 }
                        [pscustomobject]@{ Name = 'pid_700_luid_0x00000000_0x0000C1A2_phys_0_eng_5_engtype_3D'; UtilizationPercentage = 5 }
                        [pscustomobject]@{ Name = 'pid_700_luid_0x00000000_0x0000C1A2_phys_0_eng_1_engtype_Copy'; UtilizationPercentage = 3 }
                        [pscustomobject]@{ Name = 'pid_700_luid_0x00000000_0x0000FFFF_phys_0_eng_0_engtype_3D'; UtilizationPercentage = 40 }
                        [pscustomobject]@{ Name = 'pid_900_luid_0x00000000_0x0000C1A2_phys_0_eng_0_engtype_3D'; UtilizationPercentage = 7 }
                    )
                }
                if ($ClassName -clike '*GPUAdapterMemory') {
                    return @(
                        [pscustomobject]@{ Name = 'luid_0x00000000_0x0000FFFF_phys_0'; DedicatedUsage = 1 }
                        [pscustomobject]@{ Name = 'luid_0x00000000_0x0000C1A2_phys_0'; DedicatedUsage = 5000000000 }
                    )
                }
                @(
                    [pscustomobject]@{ Name = 'pid_900_luid_0x00000000_0x0000C1A2_phys_0'; DedicatedUsage = 2 }
                    [pscustomobject]@{ Name = 'pid_700_luid_0x00000000_0x0000C1A2_phys_0'; DedicatedUsage = 4000000000 }
                )
            }
        }
        It 'reads the game''s engines and memory on its adapter, and the card through nvidia-smi' {
            Mock Invoke-FpsDoctorNvidiaSmi { [pscustomobject]@{ ExitCode = 0; Lines = @('0, 97, 71, 0x0000000000000004, 6123, 8192, 12') } }
            $sample = Read-FpsDoctorGpuSample -Game $script:game -Context (New-Context -Kind 'margin' -Limit $null)
            $sample.Ok | Should -BeTrue
            $sample.Utilization3D | Should -Be 95
            $sample.Engines['Copy'] | Should -Be 3
            $sample.AdapterDedicatedBytes | Should -Be 5000000000
            $sample.GameDedicatedBytes | Should -Be 4000000000
            $sample.TemperatureC | Should -Be 71
            $sample.MarginC | Should -Be 12
            $sample.ThrottleBits | Should -Be 4
            $sample.CardUtilization | Should -Be 97
            $sample.VramTotalBytes | Should -Be (8192 * 1048576)
            Should -Invoke Invoke-FpsDoctorNvidiaSmi -Times 1 -ParameterFilter {
                $Arguments[0] -ceq '--query-gpu=index,utilization.gpu,temperature.gpu,clocks_throttle_reasons.active,memory.used,memory.total,temperature.gpu.tlimit' -and
                $Arguments[1] -ceq '--format=csv,noheader,nounits'
            }
        }
        It 'keeps the counter reading and says why when nvidia-smi fails' {
            Mock Invoke-FpsDoctorNvidiaSmi { [pscustomobject]@{ ExitCode = 1; Lines = @('0, 97, 71, 0x0, 1, 2') } }
            $sample = Read-FpsDoctorGpuSample -Game $script:game -Context (New-Context)
            $sample.Ok | Should -BeTrue
            $sample.Utilization3D | Should -Be 95
            $sample.TemperatureC | Should -BeNullOrEmpty
            $sample.ThrottleBits | Should -BeNullOrEmpty
            $sample.NvidiaReason | Should -BeExactly 'nvidia-smi-failed'
        }
        It 'does not run nvidia-smi without a path, and carries the context''s memory size' {
            Mock Invoke-FpsDoctorNvidiaSmi { throw 'must not run' }
            $context = New-Context -Vendor 'amd' -Kind '' -Limit $null
            $context.NvidiaSmi = ''
            $context.VramTotalBytes = 123
            $sample = Read-FpsDoctorGpuSample -Game $script:game -Context $context
            $sample.NvidiaReason | Should -BeExactly 'not-nvidia'
            $sample.VramTotalBytes | Should -Be 123
        }
        It 'is unmeasured without a game or without the engine class' {
            (Read-FpsDoctorGpuSample -Game ([pscustomobject]@{ Ok = $false; Reason = 'no-game' }) -Context $null).Reason | Should -BeExactly 'no-game'
            Mock Get-CimInstance { throw 'gone' }
            (Read-FpsDoctorGpuSample -Game $script:game -Context $null).Reason | Should -BeExactly 'cim-failed'
        }
    }

    Context 'the throttle reason' {
        It 'answers <Verdict> for the bitmask <Bits>' -ForEach @(
            @{ Bits = 0x0; Verdict = 'none'; Severity = '' }
            @{ Bits = 0x1; Verdict = 'none'; Severity = '' }
            @{ Bits = 0x20; Verdict = 'gpu_thermal'; Severity = 'warning' }
            @{ Bits = 0x40; Verdict = 'gpu_thermal'; Severity = 'warning' }
            @{ Bits = 0x44; Verdict = 'gpu_thermal'; Severity = 'warning' }
            @{ Bits = 0x4; Verdict = 'gpu_power_limit'; Severity = 'info' }
            @{ Bits = 0x80; Verdict = 'gpu_power_limit'; Severity = 'info' }
            @{ Bits = 0x8; Verdict = 'gpu_limited_cause_unknown'; Severity = 'warning' }
        ) {
            $result = Get-FpsDoctorGpuVerdict -Samples (New-Sample -Bits $Bits -Count 20) -Context (New-Context)
            $result.Signal | Should -BeExactly 'gpu'
            $result.Verdict | Should -BeExactly $Verdict
            $result.Samples.Count | Should -Be 20
            $found = @($result.Findings | Where-Object { $_.Code -ceq $Verdict })
            if ($Severity) { $found[0].Severity | Should -BeExactly $Severity; $found[0].Subject | Should -BeExactly 'nvidia' }
            else { $found.Count | Should -Be 0 }
        }
        It 'does not judge the bits of a card that is not rendering' {
            $result = Get-FpsDoctorGpuVerdict -Samples (New-Sample -Bits 0x20 -Card 2 -Count 10) -Context (New-Context)
            $result.Verdict | Should -BeExactly 'unmeasured'
            $result.Reason | Should -BeExactly 'gpu-not-rendering'
        }
        It 'records the <Vendor> gap as the reason, and still measures utilization and memory' -ForEach @(
            @{ Vendor = 'amd' }, @{ Vendor = 'intel' }
        ) {
            $samples = New-Sample -Bits $null -Temperature $null -Card $null -Count 10
            $result = Get-FpsDoctorGpuVerdict -Samples $samples -Context (New-Context -Vendor $Vendor -Kind '' -Limit $null -Reason "vendor-gap-$Vendor")
            $result.Verdict | Should -BeExactly 'unmeasured'
            $result.Reason | Should -BeExactly "vendor-gap-$Vendor"
            $result.Measured.Temperature.Status | Should -BeExactly 'unmeasured'
            $result.Measured.Temperature.Reason | Should -BeExactly "vendor-gap-$Vendor"
            $result.Measured.Utilization3D.Median | Should -Be 96
            $result.Measured.Engines['Copy'].Max | Should -Be 2.5
            $result.Measured.Vram.Status | Should -BeExactly 'measured'
            $result.Findings.Count | Should -Be 0
        }
        It 'is unmeasured with the reader''s reason when no sample was read' {
            $result = Get-FpsDoctorGpuVerdict -Samples @([pscustomobject]@{ Ok = $false; Reason = 'class-missing' }) -Context (New-Context)
            $result.Verdict | Should -BeExactly 'unmeasured'
            $result.Reason | Should -BeExactly 'class-missing'
            (Get-FpsDoctorGpuVerdict -Samples $null -Context $null).Reason | Should -BeExactly 'no-samples'
        }
    }

    Context 'temperature against the card''s own limit' {
        It 'finds nothing well under the limit' {
            $result = Get-FpsDoctorGpuVerdict -Samples (New-Sample -Temperature 70 -Count 20) -Context (New-Context -Limit 90)
            $result.Measured.Temperature.Status | Should -BeExactly 'measured'
            @($result.Findings | Where-Object { $_.Code -clike 'gpu_temp*' }).Count | Should -Be 0
        }
        It 'warns, with the fan-curve step, when the reading stays near the limit' {
            $result = Get-FpsDoctorGpuVerdict -Samples (New-Sample -Temperature 86 -Count 20) -Context (New-Context -Limit 90)
            $finding = @($result.Findings | Where-Object { $_.Code -ceq 'gpu_temp_near_limit' })[0]
            $finding.Severity | Should -BeExactly 'warning'
            $finding.Manual | Should -BeExactly 'fan-curve'
            $finding.Measured.Near | Should -Be 20
            $finding.Measured.LimitC | Should -Be 90
            $finding.Measured.Temperature.Max | Should -Be 86
        }
        It 'does not warn for a short visit near the limit' {
            $samples = @(New-Sample -Temperature 70 -Count 18) + @(New-Sample -Temperature 87 -Count 2)
            $result = Get-FpsDoctorGpuVerdict -Samples $samples -Context (New-Context -Limit 90)
            $result.Measured.Temperature.Near | Should -Be 2
            @($result.Findings | Where-Object { $_.Code -clike 'gpu_temp*' }).Count | Should -Be 0
        }
        It 'is critical at the limit, even once' {
            $samples = @(New-Sample -Temperature 70 -Count 19) + @(New-Sample -Temperature 90)
            $finding = @((Get-FpsDoctorGpuVerdict -Samples $samples -Context (New-Context -Limit 90)).Findings | Where-Object { $_.Code -ceq 'gpu_temp_at_limit' })[0]
            $finding.Severity | Should -BeExactly 'critical'
            $finding.Manual | Should -BeExactly ''
        }
        It 'judges the margin the driver reports: <Margin> left is <Code>' -ForEach @(
            @{ Margin = 30; Code = '' }
            @{ Margin = 5; Code = 'gpu_temp_near_limit' }
            @{ Margin = 0; Code = 'gpu_temp_at_limit' }
            @{ Margin = -2; Code = 'gpu_temp_at_limit' }
        ) {
            $result = Get-FpsDoctorGpuVerdict -Samples (New-Sample -Margin $Margin -Count 10) -Context (New-Context -Kind 'margin' -Limit $null)
            $codes = @($result.Findings | Where-Object { $_.Code -clike 'gpu_temp*' } | ForEach-Object { $_.Code })
            if ($Code) { $codes | Should -Be @($Code); $result.Findings[0].Manual | Should -BeExactly 'fan-curve' } else { $codes.Count | Should -Be 0 }
        }
        It 'makes no finding and says why when the limit is unreadable, however hot the card' {
            $result = Get-FpsDoctorGpuVerdict -Samples (New-Sample -Temperature 99 -Count 20) -Context (New-Context -Kind '' -Limit $null -Reason 'limit-unreadable')
            $result.Measured.Temperature.Status | Should -BeExactly 'unmeasured'
            $result.Measured.Temperature.Reason | Should -BeExactly 'limit-unreadable'
            $result.Measured.Temperature.Stats.Max | Should -Be 99
            @($result.Findings | Where-Object { $_.Code -clike 'gpu_temp*' }).Count | Should -Be 0
        }
    }

    Context 'dedicated memory' {
        It 'warns when the card''s memory stays nearly full' {
            $result = Get-FpsDoctorGpuVerdict -Samples (New-Sample -Used 7.8 -Total 8 -Count 20) -Context (New-Context)
            $finding = @($result.Findings | Where-Object { $_.Code -ceq 'gpu_vram_near_full' })[0]
            $finding.Measured.Full | Should -Be 20
            $finding.Measured.TotalBytes | Should -Be (8 * $script:gib)
        }
        It 'does not warn with room left' {
            $result = Get-FpsDoctorGpuVerdict -Samples (New-Sample -Used 6 -Total 8 -Count 20) -Context (New-Context)
            $result.Measured.Vram.Status | Should -BeExactly 'measured'
            @($result.Findings | Where-Object { $_.Code -ceq 'gpu_vram_near_full' }).Count | Should -Be 0
        }
        It 'makes no finding and says why when the card''s size is unknown' {
            $result = Get-FpsDoctorGpuVerdict -Samples (New-Sample -Used 7.9 -Total $null -Count 20) -Context (New-Context)
            $result.Measured.Vram.Status | Should -BeExactly 'unmeasured'
            $result.Measured.Vram.Reason | Should -BeExactly 'size-unreadable'
            $result.Measured.Vram.Stats.Count | Should -Be 20
            @($result.Findings | Where-Object { $_.Code -ceq 'gpu_vram_near_full' }).Count | Should -Be 0
        }
    }
}

Describe 'Doctor GPU on this machine' -Tag 'NeedsWindows' -Skip:(-not $script:onWindows) {
    BeforeAll {
        . (Join-Path $PSScriptRoot '../../doctor/Sampler.ps1')
        . (Join-Path $PSScriptRoot '../../doctor/Gpu.ps1')
    }
    It 'reads the context and a sample without throwing, and judges them' {
        $context = Read-FpsDoctorGpuContext
        $context.Vendor | Should -BeIn @('nvidia', 'amd', 'intel', 'unknown')
        $sample = Read-FpsDoctorGpuSample -Game (Read-FpsDoctorGame) -Context $context
        $sample.Ok | Should -BeOfType [bool]
        (Get-FpsDoctorGpuVerdict -Samples @($sample) -Context $context).Signal | Should -BeExactly 'gpu'
    }
    It 'answers an exit code, not an error, for a tool that is not there' {
        (Invoke-FpsDoctorNvidiaSmi -Path (Join-Path $env:SystemRoot 'System32\fpstune-no-such-tool.exe') -Arguments @('-x')).ExitCode | Should -Be -1
    }
}
