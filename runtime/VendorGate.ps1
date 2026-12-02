# Rendering-GPU helper (unit N2 of #129). Windows PowerShell 5.1; ASCII only.
#
# A vendor row (NVIDIA, AMD, Intel) applies when the GPU games render on is
# that vendor's and runs that vendor's driver; "some adapter of this vendor
# exists" is not enough (an Intel + NVIDIA laptop is an NVIDIA machine, and a
# card on the Microsoft Basic Display driver is nobody's). A row asks
#   Test-FpsRenderingVendor -Vendor 'nvidia'
# in its applicable field. The answer is a bool and never an error.
#
# The rendering GPU is the working adapter with a vendor driver that reports
# the most dedicated video memory: the discrete card of a hybrid machine. No
# model list, no adapter order, no adapter name (C5, C10). When two vendors tie
# for the most memory the answer is "unknown" and no vendor row applies.
#
# Not read: the per-application GPU preference a user can set in Windows. A
# game pinned to the integrated GPU there still counts as the discrete one's.

# PCI vendor ids of the three GPU vendors.
$script:FpsGpuVendorIds = @{ '10DE' = 'nvidia'; '1002' = 'amd'; '8086' = 'intel' }
$script:FpsGpuVendors = 'nvidia', 'amd', 'intel'
$script:FpsGpuAdapters = $null

function Get-FpsGpuVendor {
    # 'nvidia', 'amd', 'intel' or 'other', from the PCI vendor id in a PnP device id.
    param([AllowNull()][AllowEmptyString()][string]$PnpDeviceId)
    $id = ([string]$PnpDeviceId).ToUpperInvariant()
    if ($id -cmatch '^PCI\\VEN_([0-9A-F]{4})') {
        $vendor = $script:FpsGpuVendorIds[$Matches[1]]
        if ($vendor) { return $vendor }
    }
    'other'
}

function Read-FpsGpuAdapters {
    # The display adapters of this machine: id, driver service, state, and the
    # dedicated memory the driver wrote to its class key (0 when it wrote none).
    $class = '{4d36e968-e325-11ce-bfc1-08002be10318}'
    $memoryName = 'HardwareInformation.qwMemorySize'
    foreach ($device in @(Get-CimInstance -ClassName Win32_PnPEntity -Filter "ClassGuid='$class'" -ErrorAction Stop)) {
        $id = [string]$device.PNPDeviceID
        $bytes = [long]0
        try {
            $driver = [string](Get-PnpDeviceProperty -InstanceId $id -KeyName 'DEVPKEY_Device_Driver' -ErrorAction Stop).Data
            $value = (Get-ItemProperty -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Control\Class\$driver" -Name $memoryName -ErrorAction Stop).$memoryName
            if ($value -is [byte[]]) { if ($value.Length -ge 8) { $bytes = [BitConverter]::ToInt64($value, 0) } }
            else { $bytes = [long]$value }
        }
        catch { $bytes = [long]0 }
        [pscustomobject]@{
            PnpDeviceId    = $id
            Service        = [string]$device.Service
            Working        = ([int]$device.ConfigManagerErrorCode -eq 0)
            DedicatedBytes = $bytes
        }
    }
}

function Clear-FpsGpuAdapters { $script:FpsGpuAdapters = $null }

function Get-FpsRenderingGpu {
    # The adapter games render on, or $null when there is none or it is unknown.
    param([AllowNull()][AllowEmptyCollection()][object[]]$Adapters)
    $candidates = New-Object Collections.Generic.List[object]
    foreach ($adapter in @($Adapters)) {
        if ($null -eq $adapter) { continue }
        $id = [string]$adapter.PnpDeviceId
        $service = [string]$adapter.Service
        if ($id.Length -eq 0 -or $service.Length -eq 0 -or $adapter.Working -ne $true) { continue }
        if ([string]::Equals($service, 'BasicDisplay', [StringComparison]::OrdinalIgnoreCase)) { continue }
        $vendor = Get-FpsGpuVendor $id
        if ($vendor -ceq 'other') { continue }
        $bytes = [long]0
        try { $bytes = [long]$adapter.DedicatedBytes } catch { $bytes = [long]0 }
        $candidates.Add([pscustomobject]@{ Vendor = $vendor; PnpDeviceId = $id; DedicatedBytes = $bytes })
    }
    if ($candidates.Count -eq 0) { return $null }
    $most = [long]-1
    foreach ($candidate in $candidates) { if ($candidate.DedicatedBytes -gt $most) { $most = $candidate.DedicatedBytes } }
    $best = $null
    foreach ($candidate in $candidates) {
        if ($candidate.DedicatedBytes -ne $most) { continue }
        if ($null -eq $best) { $best = $candidate; continue }
        if ($candidate.Vendor -cne $best.Vendor) { return $null }
        if ([string]::CompareOrdinal($candidate.PnpDeviceId, $best.PnpDeviceId) -lt 0) { $best = $candidate }
    }
    $best
}

function Test-FpsRenderingVendor {
    <#
    .SYNOPSIS
      True when games on this machine render on a GPU of this vendor; never throws.
    .DESCRIPTION
      -Vendor is 'nvidia', 'amd' or 'intel'. The adapters are read once per run;
      a read that fails answers $false and is tried again by the next row.
    #>
    param([AllowNull()][AllowEmptyString()][string]$Vendor, [AllowNull()][AllowEmptyCollection()][object[]]$Adapters)
    try {
        if ($script:FpsGpuVendors -cnotcontains $Vendor) { return $false }
        if ($PSBoundParameters.ContainsKey('Adapters')) { $list = @($Adapters) }
        else {
            if ($null -eq $script:FpsGpuAdapters) { $script:FpsGpuAdapters = [object[]]@(Read-FpsGpuAdapters) }
            $list = @($script:FpsGpuAdapters)
        }
        $gpu = Get-FpsRenderingGpu -Adapters $list
        if ($null -eq $gpu) { return $false }
        return ($gpu.Vendor -ceq $Vendor)
    }
    catch { return $false }
}
