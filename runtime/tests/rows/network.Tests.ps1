# Rows of tweaks/network. ASCII only. The helper and its use: RowTest.ps1.
BeforeAll {
    . (Join-Path $PSScriptRoot 'RowTest.ps1')

    function script:New-TeredoPc([string]$Type) {
        New-FpsTestPc -State @{ Type = $Type } -Commands @{
            'Get-NetTeredoConfiguration' = { [pscustomobject]@{ Type = $FpsPc.State.Type } }
            'Set-NetTeredoConfiguration' = { param($Type) $FpsPc.State.Type = $Type }
        }
    }
}

Describe 'network:teredo (guard)' {
    It 'turns a disabled Teredo back to the Windows default' {
        $r = Test-FpsRow 'network:teredo' (New-TeredoPc 'Disabled')
        $r.Before | Should -Be 'will-fix'
        $r.Writes | Should -Be @('call Set-NetTeredoConfiguration -Type Default')
        $r.After | Should -Be 'already-right'
        $r.Reverted | Should -Be 'skipped'
    }

    It 'leaves <Type> alone' -ForEach @(@{ Type = 'Default' }, @{ Type = 'Client' }) {
        $r = Test-FpsRow 'network:teredo' (New-TeredoPc $Type)
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
    }

    It 'does not apply where Teredo has no configuration' {
        $pc = New-FpsTestPc -Commands @{ 'Get-NetTeredoConfiguration' = { }; 'Set-NetTeredoConfiguration' = { } }
        (Test-FpsRow 'network:teredo' $pc).Before | Should -Be 'not-applicable'
    }
}
