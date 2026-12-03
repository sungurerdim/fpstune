# Native invoker (decision D-24, unit N1 of #129). Windows PowerShell 5.1; ASCII only.
#
# Calls one export of a system library in memory: the address comes from
# GetProcAddress and the call goes through a DynamicMethod whose body is a
# single calli. Nothing is compiled from source, no P/Invoke is declared and
# no file is written.
#
# This file is a lazy module (build.ps1 -LazyModule, Import-FpsLazyModule in
# Main.ps1): it stands alone and calls no other bundle function.
#
# Every public call answers with one object and never throws:
#   Available  $true when the call ran
#   Reason     $null, or one word of $FpsNativeReasons saying why it did not
#   Value      what the export returned ($null for void)
# A missing library, export or interface is an answer ("not available"), so a
# row that needs it reads as not applicable and the run goes on.
#
# The machine is touched in three functions only: Get-FpsNativeHostFacts,
# Get-FpsNativeExport and Invoke-FpsNativePointer. The rest is pure.

$script:FpsNativeReasons = @(
    'not-windows', 'not-64-bit', 'language-mode', 'bootstrap-absent',
    'library-absent', 'export-absent', 'interface-absent',
    'bad-signature', 'bad-argument', 'call-failed'
)

# The closed list of type words a signature may use. Ordinal keys: the default
# hashtable folds case by culture. A struct or a string is passed as intptr to
# memory the caller allocated.
$script:FpsNativeTypes = New-Object Collections.Hashtable ([StringComparer]::Ordinal)
$script:FpsNativeTypes['void'] = [void]
$script:FpsNativeTypes['int32'] = [int]
$script:FpsNativeTypes['uint32'] = [uint32]
$script:FpsNativeTypes['int64'] = [long]
$script:FpsNativeTypes['uint64'] = [uint64]
$script:FpsNativeTypes['intptr'] = [IntPtr]

$script:FpsNativeExports = New-Object Collections.Hashtable ([StringComparer]::Ordinal)
$script:FpsNativeMethods = New-Object Collections.Hashtable ([StringComparer]::Ordinal)
$script:FpsNativeBootstrap = $null

function New-FpsNativeResult {
    param([bool]$Available, [string]$Reason, $Value)
    $why = $null
    if ($Reason) { $why = $Reason }
    [pscustomobject]@{ Available = $Available; Reason = $why; Value = $Value }
}

function ConvertTo-FpsNativeFailure {
    # Maps a caught error to one word of $FpsNativeReasons. The functions of
    # this file throw '<reason>: <detail>'; anything else is 'call-failed'.
    param($ErrorRecord)
    $message = ''
    if ($ErrorRecord -is [Management.Automation.ErrorRecord]) {
        if ($ErrorRecord.Exception) { $message = [string]$ErrorRecord.Exception.Message }
    }
    elseif ($null -ne $ErrorRecord) { $message = [string]$ErrorRecord }
    $at = $message.IndexOf(': ', [StringComparison]::Ordinal)
    if ($at -gt 0) {
        $head = $message.Substring(0, $at)
        foreach ($reason in $script:FpsNativeReasons) {
            if ([string]::Equals($head, $reason, [StringComparison]::Ordinal)) { return $reason }
        }
    }
    'call-failed'
}

function New-FpsNativeSignature {
    # The return type and parameter types of one export, from the type words.
    param([string]$Return = 'int32', [string[]]$Parameters = @())
    if (-not $script:FpsNativeTypes.ContainsKey($Return)) { throw "bad-signature: unknown return type '$Return'." }
    $types = New-Object Collections.Generic.List[type]
    foreach ($name in @($Parameters)) {
        if ([string]::Equals($name, 'void', [StringComparison]::Ordinal) -or -not $script:FpsNativeTypes.ContainsKey($name)) {
            throw "bad-signature: unknown parameter type '$name'."
        }
        $types.Add($script:FpsNativeTypes[$name])
    }
    [pscustomobject]@{
        Return         = $Return
        Parameters     = [string[]]@($Parameters)
        ReturnType     = [type]$script:FpsNativeTypes[$Return]
        ParameterTypes = $types.ToArray()
        Key            = $Return + '(' + (@($Parameters) -join ',') + ')'
    }
}

function ConvertTo-FpsNativeId {
    # An interface id or flag word as uint32. PowerShell reads a hex literal at
    # or above 0x80000000 as a negative int32; its bits are kept.
    param($Value)
    if ($Value -is [uint32]) { return $Value }
    if ($Value -is [int]) { return [BitConverter]::ToUInt32([BitConverter]::GetBytes([int]$Value), 0) }
    if ($Value -is [long] -or $Value -is [uint64] -or $Value -is [uint16] -or $Value -is [int16] -or $Value -is [byte]) {
        if ($Value -ge 0 -and $Value -le 4294967295) { return [uint32]$Value }
        throw "bad-argument: $Value does not fit in 32 bits."
    }
    if ($Value -is [string] -and $Value -cmatch '^0[xX][0-9A-Fa-f]{1,8}$') {
        return [Convert]::ToUInt32($Value.Substring(2), 16)
    }
    throw "bad-argument: '$Value' is not a 32-bit id; give a number or a 0x hex string."
}

function ConvertTo-FpsNativeArguments {
    # The argument list in the exact types the signature names.
    param($Signature, [object[]]$Arguments = @())
    $given = @($Arguments)
    $types = @($Signature.Parameters)
    if ($given.Count -ne $types.Count) { throw "bad-argument: $($Signature.Key) takes $($types.Count) argument(s), not $($given.Count)." }
    $invariant = [Globalization.CultureInfo]::InvariantCulture
    $list = New-Object Collections.Generic.List[object]
    for ($i = 0; $i -lt $types.Count; $i++) {
        $value = $given[$i]
        if ($value -is [psobject]) { $value = $value.PSObject.BaseObject }
        $type = $types[$i]
        try {
            if ($type -ceq 'uint32') { $list.Add((ConvertTo-FpsNativeId $value)) }
            elseif ($type -ceq 'intptr') {
                if ($null -eq $value) { $list.Add([IntPtr]::Zero) }
                elseif ($value -is [IntPtr]) { $list.Add($value) }
                else { $list.Add((New-Object IntPtr ([Convert]::ToInt64($value, $invariant)))) }
            }
            elseif ($null -eq $value) { throw 'null' }
            elseif ($type -ceq 'int32') { $list.Add([Convert]::ToInt32($value, $invariant)) }
            elseif ($type -ceq 'int64') { $list.Add([Convert]::ToInt64($value, $invariant)) }
            else { $list.Add([Convert]::ToUInt64($value, $invariant)) }
        }
        catch { throw "bad-argument: argument $($i + 1) of $($Signature.Key) cannot be passed as $type." }
    }
    , $list.ToArray()
}

function Test-FpsNativeName {
    # A library is a bare file name (it is loaded from System32 only) and an
    # export is a C identifier.
    param([string]$Library, [string]$Export)
    if ($Library -cnotmatch '^[A-Za-z0-9_-]+\.dll$') { throw "bad-argument: '$Library' is not a bare library file name." }
    if ($Export -cnotmatch '^[A-Za-z_][A-Za-z0-9_]*$') { throw "bad-argument: '$Export' is not an export name." }
}

function Get-FpsNativeHostFacts {
    [pscustomobject]@{
        Windows      = ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT)
        PointerSize  = [IntPtr]::Size
        LanguageMode = [string]$ExecutionContext.SessionState.LanguageMode
    }
}

function Get-FpsNativeHostReason {
    # $null when this process can make a native call, else the reason.
    param($Facts)
    if (-not $Facts.Windows) { return 'not-windows' }
    if ($Facts.PointerSize -ne 8) { return 'not-64-bit' }
    if (-not [string]::Equals([string]$Facts.LanguageMode, 'FullLanguage', [StringComparison]::Ordinal)) { return 'language-mode' }
    $null
}

function Invoke-FpsNativePointer {
    # The one place a native address is called. The method takes the export's
    # own parameters and then the address, loads them in order and ends in calli.
    param([IntPtr]$Pointer, $Signature, [object[]]$Arguments = @())
    $method = $script:FpsNativeMethods[$Signature.Key]
    if ($null -eq $method) {
        $parameterTypes = [type[]]@($Signature.ParameterTypes)
        $count = $parameterTypes.Length
        $methodTypes = [type[]](@($parameterTypes) + @([IntPtr]))
        # Owned by the core library's module: the .NET Framework verifies the
        # IL of a method that has no owner, and a calli never passes that
        # (VerificationException on Windows PowerShell 5.1).
        $method = New-Object Reflection.Emit.DynamicMethod -ArgumentList 'FpsNativeCall', $Signature.ReturnType, $methodTypes, ([object].Module)
        $il = $method.GetILGenerator()
        for ($i = 0; $i -le $count; $i++) { $il.Emit([Reflection.Emit.OpCodes]::Ldarg, [int16]$i) }
        $il.EmitCalli([Reflection.Emit.OpCodes]::Calli, [Runtime.InteropServices.CallingConvention]::StdCall, $Signature.ReturnType, $parameterTypes)
        $il.Emit([Reflection.Emit.OpCodes]::Ret)
        $script:FpsNativeMethods[$Signature.Key] = $method
    }
    $method.Invoke($null, [object[]](@($Arguments) + @($Pointer)))
}

function Get-FpsNativeBootstrap {
    # GetModuleHandle and GetProcAddress as the .NET Framework itself declares
    # them (System.dll), found by reflection.
    if ($null -ne $script:FpsNativeBootstrap) { return $script:FpsNativeBootstrap }
    $type = [Uri].Assembly.GetType('Microsoft.Win32.UnsafeNativeMethods')
    if ($null -eq $type) { throw 'bootstrap-absent: this .NET runtime has no UnsafeNativeMethods type.' }
    $flags = [Reflection.BindingFlags]'Public, NonPublic, Static'
    $getModule = $type.GetMethod('GetModuleHandle', $flags, $null, [type[]]@([string]), $null)
    $byHandleRef = $false
    $getProc = $type.GetMethod('GetProcAddress', $flags, $null, [type[]]@([IntPtr], [string]), $null)
    if ($null -eq $getProc) {
        $byHandleRef = $true
        $getProc = $type.GetMethod('GetProcAddress', $flags, $null, [type[]]@([Runtime.InteropServices.HandleRef], [string]), $null)
    }
    if ($null -eq $getModule -or $null -eq $getProc) { throw 'bootstrap-absent: GetModuleHandle or GetProcAddress was not found.' }
    $script:FpsNativeBootstrap = [pscustomobject]@{ GetModule = $getModule; GetProc = $getProc; ByHandleRef = $byHandleRef }
    $script:FpsNativeBootstrap
}

function Get-FpsNativeProc {
    param($Bootstrap, [IntPtr]$Module, [string]$Name)
    $handle = $Module
    if ($Bootstrap.ByHandleRef) { $handle = New-Object Runtime.InteropServices.HandleRef -ArgumentList (New-Object object), $Module }
    [IntPtr]$Bootstrap.GetProc.Invoke($null, [object[]]@($handle, $Name))
}

function Get-FpsNativeExport {
    # The address of one export. The library is loaded from System32 only
    # (LOAD_LIBRARY_SEARCH_SYSTEM32), so a file planted beside the process or on
    # the path is never loaded. A loaded library stays loaded for the process.
    param([string]$Library, [string]$Export)
    $key = "$Library!$Export"
    if ($script:FpsNativeExports.ContainsKey($key)) { return $script:FpsNativeExports[$key] }
    $bootstrap = Get-FpsNativeBootstrap
    $kernel = [IntPtr]$bootstrap.GetModule.Invoke($null, [object[]]@('kernel32.dll'))
    $load = Get-FpsNativeProc $bootstrap $kernel 'LoadLibraryExW'
    if ($load -eq [IntPtr]::Zero) { throw 'bootstrap-absent: LoadLibraryExW was not found.' }
    $name = [Runtime.InteropServices.Marshal]::StringToHGlobalUni($Library)
    try {
        $signature = New-FpsNativeSignature -Return 'intptr' -Parameters 'intptr', 'intptr', 'uint32'
        $module = [IntPtr](Invoke-FpsNativePointer -Pointer $load -Signature $signature -Arguments @($name, [IntPtr]::Zero, [uint32]0x800))
    }
    finally { [Runtime.InteropServices.Marshal]::FreeHGlobal($name) }
    if ($module -eq [IntPtr]::Zero) { throw "library-absent: $Library is not in System32 on this machine." }
    $pointer = Get-FpsNativeProc $bootstrap $module $Export
    if ($pointer -eq [IntPtr]::Zero) { throw "export-absent: $Library has no export named $Export." }
    $script:FpsNativeExports[$key] = $pointer
    $pointer
}

function Invoke-FpsNative {
    <#
    .SYNOPSIS
      Calls one export of a System32 library; answers Available, Reason, Value and never throws.
    .EXAMPLE
      Invoke-FpsNative -Library 'user32.dll' -Export 'GetSystemMetrics' -Return 'int32' -Parameters 'int32' -Arguments 0
    #>
    param(
        [string]$Library,
        [string]$Export,
        [string]$Return = 'int32',
        [string[]]$Parameters = @(),
        [object[]]$Arguments = @()
    )
    try {
        $reason = Get-FpsNativeHostReason (Get-FpsNativeHostFacts)
        if ($reason) { return New-FpsNativeResult $false $reason $null }
        Test-FpsNativeName -Library $Library -Export $Export
        $signature = New-FpsNativeSignature -Return $Return -Parameters $Parameters
        $typed = ConvertTo-FpsNativeArguments -Signature $signature -Arguments $Arguments
        $pointer = Get-FpsNativeExport -Library $Library -Export $Export
        $value = Invoke-FpsNativePointer -Pointer $pointer -Signature $signature -Arguments $typed
        New-FpsNativeResult $true $null $value
    }
    catch { New-FpsNativeResult $false (ConvertTo-FpsNativeFailure $_) $null }
}

function Invoke-FpsNvapi {
    <#
    .SYNOPSIS
      Calls one NVAPI function by its interface id; same answer as Invoke-FpsNative.
    .DESCRIPTION
      nvapi64.dll exports nvapi_QueryInterface, which gives the address of the
      function with that id, or zero when this driver does not have it
      ('interface-absent'). With no NVIDIA driver the library is absent.
    #>
    param(
        $Id,
        [string]$Return = 'int32',
        [string[]]$Parameters = @(),
        [object[]]$Arguments = @()
    )
    try {
        $number = ConvertTo-FpsNativeId $Id
        $signature = New-FpsNativeSignature -Return $Return -Parameters $Parameters
        $typed = ConvertTo-FpsNativeArguments -Signature $signature -Arguments $Arguments
        $query = Invoke-FpsNative -Library 'nvapi64.dll' -Export 'nvapi_QueryInterface' -Return 'intptr' -Parameters 'uint32' -Arguments @($number)
        if (-not $query.Available) { return $query }
        if ([IntPtr]$query.Value -eq [IntPtr]::Zero) { return New-FpsNativeResult $false 'interface-absent' $null }
        $value = Invoke-FpsNativePointer -Pointer ([IntPtr]$query.Value) -Signature $signature -Arguments $typed
        New-FpsNativeResult $true $null $value
    }
    catch { New-FpsNativeResult $false (ConvertTo-FpsNativeFailure $_) $null }
}
