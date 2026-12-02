# Catalogue page generator (unit S1 of #130): runtime/tools/site.ps1 over a
# fixture catalogue. Nothing here needs Windows or a browser.
BeforeAll {
    $script:site = Join-Path $PSScriptRoot '../tools/site.ps1'
    $script:fixture = Join-Path $PSScriptRoot 'fixtures/site/tweaks'
    $script:utf8 = New-Object System.Text.UTF8Encoding($false)
    $script:repoUrl = 'https://example.org/repo'
    $script:runUrl = 'https://example.org/run.ps1'

    . (Join-Path $PSScriptRoot '../Catalogue.ps1')
    $script:rows = @(Get-FpsCatalogue -Root $script:fixture)

    function script:Build([string]$Name) {
        $out = Join-Path $TestDrive $Name
        & $script:site -Out $out -TweaksRoot $script:fixture -RunUrl $script:runUrl -RepoUrl $script:repoUrl | Out-Null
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
    $script:names = 'index.html', 'tr/index.html', 'site.css', 'site.js'
    $script:pages = @{
        en = Read-Out $script:outA 'index.html'
        tr = Read-Out $script:outA 'tr/index.html'
    }
    $script:langs = 'en', 'tr'
}

Describe 'site.ps1 output files' {
    It 'writes the two pages, one stylesheet and one script, and nothing else' {
        $root = (Resolve-Path -LiteralPath $script:outA).ProviderPath
        $found = @(Get-ChildItem -LiteralPath $root -Recurse -File | ForEach-Object { $_.FullName.Substring($root.Length + 1).Replace('\', '/') })
        [Array]::Sort($found, [StringComparer]::Ordinal)
        ($found -join ' ') | Should -BeExactly 'index.html site.css site.js tr/index.html'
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
        $script:pages.en | Should -Match '<a href="tr/index\.html" lang="tr" hreflang="tr">'
        $script:pages.tr | Should -Match '<a href="\.\./index\.html" lang="en" hreflang="en">'
        $script:pages.en | Should -Match '<link rel="stylesheet" href="site\.css">'
        $script:pages.tr | Should -Match '<link rel="stylesheet" href="\.\./site\.css">'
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
            $script:pages[$lang] | Should -Match '<div id="filters"[^>]* hidden>'
            Count $script:pages[$lang] '<button\b(?![^>]* hidden)' | Should -Be 0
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
                $page.Contains('<h3>' + (Encode $row.Data.title.$lang) + '</h3>') | Should -BeTrue -Because "$($row.Id) title ($lang)"
                $page.Contains('<h3>' + (Encode $row.Data.title.$other) + '</h3>') | Should -BeFalse -Because "$($row.Id) title ($other)"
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
        $script:pages.en | Should -Match '<h2>BIOS and UEFI <span class="count">\(1\)</span></h2>'
        $script:pages.en | Should -Match '<h2>Game: demo <span class="count">\(1\)</span></h2>'
        $script:pages.tr | Should -Match '<h2>Oyun: demo <span class="count">\(1\)</span></h2>'
        Count $script:pages.en '<section class="category">' | Should -Be 5
    }

    It 'carries the filter facts on each row' {
        $script:pages.en | Should -Match '<details class="row" id="power:boost" data-category="power" data-risk="low" data-kind="tweak" data-restart="reboot">'
        $script:pages.en | Should -Match '<details class="row" id="bios:profile" data-category="bios" data-risk="low" data-kind="manual" data-restart="none">'
        $script:pages.en | Should -Match '<option value="game_demo">Game: demo</option>'
    }

    It 'says risk as a word and marks a restart' {
        $script:pages.en | Should -Match '<span class="risk risk-advanced">Risk: advanced</span>'
        Count $script:pages.en 'Needs a restart' | Should -Be 1
        $script:pages.en.Contains('<p>Changes what you see; try it in a match first.</p>') | Should -BeTrue
    }

    It 'shows a manual row as numbered steps' {
        $script:pages.en.Contains('<ol>' + "`n" + '<li>Open the setup &lt;F2&gt;.</li>' + "`n" + '<li>Select the profile.</li>' + "`n" + '<li>Save &amp; exit.</li>' + "`n" + '</ol>') | Should -BeTrue
        Count $script:pages.tr '<ol>' | Should -Be 1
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
            $script:pages[$lang].Contains('{{sections}}</h3>') | Should -BeTrue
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
                if ($url -cmatch '^[A-Za-z][A-Za-z0-9+.-]*:' -or $url.StartsWith('//')) {
                    $tag | Should -BeExactly 'a' -Because "only a link may leave the site: $url"
                    ($allowed -ccontains $url) | Should -BeTrue -Because "only sources and the repository are linked: $url"
                }
            }
            $script:pages[$lang] | Should -Not -Match '<(img|iframe|object|embed|video|audio|style)\b'
            $script:pages[$lang] | Should -Not -Match '\sstyle="'
        }
        Read-Out $script:outA 'site.css' | Should -Not -Match 'url\(|@import|@font-face|http'
        Read-Out $script:outA 'site.js' | Should -Not -Match 'http|fetch\(|XMLHttpRequest|import\(|innerHTML|eval\('
    }
}

Describe 'site.ps1 refusals' {
    It 'refuses a -RunUrl that is not a plain https URL' {
        { & $script:site -Out (Join-Path $TestDrive 'x') -TweaksRoot $script:fixture -RunUrl 'http://example.org/run.ps1' } | Should -Throw '*-RunUrl*'
        { & $script:site -Out (Join-Path $TestDrive 'x') -TweaksRoot $script:fixture -RunUrl 'https://example.org/"><script>' } | Should -Throw '*-RunUrl*'
    }

    It 'refuses a row whose id is not <category>:<name>' {
        $bad = Join-Path $TestDrive 'bad'
        [void][IO.Directory]::CreateDirectory((Join-Path $bad 'Power x'))
        [IO.File]::WriteAllText((Join-Path (Join-Path $bad 'Power x') 'a.json'), '{"kind":"manual"}', $script:utf8)
        { & $script:site -Out (Join-Path $TestDrive 'y') -TweaksRoot $bad } | Should -Throw '*Power x:a*'
    }
}
