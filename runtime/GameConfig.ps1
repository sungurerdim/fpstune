# GameConfig: the one reader and writer of a game's own config file (#129 G1,
# G2, G3, G5). Windows PowerShell 5.1 compatible; ASCII only; functions only.
#
# This is the one runtime module that writes a file, and Write-FpsGameFile is
# the one function in it that does. Everything else reads.
#
# What a write keeps, because each point is a way a config edit fails unseen:
#   - only the value of a line that exists changes; a key is never added
#   - every other byte stays: encoding, BOM, line endings, unknown lines
#   - the volatile part of a key (the ;hash suffix, the [n] slot) is matched
#     and copied through, never rebuilt (C9)
#   - a value outside the range the line's own // comment states is refused
#   - numbers are read and written in the invariant culture
#   - nothing is written while the game or its launcher runs, or when that
#     cannot be told
#   - the file sits under the user's folders or the game's own folder, and no
#     folder on the way is a symbolic link or a junction; a game folder that
#     is itself one is refused. This is checked when the write is asked for
#     and again right before each step that writes (the read-only flag, the
#     temp file, every replace attempt): a folder swapped for a link in
#     between is not written through
#   - the whole read-modify-write holds one named mutex per file
#
# A read or a write that cannot do its work throws. Detect turns that into
# "unreadable", and Apply into a failed row; nothing is written in either case.
# A locator returns nothing when the game is not there.

# ---- machine seams (tests replace these three) -------------------------------

function Get-FpsGameFolder {
    # A known folder by its Environment.SpecialFolder name, or $null.
    param([Parameter(Mandatory)][string]$Name)
    $path = [Environment]::GetFolderPath([Environment+SpecialFolder]$Name)
    if ($path) { $path } else { $null }
}

function Get-FpsGameRegistryValue {
    # One registry value as text, or $null when the key or the value is absent.
    param([Parameter(Mandatory)][string]$Key, [Parameter(Mandatory)][string]$Name)
    $item = Get-ItemProperty -LiteralPath $Key -Name $Name -ErrorAction SilentlyContinue
    if ($null -eq $item) { return $null }
    [string]$item.$Name
}

function Get-FpsGameProcessList {
    # Every running process: its name without .exe, and its image path when readable.
    foreach ($process in @(Get-Process -ErrorAction SilentlyContinue)) {
        $path = $null
        try { $path = $process.Path } catch { $path = $null }
        [pscustomobject]@{ Name = [string]$process.ProcessName; Path = $path }
    }
}

# ---- small helpers -----------------------------------------------------------

function Test-FpsGamePathUnder {
    # True when $Path is inside the folder $Root (never the folder itself).
    param([string]$Path, [string]$Root)
    if (-not $Path -or -not $Root) { return $false }
    $base = [IO.Path]::GetFullPath($Root).TrimEnd([char]92, [char]47) + [IO.Path]::DirectorySeparatorChar
    [IO.Path]::GetFullPath($Path).StartsWith($base, [StringComparison]::OrdinalIgnoreCase)
}

function Test-FpsGameLink {
    # True when the file or folder itself is a symbolic link or a junction.
    param([string]$Path)
    $item = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
    $type = [string]$item.LinkType
    ($type -ceq 'SymbolicLink' -or $type -ceq 'Junction')
}

function ConvertTo-FpsGameNumber {
    # The number a plain decimal text stands for (invariant culture), or $null.
    param([string]$Text)
    if ($Text -cnotmatch '^-?[0-9]+(\.[0-9]+)?$') { return $null }
    [double]::Parse($Text, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture)
}

function Get-FpsGameRange {
    # The range a line's own comment states: Choices, or Low and High, or $null.
    param([string]$Comment)
    if (-not $Comment) { return $null }
    $options = [Text.RegularExpressions.RegexOptions]'IgnoreCase, CultureInvariant'
    $oneOf = [regex]::Match($Comment.Trim(), '^one\s+of\s+(.+)$', $options)
    if ($oneOf.Success) {
        # MW3 writes the list in brackets: one of [Low, Medium, High]
        $list = $oneOf.Groups[1].Value.Trim()
        if ($list.StartsWith('[', [StringComparison]::Ordinal) -and $list.EndsWith(']', [StringComparison]::Ordinal)) { $list = $list.Substring(1, $list.Length - 2) }
        $choices = @($list.Split([char]44) | ForEach-Object { $_.Trim() } | Where-Object { $_ })
        if ($choices.Count -gt 0) { return @{ Choices = $choices } }
        return $null
    }
    $numeric = [regex]::Match($Comment.Trim(), '^(-?[0-9.]+)\s+to\s+(-?[0-9.]+)$', $options)
    if ($numeric.Success) {
        $low = ConvertTo-FpsGameNumber $numeric.Groups[1].Value
        $high = ConvertTo-FpsGameNumber $numeric.Groups[2].Value
        if ($null -ne $low -and $null -ne $high) { return @{ Low = $low; High = $high } }
    }
    $null
}

function New-FpsGameSpan {
    # Where one value sits in the text, and what its line says about it.
    param([int]$Index, [string]$Value, [bool]$Quoted, [string]$Comment, [bool]$NeedsValue)
    [pscustomobject]@{ Index = $Index; Length = $Value.Length; Value = $Value; Quoted = $Quoted; Comment = $Comment; NeedsValue = $NeedsValue }
}

# ---- formats: each finder is pure, text in and value spans out ----------------

function Find-FpsGameLineValue {
    # Line config (MW4, MW3 gamerprofile): Name@<scope>[;hash] = value // range
    # -ScopeOptional is MW3's gamerprofile only: its older schema writes
    # "Name@ value // range", with no scope digit and no equals sign.
    param([string]$Text, [string]$Key, [switch]$ScopeOptional)
    $at = $Key.LastIndexOf([char]64)
    if ($at -lt 1 -or $Key.Substring($at + 1) -cnotmatch '^[0-9]+$') { throw "key-invalid: '$Key' needs the form Name@<scope>." }
    $name = [regex]::Escape($Key.Substring(0, $at))
    $scope = $Key.Substring($at + 1)
    $separator = '[ \t]*=[ \t]*'
    if ($ScopeOptional) {
        $scope = "(?:$scope)?"
        $separator = '(?:[ \t]*=[ \t]*|[ \t]+)'
    }
    $pattern = "^(?<head>[ \t]*$name@$scope(?:;[^\s=]*)?$separator)(?<value>[^\r\n]*?)(?:[ \t]*//[ \t]*(?<meta>[^\r\n]*?)[ \t]*)?(?=\r?`$)"
    $options = [Text.RegularExpressions.RegexOptions]'Multiline, CultureInvariant'
    foreach ($match in [regex]::Matches($Text, $pattern, $options)) {
        $value = $match.Groups['value']
        $comment = $null
        if ($match.Groups['meta'].Success) { $comment = $match.Groups['meta'].Value }
        New-FpsGameSpan -Index $value.Index -Value $value.Value -Quoted $false -Comment $comment -NeedsValue (-not $match.Groups['head'].Value.Contains('='))
    }
}

function Find-FpsGameIniValue {
    # INI: Key=Value, Key = "Value", and the slot form Key[2]=Value. The key
    # folds case by the invariant culture; the [n] slot is the game's own.
    param([string]$Text, [string]$Key)
    $name = [regex]::Escape($Key)
    $pattern = "^(?<head>[ \t]*$name(?:\[[0-9]+\])?[ \t]*=[ \t]*)(?<quote>`"?)(?<value>[^`"\r\n]*?)(?<tail>`"?[ \t]*)(?=\r?`$)"
    $options = [Text.RegularExpressions.RegexOptions]'Multiline, IgnoreCase, CultureInvariant'
    foreach ($match in [regex]::Matches($Text, $pattern, $options)) {
        $value = $match.Groups['value']
        New-FpsGameSpan -Index $value.Index -Value $value.Value -Quoted ($match.Groups['quote'].Length -gt 0) -Comment $null -NeedsValue $false
    }
}

function Find-FpsGameCstValue {
    # MW3 options (.cst): Name:<scope> = "value" [// range]. A key without its
    # :<scope> matches the name under any scope.
    param([string]$Text, [string]$Key)
    $colon = $Key.LastIndexOf([char]58)
    $name = [regex]::Escape($Key)
    $scope = '[0-9.]+'
    if ($colon -gt 0) {
        $name = [regex]::Escape($Key.Substring(0, $colon))
        $scope = [regex]::Escape($Key.Substring($colon + 1))
    }
    $pattern = "^[ \t]*${name}:$scope[ \t]*=[ \t]*`"(?<value>[^`"\r\n]*)`"[ \t]*(?://[ \t]*(?<meta>[^\r\n]*?)[ \t]*)?(?=\r?`$)"
    $options = [Text.RegularExpressions.RegexOptions]'Multiline, CultureInvariant'
    foreach ($match in [regex]::Matches($Text, $pattern, $options)) {
        $value = $match.Groups['value']
        $comment = $null
        if ($match.Groups['meta'].Success) { $comment = $match.Groups['meta'].Value }
        New-FpsGameSpan -Index $value.Index -Value $value.Value -Quoted $true -Comment $comment -NeedsValue $false
    }
}

function Read-FpsGameKeyValuePairs {
    # Every "key" "value" pair of a KeyValues text (Steam .vdf and .acf, Apex),
    # each with the names of the blocks around it. Throws on a broken file.
    param([string]$Text)
    $stack = New-Object Collections.Generic.List[string]
    $pending = $null
    $end = 0
    $tokens = [regex]::Matches($Text, '"(?:[^"\\]|\\[\s\S])*"|//[^\n]*|[{}]|[^\s{}"]+')
    foreach ($token in $tokens) {
        if ($Text.Substring($end, $token.Index - $end).Trim().Length -gt 0) { throw 'file-broken: a quote is not closed.' }
        $end = $token.Index + $token.Length
        $word = $token.Value
        if ($word.Length -ge 2 -and $word[0] -ceq '/' -and $word[1] -ceq '/') { continue }
        if ($word -ceq '{') {
            if ($null -eq $pending) { throw 'file-broken: a block has no name.' }
            $stack.Add($pending)
            $pending = $null
            continue
        }
        if ($word -ceq '}') {
            if ($stack.Count -eq 0 -or $null -ne $pending) { throw 'file-broken: a block closes out of place.' }
            $stack.RemoveAt($stack.Count - 1)
            continue
        }
        $quoted = ($word[0] -ceq '"')
        $index = $token.Index
        if ($quoted) {
            $word = $word.Substring(1, $word.Length - 2)
            $index++
        }
        elseif ($word[0] -ceq '[' -and $word[$word.Length - 1] -ceq ']') { continue }
        if ($null -eq $pending) {
            $pending = $word
            continue
        }
        [pscustomobject]@{ Path = [string[]](@($stack) + $pending); Index = $index; Value = $word; Quoted = $quoted }
        $pending = $null
    }
    if ($Text.Substring($end).Trim().Length -gt 0) { throw 'file-broken: a quote is not closed.' }
    if ($stack.Count -ne 0 -or $null -ne $pending) { throw 'file-broken: a block is not closed.' }
}

function Find-FpsGameKeyValue {
    # KeyValues: $Key is the path of names down to the value; names fold case
    # (ordinal), as Steam itself writes "Valve" in one file and "valve" in the next.
    param([string]$Text, [string[]]$Key)
    foreach ($pair in @(Read-FpsGameKeyValuePairs $Text)) {
        if ($pair.Path.Length -ne $Key.Length) { continue }
        $same = $true
        for ($i = 0; $i -lt $Key.Length; $i++) {
            if (-not [string]::Equals($pair.Path[$i], $Key[$i], [StringComparison]::OrdinalIgnoreCase)) { $same = $false; break }
        }
        if ($same) { New-FpsGameSpan -Index $pair.Index -Value $pair.Value -Quoted $pair.Quoted -Comment $null -NeedsValue $true }
    }
}

function Find-FpsGameJsonValue {
    # JSON (Battle.net.config): $Key is the path of object names down to one
    # scalar. Names match exactly. An object or an array at the path throws.
    param([string]$Text, [string[]]$Key)
    $stack = New-Object Collections.Generic.List[object]
    $pending = $null
    $tokens = @([regex]::Matches($Text, '"(?:[^"\\]|\\[\s\S])*"|[{}\[\]:,]|[^\s{}\[\]:,"]+'))
    for ($t = 0; $t -lt $tokens.Count; $t++) {
        $word = $tokens[$t].Value
        if ($word -ceq ',' -or $word -ceq ':') { continue }
        if ($word -ceq '}' -or $word -ceq ']') {
            if ($stack.Count -eq 0) { throw 'file-broken: a bracket closes out of place.' }
            $stack.RemoveAt($stack.Count - 1)
            continue
        }
        $quoted = ($word[0] -ceq '"')
        $top = $null
        if ($stack.Count -gt 0) { $top = $stack[$stack.Count - 1] }
        if ($quoted -and $null -ne $top -and $top.Object -and $null -eq $pending -and $t + 1 -lt $tokens.Count -and $tokens[$t + 1].Value -ceq ':') {
            $pending = $word.Substring(1, $word.Length - 2)
            continue
        }
        # The path of this value: the names of the objects around it, then its own.
        $here = $false
        if ($null -ne $pending -and $stack.Count -eq $Key.Length) {
            $here = ($pending -ceq $Key[$Key.Length - 1])
            for ($i = 0; $here -and $i -lt $stack.Count; $i++) {
                if (-not $stack[$i].Object) { $here = $false }
                elseif ($i -gt 0 -and $stack[$i].Name -cne $Key[$i - 1]) { $here = $false }
            }
        }
        if ($word -ceq '{' -or $word -ceq '[') {
            if ($here) { throw "key-not-scalar: '$($Key -join '.')' holds an object or a list." }
            $stack.Add([pscustomobject]@{ Object = ($word -ceq '{'); Name = $pending })
            $pending = $null
            continue
        }
        if ($here) {
            if ($quoted) { New-FpsGameSpan -Index ($tokens[$t].Index + 1) -Value $word.Substring(1, $word.Length - 2) -Quoted $true -Comment $null -NeedsValue $false }
            else { New-FpsGameSpan -Index $tokens[$t].Index -Value $word -Quoted $false -Comment $null -NeedsValue $true }
        }
        $pending = $null
    }
    if ($stack.Count -ne 0) { throw 'file-broken: a bracket is not closed.' }
}

function Find-FpsGameValue {
    # The value spans of $Key in $Text, by format.
    param([string]$Text, [string]$Format, [string[]]$Key, [switch]$ScopeOptional)
    if ($Format -ceq 'keyvalues') { return @(Find-FpsGameKeyValue -Text $Text -Key $Key) }
    if ($Format -ceq 'json') { return @(Find-FpsGameJsonValue -Text $Text -Key $Key) }
    if ($Key.Length -ne 1) { throw "key-invalid: the $Format format takes one key name." }
    if ($Format -ceq 'line') { return @(Find-FpsGameLineValue -Text $Text -Key $Key[0] -ScopeOptional:$ScopeOptional) }
    if ($Format -ceq 'ini') { return @(Find-FpsGameIniValue -Text $Text -Key $Key[0]) }
    if ($Format -ceq 'cst') { return @(Find-FpsGameCstValue -Text $Text -Key $Key[0]) }
    throw "format-unknown: '$Format'."
}

# ---- file text: bytes in, the same bytes out ---------------------------------

function Read-FpsGameText {
    # The text of a config file, the BOM it came with and the encoding to
    # write it back in. Throws on bytes that are not text in that encoding.
    param([Parameter(Mandatory)][string]$Path)
    $bytes = [IO.File]::ReadAllBytes($Path)
    $bom = 0
    $encoding = New-Object Text.UTF8Encoding($false, $true)
    if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) { $bom = 3 }
    elseif ($bytes.Length -ge 2 -and $bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE) {
        $bom = 2
        $encoding = New-Object Text.UnicodeEncoding($false, $false, $true)
    }
    elseif ($bytes.Length -ge 2 -and $bytes[0] -eq 0xFE -and $bytes[1] -eq 0xFF) {
        $bom = 2
        $encoding = New-Object Text.UnicodeEncoding($true, $false, $true)
    }
    $text = $encoding.GetString($bytes, $bom, $bytes.Length - $bom)
    if ($text.IndexOf([char]0) -ge 0) { throw 'file-not-text: the file holds a zero byte.' }
    $head = New-Object byte[] $bom
    [Array]::Copy($bytes, $head, $bom)
    @{ Text = $text; Bom = $head; Encoding = $encoding }
}

function Write-FpsGameFile {
    # THE ONE FILE WRITE OF THE RUNTIME. Replaces a game's own config file in
    # one step through a temp file beside it, so a cut-off write cannot leave
    # half a file; the temp file never outlives the call. The read-only flag is
    # cleared and never set: a locked config makes the game drop every change.
    # The place is checked again before every step that writes (G2r): the
    # caller's check is seconds old by now (the lock wait, the process scan),
    # and each failed replace waits before the next.
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][byte[]]$Bytes, [string[]]$InstallDir = @())
    Assert-FpsGameFilePlace -Path $Path -InstallDir $InstallDir
    $attributes = [IO.File]::GetAttributes($Path)
    if (($attributes -band [IO.FileAttributes]::ReadOnly) -ne 0) {
        [IO.File]::SetAttributes($Path, ($attributes -bxor [IO.FileAttributes]::ReadOnly))
    }
    $temp = $Path + '.' + [Guid]::NewGuid().ToString('N').Substring(0, 8) + '.fpstune-tmp'
    try {
        Assert-FpsGameFilePlace -Path $Path -InstallDir $InstallDir
        [IO.File]::WriteAllBytes($temp, $Bytes)
        # Another program may hold the file for a moment (a virus scan, a sync client).
        for ($attempt = 1; $true; $attempt++) {
            # Outside the try: a refused place ends the write, it is not retried.
            Assert-FpsGameFilePlace -Path $Path -InstallDir $InstallDir
            try {
                [IO.File]::Replace($temp, $Path, [NullString]::Value)
                break
            }
            catch {
                if ($attempt -ge 6) { throw }
                Start-Sleep -Milliseconds (150 * $attempt)
            }
        }
    }
    finally {
        if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) }
    }
}

function Assert-FpsGameFilePlace {
    # The file must sit under one of the user's own folders or under the game's
    # folder, and nothing from that folder down to the file may be a link. A
    # game folder comes from a launcher's record, which another account or
    # unelevated code may have written: it may not be a link itself either.
    param([Parameter(Mandatory)][string]$Path, [string[]]$InstallDir = @())
    $roots = @($InstallDir | Where-Object { $_ })
    $gameRoots = $roots.Count
    foreach ($name in 'UserProfile', 'MyDocuments', 'LocalApplicationData', 'ApplicationData') {
        $folder = Get-FpsGameFolder $name
        if ($folder) { $roots += $folder }
    }
    $root = $null
    $inGame = $false
    for ($i = 0; $i -lt $roots.Count; $i++) {
        if (Test-FpsGamePathUnder -Path $Path -Root $roots[$i]) { $root = [IO.Path]::GetFullPath($roots[$i]); $inGame = ($i -lt $gameRoots); break }
    }
    if ($null -eq $root) { throw 'place-refused: the file is outside the user folders and the game folder.' }
    if ($inGame) {
        # A drive root is no link, and without its separator it would name another folder.
        $bare = $root.TrimEnd([char]92, [char]47)
        if ($bare.Length -gt 0 -and $bare[$bare.Length - 1] -cne ':' -and (Test-FpsGameLink $bare)) { throw 'place-refused: the game folder is a link.' }
    }
    $step = [IO.Path]::GetFullPath($Path)
    while ($step -and (Test-FpsGamePathUnder -Path $step -Root $root)) {
        if (Test-FpsGameLink $step) { throw 'place-refused: a link is on the way to the file.' }
        $step = [IO.Path]::GetDirectoryName($step)
    }
}

# ---- G3: is the game or its launcher running? --------------------------------

function Get-FpsGameRunState {
    <#
    .SYNOPSIS
      Tells whether a game or a launcher runs: State is running, not-running
      or unknown. Unknown is never read as not running.
    .DESCRIPTION
      The process names come from the install: every .exe under -InstallDir
      (Steam, Battle.net and Epic locators give the folder) plus -Executable
      (Epic names it). A process whose image sits under -InstallDir counts as
      well. With no install data the names measured for MW3 and MW4 are used
      and Source says fallback. With neither, Source and State are unknown.
    #>
    param([Parameter(Mandatory)][string]$Game, [string[]]$InstallDir = @(), [string[]]$Executable = @())

    $names = @()
    foreach ($exe in @($Executable | Where-Object { $_ })) { $names += [IO.Path]::GetFileNameWithoutExtension($exe) }
    $dirs = @($InstallDir | Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Container) })
    foreach ($dir in $dirs) {
        foreach ($file in @(Get-ChildItem -LiteralPath $dir -Filter '*.exe' -File -Recurse -Depth 3 -ErrorAction SilentlyContinue)) { $names += $file.BaseName }
    }
    $source = 'install'
    if ($names.Count -eq 0) {
        # Measured with the game open (the old tree, 2026-08-23 and 2026-09-09).
        if ($Game -ceq 'mw3') { $names = @('cod23-cod') }
        elseif ($Game -ceq 'mw4') { $names = @('cod26-cod') }
        $source = 'fallback'
    }
    if ($names.Count -eq 0) {
        return [pscustomobject]@{ Game = $Game; State = 'unknown'; Source = 'unknown'; Names = @(); Found = @() }
    }
    # Measured to stay behind after the game exits: never the game itself.
    $leftover = 'CODBrokerService', 'codCrashHandler'
    $found = @()
    foreach ($process in @(Get-FpsGameProcessList)) {
        $name = [string]$process.Name
        $skip = $false
        foreach ($other in $leftover) { if ([string]::Equals($name, $other, [StringComparison]::OrdinalIgnoreCase)) { $skip = $true } }
        if ($skip) { continue }
        $hit = $false
        foreach ($known in $names) { if ([string]::Equals($name, $known, [StringComparison]::OrdinalIgnoreCase)) { $hit = $true } }
        if (-not $hit -and $process.Path) {
            foreach ($dir in $dirs) { if (Test-FpsGamePathUnder -Path $process.Path -Root $dir) { $hit = $true } }
        }
        if ($hit) { $found += $name }
    }
    $state = 'not-running'
    if ($found.Count -gt 0) { $state = 'running' }
    [pscustomobject]@{ Game = $Game; State = $state; Source = $source; Names = @($names | Select-Object -Unique); Found = @($found | Select-Object -Unique) }
}

# ---- G1, G2: read and write one value -----------------------------------------

function Get-FpsGameValue {
    <#
    .SYNOPSIS
      The value of one key in a game's config file, as the file holds it.
    .PARAMETER Format
      line (MW4, MW3 gamerprofile), ini, cst (MW3 options), keyvalues (Steam,
      CS2, Apex) or json (Battle.net).
    .PARAMETER Key
      One name; for keyvalues and json the path of names down to the value.
    .DESCRIPTION
      Throws when the file or the key is missing, so the row reads unreadable.
      An ini key that appears more than once is read from its first place; in
      every other format a second place is an error.
    #>
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][ValidateSet('line', 'ini', 'cst', 'keyvalues', 'json')][string]$Format,
        [Parameter(Mandatory)][string[]]$Key,
        [switch]$ScopeOptional
    )
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw 'file-missing: the config file is not there.' }
    $file = Read-FpsGameText -Path $Path
    $spans = @(Find-FpsGameValue -Text $file.Text -Format $Format -Key $Key -ScopeOptional:$ScopeOptional)
    if ($spans.Count -eq 0) { throw "key-missing: '$($Key -join '.')' is not in the file." }
    if ($spans.Count -gt 1 -and $Format -cne 'ini') { throw "key-ambiguous: '$($Key -join '.')' is in the file $($spans.Count) times." }
    $value = $spans[0].Value
    if ($value.Contains('\')) {
        if ($Format -ceq 'json' -and $spans[0].Quoted) { $value = [string]('{"v":"' + $value + '"}' | ConvertFrom-Json).v }
        elseif ($Format -ceq 'keyvalues') { $value = $value.Replace('\\', [string][char]0).Replace('\"', '"').Replace([string][char]0, '\') }
    }
    $value
}

function Resolve-FpsGameWriteValue {
    # The exact text to put in place of $Span's value, or a throw that refuses it.
    param($Span, [string]$Value, [string]$Format)
    if ($Value -cmatch '[\x00-\x1f\x7f\x85\u2028\u2029"]') { throw 'value-refused: a config value is one line without quotes.' }
    if (($Format -ceq 'keyvalues' -or $Format -ceq 'json') -and $Value.Contains('\')) { throw 'value-refused: a backslash cannot be written into this file.' }
    if (($Format -ceq 'line' -or $Format -ceq 'cst') -and $Value.Contains('//')) { throw 'value-refused: the value would start a comment.' }
    if (-not $Span.Quoted) {
        if ($Value -cne $Value.Trim()) { throw 'value-refused: the value starts or ends with a space.' }
        if ($Span.NeedsValue -and $Value.Length -eq 0) { throw 'value-refused: an empty value cannot be written here.' }
        if ($Format -ceq 'keyvalues' -and $Value -cmatch '[\s{}]') { throw 'value-refused: the value in the file has no quotes.' }
        if ($Format -ceq 'json' -and $Value -cnotmatch '^(-?[0-9]+(\.[0-9]+)?|true|false)$') { throw 'value-refused: the file holds a number or a flag here.' }
    }
    $range = Get-FpsGameRange $Span.Comment
    if ($null -ne $range -and $range.ContainsKey('Choices')) {
        foreach ($choice in $range.Choices) {
            # The file's own spelling is what gets written.
            if ([string]::Equals($choice, $Value, [StringComparison]::OrdinalIgnoreCase)) { return $choice }
        }
        throw "value-refused: '$Value' is not one of $($range.Choices -join ', ')."
    }
    $number = ConvertTo-FpsGameNumber $Value
    if ($null -ne $range) {
        if ($null -eq $number) { throw "value-refused: '$Value' is not a number." }
        if ($number -lt $range.Low -or $number -gt $range.High) { throw "value-refused: '$Value' is outside the range the file states." }
    }
    # A number is written the way the file writes it: 0.5 lands as 0.500000.
    $dot = $Span.Value.IndexOf([char]46)
    if ($dot -ge 0 -and $null -ne $number -and $null -ne (ConvertTo-FpsGameNumber $Span.Value)) {
        return $number.ToString('F' + ($Span.Value.Length - $dot - 1), [Globalization.CultureInfo]::InvariantCulture)
    }
    $Value
}

function Set-FpsGameValue {
    <#
    .SYNOPSIS
      Writes one value into a line that already exists in a game's config
      file, and returns the text written.
    .PARAMETER Game
      Whose file this is: the game or launcher that must not be running.
    .PARAMETER InstallDir
      The game's install folder(s), from a locator: the source of its process
      names, and a place the file may sit in besides the user's folders.
    .DESCRIPTION
      Throws, with nothing written, when the file or the key is missing, the
      value is refused, the place is refused, the game runs or cannot be told
      from not running, or another writer holds the file. A value that is
      already there is not written again, so the file time stays.
    #>
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][ValidateSet('line', 'ini', 'cst', 'keyvalues', 'json')][string]$Format,
        [Parameter(Mandatory)][string[]]$Key,
        [Parameter(Mandatory)][AllowEmptyString()][string]$Value,
        [Parameter(Mandatory)][string]$Game,
        [string[]]$InstallDir = @(),
        [string[]]$Executable = @(),
        [switch]$ScopeOptional,
        [int]$LockTimeoutMs = 15000
    )
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw 'file-missing: the config file is not there.' }
    $full = [IO.Path]::GetFullPath($Path)
    Assert-FpsGameFilePlace -Path $full -InstallDir $InstallDir

    # One mutex per file, held from the read to the write: two writers that both
    # read the old text would each drop the other's change and both report success.
    $sha = [Security.Cryptography.SHA256]::Create()
    try { $hash = [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($full.ToLowerInvariant()))).Replace('-', '') }
    finally { $sha.Dispose() }
    $mutex = New-Object Threading.Mutex($false, ('Global\fpstune-gameconfig-' + $hash))
    $held = $false
    try {
        try { $held = $mutex.WaitOne($LockTimeoutMs) }
        catch [Threading.AbandonedMutexException] { $held = $true }
        if (-not $held) { throw 'file-locked: another writer holds this config file.' }

        $file = Read-FpsGameText -Path $full
        $spans = @(Find-FpsGameValue -Text $file.Text -Format $Format -Key $Key -ScopeOptional:$ScopeOptional)
        if ($spans.Count -eq 0) { throw "key-missing: '$($Key -join '.')' is not in the file." }
        if ($spans.Count -gt 1 -and $Format -cne 'ini') { throw "key-ambiguous: '$($Key -join '.')' is in the file $($spans.Count) times." }

        $text = $file.Text
        $written = $null
        $changed = $false
        # Last place first, so the earlier indexes stay valid.
        for ($i = $spans.Count - 1; $i -ge 0; $i--) {
            $written = Resolve-FpsGameWriteValue -Span $spans[$i] -Value $Value -Format $Format
            if ($written -ceq $spans[$i].Value) { continue }
            $text = $text.Substring(0, $spans[$i].Index) + $written + $text.Substring($spans[$i].Index + $spans[$i].Length)
            $changed = $true
        }
        if (-not $changed) { return $written }

        $run = Get-FpsGameRunState -Game $Game -InstallDir $InstallDir -Executable $Executable
        if ($run.State -ceq 'running') { throw "game-running: $Game is running ($($run.Found -join ', ')) and would write its own values back when it closes." }
        if ($run.State -cne 'not-running') { throw "game-unknown: it cannot be told whether $Game is running." }

        $body = $file.Encoding.GetBytes($text)
        $bytes = New-Object byte[] ($file.Bom.Length + $body.Length)
        [Array]::Copy($file.Bom, 0, $bytes, 0, $file.Bom.Length)
        [Array]::Copy($body, 0, $bytes, $file.Bom.Length, $body.Length)
        Write-FpsGameFile -Path $full -Bytes $bytes -InstallDir $InstallDir
        $written
    }
    finally {
        if ($held) { $mutex.ReleaseMutex() }
        $mutex.Dispose()
    }
}

function Get-FpsGameRecord {
    <#
    .SYNOPSIS
      Read-only: the value bytes of one record in a binary profile, as lower
      case hex. There is no writer for these files (D-16).
    .DESCRIPTION
      A record is key(4) 00 type(4) size value. It is found by its key bytes,
      never by an offset. Exactly one place in the file must carry the key,
      the expected type and the expected size; anything else throws, so the
      row reads unreadable.
    .PARAMETER SizeWidth
      How many bytes hold the size (little endian): 1, 2 or 4.
    #>
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][byte[]]$KeyBytes,
        [Parameter(Mandatory)][byte[]]$TypeBytes,
        [Parameter(Mandatory)][ValidateRange(1, 64)][int]$Size,
        [Parameter(Mandatory)][ValidateSet(1, 2, 4)][int]$SizeWidth
    )
    if ($KeyBytes.Length -ne 4 -or $TypeBytes.Length -ne 4) { throw 'key-invalid: a record key and a record type are four bytes each.' }
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw 'file-missing: the profile file is not there.' }
    $bytes = [IO.File]::ReadAllBytes($Path)
    $header = 9 + $SizeWidth
    $values = @()
    $keys = 0
    $at = [Array]::IndexOf($bytes, $KeyBytes[0])
    while ($at -ge 0 -and $at + 5 -le $bytes.Length) {
        if ($bytes[$at + 1] -eq $KeyBytes[1] -and $bytes[$at + 2] -eq $KeyBytes[2] -and $bytes[$at + 3] -eq $KeyBytes[3] -and $bytes[$at + 4] -eq 0) {
            $keys++
            $ok = ($at + $header + $Size -le $bytes.Length)
            for ($i = 0; $ok -and $i -lt 4; $i++) { if ($bytes[$at + 5 + $i] -ne $TypeBytes[$i]) { $ok = $false } }
            if ($ok) {
                $stated = 0
                for ($i = $SizeWidth - 1; $i -ge 0; $i--) { $stated = $stated * 256 + $bytes[$at + 9 + $i] }
                if ($stated -eq $Size) {
                    $hex = ''
                    for ($i = 0; $i -lt $Size; $i++) { $hex += $bytes[$at + $header + $i].ToString('x2', [Globalization.CultureInfo]::InvariantCulture) }
                    $values += $hex
                }
            }
        }
        $at = [Array]::IndexOf($bytes, $KeyBytes[0], $at + 1)
    }
    if ($keys -eq 0) { throw 'key-missing: the record key is not in the file.' }
    if ($values.Count -ne 1) { throw "record-unreadable: $keys place(s) carry the key and $($values.Count) of them the expected type and size." }
    $values[0]
}

# ---- G3: install folders from the launchers' own records ----------------------

function Get-FpsSteamLibrary {
    # Every Steam library folder: the install path from the registry, then the
    # paths its libraryfolders.vdf lists.
    $root = $null
    foreach ($place in @(
            @('HKLM:\SOFTWARE\WOW6432Node\Valve\Steam', 'InstallPath'),
            @('HKLM:\SOFTWARE\Valve\Steam', 'InstallPath'),
            @('HKCU:\Software\Valve\Steam', 'SteamPath'))) {
        $root = Get-FpsGameRegistryValue -Key $place[0] -Name $place[1]
        if ($root) { break }
    }
    if (-not $root) { return }
    $roots = @([IO.Path]::GetFullPath($root))
    $list = [IO.Path]::Combine($root, 'steamapps', 'libraryfolders.vdf')
    if (Test-Path -LiteralPath $list -PathType Leaf) {
        try {
            foreach ($pair in @(Read-FpsGameKeyValuePairs (Read-FpsGameText -Path $list).Text)) {
                if ($pair.Path.Length -ne 3 -or -not [string]::Equals($pair.Path[2], 'path', [StringComparison]::OrdinalIgnoreCase)) { continue }
                $library = [IO.Path]::GetFullPath($pair.Value.Replace('\\', '\'))
                $known = $false
                foreach ($have in $roots) { if ([string]::Equals($have, $library, [StringComparison]::OrdinalIgnoreCase)) { $known = $true } }
                if (-not $known) { $roots += $library }
            }
        }
        catch { $roots = @($roots[0]) }
    }
    $roots
}

function Get-FpsSteamAppDir {
    # The install folder of a Steam app, from its appmanifest; nothing when absent.
    param([Parameter(Mandatory)][ValidatePattern('^[0-9]+$')][string]$AppId)
    foreach ($library in @(Get-FpsSteamLibrary)) {
        $manifest = [IO.Path]::Combine($library, 'steamapps', "appmanifest_$AppId.acf")
        if (-not (Test-Path -LiteralPath $manifest -PathType Leaf)) { continue }
        try { $pairs = @(Read-FpsGameKeyValuePairs (Read-FpsGameText -Path $manifest).Text) } catch { continue }
        foreach ($pair in $pairs) {
            if ($pair.Path.Length -ne 2 -or -not [string]::Equals($pair.Path[1], 'installdir', [StringComparison]::OrdinalIgnoreCase)) { continue }
            $dir = [IO.Path]::Combine($library, 'steamapps', 'common', $pair.Value.Replace('\\', '\'))
            if (Test-Path -LiteralPath $dir -PathType Container) { return $dir }
        }
    }
}

function Get-FpsEpicApp {
    # InstallDir and Executable of an Epic app, from the launcher's manifests.
    param([Parameter(Mandatory)][string]$AppName)
    $data = Get-FpsGameFolder 'CommonApplicationData'
    if (-not $data) { return }
    $folder = [IO.Path]::Combine($data, 'Epic', 'EpicGamesLauncher', 'Data', 'Manifests')
    if (-not (Test-Path -LiteralPath $folder -PathType Container)) { return }
    foreach ($file in @(Get-ChildItem -LiteralPath $folder -Filter '*.item' -File | Sort-Object Name)) {
        try { $item = (Read-FpsGameText -Path $file.FullName).Text | ConvertFrom-Json } catch { continue }
        if ($null -eq $item -or [string]$item.AppName -cne $AppName -or -not $item.InstallLocation) { continue }
        return [pscustomobject]@{ InstallDir = [string]$item.InstallLocation; Executable = [string]$item.LaunchExecutable }
    }
}

function Get-FpsUninstallDir {
    # The InstallLocation a program recorded under Uninstall (Battle.net and
    # the games it installs do); nothing when absent.
    param([Parameter(Mandatory)][string]$Name)
    foreach ($hive in 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall', 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall') {
        $dir = Get-FpsGameRegistryValue -Key ($hive + '\' + $Name) -Name 'InstallLocation'
        if ($dir) { return $dir }
    }
}

# ---- G5: where MW4 and MW3 keep their files (C9: nothing is spelled that moves)

function Select-FpsGameNewestFile {
    # The file with the highest numbers in its name; the write time breaks a tie.
    # A build change leaves the old file beside the new one, and the game reads
    # the higher schema whatever was touched last. -ByTime skips the numbers.
    param([object[]]$File, [switch]$ByTime)
    $best = $null
    $bestRank = $null
    foreach ($item in @($File | Where-Object { $_ })) {
        $rank = ''
        if (-not $ByTime) {
            foreach ($number in [regex]::Matches($item.Name, '[0-9]+')) { $rank += $number.Value.PadLeft(12, [char]48) + '.' }
        }
        $rank += '@' + $item.LastWriteTimeUtc.Ticks.ToString('D20', [Globalization.CultureInfo]::InvariantCulture)
        if ($null -eq $best -or [string]::CompareOrdinal($rank, $bestRank) -gt 0) {
            $best = $item
            $bestRank = $rank
        }
    }
    $best
}

function Get-FpsGameAccountDir {
    # The real sub-folders of a players folder: one per account, links left out.
    param([string]$Players)
    foreach ($dir in @(Get-ChildItem -LiteralPath $Players -Directory -ErrorAction SilentlyContinue | Sort-Object Name)) {
        if (-not (Test-FpsGameLink $dir.FullName)) { $dir }
    }
}

function Get-FpsMw4File {
    <#
    .SYNOPSIS
      MW4 (cod26) config files of the retail build: -Kind global gives the one
      players\s.<n>.cod26.txt, -Kind profile one g.*cod26.<n>*.l.txt per
      account folder, the newest written first. Nothing when absent.
    .DESCRIPTION
      Only the retail players folder is read: playersBeta and its bt-tagged
      files are another build's. The g.cod26.pm.* sibling never matches,
      because a digit must follow cod26.
    #>
    param([Parameter(Mandatory)][ValidateSet('global', 'profile')][string]$Kind)
    $local = Get-FpsGameFolder 'LocalApplicationData'
    if (-not $local) { return }
    $players = [IO.Path]::Combine($local, 'Activision', 'Call of Duty', 'players')
    if (-not (Test-Path -LiteralPath $players -PathType Container)) { return }
    if ($Kind -ceq 'global') {
        $files = @(Get-ChildItem -LiteralPath $players -File | Where-Object { $_.Name -cmatch '^s\.[0-9]+(\.[0-9]+)*\.cod26\.txt$' })
        $best = Select-FpsGameNewestFile -File $files
        if ($best) { $best.FullName }
        return
    }
    $found = @()
    foreach ($account in @(Get-FpsGameAccountDir $players)) {
        $files = @(Get-ChildItem -LiteralPath $account.FullName -File | Where-Object { $_.Name -cmatch '^g\..*cod26\.[0-9].*\.l\.txt$' })
        $best = Select-FpsGameNewestFile -File $files
        if ($best) { $found += $best }
    }
    $found | Sort-Object LastWriteTimeUtc -Descending | ForEach-Object { $_.FullName }
}

function Get-FpsMw3PlayersDir {
    # MW3 (cod23) keeps its players folder in one of two places under
    # Documents; the one whose options file was written last is the live one.
    # A folder that is a link is not read.
    $documents = Get-FpsGameFolder 'MyDocuments'
    if (-not $documents) { return }
    $options = @()
    foreach ($game in 'Call of Duty MWIII', 'Call of Duty') {
        $gameHome = Join-Path $documents $game
        $players = Join-Path $gameHome 'players'
        if (-not (Test-Path -LiteralPath $players -PathType Container)) { continue }
        if ((Test-FpsGameLink $gameHome) -or (Test-FpsGameLink $players)) { continue }
        $file = Join-Path $players 'options.4.cod23.cst'
        if ((Test-Path -LiteralPath $file -PathType Leaf) -and -not (Test-FpsGameLink $file)) { $options += Get-Item -LiteralPath $file }
    }
    $best = Select-FpsGameNewestFile -File $options -ByTime
    if ($best) { $best.DirectoryName }
}

function Get-FpsMw3OptionsFile {
    # MW3's graphics file, options.4.cod23.cst, in the live players folder.
    $players = Get-FpsMw3PlayersDir
    if ($players) { Join-Path $players 'options.4.cod23.cst' }
}

function Get-FpsMw3ProfileFile {
    # MW3's gamerprofile of every account folder (both schemas are live, so
    # each one is a file to read and to guard), the newest written first.
    # A third-party fixer's mw3fix_backup copies are not the game's files.
    $players = Get-FpsMw3PlayersDir
    if (-not $players) { return }
    $found = @()
    foreach ($account in @(Get-FpsGameAccountDir $players)) {
        if ($account.Name.IndexOf('mw3fix_backup', [StringComparison]::OrdinalIgnoreCase) -ge 0) { continue }
        $files = @(Get-ChildItem -LiteralPath $account.FullName -File | Where-Object { $_.Name -cmatch '^gamerprofile.*\.cst$' })
        $best = Select-FpsGameNewestFile -File $files -ByTime
        if ($best) { $found += $best }
    }
    $found | Sort-Object LastWriteTimeUtc -Descending | ForEach-Object { $_.FullName }
}
