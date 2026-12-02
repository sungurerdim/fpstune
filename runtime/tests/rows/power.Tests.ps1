# Rows of tweaks/power. ASCII only. The helper and its use: RowTest.ps1.
BeforeAll {
    . (Join-Path $PSScriptRoot 'RowTest.ps1')

    $script:throttle = 'HKLM:\SYSTEM\CurrentControlSet\Control\Power\PowerThrottling'
    $script:balanced = '381b4222-f694-41f0-9685-ff5bb260df2e'
    $script:highPerf = '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'
    $script:sub = '54533251-82be-4824-96c1-47b60b740d00'

    # A PC whose active plan is $Scheme: the plan holds $Current for $Setting,
    # Windows ships $Default for it (no default: a plan Windows does not know).
    function script:New-PowerPc([string]$Scheme, [string]$Setting, [int]$Current, $Default) {
        $user = 'HKLM:\SYSTEM\CurrentControlSet\Control\Power\User\PowerSchemes'
        $registry = @{ $user = @{ ActivePowerScheme = $Scheme }; "$user\$Scheme\$($script:sub)\$Setting" = @{ ACSettingIndex = $Current } }
        if ($null -ne $Default) {
            $registry["HKLM:\SYSTEM\CurrentControlSet\Control\Power\PowerSettings\$($script:sub)\$Setting\DefaultPowerSchemeValues\$Scheme"] = @{ ACSettingIndex = [int]$Default }
        }
        # powercfg /setacvalueindex <scheme> <sub> <setting> <value> writes the plan's own key.
        New-FpsTestPc -Registry $registry -Tools @{ 'powercfg.exe' = {
                if ($args[0] -ceq '/setacvalueindex') {
                    Set-FpsTestValue $FpsPc "HKLM:\SYSTEM\CurrentControlSet\Control\Power\User\PowerSchemes\$($args[1])\$($args[2])\$($args[3])" 'ACSettingIndex' ([int]$args[4])
                }
            }
        }
    }
}

Describe 'power:power_throttling' {
    It 'writes the value and takes it back' {
        $pc = New-FpsTestPc -Registry @{ 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' = @{} }
        $r = Test-FpsRow 'power:power_throttling' $pc
        $r.Before | Should -Be 'will-fix'
        $r.Target | Should -Be '1'
        $r.Applied | Should -Be 'fixed'
        $r.Writes | Should -Be @("new-key $($script:throttle)", "set $($script:throttle) PowerThrottlingOff=1 (DWord)")
        $r.After | Should -Be 'already-right'
        $r.Reverted | Should -Be 'reverted'
        $r.RevertWrites | Should -Be @("remove $($script:throttle) PowerThrottlingOff")
        $r.Final | Should -Be 'will-fix'
    }

    It 'leaves a PC that is already right alone' {
        $pc = New-FpsTestPc -Registry @{ $script:throttle = @{ PowerThrottlingOff = 1 } }
        $r = Test-FpsRow 'power:power_throttling' $pc
        $r.Before | Should -Be 'already-right'
        $r.Applied | Should -BeNullOrEmpty
        $r.Writes.Count | Should -Be 0
    }
}

Describe 'power:<Name> (guard, U19)' -ForEach @(
    @{ Name = 'cpu_boost'; Setting = 'be337238-0d82-4146-a960-4f3749d470c7'; Wrong = 0; BalancedDefault = 2; HighDefault = 2 }
    @{ Name = 'cpu_min_parking'; Setting = '0cc5b647-c1df-4637-891a-dec35c318583'; Wrong = 100; BalancedDefault = 10; HighDefault = 100 }
) {
    It 'puts the Balanced plan back to the value Windows ships for it' {
        $pc = New-PowerPc $script:balanced $Setting $Wrong $BalancedDefault
        $r = Test-FpsRow "power:$Name" $pc
        $r.Before | Should -Be 'will-fix'
        $r.Target | Should -Be ([string]$BalancedDefault)
        $r.Writes | Should -Be @(
            "tool powercfg.exe /setacvalueindex $($script:balanced) $($script:sub) $Setting $BalancedDefault",
            "tool powercfg.exe /setactive $($script:balanced)")
        $r.After | Should -Be 'already-right'
        $r.Reverted | Should -Be 'skipped'
        $r.RevertWrites.Count | Should -Be 0
    }

    It 'reads the default of the plan that is active (High performance)' {
        $pc = New-PowerPc $script:highPerf $Setting 37 $HighDefault
        $r = Test-FpsRow "power:$Name" $pc
        $r.Before | Should -Be 'will-fix'
        $r.Target | Should -Be ([string]$HighDefault)
        $r.Writes[0] | Should -Be "tool powercfg.exe /setacvalueindex $($script:highPerf) $($script:sub) $Setting $HighDefault"
    }

    It 'is already right when the plan holds its default' {
        $r = Test-FpsRow "power:$Name" (New-PowerPc $script:balanced $Setting $BalancedDefault $BalancedDefault)
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
    }

    It 'does not apply to a plan Windows ships no default for' {
        $pc = New-PowerPc 'aaaaaaaa-1111-2222-3333-444444444444' $Setting $Wrong $null
        $r = Test-FpsRow "power:$Name" $pc
        $r.Before | Should -Be 'not-applicable'
        $pc.Log.Count | Should -Be 0
    }

    It 'fails the row when powercfg exits with an error' {
        $pc = New-PowerPc $script:balanced $Setting $Wrong $BalancedDefault
        $pc.Tools['powercfg.exe'] = { $global:LASTEXITCODE = 1 }
        $r = Test-FpsRow "power:$Name" $pc
        $r.Applied | Should -Be 'failed'
        $r.ApplyReason | Should -Be 'apply-error'
    }
}
