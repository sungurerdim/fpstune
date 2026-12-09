# Catalogue page generator (unit S1 of #130). Windows PowerShell 5.1; ASCII only.
#
#   powershell -NoProfile -File runtime/tools/site.ps1 -Out <folder> [-TweaksRoot <dir>]
#              [-RunUrl <url>] [-RepoUrl <url>] [-SiteUrl <url ending in />]
#
# A dev/release tool, not shipped and not part of the runtime: it writes files.
#
# It reads every tweaks/<category>/<name>.json and writes a static site:
#   <Out>/index.html      every row, in English
#   <Out>/tr/index.html   every row, in Turkish
# Each page is one file: its stylesheet (site/site.css) and its script
# (site/site.js: search, filters, copy buttons; the page reads fully without
# it) are inlined, so a page opens from disk and can be saved or sent alone.
# The pages load nothing from another host. Every value taken from a tweak
# file or from a strings file is HTML-encoded. The output is deterministic:
# categories in the order of runtime/strings, rows in ordinal id order inside
# each, no timestamp, UTF-8 without BOM, LF line endings.
#
# -SiteUrl is the site's one public address (D-45), the folder the English
# page is served from; the Turkish page is its tr/ folder. Each page names
# both, and x-default, as absolute alternates, itself as canonical, and
# carries Open Graph tags, all built from that address.
#
# The page's own text lives in site/strings.json, because a .ps1 file is ASCII
# only and the Turkish text is not. Category and gain names are not copied
# there: they are read from runtime/strings/<lang>.json (category.*, gain.*),
# so the page and the console say the same words.
param(
    [Parameter(Mandatory)][string]$Out,
    [string]$TweaksRoot,
    [string]$RunUrl = 'https://github.com/sungurerdim/fpstune/releases/latest/download/run.ps1',
    [string]$RepoUrl = 'https://github.com/sungurerdim/fpstune',
    [string]$SiteUrl = 'https://sungurerdim.github.io/fpstune/'
)

$ErrorActionPreference = 'Stop'

$runtime = Split-Path -Parent $PSScriptRoot
$siteRoot = Join-Path $PSScriptRoot 'site'
if (-not $TweaksRoot) { $TweaksRoot = Join-Path (Split-Path -Parent $runtime) 'tweaks' }
$urlRe = '^https://[A-Za-z0-9._~:/?#@!$&()*+,;=%-]+\z'
if ($RunUrl -cnotmatch $urlRe) { throw "-RunUrl must be an https URL without quotes or spaces: $RunUrl" }
if ($RepoUrl -cnotmatch $urlRe) { throw "-RepoUrl must be an https URL without quotes or spaces: $RepoUrl" }
if ($SiteUrl -cnotmatch $urlRe -or -not $SiteUrl.EndsWith('/', [StringComparison]::Ordinal)) {
    throw "-SiteUrl must be an https URL of a folder, ending in /, without quotes or spaces: $SiteUrl"
}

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

function Get-RuntimeName($S, [string]$Prefix, [string]$Key) {
    # A display name the console also prints. A missing one stops the build.
    $name = Get-Prop $S.runtime "$Prefix.$Key"
    if ($name -isnot [string] -or -not $name) {
        throw "runtime/strings has no '$Prefix.$Key' for '$($S.lang)'; the page cannot name it."
    }
    $name
}

function Get-CategoryName($S, [string]$Category) { Get-RuntimeName $S 'category' $Category }

function Format-Code($S, [string]$Label, [string]$Command) {
    # One command, byte for byte, with its copy button (shown by site.js).
    '<div class="code"><pre><code>' + (Esc $Command) + '</code></pre>' +
    '<button type="button" class="copy" hidden aria-label="' + (Esc (Format-Text $S.copyLabel $Label)) + '">' + (Esc $S.copy) + '</button></div>'
}

function Format-Command($S, [string]$Label, $Command) {
    if (-not $Command) { return }
    '<h6>' + (Esc $Label) + '</h6>'
    Format-Code $S $Label $Command
}

function Format-Items($Items) {
    $lines = foreach ($item in @($Items)) { '<li>' + (Esc $item) + '</li>' }
    $lines -join $lf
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
    $guard = (Get-Prop $d 'guard') -eq $true
    $gainKeys = @(foreach ($g in @($d.gain)) { [string]$g })
    $gains = @(foreach ($g in $gainKeys) { Get-RuntimeName $S 'gain' $g })

    # Risk is always a word; the colour only repeats it.
    $meta = '<span class="chip risk-' + (Esc $risk) + '">' + (Esc $riskText) + '</span>'
    $meta += '<span class="chip">' + (Esc (Get-Prop $S.kinds $kind)) + '</span>'
    if ($guard) { $meta += '<span class="chip">' + (Esc $S.guardBadge) + '</span>' }
    if ($restart -cne 'none') { $meta += '<span class="chip">' + (Esc $S.restartBadge) + '</span>' }
    $meta += '<span>' + (Esc ($gains -join ', ')) + '</span>'

    '<details class="row" id="' + $id + '" data-category="' + (Esc $Row.Category) + '" data-risk="' + (Esc $risk) + '" data-kind="' + (Esc $kind) + '" data-restart="' + (Esc $restart) + '" data-gain="' + (Esc ($gainKeys -join ' ')) + '">'
    '<summary><h4>' + (Esc (Get-Prop $d.title $Lang)) + '</h4> <span class="meta">' + $meta + '</span></summary>'
    '<div class="body">'
    '<h5>' + (Esc $S.why) + '</h5>'
    '<p>' + (Esc (Get-Prop $d.why $Lang)) + '</p>'
    $fixed = Get-Prop (Get-Prop $d 'fixed') $Lang
    if ($fixed) {
        '<h5>' + (Esc $S.fixed) + '</h5>'
        '<p>' + (Esc $fixed) + '</p>'
    }
    $riskNote = Get-Prop (Get-Prop $d 'riskNote') $Lang
    if ($riskNote) {
        '<div class="note note-' + (Esc $risk) + '">'
        '<h5>' + (Esc $riskText) + '</h5>'
        '<p>' + (Esc $riskNote) + '</p>'
        '</div>'
    }

    $steps = Get-Prop (Get-Prop $d 'steps') $Lang
    if ($steps) {
        '<h5>' + (Esc $S.steps) + '</h5>'
        '<ol>'
        Format-Items $steps
        '</ol>'
    }

    # What a reader must know before trusting or pasting the commands.
    $notes = @(
        $vendor = [string](Get-Prop $d 'vendor')
        if ($vendor) {
            $vendorName = Get-Prop $S.vendors $vendor
            if (-not $vendorName) { $vendorName = $vendor }
            Format-Text $S.vendor $vendorName
        }
        if ((Get-Prop $d 'perUser') -eq $true) { $S.perUser }
        $caution = [string](Get-Prop $d 'caution')
        if ($caution -ceq 'destructive') { $S.cautionDestructive }
        elseif ($caution -ceq 'evidence-erasing') { $S.cautionEvidence }
        if (@(Get-Prop $d 'needs') -ccontains 'native') { $S.native }
    )
    if ($notes.Count -gt 0) {
        '<h5>' + (Esc $S.notes) + '</h5>'
        '<ul>'
        Format-Items $notes
        '</ul>'
    }

    $apply = Get-Prop $d 'apply'
    $revert = Get-Prop $d 'revert'
    $target = Get-Prop $d 'target'
    $instances = Get-Prop $d 'instances'
    $commands = @(
        Format-Command $S $S.applicable (Get-Prop $d 'applicable')
        if ($instances) {
            '<h6>' + (Esc $S.instances) + '</h6>'
            '<p>' + (Esc $S.perDevice) + '</p>'
            Format-Code $S $S.instances $instances
        }
        Format-Command $S $S.detect (Get-Prop $d 'detect')
        if ($null -ne $target) {
            '<h6>' + (Esc $S.target) + '</h6>'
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
        Format-Command $S $S.apply $apply
        if ($kind -ceq 'cleanup') {
            '<h6>' + (Esc $S.revert) + '</h6>'
            '<p>' + (Esc $S.cleanupUndo) + '</p>'
        }
        elseif ($guard -and (-not $revert -or $revert -ceq $apply)) {
            '<h6>' + (Esc $S.revert) + '</h6>'
            '<p>' + (Esc $S.guardUndo) + '</p>'
        }
        else {
            Format-Command $S $S.revert $revert
        }
    )
    if ($commands.Count -gt 0) {
        '<h5>' + (Esc $S.commands) + '</h5>'
        $commands
    }

    '<h5>' + (Esc $S.sources) + '</h5>'
    '<ul class="sources">'
    foreach ($source in @($d.sources)) { Format-Source $S $source }
    '</ul>'
    '<p class="id">' + (Esc $S.permalink) + ': <a href="#' + $id + '">' + $id + '</a></p>'
    '</div>'
    '</details>'
}

function Format-Options($Map, [string[]]$Keys) {
    $lines = foreach ($key in $Keys) { '<option value="' + (Esc $key) + '">' + (Esc (Get-Prop $Map $key)) + '</option>' }
    $lines -join $lf
}

function Format-Page([string]$Template, $S, [string]$Lang, $Rows, [string]$OtherLang, [string]$OtherHref) {
    # Categories in the order runtime/strings names them (power first, games and
    # cleanup last), not in id order; one the strings do not name comes last and
    # stops the build below.
    $present = New-Object 'System.Collections.Generic.List[string]'
    foreach ($row in $Rows) { if (-not $present.Contains($row.Category)) { $present.Add($row.Category) } }
    $categories = New-Object 'System.Collections.Generic.List[string]'
    foreach ($p in $S.runtime.PSObject.Properties) {
        if (-not $p.Name.StartsWith('category.', [StringComparison]::Ordinal)) { continue }
        $key = $p.Name.Substring(9)
        if ($present.Contains($key)) { $categories.Add($key) }
    }
    foreach ($category in $present) { if (-not $categories.Contains($category)) { $categories.Add($category) } }

    $gainKeys = New-Object 'System.Collections.Generic.List[string]'
    $sections = foreach ($category in $categories) {
        $inCategory = @($Rows | Where-Object { $_.Category -ceq $category })
        '<section class="category" id="cat-' + (Esc $category) + '">'
        '<h3>' + (Esc (Get-CategoryName $S $category)) + ' <span class="count">(' + $inCategory.Count + ')</span></h3>'
        foreach ($row in $inCategory) {
            foreach ($g in @($row.Data.gain)) { if (-not $gainKeys.Contains([string]$g)) { $gainKeys.Add([string]$g) } }
            Format-Row $S $Lang $row
        }
        '</section>'
    }
    $categoryOptions = foreach ($category in $categories) {
        '<option value="' + (Esc $category) + '">' + (Esc (Get-CategoryName $S $category)) + '</option>'
    }
    $categoryLinks = foreach ($category in $categories) {
        $n = @($Rows | Where-Object { $_.Category -ceq $category }).Count
        '<li><a href="#cat-' + (Esc $category) + '"><span>' + (Esc (Get-CategoryName $S $category)) + '</span> <span class="count">' + $n + '</span></a></li>'
    }
    # Gain kinds in the order the console lists them (runtime/strings), only those in use.
    $gainOptions = foreach ($p in $S.runtime.PSObject.Properties) {
        if (-not $p.Name.StartsWith('gain.', [StringComparison]::Ordinal)) { continue }
        $key = $p.Name.Substring(5)
        if ($gainKeys.Contains($key)) { '<option value="' + (Esc $key) + '">' + (Esc $p.Value) + '</option>' }
    }
    $legendItems = foreach ($item in @($S.legend)) {
        '<dt>' + (Esc $item.term) + '</dt><dd>' + (Esc $item.text) + '</dd>'
    }
    $installCommand = "irm $RunUrl | iex"
    $pageUrl = @{ en = $SiteUrl; tr = $SiteUrl + 'tr/' }
    $locale = @{ en = 'en_US'; tr = 'tr_TR' }
    $headLinks = @(
        '<link rel="canonical" href="' + (Esc $pageUrl[$Lang]) + '">'
        '<link rel="alternate" hreflang="en" href="' + (Esc $pageUrl.en) + '">'
        '<link rel="alternate" hreflang="tr" href="' + (Esc $pageUrl.tr) + '">'
        '<link rel="alternate" hreflang="x-default" href="' + (Esc $pageUrl.en) + '">'
        '<meta property="og:type" content="website">'
        '<meta property="og:title" content="' + (Esc $S.pageTitle) + '">'
        '<meta property="og:description" content="' + (Esc $S.description) + '">'
        '<meta property="og:url" content="' + (Esc $pageUrl[$Lang]) + '">'
        '<meta property="og:locale" content="' + $locale[$Lang] + '">'
    )

    # Every value below is final HTML. The template is filled in one pass, so a
    # value that happens to hold {{token}} text is never filled again.
    $values = @{
        lang             = Esc $Lang
        otherLang        = Esc $OtherLang
        otherHref        = Esc $OtherHref
        headLinks        = $headLinks -join $lf
        css              = $css
        js               = $js
        lede             = Esc (Format-Text $S.lede $Rows.Count)
        rowCount         = [string]$Rows.Count
        howSteps         = Format-Items $S.howSteps
        safePoints       = Format-Items $S.safePoints
        legendItems      = $legendItems -join $lf
        installCommand   = Esc $installCommand
        installCopyLabel = Esc (Format-Text $S.copyLabel $S.installLabel)
        repoUrl          = Esc $RepoUrl
        categoryOptions  = $categoryOptions -join $lf
        categoryLinks    = $categoryLinks -join $lf
        gainOptions      = $gainOptions -join $lf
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
foreach ($lang in 'en', 'tr') {
    $runtimeStrings = [IO.File]::ReadAllText((Join-Path (Join-Path $runtime 'strings') "$lang.json"), $utf8) | ConvertFrom-Json
    $strings.$lang | Add-Member -NotePropertyName runtime -NotePropertyValue $runtimeStrings
    $strings.$lang | Add-Member -NotePropertyName lang -NotePropertyValue $lang
}
$template = Read-Text (Join-Path $siteRoot 'page.html')
# Inlined as they are: neither may be able to close its own element.
$css = Read-Text (Join-Path $siteRoot 'site.css')
$js = Read-Text (Join-Path $siteRoot 'site.js')
if ($css.IndexOf('</', [StringComparison]::Ordinal) -ge 0) { throw 'site/site.css holds "</", which would end the style element.' }
if ($js.IndexOf('</', [StringComparison]::Ordinal) -ge 0) { throw 'site/site.js holds "</", which would end the script element.' }

$files = [ordered]@{
    'index.html'    = Format-Page $template $strings.en 'en' $rows 'tr' 'tr/index.html'
    'tr/index.html' = Format-Page $template $strings.tr 'tr' $rows 'en' '../index.html'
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
