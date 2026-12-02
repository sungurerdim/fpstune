# Rows that call the native invoker or a module built on it, and display:vrr.
# ASCII only. The helper and its use: RowTest.ps1.
#
# Invoke-FpsNative is made up here: the struct the row hands over is real
# memory, so its size field, its offsets and the free in "finally" are run for
# real, but no call reaches user32.dll or wlanapi.dll. Every row of this file
# still needs a run on a real Windows PC.
BeforeDiscovery {
    $script:keys = @(
        @{ Row = 'sticky_keys_shortcut'; Get = 0x3A; Set = 0x3B; Size = 8; Stock = 510 }
        @{ Row = 'filter_keys_shortcut'; Get = 0x32; Set = 0x33; Size = 24; Stock = 126 }
        @{ Row = 'toggle_keys_shortcut'; Get = 0x34; Set = 0x35; Size = 8; Stock = 62 }
    )
    $script:wifi = @(
        @{ Row = 'wifi_signal'; Hit = @{ SignalQuality = 59; HigherBandVisible = $false; OldCipher = $false }; Miss = @{ SignalQuality = 60; HigherBandVisible = $true; OldCipher = $true } }
        @{ Row = 'wifi_band'; Hit = @{ SignalQuality = 90; HigherBandVisible = $true; OldCipher = $false }; Miss = @{ SignalQuality = 10; HigherBandVisible = $false; OldCipher = $true } }
        @{ Row = 'wifi_security'; Hit = @{ SignalQuality = 90; HigherBandVisible = $false; OldCipher = $true }; Miss = @{ SignalQuality = 10; HigherBandVisible = $true; OldCipher = $false } }
    )
}

BeforeAll {
    . (Join-Path $PSScriptRoot 'RowTest.ps1')
    $script:dx = 'HKCU:\Software\Microsoft\DirectX\UserGpuPreferences'

    # SystemParametersInfoW for one accessibility feature. State: Get, Set,
    # Size, Flags, Extra (the four timing fields of FILTERKEYS), Available,
    # Refuse (the set call fails), Sets (the flags of every set call).
    $script:spi = {
        param($Library, $Export, $Return, $Parameters, $Arguments)
        $s = $FpsPc.State
        $marshal = [Runtime.InteropServices.Marshal]
        if (-not $s.Available) { return [pscustomobject]@{ Available = $false; Reason = 'language-mode'; Value = $null } }
        if ($Library -cne 'user32.dll' -or $Export -cne 'SystemParametersInfoW' -or $Return -cne 'int32' -or (@($Parameters) -join ',') -cne 'uint32,uint32,intptr,uint32') { throw 'not the documented call' }
        $block = [IntPtr]$Arguments[2]
        $value = 0
        if ([int]$Arguments[1] -eq $s.Size -and $marshal::ReadInt32($block, 0) -eq $s.Size) {
            if ([int]$Arguments[0] -eq $s.Get -and [int]$Arguments[3] -eq 0) {
                $marshal::WriteInt32($block, 4, [int]$s.Flags)
                for ($i = 0; $i -lt @($s.Extra).Count; $i++) { $marshal::WriteInt32($block, 8 + 4 * $i, [int]$s.Extra[$i]) }
                $value = 1
            }
            elseif ([int]$Arguments[0] -eq $s.Set -and [int]$Arguments[3] -eq 3 -and -not $s.Refuse) {
                $s.Flags = $marshal::ReadInt32($block, 4)
                $s.Sets += $s.Flags
                $s.Kept = @(for ($i = 0; $i -lt @($s.Extra).Count; $i++) { $marshal::ReadInt32($block, 8 + 4 * $i) })
                $value = 1
            }
        }
        [pscustomobject]@{ Available = $true; Reason = $null; Value = $value }
    }
    function script:New-KeyPc([hashtable]$Case, [int]$Flags, [bool]$Available = $true, [bool]$Refuse = $false) {
        $extra = @()
        if ($Case.Size -eq 24) { $extra = 1000, 500, 300, 0 }
        New-FpsTestPc -Commands @{ 'Invoke-FpsNative' = $script:spi } -State @{
            Get = $Case.Get; Set = $Case.Set; Size = $Case.Size; Flags = $Flags; Extra = $extra; Kept = @()
            Available = $Available; Refuse = $Refuse; Sets = @()
        }
    }
    function script:New-WifiPc($Links) {
        New-FpsTestPc -Commands @{ 'Get-FpsWlanLinks' = { $FpsPc.State.Links } } -State @{ Links = @($Links | ForEach-Object { [pscustomobject]$_ }) }
    }
    function script:New-VrrPc([hashtable]$Registry, $Panels, [bool]$Fail = $false) {
        New-FpsTestPc -Registry $Registry -State @{ Panels = @($Panels); Fail = $Fail } -Commands @{
            'Get-FpsPanels' = { if ($FpsPc.State.Fail) { throw 'no monitor answered' }; , @($FpsPc.State.Panels) }
        }
    }
    $script:vrrPanel = [pscustomobject]@{ Id = 'DISPLAY\A\1'; AdapterVendor = 'amd'; MaxRefreshHz = 144; Vrr = $true }
    $script:fixedPanel = [pscustomobject]@{ Id = 'DISPLAY\B\1'; AdapterVendor = 'intel'; MaxRefreshHz = 60; Vrr = $false }
}

Describe 'windows:<Row> (SystemParametersInfo, per user)' -ForEach $script:keys {
    It 'clears only the shortcut flag, verifies, and sets it again on revert' {
        $pc = New-KeyPc $_ $Stock
        $r = Test-FpsRow "windows:$Row" $pc
        $r.Before | Should -Be 'will-fix'
        $r.Applied | Should -Be 'fixed'
        $r.After | Should -Be 'already-right'
        $r.Reverted | Should -Be 'reverted'
        $r.Final | Should -Be 'will-fix'
        $pc.State.Sets | Should -Be @(($Stock - 4), $Stock)
        @($r.Writes | Where-Object { $_ -clike "call Invoke-FpsNative *-Arguments $Set,$Size,*,3" }).Count | Should -Be 1
        @($r.RevertWrites | Where-Object { $_ -clike "call Invoke-FpsNative *-Arguments $Set,$Size,*,3" }).Count | Should -Be 1
        if ($Size -eq 24) { $pc.State.Kept | Should -Be @(1000, 500, 300, 0) }
    }

    It 'leaves a PC where the shortcut is off alone' {
        $pc = New-KeyPc $_ ($Stock - 4)
        $r = Test-FpsRow "windows:$Row" $pc
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
        $r.Reverted | Should -Be 'reverted'
        $pc.State.Sets | Should -Be @($Stock)
    }

    It 'is not offered to a user who has the feature itself turned on' {
        $pc = New-KeyPc $_ ($Stock + 1)
        $r = Test-FpsRow "windows:$Row" $pc
        $r.Before | Should -Be 'not-applicable'
        $pc.State.Sets.Count | Should -Be 0
    }

    It 'is not applicable where the native call cannot run' {
        $pc = New-KeyPc $_ $Stock -Available $false
        (Test-FpsRow "windows:$Row" $pc).Before | Should -Be 'not-applicable'
    }

    It 'reports a failed apply when Windows refuses the change' {
        $pc = New-KeyPc $_ $Stock -Refuse $true
        $r = Test-FpsRow "windows:$Row" $pc
        $r.Before | Should -Be 'will-fix'
        $r.Applied | Should -Be 'failed'
        $pc.State.Flags | Should -Be $Stock
    }

    It 'is left to its user when another account approved the elevation' {
        $pc = New-KeyPc $_ $Stock
        $r = Test-FpsRow "windows:$Row" $pc -OtherUser
        $r.Before | Should -Be 'not-applicable'
        $r.Reason | Should -Be 'other-user'
        $pc.Log.Count | Should -Be 0
    }
}

Describe 'adapters:<Row> (manual, from the Wi-Fi link numbers)' -ForEach $script:wifi {
    It 'is listed as a manual step when a link has the problem, and runs nothing' {
        $pc = New-WifiPc @($Miss, $Hit)
        $r = Test-FpsRow "adapters:$Row" $pc
        $r.Before | Should -Be 'manual'
        $r.Applied | Should -BeNullOrEmpty
        $pc.Log.Count | Should -Be 0
    }

    It 'is not applicable when no link has the problem' {
        (Test-FpsRow "adapters:$Row" (New-WifiPc @($Miss))).Before | Should -Be 'not-applicable'
    }

    It 'is not applicable on a PC without a Wi-Fi link' {
        (Test-FpsRow "adapters:$Row" (New-WifiPc @())).Before | Should -Be 'not-applicable'
    }
}

Describe 'display:vrr (one entry of a shared value, per user)' {
    It 'adds its entry, keeps every other entry and takes only its own back' {
        $pc = New-VrrPc @{ $script:dx = @{ DirectXUserGlobalSettings = 'VRROptimizeEnable=0;SwapEffectUpgradeEnable=1;' } } @($script:fixedPanel, $script:vrrPanel)
        $r = Test-FpsRow 'display:vrr' $pc
        $r.Before | Should -Be 'will-fix'
        $r.Writes | Should -Be @("set $($script:dx) DirectXUserGlobalSettings=SwapEffectUpgradeEnable=1;VRROptimizeEnable=1; (String)")
        $r.After | Should -Be 'already-right'
        $r.RevertWrites | Should -Be @("set $($script:dx) DirectXUserGlobalSettings=SwapEffectUpgradeEnable=1; (String)")
        $r.Final | Should -Be 'will-fix'
    }

    It 'creates the key and the value on a PC that has neither, and removes the value again' {
        $r = Test-FpsRow 'display:vrr' (New-VrrPc @{ 'HKCU:\Software\Microsoft\DirectX' = @{} } @($script:vrrPanel))
        $r.Before | Should -Be 'will-fix'
        $r.Writes | Should -Be @("new-key $($script:dx)", "set $($script:dx) DirectXUserGlobalSettings=VRROptimizeEnable=1; (String)")
        $r.RevertWrites | Should -Be @("remove $($script:dx) DirectXUserGlobalSettings")
        $r.Final | Should -Be 'will-fix'
    }

    It 'leaves a PC where it is on alone' {
        $pc = New-VrrPc @{ $script:dx = @{ DirectXUserGlobalSettings = 'VRROptimizeEnable=1;' } } @($script:vrrPanel)
        $r = Test-FpsRow 'display:vrr' $pc
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
    }

    It 'does not read another entry that ends in the same name as its own' {
        $pc = New-VrrPc @{ $script:dx = @{ DirectXUserGlobalSettings = 'XVRROptimizeEnable=1;' } } @($script:vrrPanel)
        (Test-FpsRow 'display:vrr' $pc).Before | Should -Be 'will-fix'
    }

    It 'is not applicable without a variable refresh rate panel' {
        $pc = New-VrrPc @{ $script:dx = @{} } @($script:fixedPanel)
        (Test-FpsRow 'display:vrr' $pc).Before | Should -Be 'not-applicable'
        (Test-FpsRow 'display:vrr' (New-VrrPc @{ $script:dx = @{} } @())).Before | Should -Be 'not-applicable'
    }

    It 'is not applicable when the panels cannot be read' {
        $pc = New-VrrPc @{ $script:dx = @{} } @($script:vrrPanel) -Fail $true
        (Test-FpsRow 'display:vrr' $pc).Before | Should -Be 'not-applicable'
    }

    It 'is left to its user when another account approved the elevation' {
        $pc = New-VrrPc @{ $script:dx = @{} } @($script:vrrPanel)
        $r = Test-FpsRow 'display:vrr' $pc -OtherUser
        $r.Before | Should -Be 'not-applicable'
        $r.Reason | Should -Be 'other-user'
    }
}
