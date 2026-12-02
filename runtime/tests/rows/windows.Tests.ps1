# Rows of tweaks/windows. ASCII only. The helper and its use: RowTest.ps1.
BeforeAll {
    . (Join-Path $PSScriptRoot 'RowTest.ps1')

    $script:desktop = 'HKCU:\Control Panel\Desktop'
    $script:graphics = 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers'

    $script:bcd = 'HKLM:\BCD00000000\Objects'
    $script:loader = '{11111111-2222-3333-4444-555555555555}'
    $script:group = '{6efb52bf-1766-41db-a6b3-0ee5eff72bd7}'
    $script:firmware = '{9dea862c-5cdd-4e70-acc1-f32b344d4795}'

    # A boot store: a loader entry (0x10200003), the group it inherits
    # (0x20200003) and the boot manager (0x10100002), each with $Elements.
    # bcdedit /deletevalue <id> <option> removes the element key it names.
    function script:New-BcdPc([hashtable]$Loader = @{}, [hashtable]$Group = @{}, [hashtable]$Manager = @{}) {
        $registry = @{
            "$($script:bcd)\$($script:loader)\Description"   = @{ Type = 0x10200003 }
            "$($script:bcd)\$($script:group)\Description"    = @{ Type = 0x20200003 }
            "$($script:bcd)\$($script:firmware)\Description" = @{ Type = 0x10100002 }
            "$($script:bcd)\$($script:loader)\Elements\12000004" = @{ Element = 'Windows' }
        }
        foreach ($pair in @(@($script:loader, $Loader), @($script:group, $Group), @($script:firmware, $Manager))) {
            foreach ($element in $pair[1].Keys) { $registry["$($script:bcd)\$($pair[0])\Elements\$element"] = @{ Element = $pair[1][$element] } }
        }
        New-FpsTestPc -Registry $registry -State @{ Elements = @{ useplatformclock = '260000a2'; disabledynamictick = '260000a5'; tscsyncpolicy = '250000a6'; numproc = '25000061'; truncatememory = '15000007'; x2apicpolicy = '25000055'; nx = '25000020' } } -Tools @{ 'bcdedit.exe' = {
                $key = "HKLM:\BCD00000000\Objects\$($args[1])\Elements\$($FpsPc.State.Elements[[string]$args[2]])"
                if ($args[0] -ceq '/deletevalue') { [void]$FpsPc.Registry.Remove($key) }
                elseif ($args[0] -ceq '/set' -and $args[2] -ceq 'nx' -and $args[3] -ceq 'OptIn') { Set-FpsTestValue $FpsPc $key 'Element' ([byte[]]@(0, 0, 0, 0, 0, 0, 0, 0)) }
                else { $global:LASTEXITCODE = 1 }
            }
        }
    }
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

Describe 'windows:reserved_storage (advanced)' {
    BeforeAll {
        $script:reserve = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\ReserveManager'
        function script:New-ReservePc($Value) {
            $values = @{}
            if ($null -ne $Value) { $values['ShippedWithReserves'] = $Value }
            New-FpsTestPc -Registry @{ 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\ReserveManager' = $values } -Commands @{
                'Set-WindowsReservedStorageState' = {
                    param($State)
                    if ($FpsPc.State.Busy) { throw 'This operation is not supported when reserved storage is in use.' }
                    Set-FpsTestValue $FpsPc 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\ReserveManager' 'ShippedWithReserves' ([int]($State -ceq 'Enabled'))
                }
            }
        }
    }

    It 'turns the reserve off through the Windows cmdlet and back on' {
        $r = Test-FpsRow 'windows:reserved_storage' (New-ReservePc 1)
        $r.Before | Should -Be 'will-fix'
        $r.Writes | Should -Be @('call Set-WindowsReservedStorageState -State Disabled')
        $r.After | Should -Be 'already-right'
        $r.Reverted | Should -Be 'reverted'
        $r.RevertWrites | Should -Be @('call Set-WindowsReservedStorageState -State Enabled')
        $r.Final | Should -Be 'will-fix'
    }

    It 'leaves a reserve that is off alone' {
        $pc = New-ReservePc 0
        $pc.Commands['Set-WindowsReservedStorageState'] = { throw 'must not run' }
        $r = Test-FpsRow 'windows:reserved_storage' $pc
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
    }

    It 'does not apply to a Windows without the feature' {
        $pc = New-ReservePc $null
        (Test-FpsRow 'windows:reserved_storage' $pc).Before | Should -Be 'not-applicable'
        $pc.Log.Count | Should -Be 0
    }

    It 'fails the row when Windows refuses while an update is in progress' {
        $pc = New-ReservePc 1
        $pc.State.Busy = $true
        $r = Test-FpsRow 'windows:reserved_storage' $pc
        $r.Applied | Should -Be 'failed'
        $r.After | Should -Be 'will-fix'
    }

    It 'is an advanced row with its cost written down' {
        $data = (Get-FpsTestRow 'windows:reserved_storage' (New-ReservePc 1) $null).Row.Data
        $data.risk | Should -Be 'advanced'
        $data.riskNote.en | Should -Match 'update'
    }
}

Describe 'windows:transparency (advanced)' {
    BeforeAll { $script:personalize = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' }

    It 'turns transparency off and back on' {
        $pc = New-FpsTestPc -Registry @{ $script:personalize = @{ EnableTransparency = 1 } }
        $r = Test-FpsRow 'windows:transparency' $pc
        $r.Before | Should -Be 'will-fix'
        $r.Writes | Should -Be @("set $($script:personalize) EnableTransparency=0 (DWord)")
        $r.After | Should -Be 'already-right'
        $r.RevertWrites | Should -Be @("set $($script:personalize) EnableTransparency=1 (DWord)")
        $r.Final | Should -Be 'will-fix'
    }

    It 'reads an absent value as on, the Windows default' {
        $pc = New-FpsTestPc -Registry @{ $script:personalize = @{} }
        $r = Test-FpsRow 'windows:transparency' $pc
        $r.Before | Should -Be 'will-fix'
        $r.Current | Should -Be '1'
    }

    It 'leaves transparency that is off alone' {
        $pc = New-FpsTestPc -Registry @{ $script:personalize = @{ EnableTransparency = 0 } }
        $r = Test-FpsRow 'windows:transparency' $pc
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
    }

    It 'is advanced, per user, and not applicable for another account' {
        $pc = New-FpsTestPc -Registry @{ $script:personalize = @{ EnableTransparency = 1 } }
        (Get-FpsTestRow 'windows:transparency' $pc $null).Row.Data.risk | Should -Be 'advanced'
        (Test-FpsRow 'windows:transparency' $pc -OtherUser).Before | Should -Be 'not-applicable'
        $pc.Log.Count | Should -Be 0
    }
}

Describe 'windows:<Name> (boot guard, BCD read as registry data)' -ForEach @(
    @{ Name = 'boot_platform_clock'; Element = '260000a2'; Option = 'useplatformclock'; Set = [byte[]]@(1); Clear = [byte[]]@(0) }
    @{ Name = 'boot_dynamic_tick'; Element = '260000a5'; Option = 'disabledynamictick'; Set = [byte[]]@(1); Clear = [byte[]]@(0) }
    @{ Name = 'boot_tsc_sync_policy'; Element = '250000a6'; Option = 'tscsyncpolicy'; Set = [byte[]]@(2, 0, 0, 0, 0, 0, 0, 0); Clear = [byte[]]@(0, 0, 0, 0, 0, 0, 0, 0) }
    @{ Name = 'boot_numproc'; Element = '25000061'; Option = 'numproc'; Set = [byte[]]@(4, 0, 0, 0, 0, 0, 0, 0); Clear = [byte[]]@(0, 0, 0, 0, 0, 0, 0, 0) }
    @{ Name = 'boot_truncate_memory'; Element = '15000007'; Option = 'truncatememory'; Set = [byte[]]@(0, 0, 0, 64, 0, 0, 0, 0); Clear = [byte[]]@(0, 0, 0, 0, 0, 0, 0, 0) }
    @{ Name = 'boot_x2apic_policy'; Element = '25000055'; Option = 'x2apicpolicy'; Set = [byte[]]@(1, 0, 0, 0, 0, 0, 0, 0); Clear = [byte[]]@(0, 0, 0, 0, 0, 0, 0, 0) }
) {
    It 'removes the option from the loader entry that carries it' {
        $pc = New-BcdPc -Loader @{ $Element = $Set }
        $r = Test-FpsRow "windows:$Name" $pc
        $r.Before | Should -Be 'will-fix'
        $r.Current | Should -Be '1'
        $r.Applied | Should -Be 'fixed'
        $r.Writes | Should -Be @("tool bcdedit.exe /deletevalue $($script:loader) $Option")
        $r.After | Should -Be 'already-right'
        $r.Reverted | Should -Be 'skipped'
    }

    It 'removes it from the loader and from the group the loader inherits' {
        $pc = New-BcdPc -Loader @{ $Element = $Set } -Group @{ $Element = $Set }
        $r = Test-FpsRow "windows:$Name" $pc
        $r.Current | Should -Be '2'
        $r.Writes | Should -Be @(
            "tool bcdedit.exe /deletevalue $($script:loader) $Option",
            "tool bcdedit.exe /deletevalue $($script:group) $Option")
        $r.After | Should -Be 'already-right'
    }

    It 'leaves <Case> alone' -ForEach @(
        @{ Case = 'a store without the option'; Where = 'None' }
        @{ Case = 'the option set to its off value'; Where = 'LoaderClear' }
        @{ Case = 'an entry that is not a Windows loader'; Where = 'Manager' }
    ) {
        $pc = switch ($Where) {
            'None' { New-BcdPc }
            'LoaderClear' { New-BcdPc -Loader @{ $Element = $Clear } }
            'Manager' { New-BcdPc -Manager @{ $Element = $Set } }
        }
        $r = Test-FpsRow "windows:$Name" $pc
        $r.Before | Should -Be 'already-right'
        $pc.Log.Count | Should -Be 0
    }

    It 'cannot be read when the boot store is not there, and changes nothing' {
        $pc = New-FpsTestPc -Registry @{ 'HKLM:\SOFTWARE' = @{} }
        $r = Test-FpsRow "windows:$Name" $pc
        $r.Before | Should -Be 'unreadable'
        $pc.Log.Count | Should -Be 0
    }

    It 'fails the row when bcdedit exits with an error' {
        $pc = New-BcdPc -Loader @{ $Element = $Set }
        $pc.Tools['bcdedit.exe'] = { $global:LASTEXITCODE = 1 }
        $r = Test-FpsRow "windows:$Name" $pc
        $r.Applied | Should -Be 'failed'
        $r.After | Should -Be 'will-fix'
    }
}

Describe 'windows:delivery_optimization (policy)' {
    BeforeAll {
        $script:delivery = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization'
        function script:New-DeliveryPc([string]$Edition, $Mode) {
            $registry = @{ 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' = @{ EditionID = $Edition }; 'HKLM:\SOFTWARE\Policies\Microsoft\Windows' = @{} }
            if ($null -ne $Mode) { $registry['HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization'] = @{ DODownloadMode = $Mode } }
            New-FpsTestPc -Registry $registry
        }
    }

    It 'writes download mode 0 where no policy is set, and removes it again' {
        $r = Test-FpsRow 'windows:delivery_optimization' (New-DeliveryPc 'Professional' $null)
        $r.Before | Should -Be 'will-fix'
        $r.Writes | Should -Be @("new-key $($script:delivery)", "set $($script:delivery) DODownloadMode=0 (DWord)")
        $r.After | Should -Be 'already-right'
        $r.RevertWrites | Should -Be @("remove $($script:delivery) DODownloadMode")
        $r.Final | Should -Be 'will-fix'
    }

    It 'turns mode <Mode> into 0' -ForEach @(@{ Mode = 100 }, @{ Mode = 3 }, @{ Mode = 1 }) {
        $r = Test-FpsRow 'windows:delivery_optimization' (New-DeliveryPc 'Professional' $Mode)
        $r.Before | Should -Be 'will-fix'
        $r.Current | Should -Be ([string]$Mode)
        $r.Writes | Should -Be @("set $($script:delivery) DODownloadMode=0 (DWord)")
        $r.After | Should -Be 'already-right'
    }

    It 'leaves mode 0 alone' {
        $pc = New-DeliveryPc 'Education' 0
        $r = Test-FpsRow 'windows:delivery_optimization' $pc
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
    }

    It 'does not apply on a Home edition' {
        $pc = New-DeliveryPc 'Core' 3
        (Test-FpsRow 'windows:delivery_optimization' $pc).Before | Should -Be 'not-applicable'
        $pc.Log.Count | Should -Be 0
    }
}

Describe 'windows:onedrive_upload_yield (policy)' {
    BeforeAll { $script:oneDrive = 'HKLM:\SOFTWARE\Policies\Microsoft\OneDrive' }

    It 'turns automatic upload management on, and writes 0 to take it back' {
        $pc = New-FpsTestPc -Registry @{ 'HKLM:\SOFTWARE\Microsoft\OneDrive' = @{}; 'HKLM:\SOFTWARE\Policies\Microsoft' = @{} }
        $r = Test-FpsRow 'windows:onedrive_upload_yield' $pc
        $r.Before | Should -Be 'will-fix'
        $r.Writes | Should -Be @("new-key $($script:oneDrive)", "set $($script:oneDrive) EnableAutomaticUploadBandwidthManagement=1 (DWord)")
        $r.After | Should -Be 'already-right'
        $r.RevertWrites | Should -Be @("set $($script:oneDrive) EnableAutomaticUploadBandwidthManagement=0 (DWord)")
        $r.Final | Should -Be 'will-fix'
    }

    It 'leaves a PC that already has it alone, and keeps the other policies' {
        $pc = New-FpsTestPc -Registry @{ 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\OneDrive' = @{}; $script:oneDrive = @{ EnableAutomaticUploadBandwidthManagement = 1; SilentAccountConfig = 1 } }
        $r = Test-FpsRow 'windows:onedrive_upload_yield' $pc
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
    }

    It 'does not apply where OneDrive is not installed' {
        $pc = New-FpsTestPc -Registry @{ 'HKLM:\SOFTWARE\Microsoft\Windows' = @{} }
        (Test-FpsRow 'windows:onedrive_upload_yield' $pc).Before | Should -Be 'not-applicable'
        $pc.Log.Count | Should -Be 0
    }
}

Describe 'windows:thermal_condition (manual)' {
    BeforeAll {
        function script:New-ThermalPc([object[]]$Limits) {
            New-FpsTestPc -State @{ Limits = $Limits } -Commands @{
                'Get-CimInstance' = { param($ClassName) foreach ($limit in @($FpsPc.State.Limits)) { [pscustomobject]@{ PercentPassiveLimit = $limit } } }
            }
        }
    }

    It 'is listed while a thermal zone is limiting the CPU' {
        $pc = New-ThermalPc @(100, 87)
        $r = Test-FpsRow 'windows:thermal_condition' $pc
        $r.Before | Should -Be 'manual'
        $r.Applied | Should -BeNullOrEmpty
        $pc.Log.Count | Should -Be 0
    }

    It 'is not listed when <Case>' -ForEach @(
        @{ Case = 'no zone is limiting'; Limits = @(100, 100) }
        @{ Case = 'the PC reports no thermal zone'; Limits = @() }
        @{ Case = 'a zone reports no limit value'; Limits = @($null) }
    ) {
        (Test-FpsRow 'windows:thermal_condition' (New-ThermalPc $Limits)).Before | Should -Be 'not-applicable'
    }
}

Describe 'windows:update_active_hours (manual)' {
    It 'is listed as a manual step and runs nothing' {
        $pc = New-FpsTestPc
        $r = Test-FpsRow 'windows:update_active_hours' $pc
        $r.Before | Should -Be 'manual'
        $r.Applied | Should -BeNullOrEmpty
        $pc.Log.Count | Should -Be 0
    }
}

Describe 'windows:memory_integrity (manual, read-only)' {
    BeforeAll {
        function script:New-GuardPc($Running) {
            New-FpsTestPc -State @{ Running = $Running } -Commands @{
                'Get-CimInstance' = { param($Namespace, $ClassName) if ($null -ne $FpsPc.State.Running) { [pscustomobject]@{ SecurityServicesRunning = [int[]]$FpsPc.State.Running } } }
            }
        }
    }

    It 'asks to turn Memory integrity on while <Case>' -ForEach @(
        @{ Case = 'no security service runs'; Running = @(0) }
        @{ Case = 'only Credential Guard runs'; Running = @(1) }
    ) {
        $pc = New-GuardPc $Running
        $r = Test-FpsRow 'windows:memory_integrity' $pc
        $r.Before | Should -Be 'manual'
        $pc.Log.Count | Should -Be 0
    }

    It 'is not listed when <Case>' -ForEach @(
        @{ Case = 'Memory integrity runs'; Running = @(1, 2) }
        @{ Case = 'the PC has no Device Guard to ask'; Running = $null }
    ) {
        (Test-FpsRow 'windows:memory_integrity' (New-GuardPc $Running)).Before | Should -Be 'not-applicable'
    }

    It 'has no command that could change the setting' {
        $data = (Get-FpsTestRow 'windows:memory_integrity' (New-GuardPc @(0)) $null).Row.Data
        $data.kind | Should -Be 'manual'
        $data.PSObject.Properties['apply'] | Should -BeNullOrEmpty
        $data.PSObject.Properties['revert'] | Should -BeNullOrEmpty
    }
}

Describe 'windows:boot_nx (boot guard, restores a mitigation)' {
    BeforeAll {
        function script:Get-NxBytes([int]$Policy) { [byte[]]@($Policy, 0, 0, 0, 0, 0, 0, 0) }
    }

    It 'sets data execution prevention back to OptIn where it is AlwaysOff' {
        $pc = New-BcdPc -Loader @{ '25000020' = (Get-NxBytes 2) }
        $r = Test-FpsRow 'windows:boot_nx' $pc
        $r.Before | Should -Be 'will-fix'
        $r.Applied | Should -Be 'fixed'
        $r.Writes | Should -Be @("tool bcdedit.exe /set $($script:loader) nx OptIn")
        $r.After | Should -Be 'already-right'
        $r.Reverted | Should -Be 'skipped'
        $r.RevertWrites.Count | Should -Be 0
    }

    It 'never deletes the value: an absent one means AlwaysOff' {
        $pc = New-BcdPc -Loader @{ '25000020' = (Get-NxBytes 2) } -Group @{ '25000020' = (Get-NxBytes 2) }
        $r = Test-FpsRow 'windows:boot_nx' $pc
        @($r.Writes | Where-Object { $_ -clike '*deletevalue*' }).Count | Should -Be 0
        $r.Writes.Count | Should -Be 2
        $r.After | Should -Be 'already-right'
    }

    It 'leaves policy <Policy> (<Case>) alone' -ForEach @(
        @{ Policy = 0; Case = 'OptIn' }
        @{ Policy = 1; Case = 'OptOut' }
        @{ Policy = 3; Case = 'AlwaysOn' }
    ) {
        $pc = New-BcdPc -Loader @{ '25000020' = (Get-NxBytes $Policy) }
        $r = Test-FpsRow 'windows:boot_nx' $pc
        $r.Before | Should -Be 'already-right'
        $pc.Log.Count | Should -Be 0
    }

    It 'fails the row when bcdedit exits with an error' {
        $pc = New-BcdPc -Loader @{ '25000020' = (Get-NxBytes 2) }
        $pc.Tools['bcdedit.exe'] = { $global:LASTEXITCODE = 1 }
        $r = Test-FpsRow 'windows:boot_nx' $pc
        $r.Applied | Should -Be 'failed'
        $r.After | Should -Be 'will-fix'
    }
}

Describe 'windows:spectre_mitigations (security residue guard, KB4073119)' {
    BeforeAll {
        $script:memory = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management'
        function script:New-OverridePc($Override, $Mask) {
            $values = @{ ClearPageFileAtShutdown = 0 }
            if ($null -ne $Override) { $values['FeatureSettingsOverride'] = $Override }
            if ($null -ne $Mask) { $values['FeatureSettingsOverrideMask'] = $Mask }
            New-FpsTestPc -Registry @{ 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management' = $values }
        }
    }

    It 'clears only the disable bits: <Override> becomes <Cleared>' -ForEach @(
        @{ Override = 3; Cleared = 0 }
        @{ Override = 1; Cleared = 0 }
        @{ Override = 0x00800003; Cleared = 0x00800000 }
        @{ Override = 75; Cleared = 72 }
        @{ Override = 8267; Cleared = 8264 }
    ) {
        $pc = New-OverridePc $Override 3
        $r = Test-FpsRow 'windows:spectre_mitigations' $pc
        $r.Before | Should -Be 'will-fix'
        $r.Applied | Should -Be 'fixed'
        $r.Writes | Should -Be @("set $($script:memory) FeatureSettingsOverride=$Cleared (DWord)")
        $r.After | Should -Be 'already-right'
        Get-FpsTestValue $pc $script:memory 'FeatureSettingsOverrideMask' | Should -Be 3
        $r.Reverted | Should -Be 'skipped'
        $r.RevertWrites.Count | Should -Be 0
    }

    It 'leaves <Case> untouched' -ForEach @(
        @{ Case = 'value 8, which turns a mitigation on'; Override = 8; Mask = 3 }
        @{ Case = 'value 0x00800000, which turns a mitigation on'; Override = 0x00800000; Mask = 3 }
        @{ Case = 'value 72'; Override = 72; Mask = 3 }
        @{ Case = 'value 8264'; Override = 8264; Mask = 3 }
        @{ Case = 'value 0 (mitigations at their default)'; Override = 0; Mask = 3 }
        @{ Case = 'disable bits the mask does not select'; Override = 3; Mask = 0 }
        @{ Case = 'an override with no mask'; Override = 3; Mask = $null }
        @{ Case = 'a PC with neither value'; Override = $null; Mask = $null }
    ) {
        $pc = New-OverridePc $Override $Mask
        $r = Test-FpsRow 'windows:spectre_mitigations' $pc
        $r.Before | Should -Be 'already-right'
        $pc.Log.Count | Should -Be 0
        Get-FpsTestValue $pc $script:memory 'FeatureSettingsOverride' | Should -Be $Override
    }
}

Describe 'windows:exploit_protection (security residue guard)' {
    BeforeAll {
        # The system-wide switches as Get-ProcessMitigation -System returns them.
        function script:New-MitigationPc([hashtable]$Off = @{}) {
            $state = @{ DEP = 'NOTSET'; CFG = 'NOTSET'; BottomUp = 'NOTSET'; HighEntropy = 'NOTSET'; SEHOP = 'NOTSET'; TerminateOnError = 'NOTSET'; ForceRelocateImages = 'NOTSET' }
            foreach ($name in $Off.Keys) { $state[$name] = $Off[$name] }
            New-FpsTestPc -State $state -Commands @{
                'Get-ProcessMitigation' = {
                    $s = $FpsPc.State
                    [pscustomobject]@{
                        DEP   = [pscustomobject]@{ Enable = $s.DEP }
                        CFG   = [pscustomobject]@{ Enable = $s.CFG }
                        ASLR  = [pscustomobject]@{ BottomUp = $s.BottomUp; HighEntropy = $s.HighEntropy; ForceRelocateImages = $s.ForceRelocateImages }
                        SEHOP = [pscustomobject]@{ Enable = $s.SEHOP }
                        Heap  = [pscustomobject]@{ TerminateOnError = $s.TerminateOnError }
                    }
                }
                'Set-ProcessMitigation' = {
                    param($Enable, $Name)
                    if ($Name) { throw 'a per-program entry must never be touched' }
                    foreach ($item in @($Enable)) { $FpsPc.State[$item] = 'ON' }
                }
            }
        }
    }

    It 'turns on again exactly the system-wide switches that are off' {
        $pc = New-MitigationPc @{ CFG = 'OFF'; DEP = 'OFF'; TerminateOnError = 'OFF' }
        $r = Test-FpsRow 'windows:exploit_protection' $pc
        $r.Before | Should -Be 'will-fix'
        $r.Current | Should -Be '3'
        $r.Writes | Should -Be @('call Set-ProcessMitigation -System True -Enable DEP,CFG,TerminateOnError')
        $r.After | Should -Be 'already-right'
        $r.Reverted | Should -Be 'skipped'
    }

    It 'covers all six switches Windows ships on' {
        $pc = New-MitigationPc @{ DEP = 'OFF'; CFG = 'OFF'; BottomUp = 'OFF'; HighEntropy = 'OFF'; SEHOP = 'OFF'; TerminateOnError = 'OFF' }
        $r = Test-FpsRow 'windows:exploit_protection' $pc
        $r.Current | Should -Be '6'
        $r.Writes | Should -Be @('call Set-ProcessMitigation -System True -Enable DEP,CFG,BottomUp,HighEntropy,SEHOP,TerminateOnError')
        $r.After | Should -Be 'already-right'
    }

    It 'leaves <Case> alone' -ForEach @(
        @{ Case = 'a PC at the Windows defaults'; Off = @{} }
        @{ Case = 'switches set on by hand'; Off = @{ DEP = 'ON'; CFG = 'ON' } }
        @{ Case = 'mandatory relocation off, which is how Windows ships'; Off = @{ ForceRelocateImages = 'OFF' } }
    ) {
        $pc = New-MitigationPc $Off
        $r = Test-FpsRow 'windows:exploit_protection' $pc
        $r.Before | Should -Be 'already-right'
        $pc.Log.Count | Should -Be 0
    }

    It 'never names a program' {
        $pc = New-MitigationPc @{ SEHOP = 'OFF' }
        $r = Test-FpsRow 'windows:exploit_protection' $pc
        @($r.Writes | Where-Object { $_ -clike '*-Name*' }).Count | Should -Be 0
        $r.Writes | Should -Be @('call Set-ProcessMitigation -System True -Enable SEHOP')
    }
}

Describe 'windows:driver_verifier (guard)' {
    BeforeAll {
        $script:memory = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management'
        function script:New-VerifierPc([hashtable]$Values, [int]$ExitCode) {
            New-FpsTestPc -Registry @{ 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management' = $Values } -State @{ ExitCode = $ExitCode } -Tools @{ 'verifier.exe' = {
                    $key = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management'
                    if ($FpsPc.State.ExitCode -ne 1 -and $args[0] -ceq '/reset') { foreach ($name in 'VerifyDrivers', 'VerifyDriverLevel') { [void]$FpsPc.Registry[$key].Remove($name) } }
                    $global:LASTEXITCODE = $FpsPc.State.ExitCode
                }
            }
        }
    }

    It 'resets Driver Verifier and accepts exit code <ExitCode>' -ForEach @(@{ ExitCode = 0 }, @{ ExitCode = 2 }) {
        $pc = New-VerifierPc @{ VerifyDrivers = '*'; VerifyDriverLevel = 0x209bb; ClearPageFileAtShutdown = 0 } $ExitCode
        $r = Test-FpsRow 'windows:driver_verifier' $pc
        $r.Before | Should -Be 'will-fix'
        $r.Applied | Should -Be 'fixed'
        $r.Writes | Should -Be @('tool verifier.exe /reset')
        $r.After | Should -Be 'already-right'
        $r.Reverted | Should -Be 'skipped'
    }

    It 'fails the row when verifier reports an error' {
        $pc = New-VerifierPc @{ VerifyDrivers = 'nvlddmkm.sys' } 1
        $r = Test-FpsRow 'windows:driver_verifier' $pc
        $r.Applied | Should -Be 'failed'
        $r.After | Should -Be 'will-fix'
    }

    It 'leaves <Case> alone' -ForEach @(
        @{ Case = 'a PC without verifier settings'; Values = @{ ClearPageFileAtShutdown = 0 } }
        @{ Case = 'an empty driver list'; Values = @{ VerifyDrivers = '' } }
    ) {
        $pc = New-VerifierPc $Values 0
        $r = Test-FpsRow 'windows:driver_verifier' $pc
        $r.Before | Should -Be 'already-right'
        $pc.Log.Count | Should -Be 0
    }

    It 'names test signing and kernel debugging in its copy, and changes neither' {
        $data = (Get-FpsTestRow 'windows:driver_verifier' (New-VerifierPc @{} 0) $null).Row.Data
        $data.why.en | Should -Match 'Test signing and kernel debugging'
        $data.apply | Should -Not -Match 'bcdedit|testsigning|debug'
    }
}

Describe 'windows:scheduled_drive_optimization (guard)' {
    BeforeAll {
        # $Enabled: $true or $false for the task's own switch, $null for a PC without the task.
        function script:New-DefragPc($Enabled) {
            New-FpsTestPc -State @{ Enabled = $Enabled } -Commands @{
                'Get-ScheduledTask'    = {
                    param($TaskPath, $TaskName)
                    if ($TaskPath -cne '\Microsoft\Windows\Defrag\' -or $TaskName -cne 'ScheduledDefrag') { throw "unexpected task $TaskPath$TaskName" }
                    if ($null -ne $FpsPc.State.Enabled) { [pscustomobject]@{ TaskName = $TaskName; Settings = [pscustomobject]@{ Enabled = $FpsPc.State.Enabled } } }
                }
                'Enable-ScheduledTask' = { param($TaskPath, $TaskName) $FpsPc.State.Enabled = $true }
            }
        }
    }

    It 'turns a disabled task back on' {
        $r = Test-FpsRow 'windows:scheduled_drive_optimization' (New-DefragPc $false)
        $r.Before | Should -Be 'will-fix'
        $r.Applied | Should -Be 'fixed'
        $r.Writes | Should -Be @('call Enable-ScheduledTask -TaskPath \Microsoft\Windows\Defrag\ -TaskName ScheduledDefrag')
        $r.After | Should -Be 'already-right'
        $r.Reverted | Should -Be 'skipped'
        $r.RevertWrites.Count | Should -Be 0
    }

    It 'leaves an enabled task alone' {
        $pc = New-DefragPc $true
        $r = Test-FpsRow 'windows:scheduled_drive_optimization' $pc
        $r.Before | Should -Be 'already-right'
        $pc.Log.Count | Should -Be 0
    }

    It 'does not apply where the task does not exist' {
        $pc = New-DefragPc $null
        (Test-FpsRow 'windows:scheduled_drive_optimization' $pc).Before | Should -Be 'not-applicable'
        $pc.Log.Count | Should -Be 0
    }
}
