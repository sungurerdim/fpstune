# Rows of tweaks/privacy. ASCII only. The helper and its use: RowTest.ps1.
BeforeAll {
    . (Join-Path $PSScriptRoot 'RowTest.ps1')
    $script:policies = 'HKLM:\SOFTWARE\Policies\Microsoft'
    $script:edge = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\msedge.exe'

    # A PC of the given edition (the EditionID Windows writes: Core is Home),
    # plus the registry keys of the test.
    function script:New-EditionPc([string]$Edition, [hashtable]$Registry = @{}, [hashtable]$Commands = @{}, [hashtable]$State = @{}) {
        $all = @{ 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' = @{ EditionID = $Edition } }
        foreach ($key in $Registry.Keys) { $all[$key] = $Registry[$key] }
        New-FpsTestPc -Registry $all -Commands $Commands -State $State
    }
}

Describe 'privacy: one policy value each' {
    # Edition: one the row applies to. Other: one it does not.
    $rows = @(
        @{ Id = 'privacy:advertising_id'; Key = 'Windows\AdvertisingInfo'; Name = 'DisabledByGroupPolicy'; Value = 1; Wrong = 0; Edition = 'Professional'; Other = 'Core' }
        @{ Id = 'privacy:activity_history'; Key = 'Windows\System'; Name = 'EnableActivityFeed'; Value = 0; Wrong = 1; Edition = 'Professional'; Other = 'CoreSingleLanguage' }
        @{ Id = 'privacy:consumer_features'; Key = 'Windows\CloudContent'; Name = 'DisableWindowsConsumerFeatures'; Value = 1; Wrong = 0; Edition = 'Enterprise'; Other = 'Professional' }
        @{ Id = 'privacy:allow_telemetry'; Key = 'Windows\DataCollection'; Name = 'AllowTelemetry'; Value = 1; Wrong = 3; Edition = 'Professional'; Other = 'Core' }
        @{ Id = 'privacy:web_search_policy'; Key = 'Windows\Windows Search'; Name = 'ConnectedSearchUseWeb'; Value = 0; Wrong = 1; Edition = 'Education'; Other = 'Professional' }
    )

    It '<Id>: writes the policy value where none is set, and removes it again' -ForEach $rows {
        $k = "$($script:policies)\$Key"
        $r = Test-FpsRow $Id (New-EditionPc $Edition)
        $r.Before | Should -Be 'will-fix'
        $r.Writes | Should -Be @("new-key $k", "set $k $Name=$Value (DWord)")
        $r.After | Should -Be 'already-right'
        $r.RevertWrites | Should -Be @("remove $k $Name")
        $r.Final | Should -Be 'will-fix'
    }

    It '<Id>: corrects the opposite value without touching the key' -ForEach $rows {
        $k = "$($script:policies)\$Key"
        $r = Test-FpsRow $Id (New-EditionPc $Edition @{ $k = @{ $Name = $Wrong; Other = 7 } })
        $r.Before | Should -Be 'will-fix'
        $r.Writes | Should -Be @("set $k $Name=$Value (DWord)")
    }

    It '<Id>: leaves a PC that is already right alone' -ForEach $rows {
        $pc = New-EditionPc $Edition @{ "$($script:policies)\$Key" = @{ $Name = $Value } }
        $r = Test-FpsRow $Id $pc
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
    }

    It '<Id>: is not applicable on an edition that does not read the policy' -ForEach $rows {
        $pc = New-EditionPc $Other
        (Test-FpsRow $Id $pc).Before | Should -Be 'not-applicable'
        $pc.Log.Count | Should -Be 0
    }
}

Describe 'privacy:allow_telemetry' {
    It 'accepts the stricter level an Enterprise PC may hold' {
        $pc = New-EditionPc 'Enterprise' @{ "$($script:policies)\Windows\DataCollection" = @{ AllowTelemetry = 0 } }
        (Test-FpsRow 'privacy:allow_telemetry' $pc).Before | Should -Be 'already-right'
    }
}

Describe 'privacy:edge_telemetry' {
    BeforeAll { $script:edgePolicy = "$($script:policies)\Edge" }

    It 'limits Edge to required data and removes the policy again' {
        $pc = New-FpsTestPc -Registry @{ $script:edge = @{}; $script:edgePolicy = @{ DiagnosticData = 2 } }
        $r = Test-FpsRow 'privacy:edge_telemetry' $pc
        $r.Before | Should -Be 'will-fix'
        $r.Writes | Should -Be @("set $($script:edgePolicy) DiagnosticData=1 (DWord)")
        $r.After | Should -Be 'already-right'
        $r.RevertWrites | Should -Be @("remove $($script:edgePolicy) DiagnosticData")
        $r.Final | Should -Be 'will-fix'
    }

    It 'creates the policy key when Edge has none' {
        $r = Test-FpsRow 'privacy:edge_telemetry' (New-FpsTestPc -Registry @{ $script:edge = @{} })
        $r.Writes | Should -Be @("new-key $($script:edgePolicy)", "set $($script:edgePolicy) DiagnosticData=1 (DWord)")
    }

    It 'leaves required-only and off alone' -ForEach @(@{ Level = 1 }, @{ Level = 0 }) {
        $pc = New-FpsTestPc -Registry @{ $script:edge = @{}; $script:edgePolicy = @{ DiagnosticData = $Level } }
        $r = Test-FpsRow 'privacy:edge_telemetry' $pc
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
    }

    It 'is not applicable without Edge' {
        (Test-FpsRow 'privacy:edge_telemetry' (New-FpsTestPc)).Before | Should -Be 'not-applicable'
    }
}

Describe 'privacy:recall' {
    BeforeAll {
        $script:ai = "$($script:policies)\Windows\WindowsAI"
        # Feature: $true (Recall is on this PC), $false (it is not), 'broken' (the feature list cannot be read).
        function script:New-RecallPc([string]$Edition, $Feature, [hashtable]$Registry = @{}) {
            New-EditionPc $Edition $Registry -State @{ Feature = $Feature } -Commands @{
                'Get-WindowsOptionalFeature' = {
                    param($FeatureName, $Online, $ErrorAction)
                    $recall = [pscustomobject]@{ FeatureName = 'Recall' }
                    if ($FpsPc.State.Feature -is [string]) { throw 'The feature list cannot be read.' }
                    if (-not $FeatureName) { if ($FpsPc.State.Feature) { return $recall }; return [pscustomobject]@{ FeatureName = 'Other' } }
                    if (-not $FpsPc.State.Feature) { throw 'Feature name Recall is unknown.' }
                    $recall
                }
            }
        }
    }

    It 'writes the policy that removes Recall, and removes the policy again' {
        $r = Test-FpsRow 'privacy:recall' (New-RecallPc 'Professional' $true)
        $r.Before | Should -Be 'will-fix'
        $r.Writes | Should -Be @("new-key $($script:ai)", "set $($script:ai) AllowRecallEnablement=0 (DWord)")
        $r.After | Should -Be 'already-right'
        $r.RevertWrites | Should -Be @("remove $($script:ai) AllowRecallEnablement")
        $r.Final | Should -Be 'will-fix'
    }

    It 'leaves a PC where the policy is set alone' {
        $r = Test-FpsRow 'privacy:recall' (New-RecallPc 'Professional' $true @{ $script:ai = @{ AllowRecallEnablement = 0 } })
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
    }

    It 'is not applicable where Windows has no Recall feature' {
        (Test-FpsRow 'privacy:recall' (New-RecallPc 'Professional' $false)).Before | Should -Be 'not-applicable'
    }

    It 'is not applicable on Home' {
        (Test-FpsRow 'privacy:recall' (New-RecallPc 'Core' $true)).Before | Should -Be 'not-applicable'
    }

    It 'does not read an unreadable feature list as no Recall' {
        (Test-FpsRow 'privacy:recall' (New-RecallPc 'Professional' 'broken')).Before | Should -Be 'unreadable'
    }
}
