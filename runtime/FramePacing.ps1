# Frame pacing (decision D-8, unit P1 of #129). Windows PowerShell 5.1; ASCII only.
#
# One combination is the target on a variable refresh rate (VRR) panel: VRR on,
# V-Sync on in the driver, a frame cap a little under the panel's own highest
# refresh rate, and the game's own latency mode (Reflex, Anti-Lag 2, XeLL).
# The cap keeps the frame rate inside the VRR window, so V-Sync never holds a
# frame back and no frame the panel cannot show is rendered.
#
#   cap = min(hz - 3, floor(hz - hz * hz / 3600))     60 -> 57, 144 -> 138, 240 -> 224
#
# hz is what the panel says, never a constant. Without a VRR panel there is no
# window to stay inside: the V-Sync and cap rows are then not applicable.
#
# A panel counts for a vendor only when an adapter of that vendor drives it.
# On a hybrid laptop the built-in panel is wired to the integrated GPU, so the
# discrete GPU's driver does not own its refresh: its VRR rows do not apply.
#
# The machine is read in Read-FpsPanels only; the rest is pure. Get-FpsGpuVendor
# comes from VendorGate.ps1.

# Which layer holds each part, per GPU vendor. 'driver' is the vendor's own
# control panel store, 'game' the game's own setting. A game that has the
# latency mode caps itself when VRR and V-Sync are on, so the driver cap is the
# cover for every other game. Intel has no driver frame limiter on record.
$script:FpsFramePacingLayers = @{
    nvidia = @{ Vrr = 'driver'; VSync = 'driver'; Cap = 'driver'; Latency = 'game'; LatencyMode = 'Reflex' }
    amd    = @{ Vrr = 'driver'; VSync = 'driver'; Cap = 'driver'; Latency = 'game'; LatencyMode = 'Anti-Lag 2' }
    intel  = @{ Vrr = 'driver'; VSync = 'driver'; Cap = 'game'; Latency = 'game'; LatencyMode = 'XeLL' }
}
$script:FpsPanels = $null
# A fixed-rate panel's range descriptor spans a few hertz, a VRR window tens.
$script:FpsVrrMinSpanHz = 10

function Get-FpsFrameCap {
    # The frame cap for a panel whose highest refresh rate is -RefreshHz; 0 when
    # the rate is unknown or too low to leave room for a cap.
    param([int]$RefreshHz)
    if ($RefreshHz -le 3) { return 0 }
    $rest = 0
    $share = [Math]::DivRem(($RefreshHz * $RefreshHz), 3600, [ref]$rest)
    if ($rest -gt 0) { $share++ }
    [int][Math]::Min($RefreshHz - 3, $RefreshHz - $share)
}

function ConvertFrom-FpsEdid {
    # What a panel's EDID says about VRR, or $null when the block cannot be
    # believed (missing, short, wrong header, bad checksum). VRR is declared two
    # ways and either counts: the continuous-frequency bit with a range
    # descriptor wide enough to be a VRR window, or the AMD FreeSync data block
    # of the CTA-861 extension.
    param([AllowNull()][byte[]]$Bytes)
    if ($null -eq $Bytes -or $Bytes.Length -lt 128) { return $null }
    $header = 0, 255, 255, 255, 255, 255, 255, 0
    $sum = 0
    for ($i = 0; $i -lt 128; $i++) {
        if ($i -lt 8 -and $Bytes[$i] -ne $header[$i]) { return $null }
        $sum += $Bytes[$i]
    }
    if (($sum % 256) -ne 0) { return $null }

    $low = 0
    $high = 0
    foreach ($at in 54, 72, 90, 108) {
        if ($Bytes[$at] -ne 0 -or $Bytes[$at + 1] -ne 0 -or $Bytes[$at + 3] -ne 0xFD) { continue }
        $low = [int]$Bytes[$at + 5]
        $high = [int]$Bytes[$at + 6]
        # EDID 1.4: bit 1 adds 255 to the highest rate, bit 0 to the lowest.
        $offsets = [int]$Bytes[$at + 4]
        if (($offsets -band 2) -ne 0) { $high += 255 }
        if (($offsets -band 1) -ne 0) { $low += 255 }
        break
    }
    $continuous = (($Bytes[24] -band 1) -ne 0)
    $wide = ($high -gt 0 -and ($high - $low) -ge $script:FpsVrrMinSpanHz)

    $freeSync = $false
    if ($Bytes.Length -ge 256 -and $Bytes[126] -ne 0 -and $Bytes[128] -eq 2) {
        $end = 128 + [int]$Bytes[130]
        if ($Bytes[130] -lt 4) { $end = 256 }
        $at = 132
        while ($at -lt $end -and $at -lt 256) {
            $tag = [int]$Bytes[$at] -shr 5
            $length = [int]$Bytes[$at] -band 0x1F
            # Vendor block of AMD, OUI 00-00-1A stored low byte first.
            if ($tag -eq 3 -and $length -ge 3 -and ($at + 3) -lt 256 -and $Bytes[$at + 1] -eq 0x1A -and $Bytes[$at + 2] -eq 0 -and $Bytes[$at + 3] -eq 0) { $freeSync = $true; break }
            $at += 1 + $length
        }
    }

    $vrr = ($freeSync -or ($continuous -and $wide))
    $top = 0
    if ($vrr) { $top = $high }
    [pscustomobject]@{ Vrr = $vrr; VrrMaxHz = $top }
}

function Read-FpsPanels {
    # The active panels of this machine: the monitor's PnP id, the vendor of the
    # adapter that drives it, the highest refresh rate the panel lists and
    # whether its EDID declares VRR. An EDID that cannot be read is "no VRR".
    $root = 'root\wmi'
    $listed = @{}
    foreach ($entry in @(Get-CimInstance -Namespace $root -ClassName WmiMonitorListedSupportedSourceModes -ErrorAction SilentlyContinue)) {
        $top = 0
        foreach ($mode in @($entry.MonitorSourceModes)) {
            $below = [long]$mode.VerticalRefreshRateDenominator
            if ($below -le 0) { continue }
            $hz = [int][Math]::Round([double]$mode.VerticalRefreshRateNumerator / $below)
            if ($hz -gt $top) { $top = $hz }
        }
        $listed[[string]$entry.InstanceName] = $top
    }
    foreach ($monitor in @(Get-CimInstance -Namespace $root -ClassName WmiMonitorBasicDisplayParams -ErrorAction Stop)) {
        if ($monitor.Active -ne $true) { continue }
        $instance = [string]$monitor.InstanceName
        $id = $instance -creplace '_[0-9]+$', ''
        $facts = $null
        try {
            $key = "HKLM:\SYSTEM\CurrentControlSet\Enum\$id\Device Parameters"
            $facts = ConvertFrom-FpsEdid -Bytes ([byte[]](Get-ItemProperty -LiteralPath $key -Name 'EDID' -ErrorAction Stop).EDID)
        }
        catch { $facts = $null }
        $vendor = 'other'
        try { $vendor = Get-FpsGpuVendor ([string](Get-PnpDeviceProperty -InstanceId $id -KeyName 'DEVPKEY_Device_Parent' -ErrorAction Stop).Data) }
        catch { $vendor = 'other' }
        $hz = 0
        if ($listed.ContainsKey($instance)) { $hz = [int]$listed[$instance] }
        $vrr = $false
        if ($null -ne $facts) {
            $vrr = [bool]$facts.Vrr
            if ([int]$facts.VrrMaxHz -gt $hz) { $hz = [int]$facts.VrrMaxHz }
        }
        [pscustomobject]@{ Id = $id; AdapterVendor = $vendor; MaxRefreshHz = $hz; Vrr = $vrr }
    }
}

function Clear-FpsPanels { $script:FpsPanels = $null }

function Get-FpsPanels {
    # The panels, read once per run. A read that fails throws; the callers below catch it.
    if ($null -eq $script:FpsPanels) { $script:FpsPanels = [object[]]@(Read-FpsPanels) }
    , @($script:FpsPanels)
}

function Get-FpsFramePacing {
    <#
    .SYNOPSIS
      The frame-pacing answer for one GPU vendor on these panels; pure.
    .DESCRIPTION
      Applicable   a VRR panel is driven by an adapter of this vendor
      EveryPanel   every active panel is such a panel (forcing V-Sync is then safe)
      RefreshHz    the highest refresh rate among those panels, 0 when unknown
      Cap          the frame cap from RefreshHz, 0 when there is none
      Vrr, VSync, CapLayer, Latency, LatencyMode   which layer holds each part
    #>
    param([string]$Vendor, [AllowNull()][AllowEmptyCollection()][object[]]$Panels)
    $layers = $script:FpsFramePacingLayers[$Vendor]
    if ($null -eq $layers -or $script:FpsFramePacingLayers.Keys -cnotcontains $Vendor) { return $null }
    $all = @(@($Panels) | Where-Object { $null -ne $_ })
    $mine = @($all | Where-Object { $_.Vrr -eq $true -and [string]$_.AdapterVendor -ceq $Vendor })
    $hz = 0
    foreach ($panel in $mine) { if ([int]$panel.MaxRefreshHz -gt $hz) { $hz = [int]$panel.MaxRefreshHz } }
    [pscustomobject]@{
        Vendor      = $Vendor
        Applicable  = ($mine.Count -gt 0)
        EveryPanel  = ($mine.Count -gt 0 -and $mine.Count -eq $all.Count)
        RefreshHz   = $hz
        Cap         = (Get-FpsFrameCap -RefreshHz $hz)
        Vrr         = $layers.Vrr
        VSync       = $layers.VSync
        CapLayer    = $layers.Cap
        Latency     = $layers.Latency
        LatencyMode = $layers.LatencyMode
    }
}

function Test-FpsVrrPanel {
    <#
    .SYNOPSIS
      True when a VRR panel is driven by an adapter of this vendor; never throws.
    .DESCRIPTION
      -Every asks that every active panel is one. -Capped also asks that the
      panel's refresh rate is known, so a frame cap can be derived from it.
    #>
    param([string]$Vendor, [switch]$Every, [switch]$Capped, [AllowNull()][AllowEmptyCollection()][object[]]$Panels)
    try {
        if (-not $PSBoundParameters.ContainsKey('Panels')) { $Panels = Get-FpsPanels }
        $plan = Get-FpsFramePacing -Vendor $Vendor -Panels $Panels
        if ($null -eq $plan -or -not $plan.Applicable) { return $false }
        if ($Every -and -not $plan.EveryPanel) { return $false }
        if ($Capped -and $plan.Cap -le 0) { return $false }
        return $true
    }
    catch { return $false }
}

function Get-FpsVrrFrameCap {
    # The frame cap for this vendor's VRR panel; throws when there is none, so
    # a row that asks without a panel reads as unreadable, never as a number.
    param([string]$Vendor, [AllowNull()][AllowEmptyCollection()][object[]]$Panels)
    if (-not $PSBoundParameters.ContainsKey('Panels')) { $Panels = Get-FpsPanels }
    $plan = Get-FpsFramePacing -Vendor $Vendor -Panels $Panels
    if ($null -eq $plan -or $plan.Cap -le 0) { throw "No VRR panel with a known refresh rate is driven by a $Vendor adapter." }
    [int]$plan.Cap
}
