# The native invoker (#129 N1, D-24). The pure parts run everywhere. The real
# calls into kernel32 and user32 are tagged NeedsWindows; on another system the
# emitted method is still proven against one C library export.
BeforeDiscovery {
    $script:onWindows = ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT)
}

Describe 'Native invoker: pure parts' {
    BeforeAll {
        . (Join-Path $PSScriptRoot '../Native.ps1')
        $script:windowsFacts = [pscustomobject]@{ Windows = $true; PointerSize = 8; LanguageMode = 'FullLanguage' }
    }

    Context 'signature' {
        It 'maps the type words to .NET types and names itself' {
            $s = New-FpsNativeSignature -Return 'int32' -Parameters 'intptr', 'uint32', 'int64', 'uint64'
            $s.Key | Should -BeExactly 'int32(intptr,uint32,int64,uint64)'
            $s.ReturnType | Should -Be ([int])
            $s.ParameterTypes | Should -Be @([IntPtr], [uint32], [long], [uint64])
        }
        It 'takes void as a return type and no parameters' {
            $s = New-FpsNativeSignature -Return 'void'
            $s.Key | Should -BeExactly 'void()'
            $s.ReturnType | Should -Be ([void])
            @($s.ParameterTypes).Count | Should -Be 0
        }
        It 'refuses <Return>(<Parameters>)' -ForEach @(
            @{ Return = 'float'; Parameters = @() }
            @{ Return = 'INT32'; Parameters = @() }
            @{ Return = 'int32'; Parameters = @('string') }
            @{ Return = 'int32'; Parameters = @('void') }
            @{ Return = 'int32'; Parameters = @('UINT32') }
        ) {
            { New-FpsNativeSignature -Return $Return -Parameters $Parameters } | Should -Throw 'bad-signature: *'
        }
    }

    Context 'id cast' {
        It 'keeps the bits of a hex literal at or above 0x80000000' {
            $id = ConvertTo-FpsNativeId 0x80000000
            $id | Should -BeOfType ([uint32])
            $id | Should -Be 2147483648
            ConvertTo-FpsNativeId 0xDA8466A0 | Should -Be 3666110112
            ConvertTo-FpsNativeId 0xFFFFFFFF | Should -Be 4294967295
        }
        It 'reads <Value> as <Expected>' -ForEach @(
            @{ Value = '0xDA8466A0'; Expected = 3666110112 }
            @{ Value = '0Xda8466a0'; Expected = 3666110112 }
            @{ Value = '0x0150E828'; Expected = 22079528 }
            @{ Value = 7; Expected = 7 }
            @{ Value = 3666110112L; Expected = 3666110112 }
            @{ Value = [uint32]5; Expected = 5 }
        ) {
            $id = ConvertTo-FpsNativeId $Value
            $id | Should -BeOfType ([uint32])
            $id | Should -Be $Expected
        }
        It 'refuses <Value>' -ForEach @(
            @{ Value = 'DA8466A0' }
            @{ Value = '0x1DA8466A0' }
            @{ Value = '0xZZ' }
            @{ Value = '' }
            @{ Value = 4294967296L }
            @{ Value = -1L }
            @{ Value = 1.5 }
            @{ Value = $null }
        ) {
            { ConvertTo-FpsNativeId $Value } | Should -Throw 'bad-argument: *'
        }
    }

    Context 'arguments' {
        It 'gives each argument the type the signature names' {
            $s = New-FpsNativeSignature -Return 'int32' -Parameters 'intptr', 'uint32', 'int32', 'int64', 'uint64', 'intptr', 'intptr'
            $pointer = New-Object IntPtr 99
            $typed = ConvertTo-FpsNativeArguments -Signature $s -Arguments @($null, 0x80000001, '12', 5, 6, 7, $pointer)
            $typed.Count | Should -Be 7
            $typed[0] | Should -Be ([IntPtr]::Zero)
            $typed[1] | Should -BeOfType ([uint32])
            $typed[1] | Should -Be 2147483649
            $typed[2] | Should -BeOfType ([int])
            $typed[2] | Should -Be 12
            $typed[3] | Should -BeOfType ([long])
            $typed[4] | Should -BeOfType ([uint64])
            $typed[5] | Should -BeOfType ([IntPtr])
            $typed[5].ToInt64() | Should -Be 7
            $typed[6] | Should -Be $pointer
        }
        It 'answers an empty array for no parameters' {
            $typed = ConvertTo-FpsNativeArguments -Signature (New-FpsNativeSignature -Return 'void') -Arguments @()
            , $typed | Should -BeOfType ([object[]])
            $typed.Count | Should -Be 0
        }
        It 'refuses <Name>' -ForEach @(
            @{ Name = 'too few arguments'; Parameters = @('int32', 'int32'); Arguments = @(1) }
            @{ Name = 'too many arguments'; Parameters = @('int32'); Arguments = @(1, 2) }
            @{ Name = 'text for a number'; Parameters = @('int32'); Arguments = @('one') }
            @{ Name = 'null for a number'; Parameters = @('int64'); Arguments = @($null) }
            @{ Name = 'a negative for uint64'; Parameters = @('uint64'); Arguments = @(-1) }
            @{ Name = 'a wide value for uint32'; Parameters = @('uint32'); Arguments = @(4294967296L) }
        ) {
            $s = New-FpsNativeSignature -Return 'int32' -Parameters $Parameters
            { ConvertTo-FpsNativeArguments -Signature $s -Arguments $Arguments } | Should -Throw 'bad-argument: *'
        }
    }

    Context 'names' {
        It 'accepts <Library> and <Export>' -ForEach @(
            @{ Library = 'kernel32.dll'; Export = 'GetTickCount64' }
            @{ Library = 'nvapi64.dll'; Export = 'nvapi_QueryInterface' }
            @{ Library = 'api-ms-win-core-synch-l1-2-0.dll'; Export = '_x' }
        ) {
            { Test-FpsNativeName -Library $Library -Export $Export } | Should -Not -Throw
        }
        It 'refuses <Library> and <Export>' -ForEach @(
            @{ Library = 'sub\evil.dll'; Export = 'Run' }
            @{ Library = '../evil.dll'; Export = 'Run' }
            @{ Library = 'evil'; Export = 'Run' }
            @{ Library = 'evil.exe'; Export = 'Run' }
            @{ Library = ''; Export = 'Run' }
            @{ Library = 'user32.dll'; Export = '' }
            @{ Library = 'user32.dll'; Export = '#12' }
            @{ Library = 'user32.dll'; Export = 'Get Metrics' }
        ) {
            { Test-FpsNativeName -Library $Library -Export $Export } | Should -Throw 'bad-argument: *'
        }
    }

    Context 'error mapping' {
        It 'maps <Message> to <Expected>' -ForEach @(
            @{ Message = 'library-absent: nvapi64.dll is not in System32 on this machine.'; Expected = 'library-absent' }
            @{ Message = 'export-absent: user32.dll has no export named Nope.'; Expected = 'export-absent' }
            @{ Message = 'bootstrap-absent: x'; Expected = 'bootstrap-absent' }
            @{ Message = 'bad-signature: x'; Expected = 'bad-signature' }
            @{ Message = 'bad-argument: x'; Expected = 'bad-argument' }
            @{ Message = 'Exception calling "Invoke" with "2" argument(s): "boom"'; Expected = 'call-failed' }
            @{ Message = 'Library-Absent: wrong case is not a reason'; Expected = 'call-failed' }
            @{ Message = 'something-else: x'; Expected = 'call-failed' }
            @{ Message = ''; Expected = 'call-failed' }
        ) {
            $record = $null
            try { throw $Message } catch { $record = $_ }
            if ($Message.Length -eq 0) { $record = $null }
            ConvertTo-FpsNativeFailure $record | Should -BeExactly $Expected
        }
        It 'answers only words of the reason list' {
            $script:FpsNativeReasons | Should -Contain (ConvertTo-FpsNativeFailure 'no colon here')
        }
    }

    Context 'host' {
        It 'reads <Expected> from Windows=<Windows> pointer=<PointerSize> mode=<LanguageMode>' -ForEach @(
            @{ Windows = $true; PointerSize = 8; LanguageMode = 'FullLanguage'; Expected = $null }
            @{ Windows = $false; PointerSize = 8; LanguageMode = 'FullLanguage'; Expected = 'not-windows' }
            @{ Windows = $true; PointerSize = 4; LanguageMode = 'FullLanguage'; Expected = 'not-64-bit' }
            @{ Windows = $true; PointerSize = 8; LanguageMode = 'ConstrainedLanguage'; Expected = 'language-mode' }
        ) {
            $facts = [pscustomobject]@{ Windows = $Windows; PointerSize = $PointerSize; LanguageMode = $LanguageMode }
            Get-FpsNativeHostReason $facts | Should -BeExactly $Expected
        }
        It 'answers not-windows here instead of throwing' -Skip:$script:onWindows {
            $r = Invoke-FpsNative -Library 'kernel32.dll' -Export 'GetTickCount64' -Return 'uint64'
            $r.Available | Should -BeFalse
            $r.Reason | Should -BeExactly 'not-windows'
            $r.Value | Should -BeNullOrEmpty
        }
    }

    Context 'Invoke-FpsNative flow' {
        BeforeEach {
            Mock Get-FpsNativeHostFacts { $script:windowsFacts }
            Mock Get-FpsNativeExport { New-Object IntPtr 4096 }
            Mock Invoke-FpsNativePointer { 42 }
        }
        It 'answers the value of the call' {
            $r = Invoke-FpsNative -Library 'user32.dll' -Export 'GetSystemMetrics' -Return 'int32' -Parameters 'int32' -Arguments 0
            $r.Available | Should -BeTrue
            $r.Reason | Should -BeNullOrEmpty
            $r.Value | Should -Be 42
            Should -Invoke Get-FpsNativeExport -Times 1 -Exactly -ParameterFilter { $Library -ceq 'user32.dll' -and $Export -ceq 'GetSystemMetrics' }
            Should -Invoke Invoke-FpsNativePointer -Times 1 -Exactly -ParameterFilter { $Pointer.ToInt64() -eq 4096 -and $Signature.Key -ceq 'int32(int32)' -and $Arguments[0] -is [int] }
        }
        It 'answers <Reason> when the resolver says so' -ForEach @(
            @{ Reason = 'library-absent' }
            @{ Reason = 'export-absent' }
            @{ Reason = 'bootstrap-absent' }
        ) {
            $script:thrown = "${Reason}: detail"
            Mock Get-FpsNativeExport { throw $script:thrown }
            $r = Invoke-FpsNative -Library 'nvapi64.dll' -Export 'nvapi_QueryInterface' -Return 'intptr' -Parameters 'uint32' -Arguments 1
            $r.Available | Should -BeFalse
            $r.Reason | Should -BeExactly $Reason
            Should -Invoke Invoke-FpsNativePointer -Times 0 -Exactly
        }
        It 'answers call-failed when the call itself throws' {
            Mock Invoke-FpsNativePointer { throw (New-Object InvalidOperationException 'boom') }
            $r = Invoke-FpsNative -Library 'user32.dll' -Export 'GetSystemMetrics' -Parameters 'int32' -Arguments 0
            $r.Available | Should -BeFalse
            $r.Reason | Should -BeExactly 'call-failed'
        }
        It 'answers <Reason> for <Name> and resolves nothing' -ForEach @(
            @{ Name = 'a library path'; Reason = 'bad-argument'; Library = 'C:\Windows\x.dll'; Parameters = @(); Arguments = @() }
            @{ Name = 'an unknown type'; Reason = 'bad-signature'; Library = 'user32.dll'; Parameters = @('float'); Arguments = @(1) }
            @{ Name = 'a missing argument'; Reason = 'bad-argument'; Library = 'user32.dll'; Parameters = @('int32'); Arguments = @() }
        ) {
            $r = Invoke-FpsNative -Library $Library -Export 'GetSystemMetrics' -Parameters $Parameters -Arguments $Arguments
            $r.Available | Should -BeFalse
            $r.Reason | Should -BeExactly $Reason
            Should -Invoke Get-FpsNativeExport -Times 0 -Exactly
        }
        It 'answers the host reason before anything else' {
            Mock Get-FpsNativeHostFacts { [pscustomobject]@{ Windows = $true; PointerSize = 8; LanguageMode = 'ConstrainedLanguage' } }
            $r = Invoke-FpsNative -Library 'user32.dll' -Export 'GetSystemMetrics' -Parameters 'int32' -Arguments 0
            $r.Reason | Should -BeExactly 'language-mode'
            Should -Invoke Get-FpsNativeExport -Times 0 -Exactly
        }
        It 'answers a void call with no value' {
            Mock Invoke-FpsNativePointer { }
            $r = Invoke-FpsNative -Library 'kernel32.dll' -Export 'SetLastError' -Return 'void' -Parameters 'uint32' -Arguments 0
            $r.Available | Should -BeTrue
            $r.Value | Should -BeNullOrEmpty
        }
    }

    Context 'Invoke-FpsNvapi' {
        BeforeEach {
            Mock Get-FpsNativeHostFacts { $script:windowsFacts }
            Mock Get-FpsNativeExport { New-Object IntPtr 4096 }
            # The first call is nvapi_QueryInterface, the second the function it named.
            Mock Invoke-FpsNativePointer { New-Object IntPtr 8192 } -ParameterFilter { $Pointer.ToInt64() -eq 4096 }
            Mock Invoke-FpsNativePointer { 0 } -ParameterFilter { $Pointer.ToInt64() -eq 8192 }
        }
        It 'asks nvapi64.dll for the id as uint32 and calls the address it gets' {
            $r = Invoke-FpsNvapi -Id 0xDA8466A0 -Return 'int32' -Parameters 'intptr', 'intptr' -Arguments @($null, $null)
            $r.Available | Should -BeTrue
            $r.Value | Should -Be 0
            Should -Invoke Get-FpsNativeExport -Times 1 -Exactly -ParameterFilter { $Library -ceq 'nvapi64.dll' -and $Export -ceq 'nvapi_QueryInterface' }
            Should -Invoke Invoke-FpsNativePointer -Times 1 -Exactly -ParameterFilter {
                $Pointer.ToInt64() -eq 4096 -and $Signature.Key -ceq 'intptr(uint32)' -and $Arguments[0] -is [uint32] -and $Arguments[0] -eq 3666110112
            }
            Should -Invoke Invoke-FpsNativePointer -Times 1 -Exactly -ParameterFilter { $Pointer.ToInt64() -eq 8192 -and $Signature.Key -ceq 'int32(intptr,intptr)' }
        }
        It 'answers interface-absent when the driver has no function with that id' {
            Mock Invoke-FpsNativePointer { [IntPtr]::Zero } -ParameterFilter { $Pointer.ToInt64() -eq 4096 }
            $r = Invoke-FpsNvapi -Id '0x0150E828'
            $r.Available | Should -BeFalse
            $r.Reason | Should -BeExactly 'interface-absent'
        }
        It 'answers library-absent with no NVIDIA driver' {
            Mock Get-FpsNativeExport { throw 'library-absent: nvapi64.dll is not in System32 on this machine.' }
            $r = Invoke-FpsNvapi -Id 0x0150E828
            $r.Available | Should -BeFalse
            $r.Reason | Should -BeExactly 'library-absent'
            Should -Invoke Invoke-FpsNativePointer -Times 0 -Exactly
        }
        It 'answers bad-argument for an id that is not 32 bits and loads nothing' {
            $r = Invoke-FpsNvapi -Id 'NvAPI_Initialize'
            $r.Reason | Should -BeExactly 'bad-argument'
            Should -Invoke Get-FpsNativeExport -Times 0 -Exactly
        }
        It 'answers call-failed when the function throws' {
            Mock Invoke-FpsNativePointer { throw 'boom' } -ParameterFilter { $Pointer.ToInt64() -eq 8192 }
            (Invoke-FpsNvapi -Id 1).Reason | Should -BeExactly 'call-failed'
        }
    }
}

Describe 'Native invoker: the emitted call outside Windows' {
    BeforeAll {
        . (Join-Path $PSScriptRoot '../Native.ps1')
        # The C library stands in for a system DLL; it is opened by the test, not by the module.
        $script:libc = [IntPtr]::Zero
        $script:libcReason = 'this is Windows: the NeedsWindows tests cover the call'
        if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) {
            $script:libcReason = 'this runtime has no NativeLibrary type or no C library to open'
            if ('Runtime.InteropServices.NativeLibrary' -as [type]) {
                foreach ($name in 'libc.so.6', 'libc.dylib', 'libc') {
                    $handle = [IntPtr]::Zero
                    if ([Runtime.InteropServices.NativeLibrary]::TryLoad($name, [ref]$handle)) { $script:libc = $handle; break }
                }
            }
        }
    }
    It 'calls abs through the emitted method' {
        if ($script:libc -eq [IntPtr]::Zero) { Set-ItResult -Skipped -Because $script:libcReason; return }
        $pointer = [Runtime.InteropServices.NativeLibrary]::GetExport($script:libc, 'abs')
        $signature = New-FpsNativeSignature -Return 'int32' -Parameters 'int32'
        $typed = ConvertTo-FpsNativeArguments -Signature $signature -Arguments @(-5)
        Invoke-FpsNativePointer -Pointer $pointer -Signature $signature -Arguments $typed | Should -Be 5
        Invoke-FpsNativePointer -Pointer $pointer -Signature $signature -Arguments @(-7) | Should -Be 7
    }
    It 'calls an export with no parameters and one with a pointer' {
        if ($script:libc -eq [IntPtr]::Zero) { Set-ItResult -Skipped -Because $script:libcReason; return }
        $getpid = [Runtime.InteropServices.NativeLibrary]::GetExport($script:libc, 'getpid')
        Invoke-FpsNativePointer -Pointer $getpid -Signature (New-FpsNativeSignature -Return 'int32') | Should -Be $PID

        $strlen = [Runtime.InteropServices.NativeLibrary]::GetExport($script:libc, 'strlen')
        $text = [Runtime.InteropServices.Marshal]::StringToHGlobalAnsi('fpstune')
        try {
            $signature = New-FpsNativeSignature -Return 'uint64' -Parameters 'intptr'
            Invoke-FpsNativePointer -Pointer $strlen -Signature $signature -Arguments @($text) | Should -Be 7
        }
        finally { [Runtime.InteropServices.Marshal]::FreeHGlobal($text) }
    }
}

Describe 'Native invoker: real calls' -Tag 'NeedsWindows' -Skip:(-not $script:onWindows) {
    BeforeAll {
        . (Join-Path $PSScriptRoot '../Native.ps1')
        function New-Buffer([int]$Bytes) {
            $p = [Runtime.InteropServices.Marshal]::AllocHGlobal($Bytes)
            for ($i = 0; $i -lt $Bytes; $i++) { [Runtime.InteropServices.Marshal]::WriteByte($p, $i, 0) }
            $p
        }
    }
    It 'reads this process id from kernel32' {
        $r = Invoke-FpsNative -Library 'kernel32.dll' -Export 'GetCurrentProcessId' -Return 'uint32'
        $r.Reason | Should -BeNullOrEmpty
        $r.Available | Should -BeTrue
        $r.Value | Should -Be $PID
    }
    It 'reads a rising tick count from kernel32 twice (the cached export)' {
        $first = Invoke-FpsNative -Library 'kernel32.dll' -Export 'GetTickCount64' -Return 'uint64'
        $second = Invoke-FpsNative -Library 'kernel32.dll' -Export 'GetTickCount64' -Return 'uint64'
        $first.Available | Should -BeTrue
        $first.Value | Should -BeGreaterThan 0
        $second.Value | Should -BeGreaterOrEqual $first.Value
    }
    It 'reads a system metric from user32' {
        # SM_CMOUSEBUTTONS = 43: a count, zero or more, on every machine.
        $r = Invoke-FpsNative -Library 'user32.dll' -Export 'GetSystemMetrics' -Return 'int32' -Parameters 'int32' -Arguments 43
        $r.Reason | Should -BeNullOrEmpty
        $r.Available | Should -BeTrue
        $r.Value | Should -BeGreaterOrEqual 0
    }
    It 'passes a pointer: lstrlenW counts a string' {
        $text = [Runtime.InteropServices.Marshal]::StringToHGlobalUni('fpstune')
        try {
            $r = Invoke-FpsNative -Library 'kernel32.dll' -Export 'lstrlenW' -Return 'int32' -Parameters 'intptr' -Arguments @($text)
            $r.Value | Should -Be 7
        }
        finally { [Runtime.InteropServices.Marshal]::FreeHGlobal($text) }
    }
    It 'answers library-absent for a library that does not exist' {
        $r = Invoke-FpsNative -Library 'fpstune-absent-library.dll' -Export 'Run'
        $r.Available | Should -BeFalse
        $r.Reason | Should -BeExactly 'library-absent'
    }
    It 'answers export-absent for an export that does not exist' {
        $r = Invoke-FpsNative -Library 'kernel32.dll' -Export 'FpstuneAbsentExport'
        $r.Available | Should -BeFalse
        $r.Reason | Should -BeExactly 'export-absent'
    }
    It 'nvapi: QueryInterface names the address of NvAPI_Initialize' {
        $r = Invoke-FpsNative -Library 'nvapi64.dll' -Export 'nvapi_QueryInterface' -Return 'intptr' -Parameters 'uint32' -Arguments 0x0150E828
        if ($r.Reason -ceq 'library-absent') { Set-ItResult -Skipped -Because 'no NVIDIA driver on this machine (nvapi64.dll is absent)'; return }
        $r.Available | Should -BeTrue
        $r.Value | Should -Not -Be ([IntPtr]::Zero)
        (Invoke-FpsNvapi -Id 0x00000001).Reason | Should -BeExactly 'interface-absent'
    }
    It 'DisplayConfig: user32 counts the active display paths' {
        $paths = New-Buffer 4
        $modes = New-Buffer 4
        try {
            # QDC_ONLY_ACTIVE_PATHS = 2.
            $r = Invoke-FpsNative -Library 'user32.dll' -Export 'GetDisplayConfigBufferSizes' -Return 'int32' -Parameters 'uint32', 'intptr', 'intptr' -Arguments @(2, $paths, $modes)
            $r.Available | Should -BeTrue
            $count = [Runtime.InteropServices.Marshal]::ReadInt32($paths)
            if ($r.Value -ne 0 -or $count -eq 0) { Set-ItResult -Skipped -Because "no active display on this machine (result $($r.Value), $count paths)"; return }
            $count | Should -BeGreaterThan 0
        }
        finally {
            [Runtime.InteropServices.Marshal]::FreeHGlobal($paths)
            [Runtime.InteropServices.Marshal]::FreeHGlobal($modes)
        }
    }
    It 'wlanapi: opens and closes a client handle' {
        $version = New-Buffer 4
        $handle = New-Buffer 8
        try {
            $r = Invoke-FpsNative -Library 'wlanapi.dll' -Export 'WlanOpenHandle' -Return 'uint32' -Parameters 'uint32', 'intptr', 'intptr', 'intptr' -Arguments @(2, $null, $version, $handle)
            if ($r.Reason -ceq 'library-absent') { Set-ItResult -Skipped -Because 'wlanapi.dll is absent on this machine (no Wireless LAN feature)'; return }
            $r.Available | Should -BeTrue
            if ($r.Value -ne 0) { Set-ItResult -Skipped -Because "the WLAN service is not running on this machine (result $($r.Value))"; return }
            $client = [Runtime.InteropServices.Marshal]::ReadIntPtr($handle)
            $closed = Invoke-FpsNative -Library 'wlanapi.dll' -Export 'WlanCloseHandle' -Return 'uint32' -Parameters 'intptr', 'intptr' -Arguments @($client, $null)
            $closed.Value | Should -Be 0
        }
        finally {
            [Runtime.InteropServices.Marshal]::FreeHGlobal($version)
            [Runtime.InteropServices.Marshal]::FreeHGlobal($handle)
        }
    }
}
