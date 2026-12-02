# Rows of tweaks/memory. ASCII only. The helper and its use: RowTest.ps1.
BeforeAll {
    . (Join-Path $PSScriptRoot 'RowTest.ps1')

    function script:New-PagefilePc([bool]$Managed) {
        New-FpsTestPc -State @{ Managed = $Managed } -Commands @{
            'Get-CimInstance' = { param($ClassName) if ($ClassName -cne 'Win32_ComputerSystem') { throw "Unexpected class $ClassName." }; [pscustomobject]@{ AutomaticManagedPagefile = $FpsPc.State.Managed } }
            'Set-CimInstance' = { param($InputObject, $Property) $FpsPc.State.Managed = [bool]$Property['AutomaticManagedPagefile'] }
        }
    }
}

Describe 'memory:pagefile_system_managed (guard)' {
    It 'hands a fixed page file back to Windows' {
        $r = Test-FpsRow 'memory:pagefile_system_managed' (New-PagefilePc $false)
        $r.Before | Should -Be 'will-fix'
        $r.Writes | Should -Be @('call Set-CimInstance -InputObject <object> -Property @{AutomaticManagedPagefile=True}')
        $r.After | Should -Be 'already-right'
        $r.Reverted | Should -Be 'skipped'
    }

    It 'leaves a system-managed page file alone' {
        $r = Test-FpsRow 'memory:pagefile_system_managed' (New-PagefilePc $true)
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
    }
}
