# Rows of tweaks/display. ASCII only. The helper and its use: RowTest.ps1.
BeforeAll {
    . (Join-Path $PSScriptRoot 'RowTest.ps1')
    $script:dx = 'HKCU:\Software\Microsoft\DirectX\UserGpuPreferences'
}

Describe 'display:windowed_flip_model (one entry of a shared value, per user)' {
    It 'adds its entry and keeps every other entry of the value' {
        $pc = New-FpsTestPc -Registry @{ $script:dx = @{ DirectXUserGlobalSettings = 'VRROptimizeEnable=0;SwapEffectUpgradeEnable=0;AutoHDREnable=1;' } }
        $r = Test-FpsRow 'display:windowed_flip_model' $pc
        $r.Before | Should -Be 'will-fix'
        $r.Writes | Should -Be @("set $($script:dx) DirectXUserGlobalSettings=VRROptimizeEnable=0;AutoHDREnable=1;SwapEffectUpgradeEnable=1; (String)")
        $r.After | Should -Be 'already-right'
        $r.RevertWrites | Should -Be @("set $($script:dx) DirectXUserGlobalSettings=VRROptimizeEnable=0;AutoHDREnable=1; (String)")
        $r.Final | Should -Be 'will-fix'
    }

    It 'creates the key and the value on a PC that has neither, and removes the value again' {
        $r = Test-FpsRow 'display:windowed_flip_model' (New-FpsTestPc -Registry @{ 'HKCU:\Software\Microsoft\DirectX' = @{} })
        $r.Before | Should -Be 'will-fix'
        $r.Writes | Should -Be @("new-key $($script:dx)", "set $($script:dx) DirectXUserGlobalSettings=SwapEffectUpgradeEnable=1; (String)")
        $r.After | Should -Be 'already-right'
        $r.RevertWrites | Should -Be @("remove $($script:dx) DirectXUserGlobalSettings")
        $r.Final | Should -Be 'will-fix'
    }

    It 'leaves a PC where it is on alone' {
        $pc = New-FpsTestPc -Registry @{ $script:dx = @{ DirectXUserGlobalSettings = 'SwapEffectUpgradeEnable=1;VRROptimizeEnable=1;' } }
        $r = Test-FpsRow 'display:windowed_flip_model' $pc
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
    }

    It 'does not read another entry that ends in the same name as its own' {
        $pc = New-FpsTestPc -Registry @{ $script:dx = @{ DirectXUserGlobalSettings = 'XSwapEffectUpgradeEnable=1;' } }
        $r = Test-FpsRow 'display:windowed_flip_model' $pc
        $r.Before | Should -Be 'will-fix'
        $r.Writes | Should -Be @("set $($script:dx) DirectXUserGlobalSettings=XSwapEffectUpgradeEnable=1;SwapEffectUpgradeEnable=1; (String)")
    }

    It 'is left to its user when another account approved the elevation' {
        $pc = New-FpsTestPc -Registry @{ $script:dx = @{} }
        $r = Test-FpsRow 'display:windowed_flip_model' $pc -OtherUser
        $r.Before | Should -Be 'not-applicable'
        $r.Reason | Should -Be 'other-user'
        $pc.Log.Count | Should -Be 0
    }
}

Describe 'display:monitor_refresh_rate (manual)' {
    It 'is listed as a manual step and runs nothing' {
        $pc = New-FpsTestPc
        $r = Test-FpsRow 'display:monitor_refresh_rate' $pc
        $r.Before | Should -Be 'manual'
        $r.Applied | Should -BeNullOrEmpty
        $pc.Log.Count | Should -Be 0
    }
}
