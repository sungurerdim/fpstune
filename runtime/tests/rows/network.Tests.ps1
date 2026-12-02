# Rows of tweaks/network. ASCII only. The helper and its use: RowTest.ps1.
BeforeAll {
    . (Join-Path $PSScriptRoot 'RowTest.ps1')

    function script:New-TeredoPc([string]$Type) {
        New-FpsTestPc -State @{ Type = $Type } -Commands @{
            'Get-NetTeredoConfiguration' = { [pscustomobject]@{ Type = $FpsPc.State.Type } }
            'Set-NetTeredoConfiguration' = { param($Type) $FpsPc.State.Type = $Type }
        }
    }
}

Describe 'network:teredo (guard)' {
    It 'turns a disabled Teredo back to the Windows default' {
        $r = Test-FpsRow 'network:teredo' (New-TeredoPc 'Disabled')
        $r.Before | Should -Be 'will-fix'
        $r.Writes | Should -Be @('call Set-NetTeredoConfiguration -Type Default')
        $r.After | Should -Be 'already-right'
        $r.Reverted | Should -Be 'skipped'
    }

    It 'leaves <Type> alone' -ForEach @(@{ Type = 'Default' }, @{ Type = 'Client' }) {
        $r = Test-FpsRow 'network:teredo' (New-TeredoPc $Type)
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
    }

    It 'does not apply where Teredo has no configuration' {
        $pc = New-FpsTestPc -Commands @{ 'Get-NetTeredoConfiguration' = { }; 'Set-NetTeredoConfiguration' = { } }
        (Test-FpsRow 'network:teredo' $pc).Before | Should -Be 'not-applicable'
    }
}

Describe 'network:wifi_adapter (guard, per adapter)' {
    BeforeAll {
        # $Nics: @{ Name; Id; Medium (9 = native 802.11); Admin (1 up, 2 down); Virtual }
        function script:New-WifiPc([hashtable[]]$Nics) {
            New-FpsTestPc -State @{ Nics = $Nics } -Commands @{
                'Get-NetAdapter'    = { $FpsPc.State.Nics | ForEach-Object { [pscustomobject]@{ Name = $_.Name; PnPDeviceID = $_.Id; NdisPhysicalMedium = $_.Medium; InterfaceAdminStatus = $_.Admin; Virtual = [bool]$_.Virtual; HardwareInterface = -not $_.Virtual } } }
                'Enable-NetAdapter' = { param($Name) @($FpsPc.State.Nics | Where-Object { $_.Name -ceq $Name })[0].Admin = 1 }
            }
        }
    }

    It 'turns a disabled Wi-Fi adapter on and leaves an enabled one alone' {
        $pc = New-WifiPc @(
            @{ Name = 'Wi-Fi'; Id = 'PCI\VEN_8086&DEV_2725\1'; Medium = 9; Admin = 2 }
            @{ Name = 'Wi-Fi 2'; Id = 'USB\VID_0BDA&PID_8812\2'; Medium = 9; Admin = 1 }
            @{ Name = 'Ethernet'; Id = 'PCI\VEN_10EC&DEV_8125\3'; Medium = 14; Admin = 2 })
        $r = @(Test-FpsRow 'network:wifi_adapter' $pc)
        $r.Count | Should -Be 2
        $r[0].Instance | Should -Be 'PCI\VEN_8086&DEV_2725\1'
        $r[0].Before | Should -Be 'will-fix'
        $r[0].Writes | Should -Be @('call Enable-NetAdapter -Name Wi-Fi -Confirm False')
        $r[0].After | Should -Be 'already-right'
        $r[0].Reverted | Should -Be 'skipped'
        $r[1].Before | Should -Be 'already-right'
        $r[1].Writes.Count | Should -Be 0
    }

    It 'does not apply without a hardware Wi-Fi adapter' {
        $pc = New-WifiPc @(
            @{ Name = 'Ethernet'; Id = 'PCI\VEN_10EC&DEV_8125\3'; Medium = 14; Admin = 1 }
            @{ Name = 'Wi-Fi Direct'; Id = 'ROOT\VWIFI\0'; Medium = 9; Admin = 2; Virtual = $true })
        (Test-FpsRow 'network:wifi_adapter' $pc).Before | Should -Be 'not-applicable'
    }
}

Describe 'network: TCP template guards' {
    BeforeAll {
        function script:New-TcpPc([string]$AutoTuning = 'Normal', [string]$Provider = 'CUBIC') {
            New-FpsTestPc -State @{ AutoTuning = $AutoTuning; Provider = $Provider } -Commands @{
                'Get-NetTCPSetting' = { param($SettingName) if ($SettingName -cne 'Internet') { throw "Unexpected template $SettingName" }; [pscustomobject]@{ AutoTuningLevelLocal = $FpsPc.State.AutoTuning; CongestionProvider = $FpsPc.State.Provider } }
            } -Tools @{ 'netsh.exe' = {
                    $line = $args -join ' '
                    if ($line -ceq 'interface tcp set global autotuninglevel=normal') { $FpsPc.State.AutoTuning = 'Normal' }
                    elseif ($line -ceq 'interface tcp set supplemental template=internet congestionprovider=cubic') { $FpsPc.State.Provider = 'CUBIC' }
                    else { $global:LASTEXITCODE = 1 }
                }
            }
        }
    }

    It 'tcp_auto_tuning: puts <Level> back to Normal' -ForEach @(@{ Level = 'Disabled' }, @{ Level = 'HighlyRestricted' }, @{ Level = 'Experimental' }) {
        $r = Test-FpsRow 'network:tcp_auto_tuning' (New-TcpPc -AutoTuning $Level)
        $r.Before | Should -Be 'will-fix'
        $r.Writes | Should -Be @('tool netsh.exe interface tcp set global autotuninglevel=normal')
        $r.After | Should -Be 'already-right'
        $r.Reverted | Should -Be 'skipped'
    }

    It 'tcp_auto_tuning: leaves Normal alone' {
        $r = Test-FpsRow 'network:tcp_auto_tuning' (New-TcpPc)
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
    }

    It 'tcp_auto_tuning: fails when netsh refuses' {
        $pc = New-TcpPc -AutoTuning 'Disabled'
        $pc.Tools['netsh.exe'] = { $global:LASTEXITCODE = 1 }
        (Test-FpsRow 'network:tcp_auto_tuning' $pc).Applied | Should -Be 'failed'
    }

    It 'congestion_provider: puts <Provider> back to CUBIC' -ForEach @(@{ Provider = 'BBR2' }, @{ Provider = 'CTCP' }, @{ Provider = 'NewReno' }) {
        $r = Test-FpsRow 'network:congestion_provider' (New-TcpPc -Provider $Provider)
        $r.Before | Should -Be 'will-fix'
        $r.Writes | Should -Be @('tool netsh.exe interface tcp set supplemental template=internet congestionprovider=cubic')
        $r.After | Should -Be 'already-right'
        $r.Reverted | Should -Be 'skipped'
    }

    It 'congestion_provider: leaves <Provider> alone' -ForEach @(@{ Provider = 'CUBIC' }, @{ Provider = 'Default' }) {
        $r = Test-FpsRow 'network:congestion_provider' (New-TcpPc -Provider $Provider)
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
    }
}

Describe 'network: global offload guards' {
    BeforeAll {
        function script:New-OffloadPc([string]$Rss = 'Enabled', [string]$Rsc = 'Enabled') {
            New-FpsTestPc -State @{ Rss = $Rss; Rsc = $Rsc } -Commands @{
                'Get-NetOffloadGlobalSetting' = { [pscustomobject]@{ ReceiveSideScaling = $FpsPc.State.Rss; ReceiveSegmentCoalescing = $FpsPc.State.Rsc } }
                'Set-NetOffloadGlobalSetting' = { param($ReceiveSideScaling, $ReceiveSegmentCoalescing) if ($ReceiveSideScaling) { $FpsPc.State.Rss = $ReceiveSideScaling }; if ($ReceiveSegmentCoalescing) { $FpsPc.State.Rsc = $ReceiveSegmentCoalescing } }
            }
        }
    }

    It 'receive_side_scaling: turns it back on and touches nothing else' {
        $pc = New-OffloadPc -Rss 'Disabled' -Rsc 'Disabled'
        $r = Test-FpsRow 'network:receive_side_scaling' $pc
        $r.Before | Should -Be 'will-fix'
        $r.Writes | Should -Be @('call Set-NetOffloadGlobalSetting -ReceiveSideScaling Enabled')
        $r.After | Should -Be 'already-right'
        $r.Reverted | Should -Be 'skipped'
        $pc.State.Rsc | Should -Be 'Disabled'
    }

    It 'receive_segment_coalescing: turns it back on and touches nothing else' {
        $pc = New-OffloadPc -Rss 'Disabled' -Rsc 'Disabled'
        $r = Test-FpsRow 'network:receive_segment_coalescing' $pc
        $r.Before | Should -Be 'will-fix'
        $r.Writes | Should -Be @('call Set-NetOffloadGlobalSetting -ReceiveSegmentCoalescing Enabled')
        $r.After | Should -Be 'already-right'
        $r.Reverted | Should -Be 'skipped'
        $pc.State.Rss | Should -Be 'Disabled'
    }

    It '<Row>: leaves an enabled setting alone' -ForEach @(@{ Row = 'receive_side_scaling' }, @{ Row = 'receive_segment_coalescing' }) {
        $r = Test-FpsRow "network:$Row" (New-OffloadPc)
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
    }
}

Describe 'network:tcp_ack_frequency (guard)' {
    BeforeAll {
        $script:ifaces = 'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces'
    }

    It 'removes the value from every interface that carries a changed one' {
        $pc = New-FpsTestPc -Registry @{
            "$script:ifaces\{11111111-1111-1111-1111-111111111111}" = @{ TcpAckFrequency = 1; DhcpDefaultGateway = '192.0.2.1' }
            "$script:ifaces\{22222222-2222-2222-2222-222222222222}" = @{ EnableDHCP = 1 }
            "$script:ifaces\{33333333-3333-3333-3333-333333333333}" = @{ TcpAckFrequency = 1 }
            "$script:ifaces\{44444444-4444-4444-4444-444444444444}" = @{ TcpAckFrequency = 2 }
        }
        $r = Test-FpsRow 'network:tcp_ack_frequency' $pc
        $r.Before | Should -Be 'will-fix'
        $r.Writes | Should -Be @(
            "remove $script:ifaces\{11111111-1111-1111-1111-111111111111} TcpAckFrequency",
            "remove $script:ifaces\{33333333-3333-3333-3333-333333333333} TcpAckFrequency")
        $r.After | Should -Be 'already-right'
        $r.Reverted | Should -Be 'skipped'
        Get-FpsTestValue $pc "$script:ifaces\{11111111-1111-1111-1111-111111111111}" 'DhcpDefaultGateway' | Should -Be '192.0.2.1'
        Get-FpsTestValue $pc "$script:ifaces\{44444444-4444-4444-4444-444444444444}" 'TcpAckFrequency' | Should -Be 2
    }

    It 'leaves interfaces without the value, or with the default written out, alone' {
        $pc = New-FpsTestPc -Registry @{
            "$script:ifaces\{22222222-2222-2222-2222-222222222222}" = @{ EnableDHCP = 1 }
            "$script:ifaces\{44444444-4444-4444-4444-444444444444}" = @{ TcpAckFrequency = 2 }
        }
        $r = Test-FpsRow 'network:tcp_ack_frequency' $pc
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
    }
}

Describe 'network:qos_bandwidth (guard)' {
    BeforeAll {
        $script:psched = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Psched'
        function script:New-QosPc([hashtable]$Registry, [bool]$Domain = $false) {
            New-FpsTestPc -Registry $Registry -State @{ Domain = $Domain } -Commands @{
                'Get-CimInstance' = { param($ClassName) if ($ClassName -cne 'Win32_ComputerSystem') { throw "Unexpected class $ClassName" }; [pscustomobject]@{ PartOfDomain = $FpsPc.State.Domain } }
            }
        }
    }

    It 'removes a limit of <Limit>' -ForEach @(@{ Limit = 0 }, @{ Limit = 20 }) {
        $r = Test-FpsRow 'network:qos_bandwidth' (New-QosPc @{ $script:psched = @{ NonBestEffortLimit = $Limit } })
        $r.Before | Should -Be 'will-fix'
        $r.Writes | Should -Be @("remove $script:psched NonBestEffortLimit")
        $r.After | Should -Be 'already-right'
        $r.Reverted | Should -Be 'skipped'
    }

    It 'leaves a PC with <Case> alone' -ForEach @(
        @{ Case = 'no policy key'; Registry = @{ 'HKLM:\SOFTWARE\Policies\Microsoft\Windows' = @{} } }
        @{ Case = 'a policy key without the limit'; Registry = @{ 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Psched' = @{ TimerResolution = 1 } } }
    ) {
        $r = Test-FpsRow 'network:qos_bandwidth' (New-QosPc $Registry)
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
    }

    It 'does not apply on a domain PC, where the policy belongs to the administrator' {
        $pc = New-QosPc @{ $script:psched = @{ NonBestEffortLimit = 0 } } -Domain $true
        $r = Test-FpsRow 'network:qos_bandwidth' $pc
        $r.Before | Should -Be 'not-applicable'
        $pc.Log.Count | Should -Be 0
    }
}

Describe 'network:ipv6_random_identifiers (guard)' {
    BeforeAll {
        function script:New-Ipv6Pc([string]$Randomize) {
            New-FpsTestPc -State @{ Randomize = $Randomize } -Commands @{
                'Get-NetIPv6Protocol' = { [pscustomobject]@{ RandomizeIdentifiers = $FpsPc.State.Randomize } }
                'Set-NetIPv6Protocol' = { param($RandomizeIdentifiers) $FpsPc.State.Randomize = $RandomizeIdentifiers }
            }
        }
    }

    It 'turns random identifiers back on' {
        $r = Test-FpsRow 'network:ipv6_random_identifiers' (New-Ipv6Pc 'Disabled')
        $r.Before | Should -Be 'will-fix'
        $r.Writes | Should -Be @('call Set-NetIPv6Protocol -RandomizeIdentifiers Enabled')
        $r.After | Should -Be 'already-right'
        $r.Reverted | Should -Be 'skipped'
    }

    It 'leaves enabled random identifiers alone' {
        $r = Test-FpsRow 'network:ipv6_random_identifiers' (New-Ipv6Pc 'Enabled')
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
    }
}
