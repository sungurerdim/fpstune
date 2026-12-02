# Rows of tweaks/adapters. ASCII only. The helper and its use: RowTest.ps1.
BeforeAll {
    . (Join-Path $PSScriptRoot 'RowTest.ps1')

    # A PC with network adapters. $Nics: @{ Name; Id; Medium; Connected; Speed; Props }.
    # Props: @{ '<RegistryKeyword>' = @{ Value; Valid; Min; Max; Default } }, what the driver publishes.
    # Medium is NdisPhysicalMedium (14 cable, 9 Wi-Fi; 14 when left out); Speed is bits per second.
    function script:New-NicPc([hashtable[]]$Nics) {
        New-FpsTestPc -State @{ Nics = $Nics } -Commands @{
            'Get-NetAdapter'                   = {
                $FpsPc.State.Nics | ForEach-Object {
                    $medium = if ($null -ne $_.Medium) { $_.Medium } else { 14 }
                    $state = if ($_.Connected -eq $false) { 2 } else { 1 }
                    [pscustomobject]@{ Name = $_.Name; PnPDeviceID = $_.Id; NdisPhysicalMedium = $medium; MediaConnectState = $state; Speed = $_.Speed }
                }
            }
            'Get-NetAdapterAdvancedProperty'   = {
                param($Name, $RegistryKeyword, $ErrorAction)
                $nic = @($FpsPc.State.Nics | Where-Object { $_.Name -ceq $Name })[0]
                $keys = @($nic.Props.Keys | Sort-Object)
                if ($RegistryKeyword) { $keys = @($keys | Where-Object { $_ -eq $RegistryKeyword }) }
                if ($RegistryKeyword -and $keys.Count -eq 0 -and $ErrorAction -ne 'SilentlyContinue') { throw "No keyword $RegistryKeyword on $Name." }
                foreach ($key in $keys) {
                    $q = $nic.Props[$key]
                    [pscustomobject]@{
                        Name = $Name; RegistryKeyword = $key; RegistryValue = @([string]$q.Value); ValidRegistryValues = $q.Valid
                        NumericParameterMinValue = $q.Min; NumericParameterMaxValue = $q.Max; DefaultRegistryValue = $q.Default
                    }
                }
            }
            'Set-NetAdapterAdvancedProperty'   = {
                param($InputObject, $Name, $RegistryKeyword, $RegistryValue)
                if ($InputObject) { $Name = $InputObject.Name; $RegistryKeyword = $InputObject.RegistryKeyword }
                @($FpsPc.State.Nics | Where-Object { $_.Name -ceq $Name })[0].Props[$RegistryKeyword].Value = [string]@($RegistryValue)[0]
            }
            'Reset-NetAdapterAdvancedProperty' = {
                param($InputObject)
                $q = @($FpsPc.State.Nics | Where-Object { $_.Name -ceq $InputObject.Name })[0].Props[$InputObject.RegistryKeyword]
                $q.Value = $q.Default
            }
        }
    }

    # The value a keyword of the first adapter holds now.
    function script:Get-NicValue($Pc, [string]$Keyword) { [string]$Pc.State.Nics[0].Props[$Keyword].Value }

    $script:set = 'call Set-NetAdapterAdvancedProperty -InputObject <object> -RegistryValue'
    $script:reset = 'call Reset-NetAdapterAdvancedProperty -InputObject <object>'
}

Describe 'adapters:rss_queues' {
    It 'sets the lowest value of two or more the driver lists, per adapter' {
        $pc = New-NicPc @(
            @{ Name = 'Ethernet'; Id = 'PCI\VEN_8086&DEV_15F3\1'; Props = @{ '*NumRssQueues' = @{ Value = 1; Valid = @('1', '2', '4'); Default = '1' } } }
            @{ Name = 'Ethernet 2'; Id = 'PCI\VEN_10EC&DEV_8125\2'; Props = @{ '*NumRssQueues' = @{ Value = 2; Valid = @('1', '2', '4'); Default = '4' } } })
        $r = @(Test-FpsRow 'adapters:rss_queues' $pc)
        $r.Count | Should -Be 2
        $r[0].Instance | Should -Be 'PCI\VEN_8086&DEV_15F3\1'
        $r[0].Label | Should -Be 'Ethernet'
        $r[0].Before | Should -Be 'will-fix'
        $r[0].Writes | Should -Be @('call Set-NetAdapterAdvancedProperty -Name Ethernet -RegistryKeyword *NumRssQueues -RegistryValue 2')
        $r[0].After | Should -Be 'already-right'
        $r[0].RevertWrites | Should -Be @($reset)
        $r[0].Final | Should -Be 'will-fix'
        Get-NicValue $pc '*NumRssQueues' | Should -Be '1'
        $r[1].Before | Should -Be 'already-right'
        $r[1].Writes.Count | Should -Be 0
    }

    It 'derives the value from the numeric range when the driver lists none' {
        $pc = New-NicPc @(@{ Name = 'Ethernet'; Id = 'PCI\VEN_14E4&DEV_16B1\1'; Props = @{ '*NumRssQueues' = @{ Value = 1; Valid = @(); Min = 1; Max = 8; Default = '1' } } })
        $r = Test-FpsRow 'adapters:rss_queues' $pc
        $r.Target | Should -Be '2'
    }

    It 'does not apply when no adapter has the keyword' {
        $pc = New-NicPc @(@{ Name = 'Wi-Fi'; Id = 'PCI\VEN_8086&DEV_2725\1'; Medium = 9; Props = @{} })
        (Test-FpsRow 'adapters:rss_queues' $pc).Before | Should -Be 'not-applicable'
    }
}

Describe 'adapters:eee' {
    It 'writes 0 under the spelling the driver publishes, and resets to the driver default' {
        $pc = New-NicPc @(
            @{ Name = 'Ethernet'; Id = 'PCI\VEN_10EC&DEV_8125\1'; Props = @{ 'EEE' = @{ Value = 1; Valid = @('0', '1'); Default = '1' }; 'AdvancedEEE' = @{ Value = 1; Valid = @('0', '1'); Default = '1' } } }
            @{ Name = 'Ethernet 2'; Id = 'PCI\VEN_8086&DEV_15F3\2'; Props = @{ '*EEE' = @{ Value = 0; Valid = @('0', '1'); Default = '1' } } })
        $r = @(Test-FpsRow 'adapters:eee' $pc)
        $r.Count | Should -Be 2
        $r[0].Instance | Should -Be 'PCI\VEN_10EC&DEV_8125\1'
        $r[0].Before | Should -Be 'will-fix'
        $r[0].Writes | Should -Be @("$set 0")
        $r[0].After | Should -Be 'already-right'
        $r[0].RevertWrites | Should -Be @($reset)
        $r[0].Final | Should -Be 'will-fix'
        Get-NicValue $pc 'EEE' | Should -Be '1'
        Get-NicValue $pc 'AdvancedEEE' | Should -Be '1'
        $r[1].Before | Should -Be 'already-right'
        $r[1].Writes.Count | Should -Be 0
    }

    It 'holds 0 in the keyword after apply' {
        $pc = New-NicPc @(@{ Name = 'Ethernet'; Id = 'PCI\VEN_8086&DEV_15F3\1'; Props = @{ '*EEE' = @{ Value = 1; Valid = @('0', '1'); Default = '1' } } })
        $pc.Commands['Reset-NetAdapterAdvancedProperty'] = { }
        (Test-FpsRow 'adapters:eee' $pc).Final | Should -Be 'already-right'
        Get-NicValue $pc '*EEE' | Should -Be '0'
    }

    It 'does not apply when the driver has no such keyword or does not list 0' {
        $pc = New-NicPc @(
            @{ Name = 'Wi-Fi'; Id = 'PCI\VEN_8086&DEV_2725\1'; Medium = 9; Props = @{ 'uAPSDSupport' = @{ Value = 0; Valid = @('0', '1'); Default = '0' } } }
            @{ Name = 'Ethernet'; Id = 'PCI\VEN_14E4&DEV_16B1\2'; Props = @{ 'EEEControl' = @{ Value = 2; Valid = @('1', '2'); Default = '2' } } })
        (Test-FpsRow 'adapters:eee' $pc).Before | Should -Be 'not-applicable'
    }
}
