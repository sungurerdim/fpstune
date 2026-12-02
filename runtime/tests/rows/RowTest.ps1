# Row test helper (unit G4 of #128). ASCII only; Windows PowerShell 5.1 and pwsh.
#
# Runs one real row of tweaks/ against a made-up PC: detect, apply, detect,
# revert, detect. Nothing touches the machine: the registry is a table in
# memory, a cmdlet is a block the test gives, a System32 tool is logged.
#
# A complete test file, runtime/tests/rows/power.Tests.ps1:
#
#   BeforeAll { . (Join-Path $PSScriptRoot 'RowTest.ps1') }
#   Describe 'power' {
#       It 'power_throttling: writes the value and takes it back' {
#           $key = 'HKLM:\SYSTEM\CurrentControlSet\Control\Power\PowerThrottling'
#           $pc = New-FpsTestPc -Registry @{ 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' = @{} }
#           $r = Test-FpsRow 'power:power_throttling' $pc
#           $r.Before | Should -Be 'will-fix'            # the first reading
#           $r.Writes | Should -Be @("new-key $key", "set $key PowerThrottlingOff=1 (DWord)")
#           $r.After | Should -Be 'already-right'        # detect after apply
#           $r.RevertWrites | Should -Be @("remove $key PowerThrottlingOff")
#           $r.Final | Should -Be 'will-fix'             # detect after revert
#       }
#       It 'power_throttling: leaves a PC that is already right alone' {
#           $pc = New-FpsTestPc -Registry @{ 'HKLM:\SYSTEM\CurrentControlSet\Control\Power\PowerThrottling' = @{ PowerThrottlingOff = 1 } }
#           $r = Test-FpsRow 'power:power_throttling' $pc
#           $r.Before | Should -Be 'already-right'
#           $r.Writes.Count | Should -Be 0
#       }
#   }
#
# New-FpsTestPc
#   -Registry  @{ '<key>' = @{ <name> = <value> } }   keys as HKLM:\ or HKCU:\
#   -Commands  @{ 'Get-NetAdapter' = { param($Name) ... } }   every cmdlet the row calls
#   -Tools     @{ 'powercfg.exe' = { ... $args ... } }   optional; a tool is logged anyway, exit code 0
#   -State     @{ ... }   what the blocks remember; a block reads the PC of its test as $FpsPc
#              ($FpsPc.State.Type = $Type). Do not use GetNewClosure: a closure cannot see this file.
#   -Env       @{ TEMP = $folder }   environment variables for the run
#   -Folders   real folders (use Pester's $TestDrive) the row may read and delete in
#   -FreeBytes free space of the system volume; a tool block may raise $FpsPc.FreeBytes
#   -DriveFreeBytes @{ 'D:' = <bytes> }   free space of another drive, for a cleanup row that names its volume
#   -GameFiles @{ '<file>' = @{ '<key>' = '<value>' } }   a game's config file as a table. <file> is
#              the text the row's locator returns; give the locator in -Commands
#              ('Get-FpsMw4File' = { 'mw4-global' }). Get-FpsGameValue and Set-FpsGameValue are
#              faked over the table (a key path is joined with '.'); like the real ones they throw
#              file-missing, key-missing, and game-running when -Game is in -RunningGames, and a
#              write is logged as "game-set <file> <key>=<value>". The fake checks no range and
#              keeps no file format: the writer itself is proven in GameConfig.Tests.ps1.
#   -RunningGames  the games and launchers that run (the -Game name of the row's write)
#   -Com       @{ 'Shell.Application' = <object> }   what New-Object -ComObject <ProgId> returns:
#              any object, e.g. a pscustomobject with Add-Member ScriptMethod; its methods read
#              $FpsPc like every block. A ProgId that is not given throws; each call is logged as
#              "com <ProgId>". Every other New-Object call is the real one.
# Set-FpsTestValue $FpsPc <key> <name> <value> and Get-FpsTestValue $FpsPc <key> <name>
#   change and read the table from a block, without a log line.
#
# Test-FpsRow <category:name> $pc [-OtherUser] [-Root <other tweaks folder>] returns one object per instance:
#   RowId, Instance, Label, Before, Reason, Error, Current, Target,
#   Applied (fixed | failed), ApplyReason, Message, Writes, After,
#   Reverted (reverted | unchanged | skipped | failed), RevertWrites, Final.
#   Before, After and Final are detect classes. Apply runs when Before is
#   will-fix or cleanup; revert runs when the row then reads already-right.
# Log lines (Writes, RevertWrites, $pc.Log):
#   set <key> <name>=<value> (<Type>)    remove <key> <name>
#   new-key <key>   remove-key <key>     delete <full path>
#   call <Cmdlet> -Param value ...       (every faked cmdlet but Get-/Test-)
#   tool <name.exe> <arguments>
#   game-set <file> <key>=<value>        com <ProgId>
#
# Rules. Name every parameter in a row command (-Path, -Name, -Value, -Type).
# A cmdlet that is neither faked here nor given in -Commands stops the test
# with its name. .NET calls ([IO.File], [Microsoft.Win32.Registry]) are not
# faked: a row that needs one reads a real machine, so keep them out of rows.

$script:FpsRowRepo = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSScriptRoot))
foreach ($part in 'Catalogue', 'Detect', 'Summary', 'Journal', 'Apply') { . (Join-Path (Join-Path $script:FpsRowRepo 'runtime') "$part.ps1") }

$script:FpsRowHives = @(@('HKEY_LOCAL_MACHINE', 'HKLM:'), @('HKEY_CURRENT_USER', 'HKCU:'), @('HKEY_CLASSES_ROOT', 'HKCR:'), @('HKEY_USERS', 'HKU:'))
$script:FpsRowSwitches = @('Force', 'Recurse', 'File', 'Directory', 'Physical', 'PassThru', 'Wait', 'NoNewWindow', 'IncludeHidden', 'Confirm')
$script:FpsRowPure = @('Where-Object', 'ForEach-Object', 'Sort-Object', 'Select-Object', 'Measure-Object', 'Group-Object', 'Out-Null', 'New-Object', 'Join-Path', 'Split-Path', 'Get-Date')
$script:FpsRowShadows = @('Get-ItemProperty', 'Get-ItemPropertyValue', 'Set-ItemProperty', 'New-ItemProperty', 'Remove-ItemProperty', 'Test-Path', 'New-Item', 'Remove-Item', 'Get-ChildItem', 'Get-Command', 'Start-Process', 'Get-FpsGameValue', 'Set-FpsGameValue')
$script:FpsRowFields = @('applicable', 'instances', 'detect', 'volume', 'apply', 'revert')

# The table form of a registry path (HKLM:\a\b), or $null when it is not one.
function ConvertTo-FpsTestKey([string]$Path) {
    $p = ($Path -creplace '^Microsoft\.PowerShell\.Core\\Registry::', '' -creplace '^Registry::', '').Replace('/', '\')
    foreach ($hive in $script:FpsRowHives) {
        if ($p.StartsWith($hive[0], [StringComparison]::OrdinalIgnoreCase)) { $p = $hive[1] + $p.Substring($hive[0].Length) }
    }
    if ($p -cnotmatch '^([A-Za-z]{3,4}):(\\.*)?$') { return $null }
    $drive = $Matches[1].ToUpperInvariant() + ':'
    if (@($script:FpsRowHives | ForEach-Object { $_[1] }) -cnotcontains $drive) { return $null }
    ($drive + $p.Substring($drive.Length)).TrimEnd('\')
}

function Test-FpsTestKey($Pc, [string]$Key) {
    if ($Key.IndexOf('\') -lt 0 -or $Pc.Registry.ContainsKey($Key)) { return $true }
    foreach ($known in $Pc.Registry.Keys) { if ($known.StartsWith($Key + '\', [StringComparison]::OrdinalIgnoreCase)) { return $true } }
    $false
}

# Every key of the table and every parent of one.
function Get-FpsTestKeys($Pc) {
    $all = New-Object 'Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($known in @($Pc.Registry.Keys)) {
        $k = $known
        while ($k.IndexOf('\') -ge 0) { [void]$all.Add($k); $k = $k.Substring(0, $k.LastIndexOf('\')) }
    }
    $all
}

function Set-FpsTestValue($Pc, [string]$Key, [string]$Name, $Value) {
    $k = ConvertTo-FpsTestKey $Key
    if (-not $k) { throw "Not a registry key: $Key" }
    if (-not $Pc.Registry.ContainsKey($k)) { $Pc.Registry[$k] = New-Object 'Collections.Generic.Dictionary[string,object]' ([StringComparer]::OrdinalIgnoreCase) }
    if ($Name) { $Pc.Registry[$k][$Name] = $Value }
}

function Get-FpsTestValue($Pc, [string]$Key, [string]$Name) {
    $k = ConvertTo-FpsTestKey $Key
    if ($k -and $Pc.Registry.ContainsKey($k) -and $Pc.Registry[$k].ContainsKey($Name)) { return $Pc.Registry[$k][$Name] }
    $null
}

function New-FpsTestPc {
    param([hashtable]$Registry = @{}, [hashtable]$Commands = @{}, [hashtable]$Tools = @{}, [hashtable]$Env = @{}, [string[]]$Folders = @(), [long]$FreeBytes = 0, [hashtable]$State = @{},
        [hashtable]$GameFiles = @{}, [string[]]$RunningGames = @(), [hashtable]$Com = @{}, [hashtable]$DriveFreeBytes = @{})
    $pc = [pscustomobject]@{
        GameFiles = $GameFiles; RunningGames = $RunningGames; Com = $Com; DriveFreeBytes = $DriveFreeBytes
        Registry = New-Object 'Collections.Generic.Dictionary[string,object]' ([StringComparer]::OrdinalIgnoreCase)
        Commands = $Commands; Tools = $Tools; Env = $Env; Folders = $Folders; FreeBytes = $FreeBytes; State = $State
        Log      = New-Object 'Collections.Generic.List[string]'
    }
    foreach ($key in $Registry.Keys) {
        Set-FpsTestValue $pc $key $null $null
        foreach ($name in $Registry[$key].Keys) { Set-FpsTestValue $pc $key $name $Registry[$key][$name] }
    }
    $pc
}

# Splits $args of a fake into Named (ordered) and Rest (positional values).
function ConvertTo-FpsTestArgs([object[]]$List) {
    $named = [ordered]@{}
    $rest = New-Object Collections.ArrayList
    $i = 0
    while ($i -lt $List.Count) {
        $item = $List[$i]
        $i++
        if ($item -isnot [string] -or $item -cnotmatch '^-([A-Za-z][A-Za-z0-9]*)(:?)$') { [void]$rest.Add($item); continue }
        $name = $Matches[1]
        $colon = $Matches[2]
        $next = if ($i -lt $List.Count) { $List[$i] } else { $null }
        $nextIsName = $next -is [string] -and $next -cmatch '^-[A-Za-z][A-Za-z0-9]*:?$'
        if ($i -ge $List.Count -or $nextIsName -or (-not $colon -and $script:FpsRowSwitches -contains $name)) { $named[$name] = $true }
        else { $named[$name] = $next; $i++ }
    }
    [pscustomobject]@{ Named = $named; Rest = $rest.ToArray() }
}

function Format-FpsTestValue($Value) {
    if ($Value -is [Collections.IDictionary]) { return '@{' + ((@($Value.Keys | Sort-Object) | ForEach-Object { "$_=$(Format-FpsTestValue $Value[$_])" }) -join '; ') + '}' }
    if ($null -ne $Value -and $Value -isnot [string] -and $Value -isnot [ValueType] -and $Value -isnot [array]) { return '<object>' }
    (@($Value) | ForEach-Object { [string]$_ }) -join ','
}

# A cmdlet error: silent when the row asked for that, else it stops the command.
function Write-FpsTestError([string]$Message, $Named) {
    if (@('SilentlyContinue', 'Ignore') -contains [string]$Named['ErrorAction']) { return }
    throw $Message
}

# The paths a provider cmdlet was given: Raw as written, Key when it is a registry path.
function Get-FpsTestTargets($Call, [object[]]$In) {
    $named = $Call.Named
    $literal = $named.Contains('LiteralPath')
    $raw = if ($literal) { @($named['LiteralPath']) } elseif ($named.Contains('Path')) { @($named['Path']) } elseif ($Call.Rest.Count -gt 0) { @($Call.Rest[0]) }
    else { @($In | ForEach-Object { if ($_ -is [string]) { $_ } elseif ($_.PSObject.Properties['FullName']) { $_.FullName } else { $_.PSPath } }) }
    foreach ($path in $raw) {
        $key = ConvertTo-FpsTestKey ([string]$path)
        if ($key -and -not $literal -and $key.Contains('*')) {
            foreach ($match in @(Get-FpsTestKeys $FpsPc | Where-Object { $_ -like $key -and $_.Split('\').Count -eq $key.Split('\').Count } | Sort-Object)) { [pscustomobject]@{ Raw = $match; Key = $match } }
        }
        else { [pscustomobject]@{ Raw = [string]$path; Key = $key } }
    }
}

# Hands a file call to the real cmdlet, only inside the folders the test gave.
function Invoke-FpsTestReal([string]$Name, $Call, [object[]]$In, $Targets) {
    foreach ($t in $Targets) {
        $full = [IO.Path]::GetFullPath($t.Raw)
        $inside = @($FpsPc.Folders | Where-Object { $full.StartsWith([IO.Path]::GetFullPath($_), [StringComparison]::OrdinalIgnoreCase) })
        if ($inside.Count -eq 0) { throw "$Name '$($t.Raw)': not a registry path and not under a folder of this test (-Folders)." }
        if ($Name -ceq 'Remove-Item') { $FpsPc.Log.Add("delete $full") }
    }
    $named = $Call.Named
    $rest = $Call.Rest
    if ($In.Count -gt 0) { $In | & "Microsoft.PowerShell.Management\$Name" @named @rest } else { & "Microsoft.PowerShell.Management\$Name" @named @rest }
}

function Set-FpsTestProperty($Call, [object[]]$In, [bool]$IsNew) {
    $named = $Call.Named
    $type = if ($named.Contains('PropertyType')) { [string]$named['PropertyType'] } else { [string]$named['Type'] }
    foreach ($t in @(Get-FpsTestTargets $Call $In)) {
        if (-not $t.Key -or -not (Test-FpsTestKey $FpsPc $t.Key)) { Write-FpsTestError "Cannot find path '$($t.Raw)' because it does not exist." $named; continue }
        $name = [string]$named['Name']
        if ($IsNew -and -not $named.Contains('Force') -and $null -ne (Get-FpsTestValue $FpsPc $t.Key $name)) { Write-FpsTestError "The property $name already exists." $named; continue }
        $value = $named['Value']
        if ($type -eq 'DWord') { $value = [int]$value } elseif ($type -eq 'QWord') { $value = [long]$value } elseif ($type -eq 'String' -or $type -eq 'ExpandString') { $value = [string]$value }
        Set-FpsTestValue $FpsPc $t.Key $name $value
        $FpsPc.Log.Add(("set $($t.Key) $name=$(Format-FpsTestValue $value) " + $(if ($type) { "($type)" })).TrimEnd())
    }
}

function Invoke-FpsTestTool([string]$Name, [object[]]$List) {
    $FpsPc.Log.Add(("tool $Name " + ((@($List) | ForEach-Object { @($_) -join ',' }) -join ' ')).TrimEnd())
    $global:LASTEXITCODE = 0
    if ($FpsPc.Tools.ContainsKey($Name)) { & $FpsPc.Tools[$Name] @List }
}

function Invoke-FpsTestCommand([string]$Name, [object[]]$In, [object[]]$List) {
    $call = ConvertTo-FpsTestArgs $List
    $named = $call.Named
    $rest = $call.Rest
    if ($Name -cnotmatch '^(Get|Test)-') {
        $shown = @($named.Keys | Where-Object { $_ -ne 'ErrorAction' } | ForEach-Object { "-$_ $(Format-FpsTestValue $named[$_])" }) + @($rest | ForEach-Object { Format-FpsTestValue $_ })
        $FpsPc.Log.Add(("call $Name " + ($shown -join ' ')).TrimEnd())
    }
    if ($In.Count -gt 0) { $In | & $FpsPc.Commands[$Name] @named @rest } else { & $FpsPc.Commands[$Name] @named @rest }
}

# The fakes. Test-FpsRow dot-sources this block inside itself, so they exist
# only while a row command runs and read $FpsPc of that call.
$script:FpsRowFakes = {
    function Get-ItemProperty {
        $in = @($input); $call = ConvertTo-FpsTestArgs $args
        $targets = @(Get-FpsTestTargets $call $in)
        if (@($targets | Where-Object { -not $_.Key }).Count -gt 0) { return Invoke-FpsTestReal 'Get-ItemProperty' $call $in $targets }
        foreach ($t in $targets) {
            if (-not (Test-FpsTestKey $FpsPc $t.Key)) { Write-FpsTestError "Cannot find path '$($t.Raw)' because it does not exist." $call.Named; continue }
            $values = if ($FpsPc.Registry.ContainsKey($t.Key)) { $FpsPc.Registry[$t.Key] } else { @{} }
            $names = if ($call.Named.Contains('Name')) { @($call.Named['Name']) } elseif ($call.Rest.Count -gt 1) { @($call.Rest[1]) } else { @($values.Keys) }
            $missing = @($names | Where-Object { -not $values.ContainsKey([string]$_) })
            if ($missing.Count -gt 0) { Write-FpsTestError "Property $($missing[0]) does not exist at path $($t.Key)." $call.Named; continue }
            if ($names.Count -eq 0) { continue }
            $o = [ordered]@{}
            foreach ($n in $names) { $o[[string]$n] = $values[[string]$n] }
            $o['PSPath'] = $t.Key
            $o['PSChildName'] = $t.Key.Substring($t.Key.LastIndexOf('\') + 1)
            [pscustomobject]$o
        }
    }
    function Get-ItemPropertyValue {
        $call = ConvertTo-FpsTestArgs $args
        foreach ($t in @(Get-FpsTestTargets $call @())) {
            $name = [string]$call.Named['Name']
            if (-not $t.Key -or -not $FpsPc.Registry.ContainsKey($t.Key) -or -not $FpsPc.Registry[$t.Key].ContainsKey($name)) { throw "Property $name does not exist at path $($t.Raw)." }
            $FpsPc.Registry[$t.Key][$name]
        }
    }
    function Set-ItemProperty { Set-FpsTestProperty (ConvertTo-FpsTestArgs $args) @($input) $false }
    function New-ItemProperty { Set-FpsTestProperty (ConvertTo-FpsTestArgs $args) @($input) $true }
    function Remove-ItemProperty {
        $in = @($input); $call = ConvertTo-FpsTestArgs $args
        foreach ($t in @(Get-FpsTestTargets $call $in)) {
            foreach ($name in @($call.Named['Name'])) {
                if (-not $t.Key -or $null -eq (Get-FpsTestValue $FpsPc $t.Key $name)) { Write-FpsTestError "Property $name does not exist at path $($t.Raw)." $call.Named; continue }
                [void]$FpsPc.Registry[$t.Key].Remove([string]$name)
                $FpsPc.Log.Add("remove $($t.Key) $name")
            }
        }
    }
    function Test-Path {
        $in = @($input); $call = ConvertTo-FpsTestArgs $args
        $targets = @(Get-FpsTestTargets $call $in)
        if ($targets.Count -eq 0) { return $false }
        if (@($targets | Where-Object { -not $_.Key }).Count -gt 0) { return Invoke-FpsTestReal 'Test-Path' $call $in $targets }
        foreach ($t in $targets) { Test-FpsTestKey $FpsPc $t.Key }
    }
    function New-Item {
        $in = @($input); $call = ConvertTo-FpsTestArgs $args
        $targets = @(Get-FpsTestTargets $call $in)
        if (@($targets | Where-Object { -not $_.Key }).Count -gt 0) { return Invoke-FpsTestReal 'New-Item' $call $in $targets }
        foreach ($t in $targets) {
            $key = if ($call.Named.Contains('Name')) { $t.Key + '\' + $call.Named['Name'] } else { $t.Key }
            if ($FpsPc.Registry.ContainsKey($key)) {
                if (-not $call.Named.Contains('Force')) { Write-FpsTestError "A key at path $key already exists." $call.Named; continue }
                # What Windows does: -Force on a key that exists empties it.
                $FpsPc.Registry[$key].Clear()
            }
            Set-FpsTestValue $FpsPc $key $null $null
            $FpsPc.Log.Add("new-key $key")
            [pscustomobject]@{ PSPath = $key }
        }
    }
    function Remove-Item {
        $in = @($input); $call = ConvertTo-FpsTestArgs $args
        $targets = @(Get-FpsTestTargets $call $in)
        if (@($targets | Where-Object { -not $_.Key }).Count -gt 0) { return Invoke-FpsTestReal 'Remove-Item' $call $in $targets }
        foreach ($t in $targets) {
            if (-not (Test-FpsTestKey $FpsPc $t.Key)) { Write-FpsTestError "Cannot find path '$($t.Raw)' because it does not exist." $call.Named; continue }
            foreach ($known in @($FpsPc.Registry.Keys)) {
                if ($known -eq $t.Key -or $known.StartsWith($t.Key + '\', [StringComparison]::OrdinalIgnoreCase)) { [void]$FpsPc.Registry.Remove($known) }
            }
            $FpsPc.Log.Add("remove-key $($t.Key)")
        }
    }
    function Get-ChildItem {
        $in = @($input); $call = ConvertTo-FpsTestArgs $args
        $targets = @(Get-FpsTestTargets $call $in)
        if (@($targets | Where-Object { -not $_.Key }).Count -gt 0) { return Invoke-FpsTestReal 'Get-ChildItem' $call $in $targets }
        if ($call.Named.Contains('Recurse')) { throw 'Get-ChildItem -Recurse on the registry is not faked.' }
        foreach ($t in $targets) {
            if (-not (Test-FpsTestKey $FpsPc $t.Key)) { Write-FpsTestError "Cannot find path '$($t.Raw)' because it does not exist." $call.Named; continue }
            $depth = $t.Key.Split('\').Count + 1
            foreach ($child in @(Get-FpsTestKeys $FpsPc | Where-Object { $_.StartsWith($t.Key + '\', [StringComparison]::OrdinalIgnoreCase) -and $_.Split('\').Count -eq $depth } | Sort-Object)) {
                [pscustomobject]@{ PSPath = $child; PSChildName = $child.Substring($child.LastIndexOf('\') + 1); Name = $child }
            }
        }
    }
    function Get-Command {
        $call = ConvertTo-FpsTestArgs $args
        $name = if ($call.Named.Contains('Name')) { [string]$call.Named['Name'] } else { [string]$call.Rest[0] }
        if (-not $FpsPc.Tools.ContainsKey($name)) { Write-FpsTestError "The term '$name' is not a tool of this test (-Tools)." $call.Named; return }
        [pscustomobject]@{ Name = $name; Source = "FpsFakeTool-$name"; Path = "FpsFakeTool-$name" }
    }
    function Start-Process {
        $call = ConvertTo-FpsTestArgs $args
        $file = if ($call.Named.Contains('FilePath')) { [string]$call.Named['FilePath'] } else { [string]$call.Rest[0] }
        if (-not $file.StartsWith('FpsFakeTool-', [StringComparison]::Ordinal)) { throw "Start-Process '$file': not a System32 tool path." }
        Invoke-FpsTestTool $file.Substring(12) @($call.Named['ArgumentList'])
    }
    function Import-FpsLazyModule { $true }
    function Get-FpsFreeBytes { param([string]$Drive) if ($Drive -and $FpsPc.DriveFreeBytes.ContainsKey($Drive)) { $FpsPc.DriveFreeBytes[$Drive] } else { $FpsPc.FreeBytes } }
    function Get-FpsGameValue {
        param([string]$Path, [string]$Format, [string[]]$Key, [switch]$ScopeOptional)
        if (-not $Path -or -not $FpsPc.GameFiles.ContainsKey($Path)) { throw 'file-missing: the config file is not there.' }
        $name = $Key -join '.'
        if (-not $FpsPc.GameFiles[$Path].ContainsKey($name)) { throw "key-missing: '$name' is not in the file." }
        [string]$FpsPc.GameFiles[$Path][$name]
    }
    function Set-FpsGameValue {
        param([string]$Path, [string]$Format, [string[]]$Key, [string]$Value, [string]$Game, [string[]]$InstallDir, [string[]]$Executable, [switch]$ScopeOptional)
        $null = Get-FpsGameValue -Path $Path -Format $Format -Key $Key
        if (-not $Game) { throw 'Set-FpsGameValue needs -Game.' }
        if ($FpsPc.RunningGames -contains $Game) { throw "game-running: $Game is running and would write its own values back when it closes." }
        $name = $Key -join '.'
        if ([string]$FpsPc.GameFiles[$Path][$name] -cne $Value) {
            $FpsPc.GameFiles[$Path][$name] = $Value
            $FpsPc.Log.Add("game-set $Path $name=$Value")
        }
        $Value
    }
    function New-Object {
        $at = [array]::IndexOf(@($args | ForEach-Object { [string]$_ }), '-ComObject')
        if ($at -lt 0) { return Microsoft.PowerShell.Utility\New-Object @args }
        $progId = [string]$args[$at + 1]
        if (-not $FpsPc.Com.ContainsKey($progId)) { throw "New-Object -ComObject '$progId': not a COM object of this test (-Com)." }
        $FpsPc.Log.Add("com $progId")
        $FpsPc.Com[$progId]
    }
}

# Loads tweaks/<category>/<name>.json, points its System32 tools at the fakes
# and refuses a row that calls a cmdlet nobody fakes.
function Get-FpsTestRow([string]$Id, $Pc, [string]$Root) {
    $parts = $Id.Split(':')
    if (-not $Root) { $Root = Join-Path $script:FpsRowRepo 'tweaks' }
    $path = Join-Path (Join-Path $Root $parts[0]) ($parts[1] + '.json')
    $data = [IO.File]::ReadAllText($path, (New-Object Text.UTF8Encoding($false))) | ConvertFrom-Json
    $holders = @($data)
    if ($data.PSObject.Properties['target'] -and $data.target.PSObject.Properties['command']) { $holders += $data.target }
    $tools = @($Pc.Tools.Keys)
    foreach ($holder in $holders) {
        foreach ($field in @($script:FpsRowFields + 'command')) {
            if (-not $holder.PSObject.Properties[$field] -or $holder.$field -isnot [string]) { continue }
            $text = $holder.$field -creplace '"\$env:SystemRoot\\System32\\([A-Za-z0-9_.-]+)"', '''FpsFakeTool-$1'''
            $tools += @([regex]::Matches($text, 'FpsFakeTool-([A-Za-z0-9_.-]+)') | ForEach-Object { $_.Groups[1].Value })
            $holder.$field = $text
            $ast = [Management.Automation.Language.Parser]::ParseInput($text, [ref]$null, [ref]$null)
            foreach ($command in $ast.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] }, $true)) {
                $name = $command.GetCommandName()
                if (-not $name -or $name.StartsWith('FpsFakeTool-', [StringComparison]::Ordinal)) { continue }
                if (@($script:FpsRowPure + $script:FpsRowShadows + @($Pc.Commands.Keys)) -notcontains $name) {
                    throw "$Id ($field) calls $name, which this test does not fake. Give it in -Commands."
                }
            }
        }
    }
    [pscustomobject]@{ Row = [pscustomobject]@{ Id = $Id; Category = $parts[0]; Name = $parts[1]; Path = $path; Data = $data }; Tools = @($tools | Sort-Object -Unique) }
}

function Test-FpsRow {
    param([Parameter(Mandatory)][string]$Id, [Parameter(Mandatory)]$Pc, [switch]$OtherUser, [string]$Root)

    $FpsPc = $Pc
    $loaded = Get-FpsTestRow $Id $Pc $Root
    $row = $loaded.Row
    . $script:FpsRowFakes
    foreach ($name in $Pc.Commands.Keys) {
        if ($name -cnotmatch '^[A-Za-z]+-[A-Za-z0-9]+$') { throw "Not a cmdlet name: $name" }
        . ([scriptblock]::Create("function $name { Invoke-FpsTestCommand '$name' @(`$input) `$args }"))
    }
    foreach ($name in $loaded.Tools) { . ([scriptblock]::Create("function FpsFakeTool-$name { Invoke-FpsTestTool '$name' `$args }")) }

    $saved = @{}
    foreach ($name in $Pc.Env.Keys) { $saved[$name] = [Environment]::GetEnvironmentVariable($name); [Environment]::SetEnvironmentVariable($name, [string]$Pc.Env[$name]) }
    try {
        foreach ($state in @(Get-FpsRowState -Row $row -OtherUser:$OtherUser)) {
            $r = [ordered]@{
                RowId = $state.RowId; Instance = $state.Instance; Label = $state.Label; Before = $state.Class; Reason = $state.Reason
                Error = $state.Error; Current = $state.Current; Target = $state.Target; Applied = $null; ApplyReason = $null; Message = $null
                Writes = @(); After = $null; Reverted = $null; RevertWrites = @(); Final = $null
            }
            $now = $state
            if ($state.Class -ceq 'will-fix' -or $state.Class -ceq 'cleanup') {
                $mark = $Pc.Log.Count
                $done = Invoke-FpsApplyRow -State $state -Journal (New-FpsJournal) -Language en
                $r.Applied = $done.Status; $r.ApplyReason = $done.Reason; $r.Message = $done.Message
                $r.Writes = @($Pc.Log.GetRange($mark, $Pc.Log.Count - $mark))
                $now = @(Get-FpsRowState -Row $row | Where-Object { $_.RowId -ceq $state.RowId })[0]
                $r.After = if ($now) { $now.Class } else { $null }
            }
            if ($now -and $now.Class -ceq 'already-right' -and $row.Data.kind -ceq 'tweak') {
                $mark = $Pc.Log.Count
                $r.Reverted = (Invoke-FpsRevertRow -State $now -Journal (New-FpsJournal) -Language en).Status
                $r.RevertWrites = @($Pc.Log.GetRange($mark, $Pc.Log.Count - $mark))
                $last = @(Get-FpsRowState -Row $row | Where-Object { $_.RowId -ceq $state.RowId })[0]
                $r.Final = if ($last) { $last.Class } else { $null }
            }
            [pscustomobject]$r
        }
    }
    finally {
        foreach ($name in $saved.Keys) { [Environment]::SetEnvironmentVariable($name, $saved[$name]) }
    }
}
