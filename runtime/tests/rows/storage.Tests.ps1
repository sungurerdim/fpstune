# Rows of tweaks/storage. ASCII only. The helper and its use: RowTest.ps1.
BeforeAll {
    . (Join-Path $PSScriptRoot 'RowTest.ps1')
    $script:fs = 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem'
    $script:stats = 'HKLM:\SOFTWARE\Microsoft\Dfrg\Statistics'

    # fsutil writes the registry value its setting is stored in, as Windows does.
    function script:New-FsutilPc([hashtable]$Values) {
        New-FpsTestPc -Registry @{ $script:fs = $Values } -Tools @{
            'fsutil.exe' = {
                $name = @{ disabledeletenotify = 'DisableDeleteNotification'; disablelastaccess = 'NtfsDisableLastAccessUpdate' }[[string]$args[2]]
                $value = [int]$args[3]
                if ($name -ceq 'NtfsDisableLastAccessUpdate') { $value = $value -bor [int]::MinValue }
                Set-FpsTestValue $FpsPc 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem' $name $value
            }
        }
    }

    # The 16 bytes Windows keeps as LastRunTime: a SYSTEMTIME in local time.
    function script:New-RunTime([datetime]$When) {
        $words = @($When.Year, $When.Month, [int]$When.DayOfWeek, $When.Day, $When.Hour, $When.Minute, $When.Second, 0)
        [byte[]]@($words | ForEach-Object { $_ -band 255; $_ -shr 8 })
    }

    # Type is the number MSFT_Volume.DriveType holds (3 fixed, 2 removable). The word the
    # Storage module shows for it is made up here, so a row that reads the word fails.
    function script:New-Volume([string]$Letter, [string]$Guid, [int]$Type = 3) {
        [pscustomobject]@{ DriveLetter = [char]$Letter; UniqueId = "\\?\Volume{$Guid}\"; ObjectId = "volume-$Guid"; DriveType = 'word'; TypeNumber = $Type }
    }

    # Disks: @{ Media = 4; Spindle = 0; Volumes = @(...) }, Media as MSFT_PhysicalDisk.MediaType
    # holds it (4 SSD, 3 HDD, 0 unspecified). DaysAgo: volume GUID -> days since its last optimization.
    function script:New-RetrimPc([object[]]$Disks, [hashtable]$DaysAgo = @{}) {
        $registry = @{ $script:stats = @{} }
        foreach ($guid in $DaysAgo.Keys) { $registry["$($script:stats)\Volume{$guid}"] = @{ LastRunTime = (New-RunTime (Get-Date).AddDays(-$DaysAgo[$guid])) } }
        New-FpsTestPc -Registry $registry -State @{ Disks = $Disks } -Commands @{
            'Get-CimInstance'  = {
                param($Namespace, $ClassName)
                if ($Namespace -cne 'root\Microsoft\Windows\Storage') { throw "Unexpected namespace $Namespace" }
                $n = 0
                foreach ($d in $FpsPc.State.Disks) {
                    $n++
                    if ($ClassName -ceq 'MSFT_PhysicalDisk') { [pscustomobject]@{ ObjectId = "disk-$n"; MediaType = 'word'; CimInstanceProperties = @{ MediaType = [pscustomobject]@{ Value = [uint16]$d.Media } }; SpindleSpeed = [uint32]$d.Spindle } }
                    elseif ($ClassName -ceq 'MSFT_Volume') { foreach ($v in $d.Volumes) { [pscustomobject]@{ ObjectId = $v.ObjectId; DriveType = 'word'; CimInstanceProperties = @{ DriveType = [pscustomobject]@{ Value = [uint32]$v.TypeNumber } } } } }
                    else { throw "Unexpected class $ClassName" }
                }
            }
            'Get-PhysicalDisk' = { $n = 0; foreach ($d in $FpsPc.State.Disks) { $n++; [pscustomobject]@{ ObjectId = "disk-$n"; MediaType = 'word'; SpindleSpeed = $d.Spindle; Volumes = $d.Volumes } } }
            'Get-Disk'         = { foreach ($d in $input) { $d } }
            'Get-Partition'    = { foreach ($d in $input) { foreach ($v in $d.Volumes) { [pscustomobject]@{ DriveLetter = $v.DriveLetter; Volume = $v } } } }
            'Get-Volume'       = {
                param($UniqueId)
                if ($UniqueId) { return @($FpsPc.State.Disks | ForEach-Object { $_.Volumes } | Where-Object { $_.UniqueId -ceq $UniqueId }) }
                foreach ($p in $input) { $p.Volume }
            }
            'Optimize-Volume'  = {
                foreach ($v in $input) {
                    $now = Get-Date
                    $words = @($now.Year, $now.Month, [int]$now.DayOfWeek, $now.Day, $now.Hour, $now.Minute, $now.Second, 0)
                    $leaf = $v.UniqueId.Trim('\').Split('\')[-1]
                    Set-FpsTestValue $FpsPc "HKLM:\SOFTWARE\Microsoft\Dfrg\Statistics\$leaf" 'LastRunTime' ([byte[]]@($words | ForEach-Object { $_ -band 255; $_ -shr 8 }))
                }
            }
        }
    }
}

Describe 'storage:trim_enabled (guard)' {
    It 'turns TRIM back on through fsutil' {
        $r = Test-FpsRow 'storage:trim_enabled' (New-FsutilPc @{ DisableDeleteNotification = 1 })
        $r.Before | Should -Be 'will-fix'
        $r.Writes | Should -Be @('tool fsutil.exe behavior set disabledeletenotify 0')
        $r.After | Should -Be 'already-right'
        $r.Reverted | Should -Be 'skipped'
    }

    It 'leaves a PC with TRIM on alone' -ForEach @(@{ Values = @{ DisableDeleteNotification = 0 } }, @{ Values = @{} }) {
        $r = Test-FpsRow 'storage:trim_enabled' (New-FsutilPc $Values)
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
    }
}

Describe 'storage:disable_last_access (guard)' {
    # The value as a signed DWord: 0x80000000 is -2147483648.
    It 'turns the updates off when they are on (value <Value>)' -ForEach @(
        @{ Value = 0 }, @{ Value = -2147483648 }, @{ Value = -2147483646 }, @{ Value = $null }
    ) {
        $values = @{}
        if ($null -ne $Value) { $values['NtfsDisableLastAccessUpdate'] = $Value }
        $r = Test-FpsRow 'storage:disable_last_access' (New-FsutilPc $values)
        $r.Before | Should -Be 'will-fix'
        $r.Writes | Should -Be @('tool fsutil.exe behavior set disablelastaccess 1')
        $r.After | Should -Be 'already-right'
        $r.Reverted | Should -Be 'skipped'
    }

    It 'leaves a PC where they are off alone (value <Value>)' -ForEach @(@{ Value = 1 }, @{ Value = -2147483647 }, @{ Value = -2147483645 }) {
        $r = Test-FpsRow 'storage:disable_last_access' (New-FsutilPc @{ NtfsDisableLastAccessUpdate = $Value })
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
    }
}

Describe 'storage:ssd_retrim (per SSD volume)' {
    BeforeAll {
        $script:c = New-Volume 'C' '11111111-1111-1111-1111-111111111111'
        $script:d = New-Volume 'D' '22222222-2222-2222-2222-222222222222'
    }

    It 'retrims a volume Windows has not optimized for three weeks' {
        $pc = New-RetrimPc @(@{ Media = 4; Spindle = 0; Volumes = @($script:c) }) @{ '11111111-1111-1111-1111-111111111111' = 21 }
        $r = Test-FpsRow 'storage:ssd_retrim' $pc
        $r.Instance | Should -Be $script:c.UniqueId
        $r.Label | Should -Be 'C:'
        $r.Before | Should -Be 'will-fix'
        $r.Writes | Should -Be @('call Optimize-Volume -ReTrim True')
        $r.After | Should -Be 'already-right'
        $r.Reverted | Should -Be 'skipped'
    }

    It 'retrims a volume that has no record at all' {
        $r = Test-FpsRow 'storage:ssd_retrim' (New-RetrimPc @(@{ Media = 4; Spindle = 0; Volumes = @($script:c) }))
        $r.Before | Should -Be 'will-fix'
        $r.After | Should -Be 'already-right'
    }

    It 'leaves a volume optimized this week alone' {
        $pc = New-RetrimPc @(@{ Media = 4; Spindle = 0; Volumes = @($script:c) }) @{ '11111111-1111-1111-1111-111111111111' = 3 }
        $r = Test-FpsRow 'storage:ssd_retrim' $pc
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
    }

    It 'reads each SSD volume on its own and skips the hard disk' {
        $hdd = New-Volume 'E' '33333333-3333-3333-3333-333333333333'
        $pc = New-RetrimPc @(
            @{ Media = 4; Spindle = 0; Volumes = @($script:c) }
            @{ Media = 0; Spindle = 0; Volumes = @($script:d) }
            @{ Media = 3; Spindle = 7200; Volumes = @($hdd) }
        ) @{ '11111111-1111-1111-1111-111111111111' = 2; '22222222-2222-2222-2222-222222222222' = 30 }
        $r = @(Test-FpsRow 'storage:ssd_retrim' $pc)
        $r.Count | Should -Be 2
        ($r | ForEach-Object { "$($_.Label) $($_.Before)" }) | Should -Be @('C: already-right', 'D: will-fix')
    }

    It 'is not applicable without an internal SSD volume (<Media>, <Type>)' -ForEach @(
        @{ Media = 3; Spindle = 5400; Type = 3 }
        @{ Media = 4; Spindle = 0; Type = 2 }
    ) {
        $volume = New-Volume 'F' '44444444-4444-4444-4444-444444444444' $Type
        $pc = New-RetrimPc @(@{ Media = $Media; Spindle = $Spindle; Volumes = @($volume) })
        (Test-FpsRow 'storage:ssd_retrim' $pc).Before | Should -Be 'not-applicable'
        $pc.Log.Count | Should -Be 0
    }
}

Describe 'Storage classes are read as numbers' {
    # The Storage module shows MediaType, DriveType and the like as a word of its own
    # (a ScriptProperty over the CIM number), so [int]$_.DriveType throws on a real PC.
    It '<Name> reads no worded Storage property directly' -ForEach @(
        Get-ChildItem -Path (Join-Path $PSScriptRoot '..\..\..\tweaks') -Recurse -Filter *.json | Where-Object {
            (Get-Content -LiteralPath $_.FullName -Raw -Encoding UTF8) -cmatch 'MSFT_|Get-PhysicalDisk|Get-Volume|Get-Disk'
        } | ForEach-Object { @{ Name = $_.BaseName; Path = $_.FullName } }
    ) {
        $text = Get-Content -LiteralPath $Path -Raw -Encoding UTF8
        $text | Should -Not -Match '\$_\.(MediaType|DriveType|BusType|HealthStatus|OperationalStatus|FileSystemType|ProvisioningType|PartitionStyle)\b'
    }
}
