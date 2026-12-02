# NVIDIA driver settings (units V1 and V2 of #129). Windows PowerShell 5.1; ASCII only.
#
# NVIDIA Control Panel's global 3D settings live in the driver's settings store
# (DRS), not in the registry. This file reads, writes and restores one DWORD
# setting of the current global profile through Invoke-FpsNvapi (Native.ps1,
# decision D-24) and nothing else: no library is loaded here.
#
# A row calls four functions:
#   Get-FpsNvidiaSetting     -Id <id> -Default <value>   the value a game gets
#   Test-FpsNvidiaSetting    -Id <id> -Default <value> -Value <v>[,<v>] [-Changed]
#   Set-FpsNvidiaSetting     -Id <id> -Value <value>
#   Restore-FpsNvidiaSetting -Id <id>                    back to the driver's own default
# Each throws 'nvidia: <call>: <reason>' when the driver cannot be asked, so a
# row then reads as unreadable, never as already right.
#
# One session per call: create, load, find the global profile, work, save when
# something changed, destroy. Sessions do not merge, so none is kept open.
#
# Function ids: NVIDIA's nvapi_interface.h (github.com/NVIDIA/nvapi at the
# commit named in runtime/tests/fixtures/nvidia/README.md); the old tree's
# core/nvapi.py holds the same numbers for all but the restore call.
# Layout: NVDRS_SETTING_V1 in nvapi.h, packed to 4 bytes.
# Setting ids and values are never typed here: a row gives them, and
# VendorNvidia.Tests.ps1 checks each against the pinned NvApiDriverSettings.h.

$script:FpsNvidiaCalls = @{
    Initialize               = 0x0150E828
    CreateSession            = 0x0694D52E
    DestroySession           = 0xDAD9CFF8
    LoadSettings             = 0x375DBD6B
    SaveSettings             = 0xFCBC7E14
    GetCurrentGlobalProfile  = 0x617BFF9F
    GetSetting               = 0x73BF8338
    SetSetting               = 0x577DD202
    RestoreDefaultSetting    = 0x53F0381E
}
# NvAPI_Status values this file names (nvapi_lite_common.h).
$script:FpsNvidiaOk = 0
$script:FpsNvidiaSettingNotFound = -160
# NVDRS_SETTING_V1: version, settingName (2048 UTF-16 units), settingId,
# settingType, settingLocation, isCurrentPredefined, isPredefinedValid, then
# two 4100-byte value unions (predefined, current).
$script:FpsNvidiaSettingSize = 12320
$script:FpsNvidiaSettingVersion = 12320 -bor (1 -shl 16)
$script:FpsNvidiaOffsetId = 4100
$script:FpsNvidiaOffsetType = 4104
$script:FpsNvidiaOffsetPredefined = 4112
$script:FpsNvidiaOffsetCurrent = 8220
$script:FpsNvidiaReady = $false

function ConvertTo-FpsNvidiaNumber {
    # A setting id or value as a whole number from 0 to 0xFFFFFFFF. PowerShell
    # reads a hex literal at or above 0x80000000 as a negative int32; its bits
    # are kept.
    param($Value)
    if ($Value -is [psobject]) { $Value = $Value.PSObject.BaseObject }
    if ($Value -is [bool] -or $null -eq $Value) { throw "nvidia: '$Value' is not a 32-bit number." }
    $number = [long]0
    try { $number = [Convert]::ToInt64($Value, [Globalization.CultureInfo]::InvariantCulture) }
    catch { throw "nvidia: '$Value' is not a 32-bit number." }
    if ($number -lt 0 -and $number -ge -2147483648) { $number += 4294967296 }
    if ($number -lt 0 -or $number -gt 4294967295) { throw "nvidia: $Value does not fit in 32 bits." }
    $number
}

function Invoke-FpsNvidiaCall {
    # Calls one NVAPI function and returns its status; throws when the call did
    # not run or the status is neither 0 nor one of -Accept.
    param([string]$Name, [string[]]$Parameters = @(), [object[]]$Arguments = @(), [int[]]$Accept = @())
    $answer = Invoke-FpsNvapi -Id $script:FpsNvidiaCalls[$Name] -Return 'int32' -Parameters $Parameters -Arguments $Arguments
    if ($null -eq $answer -or -not $answer.Available) { throw "nvidia: ${Name}: $([string]$answer.Reason)" }
    $status = [int]$answer.Value
    if ($status -ne $script:FpsNvidiaOk -and @($Accept) -notcontains $status) { throw "nvidia: ${Name}: status $status" }
    $status
}

function New-FpsNvidiaBuffer {
    # Zeroed unmanaged memory; the caller frees it.
    param([int]$Bytes)
    $pointer = [Runtime.InteropServices.Marshal]::AllocHGlobal($Bytes)
    $zero = New-Object byte[] $Bytes
    [Runtime.InteropServices.Marshal]::Copy($zero, 0, $pointer, $Bytes)
    $pointer
}

function Invoke-FpsNvidiaSession {
    # Runs -Body with a loaded session and the current global profile. -Body
    # gets (session, profile) and returns $true when it changed something,
    # which is then saved. The session is always destroyed.
    param([scriptblock]$Body)
    if (-not $script:FpsNvidiaReady) {
        $null = Invoke-FpsNvidiaCall -Name 'Initialize'
        $script:FpsNvidiaReady = $true
    }
    $marshal = [Runtime.InteropServices.Marshal]
    $slot = New-FpsNvidiaBuffer -Bytes 16
    $session = [IntPtr]::Zero
    try {
        $null = Invoke-FpsNvidiaCall -Name 'CreateSession' -Parameters 'intptr' -Arguments @($slot)
        $session = $marshal::ReadIntPtr($slot)
        $null = Invoke-FpsNvidiaCall -Name 'LoadSettings' -Parameters 'intptr' -Arguments @($session)
        $marshal::WriteIntPtr($slot, [IntPtr]::Zero)
        $null = Invoke-FpsNvidiaCall -Name 'GetCurrentGlobalProfile' -Parameters 'intptr', 'intptr' -Arguments @($session, $slot)
        $globalProfile = $marshal::ReadIntPtr($slot)
        $changed = & $Body $session $globalProfile
        if ($changed -eq $true) { $null = Invoke-FpsNvidiaCall -Name 'SaveSettings' -Parameters 'intptr' -Arguments @($session) }
    }
    finally {
        if ($session -ne [IntPtr]::Zero) {
            try { $null = Invoke-FpsNvidiaCall -Name 'DestroySession' -Parameters 'intptr' -Arguments @($session) } catch { $null = $_ }
        }
        $marshal::FreeHGlobal($slot)
    }
}

function Read-FpsNvidiaSetting {
    # Value: the DWORD a game gets for one setting, from 0 to 0xFFFFFFFF, or
    # -Default when the driver holds no value at all. Changed: $true when a
    # user or a tool set that value, $false when it is the driver's own.
    param($Id, $Default)
    $number = ConvertTo-FpsNvidiaNumber $Id
    $marshal = [Runtime.InteropServices.Marshal]
    $box = @{ Value = (ConvertTo-FpsNvidiaNumber $Default); Changed = $false }
    Invoke-FpsNvidiaSession -Body {
        param($session, $globalProfile)
        $setting = New-FpsNvidiaBuffer -Bytes $script:FpsNvidiaSettingSize
        try {
            $marshal::WriteInt32($setting, 0, $script:FpsNvidiaSettingVersion)
            $status = Invoke-FpsNvidiaCall -Name 'GetSetting' -Parameters 'intptr', 'intptr', 'uint32', 'intptr' -Arguments @($session, $globalProfile, $number, $setting) -Accept $script:FpsNvidiaSettingNotFound
            if ($status -eq $script:FpsNvidiaOk) {
                if ($marshal::ReadInt32($setting, $script:FpsNvidiaOffsetType) -ne 0) { throw 'nvidia: GetSetting: the setting is not a DWORD' }
                $box.Value = ConvertTo-FpsNvidiaNumber ($marshal::ReadInt32($setting, $script:FpsNvidiaOffsetCurrent))
                $box.Changed = ($marshal::ReadInt32($setting, $script:FpsNvidiaOffsetPredefined) -eq 0)
            }
        }
        finally { $marshal::FreeHGlobal($setting) }
        $false
    }
    [pscustomobject]@{ Value = [long]$box.Value; Changed = [bool]$box.Changed }
}

function Get-FpsNvidiaSetting {
    <#
    .SYNOPSIS
      The DWORD value a game gets for one driver setting, as a number from 0 to 0xFFFFFFFF.
    .DESCRIPTION
      The driver answers with the effective value, set by the user or predefined.
      When it holds no value at all the answer is -Default, the default
      NvApiDriverSettings.h names for the setting. Throws when the driver
      cannot be asked or the setting is not a DWORD.
    #>
    param($Id, $Default)
    (Read-FpsNvidiaSetting -Id $Id -Default $Default).Value
}

function Test-FpsNvidiaSetting {
    # True when the setting's value is one of -Value. With -Changed the value
    # must also be one a user or a tool set: a guard row asks this, so a
    # driver whose own default is that value is left alone.
    param($Id, $Default, [object[]]$Value, [switch]$Changed)
    $now = Read-FpsNvidiaSetting -Id $Id -Default $Default
    if ($Changed -and -not $now.Changed) { return $false }
    foreach ($one in @($Value)) { if ((ConvertTo-FpsNvidiaNumber $one) -eq $now.Value) { return $true } }
    $false
}

function Set-FpsNvidiaSetting {
    # Writes one DWORD setting to the current global profile and saves.
    param($Id, $Value)
    $number = ConvertTo-FpsNvidiaNumber $Id
    $wanted = ConvertTo-FpsNvidiaNumber $Value
    $marshal = [Runtime.InteropServices.Marshal]
    Invoke-FpsNvidiaSession -Body {
        param($session, $globalProfile)
        $setting = New-FpsNvidiaBuffer -Bytes $script:FpsNvidiaSettingSize
        try {
            $marshal::WriteInt32($setting, 0, $script:FpsNvidiaSettingVersion)
            $marshal::WriteInt32($setting, $script:FpsNvidiaOffsetId, [BitConverter]::ToInt32([BitConverter]::GetBytes([uint32]$number), 0))
            $marshal::WriteInt32($setting, $script:FpsNvidiaOffsetType, 0)
            $marshal::WriteInt32($setting, $script:FpsNvidiaOffsetCurrent, [BitConverter]::ToInt32([BitConverter]::GetBytes([uint32]$wanted), 0))
            $null = Invoke-FpsNvidiaCall -Name 'SetSetting' -Parameters 'intptr', 'intptr', 'intptr' -Arguments @($session, $globalProfile, $setting)
        }
        finally { $marshal::FreeHGlobal($setting) }
        $true
    }
}

function Restore-FpsNvidiaSetting {
    # Puts one setting of the current global profile back to the driver's own
    # default and saves. A setting the profile does not hold is already there.
    param($Id)
    $number = ConvertTo-FpsNvidiaNumber $Id
    Invoke-FpsNvidiaSession -Body {
        param($session, $globalProfile)
        $null = Invoke-FpsNvidiaCall -Name 'RestoreDefaultSetting' -Parameters 'intptr', 'intptr', 'uint32' -Arguments @($session, $globalProfile, $number) -Accept $script:FpsNvidiaSettingNotFound
        $true
    }
}
