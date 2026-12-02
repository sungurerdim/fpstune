# Catalogue page generator (unit S1 of #130). Windows PowerShell 5.1; ASCII only.
#
#   powershell -NoProfile -File runtime/tools/site.ps1 -Out <folder> [-TweaksRoot <dir>]
#              [-RunUrl <url>] [-RepoUrl <url>]
#
# A dev/release tool, not shipped and not part of the runtime: it writes files.
#
# It reads every tweaks/<category>/<name>.json and writes a static site:
#   <Out>/index.html      every row, in English
#   <Out>/tr/index.html   every row, in Turkish
#   <Out>/site.css        the one stylesheet
#   <Out>/site.js         search, filters and copy buttons (the pages read
#                         fully without it)
# The pages load nothing from another host. Every value taken from a tweak
# file or from site/strings.json is HTML-encoded. The output is deterministic:
# rows in ordinal id order, no timestamp, UTF-8 without BOM, LF line endings.
#
# The page text (labels, category display names) lives in site/strings.json,
# because a .ps1 file is ASCII only and the Turkish text is not.
param(
    [Parameter(Mandatory)][string]$Out,
    [string]$TweaksRoot,
    [string]$RunUrl = 'https://github.com/sungurerdim/fpstune/releases/latest/download/run.ps1',
    [string]$RepoUrl = 'https://github.com/sungurerdim/fpstune'
)

$ErrorActionPreference = 'Stop'

$runtime = Split-Path -Parent $PSScriptRoot
$siteRoot = Join-Path $PSScriptRoot 'site'
if (-not $TweaksRoot) { $TweaksRoot = Join-Path (Split-Path -Parent $runtime) 'tweaks' }
$urlRe = '^https://[A-Za-z0-9._~:/?#@!$&()*+,;=%-]+\z'
if ($RunUrl -cnotmatch $urlRe) { throw "-RunUrl must be an https URL without quotes or spaces: $RunUrl" }
if ($RepoUrl -cnotmatch $urlRe) { throw "-RepoUrl must be an https URL without quotes or spaces: $RepoUrl" }

. (Join-Path $runtime 'Catalogue.ps1')

$utf8 = New-Object Text.UTF8Encoding($false)
$lf = [string][char]10
$cr = [string][char]13
$inv = [Globalization.CultureInfo]::InvariantCulture

function Read-Text([string]$Path) {
    # UTF-8 read (a BOM is dropped), line endings folded to LF, one final LF.
    $text = [IO.File]::ReadAllText($Path, $utf8).Replace($cr + $lf, $lf).Replace($cr, $lf)
    $text.TrimEnd([char]10) + $lf
}

function Esc($Text) {
    # The five characters that matter in HTML text and in a quoted attribute.
    # Done by hand so the bytes are the same on every PowerShell and .NET.
    ([string]$Text).Replace('&', '&amp;').Replace('<', '&lt;').Replace('>', '&gt;').Replace('"', '&quot;').Replace("'", '&#39;')
}

function Get-Prop($Object, [string]$Name) {
    # A property value by name, or $null when the object does not have it.
    if ($null -eq $Object) { return $null }
    $p = $Object.PSObject.Properties[$Name]
    if ($null -eq $p) { return $null }
    $p.Value
}

function Format-Text([string]$Template, $A, $B) {
    # {0} and {1} only, as plain text: no culture, no format specifiers.
    $Template.Replace('{0}', [string]$A).Replace('{1}', [string]$B)
}

function Get-CategoryName($S, [string]$Category) {
    $name = Get-Prop $S.categories $Category
    if ($name) { return $name }
    if ($Category.StartsWith('game_', [StringComparison]::Ordinal)) {
        return (Format-Text $S.gameCategory $Category.Substring(5))
    }
    $Category
}

function Format-Code($S, [string]$Label, [string]$Command) {
    # One command, byte for byte, with its copy button (shown by site.js).
    '<div class="code"><pre><code>' + (Esc $Command) + '</code></pre>' +
    '<button type="button" class="copy" hidden aria-label="' + (Esc (Format-Text $S.copyLabel $Label)) + '">' + (Esc $S.copy) + '</button></div>'
}

function Format-Command($S, [string]$Label, $Command) {
    if (-not $Command) { return }
    '<h4>' + (Esc $Label) + '</h4>'
    Format-Code $S $Label $Command
}

function Format-Source($S, $Source) {
    if ($Source -is [string]) {
        if ($Source -cmatch '^https://\S+\z') {
            return '<li><a href="' + (Esc $Source) + '">' + (Esc $Source) + '</a></li>'
        }
        return '<li>' + (Esc $Source) + '</li>'
    }
    '<li>' + (Esc (Format-Text $S.gameFile (Get-Prop $Source 'gameFile') (Get-Prop $Source 'quote'))) + '</li>'
}

function Format-Row($S, [string]$Lang, $Row) {
    $d = $Row.Data
    $kind = [string]$d.kind
    $risk = [string]$d.risk
    $restart = [string](Get-Prop $d 'restart')
    if (-not $restart) { $restart = 'none' }
    $riskText = Format-Text $S.riskLabel (Get-Prop $S.risks $risk)
    $id = Esc $Row.Id

    $meta = '<span class="risk risk-' + (Esc $risk) + '">' + (Esc $riskText) + '</span> &#183; ' + (Esc (Get-Prop $S.kinds $kind))
    if ($restart -cne 'none') { $meta += ' &#183; ' + (Esc $S.restartBadge) }

    '<details class="row" id="' + $id + '" data-category="' + (Esc $Row.Category) + '" data-risk="' + (Esc $risk) + '" data-kind="' + (Esc $kind) + '" data-restart="' + (Esc $restart) + '">'
    '<summary><h3>' + (Esc (Get-Prop $d.title $Lang)) + '</h3> <span class="meta">' + $meta + '</span></summary>'
    '<div class="body">'
    '<p class="id"><a href="#' + $id + '">' + $id + '</a></p>'
    '<h4>' + (Esc $S.why) + '</h4>'
    '<p>' + (Esc (Get-Prop $d.why $Lang)) + '</p>'
    $fixed = Get-Prop (Get-Prop $d 'fixed') $Lang
    if ($fixed) {
        '<h4>' + (Esc $S.fixed) + '</h4>'
        '<p>' + (Esc $fixed) + '</p>'
    }
    $riskNote = Get-Prop (Get-Prop $d 'riskNote') $Lang
    if ($riskNote) {
        '<h4>' + (Esc $riskText) + '</h4>'
        '<p>' + (Esc $riskNote) + '</p>'
    }
    '<h4>' + (Esc $S.gain) + '</h4>'
    $gains = foreach ($g in @($d.gain)) { Get-Prop $S.gains ([string]$g) }
    '<p>' + (Esc ($gains -join ', ')) + '</p>'

    $steps = Get-Prop (Get-Prop $d 'steps') $Lang
    if ($steps) {
        '<h4>' + (Esc $S.steps) + '</h4>'
        '<ol>'
        foreach ($step in @($steps)) { '<li>' + (Esc $step) + '</li>' }
        '</ol>'
    }

    Format-Command $S $S.applicable (Get-Prop $d 'applicable')
    $instances = Get-Prop $d 'instances'
    if ($instances) {
        '<h4>' + (Esc $S.instances) + '</h4>'
        '<p>' + (Esc $S.perDevice) + '</p>'
        Format-Code $S $S.instances $instances
    }
    Format-Command $S $S.detect (Get-Prop $d 'detect')

    $target = Get-Prop $d 'target'
    if ($null -ne $target) {
        '<h4>' + (Esc $S.target) + '</h4>'
        $command = Get-Prop $target 'command'
        if ($command) {
            '<p>' + (Esc $S.targetCommandNote) + '</p>'
            Format-Code $S $S.target $command
        }
        else {
            $value = Get-Prop $target 'value'
            if ($value -is [bool]) { $value = ([string]$value).ToLowerInvariant() }
            '<p><code>' + (Esc ([string]::Format($inv, '{0}', $value))) + '</code> ' + (Esc $S.targetValueNote) + '</p>'
        }
    }

    $apply = Get-Prop $d 'apply'
    Format-Command $S $S.apply $apply
    $revert = Get-Prop $d 'revert'
    if ($kind -ceq 'cleanup') {
        '<h4>' + (Esc $S.revert) + '</h4>'
        '<p>' + (Esc $S.cleanupUndo) + '</p>'
    }
    elseif ((Get-Prop $d 'guard') -eq $true -and (-not $revert -or $revert -ceq $apply)) {
        '<h4>' + (Esc $S.revert) + '</h4>'
        '<p>' + (Esc $S.guardUndo) + '</p>'
    }
    else {
        Format-Command $S $S.revert $revert
    }

    '<h4>' + (Esc $S.sources) + '</h4>'
    '<ul class="sources">'
    foreach ($source in @($d.sources)) { Format-Source $S $source }
    '</ul>'
    '</div>'
    '</details>'
}

function Format-Options($Map, [string[]]$Keys) {
    $lines = foreach ($key in $Keys) { '<option value="' + (Esc $key) + '">' + (Esc (Get-Prop $Map $key)) + '</option>' }
    $lines -join $lf
}

function Format-Page([string]$Template, $S, [string]$Lang, $Rows, [string]$Assets, [string]$OtherLang, [string]$OtherHref) {
    $categories = New-Object 'System.Collections.Generic.List[string]'
    foreach ($row in $Rows) { if (-not $categories.Contains($row.Category)) { $categories.Add($row.Category) } }

    $sections = foreach ($category in $categories) {
        $inCategory = @($Rows | Where-Object { $_.Category -ceq $category })
        '<section class="category">'
        '<h2>' + (Esc (Get-CategoryName $S $category)) + ' <span class="count">(' + $inCategory.Count + ')</span></h2>'
        foreach ($row in $inCategory) { Format-Row $S $Lang $row }
        '</section>'
    }
    $categoryOptions = foreach ($category in $categories) {
        '<option value="' + (Esc $category) + '">' + (Esc (Get-CategoryName $S $category)) + '</option>'
    }
    $installCommand = "irm $RunUrl | iex"

    # Every value below is final HTML. The template is filled in one pass, so a
    # value that happens to hold {{token}} text is never filled again.
    $values = @{
        lang             = Esc $Lang
        otherLang        = Esc $OtherLang
        otherHref        = Esc $OtherHref
        assets           = Esc $Assets
        installCommand   = Esc $installCommand
        installCopyLabel = Esc (Format-Text $S.copyLabel $S.installLabel)
        repoUrl          = Esc $RepoUrl
        categoryOptions  = $categoryOptions -join $lf
        riskOptions      = Format-Options $S.risks @('safe', 'low', 'moderate', 'advanced')
        kindOptions      = Format-Options $S.kinds @('tweak', 'manual', 'cleanup')
        sections         = ($sections -join $lf) + $lf
    }
    $page = New-Object Text.StringBuilder
    $at = 0
    foreach ($m in [regex]::Matches($Template, '\{\{([A-Za-z]+)\}\}')) {
        [void]$page.Append($Template.Substring($at, $m.Index - $at))
        $name = $m.Groups[1].Value
        if ($values.ContainsKey($name)) { [void]$page.Append($values[$name]) }
        else {
            $text = Get-Prop $S $name
            if ($text -isnot [string]) { throw "site/page.html uses {{$name}}, which site/strings.json does not define for '$Lang'." }
            [void]$page.Append((Esc $text))
        }
        $at = $m.Index + $m.Length
    }
    [void]$page.Append($Template.Substring($at))
    $page.ToString()
}

$rows = @(Get-FpsCatalogue -Root $TweaksRoot)
foreach ($row in $rows) {
    if ($row.Id -cnotmatch '^[a-z0-9_]+:[a-z0-9_]+\z') {
        throw "Row id '$($row.Id)' is not <category>:<name> in lower case letters, digits and underscore: $($row.Path)"
    }
}

$strings = [IO.File]::ReadAllText((Join-Path $siteRoot 'strings.json'), $utf8) | ConvertFrom-Json
$template = Read-Text (Join-Path $siteRoot 'page.html')

$files = [ordered]@{
    'index.html'    = Format-Page $template $strings.en 'en' $rows '' 'tr' 'tr/index.html'
    'tr/index.html' = Format-Page $template $strings.tr 'tr' $rows '../' 'en' '../index.html'
    'site.css'      = Read-Text (Join-Path $siteRoot 'site.css')
    'site.js'       = Read-Text (Join-Path $siteRoot 'site.js')
}

[void][IO.Directory]::CreateDirectory($Out)
$outFull = (Resolve-Path -LiteralPath $Out).ProviderPath
[void][IO.Directory]::CreateDirectory((Join-Path $outFull 'tr'))
foreach ($name in $files.Keys) {
    $path = $outFull
    foreach ($part in $name.Split('/')) { $path = Join-Path $path $part }
    [IO.File]::WriteAllText($path, $files[$name], $utf8)
}
Write-Output "$($rows.Count) rows written to $outFull"
