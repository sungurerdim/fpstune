# Summary: the console screen after detect (decisions D2/D3).
# Windows PowerShell 5.1 compatible; defines functions only. ASCII only: all
# user text lives in strings/en.json and strings/tr.json (UTF-8, read explicitly).
#
# Every function here is pure: it returns lines and prints nothing, so the
# screen is tested without a console. Lines are at most 80 columns. They state
# counts and steps only: no percentages and no numeric gain claims (C11).

# A bundle has no folder ($PSScriptRoot is empty): build.ps1 fills FpsEmbeddedStrings.
$script:FpsStringsRoot = if ($PSScriptRoot) { Join-Path $PSScriptRoot 'strings' } else { $null }
$script:FpsEmbeddedStrings = $null

function Get-FpsLanguage {
    <#
    .SYNOPSIS
      'tr' when the UI culture is Turkish, otherwise 'en'. Culture object only.
    #>
    if ((Get-UICulture).TwoLetterISOLanguageName -eq 'tr') { 'tr' } else { 'en' }
}

function Get-FpsStrings {
    <#
    .SYNOPSIS
      Reads strings/<language>.json as UTF-8 (5.1 would read a BOM-less file as ANSI).
      In a bundle it returns the embedded strings instead and reads no file.
    #>
    param([ValidateSet('en', 'tr')][string]$Language = 'en')
    if ($null -ne $script:FpsEmbeddedStrings) { return $script:FpsEmbeddedStrings[$Language] }
    $path = Join-Path $script:FpsStringsRoot "$Language.json"
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    [IO.File]::ReadAllText($path, $utf8) | ConvertFrom-Json
}

function Get-FpsLocalText {
    # Picks the {en,tr} text for a language; falls back to en, then to nothing.
    # A plain string is already the text.
    param($Pair, [string]$Language)
    if ($null -eq $Pair) { return $null }
    if ($Pair -is [string]) { return $Pair }
    $p = $Pair.PSObject.Properties[$Language]
    if ($p -and $p.Value) { return [string]$p.Value }
    $p = $Pair.PSObject.Properties['en']
    if ($p -and $p.Value) { return [string]$p.Value }
    $null
}

function Get-FpsLocalList {
    # The {en,tr} list (manual steps) for a language as strings. A single string is a list of one.
    param($Pair, [string]$Language)
    if ($null -eq $Pair) { return @() }
    if ($Pair -is [string]) { return @($Pair) }
    foreach ($name in @($Language, 'en')) {
        $p = $Pair.PSObject.Properties[$name]
        if (-not $p) { continue }
        $items = @($p.Value | Where-Object { $null -ne $_ -and ([string]$_).Trim().Length -gt 0 } | ForEach-Object { [string]$_ })
        if ($items.Count -gt 0) { return $items }
    }
    @()
}

function Format-FpsWrapped {
    <#
    .SYNOPSIS
      Wraps one text on word boundaries. Pure: returns lines, prints nothing.
    .DESCRIPTION
      The one wrap function: every printed sentence goes through it. The first
      line starts with Prefix; the following lines are indented by its length,
      so the text hangs under itself. Width counts characters, so a Turkish
      letter is one column. A word longer than the room left is split.
    .PARAMETER Width
      The widest line allowed, prefix included. 80 is the console default.
    #>
    param(
        [AllowEmptyString()][string]$Text = '',
        [AllowEmptyString()][string]$Prefix = '',
        [int]$Width = 80
    )
    $room = [Math]::Max(1, $Width - $Prefix.Length)
    $parts = New-Object System.Collections.Generic.List[string]
    $current = ''
    foreach ($item in ($Text -split '\s+')) {
        $word = $item
        if ($word.Length -eq 0) { continue }
        while ($word.Length -gt $room) {
            if ($current.Length -gt 0) { $parts.Add($current); $current = '' }
            $parts.Add($word.Substring(0, $room))
            $word = $word.Substring($room)
        }
        if ($word.Length -eq 0) { continue }
        if ($current.Length -eq 0) { $current = $word }
        elseif ($current.Length + 1 + $word.Length -le $room) { $current = "$current $word" }
        else { $parts.Add($current); $current = $word }
    }
    if ($current.Length -gt 0 -or $parts.Count -eq 0) { $parts.Add($current) }

    $pad = ' ' * $Prefix.Length
    for ($n = 0; $n -lt $parts.Count; $n++) {
        if ($n -eq 0) { ($Prefix + $parts[$n]).TrimEnd() } else { $pad + $parts[$n] }
    }
}

function Get-FpsEntryField {
    # A field of a state: its own property (Title, Steps, Risk, RiskNote, Restart, Gain),
    # else the same field on state.Entry.Data (title, steps, risk, riskNote, restart, gain).
    param($State, [ValidateSet('title', 'steps', 'risk', 'riskNote', 'restart', 'gain')][string]$Name)
    $own = $State.PSObject.Properties[$Name.Substring(0, 1).ToUpperInvariant() + $Name.Substring(1)]
    if ($own -and $null -ne $own.Value) { return $own.Value }
    $entry = $State.PSObject.Properties['Entry']
    if ($entry -and $entry.Value -and $entry.Value.Data) {
        $field = $entry.Value.Data.PSObject.Properties[$Name]
        if ($field) { return $field.Value }
    }
    $null
}

function Get-FpsRowName {
    <#
    .SYNOPSIS
      The name a person sees for a state: its title, then ' - <device label>'
      for a per-device one. Never the instance id (a GUID says nothing).
    .DESCRIPTION
      With no title it falls back to the catalogue id. A label equal to the
      instance id is dropped: Detect uses the id when a device has no label.
    #>
    param([Parameter(Mandatory)]$Row, [ValidateSet('en', 'tr')][string]$Language = 'en')
    $name = Get-FpsLocalText -Pair (Get-FpsEntryField -State $Row -Name 'title') -Language $Language
    if (-not $name) { $name = [string]$Row.Id }
    $label = Get-FpsRowLabel -Row $Row
    if ($label) { $name = "$name - $label" }
    $name
}

function Get-FpsRowLabel {
    # The device label of a per-device state, or nothing. A label equal to the
    # instance id is no label: Detect uses the id when a device reports none.
    param([Parameter(Mandatory)]$Row)
    $label = $Row.PSObject.Properties['Label']
    $instance = $Row.PSObject.Properties['Instance']
    if ($label -and $label.Value -and -not ($instance -and [string]$label.Value -ceq [string]$instance.Value)) { [string]$label.Value }
}

function Get-FpsRowGame {
    <#
    .SYNOPSIS
      The game or launcher whose file a state's row writes, or $null: the
      <title> of a row under tweaks/game_<title>, else the row's game field
      (a launcher row lives in another folder).
    #>
    param([Parameter(Mandatory)]$State)
    if ([string]$State.Id -cmatch '^game_([a-z0-9]+):') { return $Matches[1] }
    $entry = $State.PSObject.Properties['Entry']
    if ($entry -and $entry.Value -and $entry.Value.Data -and $entry.Value.Data.PSObject.Properties['game']) { return [string]$entry.Value.Data.game }
    $null
}

function Split-FpsByRisk {
    <#
    .SYNOPSIS
      The one place that decides what the first Enter covers (decision D-27).
    .DESCRIPTION
      Default: risk safe, low or moderate. Advanced: everything else, so a row
      with an unknown or missing risk is never applied by the first Enter.
    #>
    param([AllowEmptyCollection()][object[]]$Rows = @())
    $default = @($Rows | Where-Object { 'safe', 'low', 'moderate' -ccontains [string](Get-FpsEntryField -State $_ -Name 'risk') })
    $advanced = @($Rows | Where-Object { 'safe', 'low', 'moderate' -cnotcontains [string](Get-FpsEntryField -State $_ -Name 'risk') })
    [pscustomobject]@{ Default = $default; Advanced = $advanced }
}

function Format-FpsSize {
    <#
    .SYNOPSIS
      A measured byte count as text: GB with one decimal, whole MB, or 'under
      1 MB'. Invariant digits, so it reads the same under every culture.
    #>
    param([Parameter(Mandatory)][long]$Bytes, [ValidateSet('en', 'tr')][string]$Language = 'en')
    $s = Get-FpsStrings -Language $Language
    $inv = [Globalization.CultureInfo]::InvariantCulture
    if ($Bytes -ge 1GB) { return [string]::Format($inv, $s.'size.gb', ($Bytes / 1GB).ToString('0.0', $inv)) }
    if ($Bytes -ge 1MB) { return [string]::Format($inv, $s.'size.mb', [Math]::Floor($Bytes / 1MB).ToString('0', $inv)) }
    [string]$s.'size.small'
}

# The order the gain kinds are listed in; the schema's gain enum holds the same nine.
$script:FpsGainOrder = @('fps', 'latency', 'thermal', 'network', 'ram', 'disk', 'privacy', 'security', 'experience')

function Get-FpsGainCounts {
    <#
    .SYNOPSIS
      How many of the states serve each gain kind: Kind and Count, in the
      fixed order, kinds at zero left out. Pure.
    .DESCRIPTION
      A state with several kinds counts under each. A cleanup counts under
      disk whatever it lists. The kinds say what a setting is for; they are
      never a measured result (C11).
    #>
    param([AllowEmptyCollection()][object[]]$Rows = @())
    $counts = @{}
    foreach ($row in @($Rows | Where-Object { $null -ne $_ })) {
        $kinds = @(Get-FpsEntryField -State $row -Name 'gain' | Where-Object { $_ } | ForEach-Object { [string]$_ })
        $class = $row.PSObject.Properties['Class']
        if ($class -and [string]$class.Value -ceq 'cleanup' -and $kinds -cnotcontains 'disk') { $kinds += 'disk' }
        foreach ($kind in @($kinds | Select-Object -Unique)) { $counts[$kind] = 1 + [int]$counts[$kind] }
    }
    foreach ($kind in $script:FpsGainOrder) {
        if ($counts.ContainsKey($kind)) { [pscustomobject]@{ Kind = $kind; Count = [int]$counts[$kind] } }
    }
}

function Get-FpsCategoryGroups {
    <#
    .SYNOPSIS
      The states under the display name of their category: Name and Rows, in
      the order each category first appears, the states in their own order.
    .DESCRIPTION
      The category is the folder part of the catalogue id; its display name
      is the string category.<folder>, else the folder name itself.
    #>
    param([AllowEmptyCollection()][object[]]$Rows = @(), $Strings)
    $groups = [ordered]@{}
    foreach ($row in $Rows) {
        $folder = ([string]$row.Id).Split(':')[0]
        if (-not $groups.Contains($folder)) { $groups[$folder] = New-Object System.Collections.Generic.List[object] }
        $groups[$folder].Add($row)
    }
    foreach ($folder in $groups.Keys) {
        $name = $Strings.PSObject.Properties["category.$folder"]
        $name = if ($name -and $name.Value) { [string]$name.Value } else { $folder }
        [pscustomobject]@{ Name = $name; Rows = $groups[$folder].ToArray() }
    }
}

function Format-FpsFixList {
    # The settings to fix, under the name of their category: a number that
    # runs on through the categories, the title, a restart tag, and the risk
    # note under it.
    param([object[]]$Rows, $Strings, [string]$Language)
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $width = $Rows.Count.ToString($inv).Length + 3
    $n = 0
    foreach ($group in @(Get-FpsCategoryGroups -Rows $Rows -Strings $Strings)) {
        Format-FpsWrapped -Text $group.Name -Prefix ' '
        foreach ($row in $group.Rows) {
            $n++
            $name = Get-FpsRowName -Row $row -Language $Language
            if ([string](Get-FpsEntryField -State $row -Name 'restart') -ceq 'reboot') { $name = "$name $($Strings.'summary.restartTag')" }
            # A cleanup shows the size its detect measured; none when it is not known.
            $bytes = [long]0
            if ($row.Class -ceq 'cleanup' -and [long]::TryParse([string]$row.Current, [Globalization.NumberStyles]::AllowLeadingSign, $inv, [ref]$bytes) -and $bytes -gt 0) {
                $name = "$name ($(Format-FpsSize -Bytes $bytes -Language $Language))"
            }
            $prefix = $n.ToString($inv).PadLeft($width) + '. '
            Format-FpsWrapped -Text $name -Prefix $prefix
            $note = Get-FpsLocalText -Pair (Get-FpsEntryField -State $row -Name 'riskNote') -Language $Language
            if ($note) { Format-FpsWrapped -Text $note -Prefix ((' ' * $prefix.Length) + '! ') }
        }
    }
}

function Format-FpsManualSteps {
    <#
    .SYNOPSIS
      The steps of every manual state, numbered, for the end of a run. Pure:
      returns lines; none when no state is manual.
    .DESCRIPTION
      The summary lists these by title only, so the list of what Enter fixes
      stays on one screen. The steps come last, when the user has the time.
    #>
    param(
        [AllowEmptyCollection()][object[]]$Rows = @(),
        [ValidateSet('en', 'tr')][string]$Language = 'en'
    )
    $s = Get-FpsStrings -Language $Language
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $manual = @($Rows | Where-Object { $null -ne $_ -and $_.Class -ceq 'manual' })
    if ($manual.Count -eq 0) { return }
    ''
    [string]::Format($inv, $s.'summary.manualHeading', $manual.Count)
    Format-FpsWrapped -Text $s.'manual.stepsNote'
    foreach ($row in $manual) {
        $steps = @(Get-FpsLocalList -Pair (Get-FpsEntryField -State $row -Name 'steps') -Language $Language)
        Format-FpsWrapped -Text (Get-FpsRowName -Row $row -Language $Language) -Prefix ' - '
        if ($steps.Count -eq 0) { Format-FpsWrapped -Text $s.manualNoSteps -Prefix '    ' }
        for ($n = 0; $n -lt $steps.Count; $n++) {
            Format-FpsWrapped -Text $steps[$n] -Prefix "    $(($n + 1).ToString($inv)). "
        }
    }
}

function Format-FpsSummary {
    <#
    .SYNOPSIS
      Returns the summary lines for a set of detect results.
    .PARAMETER Rows
      States from Get-FpsRowState / Get-FpsState (Class, RowId, Id, Entry).
      Titles come from state.Entry (the catalogue entry), or from a Title
      property on the state itself. States that are already right, not on
      this PC or unreadable are counts only; the others are listed by title
      under the display name of their category.
    .PARAMETER Language
      en or tr.
    .PARAMETER RunningGames
      The games and launchers that run now (Get-FpsRunningGames). Each one
      with a setting to fix gets one line: Apply leaves its settings alone.
    #>
    [CmdletBinding()]
    param(
        [AllowEmptyCollection()][object[]]$Rows = @(),
        [ValidateSet('en', 'tr')][string]$Language = 'en',
        [AllowEmptyCollection()][string[]]$RunningGames = @()
    )

    $s = Get-FpsStrings -Language $Language
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $Rows = @($Rows | Where-Object { $null -ne $_ })

    # Every state lands in exactly one list, so the counts always add up.
    $right = @($Rows | Where-Object { $_.Class -eq 'already-right' })
    # A cleanup of the default set is fixed by the same Enter, so it is listed with them.
    $willFix = @($Rows | Where-Object { $_.Class -ceq 'will-fix' -or $_.Class -ceq 'cleanup' })
    $byRisk = Split-FpsByRisk -Rows $willFix
    $advanced = @($byRisk.Advanced)
    $fix = @($byRisk.Default)
    $manual = @($Rows | Where-Object { $_.Class -eq 'manual' })
    $unreadable = @($Rows | Where-Object { $_.Class -eq 'unreadable' })
    $notApplicable = @($Rows | Where-Object { $_.Class -eq 'not-applicable' })
    $unreadable += @($Rows | Where-Object { @('already-right', 'will-fix', 'cleanup', 'manual', 'unreadable', 'not-applicable') -cnotcontains [string]$_.Class })

    $lines = New-Object System.Collections.Generic.List[string]
    $checked = if ($Rows.Count -eq 1) { $s.'summary.checkedOne' } else { $s.'summary.checkedMany' }
    $lines.Add([string]::Format($inv, $checked, $Rows.Count))

    # One count per class. Every state is in exactly one of them, so they add up to
    # the number checked. A class at 0 is left out, except the first two.
    $counts = @(
        @{ Label = $s.'summary.right'; Count = $right.Count; Always = $true }
        @{ Label = $s.'summary.fix'; Count = $fix.Count; Always = $true }
        @{ Label = $s.'summary.advanced'; Count = $advanced.Count }
        @{ Label = $s.'summary.manual'; Count = $manual.Count }
        @{ Label = $s.'summary.notApplicable'; Count = $notApplicable.Count }
        @{ Label = $s.'summary.unreadable'; Count = $unreadable.Count }
    )
    $labelWidth = 0
    foreach ($item in $counts) { $labelWidth = [Math]::Max($labelWidth, ([string]$item.Label).Length) }
    foreach ($item in $counts) {
        if ($item.Count -eq 0 -and -not $item.Always) { continue }
        $lines.Add('  ' + ([string]$item.Label).PadRight($labelWidth) + $item.Count.ToString($inv).PadLeft(6))
    }

    if ($fix.Count -gt 0) {
        $lines.Add('')
        $lines.Add([string]::Format($inv, $s.'summary.fixHeading', $fix.Count))
        foreach ($line in @(Format-FpsFixList -Rows $fix -Strings $s -Language $Language)) { $lines.Add($line) }
        # What these fixes are for, by gain kind: a count of settings, never a result (C11).
        $kinds = @(Get-FpsGainCounts -Rows $fix | ForEach-Object { "$($s."gain.$($_.Kind)") ($($_.Count.ToString($inv)))" })
        if ($kinds.Count -gt 0) {
            foreach ($line in @(Format-FpsWrapped -Text ([string]::Format($inv, $s.'summary.gainLine', ($kinds -join ', '))))) { $lines.Add($line) }
        }
    }

    # Advanced ones stand apart: the one Enter does not apply them.
    if ($advanced.Count -gt 0) {
        $lines.Add('')
        $lines.Add([string]::Format($inv, $s.'summary.advancedHeading', $advanced.Count))
        foreach ($line in @(Format-FpsWrapped -Text $s.'summary.advancedNote')) { $lines.Add($line) }
        foreach ($line in @(Format-FpsFixList -Rows $advanced -Strings $s -Language $Language)) { $lines.Add($line) }
    }

    # One line per running game or launcher: its settings are skipped (#113).
    $first = $true
    foreach ($game in @($RunningGames | Where-Object { $_ } | Select-Object -Unique)) {
        $held = @($willFix | Where-Object { (Get-FpsRowGame -State $_) -ceq $game }).Count
        if ($held -eq 0) { continue }
        if ($first) { $lines.Add(''); $first = $false }
        $name = $s.PSObject.Properties["category.game_$game"]
        $name = if ($name -and $name.Value) { [string]$name.Value } else { $game }
        foreach ($line in @(Format-FpsWrapped -Text ([string]::Format($inv, $s.'summary.gameRunning', $name, $held)))) { $lines.Add($line) }
    }

    # By title only: the steps are printed at the end (Format-FpsManualSteps).
    if ($manual.Count -gt 0) {
        $lines.Add('')
        $lines.Add([string]::Format($inv, $s.'summary.manualHeading', $manual.Count))
        foreach ($line in @(Format-FpsWrapped -Text $s.'summary.manualNote')) { $lines.Add($line) }
        foreach ($group in @(Get-FpsCategoryGroups -Rows $manual -Strings $s)) {
            foreach ($line in @(Format-FpsWrapped -Text $group.Name -Prefix ' ')) { $lines.Add($line) }
            foreach ($row in $group.Rows) {
                foreach ($line in @(Format-FpsWrapped -Text (Get-FpsRowName -Row $row -Language $Language) -Prefix '   - ')) { $lines.Add($line) }
            }
        }
    }

    $lines.ToArray()
}

function Format-FpsPrompt {
    <#
    .SYNOPSIS
      The lines before the one Enter. Pure: returns lines, prints nothing.
    .DESCRIPTION
      Says that a restore point is made when Windows allows it, what Enter
      fixes and that nothing else is changed. The last line is the question
      and has no end mark: pass it to Read-Host, which adds ': '. Print the
      lines before it as they are.
    .PARAMETER Count
      How many settings the Enter fixes (the will-fix ones that are not advanced).
    .PARAMETER NoRestorePoint
      No restore point can be made: the restore sentence is left out and the
      question says the Enter goes on without one.
    .PARAMETER MeasureFirst
      The bundle carries the doctor: one more line says how to measure the
      game before anything is fixed (decision D-41).
    #>
    param(
        [Parameter(Mandatory)][int]$Count,
        [ValidateSet('en', 'tr')][string]$Language = 'en',
        [switch]$NoRestorePoint,
        [switch]$MeasureFirst
    )
    $s = Get-FpsStrings -Language $Language
    $inv = [Globalization.CultureInfo]::InvariantCulture
    ''
    if (-not $NoRestorePoint) { Format-FpsWrapped -Text $s.'prompt.restore' }
    Format-FpsWrapped -Text $s.'prompt.scope'
    if ($MeasureFirst) { Format-FpsWrapped -Text ([string]::Format($inv, [string]$s.'prompt.measureFirst', [string]$s.'doctor.word')) }
    ''
    $question = if ($Count -eq 1) { $s.applyPromptOne } else { $s.applyPrompt }
    if ($NoRestorePoint) { $question = $s.'prompt.noRestore' }
    # 78: Read-Host adds a colon and a space.
    Format-FpsWrapped -Text ([string]::Format($inv, $question, $Count)) -Width 78
}

function Format-FpsHeader {
    <#
    .SYNOPSIS
      The first lines of a run, printed before any work. Pure: returns lines.
    .PARAMETER Version
      The release tag, e.g. v1.0.0. Left out when empty.
    .PARAMETER SiteUrl
      The catalogue site. Left out when empty; on its own line when the
      first line would pass 80 columns.
    #>
    param(
        [AllowEmptyString()][string]$Version = '',
        [AllowEmptyString()][string]$SiteUrl = '',
        [ValidateSet('en', 'tr')][string]$Language = 'en'
    )
    $s = Get-FpsStrings -Language $Language
    $first = 'fpstune'
    if ($Version) { $first = "$first $Version" }
    $first = "$first   $($s.'header.tagline')"
    if ($SiteUrl -and ($first.Length + 3 + $SiteUrl.Length) -le 80) { $first = "$first   $SiteUrl"; $SiteUrl = '' }
    $first
    if ($SiteUrl) { Format-FpsWrapped -Text $SiteUrl }
    Format-FpsWrapped -Text $s.'header.nothingYet'
    ''
    Format-FpsWrapped -Text $s.'header.checking'
}

function Format-FpsRestorePoint {
    <#
    .SYNOPSIS
      One line for the restore point: 'taking' before it is made (it can take
      a while, so the screen must not be silent), 'done' after. Pure.
    #>
    param(
        [Parameter(Mandatory)][ValidateSet('taking', 'done')][string]$Stage,
        [ValidateSet('en', 'tr')][string]$Language = 'en'
    )
    $s = Get-FpsStrings -Language $Language
    $text = if ($Stage -ceq 'taking') { $s.'progress.restoreTaking' } else { $s.'progress.restoreDone' }
    Format-FpsWrapped -Text $text
}

function Format-FpsProgressLine {
    <#
    .SYNOPSIS
      The line(s) for one setting as it finishes: ' [ 3/14] ok   <text>'. Pure.
    .DESCRIPTION
      The status is a word, so it reads the same with no colour. Text and
      Detail wrap under the text column.
    .PARAMETER Text
      The setting's own 'fixed' sentence when it was fixed, else its name
      (Get-FpsRowName).
    .PARAMETER Detail
      An optional second sentence, e.g. the reason it was not fixed.
    #>
    param(
        [Parameter(Mandatory)][int]$Index,
        [Parameter(Mandatory)][int]$Total,
        [Parameter(Mandatory)][ValidateSet('fixed', 'failed', 'skipped')][string]$Status,
        [AllowEmptyString()][string]$Text = '',
        [AllowEmptyString()][string]$Detail = '',
        [ValidateSet('en', 'tr')][string]$Language = 'en'
    )
    $s = Get-FpsStrings -Language $Language
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $words = @{ fixed = [string]$s.statusFixed; failed = [string]$s.statusFailed; skipped = [string]$s.statusSkipped }
    $wordWidth = 0
    foreach ($word in $words.Values) { $wordWidth = [Math]::Max($wordWidth, $word.Length) }
    $of = $Total.ToString($inv)
    $prefix = ' [' + $Index.ToString($inv).PadLeft($of.Length) + '/' + $of + '] ' + $words[$Status].PadRight($wordWidth + 2)
    Format-FpsWrapped -Text $Text -Prefix $prefix
    if ($Detail) { Format-FpsWrapped -Text $Detail -Prefix (' ' * $prefix.Length) }
}

function Format-FpsClosing {
    <#
    .SYNOPSIS
      The last lines of a run: totals, what was not fixed, the restart line,
      how to undo, the site. Pure: returns lines.
    .DESCRIPTION
      With nothing fixed, failed or skipped it returns the one line that says
      there was nothing to fix, so a run never ends in silence.
    .PARAMETER FailedNames
      One entry per setting that was not fixed, already as text, e.g.
      '<Get-FpsRowName> (<id>)': the id belongs here, for a bug report.
    .PARAMETER FixedRows
      The states that were fixed in this run. They are counted by gain kind
      under the totals: what the settings are for, never a measured result.
    .PARAMETER NoRestorePoint
      No restore point was made in this run, so the undo line does not name
      System Restore.
    .PARAMETER SiteUrl
      The catalogue site, where each setting has its revert command. Left out when empty.
    #>
    param(
        [int]$Fixed = 0,
        [int]$Failed = 0,
        [int]$Skipped = 0,
        [AllowEmptyCollection()][string[]]$FailedNames = @(),
        [AllowEmptyCollection()][object[]]$FixedRows = @(),
        [switch]$RebootNeeded,
        [switch]$NoRestorePoint,
        [AllowEmptyString()][string]$SiteUrl = '',
        [ValidateSet('en', 'tr')][string]$Language = 'en'
    )
    $s = Get-FpsStrings -Language $Language
    $inv = [Globalization.CultureInfo]::InvariantCulture
    ''
    if (($Fixed + $Failed + $Skipped) -eq 0) {
        Format-FpsWrapped -Text $s.'closing.nothing'
        return
    }
    $done = if ($Skipped -gt 0) { $s.'closing.doneSkipped' } else { $s.'closing.done' }
    Format-FpsWrapped -Text ([string]::Format($inv, $done, $Fixed, $Failed, $Skipped))
    $gains = @(Get-FpsGainCounts -Rows $FixedRows)
    if ($gains.Count -gt 0) {
        Format-FpsWrapped -Text $s.'closing.gainHeading'
        foreach ($gain in $gains) {
            $form = if ($gain.Count -eq 1) { $s.'closing.gainOne' } else { $s.'closing.gainMany' }
            Format-FpsWrapped -Text ([string]::Format($inv, $form, $s."gain.$($gain.Kind)", $gain.Count)) -Prefix '  '
        }
    }
    foreach ($name in $FailedNames) {
        Format-FpsWrapped -Text ([string]::Format($inv, $s.'closing.failedName', $name))
    }
    if ($RebootNeeded) { Format-FpsWrapped -Text $s.applyReboot }
    if ($Fixed -gt 0) {
        $undo = if ($SiteUrl) { $s.'closing.undo' } else { $s.'closing.undoNoSite' }
        if ($NoRestorePoint) { $undo = $s.'closing.undoNoPoint' }
        Format-FpsWrapped -Text $undo
    }
    if ($SiteUrl) { Format-FpsWrapped -Text ([string]::Format($inv, $s.'closing.site', $SiteUrl)) }
}

function Format-FpsClosingMenu {
    <#
    .SYNOPSIS
      The one question a run ends with: what else can be done, and how to
      finish. Pure: returns lines; the last one is the question for Read-Host,
      which adds ': '. Nothing when nothing is offered.
    .DESCRIPTION
      One line per offered choice: the word to type, then what it does. The
      descriptions start in one column, so the words read as a list.
    .PARAMETER Seconds
      How long the doctor measures, said in its choice.
    #>
    param(
        [switch]$Copy,
        [switch]$Clean,
        [switch]$Doctor,
        [int]$Seconds = 60,
        [ValidateSet('en', 'tr')][string]$Language = 'en'
    )
    $s = Get-FpsStrings -Language $Language
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $choices = @(
        if ($Copy) { , @([string]$s.'main.copyWord', [string]$s.'menu.copy') }
        if ($Clean) { , @([string]$s.'main.cleanWord', [string]$s.'menu.clean') }
        if ($Doctor) { , @([string]$s.'doctor.word', [string]::Format($inv, $s.'menu.doctor', $Seconds)) }
    )
    if ($choices.Count -eq 0) { return }
    $width = 0
    foreach ($choice in $choices) { $width = [Math]::Max($width, $choice[0].Length) }
    ''
    Format-FpsWrapped -Text $s.'menu.heading'
    foreach ($choice in $choices) { Format-FpsWrapped -Text $choice[1] -Prefix ('  ' + $choice[0].PadRight($width) + '  ') }
    # 78: Read-Host adds a colon and a space.
    Format-FpsWrapped -Text $s.'menu.question' -Width 78
}

function Format-FpsReport {
    <#
    .SYNOPSIS
      The run as plain text for the clipboard (#130 U3). Pure: returns lines.
    .DESCRIPTION
      Totals, then every changed setting by name and id with the command that
      undoes it, then what was not fixed and what was skipped with the reason
      sentence and its code, then the settings that could not be read. Lines
      are not wrapped: a command must stay in one piece. It carries no value
      that was read from the PC and no error text; the one machine fact is
      the device id a per-device undo command takes as $Instance.
    .PARAMETER Results
      One per setting Apply was handed: State (the detect state), Status
      (fixed, failed, skipped) and Reason (a code, or nothing).
    .PARAMETER Unreadable
      The states detect could not read.
    #>
    param(
        [AllowEmptyCollection()][object[]]$Results = @(),
        [AllowEmptyCollection()][object[]]$Unreadable = @(),
        [AllowEmptyString()][string]$Version = '',
        [switch]$RebootNeeded,
        [ValidateSet('en', 'tr')][string]$Language = 'en'
    )
    $s = Get-FpsStrings -Language $Language
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $by = @{ fixed = @(); failed = @(); skipped = @() }
    foreach ($result in @($Results | Where-Object { $null -ne $_ })) { $by[[string]$result.Status] += $result }
    $name = { param($State) "$(Get-FpsRowName -Row $State -Language $Language) ($($State.Id))" }

    $product = 'fpstune'
    if ($Version) { $product = "$product $Version" }
    [string]::Format($inv, $s.'report.heading', $product)
    $done = if ($by.skipped.Count -gt 0) { $s.'closing.doneSkipped' } else { $s.'closing.done' }
    [string]::Format($inv, $done, $by.fixed.Count, $by.failed.Count, $by.skipped.Count)
    if ($RebootNeeded) { [string]$s.applyReboot }

    if ($by.fixed.Count -gt 0) {
        ''
        [string]::Format($inv, $s.'report.fixed', $by.fixed.Count)
        foreach ($result in $by.fixed) {
            $state = $result.State
            $data = $state.Entry.Data
            " - $(& $name $state)"
            if ([string]$data.kind -ceq 'cleanup') { "   $($s.'report.cleanupNoUndo')" }
            elseif ($data.PSObject.Properties['revert'] -and $data.revert) {
                if ($null -ne $state.Instance) { '   ' + [string]::Format($inv, $s.'report.instance', [string]$state.Instance) }
                '   ' + [string]::Format($inv, $s.'report.undo', [string]$data.revert)
            }
            else { "   $($s.'apply.reason.no-revert')" }
        }
    }
    foreach ($status in 'failed', 'skipped') {
        if ($by[$status].Count -eq 0) { continue }
        ''
        [string]::Format($inv, $s."report.$status", $by[$status].Count)
        foreach ($result in $by[$status]) {
            $line = " - $(& $name $result.State)"
            if ($result.Reason) {
                $text = $s.PSObject.Properties["apply.reason.$($result.Reason)"]
                $line += ':'
                if ($text -and $text.Value) { $line += " $($text.Value)" }
                $line += " [$($result.Reason)]"
            }
            $line
        }
    }
    $Unreadable = @($Unreadable | Where-Object { $null -ne $_ })
    if ($Unreadable.Count -gt 0) {
        ''
        [string]::Format($inv, $s.'report.unreadable', $Unreadable.Count)
        foreach ($state in $Unreadable) { " - $(& $name $state)" }
    }
}

# ---- The cleanup screen (#133 K1): pure formatters and the one chooser ----

# The order the groups are shown in; the schema's group enum holds the same eight.
$script:FpsCleanupGroupOrder = @('system', 'windows-update', 'logs', 'browsers', 'launchers', 'games', 'developer', 'containers')

function Get-FpsCleanupBytes {
    # The bytes a cleanup state's detect measured; 0 when they are not known beforehand.
    param($State)
    $bytes = [long]0
    if ([long]::TryParse([string]$State.Current, [Globalization.NumberStyles]::AllowLeadingSign, [Globalization.CultureInfo]::InvariantCulture, [ref]$bytes) -and $bytes -gt 0) { return $bytes }
    [long]0
}

function Get-FpsCleanupGroups {
    <#
    .SYNOPSIS
      The cleanup states by group, in the fixed order: Key, Rows and Bytes
      (the sum of what was measured in the group). Groups with no state are
      left out, so a group's number is its place in this list. Pure.
    .DESCRIPTION
      Only states of class cleanup count (something to remove was found). A
      row whose group is missing or unknown lands in the first group, so no
      row can drop off the screen.
    #>
    param([AllowEmptyCollection()][object[]]$Rows = @())
    $found = @{}
    foreach ($row in @($Rows | Where-Object { $null -ne $_ -and $_.Class -ceq 'cleanup' })) {
        $key = [string](Get-FpsCleanupField -State $row -Name 'group')
        if ($script:FpsCleanupGroupOrder -cnotcontains $key) { $key = $script:FpsCleanupGroupOrder[0] }
        if (-not $found.ContainsKey($key)) { $found[$key] = New-Object System.Collections.Generic.List[object] }
        $found[$key].Add($row)
    }
    foreach ($key in $script:FpsCleanupGroupOrder) {
        if (-not $found.ContainsKey($key)) { continue }
        $bytes = [long]0
        foreach ($row in $found[$key]) { $bytes += Get-FpsCleanupBytes -State $row }
        [pscustomobject]@{ Key = $key; Rows = $found[$key].ToArray(); Bytes = $bytes }
    }
}

function Get-FpsCleanupField {
    # A cleanup field of a state's row (group, default, caution), or $null.
    param($State, [string]$Name)
    $entry = $State.PSObject.Properties['Entry']
    if ($entry -and $entry.Value -and $entry.Value.Data) {
        $field = $entry.Value.Data.PSObject.Properties[$Name]
        if ($field) { return $field.Value }
    }
    $null
}

function Format-FpsCleanupScreen {
    <#
    .SYNOPSIS
      What can be removed, by group, with the size measured for each item.
      Pure: returns lines.
    .DESCRIPTION
      A group has a number, its name and the sum of its measured sizes. An
      item is marked * when it is in the basic set (default: true), ! when it
      carries a caution and so has its own question, - otherwise. No size is
      shown that detect did not measure (C11).
    #>
    param(
        [AllowEmptyCollection()][object[]]$Rows = @(),
        [ValidateSet('en', 'tr')][string]$Language = 'en'
    )
    $s = Get-FpsStrings -Language $Language
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $groups = @(Get-FpsCleanupGroups -Rows $Rows)
    $count = 0
    foreach ($group in $groups) { $count += $group.Rows.Count }
    $marks = @{}
    ''
    [string]::Format($inv, $s.'cleanup.heading', $count)
    Format-FpsWrapped -Text $s.'cleanup.note'
    for ($n = 0; $n -lt $groups.Count; $n++) {
        $group = $groups[$n]
        $name = [string]$s."cleanup.group.$($group.Key)"
        if ($group.Bytes -gt 0) { $name = "$name ($(Format-FpsSize -Bytes $group.Bytes -Language $Language))" }
        Format-FpsWrapped -Text $name -Prefix (' ' + ($n + 1).ToString($inv) + '. ')
        foreach ($row in $group.Rows) {
            $mark = '-'
            if (Get-FpsCleanupField -State $row -Name 'caution') { $mark = '!' }
            elseif ((Get-FpsCleanupField -State $row -Name 'default') -eq $true) { $mark = '*' }
            $marks[$mark] = $true
            $text = Get-FpsRowName -Row $row -Language $Language
            $bytes = Get-FpsCleanupBytes -State $row
            if ($bytes -gt 0) { $text = "$text ($(Format-FpsSize -Bytes $bytes -Language $Language))" }
            Format-FpsWrapped -Text $text -Prefix "    $mark "
        }
    }
    if ($marks.ContainsKey('*')) { Format-FpsWrapped -Text $s.'cleanup.legendBasic' -Prefix '  ' }
    if ($marks.ContainsKey('!')) { Format-FpsWrapped -Text $s.'cleanup.legendCaution' -Prefix '  ' }
}

function Format-FpsCleanupPrompt {
    <#
    .SYNOPSIS
      The choices under the cleanup screen. Pure: returns lines; the last one
      is the question for Read-Host, which adds ': '.
    .DESCRIPTION
      A group number, the word for the basic set (left out when no item of
      it has anything to remove) and the word for everything.
    #>
    param(
        [AllowEmptyCollection()][object[]]$Rows = @(),
        [ValidateSet('en', 'tr')][string]$Language = 'en'
    )
    $s = Get-FpsStrings -Language $Language
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $groups = @(Get-FpsCleanupGroups -Rows $Rows)
    $basic = @($groups | ForEach-Object { $_.Rows } | Where-Object { (Get-FpsCleanupField -State $_ -Name 'default') -eq $true })
    ''
    Format-FpsWrapped -Text $s.'cleanup.choose'
    $option = if ($groups.Count -eq 1) { $s.'cleanup.optionGroupOne' } else { $s.'cleanup.optionGroupMany' }
    Format-FpsWrapped -Text ([string]::Format($inv, $option, $groups.Count)) -Prefix '  '
    if ($basic.Count -gt 0) { Format-FpsWrapped -Text ([string]::Format($inv, $s.'cleanup.optionBasic', $s.'cleanup.wordBasic')) -Prefix '  ' }
    Format-FpsWrapped -Text ([string]::Format($inv, $s.'cleanup.optionAll', $s.'cleanup.wordAll')) -Prefix '  '
    # 78: Read-Host adds a colon and a space.
    Format-FpsWrapped -Text $s.'cleanup.question' -Width 78
}

function Select-FpsCleanup {
    <#
    .SYNOPSIS
      The cleanup states an answer chooses, in screen order; none for any
      other answer. Pure.
    .DESCRIPTION
      A whole number is that group; the basic word is the default set; the
      all word is every listed item. It only chooses: an item with a caution
      is still asked about by the caller, one question each.
    #>
    param(
        [AllowEmptyCollection()][object[]]$Rows = @(),
        [AllowEmptyString()][string]$Answer = '',
        [ValidateSet('en', 'tr')][string]$Language = 'en'
    )
    $s = Get-FpsStrings -Language $Language
    $groups = @(Get-FpsCleanupGroups -Rows $Rows)
    $text = $Answer.Trim()
    $number = 0
    if ($text -cmatch '^[0-9]{1,2}\z' -and [int]::TryParse($text, [Globalization.NumberStyles]::None, [Globalization.CultureInfo]::InvariantCulture, [ref]$number)) {
        if ($number -ge 1 -and $number -le $groups.Count) { return $groups[$number - 1].Rows }
        return
    }
    $all = @($groups | ForEach-Object { $_.Rows })
    if ([string]::Equals($text, [string]$s.'cleanup.wordAll', [StringComparison]::OrdinalIgnoreCase)) { return $all }
    if ([string]::Equals($text, [string]$s.'cleanup.wordBasic', [StringComparison]::OrdinalIgnoreCase)) {
        return @($all | Where-Object { (Get-FpsCleanupField -State $_ -Name 'default') -eq $true })
    }
}

function Format-FpsCautionPrompt {
    <#
    .SYNOPSIS
      The question of one cleanup item that carries a caution: its name, what
      is lost in plain words, that it cannot be undone, and the word that
      deletes. Pure: returns lines; the last one is for Read-Host.
    .DESCRIPTION
      What is lost is the row's own risk note; a row without one gets the
      sentence of its caution kind.
    #>
    param(
        [Parameter(Mandatory)]$Row,
        [ValidateSet('en', 'tr')][string]$Language = 'en'
    )
    $s = Get-FpsStrings -Language $Language
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $loss = Get-FpsLocalText -Pair (Get-FpsEntryField -State $Row -Name 'riskNote') -Language $Language
    if (-not $loss) { $loss = [string]$s."cleanup.caution.$(Get-FpsCleanupField -State $Row -Name 'caution')" }
    ''
    # 78: Read-Host adds a colon and a space.
    Format-FpsWrapped -Width 78 -Text ([string]::Format($inv, $s.'cleanup.cautionPrompt', (Get-FpsRowName -Row $Row -Language $Language), $loss, $s.'cleanup.noWayBack', $s.'main.advancedWord'))
}

function Format-FpsCleanupClosing {
    <#
    .SYNOPSIS
      The last lines of a cleanup: how many items were cleaned and not
      cleaned, and the total that was measured. Pure: returns lines.
    .PARAMETER FreedBytes
      The sum of the sizes Apply measured, item by item. At 0 no total is
      printed: a total nobody measured is not claimed (C11).
    #>
    param(
        [int]$Cleaned = 0,
        [int]$Failed = 0,
        [long]$FreedBytes = 0,
        [ValidateSet('en', 'tr')][string]$Language = 'en'
    )
    $s = Get-FpsStrings -Language $Language
    $inv = [Globalization.CultureInfo]::InvariantCulture
    ''
    Format-FpsWrapped -Text ([string]::Format($inv, $s.'cleanup.closing', $Cleaned, $Failed))
    if ($FreedBytes -gt 0) { Format-FpsWrapped -Text ([string]::Format($inv, $s.'cleanup.total', (Format-FpsSize -Bytes $FreedBytes -Language $Language))) }
}
