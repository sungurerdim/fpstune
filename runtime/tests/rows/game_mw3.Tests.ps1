# Row tests of tweaks/game_mw3 (unit G9 of #129). ASCII only.
#
# The rows call the game config module. Here they call the real one, on files
# under $TestDrive laid out the way MW3 (cod23) lays them out. The key lines
# are written by this file from the key names the rows carry: no retail file
# was at hand, so these tests prove the row logic, not the key names.
BeforeAll {
    . (Join-Path $PSScriptRoot 'RowTest.ps1')

    # The module runs in a module of its own: the fakes Test-FpsRow hands a
    # row would otherwise replace the functions the module calls inside.
    $script:gc = New-Module -Name FpsGameConfigMw3Rows -ArgumentList (Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'GameConfig.ps1') -ScriptBlock {
        param($File)
        . $File
        $script:testUser = $null
        $script:testProcesses = @()
        function Get-FpsGameFolder {
            param([string]$Name)
            switch -CaseSensitive ($Name) {
                'UserProfile' { $script:testUser }
                'MyDocuments' { Join-Path $script:testUser 'Documents' }
                'LocalApplicationData' { Join-Path $script:testUser 'Local' }
                'ApplicationData' { Join-Path $script:testUser 'Roaming' }
            }
        }
        function Get-FpsGameProcessList { foreach ($name in $script:testProcesses) { [pscustomobject]@{ Name = $name; Path = $null } } }
        function Get-FpsGameRegistryValue { $null }
        function Set-TestMachine {
            param([string]$User, [string[]]$Running)
            $script:testUser = $User
            $script:testProcesses = @($Running)
        }
    }

    $script:utf8 = New-Object Text.UTF8Encoding($false)
    function script:Read-Text([string]$Path) { [IO.File]::ReadAllText($Path, $script:utf8) }

    # A PC with MW3's files. -Options is the text of the options file ($null:
    # the game is not there); -Profiles maps an account folder to its text.
    function script:New-Mw3Pc {
        param([AllowNull()][string]$Options, [hashtable]$Profiles = @{}, [string[]]$Running = @())
        $user = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
        $players = Join-Path (Join-Path (Join-Path $user 'Documents') 'Call of Duty') 'players'
        [void][IO.Directory]::CreateDirectory($players)
        $state = @{ Options = $null; Profiles = @{} }
        if ($PSBoundParameters.ContainsKey('Options') -and $null -ne $Options) {
            $state.Options = Join-Path $players 'options.4.cod23.cst'
            [IO.File]::WriteAllText($state.Options, $Options, $script:utf8)
            $state.Options = (Get-Item -LiteralPath $state.Options).FullName
        }
        foreach ($account in $Profiles.Keys) {
            $folder = Join-Path $players $account
            [void][IO.Directory]::CreateDirectory($folder)
            $file = Join-Path $folder 'gamerprofile.0.BASE.cst'
            [IO.File]::WriteAllText($file, $Profiles[$account], $script:utf8)
            $state.Profiles[$account] = (Get-Item -LiteralPath $file).FullName
        }
        & $script:gc Set-TestMachine -User $user -Running $Running
        New-FpsTestPc -State $state -Commands @{
            'Get-FpsGameValue'      = { param($Path, $Format, $Key, [switch]$ScopeOptional) & $script:gc Get-FpsGameValue -Path $Path -Format $Format -Key $Key -ScopeOptional:$ScopeOptional }
            'Set-FpsGameValue'      = { param($Path, $Format, $Key, $Value, $Game, [switch]$ScopeOptional) & $script:gc Set-FpsGameValue -Path $Path -Format $Format -Key $Key -Value $Value -Game $Game -ScopeOptional:$ScopeOptional }
            'Get-FpsMw3OptionsFile' = { & $script:gc Get-FpsMw3OptionsFile }
            'Get-FpsMw3ProfileFile' = { & $script:gc Get-FpsMw3ProfileFile }
        }
    }

    function script:New-OptionsText([string]$Key, [string]$Value, [string]$Scope = '0.0') {
        "// options`r`nRendererWorkerCount:0.0 = `"7`" // -1 to 16`r`n${Key}:$Scope = `"$Value`"`r`nVideoMemoryScale:0.0 = `"0.800000`"`r`n"
    }
}

Describe 'game_mw3 gamerprofile rows' {
    It '<Row>: puts the game default back in every account file, in both schemas' -ForEach @(
        @{ Row = 'mouse_vertical_sensibility'; Key = 'MouseVerticalSensibility'; Drift = '1.250000'; Stock = '1.000000'; Value = '1'; Range = '0.010000 to 10.000000' }
        @{ Row = 'mouse_acceleration'; Key = 'MouseAcceleration'; Drift = '2.500000'; Stock = '0.000000'; Value = '0'; Range = '0.000000 to 10.000000' }
        @{ Row = 'mouse_filter'; Key = 'MouseFilter'; Drift = '0.300000'; Stock = '0.000000'; Value = '0'; Range = '0.000000 to 10.000000' }
        @{ Row = 'mouse_smoothing'; Key = 'MouseSmoothing'; Drift = 'true'; Stock = 'false'; Value = 'false'; Range = 'one of false, true' }
    ) {
        $new = "Other@0 = 5 // 0 to 9`n$Key@0 = {0} // $Range`nLast@0 = x`n"
        $old = "Other@ 5 // 0 to 9`r`n$Key@ {0} // $Range`r`n"
        $pc = New-Mw3Pc -Options (New-OptionsText 'VSync' 'false') -Profiles @{ '1001' = ($new -f $Drift); '2002' = ($old -f $Drift) }
        $results = @(Test-FpsRow "game_mw3:$Row" $pc | Sort-Object Instance)
        $results.Instance | Should -Be @('1001', '2002')
        foreach ($r in $results) {
            $r.Before | Should -Be 'will-fix'
            $r.Writes | Should -Be @("call Set-FpsGameValue -Path $($pc.State.Profiles[$r.Instance]) -Format line -Key $Key@0 -Value $Value -Game mw3 -ScopeOptional True")
            $r.Applied | Should -Be 'fixed'
            $r.After | Should -Be 'already-right'
            $r.Reverted | Should -Be 'skipped'
        }
        Read-Text $pc.State.Profiles['1001'] | Should -BeExactly ($new -f $Stock)
        Read-Text $pc.State.Profiles['2002'] | Should -BeExactly ($old -f $Stock)
    }

    It 'leaves an account file that is already right alone' {
        $text = "MouseAcceleration@0 = 0.000000 // 0.000000 to 10.000000`n"
        $pc = New-Mw3Pc -Options (New-OptionsText 'VSync' 'false') -Profiles @{ '1001' = $text }
        $r = Test-FpsRow 'game_mw3:mouse_acceleration' $pc
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
        Read-Text $pc.State.Profiles['1001'] | Should -BeExactly $text
    }

    It 'lists only the account files that hold the key, and never adds it' {
        $without = "Other@0 = 5 // 0 to 9`n"
        $pc = New-Mw3Pc -Options (New-OptionsText 'VSync' 'false') -Profiles @{ '1001' = $without; '2002' = "MouseFilter@0 = 1.000000 // 0.000000 to 10.000000`n" }
        $results = @(Test-FpsRow 'game_mw3:mouse_filter' $pc)
        $results.Instance | Should -Be @('2002')
        Read-Text $pc.State.Profiles['1001'] | Should -BeExactly $without
    }

    It 'is not applicable when <Case>' -ForEach @(
        @{ Case = 'no account file holds the key'; Options = 'x'; Profiles = @{ '1001' = "Other@0 = 5`n" } }
        @{ Case = 'there is no account folder'; Options = 'x'; Profiles = @{} }
        @{ Case = 'the game is not there'; Options = $null; Profiles = @{} }
    ) {
        $pc = New-Mw3Pc -Options $Options -Profiles $Profiles
        $r = Test-FpsRow 'game_mw3:mouse_smoothing' $pc
        $r.Before | Should -Be 'not-applicable'
        $pc.Log.Count | Should -Be 0
    }

    It 'belongs to the signed-in user: another account that approved gets nothing' {
        $pc = New-Mw3Pc -Options 'x' -Profiles @{ '1001' = "MouseSmoothing@0 = true // one of false, true`n" }
        $r = Test-FpsRow 'game_mw3:mouse_smoothing' $pc -OtherUser
        $r.Before | Should -Be 'not-applicable'
        $r.Reason | Should -Be 'other-user'
    }

    It 'writes nothing while the game runs' {
        $text = "MouseSmoothing@0 = true // one of false, true`n"
        $pc = New-Mw3Pc -Options 'x' -Profiles @{ '1001' = $text } -Running 'cod23-cod'
        $r = Test-FpsRow 'game_mw3:mouse_smoothing' $pc
        $r.Before | Should -Be 'will-fix'
        $r.Applied | Should -Be 'failed'
        Read-Text $pc.State.Profiles['1001'] | Should -BeExactly $text
    }

    It 'reads a file that holds the key twice as unreadable' {
        $pc = New-Mw3Pc -Options 'x' -Profiles @{ '1001' = "MouseFilter@0 = 1.000000`nMouseFilter@0 = 0.000000`n" }
        $r = Test-FpsRow 'game_mw3:mouse_filter' $pc
        $r.Before | Should -Be 'unreadable'
        $pc.Log.Count | Should -Be 0
    }

    It 'fov: is a manual step, shown only where the game has a profile' {
        $pc = New-Mw3Pc -Options 'x' -Profiles @{ '1001' = "Fov@0 = 90.000000 // 60.000000 to 120.000000`n" }
        (Test-FpsRow 'game_mw3:fov' $pc).Before | Should -Be 'manual'
        (Test-FpsRow 'game_mw3:fov' (New-Mw3Pc -Options $null)).Before | Should -Be 'not-applicable'
        $pc.Log.Count | Should -Be 0
    }
}

Describe 'game_mw3 options rows' {
    It '<Row>: writes <To> and takes it back' -ForEach @(
        @{ Row = 'depth_of_field'; Key = 'DepthOfField'; Stock = 'true'; To = 'false' }
        @{ Row = 'weapon_motion_blur'; Key = 'WeaponMotionBlur'; Stock = 'true'; To = 'false' }
        @{ Row = 'shadow_quality'; Key = 'ShadowQuality'; Stock = 'High'; To = 'Low' }
        @{ Row = 'volumetric_quality'; Key = 'VolumetricQuality'; Stock = 'QUALITY_HIGH'; To = 'QUALITY_LOW' }
        @{ Row = 'particle_quality'; Key = 'ParticleQuality'; Stock = 'medium'; To = 'low' }
        @{ Row = 'ssao'; Key = 'SSAOTechnique'; Stock = 'GTAO'; To = 'Off' }
        @{ Row = 'ssr'; Key = 'SSRMode'; Stock = 'Deferred LQ'; To = 'Off' }
        @{ Row = 'deferred_physics'; Key = 'DeferredPhysics'; Stock = 'Medium Quality'; To = 'Low Quality' }
        @{ Row = 'shader_quality'; Key = 'ShaderQuality'; Stock = 'Default'; To = 'Low' }
        @{ Row = 'reflection_probe_half_res'; Key = 'ReflectionProbeHalfResolution'; Stock = 'false'; To = 'true' }
    ) {
        $text = New-OptionsText $Key $Stock
        $pc = New-Mw3Pc -Options $text
        $call = "call Set-FpsGameValue -Path $($pc.State.Options) -Format cst -Key $Key -Value {0} -Game mw3"
        $r = Test-FpsRow "game_mw3:$Row" $pc
        $r.Before | Should -Be 'will-fix'
        $r.Writes | Should -Be @($call -f $To)
        $r.After | Should -Be 'already-right'
        $r.Reverted | Should -Be 'reverted'
        $r.RevertWrites | Should -Be @($call -f $Stock)
        $r.Final | Should -Be 'will-fix'
        # Back at the game default, every other byte as it was.
        Read-Text $pc.State.Options | Should -BeExactly $text

        $right = New-Mw3Pc -Options (New-OptionsText $Key $To)
        $r = Test-FpsRow "game_mw3:$Row" $right
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
    }

    It '<Row>: is a guard that puts <Stock> back' -ForEach @(
        @{ Row = 'dlss_frame_generation'; Key = 'DLSSFrameGeneration'; Drift = 'true'; Stock = 'false' }
        @{ Row = 'fsr_frame_interpolation'; Key = 'FSRFrameInterpolation'; Drift = 'true'; Stock = 'false' }
        @{ Row = 'hw_change_detection'; Key = 'DisableHWChangeDetection'; Drift = 'true'; Stock = 'false' }
        @{ Row = 'detail_quality'; Key = 'ModelQuality'; Drift = 'Low Quality'; Stock = 'Medium Quality' }
        @{ Row = 'persistent_effects'; Key = 'PersistentDamageLayer'; Drift = 'false'; Stock = 'true' }
        @{ Row = 'bullet_impacts'; Key = 'BulletImpacts'; Drift = 'false'; Stock = 'true' }
        @{ Row = 'fps_cap_out_of_focus'; Key = 'MaxFpsOutOfFocus'; Drift = '200'; Stock = '30' }
        @{ Row = 'vsync_menu'; Key = 'VSyncInMenu'; Drift = 'disabled'; Stock = '100%' }
        @{ Row = 'tessellation'; Key = 'Tessellation'; Drift = '2_All'; Stock = '0_Off' }
        @{ Row = 'path_tracing'; Key = 'PathTracing'; Drift = 'true'; Stock = 'false' }
        @{ Row = 'water_wave_wetness'; Key = 'WaterWaveWetness'; Drift = 'true'; Stock = 'false' }
        @{ Row = 'water_caustics'; Key = 'WaterCausticsMode'; Drift = 'High Quality'; Stock = 'Off' }
    ) {
        $pc = New-Mw3Pc -Options (New-OptionsText $Key $Drift)
        $r = Test-FpsRow "game_mw3:$Row" $pc
        $r.Before | Should -Be 'will-fix'
        $r.Writes | Should -Be @("call Set-FpsGameValue -Path $($pc.State.Options) -Format cst -Key $Key -Value $Stock -Game mw3")
        $r.After | Should -Be 'already-right'
        $r.Reverted | Should -Be 'skipped'
        Read-Text $pc.State.Options | Should -BeExactly (New-OptionsText $Key $Stock)

        $right = New-Mw3Pc -Options (New-OptionsText $Key $Stock)
        $r = Test-FpsRow "game_mw3:$Row" $right
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
    }

    It 'finds the key under whatever scope the file holds it' {
        $pc = New-Mw3Pc -Options (New-OptionsText 'DLSSFrameGeneration' 'true' '1.1')
        $r = Test-FpsRow 'game_mw3:dlss_frame_generation' $pc
        $r.After | Should -Be 'already-right'
        Read-Text $pc.State.Options | Should -BeExactly (New-OptionsText 'DLSSFrameGeneration' 'false' '1.1')
    }

    It 'is not applicable when <Case>, and never adds the key' -ForEach @(
        @{ Case = 'the file lacks the key'; Options = "// options`r`nVSync:0.0 = `"false`"`r`n" }
        @{ Case = 'the game is not there'; Options = $null }
    ) {
        $pc = New-Mw3Pc -Options $Options
        $r = Test-FpsRow 'game_mw3:dlss_frame_generation' $pc
        $r.Before | Should -Be 'not-applicable'
        $pc.Log.Count | Should -Be 0
        if ($Options) { Read-Text $pc.State.Options | Should -BeExactly $Options }
    }

    It 'reads a key held under two scopes as unreadable' {
        $pc = New-Mw3Pc -Options "DLSSFrameGeneration:0.0 = `"true`"`r`nDLSSFrameGeneration:1.0 = `"false`"`r`n"
        $r = Test-FpsRow 'game_mw3:dlss_frame_generation' $pc
        $r.Before | Should -Be 'unreadable'
        $pc.Log.Count | Should -Be 0
    }

    It 'writes nothing while the game runs' {
        $text = New-OptionsText 'DLSSFrameGeneration' 'true'
        $pc = New-Mw3Pc -Options $text -Running 'cod23-cod'
        $r = Test-FpsRow 'game_mw3:dlss_frame_generation' $pc
        $r.Before | Should -Be 'will-fix'
        $r.Applied | Should -Be 'failed'
        Read-Text $pc.State.Options | Should -BeExactly $text
    }

    It 'belongs to the signed-in user: another account that approved gets nothing' {
        $pc = New-Mw3Pc -Options (New-OptionsText 'DLSSFrameGeneration' 'true')
        $r = Test-FpsRow 'game_mw3:dlss_frame_generation' $pc -OtherUser
        $r.Before | Should -Be 'not-applicable'
        $r.Reason | Should -Be 'other-user'
    }
}
