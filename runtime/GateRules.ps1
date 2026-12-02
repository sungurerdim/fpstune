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
