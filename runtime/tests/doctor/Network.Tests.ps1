# Network (#131 D4): the targets from mocked system tables, the echo sample
# from the status number, and loss and jitter over the samples. No packet is
# sent outside the NeedsWindows block.
BeforeDiscovery {
    $script:onWindows = ($env:OS -ceq 'Windows_NT')
}

Describe 'Doctor network' {
    BeforeAll {
        if (-not (Get-Command Get-CimInstance -ErrorAction SilentlyContinue)) { function global:Get-CimInstance { param($ClassName, $Namespace, $Filter) } }
        . (Join-Path $PSScriptRoot '../../doctor/Sampler.ps1')
        . (Join-Path $PSScriptRoot '../../doctor/Network.ps1')

        function New-Echo([double[]]$Ms, [int]$Lost = 0) {
            @($Ms | ForEach-Object { [pscustomobject]@{ Ok = $true; Reason = ''; Status = 0; Ms = $_ } }) +
            @(1..[Math]::Max($Lost, 1) | Select-Object -First $Lost | ForEach-Object { [pscustomobject]@{ Ok = $true; Reason = ''; Status = 11010; Ms = 0 } })
        }
        $script:routes = @(
            [pscustomobject]@{ DestinationPrefix = '0.0.0.0/0'; NextHop = '10.0.0.1'; RouteMetric = 0; InterfaceIndex = 7 }
            [pscustomobject]@{ DestinationPrefix = '0.0.0.0/0'; NextHop = '192.168.1.1'; RouteMetric = 0; InterfaceIndex = 12 }
            [pscustomobject]@{ DestinationPrefix = '0.0.0.0/0'; NextHop = '0.0.0.0'; RouteMetric = 0; InterfaceIndex = 30 }
            [pscustomobject]@{ DestinationPrefix = '192.168.1.0/24'; NextHop = '0.0.0.0'; RouteMetric = 0; InterfaceIndex = 12 }
            [pscustomobject]@{ DestinationPrefix = '::/0'; NextHop = 'fe80::1'; RouteMetric = 0; InterfaceIndex = 12 }
        )
        $script:interfaces = @(
            [pscustomobject]@{ InterfaceIndex = 7; AddressFamily = 2; InterfaceMetric = 50 }
            [pscustomobject]@{ InterfaceIndex = 12; AddressFamily = 2; InterfaceMetric = 25 }
            [pscustomobject]@{ InterfaceIndex = 12; AddressFamily = 23; InterfaceMetric = 5 }
        )
        $script:dns = @(
            [pscustomobject]@{ InterfaceIndex = 7; AddressFamily = 2; ServerAddresses = @('10.0.0.53') }
            [pscustomobject]@{ InterfaceIndex = 12; AddressFamily = 23; ServerAddresses = @('2620:fe::fe') }
            [pscustomobject]@{ InterfaceIndex = 12; AddressFamily = 2; ServerAddresses = @('9.9.9.9', '9.9.9.11') }
        )
    }

    Context 'the targets' {
        It 'takes the default route with the lowest total metric and that interface''s first resolver' {
            $targets = Get-FpsDoctorNetworkTargets -Routes $script:routes -Interfaces $script:interfaces -DnsServers $script:dns
            $targets.Ok | Should -BeTrue
            $targets.Gateway | Should -BeExactly '192.168.1.1'
            $targets.Resolver | Should -BeExactly '9.9.9.9'
            $targets.InterfaceIndex | Should -Be 12
        }
        It 'uses the IPv6 route when there is no IPv4 one, and a resolver of the other family when it must' {
            $routes = @($script:routes | Where-Object { $_.DestinationPrefix -cne '0.0.0.0/0' })
            $targets = Get-FpsDoctorNetworkTargets -Routes $routes -Interfaces $script:interfaces -DnsServers $script:dns
            $targets.Gateway | Should -BeExactly 'fe80::1'
            $targets.Resolver | Should -BeExactly '2620:fe::fe'
            $only4 = @($script:dns | Where-Object { $_.AddressFamily -eq 2 })
            (Get-FpsDoctorNetworkTargets -Routes $routes -Interfaces $script:interfaces -DnsServers $only4).Resolver | Should -BeExactly '9.9.9.9'
        }
        It 'answers an empty resolver when the interface has none' {
            (Get-FpsDoctorNetworkTargets -Routes $script:routes -Interfaces $script:interfaces -DnsServers @()).Resolver | Should -BeExactly ''
        }
        It 'says no-default-route without one' {
            $targets = Get-FpsDoctorNetworkTargets -Routes @($script:routes[3]) -Interfaces $script:interfaces -DnsServers $script:dns
            $targets.Ok | Should -BeFalse
            $targets.Reason | Should -BeExactly 'no-default-route'
            (Get-FpsDoctorNetworkTargets -Routes $null -Interfaces $null -DnsServers $null).Reason | Should -BeExactly 'no-default-route'
        }
        It 'reads them from mocked CIM in the network namespace' {
            Mock Get-CimInstance {
                if ($ClassName -ceq 'MSFT_NetRoute') { return $script:routes }
                if ($ClassName -ceq 'MSFT_NetIPInterface') { return $script:interfaces }
                $script:dns
            }
            (Read-FpsDoctorNetworkTargets).Gateway | Should -BeExactly '192.168.1.1'
            Should -Invoke Get-CimInstance -Times 3 -Exactly -ParameterFilter { $Namespace -ceq 'root/StandardCimv2' }
        }
        It 'answers the reason when the route table cannot be read' {
            Mock Get-CimInstance { throw 'gone' }
            $targets = Read-FpsDoctorNetworkTargets
            $targets.Ok | Should -BeFalse
            $targets.Reason | Should -BeExactly 'cim-failed'
        }
    }

    Context 'the echo' {
        It 'keeps the status number and the time' {
            Mock Send-FpsDoctorPing { [pscustomobject]@{ Status = 0; Ms = 14 } }
            $sample = Read-FpsDoctorPingSample -Address '192.168.1.1'
            $sample.Ok | Should -BeTrue
            $sample.Status | Should -Be 0
            $sample.Ms | Should -Be 14
            Should -Invoke Send-FpsDoctorPing -Times 1 -ParameterFilter { $Address -ceq '192.168.1.1' -and $TimeoutMs -eq 1000 }
        }
        It 'keeps a timed-out echo as sent and not answered' {
            Mock Send-FpsDoctorPing { [pscustomobject]@{ Status = 11010; Ms = 0 } }
            $sample = Read-FpsDoctorPingSample -Address '192.168.1.1'
            $sample.Ok | Should -BeTrue
            $sample.Status | Should -Be 11010
        }
        It 'is not measured when the echo cannot be sent, or there is no address' {
            Mock Send-FpsDoctorPing { throw 'no network' }
            (Read-FpsDoctorPingSample -Address '192.168.1.1').Reason | Should -BeExactly 'ping-failed'
            (Read-FpsDoctorPingSample -Address '').Reason | Should -BeExactly 'no-address'
            Should -Invoke Send-FpsDoctorPing -Times 1
        }
    }

    Context 'the verdict' {
        It 'is ok on a steady line and keeps every echo' {
            $result = Get-FpsDoctorNetworkVerdict -Target 'gateway' -Address '192.168.1.1' -Samples (New-Echo (@(1, 2) * 30))
            $result.Signal | Should -BeExactly 'network_gateway'
            $result.Verdict | Should -BeExactly 'ok'
            $result.Samples.Count | Should -Be 60
            $result.Measured.Sent | Should -Be 60
            $result.Measured.Lost | Should -Be 0
            $result.Measured.JitterMs | Should -Be 1
            $result.Measured.Latency.Max | Should -Be 2
            $result.Measured.Address | Should -BeExactly '192.168.1.1'
            $result.Findings.Count | Should -Be 0
        }
        It 'reports loss from two lost echoes on, with the numbers' {
            $result = Get-FpsDoctorNetworkVerdict -Target 'resolver' -Address '9.9.9.9' -Samples (New-Echo (@(20) * 37) -Lost 3)
            $result.Verdict | Should -BeExactly 'loss'
            $result.Measured.Lost | Should -Be 3
            $result.Measured.LossPercent | Should -Be 7.5
            $result.Findings[0].Code | Should -BeExactly 'net_loss'
            $result.Findings[0].Subject | Should -BeExactly 'resolver'
        }
        It 'does not report one lost echo' {
            (Get-FpsDoctorNetworkVerdict -Target 'gateway' -Samples (New-Echo (@(1) * 59) -Lost 1)).Verdict | Should -BeExactly 'ok'
        }
        It 'reports jitter on the gateway, and never on the resolver' {
            $echoes = New-Echo (@(1, 30) * 20)
            $gateway = Get-FpsDoctorNetworkVerdict -Target 'gateway' -Samples $echoes
            $gateway.Verdict | Should -BeExactly 'jitter'
            $gateway.Measured.JitterMs | Should -Be 29
            $gateway.Findings[0].Code | Should -BeExactly 'net_jitter'
            (Get-FpsDoctorNetworkVerdict -Target 'resolver' -Samples $echoes).Verdict | Should -BeExactly 'ok'
        }
        It 'names both when a line loses and jitters' {
            $result = Get-FpsDoctorNetworkVerdict -Target 'gateway' -Samples (New-Echo (@(1, 30) * 20) -Lost 5)
            $result.Verdict | Should -BeExactly 'loss'
            @($result.Findings | ForEach-Object { $_.Code }) | Should -Be @('net_loss', 'net_jitter')
        }
        It 'does not call a target that never answers a dead line' {
            $result = Get-FpsDoctorNetworkVerdict -Target 'resolver' -Samples (New-Echo @() -Lost 60)
            $result.Verdict | Should -BeExactly 'unmeasured'
            $result.Reason | Should -BeExactly 'no-reply'
            $result.Measured.Sent | Should -Be 60
            $result.Findings.Count | Should -Be 0
        }
        It 'is unmeasured with <Reason>' -ForEach @(
            @{ Reason = 'too-few-samples'; Samples = @(1..9 | ForEach-Object { [pscustomobject]@{ Ok = $true; Reason = ''; Status = 0; Ms = 1 } }) }
            @{ Reason = 'ping-failed'; Samples = @(1..20 | ForEach-Object { [pscustomobject]@{ Ok = $false; Reason = 'ping-failed' } }) }
            @{ Reason = 'no-samples'; Samples = @() }
        ) {
            $result = Get-FpsDoctorNetworkVerdict -Target 'gateway' -Samples $Samples
            $result.Verdict | Should -BeExactly 'unmeasured'
            $result.Reason | Should -BeExactly $Reason
        }
        It 'leaves out echoes that could not be sent and judges the rest' {
            $samples = @(New-Echo (@(2) * 30)) + @(1..5 | ForEach-Object { [pscustomobject]@{ Ok = $false; Reason = 'ping-failed' } })
            $result = Get-FpsDoctorNetworkVerdict -Target 'gateway' -Samples $samples
            $result.Verdict | Should -BeExactly 'ok'
            $result.Measured.Sent | Should -Be 30
            $result.Samples.Count | Should -Be 35
        }
    }
}

Describe 'Doctor network on this machine' -Tag 'NeedsWindows' -Skip:(-not $script:onWindows) {
    BeforeAll {
        . (Join-Path $PSScriptRoot '../../doctor/Sampler.ps1')
        . (Join-Path $PSScriptRoot '../../doctor/Network.ps1')
    }
    It 'reads the targets without throwing' {
        (Read-FpsDoctorNetworkTargets).Ok | Should -BeOfType [bool]
    }
    It 'gets a status number from one echo to this machine' {
        $sample = Read-FpsDoctorPingSample -Address '127.0.0.1'
        $sample.Ok | Should -BeTrue
        $sample.Status | Should -Be 0
    }
}
