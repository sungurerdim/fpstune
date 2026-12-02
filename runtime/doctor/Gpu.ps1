# GPU and component limits (unit D3 of #131). Windows PowerShell 5.1; ASCII only.
# Needs runtime/doctor/Sampler.ps1.
#
# Per sample, for the adapter the game renders on:
#   - utilization per engine type and dedicated memory, from the GPU counter
#     classes of Windows (every vendor);
#   - on NVIDIA, from nvidia-smi: temperature, the throttle reason bitmask, and
#     the distance to the card's own temperature limit.
#
# nvidia-smi is the driver's own tool and prints fixed, untranslated text. It
# is asked only for numeric query fields (--query-gpu ... csv,noheader,nounits)
# and its exit code is checked. The native invoker is not used: the doctor has
# to work on a machine that blocks it, and the public header pinned under
# runtime/tests/fixtures/nvidia/ holds driver setting ids only, no thermal
# function id.
#
# The temperature limit is the card's own, never a table:
#   margin    the query field temperature.gpu.tlimit: kelvin left to the
#             card's maximum operating temperature (0 = at the limit)
#   absolute  when that field is not there: the maximum operating threshold
#             from nvidia-smi's XML report (-q -x), in degrees Celsius
# With neither, there is no temperature finding and the reason says so.
#
# C10 gaps, on record here and in $script:FpsDoctorGpuGaps: AMD and Intel
# publish no in-box numeric source for a throttle reason or a temperature
# limit (their SDKs are compiled libraries, which this tool does not load).
# On those vendors both answers are "unmeasured" with the reason
# vendor-gap-amd or vendor-gap-intel; utilization and memory are still read.

$script:FpsDoctorAdapterMemoryClass = 'Win32_PerfFormattedData_GPUPerformanceCounters_GPUAdapterMemory'
$script:FpsDoctorProcessMemoryClass = 'Win32_PerfFormattedData_GPUPerformanceCounters_GPUProcessMemory'
$script:FpsDoctorGpuVendorIds = @{ '10DE' = 'nvidia'; '1002' = 'amd'; '8086' = 'intel' }
$script:FpsDoctorGpuGaps = @{
    amd   = 'No in-box numeric source for the throttle reason or the temperature limit (issues #64, #108).'
    intel = 'No in-box numeric source for the throttle reason or the temperature limit (issues #64, #108).'
}
# NVML clocks-throttle-reason bits (nvml.h): software and hardware thermal
# slowdown; software power cap and power-brake slowdown; hardware slowdown
# with no cause given. Bit 0x1 (idle) and the clock-setting bits limit nothing.
$script:FpsDoctorNvThermalBits = 0x20 -bor 0x40
$script:FpsDoctorNvPowerBits = 0x4 -bor 0x80
$script:FpsDoctorNvUnknownBits = 0x8
$script:FpsDoctorSmiFields = 'index', 'utilization.gpu', 'temperature.gpu', 'clocks_throttle_reasons.active', 'memory.used', 'memory.total'
$script:FpsDoctorSmiMarginField = 'temperature.gpu.tlimit'
# "Near the limit": within this many kelvin of the card's own limit.
$script:FpsDoctorTemperatureNearBand = 5
# Dedicated memory in use, as a share of the card's, from which the card is full.
$script:FpsDoctorVramFullShare = 0.95

function Get-FpsDoctorGpuVendor {
    # 'nvidia', 'amd', 'intel' or 'other', from the PCI vendor id in a PnP device id.
    param([AllowNull()][string]$PnpDeviceId)
    if (([string]$PnpDeviceId).ToUpperInvariant() -cmatch '^PCI\\VEN_([0-9A-F]{4})') {
        $vendor = $script:FpsDoctorGpuVendorIds[$Matches[1]]
        if ($vendor) { return $vendor }
    }
    'other'
}

function Find-FpsDoctorNvidiaSmi {
    # The full path of the driver's nvidia-smi.exe, or ''. No drive is assumed.
    $candidates = @()
    if ($env:SystemRoot) { $candidates += (Join-Path (Join-Path $env:SystemRoot 'System32') 'nvidia-smi.exe') }
    try {
        $command = Get-Command -Name 'nvidia-smi.exe' -CommandType Application -ErrorAction Stop | Select-Object -First 1
        if ($command) { $candidates += [string]$command.Source }
    }
    catch { $command = $null }
    foreach ($candidate in $candidates) {
        if ($candidate -and (Test-Path -LiteralPath $candidate -PathType Leaf)) { return $candidate }
    }
    ''
}

function Invoke-FpsDoctorNvidiaSmi {
    # Runs nvidia-smi and answers ExitCode and Lines. Never throws; a run that
    # could not start answers the exit code -1.
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string[]]$Arguments)
    $previous = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $global:LASTEXITCODE = 0
        $output = @(& $Path @Arguments 2>&1)
        $code = [int]$LASTEXITCODE
        $lines = [string[]]@($output | Where-Object { $_ -is [string] })
        return [pscustomobject]@{ ExitCode = $code; Lines = $lines }
    }
    catch {
        return [pscustomobject]@{ ExitCode = -1; Lines = [string[]]@() }
    }
    finally { $ErrorActionPreference = $previous }
}

function ConvertFrom-FpsDoctorSmiLine {
    # One csv,noheader,nounits line as field -> number. A field that is not a
    # number (the tool's "not available" marker) is $null; a line with another
    # field count is $null as a whole. A 0x value is read as hexadecimal. Pure.
    param([AllowNull()][string]$Line, [Parameter(Mandatory)][string[]]$Fields)
    $parts = @(([string]$Line).Split(','))
    if ($parts.Count -ne $Fields.Count) { return $null }
    $row = @{}
    for ($i = 0; $i -lt $Fields.Count; $i++) {
        $text = $parts[$i].Trim()
        $value = $null
        if ($text -cmatch '^0[xX]([0-9A-Fa-f]{1,16})$') {
            try { $value = [Convert]::ToInt64($Matches[1], 16) } catch { $value = $null }
        }
        else { $value = ConvertTo-FpsDoctorNumber $text }
        $row[$Fields[$i]] = $value
    }
    $row
}

function ConvertFrom-FpsDoctorSmiXml {
    # The card's maximum operating temperature in degrees Celsius from the text
    # of "nvidia-smi -q -x", or $null. The tags are fixed names; the value is a
    # number and the unit letter. No external definition file is fetched. Pure.
    param([AllowNull()][string]$Text)
    if ([string]::IsNullOrEmpty($Text)) { return $null }
    try {
        # The report names a definition file; it is cut out and never loaded.
        $document = New-Object Xml.XmlDocument
        $document.XmlResolver = $null
        $document.LoadXml(($Text -creplace '<!DOCTYPE[^>]*>', ''))
        $node = $document.SelectSingleNode('/nvidia_smi_log/gpu/temperature/gpu_temp_max_gpu_threshold')
        if ($null -ne $node -and ([string]$node.InnerText) -cmatch '^\s*(\d{1,3})\s*C\s*$') { return [double]$Matches[1] }
    }
    catch { return $null }
    $null
}

function Read-FpsDoctorVramTotalBytes {
    # The dedicated memory the one display driver wrote to its class key, or
    # $null when no key or more than one key holds it (which card is then unknown).
    $class = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}'
    $name = 'HardwareInformation.qwMemorySize'
    $found = @()
    try {
        foreach ($key in @(Get-ChildItem -LiteralPath $class -ErrorAction Stop)) {
            $value = $key.GetValue($name, $null)
            if ($value -is [byte[]] -and $value.Length -ge 8) { $found += [BitConverter]::ToInt64($value, 0) }
            elseif ($null -ne $value -and $value -isnot [byte[]]) { $found += [long]$value }
        }
    }
    catch { return $null }
    $found = @($found | Where-Object { $_ -gt 0 })
    if ($found.Count -eq 1) { return [double]$found[0] }
    $null
}

function Read-FpsDoctorGpuContext {
    <#
    .SYNOPSIS
      What does not change during the run: the vendors, the nvidia-smi path and
      card index, and how the card's own temperature limit can be read.
    .DESCRIPTION
      Read once, while the game runs. Never throws. Fields: Vendors, Vendor (the
      one vendor, or 'unknown' with several), NvidiaSmi (path or ''), Index,
      LimitKind ('margin', 'absolute' or ''), LimitC, LimitReason, VramTotalBytes.
    #>
    $vendors = @()
    $adapters = Get-FpsDoctorCim -ClassName 'Win32_VideoController'
    if ($adapters.Ok) {
        $vendors = @($adapters.Rows | ForEach-Object { Get-FpsDoctorGpuVendor ([string]$_.PNPDeviceID) } | Where-Object { $_ -cne 'other' } | Sort-Object -Unique)
    }
    $vendor = 'unknown'
    if ($vendors.Count -eq 1) { $vendor = [string]$vendors[0] }
    $context = [pscustomobject]@{
        Vendors = [string[]]$vendors; Vendor = $vendor; NvidiaSmi = ''; Index = 0
        LimitKind = ''; LimitC = $null; LimitReason = 'limit-unreadable'; VramTotalBytes = $null
    }
    if ($vendor -cne 'unknown' -and $script:FpsDoctorGpuGaps.ContainsKey($vendor)) { $context.LimitReason = "vendor-gap-$vendor" }
    if ($vendors.Count -le 1) { $context.VramTotalBytes = Read-FpsDoctorVramTotalBytes }
    if ($vendors -cnotcontains 'nvidia') { return $context }

    $smi = Find-FpsDoctorNvidiaSmi
    if ($smi.Length -eq 0) { $context.LimitReason = 'nvidia-smi-missing'; return $context }
    $fields = 'index', 'utilization.gpu'
    $list = Invoke-FpsDoctorNvidiaSmi -Path $smi -Arguments @("--query-gpu=$($fields -join ',')", '--format=csv,noheader,nounits')
    if ($list.ExitCode -ne 0) { $context.LimitReason = 'nvidia-smi-failed'; return $context }
    $busiest = $null
    foreach ($line in $list.Lines) {
        $row = ConvertFrom-FpsDoctorSmiLine -Line $line -Fields $fields
        if ($null -eq $row -or $null -eq $row['index']) { continue }
        if ($null -eq $busiest -or [double]$row['utilization.gpu'] -gt [double]$busiest['utilization.gpu']) { $busiest = $row }
    }
    if ($null -eq $busiest) { $context.LimitReason = 'nvidia-smi-failed'; return $context }
    $context.NvidiaSmi = $smi
    $context.Index = [int]$busiest['index']

    # A driver that does not know a query field fails the whole query, so the
    # margin field is asked for alone, once.
    $margin = Invoke-FpsDoctorNvidiaSmi -Path $smi -Arguments @("--query-gpu=$script:FpsDoctorSmiMarginField", '--format=csv,noheader,nounits', "--id=$($context.Index)")
    if ($margin.ExitCode -eq 0 -and $margin.Lines.Count -gt 0) {
        $row = ConvertFrom-FpsDoctorSmiLine -Line $margin.Lines[0] -Fields @($script:FpsDoctorSmiMarginField)
        if ($null -ne $row -and $null -ne $row[$script:FpsDoctorSmiMarginField]) { $context.LimitKind = 'margin'; $context.LimitReason = '' }
    }
    if ($context.LimitKind.Length -eq 0) {
        $report = Invoke-FpsDoctorNvidiaSmi -Path $smi -Arguments @('-q', '-x', "--id=$($context.Index)")
        if ($report.ExitCode -eq 0) {
            $limit = ConvertFrom-FpsDoctorSmiXml -Text ($report.Lines -join "`n")
            if ($null -ne $limit) { $context.LimitKind = 'absolute'; $context.LimitC = $limit; $context.LimitReason = '' }
        }
    }
    $context
}

function Read-FpsDoctorGpuSample {
    <#
    .SYNOPSIS
      One sample of the game's adapter. Never throws.
    .DESCRIPTION
      Fields: Engines (engine type -> percent, the game's own), Utilization3D
      (the game's), AdapterDedicatedBytes, GameDedicatedBytes, and from
      nvidia-smi when the context has it: TemperatureC, MarginC, ThrottleBits,
      CardUtilization, VramTotalBytes; NvidiaReason says why those are absent.
    #>
    param($Game, $Context)
    if ($null -eq $Game -or $Game.Ok -ne $true) { return New-FpsDoctorUnmeasured 'no-game' }
    $engines = Get-FpsDoctorCim -ClassName $script:FpsDoctorEngineClass
    if (-not $engines.Ok) { return New-FpsDoctorUnmeasured $engines.Reason }
    $luid = ([string]$Game.Luid).ToUpperInvariant()
    $types = @{}
    foreach ($row in $engines.Rows) {
        $parts = ConvertFrom-FpsDoctorEngineName ([string]$row.Name)
        if ($null -eq $parts -or $parts.ProcessId -ne $Game.ProcessId -or $parts.Luid -cne $luid) { continue }
        $value = ConvertTo-FpsDoctorNumber $row.UtilizationPercentage
        if ($null -eq $value) { continue }
        if (-not $types.ContainsKey($parts.Type)) { $types[$parts.Type] = [double]0 }
        $types[$parts.Type] += $value
    }
    $sample = [pscustomobject]@{
        Ok = $true; Reason = ''; Engines = $types; Utilization3D = $null
        AdapterDedicatedBytes = $null; GameDedicatedBytes = $null
        TemperatureC = $null; MarginC = $null; ThrottleBits = $null; CardUtilization = $null
        VramTotalBytes = $null; NvidiaReason = 'not-nvidia'
    }
    if ($types.ContainsKey('3D')) { $sample.Utilization3D = $types['3D'] }
    if ($null -ne $Context) { $sample.VramTotalBytes = $Context.VramTotalBytes }

    $memory = Get-FpsDoctorCim -ClassName $script:FpsDoctorAdapterMemoryClass
    if ($memory.Ok) {
        foreach ($row in $memory.Rows) {
            if (([string]$row.Name).ToUpperInvariant().StartsWith("LUID_${luid}_", [StringComparison]::Ordinal)) { $sample.AdapterDedicatedBytes = ConvertTo-FpsDoctorNumber $row.DedicatedUsage }
        }
    }
    $own = Get-FpsDoctorCim -ClassName $script:FpsDoctorProcessMemoryClass
    if ($own.Ok) {
        foreach ($row in $own.Rows) {
            if (([string]$row.Name).ToUpperInvariant().StartsWith("PID_$($Game.ProcessId)_LUID_${luid}_", [StringComparison]::Ordinal)) { $sample.GameDedicatedBytes = ConvertTo-FpsDoctorNumber $row.DedicatedUsage }
        }
    }

    if ($null -eq $Context -or [string]::IsNullOrEmpty([string]$Context.NvidiaSmi)) { return $sample }
    $fields = @($script:FpsDoctorSmiFields)
    if ($Context.LimitKind -ceq 'margin') { $fields += $script:FpsDoctorSmiMarginField }
    $run = Invoke-FpsDoctorNvidiaSmi -Path $Context.NvidiaSmi -Arguments @("--query-gpu=$($fields -join ',')", '--format=csv,noheader,nounits', "--id=$($Context.Index)")
    $row = $null
    if ($run.ExitCode -eq 0 -and $run.Lines.Count -gt 0) { $row = ConvertFrom-FpsDoctorSmiLine -Line $run.Lines[0] -Fields $fields }
    if ($null -eq $row) { $sample.NvidiaReason = 'nvidia-smi-failed'; return $sample }
    $sample.NvidiaReason = ''
    $sample.CardUtilization = $row['utilization.gpu']
    $sample.TemperatureC = $row['temperature.gpu']
    $sample.ThrottleBits = $row['clocks_throttle_reasons.active']
    if ($fields -ccontains $script:FpsDoctorSmiMarginField) { $sample.MarginC = $row[$script:FpsDoctorSmiMarginField] }
    # The tool reports mebibytes.
    if ($null -ne $row['memory.total'] -and $row['memory.total'] -gt 0) { $sample.VramTotalBytes = [double]$row['memory.total'] * 1048576 }
    $sample
}

function Get-FpsDoctorGpuVerdict {
    <#
    .SYNOPSIS
      The GPU verdict over the samples of a run. Pure.
    .DESCRIPTION
      Verdict is the throttle answer: gpu_thermal, gpu_power_limit,
      gpu_limited_cause_unknown, none, or unmeasured with a reason. A sample
      counts for it only while the card was busy: an idle card's bits say
      nothing about the game.
      Measured.Temperature and Measured.Vram each carry their own Status
      ('measured' or 'unmeasured') and Reason. Findings: the throttle reason
      (a power cap is 'info': a card at full load runs at its power cap),
      gpu_temp_at_limit (critical), gpu_temp_near_limit (warning; with Manual
      'fan-curve' when at least half the samples were near or at the limit),
      gpu_vram_near_full (warning).
    #>
    param([AllowNull()][AllowEmptyCollection()][object[]]$Samples, $Context)
    $all = [object[]]@($Samples | Where-Object { $null -ne $_ })
    $ok = @($all | Where-Object { $_.Ok -eq $true })
    if ($ok.Count -eq 0) {
        $reason = 'no-samples'
        foreach ($sample in $all) { if ($sample.Reason) { $reason = [string]$sample.Reason; break } }
        return New-FpsDoctorResult -Signal 'gpu' -Verdict 'unmeasured' -Reason $reason -Samples $all
    }
    $vendor = 'unknown'
    $limitKind = ''
    $limitC = $null
    $limitReason = 'limit-unreadable'
    if ($null -ne $Context) { $vendor = [string]$Context.Vendor; $limitKind = [string]$Context.LimitKind; $limitC = $Context.LimitC; if ($Context.LimitReason) { $limitReason = [string]$Context.LimitReason } }
    $gap = ''
    if ($script:FpsDoctorGpuGaps.ContainsKey($vendor)) { $gap = "vendor-gap-$vendor" }
    $findings = New-Object Collections.Generic.List[object]
    $subject = $vendor

    $engines = @{}
    foreach ($sample in $ok) {
        foreach ($type in @($sample.Engines.Keys)) {
            if (-not $engines.ContainsKey($type)) { $engines[$type] = New-Object Collections.Generic.List[object] }
            $engines[$type].Add($sample.Engines[$type])
        }
    }
    $engineStats = @{}
    foreach ($type in @($engines.Keys)) { $engineStats[$type] = Get-FpsDoctorStats -Values $engines[$type].ToArray() }

    # Throttle reason.
    $verdict = 'unmeasured'
    $reason = 'throttle-reason-unreadable'
    if ($gap) { $reason = $gap }
    $counts = @{ Thermal = 0; Power = 0; Unknown = 0; Busy = 0 }
    $withBits = @($ok | Where-Object { $null -ne $_.ThrottleBits })
    if ($withBits.Count -gt 0) {
        $busy = @($withBits | Where-Object { $null -ne $_.CardUtilization -and $_.CardUtilization -ge $script:FpsDoctorGameMinUtilization })
        $counts.Busy = $busy.Count
        if ($busy.Count -eq 0) { $reason = 'gpu-not-rendering' }
        else {
            foreach ($sample in $busy) {
                $bits = [long]$sample.ThrottleBits
                if (($bits -band $script:FpsDoctorNvThermalBits) -ne 0) { $counts.Thermal++ }
                if (($bits -band $script:FpsDoctorNvPowerBits) -ne 0) { $counts.Power++ }
                if (($bits -band $script:FpsDoctorNvUnknownBits) -ne 0) { $counts.Unknown++ }
            }
            $reason = ''
            $severity = 'warning'
            if ($counts.Thermal -gt 0) { $verdict = 'gpu_thermal' }
            elseif ($counts.Power -gt 0) { $verdict = 'gpu_power_limit'; $severity = 'info' }
            elseif ($counts.Unknown -gt 0) { $verdict = 'gpu_limited_cause_unknown' }
            else { $verdict = 'none' }
            if ($verdict -cne 'none') {
                $findings.Add((New-FpsDoctorFinding -Code $verdict -Severity $severity -Subject $subject -Measured @{ Samples = $busy.Count; Thermal = $counts.Thermal; Power = $counts.Power; Unknown = $counts.Unknown }))
            }
        }
    }

    # Temperature against the card's own limit.
    $readings = @($ok | Where-Object { $null -ne $_.TemperatureC })
    $temperature = @{ Status = 'unmeasured'; Reason = $limitReason; Stats = (Get-FpsDoctorStats -Values @($readings | ForEach-Object { $_.TemperatureC })); LimitKind = $limitKind; LimitC = $limitC; Near = 0; AtLimit = 0; Count = 0 }
    $judged = @()
    if ($limitKind -ceq 'margin') { $judged = @($ok | Where-Object { $null -ne $_.MarginC }) }
    elseif ($limitKind -ceq 'absolute' -and $null -ne $limitC) { $judged = $readings }
    if ($judged.Count -gt 0) {
        $band = $script:FpsDoctorTemperatureNearBand
        foreach ($sample in $judged) {
            $left = $null
            if ($limitKind -ceq 'margin') { $left = [double]$sample.MarginC } else { $left = [double]$limitC - [double]$sample.TemperatureC }
            if ($left -le 0) { $temperature.AtLimit++ }
            elseif ($left -le $band) { $temperature.Near++ }
        }
        $temperature.Status = 'measured'
        $temperature.Reason = ''
        $temperature.Count = $judged.Count
        $hot = $temperature.AtLimit + $temperature.Near
        $manual = ''
        if ($hot * 2 -ge $judged.Count) { $manual = 'fan-curve' }
        $numbers = @{ Samples = $judged.Count; Near = $temperature.Near; AtLimit = $temperature.AtLimit; Temperature = $temperature.Stats; LimitKind = $limitKind; LimitC = $limitC }
        if ($temperature.AtLimit -gt 0) { $findings.Add((New-FpsDoctorFinding -Code 'gpu_temp_at_limit' -Severity 'critical' -Subject $subject -Measured $numbers -Manual $manual)) }
        elseif ($manual) { $findings.Add((New-FpsDoctorFinding -Code 'gpu_temp_near_limit' -Severity 'warning' -Subject $subject -Measured $numbers -Manual $manual)) }
    }
    elseif ($limitKind) { $temperature.Reason = 'no-samples' }

    # Dedicated memory against the card's own size.
    $used = @($ok | Where-Object { $null -ne $_.AdapterDedicatedBytes })
    $vram = @{ Status = 'unmeasured'; Reason = 'counter-missing'; Stats = (Get-FpsDoctorStats -Values @($used | ForEach-Object { $_.AdapterDedicatedBytes })); GameStats = (Get-FpsDoctorStats -Values @($ok | ForEach-Object { $_.GameDedicatedBytes })); TotalBytes = $null; Full = 0 }
    if ($used.Count -gt 0) {
        $sized = @($used | Where-Object { $null -ne $_.VramTotalBytes -and $_.VramTotalBytes -gt 0 })
        if ($sized.Count -eq 0) { $vram.Reason = 'size-unreadable' }
        else {
            $vram.Status = 'measured'
            $vram.Reason = ''
            $vram.TotalBytes = $sized[0].VramTotalBytes
            $vram.Full = @($sized | Where-Object { $_.AdapterDedicatedBytes -ge $_.VramTotalBytes * $script:FpsDoctorVramFullShare }).Count
            if ($vram.Full * 2 -ge $sized.Count) {
                $findings.Add((New-FpsDoctorFinding -Code 'gpu_vram_near_full' -Severity 'warning' -Subject $subject -Measured @{ Samples = $sized.Count; Full = $vram.Full; UsedBytes = $vram.Stats; TotalBytes = $vram.TotalBytes }))
            }
        }
    }

    $measured = @{
        Vendor        = $vendor
        Utilization3D = (Get-FpsDoctorStats -Values @($ok | ForEach-Object { $_.Utilization3D }))
        Engines       = $engineStats
        Throttle      = $counts
        Temperature   = $temperature
        Vram          = $vram
    }
    New-FpsDoctorResult -Signal 'gpu' -Verdict $verdict -Reason $reason -Measured $measured -Samples $all -Findings $findings.ToArray()
}

Register-FpsDoctorCimClass -ClassName $script:FpsDoctorAdapterMemoryClass -Properties 'Name', 'DedicatedUsage'
Register-FpsDoctorCimClass -ClassName $script:FpsDoctorProcessMemoryClass -Properties 'Name', 'DedicatedUsage'
Register-FpsDoctorCimClass -ClassName 'Win32_VideoController' -Properties 'PNPDeviceID'
