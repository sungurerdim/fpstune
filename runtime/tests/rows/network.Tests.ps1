# Rows of tweaks/network. ASCII only. The helper and its use: RowTest.ps1.
BeforeAll {
    . (Join-Path $PSScriptRoot 'RowTest.ps1')

    # One class of root\StandardCimv2 as Get-CimInstance returns it: numbers, never words.
    # $FpsPc.State.Cim: @{ '<class>' = @(<hashtable of properties>, ...) }.
    $script:cim = {
        param($Namespace, $ClassName)
        if ($Namespace -cne 'root\StandardCimv2') { throw "Unexpected namespace $Namespace" }
        if (-not $FpsPc.State.Cim.ContainsKey($ClassName)) { throw "Unexpected class $ClassName" }
        foreach ($item in @($FpsPc.State.Cim[$ClassName])) { [pscustomobject]$item }
    }

    # $Type: MSFT_NetTeredoConfiguration.Type (0 default, 2 client, 4 disabled); $null: no configuration.
    function script:New-TeredoPc($Type) {
        $items = @()
        if ($null -ne $Type) { $items = @(@{ Type = [uint32]$Type }) }
        New-FpsTestPc -State @{ Cim = @{ MSFT_NetTeredoConfiguration = $items } } -Commands @{
            'Get-CimInstance'            = $script:cim
            'Set-NetTeredoConfiguration' = { param($Type) if ($Type -cne 'Default') { throw "Unexpected type $Type" }; $FpsPc.State.Cim.MSFT_NetTeredoConfiguration[0].Type = [uint32]0 }
        }
    }
}

Describe 'network:teredo (guard)' {
    It 'turns a disabled Teredo back to the Windows default' {
        $r = Test-FpsRow 'network:teredo' (New-TeredoPc 4)
        $r.Before | Should -Be 'will-fix'
        $r.Writes | Should -Be @('call Set-NetTeredoConfiguration -Type Default')
        $r.After | Should -Be 'already-right'
        $r.Reverted | Should -Be 'skipped'
    }

    It 'leaves <Type> alone' -ForEach @(@{ Type = 0 }, @{ Type = 2 }, @{ Type = 6 }) {
        $r = Test-FpsRow 'network:teredo' (New-TeredoPc $Type)
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
    }

    It 'does not apply where Teredo has no configuration' {
        (Test-FpsRow 'network:teredo' (New-TeredoPc $null)).Before | Should -Be 'not-applicable'
    }
}

Describe 'network:wifi_adapter (guard, per adapter)' {
    BeforeAll {
        # $Nics: @{ Name; Id; Medium (9 = native 802.11); Admin (1 up, 2 down); Virtual }
        function script:New-WifiPc([hashtable[]]$Nics) {
            New-FpsTestPc -State @{ Nics = $Nics } -Commands @{
                'Get-NetAdapter'    = { $FpsPc.State.Nics | ForEach-Object { [pscustomobject]@{ Name = $_.Name; PnPDeviceID = $_.Id; NdisPhysicalMedium = $_.Medium; InterfaceAdminStatus = $_.Admin; InterfaceOperationalStatus = $_.Oper; Virtual = [bool]$_.Virtual; HardwareInterface = -not $_.Virtual } } }
                # -Name is a wildcard pattern, as on Windows.
                'Enable-NetAdapter' = { param($Name) foreach ($nic in @($FpsPc.State.Nics | Where-Object { $_.Name -clike $Name })) { $nic.Admin = 1 } }
            }
        }
    }

    It 'leaves out adapters that are not present, which can share one device id' {
        # Seen on a real PC: three Wi-Fi entries, all not present (operational
        # status 6), with the same PnPDeviceID.
        $pc = New-WifiPc @(
            @{ Name = 'Wi-Fi'; Id = 'PCI\VEN_10EC&DEV_8922\1'; Medium = 9; Admin = 1; Oper = 6 }
            @{ Name = 'Wi-Fi 2'; Id = 'PCI\VEN_10EC&DEV_8922\1'; Medium = 9; Admin = 1; Oper = 6 }
        )
        (Test-FpsRow 'network:wifi_adapter' $pc).Before | Should -Be 'not-applicable'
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

    It 'turns on the adapter named <Name> and no other' -ForEach @(@{ Name = 'Wi-Fi [5 GHz]' }, @{ Name = 'Wi-Fi*' }) {
        $pc = New-WifiPc @(
            @{ Name = $Name; Id = 'PCI\VEN_8086&DEV_2725\1'; Medium = 9; Admin = 2 }
            @{ Name = 'Wi-Fi 2'; Id = 'ROOT\VWIFI\0'; Medium = 9; Admin = 2; Virtual = $true })
        $r = Test-FpsRow 'network:wifi_adapter' $pc
        $r.Writes | Should -Be @("call Enable-NetAdapter -Name $([WildcardPattern]::Escape($Name)) -Confirm False")
        $r.After | Should -Be 'already-right'
        $pc.State.Nics[1].Admin | Should -Be 2
    }

    It 'is unreadable, never right, when the adapter is gone before the reading' {
        $pc = New-WifiPc @(@{ Name = 'Wi-Fi'; Id = 'USB\VID_0BDA&PID_8812\2'; Medium = 9; Admin = 1 })
        $pc.State.Calls = 0
        $pc.Commands['Get-NetAdapter'] = {
            $FpsPc.State.Calls++
            if ($FpsPc.State.Calls -eq 1) { [pscustomobject]@{ Name = 'Wi-Fi'; PnPDeviceID = 'USB\VID_0BDA&PID_8812\2'; NdisPhysicalMedium = 9; InterfaceAdminStatus = 1; Virtual = $false; HardwareInterface = $true } }
        }
        $r = Test-FpsRow 'network:wifi_adapter' $pc
        $r.Before | Should -Be 'unreadable'
        $r.Writes.Count | Should -Be 0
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
        # $AutoTuning: MSFT_NetTCPSetting.AutoTuningLevelLocal of the Internet template
        # (0 disabled, 1 highly restricted, 2 restricted, 3 normal, 4 experimental).
        # $Templates: the template names the class returns.
        function script:New-TcpPc([int]$AutoTuning = 3, [string]$Provider = 'CUBIC', [string[]]$Templates = @('Datacenter', 'Internet')) {
            $items = @($Templates | ForEach-Object { @{ SettingName = $_; AutoTuningLevelLocal = [byte]0 } })
            foreach ($item in $items) { if ($item.SettingName -ceq 'Internet') { $item.AutoTuningLevelLocal = [byte]$AutoTuning } }
            New-FpsTestPc -State @{ Cim = @{ MSFT_NetTCPSetting = $items }; Provider = $Provider } -Commands @{
                'Get-CimInstance'   = $script:cim
                'Get-NetTCPSetting' = { param($SettingName) if ($SettingName -cne 'Internet') { throw "Unexpected template $SettingName" }; [pscustomobject]@{ AutoTuningLevelLocal = 'word'; CongestionProvider = $FpsPc.State.Provider } }
            } -Tools @{ 'netsh.exe' = {
                    $line = $args -join ' '
                    if ($line -ceq 'interface tcp set global autotuninglevel=normal') { foreach ($item in $FpsPc.State.Cim.MSFT_NetTCPSetting) { if ($item.SettingName -ceq 'Internet') { $item.AutoTuningLevelLocal = [byte]3 } } }
                    elseif ($line -ceq 'interface tcp set supplemental template=internet congestionprovider=cubic') { $FpsPc.State.Provider = 'CUBIC' }
                    else { $global:LASTEXITCODE = 1 }
                }
            }
        }
    }

    It 'tcp_auto_tuning: puts level <Level> back to normal' -ForEach @(@{ Level = 0 }, @{ Level = 1 }, @{ Level = 2 }, @{ Level = 4 }) {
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

    It 'tcp_auto_tuning: is unreadable without the Internet template' {
        (Test-FpsRow 'network:tcp_auto_tuning' (New-TcpPc -Templates @('Datacenter'))).Before | Should -Be 'unreadable'
    }

    It 'tcp_auto_tuning: fails when netsh refuses' {
        $pc = New-TcpPc -AutoTuning 0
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
        # MSFT_NetOffloadGlobalSetting: 0 disabled, 1 enabled. $Missing: the class returns nothing.
        function script:New-OffloadPc([int]$Rss = 1, [int]$Rsc = 1, [switch]$Missing) {
            $items = @(@{ ReceiveSideScaling = [byte]$Rss; ReceiveSegmentCoalescing = [byte]$Rsc })
            if ($Missing) { $items = @() }
            New-FpsTestPc -State @{ Cim = @{ MSFT_NetOffloadGlobalSetting = $items } } -Commands @{
                'Get-CimInstance'             = $script:cim
                'Set-NetOffloadGlobalSetting' = {
                    param($ReceiveSideScaling, $ReceiveSegmentCoalescing)
                    $now = $FpsPc.State.Cim.MSFT_NetOffloadGlobalSetting[0]
                    if ($ReceiveSideScaling -ceq 'Enabled') { $now.ReceiveSideScaling = [byte]1 }
                    if ($ReceiveSegmentCoalescing -ceq 'Enabled') { $now.ReceiveSegmentCoalescing = [byte]1 }
                }
            }
        }
    }

    It 'receive_side_scaling: turns it back on and touches nothing else' {
        $pc = New-OffloadPc -Rss 0 -Rsc 0
        $r = Test-FpsRow 'network:receive_side_scaling' $pc
        $r.Before | Should -Be 'will-fix'
        $r.Writes | Should -Be @('call Set-NetOffloadGlobalSetting -ReceiveSideScaling Enabled')
        $r.After | Should -Be 'already-right'
        $r.Reverted | Should -Be 'skipped'
        $pc.State.Cim.MSFT_NetOffloadGlobalSetting[0].ReceiveSegmentCoalescing | Should -Be 0
    }

    It 'receive_segment_coalescing: turns it back on and touches nothing else' {
        $pc = New-OffloadPc -Rss 0 -Rsc 0
        $r = Test-FpsRow 'network:receive_segment_coalescing' $pc
        $r.Before | Should -Be 'will-fix'
        $r.Writes | Should -Be @('call Set-NetOffloadGlobalSetting -ReceiveSegmentCoalescing Enabled')
        $r.After | Should -Be 'already-right'
        $r.Reverted | Should -Be 'skipped'
        $pc.State.Cim.MSFT_NetOffloadGlobalSetting[0].ReceiveSideScaling | Should -Be 0
    }

    It '<Row>: is unreadable when the class returns nothing' -ForEach @(@{ Row = 'receive_side_scaling' }, @{ Row = 'receive_segment_coalescing' }) {
        (Test-FpsRow "network:$Row" (New-OffloadPc -Missing)).Before | Should -Be 'unreadable'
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
        # MSFT_NetIPv6Protocol.RandomizeIdentifiers: 0 disabled, 1 enabled; $null: the class returns nothing.
        function script:New-Ipv6Pc($Randomize) {
            $items = @()
            if ($null -ne $Randomize) { $items = @(@{ RandomizeIdentifiers = [byte]$Randomize }) }
            New-FpsTestPc -State @{ Cim = @{ MSFT_NetIPv6Protocol = $items } } -Commands @{
                'Get-CimInstance'     = $script:cim
                'Set-NetIPv6Protocol' = { param($RandomizeIdentifiers) if ($RandomizeIdentifiers -ceq 'Enabled') { $FpsPc.State.Cim.MSFT_NetIPv6Protocol[0].RandomizeIdentifiers = [byte]1 } }
            }
        }
    }

    It 'turns random identifiers back on' {
        $r = Test-FpsRow 'network:ipv6_random_identifiers' (New-Ipv6Pc 0)
        $r.Before | Should -Be 'will-fix'
        $r.Writes | Should -Be @('call Set-NetIPv6Protocol -RandomizeIdentifiers Enabled')
        $r.After | Should -Be 'already-right'
        $r.Reverted | Should -Be 'skipped'
    }

    It 'leaves enabled random identifiers alone' {
        $r = Test-FpsRow 'network:ipv6_random_identifiers' (New-Ipv6Pc 1)
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
    }

    It 'is unreadable when the class returns nothing' {
        (Test-FpsRow 'network:ipv6_random_identifiers' (New-Ipv6Pc $null)).Before | Should -Be 'unreadable'
    }
}
