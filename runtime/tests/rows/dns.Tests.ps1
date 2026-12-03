# Rows of tweaks/dns. ASCII only. The helper and its use: RowTest.ps1.
BeforeAll {
    . (Join-Path $PSScriptRoot 'RowTest.ps1')

    $script:nicId = 'PCI\VEN_8086&DEV_15F3\1'
    $script:quad9Ecs4 = '9.9.9.11,149.112.112.11'
    $script:quad9Ecs6 = '2620:fe::11,2620:fe::fe:11'
    $script:cloudflare4 = '1.1.1.2,1.0.0.2'
    $script:cloudflare6 = '2606:4700:4700::1112,2606:4700:4700::1002'

    # One wired adapter (index 7) behind a router at 192.168.1.1.
    # V4, V6: the resolvers it has now. Dead: resolvers that do not answer.
    # Routes: extra IPv4 routes, @{ Prefix; If }. Physical $false = a virtual adapter.
    function script:New-DnsPc {
        param([string[]]$V4 = @('192.168.1.1'), [string[]]$V6 = @(), [bool]$V6Bound = $true, [bool]$Domain = $false,
            [string[]]$Dead = @(), [hashtable[]]$Routes = @(), [int]$Up = 1)
        $state = @{
            Domain = $Domain; Dead = $Dead
            Nics   = @(
                @{ Name = 'Ethernet'; Id = $script:nicId; If = 7; Physical = $true; Up = $Up; V4 = $V4; V6 = $V6; V6Bound = $V6Bound; Dhcp4 = @('192.168.1.1'); Dhcp6 = @() }
                @{ Name = 'Tunnel'; Id = 'ROOT\NET\0000'; If = 30; Physical = $false; Up = 1; V4 = @('10.8.0.1'); V6 = @(); V6Bound = $false; Dhcp4 = @(); Dhcp6 = @() })
            Routes = @(@{ Prefix = '0.0.0.0/0'; If = 7; Hop = '192.168.1.1' }, @{ Prefix = '192.168.1.0/24'; If = 7; Hop = '0.0.0.0' }) + $Routes
        }
        New-FpsTestPc -State $state -Commands @{
            'Get-CimInstance'            = { [pscustomobject]@{ PartOfDomain = $FpsPc.State.Domain } }
            'Get-NetAdapter'             = {
                param($Physical)
                $FpsPc.State.Nics | Where-Object { -not $Physical -or $_.Physical } | ForEach-Object {
                    [pscustomobject]@{ Name = $_.Name; PnPDeviceID = $_.Id; ifIndex = $_.If; InterfaceOperationalStatus = $_.Up }
                }
            }
            'Get-NetRoute'               = { $FpsPc.State.Routes | ForEach-Object { [pscustomobject]@{ DestinationPrefix = $_.Prefix; InterfaceIndex = $_.If; NextHop = [string]$_.Hop } } }
            'Get-NetIPInterface'         = {
                param($InterfaceIndex)
                $nic = @($FpsPc.State.Nics | Where-Object { $_.If -eq $InterfaceIndex })[0]
                if ($nic.V6Bound) { [pscustomobject]@{ InterfaceIndex = $InterfaceIndex } }
            }
            'Get-DnsClientServerAddress' = {
                param($InterfaceIndex, $AddressFamily)
                $nic = @($FpsPc.State.Nics | Where-Object { $_.If -eq $InterfaceIndex })[0]
                $list = if ($AddressFamily -ceq 'IPv6') { $nic.V6 } else { $nic.V4 }
                [pscustomobject]@{ ServerAddresses = @($list) }
            }
            'Set-DnsClientServerAddress' = {
                param($InterfaceIndex, $ServerAddresses, $Validate, $ResetServerAddresses)
                $nic = @($FpsPc.State.Nics | Where-Object { $_.If -eq $InterfaceIndex })[0]
                if ($ResetServerAddresses) { $nic.V4 = $nic.Dhcp4; $nic.V6 = $nic.Dhcp6; return }
                if ($Validate -and @($ServerAddresses | Where-Object { $FpsPc.State.Dead -ccontains $_ }).Count -gt 0) { throw 'The server did not answer.' }
                if ([string]@($ServerAddresses)[0] -cmatch ':') { $nic.V6 = @($ServerAddresses) } else { $nic.V4 = @($ServerAddresses) }
            }
            'Clear-DnsClientCache'       = { }
        }
    }

    # Have: @{ ServerAddress; DohTemplate; AutoUpgrade; AllowFallbackToUdp } rows of the template table.
    function script:New-DohPc([hashtable[]]$Have = @()) {
        $list = New-Object Collections.ArrayList
        foreach ($h in $Have) { [void]$list.Add($h) }
        New-FpsTestPc -State @{ Doh = $list } -Commands @{
            'Get-DnsClientDohServerAddress'    = { $FpsPc.State.Doh | ForEach-Object { [pscustomobject]$_ } }
            'Add-DnsClientDohServerAddress'    = {
                param($ServerAddress, $DohTemplate, $AllowFallbackToUdp, $AutoUpgrade)
                if (@($FpsPc.State.Doh | Where-Object { $_.ServerAddress -ceq $ServerAddress }).Count -gt 0) { throw 'The server is already registered.' }
                [void]$FpsPc.State.Doh.Add(@{ ServerAddress = $ServerAddress; DohTemplate = $DohTemplate; AllowFallbackToUdp = $AllowFallbackToUdp; AutoUpgrade = $AutoUpgrade })
            }
            'Set-DnsClientDohServerAddress'    = {
                param($ServerAddress, $DohTemplate, $AllowFallbackToUdp, $AutoUpgrade)
                $row = @($FpsPc.State.Doh | Where-Object { $_.ServerAddress -ceq $ServerAddress })[0]
                $row.DohTemplate = $DohTemplate; $row.AllowFallbackToUdp = $AllowFallbackToUdp; $row.AutoUpgrade = $AutoUpgrade
            }
            'Remove-DnsClientDohServerAddress' = {
                param($ServerAddress)
                $row = @($FpsPc.State.Doh | Where-Object { $_.ServerAddress -ceq $ServerAddress })[0]
                $FpsPc.State.Doh.Remove($row)
            }
            'Clear-DnsClientCache'             = { }
        }
    }

    $script:quad9Url = 'https://dns11.quad9.net/dns-query'
    $script:cloudflareUrl = 'https://security.cloudflare-dns.com/dns-query'
    $script:dohWanted = [ordered]@{
        '9.9.9.11' = $script:quad9Url; '149.112.112.11' = $script:quad9Url; '2620:fe::11' = $script:quad9Url; '2620:fe::fe:11' = $script:quad9Url
        '1.1.1.2' = $script:cloudflareUrl; '1.0.0.2' = $script:cloudflareUrl; '2606:4700:4700::1112' = $script:cloudflareUrl; '2606:4700:4700::1002' = $script:cloudflareUrl
    }
    # What Windows ships: the unfiltered services only, not upgraded on their own.
    $script:dohStock = @(
        @{ ServerAddress = '1.1.1.1'; DohTemplate = 'https://cloudflare-dns.com/dns-query'; AutoUpgrade = $false; AllowFallbackToUdp = $false }
        @{ ServerAddress = '9.9.9.9'; DohTemplate = 'https://dns.quad9.net/dns-query'; AutoUpgrade = $false; AllowFallbackToUdp = $false })
}

Describe 'dns:servers (two address pairs, one resolver)' {
    It 'sets Quad9 with both pairs on a dual-stack adapter and goes back to automatic' {
        $pc = New-DnsPc -V6 @('fe80::1')
        $r = Test-FpsRow 'dns:servers' $pc
        $r.Instance | Should -Be $script:nicId
        $r.Label | Should -Be 'Ethernet'
        $r.Before | Should -Be 'will-fix'
        $r.Current | Should -Be 'other'
        $r.Writes | Should -Be @(
            "call Set-DnsClientServerAddress -InterfaceIndex 7 -ServerAddresses $($script:quad9Ecs4) -Validate True",
            "call Set-DnsClientServerAddress -InterfaceIndex 7 -ServerAddresses $($script:quad9Ecs6)",
            'call Clear-DnsClientCache')
        $r.After | Should -Be 'already-right'
        $r.RevertWrites | Should -Be @('call Set-DnsClientServerAddress -InterfaceIndex 7 -ResetServerAddresses True', 'call Clear-DnsClientCache')
        $r.Final | Should -Be 'will-fix'
    }

    It 'writes only the IPv4 pair where IPv6 is not bound' {
        $r = Test-FpsRow 'dns:servers' (New-DnsPc -V6Bound $false)
        $r.Writes | Should -Be @("call Set-DnsClientServerAddress -InterfaceIndex 7 -ServerAddresses $($script:quad9Ecs4) -Validate True", 'call Clear-DnsClientCache')
        $r.After | Should -Be 'already-right'
    }

    It 'takes the Cloudflare malware-blocking pair when Quad9 does not answer' {
        $pc = New-DnsPc -Dead @('9.9.9.11')
        $r = Test-FpsRow 'dns:servers' $pc
        $r.Writes | Should -Be @(
            "call Set-DnsClientServerAddress -InterfaceIndex 7 -ServerAddresses $($script:quad9Ecs4) -Validate True",
            "call Set-DnsClientServerAddress -InterfaceIndex 7 -ServerAddresses $($script:cloudflare4) -Validate True",
            "call Set-DnsClientServerAddress -InterfaceIndex 7 -ServerAddresses $($script:cloudflare6)",
            'call Clear-DnsClientCache')
        $r.After | Should -Be 'already-right'
    }

    It 'fails and changes nothing when no filtered resolver answers' {
        $pc = New-DnsPc -Dead @('9.9.9.11', '1.1.1.2', '9.9.9.9')
        $r = Test-FpsRow 'dns:servers' $pc
        $r.Applied | Should -Be 'failed'
        $pc.State.Nics[0].V4 | Should -Be @('192.168.1.1')
        $pc.State.Nics[0].V6.Count | Should -Be 0
    }

    It 'leaves <Name> alone' -ForEach @(
        @{ Name = 'Quad9 with ECS'; V4 = @('9.9.9.11', '149.112.112.11'); V6 = @('2620:fe::11', '2620:fe::fe:11') }
        @{ Name = 'Cloudflare malware blocking, pair reversed'; V4 = @('1.0.0.2', '1.1.1.2'); V6 = @('2606:4700:4700::1112', '2606:4700:4700::1002') }
        @{ Name = 'Quad9'; V4 = @('9.9.9.9', '149.112.112.112'); V6 = @('2620:fe::fe', '2620:fe::9') }
        @{ Name = 'a filtered IPv4 pair with no IPv6 resolver'; V4 = @('9.9.9.9', '149.112.112.112'); V6 = @() }
        @{ Name = 'pairs of two filtered services'; V4 = @('9.9.9.11', '149.112.112.11'); V6 = @('2620:fe::fe', '2620:fe::9') }
        @{ Name = 'a list set by hand that asks a filtered resolver first'; V4 = @('1.1.1.2', '192.168.1.1'); V6 = @() }
        @{ Name = 'a filtered pair with the router added last'; V4 = @('1.1.1.2', '1.0.0.2', '192.168.1.1'); V6 = @('2606:4700:4700::1112') }
    ) {
        $r = Test-FpsRow 'dns:servers' (New-DnsPc -V4 $V4 -V6 $V6)
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
    }

    It 'fixes <Name>' -ForEach @(
        @{ Name = 'an unfiltered public resolver'; V4 = @('1.1.1.1', '1.0.0.1'); V6 = @() }
        @{ Name = 'the router ahead of a filtered resolver'; V4 = @('192.168.1.1', '1.1.1.2'); V6 = @() }
        @{ Name = 'a filtered resolver ahead of an unfiltered IPv6 one'; V4 = @('1.1.1.2', '192.168.1.1'); V6 = @('fe80::1') }
        @{ Name = 'a filtered IPv4 pair beside an unfiltered IPv6 resolver'; V4 = @('9.9.9.11', '149.112.112.11'); V6 = @('fe80::1') }
    ) {
        (Test-FpsRow 'dns:servers' (New-DnsPc -V4 $V4 -V6 $V6)).Before | Should -Be 'will-fix'
    }

    It 'does not apply <Name>' -ForEach @(
        @{ Name = 'on a domain-joined PC'; Pc = @{ Domain = $true } }
        @{ Name = 'while a virtual adapter carries the default route'; Pc = @{ Routes = @(@{ Prefix = '0.0.0.0/0'; If = 30; Hop = '10.8.0.1' }) } }
        @{ Name = 'while a tunnel splits the default route in two'; Pc = @{ Routes = @(@{ Prefix = '0.0.0.0/1'; If = 30; Hop = '10.8.0.1' }, @{ Prefix = '128.0.0.0/1'; If = 30; Hop = '10.8.0.1' }) } }
        @{ Name = 'when the resolver is a private address that is not the gateway'; Pc = @{ V4 = @('192.168.1.53') } }
        @{ Name = 'when the resolver runs on this PC'; Pc = @{ V4 = @('127.0.0.1') } }
        @{ Name = 'when a private resolver stands beside a filtered one'; Pc = @{ V4 = @('9.9.9.9', '10.0.0.53') } }
        @{ Name = 'when the adapter is down'; Pc = @{ Up = 2 } }
    ) {
        $splat = $Pc
        $made = New-DnsPc @splat
        $r = Test-FpsRow 'dns:servers' $made
        $r.Before | Should -Be 'not-applicable'
        $made.Log.Count | Should -Be 0
    }

    It 'ignores a virtual adapter that carries no default route' {
        $pc = New-DnsPc -Routes @(@{ Prefix = '10.8.0.0/24'; If = 30; Hop = '0.0.0.0' })
        (Test-FpsRow 'dns:servers' $pc).Before | Should -Be 'will-fix'
    }
}

Describe 'dns:encrypted_lookups' {
    It 'registers the eight addresses on a clean PC and removes them again' {
        $pc = New-DohPc $script:dohStock
        $r = Test-FpsRow 'dns:encrypted_lookups' $pc
        $r.Before | Should -Be 'will-fix'
        $r.Current | Should -Be '8'
        $expected = @($script:dohWanted.Keys | ForEach-Object { "call Add-DnsClientDohServerAddress -ServerAddress $_ -DohTemplate $($script:dohWanted[$_]) -AllowFallbackToUdp True -AutoUpgrade True" }) + 'call Clear-DnsClientCache'
        $r.Writes | Should -Be $expected
        $r.After | Should -Be 'already-right'
        $r.RevertWrites | Should -Be (@($script:dohWanted.Keys | ForEach-Object { "call Remove-DnsClientDohServerAddress -ServerAddress $_" }) + 'call Clear-DnsClientCache')
        $r.Final | Should -Be 'will-fix'
        @($pc.State.Doh | ForEach-Object { $_.ServerAddress }) | Should -Be @('1.1.1.1', '9.9.9.9')
    }

    It 'leaves a PC that has all eight alone, whatever its fallback choice' {
        $have = @($script:dohWanted.Keys | ForEach-Object { @{ ServerAddress = $_; DohTemplate = $script:dohWanted[$_]; AutoUpgrade = $true; AllowFallbackToUdp = $false } })
        $r = Test-FpsRow 'dns:encrypted_lookups' (New-DohPc $have)
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
    }

    It 'adds only what is missing and corrects an entry that is not upgraded' {
        $have = @($script:dohWanted.Keys | Where-Object { $_ -cne '1.0.0.2' } | ForEach-Object { @{ ServerAddress = $_; DohTemplate = $script:dohWanted[$_]; AutoUpgrade = ($_ -cne '9.9.9.11'); AllowFallbackToUdp = $false } })
        $r = Test-FpsRow 'dns:encrypted_lookups' (New-DohPc $have)
        $r.Current | Should -Be '2'
        $r.Writes | Should -Be @(
            "call Set-DnsClientDohServerAddress -ServerAddress 9.9.9.11 -DohTemplate $($script:quad9Url) -AllowFallbackToUdp True -AutoUpgrade True",
            "call Add-DnsClientDohServerAddress -ServerAddress 1.0.0.2 -DohTemplate $($script:cloudflareUrl) -AllowFallbackToUdp True -AutoUpgrade True",
            'call Clear-DnsClientCache')
        $r.After | Should -Be 'already-right'
    }

    It 'reads an address written in another spelling as the same address' {
        $have = @($script:dohWanted.Keys | ForEach-Object { @{ ServerAddress = $_; DohTemplate = $script:dohWanted[$_]; AutoUpgrade = $true; AllowFallbackToUdp = $true } })
        @($have | Where-Object { $_.ServerAddress -ceq '2620:fe::11' })[0].ServerAddress = '2620:FE:0:0:0:0:0:11'
        (Test-FpsRow 'dns:encrypted_lookups' (New-DohPc $have)).Before | Should -Be 'already-right'
    }
}
