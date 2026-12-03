# Processes and memory (unit D5 of #131). Windows PowerShell 5.1; ASCII only.
# Needs runtime/doctor/Sampler.ps1.
#
# While the game runs, per sample:
#   - every process: processor time and private bytes;
#   - the system: commit charge against the commit limit, and pages read back
#     from disk per second (hard faults);
#   - every logical processor: the share of its time spent in deferred
#     procedure calls (DPC).
#
# What the judge makes of them:
#   background_cpu     a process other than the game that kept costing
#                      processor time. Named, never stopped.
#   peripheral_suite   an RGB or peripheral suite that is running (#80). Named
#                      with what it cost, never stopped: the user decides.
#   dpc_high           a logical processor that spent a high share of its time
#                      in DPCs. This is a reading of the processor. DPC time
#                      belongs to no process, and which driver caused it needs
#                      a kernel trace this tool does not take: nothing is blamed.
#   memory_pressure    commit near its limit or sustained hard faults (D-11),
#                      naming the process that holds the most private memory.
#                      Nothing is purged or closed.
#
# Counters come from CIM classes whose names are the same on every Windows
# language. A process is told from another by its id; its name is an
# executable name, which is not translated.

$script:FpsDoctorPerfProcessClass = 'Win32_PerfFormattedData_PerfProc_Process'
$script:FpsDoctorPerfMemoryClass = 'Win32_PerfFormattedData_PerfOS_Memory'
$script:FpsDoctorPerfProcessorClass = 'Win32_PerfFormattedData_Counters_ProcessorInformation'
# Share of the whole machine's processor time (percent) a background process
# has to hold, as the median of the run, to be named.
$script:FpsDoctorBackgroundCpuShare = 5
# Share of one logical processor's time in DPCs (percent, median of the run).
$script:FpsDoctorDpcShare = 5
# Commit charge as a percent of the commit limit (median of the run).
$script:FpsDoctorCommitPercent = 90
# Pages read back from disk per second (median of the run).
$script:FpsDoctorPagesInput = 500
$script:FpsDoctorBackgroundMax = 3
# Executable names (without .exe, lower case) of RGB and peripheral suites,
# and the product each belongs to. Product names are proper nouns.
$script:FpsDoctorPeripheralSuiteNames = @{
    'icue'                           = 'Corsair iCUE'
    'lightingservice'                = 'ASUS Aura'
    'armourycrate.service'           = 'ASUS Armoury Crate'
    'armourycrate.usersessionhelper' = 'ASUS Armoury Crate'
    'razer synapse 3'                = 'Razer Synapse'
    'razerappengine'                 = 'Razer Synapse'
    'razer central'                  = 'Razer Synapse'
    'lghub'                          = 'Logitech G HUB'
    'lghub_agent'                    = 'Logitech G HUB'
    'steelseriesgg'                  = 'SteelSeries GG'
    'steelseriesengine'              = 'SteelSeries GG'
    'nzxt cam'                       = 'NZXT CAM'
    'msi.centralserver'              = 'MSI Center'
    'ledkeeper2'                     = 'MSI Mystic Light'
    'signalrgb'                      = 'SignalRGB'
    'openrgb'                        = 'OpenRGB'
}
# Looked up by exact key: a culture-aware table would fold I and i the Turkish way.
$script:FpsDoctorPeripheralSuites = New-Object Collections.Hashtable ([StringComparer]::Ordinal)
foreach ($name in $script:FpsDoctorPeripheralSuiteNames.Keys) { $script:FpsDoctorPeripheralSuites[$name] = $script:FpsDoctorPeripheralSuiteNames[$name] }

function ConvertTo-FpsDoctorProcessName {
    # A counter instance name without the "#2" Windows adds to a second
    # instance of the same executable.
    param([AllowNull()][string]$Name)
    ([string]$Name) -creplace '#\d+$', ''
}

function Read-FpsDoctorProcessSample {
    <#
    .SYNOPSIS
      One sample of the processes, the memory and the processors. Never throws.
    .DESCRIPTION
      Not Ok only when the process class cannot be read. Memory and Dpc each
      carry their own Ok and Reason, so one missing class does not cost the rest.
    #>
    param($Game)
    $read = Get-FpsDoctorCim -ClassName $script:FpsDoctorPerfProcessClass
    if (-not $read.Ok) { return New-FpsDoctorUnmeasured $read.Reason }
    $processes = New-Object Collections.Generic.List[object]
    foreach ($row in $read.Rows) {
        $id = ConvertTo-FpsDoctorNumber $row.IDProcess
        $name = [string]$row.Name
        if ($null -eq $id -or $id -le 0 -or $name -ceq '_Total') { continue }
        $processes.Add([pscustomobject]@{
                Name         = (ConvertTo-FpsDoctorProcessName $name)
                ProcessId    = [int]$id
                Cpu          = (ConvertTo-FpsDoctorNumber $row.PercentProcessorTime)
                PrivateBytes = (ConvertTo-FpsDoctorNumber $row.PrivateBytes)
            })
    }

    $memory = [pscustomobject]@{ Ok = $false; Reason = ''; CommitPercent = $null; CommittedBytes = $null; CommitLimit = $null; PagesInput = $null }
    $os = Get-FpsDoctorCim -ClassName $script:FpsDoctorPerfMemoryClass
    if (-not $os.Ok) { $memory.Reason = $os.Reason }
    else {
        $row = $os.Rows[0]
        $memory.CommitPercent = ConvertTo-FpsDoctorNumber $row.PercentCommittedBytesInUse
        $memory.CommittedBytes = ConvertTo-FpsDoctorNumber $row.CommittedBytes
        $memory.CommitLimit = ConvertTo-FpsDoctorNumber $row.CommitLimit
        $memory.PagesInput = ConvertTo-FpsDoctorNumber $row.PagesInputPersec
        $memory.Ok = ($null -ne $memory.CommitPercent -or $null -ne $memory.PagesInput)
        if (-not $memory.Ok) { $memory.Reason = 'counter-missing' }
    }

    $dpc = @{}
    $dpcReason = ''
    $logical = 0
    $cpu = Get-FpsDoctorCim -ClassName $script:FpsDoctorPerfProcessorClass
    if (-not $cpu.Ok) { $dpcReason = $cpu.Reason }
    else {
        foreach ($row in $cpu.Rows) {
            # "_Total" and "0,_Total" are sums; "0,3" is one logical processor.
            $name = [string]$row.Name
            if ($name.Length -eq 0 -or $name.Contains('_Total')) { continue }
            $logical++
            $value = ConvertTo-FpsDoctorNumber $row.PercentDPCTime
            if ($null -ne $value) { $dpc[$name] = $value }
        }
        if ($dpc.Count -eq 0) { $dpcReason = 'counter-missing' }
    }
    if ($logical -le 0) { $logical = [Environment]::ProcessorCount }

    [pscustomobject]@{
        Ok                = $true
        Reason            = ''
        Processes         = [object[]]$processes.ToArray()
        LogicalProcessors = $logical
        Memory            = $memory
        Dpc               = $dpc
        DpcReason         = $dpcReason
    }
}

function Get-FpsDoctorProcessVerdict {
    <#
    .SYNOPSIS
      What the processes, the memory and the processors showed over a run. Pure.
    .DESCRIPTION
      Verdict: 'measured', or 'unmeasured' with a reason. Findings as listed at
      the top of this file. Measured: Processes (per process: Name, ProcessId,
      IsGame, CpuShare and PrivateBytes statistics; a process counts when it
      was there for at least half of the run), Memory and Dpc, each with a
      Status ('measured' or 'unmeasured') and a Reason.
    #>
    param([AllowNull()][AllowEmptyCollection()][object[]]$Samples, [int]$GameProcessId = -1)
    $all = [object[]]@($Samples | Where-Object { $null -ne $_ })
    $ok = @($all | Where-Object { $_.Ok -eq $true })
    if ($ok.Count -eq 0) {
        $reason = 'no-samples'
        foreach ($sample in $all) { if ($sample.Reason) { $reason = [string]$sample.Reason; break } }
        return New-FpsDoctorResult -Signal 'processes' -Verdict 'unmeasured' -Reason $reason -Samples $all
    }
    $findings = New-Object Collections.Generic.List[object]

    # Per process: the share of the whole machine's processor time, and memory.
    $seen = @{}
    foreach ($sample in $ok) {
        $logical = [double]$sample.LogicalProcessors
        foreach ($process in @($sample.Processes)) {
            if ($null -eq $process -or $process.Name -ceq 'Idle') { continue }
            $key = "$($process.ProcessId)|$($process.Name)"
            if (-not $seen.ContainsKey($key)) {
                $seen[$key] = [pscustomobject]@{
                    Name = [string]$process.Name; ProcessId = [int]$process.ProcessId; Count = 0
                    Shares = (New-Object Collections.Generic.List[object]); Bytes = (New-Object Collections.Generic.List[object])
                }
            }
            $entry = $seen[$key]
            $entry.Count++
            if ($null -ne $process.Cpu -and $logical -gt 0) { $entry.Shares.Add([double]$process.Cpu / $logical) }
            if ($null -ne $process.PrivateBytes) { $entry.Bytes.Add($process.PrivateBytes) }
        }
    }
    $processes = New-Object Collections.Generic.List[object]
    foreach ($entry in $seen.Values) {
        if ($entry.Count * 2 -lt $ok.Count) { continue }
        $processes.Add([pscustomobject]@{
                Name         = $entry.Name
                ProcessId    = $entry.ProcessId
                IsGame       = ($entry.ProcessId -eq $GameProcessId)
                Samples      = $entry.Count
                CpuShare     = (Get-FpsDoctorStats -Values $entry.Shares.ToArray())
                PrivateBytes = (Get-FpsDoctorStats -Values $entry.Bytes.ToArray())
            })
    }

    $background = New-Object Collections.Generic.List[object]
    $suites = [ordered]@{}
    foreach ($process in $processes) {
        if ($process.IsGame) { continue }
        $suite = $script:FpsDoctorPeripheralSuites[$process.Name.ToLowerInvariant()]
        $costly = ($null -ne $process.CpuShare -and $process.CpuShare.Median -ge $script:FpsDoctorBackgroundCpuShare)
        if ($suite) {
            # A suite runs as several processes of one name: it is named once, by its costliest.
            $share = [double]-1
            if ($null -ne $process.CpuShare -and $null -ne $process.CpuShare.Median) { $share = [double]$process.CpuShare.Median }
            if (-not $suites.Contains($suite) -or $share -gt $suites[$suite].Share) { $suites[$suite] = @{ Share = $share; Process = $process; Costly = $costly } }
        }
        elseif ($costly) { $background.Add($process) }
    }
    foreach ($suite in $suites.Keys) {
        $process = $suites[$suite].Process
        $severity = 'info'
        if ($suites[$suite].Costly) { $severity = 'warning' }
        $findings.Add((New-FpsDoctorFinding -Code 'peripheral_suite' -Severity $severity -Subject $suite -Measured @{ Process = $process.Name; ProcessId = $process.ProcessId; CpuShare = $process.CpuShare; Samples = $process.Samples }))
    }
    $ranked = @($background | Sort-Object -Property @{ Expression = { $_.CpuShare.Median }; Descending = $true }, @{ Expression = { $_.ProcessId } })
    foreach ($process in @($ranked | Select-Object -First $script:FpsDoctorBackgroundMax)) {
        $findings.Add((New-FpsDoctorFinding -Code 'background_cpu' -Severity 'warning' -Subject $process.Name -Measured @{ ProcessId = $process.ProcessId; CpuShare = $process.CpuShare; Samples = $process.Samples }))
    }

    # DPC time per logical processor. No process is named.
    $dpc = @{ Status = 'unmeasured'; Reason = 'counter-missing'; Processors = @{} }
    $perProcessor = @{}
    foreach ($sample in $ok) {
        if ($sample.DpcReason -and $dpc.Reason -ceq 'counter-missing') { $dpc.Reason = [string]$sample.DpcReason }
        foreach ($name in @($sample.Dpc.Keys)) {
            if (-not $perProcessor.ContainsKey($name)) { $perProcessor[$name] = New-Object Collections.Generic.List[object] }
            $perProcessor[$name].Add($sample.Dpc[$name])
        }
    }
    if ($perProcessor.Count -gt 0) {
        $dpc.Status = 'measured'
        $dpc.Reason = ''
        foreach ($name in @($perProcessor.Keys | Sort-Object)) {
            $stats = Get-FpsDoctorStats -Values $perProcessor[$name].ToArray()
            $dpc.Processors[$name] = $stats
            if ($null -ne $stats -and $stats.Median -ge $script:FpsDoctorDpcShare) {
                $findings.Add((New-FpsDoctorFinding -Code 'dpc_high' -Severity 'warning' -Subject $name -Measured @{ DpcShare = $stats }))
            }
        }
    }

    # Memory pressure, naming the process that holds the most.
    $readings = @($ok | Where-Object { $null -ne $_.Memory -and $_.Memory.Ok -eq $true } | ForEach-Object { $_.Memory })
    $memory = @{ Status = 'unmeasured'; Reason = 'counter-missing'; CommitPercent = $null; PagesInput = $null; CommitLimit = $null }
    if ($readings.Count -eq 0) {
        foreach ($sample in $ok) { if ($null -ne $sample.Memory -and $sample.Memory.Reason) { $memory.Reason = [string]$sample.Memory.Reason; break } }
    }
    else {
        $memory.Status = 'measured'
        $memory.Reason = ''
        $memory.CommitPercent = Get-FpsDoctorStats -Values @($readings | ForEach-Object { $_.CommitPercent })
        $memory.PagesInput = Get-FpsDoctorStats -Values @($readings | ForEach-Object { $_.PagesInput })
        $memory.CommitLimit = Get-FpsDoctorStats -Values @($readings | ForEach-Object { $_.CommitLimit })
        $nearLimit = ($null -ne $memory.CommitPercent -and $memory.CommitPercent.Median -ge $script:FpsDoctorCommitPercent)
        $faulting = ($null -ne $memory.PagesInput -and $memory.PagesInput.Median -ge $script:FpsDoctorPagesInput)
        if ($nearLimit -or $faulting) {
            $largest = $null
            foreach ($process in $processes) {
                if ($null -eq $process.PrivateBytes) { continue }
                if ($null -eq $largest -or $process.PrivateBytes.Median -gt $largest.PrivateBytes.Median) { $largest = $process }
            }
            $subject = ''
            $numbers = @{ CommitPercent = $memory.CommitPercent; PagesInput = $memory.PagesInput; NearLimit = $nearLimit; HardFaults = $faulting }
            if ($null -ne $largest) {
                $subject = $largest.Name
                $numbers.ProcessId = $largest.ProcessId
                $numbers.PrivateBytes = $largest.PrivateBytes
                $numbers.IsGame = $largest.IsGame
            }
            $findings.Add((New-FpsDoctorFinding -Code 'memory_pressure' -Severity 'warning' -Subject $subject -Measured $numbers))
        }
    }

    $measured = @{ Processes = [object[]]$processes.ToArray(); Dpc = $dpc; Memory = $memory; GameProcessId = $GameProcessId }
    New-FpsDoctorResult -Signal 'processes' -Verdict 'measured' -Measured $measured -Samples $all -Findings $findings.ToArray()
}

Register-FpsDoctorCimClass -ClassName $script:FpsDoctorPerfProcessClass -Properties 'Name', 'IDProcess', 'PercentProcessorTime', 'PrivateBytes'
Register-FpsDoctorCimClass -ClassName $script:FpsDoctorPerfMemoryClass -Properties 'PercentCommittedBytesInUse', 'CommittedBytes', 'CommitLimit', 'PagesInputPersec'
Register-FpsDoctorCimClass -ClassName $script:FpsDoctorPerfProcessorClass -Properties 'Name', 'PercentDPCTime'
