# The row test helper itself (unit G4 of #128). ASCII only.
BeforeAll {
    . (Join-Path $PSScriptRoot 'RowTest.ps1')
    $script:fixtures = Join-Path (Split-Path -Parent $PSScriptRoot) 'fixtures/rows'
}

Describe 'Row test helper: the registry table' {
    BeforeEach {
        $FpsPc = New-FpsTestPc -Registry @{ 'HKLM:\SOFTWARE\One' = @{ A = 1; B = 'x' }; 'HKLM:\SOFTWARE\Two\Deep' = @{} }
        . $script:FpsRowFakes
    }

    It 'reads one key under every spelling of its path' -ForEach @(
        @{ Path = 'HKLM:\SOFTWARE\One' }, @{ Path = 'hklm:\software\one\' }, @{ Path = 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\One' }
    ) {
        (Get-ItemProperty -Path $Path).A | Should -Be 1
        (Get-ItemProperty -LiteralPath $Path -Name B).B | Should -Be 'x'
        Get-ItemPropertyValue -Path $Path -Name A | Should -Be 1
    }

    It 'knows a parent key and a missing key' {
        Test-Path -LiteralPath 'HKLM:\SOFTWARE\Two' | Should -BeTrue
        Test-Path -LiteralPath 'HKLM:\SOFTWARE\Three' | Should -BeFalse
        @(Get-ChildItem -Path 'HKLM:\SOFTWARE' | ForEach-Object { $_.PSChildName }) | Should -Be @('One', 'Two')
        @(Get-ItemProperty -Path 'HKLM:\SOFTWARE\*' | ForEach-Object { $_.PSChildName }) | Should -Be @('One')
    }

    It 'fails like Windows on what is missing, and stays silent when the row asks for that' {
        { Get-ItemProperty -Path 'HKLM:\SOFTWARE\Three' } | Should -Throw
        { Get-ItemProperty -Path 'HKLM:\SOFTWARE\One' -Name C } | Should -Throw
        { Set-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Three' -Name A -Value 1 -Type DWord } | Should -Throw
        { Remove-ItemProperty -Path 'HKLM:\SOFTWARE\One' -Name C } | Should -Throw
        Get-ItemProperty -Path 'HKLM:\SOFTWARE\Three' -ErrorAction SilentlyContinue | Should -BeNullOrEmpty
        Remove-ItemProperty -Path 'HKLM:\SOFTWARE\One' -Name C -ErrorAction SilentlyContinue
        $FpsPc.Log.Count | Should -Be 0
    }

    It 'logs every write with key, name, value and type' {
        Set-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\One' -Name A -Value 2 -Type DWord
        New-ItemProperty -Path 'HKLM:\SOFTWARE\One' -Name C -Value 'a', 'b' -PropertyType MultiString | Out-Null
        Remove-ItemProperty -Path 'HKLM:\SOFTWARE\One' -Name B
        New-Item -Path 'HKLM:\SOFTWARE\Three' | Out-Null
        Remove-Item -LiteralPath 'HKLM:\SOFTWARE\Two' -Recurse
        $FpsPc.Log | Should -Be @(
            'set HKLM:\SOFTWARE\One A=2 (DWord)', 'set HKLM:\SOFTWARE\One C=a,b (MultiString)', 'remove HKLM:\SOFTWARE\One B',
            'new-key HKLM:\SOFTWARE\Three', 'remove-key HKLM:\SOFTWARE\Two')
        Test-Path -LiteralPath 'HKLM:\SOFTWARE\Two\Deep' | Should -BeFalse
    }

    It 'empties a key that exists on New-Item -Force, as Windows does' {
        New-Item -Path 'HKLM:\SOFTWARE\One' -Force | Out-Null
        Get-FpsTestValue $FpsPc 'HKLM:\SOFTWARE\One' 'A' | Should -BeNullOrEmpty
    }

    It 'refuses a file path outside the folders of the test' {
        { Get-ChildItem -LiteralPath $TestDrive } | Should -Throw '*not under a folder of this test*'
        { Remove-Item -LiteralPath (Join-Path $TestDrive 'x.txt') -Force } | Should -Throw '*not under a folder of this test*'
    }
}

Describe 'Row test helper: Test-FpsRow' {
    It 'stops on a cmdlet the test does not fake' {
        { Test-FpsRow 'network:teredo' (New-FpsTestPc) } | Should -Throw '*calls Get-NetTeredoConfiguration, which this test does not fake*'
    }

    It 'runs a file-list cleanup row inside a folder of the test and restores the environment' {
        $folder = Join-Path $TestDrive 'temp'
        New-Item -ItemType Directory -Path (Join-Path $folder 'sub') | Out-Null
        [IO.File]::WriteAllBytes((Join-Path $folder 'a.tmp'), (New-Object byte[] 1000))
        [IO.File]::WriteAllBytes((Join-Path (Join-Path $folder 'sub') 'b.tmp'), (New-Object byte[] 24))
        $pc = New-FpsTestPc -Env @{ FPSTUNE_ROWTEST_TEMP = $folder } -Folders @($folder)
        $r = Test-FpsRow 'cleanup:temp_files' $pc -Root $script:fixtures
        $r.Before | Should -Be 'cleanup'
        $r.Current | Should -Be '1024'
        $r.Applied | Should -Be 'fixed'
        @($r.Writes | Sort-Object) | Should -Be @("delete $(Join-Path $folder 'a.tmp')", "delete $(Join-Path (Join-Path $folder 'sub') 'b.tmp')")
        $r.After | Should -Be 'already-right'
        $r.Reverted | Should -BeNullOrEmpty
        @(Get-ChildItem -LiteralPath $folder -Recurse -File).Count | Should -Be 0
        $env:FPSTUNE_ROWTEST_TEMP | Should -BeNullOrEmpty
    }

    It 'makes a row that reaches outside the folders unreadable, with the reason' {
        $pc = New-FpsTestPc -Env @{ FPSTUNE_ROWTEST_TEMP = $TestDrive }
        $r = Test-FpsRow 'cleanup:temp_files' $pc -Root $script:fixtures
        $r.Before | Should -Be 'unreadable'
        $r.Error | Should -BeLike '*not under a folder of this test*'
    }

    It 'runs a tool cleanup row: the tool is logged and the size is the free-space gain' {
        $pc = New-FpsTestPc -FreeBytes 1000 -Tools @{ 'dism.exe' = { $FpsPc.FreeBytes += 3221225472 } }
        $r = Test-FpsRow 'cleanup:component_store' $pc -Root $script:fixtures
        $r.Before | Should -Be 'cleanup'
        $r.Current | Should -Be '-1'
        $r.Writes | Should -Be @('tool dism.exe /Online /Cleanup-Image /StartComponentCleanup')
        $r.Message | Should -BeLike '*3*GB*'
    }

    It 'fails a row whose tool exits with an error, and skips one whose tool is absent' {
        $pc = New-FpsTestPc -Tools @{ 'dism.exe' = { $global:LASTEXITCODE = 5 } }
        $r = Test-FpsRow 'cleanup:component_store' $pc -Root $script:fixtures
        $r.Applied | Should -Be 'failed'
        $r.ApplyReason | Should -Be 'native-exit'
        (Test-FpsRow 'cleanup:component_store' (New-FpsTestPc) -Root $script:fixtures).Before | Should -Be 'not-applicable'
    }
}
