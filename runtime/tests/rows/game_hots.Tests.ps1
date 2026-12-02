# Row tests of tweaks/game_hots (unit G10 of #129). ASCII only.
#
# The rows call the game config module. Here they call the real one, on a
# Variables.txt under $TestDrive. The key lines are written by this file from
# the key names the rows carry: no retail file was at hand, so these tests
# prove the row logic, not the key names.
BeforeAll {
    . (Join-Path $PSScriptRoot 'RowTest.ps1')

    # The module runs in a module of its own: the fakes Test-FpsRow hands a
    # row would otherwise replace the functions the module calls inside.
    $script:gc = New-Module -Name FpsGameConfigHotsRows -ArgumentList (Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'GameConfig.ps1') -ScriptBlock {
        param($File)
        . $File
        $script:testUser = $null
        $script:testProcesses = @()
        function Get-FpsGameFolder {
            param([string]$Name)
            switch -CaseSensitive ($Name) {
                'UserProfile' { $script:testUser }
                'MyDocuments' { if ($script:testUser) { Join-Path $script:testUser 'Documents' } }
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
    $script:bom = [char]0xFEFF
    function script:Read-Text([string]$Path) { [IO.File]::ReadAllText($Path, $script:utf8) }

    # A PC with the game's Variables.txt ($null: the game is not there).
    # -Gpu is the vendor games render on; -VrrPanel the vendor whose adapter
    # drives a variable refresh rate panel ('' when no panel is one).
    function script:New-HotsPc {
        param([AllowNull()][string]$Variables, [string[]]$Running = @(), [string]$Gpu = '', [string]$VrrPanel = '')
        $user = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
        $folder = Join-Path (Join-Path $user 'Documents') 'Heroes of the Storm'
        $state = @{ File = $null; Gpu = $Gpu; VrrPanel = $VrrPanel; Pacing = (Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'FramePacing.ps1') }
        if ($PSBoundParameters.ContainsKey('Variables') -and $null -ne $Variables) {
            [void][IO.Directory]::CreateDirectory($folder)
            [IO.File]::WriteAllText((Join-Path $folder 'Variables.txt'), $Variables, $script:utf8)
            $state.File = Join-Path (Join-Path (Join-Path $user 'Documents') 'Heroes of the Storm') 'Variables.txt'
        }
        & $script:gc Set-TestMachine -User $user -Running $Running
        New-FpsTestPc -State $state -Commands @{
            'Test-FpsRenderingVendor' = { param($Vendor) $Vendor -ceq $FpsPc.State.Gpu }
            'Test-FpsVrrPanel'        = { param($Vendor) $Vendor -ceq $FpsPc.State.VrrPanel }
            'Get-FpsFramePacing'      = { param($Vendor, $Panels) . $FpsPc.State.Pacing; Get-FpsFramePacing -Vendor $Vendor -Panels $Panels }
            'Get-FpsGameFolder' = { param($Name) & $script:gc Get-FpsGameFolder -Name $Name }
            'Get-FpsGameValue'  = { param($Path, $Format, $Key) & $script:gc Get-FpsGameValue -Path $Path -Format $Format -Key $Key }
            'Set-FpsGameValue'  = { param($Path, $Format, $Key, $Value, $Game, $Executable) & $script:gc Set-FpsGameValue -Path $Path -Format $Format -Key $Key -Value $Value -Game $Game -Executable $Executable }
        }
    }

    # The file as the game writes it: a byte order mark, CRLF, and its own lines around the key.
    function script:New-VariablesText([string]$Line) { "$($script:bom)frameratecap=200`r`n$Line`r`nwidth=1920`r`n" }
}

Describe 'game_hots' {
    It '<Row>: writes the lowest tier and takes it back' -ForEach @(
        @{ Row = 'movies'; Key = 'GraphicsOptionMovies'; Stock = '1' }
        @{ Row = 'portraits_3d'; Key = 'GraphicsOptionPortraits'; Stock = '1' }
        @{ Row = 'shadow_quality'; Key = 'GraphicsOptionShadowQuality'; Stock = '2' }
        @{ Row = 'post_processing'; Key = 'GraphicsOptionPostProcessing'; Stock = '2' }
        @{ Row = 'ssao'; Key = 'GraphicsOptionSSAO'; Stock = '1' }
        @{ Row = 'reflections'; Key = 'GraphicsOptionReflections'; Stock = '1' }
        @{ Row = 'physics_quality'; Key = 'GraphicsOptionPhysicsQuality'; Stock = '1' }
    ) {
        $text = New-VariablesText "$Key=$Stock"
        $pc = New-HotsPc -Variables $text
        $call = "call Set-FpsGameValue -Path $($pc.State.File) -Format ini -Key $Key -Value {0} -Game hots -Executable HeroesOfTheStorm_x64.exe,Heroes of the Storm.exe"
        $r = Test-FpsRow "game_hots:$Row" $pc
        $r.Before | Should -Be 'will-fix'
        $r.Writes | Should -Be @($call -f '0')
        $r.After | Should -Be 'already-right'
        $r.Reverted | Should -Be 'reverted'
        $r.RevertWrites | Should -Be @($call -f $Stock)
        $r.Final | Should -Be 'will-fix'
        # Back at the game default, every other byte as it was.
        Read-Text $pc.State.File | Should -BeExactly $text

        $right = New-HotsPc -Variables (New-VariablesText "$Key=0")
        $r = Test-FpsRow "game_hots:$Row" $right
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
    }

    It 'effects_detail: is a guard that puts the readable tier back from <Drift>' -ForEach @(
        @{ Drift = '0' }
        @{ Drift = '3' }
    ) {
        $pc = New-HotsPc -Variables (New-VariablesText "GraphicsOptionEffectsDetail=$Drift")
        $r = Test-FpsRow 'game_hots:effects_detail' $pc
        $r.Before | Should -Be 'will-fix'
        $r.Writes | Should -Be @("call Set-FpsGameValue -Path $($pc.State.File) -Format ini -Key GraphicsOptionEffectsDetail -Value 2 -Game hots -Executable HeroesOfTheStorm_x64.exe,Heroes of the Storm.exe")
        $r.After | Should -Be 'already-right'
        $r.Reverted | Should -Be 'skipped'
        Read-Text $pc.State.File | Should -BeExactly (New-VariablesText 'GraphicsOptionEffectsDetail=2')
    }

    It 'effects_detail: leaves the readable tier alone' {
        $pc = New-HotsPc -Variables (New-VariablesText 'GraphicsOptionEffectsDetail=2')
        $r = Test-FpsRow 'game_hots:effects_detail' $pc
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
    }

    It 'keeps the slot the game wrote behind the key' {
        $pc = New-HotsPc -Variables (New-VariablesText 'GraphicsOptionShadowQuality[2]=3')
        $r = Test-FpsRow 'game_hots:shadow_quality' $pc
        $r.After | Should -Be 'already-right'
        $r.Final | Should -Be 'will-fix'
        Read-Text $pc.State.File | Should -BeExactly (New-VariablesText 'GraphicsOptionShadowQuality[2]=2')
    }

    It 'is not applicable when <Case>, and never adds the key' -ForEach @(
        @{ Case = 'the file lacks the key'; Variables = "vsync=true`r`n" }
        @{ Case = 'the game is not there'; Variables = $null }
    ) {
        $pc = New-HotsPc -Variables $Variables
        $r = Test-FpsRow 'game_hots:ssao' $pc
        $r.Before | Should -Be 'not-applicable'
        $pc.Log.Count | Should -Be 0
        if ($Variables) { Read-Text $pc.State.File | Should -BeExactly $Variables }
    }

    It 'writes nothing while the game runs (<Process>)' -ForEach @(
        @{ Process = 'HeroesOfTheStorm_x64' }
        @{ Process = 'Heroes of the Storm' }
    ) {
        $text = New-VariablesText 'GraphicsOptionSSAO=1'
        $pc = New-HotsPc -Variables $text -Running $Process
        $r = Test-FpsRow 'game_hots:ssao' $pc
        $r.Before | Should -Be 'will-fix'
        $r.Applied | Should -Be 'failed'
        Read-Text $pc.State.File | Should -BeExactly $text
    }

    It 'belongs to the signed-in user: another account that approved gets nothing' {
        $pc = New-HotsPc -Variables (New-VariablesText 'GraphicsOptionSSAO=1')
        $r = Test-FpsRow 'game_hots:ssao' $pc -OtherUser
        $r.Before | Should -Be 'not-applicable'
        $r.Reason | Should -Be 'other-user'
    }
}

Describe 'game_hots: vsync' {
    It 'turns the V-Sync of the game off on a <Gpu> PC with a VRR panel and takes it back' -ForEach @(
        @{ Gpu = 'nvidia' }
        @{ Gpu = 'amd' }
        @{ Gpu = 'intel' }
    ) {
        $text = New-VariablesText 'vsync=true'
        $pc = New-HotsPc -Variables $text -Gpu $Gpu -VrrPanel $Gpu
        $call = "call Set-FpsGameValue -Path $($pc.State.File) -Format ini -Key vsync -Value {0} -Game hots -Executable HeroesOfTheStorm_x64.exe,Heroes of the Storm.exe"
        $r = Test-FpsRow 'game_hots:vsync' $pc
        $r.Before | Should -Be 'will-fix' -Because $r.Error
        $r.Writes | Should -Be @($call -f 'false')
        $r.After | Should -Be 'already-right'
        $r.Reverted | Should -Be 'reverted'
        $r.RevertWrites | Should -Be @($call -f 'true')
        Read-Text $pc.State.File | Should -BeExactly $text
    }

    It 'leaves a file that holds false alone' {
        $r = Test-FpsRow 'game_hots:vsync' (New-HotsPc -Variables (New-VariablesText 'vsync=false') -Gpu 'amd' -VrrPanel 'amd')
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
    }

    It 'is not applicable when <Case>' -ForEach @(
        @{ Case = 'no panel has a variable refresh rate'; Gpu = 'nvidia'; VrrPanel = ''; Line = 'vsync=true' }
        @{ Case = 'the VRR panel hangs on another adapter than the one games render on'; Gpu = 'nvidia'; VrrPanel = 'intel'; Line = 'vsync=true' }
        @{ Case = 'no vendor driver renders'; Gpu = ''; VrrPanel = ''; Line = 'vsync=true' }
        @{ Case = 'the file lacks the key'; Gpu = 'nvidia'; VrrPanel = 'nvidia'; Line = 'height=1080' }
    ) {
        $text = New-VariablesText $Line
        $pc = New-HotsPc -Variables $text -Gpu $Gpu -VrrPanel $VrrPanel
        (Test-FpsRow 'game_hots:vsync' $pc).Before | Should -Be 'not-applicable'
        $pc.Log.Count | Should -Be 0
        Read-Text $pc.State.File | Should -BeExactly $text
    }

    It 'is not applicable when the game is not there' {
        (Test-FpsRow 'game_hots:vsync' (New-HotsPc -Variables $null -Gpu 'nvidia' -VrrPanel 'nvidia')).Before | Should -Be 'not-applicable'
    }
}
