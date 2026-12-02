# Rows of tweaks/audio. ASCII only. The helper and its use: RowTest.ps1.
BeforeAll {
    . (Join-Path $PSScriptRoot 'RowTest.ps1')
    $script:audio = 'HKCU:\Software\Microsoft\Multimedia\Audio'
}

Describe 'audio:communications_ducking (per user)' {
    It 'sets "do nothing" where Windows holds its default, and removes the value again' {
        $r = Test-FpsRow 'audio:communications_ducking' (New-FpsTestPc -Registry @{ $script:audio = @{} })
        $r.Before | Should -Be 'will-fix'
        $r.Current | Should -Be '1'
        $r.Writes | Should -Be @("set $($script:audio) UserDuckingPreference=3 (DWord)")
        $r.After | Should -Be 'already-right'
        $r.RevertWrites | Should -Be @("remove $($script:audio) UserDuckingPreference")
        $r.Final | Should -Be 'will-fix'
    }

    It 'creates the key for a user who never opened the sound settings' {
        $r = Test-FpsRow 'audio:communications_ducking' (New-FpsTestPc -Registry @{ 'HKCU:\Software\Microsoft\Multimedia' = @{} })
        $r.Writes | Should -Be @("new-key $($script:audio)", "set $($script:audio) UserDuckingPreference=3 (DWord)")
    }

    It 'corrects every other choice (value <Value>)' -ForEach @(@{ Value = 0 }, @{ Value = 1 }, @{ Value = 2 }) {
        $r = Test-FpsRow 'audio:communications_ducking' (New-FpsTestPc -Registry @{ $script:audio = @{ UserDuckingPreference = $Value } })
        $r.Before | Should -Be 'will-fix'
        $r.After | Should -Be 'already-right'
    }

    It 'leaves a user who chose "do nothing" alone' {
        $r = Test-FpsRow 'audio:communications_ducking' (New-FpsTestPc -Registry @{ $script:audio = @{ UserDuckingPreference = 3 } })
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
    }

    It 'is left to its user when another account approved the elevation' {
        $pc = New-FpsTestPc -Registry @{ $script:audio = @{ UserDuckingPreference = 1 } }
        $r = Test-FpsRow 'audio:communications_ducking' $pc -OtherUser
        $r.Before | Should -Be 'not-applicable'
        $r.Reason | Should -Be 'other-user'
        $pc.Log.Count | Should -Be 0
    }
}
