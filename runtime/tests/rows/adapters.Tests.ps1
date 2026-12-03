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
                    [pscustomobject]@{ Name = $_.Name; PnPDeviceID = $_.Id; NdisPhysicalMedium = $medium; MediaConnectState = $state; InterfaceOperationalStatus = $_.Oper; Speed = $_.Speed }
                }
            }
            'Get-NetAdapterAdvancedProperty'   = {
                param($Name, $RegistryKeyword, $ErrorAction)
                # -Name is a wildcard pattern, as on Windows: a row must escape the name it passes.
                $found = @($FpsPc.State.Nics | Where-Object { $_.Name -clike $Name })
                if ($found.Count -ne 1) { if ($ErrorAction -ne 'SilentlyContinue') { throw "$($found.Count) adapters match $Name." }; return }
                $nic = $found[0]
                $Name = $nic.Name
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
                if ($InputObject) { $Name = [WildcardPattern]::Escape($InputObject.Name); $RegistryKeyword = $InputObject.RegistryKeyword }
                $found = @($FpsPc.State.Nics | Where-Object { $_.Name -clike $Name })
                if ($found.Count -ne 1) { throw "$($found.Count) adapters match $Name." }
                $found[0].Props[$RegistryKeyword].Value = [string]@($RegistryValue)[0]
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

Describe 'every row that lists adapters' {
    It 'drops the ones that are not present (operational status 6) or keeps only those that are up' {
        # A removed adapter stays listed and can repeat another entry's
        # PnPDeviceID, which the engine refuses as a duplicate instance id.
        $bare = foreach ($file in Get-ChildItem -LiteralPath (Join-Path $script:FpsRowRepo 'tweaks') -Recurse -Filter '*.json') {
            $text = Get-Content -LiteralPath $file.FullName -Raw
            $calls = [regex]::Matches($text, 'Get-NetAdapter -').Count
            $kept = [regex]::Matches($text, 'Get-NetAdapter (-Physical )?-ErrorAction Stop \| Where-Object \{ \[int\]\$_\.InterfaceOperationalStatus (-ne 6|-eq 1) \}').Count
            if ($calls -ne $kept) { $file.Name }
        }
        @($bare) -join ' ' | Should -Be ''
    }
}

Describe 'adapters: an adapter name that holds wildcard characters' {
    It 'no row passes a bare adapter name to a NetAdapter cmdlet' {
        $bare = foreach ($file in Get-ChildItem -LiteralPath (Join-Path $script:FpsRowRepo 'tweaks') -Recurse -Filter '*.json') {
            if ((Get-Content -LiteralPath $file.FullName -Raw) -cmatch 'NetAdapter[A-Za-z]* -Name \$') { $file.Name }
        }
        $bare | Should -BeNullOrEmpty
    }

    It 'rss_queues: reads and writes the adapter named <Name> and no other' -ForEach @(@{ Name = 'Ethernet [2]' }, @{ Name = 'LAN*' }, @{ Name = 'LAN ?' }) {
        $queues = @{ Value = 1; Valid = @('1', '2', '4'); Default = '1' }
        $pc = New-NicPc @(
            @{ Name = $Name; Id = 'PCI\VEN_8086&DEV_15F3\1'; Props = @{ '*NumRssQueues' = $queues } }
            @{ Name = 'LAN 2'; Id = 'PCI\VEN_10EC&DEV_8125\2'; Props = @{ '*NumRssQueues' = @{ Value = 2; Valid = @('1', '2', '4'); Default = '4' } } })
        $r = @(Test-FpsRow 'adapters:rss_queues' $pc)
        $r.Count | Should -Be 2
        $r[0].Label | Should -Be $Name
        $r[0].Before | Should -Be 'will-fix'
        $r[0].Writes | Should -Be @("call Set-NetAdapterAdvancedProperty -Name $([WildcardPattern]::Escape($Name)) -RegistryKeyword *NumRssQueues -RegistryValue 2")
        $r[0].After | Should -Be 'already-right'
        $r[0].Final | Should -Be 'will-fix'
        $r[1].Before | Should -Be 'already-right'
        $r[1].Writes.Count | Should -Be 0
    }

    It 'eee: reads and writes the adapter named <Name> and no other' -ForEach @(@{ Name = 'Ethernet [2]' }, @{ Name = 'LAN*' }) {
        $pc = New-NicPc @(
            @{ Name = $Name; Id = 'PCI\VEN_10EC&DEV_8125\1'; Props = @{ 'EEE' = @{ Value = 1; Valid = @('0', '1'); Default = '1' } } }
            @{ Name = 'LAN 2'; Id = 'PCI\VEN_8086&DEV_15F3\2'; Props = @{ '*EEE' = @{ Value = 0; Valid = @('0', '1'); Default = '1' } } })
        $r = @(Test-FpsRow 'adapters:eee' $pc)
        $r.Count | Should -Be 2
        $r[0].Before | Should -Be 'will-fix'
        $r[0].After | Should -Be 'already-right'
        $r[1].Before | Should -Be 'already-right'
    }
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

Describe 'adapters:lso' {
    It 'resets only the keyword that is off against a driver default of on' {
        $pc = New-NicPc @(@{ Name = 'Ethernet'; Id = 'PCI\VEN_10EC&DEV_8125\1'; Props = @{
                    '*LsoV2IPv4' = @{ Value = 0; Valid = @('0', '1'); Default = '1' }
                    '*LsoV2IPv6' = @{ Value = 1; Valid = @('0', '1'); Default = '1' } } })
        $r = Test-FpsRow 'adapters:lso' $pc
        $r.Before | Should -Be 'will-fix'
        $r.Current | Should -Be '1'
        $r.Writes | Should -Be @($reset)
        $r.After | Should -Be 'already-right'
        $r.Reverted | Should -Be 'skipped'
        Get-NicValue $pc '*LsoV2IPv4' | Should -Be '1'
    }

    It 'leaves alone an adapter that is on, and one whose driver ships it off' {
        $pc = New-NicPc @(
            @{ Name = 'Ethernet'; Id = 'PCI\VEN_8086&DEV_15F3\1'; Props = @{ '*LsoV2IPv4' = @{ Value = 1; Valid = @('0', '1'); Default = '1' } } }
            @{ Name = 'Ethernet 2'; Id = 'PCI\VEN_14E4&DEV_16B1\2'; Props = @{ '*LsoV2IPv6' = @{ Value = 0; Valid = @('0', '1'); Default = '0' } } })
        $r = @(Test-FpsRow 'adapters:lso' $pc)
        $r.Count | Should -Be 2
        $r[0].Before | Should -Be 'already-right'
        $r[1].Before | Should -Be 'already-right'
        $pc.Log.Count | Should -Be 0
    }

    It 'does not apply when no adapter has the keywords' {
        $pc = New-NicPc @(@{ Name = 'Wi-Fi'; Id = 'PCI\VEN_8086&DEV_2725\1'; Medium = 9; Props = @{ '*LsoV1IPv4' = @{ Value = 0; Valid = @('0', '1'); Default = '1' } } })
        (Test-FpsRow 'adapters:lso' $pc).Before | Should -Be 'not-applicable'
    }
}

Describe 'adapters:checksum_offload' {
    It 'resets every checksum keyword that is off against a driver default of on' {
        $pc = New-NicPc @(@{ Name = 'Ethernet'; Id = 'PCI\VEN_10EC&DEV_8125\1'; Props = @{
                    '*TCPChecksumOffloadIPv4' = @{ Value = 0; Valid = @('0', '1', '2', '3'); Default = '3' }
                    '*UDPChecksumOffloadIPv6' = @{ Value = 0; Valid = @('0', '1', '2', '3'); Default = '3' }
                    '*IPChecksumOffloadIPv4'  = @{ Value = 1; Valid = @('0', '1', '2', '3'); Default = '3' }
                    '*LsoV2IPv4'              = @{ Value = 0; Valid = @('0', '1'); Default = '1' } } })
        $r = Test-FpsRow 'adapters:checksum_offload' $pc
        $r.Before | Should -Be 'will-fix'
        $r.Current | Should -Be '2'
        $r.Writes | Should -Be @($reset, $reset)
        $r.After | Should -Be 'already-right'
        $r.Reverted | Should -Be 'skipped'
        Get-NicValue $pc '*TCPChecksumOffloadIPv4' | Should -Be '3'
        Get-NicValue $pc '*UDPChecksumOffloadIPv6' | Should -Be '3'
        Get-NicValue $pc '*IPChecksumOffloadIPv4' | Should -Be '1'
        Get-NicValue $pc '*LsoV2IPv4' | Should -Be '0'
    }

    It 'leaves alone an adapter whose checksum offload is on' {
        $pc = New-NicPc @(@{ Name = 'Ethernet'; Id = 'PCI\VEN_8086&DEV_15F3\1'; Props = @{ '*TCPChecksumOffloadIPv4' = @{ Value = 3; Valid = @('0', '1', '2', '3'); Default = '3' } } })
        $r = Test-FpsRow 'adapters:checksum_offload' $pc
        $r.Before | Should -Be 'already-right'
        $pc.Log.Count | Should -Be 0
    }

    It 'does not apply when no adapter has the keywords' {
        $pc = New-NicPc @(@{ Name = 'Wi-Fi'; Id = 'PCI\VEN_8086&DEV_2725\1'; Medium = 9; Props = @{} })
        (Test-FpsRow 'adapters:checksum_offload' $pc).Before | Should -Be 'not-applicable'
    }
}

Describe 'adapters:interrupt_moderation' {
    It 'writes 0 and resets to the driver default' {
        $pc = New-NicPc @(
            @{ Name = 'Ethernet'; Id = 'PCI\VEN_8086&DEV_15F3\1'; Props = @{ '*InterruptModeration' = @{ Value = 1; Valid = @('0', '1'); Default = '1' } } }
            @{ Name = 'Ethernet 2'; Id = 'PCI\VEN_10EC&DEV_8125\2'; Props = @{ '*InterruptModeration' = @{ Value = 0; Valid = @('0', '1'); Default = '1' } } })
        $r = @(Test-FpsRow 'adapters:interrupt_moderation' $pc)
        $r[0].Before | Should -Be 'will-fix'
        $r[0].Writes | Should -Be @("$set 0")
        $r[0].After | Should -Be 'already-right'
        $r[0].RevertWrites | Should -Be @($reset)
        $r[0].Final | Should -Be 'will-fix'
        Get-NicValue $pc '*InterruptModeration' | Should -Be '1'
        $r[1].Before | Should -Be 'already-right'
        $r[1].Writes.Count | Should -Be 0
    }

    It 'does not apply when the driver has no such keyword' {
        $pc = New-NicPc @(@{ Name = 'Wi-Fi'; Id = 'PCI\VEN_8086&DEV_2725\1'; Medium = 9; Props = @{ '*InterruptModerationRate' = @{ Value = 1; Valid = @('0', '1'); Default = '1' } } })
        (Test-FpsRow 'adapters:interrupt_moderation' $pc).Before | Should -Be 'not-applicable'
    }
}

Describe 'adapters:<Name>' -ForEach @(
    @{ Name = 'receive_buffers'; Keyword = '*ReceiveBuffers' }
    @{ Name = 'transmit_buffers'; Keyword = '*TransmitBuffers' }
) {
    It 'writes the top of each driver''s own range or list' {
        $pc = New-NicPc @(
            @{ Name = 'Ethernet'; Id = 'PCI\VEN_8086&DEV_15F3\1'; Props = @{ $Keyword = @{ Value = 256; Valid = @(); Min = 80; Max = 2048; Default = '256' } } }
            @{ Name = 'Ethernet 2'; Id = 'PCI\VEN_10EC&DEV_8125\2'; Props = @{ $Keyword = @{ Value = 128; Valid = @('64', '128', '512', '256'); Default = '128' } } }
            @{ Name = 'Ethernet 3'; Id = 'PCI\VEN_10EC&DEV_8168\3'; Props = @{ $Keyword = @{ Value = 4096; Valid = @(); Min = 1; Max = 4096; Default = '1024' } } })
        $r = @(Test-FpsRow "adapters:$Name" $pc)
        $r.Count | Should -Be 3
        $r[0].Target | Should -Be '2048'
        $r[0].Before | Should -Be 'will-fix'
        $r[0].Writes | Should -Be @("$set 2048")
        $r[0].After | Should -Be 'already-right'
        $r[0].RevertWrites | Should -Be @($reset)
        $r[0].Final | Should -Be 'will-fix'
        Get-NicValue $pc $Keyword | Should -Be '256'
        $r[1].Target | Should -Be '512'
        $r[1].Writes | Should -Be @("$set 512")
        $r[2].Before | Should -Be 'already-right'
        $r[2].Writes.Count | Should -Be 0
    }

    It 'does not apply when the driver has no such keyword or publishes no range' {
        $pc = New-NicPc @(
            @{ Name = 'Wi-Fi'; Id = 'PCI\VEN_8086&DEV_2725\1'; Medium = 9; Props = @{} }
            @{ Name = 'Ethernet'; Id = 'PCI\VEN_14E4&DEV_16B1\2'; Props = @{ $Keyword = @{ Value = 256; Valid = @(); Default = '256' } } })
        (Test-FpsRow "adapters:$Name" $pc).Before | Should -Be 'not-applicable'
    }
}

Describe 'adapters:speed_duplex' {
    It 'writes auto-negotiation over a forced mode and has no way back to one' {
        $pc = New-NicPc @(
            @{ Name = 'Ethernet'; Id = 'PCI\VEN_10EC&DEV_8125\1'; Props = @{ '*SpeedDuplex' = @{ Value = 6; Valid = @('0', '1', '2', '3', '4', '6', '2500'); Default = '0' } } }
            @{ Name = 'Ethernet 2'; Id = 'PCI\VEN_8086&DEV_15F3\2'; Props = @{ '*SpeedDuplex' = @{ Value = 0; Valid = @('0', '4', '6'); Default = '0' } } })
        $r = @(Test-FpsRow 'adapters:speed_duplex' $pc)
        $r[0].Before | Should -Be 'will-fix'
        $r[0].Current | Should -Be '6'
        $r[0].Writes | Should -Be @("$set 0")
        $r[0].After | Should -Be 'already-right'
        $r[0].Reverted | Should -Be 'skipped'
        Get-NicValue $pc '*SpeedDuplex' | Should -Be '0'
        $r[1].Before | Should -Be 'already-right'
        $r[1].Writes.Count | Should -Be 0
    }

    It 'does not apply when the driver has no such keyword or does not list 0' {
        $pc = New-NicPc @(
            @{ Name = 'Wi-Fi'; Id = 'PCI\VEN_8086&DEV_2725\1'; Medium = 9; Props = @{} }
            @{ Name = 'Ethernet'; Id = 'PCI\VEN_14E4&DEV_16B1\2'; Props = @{ '*SpeedDuplex' = @{ Value = 7; Valid = @('7'); Default = '7' } } })
        (Test-FpsRow 'adapters:speed_duplex' $pc).Before | Should -Be 'not-applicable'
    }
}

Describe 'adapters:link_capability' {
    It 'is shown when a cable link is slower than the fastest mode the driver lists: <Case>' -ForEach @(
        @{ Case = 'a vendor value in megabits'; Valid = @('0', '1', '2', '3', '4', '6', '2500'); Speed = 1000000000 }
        @{ Case = 'the standardized values'; Valid = @('0', '2', '4', '6'); Speed = 100000000 }
        @{ Case = 'the ten gigabit value'; Valid = @('0', '6', '7'); Speed = 1000000000 }
    ) {
        $pc = New-NicPc @(@{ Name = 'Ethernet'; Id = 'PCI\VEN_10EC&DEV_8125\1'; Speed = $Speed; Props = @{ '*SpeedDuplex' = @{ Value = 0; Valid = $Valid; Default = '0' } } })
        $r = Test-FpsRow 'adapters:link_capability' $pc
        $r.Before | Should -Be 'manual'
        $pc.Log.Count | Should -Be 0
    }

    It 'is hidden for <Case>' -ForEach @(
        @{ Case = 'a link at the fastest mode'; Nic = @{ Speed = 2500000000; Valid = @('0', '4', '6', '2500') } }
        @{ Case = 'a cable that is not plugged in'; Nic = @{ Speed = 100000000; Valid = @('0', '4', '6'); Connected = $false } }
        @{ Case = 'a Wi-Fi adapter'; Nic = @{ Speed = 100000000; Valid = @('0', '4', '6'); Medium = 9 } }
        @{ Case = 'a value the keyword list does not define'; Nic = @{ Speed = 100000000; Valid = @('0', '4', '6', '11') } }
        @{ Case = 'a driver that lists only auto-negotiation'; Nic = @{ Speed = 100000000; Valid = @('0') } }
        @{ Case = 'a driver without the keyword'; Nic = @{ Speed = 100000000 } }
    ) {
        $props = @{}
        if ($Nic.Valid) { $props['*SpeedDuplex'] = @{ Value = 0; Valid = $Nic.Valid; Default = '0' } }
        $pc = New-NicPc @(@{ Name = 'Ethernet'; Id = 'PCI\VEN_10EC&DEV_8125\1'; Speed = $Nic.Speed; Medium = $Nic.Medium; Connected = $Nic.Connected; Props = $props })
        (Test-FpsRow 'adapters:link_capability' $pc).Before | Should -Be 'not-applicable'
    }
}

Describe 'adapters:wake_on_lan' {
    It 'writes 0 to each wake keyword that is on and resets both to the driver default' {
        $pc = New-NicPc @(
            @{ Name = 'Ethernet'; Id = 'PCI\VEN_10EC&DEV_8125\1'; Props = @{
                    '*WakeOnMagicPacket' = @{ Value = 1; Valid = @('0', '1'); Default = '1' }
                    '*WakeOnPattern'     = @{ Value = 0; Valid = @('0', '1'); Default = '1' }
                    '*PMARPOffload'      = @{ Value = 1; Valid = @('0', '1'); Default = '1' } } }
            @{ Name = 'Wi-Fi'; Id = 'PCI\VEN_8086&DEV_2725\2'; Medium = 9; Props = @{ '*WakeOnPattern' = @{ Value = 0; Valid = @('0', '1'); Default = '1' } } })
        $r = @(Test-FpsRow 'adapters:wake_on_lan' $pc)
        $r.Count | Should -Be 2
        $r[0].Before | Should -Be 'will-fix'
        $r[0].Current | Should -Be '1'
        $r[0].Writes | Should -Be @("$set 0")
        $r[0].After | Should -Be 'already-right'
        $r[0].RevertWrites | Should -Be @($reset, $reset)
        $r[0].Final | Should -Be 'will-fix'
        Get-NicValue $pc '*WakeOnMagicPacket' | Should -Be '1'
        Get-NicValue $pc '*WakeOnPattern' | Should -Be '1'
        Get-NicValue $pc '*PMARPOffload' | Should -Be '1'
        $r[1].Before | Should -Be 'already-right'
        $r[1].Writes.Count | Should -Be 0
    }

    It 'leaves out adapters that are not present, which can share one device id' {
        $props = @{ '*WakeOnMagicPacket' = @{ Value = 1; Valid = @('0', '1'); Default = '1' } }
        $pc = New-NicPc @(
            @{ Name = 'Wi-Fi'; Id = 'PCI\VEN_10EC&DEV_8922\1'; Medium = 9; Oper = 6; Props = $props }
            @{ Name = 'Wi-Fi 2'; Id = 'PCI\VEN_10EC&DEV_8922\1'; Medium = 9; Oper = 6; Props = $props })
        (Test-FpsRow 'adapters:wake_on_lan' $pc).Before | Should -Be 'not-applicable'
    }

    It 'does not apply when no adapter has a wake keyword' {
        $pc = New-NicPc @(@{ Name = 'Ethernet'; Id = 'PCI\VEN_14E4&DEV_16B1\1'; Props = @{ '*PMARPOffload' = @{ Value = 1; Valid = @('0', '1'); Default = '1' } } })
        (Test-FpsRow 'adapters:wake_on_lan' $pc).Before | Should -Be 'not-applicable'
    }
}

Describe 'adapters:<Name>' -ForEach @(
    @{ Name = 'uapsd'; Keyword = 'uAPSDSupport' }
    @{ Name = 'wifi_channel_width_24'; Keyword = 'ChannelWidth24' }
    @{ Name = 'wifi_channel_width_5'; Keyword = 'ChannelWidth52' }
    @{ Name = 'wifi_fat_channel_intolerant'; Keyword = 'FatChannelIntolerant' }
) {
    It 'resets a value that left the driver default, whatever that default is' {
        $pc = New-NicPc @(
            @{ Name = 'Wi-Fi'; Id = 'PCI\VEN_8086&DEV_2725\1'; Medium = 9; Props = @{ $Keyword = @{ Value = 1; Valid = @('0', '1'); Default = '0' } } }
            @{ Name = 'Wi-Fi 2'; Id = 'PCI\VEN_8086&DEV_7A70\2'; Medium = 9; Props = @{ $Keyword = @{ Value = 1; Valid = @('0', '1'); Default = '1' } } })
        $r = @(Test-FpsRow "adapters:$Name" $pc)
        $r.Count | Should -Be 2
        $r[0].Target | Should -Be '0'
        $r[0].Before | Should -Be 'will-fix'
        $r[0].Writes | Should -Be @($reset)
        $r[0].After | Should -Be 'already-right'
        $r[0].Reverted | Should -Be 'skipped'
        Get-NicValue $pc $Keyword | Should -Be '0'
        $r[1].Target | Should -Be '1'
        $r[1].Before | Should -Be 'already-right'
        $r[1].Writes.Count | Should -Be 0
    }

    It 'does not apply when the driver has no such keyword or publishes no default' {
        $pc = New-NicPc @(
            @{ Name = 'Ethernet'; Id = 'PCI\VEN_10EC&DEV_8125\1'; Props = @{ '*EEE' = @{ Value = 1; Valid = @('0', '1'); Default = '1' } } }
            @{ Name = 'Wi-Fi'; Id = 'PCI\VEN_14C3&DEV_0616\2'; Medium = 9; Props = @{ $Keyword = @{ Value = 1; Valid = @('0', '1') } } })
        (Test-FpsRow "adapters:$Name" $pc).Before | Should -Be 'not-applicable'
    }
}

Describe 'adapters:wifi_transmit_power' {
    It 'writes the highest value of the driver''s own list and resets to the driver default' {
        $pc = New-NicPc @(
            @{ Name = 'Wi-Fi'; Id = 'PCI\VEN_8086&DEV_2725\1'; Medium = 9; Props = @{ 'IbssTxPower' = @{ Value = 50; Valid = @('0', '25', '50', '75', '100'); Default = '100' } } }
            @{ Name = 'Wi-Fi 2'; Id = 'PCI\VEN_8086&DEV_7A70\2'; Medium = 9; Props = @{ 'IbssTxPower' = @{ Value = 4; Valid = @('0', '1', '2', '3', '4'); Default = '4' } } })
        $r = @(Test-FpsRow 'adapters:wifi_transmit_power' $pc)
        $r.Count | Should -Be 2
        $r[0].Target | Should -Be '100'
        $r[0].Before | Should -Be 'will-fix'
        $r[0].Writes | Should -Be @("$set 100")
        $r[0].After | Should -Be 'already-right'
        $r[0].RevertWrites | Should -Be @($reset)
        $r[0].Final | Should -Be 'already-right'
        Get-NicValue $pc 'IbssTxPower' | Should -Be '100'
        $r[1].Target | Should -Be '4'
        $r[1].Before | Should -Be 'already-right'
        $r[1].Writes.Count | Should -Be 0
    }

    It 'does not apply when the driver has no such keyword' {
        $pc = New-NicPc @(@{ Name = 'Wi-Fi'; Id = 'PCI\VEN_14C3&DEV_0616\1'; Medium = 9; Props = @{ 'RoamAggressiveness' = @{ Value = 2; Valid = @('0', '1', '2'); Default = '2' } } })
        (Test-FpsRow 'adapters:wifi_transmit_power' $pc).Before | Should -Be 'not-applicable'
    }

    It 'reads negative values of the driver''s list the same under a culture with another minus sign' {
        # The driver writes '-1' whatever the Windows language; a culture whose
        # negative sign is not '-' must not make the list read as empty (gate LN8).
        $pc = New-NicPc @(@{ Name = 'Wi-Fi'; Id = 'PCI\VEN_8086&DEV_2725\1'; Medium = 9; Props = @{ 'IbssTxPower' = @{ Value = -2; Valid = @('-2', '-1'); Default = '-1' } } })
        $before = [Threading.Thread]::CurrentThread.CurrentCulture
        $other = $before.Clone()
        $other.NumberFormat.NegativeSign = '~'
        [Threading.Thread]::CurrentThread.CurrentCulture = $other
        try { $r = @(Test-FpsRow 'adapters:wifi_transmit_power' $pc) }
        finally { [Threading.Thread]::CurrentThread.CurrentCulture = $before }
        $r.Count | Should -Be 1
        $r[0].Before | Should -Be 'will-fix'
        $r[0].Target | Should -Be '-1'
    }
}
