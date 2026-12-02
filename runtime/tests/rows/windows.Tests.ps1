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

Describe 'windows:win32_priority_separation (guard)' {
    BeforeAll { $script:priority = 'HKLM:\SYSTEM\CurrentControlSet\Control\PriorityControl' }

    It 'puts <Wrong> back to the Windows default' -ForEach @(@{ Wrong = 24 }, @{ Wrong = 42 }, @{ Wrong = 26 }) {
        $pc = New-FpsTestPc -Registry @{ $script:priority = @{ Win32PrioritySeparation = $Wrong } }
        $r = Test-FpsRow 'windows:win32_priority_separation' $pc
        $r.Before | Should -Be 'will-fix'
        $r.Current | Should -Be ([string]$Wrong)
        $r.Writes | Should -Be @("set $($script:priority) Win32PrioritySeparation=2 (DWord)")
        $r.After | Should -Be 'already-right'
        $r.Reverted | Should -Be 'skipped'
    }

    It 'leaves <Case> alone' -ForEach @(
        @{ Case = 'the default'; Values = @{ Win32PrioritySeparation = 2 } }
        @{ Case = 'the same setting as the Performance Options dialog writes it'; Values = @{ Win32PrioritySeparation = 38 } }
        @{ Case = 'an absent value'; Values = @{} }
    ) {
        $pc = New-FpsTestPc -Registry @{ $script:priority = $Values }
        $r = Test-FpsRow 'windows:win32_priority_separation' $pc
        $r.Before | Should -Be 'already-right'
        $pc.Log.Count | Should -Be 0
    }
}

Describe 'windows:game_mode (guard)' {
    BeforeAll { $script:gameBar = 'HKCU:\Software\Microsoft\GameBar' }

    It 'turns Game Mode back on' {
        $pc = New-FpsTestPc -Registry @{ $script:gameBar = @{ AutoGameModeEnabled = 0 } }
        $r = Test-FpsRow 'windows:game_mode' $pc
        $r.Before | Should -Be 'will-fix'
        $r.Writes | Should -Be @("set $($script:gameBar) AutoGameModeEnabled=1 (DWord)")
        $r.After | Should -Be 'already-right'
        $r.Reverted | Should -Be 'skipped'
    }

    It 'leaves <Case> alone' -ForEach @(
        @{ Case = 'an absent value (on by default)'; Registry = @{ 'HKCU:\Software\Microsoft' = @{} } }
        @{ Case = 'Game Mode that is on'; Registry = @{ 'HKCU:\Software\Microsoft\GameBar' = @{ AutoGameModeEnabled = 1 } } }
    ) {
        $pc = New-FpsTestPc -Registry $Registry
        $r = Test-FpsRow 'windows:game_mode' $pc
        $r.Before | Should -Be 'already-right'
        $pc.Log.Count | Should -Be 0
    }

    It 'is not applicable when another account approved the elevation' {
        $pc = New-FpsTestPc -Registry @{ $script:gameBar = @{ AutoGameModeEnabled = 0 } }
        (Test-FpsRow 'windows:game_mode' $pc -OtherUser).Before | Should -Be 'not-applicable'
        $pc.Log.Count | Should -Be 0
    }
}

Describe 'windows:widgets (advanced, policy)' {
    BeforeAll {
        $script:dsh = 'HKLM:\SOFTWARE\Policies\Microsoft\Dsh'
        $script:version = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    }

    It 'writes the policy on a Pro PC and removes it again' {
        $pc = New-FpsTestPc -Registry @{ $script:version = @{ EditionID = 'Professional' }; 'HKLM:\SOFTWARE\Policies\Microsoft' = @{} }
        $r = Test-FpsRow 'windows:widgets' $pc
        $r.Before | Should -Be 'will-fix'
        $r.Writes | Should -Be @("new-key $($script:dsh)", "set $($script:dsh) AllowNewsAndInterests=0 (DWord)")
        $r.After | Should -Be 'already-right'
        $r.Reverted | Should -Be 'reverted'
        $r.RevertWrites | Should -Be @("remove $($script:dsh) AllowNewsAndInterests")
        $r.Final | Should -Be 'will-fix'
    }

    It 'keeps the other values of a policy key that exists' {
        $pc = New-FpsTestPc -Registry @{ $script:version = @{ EditionID = 'Enterprise' }; $script:dsh = @{ AllowNewsAndInterests = 1; Other = 7 } }
        $r = Test-FpsRow 'windows:widgets' $pc
        $r.Writes | Should -Be @("set $($script:dsh) AllowNewsAndInterests=0 (DWord)")
        Get-FpsTestValue $pc $script:dsh 'Other' | Should -Be 7
    }

    It 'does not apply on <Edition>, where the policy is not supported' -ForEach @(@{ Edition = 'Core' }, @{ Edition = 'CoreSingleLanguage' }) {
        $pc = New-FpsTestPc -Registry @{ $script:version = @{ EditionID = $Edition } }
        (Test-FpsRow 'windows:widgets' $pc).Before | Should -Be 'not-applicable'
        $pc.Log.Count | Should -Be 0
    }
}
