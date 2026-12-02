# Rows of tweaks/background. ASCII only. The helper and its use: RowTest.ps1.
BeforeAll { . (Join-Path $PSScriptRoot 'RowTest.ps1') }

Describe 'background:<Name>' -ForEach @(
    @{ Name = 'edge_background_mode'; Policy = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge'; App = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\msedge.exe' }
    @{ Name = 'chrome_background_mode'; Policy = 'HKLM:\SOFTWARE\Policies\Google\Chrome'; App = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\chrome.exe' }
) {
    It 'writes the policy and removes it again' {
        $r = Test-FpsRow "background:$Name" (New-FpsTestPc -Registry @{ $App = @{} })
        $r.Before | Should -Be 'will-fix'
        $r.Writes | Should -Be @("new-key $Policy", "set $Policy BackgroundModeEnabled=0 (DWord)")
        $r.After | Should -Be 'already-right'
        $r.RevertWrites | Should -Be @("remove $Policy BackgroundModeEnabled")
        $r.Final | Should -Be 'will-fix'
    }

    It 'keeps the other values of a policy key that exists' {
        $pc = New-FpsTestPc -Registry @{ $App = @{}; $Policy = @{ BackgroundModeEnabled = 1; Other = 7 } }
        $r = Test-FpsRow "background:$Name" $pc
        $r.Writes | Should -Be @("set $Policy BackgroundModeEnabled=0 (DWord)")
        Get-FpsTestValue $pc $Policy 'Other' | Should -Be 7
    }

    It 'is already right when the policy says 0' {
        $r = Test-FpsRow "background:$Name" (New-FpsTestPc -Registry @{ $App = @{}; $Policy = @{ BackgroundModeEnabled = 0 } })
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
    }

    It 'does not apply when the browser is not installed' {
        (Test-FpsRow "background:$Name" (New-FpsTestPc)).Before | Should -Be 'not-applicable'
    }
}

Describe 'background:chrome_background_mode' {
    It 'finds a per-user install of Chrome' {
        $pc = New-FpsTestPc -Registry @{ 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\chrome.exe' = @{} }
        (Test-FpsRow 'background:chrome_background_mode' $pc).Before | Should -Be 'will-fix'
    }
}
