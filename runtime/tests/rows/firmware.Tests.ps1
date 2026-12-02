# Rows of tweaks/firmware. ASCII only. The helper and its use: RowTest.ps1.
BeforeAll { . (Join-Path $PSScriptRoot 'RowTest.ps1') }

Describe 'firmware:xmp_expo (manual)' {
    It 'is listed as a manual step and runs nothing' {
        $pc = New-FpsTestPc
        $r = Test-FpsRow 'firmware:xmp_expo' $pc
        $r.Before | Should -Be 'manual'
        $r.Applied | Should -BeNullOrEmpty
        $pc.Log.Count | Should -Be 0
    }
}
