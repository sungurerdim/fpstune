# Rows of tweaks/input. ASCII only. The helper and its use: RowTest.ps1.
BeforeAll {
    . (Join-Path $PSScriptRoot 'RowTest.ps1')
    $script:mouse = 'HKCU:\Control Panel\Mouse'
}

Describe 'input:mouse_acceleration (three values, one concept)' {
    It 'writes the three values, tells Windows, and puts the defaults back' {
        $pc = New-FpsTestPc -Registry @{ $script:mouse = @{ MouseSpeed = '1'; MouseThreshold1 = '6'; MouseThreshold2 = '10' } }
        $r = Test-FpsRow 'input:mouse_acceleration' $pc
        $r.Before | Should -Be 'will-fix'
        $r.Current | Should -Be '1,6,10'
        $r.Writes | Should -Be @(
            "set $($script:mouse) MouseSpeed=0 (String)", "set $($script:mouse) MouseThreshold1=0 (String)", "set $($script:mouse) MouseThreshold2=0 (String)",
            'tool rundll32.exe user32.dll,UpdatePerUserSystemParameters')
        $r.After | Should -Be 'already-right'
        $r.RevertWrites | Should -Be @(
            "set $($script:mouse) MouseSpeed=1 (String)", "set $($script:mouse) MouseThreshold1=6 (String)", "set $($script:mouse) MouseThreshold2=10 (String)",
            'tool rundll32.exe user32.dll,UpdatePerUserSystemParameters')
        $r.Final | Should -Be 'will-fix'
    }

    It 'is already right at 0,0,0' {
        $pc = New-FpsTestPc -Registry @{ $script:mouse = @{ MouseSpeed = '0'; MouseThreshold1 = '0'; MouseThreshold2 = '0' } }
        (Test-FpsRow 'input:mouse_acceleration' $pc).Before | Should -Be 'already-right'
    }

    It 'builds no text with the format operator, which follows the Windows language' {
        foreach ($file in Get-ChildItem -LiteralPath (Join-Path $script:FpsRowRepo 'tweaks/input') -Filter '*.json') {
            (Get-Content -LiteralPath $file.FullName -Raw) | Should -Not -Match "['\)] -f "
        }
    }

    It 'is left to its user when another account approved the elevation' {
        $pc = New-FpsTestPc -Registry @{ $script:mouse = @{ MouseSpeed = '1'; MouseThreshold1 = '6'; MouseThreshold2 = '10' } }
        $r = Test-FpsRow 'input:mouse_acceleration' $pc -OtherUser
        $r.Before | Should -Be 'not-applicable'
        $r.Reason | Should -Be 'other-user'
        $pc.Log.Count | Should -Be 0
    }
}
