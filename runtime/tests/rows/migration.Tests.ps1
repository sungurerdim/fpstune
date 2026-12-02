# Rows that clean up after the old exe (#132 M2-M4). ASCII only.
# The helper and its use: RowTest.ps1.
#
# cleanup:fpstune_leftovers deletes in a folder below Pester's $TestDrive only.
BeforeAll {
    . (Join-Path $PSScriptRoot 'RowTest.ps1')

    function script:Join-Parts {
        $path = [string]$args[0]
        for ($i = 1; $i -lt $args.Count; $i++) { $path = Join-Path $path ([string]$args[$i]) }
        $path
    }

    function script:New-TestFile([string]$Path, [int]$Bytes) {
        $folder = Split-Path -Parent $Path
        if (-not (Test-Path -LiteralPath $folder)) { New-Item -ItemType Directory -Path $folder -Force | Out-Null }
        [IO.File]::WriteAllBytes($Path, (New-Object byte[] $Bytes))
        $Path
    }

    function script:New-TestLink([string]$Path, [string]$Target) {
        $kind = if ($env:OS -ceq 'Windows_NT') { 'Junction' } else { 'SymbolicLink' }
        New-Item -ItemType $kind -Path $Path -Value $Target | Out-Null
    }

    # A made-up profile folder; State.Running names the processes that run.
    function script:New-ProfilePc([string]$Profile, [hashtable]$Registry = @{}, [string[]]$Running = @()) {
        New-FpsTestPc -Registry $Registry -Env @{ USERPROFILE = $Profile } -Folders @($Profile) -State @{ Running = $Running } -Commands @{
            'Get-Process' = { param($Name) if ($FpsPc.State.Running -contains $Name) { [pscustomobject]@{ Id = 7 } } }
        }
    }

    function script:New-Profile {
        $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $root -Force | Out-Null
        $root
    }

    function script:Get-DeleteLines([string[]]$Paths) { @($Paths | ForEach-Object { "delete $_" } | Sort-Object) }

    # The four rules the old tree made (mw3_nat_firewall_toggle), as the
    # firewall cmdlets report them: Direction 1 in, 2 out; Action 2 allow;
    # Profile 0 any. The id of a rule the old tree made is a new GUID.
    $script:udpPorts = @('3074', '4380', '27000-27036', '28950')
    $script:tcpPorts = @('3074', '3075', '27015-27030', '27036-27037')
    function script:New-Rule([int]$Direction, [string]$Protocol, [string[]]$Ports, [int]$Action = 2, [int]$Profile = 0, [string]$Program = 'Any') {
        $rule = @{ Name = '{' + [guid]::NewGuid().ToString() + '}'; Direction = $Direction; Action = $Action; Profile = $Profile; Protocol = $Protocol; Program = $Program; Local = 'Any'; Remote = 'Any' }
        if ($Direction -eq 1) { $rule.Local = $Ports } else { $rule.Remote = $Ports }
        $rule
    }
    function script:Get-OldRules {
        @((New-Rule 1 'UDP' $script:udpPorts), (New-Rule 2 'UDP' $script:udpPorts), (New-Rule 1 'TCP' $script:tcpPorts), (New-Rule 2 'TCP' $script:tcpPorts))
    }
    function script:New-FirewallPc([hashtable[]]$Rules) {
        New-FpsTestPc -State @{ Rules = $Rules } -Commands @{
            'Get-NetFirewallPortFilter'        = { param($Protocol) $FpsPc.State.Rules | Where-Object { $Protocol -ccontains $_.Protocol } | ForEach-Object { [pscustomobject]@{ InstanceID = $_.Name; Protocol = $_.Protocol; LocalPort = $_.Local; RemotePort = $_.Remote } } }
            'Get-NetFirewallRule'              = { param($AssociatedNetFirewallPortFilter) $FpsPc.State.Rules | Where-Object { $_.Name -ceq $AssociatedNetFirewallPortFilter.InstanceID } | ForEach-Object { [pscustomobject]@{ Name = $_.Name; Direction = $_.Direction; Action = $_.Action; Profile = $_.Profile } } }
            'Get-NetFirewallApplicationFilter' = { param($AssociatedNetFirewallRule) $FpsPc.State.Rules | Where-Object { $_.Name -ceq $AssociatedNetFirewallRule.Name } | ForEach-Object { [pscustomobject]@{ Program = $_.Program } } }
            'Remove-NetFirewallRule'           = { param($Name) $FpsPc.State.Rules = @($FpsPc.State.Rules | Where-Object { $_.Name -cne $Name }) }
        }
    }

    $script:schemes = 'HKLM:\SYSTEM\CurrentControlSet\Control\Power\User\PowerSchemes'
    $script:stock = @('381b4222-f694-41f0-9685-ff5bb260df2e', '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c', 'a1841308-3541-4fab-bc81-f71556f20b4a')
    function script:Get-SchemeRegistry([string[]]$Guids, [string]$Active) {
        $table = @{ $script:schemes = @{ ActivePowerScheme = $Active } }
        foreach ($guid in $Guids) { $table["$($script:schemes)\$guid"] = @{} }
        $table
    }
}

Describe 'cleanup:fpstune_leftovers (M2)' {
    It 'deletes the old folder and the spare exe, and exactly what it measured' {
        $home1 = New-Profile
        $old = @(
            (New-TestFile (Join-Parts $home1 '.fpstune' 'logs' 'operations.log') 100),
            (New-TestFile (Join-Parts $home1 '.fpstune' 'headroom.json') 24),
            (New-TestFile (Join-Parts $home1 '.fpstune' 'tools' 'scene' 'big.bin') 900),
            (New-TestFile (Join-Parts $home1 'Desktop' 'fpstune.exe.old') 500),
            (New-TestFile (Join-Parts $home1 'Downloads' 'fpstune.exe.old') 300)
        )
        $folders = @((Join-Parts $home1 '.fpstune'), (Join-Parts $home1 '.fpstune' 'logs'), (Join-Parts $home1 '.fpstune' 'tools'), (Join-Parts $home1 '.fpstune' 'tools' 'scene'))
        $kept = @(
            (New-TestFile (Join-Parts $home1 'Desktop' 'fpstune.exe') 700),
            (New-TestFile (Join-Parts $home1 'Documents' 'fpstune.exe.old') 60),
            (New-TestFile (Join-Parts $home1 'Downloads' 'deep' 'fpstune.exe.old') 60),
            (New-TestFile (Join-Parts $home1 '.fpstune-notes' 'mine.txt') 60)
        )

        $r = Test-FpsRow 'cleanup:fpstune_leftovers' (New-ProfilePc $home1)
        $r.Before | Should -Be 'cleanup'
        $r.Current | Should -Be '1824'
        $r.Applied | Should -Be 'fixed'
        @($r.Writes | Sort-Object) | Should -Be (Get-DeleteLines ($old + $folders))
        $r.After | Should -Be 'already-right'
        $r.Reverted | Should -BeNullOrEmpty
        Test-Path -LiteralPath (Join-Parts $home1 '.fpstune') | Should -BeFalse
        foreach ($path in $kept) { Test-Path -LiteralPath $path | Should -BeTrue }
    }

    It 'deletes a folder before the folder that holds it' {
        $home1 = New-Profile
        $null = New-TestFile (Join-Parts $home1 '.fpstune' 'a' 'b' 'c.txt') 1
        $r = Test-FpsRow 'cleanup:fpstune_leftovers' (New-ProfilePc $home1)
        $top = Join-Parts $home1 '.fpstune'
        $r.Writes | Should -Be @("delete $(Join-Parts $top 'a' 'b' 'c.txt')", "delete $(Join-Parts $top 'a' 'b')", "delete $(Join-Parts $top 'a')", "delete $top")
    }

    It 'finds the spare exe on a desktop and a downloads folder that were moved' {
        $home1 = New-Profile
        $desk = Join-Parts $home1 'Cloud' 'Desktop'
        $down = Join-Parts $home1 'Big' 'Downloads'
        $old = @((New-TestFile (Join-Parts $desk 'fpstune.exe.old') 10), (New-TestFile (Join-Parts $down 'fpstune.exe.old') 20))
        $pc = New-ProfilePc $home1 @{ 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders' = @{ Desktop = $desk; '{374DE290-123F-4565-9164-39C4925E467B}' = $down } }
        $r = Test-FpsRow 'cleanup:fpstune_leftovers' $pc
        $r.Current | Should -Be '30'
        @($r.Writes | Sort-Object) | Should -Be (Get-DeleteLines $old)
    }

    It 'follows no link: it deletes the files, keeps the folders and never leaves the old folder' {
        $home1 = New-Profile
        $file = New-TestFile (Join-Parts $home1 '.fpstune' 'logs' 'operations.log') 100
        $outside = New-TestFile (Join-Parts $home1 'Documents' 'thesis.docx') 900
        New-TestLink (Join-Parts $home1 '.fpstune' 'docs') (Join-Parts $home1 'Documents')
        $r = Test-FpsRow 'cleanup:fpstune_leftovers' (New-ProfilePc $home1)
        $r.Current | Should -Be '100'
        @($r.Writes) | Should -Be (Get-DeleteLines @($file))
        Test-Path -LiteralPath $outside | Should -BeTrue
        Test-Path -LiteralPath (Join-Parts $home1 '.fpstune' 'logs') | Should -BeTrue
    }

    It 'leaves an old folder that is itself a link alone' {
        $home1 = New-Profile
        $outside = New-TestFile (Join-Parts $home1 'Documents' 'thesis.docx') 900
        New-TestLink (Join-Parts $home1 '.fpstune') (Join-Parts $home1 'Documents')
        $r = Test-FpsRow 'cleanup:fpstune_leftovers' (New-ProfilePc $home1)
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
        Test-Path -LiteralPath $outside | Should -BeTrue
    }

    It 'has nothing to do on a PC the old app never ran on' {
        $home1 = New-Profile
        $null = New-TestFile (Join-Parts $home1 'Desktop' 'game.lnk') 10
        $r = Test-FpsRow 'cleanup:fpstune_leftovers' (New-ProfilePc $home1)
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
    }

    It 'is not applicable while the old app runs, or when another account approved' {
        $home1 = New-Profile
        $null = New-TestFile (Join-Parts $home1 '.fpstune' 'config.yaml') 10
        (Test-FpsRow 'cleanup:fpstune_leftovers' (New-ProfilePc $home1 -Running @('fpstune'))).Before | Should -Be 'not-applicable'
        (Test-FpsRow 'cleanup:fpstune_leftovers' (New-ProfilePc $home1) -OtherUser).Before | Should -Be 'not-applicable'
        Test-Path -LiteralPath (Join-Parts $home1 '.fpstune' 'config.yaml') | Should -BeTrue
    }

    It 'is not in the default set and asks before it deletes' {
        $row = Get-Content -Raw -LiteralPath (Join-Path $script:FpsRowRepo 'tweaks/cleanup/fpstune_leftovers.json') | ConvertFrom-Json
        $row.default | Should -BeFalse
        $row.caution | Should -Be 'destructive'
    }
}

Describe 'network:mw3_firewall_rules (guard, M4)' {
    It 'removes the four rules the old tree made, by their ids' {
        $rules = @(Get-OldRules)
        $pc = New-FirewallPc $rules
        $r = Test-FpsRow 'network:mw3_firewall_rules' $pc
        $r.Before | Should -Be 'will-fix'
        $r.Current | Should -Be '4'
        @($r.Writes | Sort-Object) | Should -Be @($rules | ForEach-Object { "call Remove-NetFirewallRule -Name $($_.Name) -PolicyStore PersistentStore" } | Sort-Object)
        $r.After | Should -Be 'already-right'
        $r.Reverted | Should -Be 'skipped'
        $pc.State.Rules.Count | Should -Be 0
    }

    It 'removes the one rule that is left of the four' {
        $rule = New-Rule 2 'TCP' $script:tcpPorts
        $r = Test-FpsRow 'network:mw3_firewall_rules' (New-FirewallPc @($rule))
        $r.Before | Should -Be 'will-fix'
        $r.Writes | Should -Be @("call Remove-NetFirewallRule -Name $($rule.Name) -PolicyStore PersistentStore")
    }

    It 'finds the ports in any order' {
        $rule = New-Rule 1 'UDP' @('28950', '27000-27036', '4380', '3074')
        (Test-FpsRow 'network:mw3_firewall_rules' (New-FirewallPc @($rule))).Before | Should -Be 'will-fix'
    }

    It 'has nothing to do without the rules' {
        $r = Test-FpsRow 'network:mw3_firewall_rules' (New-FirewallPc @())
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
    }

    It 'keeps a rule that <Case>' -ForEach @(
        @{ Case = 'names a program'; Rule = { New-Rule 1 'UDP' $script:udpPorts -Program 'game.exe' } }
        @{ Case = 'blocks'; Rule = { New-Rule 1 'UDP' $script:udpPorts -Action 4 } }
        @{ Case = 'covers one network profile only'; Rule = { New-Rule 2 'TCP' $script:tcpPorts -Profile 2 } }
        @{ Case = 'opens one port more'; Rule = { New-Rule 1 'UDP' ($script:udpPorts + '3075') } }
        @{ Case = 'opens one port fewer'; Rule = { New-Rule 1 'TCP' @('3074', '3075') } }
        @{ Case = 'has the UDP ports on TCP'; Rule = { New-Rule 1 'TCP' $script:udpPorts } }
        @{ Case = 'is inbound with the ports on the remote side'; Rule = { $x = New-Rule 2 'UDP' $script:udpPorts; $x.Direction = 1; $x } }
    ) {
        $pc = New-FirewallPc @(& $Rule)
        $r = Test-FpsRow 'network:mw3_firewall_rules' $pc
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
        $pc.State.Rules.Count | Should -Be 1
    }

    It 'removes only the old rules among others' {
        $mine = New-Rule 1 'UDP' $script:udpPorts -Program 'game.exe'
        $pc = New-FirewallPc (@(Get-OldRules) + $mine)
        $r = Test-FpsRow 'network:mw3_firewall_rules' $pc
        $r.Writes.Count | Should -Be 4
        @($pc.State.Rules | ForEach-Object { $_.Name }) | Should -Be @($mine.Name)
    }
}

Describe 'power:old_fps_balanced_plan (manual, M3)' {
    BeforeAll { $script:copy = '4d5a8c1e-9b0f-4c63-a1d2-0e6f7b8c9d10' }

    It 'is a manual step when the old app ran here and a plan that is not from Windows exists (<Case>)' -ForEach @(
        @{ Case = 'the plan is active'; Active = '4d5a8c1e-9b0f-4c63-a1d2-0e6f7b8c9d10' }
        @{ Case = 'the plan is not active'; Active = '381b4222-f694-41f0-9685-ff5bb260df2e' }
    ) {
        $home1 = New-Profile
        $null = New-TestFile (Join-Parts $home1 '.fpstune' 'config.yaml') 10
        $pc = New-ProfilePc $home1 (Get-SchemeRegistry ($script:stock + $script:copy) $Active)
        $r = Test-FpsRow 'power:old_fps_balanced_plan' $pc
        $r.Before | Should -Be 'manual'
        $r.Applied | Should -BeNullOrEmpty
        $pc.Log.Count | Should -Be 0
    }

    It 'is hidden when <Case>' -ForEach @(
        @{ Case = 'only the plans of Windows exist'; Folder = $true; Extra = @() }
        @{ Case = 'the plans of Windows are spelled in capitals'; Folder = $true; Extra = @(); Upper = $true }
        @{ Case = 'the old app never ran here'; Folder = $false; Extra = @('4d5a8c1e-9b0f-4c63-a1d2-0e6f7b8c9d10') }
    ) {
        $home1 = New-Profile
        if ($Folder) { $null = New-TestFile (Join-Parts $home1 '.fpstune' 'config.yaml') 10 }
        $guids = @($script:stock + $Extra)
        if ($Upper) { $guids = @($guids | ForEach-Object { $_.ToUpperInvariant() }) }
        $pc = New-ProfilePc $home1 (Get-SchemeRegistry $guids $script:stock[0])
        (Test-FpsRow 'power:old_fps_balanced_plan' $pc).Before | Should -Be 'not-applicable'
    }

    It 'is hidden when another account approved the elevation' {
        $home1 = New-Profile
        $null = New-TestFile (Join-Parts $home1 '.fpstune' 'config.yaml') 10
        $pc = New-ProfilePc $home1 (Get-SchemeRegistry ($script:stock + $script:copy) $script:copy)
        (Test-FpsRow 'power:old_fps_balanced_plan' $pc -OtherUser).Before | Should -Be 'not-applicable'
    }
}
