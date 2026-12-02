# Rows of tweaks/windows. ASCII only. The helper and its use: RowTest.ps1.
BeforeAll {
    . (Join-Path $PSScriptRoot 'RowTest.ps1')

    $script:desktop = 'HKCU:\Control Panel\Desktop'
    $script:graphics = 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers'
}

Describe 'windows:<Name> (guard, removes a value another tool left)' -ForEach @(
    @{ Name = 'shutdown_app_timeout'; Value = 'WaitToKillAppTimeout'; Wrong = '2000' }
    @{ Name = 'hung_app_timeout'; Value = 'HungAppTimeout'; Wrong = '1000' }
    @{ Name = 'shutdown_auto_end_tasks'; Value = 'AutoEndTasks'; Wrong = '1' }
) {
    It 'removes the value and has nothing to take back' {
        $pc = New-FpsTestPc -Registry @{ $script:desktop = @{ $Value = $Wrong; Wallpaper = 'x' } }
        $r = Test-FpsRow "windows:$Name" $pc
        $r.Before | Should -Be 'will-fix'
        $r.Applied | Should -Be 'fixed'
        $r.Writes | Should -Be @("remove $($script:desktop) $Value")
        $r.After | Should -Be 'already-right'
        $r.Reverted | Should -Be 'skipped'
        $r.RevertWrites.Count | Should -Be 0
    }

    It 'leaves a PC without the value alone' {
        $pc = New-FpsTestPc -Registry @{ $script:desktop = @{ Wallpaper = 'x' } }
        $r = Test-FpsRow "windows:$Name" $pc
        $r.Before | Should -Be 'already-right'
        $pc.Log.Count | Should -Be 0
    }

    It 'reads a desktop key with no values as already right' {
        $r = Test-FpsRow "windows:$Name" (New-FpsTestPc -Registry @{ $script:desktop = @{} })
        $r.Before | Should -Be 'already-right'
    }

    It 'is not applicable when another account approved the elevation' {
        $pc = New-FpsTestPc -Registry @{ $script:desktop = @{ $Value = $Wrong } }
        $r = Test-FpsRow "windows:$Name" $pc -OtherUser
        $r.Before | Should -Be 'not-applicable'
        $pc.Log.Count | Should -Be 0
    }
}

Describe 'windows:shutdown_auto_end_tasks' {
    It 'leaves an explicit 0 alone: that is the Windows default' {
        $pc = New-FpsTestPc -Registry @{ $script:desktop = @{ AutoEndTasks = '0' } }
        $r = Test-FpsRow 'windows:shutdown_auto_end_tasks' $pc
        $r.Before | Should -Be 'already-right'
        $pc.Log.Count | Should -Be 0
    }
}

Describe 'windows:gpu_tdr_delay (guard)' {
    It 'removes a changed timeout so the Windows default applies' {
        $pc = New-FpsTestPc -Registry @{ $script:graphics = @{ TdrDelay = 10 } }
        $r = Test-FpsRow 'windows:gpu_tdr_delay' $pc
        $r.Before | Should -Be 'will-fix'
        $r.Current | Should -Be '10'
        $r.Target | Should -Be '2'
        $r.Writes | Should -Be @("remove $($script:graphics) TdrDelay")
        $r.After | Should -Be 'already-right'
        $r.Reverted | Should -Be 'skipped'
    }

    It 'leaves <Case> alone' -ForEach @(
        @{ Case = 'an absent value'; Values = @{} }
        @{ Case = 'the default written out'; Values = @{ TdrDelay = 2 } }
    ) {
        $pc = New-FpsTestPc -Registry @{ $script:graphics = $Values }
        $r = Test-FpsRow 'windows:gpu_tdr_delay' $pc
        $r.Before | Should -Be 'already-right'
        $pc.Log.Count | Should -Be 0
    }
}
