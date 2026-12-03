# Catalogue gate rules (decisions F1-D4 and F1-D7 G2/G3). Windows PowerShell 5.1.
# Dot-sourced by runtime/gate.ps1 and by the gate tests, after Catalogue.ps1:
# it defines functions and constants only and never exits. Invoke-GateRules
# returns the findings of one root.
#
# Rules. The read fields are applicable, instances, detect, volume and target.command.
#   LN1 native exe output never feeds a read field
#   LN2 a human-text property is never compared, parsed or selected by name
#   LN3 every command parses
#   LN4 a pattern holding the letter i or an ASCII letter range is matched
#       case-sensitively
#   LN5 a read field runs no Invoke-Expression and no command whose name is
#       not a literal
#   LN6 a read field compares no enum or display text: a property compared
#       to a quoted word is an identifier from the list at LN6 below, or is
#       cast to a number first; a row with no documented number says why in
#       gateNote.LN6
#   LN7 an adapter's .Name goes to -Name of a *-NetAdapter* cmdlet only
#       through [WildcardPattern]::Escape()
#   LN8 no command formats or parses by the thread culture: no -f, no
#       .ToString() without an argument, no Get-Date -Format, no [datetime]
#       cast of text, no .ToLower()/.ToUpper(), no Parse/TryParse without a
#       culture, no one-argument [Convert]::ToDouble/ToSingle/ToDecimal/
#       ToDateTime/ToString
#   ED1 a row whose apply writes under HKLM:\SOFTWARE\Policies\ reads
#       EditionID in applicable, or says in gateNote.ED1 why the policy
#       works on Home
#   RD1 a read field makes no registry or file write
#   C4  Turkish letters only in tr fields and runtime/strings/tr.json
#   C8  one registry write per tweak unless a compound is named
#   C9  no machine literal
#   C11 no number with %, ms or fps in title, why, fixed or riskNote
#   ID1 the path forms a valid id
#   CP1 a title is a command to the tool: no period at the end, and in en it
#       starts with a verb from the title verb list
#   CP2 a title is at most 60 characters
#   CP3 a title is unique in its language
#   CP4 why is one or two sentences, at most 240 characters
#   CP5 fixed is one sentence, at most 140 characters, ending with a period
#   CP6 steps has 1 to 6 items; each is at most 160 characters, ends with a
#       period and carries no number of its own
#   CP7 en and tr have the same shape: step count, sentence count of why
#   CP8 riskNote is one or two sentences, at most 200 characters
#   CP10 no command text in copy: registry root, backslash path, cmdlet name
#   CP11 one word per idea in en copy (the glossary below)
#   CP12 plain characters only: letters, digits and . , ; : ' " ( ) / - ? %
#       (a number before % is C11's finding, a backslash is CP10's)
#   CP13 no leading, trailing or double space and no line break in a string
#   CP14 fixed does not mention a restart; the runtime says it from restart
#   CP15 the folder of a row is in the closed category list or is game_<title>
#   CP16 every category of the list, and every game folder that holds a row,
#       has the display name category.<folder> in strings/en.json and tr.json
#   GD1 revert never repeats apply; a row that restores the default is a
#       guard (guard: true) with no revert
#   RK1 an advanced risk carries riskNote in en and tr
#   SR2 a moderate or advanced risk names at least two sources (the schema
#       holds the same rule; this line says it in words)
#   SR1 a game-file source sits under tweaks/game_<title> and names a path
#       inside the game's own folders
#   AT1 no compiled or imported native code in tweaks/ or runtime/: Add-Type
#       only as -AssemblyName; no P/Invoke declaration words anywhere; the
#       in-memory call words only in runtime/Native.ps1
#   NX1 apply and revert call a native tool only by its full
#       "$env:SystemRoot\System32\<name>.exe" path; a cleanup row may also call
#       a tool it found with Get-Command when its applicable looks it up too.
#       A runtime script (runtime/*.ps1, runtime/doctor/*.ps1) that calls
#       Start-Process names the file by a path it built, never by a bare word
#       or a constant text: the search path decides what such a name starts
#   EX1 a tool's "done" exit code is declared in okExit, never mapped to 0
#       inside a command; okExit sits only on a row whose apply or revert
#       starts a native tool
#   GR1 a game row that writes with Set-FpsGameValue reverts with it too: the
#       revert's -Value is the game's own default (a recorded literal or a
#       value read from the file), never $Target and never the target value
#       again, and a game-file source backs it; a row that restores the
#       default is a guard with no revert
#   VN1 a row that names a vendor names, for each other vendor, its sibling
#       row (which exists and is that vendor's) or a gap with a reason (C10);
#       a row whose applicable asks Test-FpsRenderingVendor names that vendor
#   PU1 a row whose detect, target, instances, apply or revert names the
#       user's own state (HKCU, the profile folders, or a Steam locator, which
#       falls back to the user's hive) says perUser: true
#   IN1 an instance id is not an order-dependent number or a name, and an
#       adapter row is keyed by PnPDeviceID (C5)
#   CL1 a cleanup row deletes what it measured and claims no size. A row whose
#       apply deletes files (file list): detect and apply both start with the
#       same "$files = ..." statement, detect measures $files, and every
#       delete is "$files | Remove-Item". Any other row (a tool does the
#       work): detect measures nothing and answers -1 or 0, so the runtime
#       reports the free-space difference. No cleanup command prints, and
#       the copy states no size.
#   FS1 the runtime writes no file (cmdlet, a download to a file, .NET method
#       by type or by name, writer, redirection). Bound: runtime/*.ps1 and
#       runtime/doctor/*.ps1, which get every runtime rule. Exempt by path:
#       the dev files gate.ps1 and test.ps1, GameConfig.ps1 (a game's own
#       config file) and doctor/PresentMon.ps1 (decision D-36)
#   AS1 every .ps1 below runtime/ is plain ASCII without a byte order mark
#   LD1 the root or its tweaks folder is missing, the catalogue does not
#       load, or it holds no row

$script:utf8 = New-Object Text.UTF8Encoding($false)
$script:nativeCache = @{}

# Language AST types, spelled once.
$script:L = 'Management.Automation.Language'

# Turkish letters from code points (c, g, i-dotless, I-dotted, o, s, u and the capitals).
$script:turkishRe = '[' + (-join (@(0x00E7, 0x011F, 0x0131, 0x0130, 0x00F6, 0x015F, 0x00FC, 0x00C7, 0x011E, 0x00D6, 0x015E, 0x00DC) | ForEach-Object { [char]$_ })) + ']'

# C9 machine literals, joined from parts so this file never holds them.
$script:c9Literals = @(
    @('Q25G4', 'S'), @('41613607', '3'), @('Oyunla', 'r'), @('RTX 307', '0'), @('i7-11800', 'H')
) | ForEach-Object { [regex]::Escape(-join $_) }
$script:c9Re = '(?i)(' + ($c9Literals -join '|') + ')'
$script:c9ProfileRe = '(?i)(?<![A-Za-z])[A-Z]:\\Users\\(?!Public\b|Default\b|All Users\b)[^\\''"\s$%]+'
$script:c9DriveRe = '(?i)(?<![A-Za-z])[D-Z]:\\'

$script:humanProps = 'InterfaceDescription', 'Description', 'FriendlyName', 'DisplayName', 'DisplayValue', 'Caption', 'Message'
$script:compareRe = '^[ic]?(eq|ne|gt|ge|lt|le|like|notlike|match|notmatch|replace|split|contains|notcontains|in|notin)$'
$script:keepTextMethods = 'ToLower', 'ToUpper', 'ToLowerInvariant', 'ToUpperInvariant', 'Trim', 'TrimStart', 'TrimEnd', 'ToString'
$script:parseTextMethods = 'Contains', 'StartsWith', 'EndsWith', 'Split', 'Replace', 'IndexOf', 'LastIndexOf', 'Match', 'Matches', 'IsMatch', 'Substring', 'Remove', 'Insert'
# CP15: the closed list of tweak folders, plus one folder per game.
# A row id is <folder>:<name> and becomes a page address, so the list changes
# only by an owner decision (#127 A7).
$script:categories = 'power', 'graphics', 'display', 'audio', 'input', 'network', 'adapters', 'dns', 'storage', 'memory', 'background', 'privacy', 'windows', 'firmware', 'conditions', 'cleanup'
$script:gameCategoryRe = '^game_[a-z0-9]+$'

# ---- copy rules (CP) ---------------------------------------------------------
$script:titleVerbs = 'Turn', 'Stop', 'Limit', 'Restore', 'Set', 'Use', 'Let', 'Enable', 'Check', 'Remove'
# CP11 glossary for en copy: a banned variant, then the one preferred term.
$script:glossary = @(
    @('processor', 'CPU'),
    @("Windows' own", 'the Windows default'),
    @('optimizer', 'another tool'),
    @('firmware setup', 'BIOS/UEFI setup')
)
$script:copyCharsRe = '^[\p{L}\p{Nd}\s.,;:''"()/?%\\-]*$'
$script:copyCommandRe = '\bHK(LM|CU|CR|U|CC)\b|\bHKEY_|\\|\b(Get|Set|New|Remove|Enable|Disable|Add|Clear|Start|Stop|Restart|Reset|Test|Invoke|Import|Export|Out|Write|Read|Update|Register|Unregister)-[A-Z][A-Za-z]+'
# "restart" per language; the Turkish word is built from a code point (s-cedilla).
$script:restartWords = @{ en = '\b(restart|reboot)'; tr = 'yeniden ba' + [char]0x015F + 'lat' }

# Commands that select a property by name, so a human-text name handed to one
# of them leaves as text without a member access.
$script:propertyCmdRe = '^(select-object|select|sort-object|sort|group-object|group|foreach-object|foreach|%|measure-object|measure|compare-object|compare|diff)$'
# Deleting cmdlets and aliases: a write as far as a read field is concerned.
$script:removeCmdRe = '^(remove-itemproperty|remove-item|clear-itemproperty|clear-item|clear-content|rp|ri|rm|rmdir|rd|del|erase|clp|cli|clc)$'
# File-writing cmdlets and aliases, matched against the lower-cased command name.
$script:fileWriteCmdRe = '^(set-content|add-content|out-file|new-item|copy-item|move-item|rename-item|export-csv|export-clixml|tee-object|start-transcript|save-help|start-bitstransfer|sc|ac|ni|cpi|copy|cp|mi|move|mv|rni|ren|tee|epcsv)$'
# .NET types that write, and the static methods and instance methods that do so by name.
$script:fileTypeRe = '^(system\.)?io\.(file|directory|streamwriter|binarywriter|filestream)$'
$script:fileStaticWriteRe = '^(write|append|create|copy|move|replace|delete|openwrite|encrypt|decrypt|set)'
$script:instanceWriteRe = '^(save|saveas|writealltext|writeallbytes|writealllines|appendalltext|appendalllines|createtext|appendtext|moveto)$'

# AT1 words, joined from parts so this file never holds them. The first two
# declare a P/Invoke; the last two call a native export in memory (D-24).
$script:at1Declare = @(@('Dll', 'Import'), @('DefinePInvoke', 'Method')) | ForEach-Object { -join $_ }
$script:at1Call = @(@('Emit', 'Calli'), @('Dynamic', 'Method')) | ForEach-Object { -join $_ }
$script:nativeModule = 'runtime/Native.ps1'
# NX1: the one accepted spelling of a native tool.
$script:system32Re = '^\$env:SystemRoot\\System32\\[A-Za-z0-9_-]+\.exe$'
# PU1: the signed-in user's own registry hive and profile folders, and the
# Steam locators of runtime/GameConfig.ps1, which read that hive when the
# machine hive names no Steam.
$script:perUserRe = '(?i)\bHKCU:|HKEY_CURRENT_USER|\$env:(USERPROFILE|APPDATA|LOCALAPPDATA|TEMP|TMP|HOMEPATH|OneDrive)\b|\$HOME\b|GetFolderPath|\bGet-FpsSteam(Library|AppDir)\b'
# IN1: properties that change with enumeration order or with a rename.
$script:unstableIds = 'Index', 'Number', 'DiskNumber', 'DeviceNumber', 'ifIndex', 'InterfaceIndex', 'Name', 'InterfaceAlias', 'FriendlyName'

function Add-Finding([string]$Rule, [string]$File, [string]$Reason) {
    $oneLine = ($Reason -replace '\s+', ' ').Trim()
    $findings.Add("$Rule ${File}: $oneLine")
}

# The lower-cased command name, or '' when the command has no static name.
function Get-LowerName($Command) {
    $name = $Command.GetCommandName()
    if ($name) { $name.ToLowerInvariant() } else { '' }
}

function Get-Rel([string]$Path) {
    $Path.Substring($rootFull.Length + 1).Replace('\', '/')
}

function Read-Utf8([string]$Path) {
    [IO.File]::ReadAllText($Path, $utf8)
}

function Read-Script([string]$Text) {
    $tokens = $null
    $errors = $null
    $ast = [Management.Automation.Language.Parser]::ParseInput($Text, [ref]$tokens, [ref]$errors)
    [pscustomobject]@{ Ast = $ast; Errors = @($errors) }
}

# One compiled "is this type" test per node type. A script block here is called
# once per node and was most of the gate's run time.
$script:astPredicates = @{}
function Find-Ast($Ast, [type]$Type) {
    $predicate = $script:astPredicates[$Type]
    if ($null -eq $predicate) {
        $node = [Linq.Expressions.Expression]::Parameter([Management.Automation.Language.Ast], 'node')
        $predicate = [Linq.Expressions.Expression]::Lambda([Func[Management.Automation.Language.Ast, bool]], [Linq.Expressions.Expression]::TypeIs($node, $Type), [Linq.Expressions.ParameterExpression[]]@($node)).Compile()
        $script:astPredicates[$Type] = $predicate
    }
    $Ast.FindAll($predicate, $true)
}

# All string values below a JSON node, skipping every property named "tr".
function Get-JsonStrings($Node, [bool]$SkipTr) {
    if ($Node -is [string]) { $Node; return }
    if ($Node -is [pscustomobject]) {
        foreach ($property in $Node.PSObject.Properties) {
            if ($SkipTr -and $property.Name -ceq 'tr') { continue }
            $property.Name
            Get-JsonStrings $property.Value $SkipTr
        }
        return
    }
    if ($Node -is [System.Collections.IEnumerable]) {
        foreach ($item in $Node) { Get-JsonStrings $item $SkipTr }
    }
}

function Get-CommandFields($Data) {
    foreach ($name in 'applicable', 'instances', 'detect', 'volume', 'apply', 'revert') {
        $property = $Data.PSObject.Properties[$name]
        if ($property -and $property.Value -is [string]) { [pscustomobject]@{ Field = $name; Text = $property.Value } }
    }
    $target = $Data.PSObject.Properties['target']
    if ($target -and $target.Value -is [pscustomobject]) {
        $command = $target.Value.PSObject.Properties['command']
        if ($command -and $command.Value -is [string]) { [pscustomobject]@{ Field = 'target.command'; Text = $command.Value } }
    }
}

# A command name is native when it is an .exe/.com, resolves to an application,
# or resolves to nothing and is not shaped like Verb-Noun.
function Test-Native([string]$Name) {
    if ($nativeCache.ContainsKey($Name)) { return $nativeCache[$Name] }
    $native = $false
    if ($Name.ToLowerInvariant() -cmatch '\.(exe|com)$') { $native = $true }
    else {
        $found = $null
        try { $found = Get-Command -Name $Name -ErrorAction SilentlyContinue | Select-Object -First 1 } catch { $found = $null }
        if ($found) { $native = ($found.CommandType -eq 'Application') }
        else { $native = ($Name -cnotmatch '^[A-Za-z]+-[A-Za-z0-9]+$') }
    }
    $nativeCache[$Name] = $native
    $native
}

# True when the output of the command is assigned, piped on, or nested in an
# expression ($(), @(), parentheses, conversions, members, operators).
function Test-OutputUsed($Node) {
    $current = $Node
    while ($true) {
        $parent = $current.Parent
        if ($null -eq $parent) { return $false }
        if ($parent -is [Management.Automation.Language.PipelineAst]) {
            $elements = @($parent.PipelineElements)
            $index = [array]::IndexOf($elements, $current)
            if ($index -ge 0 -and $index -lt $elements.Count - 1) {
                $next = $elements[$index + 1]
                if ($next -is [Management.Automation.Language.CommandAst] -and (Get-LowerName $next) -ceq 'out-null') { return $false }
                return $true
            }
            $current = $parent
            continue
        }
        if ($current -is [Management.Automation.Language.StatementBlockAst] -and $parent -isnot [Management.Automation.Language.SubExpressionAst] -and $parent -isnot [Management.Automation.Language.ArrayExpressionAst]) {
            $current = $parent
            continue
        }
        if ($parent -is [Management.Automation.Language.StatementBlockAst]) {
            $grand = $parent.Parent
            if ($grand -is [Management.Automation.Language.SubExpressionAst] -or $grand -is [Management.Automation.Language.ArrayExpressionAst]) { return $true }
            $current = $parent
            continue
        }
        if ($parent -is [Management.Automation.Language.NamedBlockAst] -or $parent -is [Management.Automation.Language.ScriptBlockAst]) { return $false }
        return $true
    }
}

# True when the member access is compared, split, replaced or pattern-matched.
function Test-TextUse($Member) {
    $current = $Member
    while ($true) {
        $parent = $current.Parent
        if ($null -eq $parent) { return $false }
        if ($parent -is [Management.Automation.Language.BinaryExpressionAst]) {
            return ($parent.Operator.ToString().ToLowerInvariant() -match $compareRe)
        }
        if ($parent -is [Management.Automation.Language.UnaryExpressionAst]) {
            return ($parent.TokenKind.ToString().ToLowerInvariant() -cmatch '^[ic]split$')
        }
        if ($parent -is [Management.Automation.Language.ParenExpressionAst] -or
            $parent -is [Management.Automation.Language.CommandExpressionAst] -or
            $parent -is [Management.Automation.Language.ConvertExpressionAst] -or
            $parent -is [Management.Automation.Language.CommandParameterAst]) {
            $current = $parent
            continue
        }
        if ($parent -is [Management.Automation.Language.PipelineAst]) {
            $elements = @($parent.PipelineElements)
            if ($elements.Count -eq 1) { $current = $parent; continue }
            $index = [array]::IndexOf($elements, $current)
            if ($index -ge 0 -and $index -lt $elements.Count - 1) {
                $next = $elements[$index + 1]
                return ($next -is [Management.Automation.Language.CommandAst] -and (Get-LowerName $next) -cmatch '^(select-string|sls)$')
            }
            return $false
        }
        if ($parent -is [Management.Automation.Language.InvokeMemberExpressionAst]) {
            $method = if ($parent.Member -is [Management.Automation.Language.StringConstantExpressionAst]) { $parent.Member.Value } else { '' }
            if ([object]::ReferenceEquals($parent.Expression, $current)) {
                if ($keepTextMethods -contains $method) { $current = $parent; continue }
                return ($parseTextMethods -contains $method)
            }
            return ($parent.Static -and $parent.Expression -is [Management.Automation.Language.TypeExpressionAst] -and $parent.Expression.TypeName.Name.ToLowerInvariant() -cmatch '^(system\.text\.regularexpressions\.)?regex$')
        }
        if ($parent -is [Management.Automation.Language.CommandAst]) {
            return ((Get-LowerName $parent) -cmatch '^(select-string|sls)$')
        }
        return $false
    }
}

function Test-TextWhereObject($Command) {
    if ((Get-LowerName $Command) -cnotmatch '^(where-object|where|\?)$') { return $false }
    $compares = $false
    $named = $false
    foreach ($element in $Command.CommandElements) {
        if ($element -is [Management.Automation.Language.CommandParameterAst] -and $element.ParameterName.ToLowerInvariant() -match $compareRe) { $compares = $true }
        if ($element -is [Management.Automation.Language.StringConstantExpressionAst] -and $humanProps -contains $element.Value) { $named = $true }
    }
    $compares -and $named
}

function Get-RegistryWriteCount($Ast) {
    $count = 0
    # reg.exe by its full path (NX1), directly or through a variable.
    $regVariables = @{}
    foreach ($assign in (Find-Ast $Ast ([Management.Automation.Language.AssignmentStatementAst]))) {
        if ($assign.Left -is [Management.Automation.Language.VariableExpressionAst] -and $assign.Right.Extent.Text -cmatch '\\reg\.exe"\s*$') {
            $regVariables[$assign.Left.VariablePath.UserPath.ToLowerInvariant()] = $true
        }
    }
    foreach ($command in (Find-Ast $Ast ([Management.Automation.Language.CommandAst]))) {
        $name = $command.GetCommandName()
        if (-not $name) {
            $first = $command.CommandElements[0]
            if ($first -is [Management.Automation.Language.ExpandableStringExpressionAst] -and $first.Value -cmatch '\\reg\.exe$') { $name = 'reg.exe' }
            elseif ($first -is [Management.Automation.Language.VariableExpressionAst] -and $regVariables.ContainsKey($first.VariablePath.UserPath.ToLowerInvariant())) { $name = 'reg.exe' }
            else { continue }
        }
        if ($name.ToLowerInvariant() -cmatch '^(set-itemproperty|new-itemproperty|sp)$') { $count++ }
        elseif ($name.ToLowerInvariant() -cmatch '^reg(\.exe)?$' -and $command.CommandElements.Count -gt 1) {
            $verb = $command.CommandElements[1]
            if ($verb -is [Management.Automation.Language.StringConstantExpressionAst] -and $verb.Value.ToLowerInvariant() -cmatch '^(add|import)$') { $count++ }
        }
    }
    $count
}

# True when a property-selecting command is handed a human-text property name
# (-ExpandProperty Description, Sort-Object DisplayName, a name inside a list).
function Test-TextPropertyArgument($Command) {
    if ((Get-LowerName $Command) -cnotmatch $propertyCmdRe) { return $false }
    $elements = @($Command.CommandElements)
    for ($i = 1; $i -lt $elements.Count; $i++) {
        $node = $elements[$i]
        if ($node -is [Management.Automation.Language.CommandParameterAst]) { $node = $node.Argument }
        $items = @($node)
        if ($node -is [Management.Automation.Language.ArrayLiteralAst]) { $items = @($node.Elements) }
        foreach ($item in $items) {
            if ($item -is [Management.Automation.Language.StringConstantExpressionAst] -and $humanProps -contains $item.Value) { return $true }
        }
    }
    $false
}

# The copy strings of a row: Field (title, why, fixed, riskNote, steps), Lang,
# Name (as printed in a finding) and Text.
function Get-CopyTexts($Data) {
    foreach ($field in 'title', 'why', 'fixed', 'riskNote', 'steps') {
        $property = $Data.PSObject.Properties[$field]
        if (-not $property -or $property.Value -isnot [pscustomobject]) { continue }
        foreach ($lang in 'en', 'tr') {
            $value = $property.Value.PSObject.Properties[$lang]
            if (-not $value) { continue }
            $index = 0
            foreach ($text in @($value.Value)) {
                $index++
                # A blank string has no copy to check; the schema and RK1 own that.
                if ($text -isnot [string] -or $text.Trim().Length -eq 0) { continue }
                $name = "$field.$lang"
                if ($field -ceq 'steps') { $name = "steps.${lang}[$index]" }
                [pscustomobject]@{ Field = $field; Lang = $lang; Name = $name; Text = $text }
            }
        }
    }
}

# Sentence ends: a period or question mark followed by white space or the end.
function Get-SentenceCount([string]$Text) {
    [regex]::Matches($Text.Trim(), '[.?](?=\s|$)').Count
}

# CP1, CP2, CP4 to CP8 and CP10 to CP14 on one row: "<rule>|<reason>" strings.
function Get-CopyFindings($Data) {
    $out = New-Object Collections.Generic.List[string]
    $ignoreCase = [Text.RegularExpressions.RegexOptions]'IgnoreCase, CultureInvariant'
    $texts = @(Get-CopyTexts $Data)
    $sentences = @{}
    $steps = @{ en = 0; tr = 0 }
    foreach ($item in $texts) {
        $name = $item.Name
        $text = $item.Text
        $length = $text.Length
        $count = Get-SentenceCount $text
        $endsWithPeriod = $text.Trim().EndsWith('.')

        switch -CaseSensitive ($item.Field) {
            'title' {
                if ($endsWithPeriod) { $out.Add("CP1|$name ends with a period; a title is a command, not a sentence") }
                $first = ($text.Trim() -csplit '\s+')[0]
                if ($item.Lang -ceq 'en' -and $titleVerbs -cnotcontains $first) {
                    $out.Add("CP1|$name starts with '$first'; a title starts with one of: $($titleVerbs -join ', ')")
                }
                if ($length -gt 60) { $out.Add("CP2|$name is $length characters long; a title is at most 60") }
            }
            'why' {
                $sentences[$item.Lang] = $count
                if ($count -lt 1 -or $count -gt 2) { $out.Add("CP4|$name has $count sentences; why is one or two") }
                if ($length -gt 240) { $out.Add("CP4|$name is $length characters long; why is at most 240") }
            }
            'fixed' {
                if (-not $endsWithPeriod) { $out.Add("CP5|$name does not end with a period") }
                elseif ($count -ne 1) { $out.Add("CP5|$name has $count sentences; fixed is one") }
                if ($length -gt 140) { $out.Add("CP5|$name is $length characters long; fixed is at most 140") }
                if ([regex]::IsMatch($text, $restartWords[$item.Lang], $ignoreCase)) {
                    $out.Add("CP14|$name mentions a restart; the runtime says that from the restart field")
                }
            }
            'riskNote' {
                if ($count -lt 1 -or $count -gt 2) { $out.Add("CP8|$name has $count sentences; riskNote is one or two") }
                if ($length -gt 200) { $out.Add("CP8|$name is $length characters long; riskNote is at most 200") }
            }
            'steps' {
                $steps[$item.Lang]++
                if ($length -gt 160) { $out.Add("CP6|$name is $length characters long; a step is at most 160") }
                if (-not $endsWithPeriod) { $out.Add("CP6|$name does not end with a period") }
                if ($text -cmatch '^\s*\d+\s*[.)]') { $out.Add("CP6|$name carries its own number; the runtime numbers the steps") }
            }
        }

        if ($text -cmatch $copyCommandRe) { $out.Add("CP10|$name holds command text ('$($Matches[0])')") }
        if ($item.Lang -ceq 'en') {
            foreach ($pair in $glossary) {
                if ($text.IndexOf($pair[0], [StringComparison]::OrdinalIgnoreCase) -ge 0) { $out.Add("CP11|$name says '$($pair[0])'; the term is '$($pair[1])'") }
            }
        }
        if ($text -cnotmatch $copyCharsRe) {
            $bad = [regex]::Match($text, '[^\p{L}\p{Nd}\s.,;:''"()/?%\\-]').Value
            $out.Add("CP12|$name holds the character U+$(([int][char]$bad).ToString('X4')); copy uses letters, digits and . , ; : ' `" ( ) / - ? % only")
        }
        if ($text -cmatch '^\s|\s$|\s\s|[\r\n\t]') { $out.Add("CP13|$name has a leading, trailing or double space, or a line break") }
    }

    foreach ($lang in 'en', 'tr') {
        if ($Data.PSObject.Properties['steps'] -and ($steps[$lang] -lt 1 -or $steps[$lang] -gt 6)) {
            $out.Add("CP6|steps.$lang has $($steps[$lang]) items; steps has 1 to 6")
        }
    }
    if ($steps.en -ne $steps.tr) { $out.Add("CP7|steps has $($steps.en) items in en and $($steps.tr) in tr") }
    if ($sentences.ContainsKey('en') -and $sentences.ContainsKey('tr') -and $sentences.en -ne $sentences.tr) {
        $out.Add("CP7|why has $($sentences.en) sentences in en and $($sentences.tr) in tr")
    }
    $out.ToArray()
}

# AT1: the reasons a script compiles or imports native code. $Ast may be $null
# (text that does not parse is still searched for the words).
function Get-NativeCodeFindings([string]$Text, $Ast, [bool]$NativeModule) {
    $reasons = New-Object Collections.Generic.List[string]
    foreach ($word in $at1Declare) {
        if ($Text.IndexOf($word, [StringComparison]::OrdinalIgnoreCase) -ge 0) { $reasons.Add("declares a native import ($word)") }
    }
    if (-not $NativeModule) {
        foreach ($word in $at1Call) {
            if ($Text.IndexOf($word, [StringComparison]::OrdinalIgnoreCase) -ge 0) { $reasons.Add("calls native code in memory ($word); only $nativeModule may") }
        }
    }
    if ($Ast) {
        foreach ($command in (Find-Ast $Ast ([Management.Automation.Language.CommandAst]))) {
            if ((Get-LowerName $command) -cne 'add-type') { continue }
            $byName = $false
            $other = $false
            $elements = @($command.CommandElements)
            for ($i = 1; $i -lt $elements.Count; $i++) {
                $element = $elements[$i]
                if ($element -isnot [Management.Automation.Language.CommandParameterAst]) { $other = $true; continue }
                if ('assemblyname'.StartsWith($element.ParameterName.ToLowerInvariant(), [StringComparison]::Ordinal)) {
                    $byName = $true
                    if (-not $element.Argument) { $i++ }
                }
                else { $other = $true }
            }
            if (-not $byName -or $other) { $reasons.Add('Add-Type compiles or loads code; only Add-Type -AssemblyName <name> is allowed') }
        }
    }
    @($reasons | Select-Object -Unique)
}

# NX1: true when the node is the full System32 path, or a variable (or a member
# of one) that the script assigned such a path or, in a cleanup row, the result
# of Get-Command.
function Test-TrustedTool($Node, $Trusted) {
    if ($Node -is [Management.Automation.Language.ExpandableStringExpressionAst]) { return ($Node.Value -cmatch $system32Re) }
    if ($Node -is [Management.Automation.Language.MemberExpressionAst] -and $Node -isnot [Management.Automation.Language.InvokeMemberExpressionAst]) { $Node = $Node.Expression }
    if ($Node -is [Management.Automation.Language.VariableExpressionAst]) { return $Trusted.ContainsKey($Node.VariablePath.UserPath.ToLowerInvariant()) }
    $false
}

# NX1: the node that names the file of a Start-Process call (-FilePath, any
# unambiguous prefix of it, or the first positional argument), or nothing.
function Get-StartProcessFile($Command) {
    $elements = @($Command.CommandElements)
    for ($i = 1; $i -lt $elements.Count; $i++) {
        $element = $elements[$i]
        if ($element -is [Management.Automation.Language.CommandParameterAst]) {
            if ('filepath'.StartsWith($element.ParameterName.ToLowerInvariant(), [StringComparison]::Ordinal)) {
                if ($element.Argument) { return $element.Argument }
                if ($i + 1 -lt $elements.Count) { return $elements[$i + 1] }
                return
            }
            continue
        }
        if ($i -eq 1) { return $element }
    }
}

# NX1 in a runtime script: the Start-Process calls whose file is a bare word or
# a constant text, or is not named at all.
function Get-BareStartFindings($Ast) {
    $reasons = New-Object Collections.Generic.List[string]
    foreach ($command in (Find-Ast $Ast ([Management.Automation.Language.CommandAst]))) {
        $name = $command.GetCommandName()
        if (-not $name -or $name.ToLowerInvariant() -cnotmatch '^(start-process|saps|start)$') { continue }
        $file = Get-StartProcessFile $command
        if ($null -eq $file -or $file -is [Management.Automation.Language.StringConstantExpressionAst]) {
            $reasons.Add("Start-Process names its file by a bare name ($($command.Extent.Text)); build the full path from the system directory and pass it as -FilePath")
        }
    }
    @($reasons | Select-Object -Unique)
}

# NX1: the reasons an apply or revert command starts a native tool some other way.
function Get-NativeCallFindings($Ast, [bool]$ToolLookup) {
    $reasons = New-Object Collections.Generic.List[string]
    $trusted = @{}
    foreach ($assign in (Find-Ast $Ast ([Management.Automation.Language.AssignmentStatementAst]))) {
        if ($assign.Left -isnot [Management.Automation.Language.VariableExpressionAst]) { continue }
        $key = $assign.Left.VariablePath.UserPath.ToLowerInvariant()
        $right = $assign.Right
        if ($right -is [Management.Automation.Language.CommandExpressionAst] -and (Test-TrustedTool $right.Expression @{})) { $trusted[$key] = $true }
        elseif ($ToolLookup -and $right.Extent.Text -cmatch '\bGet-Command\b') { $trusted[$key] = $true }
    }
    $how = 'call it as & "$env:SystemRoot\System32\<name>.exe"'
    foreach ($command in (Find-Ast $Ast ([Management.Automation.Language.CommandAst]))) {
        $elements = @($command.CommandElements)
        $name = $command.GetCommandName()
        if (-not $name) {
            if ($elements[0] -is [Management.Automation.Language.ScriptBlockExpressionAst]) { continue }
            if (-not (Test-TrustedTool $elements[0] $trusted)) { $reasons.Add("runs $($elements[0].Extent.Text), which is not a full System32 path; $how") }
            continue
        }
        if (Test-Native $name) { $reasons.Add("calls the native tool '$name' by a bare name or a fixed path; $how"); continue }
        if ($name.ToLowerInvariant() -cnotmatch '^(start-process|saps|start)$') { continue }
        $file = Get-StartProcessFile $command
        if ($null -eq $file -or -not (Test-TrustedTool $file $trusted)) { $reasons.Add("Start-Process does not name its file as a full System32 path; pass -FilePath `"`$env:SystemRoot\System32\<name>.exe`"") }
    }
    @($reasons | Select-Object -Unique)
}

# EX1: true when the script turns one exit code into success by hand:
# if ($LASTEXITCODE -eq <n>) { $global:LASTEXITCODE = 0 }.
function Test-ExitCodeMapped($Ast) {
    foreach ($if in (Find-Ast $Ast ([Management.Automation.Language.IfStatementAst]))) {
        foreach ($clause in @($if.Clauses)) {
            if ($clause.Item1.Extent.Text -cnotmatch 'LASTEXITCODE\s+-(eq|in)\b') { continue }
            foreach ($assign in (Find-Ast $clause.Item2 ([Management.Automation.Language.AssignmentStatementAst]))) {
                if ($assign.Left.Extent.Text -cmatch 'LASTEXITCODE') { return $true }
            }
        }
    }
    $false
}

# GR1: the reasons the revert of a game row does not put the game's own
# default back. $Data is the row; both scripts parse.
function Get-GameRevertFindings($Revert, $Data) {
    $reasons = New-Object Collections.Generic.List[string]
    $writes = @(Find-Ast $Revert ([Management.Automation.Language.CommandAst]) | Where-Object { (Get-LowerName $_) -ceq 'set-fpsgamevalue' })
    if ($writes.Count -eq 0) { $reasons.Add('apply writes the game file with Set-FpsGameValue, but revert does not'); return $reasons.ToArray() }
    $target = $null
    if ($Data.PSObject.Properties['target'] -and $Data.target.PSObject.Properties['value'] -and $Data.target.value -isnot [bool]) {
        $target = [string]::Format([Globalization.CultureInfo]::InvariantCulture, '{0}', $Data.target.value).Trim()
    }
    foreach ($write in $writes) {
        $value = $null
        $elements = @($write.CommandElements)
        for ($i = 1; $i -lt $elements.Count; $i++) {
            if ($elements[$i] -is [Management.Automation.Language.CommandParameterAst] -and $elements[$i].ParameterName -ceq 'Value') {
                if ($elements[$i].Argument) { $value = $elements[$i].Argument } elseif ($i + 1 -lt $elements.Count) { $value = $elements[$i + 1] }
            }
        }
        if ($null -eq $value -or $value.Extent.Text -cmatch '\$Target\b') {
            $reasons.Add('revert writes $Target; it writes the game''s own default: a recorded literal, or the value the file''s own comment states')
        }
        elseif ($value -is [Management.Automation.Language.ConstantExpressionAst] -and $null -ne $target -and [string]::Equals([string]::Format([Globalization.CultureInfo]::InvariantCulture, '{0}', $value.Value).Trim(), $target, [StringComparison]::Ordinal)) {
            $reasons.Add("revert writes the target '$target' again; a row that restores the game's default is a guard (guard: true) with no revert")
        }
    }
    $fromFile = $false
    foreach ($source in @($Data.sources)) { if ($source -is [pscustomobject]) { $fromFile = $true } }
    if (-not $fromFile) { $reasons.Add('no game-file source records the default that revert writes') }
    @($reasons | Select-Object -Unique)
}

# CL1: the reasons a cleanup row could delete or report something it did not
# measure. $Detect and $Apply are parsed scripts (Ast, Errors).
function Get-CleanupFindings($Detect, $Apply) {
    $reasons = New-Object Collections.Generic.List[string]
    $L = 'Management.Automation.Language'
    foreach ($pair in @(@('detect', $Detect), @('apply', $Apply))) {
        foreach ($command in (Find-Ast $pair[1].Ast ([Management.Automation.Language.CommandAst]))) {
            if ((Get-LowerName $command) -cmatch '^(write-host|write-output|write-information|echo|write|out-host|out-default)$') {
                $reasons.Add("$($pair[0]) prints ($($command.GetCommandName())); the runtime prints the size it measured")
            }
        }
    }
    # The first statement, when it is "$files = ...".
    $first = @{}
    foreach ($pair in @(@('detect', $Detect), @('apply', $Apply))) {
        $first[$pair[0]] = $null
        $statements = @($pair[1].Ast.EndBlock.Statements)
        if ($statements.Count -gt 0 -and $statements[0] -is [Management.Automation.Language.AssignmentStatementAst] -and
            $statements[0].Left -is [Management.Automation.Language.VariableExpressionAst] -and $statements[0].Left.VariablePath.UserPath -ceq 'files') {
            $first[$pair[0]] = $statements[0].Extent.Text.Trim()
        }
    }
    $deletes = @(Find-Ast $Apply.Ast ([Management.Automation.Language.CommandAst]) | Where-Object { (Get-LowerName $_) -cmatch $removeCmdRe })
    $methodDeletes = @(Find-Ast $Apply.Ast ([Management.Automation.Language.InvokeMemberExpressionAst]) | Where-Object {
            $_.Member -is [Management.Automation.Language.StringConstantExpressionAst] -and $_.Member.Value -ceq 'Delete' })
    if ($methodDeletes.Count -gt 0) { $reasons.Add('apply deletes with a .Delete() call; a file list is deleted as "$files | Remove-Item"') }

    $measures = @(Find-Ast $Detect.Ast ([Management.Automation.Language.CommandAst]) | Where-Object { (Get-LowerName $_) -cmatch '^(measure-object|measure)$' }).Count -gt 0
    foreach ($member in (Find-Ast $Detect.Ast ([Management.Automation.Language.MemberExpressionAst]))) {
        if ($member.Member -is [Management.Automation.Language.StringConstantExpressionAst] -and 'Length', 'Sum', 'Size' -ccontains $member.Member.Value) { $measures = $true }
    }

    if ($deletes.Count -gt 0 -or $methodDeletes.Count -gt 0) {
        # file list
        if (-not $first.detect -or -not $first.apply) { $reasons.Add('a row that deletes files starts detect and apply with the same "$files = ..." statement') }
        elseif ($first.detect -cne $first.apply) { $reasons.Add('detect and apply build $files differently, so apply could delete what detect did not measure') }
        $later = @($Detect.Ast.EndBlock.Statements | Select-Object -Skip 1 | ForEach-Object { $_.Extent.Text }) -join ';'
        if ($first.detect -and ($later -cnotmatch '\$files\b' -or -not $measures)) { $reasons.Add('detect does not measure $files') }
        foreach ($delete in $deletes) {
            $pipeline = $delete.Parent
            $elements = @()
            if ($pipeline -is [Management.Automation.Language.PipelineAst]) { $elements = @($pipeline.PipelineElements) }
            $fed = $elements.Count -eq 2 -and [object]::ReferenceEquals($elements[1], $delete) -and
                $elements[0] -is [Management.Automation.Language.CommandExpressionAst] -and
                $elements[0].Expression -is [Management.Automation.Language.VariableExpressionAst] -and $elements[0].Expression.VariablePath.UserPath -ceq 'files'
            if (-not $fed) { $reasons.Add("apply deletes with '$($delete.Extent.Text)'; every delete is `"`$files | Remove-Item ...`"") }
        }
    }
    else {
        # a tool does the work
        if ($measures) { $reasons.Add('a tool does the work, so detect measures nothing: it answers -1 (size not known) or 0 (nothing to do)') }
        foreach ($constant in (Find-Ast $Detect.Ast ([Management.Automation.Language.ConstantExpressionAst]))) {
            if ($constant -is [Management.Automation.Language.StringConstantExpressionAst]) { continue }
            if ($constant.Value -is [ValueType] -and $constant.Value -isnot [bool] -and [double]$constant.Value -gt 0 -and
                $constant.Parent -is [Management.Automation.Language.CommandExpressionAst]) {
                $reasons.Add("a tool does the work, so detect cannot answer the size $($constant.Value)")
            }
        }
    }
    @($reasons | Select-Object -Unique)
}

# IN1: the reasons the instances command keys its devices by something unstable.
function Get-InstanceIdFindings($Ast, [bool]$Adapter) {
    $reasons = New-Object Collections.Generic.List[string]
    $pnp = $false
    foreach ($table in (Find-Ast $Ast ([Management.Automation.Language.HashtableAst]))) {
        foreach ($pair in @($table.KeyValuePairs)) {
            if ($pair.Item1 -isnot [Management.Automation.Language.StringConstantExpressionAst] -or $pair.Item1.Value -cne 'id') { continue }
            foreach ($member in (Find-Ast $pair.Item2 ([Management.Automation.Language.MemberExpressionAst]))) {
                if ($member.Member -isnot [Management.Automation.Language.StringConstantExpressionAst]) { continue }
                if ($unstableIds -contains $member.Member.Value) { $reasons.Add("keys an instance by $($member.Member.Value), which changes with the order or with a rename") }
                if ($member.Member.Value -ceq 'PnPDeviceID') { $pnp = $true }
            }
        }
    }
    if ($Adapter -and -not $pnp) { $reasons.Add('an adapter row keys its instances by id = <adapter>.PnPDeviceID (C5)') }
    @($reasons | Select-Object -Unique)
}

# LN5: the reasons a read field runs something its text does not name.
function Get-HiddenCommandFindings($Ast) {
    $reasons = New-Object Collections.Generic.List[string]
    foreach ($command in (Find-Ast $Ast ([Management.Automation.Language.CommandAst]))) {
        $name = Get-LowerName $command
        if ($name -cmatch '^(invoke-expression|iex)$') { $reasons.Add('runs Invoke-Expression') }
        elseif (-not $name -and $command.CommandElements[0] -isnot [Management.Automation.Language.ScriptBlockExpressionAst]) {
            $reasons.Add("runs a command whose name is not a literal ($($command.CommandElements[0].Extent.Text))")
        }
    }
    @($reasons | Select-Object -Unique)
}

# RD1: the names of the registry and file writes in a read field.
function Get-ReadFieldWrites($Ast) {
    $writes = New-Object Collections.Generic.List[string]
    foreach ($command in (Find-Ast $Ast ([Management.Automation.Language.CommandAst]))) {
        $name = $command.GetCommandName()
        if (-not $name) { continue }
        $lower = $name.ToLowerInvariant()
        if ($lower -cmatch '^(set-itemproperty|new-itemproperty|sp)$' -or $lower -cmatch $removeCmdRe) { $writes.Add($name) }
        elseif ($lower -cmatch '^reg(\.exe)?$' -and $command.CommandElements.Count -gt 1) {
            $verb = $command.CommandElements[1]
            if ($verb -is [Management.Automation.Language.StringConstantExpressionAst] -and $verb.Value.ToLowerInvariant() -cmatch '^(add|import|delete|copy|restore|load|unload)$') { $writes.Add("$name $($verb.Value)") }
        }
    }
    foreach ($write in @(Get-FileWrites $Ast)) { $writes.Add($write) }
    @($writes | Select-Object -Unique)
}

# ---- LN4: case-folding patterns ----------------------------------------------
# The literal text of a pattern operand, or $null when it is not a literal.
# A replace/split operand may be a list: its first element is the pattern.
function Get-PatternLiteral($Node) {
    if ($Node -is [Management.Automation.Language.ArrayLiteralAst]) { $Node = $Node.Elements[0] }
    while ($Node -is [Management.Automation.Language.ParenExpressionAst]) {
        $inner = @($Node.Pipeline.PipelineElements)
        if ($inner.Count -ne 1 -or $inner[0] -isnot [Management.Automation.Language.CommandExpressionAst]) { return $null }
        $Node = $inner[0].Expression
    }
    if ($Node -is [Management.Automation.Language.StringConstantExpressionAst]) { return $Node.Value }
    if ($Node -is [Management.Automation.Language.ExpandableStringExpressionAst]) {
        return ($Node.Value -creplace '\$\{[^}]*\}|\$\([^)]*\)|\$[A-Za-z_][\w:]*', '')
    }
    $null
}

# An ASCII letter range inside brackets, or the letter i/I (the Turkish pair).
function Test-FoldingPattern([string]$Pattern) {
    ($Pattern -cmatch '[iI]') -or ($Pattern -cmatch '\[[^\]]*[A-Za-z]-[A-Za-z][^\]]*\]')
}

# An inline option that turns case-insensitivity on: (?i) (?mi) (?i:...) (?i-s).
function Test-InlineIgnoreCase([string]$Pattern) {
    $Pattern -cmatch '\(\?[imnsx]*i[imnsx]*(-[imnsx]+)?[:)]'
}

# The pattern argument of a Select-String call: -Pattern, else the first positional.
function Get-SelectStringPattern($Command) {
    $switches = 'AllMatches', 'CaseSensitive', 'List', 'NotMatch', 'Quiet', 'SimpleMatch', 'Raw'
    $elements = @($Command.CommandElements)
    $positional = 0
    for ($i = 1; $i -lt $elements.Count; $i++) {
        $element = $elements[$i]
        if ($element -is [Management.Automation.Language.CommandParameterAst]) {
            $name = $element.ParameterName
            if ($name.Length -ge 4 -and 'Pattern'.StartsWith($name, [StringComparison]::OrdinalIgnoreCase)) {
                if ($element.Argument) { return $element.Argument }
                if ($i + 1 -lt $elements.Count) { return $elements[$i + 1] }
                return $null
            }
            if ($element.Argument) { continue }
            $isSwitch = $false
            foreach ($candidate in $switches) { if ($candidate.StartsWith($name, [StringComparison]::OrdinalIgnoreCase)) { $isSwitch = $true } }
            if (-not $isSwitch) { $i++ }
            continue
        }
        if ($positional -eq 0) { return $element }
        $positional++
    }
    $null
}

function Test-SelectStringCaseSensitive($Command) {
    foreach ($element in $Command.CommandElements) {
        if ($element -is [Management.Automation.Language.CommandParameterAst] -and
            $element.ParameterName.Length -ge 2 -and
            'CaseSensitive'.StartsWith($element.ParameterName, [StringComparison]::OrdinalIgnoreCase)) { return $true }
    }
    $false
}

# One reason per case-folding or ignore-case pattern found in the script.
function Get-CaseFoldFindings($Ast) {
    $reasons = New-Object Collections.Generic.List[string]
    foreach ($binary in (Find-Ast $Ast ([Management.Automation.Language.BinaryExpressionAst]))) {
        $kind = $binary.Operator.ToString()
        if ($kind -cnotmatch '^[IC](match|notmatch|like|notlike|replace|split)$') { continue }
        $pattern = Get-PatternLiteral $binary.Right
        if ($null -eq $pattern) { continue }
        $base = $kind.Substring(1).ToLowerInvariant()
        if ($kind[0] -ceq 'I') {
            if (Test-FoldingPattern $pattern) { $reasons.Add("-$base folds case by the thread culture on the pattern '$pattern'; use -c$base") }
        }
        elseif ($base -cnotmatch '^(like|notlike)$' -and (Test-InlineIgnoreCase $pattern)) {
            $reasons.Add("-c$base pattern '$pattern' turns case-insensitivity back on with an inline option")
        }
    }
    foreach ($command in (Find-Ast $Ast ([Management.Automation.Language.CommandAst]))) {
        $name = $command.GetCommandName()
        if (-not $name -or $name.ToLowerInvariant() -cnotmatch '^(select-string|sls)$') { continue }
        $patternNode = Get-SelectStringPattern $command
        if ($null -eq $patternNode) { continue }
        $pattern = Get-PatternLiteral $patternNode
        if ($null -eq $pattern) { continue }
        if (Test-SelectStringCaseSensitive $command) {
            if (Test-InlineIgnoreCase $pattern) { $reasons.Add("Select-String -CaseSensitive pattern '$pattern' turns case-insensitivity back on with an inline option") }
        }
        elseif (Test-FoldingPattern $pattern) { $reasons.Add("Select-String without -CaseSensitive folds case by the thread culture on the pattern '$pattern'") }
    }
    foreach ($switch in (Find-Ast $Ast ([Management.Automation.Language.SwitchStatementAst]))) {
        $flags = $switch.Flags
        $regex = (($flags -band [Management.Automation.Language.SwitchFlags]::Regex) -ne 0)
        $wildcard = (($flags -band [Management.Automation.Language.SwitchFlags]::Wildcard) -ne 0)
        if (-not ($regex -or $wildcard)) { continue }
        $sensitive = (($flags -band [Management.Automation.Language.SwitchFlags]::CaseSensitive) -ne 0)
        $label = if ($regex) { '-Regex' } else { '-Wildcard' }
        foreach ($clause in @($switch.Clauses)) {
            $pattern = Get-PatternLiteral $clause.Item1
            if ($null -eq $pattern) { continue }
            if ($sensitive) {
                if ($regex -and (Test-InlineIgnoreCase $pattern)) { $reasons.Add("switch $label -CaseSensitive pattern '$pattern' turns case-insensitivity back on with an inline option") }
            }
            elseif (Test-FoldingPattern $pattern) {
                $reasons.Add("switch $label without -CaseSensitive folds case by the thread culture on the pattern '$pattern'")
            }
        }
    }
    @($reasons | Select-Object -Unique)
}

# ---- FS1: file writes --------------------------------------------------------
# The type names an expression stands for: [T], ([T]), [type]'T', or a variable
# assigned one of those.
function Get-ReceiverTypeNames($Expression, $VariableTypes) {
    $node = $Expression
    while ($node -is [Management.Automation.Language.ParenExpressionAst]) {
        $inner = @($node.Pipeline.PipelineElements)
        if ($inner.Count -ne 1 -or $inner[0] -isnot [Management.Automation.Language.CommandExpressionAst]) { return @() }
        $node = $inner[0].Expression
    }
    if ($node -is [Management.Automation.Language.TypeExpressionAst]) { return @($node.TypeName.Name) }
    if ($node -is [Management.Automation.Language.ConvertExpressionAst] -and
        $node.Type.TypeName.Name.ToLowerInvariant() -ceq 'type' -and
        $node.Child -is [Management.Automation.Language.StringConstantExpressionAst]) { return @($node.Child.Value) }
    if ($node -is [Management.Automation.Language.VariableExpressionAst]) {
        $key = $node.VariablePath.UserPath.ToLowerInvariant()
        if ($VariableTypes.ContainsKey($key)) { return @($VariableTypes[$key]) }
    }
    @()
}

# A stream argument list that only reads: a Read access and no write marker.
function Test-ReadOnlyStreamText([string]$Text) {
    ($Text -cmatch '\b[Rr]ead\b') -and ($Text -cnotmatch '[Ww]rite|[Aa]ppend|[Cc]reate|[Tt]runcate')
}

# Names of the file-writing calls in the script: cmdlets, .NET methods (by type
# and by method name, also through a variable holding the type), writers,
# FileStream opened for writing, instance Save/WriteAll*/CreateText, redirection.
function Get-FileWrites($Ast) {
    $writes = New-Object Collections.Generic.List[string]

    $variableTypes = @{}
    foreach ($assign in (Find-Ast $Ast ([Management.Automation.Language.AssignmentStatementAst]))) {
        if ($assign.Left -isnot [Management.Automation.Language.VariableExpressionAst]) { continue }
        if ($assign.Right -isnot [Management.Automation.Language.CommandExpressionAst]) { continue }
        $names = @(Get-ReceiverTypeNames $assign.Right.Expression @{})
        if ($names.Count -eq 0) { continue }
        $key = $assign.Left.VariablePath.UserPath.ToLowerInvariant()
        $known = @()
        if ($variableTypes.ContainsKey($key)) { $known = @($variableTypes[$key]) }
        $variableTypes[$key] = $known + $names
    }

    foreach ($command in (Find-Ast $Ast ([Management.Automation.Language.CommandAst]))) {
        $name = $command.GetCommandName()
        if (-not $name) { continue }
        $lower = $name.ToLowerInvariant()
        if ($lower -cmatch $fileWriteCmdRe) { $writes.Add($name) }
        elseif (@($command.CommandElements | Where-Object { $_ -is [Management.Automation.Language.CommandParameterAst] -and $_.ParameterName.ToLowerInvariant() -cmatch '^outf(i(l(e)?)?)?$' }).Count -gt 0) {
            # A download or an output written to a file, whatever the cmdlet.
            $writes.Add("$name -OutFile")
        }
        elseif ($lower -ceq 'new-object') {
            $text = $command.Extent.Text
            if ($text -cmatch '(Stream|Binary)Writer') { $writes.Add('New-Object file writer') }
            elseif ($text -cmatch 'FileStream' -and -not (Test-ReadOnlyStreamText $text)) { $writes.Add('New-Object file stream') }
        }
    }

    foreach ($call in (Find-Ast $Ast ([Management.Automation.Language.InvokeMemberExpressionAst]))) {
        if ($call.Member -isnot [Management.Automation.Language.StringConstantExpressionAst]) { continue }
        $method = $call.Member.Value
        $methodLower = $method.ToLowerInvariant()
        if (-not $call.Static) {
            if ($methodLower -cmatch $instanceWriteRe) { $writes.Add(".$method") }
            continue
        }
        foreach ($typeName in @(Get-ReceiverTypeNames $call.Expression $variableTypes)) {
            $typeLower = $typeName.ToLowerInvariant()
            if ($typeLower -cnotmatch $fileTypeRe) { continue }
            $kind = $typeLower -creplace '^(system\.)?io\.', ''
            $isWrite = $false
            if ($kind -ceq 'file') {
                $isWrite = ($methodLower -cmatch $fileStaticWriteRe) -or ($methodLower -ceq 'open' -and -not (Test-ReadOnlyStreamText $call.Extent.Text))
            }
            elseif ($kind -ceq 'directory') { $isWrite = ($methodLower -cmatch '^(create|move|delete|set)') }
            elseif ($kind -ceq 'filestream') { $isWrite = ($methodLower -ceq 'new' -and -not (Test-ReadOnlyStreamText $call.Extent.Text)) }
            else { $isWrite = ($methodLower -ceq 'new' -or $methodLower -cmatch '^create') }
            if ($isWrite) { $writes.Add("${typeName}::$method") }
        }
    }

    foreach ($redirect in (Find-Ast $Ast ([Management.Automation.Language.FileRedirectionAst]))) {
        if ($redirect.Location.Extent.Text -cne '$null') { $writes.Add('redirection') }
    }
    @($writes | Select-Object -Unique)
}

# Checks one root and returns its findings, one "<rule-id> <file>: <reason>"
# line each, and the number of catalogue rows it checked. Add-Finding and Get-Rel read $findings and $rootFull from this
# function's scope.
function Invoke-GateRules {
    param([Parameter(Mandatory)][string]$Root)

    $ErrorActionPreference = 'Stop'
    $findings = New-Object Collections.Generic.List[string]
    if (-not (Test-Path -LiteralPath $Root -PathType Container)) {
        $findings.Add("LD1 ${Root}: root folder not found")
        return [pscustomobject]@{ Findings = $findings.ToArray(); Rows = 0 }
    }
    $rootFull = (Resolve-Path -LiteralPath $Root).ProviderPath.TrimEnd('\', '/')
    $rows = @()
    $titles = @{
        en = New-Object 'Collections.Generic.Dictionary[string,string]' ([StringComparer]::Ordinal)
        tr = New-Object 'Collections.Generic.Dictionary[string,string]' ([StringComparer]::Ordinal)
    }
    # Case-insensitive matching must not depend on the machine culture (Turkish I).
    $culture = [Threading.Thread]::CurrentThread.CurrentCulture
    [Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::InvariantCulture
    try {
        # ---- tweaks -----------------------------------------------------------------
        $tweaksRoot = Join-Path $rootFull 'tweaks'
        # A gate that checked nothing must not read as green.
        if (-not (Test-Path -LiteralPath $tweaksRoot -PathType Container)) {
            Add-Finding 'LD1' 'tweaks' 'the tweaks folder does not exist'
        }
        else {
            try {
                $rows = @(Get-FpsCatalogue -Root $tweaksRoot)
                if ($rows.Count -eq 0) { Add-Finding 'LD1' 'tweaks' 'the catalogue holds no row' }
            }
            catch { Add-Finding 'LD1' 'tweaks' $_.Exception.Message }

            foreach ($row in $rows) {
                $file = Get-Rel $row.Path
                $data = $row.Data

                # ID1
                if ($row.Id -cnotmatch '^[a-z0-9_]+:[a-z0-9_]+$') {
                    Add-Finding 'ID1' $file "path gives the id '$($row.Id)', which is not <category>:<name> in lower case letters, digits and underscore"
                }

                # CP15; a folder name that is not an id is ID1's finding
                $category = $row.Category
                if ($category -cmatch '^[a-z0-9_]+$' -and $categories -cnotcontains $category -and $category -cnotmatch $gameCategoryRe) {
                    Add-Finding 'CP15' $file "the folder '$category' is not a category ($($categories -join ', ')) and not game_<title>"
                }

                # CP copy rules; CP3 needs every title seen so far
                foreach ($entry in @(Get-CopyFindings $data)) {
                    $parts = $entry.Split([char[]]'|', 2)
                    Add-Finding $parts[0] $file $parts[1]
                }
                foreach ($item in @(Get-CopyTexts $data)) {
                    if ($item.Field -cne 'title') { continue }
                    $seen = $titles[$item.Lang]
                    if ($seen.ContainsKey($item.Text)) { Add-Finding 'CP3' $file "$($item.Name) repeats the title of $($seen[$item.Text])" }
                    else { $seen[$item.Text] = $file }
                }

                # GD1
                $apply = $data.PSObject.Properties['apply']
                $revert = $data.PSObject.Properties['revert']
                if ($apply -and $revert -and $apply.Value -is [string] -and $revert.Value -is [string] -and $apply.Value.Trim() -ceq $revert.Value.Trim()) {
                    Add-Finding 'GD1' $file 'revert repeats apply: a row that restores the default says guard: true and carries no revert'
                }

                # RK1
                if ([string]$data.risk -ceq 'advanced') {
                    $note = $data.PSObject.Properties['riskNote']
                    foreach ($lang in 'en', 'tr') {
                        $value = $null
                        if ($note -and $note.Value -is [pscustomobject] -and $note.Value.PSObject.Properties[$lang]) { $value = $note.Value.PSObject.Properties[$lang].Value }
                        if ($value -isnot [string] -or $value.Trim().Length -eq 0) { Add-Finding 'RK1' $file "the risk is advanced and riskNote.$lang is missing" }
                    }
                }

                # SR1, SR2
                $sources = $data.PSObject.Properties['sources']
                if ($sources -and 'moderate', 'advanced' -ccontains [string]$data.risk -and @($sources.Value).Count -lt 2) {
                    Add-Finding 'SR2' $file "the risk is $($data.risk), which needs at least 2 sources; sources has $(@($sources.Value).Count)"
                }
                if ($sources) {
                    foreach ($source in @($sources.Value)) {
                        if ($source -isnot [pscustomobject]) { continue }
                        if ($row.Category -cnotmatch $gameCategoryRe) {
                            Add-Finding 'SR1' $file 'a game-file source is only for a row under tweaks/game_<title>'
                        }
                        $gameFile = [string]$source.gameFile
                        if ($gameFile -cmatch '^[\\/]' -or $gameFile -cmatch '^[A-Za-z]:' -or $gameFile -cmatch '(^|[\\/])\.\.([\\/]|$)') {
                            Add-Finding 'SR1' $file "gameFile '$gameFile' is not a path inside the game's own folders"
                        }
                    }
                }

                # C4 outside tr fields
                foreach ($text in @(Get-JsonStrings $data $true)) {
                    if ($text -cmatch $turkishRe) { Add-Finding 'C4' $file 'Turkish letters outside a tr field'; break }
                }

                # C11 in the copy fields
                foreach ($name in 'title', 'why', 'fixed', 'riskNote') {
                    $property = $data.PSObject.Properties[$name]
                    if (-not $property) { continue }
                    foreach ($text in @(Get-JsonStrings $property.Value $false)) {
                        if ($text.ToLowerInvariant() -cmatch '(\d\s*(%|ms\b|fps\b))|(%\s*\d)') { Add-Finding 'C11' $file "$name claims a measured number: '$text'"; break }
                    }
                }

                # command rules
                $registryWrites = 0
                $isCleanup = [string]$data.kind -ceq 'cleanup'
                $applicableText = if ($data.PSObject.Properties['applicable']) { [string]$data.applicable } else { '' }
                $toolLookup = $isCleanup -and $applicableText -cmatch '\bGet-Command\b'
                $userFields = @()
                $startsTool = $false
                foreach ($item in @(Get-CommandFields $data)) {
                    $field = $item.Field
                    $text = $item.Text

                    if ($field -cne 'applicable' -and $text -match $perUserRe) { $userFields += $field }

                    if ($text -cmatch $turkishRe) { Add-Finding 'C4' $file "Turkish letters in $field" }
                    if ($text -match $c9Re -or $text -cmatch $c9ProfileRe -or $text -match $c9DriveRe) {
                        Add-Finding 'C9' $file "machine-specific literal in $field"
                    }

                    $parsed = Read-Script $text
                    if ($parsed.Errors.Count -gt 0) {
                        Add-Finding 'LN3' $file "$field does not parse: $($parsed.Errors[0].Message)"
                        foreach ($reason in @(Get-NativeCodeFindings $text $null $false)) { Add-Finding 'AT1' $file "$field $reason" }
                        continue
                    }
                    $ast = $parsed.Ast

                    foreach ($reason in @(Get-NativeCodeFindings $text $ast $false)) { Add-Finding 'AT1' $file "$field $reason" }
                    if ($field -ceq 'apply' -or $field -ceq 'revert') {
                        foreach ($reason in @(Get-NativeCallFindings $ast $toolLookup)) { Add-Finding 'NX1' $file "$field $reason" }
                        if (Test-ExitCodeMapped $ast) { Add-Finding 'EX1' $file "$field turns an exit code into success by hand; name the code in okExit" }
                        if ($text -cmatch '\\System32\\[A-Za-z0-9_-]+\.exe' -or $text -cmatch '\bGet-Command\b') { $startsTool = $true }
                    }
                    if ($field -ceq 'instances') {
                        foreach ($reason in @(Get-InstanceIdFindings $ast ($row.Category -ceq 'adapters'))) { Add-Finding 'IN1' $file "instances $reason" }
                    }

                    if ($field -in 'applicable', 'instances', 'detect', 'volume', 'target.command') {
                        foreach ($command in (Find-Ast $ast ([Management.Automation.Language.CommandAst]))) {
                            $name = $command.GetCommandName()
                            if ($name -and (Test-Native $name) -and (Test-OutputUsed $command)) {
                                Add-Finding 'LN1' $file "$field uses the output of the native command '$name'"
                            }
                        }
                        foreach ($reason in @(Get-HiddenCommandFindings $ast)) { Add-Finding 'LN5' $file "$field $reason" }
                        $readWrites = @(Get-ReadFieldWrites $ast)
                        if ($readWrites.Count -gt 0) { Add-Finding 'RD1' $file "$field writes ($($readWrites -join ', '))" }
                    }

                    $textUse = $false
                    foreach ($member in (Find-Ast $ast ([Management.Automation.Language.MemberExpressionAst]))) {
                        if ($member -is [Management.Automation.Language.InvokeMemberExpressionAst] -or $member.Static) { continue }
                        if ($member.Member -isnot [Management.Automation.Language.StringConstantExpressionAst]) { continue }
                        if ($humanProps -contains $member.Member.Value -and (Test-TextUse $member)) { $textUse = $true }
                    }
                    foreach ($command in (Find-Ast $ast ([Management.Automation.Language.CommandAst]))) {
                        if (Test-TextWhereObject $command) { $textUse = $true }
                        if (Test-TextPropertyArgument $command) { $textUse = $true }
                    }
                    if ($textUse) { Add-Finding 'LN2' $file "$field compares, parses or selects a human-text property" }

                    foreach ($reason in @(Get-CaseFoldFindings $ast)) { Add-Finding 'LN4' $file "$field $reason" }

                    if ($field -eq 'apply') { $registryWrites = Get-RegistryWriteCount $ast }
                }

                # LN6, LN7, LN8, ED1
                foreach ($reason in @(Get-EnumTextFindings $data)) { Add-Finding 'LN6' $file $reason }
                foreach ($reason in @(Get-WildcardNameFindings $data)) { Add-Finding 'LN7' $file $reason }
                foreach ($reason in @(Get-CultureCallFindings $data)) { Add-Finding 'LN8' $file $reason }
                foreach ($reason in @(Get-EditionFindings $data)) { Add-Finding 'ED1' $file $reason }

                # CL1
                if ($isCleanup) {
                    foreach ($item in @(Get-CopyTexts $data)) {
                        if ($item.Text -cmatch '\d\s*(KB|MB|GB|TB)\b') { Add-Finding 'CL1' $file "$($item.Name) states a size; the runtime prints the size it measured" }
                    }
                    $detectText = if ($data.PSObject.Properties['detect']) { [string]$data.detect } else { '' }
                    $applyText = if ($data.PSObject.Properties['apply']) { [string]$data.apply } else { '' }
                    $detectScript = Read-Script $detectText
                    $applyScript = Read-Script $applyText
                    if ($detectText -and $applyText -and $detectScript.Errors.Count -eq 0 -and $applyScript.Errors.Count -eq 0) {
                        foreach ($reason in @(Get-CleanupFindings $detectScript $applyScript)) { Add-Finding 'CL1' $file $reason }
                    }
                }

                # GR1
                if ($row.Category -cmatch $gameCategoryRe -and [string]$data.kind -ceq 'tweak' -and $data.PSObject.Properties['revert'] -and $data.revert -is [string] -and $data.apply -is [string]) {
                    $applyScript = Read-Script $data.apply
                    $revertScript = Read-Script $data.revert
                    if ($applyScript.Errors.Count -eq 0 -and $revertScript.Errors.Count -eq 0 -and
                        @(Find-Ast $applyScript.Ast ([Management.Automation.Language.CommandAst]) | Where-Object { (Get-LowerName $_) -ceq 'set-fpsgamevalue' }).Count -gt 0) {
                        foreach ($reason in @(Get-GameRevertFindings $revertScript.Ast $data)) { Add-Finding 'GR1' $file $reason }
                    }
                }

                # VN1
                $vendor = $data.PSObject.Properties['vendor']
                if ($vendor -and $vendor.Value -is [string]) {
                    $siblings = $data.PSObject.Properties['siblings']
                    foreach ($other in @('nvidia', 'amd', 'intel' | Where-Object { $_ -cne $vendor.Value })) {
                        $entry = $null
                        if ($siblings -and $siblings.Value -is [pscustomobject] -and $siblings.Value.PSObject.Properties[$other]) { $entry = $siblings.Value.PSObject.Properties[$other].Value }
                        if ($entry -is [string]) {
                            $sibling = @($rows | Where-Object { $_.Id -ceq $entry })
                            if ($sibling.Count -eq 0) { Add-Finding 'VN1' $file "siblings.$other names $entry, which is not a row" }
                            elseif (-not $sibling[0].Data.PSObject.Properties['vendor'] -or [string]$sibling[0].Data.vendor -cne $other) { Add-Finding 'VN1' $file "siblings.$other names $entry, which is not a row of the vendor $other" }
                        }
                        elseif ($entry -isnot [pscustomobject] -or -not $entry.PSObject.Properties['gap'] -or $entry.gap -isnot [string] -or $entry.gap.Trim().Length -lt 10) {
                            Add-Finding 'VN1' $file "the row is for $($vendor.Value) and names no sibling row and no gap with a reason for $other (C10)"
                        }
                    }
                    if ($siblings -and $siblings.Value -is [pscustomobject] -and $siblings.Value.PSObject.Properties[$vendor.Value]) { Add-Finding 'VN1' $file "siblings names the row's own vendor $($vendor.Value)" }
                }
                elseif ($data.PSObject.Properties['siblings']) { Add-Finding 'VN1' $file 'siblings is set on a row that names no vendor' }
                if ($applicableText -cmatch 'Test-FpsRenderingVendor\s+-Vendor\s+''([a-z]+)''' -and -not ($vendor -and [string]$vendor.Value -ceq $Matches[1])) {
                    Add-Finding 'VN1' $file "applicable asks for the GPU vendor $($Matches[1]), so the row says vendor: $($Matches[1]) and names its siblings"
                }

                # EX1
                if ($data.PSObject.Properties['okExit'] -and -not $startsTool) {
                    Add-Finding 'EX1' $file 'okExit is set, but neither apply nor revert starts a native tool'
                }

                # PU1
                if ($userFields.Count -gt 0 -and -not ($data.PSObject.Properties['perUser'] -and $data.perUser -eq $true)) {
                    Add-Finding 'PU1' $file "$($userFields -join ', ') names the user's own state (HKCU or a profile folder), so the row says perUser: true"
                }

                # C8
                $compound = $data.PSObject.Properties['compound']
                $hasCompound = $compound -and $compound.Value -is [string] -and $compound.Value.Length -gt 0
                if ($registryWrites -gt 1 -and -not $hasCompound) {
                    Add-Finding 'C8' $file "apply makes $registryWrites registry writes and the tweak names no compound"
                }
            }
        }

        # ---- runtime ----------------------------------------------------------------
        $runtimeRoot = Join-Path $rootFull 'runtime'
        if (Test-Path -LiteralPath $runtimeRoot -PathType Container) {
            # The shipped modules: runtime/*.ps1 and the doctor, runtime/doctor/*.ps1.
            $shipped = @(Get-ChildItem -LiteralPath $runtimeRoot -Filter '*.ps1' -File | Sort-Object Name)
            $doctorRoot = Join-Path $runtimeRoot 'doctor'
            if (Test-Path -LiteralPath $doctorRoot -PathType Container) {
                $shipped += @(Get-ChildItem -LiteralPath $doctorRoot -Filter '*.ps1' -File | Sort-Object Name)
            }
            foreach ($item in $shipped) {
                $file = Get-Rel $item.FullName
                $text = Read-Utf8 $item.FullName

                if ($text -cmatch $turkishRe) { Add-Finding 'C4' $file 'Turkish letters in a runtime script' }
                if ($text -match $c9Re -or $text -cmatch $c9ProfileRe -or $text -match $c9DriveRe) {
                    Add-Finding 'C9' $file 'machine-specific literal in a runtime script'
                }

                $parsed = Read-Script $text
                if ($parsed.Errors.Count -gt 0) {
                    Add-Finding 'LN3' $file "does not parse: $($parsed.Errors[0].Message)"
                    continue
                }
                $ast = $parsed.Ast

                foreach ($reason in @(Get-CaseFoldFindings $ast)) { Add-Finding 'LN4' $file $reason }
                foreach ($reason in @(Get-BareStartFindings $ast)) { Add-Finding 'NX1' $file $reason }

                # runtime/gate.ps1 and runtime/test.ps1 are dev files: exempt from FS1 by path.
                # runtime/GameConfig.ps1 is the one module that rewrites a game's own
                # config file (#129), and runtime/doctor/PresentMon.ps1 the one that
                # downloads a tool to a temp folder it removes (D-36): the only
                # shipped files allowed to write.
                $writes = @()
                if ('runtime/gate.ps1', 'runtime/test.ps1', 'runtime/GameConfig.ps1', 'runtime/doctor/PresentMon.ps1' -cnotcontains $file) { $writes = @(Get-FileWrites $ast) }
                if ($writes.Count -gt 0) {
                    Add-Finding 'FS1' $file "the runtime writes a file ($($writes -join ', '))"
                }
            }

            # AS1 on every .ps1 below runtime/, whether or not it parses. A folder
            # whose name starts with a dot (the restored .modules) is not ours.
            $scripts = [string[]]@(Get-ChildItem -LiteralPath $runtimeRoot -Filter '*.ps1' -File -Recurse | ForEach-Object { Get-Rel $_.FullName } | Where-Object { $_ -cnotmatch '/\.' })
            [Array]::Sort($scripts, [StringComparer]::Ordinal)
            foreach ($file in $scripts) {
                # AT1 on the same files, except the tests: a test names the words it checks.
                if ($file -cnotmatch '^runtime/tests/') {
                    $text = Read-Utf8 (Join-Path $rootFull $file)
                    $parsed = Read-Script $text
                    $ast = if ($parsed.Errors.Count -eq 0) { $parsed.Ast } else { $null }
                    foreach ($reason in @(Get-NativeCodeFindings $text $ast ($file -ceq $nativeModule))) { Add-Finding 'AT1' $file $reason }
                }
                $bytes = [IO.File]::ReadAllBytes((Join-Path $rootFull $file))
                if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
                    Add-Finding 'AS1' $file 'starts with a UTF-8 byte order mark'
                }
                else {
                    for ($i = 0; $i -lt $bytes.Length; $i++) {
                        if ($bytes[$i] -gt 127) { Add-Finding 'AS1' $file "non-ASCII byte at offset $i"; break }
                    }
                }
            }

            # C4 in the runtime string tables: only tr.json may hold Turkish letters.
            $stringsRoot = Join-Path $runtimeRoot 'strings'
            # CP16, once both tables exist: a name for every listed category and
            # for every game folder in use.
            $tables = @('en.json', 'tr.json' | ForEach-Object { Join-Path $stringsRoot $_ })
            if ((Test-Path -LiteralPath $tables[0] -PathType Leaf) -and (Test-Path -LiteralPath $tables[1] -PathType Leaf)) {
                $needed = @($categories) + @($rows | ForEach-Object { $_.Category } | Where-Object { $_ -cmatch $gameCategoryRe } | Sort-Object -Unique)
                foreach ($table in $tables) {
                    $strings = $null
                    try { $strings = (Read-Utf8 $table) | ConvertFrom-Json } catch { $strings = $null }
                    foreach ($category in $needed) {
                        $name = $null
                        if ($strings -is [pscustomobject] -and $strings.PSObject.Properties["category.$category"]) { $name = $strings.PSObject.Properties["category.$category"].Value }
                        if ($name -isnot [string] -or $name.Trim().Length -eq 0) { Add-Finding 'CP16' (Get-Rel $table) "no display name 'category.$category' for the folder tweaks/$category" }
                    }
                }
            }
            if (Test-Path -LiteralPath $stringsRoot -PathType Container) {
                foreach ($item in @(Get-ChildItem -LiteralPath $stringsRoot -Filter '*.json' -File | Sort-Object Name)) {
                    if ($item.Name -ceq 'tr.json') { continue }
                    if ((Read-Utf8 $item.FullName) -cmatch $turkishRe) { Add-Finding 'C4' (Get-Rel $item.FullName) 'Turkish letters outside runtime/strings/tr.json' }
                }
            }
        }
    }
    finally { [Threading.Thread]::CurrentThread.CurrentCulture = $culture }
    [pscustomobject]@{ Findings = $findings.ToArray(); Rows = $rows.Count }
}

# ---- LN6, LN7, LN8, ED1: every Windows language and edition -------------------
# LN6: properties whose text is an identifier, the same on every Windows
# language. A property that is not listed here is taken for display or enum
# text. Add one only with the reason its text is not localized.
$script:identifierProps = @(
    @('EditionID', 'the edition identifier in the registry (Core, Professional)'),
    @('PnPDeviceID', 'the bus path of a device'),
    @('InstanceId', 'the bus path of a device'),
    @('DeviceID', 'the bus path of a device'),
    @('RegistryKeyword', 'the name of a driver registry value'),
    @('RegistryValue', 'the data of a driver registry value'),
    @('FeatureName', 'the package name of an optional feature'),
    @('DestinationPrefix', 'an address prefix'),
    @('Extension', 'a file name extension'),
    @('Name', 'the name of a service, registry value, process or file (not of an adapter or device, see below)'),
    @('Service', 'a service name'),
    @('TaskPath', 'the folder of a scheduled task'),
    @('TaskName', 'the name of a scheduled task'),
    @('SchemeGuid', 'a GUID'),
    @('Guid', 'a GUID'),
    @('PSChildName', 'the name of a registry key or file (power:old_fps_balanced_plan reads plan GUIDs from it)'),
    @('FullyQualifiedErrorId', 'an error id thrown by runtime/GameConfig.ps1 itself (game rows)'),
    @('SettingName', 'the key of a TCP template, the same word its -SettingName parameter takes (network:tcp_auto_tuning)'),
    @('Program', 'a firewall filter path or the keyword Any, the same word its -Program parameter takes (network:mw3_firewall_rules)')
)
# Name is display text when the command reads an adapter or a device.
$script:displayNameSourceRe = 'NetAdapter|PnpDevice|Win32_PnP|Win32_NetworkAdapter|Win32_VideoController|Win32_SoundDevice'
$script:enumCompareRe = '^[ic]?(eq|ne|contains|notcontains|in|notin|match|notmatch|like|notlike)$'
$script:numberTypeRe = '^(system\.)?(int|int16|int32|int64|long|uint16|uint32|uint64|byte|sbyte|short|single|float|double|decimal|bool|boolean)$'
# LN8: the types whose Parse and TryParse read text by the thread culture.
$script:parseTypeRe = '^(system\.)?(int|int16|int32|int64|long|uint16|uint32|uint64|byte|sbyte|short|single|float|double|decimal|bigint|numerics\.biginteger|datetime|datetimeoffset|timespan)$'
$script:dateTypeRe = '^(system\.)?(datetime|datetimeoffset)$'
# ED1: the machine policy branch, in the provider, reg.exe and long spellings.
$script:policyKeyRe = New-Object Text.RegularExpressions.Regex('(HKLM:?|HKEY_LOCAL_MACHINE)\\+SOFTWARE\\+Policies\\', ([Text.RegularExpressions.RegexOptions]'IgnoreCase, CultureInvariant'))

# The parsed command fields of a row (Field, Text, Ast); a field that does not
# parse is LN3's finding and is left out.
function Get-ParsedFields($Data, [string[]]$Fields) {
    foreach ($item in @(Get-CommandFields $Data)) {
        if ($Fields -and $Fields -cnotcontains $item.Field) { continue }
        $parsed = Read-Script $item.Text
        if ($parsed.Errors.Count -eq 0) { [pscustomobject]@{ Field = $item.Field; Text = $item.Text; Ast = $parsed.Ast } }
    }
}

# gateNote.<rule> of a row: the reason, '' when it is there but too short to be
# one, $null when the row has none.
function Get-GateNote($Data, [string]$Rule) {
    $notes = $Data.PSObject.Properties['gateNote']
    if (-not $notes -or $notes.Value -isnot [pscustomobject] -or -not $notes.Value.PSObject.Properties[$Rule]) { return $null }
    $reason = $notes.Value.PSObject.Properties[$Rule].Value
    if ($reason -is [string] -and $reason.Trim().Length -ge 20) { return $reason.Trim() }
    ''
}

# Findings of one rule after the row's gateNote: a reason excuses them; a note
# with nothing to excuse, or with no reason, is a finding itself.
function Select-NotedFindings($Data, [string]$Rule, [string[]]$Reasons) {
    $note = Get-GateNote $Data $Rule
    if ($null -eq $note) { return $Reasons }
    if ($note.Length -eq 0) { return @($Reasons) + "gateNote.$Rule gives no reason (at least 20 characters)" }
    if (@($Reasons).Count -eq 0) { return @("gateNote.$Rule is set, but the row has nothing for it to excuse; remove it") }
    @()
}

# The one expression inside parentheses or a one-element pipeline, else $null.
function Get-SingleExpression($Node) {
    while ($true) {
        if ($Node -is [Management.Automation.Language.ParenExpressionAst]) { $Node = $Node.Pipeline; continue }
        if ($Node -is [Management.Automation.Language.PipelineAst]) {
            $elements = @($Node.PipelineElements)
            if ($elements.Count -ne 1 -or $elements[0] -isnot [Management.Automation.Language.CommandExpressionAst]) { return $null }
            $Node = $elements[0].Expression
            continue
        }
        return $Node
    }
}

# LN6: the property an operand reads: its name, '$_' for the pipeline value,
# or $null (not a property, cast to a number first, or a registry value read
# in place).
function Get-ComparedProperty($Node) {
    while ($true) {
        $Node = Get-SingleExpression $Node
        if ($null -eq $Node) { return $null }
        if ($Node -is [Management.Automation.Language.ConvertExpressionAst]) {
            if ($Node.Type.TypeName.Name.ToLowerInvariant() -cmatch $numberTypeRe) { return $null }
            $Node = $Node.Child
            continue
        }
        if ($Node -is [Management.Automation.Language.IndexExpressionAst]) { $Node = $Node.Target; continue }
        if ($Node -is [Management.Automation.Language.InvokeMemberExpressionAst]) {
            if ($Node.Static -or $Node.Member -isnot [Management.Automation.Language.StringConstantExpressionAst] -or $keepTextMethods -notcontains $Node.Member.Value) { return $null }
            $Node = $Node.Expression
            continue
        }
        if ($Node -is [Management.Automation.Language.MemberExpressionAst]) {
            if ($Node.Static -or $Node.Member -isnot [Management.Automation.Language.StringConstantExpressionAst]) { return $null }
            # (Get-ItemProperty ...).X is registry data read in place, not display text.
            if ($Node.Expression -is [Management.Automation.Language.ParenExpressionAst] -and $Node.Expression.Pipeline -is [Management.Automation.Language.PipelineAst]) {
                $source = @($Node.Expression.Pipeline.PipelineElements)
                if ($source.Count -eq 1 -and $source[0] -is [Management.Automation.Language.CommandAst] -and (Get-LowerName $source[0]) -cmatch '^(get-itemproperty|gp)$') { return $null }
            }
            return $Node.Member.Value
        }
        if ($Node -is [Management.Automation.Language.VariableExpressionAst] -and '_', 'PSItem' -contains $Node.VariablePath.UserPath) { return '$_' }
        return $null
    }
}

# LN6: the first quoted word of an operand (a string in quotes that holds a
# letter; in a pattern, a class such as \d is not a letter), or $null.
function Get-QuotedWord($Node, [bool]$Pattern) {
    $single = Get-SingleExpression $Node
    if ($single) { $Node = $single }
    $strings = @()
    if ($Node -is [Management.Automation.Language.StringConstantExpressionAst] -or $Node -is [Management.Automation.Language.ExpandableStringExpressionAst]) { $strings = @($Node) }
    elseif ($Node -is [Management.Automation.Language.ArrayLiteralAst] -or $Node -is [Management.Automation.Language.ArrayExpressionAst]) {
        $strings = @(Find-Ast $Node ([Management.Automation.Language.StringConstantExpressionAst]))
    }
    foreach ($string in $strings) {
        if ($string -is [Management.Automation.Language.StringConstantExpressionAst] -and $string.StringConstantType -eq [Management.Automation.Language.StringConstantType]::BareWord) { continue }
        $value = [string]$string.Value
        $letters = $value
        if ($Pattern) { $letters = $value -creplace '\\[A-Za-z]', '' }
        if ($letters -cmatch '[A-Za-z]') { return $value }
    }
    $null
}

function Test-IdentifierProperty([string]$Name, [string]$FieldText) {
    foreach ($pair in $identifierProps) {
        if (-not [string]::Equals($pair[0], $Name, [StringComparison]::OrdinalIgnoreCase)) { continue }
        if ([string]::Equals($Name, 'Name', [StringComparison]::OrdinalIgnoreCase) -and $FieldText -cmatch $displayNameSourceRe) { return $false }
        return $true
    }
    $false
}

# LN6: the reasons the read fields of a row compare enum or display text.
function Get-EnumTextFindings($Data) {
    $reasons = New-Object Collections.Generic.List[string]
    foreach ($item in @(Get-ParsedFields $Data @('applicable', 'instances', 'detect', 'volume', 'target.command'))) {
        $hits = New-Object Collections.Generic.List[object]
        foreach ($binary in (Find-Ast $item.Ast ([Management.Automation.Language.BinaryExpressionAst]))) {
            $operator = $binary.Operator.ToString().ToLowerInvariant()
            if ($operator -cnotmatch $enumCompareRe) { continue }
            $pattern = $operator -cmatch 'match$'
            foreach ($sides in @(@($binary.Left, $binary.Right), @($binary.Right, $binary.Left))) {
                $property = Get-ComparedProperty $sides[0]
                $word = Get-QuotedWord $sides[1] $pattern
                if ($property -and $null -ne $word) { $hits.Add(@($property, $word, "-$operator")) }
            }
        }
        foreach ($command in (Find-Ast $item.Ast ([Management.Automation.Language.CommandAst]))) {
            if ((Get-LowerName $command) -cnotmatch '^(where-object|where|\?)$') { continue }
            $elements = @($command.CommandElements)
            if ($elements.Count -lt 4 -or $elements[1] -isnot [Management.Automation.Language.StringConstantExpressionAst]) { continue }
            for ($i = 2; $i -lt $elements.Count - 1; $i++) {
                if ($elements[$i] -isnot [Management.Automation.Language.CommandParameterAst]) { continue }
                $operator = $elements[$i].ParameterName.ToLowerInvariant()
                if ($operator -cnotmatch $enumCompareRe) { continue }
                $word = Get-QuotedWord $elements[$i + 1] ($operator -cmatch 'match$')
                if ($null -ne $word) { $hits.Add(@($elements[1].Value, $word, "-$operator")) }
            }
        }
        foreach ($switch in (Find-Ast $item.Ast ([Management.Automation.Language.SwitchStatementAst]))) {
            $property = Get-ComparedProperty $switch.Condition
            if (-not $property) { continue }
            foreach ($clause in @($switch.Clauses)) {
                $word = Get-QuotedWord $clause.Item1 $false
                if ($null -ne $word) { $hits.Add(@($property, $word, 'switch')) }
            }
        }
        foreach ($hit in $hits) {
            # A human-text property is LN2's finding.
            if ($humanProps -contains $hit[0]) { continue }
            if ($hit[0] -ceq '$_') {
                $reasons.Add("$($item.Field) compares the pipeline value to the word '$($hit[1])' ($($hit[2])), and the gate cannot see which property it is; read a number and cast it with [int]")
            }
            elseif (-not (Test-IdentifierProperty $hit[0] $item.Text)) {
                $reasons.Add("$($item.Field) compares $($hit[0]) to the word '$($hit[1])' ($($hit[2])); that text may differ by Windows language. Read the numeric property and cast it with [int], or list $($hit[0]) as an identifier with its reason")
            }
        }
    }
    Select-NotedFindings $Data 'LN6' @($reasons | Select-Object -Unique)
}

# LN7: the reasons a command hands an adapter's own name to a wildcard parameter.
function Get-WildcardNameFindings($Data) {
    $reasons = New-Object Collections.Generic.List[string]
    foreach ($item in @(Get-ParsedFields $Data @())) {
        foreach ($command in (Find-Ast $item.Ast ([Management.Automation.Language.CommandAst]))) {
            if ((Get-LowerName $command) -cnotmatch '^[a-z]+-netadapter') { continue }
            $elements = @($command.CommandElements)
            for ($i = 1; $i -lt $elements.Count; $i++) {
                if ($elements[$i] -isnot [Management.Automation.Language.CommandParameterAst] -or $elements[$i].ParameterName.ToLowerInvariant() -cne 'name') { continue }
                $argument = $elements[$i].Argument
                if (-not $argument -and $i + 1 -lt $elements.Count) { $argument = $elements[$i + 1] }
                if (-not $argument) { continue }
                foreach ($member in (Find-Ast $argument ([Management.Automation.Language.MemberExpressionAst]))) {
                    if ($member -is [Management.Automation.Language.InvokeMemberExpressionAst] -or $member.Static) { continue }
                    if ($member.Member -isnot [Management.Automation.Language.StringConstantExpressionAst] -or $member.Member.Value.ToLowerInvariant() -cne 'name') { continue }
                    $escaped = $false
                    for ($up = $member.Parent; $null -ne $up -and -not [object]::ReferenceEquals($up, $command); $up = $up.Parent) {
                        if ($up -is [Management.Automation.Language.InvokeMemberExpressionAst] -and $up.Static -and
                            $up.Expression -is [Management.Automation.Language.TypeExpressionAst] -and
                            $up.Expression.TypeName.Name.ToLowerInvariant() -cmatch '^((system\.)?management\.automation\.)?wildcardpattern$' -and
                            $up.Member -is [Management.Automation.Language.StringConstantExpressionAst] -and $up.Member.Value.ToLowerInvariant() -ceq 'escape') { $escaped = $true }
                    }
                    if (-not $escaped) {
                        $reasons.Add("$($item.Field) passes $($member.Extent.Text) to -Name of $($command.GetCommandName()), which reads [ ] * ? in a name as a pattern; pass ([WildcardPattern]::Escape($($member.Extent.Text)))")
                    }
                }
            }
        }
    }
    @($reasons | Select-Object -Unique)
}

# ED1: a machine policy can depend on the edition; the row says for which it works.
function Get-EditionFindings($Data) {
    $reasons = @()
    $apply = $Data.PSObject.Properties['apply']
    $writesPolicy = $apply -and $apply.Value -is [string] -and $policyKeyRe.IsMatch($apply.Value)
    $applicable = $Data.PSObject.Properties['applicable']
    $readsEdition = $applicable -and $applicable.Value -is [string] -and $applicable.Value -cmatch '\bEditionID\b'
    if ($writesPolicy -and -not $readsEdition) {
        $reasons = @('apply writes under HKLM:\SOFTWARE\Policies\ and applicable does not read EditionID. A policy can be ignored on Home: check the edition, or give the reason it works on Home in gateNote.ED1')
    }
    Select-NotedFindings $Data 'ED1' $reasons
}

# LN8: the reasons a command formats or parses by the thread culture.
function Get-CultureCallFindings($Data) {
    $reasons = New-Object Collections.Generic.List[string]
    foreach ($item in @(Get-ParsedFields $Data @())) {
        $field = $item.Field
        foreach ($binary in (Find-Ast $item.Ast ([Management.Automation.Language.BinaryExpressionAst]))) {
            if ($binary.Operator -eq [Management.Automation.Language.TokenKind]::Format) { $reasons.Add("$field uses -f, which formats numbers and dates by the thread culture; join text with + or cast with [string]") }
            if ($binary.Operator -eq [Management.Automation.Language.TokenKind]::As -and $binary.Right -is [Management.Automation.Language.TypeExpressionAst] -and
                $binary.Right.TypeName.Name.ToLowerInvariant() -cmatch $dateTypeRe) { $reasons.Add("$field reads a date from text with -as; build the date from its numbers") }
        }
        foreach ($call in (Find-Ast $item.Ast ([Management.Automation.Language.InvokeMemberExpressionAst]))) {
            if ($call.Member -isnot [Management.Automation.Language.StringConstantExpressionAst]) { continue }
            $method = $call.Member.Value.ToLowerInvariant()
            $arguments = @($call.Arguments | Where-Object { $null -ne $_ })
            if ($call.Static) {
                if ($call.Expression -isnot [Management.Automation.Language.TypeExpressionAst]) { continue }
                # [Convert]::ToDouble('1,5') reads the text by the thread culture; a
                # second argument is a culture or a number base, both of which are fine.
                if ($call.Expression.TypeName.Name.ToLowerInvariant() -cmatch '^(system\.)?convert$') {
                    if ($method -cmatch '^to(double|single|decimal|datetime|string)$' -and $arguments.Count -eq 1) { $reasons.Add("$field calls $($call.Expression.Extent.Text)::$($call.Member.Value) with one argument, which reads or writes text by the thread culture; pass [Globalization.CultureInfo]::InvariantCulture") }
                    continue
                }
                if ($method -cnotmatch '^(try)?parse(exact)?$') { continue }
                if ($call.Expression.TypeName.Name.ToLowerInvariant() -cnotmatch $parseTypeRe) { continue }
                $culture = $false
                foreach ($argument in $arguments) { if ($argument.Extent.Text.IndexOf('Culture', [StringComparison]::OrdinalIgnoreCase) -ge 0) { $culture = $true } }
                if (-not $culture) { $reasons.Add("$field calls $($call.Expression.Extent.Text)::$($call.Member.Value) without a culture, so it reads text by the thread culture; pass [Globalization.CultureInfo]::InvariantCulture") }
                continue
            }
            if ($arguments.Count -gt 0) { continue }
            if ($method -ceq 'tolower' -or $method -ceq 'toupper') { $reasons.Add("$field calls .$($call.Member.Value)(), which folds case by the thread culture; use .$($call.Member.Value)Invariant()") }
            elseif ($method -ceq 'tostring') {
                $receiver = Get-SingleExpression $call.Expression
                $isText = $receiver -is [Management.Automation.Language.StringConstantExpressionAst] -or $receiver -is [Management.Automation.Language.ExpandableStringExpressionAst] -or
                    ($receiver -is [Management.Automation.Language.ConvertExpressionAst] -and $receiver.Type.TypeName.Name.ToLowerInvariant() -cmatch '^(system\.)?string$')
                if (-not $isText) { $reasons.Add("$field calls .ToString() with no argument, which formats a number or date by the thread culture; cast with [string]") }
            }
        }
        foreach ($command in (Find-Ast $item.Ast ([Management.Automation.Language.CommandAst]))) {
            if ((Get-LowerName $command) -cne 'get-date') { continue }
            foreach ($element in $command.CommandElements) {
                if ($element -isnot [Management.Automation.Language.CommandParameterAst]) { continue }
                $name = $element.ParameterName.ToLowerInvariant()
                if ('format'.StartsWith($name, [StringComparison]::Ordinal) -or ($name.Length -ge 2 -and 'uformat'.StartsWith($name, [StringComparison]::Ordinal))) {
                    $reasons.Add("$field calls Get-Date -$($element.ParameterName), which writes month and day names in the thread culture; read the numeric parts of the date")
                }
            }
        }
        foreach ($convert in (Find-Ast $item.Ast ([Management.Automation.Language.ConvertExpressionAst]))) {
            if ($convert.Type.TypeName.Name.ToLowerInvariant() -cnotmatch $dateTypeRe) { continue }
            $child = Get-SingleExpression $convert.Child
            if ($child -is [Management.Automation.Language.ConstantExpressionAst] -and $child -isnot [Management.Automation.Language.StringConstantExpressionAst]) { continue }
            $reasons.Add("$field casts $($convert.Child.Extent.Text) to $($convert.Type.Extent.Text); build the date from its numbers, not from text")
        }
    }
    @($reasons | Select-Object -Unique)
}
