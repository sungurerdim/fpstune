# Rows of tweaks/game_mw4 (#129 G8). ASCII only. The helper and its use: RowTest.ps1.
#
# The rows run against the real game config module (runtime/GameConfig.ps1)
# and two made-up files under $TestDrive: one global file and one profile file
# per account, in the shape MW4 (cod26) writes: Name@scope;hash;hash = value // range.
# No game is installed where this was written: the key names, scopes and value
# lists below are the old tree's record of the files, and the hashes are made up.
BeforeAll {
    . (Join-Path $PSScriptRoot 'RowTest.ps1')
    . (Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'GameConfig.ps1')

    # The row helper wants every command a row calls handed to it by name, and
    # then shadows that name. The real functions stay reachable under these.
    ${function:Invoke-Mw4File} = ${function:Get-FpsMw4File}
    ${function:Invoke-Mw4Get} = ${function:Get-FpsGameValue}
    ${function:Invoke-Mw4Set} = ${function:Set-FpsGameValue}

    # The machine seams of the module: one fake user folder, a made-up process list.
    function Get-FpsGameFolder { param([string]$Name) $script:mw4Home }
    function Get-FpsGameProcessList { foreach ($name in @($script:mw4Processes)) { [pscustomobject]@{ Name = $name; Path = $null } } }

    $script:mw4Utf8 = New-Object Text.UTF8Encoding($false)
    $script:mw4LineRe = '^(?<head>[^=]*= )(?<value>.*?)(?<tail> // .*)?$'
    $script:mw4Global = @(
        'AbsoluteTargetResolution@0;101;7764 = none // one of 540P, 640P, 720P, 900P, 1080P, 1440P, native, none',
        'TextureFilter@0;103;7764 = aniso 8x // one of aniso 2x, aniso 4x, aniso 8x, aniso 16x',
        'AspectRatio@0;104;7764 = auto // one of auto, standard, 5:4, wide 16:10, wide 16:9, wide 18:9, wide 19.5:9, wide 21:9, wide 32:9',
        'CapFps@0;105;7764 = true',
        'CinematicVolume@0;106;7764 = 1.000000 // 0.000000 to 1.000000',
        'DofEnable@0;107;7764 = Script // one of Off, On, Script',
        'DLSSFrameGeneration@0;108;7764 = false',
        'DepthOfFieldQuality@0;109;7764 = High // one of Low, High',
        'DofWeaponDisable@0;110;7764 = false',
        'DofWorldDisable@0;111;7764 = false',
        'DxrMode@0;112;7764 = Off // one of Off, On',
        'DxrMode@1;113;7764 = Off // one of Off, Low, Medium, High, Ultra',
        'DynamicSceneResolution@0;114;7764 = false',
        'UserEcoLowBatteryModeUI@0;115;7764 = false',
        'EnableHUD@0;116;7764 = true',
        'MaxFpsOutOfFocus@0;117;7764 = 30 // 5 to 300',
        'FSRFrameInterpolation@0;118;7764 = false',
        'DisableHWChangeDetection@0;119;7764 = false',
        'IntelXeFG@0;120;7764 = false',
        'MotionBlur@0;121;7764 = Cinematic Only // one of Off, On, Cinematic Only',
        'MusicVolume@0;125;7764 = 1.000000 // 0.000000 to 1.000000',
        'ParticleQuality@0;126;7764 = medium // one of very low, low, medium, high',
        'RecommendedSet@0;127;7764 = true',
        'ScreenSpaceShadowQuality@0;128;7764 = Low // one of Off, Low, High',
        'ShaderQuality@0;129;7764 = Medium // one of Default, Medium, Low',
        'ShadowFilteringQuality@0;130;7764 = Medium // one of Low, Medium, High',
        'SSRQuality@0;133;7764 = Off // one of Off, Low, Medium, High',
        'SSRQuality@1;134;7764 = Off // one of Off, Low, Medium, High',
        'Tessellation@0;135;7764 = 0_Off // one of 0_Off, 1_Near, 2_All',
        'EnableVelocityBasedBlur@0;136;7764 = true',
        'VolumetricQuality@0;137;7764 = QUALITY_MEDIUM // one of QUALITY_LOW, QUALITY_MEDIUM, QUALITY_HIGH',
        'VolumetricQuality@1;138;7764 = QUALITY_MEDIUM // one of QUALITY_LOW, QUALITY_MEDIUM, QUALITY_HIGH',
        'VSyncInMenu@0;139;7764 = 100% // one of disabled, 100%, 50%, 33%, 25%',
        'WaterCausticsMode@0;140;7764 = Off // one of Off, Low Quality, High Quality',
        'WaterWaveWetness@0;141;7764 = false',
        'WeaponCycleDelay@0;142;7764 = 0 // 0 to 5000',
        'WeaponMotionBlur@0;143;7764 = true',
        'NvidiaReflex@0;144;7764 = Disabled // one of Disabled, Enabled, Enabled + boost',
        'AmdAntilag2@0;145;7764 = false',
        'IntelXeLL@0;146;7764 = false',
        'DLSSPerfModeMP@0;147;7764 = Maximum Quality // one of Ultra Performance, Maximum Performance, Balanced, Maximum Quality',
        'AMDSuperResolution2Quality@0;148;7764 = Maximum Quality // one of Ultra Performance, Maximum Performance, Balanced, Maximum Quality, Native Resolution',
        'XeSSQuality@0;149;7764 = Ultra Quality // one of Ultra Performance, Maximum Performance, Balanced, Maximum Quality, Ultra Quality, Ultra Quality Plus, Native Resolution',
        'AMDSuperResolutionQuality@0;150;7764 = Maximum Quality // one of Maximum Performance, Balanced, Maximum Quality, Ultra Quality',
        'VSync@0;151;7764 = disabled // one of disabled, 100%, 50%, 33%, 25%'
    )
    $script:mw4Profile = @(
        'ADSSensitivity@1;152;35888 = 1.000000 // 0.100000 to 4.000000',
        'ADSTimingSensitivity@1;102;35888 = interpolated // one of immediately, interpolated, delayed',
        'CinematicVolume@0;106;35888 = 1.000000 // 0.000000 to 1.000000',
        'MouseAcceleration@1;122;35888 = 0.000000 // 0.000000 to 10.000000',
        'MouseFilter@1;123;35888 = 0.000000 // 0.000000 to 10.000000',
        'MouseSmoothing@1;124;35888 = false',
        'MusicVolume@0;125;35888 = 1.000000 // 0.000000 to 1.000000',
        'Sprint Assist Delay KBM@1;131;35888 = 0 // 0 to 12750',
        'Sprint Assist Delay Gamepad@1;132;35888 = 0 // 0 to 12750',
        'WeaponCycleDelay@0;142;35888 = 0 // 0 to 5000'
    )

    function Get-Mw4Path([string]$Kind, [int]$Account = 1) {
        $players = [IO.Path]::Combine($script:mw4Home, 'Activision', 'Call of Duty', 'players')
        if ($Kind -ceq 'g') { return (Join-Path $players 's.1.0.cod26.txt') }
        [IO.Path]::Combine($players, "100$Account", 'g.cod26.1.0.l.txt')
    }

    function Write-Mw4File([string]$Path, [string[]]$Lines, [hashtable]$Set, [string[]]$Drop) {
        $out = @('// made-up copy of an MW4 config file')
        foreach ($line in $Lines) {
            $key = $line.Substring(0, $line.IndexOf(';'))
            if ($Drop -ccontains $key) { continue }
            if ($Set.ContainsKey($key)) {
                $m = [regex]::Match($line, $script:mw4LineRe)
                $line = $m.Groups['head'].Value + [string]$Set[$key] + $m.Groups['tail'].Value
            }
            $out += $line
        }
        $out += 'Some line the tool does not know ## 42'
        [void](New-Item -ItemType Directory -Path (Split-Path -Parent $Path) -Force)
        [IO.File]::WriteAllBytes($Path, $script:mw4Utf8.GetBytes(($out -join "`n") + "`n"))
    }

    # A PC with the game's files. -Set changes values in every file, -SetProfile
    # in the profile files only, -Drop removes lines, -NoGame leaves no file.
    # -Gpu is the vendor games render on; -VrrPanel the vendor whose adapter
    # drives a variable refresh rate panel ('' when no panel is one).
    function New-Mw4Pc {
        param([hashtable]$Set = @{}, [hashtable]$SetProfile = @{}, [string[]]$Drop = @(), [int]$Accounts = 1, [switch]$NoGame, [switch]$NoBattery, [string]$Gpu = '', [string]$VrrPanel = '')
        $script:mw4Home = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
        $script:mw4Processes = @()
        [void](New-Item -ItemType Directory -Path $script:mw4Home -Force)
        if (-not $NoGame) {
            $own = @{}
            foreach ($key in $Set.Keys) { $own[$key] = $Set[$key] }
            foreach ($key in $SetProfile.Keys) { $own[$key] = $SetProfile[$key] }
            Write-Mw4File (Get-Mw4Path 'g') $script:mw4Global $Set $Drop
            for ($account = 1; $account -le $Accounts; $account++) { Write-Mw4File (Get-Mw4Path 'p' $account) $script:mw4Profile $own $Drop }
        }
        $pacing = Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'FramePacing.ps1'
        New-FpsTestPc -Folders @($script:mw4Home) -State @{ Battery = (-not $NoBattery); Gpu = $Gpu; VrrPanel = $VrrPanel; Pacing = $pacing } -Commands @{
            'Test-FpsRenderingVendor' = { param($Vendor) $Vendor -ceq $FpsPc.State.Gpu }
            'Test-FpsVrrPanel'        = { param($Vendor) $Vendor -ceq $FpsPc.State.VrrPanel }
            'Get-FpsFramePacing'      = { param($Vendor, $Panels) . $FpsPc.State.Pacing; Get-FpsFramePacing -Vendor $Vendor -Panels $Panels }
            'Get-FpsMw4File'   = { Invoke-Mw4File @args }
            'Get-FpsGameValue' = { Invoke-Mw4Get @args }
            'Set-FpsGameValue' = { Invoke-Mw4Set @args }
            'Get-CimInstance'  = { if ($FpsPc.State.Battery) { [pscustomobject]@{ BatteryStatus = 2 } } }
        }
    }

    # The whole line of a key as the file holds it now, or $null.
    function Get-Mw4Line([string]$Kind, [string]$Key, [int]$Account = 1) {
        foreach ($line in [IO.File]::ReadAllText((Get-Mw4Path $Kind $Account), $script:mw4Utf8).Split("`n")) {
            if ($line.StartsWith($Key + ';', [StringComparison]::Ordinal)) { return $line }
        }
        $null
    }

    # The distinct values the keys hold across the files a row covers (g, p or b).
    function Get-Mw4Values([string]$Files, [string[]]$Keys) {
        $kinds = @('g', 'p')
        if ($Files -cne 'b') { $kinds = @($Files) }
        $values = foreach ($kind in $kinds) {
            foreach ($key in $Keys) { [regex]::Match((Get-Mw4Line $kind $key), $script:mw4LineRe).Groups['value'].Value }
        }
        @($values | Select-Object -Unique)
    }
}

Describe 'game_mw4 rows' {
    BeforeDiscovery {
        $script:mw4Cases = @(
        @{ Row = 'absolute_target_resolution'; Files = 'g'; Keys = @('AbsoluteTargetResolution@0'); Guard = $true; Start = '720P'; Target = 'none'; Stock = 'none' },
        @{ Row = 'ads_timing_sensitivity'; Files = 'p'; Keys = @('ADSTimingSensitivity@1'); Guard = $false; Start = 'interpolated'; Target = 'immediately'; Stock = 'interpolated' },
        @{ Row = 'anisotropic'; Files = 'g'; Keys = @('TextureFilter@0'); Guard = $false; Start = 'aniso 8x'; Target = 'aniso 2x'; Stock = 'aniso 8x' },
        @{ Row = 'aspect_ratio'; Files = 'g'; Keys = @('AspectRatio@0'); Guard = $true; Start = '5:4'; Target = 'auto'; Stock = 'auto' },
        @{ Row = 'cap_fps'; Files = 'g'; Keys = @('CapFps@0'); Guard = $true; Start = 'false'; Target = 'true'; Stock = 'true' },
        @{ Row = 'cinematic_volume'; Files = 'b'; Keys = @('CinematicVolume@0'); Guard = $false; Start = '1.000000'; Target = '0.000000'; Stock = '1.000000' },
        @{ Row = 'depth_of_field'; Files = 'g'; Keys = @('DofEnable@0'); Guard = $false; Start = 'Script'; Target = 'Off'; Stock = 'Script' },
        @{ Row = 'dlss_frame_generation'; Files = 'g'; Keys = @('DLSSFrameGeneration@0'); Guard = $true; Start = 'true'; Target = 'false'; Stock = 'false' },
        @{ Row = 'dof_quality'; Files = 'g'; Keys = @('DepthOfFieldQuality@0'); Guard = $false; Start = 'High'; Target = 'Low'; Stock = 'High' },
        @{ Row = 'dof_weapon'; Files = 'g'; Keys = @('DofWeaponDisable@0'); Guard = $false; Start = 'false'; Target = 'true'; Stock = 'false' },
        @{ Row = 'dof_world'; Files = 'g'; Keys = @('DofWorldDisable@0'); Guard = $false; Start = 'false'; Target = 'true'; Stock = 'false' },
        @{ Row = 'dxr_mode'; Files = 'g'; Keys = @('DxrMode@0'); Guard = $true; Start = 'On'; Target = 'Off'; Stock = 'Off' },
        @{ Row = 'dxr_quality'; Files = 'g'; Keys = @('DxrMode@1'); Guard = $true; Start = 'Ultra'; Target = 'Off'; Stock = 'Off' },
        @{ Row = 'dynamic_scene_resolution'; Files = 'g'; Keys = @('DynamicSceneResolution@0'); Guard = $true; Start = 'true'; Target = 'false'; Stock = 'false' },
        @{ Row = 'eco_low_battery'; Files = 'g'; Keys = @('UserEcoLowBatteryModeUI@0'); Guard = $true; Start = 'true'; Target = 'false'; Stock = 'false' },
        @{ Row = 'enable_hud'; Files = 'g'; Keys = @('EnableHUD@0'); Guard = $true; Start = 'false'; Target = 'true'; Stock = 'true' },
        @{ Row = 'fps_cap_out_of_focus'; Files = 'g'; Keys = @('MaxFpsOutOfFocus@0'); Guard = $true; Start = '120'; Target = '30'; Stock = '30' },
        @{ Row = 'fsr_frame_interpolation'; Files = 'g'; Keys = @('FSRFrameInterpolation@0'); Guard = $true; Start = 'true'; Target = 'false'; Stock = 'false' },
        @{ Row = 'hw_change_detection'; Files = 'g'; Keys = @('DisableHWChangeDetection@0'); Guard = $true; Start = 'true'; Target = 'false'; Stock = 'false' },
        @{ Row = 'intel_xefg'; Files = 'g'; Keys = @('IntelXeFG@0'); Guard = $true; Start = 'true'; Target = 'false'; Stock = 'false' },
        @{ Row = 'motion_blur'; Files = 'g'; Keys = @('MotionBlur@0'); Guard = $false; Start = 'Cinematic Only'; Target = 'Off'; Stock = 'Cinematic Only' },
        @{ Row = 'mouse_acceleration'; Files = 'p'; Keys = @('MouseAcceleration@1'); Guard = $true; Start = '2.500000'; Target = '0.000000'; Stock = '0.000000' },
        @{ Row = 'mouse_filter'; Files = 'p'; Keys = @('MouseFilter@1'); Guard = $true; Start = '1.000000'; Target = '0.000000'; Stock = '0.000000' },
        @{ Row = 'mouse_smoothing'; Files = 'p'; Keys = @('MouseSmoothing@1'); Guard = $true; Start = 'true'; Target = 'false'; Stock = 'false' },
        @{ Row = 'music_volume'; Files = 'b'; Keys = @('MusicVolume@0'); Guard = $false; Start = '1.000000'; Target = '0.000000'; Stock = '1.000000' },
        @{ Row = 'particle_quality'; Files = 'g'; Keys = @('ParticleQuality@0'); Guard = $false; Start = 'medium'; Target = 'low'; Stock = 'medium' },
        @{ Row = 'recommended_set'; Files = 'g'; Keys = @('RecommendedSet@0'); Guard = $true; Start = 'false'; Target = 'true'; Stock = 'true' },
        @{ Row = 'screen_space_shadows'; Files = 'g'; Keys = @('ScreenSpaceShadowQuality@0'); Guard = $false; Start = 'Low'; Target = 'Off'; Stock = 'Low' },
        @{ Row = 'shader_quality'; Files = 'g'; Keys = @('ShaderQuality@0'); Guard = $false; Start = 'Medium'; Target = 'Low'; Stock = 'Medium' },
        @{ Row = 'shadow_filtering'; Files = 'g'; Keys = @('ShadowFilteringQuality@0'); Guard = $false; Start = 'Medium'; Target = 'Low'; Stock = 'Medium' },
        @{ Row = 'sprint_assist_delay'; Files = 'p'; Keys = @('Sprint Assist Delay KBM@1'); Guard = $true; Start = '250'; Target = '0'; Stock = '0' },
        @{ Row = 'sprint_assist_delay_gamepad'; Files = 'p'; Keys = @('Sprint Assist Delay Gamepad@1'); Guard = $true; Start = '250'; Target = '0'; Stock = '0' },
        @{ Row = 'ssr'; Files = 'g'; Keys = @('SSRQuality@0', 'SSRQuality@1'); Guard = $true; Start = 'High'; Target = 'Off'; Stock = 'Off' },
        @{ Row = 'tessellation'; Files = 'g'; Keys = @('Tessellation@0'); Guard = $true; Start = '2_All'; Target = '0_Off'; Stock = '0_Off' },
        @{ Row = 'velocity_blur'; Files = 'g'; Keys = @('EnableVelocityBasedBlur@0'); Guard = $false; Start = 'true'; Target = 'false'; Stock = 'true' },
        @{ Row = 'volumetric_quality'; Files = 'g'; Keys = @('VolumetricQuality@0', 'VolumetricQuality@1'); Guard = $false; Start = 'QUALITY_MEDIUM'; Target = 'QUALITY_LOW'; Stock = 'QUALITY_MEDIUM' },
        @{ Row = 'vsync_menu'; Files = 'g'; Keys = @('VSyncInMenu@0'); Guard = $true; Start = 'disabled'; Target = '100%'; Stock = '100%' },
        @{ Row = 'water_caustics'; Files = 'g'; Keys = @('WaterCausticsMode@0'); Guard = $true; Start = 'High Quality'; Target = 'Off'; Stock = 'Off' },
        @{ Row = 'water_wave_wetness'; Files = 'g'; Keys = @('WaterWaveWetness@0'); Guard = $true; Start = 'true'; Target = 'false'; Stock = 'false' },
        @{ Row = 'weapon_cycle_delay'; Files = 'b'; Keys = @('WeaponCycleDelay@0'); Guard = $true; Start = '150'; Target = '0'; Stock = '0' },
        @{ Row = 'weapon_motion_blur'; Files = 'g'; Keys = @('WeaponMotionBlur@0'); Guard = $false; Start = 'true'; Target = 'false'; Stock = 'true' }
        )
    }

    It '<Row>: fixes <Start> and takes it back unless the row is a guard' -ForEach $script:mw4Cases {
        $set = @{}
        foreach ($key in $Keys) { $set[$key] = $Start }
        $pc = New-Mw4Pc -Set $set
        $r = Test-FpsRow "game_mw4:$Row" $pc
        $r.Before | Should -Be 'will-fix' -Because $r.Error
        $r.Applied | Should -Be 'fixed' -Because $r.Message
        $r.After | Should -Be 'already-right'
        if ($Guard) {
            $r.Reverted | Should -Be 'skipped'
            Get-Mw4Values $Files $Keys | Should -Be @($Target)
        }
        else {
            $r.Reverted | Should -Be 'reverted'
            Get-Mw4Values $Files $Keys | Should -Be @($Stock)
            $r.Final | Should -Be 'will-fix'
        }
    }

    It '<Row>: leaves a file that holds <Target> alone' -ForEach $script:mw4Cases {
        $set = @{}
        foreach ($key in $Keys) { $set[$key] = $Target }
        $r = Test-FpsRow "game_mw4:$Row" (New-Mw4Pc -Set $set)
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
    }

    It '<Row>: is not applicable without its key or without the game' -ForEach $script:mw4Cases {
        $pc = New-Mw4Pc -Drop $Keys
        (Test-FpsRow "game_mw4:$Row" $pc).Before | Should -Be 'not-applicable'
        $pc.Log.Count | Should -Be 0
        (Test-FpsRow "game_mw4:$Row" (New-Mw4Pc -NoGame)).Before | Should -Be 'not-applicable'
    }
}

Describe 'game_mw4: what every row shares' {
    It 'changes the value only: the hash, the comment and every other line stay' {
        $pc = New-Mw4Pc
        $before = [IO.File]::ReadAllText((Get-Mw4Path 'g'), $script:mw4Utf8)
        $stock = Get-Mw4Line 'g' 'TextureFilter@0'
        $stock | Should -BeLike 'TextureFilter@0;*;7764 = aniso 8x // one of *'
        $r = Test-FpsRow 'game_mw4:anisotropic' $pc
        $r.Writes.Count | Should -Be 1
        $r.Writes[0] | Should -BeLike 'call Set-FpsGameValue -Path * -Format line -Key TextureFilter@0 -Value aniso 2x -Game mw4'
        $r.RevertWrites[0] | Should -BeLike 'call Set-FpsGameValue * -Value aniso 8x -Game mw4'
        # Reverted by now: the file is byte for byte what it was.
        [IO.File]::ReadAllText((Get-Mw4Path 'g'), $script:mw4Utf8) | Should -BeExactly $before
    }

    It 'writes nothing while the game runs' {
        $pc = New-Mw4Pc
        $script:mw4Processes = @('cod26-cod')
        $r = Test-FpsRow 'game_mw4:anisotropic' $pc
        $r.Before | Should -Be 'will-fix' -Because $r.Error
        $r.Applied | Should -Be 'failed'
        Get-Mw4Values 'g' @('TextureFilter@0') | Should -Be @('aniso 8x')
    }

    It 'is not applicable when another account approved the elevation' {
        $r = Test-FpsRow 'game_mw4:anisotropic' (New-Mw4Pc) -OtherUser
        $r.Before | Should -Be 'not-applicable'
        $r.Reason | Should -Be 'other-user'
    }

    It 'refuses a value the line does not offer and leaves the file alone' {
        $pc = New-Mw4Pc
        $path = Get-Mw4Path 'g'
        $text = [IO.File]::ReadAllText($path, $script:mw4Utf8).Replace('one of aniso 2x, aniso 4x,', 'one of aniso 4x,')
        [IO.File]::WriteAllBytes($path, $script:mw4Utf8.GetBytes($text))
        $r = Test-FpsRow 'game_mw4:anisotropic' $pc
        $r.Applied | Should -Be 'failed'
        Get-Mw4Values 'g' @('TextureFilter@0') | Should -Be @('aniso 8x')
    }

    It 'ads_timing_sensitivity: fixes the profile of every account' {
        $pc = New-Mw4Pc -Accounts 2
        $r = Test-FpsRow 'game_mw4:ads_timing_sensitivity' $pc
        $r.Writes.Count | Should -Be 2
        $r.After | Should -Be 'already-right'
        $r.Reverted | Should -Be 'reverted'
        foreach ($account in 1, 2) { Get-Mw4Line 'p' 'ADSTimingSensitivity@1' $account | Should -BeLike '* = interpolated // *' }
    }

    It 'cinematic_volume: one file off the target reads mixed, and both files are written' {
        $key = 'CinematicVolume@0'
        $pc = New-Mw4Pc -Set @{ $key = '0.000000' } -SetProfile @{ $key = '0.400000' }
        $r = Test-FpsRow 'game_mw4:cinematic_volume' $pc
        $r.Before | Should -Be 'will-fix' -Because $r.Error
        $r.Current | Should -Be 'mixed'
        $r.Writes.Count | Should -Be 2
        $r.After | Should -Be 'already-right'
        Get-Mw4Values 'b' @($key) | Should -Be @('1.000000')
    }

    It 'fps_cap_out_of_focus: a limit below the target is left as it is' {
        $pc = New-Mw4Pc -Set @{ 'MaxFpsOutOfFocus@0' = '10' }
        $r = Test-FpsRow 'game_mw4:fps_cap_out_of_focus' $pc
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
        Get-Mw4Values 'g' @('MaxFpsOutOfFocus@0') | Should -Be @('10')
    }

    It 'eco_low_battery: is not applicable on a PC without a battery' {
        $pc = New-Mw4Pc -Set @{ 'UserEcoLowBatteryModeUI@0' = 'true' } -NoBattery
        (Test-FpsRow 'game_mw4:eco_low_battery' $pc).Before | Should -Be 'not-applicable'
    }

    It 'ssr: one scope off the target is enough to fix both' {
        $pc = New-Mw4Pc -Set @{ 'SSRQuality@1' = 'Low' }
        $r = Test-FpsRow 'game_mw4:ssr' $pc
        $r.Before | Should -Be 'will-fix' -Because $r.Error
        $r.Current | Should -Be 'mixed'
        Get-Mw4Values 'g' @('SSRQuality@0', 'SSRQuality@1') | Should -Be @('Off')
    }

    It 'volumetric_quality: a file without the second scope gets no new line' {
        $pc = New-Mw4Pc -Drop @('VolumetricQuality@1')
        $r = Test-FpsRow 'game_mw4:volumetric_quality' $pc
        $r.Before | Should -Be 'will-fix' -Because $r.Error
        $r.Writes.Count | Should -Be 1
        $r.After | Should -Be 'already-right'
        Get-Mw4Line 'g' 'VolumetricQuality@1' | Should -BeNullOrEmpty
    }
}

Describe 'game_mw4: vendor rows' {
    BeforeDiscovery {
        $script:mw4VendorCases = @(
            @{ Row = 'nvidia_reflex'; Gpu = 'nvidia'; Key = 'NvidiaReflex@0'; Start = 'Disabled'; Target = 'Enabled'; Stock = 'Disabled' },
            @{ Row = 'amd_antilag'; Gpu = 'amd'; Key = 'AmdAntilag2@0'; Start = 'false'; Target = 'true'; Stock = 'false' },
            @{ Row = 'intel_xell'; Gpu = 'intel'; Key = 'IntelXeLL@0'; Start = 'false'; Target = 'true'; Stock = 'false' },
            @{ Row = 'dlss_perf_mode'; Gpu = 'nvidia'; Key = 'DLSSPerfModeMP@0'; Start = 'Ultra Performance'; Target = 'Balanced'; Stock = 'Maximum Quality' },
            @{ Row = 'amd_fsr_quality'; Gpu = 'amd'; Key = 'AMDSuperResolution2Quality@0'; Start = 'Native Resolution'; Target = 'Balanced'; Stock = 'Maximum Quality' },
            @{ Row = 'xess_quality'; Gpu = 'intel'; Key = 'XeSSQuality@0'; Start = 'Ultra Quality'; Target = 'Balanced'; Stock = 'Ultra Quality' },
            @{ Row = 'amd_fsr1_quality'; Gpu = 'amd'; Key = 'AMDSuperResolutionQuality@0'; Start = 'Ultra Quality'; Target = 'Balanced'; Stock = 'Maximum Quality' }
        )
        $script:mw4Foreign = foreach ($case in $script:mw4VendorCases) {
            foreach ($gpu in 'nvidia', 'amd', 'intel', '') { if ($gpu -cne $case.Gpu) { @{ Row = $case.Row; Key = $case.Key; Start = $case.Start; Other = $gpu } } }
        }
    }

    It '<Row>: on a PC that renders on <Gpu>, writes <Target> and takes it back to <Stock>' -ForEach $script:mw4VendorCases {
        $pc = New-Mw4Pc -Set @{ $Key = $Start } -Gpu $Gpu
        $r = Test-FpsRow "game_mw4:$Row" $pc
        $r.Before | Should -Be 'will-fix' -Because $r.Error
        $r.Writes.Count | Should -Be 1
        $r.Writes[0] | Should -BeLike "call Set-FpsGameValue -Path * -Format line -Key $Key -Value $Target -Game mw4"
        $r.Applied | Should -Be 'fixed' -Because $r.Message
        $r.After | Should -Be 'already-right'
        $r.Reverted | Should -Be 'reverted'
        $r.RevertWrites[0] | Should -BeLike "call Set-FpsGameValue * -Key $Key -Value $Stock -Game mw4"
        Get-Mw4Values 'g' @($Key) | Should -Be @($Stock)
        $r.Final | Should -Be 'will-fix'
    }

    It '<Row>: leaves a file that holds <Target> alone' -ForEach $script:mw4VendorCases {
        $r = Test-FpsRow "game_mw4:$Row" (New-Mw4Pc -Set @{ $Key = $Target } -Gpu $Gpu)
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
    }

    It '<Row>: is not applicable when games render on "<Other>"' -ForEach $script:mw4Foreign {
        $pc = New-Mw4Pc -Set @{ $Key = $Start } -Gpu $Other
        (Test-FpsRow "game_mw4:$Row" $pc).Before | Should -Be 'not-applicable'
        $pc.Log.Count | Should -Be 0
    }

    It '<Row>: is not applicable without its key or without the game' -ForEach $script:mw4VendorCases {
        $pc = New-Mw4Pc -Drop @($Key) -Gpu $Gpu
        (Test-FpsRow "game_mw4:$Row" $pc).Before | Should -Be 'not-applicable'
        $pc.Log.Count | Should -Be 0
        (Test-FpsRow "game_mw4:$Row" (New-Mw4Pc -NoGame -Gpu $Gpu)).Before | Should -Be 'not-applicable'
    }

    It 'nvidia_reflex: leaves the boost mode alone' {
        $pc = New-Mw4Pc -Set @{ 'NvidiaReflex@0' = 'Enabled + boost' } -Gpu 'nvidia'
        $r = Test-FpsRow 'game_mw4:nvidia_reflex' $pc
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
        $r.Current | Should -Be 'Enabled'
    }
}

Describe 'game_mw4: vsync' {
    It 'is a guard that turns the V-Sync of the game off on a <Gpu> PC with a VRR panel' -ForEach @(
        @{ Gpu = 'nvidia' }
        @{ Gpu = 'amd' }
        @{ Gpu = 'intel' }
    ) {
        $pc = New-Mw4Pc -Set @{ 'VSync@0' = '100%' } -Gpu $Gpu -VrrPanel $Gpu
        $r = Test-FpsRow 'game_mw4:vsync' $pc
        $r.Before | Should -Be 'will-fix' -Because $r.Error
        $r.Writes.Count | Should -Be 1
        $r.Writes[0] | Should -BeLike 'call Set-FpsGameValue -Path * -Format line -Key VSync@0 -Value disabled -Game mw4'
        $r.After | Should -Be 'already-right'
        $r.Reverted | Should -Be 'skipped'
        Get-Mw4Values 'g' @('VSync@0') | Should -Be @('disabled')
    }

    It 'leaves a file that holds disabled alone' {
        $r = Test-FpsRow 'game_mw4:vsync' (New-Mw4Pc -Gpu 'amd' -VrrPanel 'amd')
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
    }

    It 'is not applicable when <Case>' -ForEach @(
        @{ Case = 'no panel has a variable refresh rate'; Gpu = 'nvidia'; VrrPanel = ''; Drop = @() }
        @{ Case = 'the VRR panel hangs on another adapter than the one games render on'; Gpu = 'nvidia'; VrrPanel = 'intel'; Drop = @() }
        @{ Case = 'no vendor driver renders'; Gpu = ''; VrrPanel = ''; Drop = @() }
        @{ Case = 'the file lacks the key'; Gpu = 'nvidia'; VrrPanel = 'nvidia'; Drop = @('VSync@0') }
    ) {
        $pc = New-Mw4Pc -Set @{ 'VSync@0' = '100%' } -Drop $Drop -Gpu $Gpu -VrrPanel $VrrPanel
        (Test-FpsRow 'game_mw4:vsync' $pc).Before | Should -Be 'not-applicable'
        $pc.Log.Count | Should -Be 0
        if ($Drop.Count -eq 0) { Get-Mw4Values 'g' @('VSync@0') | Should -Be @('100%') }
    }

    It 'takes the layer from the frame pacing table: the driver holds V-Sync for every vendor' {
        . (Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'FramePacing.ps1')
        foreach ($vendor in 'nvidia', 'amd', 'intel') { (Get-FpsFramePacing -Vendor $vendor -Panels @()).VSync | Should -BeExactly 'driver' }
    }
}

Describe 'game_mw4 aim rows (#129 M2)' {
    It '<Row>: is a manual step, shown only where the game has a profile' -ForEach @(
        @{ Row = 'focus_behavior' }
        @{ Row = 'change_zoom_activation' }
    ) {
        $pc = New-Mw4Pc
        (Test-FpsRow "game_mw4:$Row" $pc).Before | Should -Be 'manual'
        $pc.Log.Count | Should -Be 0
        (Test-FpsRow "game_mw4:$Row" (New-Mw4Pc -NoGame)).Before | Should -Be 'not-applicable'
    }

    It '<Row>: changes how aiming feels, so it is offered apart with its cost' -ForEach @(
        @{ Row = 'ads_timing_sensitivity' }
    ) {
        $file = [IO.Path]::Combine((Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSScriptRoot))), 'tweaks', 'game_mw4', "$Row.json")
        $json = [IO.File]::ReadAllText($file, $script:mw4Utf8) | ConvertFrom-Json
        $json.risk | Should -BeExactly 'advanced'
        @($json.sources | Where-Object { $_ -is [string] }).Count | Should -BeGreaterOrEqual 2
    }
}

# The table the aim rows of MW4 and MW3 rest on (unit M1): a value counts only
# with pages from two different sites.
Describe 'aim source table (#129 M1)' {
    BeforeAll {
        $tweaks = Join-Path (Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSScriptRoot))) 'tweaks'
        $script:aimTweaks = $tweaks
        $script:aimValues = @()
        $inValues = $false
        foreach ($line in [IO.File]::ReadAllText((Join-Path $tweaks 'aim_sources.md'), $script:mw4Utf8).Split("`n")) {
            if ($line.StartsWith('## ', [StringComparison]::Ordinal)) { $inValues = ($line.Trim() -ceq '## Values'); continue }
            if (-not $inValues -or -not $line.StartsWith('| MW', [StringComparison]::Ordinal)) { continue }
            $cells = @($line.Trim().Trim('|').Split('|') | ForEach-Object { $_.Trim() })
            $sites = @([regex]::Matches($cells[6], 'https://([^/\s]+)/') | ForEach-Object { $_.Groups[1].Value -creplace '^www\.', '' } | Select-Object -Unique)
            $script:aimValues += [pscustomobject]@{ Name = ($cells[0] + ' ' + $cells[1] + ' = ' + $cells[2]); Cells = $cells.Count; Sites = $sites; Row = $cells[5] }
        }
    }

    It 'holds the values of both games' {
        $script:aimValues.Count | Should -BeGreaterOrEqual 10
        @($script:aimValues | Where-Object { $_.Cells -ne 7 }).Name | Should -BeNullOrEmpty
        @($script:aimValues | Where-Object { $_.Name.StartsWith('MW3 ', [StringComparison]::Ordinal) }).Count | Should -BeGreaterThan 0
    }

    It 'has no value with pages from fewer than two sites' {
        @($script:aimValues | Where-Object { $_.Sites.Count -lt 2 }).Name | Should -BeNullOrEmpty
    }

    It 'names only rows that exist' {
        $named = @($script:aimValues | ForEach-Object { [regex]::Match($_.Row, '`(game_mw[34]):([a-z0-9_]+)`') } | Where-Object { $_.Success })
        $named.Count | Should -BeGreaterThan 0
        foreach ($m in $named) {
            $file = [IO.Path]::Combine($script:aimTweaks, $m.Groups[1].Value, $m.Groups[2].Value + '.json')
            (Test-Path -LiteralPath $file) | Should -BeTrue -Because $m.Value
        }
    }
}

Describe 'A game row that lowers what the player sees is offered apart' {
    # Product goal 5 and docs/PORTING.md: a visible cost is advanced, with the cost in the
    # copy. The same setting must not be first-Enter in one game and advanced in the other.
    It '<Name> is not first-Enter in MW4 while MW3 offers it apart' -ForEach @(
        $root = Join-Path $PSScriptRoot '..\..\..\tweaks'
        foreach ($name in 'particle_quality', 'shader_quality', 'tessellation', 'volumetric_quality', 'anisotropic', 'shadow_filtering', 'screen_space_shadows') {
            @{ Name = $name; Path = (Join-Path $root "game_mw4\$name.json") }
        }
    ) {
        $d = [IO.File]::ReadAllText($Path, (New-Object Text.UTF8Encoding($false))) | ConvertFrom-Json
        [string]$d.risk | Should -BeExactly 'advanced'
        [string]$d.riskNote.en | Should -Not -BeNullOrEmpty
        [string]$d.riskNote.tr | Should -Not -BeNullOrEmpty
    }
}
