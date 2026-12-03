# The game config reader and writer (#129 G1, G2, G3, G5). Every file lives in
# TestDrive; the registry, the known folders and the process list are mocked,
# so nothing here reads or changes the machine.
BeforeDiscovery {
    $tab = [string][char]9
    $script:formats = @(
        @{ Format = 'line'; Fixture = 'mw4_global.txt'; Key = @('TextureQuality@0'); Value = '3'; Old = 'TextureQuality@0;61129;7764 = 1 // 0 to 3'; New = 'TextureQuality@0;61129;7764 = 3 // 0 to 3'; Before = '1' }
        @{ Format = 'ini'; Fixture = 'settings.ini'; Key = @('bUseVSync'); Value = 'True'; Old = 'bUseVSync=False'; New = 'bUseVSync=True'; Before = 'False' }
        @{ Format = 'cst'; Fixture = 'mw3_options.cst'; Key = @('VSync'); Value = 'true'; Old = 'VSync:0.0 = "false"'; New = 'VSync:0.0 = "true"'; Before = 'false' }
        @{ Format = 'keyvalues'; Fixture = 'steam_config.vdf'; Key = @('InstallConfigStore', 'Software', 'Valve', 'Steam', 'AllowDownloadsDuringGameplay'); Value = '0'; Old = ('"AllowDownloadsDuringGameplay"' + $tab + $tab + '"1"'); New = ('"AllowDownloadsDuringGameplay"' + $tab + $tab + '"0"'); Before = '1' }
        @{ Format = 'json'; Fixture = 'battlenet.config'; Key = @('Client', 'Install', 'DownloadLimitNextPatchInBps'); Value = '1000'; Old = '"DownloadLimitNextPatchInBps": "0"'; New = '"DownloadLimitNextPatchInBps": "1000"'; Before = '0' }
    )
    $script:shapes = @(
        @{ Shape = 'LF, no BOM'; Eol = 'lf'; Encoding = 'utf8'; Bom = '' }
        @{ Shape = 'CRLF, no BOM'; Eol = 'crlf'; Encoding = 'utf8'; Bom = '' }
        @{ Shape = 'LF, UTF-8 BOM'; Eol = 'lf'; Encoding = 'utf8'; Bom = 'EF-BB-BF' }
        @{ Shape = 'CRLF, UTF-8 BOM'; Eol = 'crlf'; Encoding = 'utf8'; Bom = 'EF-BB-BF' }
        @{ Shape = 'CRLF, UTF-16 LE BOM'; Eol = 'crlf'; Encoding = 'utf16le'; Bom = 'FF-FE' }
        @{ Shape = 'LF, UTF-16 BE BOM'; Eol = 'lf'; Encoding = 'utf16be'; Bom = 'FE-FF' }
    )
    $script:roundTrips = foreach ($f in $script:formats) { foreach ($s in $script:shapes) { $f + $s } }
}

Describe 'GameConfig' {
    BeforeAll {
        . (Join-Path $PSScriptRoot '../GameConfig.ps1')

        $script:fixtures = Join-Path $PSScriptRoot 'fixtures/gameconfig'
        $script:utf8 = New-Object Text.UTF8Encoding($false)
        $script:tab = [string][char]9
        $script:steamKey = @('InstallConfigStore', 'Software', 'Valve', 'Steam')

        # A fixture as LF text, whatever line endings the checkout gave the file.
        function script:Get-Fixture([string]$Name) {
            [IO.File]::ReadAllText((Join-Path $script:fixtures $Name), $script:utf8).Replace("`r`n", "`n")
        }

        function script:ConvertTo-FileBytes([string]$Text, [string]$Eol = 'lf', [string]$Encoding = 'utf8', [string]$Bom = '') {
            if ($Eol -ceq 'crlf') { $Text = $Text.Replace("`n", "`r`n") }
            $coder = $script:utf8
            if ($Encoding -ceq 'utf16le') { $coder = New-Object Text.UnicodeEncoding($false, $false) }
            if ($Encoding -ceq 'utf16be') { $coder = New-Object Text.UnicodeEncoding($true, $false) }
            $head = @()
            if ($Bom) { $head = @($Bom.Split('-') | ForEach-Object { [Convert]::ToByte($_, 16) }) }
            [byte[]](@($head) + @($coder.GetBytes($Text)))
        }

        # Writes the bytes into a new folder under the fake user profile.
        function script:New-GameFile {
            param([byte[]]$Bytes, [string]$Name = 'config.txt', [string]$Under = $script:user)
            $dir = Join-Path $Under ([Guid]::NewGuid().ToString('N'))
            [void](New-Item -ItemType Directory -Path $dir -Force)
            $path = Join-Path $dir $Name
            [IO.File]::WriteAllBytes($path, $Bytes)
            $path
        }

        function script:New-TextFile([string]$Path, [string]$Text = "x`n", [long]$Time = 0) {
            [void](New-Item -ItemType Directory -Path (Split-Path -Parent $Path) -Force)
            [IO.File]::WriteAllBytes($Path, $script:utf8.GetBytes($Text))
            if ($Time -gt 0) { [IO.File]::SetLastWriteTimeUtc($Path, (New-Object DateTime(2026, 1, 1, 0, 0, 0, [DateTimeKind]::Utc)).AddSeconds($Time)) }
        }

        function script:Get-Hex([string]$Path) { [BitConverter]::ToString([IO.File]::ReadAllBytes($Path)) }

        function script:New-DirLink([string]$Path, [string]$Target) {
            $type = 'SymbolicLink'
            if ($env:OS -ceq 'Windows_NT') { $type = 'Junction' }
            [void](New-Item -ItemType $type -Path $Path -Target $Target)
        }

        # A call that must throw the given code and leave the file as it was.
        function script:Assert-Refused([scriptblock]$Call, [string]$Path, [string]$Code) {
            $before = Get-Hex $Path
            $time = [IO.File]::GetLastWriteTimeUtc($Path)
            $Call | Should -Throw "$Code*"
            Get-Hex $Path | Should -BeExactly $before
            [IO.File]::GetLastWriteTimeUtc($Path) | Should -Be $time
            @(Get-ChildItem -LiteralPath (Split-Path -Parent $Path) -Force).Count | Should -Be 1
        }

        Mock Get-FpsGameRegistryValue { $null }
        Mock Get-FpsGameProcessList { @() }
        Mock Get-FpsGameFolder {
            switch -CaseSensitive ($Name) {
                'UserProfile' { $script:user }
                'MyDocuments' { Join-Path $script:user 'Documents' }
                'LocalApplicationData' { Join-Path $script:user 'Local' }
                'ApplicationData' { Join-Path $script:user 'Roaming' }
                'CommonApplicationData' { Join-Path $script:machine 'ProgramData' }
            }
        }
    }

    BeforeEach {
        $script:machine = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
        $script:user = Join-Path $script:machine 'user'
        [void](New-Item -ItemType Directory -Path $script:user -Force)
    }

    Context 'every format keeps the bytes it did not change' {
        It '<Format> writes one value into a <Shape> file and nothing else moves' -ForEach $script:roundTrips {
            $text = Get-Fixture $Fixture
            $text | Should -BeLike "*$([WildcardPattern]::Escape($Old))*"
            $path = New-GameFile (ConvertTo-FileBytes $text $Eol $Encoding $Bom)

            Get-FpsGameValue -Path $path -Format $Format -Key $Key | Should -BeExactly $Before
            Set-FpsGameValue -Path $path -Format $Format -Key $Key -Value $Value -Game 'mw4' | Should -BeExactly $Value

            Get-Hex $path | Should -BeExactly ([BitConverter]::ToString((ConvertTo-FileBytes $text.Replace($Old, $New) $Eol $Encoding $Bom)))
            Get-FpsGameValue -Path $path -Format $Format -Key $Key | Should -BeExactly $Value
            @(Get-ChildItem -LiteralPath (Split-Path -Parent $path) -Force).Count | Should -Be 1
        }

        It '<Format> refuses a key the file does not hold and adds no line' -ForEach $script:formats {
            $path = New-GameFile (ConvertTo-FileBytes (Get-Fixture $Fixture))
            $missing = @($Key)
            $missing[$missing.Count - 1] = 'NoSuchKey@0'
            { Get-FpsGameValue -Path $path -Format $Format -Key $missing } | Should -Throw 'key-missing*'
            Assert-Refused { Set-FpsGameValue -Path $path -Format $Format -Key $missing -Value '1' -Game 'mw4' } $path 'key-missing'
        }

        It '<Format> does not touch the file when the value is already there' -ForEach $script:formats {
            $path = New-GameFile (ConvertTo-FileBytes (Get-Fixture $Fixture))
            $stamp = (New-Object DateTime(2020, 1, 2, 3, 4, 5, [DateTimeKind]::Utc))
            [IO.File]::SetLastWriteTimeUtc($path, $stamp)
            # The game is open: with nothing to change, that is no reason to fail.
            Mock Get-FpsGameProcessList { [pscustomobject]@{ Name = 'cod26-cod'; Path = $null } }
            Set-FpsGameValue -Path $path -Format $Format -Key $Key -Value $Before -Game 'mw4' | Should -BeExactly $Before
            [IO.File]::GetLastWriteTimeUtc($path) | Should -Be $stamp
        }

        It 'reads a missing file as an error, not as a value' {
            { Get-FpsGameValue -Path (Join-Path $script:user 'none.txt') -Format line -Key 'A@0' } | Should -Throw 'file-missing*'
            { Set-FpsGameValue -Path (Join-Path $script:user 'none.txt') -Format line -Key 'A@0' -Value '1' -Game 'mw4' } | Should -Throw 'file-missing*'
            Test-Path -LiteralPath (Join-Path $script:user 'none.txt') | Should -BeFalse
        }

        It 'refuses a file whose bytes are not text' {
            $bytes = [byte[]](@($script:utf8.GetBytes("A@0 = 1`n")) + @(0xC3, 0x28, 0x0A))
            $path = New-GameFile $bytes
            Assert-Refused { Set-FpsGameValue -Path $path -Format line -Key 'A@0' -Value '2' -Game 'mw4' } $path ''
            $path = New-GameFile ([byte[]](@($script:utf8.GetBytes("A@0 = 1`n")) + @(0x00, 0x0A)))
            Assert-Refused { Set-FpsGameValue -Path $path -Format line -Key 'A@0' -Value '2' -Game 'mw4' } $path 'file-not-text'
        }
    }

    Context 'line config (MW4, MW3 gamerprofile)' {
        BeforeEach { $script:mw4 = New-GameFile (ConvertTo-FileBytes (Get-Fixture 'mw4_global.txt')) }

        It 'keeps the scope apart: DxrMode@0 and DxrMode@1 are two settings' {
            Get-FpsGameValue -Path $script:mw4 -Format line -Key 'DxrMode@0' | Should -BeExactly 'Off'
            Get-FpsGameValue -Path $script:mw4 -Format line -Key 'DxrMode@1' | Should -BeExactly 'Low'
            Set-FpsGameValue -Path $script:mw4 -Format line -Key 'DxrMode@1' -Value 'Ultra' -Game 'mw4' | Should -BeExactly 'Ultra'
            Get-FpsGameValue -Path $script:mw4 -Format line -Key 'DxrMode@0' | Should -BeExactly 'Off'
            Assert-Refused { Set-FpsGameValue -Path $script:mw4 -Format line -Key 'DxrMode@0' -Value 'Ultra' -Game 'mw4' } $script:mw4 'value-refused'
        }

        It 'refuses <Value> for <Key>: outside the range the line states' -ForEach @(
            @{ Key = 'TextureQuality@0'; Value = '4' }
            @{ Key = 'TextureQuality@0'; Value = '-1' }
            @{ Key = 'TextureQuality@0'; Value = 'high' }
            @{ Key = 'TextureQuality@0'; Value = 'NaN' }
            @{ Key = 'MusicVolume@0'; Value = '1.5' }
            @{ Key = 'AspectRatio@0'; Value = 'ultrawide' }
        ) {
            Assert-Refused { Set-FpsGameValue -Path $script:mw4 -Format line -Key $Key -Value $Value -Game 'mw4' } $script:mw4 'value-refused'
        }

        It 'writes a choice in the spelling the file lists' {
            Set-FpsGameValue -Path $script:mw4 -Format line -Key 'DxrMode@1' -Value 'ULTRA' -Game 'mw4' | Should -BeExactly 'Ultra'
            Set-FpsGameValue -Path $script:mw4 -Format line -Key 'AspectRatio@0' -Value 'Wide 16:9' -Game 'mw4' | Should -BeExactly 'wide 16:9'
            Get-FpsGameValue -Path $script:mw4 -Format line -Key 'AspectRatio@0' | Should -BeExactly 'wide 16:9'
        }

        It 'writes a number the way the file writes it, in the invariant culture' {
            $old = [Threading.Thread]::CurrentThread.CurrentCulture
            try {
                [Threading.Thread]::CurrentThread.CurrentCulture = New-Object Globalization.CultureInfo('fr-FR')
                Set-FpsGameValue -Path $script:mw4 -Format line -Key 'MusicVolume@0' -Value 0.5 -Game 'mw4' | Should -BeExactly '0.500000'
            }
            finally { [Threading.Thread]::CurrentThread.CurrentCulture = $old }
            (Get-Fixture 'mw4_global.txt').Replace('= 0.750000 //', '= 0.500000 //') | Should -BeExactly ([IO.File]::ReadAllText($script:mw4, $script:utf8))
        }

        It 'writes a line that has no range comment as given, and an empty value where the line has one' {
            Set-FpsGameValue -Path $script:mw4 -Format line -Key 'Resolution@0' -Value '1920x1080' -Game 'mw4' | Should -BeExactly '1920x1080'
            Get-FpsGameValue -Path $script:mw4 -Format line -Key 'VoiceOutputDevice@0' | Should -BeExactly ''
            Set-FpsGameValue -Path $script:mw4 -Format line -Key 'VoiceOutputDevice@0' -Value 'Speakers' -Game 'mw4' | Should -BeExactly 'Speakers'
            # Whatever follows the equals sign in the fixture stays; the value lands after it.
            $line = @((Get-Fixture 'mw4_global.txt').Split([char]10) | Where-Object { $_ -clike 'VoiceOutputDevice@0*' })[0]
            [IO.File]::ReadAllText($script:mw4, $script:utf8) | Should -BeLike "*`n${line}Speakers`n*"
        }

        It 'refuses a value that is not one plain line: <Name>' -ForEach @(
            @{ Name = 'line feed'; Value = "1`nInjected@0 = 1" }
            @{ Name = 'carriage return'; Value = "1`rx" }
            @{ Name = 'quote'; Value = 'a"b' }
            @{ Name = 'comment start'; Value = '1 // 0 to 9' }
            @{ Name = 'outer space'; Value = ' 1920x1080' }
        ) {
            Assert-Refused { Set-FpsGameValue -Path $script:mw4 -Format line -Key 'Resolution@0' -Value $Value -Game 'mw4' } $script:mw4 'value-refused'
        }

        It 'refuses a key without its @scope' {
            { Get-FpsGameValue -Path $script:mw4 -Format line -Key 'TextureQuality' } | Should -Throw 'key-invalid*'
            { Get-FpsGameValue -Path $script:mw4 -Format line -Key 'TextureQuality@x' } | Should -Throw 'key-invalid*'
        }

        It 'does not read MW3''s older schema unless asked, and never for a wrong scope' {
            $path = New-GameFile (ConvertTo-FileBytes (Get-Fixture 'mw3_profile_old.cst') 'lf' 'utf8' 'EF-BB-BF')
            { Get-FpsGameValue -Path $path -Format line -Key 'Sprint Assist Delay KBM@0' } | Should -Throw 'key-missing*'
            $new = New-GameFile (ConvertTo-FileBytes (Get-Fixture 'mw3_profile.cst'))
            { Get-FpsGameValue -Path $new -Format line -Key 'Sprint Assist Delay KBM@1' -ScopeOptional } | Should -Throw 'key-missing*'
        }

        It 'reads and writes both MW3 gamerprofile schemas with -ScopeOptional' {
            $old = Get-Fixture 'mw3_profile_old.cst'
            $path = New-GameFile (ConvertTo-FileBytes $old 'lf' 'utf8' 'EF-BB-BF')
            Get-FpsGameValue -Path $path -Format line -Key 'Sprint Assist Delay KBM@0' -ScopeOptional | Should -BeExactly '400'
            Set-FpsGameValue -Path $path -Format line -Key 'Sprint Assist Delay KBM@0' -Value '0' -Game 'mw3' -ScopeOptional | Should -BeExactly '0'
            Get-Hex $path | Should -BeExactly ([BitConverter]::ToString((ConvertTo-FileBytes $old.Replace('KBM@ 400 //', 'KBM@ 0 //') 'lf' 'utf8' 'EF-BB-BF')))
            Assert-Refused { Set-FpsGameValue -Path $path -Format line -Key 'Sprint Assist Delay KBM@0' -Value '' -Game 'mw3' -ScopeOptional } $path 'value-refused'
            Assert-Refused { Set-FpsGameValue -Path $path -Format line -Key 'Sprint Assist Delay KBM@0' -Value '12751' -Game 'mw3' -ScopeOptional } $path 'value-refused'

            $new = New-GameFile (ConvertTo-FileBytes (Get-Fixture 'mw3_profile.cst'))
            Set-FpsGameValue -Path $new -Format line -Key 'FieldOfView@0' -Value '110' -Game 'mw3' -ScopeOptional | Should -BeExactly '110.000000'
            Get-FpsGameValue -Path $new -Format line -Key 'Sprint Assist Delay KBM@0' -ScopeOptional | Should -BeExactly '400'
        }

        It 'refuses a key that two lines carry' {
            $path = New-GameFile (ConvertTo-FileBytes "A@0;1 = 1`nA@0;2 = 2`n")
            { Get-FpsGameValue -Path $path -Format line -Key 'A@0' } | Should -Throw 'key-ambiguous*'
            Assert-Refused { Set-FpsGameValue -Path $path -Format line -Key 'A@0' -Value '3' -Game 'mw4' } $path 'key-ambiguous'
        }
    }

    Context 'ini' {
        It 'reads and writes Key=Value, Key = "Value" and the slot form Key[n]=Value' {
            $ini = New-GameFile (ConvertTo-FileBytes (Get-Fixture 'settings.ini'))
            Get-FpsGameValue -Path $ini -Format ini -Key 'VerticalSyncEnabled' | Should -BeExactly '0'
            Set-FpsGameValue -Path $ini -Format ini -Key 'VerticalSyncEnabled' -Value '1' -Game 'mw4' | Should -BeExactly '1'
            [IO.File]::ReadAllText($ini, $script:utf8) | Should -BeLike "*`nVerticalSyncEnabled = `"1`"`n*"

            $hots = Get-Fixture 'hots_variables.txt'
            $path = New-GameFile (ConvertTo-FileBytes $hots 'crlf' 'utf8' 'EF-BB-BF')
            Get-FpsGameValue -Path $path -Format ini -Key 'GraphicsOptionTextureQuality' | Should -BeExactly '0'
            Set-FpsGameValue -Path $path -Format ini -Key 'GraphicsOptionTextureQuality' -Value '2' -Game 'mw4' | Should -BeExactly '2'
            Get-Hex $path | Should -BeExactly ([BitConverter]::ToString((ConvertTo-FileBytes $hots.Replace('Quality[2]=0', 'Quality[2]=2') 'crlf' 'utf8' 'EF-BB-BF')))
        }

        It 'writes a key that appears twice in both places and reads the first' {
            $text = Get-Fixture 'settings.ini'
            $path = New-GameFile (ConvertTo-FileBytes $text)
            Set-FpsGameValue -Path $path -Format ini -Key 'FrameRateLimit' -Value '237' -Game 'mw4' | Should -BeExactly '237.000000'
            [IO.File]::ReadAllText($path, $script:utf8) | Should -BeExactly $text.Replace('FrameRateLimit=0.000000', 'FrameRateLimit=237.000000')
            Get-FpsGameValue -Path $path -Format ini -Key 'FrameRateLimit' | Should -BeExactly '237.000000'
        }

        It 'finds a key in another letter case under tr-TR (i and I)' {
            $path = New-GameFile (ConvertTo-FileBytes (Get-Fixture 'settings.ini'))
            $old = [Threading.Thread]::CurrentThread.CurrentCulture
            try {
                [Threading.Thread]::CurrentThread.CurrentCulture = New-Object Globalization.CultureInfo('tr-TR')
                Get-FpsGameValue -Path $path -Format ini -Key 'FRAMERATELIMIT' | Should -BeExactly '0.000000'
                Get-FpsGameValue -Path $path -Format ini -Key 'verticalsyncenabled' | Should -BeExactly '0'
            }
            finally { [Threading.Thread]::CurrentThread.CurrentCulture = $old }
        }

        It 'does not take a longer key for the one asked' {
            $path = New-GameFile (ConvertTo-FileBytes "MaxFrameRate=60`nFrameRate=30`n")
            Get-FpsGameValue -Path $path -Format ini -Key 'FrameRate' | Should -BeExactly '30'
        }
    }

    Context 'MW3 options (.cst)' {
        BeforeEach { $script:cst = New-GameFile (ConvertTo-FileBytes (Get-Fixture 'mw3_options.cst')) }

        It 'reads a name under any scope, and an exact Name:scope' {
            Get-FpsGameValue -Path $script:cst -Format cst -Key 'DLSSSharpness' | Should -BeExactly '0.500000'
            Get-FpsGameValue -Path $script:cst -Format cst -Key 'DLSSSharpness:2.0' | Should -BeExactly '0.500000'
            { Get-FpsGameValue -Path $script:cst -Format cst -Key 'DLSSSharpness:0.0' } | Should -Throw 'key-missing*'
            Get-FpsGameValue -Path $script:cst -Format cst -Key 'Twice:1.0' | Should -BeExactly 'b'
            { Get-FpsGameValue -Path $script:cst -Format cst -Key 'Twice' } | Should -Throw 'key-ambiguous*'
        }

        It 'keeps the quotes, the scope and the number format' {
            Set-FpsGameValue -Path $script:cst -Format cst -Key 'VideoMemoryScale' -Value '0.7' -Game 'mw3' | Should -BeExactly '0.700000'
            [IO.File]::ReadAllText($script:cst, $script:utf8) | Should -BeExactly (Get-Fixture 'mw3_options.cst').Replace('"0.800000"', '"0.700000"')
        }

        It 'reads a choice list written in brackets, as the game writes it' {
            # Seen in a real options file: // one of [Low, Medium, High]
            $path = New-GameFile (ConvertTo-FileBytes "ShaderQuality:0.0 = `"High`" // one of [Low, Medium, High]`n")
            Set-FpsGameValue -Path $path -Format cst -Key 'ShaderQuality' -Value 'low' -Game 'mw3' | Should -BeExactly 'Low'
            Set-FpsGameValue -Path $path -Format cst -Key 'ShaderQuality' -Value 'High' -Game 'mw3' | Should -BeExactly 'High'
            Assert-Refused { Set-FpsGameValue -Path $path -Format cst -Key 'ShaderQuality' -Value 'Ultra' -Game 'mw3' } $path 'value-refused'
        }

        It 'refuses a value outside the range the line states' {
            Assert-Refused { Set-FpsGameValue -Path $script:cst -Format cst -Key 'RendererWorkerCount' -Value '17' -Game 'mw3' } $script:cst 'value-refused'
            Set-FpsGameValue -Path $script:cst -Format cst -Key 'RendererWorkerCount' -Value '-1' -Game 'mw3' | Should -BeExactly '-1'
        }
    }

    Context 'KeyValues (Steam, CS2, Apex)' {
        BeforeEach { $script:vdf = New-GameFile (ConvertTo-FileBytes (Get-Fixture 'steam_config.vdf') 'lf' 'utf8' 'EF-BB-BF') }

        It 'reads by the path of block names, in any letter case' {
            Get-FpsGameValue -Path $script:vdf -Format keyvalues -Key ($script:steamKey + 'Other') | Should -BeExactly 'x'
            Get-FpsGameValue -Path $script:vdf -Format keyvalues -Key @('installconfigstore', 'software', 'valve', 'steam', 'other') | Should -BeExactly 'x'
            Get-FpsGameValue -Path $script:vdf -Format keyvalues -Key ($script:steamKey + 'Bare') | Should -BeExactly '7'
            $apex = New-GameFile (ConvertTo-FileBytes (Get-Fixture 'apex_videoconfig.txt'))
            Get-FpsGameValue -Path $apex -Format keyvalues -Key 'VideoConfig', 'setting.mat_vsync_mode' | Should -BeExactly '0'
        }

        It 'does not read a commented line, a key at another depth or a block as a value' {
            { Get-FpsGameValue -Path $script:vdf -Format keyvalues -Key ($script:steamKey + 'Commented') } | Should -Throw 'key-missing*'
            { Get-FpsGameValue -Path $script:vdf -Format keyvalues -Key 'InstallConfigStore', 'Other' } | Should -Throw 'key-missing*'
            { Get-FpsGameValue -Path $script:vdf -Format keyvalues -Key 'InstallConfigStore', 'Software' } | Should -Throw 'key-missing*'
        }

        It 'refuses a value that would break the file' -ForEach @(
            @{ Value = 'x"' + [char]10 + '"Injected" "1' }
            @{ Value = 'a"b' }
            @{ Value = 'a\b' }
        ) {
            Assert-Refused { Set-FpsGameValue -Path $script:vdf -Format keyvalues -Key ($script:steamKey + 'Other') -Value $Value -Game 'mw4' } $script:vdf 'value-refused'
        }

        It 'writes a bare value bare, and refuses one that needs quotes there' {
            Set-FpsGameValue -Path $script:vdf -Format keyvalues -Key ($script:steamKey + 'Bare') -Value '8' -Game 'mw4' | Should -BeExactly '8'
            [IO.File]::ReadAllText($script:vdf, $script:utf8) | Should -BeLike "*Bare$($script:tab)$($script:tab)8`n*"
            Assert-Refused { Set-FpsGameValue -Path $script:vdf -Format keyvalues -Key ($script:steamKey + 'Bare') -Value 'two words' -Game 'mw4' } $script:vdf 'value-refused'
        }

        It 'fails closed on a broken file: <Name>' -ForEach @(
            @{ Name = 'block not closed'; Text = "`"a`"`n{`n`"k`" `"v`"`n" }
            @{ Name = 'quote not closed'; Text = "`"a`"`n{`n`"k`" `"v`n}`n" }
            @{ Name = 'block closed twice'; Text = "`"a`"`n{`n`"k`" `"v`"`n}`n}`n" }
        ) {
            $path = New-GameFile (ConvertTo-FileBytes $Text)
            { Get-FpsGameValue -Path $path -Format keyvalues -Key 'a', 'k' } | Should -Throw 'file-broken*'
            Assert-Refused { Set-FpsGameValue -Path $path -Format keyvalues -Key 'a', 'k' -Value 'w' -Game 'mw4' } $path 'file-broken'
        }
    }

    Context 'JSON (Battle.net)' {
        BeforeEach { $script:json = New-GameFile (ConvertTo-FileBytes (Get-Fixture 'battlenet.config')) }

        It 'reads one scalar by its path and no namesake at another depth' {
            Get-FpsGameValue -Path $script:json -Format json -Key 'Client', 'HardwareAcceleration' | Should -BeExactly 'true'
            Get-FpsGameValue -Path $script:json -Format json -Key 'HardwareAcceleration' | Should -BeExactly 'outer'
            Get-FpsGameValue -Path $script:json -Format json -Key 'Client', 'Install', 'Count' | Should -BeExactly '3'
            Get-FpsGameValue -Path $script:json -Format json -Key 'Client', 'Note' | Should -BeExactly 'a\b "q"'
            { Get-FpsGameValue -Path $script:json -Format json -Key 'Client', 'List', 'HardwareAcceleration' } | Should -Throw 'key-missing*'
        }

        It 'refuses an object or a list at the path' {
            { Get-FpsGameValue -Path $script:json -Format json -Key 'Client', 'Install' } | Should -Throw 'key-not-scalar*'
            { Get-FpsGameValue -Path $script:json -Format json -Key 'Client', 'List' } | Should -Throw 'key-not-scalar*'
            Assert-Refused { Set-FpsGameValue -Path $script:json -Format json -Key 'Games' -Value '1' -Game 'mw4' } $script:json 'key-not-scalar'
        }

        It 'keeps a number a number and a string a string' {
            Set-FpsGameValue -Path $script:json -Format json -Key 'Client', 'Install', 'Count' -Value '4' -Game 'mw4' | Should -BeExactly '4'
            [IO.File]::ReadAllText($script:json, $script:utf8) | Should -BeExactly (Get-Fixture 'battlenet.config').Replace('"Count": 3', '"Count": 4')
            Assert-Refused { Set-FpsGameValue -Path $script:json -Format json -Key 'Client', 'Install', 'Count' -Value 'many' -Game 'mw4' } $script:json 'value-refused'
            Assert-Refused { Set-FpsGameValue -Path $script:json -Format json -Key 'Client', 'HardwareAcceleration' -Value 'a\b' -Game 'mw4' } $script:json 'value-refused'
        }

        It 'fails closed on a broken file' {
            $path = New-GameFile (ConvertTo-FileBytes "{ `"a`": { `"k`": `"v`" }`n")
            Assert-Refused { Set-FpsGameValue -Path $path -Format json -Key 'a', 'k' -Value 'w' -Game 'mw4' } $path 'file-broken'
        }
    }

    Context 'the write is refused when it is not safe' {
        BeforeEach { $script:mw4 = New-GameFile (ConvertTo-FileBytes (Get-Fixture 'mw4_global.txt')) }

        It 'refuses while the game runs' {
            Mock Get-FpsGameProcessList { [pscustomobject]@{ Name = 'COD26-COD'; Path = $null } }
            Assert-Refused { Set-FpsGameValue -Path $script:mw4 -Format line -Key 'TextureQuality@0' -Value '3' -Game 'mw4' } $script:mw4 'game-running'
        }

        It 'refuses when it cannot tell whether the game runs' {
            Assert-Refused { Set-FpsGameValue -Path $script:mw4 -Format line -Key 'TextureQuality@0' -Value '3' -Game 'somegame' } $script:mw4 'game-unknown'
        }

        It 'clears a read-only flag, writes, and does not set the flag again' {
            [IO.File]::SetAttributes($script:mw4, [IO.FileAttributes]::ReadOnly)
            Set-FpsGameValue -Path $script:mw4 -Format line -Key 'TextureQuality@0' -Value '3' -Game 'mw4' | Should -BeExactly '3'
            Get-FpsGameValue -Path $script:mw4 -Format line -Key 'TextureQuality@0' | Should -BeExactly '3'
            ([IO.File]::GetAttributes($script:mw4) -band [IO.FileAttributes]::ReadOnly) | Should -Be 0
        }

        It 'refuses a file outside the user folders and the game folder, and allows the game folder' {
            $outside = New-GameFile (ConvertTo-FileBytes (Get-Fixture 'mw4_global.txt')) -Under (Join-Path $script:machine 'elsewhere')
            Assert-Refused { Set-FpsGameValue -Path $outside -Format line -Key 'TextureQuality@0' -Value '3' -Game 'mw4' } $outside 'place-refused'
            $dir = Split-Path -Parent $outside
            Set-FpsGameValue -Path $outside -Format line -Key 'TextureQuality@0' -Value '3' -Game 'mw4' -InstallDir $dir | Should -BeExactly '3'
        }

        It 'refuses a file reached through a linked folder' {
            $real = Split-Path -Parent $script:mw4
            $link = Join-Path $script:user 'linked'
            New-DirLink $link $real
            $through = Join-Path $link 'config.txt'
            $before = Get-Hex $script:mw4
            { Set-FpsGameValue -Path $through -Format line -Key 'TextureQuality@0' -Value '3' -Game 'mw4' } | Should -Throw 'place-refused*'
            Get-Hex $script:mw4 | Should -BeExactly $before
        }

        # G2r: the place check is made again at the moment of each write, so a
        # folder swapped for a link after the first check is not written through.
        It 'refuses a game folder that is itself a link' {
            $real = Split-Path -Parent (New-GameFile (ConvertTo-FileBytes (Get-Fixture 'mw4_global.txt')) -Under (Join-Path $script:machine 'elsewhere'))
            $link = Join-Path $script:machine 'game'
            New-DirLink $link $real
            $before = Get-Hex (Join-Path $real 'config.txt')
            { Set-FpsGameValue -Path (Join-Path $link 'config.txt') -Format line -Key 'TextureQuality@0' -Value '3' -Game 'mw4' -InstallDir $link } | Should -Throw 'place-refused*'
            Get-Hex (Join-Path $real 'config.txt') | Should -BeExactly $before
            @(Get-ChildItem -LiteralPath $real -Force).Count | Should -Be 1
        }

        It 'refuses a folder swapped for a link between the first check and the write' {
            $victim = New-GameFile (ConvertTo-FileBytes (Get-Fixture 'mw4_global.txt')) -Under (Join-Path $script:machine 'victim')
            $before = Get-Hex $victim
            $script:swap = @{ Dir = (Split-Path -Parent $script:mw4); Victim = (Split-Path -Parent $victim); Done = $false }
            # The process list is read after the first check and before the write.
            Mock Get-FpsGameProcessList {
                if (-not $script:swap.Done) {
                    $script:swap.Done = $true
                    Move-Item -LiteralPath $script:swap.Dir -Destination ($script:swap.Dir + '.real')
                    New-DirLink $script:swap.Dir $script:swap.Victim
                }
                @()
            }
            { Set-FpsGameValue -Path $script:mw4 -Format line -Key 'TextureQuality@0' -Value '3' -Game 'mw4' } | Should -Throw 'place-refused*'
            $script:swap.Done | Should -BeTrue
            Get-Hex $victim | Should -BeExactly $before
            Get-Hex (Join-Path ($script:swap.Dir + '.real') 'config.txt') | Should -BeExactly $before
            @(Get-ChildItem -LiteralPath $script:swap.Victim -Force).Count | Should -Be 1
        }

        It 'refuses a folder swapped for a link while a failed replace waits for its next attempt' {
            $victim = New-GameFile (ConvertTo-FileBytes (Get-Fixture 'mw4_global.txt')) -Under (Join-Path $script:machine 'victim')
            $before = Get-Hex $victim
            $script:swap = @{ Dir = (Split-Path -Parent $script:mw4); Victim = (Split-Path -Parent $victim); Temp = $null; Bytes = $null; Done = $false }
            # The known folders are asked by every place check. The first check
            # that finds the temp file takes it away, so the first replace fails.
            Mock Get-FpsGameFolder {
                if ($null -eq $script:swap.Temp) {
                    $found = @(Get-ChildItem -LiteralPath $script:swap.Dir -Filter '*.fpstune-tmp' -Force)
                    if ($found.Count -eq 1) {
                        $script:swap.Temp = $found[0].Name
                        $script:swap.Bytes = [IO.File]::ReadAllBytes($found[0].FullName)
                        [IO.File]::Delete($found[0].FullName)
                    }
                }
                switch -CaseSensitive ($Name) {
                    'UserProfile' { $script:user }
                    'MyDocuments' { Join-Path $script:user 'Documents' }
                    'LocalApplicationData' { Join-Path $script:user 'Local' }
                    'ApplicationData' { Join-Path $script:user 'Roaming' }
                }
            }
            # The wait between two attempts is the attacker's window: the folder
            # becomes a link to another folder that holds the same two names.
            Mock Start-Sleep {
                if ($script:swap.Temp -and -not $script:swap.Done) {
                    $script:swap.Done = $true
                    Move-Item -LiteralPath $script:swap.Dir -Destination ($script:swap.Dir + '.real')
                    New-DirLink $script:swap.Dir $script:swap.Victim
                    [IO.File]::WriteAllBytes((Join-Path $script:swap.Victim $script:swap.Temp), $script:swap.Bytes)
                }
            }
            { Set-FpsGameValue -Path $script:mw4 -Format line -Key 'TextureQuality@0' -Value '3' -Game 'mw4' } | Should -Throw 'place-refused*'
            $script:swap.Done | Should -BeTrue -Because 'the first replace failed and the write waited'
            Get-Hex $victim | Should -BeExactly $before
            Get-Hex (Join-Path ($script:swap.Dir + '.real') 'config.txt') | Should -BeExactly $before
        }

        It 'refuses while another writer holds the file, then writes once it is free' {
            $sha = [Security.Cryptography.SHA256]::Create()
            $hash = [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes([IO.Path]::GetFullPath($script:mw4).ToLowerInvariant()))).Replace('-', '')
            $sha.Dispose()
            $taken = New-Object Threading.ManualResetEvent($false)
            $release = New-Object Threading.ManualResetEvent($false)
            $other = [powershell]::Create()
            [void]$other.AddScript({
                    param($Name, $Taken, $Release)
                    $mutex = New-Object Threading.Mutex($false, $Name)
                    [void]$mutex.WaitOne()
                    [void]$Taken.Set()
                    [void]$Release.WaitOne(30000)
                    $mutex.ReleaseMutex()
                    $mutex.Dispose()
                }).AddArgument('Global\fpstune-gameconfig-' + $hash).AddArgument($taken).AddArgument($release)
            $job = $other.BeginInvoke()
            try {
                $taken.WaitOne(10000) | Should -BeTrue
                Assert-Refused { Set-FpsGameValue -Path $script:mw4 -Format line -Key 'TextureQuality@0' -Value '3' -Game 'mw4' -LockTimeoutMs 200 } $script:mw4 'file-locked'
            }
            finally {
                [void]$release.Set()
                $other.EndInvoke($job)
                $other.Dispose()
            }
            Set-FpsGameValue -Path $script:mw4 -Format line -Key 'TextureQuality@0' -Value '3' -Game 'mw4' -LockTimeoutMs 200 | Should -BeExactly '3'
        }

        It 'leaves no temp file behind when the replace fails' {
            Mock Start-Sleep { }
            $dir = Split-Path -Parent $script:mw4
            # A folder takes the file's place between the read and the replace: the replace cannot succeed.
            Mock Get-FpsGameRunState {
                [IO.File]::Delete($script:mw4)
                [void](New-Item -ItemType Directory -Path $script:mw4)
                [pscustomobject]@{ State = 'not-running'; Found = @() }
            }
            { Set-FpsGameValue -Path $script:mw4 -Format line -Key 'TextureQuality@0' -Value '3' -Game 'mw4' } | Should -Throw
            @(Get-ChildItem -LiteralPath $dir -Force | ForEach-Object { $_.Name }) | Should -Be @('config.txt')
            Should -Invoke Start-Sleep -Times 5 -Exactly
        }
    }

    Context 'binary profile records (read-only)' {
        BeforeAll {
            $script:focusA = [byte[]](0x52, 0x49, 0x4d, 0x52)
            $script:focusB = [byte[]](0xfd, 0xc8, 0x27, 0x78)
            # The type bytes and the size width below are this test's own: the
            # reader takes both from its caller.
            $script:boolType = [byte[]](0x01, 0x00, 0x00, 0x00)
            $script:intType = [byte[]](0x02, 0x00, 0x00, 0x00)

            function script:New-Record([byte[]]$Key, [byte[]]$Type, [byte[]]$Value, [int]$SizeWidth = 1) {
                $size = New-Object byte[] $SizeWidth
                $size[0] = [byte]$Value.Length
                [byte[]](@($Key) + @(0) + @($Type) + @($size) + @($Value))
            }
            function script:New-Profile([byte[]]$A, [byte[]]$B) {
                $noise = [byte[]](0x10, 0x52, 0x49, 0x00, 0xfd, 0x99)
                $other = New-Record ([byte[]](0x1c, 0x42, 0x72, 0x47)) $script:intType ([byte[]](7, 0, 0, 0))
                New-GameFile ([byte[]](@($noise) + @($A) + @($other) + @($B) + @($noise))) -Name 'g.cod26.1.0.b'
            }
        }

        It 'reads Focus <Mode> from its two bool records' -ForEach @(
            @{ Mode = 'Auto'; A = 1; B = 0 }
            @{ Mode = 'Hold'; A = 0; B = 0 }
            @{ Mode = 'Toggle'; A = 0; B = 1 }
        ) {
            $path = New-Profile (New-Record $script:focusA $script:boolType ([byte[]]$A)) (New-Record $script:focusB $script:boolType ([byte[]]$B))
            $before = Get-Hex $path
            Get-FpsGameRecord -Path $path -KeyBytes $script:focusA -TypeBytes $script:boolType -Size 1 -SizeWidth 1 | Should -BeExactly ('0' + $A)
            Get-FpsGameRecord -Path $path -KeyBytes $script:focusB -TypeBytes $script:boolType -Size 1 -SizeWidth 1 | Should -BeExactly ('0' + $B)
            Get-FpsGameRecord -Path $path -KeyBytes ([byte[]](0x1c, 0x42, 0x72, 0x47)) -TypeBytes $script:intType -Size 4 -SizeWidth 1 | Should -BeExactly '07000000'
            Get-Hex $path | Should -BeExactly $before
        }

        It 'reads a record whose size field is four bytes wide' {
            $path = New-Profile (New-Record $script:focusA $script:boolType ([byte[]]1) 4) (New-Record $script:focusB $script:boolType ([byte[]]0) 4)
            Get-FpsGameRecord -Path $path -KeyBytes $script:focusA -TypeBytes $script:boolType -Size 1 -SizeWidth 4 | Should -BeExactly '01'
        }

        It 'fails closed: <Name>' -ForEach @(
            @{ Name = 'the key is missing'; Code = 'key-missing'; Second = 'none' }
            @{ Name = 'the record type differs'; Code = 'record-unreadable'; Second = 'int' }
            @{ Name = 'the size differs'; Code = 'record-unreadable'; Second = 'wide' }
            @{ Name = 'the key is there twice'; Code = 'record-unreadable'; Second = 'twice' }
            @{ Name = 'the file ends inside the record'; Code = 'record-unreadable'; Second = 'cut' }
        ) {
            $first = New-Record $script:focusA $script:boolType ([byte[]]1)
            $second = switch -CaseSensitive ($Second) {
                'none' { [byte[]](9, 9) }
                'int' { New-Record $script:focusB $script:intType ([byte[]]1) }
                'wide' { New-Record $script:focusB $script:boolType ([byte[]](1, 0)) }
                'twice' { [byte[]](@(New-Record $script:focusB $script:boolType ([byte[]]1)) + @(New-Record $script:focusB $script:boolType ([byte[]]0))) }
                'cut' { [byte[]](@($script:focusB) + @(0, 1, 0)) }
            }
            $path = New-GameFile ([byte[]](@($first) + @($second))) -Name 'g.cod26.1.0.b'
            { Get-FpsGameRecord -Path $path -KeyBytes $script:focusB -TypeBytes $script:boolType -Size 1 -SizeWidth 1 } | Should -Throw "$Code*"
        }

        It 'fails closed on a missing file' {
            { Get-FpsGameRecord -Path (Join-Path $script:user 'none.b') -KeyBytes $script:focusA -TypeBytes $script:boolType -Size 1 -SizeWidth 1 } | Should -Throw 'file-missing*'
        }
    }

    Context 'G3: is the game running' {
        BeforeEach {
            $script:install = [IO.Path]::GetFullPath((Join-Path $script:machine 'Games/Some Game'))
            New-TextFile (Join-Path $script:install 'bin/Fortnite-Client.exe')
            New-TextFile (Join-Path $script:install 'Launcher.exe')
            New-TextFile (Join-Path $script:install 'readme.txt')
        }

        It 'takes the process names from the install folder' {
            $state = Get-FpsGameRunState -Game 'somegame' -InstallDir $script:install
            $state.Source | Should -BeExactly 'install'
            $state.State | Should -BeExactly 'not-running'
            @($state.Names | Sort-Object) | Should -Be @('Fortnite-Client', 'Launcher')
        }

        It 'sees the game running by name in any letter case under tr-TR' {
            Mock Get-FpsGameProcessList { [pscustomobject]@{ Name = 'explorer'; Path = $null }; [pscustomobject]@{ Name = 'FORTNITE-CLIENT'; Path = $null } }
            $old = [Threading.Thread]::CurrentThread.CurrentCulture
            try {
                [Threading.Thread]::CurrentThread.CurrentCulture = New-Object Globalization.CultureInfo('tr-TR')
                $state = Get-FpsGameRunState -Game 'somegame' -InstallDir $script:install
            }
            finally { [Threading.Thread]::CurrentThread.CurrentCulture = $old }
            $state.State | Should -BeExactly 'running'
            $state.Found | Should -Be @('FORTNITE-CLIENT')
        }

        It 'sees a process whose image sits in the install folder, whatever its name' {
            $image = Join-Path $script:install 'deep/a/b/c/d/Other.exe'
            Mock Get-FpsGameProcessList { [pscustomobject]@{ Name = 'Other'; Path = $image } }
            (Get-FpsGameRunState -Game 'somegame' -InstallDir $script:install).State | Should -BeExactly 'running'
            Mock Get-FpsGameProcessList { [pscustomobject]@{ Name = 'Other'; Path = (Join-Path $script:machine 'Games/Some Game 2/Other.exe') } }
            (Get-FpsGameRunState -Game 'somegame' -InstallDir $script:install).State | Should -BeExactly 'not-running'
        }

        It 'takes the executable a launcher names' {
            Mock Get-FpsGameProcessList { [pscustomobject]@{ Name = 'Game-Win64-Shipping'; Path = $null } }
            $state = Get-FpsGameRunState -Game 'somegame' -Executable 'Binaries/Win64/Game-Win64-Shipping.exe'
            $state.Source | Should -BeExactly 'install'
            $state.State | Should -BeExactly 'running'
        }

        It 'falls back to the measured name for <Game> and says so' -ForEach @(
            @{ Game = 'mw3'; Process = 'cod23-cod' }
            @{ Game = 'mw4'; Process = 'cod26-cod' }
        ) {
            $state = Get-FpsGameRunState -Game $Game
            $state.Source | Should -BeExactly 'fallback'
            $state.State | Should -BeExactly 'not-running'
            $state.Names | Should -Be @($Process)
            Mock Get-FpsGameProcessList { [pscustomobject]@{ Name = $Process; Path = $null } }
            (Get-FpsGameRunState -Game $Game).State | Should -BeExactly 'running'
        }

        It 'never calls an unknown game not running' {
            $state = Get-FpsGameRunState -Game 'somegame' -InstallDir (Join-Path $script:machine 'not there')
            $state.State | Should -BeExactly 'unknown'
            $state.Source | Should -BeExactly 'unknown'
            (Get-FpsGameRunState -Game 'MW4').State | Should -BeExactly 'unknown'
        }

        It 'does not take a helper that outlives the game for the game' {
            New-TextFile (Join-Path $script:install 'codCrashHandler.exe')
            Mock Get-FpsGameProcessList { [pscustomobject]@{ Name = 'codCrashHandler'; Path = (Join-Path $script:install 'codCrashHandler.exe') }; [pscustomobject]@{ Name = 'CODBrokerService'; Path = $null } }
            (Get-FpsGameRunState -Game 'mw4' -InstallDir $script:install).State | Should -BeExactly 'not-running'
        }
    }

    Context 'G3: install folders from launcher records' {
        BeforeEach {
            $script:steam = Join-Path $script:machine 'Steam'
            $script:library = Join-Path $script:machine 'Library Two'
            $esc = { param($p) $p.Replace('\', '\\') }
            $list = "`"libraryfolders`"`n{`n`t`"0`"`n`t{`n`t`t`"path`"`t`t`"$(& $esc $script:steam)`"`n`t`t`"apps`"`n`t`t{`n`t`t`t`"730`"`t`t`"1`"`n`t`t}`n`t}`n`t`"1`"`n`t{`n`t`t`"path`"`t`t`"$(& $esc $script:library)`"`n`t}`n}`n"
            New-TextFile (Join-Path $script:steam 'steamapps/libraryfolders.vdf') $list
            New-TextFile (Join-Path $script:library 'steamapps/appmanifest_730.acf') "`"AppState`"`n{`n`t`"appid`"`t`t`"730`"`n`t`"installdir`"`t`t`"Counter-Strike Global Offensive`"`n}`n"
            New-TextFile (Join-Path $script:library 'steamapps/common/Counter-Strike Global Offensive/game/bin/win64/cs2.exe')
            New-TextFile (Join-Path $script:library 'steamapps/appmanifest_999.acf') "`"AppState`"`n{`n`t`"installdir`"`t`t`"Gone`"`n}`n"
        }

        It 'finds nothing when Steam is not in the registry' {
            @(Get-FpsSteamLibrary).Count | Should -Be 0
            Get-FpsSteamAppDir -AppId '730' | Should -BeNullOrEmpty
        }

        It 'lists every Steam library from the registry and libraryfolders.vdf' {
            Mock Get-FpsGameRegistryValue { $script:steam } -ParameterFilter { $Key -ceq 'HKLM:\SOFTWARE\WOW6432Node\Valve\Steam' -and $Name -ceq 'InstallPath' }
            Get-FpsSteamLibrary | Should -Be @([IO.Path]::GetFullPath($script:steam), [IO.Path]::GetFullPath($script:library))
        }

        It 'reads the per-user Steam path when the machine key is absent' {
            Mock Get-FpsGameRegistryValue { $script:steam } -ParameterFilter { $Key -ceq 'HKCU:\Software\Valve\Steam' -and $Name -ceq 'SteamPath' }
            @(Get-FpsSteamLibrary).Count | Should -Be 2
        }

        It 'finds an app folder through its appmanifest, and its process names from there' {
            Mock Get-FpsGameRegistryValue { $script:steam } -ParameterFilter { $Key -ceq 'HKLM:\SOFTWARE\WOW6432Node\Valve\Steam' }
            $dir = Get-FpsSteamAppDir -AppId '730'
            $dir | Should -BeExactly ([IO.Path]::Combine($script:library, 'steamapps', 'common', 'Counter-Strike Global Offensive'))
            (Get-FpsGameRunState -Game 'cs2' -InstallDir $dir).Names | Should -Be @('cs2')
            Get-FpsSteamAppDir -AppId '999' | Should -BeNullOrEmpty
            Get-FpsSteamAppDir -AppId '111' | Should -BeNullOrEmpty
        }

        It 'reads an Epic app from the launcher manifests' {
            $manifests = Join-Path $script:machine 'ProgramData/Epic/EpicGamesLauncher/Data/Manifests'
            New-TextFile (Join-Path $manifests 'A.item') '{ "AppName": "Other", "InstallLocation": "x", "LaunchExecutable": "o.exe" }'
            New-TextFile (Join-Path $manifests 'B.item') 'not json {'
            New-TextFile (Join-Path $manifests 'C.item') ('{ "AppName": "Fortnite", "InstallLocation": ' + ($script:install | ConvertTo-Json) + ', "LaunchExecutable": "FortniteGame/Binaries/Win64/FortniteLauncher.exe" }')
            $app = Get-FpsEpicApp -AppName 'Fortnite'
            $app.InstallDir | Should -BeExactly $script:install
            $app.Executable | Should -BeExactly 'FortniteGame/Binaries/Win64/FortniteLauncher.exe'
            Get-FpsEpicApp -AppName 'fortnite' | Should -BeNullOrEmpty
            Get-FpsEpicApp -AppName 'Missing' | Should -BeNullOrEmpty
        }

        It 'reads an install folder from the Uninstall record' {
            Mock Get-FpsGameRegistryValue { 'X' } -ParameterFilter { $Key -ceq 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Battle.net' -and $Name -ceq 'InstallLocation' }
            Get-FpsUninstallDir -Name 'Battle.net' | Should -BeExactly 'X'
            Get-FpsUninstallDir -Name 'Other' | Should -BeNullOrEmpty
        }
    }

    Context 'G5: MW4 files' {
        BeforeEach { $script:cod = [IO.Path]::GetFullPath((Join-Path $script:user 'Local/Activision/Call of Duty')) }

        It 'finds nothing when the game is not there' {
            Get-FpsMw4File -Kind global | Should -BeNullOrEmpty
            @(Get-FpsMw4File -Kind profile).Count | Should -Be 0
        }

        It 'reads the retail folder and never the beta one beside it' {
            New-TextFile (Join-Path $script:cod 'playersBeta/s.1.1.bt.cod26.txt') -Time 900
            New-TextFile (Join-Path $script:cod 'playersBeta/777/g.bt.cod26.1.0.l.txt') -Time 900
            Get-FpsMw4File -Kind global | Should -BeNullOrEmpty
            @(Get-FpsMw4File -Kind profile).Count | Should -Be 0

            New-TextFile (Join-Path $script:cod 'players/s.1.0.cod26.txt') -Time 100
            New-TextFile (Join-Path $script:cod 'players/s.1.1.bt.cod26.txt') -Time 950
            New-TextFile (Join-Path $script:cod 'players/111/g.cod26.1.0.l.txt') -Time 100
            Get-FpsMw4File -Kind global | Should -BeExactly (Join-Path (Join-Path $script:cod 'players') 's.1.0.cod26.txt')
            Get-FpsMw4File -Kind profile | Should -Be @([IO.Path]::Combine($script:cod, 'players', '111', 'g.cod26.1.0.l.txt'))
        }

        It 'takes the higher schema over the file touched last' {
            New-TextFile (Join-Path $script:cod 'players/s.1.0.cod26.txt') -Time 900
            New-TextFile (Join-Path $script:cod 'players/s.1.1.cod26.txt') -Time 100
            New-TextFile (Join-Path $script:cod 'players/s.1.10.cod26.txt') -Time 50
            Get-FpsMw4File -Kind global | Should -BeLike '*s.1.10.cod26.txt'
        }

        It 'gives one profile per account folder, the last written first, and never the pm sibling' {
            $players = Join-Path $script:cod 'players'
            New-TextFile (Join-Path $players '111/g.cod26.1.0.l.txt') -Time 100
            New-TextFile (Join-Path $players '111/g.cod26.pm.1.0.l.txt') -Time 999
            New-TextFile (Join-Path $players '111/g.cod26.1.0.txt') -Time 999
            New-TextFile (Join-Path $players '111/g.cod26.1.0.b') -Time 999
            New-TextFile (Join-Path $players '222/g.cod26.1.0.l.txt') -Time 200
            New-TextFile (Join-Path $players '222/g.cod26.1.1.l.txt') -Time 150
            New-TextFile (Join-Path $players '333/g.cod26.pm.1.0.l.txt') -Time 999
            New-DirLink (Join-Path $players '444') (Join-Path $players '111')
            Get-FpsMw4File -Kind profile | Should -Be @(
                [IO.Path]::Combine($players, '222', 'g.cod26.1.1.l.txt')
                [IO.Path]::Combine($players, '111', 'g.cod26.1.0.l.txt'))
        }
    }

    Context 'G5: MW3 files' {
        BeforeEach {
            $script:docs = Join-Path $script:user 'Documents'
            $script:standalone = [IO.Path]::GetFullPath((Join-Path $script:docs 'Call of Duty MWIII/players'))
            $script:hq = [IO.Path]::GetFullPath((Join-Path $script:docs 'Call of Duty/players'))
        }

        It 'finds nothing when the game is not there' {
            Get-FpsMw3OptionsFile | Should -BeNullOrEmpty
            @(Get-FpsMw3ProfileFile).Count | Should -Be 0
        }

        It 'takes the folder whose options file was written last: <Winner>' -ForEach @(
            @{ Winner = 'Call of Duty MWIII'; A = 200; B = 100 }
            @{ Winner = 'Call of Duty'; A = 100; B = 200 }
        ) {
            New-TextFile (Join-Path $script:standalone 'options.4.cod23.cst') -Time $A
            New-TextFile (Join-Path $script:hq 'options.4.cod23.cst') -Time $B
            Get-FpsMw3OptionsFile | Should -BeExactly ([IO.Path]::Combine($script:docs, $Winner, 'players', 'options.4.cod23.cst'))
        }

        It 'takes the one folder that has the file' {
            [void](New-Item -ItemType Directory -Path $script:standalone -Force)
            New-TextFile (Join-Path $script:hq 'options.4.cod23.cst') -Time 100
            Get-FpsMw3OptionsFile | Should -BeLike '*Call of Duty?players?options.4.cod23.cst'
        }

        It 'does not read a players folder that is a link' {
            $elsewhere = Join-Path $script:machine 'elsewhere/players'
            New-TextFile (Join-Path $elsewhere 'options.4.cod23.cst') -Time 900
            [void](New-Item -ItemType Directory -Path (Split-Path -Parent $script:standalone) -Force)
            New-DirLink $script:standalone $elsewhere
            Get-FpsMw3OptionsFile | Should -BeNullOrEmpty
            New-TextFile (Join-Path $script:hq 'options.4.cod23.cst') -Time 100
            Get-FpsMw3OptionsFile | Should -BeLike '*Call of Duty?players?options.4.cod23.cst'
        }

        It 'gives the gamerprofile of every account, both schemas, and no backup copy' {
            New-TextFile (Join-Path $script:hq 'options.4.cod23.cst') -Time 100
            New-TextFile (Join-Path $script:hq '111/gamerprofile.0.BASE.cst') (Get-Fixture 'mw3_profile.cst') -Time 300
            New-TextFile (Join-Path $script:hq '111/gamerprofile.0.BASE.cst0') -Time 999
            New-TextFile (Join-Path $script:hq '111/gamerprofile.0.BASE.csb0') -Time 999
            New-TextFile (Join-Path $script:hq '222/gamerprofile.pc.0.BASE.cst') (Get-Fixture 'mw3_profile_old.cst') -Time 200
            New-TextFile (Join-Path $script:hq 'mw3fix_backup_2/gamerprofile.0.BASE.cst') -Time 999
            New-TextFile (Join-Path $script:hq 'MW3FIX_BACKUP/gamerprofile.0.BASE.cst') -Time 999
            New-TextFile (Join-Path $script:standalone '999/gamerprofile.0.BASE.cst') -Time 999

            $found = @(Get-FpsMw3ProfileFile)
            $found | Should -Be @(
                [IO.Path]::Combine($script:hq, '111', 'gamerprofile.0.BASE.cst')
                [IO.Path]::Combine($script:hq, '222', 'gamerprofile.pc.0.BASE.cst'))
            foreach ($file in $found) {
                Get-FpsGameValue -Path $file -Format line -Key 'Sprint Assist Delay KBM@0' -ScopeOptional | Should -BeExactly '400'
            }
        }
    }
}
