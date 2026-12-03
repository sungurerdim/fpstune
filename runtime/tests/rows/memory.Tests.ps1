# Rows of tweaks/memory. ASCII only. The helper and its use: RowTest.ps1.
BeforeAll {
    . (Join-Path $PSScriptRoot 'RowTest.ps1')

    # Files: how many page files are set by hand (Win32_PageFileSetting has one instance
    # each, and none while Windows manages the file or when it is turned off).
    function script:New-PagefilePc([bool]$Managed, [int]$Files = 0) {
        New-FpsTestPc -State @{ Managed = $Managed; Files = $Files } -Commands @{
            'Get-CimInstance' = {
                param($ClassName)
                if ($ClassName -ceq 'Win32_ComputerSystem') { return [pscustomobject]@{ AutomaticManagedPagefile = $FpsPc.State.Managed } }
                if ($ClassName -cne 'Win32_PageFileSetting') { throw "Unexpected class $ClassName." }
                for ($i = 0; $i -lt $FpsPc.State.Files; $i++) { [pscustomobject]@{ InitialSize = [uint32]65536; MaximumSize = [uint32]65536 } }
            }
            'Set-CimInstance' = { param($InputObject, $Property) $FpsPc.State.Managed = [bool]$Property['AutomaticManagedPagefile'] }
        }
    }
}

Describe 'memory:pagefile_system_managed (guard)' {
    It 'turns a disabled page file back on' {
        $r = Test-FpsRow 'memory:pagefile_system_managed' (New-PagefilePc $false)
        $r.Before | Should -Be 'will-fix'
        $r.Writes | Should -Be @('call Set-CimInstance -InputObject <object> -Property @{AutomaticManagedPagefile=True}')
        $r.After | Should -Be 'already-right'
        $r.Reverted | Should -Be 'skipped'
    }

    It 'leaves a page file sized by hand alone' {
        $r = Test-FpsRow 'memory:pagefile_system_managed' (New-PagefilePc $false 1)
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
    }

    It 'leaves a system-managed page file alone' {
        $r = Test-FpsRow 'memory:pagefile_system_managed' (New-PagefilePc $true)
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
    }
}

Describe 'memory:compression (guard, 16 GB or less)' {
    BeforeAll {
        # Compression: $true, $false, or $null on a build whose Get-MMAgent has no such property.
        function script:New-CompressionPc($Compression, [long]$Bytes) {
            New-FpsTestPc -State @{ Compression = $Compression; Bytes = $Bytes } -Commands @{
                'Get-MMAgent'     = { [pscustomobject]@{ MemoryCompression = $FpsPc.State.Compression } }
                'Enable-MMAgent'  = { param($MemoryCompression) $FpsPc.State.Compression = [bool]$MemoryCompression }
                'Get-CimInstance' = { param($ClassName) if ($ClassName -cne 'Win32_ComputerSystem') { throw "Unexpected class $ClassName." }; [pscustomobject]@{ TotalPhysicalMemory = $FpsPc.State.Bytes } }
            }
        }
    }

    It 'turns compression back on at 16 GB' {
        $r = Test-FpsRow 'memory:compression' (New-CompressionPc $false 17091170304)
        $r.Before | Should -Be 'will-fix'
        $r.Writes | Should -Be @('call Enable-MMAgent -MemoryCompression True')
        $r.After | Should -Be 'already-right'
        $r.Reverted | Should -Be 'skipped'
    }

    It 'leaves compression that is on alone' {
        $r = Test-FpsRow 'memory:compression' (New-CompressionPc $true 8455716864)
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
    }

    It 'is not applicable above 16 GB' {
        (Test-FpsRow 'memory:compression' (New-CompressionPc $false 34271629312)).Before | Should -Be 'not-applicable'
    }

    It 'is not applicable where Windows reports no compression state' {
        (Test-FpsRow 'memory:compression' (New-CompressionPc $null 8455716864)).Before | Should -Be 'not-applicable'
    }
}
