# Rows of tweaks/cleanup. ASCII only. The helper and its use: RowTest.ps1.
#
# Every delete happens in a folder below Pester's $TestDrive: the test points
# the environment variables a row reads (TEMP, SystemRoot, LOCALAPPDATA, ...)
# at that folder and hands it to the helper as the only place a real file
# cmdlet may touch. A tool (DISM, pip, docker) is a logged fake.
BeforeAll {
    . (Join-Path $PSScriptRoot 'RowTest.ps1')

    # A path from parts, with the separators of the machine the test runs on.
    function script:Join-Parts {
        $path = [string]$args[0]
        for ($i = 1; $i -lt $args.Count; $i++) { $path = Join-Path $path ([string]$args[$i]) }
        $path
    }

    # A made-up PC folder tree: Root, and one folder per environment variable.
    function script:New-CleanupBox {
        $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $box = [ordered]@{ Root = $root }
        foreach ($name in 'SystemRoot', 'ProgramData', 'USERPROFILE', 'LOCALAPPDATA', 'APPDATA', 'TEMP') {
            $box[$name] = Join-Path $root $name
            New-Item -ItemType Directory -Path $box[$name] -Force | Out-Null
        }
        [pscustomobject]$box
    }

    function script:Get-BoxEnv($Box) {
        @{ SystemRoot = $Box.SystemRoot; ProgramData = $Box.ProgramData; USERPROFILE = $Box.USERPROFILE; LOCALAPPDATA = $Box.LOCALAPPDATA
            APPDATA = $Box.APPDATA; TEMP = $Box.TEMP; GRADLE_USER_HOME = ''; CARGO_HOME = ''
        }
    }

    function script:New-BoxPc($Box, [hashtable]$Registry = @{}, [hashtable]$Commands = @{}, [hashtable]$State = @{}, [hashtable]$Env = @{}) {
        $all = Get-BoxEnv $Box
        foreach ($name in $Env.Keys) { $all[$name] = $Env[$name] }
        New-FpsTestPc -Registry $Registry -Commands $Commands -State $State -Env $all -Folders @($Box.Root)
    }

    # A file of $Bytes bytes, created and last written $AgeDays days ago.
    function script:New-TestFile([string]$Path, [int]$Bytes, [double]$AgeDays = 0) {
        $folder = Split-Path -Parent $Path
        if (-not (Test-Path -LiteralPath $folder)) { New-Item -ItemType Directory -Path $folder -Force | Out-Null }
        [IO.File]::WriteAllBytes($Path, (New-Object byte[] $Bytes))
        if ($AgeDays -gt 0) {
            $then = (Get-Date).AddDays(-$AgeDays)
            [IO.File]::SetCreationTime($Path, $then)
            [IO.File]::SetLastWriteTime($Path, $then)
        }
        $Path
    }

    # A folder that only points at another one (a junction; a symbolic link where there are none).
    function script:New-TestLink([string]$Path, [string]$Target) {
        $kind = if ($env:OS -ceq 'Windows_NT') { 'Junction' } else { 'SymbolicLink' }
        New-Item -ItemType $kind -Path $Path -Value $Target | Out-Null
    }

    function script:Get-DeleteLines([string[]]$Paths) { @($Paths | ForEach-Object { "delete $_" } | Sort-Object) }

    $script:gb = [long]1073741824
    $script:noProcess = @{ 'Get-Process' = { param($Name) if ($FpsPc.State.Running -contains $Name) { [pscustomobject]@{ Id = 7 } } } }

    # The services a row asks about: State.Services = @{ <name> = <status number> } (4: running, 1: stopped).
    $script:serviceCommands = @{
        'Get-Service'   = { param($Name) [pscustomobject]@{ Status = [int]$FpsPc.State.Services[$Name] } }
        'Stop-Service'  = { param($Name) if ($FpsPc.State.Locked -contains $Name) { throw "Cannot stop $Name." }; $FpsPc.State.Services[$Name] = 1 }
        'Start-Service' = { param($Name) $FpsPc.State.Services[$Name] = 4 }
    }
}

Describe 'cleanup: old temporary files' {
    It '<Id>: deletes exactly the old files it measured' -ForEach @(
        @{ Id = 'cleanup:temp_files'; Folder = 'TEMP'; Sub = $null }
        @{ Id = 'cleanup:windows_temp_files'; Folder = 'SystemRoot'; Sub = 'Temp' }
    ) {
        $box = New-CleanupBox
        $temp = if ($Sub) { Join-Parts $box.$Folder $Sub } else { $box.$Folder }
        $old = @(
            (New-TestFile (Join-Parts $temp 'setup.log') 1000 3),
            (New-TestFile (Join-Parts $temp 'unpacked' 'deep' 'a.bin') 24 2)
        )
        $young = New-TestFile (Join-Parts $temp 'unpacked' 'now.tmp') 500
        $running = New-TestFile (Join-Parts $temp '_MEI12345' 'python.dll') 700 5
        $elsewhere = New-TestFile (Join-Parts $box.USERPROFILE 'Documents' 'thesis.docx') 900 400
        New-TestLink (Join-Parts $temp 'link') (Join-Parts $box.USERPROFILE 'Documents')

        $r = Test-FpsRow $Id (New-BoxPc $box)
        $r.Before | Should -Be 'cleanup'
        $r.Current | Should -Be '1024'
        $r.Applied | Should -Be 'fixed'
        @($r.Writes | Sort-Object) | Should -Be (Get-DeleteLines $old)
        $r.After | Should -Be 'already-right'
        $r.Reverted | Should -BeNullOrEmpty
        foreach ($kept in $young, $running, $elsewhere) { Test-Path -LiteralPath $kept | Should -BeTrue }
    }

    It '<Id>: has nothing to do when every file is from today' -ForEach @(
        @{ Id = 'cleanup:temp_files'; Folder = 'TEMP'; Sub = $null }
        @{ Id = 'cleanup:windows_temp_files'; Folder = 'SystemRoot'; Sub = 'Temp' }
    ) {
        $box = New-CleanupBox
        $temp = if ($Sub) { Join-Parts $box.$Folder $Sub } else { $box.$Folder }
        $null = New-TestFile (Join-Parts $temp 'now.tmp') 500
        $r = Test-FpsRow $Id (New-BoxPc $box)
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
    }

    # Only Windows keeps a creation time apart from the last write.
    It 'temp_files: keeps a file that was unpacked today with an old date' -Skip:($env:OS -cne 'Windows_NT') {
        $box = New-CleanupBox
        $path = New-TestFile (Join-Parts $box.TEMP 'installer' 'payload.cab') 800
        [IO.File]::SetLastWriteTime($path, (Get-Date).AddDays(-900))
        (Test-FpsRow 'cleanup:temp_files' (New-BoxPc $box)).Before | Should -Be 'already-right'
    }

    It 'temp_files: is not applicable when the account uses the Windows folder, or another account approved' {
        $box = New-CleanupBox
        $shared = Join-Parts $box.SystemRoot 'Temp'
        $null = New-TestFile (Join-Parts $shared 'old.tmp') 10 3
        (Test-FpsRow 'cleanup:temp_files' (New-BoxPc $box -Env @{ TEMP = $shared })).Before | Should -Be 'not-applicable'
        $null = New-TestFile (Join-Parts $box.TEMP 'old.tmp') 10 3
        (Test-FpsRow 'cleanup:temp_files' (New-BoxPc $box) -OtherUser).Before | Should -Be 'not-applicable'
    }
}

Describe 'cleanup:windows_update_cache' {
    BeforeAll {
        $script:wuKey = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update'
        $script:cbsKey = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing'
        function script:New-UpdateBox {
            $box = New-CleanupBox
            $store = Join-Parts $box.SystemRoot 'SoftwareDistribution'
            $files = @((New-TestFile (Join-Parts $store 'Download' 'a1b2' 'update.cab') 4000), (New-TestFile (Join-Parts $store 'Download' 'c3.psf') 96))
            [pscustomobject]@{ Box = $box; Files = $files; Database = (New-TestFile (Join-Parts $store 'DataStore' 'DataStore.edb') 300) }
        }
    }

    It 'stops the running update services, deletes the downloaded packages and starts the services again' {
        $u = New-UpdateBox
        $state = @{ Services = @{ TrustedInstaller = 1; wuauserv = 4; bits = 1 } }
        $r = Test-FpsRow 'cleanup:windows_update_cache' (New-BoxPc $u.Box -Registry @{ $script:wuKey = @{}; $script:cbsKey = @{} } -Commands $script:serviceCommands -State $state)
        $r.Before | Should -Be 'cleanup'
        $r.Current | Should -Be '4096'
        $r.Applied | Should -Be 'fixed'
        $r.Writes.Count | Should -Be 4
        $r.Writes[0] | Should -Be 'call Stop-Service -Name wuauserv -Force True'
        @($r.Writes[1..2] | Sort-Object) | Should -Be (Get-DeleteLines $u.Files)
        $r.Writes[3] | Should -Be 'call Start-Service -Name wuauserv'
        $r.After | Should -Be 'already-right'
        $state.Services.wuauserv | Should -Be 4
        $state.Services.bits | Should -Be 1
        Test-Path -LiteralPath $u.Database | Should -BeTrue
    }

    It 'deletes nothing when a service cannot be stopped, and starts again what it stopped' {
        $u = New-UpdateBox
        $state = @{ Services = @{ TrustedInstaller = 1; wuauserv = 4; bits = 4 }; Locked = @('bits') }
        $r = Test-FpsRow 'cleanup:windows_update_cache' (New-BoxPc $u.Box -Commands $script:serviceCommands -State $state)
        $r.Applied | Should -Be 'failed'
        $r.ApplyReason | Should -Be 'apply-error'
        @($r.Writes | Where-Object { $_ -clike 'delete *' }).Count | Should -Be 0
        $state.Services.wuauserv | Should -Be 4
        foreach ($path in $u.Files) { Test-Path -LiteralPath $path | Should -BeTrue }
    }

    It 'is not applicable while <Case>' -ForEach @(
        @{ Case = 'Windows Update waits for a restart'; Key = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired'; Installer = 1 }
        @{ Case = 'the component store waits for a restart'; Key = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending'; Installer = 1 }
        @{ Case = 'the Windows installer service is at work'; Key = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing'; Installer = 4 }
    ) {
        $u = New-UpdateBox
        $pc = New-BoxPc $u.Box -Registry @{ $Key = @{} } -Commands $script:serviceCommands -State @{ Services = @{ TrustedInstaller = $Installer; wuauserv = 4; bits = 4 } }
        $r = Test-FpsRow 'cleanup:windows_update_cache' $pc
        $r.Before | Should -Be 'not-applicable'
        $pc.Log.Count | Should -Be 0
        foreach ($path in $u.Files) { Test-Path -LiteralPath $path | Should -BeTrue }
    }
}

Describe 'cleanup:delivery_optimization' {
    BeforeAll {
        $script:doCommands = @{
            'Get-DeliveryOptimizationPerfSnap'  = { if ($FpsPc.State.Service) { [pscustomobject]@{ CacheSizeBytes = $FpsPc.State.Cache } } }
            'Delete-DeliveryOptimizationCache' = { $FpsPc.FreeBytes += $FpsPc.State.Cache; $FpsPc.State.Cache = 0 }
        }
        $script:doTools = @{ 'Delete-DeliveryOptimizationCache' = { } }
    }

    It 'lets Windows empty the cache and reports the free-space gain' {
        $pc = New-FpsTestPc -Commands $script:doCommands -Tools $script:doTools -State @{ Service = $true; Cache = 3 * $script:gb } -FreeBytes 1000
        $r = Test-FpsRow 'cleanup:delivery_optimization' $pc
        $r.Before | Should -Be 'cleanup'
        $r.Current | Should -Be '-1'
        $r.Applied | Should -Be 'fixed'
        $r.Writes | Should -Be @('call Delete-DeliveryOptimizationCache -Force True')
        $r.Message | Should -BeLike '*3*GB*'
        $r.After | Should -Be 'already-right'
    }

    It 'has nothing to do with an empty cache' {
        $pc = New-FpsTestPc -Commands $script:doCommands -Tools $script:doTools -State @{ Service = $true; Cache = 0 }
        $r = Test-FpsRow 'cleanup:delivery_optimization' $pc
        $r.Before | Should -Be 'already-right'
        $r.Writes.Count | Should -Be 0
    }

    It 'is not applicable without the cmdlet or without the service' {
        (Test-FpsRow 'cleanup:delivery_optimization' (New-FpsTestPc -Commands $script:doCommands -State @{ Service = $true; Cache = 5 })).Before | Should -Be 'not-applicable'
        (Test-FpsRow 'cleanup:delivery_optimization' (New-FpsTestPc -Commands $script:doCommands -Tools $script:doTools -State @{ Service = $false; Cache = 5 })).Before | Should -Be 'not-applicable'
    }
}

Describe 'cleanup:memory_dumps' {
    It 'deletes dumps older than a month from the folders Windows names, and only dumps' {
        $box = New-CleanupBox
        $mini = Join-Parts $box.SystemRoot 'Minidump'
        $live = Join-Parts $box.SystemRoot 'LiveKernelReports'
        $old = @(
            (New-TestFile (Join-Parts $mini '010126-1.dmp') 1000 45),
            (New-TestFile (Join-Parts $box.SystemRoot 'MEMORY.DMP') 3000 60),
            (New-TestFile (Join-Parts $live 'WATCHDOG' 'w.dmp') 90 31),
            (New-TestFile (Join-Parts $live 'top.dmp') 6 40)
        )
        $kept = @(
            (New-TestFile (Join-Parts $mini 'recent.dmp') 500 3),
            (New-TestFile (Join-Parts $mini 'notes.txt') 70 90),
            (New-TestFile (Join-Parts $mini 'sub' 'deep.dmp') 70 90),
            (New-TestFile (Join-Parts $box.SystemRoot 'system.ini') 20 900)
        )
        $registry = @{ 'HKLM:\SYSTEM\CurrentControlSet\Control\CrashControl' = @{ MinidumpDir = $mini; DumpFile = (Join-Parts $box.SystemRoot 'MEMORY.DMP') } }
        $r = Test-FpsRow 'cleanup:memory_dumps' (New-BoxPc $box -Registry $registry)
        $r.Before | Should -Be 'cleanup'
        $r.Current | Should -Be '4096'
        @($r.Writes | Sort-Object) | Should -Be (Get-DeleteLines $old)
        $r.After | Should -Be 'already-right'
        foreach ($path in $kept) { Test-Path -LiteralPath $path | Should -BeTrue }
    }

    It 'counts a dump once when both registry values lead to it, and reads a PC without the key' {
        $box = New-CleanupBox
        $mini = Join-Parts $box.SystemRoot 'Minidump'
        $dump = New-TestFile (Join-Parts $mini 'MEMORY.DMP') 2048 60
        $registry = @{ 'HKLM:\SYSTEM\CurrentControlSet\Control\CrashControl' = @{ MinidumpDir = $mini; DumpFile = $dump } }
        (Test-FpsRow 'cleanup:memory_dumps' (New-BoxPc $box -Registry $registry)).Current | Should -Be '2048'
        (Test-FpsRow 'cleanup:memory_dumps' (New-BoxPc (New-CleanupBox))).Before | Should -Be 'already-right'
    }
}

Describe 'cleanup:app_crash_dumps' {
    It 'deletes old dumps from the default folder of the account' {
        $box = New-CleanupBox
        $folder = Join-Parts $box.LOCALAPPDATA 'CrashDumps'
        $old = @((New-TestFile (Join-Parts $folder 'game.exe.1234.dmp') 2048 40))
        $kept = @((New-TestFile (Join-Parts $folder 'game.exe.5678.dmp') 100 2), (New-TestFile (Join-Parts $folder 'readme.txt') 9 90))
        $r = Test-FpsRow 'cleanup:app_crash_dumps' (New-BoxPc $box)
        $r.Before | Should -Be 'cleanup'
        $r.Current | Should -Be '2048'
        @($r.Writes) | Should -Be (Get-DeleteLines $old)
        $r.After | Should -Be 'already-right'
        foreach ($path in $kept) { Test-Path -LiteralPath $path | Should -BeTrue }
    }

    It 'follows the folder Windows was told to use, and is skipped for another account' {
        $box = New-CleanupBox
        $custom = Join-Parts $box.ProgramData 'Dumps'
        $null = New-TestFile (Join-Parts $custom 'a.dmp') 512 40
        $null = New-TestFile (Join-Parts $box.LOCALAPPDATA 'CrashDumps' 'b.dmp') 64 40
        $registry = @{ 'HKLM:\SOFTWARE\Microsoft\Windows\Windows Error Reporting\LocalDumps' = @{ DumpFolder = $custom } }
        $r = Test-FpsRow 'cleanup:app_crash_dumps' (New-BoxPc $box -Registry $registry)
        $r.Current | Should -Be '512'
        @($r.Writes) | Should -Be (Get-DeleteLines @(Join-Parts $custom 'a.dmp'))
        (Test-FpsRow 'cleanup:app_crash_dumps' (New-BoxPc $box) -OtherUser).Before | Should -Be 'not-applicable'
    }
}

Describe 'cleanup:dism_cleanup' {
    BeforeAll {
        $script:volume = @{ 'Get-Volume' = { [pscustomobject]@{ Size = [long]$FpsPc.State.Size; SizeRemaining = [long]$FpsPc.State.Free } } }
    }

    It 'runs when <Case>' -ForEach @(
        @{ Case = 'less than 20 GB is free on a small disk'; SizeGb = 100; FreeGb = 19 }
        @{ Case = 'less than a tenth is free on a large disk'; SizeGb = 1000; FreeGb = 99 }
    ) {
        $pc = New-FpsTestPc -Env @{ SystemDrive = 'C:' } -Commands $script:volume -State @{ Size = $SizeGb * $script:gb; Free = $FreeGb * $script:gb } -FreeBytes 1000 -Tools @{ 'Dism.exe' = { $FpsPc.FreeBytes += 3221225472 } }
        $r = Test-FpsRow 'cleanup:dism_cleanup' $pc
        $r.Before | Should -Be 'cleanup'
        $r.Current | Should -Be '-1'
        $r.Applied | Should -Be 'fixed'
        $r.Writes | Should -Be @('tool Dism.exe /Online /Cleanup-Image /StartComponentCleanup /NoRestart')
        $r.Message | Should -BeLike '*3*GB*'
    }

    It 'is not applicable when <Case>' -ForEach @(
        @{ Case = 'exactly 20 GB and exactly a tenth are free'; SizeGb = 200; FreeGb = 20 }
        @{ Case = 'a large disk has room'; SizeGb = 1000; FreeGb = 100 }
        @{ Case = 'a small disk has room'; SizeGb = 100; FreeGb = 25 }
    ) {
        $pc = New-FpsTestPc -Env @{ SystemDrive = 'C:' } -Commands $script:volume -State @{ Size = $SizeGb * $script:gb; Free = $FreeGb * $script:gb }
        $r = Test-FpsRow 'cleanup:dism_cleanup' $pc
        $r.Before | Should -Be 'not-applicable'
        $pc.Log.Count | Should -Be 0
    }

    It 'takes "restart needed" as success and any other exit code as a failure' {
        $state = @{ Size = 100 * $script:gb; Free = $script:gb }
        $r = Test-FpsRow 'cleanup:dism_cleanup' (New-FpsTestPc -Env @{ SystemDrive = 'C:' } -Commands $script:volume -State $state -Tools @{ 'Dism.exe' = { $global:LASTEXITCODE = 3010 } })
        $r.Applied | Should -Be 'fixed'
        $r.Message | Should -Not -BeLike '*GB*'
        $r = Test-FpsRow 'cleanup:dism_cleanup' (New-FpsTestPc -Env @{ SystemDrive = 'C:' } -Commands $script:volume -State $state -Tools @{ 'Dism.exe' = { $global:LASTEXITCODE = 5 } })
        $r.Applied | Should -Be 'failed'
        $r.ApplyReason | Should -Be 'native-exit'
    }
}

Describe 'cleanup: the catalogue as a whole' {
    BeforeAll {
        $script:cleanupRows = @(Get-ChildItem -LiteralPath (Join-Path (Join-Path $script:FpsRowRepo 'tweaks') 'cleanup') -Filter '*.json' -File | ForEach-Object {
                [pscustomobject]@{ Name = $_.BaseName; Data = ([IO.File]::ReadAllText($_.FullName, (New-Object Text.UTF8Encoding($false))) | ConvertFrom-Json) }
            })
    }

    It 'keeps the default set to the files Windows regenerates (decision D-10)' {
        $default = @($script:cleanupRows | Where-Object { $_.Data.default -eq $true } | ForEach-Object { $_.Name } | Sort-Object)
        $default | Should -Be @('app_crash_dumps', 'delivery_optimization', 'dism_cleanup', 'memory_dumps', 'temp_files', 'windows_temp_files', 'windows_update_cache')
    }
}
