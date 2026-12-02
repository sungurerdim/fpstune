# Rows of tweaks/background. ASCII only. The helper and its use: RowTest.ps1.
BeforeAll {
    . (Join-Path $PSScriptRoot 'RowTest.ps1')

    # Services. A row reads the numeric Start value of the service key (2 automatic,
    # 3 manual, 4 disabled); the fakes below write what the real cmdlets write.
    $script:services = 'HKLM:\SYSTEM\CurrentControlSet\Services'

    function script:New-ServicePc([string]$Service, [int]$Start) {
        New-FpsTestPc -Registry @{ "$($script:services)\$Service" = @{ Start = $Start } } -Commands @{
            'Set-Service' = { param($Name, $StartupType)
                $value = @{ Automatic = 2; Manual = 3; Disabled = 4 }[[string]$StartupType]
                Set-FpsTestValue $FpsPc "HKLM:\SYSTEM\CurrentControlSet\Services\$Name" 'Start' $value
            }
            'Start-Service' = { }
            'Stop-Service' = { }
        } -Tools @{ 'sc.exe' = {
                if ($args[0] -ceq 'config' -and $args[2] -ceq 'start=' -and $args[3] -ceq 'delayed-auto') {
                    Set-FpsTestValue $FpsPc "HKLM:\SYSTEM\CurrentControlSet\Services\$($args[1])" 'Start' 2
                    Set-FpsTestValue $FpsPc "HKLM:\SYSTEM\CurrentControlSet\Services\$($args[1])" 'DelayedAutostart' 1
                }
            }
        }
    }
}

Describe 'background:<Name>' -ForEach @(
    @{ Name = 'edge_background_mode'; Value = 'BackgroundModeEnabled'; Policy = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge'; App = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\msedge.exe' }
    @{ Name = 'chrome_background_mode'; Value = 'BackgroundModeEnabled'; Policy = 'HKLM:\SOFTWARE\Policies\Google\Chrome'; App = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\chrome.exe' }
    @{ Name = 'brave_background_mode'; Value = 'BackgroundModeEnabled'; Policy = 'HKLM:\SOFTWARE\Policies\BraveSoftware\Brave'; App = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\brave.exe' }
    @{ Name = 'edge_startup_boost'; Value = 'StartupBoostEnabled'; Policy = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge'; App = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\msedge.exe' }
) {
    It 'writes the policy and removes it again' {
        $r = Test-FpsRow "background:$Name" (New-FpsTestPc -Registry @{ $App = @{} })
        $r.Before | Should -Be 'will-fix'
        $r.Writes | Should -Be @("new-key $Policy", "set $Policy $Value=0 (DWord)")
        $r.After | Should -Be 'already-right'
        $r.RevertWrites | Should -Be @("remove $Policy $Value")
        $r.Final | Should -Be 'will-fix'
    }

    It 'keeps the other values of a policy key that exists' {
        $pc = New-FpsTestPc -Registry @{ $App = @{}; $Policy = @{ $Value = 1; Other = 7 } }
        $r = Test-FpsRow "background:$Name" $pc
        $r.Writes | Should -Be @("set $Policy $Value=0 (DWord)")
        Get-FpsTestValue $pc $Policy 'Other' | Should -Be 7
    }

    It 'is already right when the policy says 0' {
        $r = Test-FpsRow "background:$Name" (New-FpsTestPc -Registry @{ $App = @{}; $Policy = @{ $Value = 0 } })
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
    }

    It 'does not apply when the browser is not installed' {
        (Test-FpsRow "background:$Name" (New-FpsTestPc)).Before | Should -Be 'not-applicable'
    }
}

Describe 'background:<Name>' -ForEach @(@{ Name = 'chrome_background_mode'; Exe = 'chrome.exe' }, @{ Name = 'brave_background_mode'; Exe = 'brave.exe' }) {
    It 'finds a per-user install of the browser' {
        $pc = New-FpsTestPc -Registry @{ "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\$Exe" = @{} }
        (Test-FpsRow "background:$Name" $pc).Before | Should -Be 'will-fix'
    }
}

Describe 'background:background_apps (advanced, S6c)' {
    BeforeAll { $script:appPrivacy = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\AppPrivacy' }

    It 'writes the force-deny policy and removes it again' {
        $r = Test-FpsRow 'background:background_apps' (New-FpsTestPc)
        $r.Before | Should -Be 'will-fix'
        $r.Writes | Should -Be @("new-key $($script:appPrivacy)", "set $($script:appPrivacy) LetAppsRunInBackground=2 (DWord)")
        $r.After | Should -Be 'already-right'
        $r.RevertWrites | Should -Be @("remove $($script:appPrivacy) LetAppsRunInBackground")
        $r.Final | Should -Be 'will-fix'
    }

    It 'replaces policy value <Old> and keeps the other values of the key' -ForEach @(@{ Old = 0 }, @{ Old = 1 }) {
        $pc = New-FpsTestPc -Registry @{ $script:appPrivacy = @{ LetAppsRunInBackground = $Old; LetAppsAccessCamera = 1 } }
        $r = Test-FpsRow 'background:background_apps' $pc
        $r.Writes | Should -Be @("set $($script:appPrivacy) LetAppsRunInBackground=2 (DWord)")
        Get-FpsTestValue $pc $script:appPrivacy 'LetAppsAccessCamera' | Should -Be 1
    }

    It 'is already right when the policy says 2' {
        $r = Test-FpsRow 'background:background_apps' (New-FpsTestPc -Registry @{ $script:appPrivacy = @{ LetAppsRunInBackground = 2 } })
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
    }

    It 'is an advanced row with its cost written down' {
        $row = Get-Content -LiteralPath (Join-Path $script:FpsRowRepo 'tweaks/background/background_apps.json') -Raw | ConvertFrom-Json
        $row.risk | Should -Be 'advanced'
        $row.riskNote.tr | Should -Not -BeNullOrEmpty
    }
}

Describe 'background:startup_apps (manual, S6c)' {
    BeforeAll {
        $script:run = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
        $script:approved = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run'
        $script:run32 = 'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run'
    }

    It 'is a manual step when an app starts with Windows, and runs nothing' {
        $pc = New-FpsTestPc -Registry @{ $script:run = @{ Chat = 'chat.exe' } }
        $r = Test-FpsRow 'background:startup_apps' $pc
        $r.Before | Should -Be 'manual'
        $r.Applied | Should -BeNullOrEmpty
        $pc.Log.Count | Should -Be 0
    }

    It 'counts an app the user enabled again (even first byte)' {
        $pc = New-FpsTestPc -Registry @{ $script:run = @{ Chat = 'chat.exe' }; $script:approved = @{ Chat = [byte[]](2, 0, 0, 0) } }
        (Test-FpsRow 'background:startup_apps' $pc).Before | Should -Be 'manual'
    }

    It 'finds an app in the 32-bit machine list' {
        (Test-FpsRow 'background:startup_apps' (New-FpsTestPc -Registry @{ $script:run32 = @{ Updater = 'u.exe' } })).Before | Should -Be 'manual'
    }

    It 'is hidden when <Case>' -ForEach @(
        @{ Case = 'nothing starts with Windows'; Registry = @{} }
        @{ Case = 'the list is empty'; Registry = @{ 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' = @{} } }
        @{ Case = 'the only app is turned off (odd first byte)'; Registry = @{ 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' = @{ Chat = 'chat.exe' }; 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run' = @{ Chat = [byte[]](3, 0, 0, 0) } } }
        @{ Case = 'the only entry is Windows Security'; Registry = @{ 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Run' = @{ SecurityHealth = 'x.exe' } } }
    ) {
        (Test-FpsRow 'background:startup_apps' (New-FpsTestPc -Registry $Registry)).Before | Should -Be 'not-applicable'
    }

    It 'is hidden when another account approved the elevation' {
        $pc = New-FpsTestPc -Registry @{ $script:run = @{ Chat = 'chat.exe' } }
        (Test-FpsRow 'background:startup_apps' $pc -OtherUser).Before | Should -Be 'not-applicable'
    }
}

Describe 'background:mmcss (guard, S6a)' {
    It 'enables a disabled scheduler again' {
        $key = "$($script:services)\MMCSS"
        $r = Test-FpsRow 'background:mmcss' (New-ServicePc 'MMCSS' 4)
        $r.Before | Should -Be 'will-fix'
        $r.Writes | Should -Be @("set $key Start=2 (DWord)")
        $r.After | Should -Be 'already-right'
        $r.Reverted | Should -Be 'skipped'
    }

    It 'leaves start value <Start> alone' -ForEach @(@{ Start = 2 }, @{ Start = 3 }) {
        $r = Test-FpsRow 'background:mmcss' (New-ServicePc 'MMCSS' $Start)
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
    }

    It 'does not apply where the scheduler is absent' {
        (Test-FpsRow 'background:mmcss' (New-FpsTestPc)).Before | Should -Be 'not-applicable'
    }
}

Describe 'background:sysmain (guard, S6a)' {
    It 'puts start value <Start> back to automatic and starts the service' -ForEach @(@{ Start = 4 }, @{ Start = 3 }) {
        $pc = New-ServicePc 'SysMain' $Start
        $r = Test-FpsRow 'background:sysmain' $pc
        $r.Before | Should -Be 'will-fix'
        $r.Writes | Should -Be @('call Set-Service -Name SysMain -StartupType Automatic', 'call Start-Service -Name SysMain')
        Get-FpsTestValue $pc "$($script:services)\SysMain" 'Start' | Should -Be 2
        $r.After | Should -Be 'already-right'
        $r.Reverted | Should -Be 'skipped'
    }

    It 'leaves an automatic service alone' {
        $r = Test-FpsRow 'background:sysmain' (New-ServicePc 'SysMain' 2)
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
    }

    It 'does not apply where the service is absent' {
        (Test-FpsRow 'background:sysmain' (New-ServicePc 'Other' 2)).Before | Should -Be 'not-applicable'
    }
}

Describe 'background:diagtrack (S6a)' {
    It 'disables the service and takes it back to automatic' {
        $pc = New-ServicePc 'DiagTrack' 2
        $r = Test-FpsRow 'background:diagtrack' $pc
        $r.Before | Should -Be 'will-fix'
        $r.Target | Should -Be '4'
        $r.Writes | Should -Be @('call Set-Service -Name DiagTrack -StartupType Disabled', 'call Stop-Service -Name DiagTrack -Force True')
        $r.After | Should -Be 'already-right'
        $r.RevertWrites | Should -Be @('call Set-Service -Name DiagTrack -StartupType Automatic', 'call Start-Service -Name DiagTrack')
        Get-FpsTestValue $pc "$($script:services)\DiagTrack" 'Start' | Should -Be 2
        $r.Final | Should -Be 'will-fix'
    }

    It 'leaves a disabled service alone' {
        $r = Test-FpsRow 'background:diagtrack' (New-ServicePc 'DiagTrack' 4)
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
    }

    It 'does not apply where the service is absent' {
        (Test-FpsRow 'background:diagtrack' (New-ServicePc 'Other' 2)).Before | Should -Be 'not-applicable'
    }
}

Describe 'background:<Name> (guard, S6b)' -ForEach @(
    @{ Name = 'xbox_sign_in'; Service = 'XblAuthManager' }
    @{ Name = 'xbox_game_save'; Service = 'XblGameSave' }
    @{ Name = 'xbox_networking'; Service = 'XboxNetApiSvc' }
    @{ Name = 'xbox_accessories'; Service = 'XboxGipSvc' }
) {
    It 'puts a disabled service back to manual start' {
        $pc = New-ServicePc $Service 4
        $r = Test-FpsRow "background:$Name" $pc
        $r.Before | Should -Be 'will-fix'
        $r.Writes | Should -Be @("call Set-Service -Name $Service -StartupType Manual")
        Get-FpsTestValue $pc "$($script:services)\$Service" 'Start' | Should -Be 3
        $r.After | Should -Be 'already-right'
        $r.Reverted | Should -Be 'skipped'
    }

    It 'leaves start value <Start> alone' -ForEach @(@{ Start = 3 }, @{ Start = 2 }) {
        $r = Test-FpsRow "background:$Name" (New-ServicePc $Service $Start)
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
    }

    It 'does not apply where the service is absent' {
        (Test-FpsRow "background:$Name" (New-ServicePc 'Other' 4)).Before | Should -Be 'not-applicable'
    }
}

Describe 'background:search_indexing (advanced, S6b)' {
    It 'disables the service and takes it back to delayed automatic start' {
        $pc = New-ServicePc 'WSearch' 2
        $r = Test-FpsRow 'background:search_indexing' $pc
        $r.Before | Should -Be 'will-fix'
        $r.Writes | Should -Be @('call Set-Service -Name WSearch -StartupType Disabled', 'call Stop-Service -Name WSearch -Force True')
        $r.After | Should -Be 'already-right'
        $r.RevertWrites | Should -Be @('tool sc.exe config WSearch start= delayed-auto', 'call Start-Service -Name WSearch')
        Get-FpsTestValue $pc "$($script:services)\WSearch" 'Start' | Should -Be 2
        Get-FpsTestValue $pc "$($script:services)\WSearch" 'DelayedAutostart' | Should -Be 1
        $r.Final | Should -Be 'will-fix'
    }

    It 'leaves a disabled service alone' {
        $r = Test-FpsRow 'background:search_indexing' (New-ServicePc 'WSearch' 4)
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
    }

    It 'does not apply where the service is absent' {
        (Test-FpsRow 'background:search_indexing' (New-ServicePc 'Other' 2)).Before | Should -Be 'not-applicable'
    }

    It 'is an advanced row with its cost written down' {
        $row = Get-Content -LiteralPath (Join-Path $script:FpsRowRepo 'tweaks/background/search_indexing.json') -Raw | ConvertFrom-Json
        $row.risk | Should -Be 'advanced'
        $row.riskNote.en | Should -Not -BeNullOrEmpty
    }
}

Describe 'background:telemetry_tasks (S6b)' {
    BeforeAll {
        # $Tasks: task name -> state number of the ScheduledTask enum (1 disabled, 3 ready).
        function script:New-TaskPc([hashtable]$Tasks) {
            New-FpsTestPc -State @{ Tasks = $Tasks } -Commands @{
                'Get-ScheduledTask' = { param($TaskPath, $TaskName)
                    if ($FpsPc.State.Tasks.ContainsKey([string]$TaskName)) {
                        [pscustomobject]@{ TaskPath = $TaskPath; TaskName = $TaskName; State = $FpsPc.State.Tasks[[string]$TaskName] }
                    }
                }
                'Disable-ScheduledTask' = { param($TaskPath, $TaskName) $FpsPc.State.Tasks[[string]$TaskName] = 1 }
                'Enable-ScheduledTask' = { param($TaskPath, $TaskName) $FpsPc.State.Tasks[[string]$TaskName] = 3 }
            }
        }
        $script:ceip = '\Microsoft\Windows\Customer Experience Improvement Program\'
        $script:disk = '\Microsoft\Windows\DiskDiagnostic\'
        $script:collector = 'Microsoft-Windows-DiskDiagnosticDataCollector'
    }

    It 'turns both tasks off and on again' {
        $r = Test-FpsRow 'background:telemetry_tasks' (New-TaskPc @{ Consolidator = 3; $script:collector = 3 })
        $r.Before | Should -Be 'will-fix'
        $r.Writes | Should -Be @(
            "call Disable-ScheduledTask -TaskPath $($script:ceip) -TaskName Consolidator"
            "call Disable-ScheduledTask -TaskPath $($script:disk) -TaskName $($script:collector)"
        )
        $r.After | Should -Be 'already-right'
        $r.RevertWrites | Should -Be @(
            "call Enable-ScheduledTask -TaskPath $($script:ceip) -TaskName Consolidator"
            "call Enable-ScheduledTask -TaskPath $($script:disk) -TaskName $($script:collector)"
        )
        $r.Final | Should -Be 'will-fix'
    }

    It 'still has work when one task is left on' {
        (Test-FpsRow 'background:telemetry_tasks' (New-TaskPc @{ Consolidator = 1; $script:collector = 3 })).Before | Should -Be 'will-fix'
    }

    It 'leaves tasks that are off alone, and skips one this edition does not have' {
        $r = Test-FpsRow 'background:telemetry_tasks' (New-TaskPc @{ Consolidator = 1 })
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
    }

    It 'does not apply where neither task exists' {
        (Test-FpsRow 'background:telemetry_tasks' (New-TaskPc @{})).Before | Should -Be 'not-applicable'
    }
}
