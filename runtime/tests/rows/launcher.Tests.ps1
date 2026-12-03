# Launcher rows (#129 L1): tweaks/background/steam_*.json. ASCII only.
#
# The rows call the game config module. The row helper has no fake for it, so
# each test hands the three functions a row uses to the real module, which
# works on a copy of a fixture file in TestDrive. The registry and the process
# list stay made up: nothing here reads or changes the machine.
BeforeAll {
    . (Join-Path $PSScriptRoot 'RowTest.ps1')
    . (Join-Path $PSScriptRoot '../../GameConfig.ps1')

    $script:fixtures = Join-Path $PSScriptRoot '../fixtures/launcher'
    $script:utf8 = New-Object Text.UTF8Encoding($false)
    $script:tab = [string][char]9
    $script:real = @{
        Get = Get-Command -Name Get-FpsGameValue -CommandType Function
        Set = Get-Command -Name Set-FpsGameValue -CommandType Function
    }
    $script:steamKey = 'InstallConfigStore,Software,Valve,Steam'

    # A made-up PC with Steam installed in TestDrive and $Fixture as its config.vdf.
    # Without -Fixture Steam is there but has no config file; -NoSteam leaves Steam out.
    function script:New-SteamPc([string]$Fixture, [string[]]$Running = @(), [switch]$NoSteam) {
        $root = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
        $script:steam = Join-Path $root 'Steam'
        $script:config = Join-Path (Join-Path $script:steam 'config') 'config.vdf'
        [void][IO.Directory]::CreateDirectory((Join-Path $script:steam 'config'))
        [IO.File]::WriteAllBytes((Join-Path $script:steam 'steam.exe'), [byte[]]@())
        if ($Fixture) {
            $text = [IO.File]::ReadAllText((Join-Path $script:fixtures $Fixture), $script:utf8).Replace("`r`n", "`n")
            [IO.File]::WriteAllText($script:config, $text, $script:utf8)
        }
        $script:running = $Running
        $state = @{ Steam = $script:steam; Real = $script:real }
        if ($NoSteam) { $state.Steam = $null }
        New-FpsTestPc -Folders @($root) -State $state -Commands @{
            'Get-FpsSteamLibrary' = { if ($FpsPc.State.Steam) { $FpsPc.State.Steam } }
            'Get-FpsGameValue'    = { param($Path, $Format, $Key) & $FpsPc.State.Real.Get -Path $Path -Format $Format -Key $Key }
            'Set-FpsGameValue'    = { param($Path, $Format, $Key, $Value, $Game, $InstallDir) & $FpsPc.State.Real.Set -Path $Path -Format $Format -Key $Key -Value $Value -Game $Game -InstallDir $InstallDir }
        }
    }

    function script:Get-ConfigText { [IO.File]::ReadAllText($script:config, $script:utf8) }
    function script:Get-Line([string]$Name, [string]$Value) { '"' + $Name + '"' + $script:tab + $script:tab + '"' + $Value + '"' }
}

Describe 'launcher rows' {
    BeforeEach {
        Mock Get-FpsGameProcessList { foreach ($name in $script:running) { [pscustomobject]@{ Name = $name; Path = $null } } }
    }

    Context '<Row>' -ForEach @(
        @{ Row = 'background:steam_downloads_during_gameplay'; Name = 'AllowDownloadsDuringGameplay'; Drift = '1'; Stock = '0' }
        @{ Row = 'background:steam_download_throttle'; Name = 'DownloadThrottleKbps'; Drift = '2000'; Stock = '0' }
    ) {
        It 'puts a changed value back to the Steam default and has no way back' {
            $pc = New-SteamPc 'steam_config.vdf'
            $before = Get-ConfigText
            $r = Test-FpsRow $Row $pc
            $r.Before | Should -Be 'will-fix'
            $r.Writes | Should -Be @("call Set-FpsGameValue -Path $($script:config) -Format keyvalues -Key $($script:steamKey),$Name -Value $Stock -Game steam -InstallDir $($script:steam)")
            $r.After | Should -Be 'already-right'
            $r.Reverted | Should -Be 'skipped'
            # One value changed; every other byte of the file stayed.
            Get-ConfigText | Should -BeExactly $before.Replace((Get-Line $Name $Drift), (Get-Line $Name $Stock))
        }

        It 'leaves a file that holds the default alone' {
            $pc = New-SteamPc 'steam_config.vdf'
            [IO.File]::WriteAllText($script:config, (Get-ConfigText).Replace((Get-Line $Name $Drift), (Get-Line $Name $Stock)), $script:utf8)
            $r = Test-FpsRow $Row $pc
            $r.Before | Should -Be 'already-right'
            $r.Writes.Count | Should -Be 0
        }

        It 'does not write while Steam runs' {
            $pc = New-SteamPc 'steam_config.vdf' -Running @('steam')
            $before = Get-ConfigText
            $r = Test-FpsRow $Row $pc
            $r.Before | Should -Be 'will-fix'
            $r.Applied | Should -Be 'failed'
            Get-ConfigText | Should -BeExactly $before
        }

        It 'is not applicable when <Case>' -ForEach @(
            @{ Case = 'Steam never wrote the key'; Fixture = 'steam_config_untouched.vdf'; NoSteam = $false }
            @{ Case = 'Steam has no config file'; Fixture = ''; NoSteam = $false }
            @{ Case = 'Steam is not installed'; Fixture = ''; NoSteam = $true }
        ) {
            $pc = New-SteamPc $Fixture -NoSteam:$NoSteam
            $r = Test-FpsRow $Row $pc
            $r.Before | Should -Be 'not-applicable'
            $pc.Log.Count | Should -Be 0
        }

        # G2r: Steam's folder is found through the launcher's record, the user's
        # own hive included, and other accounts can write in it.
        It 'is the user''s own state: not read or written when another account approved the elevation' {
            $pc = New-SteamPc 'steam_config.vdf'
            $before = Get-ConfigText
            $r = Test-FpsRow $Row $pc -OtherUser
            $r.Before | Should -Be 'not-applicable'
            $pc.Log.Count | Should -Be 0
            Get-ConfigText | Should -BeExactly $before
        }

        It 'reads unreadable, never right, when the file is broken' {
            $pc = New-SteamPc 'steam_config.vdf'
            [IO.File]::WriteAllText($script:config, (Get-ConfigText).TrimEnd().TrimEnd('}'), $script:utf8)
            $r = Test-FpsRow $Row $pc
            $r.Before | Should -Be 'unreadable'
            $pc.Log.Count | Should -Be 0
        }
    }

    It 'steam_download_throttle: reads the other spelling of no cap as right' {
        $pc = New-SteamPc 'steam_config.vdf'
        [IO.File]::WriteAllText($script:config, (Get-ConfigText).Replace((Get-Line 'DownloadThrottleKbps' '2000'), (Get-Line 'DownloadThrottleKbps' '-1')), $script:utf8)
        $r = Test-FpsRow 'background:steam_download_throttle' $pc
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
    }
}
