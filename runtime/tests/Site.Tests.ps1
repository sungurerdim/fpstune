# Catalogue page generator (unit S1 of #130): runtime/tools/site.ps1 over a
# fixture catalogue. Nothing here needs Windows or a browser.
BeforeAll {
    $script:site = Join-Path $PSScriptRoot '../tools/site.ps1'
    $script:fixture = Join-Path $PSScriptRoot 'fixtures/site/tweaks'
    $script:utf8 = New-Object System.Text.UTF8Encoding($false)
    $script:repoUrl = 'https://example.org/repo'
    $script:runUrl = 'https://example.org/run.ps1'
    $script:siteUrl = 'https://example.org/site/'

    . (Join-Path $PSScriptRoot '../Catalogue.ps1')
    $script:rows = @(Get-FpsCatalogue -Root $script:fixture)

    function script:Build([string]$Name) {
        $out = Join-Path $TestDrive $Name
        & $script:site -Out $out -TweaksRoot $script:fixture -RunUrl $script:runUrl -RepoUrl $script:repoUrl -SiteUrl $script:siteUrl | Out-Null
        $out
    }
    # Written apart from the generator's own encoder on purpose.
    function script:Encode([string]$Text) {
        $Text.Replace('&', '&amp;').Replace('<', '&lt;').Replace('>', '&gt;').Replace('"', '&quot;').Replace("'", '&#39;')
    }
    function script:Read-Out([string]$Dir, [string]$Name) {
        [IO.File]::ReadAllText((Join-Path $Dir $Name), $script:utf8)
    }
    function script:Count([string]$Text, [string]$Pattern) {
        [regex]::Matches($Text, $Pattern).Count
    }

    $script:outA = Build 'a'
    $script:outB = Build 'b'
    $script:names = 'index.html', 'tr/index.html'
    $script:siteRoot = Join-Path $PSScriptRoot '../tools/site'
    $script:css = [IO.File]::ReadAllText((Join-Path $script:siteRoot 'site.css'), $script:utf8)
    $script:js = [IO.File]::ReadAllText((Join-Path $script:siteRoot 'site.js'), $script:utf8)
    $script:own = [IO.File]::ReadAllText((Join-Path $script:siteRoot 'strings.json'), $script:utf8)
    $script:runtimeStrings = @{}
    foreach ($lang in 'en', 'tr') {
        $script:runtimeStrings[$lang] = [IO.File]::ReadAllText((Join-Path $PSScriptRoot "../strings/$lang.json"), $script:utf8) | ConvertFrom-Json
    }
    $script:pages = @{
        en = Read-Out $script:outA 'index.html'
        tr = Read-Out $script:outA 'tr/index.html'
    }
    $script:langs = 'en', 'tr'
}

Describe 'site.ps1 output files' {
    It 'writes one file per language and nothing else' {
        $root = (Resolve-Path -LiteralPath $script:outA).ProviderPath
        $found = @(Get-ChildItem -LiteralPath $root -Recurse -File | ForEach-Object { $_.FullName.Substring($root.Length + 1).Replace('\', '/') })
        [Array]::Sort($found, [StringComparer]::Ordinal)
        ($found -join ' ') | Should -BeExactly 'index.html tr/index.html'
    }

    It 'gives byte-identical files on a second run' {
        foreach ($name in $script:names) {
            $a = (Get-FileHash -LiteralPath (Join-Path $script:outA $name) -Algorithm SHA256).Hash
            $b = (Get-FileHash -LiteralPath (Join-Path $script:outB $name) -Algorithm SHA256).Hash
            $a | Should -BeExactly $b -Because $name
        }
    }

    It 'writes UTF-8 without a BOM and with LF line endings' {
        foreach ($name in $script:names) {
            $bytes = [IO.File]::ReadAllBytes((Join-Path $script:outA $name))
            ($bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB) | Should -BeFalse -Because "$name has no BOM"
            ($bytes -contains 13) | Should -BeFalse -Because "$name has no CR"
            $bytes[-1] | Should -Be 10 -Because "$name ends with LF"
        }
    }

    It 'carries no timestamp or machine path' {
        foreach ($lang in $script:langs) {
            $script:pages[$lang].Contains($TestDrive) | Should -BeFalse
            $script:pages[$lang] | Should -Not -Match '20[0-9][0-9]-[01][0-9]-[0-3][0-9]'
        }
    }
}

Describe 'site.ps1 page structure' {
    It 'sets the page language' {
        $script:pages.en | Should -Match '<html lang="en">'
        $script:pages.tr | Should -Match '<html lang="tr">'
    }

    It 'has exactly one h1, one main, one header, one footer and a title' {
        foreach ($lang in $script:langs) {
            $page = $script:pages[$lang]
            Count $page '<h1[ >]' | Should -Be 1
            Count $page '<main[ >]' | Should -Be 1
            Count $page '<header[ >]' | Should -Be 1
            Count $page '<footer[ >]' | Should -Be 1
            Count $page '<title>[^<]+</title>' | Should -Be 1
        }
    }

    It 'links each page to its twin in the other language' {
        $script:pages.en | Should -Match '<a id="twin" href="tr/index\.html" lang="tr" hreflang="tr">'
        $script:pages.tr | Should -Match '<a id="twin" href="\.\./index\.html" lang="en" hreflang="en">'
    }

    # #159: search engines and link previews need absolute addresses, built
    # from the one base address of the site.
    It 'lists both languages and x-default as absolute alternates on each page' {
        foreach ($lang in $script:langs) {
            $page = $script:pages[$lang]
            $page | Should -Match '<link rel="alternate" hreflang="en" href="https://example\.org/site/">'
            $page | Should -Match '<link rel="alternate" hreflang="tr" href="https://example\.org/site/tr/">'
            $page | Should -Match '<link rel="alternate" hreflang="x-default" href="https://example\.org/site/">'
            Count $page '<link rel="alternate"' | Should -Be 3
        }
    }

    It 'names its own absolute address as canonical and og:url' {
        $script:pages.en | Should -Match '<link rel="canonical" href="https://example\.org/site/">'
        $script:pages.tr | Should -Match '<link rel="canonical" href="https://example\.org/site/tr/">'
        $script:pages.en | Should -Match '<meta property="og:url" content="https://example\.org/site/">'
        $script:pages.tr | Should -Match '<meta property="og:url" content="https://example\.org/site/tr/">'
    }

    It 'carries Open Graph title, description, type and locale from its own strings' {
        $own = $script:own | ConvertFrom-Json
        foreach ($lang in $script:langs) {
            $page = $script:pages[$lang]
            $page.Contains('<meta property="og:title" content="' + (Encode $own.$lang.pageTitle) + '">') | Should -BeTrue
            $page.Contains('<meta property="og:description" content="' + (Encode $own.$lang.description) + '">') | Should -BeTrue
            $page | Should -Match '<meta property="og:type" content="website">'
        }
        $script:pages.en | Should -Match '<meta property="og:locale" content="en_US">'
        $script:pages.tr | Should -Match '<meta property="og:locale" content="tr_TR">'
    }

    It 'is one file: the stylesheet and the script are inside the page' {
        foreach ($lang in $script:langs) {
            $page = $script:pages[$lang]
            $page | Should -Not -Match '<link[^>]*rel="stylesheet"'
            $page | Should -Not -Match '<script[^>]*\ssrc='
            Count $page '<style>' | Should -Be 1
            Count $page '<script>' | Should -Be 1
            $page.Contains($script:css.Replace("`r`n", "`n").TrimEnd()) | Should -BeTrue
            $page.Contains($script:js.Replace("`r`n", "`n").TrimEnd()) | Should -BeTrue
        }
        $script:css | Should -Not -Match '</'
        $script:js | Should -Not -Match '</'
    }

    It 'answers what it is, how to run it and whether it is safe before the list' {
        $page = $script:pages.en
        $page.Contains('fpstune checks 5 Windows 11 settings') | Should -BeTrue
        $list = $page.IndexOf('<div class="layout">')
        $run = $page.IndexOf('<h2 id="install-heading">Run it</h2>')
        $safe = $page.IndexOf('<h2 id="safe-heading">Is it safe?</h2>')
        $run | Should -BeGreaterThan 0
        $safe | Should -BeGreaterThan $run
        $list | Should -BeGreaterThan $safe
        $intro = $page.Substring($run, $list - $run)
        Count $intro '<li>' | Should -Be 9
        $intro | Should -Match 'Advanced settings are listed apart'
        $intro | Should -Match 'restore point'
        $intro | Should -Match 'To undo, use Windows System Restore'
    }

    It 'never skips a heading level' {
        foreach ($lang in $script:langs) {
            $last = 0
            foreach ($m in [regex]::Matches($script:pages[$lang], '<h([1-6])[ >]')) {
                $level = [int]$m.Groups[1].Value
                $level | Should -BeLessOrEqual ($last + 1)
                $last = $level
            }
        }
    }

    It 'links every category from the category list, with its count' {
        $script:pages.en.Contains('<li><a href="#cat-power"><span>Power</span> <span class="count">1</span></a></li>') | Should -BeTrue
        foreach ($lang in $script:langs) {
            Count $script:pages[$lang] '<a href="#cat-' | Should -Be 5
            foreach ($m in [regex]::Matches($script:pages[$lang], '<a href="#(cat-[a-z0-9_]+)"')) {
                Count $script:pages[$lang] (' id="' + $m.Groups[1].Value + '"') | Should -Be 1
            }
        }
    }

    It 'explains every label once' {
        foreach ($lang in $script:langs) { Count $script:pages[$lang] '<dt>' | Should -Be 9 }
        foreach ($term in 'Risk: safe', 'Risk: low', 'Risk: moderate', 'Risk: advanced', 'Automatic', 'Manual', 'Cleanup', 'Restores the default', 'Needs a restart') {
            Count $script:pages.en ('<dt>' + $term + '</dt>') | Should -Be 1 -Because $term
        }
    }

    It 'has a no-result state with a way out' {
        foreach ($lang in $script:langs) {
            $script:pages[$lang] | Should -Match '(?s)<div id="empty" hidden>.*?<button type="button" id="empty-reset">[^<]+</button>'
            $script:pages[$lang] | Should -Match '<button type="button" id="f-reset" hidden>[^<]+</button>'
        }
    }

    It 'shows the one-line install command built from -RunUrl' {
        foreach ($lang in $script:langs) {
            $script:pages[$lang].Contains("<pre><code>irm $($script:runUrl) | iex</code></pre>") | Should -BeTrue
        }
    }

    It 'gives every button a type and a text' {
        foreach ($lang in $script:langs) {
            $buttons = [regex]::Matches($script:pages[$lang], '(?s)<button\b([^>]*)>(.*?)</button>')
            $buttons.Count | Should -BeGreaterThan 0
            foreach ($b in $buttons) {
                $b.Groups[1].Value | Should -Match 'type="button"'
                $b.Groups[2].Value.Trim() | Should -Not -BeNullOrEmpty
                $b.Groups[2].Value | Should -Not -Match '<'
            }
        }
    }

    It 'leaves the search box and the copy buttons hidden until the script shows them' {
        foreach ($lang in $script:langs) {
            $script:pages[$lang] | Should -Match '<div id="searchbar" role="search" hidden>'
            $script:pages[$lang] | Should -Match '<fieldset id="filters" hidden>'
            Count $script:pages[$lang] '<button type="button" class="copy"(?! hidden)' | Should -Be 0
        }
    }
}

Describe 'site.ps1 rows' {
    It 'lists every row once per page, as an anchor' {
        $script:rows.Count | Should -Be 5
        foreach ($lang in $script:langs) {
            $page = $script:pages[$lang]
            Count $page '<details class="row"' | Should -Be $script:rows.Count
            foreach ($row in $script:rows) {
                Count $page ('<details class="row" id="' + [regex]::Escape($row.Id) + '"') | Should -Be 1 -Because $row.Id
                Count $page (' id="' + [regex]::Escape($row.Id) + '"') | Should -Be 1 -Because $row.Id
                Count $page ('<a href="#' + [regex]::Escape($row.Id) + '">') | Should -Be 1 -Because $row.Id
            }
        }
    }

    It 'has the same number of rows in English and Turkish' {
        Count $script:pages.en '<details class="row"' | Should -Be (Count $script:pages.tr '<details class="row"')
    }

    It 'uses no id twice' {
        foreach ($lang in $script:langs) {
            $ids = @([regex]::Matches($script:pages[$lang], ' id="([^"]*)"') | ForEach-Object { $_.Groups[1].Value })
            @($ids | Group-Object -CaseSensitive | Where-Object { $_.Count -gt 1 }).Count | Should -Be 0
        }
    }

    It 'shows each row in the page language' {
        foreach ($row in $script:rows) {
            foreach ($lang in $script:langs) {
                $other = if ($lang -ceq 'en') { 'tr' } else { 'en' }
                $page = $script:pages[$lang]
                $page.Contains('<h4>' + (Encode $row.Data.title.$lang) + '</h4>') | Should -BeTrue -Because "$($row.Id) title ($lang)"
                $page.Contains('<h4>' + (Encode $row.Data.title.$other) + '</h4>') | Should -BeFalse -Because "$($row.Id) title ($other)"
                $page.Contains('<p>' + (Encode $row.Data.why.$lang) + '</p>') | Should -BeTrue -Because "$($row.Id) why ($lang)"
            }
        }
    }

    It 'prints every command of every row verbatim' {
        $seen = 0
        foreach ($row in $script:rows) {
            $commands = @(
                foreach ($name in 'applicable', 'instances', 'detect', 'apply', 'revert') {
                    $p = $row.Data.PSObject.Properties[$name]
                    if ($p) { $p.Value }
                }
                $target = $row.Data.PSObject.Properties['target']
                if ($target -and $target.Value.PSObject.Properties['command']) { $target.Value.command }
            )
            foreach ($command in $commands) {
                $seen++
                foreach ($lang in $script:langs) {
                    $script:pages[$lang].Contains('<pre><code>' + (Encode $command) + '</code></pre>') | Should -BeTrue -Because "$($row.Id): $command"
                }
            }
        }
        $seen | Should -Be 13
    }

    It 'groups rows under the display name of their category' {
        foreach ($lang in $script:langs) {
            foreach ($category in 'firmware', 'game_mw4', 'input') {
                $name = Encode $script:runtimeStrings[$lang]."category.$category"
                $script:pages[$lang].Contains('<h3>' + $name + ' <span class="count">(1)</span></h3>') | Should -BeTrue -Because "$category ($lang)"
            }
            Count $script:pages[$lang] '<section class="category" id="cat-' | Should -Be 5
        }
    }

    It 'orders the categories as runtime/strings lists them, in the list and in the links' {
        foreach ($lang in $script:langs) {
            $present = @([regex]::Matches($script:pages[$lang], '<section class="category" id="cat-([a-z0-9_]+)"') | ForEach-Object { $_.Groups[1].Value })
            $wanted = @($script:runtimeStrings[$lang].PSObject.Properties.Name | Where-Object { $_ -clike 'category.*' } | ForEach-Object { $_.Substring(9) } | Where-Object { $present -ccontains $_ })
            $present | Should -Be $wanted
            @([regex]::Matches($script:pages[$lang], '<li><a href="#cat-([a-z0-9_]+)"') | ForEach-Object { $_.Groups[1].Value }) | Should -Be $wanted
            $select = [regex]::Match($script:pages[$lang], '(?s)<select id="f-category">.*?</select>').Value
            @([regex]::Matches($select, '<option value="([a-z0-9_]+)">') | ForEach-Object { $_.Groups[1].Value }) | Should -Be $wanted
        }
    }

    It 'names the gain kinds with the words the console prints, as a filter and on the row' {
        foreach ($lang in $script:langs) {
            $page = $script:pages[$lang]
            $r = $script:runtimeStrings[$lang]
            foreach ($gain in 'fps', 'latency', 'thermal', 'disk') {
                $page.Contains('<option value="' + $gain + '">' + (Encode $r."gain.$gain") + '</option>') | Should -BeTrue -Because "$gain ($lang)"
            }
            $page | Should -Not -Match '<option value="privacy">'
            $page.Contains('<span>' + (Encode $r.'gain.fps') + ', ' + (Encode $r.'gain.thermal') + '</span>') | Should -BeTrue
        }
        $script:own | Should -Not -MatchExactly '"gains"|"categories"'
    }

    It 'marks a guard row and says what a reader must know before pasting' {
        $page = $script:pages.en
        Count $page '<span class="chip">Restores the default</span>' | Should -Be 1
        Count $page '<li>This setting belongs to your Windows account\.' | Should -Be 1
        Count $page '<li>Only on PCs with NVIDIA graphics\.</li>' | Should -Be 1
        Count $page '<li>The commands below call fpstune&#39;s own helper functions' | Should -Be 1
        Count $page '<li>What this deletes cannot be rebuilt\.' | Should -Be 1
    }

    It 'carries the filter facts on each row' {
        $script:pages.en | Should -Match '<details class="row" id="power:boost" data-category="power" data-risk="low" data-kind="tweak" data-restart="reboot" data-gain="fps thermal">'
        $script:pages.en | Should -Match '<details class="row" id="firmware:profile" data-category="firmware" data-risk="low" data-kind="manual" data-restart="none" data-gain="fps">'
        $script:pages.en | Should -Match '<option value="game_mw4">Call of Duty: Modern Warfare 4</option>'
    }

    It 'says risk as a word and marks a restart' {
        $script:pages.en | Should -Match '<span class="chip risk-advanced">Risk: advanced</span>'
        Count $script:pages.en '<span class="chip">Needs a restart</span>' | Should -Be 1
        $script:pages.en | Should -Match '<div class="note note-advanced">'
        $script:pages.en.Contains('<p>Changes what you see; try it in a match first.</p>') | Should -BeTrue
    }

    It 'shows a manual row as numbered steps' {
        $script:pages.en.Contains('<ol>' + "`n" + '<li>Open the setup &lt;F2&gt;.</li>' + "`n" + '<li>Select the profile.</li>' + "`n" + '<li>Save &amp; exit.</li>' + "`n" + '</ol>') | Should -BeTrue
        Count $script:pages.tr '<ol>' | Should -Be 2
    }

    It 'says there is nothing to undo for a guard row and for a cleanup' {
        Count $script:pages.en 'Nothing to undo: this setting only puts the default back\.' | Should -Be 1
        Count $script:pages.en 'A cleanup deletes files\. It cannot be undone\.' | Should -Be 1
    }

    It 'prints a literal target the same way under every culture' {
        $script:pages.en | Should -Match '<p><code>1\.5</code> '
        $script:pages.en | Should -Match '<p><code>true</code> '
    }

    It 'shows a game-file source as text and a URL source as a link' {
        $script:pages.en.Contains('<li>Game file players/*/options.cfg: ShadowQuality // one of &lt;Low&gt;, High</li>') | Should -BeTrue
        $script:pages.en.Contains('<li><a href="https://example.com/a?x=1&amp;y=&lt;2&gt;">https://example.com/a?x=1&amp;y=&lt;2&gt;</a></li>') | Should -BeTrue
    }
}

Describe 'site.ps1 escaping and outside references' {
    It 'encodes markup in tweak text' {
        foreach ($lang in $script:langs) {
            $page = $script:pages[$lang]
            $page | Should -Not -Match '<script>alert'
            $page.Contains('&lt;script&gt;alert(1)&lt;/script&gt; &amp; ') | Should -BeTrue
            $page | Should -Not -Match '<b>100</b>'
            Count $page '<script\b' | Should -Be 1
        }
        $script:pages.en.Contains('&quot;quotes&quot;') | Should -BeTrue
        $script:pages.tr.Contains('&#39;') | Should -BeTrue
    }

    It 'never fills a template token that came from tweak text' {
        foreach ($lang in $script:langs) {
            $script:pages[$lang].Contains('{{sections}}</h4>') | Should -BeTrue
            Count $script:pages[$lang] '\{\{' | Should -Be 1
        }
    }

    It 'loads nothing from another host' {
        $allowed = @($script:repoUrl)
        foreach ($row in $script:rows) {
            foreach ($source in @($row.Data.sources)) { if ($source -is [string]) { $allowed += (Encode $source) } }
        }
        foreach ($lang in $script:langs) {
            $refs = [regex]::Matches($script:pages[$lang], '<([a-z0-9]+)\b[^>]*?\s(?:src|href)="([^"]*)"')
            $refs.Count | Should -BeGreaterThan 5
            foreach ($ref in $refs) {
                $tag = $ref.Groups[1].Value
                $url = $ref.Groups[2].Value
                # canonical and alternate name the site's own address and load nothing.
                $own = $tag -ceq 'link' -and $ref.Value -cmatch 'rel="(canonical|alternate)"' -and $url.StartsWith($script:siteUrl, [StringComparison]::Ordinal)
                if (-not $own -and ($url -cmatch '^[A-Za-z][A-Za-z0-9+.-]*:' -or $url.StartsWith('//'))) {
                    $tag | Should -BeExactly 'a' -Because "only a link may leave the site: $url"
                    ($allowed -ccontains $url) | Should -BeTrue -Because "only sources and the repository are linked: $url"
                }
            }
            $script:pages[$lang] | Should -Not -Match '<(img|iframe|object|embed|video|audio)\b'
            $script:pages[$lang] | Should -Not -Match '\sstyle="'
        }
        $script:css | Should -Not -Match 'url\(|@import|@font-face|http'
        $script:js | Should -Not -Match 'http|fetch\(|XMLHttpRequest|import\(|innerHTML|eval\('
    }
}

Describe 'site.ps1 style and copy rules' {
    It 'defines every colour as a token, in both themes' {
        $light = [regex]::Match($script:css, '(?s)^:root \{(.*?)\}', 'Multiline').Groups[1].Value
        $dark = [regex]::Match($script:css, '(?s)prefers-color-scheme: dark\) \{\s*:root \{(.*?)\}').Groups[1].Value
        $defined = @([regex]::Matches($light, '(--[a-z-]+):') | ForEach-Object { $_.Groups[1].Value })
        foreach ($m in [regex]::Matches($script:css, 'var\((--[a-z-]+)\)')) {
            ($defined -ccontains $m.Groups[1].Value) | Should -BeTrue -Because $m.Groups[1].Value
        }
        $colours = @([regex]::Matches($light, '(--[a-z-]+): #') | ForEach-Object { $_.Groups[1].Value })
        $colours.Count | Should -BeGreaterThan 6
        foreach ($name in $colours) { $dark | Should -Match ([regex]::Escape($name) + ': #') }
        # A colour outside the two token blocks is a colour that has no dark twin.
        $rest = $script:css.Replace($light, '').Replace($dark, '')
        $rest | Should -Not -Match '#[0-9a-fA-F]{3,8}\b|rgb\(|hsl\('
    }

    It 'has a print style, moves nothing and uses system fonts' {
        $script:css | Should -Match '@media print'
        $script:css | Should -Not -Match 'animation|transition|scroll-behavior'
        $script:css | Should -Match 'system-ui'
    }

    It 'claims no number with a unit in its own text (C11)' {
        $script:own | Should -Not -Match '[0-9]\s*(%|ms\b|fps\b|FPS\b)'
    }
}

Describe 'site.ps1 refusals' {
    It 'refuses a -RunUrl that is not a plain https URL' {
        { & $script:site -Out (Join-Path $TestDrive 'x') -TweaksRoot $script:fixture -RunUrl 'http://example.org/run.ps1' } | Should -Throw '*-RunUrl*'
        { & $script:site -Out (Join-Path $TestDrive 'x') -TweaksRoot $script:fixture -RunUrl 'https://example.org/"><script>' } | Should -Throw '*-RunUrl*'
    }

    It 'refuses a -SiteUrl that is not an https folder address' {
        { & $script:site -Out (Join-Path $TestDrive 'x') -TweaksRoot $script:fixture -SiteUrl 'https://example.org/site' } | Should -Throw '*-SiteUrl*'
        { & $script:site -Out (Join-Path $TestDrive 'x') -TweaksRoot $script:fixture -SiteUrl 'http://example.org/site/' } | Should -Throw '*-SiteUrl*'
    }

    It 'refuses a category the console has no display name for' {
        $odd = Join-Path $TestDrive 'odd'
        [void][IO.Directory]::CreateDirectory((Join-Path $odd 'zzz'))
        [IO.File]::Copy((Join-Path $script:fixture 'firmware/profile.json'), (Join-Path (Join-Path $odd 'zzz') 'a.json'))
        { & $script:site -Out (Join-Path $TestDrive 'z') -TweaksRoot $odd } | Should -Throw '*category.zzz*'
    }

    It 'refuses a row whose id is not <category>:<name>' {
        $bad = Join-Path $TestDrive 'bad'
        [void][IO.Directory]::CreateDirectory((Join-Path $bad 'Power x'))
        [IO.File]::WriteAllText((Join-Path (Join-Path $bad 'Power x') 'a.json'), '{"kind":"manual"}', $script:utf8)
        { & $script:site -Out (Join-Path $TestDrive 'y') -TweaksRoot $bad } | Should -Throw '*Power x:a*'
    }
}
