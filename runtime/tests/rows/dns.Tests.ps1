# Rows of tweaks/dns. ASCII only. The helper and its use: RowTest.ps1.
BeforeAll {
    . (Join-Path $PSScriptRoot 'RowTest.ps1')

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
