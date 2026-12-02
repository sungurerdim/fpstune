# Rows of tweaks/conditions (#130 C1, C2). ASCII only.
# The helper and its use: RowTest.ps1.
#
# Every row here is manual and only informs: it is shown when the PC is in the
# state it names, hidden otherwise, and it never runs a command that writes.
BeforeAll {
    . (Join-Path $PSScriptRoot 'RowTest.ps1')

    # A PC whose one cmdlet answers $State.Answer, or throws when $State.Throws.
    function script:New-AnswerPc([string]$Cmdlet, $Answer, [switch]$Throws) {
        New-FpsTestPc -State @{ Answer = $Answer; Throws = [bool]$Throws } -Commands @{
            $Cmdlet = { if ($FpsPc.State.Throws) { throw 'Cmdlet not supported on this platform.' }; $FpsPc.State.Answer }
        }
    }

    # The helper logs every cmdlet that is not Get- or Test-; the one such
    # read here is Confirm-SecureBootUEFI, which only answers.
    function script:Assert-NoWrite($Pc) {
        @($Pc.Log | Where-Object { $_ -cne 'call Confirm-SecureBootUEFI' }).Count | Should -Be 0
    }

    function script:Assert-Shown($Row, $Pc) {
        $r = Test-FpsRow $Row $Pc
        $r.Before | Should -Be 'manual'
        $r.Applied | Should -BeNullOrEmpty
        Assert-NoWrite $Pc
    }

    function script:Assert-Hidden($Row, $Pc) {
        (Test-FpsRow $Row $Pc).Before | Should -Be 'not-applicable'
        Assert-NoWrite $Pc
    }

    # State.Volumes: @{ Letter; Protection (0 off, 1 on, 2 unknown); Method (0 none, 5 hardware, 6 XTS-AES 128) }.
    function script:New-VolumePc([hashtable[]]$Volumes, [switch]$NoFeature) {
        New-FpsTestPc -Env @{ SystemDrive = 'C:' } -State @{ Volumes = $Volumes; NoFeature = [bool]$NoFeature } -Commands @{
            'Get-CimInstance' = {
                param($Namespace, $ClassName)
                if ($ClassName -cne 'Win32_EncryptableVolume' -or $Namespace -cne 'root\CIMV2\Security\MicrosoftVolumeEncryption') { throw "Unexpected class $Namespace $ClassName" }
                if ($FpsPc.State.NoFeature) { return }
                $FpsPc.State.Volumes | ForEach-Object { [pscustomobject]@{ DriveLetter = $_.Letter; ProtectionStatus = [uint32]$_.Protection; EncryptionMethod = [uint32]$_.Method } }
            }
        }
    }
}

Describe 'conditions:secure_boot (manual, C1)' {
    It 'is shown when the PC starts in UEFI mode with Secure Boot off' {
        Assert-Shown 'conditions:secure_boot' (New-AnswerPc 'Confirm-SecureBootUEFI' $false)
    }
    It 'is hidden when Secure Boot is on' {
        Assert-Hidden 'conditions:secure_boot' (New-AnswerPc 'Confirm-SecureBootUEFI' $true)
    }
    It 'is hidden on a BIOS-mode PC, where the cmdlet is not supported' {
        Assert-Hidden 'conditions:secure_boot' (New-AnswerPc 'Confirm-SecureBootUEFI' $null -Throws)
    }
    It 'is hidden when the cmdlet answers nothing' {
        Assert-Hidden 'conditions:secure_boot' (New-AnswerPc 'Confirm-SecureBootUEFI' $null)
    }
}

Describe 'conditions:tpm (manual, C1)' {
    It 'is shown when <Case>' -ForEach @(
        @{ Case = 'no security chip is present'; Present = $false; Ready = $false }
        @{ Case = 'the security chip is present and not ready'; Present = $true; Ready = $false }
    ) {
        Assert-Shown 'conditions:tpm' (New-AnswerPc 'Get-Tpm' ([pscustomobject]@{ TpmPresent = $Present; TpmReady = $Ready }))
    }
    It 'is hidden when the security chip is present and ready' {
        Assert-Hidden 'conditions:tpm' (New-AnswerPc 'Get-Tpm' ([pscustomobject]@{ TpmPresent = $true; TpmReady = $true }))
    }
    It 'is hidden where the cmdlet cannot answer' {
        Assert-Hidden 'conditions:tpm' (New-AnswerPc 'Get-Tpm' $null -Throws)
        Assert-Hidden 'conditions:tpm' (New-AnswerPc 'Get-Tpm' $null)
    }
}

Describe 'conditions:drive_encryption (manual, C1)' {
    It 'is shown when the Windows drive is protected with software encryption (method <Method>)' -ForEach @(
        @{ Method = 3 }, @{ Method = 6 }, @{ Method = 7 }
    ) {
        Assert-Shown 'conditions:drive_encryption' (New-VolumePc @(@{ Letter = 'C:'; Protection = 1; Method = $Method }))
    }
    It 'is hidden when <Case>' -ForEach @(
        @{ Case = 'the drive is not encrypted'; Volumes = @(@{ Letter = 'C:'; Protection = 0; Method = 0 }) }
        @{ Case = 'the drive encrypts in its own hardware'; Volumes = @(@{ Letter = 'C:'; Protection = 1; Method = 5 }) }
        @{ Case = 'protection is suspended'; Volumes = @(@{ Letter = 'C:'; Protection = 0; Method = 6 }) }
        @{ Case = 'only another drive is encrypted'; Volumes = @(@{ Letter = 'C:'; Protection = 0; Method = 0 }, @{ Letter = 'D:'; Protection = 1; Method = 6 }) }
        @{ Case = 'Windows lists no volume'; Volumes = @() }
    ) {
        Assert-Hidden 'conditions:drive_encryption' (New-VolumePc $Volumes)
    }
    It 'is hidden where Windows has no drive encryption feature' {
        Assert-Hidden 'conditions:drive_encryption' (New-VolumePc @() -NoFeature)
    }
}

Describe 'conditions:controlled_folder_access (manual, C1)' {
    It 'is shown when Controlled folder access blocks' {
        Assert-Shown 'conditions:controlled_folder_access' (New-AnswerPc 'Get-MpPreference' ([pscustomobject]@{ EnableControlledFolderAccess = [byte]1 }))
    }
    It 'is hidden in mode <Mode> (off, audit or disk sectors only)' -ForEach @(@{ Mode = 0 }, @{ Mode = 2 }, @{ Mode = 3 }, @{ Mode = 4 }) {
        Assert-Hidden 'conditions:controlled_folder_access' (New-AnswerPc 'Get-MpPreference' ([pscustomobject]@{ EnableControlledFolderAccess = [byte]$Mode }))
    }
    It 'is hidden where another antivirus answers for Windows' {
        Assert-Hidden 'conditions:controlled_folder_access' (New-AnswerPc 'Get-MpPreference' $null -Throws)
    }
}

Describe 'conditions: every row informs and never turns protection off' {
    It '<Name> is manual, has steps in both languages and no command but applicable' -ForEach @(
        @{ Name = 'secure_boot' }, @{ Name = 'tpm' }, @{ Name = 'drive_encryption' }, @{ Name = 'controlled_folder_access' }
    ) {
        $row = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $script:FpsRowRepo "tweaks/conditions/$Name.json") | ConvertFrom-Json
        $row.kind | Should -Be 'manual'
        $row.steps.en.Count | Should -Be $row.steps.tr.Count
        foreach ($field in 'detect', 'apply', 'revert', 'target') { $row.PSObject.Properties[$field] | Should -BeNullOrEmpty }
        ($row.steps.en -join ' ') | Should -Not -Match '(?i)\b(turn|switch) (it |this |the \w+ )?off\b|\bdisable\b'
    }
}
