# NVIDIA rows (#129 N4, V1, V2). Three parts:
#   1. every setting id, default and value a row under tweaks/ gives to the
#      functions of runtime/Nvidia.ps1 exists in the pinned copy of NVIDIA's
#      NvApiDriverSettings.h (fixtures/nvidia/README.md names the commit);
#   2. runtime/Nvidia.ps1 against a made-up driver behind Invoke-FpsNvapi;
#   3. the rows of tweaks/graphics/nvidia_*.json against made-up functions.
# Nothing here reaches a driver: no row is proven on NVIDIA hardware by this file.
BeforeDiscovery {
    $script:guards = @(
        @{ Row = 'nvidia_power_mode'; Id = 0x1057EB71; Bad = 0x1; Other = 0x0; Vrr = $false }
        @{ Row = 'nvidia_threaded_opt'; Id = 0x20C1221E; Bad = 0x2; Other = 0x1; Vrr = $false }
        @{ Row = 'nvidia_shader_cache'; Id = 0x00198FFF; Bad = 0x0; Other = 0x1; Vrr = $false }
        @{ Row = 'nvidia_texture_quality'; Id = 0x00CE2691; Bad = 4294967286; Other = 0x14; Vrr = $false }
        @{ Row = 'nvidia_vrr_mode'; Id = 0x1194F158; Bad = 0x0; Other = 0x2; Vrr = $true }
        @{ Row = 'nvidia_vrr_app_override'; Id = 0x10A879CF; Bad = 0x1; Other = 0x3; Vrr = $true }
        @{ Row = 'nvidia_vrr_app_override'; Id = 0x10A879CF; Bad = 0x2; Other = 0x3; Vrr = $true }
        @{ Row = 'nvidia_vrr_app_override'; Id = 0x10A879CF; Bad = 0x4; Other = 0x3; Vrr = $true }
    )
    $script:switches = @(
        @{ Row = 'nvidia_aniso_sample_opt'; Id = 0x00E73211; Value = 0x1; Vrr = $false }
        @{ Row = 'nvidia_low_latency'; Id = 0x007BA09E; Value = 0x1; Vrr = $false }
        @{ Row = 'nvidia_vsync'; Id = 0x00A879CF; Value = 0x47814940; Vrr = $true }
    )
    $script:rowFiles = @(Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot '../../tweaks/graphics') -Filter 'nvidia_*.json' -File | ForEach-Object { @{ Row = $_.BaseName } })
}

BeforeAll {
    $script:repoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
    $script:utf8 = New-Object Text.UTF8Encoding($false)
    $script:callNames = 'Get-FpsNvidiaSetting', 'Test-FpsNvidiaSetting', 'Set-FpsNvidiaSetting', 'Restore-FpsNvidiaSetting'

    function script:ConvertFrom-HeaderNumber([string]$Text) {
        $t = $Text.Trim() -creplace '[uUlL]+$', ''
        if ($t -cmatch '^0[xX]([0-9A-Fa-f]+)$') { return [Convert]::ToInt64($Matches[1], 16) }
        if ($t -cmatch '^[0-9]+$') { return [long]$t }
        $null
    }

    # Ids: name -> number, from "enum ESetting". Values: name -> @{ Names; Default; Min; Max }.
    function script:Read-NvidiaHeader([string]$Path) {
        $ids = @{}
        $values = @{}
        $block = $null
        foreach ($line in [IO.File]::ReadAllLines($Path, $script:utf8)) {
            if ($line -cmatch '^enum\s+(ESetting|EValues_([A-Z0-9_]+))\s*\{') {
                $block = if ($Matches[2]) { $Matches[2] } else { '' }
                if ($block) { $values[$block] = @{ Names = @{}; Default = $null; Min = $null; Max = $null } }
                continue
            }
            if ($null -eq $block) { continue }
            if ($line -cmatch '^\s*\}') { $block = $null; continue }
            if ($line -cnotmatch '^\s*([A-Z0-9_]+)\s*=\s*([A-Za-z0-9_]+)') { continue }
            $name = $Matches[1]
            $right = $Matches[2]
            if ($block -ceq '') {
                if ($name.EndsWith('_ID', [StringComparison]::Ordinal)) { $ids[$name.Substring(0, $name.Length - 3)] = ConvertFrom-HeaderNumber $right }
                continue
            }
            $entry = $values[$block]
            $number = ConvertFrom-HeaderNumber $right
            if ($null -eq $number -and $entry.Names.ContainsKey($right)) { $number = $entry.Names[$right] }
            if ($null -eq $number) { continue }
            $short = $name.Substring([Math]::Min($name.Length, $block.Length + 1))
            if ($short -ceq 'NUM_VALUES') { continue }
            if ($short -ceq 'DEFAULT') { $entry.Default = $number; continue }
            if ($short -ceq 'MIN') { $entry.Min = $number }
            if ($short -ceq 'MAX') { $entry.Max = $number }
            $entry.Names[$name] = $number
        }
        [pscustomobject]@{ Ids = $ids; Values = $values }
    }

    function script:ConvertTo-Unsigned($Number) {
        $n = [long]$Number
        if ($n -lt 0) { $n += 4294967296 }
        $n
    }

    # The constant numbers of one argument: a literal or a list of literals;
    # $null when the argument is computed.
    function script:Get-ArgumentNumbers($Ast) {
        if ($Ast -is [Management.Automation.Language.ConstantExpressionAst] -and $Ast.Value -isnot [string]) { return , @(ConvertTo-Unsigned $Ast.Value) }
        if ($Ast -is [Management.Automation.Language.ArrayLiteralAst]) {
            $all = @()
            foreach ($element in $Ast.Elements) {
                if ($element -isnot [Management.Automation.Language.ConstantExpressionAst] -or $element.Value -is [string]) { return $null }
                $all += ConvertTo-Unsigned $element.Value
            }
            return , $all
        }
        $null
    }

    # One line per defect. $Rows: objects with Id and Commands (the command texts of the row).
    function script:Get-NvidiaIdFindings([object[]]$Rows, $Header) {
        $nameOf = @{}
        foreach ($name in $Header.Ids.Keys) { $nameOf[[long]$Header.Ids[$name]] = $name }
        foreach ($row in $Rows) {
            foreach ($text in @($row.Commands)) {
                $ast = [Management.Automation.Language.Parser]::ParseInput([string]$text, [ref]$null, [ref]$null)
                foreach ($command in $ast.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] }, $true)) {
                    $called = $command.GetCommandName()
                    if ($script:callNames -cnotcontains $called) { continue }
                    $given = @{}
                    $elements = $command.CommandElements
                    for ($i = 1; $i -lt $elements.Count; $i++) {
                        if ($elements[$i] -is [Management.Automation.Language.CommandParameterAst] -and ($i + 1) -lt $elements.Count -and $elements[$i + 1] -isnot [Management.Automation.Language.CommandParameterAst]) {
                            $given[$elements[$i].ParameterName] = $elements[$i + 1]
                        }
                    }
                    $idNumbers = if ($given.ContainsKey('Id')) { Get-ArgumentNumbers $given['Id'] } else { $null }
                    if ($null -eq $idNumbers -or @($idNumbers).Count -ne 1) { "$($row.Id): $called needs -Id as one literal number"; continue }
                    $id = [long]@($idNumbers)[0]
                    $shown = '0x' + $id.ToString('X8', [Globalization.CultureInfo]::InvariantCulture)
                    if (-not $nameOf.ContainsKey($id)) { "$($row.Id): setting id $shown is not in NvApiDriverSettings.h"; continue }
                    $entry = $Header.Values[$nameOf[$id]]
                    if ($null -eq $entry) { "$($row.Id): $($nameOf[$id]) ($shown) has no value list in NvApiDriverSettings.h"; continue }
                    if ($given.ContainsKey('Default')) {
                        $default = Get-ArgumentNumbers $given['Default']
                        if ($null -eq $default -or @($default).Count -ne 1 -or [long]@($default)[0] -ne [long]$entry.Default) {
                            "$($row.Id): -Default of $($nameOf[$id]) is not the header's default ($($entry.Default))"
                        }
                    }
                    elseif ($called -cne 'Set-FpsNvidiaSetting' -and $called -cne 'Restore-FpsNvidiaSetting') { "$($row.Id): $called of $($nameOf[$id]) needs -Default" }
                    if (-not $given.ContainsKey('Value')) { continue }
                    $ranged = ($null -ne $entry.Min -and $null -ne $entry.Max)
                    $numbers = Get-ArgumentNumbers $given['Value']
                    if ($null -eq $numbers) {
                        if (-not $ranged) { "$($row.Id): a computed -Value needs a setting with a range; $($nameOf[$id]) has none" }
                        continue
                    }
                    foreach ($number in @($numbers)) {
                        $known = (@($entry.Names.Values) -contains [long]$number) -or ([long]$number -eq [long]$entry.Default)
                        if (-not $known -and $ranged) { $known = ([long]$number -ge [long]$entry.Min -and [long]$number -le [long]$entry.Max) }
                        if (-not $known) { "$($row.Id): value $number is not a value of $($nameOf[$id]) in NvApiDriverSettings.h" }
                    }
                }
            }
        }
    }

    function script:Read-TweakRows([string]$TweaksRoot) {
        foreach ($file in @(Get-ChildItem -LiteralPath $TweaksRoot -Filter '*.json' -File -Recurse | Sort-Object FullName)) {
            $data = [IO.File]::ReadAllText($file.FullName, $script:utf8) | ConvertFrom-Json
            $commands = @()
            foreach ($field in 'applicable', 'instances', 'detect', 'apply', 'revert') { if ($data.PSObject.Properties[$field]) { $commands += [string]$data.$field } }
            if ($data.PSObject.Properties['target'] -and $data.target.PSObject.Properties['command']) { $commands += [string]$data.target.command }
            [pscustomobject]@{ Id = "$($file.Directory.Name):$($file.BaseName)"; Data = $data; Commands = $commands }
        }
    }

    $script:header = Read-NvidiaHeader (Join-Path $PSScriptRoot 'fixtures/nvidia/NvApiDriverSettings.h')
    $script:tweakRows = @(Read-TweakRows (Join-Path $script:repoRoot 'tweaks'))
}

Describe 'NVIDIA setting ids (N4)' {
    It 'reads the pinned header' {
        $script:header.Ids.Count | Should -BeGreaterThan 100
        $script:header.Ids['PREFERRED_PSTATE'] | Should -Be 0x1057EB71
        $script:header.Values['PREFERRED_PSTATE'].Default | Should -Be 5
        $script:header.Values['OGL_THREAD_CONTROL'].Default | Should -Be 0
        $script:header.Values['VSYNCMODE'].Names['VSYNCMODE_FORCEON'] | Should -Be 0x47814940
        $script:header.Values['QUALITY_ENHANCEMENTS'].Names['QUALITY_ENHANCEMENTS_HIGHQUALITY'] | Should -Be 4294967286
        $script:header.Values['FRL_FPS'].Max | Should -Be 1023
        $script:header.Values['VSYNCMODE'].Names.ContainsKey('VSYNCMODE_NUM_VALUES') | Should -BeFalse
    }
    It 'keeps the licence notice of the pinned header' {
        $head = ([IO.File]::ReadAllLines((Join-Path $PSScriptRoot 'fixtures/nvidia/NvApiDriverSettings.h'), $script:utf8) | Select-Object -First 6) -join "`n"
        $head | Should -BeLike '*Copyright (c)*NVIDIA CORPORATION*'
        $head | Should -BeLike '*SPDX-License-Identifier: MIT*'
    }
    It 'finds every id, default and value of every row in the header' {
        $calling = @($script:tweakRows | Where-Object { ($_.Commands -join ' ') -clike '*FpsNvidiaSetting*' })
        $calling.Count | Should -BeGreaterOrEqual 10
        $findings = @(Get-NvidiaIdFindings $script:tweakRows $script:header)
        $findings.Count | Should -Be 0 -Because ($findings -join "`n")
    }
    It 'catches <Case>' -ForEach @(
        @{ Case = 'an id NVIDIA does not publish'; Command = 'Get-FpsNvidiaSetting -Id 0x10835005 -Default 0x00000000'; Like = '*setting id 0x10835005 is not in NvApiDriverSettings.h' }
        @{ Case = 'an id that is not a literal'; Command = '$id = 0x1057EB71; Restore-FpsNvidiaSetting -Id $id'; Like = '*needs -Id as one literal number' }
        @{ Case = 'a call with no id'; Command = 'Restore-FpsNvidiaSetting'; Like = '*needs -Id as one literal number' }
        @{ Case = 'a value the setting does not have'; Command = 'Set-FpsNvidiaSetting -Id 0x00A879CF -Value 0x00000001'; Like = '*value 1 is not a value of VSYNCMODE*' }
        @{ Case = 'one wrong value in a list'; Command = 'Test-FpsNvidiaSetting -Id 0x10A879CF -Default 0x0 -Value 0x1, 0x9'; Like = '*value 9 is not a value of VRR_APP_OVERRIDE*' }
        @{ Case = 'a value outside a range'; Command = 'Set-FpsNvidiaSetting -Id 0x10835002 -Value 0x400'; Like = '*value 1024 is not a value of FRL_FPS*' }
        @{ Case = 'a computed value for a setting without a range'; Command = 'Set-FpsNvidiaSetting -Id 0x00A879CF -Value ([int]$Target)'; Like = '*a computed -Value needs a setting with a range*' }
        @{ Case = 'a default that is not the header''s'; Command = 'Get-FpsNvidiaSetting -Id 0x1057EB71 -Default 0x00000000'; Like = '*-Default of PREFERRED_PSTATE is not the header''s default (5)' }
        @{ Case = 'a read without a default'; Command = 'Test-FpsNvidiaSetting -Id 0x1057EB71 -Value 0x1'; Like = '*needs -Default' }
    ) {
        $findings = @(Get-NvidiaIdFindings @([pscustomobject]@{ Id = 'graphics:red'; Commands = @($Command) }) $script:header)
        @($findings | Where-Object { $_ -clike $Like }).Count | Should -Be 1 -Because ($findings -join "`n")
    }
    It 'accepts a value inside a range and a computed one' {
        $rows = @([pscustomobject]@{ Id = 'graphics:green'; Commands = @('Set-FpsNvidiaSetting -Id 0x10835002 -Value 138', 'Set-FpsNvidiaSetting -Id 0x10835002 -Value ([int]$Target)', 'Test-FpsNvidiaSetting -Id 0x00CE2691 -Default 0x0 -Value 0xFFFFFFF6') })
        @(Get-NvidiaIdFindings $rows $script:header).Count | Should -Be 0
    }
    It 'keeps every frame cap inside the range of the frame rate limiter' {
        . (Join-Path $PSScriptRoot '../FramePacing.ps1')
        $range = $script:header.Values['FRL_FPS']
        foreach ($hz in 4..2000) {
            $cap = Get-FpsFrameCap -RefreshHz $hz
            if ($cap -lt $range.Min -or $cap -gt $range.Max) { throw "The cap of a $hz Hz panel ($cap) is outside $($range.Min) to $($range.Max)." }
        }
    }
}

Describe 'NVIDIA rows are vendor rows' {
    It '<Row> asks for the native invoker, applies on an NVIDIA rendering GPU only and goes back to the driver default' -ForEach $script:rowFiles {
        $row = @($script:tweakRows | Where-Object { $_.Id -ceq "graphics:$Row" })[0]
        $row.Data.applicable | Should -BeLike "*Test-FpsRenderingVendor -Vendor 'nvidia'*"
        if ($row.Data.kind -cne 'tweak') { return }
        @($row.Data.needs) | Should -Contain 'native'
        $back = if ($row.Data.PSObject.Properties['guard'] -and $row.Data.guard) { $row.Data.apply } else { $row.Data.revert }
        $back | Should -BeLike 'Restore-FpsNvidiaSetting -Id 0x*'
    }
}

Describe 'Nvidia.ps1 against a made-up driver' {
    BeforeAll {
        . (Join-Path $PSScriptRoot '../Native.ps1')
        . (Join-Path $PSScriptRoot '../Nvidia.ps1')
        $script:marshal = [Runtime.InteropServices.Marshal]
        $script:fn = @{
            0x0150E828 = 'Initialize'; 0x0694D52E = 'CreateSession'; 0x375DBD6B = 'LoadSettings'; 0x617BFF9F = 'GetCurrentGlobalProfile'
            0x73BF8338 = 'GetSetting'; 0x577DD202 = 'SetSetting'; 0x53F0381E = 'RestoreDefaultSetting'
        }
        $script:fn[[int]0xDAD9CFF8] = 'DestroySession'
        $script:fn[[int]0xFCBC7E14] = 'SaveSettings'

        # The made-up driver: $driver.Settings maps id -> @{ Value; Type; Predefined }.
        function Invoke-FakeNvapi($Id, [string[]]$Parameters, [object[]]$Arguments) {
            $d = $script:driver
            $name = $script:fn[[int]$Id]
            $d.Calls.Add($name)
            $d.Signatures[$name] = ($Parameters -join ',')
            if ($d.Reason) { return [pscustomobject]@{ Available = $false; Reason = $d.Reason; Value = $null } }
            $status = 0
            if ($d.Status.ContainsKey($name)) { $status = $d.Status[$name] }
            elseif ($name -ceq 'CreateSession') { $script:marshal::WriteIntPtr([IntPtr]$Arguments[0], (New-Object IntPtr 1111)) }
            elseif ($name -ceq 'GetCurrentGlobalProfile') { $script:marshal::WriteIntPtr([IntPtr]$Arguments[1], (New-Object IntPtr 2222)) }
            elseif ($name -ceq 'GetSetting') {
                $d.Handles.Add("$($Arguments[0]) $($Arguments[1])")
                $d.Version = $script:marshal::ReadInt32([IntPtr]$Arguments[3], 0)
                $id = [long]$Arguments[2]
                if (-not $d.Settings.ContainsKey($id)) { $status = -160 }
                else {
                    $s = $d.Settings[$id]
                    $script:marshal::WriteInt32([IntPtr]$Arguments[3], 4104, [int]$s.Type)
                    $script:marshal::WriteInt32([IntPtr]$Arguments[3], 4112, [int]$s.Predefined)
                    $script:marshal::WriteInt32([IntPtr]$Arguments[3], 8220, [BitConverter]::ToInt32([BitConverter]::GetBytes([uint32]$s.Value), 0))
                }
            }
            elseif ($name -ceq 'SetSetting') {
                $p = [IntPtr]$Arguments[2]
                $d.Written = [pscustomobject]@{
                    Version = $script:marshal::ReadInt32($p, 0)
                    Id      = [BitConverter]::ToUInt32([BitConverter]::GetBytes($script:marshal::ReadInt32($p, 4100)), 0)
                    Type    = $script:marshal::ReadInt32($p, 4104)
                    Value   = [BitConverter]::ToUInt32([BitConverter]::GetBytes($script:marshal::ReadInt32($p, 8220)), 0)
                }
            }
            elseif ($name -ceq 'RestoreDefaultSetting') { $d.Restored = [long]$Arguments[2] }
            [pscustomobject]@{ Available = $true; Reason = $null; Value = $status }
        }
    }
    BeforeEach {
        $script:FpsNvidiaReady = $false
        $script:driver = @{
            Calls = New-Object Collections.Generic.List[string]; Handles = New-Object Collections.Generic.List[string]
            Signatures = @{}; Settings = @{}; Status = @{}; Reason = $null; Written = $null; Restored = $null; Version = 0
        }
        Mock Invoke-FpsNvapi { Invoke-FakeNvapi $Id $Parameters $Arguments }
    }

    It 'reads the value a game gets, in one session that is destroyed and never saved' {
        $script:driver.Settings[[long]0x1057EB71] = @{ Value = 1; Type = 0; Predefined = 0 }
        Get-FpsNvidiaSetting -Id 0x1057EB71 -Default 0x5 | Should -Be 1
        $script:driver.Calls -join ' ' | Should -BeExactly 'Initialize CreateSession LoadSettings GetCurrentGlobalProfile GetSetting DestroySession'
        $script:driver.Handles[0] | Should -BeExactly '1111 2222'
        $script:driver.Version | Should -Be 0x13020 -Because 'MAKE_NVAPI_VERSION(NVDRS_SETTING_V1, 1): 12320 bytes, version 1'
        $script:driver.Signatures['GetSetting'] | Should -BeExactly 'intptr,intptr,uint32,intptr'
    }
    It 'answers the default when the driver holds no value' {
        Get-FpsNvidiaSetting -Id 0x1057EB71 -Default 0x5 | Should -Be 5
    }
    It 'keeps the bits of a value at or above 0x80000000' {
        $script:driver.Settings[[long]0x00CE2691] = @{ Value = 4294967286; Type = 0; Predefined = 0 }
        Get-FpsNvidiaSetting -Id 0x00CE2691 -Default 0x0 | Should -Be 4294967286
        Test-FpsNvidiaSetting -Id 0x00CE2691 -Default 0x0 -Value 0xFFFFFFF6 | Should -BeTrue
        Test-FpsNvidiaSetting -Id 0x00CE2691 -Default 0x0 -Value 0x0, 0xA | Should -BeFalse
    }
    It 'tells a value somebody set from the driver''s own' {
        $script:driver.Settings[[long]0x00CE2691] = @{ Value = 4294967286; Type = 0; Predefined = 1 }
        Test-FpsNvidiaSetting -Id 0x00CE2691 -Default 0x0 -Value 0xFFFFFFF6 | Should -BeTrue
        Test-FpsNvidiaSetting -Id 0x00CE2691 -Default 0x0 -Value 0xFFFFFFF6 -Changed | Should -BeFalse
        $script:driver.Settings[[long]0x00CE2691].Predefined = 0
        Test-FpsNvidiaSetting -Id 0x00CE2691 -Default 0x0 -Value 0xFFFFFFF6 -Changed | Should -BeTrue
        Test-FpsNvidiaSetting -Id 0x1057EB71 -Default 0x5 -Value 0x5 -Changed | Should -BeFalse -Because 'a value the driver does not hold was set by nobody'
    }
    It 'initialises once per run' {
        $null = Get-FpsNvidiaSetting -Id 0x1057EB71 -Default 0x5
        $null = Get-FpsNvidiaSetting -Id 0x1057EB71 -Default 0x5
        @($script:driver.Calls | Where-Object { $_ -ceq 'Initialize' }).Count | Should -Be 1
        @($script:driver.Calls | Where-Object { $_ -ceq 'DestroySession' }).Count | Should -Be 2
    }
    It 'refuses a setting that is not a DWORD and still destroys the session' {
        $script:driver.Settings[[long]0x1057EB71] = @{ Value = 1; Type = 3; Predefined = 0 }
        { Get-FpsNvidiaSetting -Id 0x1057EB71 -Default 0x5 } | Should -Throw '*not a DWORD*'
        $script:driver.Calls[-1] | Should -BeExactly 'DestroySession'
    }
    It 'writes one DWORD and saves' {
        Set-FpsNvidiaSetting -Id 0x00A879CF -Value 0x47814940
        $script:driver.Calls -join ' ' | Should -BeExactly 'Initialize CreateSession LoadSettings GetCurrentGlobalProfile SetSetting SaveSettings DestroySession'
        $script:driver.Written.Version | Should -Be 0x13020
        $script:driver.Written.Id | Should -Be 0x00A879CF
        $script:driver.Written.Type | Should -Be 0
        $script:driver.Written.Value | Should -Be 0x47814940
    }
    It 'writes a value at or above 0x80000000 bit for bit' {
        Set-FpsNvidiaSetting -Id 0x00CE2691 -Value 0xFFFFFFF6
        $script:driver.Written.Value | Should -Be 4294967286
    }
    It 'restores the driver default and saves' {
        Restore-FpsNvidiaSetting -Id 0x1057EB71
        $script:driver.Restored | Should -Be 0x1057EB71
        $script:driver.Calls -join ' ' | Should -BeExactly 'Initialize CreateSession LoadSettings GetCurrentGlobalProfile RestoreDefaultSetting SaveSettings DestroySession'
    }
    It 'takes "setting not found" on restore as already at the default' {
        $script:driver.Status['RestoreDefaultSetting'] = -160
        { Restore-FpsNvidiaSetting -Id 0x1057EB71 } | Should -Not -Throw
    }
    It 'throws the reason when <Call> answers status <Status>, saves nothing and destroys the session' -ForEach @(
        @{ Call = 'SetSetting'; Status = -137; Destroyed = $true }
        @{ Call = 'LoadSettings'; Status = -1; Destroyed = $true }
        @{ Call = 'SaveSettings'; Status = -175; Destroyed = $true }
        @{ Call = 'CreateSession'; Status = -6; Destroyed = $false }
        @{ Call = 'Initialize'; Status = -6; Destroyed = $false }
    ) {
        $script:driver.Status[$Call] = $Status
        { Set-FpsNvidiaSetting -Id 0x00A879CF -Value 0x47814940 } | Should -Throw "nvidia: ${Call}: status $Status"
        ($script:driver.Calls -ccontains 'DestroySession') | Should -Be $Destroyed
        if ($Call -cne 'SaveSettings') { $script:driver.Calls | Should -Not -Contain 'SaveSettings' }
    }
    It 'throws the invoker''s reason when the driver cannot be called (<Reason>)' -ForEach @(
        @{ Reason = 'library-absent' }, @{ Reason = 'not-windows' }, @{ Reason = 'language-mode' }, @{ Reason = 'interface-absent' }
    ) {
        $script:driver.Reason = $Reason
        { Get-FpsNvidiaSetting -Id 0x1057EB71 -Default 0x5 } | Should -Throw "nvidia: Initialize: $Reason"
        { Restore-FpsNvidiaSetting -Id 0x1057EB71 } | Should -Throw "nvidia: Initialize: $Reason"
    }
    It 'refuses <Case> before it calls the driver' -ForEach @(
        @{ Case = 'an id that is text'; Id = 'PREFERRED_PSTATE'; Value = 1 }
        @{ Case = 'a value that does not fit'; Id = 0x1057EB71; Value = 4294967296 }
        @{ Case = 'no value'; Id = 0x1057EB71; Value = $null }
        @{ Case = 'a bool'; Id = 0x1057EB71; Value = $true }
    ) {
        { Set-FpsNvidiaSetting -Id $Id -Value $Value } | Should -Throw 'nvidia:*'
        $script:driver.Calls.Count | Should -Be 0
    }
    It 'takes its function ids from the table NVIDIA publishes' {
        # nvapi_interface.h at the commit of fixtures/nvidia/README.md.
        $expected = @{
            Initialize = '0150E828'; CreateSession = '0694D52E'; DestroySession = 'DAD9CFF8'; LoadSettings = '375DBD6B'; SaveSettings = 'FCBC7E14'
            GetCurrentGlobalProfile = '617BFF9F'; GetSetting = '73BF8338'; SetSetting = '577DD202'; RestoreDefaultSetting = '53F0381E'
        }
        $script:FpsNvidiaCalls.Count | Should -Be $expected.Count
        foreach ($name in $expected.Keys) { ([int]$script:FpsNvidiaCalls[$name]).ToString('X8', [Globalization.CultureInfo]::InvariantCulture) | Should -BeExactly $expected[$name] }
    }
}

Describe 'NVIDIA rows' {
    BeforeAll {
        . (Join-Path $PSScriptRoot 'rows/RowTest.ps1')

        # The log shows a number as the row wrote it: 0x and eight hex digits.
        function Format-Hex8($Number) { '0x' + ([long]$Number).ToString('X8', [Globalization.CultureInfo]::InvariantCulture) }

        # A PC whose driver is a table: State.Driver maps id -> @{ Value; Changed }.
        function New-NvidiaPc([hashtable]$Driver = @{}, [bool]$Nvidia = $true, [bool]$Vrr = $true, [bool]$Every = $true, [int]$Cap = 138, [bool]$Broken = $false) {
            $table = @{}
            foreach ($key in $Driver.Keys) { $table[[long]$key] = $Driver[$key] }
            New-FpsTestPc -State @{ Driver = $table; Nvidia = $Nvidia; Vrr = $Vrr; Every = $Every; Cap = $Cap; Broken = $Broken } -Commands @{
                'Test-FpsRenderingVendor'  = { param($Vendor) ($FpsPc.State.Nvidia -and $Vendor -ceq 'nvidia') }
                'Test-FpsVrrPanel'         = { param($Vendor, [switch]$Every, [switch]$Capped)
                    if ($Vendor -cne 'nvidia' -or -not $FpsPc.State.Vrr) { return $false }
                    if ($Every -and -not $FpsPc.State.Every) { return $false }
                    if ($Capped -and $FpsPc.State.Cap -le 0) { return $false }
                    $true }
                'Get-FpsVrrFrameCap'       = { param($Vendor) $FpsPc.State.Cap }
                'Get-FpsNvidiaSetting'     = { param($Id, $Default)
                    if ($FpsPc.State.Broken) { throw 'nvidia: Initialize: library-absent' }
                    $s = $FpsPc.State.Driver[[long]$Id]
                    if ($s) { [long]$s.Value } else { [long]$Default } }
                'Test-FpsNvidiaSetting'    = { param($Id, $Default, $Value, [switch]$Changed)
                    if ($FpsPc.State.Broken) { throw 'nvidia: Initialize: library-absent' }
                    $s = $FpsPc.State.Driver[[long]$Id]
                    if ($Changed -and (-not $s -or -not $s.Changed)) { return $false }
                    $now = if ($s) { [long]$s.Value } else { [long]$Default }
                    $wanted = @($Value | ForEach-Object { $n = [long]$_; if ($n -lt 0) { $n += 4294967296 }; $n })
                    ($wanted -contains $now) }
                'Set-FpsNvidiaSetting'     = { param($Id, $Value) $FpsPc.State.Driver[[long]$Id] = @{ Value = [long]$Value; Changed = $true } }
                'Restore-FpsNvidiaSetting' = { param($Id) $FpsPc.State.Driver.Remove([long]$Id) }
            }
        }
    }

    It '<Row>: undoes <Bad> with the restore call and has no way back of its own' -ForEach $script:guards {
        $pc = New-NvidiaPc -Driver @{ $Id = @{ Value = $Bad; Changed = $true } }
        $r = Test-FpsRow "graphics:$Row" $pc
        $r.Before | Should -Be 'will-fix'
        $r.Writes | Should -Be @("call Restore-FpsNvidiaSetting -Id $(Format-Hex8 $Id)")
        $r.After | Should -Be 'already-right'
        $r.Reverted | Should -Be 'skipped'
    }
    It '<Row>: leaves the driver default, another choice (<Other>) and a default the driver ships alone' -ForEach $script:guards {
        foreach ($driver in @{}, @{ $Id = @{ Value = $Other; Changed = $true } }, @{ $Id = @{ Value = $Bad; Changed = $false } }) {
            $pc = New-NvidiaPc -Driver $driver
            $r = Test-FpsRow "graphics:$Row" $pc
            $r.Before | Should -Be 'already-right'
            $r.Writes.Count | Should -Be 0
            $pc.Log.Count | Should -Be 0
        }
    }
    It '<Row>: does not apply without an NVIDIA rendering GPU' -ForEach ($script:guards + $script:switches) {
        (Test-FpsRow "graphics:$Row" (New-NvidiaPc -Nvidia $false -Driver @{ $Id = @{ Value = 0x7; Changed = $true } })).Before | Should -Be 'not-applicable'
    }
    It '<Row>: applies without a VRR panel on the NVIDIA GPU: <Applies>' -ForEach @(($script:guards + $script:switches) | ForEach-Object { @{ Row = $_.Row; Id = $_.Id; Applies = (-not $_.Vrr) } }) {
        $before = (Test-FpsRow "graphics:$Row" (New-NvidiaPc -Vrr $false -Driver @{ $Id = @{ Value = 0x7; Changed = $true } })).Before
        ($before -cne 'not-applicable') | Should -Be $Applies
    }
    It '<Row>: reads as unreadable, never as right, when the driver cannot be asked' -ForEach ($script:guards + $script:switches) {
        $r = Test-FpsRow "graphics:$Row" (New-NvidiaPc -Broken $true)
        $r.Before | Should -Be 'unreadable'
        $r.Writes.Count | Should -Be 0
    }

    It '<Row>: writes the value and goes back with the restore call' -ForEach $script:switches {
        $pc = New-NvidiaPc
        $r = Test-FpsRow "graphics:$Row" $pc
        $r.Before | Should -Be 'will-fix'
        $r.Writes | Should -Be @("call Set-FpsNvidiaSetting -Id $(Format-Hex8 $Id) -Value $(Format-Hex8 $Value)")
        $r.After | Should -Be 'already-right'
        $r.RevertWrites | Should -Be @("call Restore-FpsNvidiaSetting -Id $(Format-Hex8 $Id)")
        $r.Final | Should -Be 'will-fix'
    }
    It '<Row>: leaves a PC that is already right alone' -ForEach $script:switches {
        $pc = New-NvidiaPc -Driver @{ $Id = @{ Value = $Value; Changed = $true } }
        $r = Test-FpsRow "graphics:$Row" $pc
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
    }

    It 'nvidia_vsync: is not applicable when a fixed-rate panel is connected too' {
        (Test-FpsRow 'graphics:nvidia_vsync' (New-NvidiaPc -Every $false)).Before | Should -Be 'not-applicable'
    }
    It 'nvidia_vsync: is applied after the frame rate limit' {
        $row = @($script:tweakRows | Where-Object { $_.Id -ceq 'graphics:nvidia_vsync' })[0]
        @($row.Data.after) | Should -Be @('graphics:nvidia_fps_limit')
    }

    It 'nvidia_fps_limit: writes the cap of a <Hz> Hz panel (<Cap>) and goes back with the restore call' -ForEach @(
        @{ Hz = 60; Cap = 57 }, @{ Hz = 144; Cap = 138 }, @{ Hz = 240; Cap = 224 }
    ) {
        . (Join-Path $PSScriptRoot '../FramePacing.ps1')
        $pc = New-NvidiaPc -Cap (Get-FpsFrameCap -RefreshHz $Hz)
        $r = Test-FpsRow 'graphics:nvidia_fps_limit' $pc
        $r.Before | Should -Be 'will-fix'
        $r.Writes | Should -Be @("call Set-FpsNvidiaSetting -Id 0x10835002 -Value $Cap")
        $r.After | Should -Be 'already-right'
        $r.RevertWrites | Should -Be @("call Restore-FpsNvidiaSetting -Id 0x10835002")
        $r.Final | Should -Be 'will-fix'
    }
    It 'nvidia_fps_limit: replaces another limit and leaves the right one alone' {
        (Test-FpsRow 'graphics:nvidia_fps_limit' (New-NvidiaPc -Driver @{ 0x10835002 = @{ Value = 141; Changed = $true } })).Before | Should -Be 'will-fix'
        $r = Test-FpsRow 'graphics:nvidia_fps_limit' (New-NvidiaPc -Driver @{ 0x10835002 = @{ Value = 138; Changed = $true } })
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
    }
    It 'nvidia_fps_limit: is not applicable <Case>' -ForEach @(
        @{ Case = 'without an NVIDIA rendering GPU'; Nvidia = $false; Vrr = $true; Cap = 138 }
        @{ Case = 'without a VRR panel'; Nvidia = $true; Vrr = $false; Cap = 138 }
        @{ Case = 'when the panel does not say its refresh rate'; Nvidia = $true; Vrr = $true; Cap = 0 }
    ) {
        (Test-FpsRow 'graphics:nvidia_fps_limit' (New-NvidiaPc -Nvidia $Nvidia -Vrr $Vrr -Cap $Cap)).Before | Should -Be 'not-applicable'
    }
}
