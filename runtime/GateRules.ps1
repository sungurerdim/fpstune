# Catalogue gate rules (decisions D4 and D7 G2/G3). Windows PowerShell 5.1.
# Dot-sourced by runtime/gate.ps1 and by the gate tests, after Catalogue.ps1:
# it defines functions and constants only and never exits. Invoke-GateRules
# returns the findings of one root; the rule list is in the header of gate.ps1.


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
# File-writing cmdlets and aliases, matched against the lower-cased command name.
$script:fileWriteCmdRe = '^(set-content|add-content|out-file|new-item|copy-item|move-item|rename-item|export-csv|export-clixml|tee-object|start-transcript|save-help|sc|ac|ni|cpi|copy|cp|mi|move|mv|rni|ren|tee|epcsv)$'
# .NET types that write, and the static methods and instance methods that do so by name.
$script:fileTypeRe = '^(system\.)?io\.(file|directory|streamwriter|binarywriter|filestream)$'
$script:fileStaticWriteRe = '^(write|append|create|copy|move|replace|delete|openwrite|encrypt|decrypt|set)'
$script:instanceWriteRe = '^(save|saveas|writealltext|writeallbytes|writealllines|appendalltext|appendalllines|createtext|appendtext|moveto)$'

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

function Find-Ast($Ast, [type]$Type) {
    $Ast.FindAll({ param($a) $a -is $Type }.GetNewClosure(), $true)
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
    foreach ($name in 'applicable', 'instances', 'detect', 'apply', 'revert') {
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
    foreach ($command in (Find-Ast $Ast ([Management.Automation.Language.CommandAst]))) {
        $name = $command.GetCommandName()
        if (-not $name) { continue }
        if ($name.ToLowerInvariant() -cmatch '^(set-itemproperty|new-itemproperty|sp)$') { $count++ }
        elseif ($name.ToLowerInvariant() -cmatch '^reg(\.exe)?$' -and $command.CommandElements.Count -gt 1) {
            $verb = $command.CommandElements[1]
            if ($verb -is [Management.Automation.Language.StringConstantExpressionAst] -and $verb.Value.ToLowerInvariant() -cmatch '^(add|import)$') { $count++ }
        }
    }
    $count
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
