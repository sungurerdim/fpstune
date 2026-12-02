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
    @{ Name = 'edge_background_mode'; Policy = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge'; App = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\msedge.exe' }
    @{ Name = 'chrome_background_mode'; Policy = 'HKLM:\SOFTWARE\Policies\Google\Chrome'; App = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\chrome.exe' }
) {
    It 'writes the policy and removes it again' {
        $r = Test-FpsRow "background:$Name" (New-FpsTestPc -Registry @{ $App = @{} })
        $r.Before | Should -Be 'will-fix'
        $r.Writes | Should -Be @("new-key $Policy", "set $Policy BackgroundModeEnabled=0 (DWord)")
        $r.After | Should -Be 'already-right'
        $r.RevertWrites | Should -Be @("remove $Policy BackgroundModeEnabled")
        $r.Final | Should -Be 'will-fix'
    }

    It 'keeps the other values of a policy key that exists' {
        $pc = New-FpsTestPc -Registry @{ $App = @{}; $Policy = @{ BackgroundModeEnabled = 1; Other = 7 } }
        $r = Test-FpsRow "background:$Name" $pc
        $r.Writes | Should -Be @("set $Policy BackgroundModeEnabled=0 (DWord)")
        Get-FpsTestValue $pc $Policy 'Other' | Should -Be 7
    }

    It 'is already right when the policy says 0' {
        $r = Test-FpsRow "background:$Name" (New-FpsTestPc -Registry @{ $App = @{}; $Policy = @{ BackgroundModeEnabled = 0 } })
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
    }

    It 'does not apply when the browser is not installed' {
        (Test-FpsRow "background:$Name" (New-FpsTestPc)).Before | Should -Be 'not-applicable'
    }
}

Describe 'background:chrome_background_mode' {
    It 'finds a per-user install of Chrome' {
        $pc = New-FpsTestPc -Registry @{ 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\chrome.exe' = @{} }
        (Test-FpsRow 'background:chrome_background_mode' $pc).Before | Should -Be 'will-fix'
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
