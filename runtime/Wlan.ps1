# Wi-Fi link reader (units S3d and S3e of #128). Windows PowerShell 5.1; ASCII only.
#
# What the connected Wi-Fi radios of this PC say about their link, in the
# numbers of wlanapi.dll: signal quality, cipher, the band of the access point
# and whether the same network name is also heard on a higher band. The text
# of "netsh wlan" is in the system language, so it is never read.
#
# Every call goes through Invoke-FpsNative (Native.ps1). A PC without the WLAN
# service, without wlanapi.dll or without a connected radio has no link:
# Get-FpsWlanLinks answers an empty list and never throws, so a row that asks
# reads as not applicable.
#
# Layouts, from the Microsoft Learn pages of wlanapi.h (none of these structs
# holds a pointer, so the offsets are the same on x64 and ARM64):
#   WLAN_INTERFACE_INFO_LIST   dwNumberOfItems 0, dwIndex 4, InterfaceInfo 8
#   WLAN_INTERFACE_INFO (532)  InterfaceGuid 0 (16), strInterfaceDescription 16
#                              (WCHAR[256]), isState 528
#   WLAN_CONNECTION_ATTRIBUTES (604)
#                              isState 0, wlanConnectionMode 4, strProfileName 8
#                              (WCHAR[256]), wlanAssociationAttributes 520,
#                              wlanSecurityAttributes 588
#   WLAN_ASSOCIATION_ATTRIBUTES  dot11Ssid 0 (ULONG length, UCHAR[32]),
#                              dot11BssType 36, dot11Bssid 40 (6 bytes),
#                              dot11PhyType 48, uDot11PhyIndex 52,
#                              wlanSignalQuality 56, ulRxRate 60, ulTxRate 64
#   WLAN_SECURITY_ATTRIBUTES   bSecurityEnabled 0, bOneXEnabled 4,
#                              dot11AuthAlgorithm 8, dot11CipherAlgorithm 12
#   WLAN_BSS_LIST              dwTotalSize 0, dwNumberOfItems 4, wlanBssEntries 8
#   WLAN_BSS_ENTRY (360)       dot11Ssid 0, uPhyId 36, dot11Bssid 40,
#                              dot11BssType 48, dot11BssPhyType 52, lRssi 56,
#                              uLinkQuality 60, bInRegDomain 64,
#                              usBeaconPeriod 66, ullTimestamp 72,
#                              ullHostTimestamp 80, usCapabilityInformation 88,
#                              ulChCenterFrequency 92 (kHz), wlanRateSet 96
#                              (ULONG, USHORT[126]), ulIeOffset 352, ulIeSize 356
#
# The machine is touched in Read-FpsWlanLinks only; the rest is pure.

$script:FpsWlanLinks = $null
$script:FpsWlanInterfaceSize = 532
$script:FpsWlanConnectionSize = 604
$script:FpsWlanBssEntrySize = 360
# wlan_interface_state_connected, WLAN_INTF_OPCODE current_connection, client
# version 2 (Windows Vista and later), DOT11_BSS_TYPE infrastructure.
$script:FpsWlanConnected = 1
$script:FpsWlanOpcodeConnection = 7
$script:FpsWlanClientVersion = 2
$script:FpsWlanInfrastructure = 1
# DOT11_CIPHER_ALGORITHM members older than CCMP: WEP40, TKIP, WEP104, WEP.
$script:FpsWlanOldCiphers = 0x01, 0x02, 0x05, 0x101

function Get-FpsWifiBand {
    # 2, 5 or 6 from a channel centre frequency in kHz; 0 when it is none of them.
    param([long]$CenterKhz)
    if ($CenterKhz -ge 5925000 -and $CenterKhz -le 7125000) { return 6 }
    if ($CenterKhz -ge 4900000 -and $CenterKhz -lt 5925000) { return 5 }
    if ($CenterKhz -ge 2400000 -and $CenterKhz -le 2500000) { return 2 }
    0
}

function ConvertTo-FpsWlanHex {
    # Bytes read from memory as an upper-case hex string; '' for no bytes.
    param([IntPtr]$Pointer, [int]$Offset, [int]$Count)
    if ($Count -le 0) { return '' }
    $bytes = New-Object byte[] $Count
    [Runtime.InteropServices.Marshal]::Copy([IntPtr]::Add($Pointer, $Offset), $bytes, 0, $Count)
    [BitConverter]::ToString($bytes).Replace('-', '')
}

function ConvertFrom-FpsWlanConnection {
    # One WLAN_CONNECTION_ATTRIBUTES block, or $null when it is too short or
    # the radio is not connected.
    param([IntPtr]$Pointer, [long]$Size)
    if ($Pointer -eq [IntPtr]::Zero -or $Size -lt $script:FpsWlanConnectionSize) { return $null }
    $marshal = [Runtime.InteropServices.Marshal]
    if ($marshal::ReadInt32($Pointer, 0) -ne $script:FpsWlanConnected) { return $null }
    $length = $marshal::ReadInt32($Pointer, 520)
    if ($length -lt 0 -or $length -gt 32) { $length = 0 }
    [pscustomobject]@{
        Ssid          = (ConvertTo-FpsWlanHex $Pointer 524 $length)
        Bssid         = (ConvertTo-FpsWlanHex $Pointer 560 6)
        PhyType       = $marshal::ReadInt32($Pointer, 568)
        SignalQuality = $marshal::ReadInt32($Pointer, 576)
        Auth          = $marshal::ReadInt32($Pointer, 596)
        Cipher        = $marshal::ReadInt32($Pointer, 600)
    }
}

function ConvertFrom-FpsWlanBssList {
    # The entries of one WLAN_BSS_LIST block; an entry that would end past
    # dwTotalSize is not read.
    param([IntPtr]$Pointer)
    if ($Pointer -eq [IntPtr]::Zero) { return }
    $marshal = [Runtime.InteropServices.Marshal]
    $total = [long]$marshal::ReadInt32($Pointer, 0)
    $count = $marshal::ReadInt32($Pointer, 4)
    for ($i = 0; $i -lt $count; $i++) {
        $at = 8 + $i * $script:FpsWlanBssEntrySize
        if (($at + $script:FpsWlanBssEntrySize) -gt $total) { break }
        $length = $marshal::ReadInt32($Pointer, $at)
        if ($length -lt 0 -or $length -gt 32) { $length = 0 }
        [pscustomobject]@{
            Ssid      = (ConvertTo-FpsWlanHex $Pointer ($at + 4) $length)
            Bssid     = (ConvertTo-FpsWlanHex $Pointer ($at + 40) 6)
            CenterKhz = [long][BitConverter]::ToUInt32([BitConverter]::GetBytes($marshal::ReadInt32($Pointer, $at + 92)), 0)
        }
    }
}

function New-FpsWlanLink {
    # One connected radio: the connection joined with the access points it hears.
    #   Band               2, 5 or 6; 0 when the access point is not in the list
    #   HigherBandVisible  the link is on 2.4 GHz and the same network name is
    #                      heard on 5 or 6 GHz
    #   OldCipher          the link is encrypted with WEP or TKIP
    param([string]$InterfaceGuid, $Connection, [AllowNull()][AllowEmptyCollection()][object[]]$Entries)
    $center = [long]0
    foreach ($entry in @($Entries)) {
        if ($null -ne $entry -and [string]$entry.Bssid -ceq [string]$Connection.Bssid) { $center = [long]$entry.CenterKhz; break }
    }
    $band = Get-FpsWifiBand -CenterKhz $center
    $higher = $false
    if ($band -eq 2 -and ([string]$Connection.Ssid).Length -gt 0) {
        foreach ($entry in @($Entries)) {
            if ($null -eq $entry -or [string]$entry.Ssid -cne [string]$Connection.Ssid) { continue }
            if ((Get-FpsWifiBand -CenterKhz ([long]$entry.CenterKhz)) -gt 2) { $higher = $true; break }
        }
    }
    [pscustomobject]@{
        InterfaceGuid     = $InterfaceGuid
        SignalQuality     = [int]$Connection.SignalQuality
        PhyType           = [int]$Connection.PhyType
        Auth              = [int]$Connection.Auth
        Cipher            = [int]$Connection.Cipher
        OldCipher         = ($script:FpsWlanOldCiphers -contains [int]$Connection.Cipher)
        CenterKhz         = $center
        Band              = $band
        HigherBandVisible = $higher
    }
}

function Invoke-FpsWlanCall {
    # One wlanapi export that returns a Win32 error code; $true on ERROR_SUCCESS.
    param([string]$Export, [string[]]$Parameters, [object[]]$Arguments)
    $answer = Invoke-FpsNative -Library 'wlanapi.dll' -Export $Export -Return 'uint32' -Parameters $Parameters -Arguments $Arguments
    ($answer.Available -and [long]$answer.Value -eq 0)
}

function Clear-FpsWlanMemory {
    # WlanFreeMemory for a block the service allocated.
    param([IntPtr]$Pointer)
    if ($Pointer -eq [IntPtr]::Zero) { return }
    [void](Invoke-FpsNative -Library 'wlanapi.dll' -Export 'WlanFreeMemory' -Return 'void' -Parameters 'intptr' -Arguments @($Pointer))
}

function Read-FpsWlanLinks {
    # The connected radios, read once through one client handle. Every block
    # the service hands back is freed with WlanFreeMemory, the handle is closed
    # and the scratch block is freed, whatever fails in between.
    $marshal = [Runtime.InteropServices.Marshal]
    $nothing = [IntPtr]::Zero
    $pointer = [IntPtr]::Size
    $links = New-Object Collections.Generic.List[object]
    # Scratch: negotiated version 0, data size 4, then four pointer slots and a GUID.
    $bytes = 8 + 4 * $pointer + 16
    $block = $marshal::AllocHGlobal($bytes)
    try {
        $marshal::Copy((New-Object byte[] $bytes), 0, $block, $bytes)
        $atSize = [IntPtr]::Add($block, 4)
        $atHandle = [IntPtr]::Add($block, 8)
        $atList = [IntPtr]::Add($block, 8 + $pointer)
        $atData = [IntPtr]::Add($block, 8 + 2 * $pointer)
        $atBss = [IntPtr]::Add($block, 8 + 3 * $pointer)
        $atGuid = [IntPtr]::Add($block, 8 + 4 * $pointer)
        if (-not (Invoke-FpsWlanCall 'WlanOpenHandle' @('uint32', 'intptr', 'intptr', 'intptr') @($script:FpsWlanClientVersion, $nothing, $block, $atHandle))) { return }
        $handle = $marshal::ReadIntPtr($atHandle)
        try {
            if (-not (Invoke-FpsWlanCall 'WlanEnumInterfaces' @('intptr', 'intptr', 'intptr') @($handle, $nothing, $atList))) { return }
            $list = $marshal::ReadIntPtr($atList)
            if ($list -eq $nothing) { return }
            $guids = New-Object Collections.Generic.List[object]
            try {
                $count = $marshal::ReadInt32($list, 0)
                for ($i = 0; $i -lt $count; $i++) {
                    $at = [IntPtr]::Add($list, 8 + $i * $script:FpsWlanInterfaceSize)
                    if ($marshal::ReadInt32($at, 528) -ne $script:FpsWlanConnected) { continue }
                    $guid = New-Object byte[] 16
                    $marshal::Copy($at, $guid, 0, 16)
                    $guids.Add($guid)
                }
            }
            finally { Clear-FpsWlanMemory $list }
            foreach ($guid in $guids) {
                $marshal::Copy([byte[]]$guid, 0, $atGuid, 16)
                $marshal::WriteInt32($atSize, 0)
                $marshal::WriteIntPtr($atData, $nothing)
                if (-not (Invoke-FpsWlanCall 'WlanQueryInterface' @('intptr', 'intptr', 'uint32', 'intptr', 'intptr', 'intptr', 'intptr') @($handle, $atGuid, $script:FpsWlanOpcodeConnection, $nothing, $atSize, $atData, $nothing))) { continue }
                $data = $marshal::ReadIntPtr($atData)
                if ($data -eq $nothing) { continue }
                $connection = $null
                try { $connection = ConvertFrom-FpsWlanConnection -Pointer $data -Size ([long]$marshal::ReadInt32($atSize)) }
                finally { Clear-FpsWlanMemory $data }
                if ($null -eq $connection) { continue }
                $entries = @()
                $marshal::WriteIntPtr($atBss, $nothing)
                # No SSID is given, so every access point the radio hears is listed.
                if (Invoke-FpsWlanCall 'WlanGetNetworkBssList' @('intptr', 'intptr', 'intptr', 'uint32', 'int32', 'intptr', 'intptr') @($handle, $atGuid, $nothing, $script:FpsWlanInfrastructure, 0, $nothing, $atBss)) {
                    $bss = $marshal::ReadIntPtr($atBss)
                    if ($bss -ne $nothing) {
                        try { $entries = @(ConvertFrom-FpsWlanBssList -Pointer $bss) }
                        finally { Clear-FpsWlanMemory $bss }
                    }
                }
                $links.Add((New-FpsWlanLink -InterfaceGuid ((New-Object Guid (, [byte[]]$guid)).ToString()) -Connection $connection -Entries $entries))
            }
        }
        finally { [void](Invoke-FpsNative -Library 'wlanapi.dll' -Export 'WlanCloseHandle' -Return 'uint32' -Parameters 'intptr', 'intptr' -Arguments @($handle, $nothing)) }
    }
    finally {
        $marshal::FreeHGlobal($block)
        # Emitted here so that an early return above still answers what was read.
        $links.ToArray()
    }
}

function Clear-FpsWlanLinks { $script:FpsWlanLinks = $null }

function Get-FpsWlanLinks {
    <#
    .SYNOPSIS
      The connected Wi-Fi links of this PC, read once per run; never throws.
    .DESCRIPTION
      An empty list when there is no WLAN service, no radio or no connection.
      A read that fails answers an empty list and is tried again by the next row.
    #>
    try {
        if ($null -eq $script:FpsWlanLinks) { $script:FpsWlanLinks = [object[]]@(Read-FpsWlanLinks) }
        $script:FpsWlanLinks
    }
    catch { }
}
