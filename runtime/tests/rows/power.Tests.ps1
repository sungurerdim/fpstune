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
    $script:disk = '0012ee47-9041-4b5d-9b77-535fba8b1442'
    $script:auto = '8baa4a8a-14c6-4451-8e8b-14bdbd197537'

    # A PC for the plan rows of S1a to S1e. $Current $null: the plan holds no
    # value of its own, so Windows uses the default. $Default $null: a plan
    # Windows ships no default for. $Auto: the autonomous mode default (0 off,
    # 1 on), $null when the key is absent. $Disks: MediaType numbers.
    function script:New-PlanPc {
        param([string]$Scheme, [string]$Sub, [string]$Setting, $Current, $Default, $Auto, [int[]]$Disks = @())
        $power = 'HKLM:\SYSTEM\CurrentControlSet\Control\Power'
        $registry = @{ "$power\User\PowerSchemes" = @{ ActivePowerScheme = $Scheme } }
        if ($null -ne $Current) { $registry["$power\User\PowerSchemes\$Scheme\$Sub\$Setting"] = @{ ACSettingIndex = [int]$Current } }
        if ($null -ne $Default) { $registry["$power\PowerSettings\$Sub\$Setting\DefaultPowerSchemeValues\$Scheme"] = @{ ACSettingIndex = [int]$Default } }
        if ($null -ne $Auto) { $registry["$power\PowerSettings\$($script:sub)\$($script:auto)\DefaultPowerSchemeValues\$Scheme"] = @{ ACSettingIndex = [int]$Auto } }
        New-FpsTestPc -Registry $registry -State @{ Disks = $Disks } -Commands @{
            'Get-CimInstance' = { param($Namespace, $ClassName) foreach ($m in $FpsPc.State.Disks) { [pscustomobject]@{ MediaType = 'word'; CimInstanceProperties = @{ MediaType = [pscustomobject]@{ Value = [uint16]$m } } } } }
        } -Tools @{ 'powercfg.exe' = {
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

# ---- plan rows of S1a to S1e ----

# Guards at the default of the active plan. Auto: the autonomous mode the row
# needs (0: Windows steers the clock speed itself), $null when it needs none.
Describe 'power:<Name> (plan guard)' -ForEach @(
    @{ Name = 'cpu_decrease_threshold'; Sub = 'cpu'; Setting = '12a0ab44-fe28-4fa9-b3bd-4b64f44960a6'; Wrong = 5; Default = 20; Auto = 0 }
    @{ Name = 'cpu_decrease_policy'; Sub = 'cpu'; Setting = '40fbefc7-2e9d-4d25-a185-0cfd8574bac6'; Wrong = 2; Default = 0; Auto = 0 }
    @{ Name = 'cpu_min_state'; Sub = 'cpu'; Setting = '893dee8e-2bef-41e0-89c6-b55d0929964c'; Wrong = 100; Default = 5; Auto = $null }
    @{ Name = 'cpu_max_state'; Sub = 'cpu'; Setting = 'bc5038f7-23e0-4960-96da-33abaf5935ec'; Wrong = 99; Default = 100; Auto = $null }
    @{ Name = 'cpu_idle_states'; Sub = 'cpu'; Setting = '5d76a2ca-e8c0-402f-a133-2158492d58ad'; Wrong = 1; Default = 0; Auto = $null }
    @{ Name = 'cpu_increase_time'; Sub = 'cpu'; Setting = '984cf492-3bed-4488-a8f9-4286c97bf5aa'; Wrong = 5; Default = 1; Auto = 0 }
    @{ Name = 'cpu_max_frequency'; Sub = 'cpu'; Setting = '75b0ae3f-bce0-45a7-8c89-c9611c25e100'; Wrong = 3000; Default = 0; Auto = $null }
    @{ Name = 'cpu_idle_state_max'; Sub = 'cpu'; Setting = '9943e905-9a30-4ec1-9b99-44dd3b76f7a2'; Wrong = 1; Default = 0; Auto = $null }
    @{ Name = 'cpu_throttle_states'; Sub = 'cpu'; Setting = '3b04d4fd-1cc7-4f23-ab1c-d1337819c4bb'; Wrong = 0; Default = 2; Auto = $null }
    @{ Name = 'cpu_duty_cycling'; Sub = 'cpu'; Setting = '4e4450b3-6179-4e91-b8f1-5bb9938f81a1'; Wrong = 1; Default = 0; Auto = $null }
    @{ Name = 'thermal_cooling'; Sub = 'cpu'; Setting = '94d3a615-a899-4ac5-ae2b-e4d8f634367f'; Wrong = 0; Default = 1; Auto = $null }
    @{ Name = 'hetero_policy'; Sub = 'cpu'; Setting = '7f2f5cfa-f10c-4823-b5e1-e93ae85f46b5'; Wrong = 0; Default = 4; Auto = $null }
    @{ Name = 'scheduling_policy'; Sub = 'cpu'; Setting = '93b8b6dc-0698-4d1c-9ee4-0644e900c85d'; Wrong = 1; Default = 5; Auto = $null }
    @{ Name = 'short_scheduling_policy'; Sub = 'cpu'; Setting = 'bae08b81-2d5e-4688-ad6a-13243356654b'; Wrong = 3; Default = 5; Auto = $null }
    @{ Name = 'nvme_idle_timeout'; Sub = 'disk'; Setting = 'd639518a-e56d-4345-8af2-b9f32fb26109'; Wrong = 0; Default = 200; Auto = $null }
    @{ Name = 'nvme_latency_tolerance'; Sub = 'disk'; Setting = 'fc95af4d-40e7-4b6d-835a-56d131dbc80e'; Wrong = 0; Default = 15; Auto = $null }
    @{ Name = 'idle_demote_threshold'; Sub = 'cpu'; Setting = '4b92d758-5a24-4851-a470-815d78aee119'; Wrong = 100; Default = 40; Auto = $null }
    @{ Name = 'idle_promote_threshold'; Sub = 'cpu'; Setting = '7b224883-b3cc-4d79-819f-8374152cbe7c'; Wrong = 100; Default = 60; Auto = $null }
) {
    BeforeAll { $subGuid = if ($Sub -ceq 'disk') { $script:disk } else { $script:sub } }

    It 'puts the active plan (High performance) back to the value Windows ships for it' {
        $pc = New-PlanPc -Scheme $script:highPerf -Sub $subGuid -Setting $Setting -Current $Wrong -Default $Default -Auto $Auto
        $r = Test-FpsRow "power:$Name" $pc
        $r.Before | Should -Be 'will-fix'
        $r.Target | Should -Be ([string]$Default)
        $r.Writes | Should -Be @(
            "tool powercfg.exe /setacvalueindex $($script:highPerf) $subGuid $Setting $Default",
            "tool powercfg.exe /setactive $($script:highPerf)")
        $r.After | Should -Be 'already-right'
        $r.Reverted | Should -Be 'skipped'
        $r.RevertWrites.Count | Should -Be 0
    }

    It 'is already right when the plan holds no value of its own' {
        $pc = New-PlanPc -Scheme $script:balanced -Sub $subGuid -Setting $Setting -Current $null -Default $Default -Auto $Auto
        $r = Test-FpsRow "power:$Name" $pc
        $r.Before | Should -Be 'already-right'
        $pc.Log.Count | Should -Be 0
    }

    It 'does not apply to a plan Windows ships no default for' {
        $pc = New-PlanPc -Scheme 'aaaaaaaa-1111-2222-3333-444444444444' -Sub $subGuid -Setting $Setting -Current $Wrong -Default $null -Auto $Auto
        $r = Test-FpsRow "power:$Name" $pc
        $r.Before | Should -Be 'not-applicable'
        $pc.Log.Count | Should -Be 0
    }

    It 'does not apply where the CPU picks its own clock speed' -Skip:($null -eq $Auto) {
        foreach ($mode in 1, $null) {
            $pc = New-PlanPc -Scheme $script:balanced -Sub $subGuid -Setting $Setting -Current $Wrong -Default $Default -Auto $mode
            (Test-FpsRow "power:$Name" $pc).Before | Should -Be 'not-applicable'
        }
    }
}

# Tweaks with a fixed target. Kind min: never above N, a lower value stays.
# Kind max: never below N. Kept: a value already on the fast side of N.
Describe 'power:<Name> (plan tweak)' -ForEach @(
    @{ Name = 'cpu_increase_threshold'; Sub = 'cpu'; Setting = '06cadf0e-64ed-448a-8927-ce7bf90eb35d'; Kind = 'min'; N = 15; Default = 60; Kept = 10; Auto = 0 }
    @{ Name = 'cpu_increase_policy'; Sub = 'cpu'; Setting = '465e1f50-b610-473a-ab58-00d1077dc418'; Kind = 'value'; N = 2; Default = 0; Kept = 2; Auto = 0 }
    @{ Name = 'cpu_epp'; Sub = 'cpu'; Setting = '36687f9e-e3a5-4dbf-b1dc-15eb381c6863'; Kind = 'min'; N = 25; Default = 33; Kept = 0; Auto = 1 }
    @{ Name = 'cpu_perf_check_interval'; Sub = 'cpu'; Setting = '4d2b0152-7d5c-498b-88e2-34345392a2c5'; Kind = 'min'; N = 15; Default = 30; Kept = 10; Auto = $null }
    @{ Name = 'cpu_decrease_time'; Sub = 'cpu'; Setting = 'd8edeb9b-95cf-4f95-a73c-b061973693c8'; Kind = 'max'; N = 3; Default = 1; Kept = 8; Auto = 0 }
    @{ Name = 'cpu_latency_hint_unpark'; Sub = 'cpu'; Setting = '616cdaa5-695e-4545-97ad-97dc2d1bdd88'; Kind = 'value'; N = 100; Default = 50; Kept = 100; Auto = $null }
    @{ Name = 'cpu_latency_hint_perf'; Sub = 'cpu'; Setting = '619b7505-003b-4e82-b7a6-4dd29c300971'; Kind = 'value'; N = 100; Default = 99; Kept = 100; Auto = $null }
    @{ Name = 'cpu_parking_increase_policy'; Sub = 'cpu'; Setting = 'c7be0679-2817-4d69-9d02-519a537ed0c6'; Kind = 'value'; N = 2; Default = 0; Kept = 2; Auto = $null }
    @{ Name = 'cpu_parking_increase_time'; Sub = 'cpu'; Setting = '2ddd5a84-5a71-437e-912a-db0b8c788732'; Kind = 'min'; N = 1; Default = 3; Kept = 0; Auto = $null }
    @{ Name = 'disk_timeout'; Sub = 'disk'; Setting = '6738e2c4-e8a5-4a42-b16a-e040e769756e'; Kind = 'value'; N = 0; Default = 1200; Kept = 0; Auto = $null }
) {
    BeforeAll { $subGuid = if ($Sub -ceq 'disk') { $script:disk } else { $script:sub } }

    It 'sets the active plan (High performance) and takes it back to the plan default' {
        $pc = New-PlanPc -Scheme $script:highPerf -Sub $subGuid -Setting $Setting -Current $null -Default $Default -Auto $Auto -Disks 3, 4
        $r = Test-FpsRow "power:$Name" $pc
        $r.Before | Should -Be 'will-fix'
        $r.Current | Should -Be ([string]$Default)
        $r.Target | Should -Be ([string]$N)
        $r.Writes | Should -Be @(
            "tool powercfg.exe /setacvalueindex $($script:highPerf) $subGuid $Setting $N",
            "tool powercfg.exe /setactive $($script:highPerf)")
        $r.After | Should -Be 'already-right'
        $r.Reverted | Should -Be 'reverted'
        $r.RevertWrites | Should -Be @(
            "tool powercfg.exe /setacvalueindex $($script:highPerf) $subGuid $Setting $Default",
            "tool powercfg.exe /setactive $($script:highPerf)")
        $r.Final | Should -Be 'will-fix'
    }

    It 'leaves a plan alone that is already on the fast side' {
        $pc = New-PlanPc -Scheme $script:balanced -Sub $subGuid -Setting $Setting -Current $Kept -Default $Default -Auto $Auto -Disks 3
        $r = Test-FpsRow "power:$Name" $pc
        $r.Before | Should -Be 'already-right'
        $r.Target | Should -Be ([string]$Kept)
        $r.Writes.Count | Should -Be 0
    }

    It 'does not apply to a plan Windows ships no default for' {
        $pc = New-PlanPc -Scheme 'aaaaaaaa-1111-2222-3333-444444444444' -Sub $subGuid -Setting $Setting -Current $Default -Default $null -Auto $Auto -Disks 3
        $r = Test-FpsRow "power:$Name" $pc
        $r.Before | Should -Be 'not-applicable'
        $pc.Log.Count | Should -Be 0
    }

    It 'does not apply under the other autonomous mode' -Skip:($null -eq $Auto) {
        foreach ($mode in (1 - $Auto), $null) {
            $pc = New-PlanPc -Scheme $script:balanced -Sub $subGuid -Setting $Setting -Current $null -Default $Default -Auto $mode
            (Test-FpsRow "power:$Name" $pc).Before | Should -Be 'not-applicable'
        }
    }

    It 'fails the row when powercfg exits with an error' {
        $pc = New-PlanPc -Scheme $script:balanced -Sub $subGuid -Setting $Setting -Current $null -Default $Default -Auto $Auto -Disks 3
        $pc.Tools['powercfg.exe'] = { $global:LASTEXITCODE = 1 }
        $r = Test-FpsRow "power:$Name" $pc
        $r.Applied | Should -Be 'failed'
        $r.ApplyReason | Should -Be 'apply-error'
    }
}

Describe 'power:disk_timeout' {
    It 'does not apply to a PC with no hard disk' {
        $pc = New-PlanPc -Scheme $script:balanced -Sub $script:disk -Setting '6738e2c4-e8a5-4a42-b16a-e040e769756e' -Current $null -Default 1200 -Auto $null -Disks 4, 4
        $r = Test-FpsRow 'power:disk_timeout' $pc
        $r.Before | Should -Be 'not-applicable'
        $pc.Log.Count | Should -Be 0
    }
}

Describe 'power:hibernation' {
    BeforeAll {
        # $Enabled $null: the value is absent. powercfg /hibernate off|on writes HibernateEnabled.
        function script:New-HibernatePc($Enabled, [bool]$Battery) {
            $values = @{}
            if ($null -ne $Enabled) { $values['HibernateEnabled'] = [int]$Enabled }
            New-FpsTestPc -Registry @{ 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' = $values } -State @{ Battery = $Battery } -Commands @{
                'Get-CimInstance' = { param($ClassName) if ($FpsPc.State.Battery) { [pscustomobject]@{ BatteryStatus = 2 } } }
            } -Tools @{ 'powercfg.exe' = {
                    if ($args[0] -ceq '/hibernate') {
                        $on = 0
                        if ($args[1] -ceq 'on') { $on = 1 }
                        Set-FpsTestValue $FpsPc 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' 'HibernateEnabled' $on
                    }
                }
            }
        }
    }

    It 'turns hibernation off on a desktop and back on (value <Enabled>)' -ForEach @(@{ Enabled = 1 }, @{ Enabled = $null }) {
        $r = Test-FpsRow 'power:hibernation' (New-HibernatePc $Enabled $false)
        $r.Before | Should -Be 'will-fix'
        $r.Target | Should -Be '0'
        $r.Writes | Should -Be @('tool powercfg.exe /hibernate off')
        $r.After | Should -Be 'already-right'
        $r.Reverted | Should -Be 'reverted'
        $r.RevertWrites | Should -Be @('tool powercfg.exe /hibernate on')
        $r.Final | Should -Be 'will-fix'
    }

    It 'leaves a PC with hibernation off alone' {
        $r = Test-FpsRow 'power:hibernation' (New-HibernatePc 0 $false)
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
    }

    It 'does not apply to a PC with a battery' {
        $pc = New-HibernatePc 1 $true
        $r = Test-FpsRow 'power:hibernation' $pc
        $r.Before | Should -Be 'not-applicable'
        $pc.Log.Count | Should -Be 0
    }

    It 'fails the row when powercfg exits with an error' {
        $pc = New-HibernatePc 1 $false
        $pc.Tools['powercfg.exe'] = { $global:LASTEXITCODE = 1 }
        $r = Test-FpsRow 'power:hibernation' $pc
        $r.Applied | Should -Be 'failed'
        $r.ApplyReason | Should -Be 'apply-error'
    }
}

Describe 'A power row that costs heat is never in the first Enter' {
    # Product goal 4: heat is a performance cost. A row whose own risk note says the PC
    # runs warmer is offered apart (advanced), never applied by the first Enter.
    It '<Name> is advanced' -ForEach @(
        Get-ChildItem -Path (Join-Path $PSScriptRoot '..\..\..\tweaks\power') -Filter *.json | ForEach-Object {
            $d = Get-Content -LiteralPath $_.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($d.PSObject.Properties['riskNote'] -and [string]$d.riskNote.en -cmatch 'warmer|heat') { @{ Name = $_.BaseName; Risk = [string]$d.risk } }
        }
    ) {
        $Risk | Should -BeExactly 'advanced'
    }
}
