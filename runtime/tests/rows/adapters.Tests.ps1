# Rows of tweaks/adapters. ASCII only. The helper and its use: RowTest.ps1.
BeforeAll {
    . (Join-Path $PSScriptRoot 'RowTest.ps1')

    # $Nics: @{ Name; Id; Queues; Valid; Min; Max; Default }; Queues $null = the driver has no such keyword.
    function script:New-NicPc([hashtable[]]$Nics) {
        New-FpsTestPc -State @{ Nics = $Nics } -Commands @{
            'Get-NetAdapter'                   = { $FpsPc.State.Nics | ForEach-Object { [pscustomobject]@{ Name = $_.Name; PnPDeviceID = $_.Id } } }
            'Get-NetAdapterAdvancedProperty'   = {
                param($Name, $RegistryKeyword, $ErrorAction)
                $nic = @($FpsPc.State.Nics | Where-Object { $_.Name -ceq $Name -and $null -ne $_.Queues })[0]
                if ($nic) { [pscustomobject]@{ RegistryValue = @([string]$nic.Queues); ValidRegistryValues = $nic.Valid; NumericParameterMinValue = $nic.Min; NumericParameterMaxValue = $nic.Max } }
                elseif ($ErrorAction -ne 'SilentlyContinue') { throw "No keyword $RegistryKeyword on $Name." }
            }
            'Set-NetAdapterAdvancedProperty'   = { param($Name, $RegistryValue) @($FpsPc.State.Nics | Where-Object { $_.Name -ceq $Name })[0].Queues = [int]$RegistryValue }
            'Reset-NetAdapterAdvancedProperty' = { param($Name) $nic = @($FpsPc.State.Nics | Where-Object { $_.Name -ceq $Name })[0]; $nic.Queues = $nic.Default }
        }
    }
}

Describe 'adapters:rss_queues' {
    It 'sets the lowest value of two or more the driver lists, per adapter' {
        $pc = New-NicPc @(
            @{ Name = 'Ethernet'; Id = 'PCI\VEN_8086&DEV_15F3\1'; Queues = 1; Valid = @('1', '2', '4'); Default = 1 }
            @{ Name = 'Ethernet 2'; Id = 'PCI\VEN_10EC&DEV_8125\2'; Queues = 2; Valid = @('1', '2', '4'); Default = 4 })
        $r = @(Test-FpsRow 'adapters:rss_queues' $pc)
        $r.Count | Should -Be 2
        $r[0].Instance | Should -Be 'PCI\VEN_8086&DEV_15F3\1'
        $r[0].Label | Should -Be 'Ethernet'
        $r[0].Before | Should -Be 'will-fix'
        $r[0].Writes | Should -Be @('call Set-NetAdapterAdvancedProperty -Name Ethernet -RegistryKeyword *NumRssQueues -RegistryValue 2')
        $r[0].After | Should -Be 'already-right'
        $r[0].RevertWrites | Should -Be @('call Reset-NetAdapterAdvancedProperty -Name Ethernet -RegistryKeyword *NumRssQueues')
        $r[0].Final | Should -Be 'will-fix'
        $r[1].Before | Should -Be 'already-right'
        $r[1].Writes.Count | Should -Be 0
    }

    It 'derives the value from the numeric range when the driver lists none' {
        $pc = New-NicPc @(@{ Name = 'Ethernet'; Id = 'PCI\VEN_14E4&DEV_16B1\1'; Queues = 1; Valid = @(); Min = 1; Max = 8; Default = 1 })
        $r = Test-FpsRow 'adapters:rss_queues' $pc
        $r.Target | Should -Be '2'
    }

    It 'does not apply when no adapter has the keyword' {
        $pc = New-NicPc @(@{ Name = 'Wi-Fi'; Id = 'PCI\VEN_8086&DEV_2725\1'; Queues = $null })
        (Test-FpsRow 'adapters:rss_queues' $pc).Before | Should -Be 'not-applicable'
    }
}
