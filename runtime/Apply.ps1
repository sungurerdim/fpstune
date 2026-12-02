# Apply, verify and revert (decision D3, units U6/U6c of #127).
# Requires Catalogue.ps1 (Invoke-FpsCommand), Detect.ps1 (Get-FpsScalar,
# Test-FpsEqual, Get-FpsDataText), Summary.ps1 (Get-FpsStrings) and
# Journal.ps1 to be dot-sourced first. Windows PowerShell 5.1 compatible;
# ASCII only; defines functions only; writes no file.
#
# Apply runs every will-fix and cleanup row it is handed; it does not choose by risk (the
# caller decides which rows to hand over). Before the first write it takes a
# restore point when it can (a recent one is reused). Each row is applied,
# then read again with its detect command (= verify). One failing row never
# stops the others.
#
# Every outcome that is not a plain success carries a reason code. The text a
# user reads for a code is runtime/strings key "apply.reason.<code>"; no
# English literal and no exception text is ever put in Message.
$script:FpsApplyReasonCodes = @(
    'no-entry', 'apply-error', 'native-exit', 'not-verified', 'after-cycle', 'no-restore-point',
    'restore-point-disabled', 'restore-point-failed', 'restore-point-unconfirmed',
    'no-revert', 'revert-error', 'revert-unreadable', 'revert-no-change', 'cleanup-none', 'game-running'
)

function Get-FpsReasonText {
    <#
    .SYNOPSIS
      The sentence for a reason code in en or tr (strings key apply.reason.<code>).
      A code without a sentence comes back as the code itself.
    #>
    param(
        [Parameter(Mandatory)][string]$Code,
        [ValidateSet('en', 'tr')][string]$Language = 'en'
    )
    $strings = Get-FpsStrings -Language $Language
    $p = $strings.PSObject.Properties["apply.reason.$Code"]
    if ($p -and $p.Value) { return [string]$p.Value }
    $Code
}

function Get-FpsRegistryNumber {
    # A registry value as a number; $null when the key or the value is absent,
    # unreadable or not a number.
    param([string]$Path, [string]$Name)
    try {
        $item = Get-ItemProperty -LiteralPath $Path -Name $Name -ErrorAction Stop
        $value = $item.$Name
        if ($value -is [int] -or $value -is [uint32] -or $value -is [long]) { return [long]$value }
    }
    catch {
        return $null
    }
    $null
}

function Get-FpsRestoreCapability {
    <#
    .SYNOPSIS
      Says whether a restore point can be expected: enabled, disabled or unknown.
      Reads two numbers and changes nothing, so it can run before any prompt.
    .DESCRIPTION
      Sources (numbers only, no tool output is parsed):
      - HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\SystemRestore, DisableSR
        (the "Turn off System Restore" policy): 1 means disabled.
      - HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore,
        RPSessionInterval (the same number the WMI class SystemRestoreConfig
        exposes): 0 means disabled, 1 or more means enabled.
      Anything else is unknown.
      Not verified (written without a Windows machine): that Windows 11 keeps
      RPSessionInterval at 0 while System Protection is off and at 1 while it
      is on for the system drive, and what Checkpoint-Computer reports when it
      is off. So this answer is only a hint for the prompt: Apply still tries
      to take the point and trusts only a new sequence number.
    #>
    [CmdletBinding()]
    param()

    $policy = Get-FpsRegistryNumber -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\SystemRestore' -Name 'DisableSR'
    if ($policy -eq 1) { return 'disabled' }
    $interval = Get-FpsRegistryNumber -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore' -Name 'RPSessionInterval'
    if ($null -eq $interval) { return 'unknown' }
    if ($interval -eq 0) { return 'disabled' }
    'enabled'
}

function ConvertTo-FpsRestoreTime {
    # Restore point CreationTime is a DMTF string on Windows PowerShell; accept a datetime too.
    param($Value)
    if ($Value -is [datetime]) { return $Value }
    [Management.ManagementDateTimeConverter]::ToDateTime([string]$Value)
}

function Get-FpsNewestRestorePoint {
    # Newest restore point as @{ Sequence; Time }, or $null when there is none.
    $points = @(Get-ComputerRestorePoint -ErrorAction Stop)
    $best = $null
    foreach ($p in $points) {
        if ($null -eq $p) { continue }
        $item = @{ Sequence = [uint32]$p.SequenceNumber; Time = (ConvertTo-FpsRestoreTime $p.CreationTime) }
        if ($null -eq $best -or $item.Time -gt $best.Time -or ($item.Time -eq $best.Time -and $item.Sequence -gt $best.Sequence)) {
            $best = $item
        }
    }
    $best
}

function New-FpsRestoreFailure {
    # The failed result of Confirm-FpsRestorePoint. When System Protection reads
    # as off, that is the reason, whatever step failed.
    param([string]$Reason)
    if ((Get-FpsRestoreCapability) -ceq 'disabled') { $Reason = 'restore-point-disabled' }
    [pscustomobject]@{ Ok = $false; Reason = $Reason; Reused = $false; Sequence = $null; Time = $null }
}

function Confirm-FpsRestorePoint {
    <#
    .SYNOPSIS
      Takes a restore point when it can. Returns Ok, Reason, Reused, Sequence, Time.
    .DESCRIPTION
      Newest point under 24 h old: reused. Otherwise Checkpoint-Computer runs
      and success counts only when a newer sequence number then appears.
      It never turns System Protection on. When no point could be made, Reason
      is restore-point-disabled (System Protection reads as off),
      restore-point-failed or restore-point-unconfirmed.
    #>
    [CmdletBinding()]
    param()

    try {
        $newest = Get-FpsNewestRestorePoint
    }
    catch {
        return New-FpsRestoreFailure -Reason 'restore-point-failed'
    }
    if ($null -ne $newest) {
        $ageHours = ((Get-Date) - $newest.Time).TotalHours
        if ($ageHours -lt 24 -and $ageHours -ge -1) {
            return [pscustomobject]@{ Ok = $true; Reason = $null; Reused = $true; Sequence = $newest.Sequence; Time = $newest.Time }
        }
    }

    try {
        Checkpoint-Computer -Description 'FpsTune' -RestorePointType MODIFY_SETTINGS -ErrorAction Stop -WarningAction SilentlyContinue | Out-Null
    }
    catch {
        return New-FpsRestoreFailure -Reason 'restore-point-failed'
    }
    $after = $null
    try {
        $after = Get-FpsNewestRestorePoint
    }
    catch {
        $after = $null
    }
    if ($null -eq $after -or ($null -ne $newest -and $after.Sequence -le $newest.Sequence)) {
        return New-FpsRestoreFailure -Reason 'restore-point-unconfirmed'
    }
    [pscustomobject]@{ Ok = $true; Reason = $null; Reused = $false; Sequence = $after.Sequence; Time = $after.Time }
}

function Get-FpsApplyOrder {
    <#
    .SYNOPSIS
      Orders states so each runs after the rows its entry names in "after".
    .DESCRIPTION
      Stable: input order is kept where nothing constrains it. A named row that
      is not being applied is ignored. Returns Ordered and Cyclic (states that
      could never become ready).
    #>
    param([object[]]$States)

    $remaining = New-Object 'System.Collections.Generic.List[object]'
    foreach ($s in $States) { $remaining.Add($s) }
    $ordered = New-Object 'System.Collections.Generic.List[object]'

    while ($remaining.Count -gt 0) {
        $pick = -1
        for ($i = 0; $i -lt $remaining.Count; $i++) {
            $state = $remaining[$i]
            $data = $state.Entry.Data
            $after = @()
            if ($data.PSObject.Properties['after']) { $after = @($data.after) }
            $blocked = $false
            foreach ($other in $remaining) {
                if ($other.Id -ceq $state.Id) { continue }
                if ($after -ccontains $other.Id) { $blocked = $true; break }
            }
            if (-not $blocked) { $pick = $i; break }
        }
        if ($pick -lt 0) { break }
        $ordered.Add($remaining[$pick])
        $remaining.RemoveAt($pick)
    }
    [pscustomobject]@{ Ordered = $ordered.ToArray(); Cyclic = $remaining.ToArray() }
}

function New-FpsApplyRow {
    # One result row. Message is the given text, else the sentence of the reason
    # code. Detail is raw diagnostic text (an exception message): not localized,
    # never meant for the summary screen. Freed is the bytes a cleanup was
    # measured to free; 0 when nothing was measured.
    param([string]$RowId, [string]$Status, [string]$Reason, [string]$Language, [string]$Message, $Current, [string]$Detail, [long]$Freed = 0)
    if (-not $Message -and $Reason) { $Message = Get-FpsReasonText -Code $Reason -Language $Language }
    [pscustomobject]@{
        RowId   = $RowId
        Status  = $Status
        Message = if ($Message) { $Message } else { $null }
        Reason  = if ($Reason) { $Reason } else { $null }
        Current = $Current
        Detail  = if ($Detail) { $Detail } else { $null }
        Freed   = [Math]::Max($Freed, [long]0)
    }
}

function Split-FpsRunnable {
    # Splits states into those that can run (Entry with data, and the raw
    # TargetValue from detect) and result rows for the rest, which fail closed.
    param([object[]]$States, $Journal, [ValidateSet('apply', 'revert')][string]$Phase, [string]$Language)
    $runnable = New-Object 'System.Collections.Generic.List[object]'
    $failed = New-Object 'System.Collections.Generic.List[object]'
    foreach ($state in $States) {
        $hasEntry = $state.PSObject.Properties['Entry'] -and $null -ne $state.Entry -and $null -ne $state.Entry.Data
        if ($hasEntry -and $state.PSObject.Properties['TargetValue']) {
            $runnable.Add($state)
        }
        else {
            Add-FpsJournalEntry -Journal $Journal -Id $state.RowId -Phase $Phase -Outcome failed -Reason 'no-entry'
            $failed.Add((New-FpsApplyRow -RowId $state.RowId -Status failed -Reason 'no-entry' -Language $Language))
        }
    }
    [pscustomobject]@{ Runnable = $runnable.ToArray(); Failed = $failed.ToArray() }
}

function Get-FpsRunningGames {
    <#
    .SYNOPSIS
      The games and launchers that run now, among those whose settings the
      states would fix (preflight, #113). Needs GameConfig.ps1 only when a
      state belongs to a game.
    .DESCRIPTION
      Only "running" counts. A game whose state cannot be told is not listed:
      the config writer still refuses to write its file, row by row.
    #>
    param([AllowEmptyCollection()][object[]]$Rows = @())
    $games = @($Rows | Where-Object { $null -ne $_ -and $_.Class -ceq 'will-fix' } | ForEach-Object { Get-FpsRowGame -State $_ } | Where-Object { $_ } | Select-Object -Unique)
    foreach ($game in $games) {
        $state = $null
        try { $state = [string](Get-FpsGameRunState -Game $game).State } catch { $state = $null }
        if ($state -ceq 'running') { $game }
    }
}

function Invoke-FpsRowCommand {
    # Runs the row's apply or revert command with $Instance and the raw target.
    # Returns $null on success, else @{ Reason; Detail }. The row's okExit
    # lists the exit codes of its tool that mean success besides 0.
    param($State, [ValidateSet('apply', 'revert')][string]$Name, [string]$ErrorReason)
    $data = $State.Entry.Data
    try {
        if (-not $data.PSObject.Properties[$Name] -or -not $data.$Name) { throw "The row has no $Name command." }
        $okExit = @()
        if ($data.PSObject.Properties['okExit']) { $okExit = @($data.okExit | ForEach-Object { [int]$_ }) }
        $null = Invoke-FpsCommand -Command $data.$Name -Instance $State.Instance -Target $State.TargetValue -OkExit $okExit
    }
    catch {
        # A native exit is the typed FpsNativeExit error of Invoke-FpsCommand, never its message text.
        $reason = if ($_.FullyQualifiedErrorId -ceq 'FpsNativeExit') { 'native-exit' } else { $ErrorReason }
        return @{ Reason = $reason; Detail = $_.Exception.Message }
    }
    $null
}

function Read-FpsRowAgain {
    # Runs detect again. Returns @{ Read; Equal; Detail }: Read is $null when
    # the row could not be read, Equal says whether it reads the target.
    param($State)
    $result = @{ Read = $null; Equal = $false; Detail = $null }
    try {
        $result.Read = Get-FpsScalar -Command $State.Entry.Data.detect -Instance $State.Instance -Target $null
        $result.Equal = Test-FpsEqual $result.Read $State.Target
    }
    catch {
        $result.Detail = $_.Exception.Message
    }
    $result
}

function Get-FpsFreeBytes {
    # Free bytes on a drive (the system drive when none is named), or $null
    # when they cannot be read.
    param([string]$Drive)
    if (-not $Drive) { $Drive = [string]$env:SystemDrive }
    try { [long](New-Object IO.DriveInfo $Drive).TotalFreeSpace } catch { $null }
}

function Get-FpsCleanupDrive {
    # The drive a cleanup state frees space on: what the row's volume command
    # returns, else the system drive. $null when the row names a volume that
    # cannot be told, so no size of another drive is ever reported for it.
    param($State)
    $data = $State.Entry.Data
    if (-not $data.PSObject.Properties['volume']) { return [string]$env:SystemDrive }
    try { Get-FpsScalar -Command $data.volume -Instance $State.Instance -Target $null } catch { $null }
}

function Invoke-FpsCleanupRow {
    <#
    .SYNOPSIS
      Runs one cleanup state and reports only a size that was measured.
    .DESCRIPTION
      A row whose detect measured bytes: freed = that reading minus the
      reading after apply; nothing freed is the failure cleanup-none. A row
      that cannot measure first (detect -1, a tool does the work): freed =
      the free-space difference of the row's own volume (its volume command,
      else the system drive); when that is not a gain, or the volume cannot
      be told, the line carries no size at all.
    #>
    param($State, $Journal, [string]$Language)
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $before = [long]::Parse([string]$State.Current, $inv)
    $drive = Get-FpsCleanupDrive -State $State
    $freeBefore = if ($null -ne $drive -and $before -lt 0) { Get-FpsFreeBytes -Drive $drive } else { $null }

    $clock = [Diagnostics.Stopwatch]::StartNew()
    $failure = Invoke-FpsRowCommand -State $State -Name apply -ErrorReason 'apply-error'
    $clock.Stop()
    if ($failure) {
        Add-FpsJournalEntry -Journal $Journal -Id $State.RowId -Phase apply -Outcome failed -DurationMs $clock.ElapsedMilliseconds -Reason $failure.Reason
        return New-FpsApplyRow -RowId $State.RowId -Status failed -Reason $failure.Reason -Language $Language -Detail $failure.Detail
    }
    Add-FpsJournalEntry -Journal $Journal -Id $State.RowId -Phase apply -Outcome ok -DurationMs $clock.ElapsedMilliseconds

    $after = [long]0
    $read = $null
    try { $read = Get-FpsScalar -Command $State.Entry.Data.detect -Instance $State.Instance -Target $null } catch { $read = $null }
    if ($null -eq $read -or -not [long]::TryParse($read, [Globalization.NumberStyles]::AllowLeadingSign, $inv, [ref]$after)) {
        Add-FpsJournalEntry -Journal $Journal -Id $State.RowId -Phase verify -Outcome failed -Reason 'not-verified'
        return New-FpsApplyRow -RowId $State.RowId -Status failed -Reason 'not-verified' -Language $Language
    }
    $freed = [long]0
    if ($before -ge 0) {
        $freed = $before - [Math]::Max($after, [long]0)
        if ($freed -le 0) {
            Add-FpsJournalEntry -Journal $Journal -Id $State.RowId -Phase verify -Outcome failed -Reason 'cleanup-none'
            return New-FpsApplyRow -RowId $State.RowId -Status failed -Reason 'cleanup-none' -Language $Language -Current $read
        }
    }
    else {
        $freeAfter = if ($null -ne $freeBefore) { Get-FpsFreeBytes -Drive $drive } else { $null }
        if ($null -ne $freeBefore -and $null -ne $freeAfter) { $freed = [long]$freeAfter - [long]$freeBefore }
    }
    Add-FpsJournalEntry -Journal $Journal -Id $State.RowId -Phase verify -Outcome ok
    $strings = Get-FpsStrings -Language $Language
    $title = Get-FpsDataText -Data $State.Entry.Data -Name 'title' -Language $Language
    if (-not $title) { $title = $State.RowId }
    $message = if ($freed -gt 0) { [string]::Format($inv, $strings.'cleanup.freed', $title, (Format-FpsSize -Bytes $freed -Language $Language)) }
    else { [string]::Format($inv, $strings.'cleanup.done', $title) }
    New-FpsApplyRow -RowId $State.RowId -Status fixed -Message $message -Current $read -Freed $freed
}

function Invoke-FpsApplyRow {
    # Applies and verifies one runnable will-fix state. Returns the result row.
    param($State, $Journal, [string]$Language)

    if ($State.Class -ceq 'cleanup') { return Invoke-FpsCleanupRow -State $State -Journal $Journal -Language $Language }

    $clock = [Diagnostics.Stopwatch]::StartNew()
    $failure = Invoke-FpsRowCommand -State $State -Name apply -ErrorReason 'apply-error'
    $clock.Stop()
    if ($failure) {
        Add-FpsJournalEntry -Journal $Journal -Id $State.RowId -Phase apply -Outcome failed -DurationMs $clock.ElapsedMilliseconds -Reason $failure.Reason
        return New-FpsApplyRow -RowId $State.RowId -Status failed -Reason $failure.Reason -Language $Language -Detail $failure.Detail
    }
    Add-FpsJournalEntry -Journal $Journal -Id $State.RowId -Phase apply -Outcome ok -DurationMs $clock.ElapsedMilliseconds

    $clock = [Diagnostics.Stopwatch]::StartNew()
    $again = Read-FpsRowAgain -State $State
    $clock.Stop()
    if (-not $again.Equal) {
        Add-FpsJournalEntry -Journal $Journal -Id $State.RowId -Phase verify -Outcome failed -DurationMs $clock.ElapsedMilliseconds -Reason 'not-verified'
        return New-FpsApplyRow -RowId $State.RowId -Status failed -Reason 'not-verified' -Language $Language -Current $again.Read -Detail $again.Detail
    }
    Add-FpsJournalEntry -Journal $Journal -Id $State.RowId -Phase verify -Outcome ok -DurationMs $clock.ElapsedMilliseconds
    $fixed = Get-FpsDataText -Data $State.Entry.Data -Name 'fixed' -Language $Language
    if (-not $fixed) { $fixed = Get-FpsDataText -Data $State.Entry.Data -Name 'title' -Language $Language }
    if (-not $fixed) { $fixed = $State.RowId }
    New-FpsApplyRow -RowId $State.RowId -Status fixed -Message $fixed -Current $again.Read
}

function Invoke-FpsApply {
    <#
    .SYNOPSIS
      Applies the will-fix rows among the detect states it is handed, then
      verifies each. It has no risk filter: the caller chooses the rows.
    .PARAMETER Rows
      States from Get-FpsRowState / Get-FpsState (each carries Entry and
      TargetValue).
    .PARAMETER Language
      en or tr: the language of every Message.
    .PARAMETER AllowNoRestorePoint
      The user knows there may be no restore point and chose to go on. Apply
      still takes the point when it can. Without this switch a missing point
      stops the run before any write.
    .PARAMETER OnRow
      Called with each result row as soon as it exists, in the order of Rows
      in the output, so the caller can print a line while the run goes on.
    .OUTPUTS
      Stopped, StopReason (code), StopMessage (its sentence),
      RestorePointState (not-needed, reused, created, unavailable),
      RestorePointReason (code when unavailable),
      RestorePoint {Reused, SequenceNumber, Time} or $null, RebootNeeded,
      Rows {RowId, Status (fixed, failed, skipped), Message, Reason, Current,
      Detail, Freed}, Journal. A row of a game or launcher that runs is skipped with
      the reason game-running before anything is written.
    #>
    [CmdletBinding()]
    param(
        [AllowEmptyCollection()][object[]]$Rows = @(),
        [ValidateSet('en', 'tr')][string]$Language = 'en',
        [switch]$AllowNoRestorePoint,
        [scriptblock]$OnRow
    )

    $journal = New-FpsJournal
    $results = New-Object 'System.Collections.Generic.List[object]'
    $reboot = $false
    $stopReason = $null
    $restore = $null
    $restoreState = 'not-needed'
    $restoreReason = $null
    $add = { param($Item) $results.Add($Item); if ($OnRow) { & $OnRow $Item } }

    $fix = @($Rows | Where-Object { $null -ne $_ -and ($_.Class -ceq 'will-fix' -or $_.Class -ceq 'cleanup') })
    $split = Split-FpsRunnable -States $fix -Journal $journal -Phase apply -Language $Language
    foreach ($row in $split.Failed) { & $add $row }
    $runnable = @($split.Runnable)

    # A game writes its own values back when it closes: its rows are skipped while it runs.
    $running = @(Get-FpsRunningGames -Rows $runnable)
    if ($running.Count -gt 0) {
        $open = @()
        foreach ($state in $runnable) {
            if ($running -ccontains (Get-FpsRowGame -State $state)) {
                Add-FpsJournalEntry -Journal $journal -Id $state.RowId -Phase apply -Outcome skipped -Reason 'game-running'
                & $add (New-FpsApplyRow -RowId $state.RowId -Status skipped -Reason 'game-running' -Language $Language)
            }
            else { $open += $state }
        }
        $runnable = $open
    }

    # A cleanup needs no restore point: a deleted file is not in one.
    if (@($runnable | Where-Object { $_.Class -cne 'cleanup' }).Count -gt 0) {
        $clock = [Diagnostics.Stopwatch]::StartNew()
        $point = Confirm-FpsRestorePoint
        $clock.Stop()
        if ($point.Ok) {
            Add-FpsJournalEntry -Journal $journal -Id 'restore-point' -Phase restore-point -Outcome ok -DurationMs $clock.ElapsedMilliseconds
            $restore = [pscustomobject]@{ Reused = $point.Reused; SequenceNumber = $point.Sequence; Time = $point.Time }
            $restoreState = if ($point.Reused) { 'reused' } else { 'created' }
        }
        else {
            Add-FpsJournalEntry -Journal $journal -Id 'restore-point' -Phase restore-point -Outcome failed -DurationMs $clock.ElapsedMilliseconds -Reason $point.Reason
            $restoreState = 'unavailable'
            $restoreReason = $point.Reason
            if (-not $AllowNoRestorePoint) { $stopReason = $point.Reason }
        }
    }

    if ($stopReason) {
        foreach ($state in $runnable) {
            & $add (New-FpsApplyRow -RowId $state.RowId -Status skipped -Reason 'no-restore-point' -Language $Language)
        }
    }
    else {
        $order = Get-FpsApplyOrder -States $runnable
        foreach ($state in $order.Ordered) {
            # Nothing a setting does may end as a success by accident or stop the
            # others: an error no step caught is that setting's failure.
            try { $row = Invoke-FpsApplyRow -State $state -Journal $journal -Language $Language }
            catch {
                Add-FpsJournalEntry -Journal $journal -Id $state.RowId -Phase apply -Outcome failed -Reason 'apply-error'
                $row = New-FpsApplyRow -RowId $state.RowId -Status failed -Reason 'apply-error' -Language $Language -Detail $_.Exception.Message
            }
            & $add $row
            if ($row.Status -ceq 'fixed' -and $state.Entry.Data.PSObject.Properties['restart'] -and $state.Entry.Data.restart -ceq 'reboot') {
                $reboot = $true
            }
        }
        foreach ($state in $order.Cyclic) {
            Add-FpsJournalEntry -Journal $journal -Id $state.RowId -Phase apply -Outcome failed -Reason 'after-cycle'
            & $add (New-FpsApplyRow -RowId $state.RowId -Status failed -Reason 'after-cycle' -Language $Language)
        }
    }

    [pscustomobject]@{
        Stopped            = [bool]$stopReason
        StopReason         = $stopReason
        StopMessage        = if ($stopReason) { Get-FpsReasonText -Code $stopReason -Language $Language } else { $null }
        RestorePointState  = $restoreState
        RestorePointReason = $restoreReason
        RestorePoint       = $restore
        RebootNeeded       = $reboot
        Rows               = $results.ToArray()
        Journal            = $journal.ToArray()
    }
}

function Invoke-FpsRevertRow {
    # Runs the revert command of one runnable state and reads the row again.
    param($State, $Journal, [string]$Language)

    $data = $State.Entry.Data
    if (-not $data.PSObject.Properties['revert']) {
        # A guard row: its target is the default, so there is nothing to undo.
        Add-FpsJournalEntry -Journal $Journal -Id $State.RowId -Phase revert -Outcome skipped -Reason 'no-revert'
        return New-FpsApplyRow -RowId $State.RowId -Status skipped -Reason 'no-revert' -Language $Language
    }

    $clock = [Diagnostics.Stopwatch]::StartNew()
    $failure = Invoke-FpsRowCommand -State $State -Name revert -ErrorReason 'revert-error'
    $clock.Stop()
    if ($failure) {
        Add-FpsJournalEntry -Journal $Journal -Id $State.RowId -Phase revert -Outcome failed -DurationMs $clock.ElapsedMilliseconds -Reason $failure.Reason
        return New-FpsApplyRow -RowId $State.RowId -Status failed -Reason $failure.Reason -Language $Language -Detail $failure.Detail
    }
    Add-FpsJournalEntry -Journal $Journal -Id $State.RowId -Phase revert -Outcome ok -DurationMs $clock.ElapsedMilliseconds

    $clock = [Diagnostics.Stopwatch]::StartNew()
    $again = Read-FpsRowAgain -State $State
    $clock.Stop()
    if ($null -eq $again.Read) {
        Add-FpsJournalEntry -Journal $Journal -Id $State.RowId -Phase verify -Outcome failed -DurationMs $clock.ElapsedMilliseconds -Reason 'revert-unreadable'
        return New-FpsApplyRow -RowId $State.RowId -Status failed -Reason 'revert-unreadable' -Language $Language -Detail $again.Detail
    }
    if ($again.Equal) {
        # No earlier value is stored, so this is not called a failure: the
        # default the revert wrote can be the very value the row recommends.
        Add-FpsJournalEntry -Journal $Journal -Id $State.RowId -Phase verify -Outcome ok -DurationMs $clock.ElapsedMilliseconds -Reason 'revert-no-change'
        return New-FpsApplyRow -RowId $State.RowId -Status unchanged -Reason 'revert-no-change' -Language $Language -Current $again.Read
    }
    Add-FpsJournalEntry -Journal $Journal -Id $State.RowId -Phase verify -Outcome ok -DurationMs $clock.ElapsedMilliseconds
    New-FpsApplyRow -RowId $State.RowId -Status reverted -Current $again.Read
}

function Invoke-FpsRevert {
    <#
    .SYNOPSIS
      Runs the revert command of each tweak row it is handed and verifies it by
      reading the row again. Rows run in the reverse of the apply order.
    .DESCRIPTION
      Revert writes the default of the row's own domain; no earlier value is
      stored anywhere. It takes the states of class will-fix or already-right
      (the states detect returned before or after an apply); manual,
      not-applicable, unreadable and cleanup rows are left alone. No restore
      point.
    .OUTPUTS
      RebootNeeded, Rows {RowId, Status, Message, Reason, Current, Detail},
      Journal. Status: reverted (the row no longer reads the target),
      unchanged (revert ran, the row still reads the target: revert-no-change),
      skipped (a guard row without a revert command: no-revert), failed
      (revert-error, native-exit, revert-unreadable, no-entry).
    #>
    [CmdletBinding()]
    param(
        [AllowEmptyCollection()][object[]]$Rows = @(),
        [ValidateSet('en', 'tr')][string]$Language = 'en'
    )

    $journal = New-FpsJournal
    $results = New-Object 'System.Collections.Generic.List[object]'
    $reboot = $false

    $tweaks = @($Rows | Where-Object { $null -ne $_ -and ($_.Class -ceq 'will-fix' -or $_.Class -ceq 'already-right') })
    $split = Split-FpsRunnable -States $tweaks -Journal $journal -Phase revert -Language $Language
    foreach ($row in $split.Failed) { $results.Add($row) }

    # Nothing brings a deleted file back: a cleanup row is not a row to revert.
    $order = Get-FpsApplyOrder -States @($split.Runnable | Where-Object { $_.Entry.Data.kind -cne 'cleanup' })
    $states = @($order.Ordered) + @($order.Cyclic)
    [Array]::Reverse($states)
    foreach ($state in $states) {
        $row = Invoke-FpsRevertRow -State $state -Journal $journal -Language $Language
        $results.Add($row)
        if ($row.Status -ceq 'reverted' -and $state.Entry.Data.PSObject.Properties['restart'] -and $state.Entry.Data.restart -ceq 'reboot') {
            $reboot = $true
        }
    }

    [pscustomobject]@{
        RebootNeeded = $reboot
        Rows         = $results.ToArray()
        Journal      = $journal.ToArray()
    }
}
