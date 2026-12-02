# runtime/Wlan.ps1 against a made-up WLAN service behind Invoke-FpsNative.
# The blocks the service "allocates" are real memory, laid out as the Microsoft
# Learn pages of wlanapi.h give them, so the offsets in Wlan.ps1 are read for
# real. Nothing here reaches wlanapi.dll: no call is proven on a Windows PC.
BeforeAll {
    . (Join-Path $PSScriptRoot '../Wlan.ps1')
    $script:marshal = [Runtime.InteropServices.Marshal]

    function script:New-Block([int]$Bytes) {
        $p = $script:marshal::AllocHGlobal($Bytes)
        $script:marshal::Copy((New-Object byte[] $Bytes), 0, $p, $Bytes)
        [void]$script:service.Live.Add($p.ToInt64())
        $p
    }
    function script:Write-Bytes([IntPtr]$At, [int]$Offset, [byte[]]$Bytes) {
        if ($Bytes.Length -gt 0) { $script:marshal::Copy($Bytes, 0, [IntPtr]::Add($At, $Offset), $Bytes.Length) }
    }
    # WLAN_CONNECTION_ATTRIBUTES, 604 bytes.
    function script:New-Connection($Radio) {
        $p = New-Block 604
        $script:marshal::WriteInt32($p, 0, [int]$Radio.State)
        $ssid = [Text.Encoding]::UTF8.GetBytes([string]$Radio.Ssid)
        $script:marshal::WriteInt32($p, 520, $ssid.Length)
        Write-Bytes $p 524 $ssid
        Write-Bytes $p 560 ([byte[]]$Radio.Bssid)
        $script:marshal::WriteInt32($p, 568, 8)
        $script:marshal::WriteInt32($p, 576, [int]$Radio.Signal)
        $script:marshal::WriteInt32($p, 596, 7)
        $script:marshal::WriteInt32($p, 600, [int]$Radio.Cipher)
        $p
    }
    # WLAN_BSS_LIST: 8 bytes, then 360 per entry.
    function script:New-BssList([object[]]$Entries, [int]$Claimed = -1) {
        $total = 8 + 360 * $Entries.Count
        $p = New-Block ([Math]::Max($total, 8))
        $script:marshal::WriteInt32($p, 0, $total)
        $count = $Entries.Count
        if ($Claimed -ge 0) { $count = $Claimed }
        $script:marshal::WriteInt32($p, 4, $count)
        for ($i = 0; $i -lt $Entries.Count; $i++) {
            $at = 8 + 360 * $i
            $ssid = [Text.Encoding]::UTF8.GetBytes([string]$Entries[$i].Ssid)
            $script:marshal::WriteInt32($p, $at, $ssid.Length)
            Write-Bytes $p ($at + 4) $ssid
            Write-Bytes $p ($at + 40) ([byte[]]$Entries[$i].Bssid)
            $script:marshal::WriteInt32($p, $at + 92, [int]$Entries[$i].Khz)
        }
        $p
    }
    function script:Get-RadioOf([IntPtr]$GuidAt) {
        $guid = New-Object byte[] 16
        $script:marshal::Copy($GuidAt, $guid, 0, 16)
        @($script:service.Radios | Where-Object { [BitConverter]::ToString([byte[]]$_.Guid) -ceq [BitConverter]::ToString($guid) })[0]
    }
    function script:Answer($Value, [bool]$Available = $true, $Reason = $null) { [pscustomobject]@{ Available = $Available; Reason = $Reason; Value = $Value } }

    # The fake invoker: the signature words are checked against the Learn pages.
    function Invoke-FpsNative {
        param([string]$Library, [string]$Export, [string]$Return = 'int32', [string[]]$Parameters = @(), [object[]]$Arguments = @())
        $s = $script:service
        [void]$s.Calls.Add($Export)
        if ($Library -cne 'wlanapi.dll') { throw "unexpected library $Library" }
        if (-not $s.Present) { return Answer $null $false 'library-absent' }
        $shape = @{
            WlanOpenHandle        = 'uint32(uint32,intptr,intptr,intptr)'
            WlanCloseHandle       = 'uint32(intptr,intptr)'
            WlanEnumInterfaces    = 'uint32(intptr,intptr,intptr)'
            WlanQueryInterface    = 'uint32(intptr,intptr,uint32,intptr,intptr,intptr,intptr)'
            WlanGetNetworkBssList = 'uint32(intptr,intptr,intptr,uint32,int32,intptr,intptr)'
            WlanFreeMemory        = 'void(intptr)'
        }
        if ($shape[$Export] -cne ($Return + '(' + ($Parameters -join ',') + ')')) { throw "wrong signature for $Export" }
        if ($Arguments.Count -ne $Parameters.Count) { throw "wrong argument count for $Export" }
        switch -CaseSensitive ($Export) {
            'WlanOpenHandle' {
                if ($Arguments[0] -ne 2 -or $Arguments[1] -ne [IntPtr]::Zero) { return Answer 87 }
                if ($s.OpenError) { return Answer $s.OpenError }
                $script:marshal::WriteInt32([IntPtr]$Arguments[2], 0, 2)
                $script:marshal::WriteIntPtr([IntPtr]$Arguments[3], (New-Object IntPtr 4242))
                $s.Open++
                return Answer 0
            }
            'WlanCloseHandle' {
                if ([IntPtr]$Arguments[0] -ne (New-Object IntPtr 4242)) { throw 'closed a handle nobody opened' }
                $s.Open--
                return Answer 0
            }
            'WlanEnumInterfaces' {
                if ($Arguments[1] -ne [IntPtr]::Zero) { return Answer 87 }
                $p = New-Block (8 + 532 * $s.Radios.Count)
                $script:marshal::WriteInt32($p, 0, $s.Radios.Count)
                for ($i = 0; $i -lt $s.Radios.Count; $i++) {
                    Write-Bytes $p (8 + 532 * $i) ([byte[]]$s.Radios[$i].Guid)
                    $script:marshal::WriteInt32($p, 8 + 532 * $i + 528, [int]$s.Radios[$i].State)
                }
                $script:marshal::WriteIntPtr([IntPtr]$Arguments[2], $p)
                return Answer 0
            }
            'WlanQueryInterface' {
                if ($Arguments[2] -ne 7 -or $Arguments[3] -ne [IntPtr]::Zero) { return Answer 87 }
                $radio = Get-RadioOf ([IntPtr]$Arguments[1])
                if ($null -eq $radio -or $radio.QueryError) { return Answer 5023 }
                $script:marshal::WriteInt32([IntPtr]$Arguments[4], 0, 604)
                $script:marshal::WriteIntPtr([IntPtr]$Arguments[5], (New-Connection $radio))
                return Answer 0
            }
            'WlanGetNetworkBssList' {
                if ($Arguments[2] -ne [IntPtr]::Zero -or $Arguments[5] -ne [IntPtr]::Zero) { return Answer 87 }
                $radio = Get-RadioOf ([IntPtr]$Arguments[1])
                if ($null -eq $radio.Heard) { return Answer 1168 }
                $script:marshal::WriteIntPtr([IntPtr]$Arguments[6], (New-BssList @($radio.Heard)))
                return Answer 0
            }
            'WlanFreeMemory' {
                $address = ([IntPtr]$Arguments[0]).ToInt64()
                if (-not $s.Live.Contains($address)) { throw 'freed a block twice, or one nobody allocated' }
                [void]$s.Live.Remove($address)
                $script:marshal::FreeHGlobal([IntPtr]$Arguments[0])
                return Answer $null
            }
        }
        throw "unexpected export $Export"
    }

    function script:New-Radio([int]$Tail, [string]$Ssid, [int]$Signal, [int]$Cipher, $Heard, [int]$State = 1) {
        $guid = [byte[]](1..16)
        $guid[15] = [byte]$Tail
        @{ Guid = $guid; State = $State; Ssid = $Ssid; Bssid = [byte[]](2, 0, 0, 0, 0, $Tail); Signal = $Signal; Cipher = $Cipher; Heard = $Heard; QueryError = $false }
    }
}

Describe 'Wlan: pure parts' {
    BeforeEach { $script:service = @{ Live = New-Object 'Collections.Generic.HashSet[long]' } }
    AfterEach { foreach ($a in @($script:service.Live)) { $script:marshal::FreeHGlobal((New-Object IntPtr $a)) } }

    It 'names the band of <Khz> kHz as <Band>' -ForEach @(
        @{ Khz = 2412000; Band = 2 }, @{ Khz = 2484000; Band = 2 }, @{ Khz = 5180000; Band = 5 }, @{ Khz = 5885000; Band = 5 }
        @{ Khz = 5955000; Band = 6 }, @{ Khz = 7115000; Band = 6 }, @{ Khz = 0; Band = 0 }, @{ Khz = 60480000; Band = 0 }
    ) {
        Get-FpsWifiBand -CenterKhz $Khz | Should -Be $Band
    }

    It 'reads a connection block at the documented offsets' {
        $p = New-Connection @{ State = 1; Ssid = 'ev'; Bssid = [byte[]](0xAA, 1, 2, 3, 4, 0xFF); Signal = 71; Cipher = 4 }
        $c = ConvertFrom-FpsWlanConnection -Pointer $p -Size 604
        $c.Ssid | Should -BeExactly '6576'
        $c.Bssid | Should -BeExactly 'AA01020304FF'
        $c.SignalQuality | Should -Be 71
        $c.PhyType | Should -Be 8
        $c.Auth | Should -Be 7
        $c.Cipher | Should -Be 4
    }

    It 'reads no connection from a short block, a null block or a radio that is not connected' {
        $p = New-Connection @{ State = 1; Ssid = 'ev'; Bssid = [byte[]](1, 2, 3, 4, 5, 6); Signal = 71; Cipher = 4 }
        ConvertFrom-FpsWlanConnection -Pointer $p -Size 603 | Should -BeNullOrEmpty
        ConvertFrom-FpsWlanConnection -Pointer ([IntPtr]::Zero) -Size 604 | Should -BeNullOrEmpty
        $q = New-Connection @{ State = 4; Ssid = 'ev'; Bssid = [byte[]](1, 2, 3, 4, 5, 6); Signal = 71; Cipher = 4 }
        ConvertFrom-FpsWlanConnection -Pointer $q -Size 604 | Should -BeNullOrEmpty
    }

    It 'reads every entry of a list and stops at the size the list states' {
        $heard = @(@{ Ssid = 'ev'; Bssid = [byte[]](1, 1, 1, 1, 1, 1); Khz = 2437000 }, @{ Ssid = 'ev'; Bssid = [byte[]](2, 2, 2, 2, 2, 2); Khz = 5500000 })
        $entries = @(ConvertFrom-FpsWlanBssList -Pointer (New-BssList $heard))
        $entries.Count | Should -Be 2
        $entries[1].Bssid | Should -BeExactly '020202020202'
        $entries[1].CenterKhz | Should -Be 5500000
        @(ConvertFrom-FpsWlanBssList -Pointer (New-BssList $heard -Claimed 9)).Count | Should -Be 2
        @(ConvertFrom-FpsWlanBssList -Pointer ([IntPtr]::Zero)).Count | Should -Be 0
    }

    It 'joins a connection with what the radio hears' {
        $c = [pscustomobject]@{ Ssid = '6576'; Bssid = 'A1'; PhyType = 7; SignalQuality = 40; Auth = 7; Cipher = 2 }
        $entries = @(
            [pscustomobject]@{ Ssid = '6576'; Bssid = 'A1'; CenterKhz = 2412000 }
            [pscustomobject]@{ Ssid = '6B6F6D7375'; Bssid = 'B1'; CenterKhz = 5180000 }
        )
        $link = New-FpsWlanLink -InterfaceGuid 'g' -Connection $c -Entries $entries
        $link.Band | Should -Be 2
        $link.HigherBandVisible | Should -BeFalse
        $link.OldCipher | Should -BeTrue
        $entries += [pscustomobject]@{ Ssid = '6576'; Bssid = 'A2'; CenterKhz = 5955000 }
        (New-FpsWlanLink -InterfaceGuid 'g' -Connection $c -Entries $entries).HigherBandVisible | Should -BeTrue
    }

    It 'calls a higher band visible only for a link on 2.4 GHz with a network name' {
        $entries = @([pscustomobject]@{ Ssid = '6576'; Bssid = 'A1'; CenterKhz = 5180000 }, [pscustomobject]@{ Ssid = '6576'; Bssid = 'A2'; CenterKhz = 5955000 })
        $c = [pscustomobject]@{ Ssid = '6576'; Bssid = 'A1'; PhyType = 8; SignalQuality = 90; Auth = 7; Cipher = 4 }
        $link = New-FpsWlanLink -InterfaceGuid 'g' -Connection $c -Entries $entries
        $link.Band | Should -Be 5
        $link.HigherBandVisible | Should -BeFalse
        $link.OldCipher | Should -BeFalse
        $unknown = New-FpsWlanLink -InterfaceGuid 'g' -Connection $c -Entries @()
        $unknown.Band | Should -Be 0
        $unknown.HigherBandVisible | Should -BeFalse
        $hidden = [pscustomobject]@{ Ssid = ''; Bssid = 'H1'; PhyType = 7; SignalQuality = 90; Auth = 7; Cipher = 4 }
        $heard = @([pscustomobject]@{ Ssid = ''; Bssid = 'H1'; CenterKhz = 2412000 }, [pscustomobject]@{ Ssid = ''; Bssid = 'H2'; CenterKhz = 5180000 })
        (New-FpsWlanLink -InterfaceGuid 'g' -Connection $hidden -Entries $heard).HigherBandVisible | Should -BeFalse
    }

    It 'counts <Cipher> as an old cipher: <Old>' -ForEach @(
        @{ Cipher = 0x01; Old = $true }, @{ Cipher = 0x02; Old = $true }, @{ Cipher = 0x05; Old = $true }, @{ Cipher = 0x101; Old = $true }
        @{ Cipher = 0x00; Old = $false }, @{ Cipher = 0x04; Old = $false }, @{ Cipher = 0x08; Old = $false }, @{ Cipher = 0x100; Old = $false }
    ) {
        $c = [pscustomobject]@{ Ssid = '61'; Bssid = 'A1'; PhyType = 7; SignalQuality = 90; Auth = 7; Cipher = $Cipher }
        (New-FpsWlanLink -InterfaceGuid 'g' -Connection $c -Entries @()).OldCipher | Should -Be $Old
    }
}

Describe 'Wlan: the service calls' {
    BeforeEach {
        $script:service = @{
            Present = $true; OpenError = 0; Open = 0; Radios = @()
            Calls = New-Object Collections.ArrayList
            Live = New-Object 'Collections.Generic.HashSet[long]'
        }
        Clear-FpsWlanLinks
    }
    AfterEach { foreach ($a in @($script:service.Live)) { $script:marshal::FreeHGlobal((New-Object IntPtr $a)) } }

    It 'reads one link per connected radio, frees every block and closes the handle' {
        $near = @(@{ Ssid = 'ev'; Bssid = [byte[]](2, 0, 0, 0, 0, 1); Khz = 2437000 }, @{ Ssid = 'ev'; Bssid = [byte[]](9, 9, 9, 9, 9, 9); Khz = 5180000 })
        $script:service.Radios = @(
            (New-Radio 1 'ev' 45 4 $near)
            (New-Radio 2 'ev' 80 4 $near -State 4)
            (New-Radio 3 'eski' 90 2 @(@{ Ssid = 'eski'; Bssid = [byte[]](2, 0, 0, 0, 0, 3); Khz = 5500000 }))
        )
        $links = @(Get-FpsWlanLinks)
        $links.Count | Should -Be 2
        $links[0].InterfaceGuid | Should -BeExactly ((New-Object Guid (, [byte[]]$script:service.Radios[0].Guid)).ToString())
        $links[0].SignalQuality | Should -Be 45
        $links[0].Band | Should -Be 2
        $links[0].HigherBandVisible | Should -BeTrue
        $links[0].OldCipher | Should -BeFalse
        $links[1].Band | Should -Be 5
        $links[1].OldCipher | Should -BeTrue
        $script:service.Live.Count | Should -Be 0
        $script:service.Open | Should -Be 0
    }

    It 'reads once per run' {
        $script:service.Radios = @((New-Radio 1 'ev' 45 4 @()))
        @(Get-FpsWlanLinks).Count | Should -Be 1
        $calls = $script:service.Calls.Count
        @(Get-FpsWlanLinks).Count | Should -Be 1
        $script:service.Calls.Count | Should -Be $calls
    }

    It 'answers no link on a PC without wlanapi.dll' {
        $script:service.Present = $false
        @(Get-FpsWlanLinks).Count | Should -Be 0
        $script:service.Calls | Should -Be @('WlanOpenHandle')
    }

    It 'answers no link when the WLAN service refuses the handle, and closes nothing' {
        $script:service.OpenError = 1062
        @(Get-FpsWlanLinks).Count | Should -Be 0
        $script:service.Calls | Should -Not -Contain 'WlanCloseHandle'
    }

    It 'answers no link on a PC without a radio, and still closes the handle' {
        @(Get-FpsWlanLinks).Count | Should -Be 0
        $script:service.Live.Count | Should -Be 0
        $script:service.Open | Should -Be 0
        $script:service.Calls | Should -Contain 'WlanCloseHandle'
    }

    It 'skips a radio whose connection cannot be read and keeps the others' {
        $bad = New-Radio 1 'ev' 45 4 @()
        $bad.QueryError = $true
        $script:service.Radios = @($bad, (New-Radio 2 'ev' 70 4 @()))
        $links = @(Get-FpsWlanLinks)
        $links.Count | Should -Be 1
        $links[0].SignalQuality | Should -Be 70
        $script:service.Open | Should -Be 0
    }

    It 'keeps the link with an unknown band when the access point list cannot be read' {
        $script:service.Radios = @((New-Radio 1 'ev' 45 2 $null))
        $links = @(Get-FpsWlanLinks)
        $links.Count | Should -Be 1
        $links[0].Band | Should -Be 0
        $links[0].HigherBandVisible | Should -BeFalse
        $links[0].OldCipher | Should -BeTrue
        $script:service.Live.Count | Should -Be 0
    }

    It 'never throws when the invoker itself fails' {
        $script:service.Radios = @((New-Radio 1 'ev' 45 4 @()))
        Mock Invoke-FpsNative { throw 'boom' }
        { Get-FpsWlanLinks } | Should -Not -Throw
        @(Get-FpsWlanLinks).Count | Should -Be 0
    }
}
