# Summary: the console screen after detect (decisions D2/D3).
# Windows PowerShell 5.1 compatible; defines functions only. ASCII only: all
# user text lives in strings/en.json and strings/tr.json (UTF-8, read explicitly).
#
# Every Format-* function is pure: it returns lines and prints nothing, so the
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
    # A field of a state: its own property (Title, Steps, Risk, RiskNote, Restart),
    # else the same field on state.Entry.Data (title, steps, risk, riskNote, restart).
    param($State, [ValidateSet('title', 'steps', 'risk', 'riskNote', 'restart')][string]$Name)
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
    $label = $Row.PSObject.Properties['Label']
    $instance = $Row.PSObject.Properties['Instance']
    if ($label -and $label.Value -and -not ($instance -and [string]$label.Value -ceq [string]$instance.Value)) {
        $name = "$name - $($label.Value)"
    }
    $name
}

function Format-FpsFixList {
    # The numbered list of settings to fix: title, a restart tag, and the risk note under it.
    param([object[]]$Rows, $Strings, [string]$Language)
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $width = $Rows.Count.ToString($inv).Length + 2
    for ($n = 0; $n -lt $Rows.Count; $n++) {
        $row = $Rows[$n]
        $name = Get-FpsRowName -Row $row -Language $Language
        if ([string](Get-FpsEntryField -State $row -Name 'restart') -ceq 'reboot') { $name = "$name $($Strings.'summary.restartTag')" }
        $prefix = ($n + 1).ToString($inv).PadLeft($width) + '. '
        Format-FpsWrapped -Text $name -Prefix $prefix
        $note = Get-FpsLocalText -Pair (Get-FpsEntryField -State $row -Name 'riskNote') -Language $Language
        if ($note) { Format-FpsWrapped -Text $note -Prefix ((' ' * $prefix.Length) + '! ') }
    }
}

function Format-FpsSummary {
    <#
    .SYNOPSIS
      Returns the summary lines for a set of detect results.
    .PARAMETER Rows
      States from Get-FpsRowState / Get-FpsState (Class, RowId, Id, Entry).
      Titles and steps come from state.Entry (the catalogue entry), or from
      Title / Steps properties on the state itself.
    .PARAMETER Language
      en or tr.
    #>
    [CmdletBinding()]
    param(
        [AllowEmptyCollection()][object[]]$Rows = @(),
        [ValidateSet('en', 'tr')][string]$Language = 'en'
    )

    $s = Get-FpsStrings -Language $Language
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $Rows = @($Rows | Where-Object { $null -ne $_ })

    # Every state lands in exactly one list, so the counts always add up.
    $right = @($Rows | Where-Object { $_.Class -eq 'already-right' })
    $willFix = @($Rows | Where-Object { $_.Class -eq 'will-fix' })
    $advanced = @($willFix | Where-Object { [string](Get-FpsEntryField -State $_ -Name 'risk') -ceq 'advanced' })
    $fix = @($willFix | Where-Object { [string](Get-FpsEntryField -State $_ -Name 'risk') -cne 'advanced' })
    $manual = @($Rows | Where-Object { $_.Class -eq 'manual' })
    $unreadable = @($Rows | Where-Object { $_.Class -eq 'unreadable' })
    $notApplicable = @($Rows | Where-Object { $_.Class -eq 'not-applicable' })
    $unreadable += @($Rows | Where-Object { @('already-right', 'will-fix', 'manual', 'unreadable', 'not-applicable') -cnotcontains [string]$_.Class })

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
    }

    # Advanced ones stand apart: the one Enter does not apply them.
    if ($advanced.Count -gt 0) {
        $lines.Add('')
        $lines.Add([string]::Format($inv, $s.'summary.advancedHeading', $advanced.Count))
        foreach ($line in @(Format-FpsWrapped -Text $s.'summary.advancedNote')) { $lines.Add($line) }
        foreach ($line in @(Format-FpsFixList -Rows $advanced -Strings $s -Language $Language)) { $lines.Add($line) }
    }

    if ($manual.Count -gt 0) {
        $lines.Add('')
        $lines.Add([string]::Format($inv, $s.'summary.manualHeading', $manual.Count))
        foreach ($line in @(Format-FpsWrapped -Text $s.'summary.manualNote')) { $lines.Add($line) }
        foreach ($row in $manual) {
            $steps = @(Get-FpsLocalList -Pair (Get-FpsEntryField -State $row -Name 'steps') -Language $Language)
            foreach ($line in @(Format-FpsWrapped -Text (Get-FpsRowName -Row $row -Language $Language) -Prefix ' - ')) { $lines.Add($line) }
            if ($steps.Count -eq 0) {
                foreach ($line in @(Format-FpsWrapped -Text $s.manualNoSteps -Prefix '    ')) { $lines.Add($line) }
            }
            for ($n = 0; $n -lt $steps.Count; $n++) {
                $number = ($n + 1).ToString($inv)
                foreach ($line in @(Format-FpsWrapped -Text $steps[$n] -Prefix "    $number. ")) { $lines.Add($line) }
            }
        }
    }

    if ($unreadable.Count -gt 0) {
        $lines.Add('')
        $lines.Add([string]::Format($inv, $s.'summary.unreadableHeading', $unreadable.Count))
        foreach ($line in @(Format-FpsWrapped -Text $s.'summary.unreadableNote')) { $lines.Add($line) }
        foreach ($row in $unreadable) {
            foreach ($line in @(Format-FpsWrapped -Text (Get-FpsRowName -Row $row -Language $Language) -Prefix ' - ')) { $lines.Add($line) }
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
    #>
    param(
        [Parameter(Mandatory)][int]$Count,
        [ValidateSet('en', 'tr')][string]$Language = 'en'
    )
    $s = Get-FpsStrings -Language $Language
    $inv = [Globalization.CultureInfo]::InvariantCulture
    ''
    Format-FpsWrapped -Text $s.'prompt.restore'
    Format-FpsWrapped -Text $s.'prompt.scope'
    ''
    $question = if ($Count -eq 1) { $s.applyPromptOne } else { $s.applyPrompt }
    # 78: Read-Host adds a colon and a space.
    Format-FpsWrapped -Text ([string]::Format($inv, $question, $Count)) -Width 78
}

function Show-FpsSummary {
    <#
    .SYNOPSIS
      Prints the summary lines. The only function here that writes to the host.
    #>
    param(
        [AllowEmptyCollection()][object[]]$Rows = @(),
        [string]$Language
    )
    if (-not $Language) { $Language = Get-FpsLanguage }
    foreach ($line in @(Format-FpsSummary -Rows $Rows -Language $Language)) {
        Write-Host $line
    }
}
