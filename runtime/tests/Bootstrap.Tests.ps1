# Bundle and bootstrap contract (decision D3, unit U7 of #127). ASCII only.
#
# tools/build.ps1 (dev tool, not shipped; writes its outputs normally)
#   tools/build.ps1 -Out <path> [-TweaksRoot <dir>] [-RunOut <path> -Tag <tag> -BundleUrl <url>]
#   - Writes ONE .ps1: Catalogue, Detect, Summary, Journal, Apply, Main (this
#     fixed order), the strings (en, tr) and the tweak catalogue embedded as
#     data. Its header carries the schema version.
#   - Refuses a runtime module, string file or schema that is not committed.
#   - LF line endings only, UTF-8 without BOM, parses without errors.
#   - Deterministic: two builds of the same tree have the same SHA-256.
#   - Prints the bundle SHA-256 as 64 upper-case hex characters.
#   - With -RunOut it writes run.ps1 with the three placeholders filled.
#   - With -Tag and -BundleUrl it refuses a URL that does not hold the tag
#     as one of its path segments (R2r): run.ps1 never pins another release.
# Bundle
#   - param([switch]$NoMain): with -NoMain it only defines its functions and
#     loads the embedded data; the main flow does not start.
#   - Needs no file next to it: Get-FpsStrings -Language <en|tr> returns the
#     embedded strings, Get-FpsCatalogue without -Root returns the embedded
#     rows (Id, Category, Name, Data), Format-FpsSummary works on them.
# run.ps1 (template, ASCII only)
#   - Placeholders: __FPS_RELEASE_TAG__, __FPS_BUNDLE_URL__, __FPS_BUNDLE_SHA256__
#     (upper-case hex).
#   - Preflight before anything else: refuses with one sentence (en, or tr on
#     a Turkish UI) when the language mode is not FullLanguage, the engine is
#     not Windows PowerShell 5.1, the process is 32-bit, or the Windows build
#     is below 22000. Get-FpsHostFacts is the only reader of the host.
#   - Enables TLS 1.2.
#   - Test-FpsElevated is $false: Start-Process -Verb RunAs of powershell.exe
#     by its full path under the system directory Windows reports
#     (Get-FpsSystemDirectory; never a bare name, U5r), with the
#     same one-liner (... | iex), then return; nothing is downloaded. The
#     command first sets $env:FPSTUNE_USER_SID to the SID of the user who
#     started it, so the elevated process can tell another account approved.
#   - Get-FpsBundleBytes -Url <url>: the only network call, returns byte[].
#   - SHA-256 mismatch: prints a line naming SHA-256, exits non-zero, runs nothing.
#   - Match: decodes the bytes as UTF-8 explicitly and runs them as a scriptblock.
#   - Writes no file.
# All network is mocked; Invoke-RestMethod / Invoke-WebRequest throw if reached.

BeforeAll {
    $script:runtimeRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).ProviderPath
    $script:runPath = Join-Path $script:runtimeRoot 'run.ps1'
    $script:tweaksRoot = Join-Path $PSScriptRoot 'fixtures/bootstrap/tweaks'
    $script:utf8 = New-Object System.Text.UTF8Encoding($false)
    $script:utf8Strict = New-Object System.Text.UTF8Encoding($false, $true)
    $script:testUrl = 'https://example.invalid/download/v0.0.0-test/fpstune-bundle.ps1'
    $script:testTag = 'v0.0.0-test'

    # Mock bodies run in the caller's scope (run.ps1 has its own script scope),
    # so served bytes reach them through a closure, never through `$script:.
    # Stand-ins so Pester can mock the commands run.ps1 defines for itself.
    # A mock is an alias, and an alias wins over the function run.ps1 defines.
    function script:Get-FpsBundleBytes { param([string]$Url) throw 'stub: network must be mocked' }
    function script:Test-FpsElevated { throw 'stub: elevation must be mocked' }
    function script:Get-FpsHostFacts { throw 'stub: the host facts must be mocked' }
    function script:Get-FpsUserSid { throw 'stub: the user SID must be mocked' }
    function script:Get-FpsSystemDirectory { throw 'stub: the system directory must be mocked' }
    $script:testSystem = 'C:\Windows\System32'
    $script:testSid = 'S-1-5-21-1111111111-2222222222-3333333333-1001'

    # A host the preflight accepts; a test overrides single facts.
    function script:New-HostFacts([hashtable]$Change = @{}) {
        $facts = @{ LanguageMode = 'FullLanguage'; Edition = 'Desktop'; Major = 5; Minor = 1; Is64Bit = $true; Build = 22631; Turkish = $false }
        foreach ($key in $Change.Keys) { $facts[$key] = $Change[$key] }
        $facts
    }

    # Defines run.ps1's own functions (by name) in the caller's scope without running its flow.
    function script:Get-RunFunctionText([string[]]$Names) {
        $ast = [Management.Automation.Language.Parser]::ParseInput((Get-RunTemplate), [ref]$null, [ref]$null)
        $defs = @($ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] }, $false) | Where-Object { $Names -ccontains $_.Name })
        if ($defs.Count -ne $Names.Count) { throw "run.ps1 does not define all of: $($Names -join ', ')" }
        ($defs | ForEach-Object { $_.Extent.Text }) -join "`n"
    }

    function script:Invoke-Git([string]$Dir, [string[]]$GitArgs) {
        $null = & git -C $Dir -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false -c core.autocrlf=false @GitArgs 2>&1
        if ($LASTEXITCODE -ne 0) { throw "git failed: $($GitArgs -join ' ')" }
    }

    # build.ps1 takes only committed runtime files, so every build here runs from
    # a committed copy of the working tree: the suite tests the files as they are
    # on disk and does not depend on what the developer has committed.
    function script:New-RuntimeCopy([string]$Name) {
        $repo = Join-Path $TestDrive $Name
        $copy = Join-Path $repo 'runtime'
        New-Item -ItemType Directory -Path (Join-Path $copy 'tools') -Force | Out-Null
        Copy-Item -Path (Join-Path $script:runtimeRoot '*.ps1') -Destination $copy
        Copy-Item -LiteralPath (Join-Path $script:runtimeRoot 'strings') -Destination $copy -Recurse
        Copy-Item -LiteralPath (Join-Path $script:runtimeRoot 'doctor') -Destination $copy -Recurse
        Copy-Item -LiteralPath (Join-Path $script:runtimeRoot 'tools/build.ps1') -Destination (Join-Path $copy 'tools')
        Copy-Item -LiteralPath (Join-Path (Split-Path -Parent $script:runtimeRoot) 'schema') -Destination $repo -Recurse
        Invoke-Git $repo @('init', '-q')
        Invoke-Git $repo @('add', '-A')
        Invoke-Git $repo @('commit', '-q', '-m', 'runtime copy')
        $copy
    }
    $script:buildPath = Join-Path (New-RuntimeCopy 'runtime-copy') 'tools/build.ps1'

    function script:Get-Sha256Hex([byte[]]$Bytes) {
        $sha = [Security.Cryptography.SHA256]::Create()
        try { -join @($sha.ComputeHash($Bytes) | ForEach-Object { $_.ToString('X2', [Globalization.CultureInfo]::InvariantCulture) }) }
        finally { $sha.Dispose() }
    }

    function script:Invoke-FpsBuildAt([string]$Root, [string]$Out, [string[]]$Extra = @(), [string]$Build = $script:buildPath) {
        if (-not (Test-Path -LiteralPath $Build)) { throw "runtime/tools/build.ps1 not found: $Build" }
        $ErrorActionPreference = 'Continue'   # a refused build writes to stderr; the exit code is the result
        $output = & powershell -NoProfile -ExecutionPolicy Bypass -File $Build -Out $Out -TweaksRoot $Root @Extra 2>&1
        [pscustomobject]@{ Output = @($output | ForEach-Object { "$_" }); ExitCode = $LASTEXITCODE }
    }
    function script:Invoke-FpsBuild([string]$Out, [string[]]$Extra = @()) {
        Invoke-FpsBuildAt $script:tweaksRoot $Out $Extra
    }

    function script:New-BuiltBundle([string]$Name) {
        $dir = Join-Path $TestDrive $Name
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $out = Join-Path $dir 'fpstune.ps1'
        $r = Invoke-FpsBuild -Out $out
        $r.ExitCode | Should -Be 0 -Because ($r.Output -join "`n")
        $out
    }

    function script:Get-RunTemplate {
        if (-not (Test-Path -LiteralPath $script:runPath)) { throw "runtime/run.ps1 not found: $script:runPath" }
        [IO.File]::ReadAllText($script:runPath, $script:utf8Strict)
    }

    function script:New-FilledRun([string]$Sha256) {
        $text = (Get-RunTemplate).Replace('__FPS_RELEASE_TAG__', $script:testTag).Replace('__FPS_BUNDLE_URL__', $script:testUrl).Replace('__FPS_BUNDLE_SHA256__', $Sha256)
        $path = Join-Path $TestDrive ('run-' + [guid]::NewGuid().ToString('N') + '.ps1')
        [IO.File]::WriteAllText($path, $text, $script:utf8)
        $path
    }

    # Runs a filled run.ps1 from an empty working folder; returns output, exit code, folder.
    function script:Invoke-FilledRun([string]$Path) {
        $cwd = Join-Path $TestDrive ('cwd-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $cwd | Out-Null
        $global:LASTEXITCODE = 0
        Push-Location -LiteralPath $cwd
        try { $out = @(& $Path *>&1 | ForEach-Object { "$_" }) }
        finally { Pop-Location }
        [pscustomobject]@{ Output = $out; ExitCode = $global:LASTEXITCODE; Cwd = $cwd }
    }

    # Turkish text built from code points so this file stays ASCII.
    $script:turkish = 'Bunun i' + [char]0x00E7 + 'in hen' + [char]0x00FC + 'z ad' + [char]0x0131 + 'm yok: ' +
        [char]0x015F + [char]0x011F + [char]0x0130 + [char]0x0131 + [char]0x00F6 + [char]0x00C7
}

AfterAll {
    # git writes its object files read-only, and on Windows PowerShell 5.1
    # Pester cannot delete a test drive that holds a read-only file: the
    # whole file then failed after its last test.
    Get-ChildItem -LiteralPath $TestDrive -Recurse -Force -File | Where-Object { $_.IsReadOnly } | ForEach-Object { $_.IsReadOnly = $false }
}

Describe 'tools/build.ps1 bundle' {
    It 'two builds of the same tree have the same SHA-256 and the build prints it' {
        $a = Join-Path $TestDrive 'det-a.ps1'
        $b = Join-Path $TestDrive 'det-b.ps1'
        $ra = Invoke-FpsBuild -Out $a
        $rb = Invoke-FpsBuild -Out $b
        $ra.ExitCode | Should -Be 0 -Because ($ra.Output -join "`n")
        $rb.ExitCode | Should -Be 0 -Because ($rb.Output -join "`n")
        $ha = (Get-FileHash -LiteralPath $a -Algorithm SHA256).Hash
        $hb = (Get-FileHash -LiteralPath $b -Algorithm SHA256).Hash
        $hb | Should -BeExactly $ha
        ($ra.Output -join "`n") -cmatch ('(?<![0-9A-F])' + $ha + '(?![0-9A-F])') | Should -BeTrue -Because 'the build prints the bundle SHA-256'
    }

    It 'carries the release tag and the site address when the build is given them' {
        $out = Join-Path $TestDrive 'tagged.ps1'
        $r = Invoke-FpsBuild -Out $out -Extra @('-Tag', 'v1.2.3', '-SiteUrl', 'https://example.invalid/fpstune')
        $r.ExitCode | Should -Be 0 -Because ($r.Output -join "`n")
        . $out -NoMain
        $script:FpsReleaseTag | Should -BeExactly 'v1.2.3'
        $script:FpsSiteUrl | Should -BeExactly 'https://example.invalid/fpstune'
        . (New-BuiltBundle 'untagged') -NoMain
        $script:FpsReleaseTag | Should -BeExactly ''
        $script:FpsSiteUrl | Should -BeExactly ''
    }

    It 'refuses a -SiteUrl that is not a plain https address (<_>)' -ForEach @('http://example.invalid', "https://example.invalid/'x", 'https://example.invalid/a b') {
        $r = Invoke-FpsBuild -Out (Join-Path $TestDrive 'bad-site.ps1') -Extra @('-SiteUrl', $_)
        $r.ExitCode | Should -Not -Be 0
    }

    It 'has no CR byte, no BOM and is valid UTF-8' {
        $bytes = [IO.File]::ReadAllBytes((New-BuiltBundle 'bytes'))
        $bytes.Length | Should -BeGreaterThan 0
        @($bytes | Where-Object { $_ -eq 13 }).Count | Should -Be 0
        ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) | Should -BeFalse
        { $script:utf8Strict.GetString($bytes) } | Should -Not -Throw
    }

    It 'holds the modules in fixed order and the catalogue as data, and parses' {
        $text = [IO.File]::ReadAllText((New-BuiltBundle 'order'), $script:utf8Strict)
        $marks = 'function Get-FpsCatalogue', 'function Get-FpsRowState', 'function Format-FpsSummary', 'function New-FpsJournal', 'function Invoke-FpsApply', 'function Invoke-FpsMain'
        $last = -1
        foreach ($m in $marks) {
            $i = $text.IndexOf($m, [StringComparison]::Ordinal)
            $i | Should -BeGreaterThan $last -Because "$m comes after the previous module"
            $last = $i
        }
        $text.Contains('Bundle sample row') | Should -BeTrue -Because 'the catalogue is embedded'
        $errors = $null
        [void][Management.Automation.Language.Parser]::ParseInput($text, [ref]$null, [ref]$errors)
        @($errors).Count | Should -Be 0
    }

    It 'takes the main flow from Main.ps1 and starts it once, on the last line' {
        $text = [IO.File]::ReadAllText((New-BuiltBundle 'main'), $script:utf8Strict)
        $main = [IO.File]::ReadAllText((Join-Path $script:runtimeRoot 'Main.ps1'), $script:utf8Strict).Replace("`r`n", "`n").TrimEnd("`n")
        $text.Contains($main) | Should -BeTrue -Because 'Main.ps1 is bundled as it is'
        [regex]::Matches($text, 'function Invoke-FpsMain\b').Count | Should -Be 1
        $text.TrimEnd("`n").Split("`n")[-1] | Should -BeExactly 'if (-not $NoMain) { Invoke-FpsMain }'
    }

    It 'states the schema version of its rows, the one the runtime reads' {
        $bundle = New-BuiltBundle 'schema'
        [IO.File]::ReadAllText($bundle, $script:utf8Strict).Split("`n")[0] | Should -BeExactly 'param([switch]$NoMain)'
        $loaded = & { . $bundle -NoMain; @{ Embedded = $script:FpsEmbeddedSchemaVersion; Reads = $script:FpsSchemaVersion; Rows = @(Get-FpsCatalogue).Count } }
        $loaded.Embedded | Should -BeOfType [int]
        $loaded.Embedded | Should -Be $loaded.Reads
        $loaded.Rows | Should -BeGreaterThan 0
    }

    It 'takes the schema version from the schema file' {
        $copy = New-RuntimeCopy 'schema-seven'
        $repo = Split-Path -Parent $copy
        $schemaFile = Join-Path $repo 'schema/tweak.schema.json'
        $schema = [IO.File]::ReadAllText($schemaFile, $script:utf8) | ConvertFrom-Json
        $schema | Add-Member -NotePropertyName schemaVersion -NotePropertyValue 7 -Force
        [IO.File]::WriteAllText($schemaFile, ($schema | ConvertTo-Json -Depth 30), $script:utf8)
        Invoke-Git $repo @('commit', '-q', '-a', '-m', 'schema 7')
        $out = Join-Path $TestDrive 'schema-seven.ps1'
        $r = Invoke-FpsBuildAt $script:tweaksRoot $out -Build (Join-Path $copy 'tools/build.ps1')
        $r.ExitCode | Should -Be 0 -Because ($r.Output -join "`n")
        $loaded = & { . $out -NoMain; $script:FpsEmbeddedSchemaVersion }
        $loaded | Should -Be 7
        { & { . $out -NoMain; Get-FpsCatalogue } } | Should -Throw '*schema version*' -Because 'this runtime reads another version'
    }

    It 'refuses a runtime input that is not committed and names it (<Case>)' -ForEach @(
        @{ Case = 'modified module'; File = 'runtime/Detect.ps1'; Untrack = $false },
        @{ Case = 'modified strings'; File = 'runtime/strings/tr.json'; Untrack = $false },
        @{ Case = 'modified schema'; File = 'schema/tweak.schema.json'; Untrack = $false },
        @{ Case = 'untracked module'; File = 'runtime/Main.ps1'; Untrack = $true }
    ) {
        $copy = New-RuntimeCopy ('dirty-' + [guid]::NewGuid().ToString('N'))
        $repo = Split-Path -Parent $copy
        if ($Untrack) {
            Invoke-Git $repo @('rm', '-q', '--cached', $File)
            Invoke-Git $repo @('commit', '-q', '-m', 'untrack')
        }
        else {
            [IO.File]::AppendAllText((Join-Path $repo $File), "`n", $script:utf8)
        }
        $out = Join-Path $TestDrive ('dirty-' + [guid]::NewGuid().ToString('N') + '.ps1')
        $r = Invoke-FpsBuildAt $script:tweaksRoot $out -Build (Join-Path $copy 'tools/build.ps1')
        $r.ExitCode | Should -Not -Be 0 -Because ($r.Output -join "`n")
        ($r.Output -join "`n").Contains((Split-Path -Leaf $File)) | Should -BeTrue -Because 'the message names the file'
        Test-Path -LiteralPath $out | Should -BeFalse
    }

    It 'with -RunOut refuses a run.ps1 that is not committed' {
        $copy = New-RuntimeCopy 'dirty-run'
        [IO.File]::AppendAllText((Join-Path $copy 'run.ps1'), "`n", $script:utf8)
        $out = Join-Path $TestDrive 'dirty-run.ps1'
        $build = Join-Path $copy 'tools/build.ps1'
        (Invoke-FpsBuildAt $script:tweaksRoot $out -Build $build).ExitCode | Should -Be 0 -Because 'run.ps1 is no input without -RunOut'
        $r = Invoke-FpsBuildAt $script:tweaksRoot $out -Build $build -Extra @('-RunOut', (Join-Path $TestDrive 'dirty-run-out.ps1'), '-Tag', $script:testTag, '-BundleUrl', $script:testUrl)
        $r.ExitCode | Should -Not -Be 0
        ($r.Output -join "`n").Contains('run.ps1') | Should -BeTrue
    }

    It 'runs in a clean process from an empty folder and still finds strings and catalogue' {
        $bundle = New-BuiltBundle 'clean'
        $empty = Join-Path $TestDrive 'empty-cwd'
        New-Item -ItemType Directory -Path $empty | Out-Null

        $child = @'
$ErrorActionPreference = 'Stop'
$utf8 = New-Object System.Text.UTF8Encoding($false)
$text = $utf8.GetString([IO.File]::ReadAllBytes($env:FPSTUNE_TEST_BUNDLE))
. ([scriptblock]::Create($text)) -NoMain
$s = Get-FpsStrings -Language tr
$rows = @(Get-FpsCatalogue)
$lines = @(Format-FpsSummary -Rows @() -Language tr)
$json = [pscustomobject]@{ NoSteps = $s.manualNoSteps; Ids = @($rows | ForEach-Object { $_.Id }); Title = $rows[0].Data.title.tr; Lines = $lines.Count } | ConvertTo-Json -Compress
[Convert]::ToBase64String($utf8.GetBytes($json))
'@
        $enc = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($child))
        $env:FPSTUNE_TEST_BUNDLE = $bundle
        $prevDir = [Environment]::CurrentDirectory
        Push-Location -LiteralPath $empty
        [Environment]::CurrentDirectory = $empty
        try { $out = @(& powershell -NoProfile -ExecutionPolicy Bypass -EncodedCommand $enc 2>&1 | ForEach-Object { "$_" }) ; $code = $LASTEXITCODE }
        finally { [Environment]::CurrentDirectory = $prevDir; Pop-Location; Remove-Item Env:\FPSTUNE_TEST_BUNDLE -ErrorAction SilentlyContinue }

        $code | Should -Be 0 -Because ($out -join "`n")
        $result = $script:utf8.GetString([Convert]::FromBase64String($out[-1])) | ConvertFrom-Json
        $trStrings = [IO.File]::ReadAllText((Join-Path $script:runtimeRoot 'strings/tr.json'), $script:utf8) | ConvertFrom-Json
        $fixture = [IO.File]::ReadAllText((Join-Path $script:tweaksRoot 'sample/row.json'), $script:utf8) | ConvertFrom-Json
        $result.NoSteps | Should -BeExactly $trStrings.manualNoSteps
        $result.NoSteps.Contains([string][char]0x0131) | Should -BeTrue
        @($result.Ids) | Should -Be @('sample:row')
        $result.Title | Should -BeExactly $fixture.title.tr
        $result.Lines | Should -BeGreaterThan 0
        @(Get-ChildItem -LiteralPath $empty -Force).Count | Should -Be 0 -Because 'the bundle writes no file'
    }

    It 'with -RunOut fills tag, URL and bundle SHA-256 into an ASCII run.ps1' {
        $dir = Join-Path $TestDrive 'runout'
        New-Item -ItemType Directory -Path $dir | Out-Null
        $out = Join-Path $dir 'fpstune.ps1'
        $runOut = Join-Path $dir 'run'
        $r = Invoke-FpsBuild -Out $out -Extra @('-RunOut', $runOut, '-Tag', $script:testTag, '-BundleUrl', $script:testUrl)
        $r.ExitCode | Should -Be 0 -Because ($r.Output -join "`n")
        $bytes = [IO.File]::ReadAllBytes($runOut)
        @($bytes | Where-Object { $_ -gt 0x7F }).Count | Should -Be 0
        $text = [Text.Encoding]::ASCII.GetString($bytes)
        $text.Contains('__FPS_') | Should -BeFalse
        $text.Contains($script:testTag) | Should -BeTrue
        $text.Contains($script:testUrl) | Should -BeTrue
        $text.Contains((Get-FileHash -LiteralPath $out -Algorithm SHA256).Hash) | Should -BeTrue
    }
}

Describe 'tools/build.ps1 -LazyModule (a module kept apart from the rest)' {
    BeforeAll {
        # A committed runtime copy with two extra modules: one that loads, one that cannot.
        $script:lazyCopy = New-RuntimeCopy 'lazy'
        $script:lazyRepo = Split-Path -Parent $script:lazyCopy
        $script:lazyBuild = Join-Path $script:lazyCopy 'tools/build.ps1'
        $script:dummyPath = Join-Path $script:lazyCopy 'Dummy.ps1'
        $script:brokenPath = Join-Path $script:lazyCopy 'Broken.ps1'
        [IO.File]::WriteAllText($script:dummyPath, "function Get-FpsDummy { 'DUMMY-MARKER' }`n", $script:utf8)
        [IO.File]::WriteAllText($script:brokenPath, "throw 'BROKEN-MARKER: this module was blocked'`n", $script:utf8)
        Invoke-Git $script:lazyRepo @('add', '-A')
        Invoke-Git $script:lazyRepo @('commit', '-q', '-m', 'lazy modules')
        $script:lazyBundle = Join-Path $TestDrive 'lazy-bundle.ps1'
        $script:lazyResult = Invoke-FpsBuildAt $script:tweaksRoot $script:lazyBundle -Build $script:lazyBuild -Extra @('-LazyModule', "$script:dummyPath,$script:brokenPath")
    }
    AfterAll {
        Get-Module 'FpsLazy*' | Remove-Module -Force
    }

    It 'builds, and keeps the module text out of the script the engine compiles first' {
        $script:lazyResult.ExitCode | Should -Be 0 -Because ($script:lazyResult.Output -join "`n")
        $text = [IO.File]::ReadAllText($script:lazyBundle, $script:utf8Strict)
        $text.Contains('DUMMY-MARKER') | Should -BeFalse
        $text.Contains('BROKEN-MARKER') | Should -BeFalse
        $errors = $null
        [void][Management.Automation.Language.Parser]::ParseInput($text, [ref]$null, [ref]$errors)
        @($errors).Count | Should -Be 0
    }

    It 'loads a lazy module only when asked, and a module that cannot load stops nothing else' {
        $r = & {
            . $script:lazyBundle -NoMain
            [pscustomobject]@{
                Before  = [bool](Get-Command Get-FpsDummy -ErrorAction SilentlyContinue)
                Broken  = Import-FpsLazyModule -Name Broken
                Dummy   = Import-FpsLazyModule -Name Dummy
                Again   = Import-FpsLazyModule -Name Dummy
                Value   = Get-FpsDummy
                Missing = Import-FpsLazyModule -Name NoSuchModule
                Rest    = (Get-FpsStrings -Language en).applyCancelled
                Rows    = @(Get-FpsCatalogue).Count
            }
        }
        $r.Before | Should -BeFalse -Because 'nothing is compiled until a row asks'
        $r.Broken | Should -BeFalse
        $r.Dummy | Should -BeTrue
        $r.Again | Should -BeTrue
        $r.Value | Should -BeExactly 'DUMMY-MARKER'
        $r.Missing | Should -BeFalse
        $r.Rest | Should -Not -BeNullOrEmpty
        $r.Rows | Should -Be 1
    }

    It 'is deterministic and does not change a bundle built without it' {
        $again = Join-Path $TestDrive 'lazy-bundle-2.ps1'
        (Invoke-FpsBuildAt $script:tweaksRoot $again -Build $script:lazyBuild -Extra @('-LazyModule', "$script:brokenPath,$script:dummyPath")).ExitCode | Should -Be 0
        (Get-FileHash -LiteralPath $again -Algorithm SHA256).Hash | Should -BeExactly (Get-FileHash -LiteralPath $script:lazyBundle -Algorithm SHA256).Hash
        $plain = Join-Path $TestDrive 'lazy-none.ps1'
        (Invoke-FpsBuildAt $script:tweaksRoot $plain -Build $script:lazyBuild).ExitCode | Should -Be 0
        [IO.File]::ReadAllText($plain, $script:utf8Strict).Contains("FpsLazyText['") | Should -BeFalse -Because 'no module is embedded unless asked for'
    }

    It 'refuses a lazy module that is <Case>' -ForEach @(
        @{ Case = 'not committed'; Name = 'Fresh.ps1' },
        @{ Case = 'named unsafely'; Name = "x'y.ps1" }
    ) {
        $path = Join-Path $script:lazyCopy $Name
        [IO.File]::WriteAllText($path, "function Get-FpsFresh { 1 }`n", $script:utf8)
        try {
            $out = Join-Path $TestDrive ('lazy-refused-' + [guid]::NewGuid().ToString('N') + '.ps1')
            $r = Invoke-FpsBuildAt $script:tweaksRoot $out -Build $script:lazyBuild -Extra @('-LazyModule', $path)
            $r.ExitCode | Should -Not -Be 0 -Because ($r.Output -join "`n")
            Test-Path -LiteralPath $out | Should -BeFalse
        }
        finally { Remove-Item -LiteralPath $path -Force }
    }
}

Describe 'tools/build.ps1 -Doctor (the doctor as one lazy module)' {
    BeforeAll {
        $script:doctorCopy = New-RuntimeCopy 'doctor'
        $script:doctorBuild = Join-Path $script:doctorCopy 'tools/build.ps1'
        $script:doctorBundle = Join-Path $TestDrive 'doctor-bundle.ps1'
        $script:doctorResult = Invoke-FpsBuildAt $script:tweaksRoot $script:doctorBundle -Build $script:doctorBuild -Extra @('-Doctor')
        # The files share module state, so this order is part of the contract.
        $script:doctorOrder = 'Sampler', 'Throttle', 'Gpu', 'Network', 'Process', 'Health', 'PresentMon', 'Findings', 'Repair'
    }
    AfterAll {
        Get-Module 'FpsLazy*' | Remove-Module -Force
    }

    It 'embeds every doctor file once, as data, in the fixed order' {
        $script:doctorResult.ExitCode | Should -Be 0 -Because ($script:doctorResult.Output -join "`n")
        $text = [IO.File]::ReadAllText($script:doctorBundle, $script:utf8Strict)
        $text.Contains('function Invoke-FpsDoctorSampling') | Should -BeFalse -Because 'the doctor is compiled only when it is started'
        $found = [regex]::Matches($text, "(?m)^\`$script:FpsLazyText\['Doctor'\] = '([A-Za-z0-9+/=]+)'`$")
        $found.Count | Should -Be 1
        $module = $script:utf8Strict.GetString([Convert]::FromBase64String($found[0].Groups[1].Value))
        $expected = ''
        foreach ($name in $script:doctorOrder) {
            $file = [IO.File]::ReadAllText((Join-Path $script:doctorCopy "doctor/$name.ps1"), $script:utf8Strict).Replace("`r`n", "`n").TrimEnd("`n") + "`n"
            $expected += "# ---- doctor/$name ----`n" + $file
        }
        $module.StartsWith($expected, [StringComparison]::Ordinal) | Should -BeTrue -Because 'the module is the files in this order, each under its own heading'
    }

    It 'loads as one module whose files share their state' {
        $r = & {
            . $script:doctorBundle -NoMain
            $before = [bool](Get-Command Invoke-FpsDoctorSampling -ErrorAction SilentlyContinue)
            $loaded = Import-FpsLazyModule -Name Doctor
            # Gpu.ps1 reads the game floor that Sampler.ps1 sets, and builds its answer with Sampler's shapes.
            $sample = [pscustomobject]@{ Ok = $true; Reason = ''; Engines = @{ '3D' = 90.0 }; Utilization3D = 90.0; AdapterDedicatedBytes = $null; GameDedicatedBytes = $null; TemperatureC = 70; MarginC = $null; ThrottleBits = 0; CardUtilization = 95; VramTotalBytes = $null; NvidiaReason = '' }
            [pscustomobject]@{
                Before  = $before
                Loaded  = $loaded
                Gpu     = (Get-FpsDoctorGpuVerdict -Samples @($sample) -Context $null).Verdict
                Frames  = [bool](Get-Command Invoke-FpsDoctorPresentMon -ErrorAction SilentlyContinue)
                Classes = @(Get-Command Test-FpsDoctorCimClasses -ErrorAction SilentlyContinue).Count
                # The screen is not part of the lazy module: it needs the bundle's strings.
                Screen  = $before -eq $false -and [bool](Get-Command Format-FpsDoctorReport -ErrorAction SilentlyContinue)
                Lines   = @(Format-FpsClosingMenu -Doctor -Language tr).Count
            }
        }
        $r.Before | Should -BeFalse
        $r.Loaded | Should -BeTrue
        $r.Gpu | Should -BeExactly 'none'
        $r.Frames | Should -BeTrue
        $r.Classes | Should -Be 1
        $r.Screen | Should -BeTrue -Because 'doctor/Report is an ordinary module of the bundle'
        $r.Lines | Should -BeGreaterThan 1
    }

    It 'runs the doctor flow of the bundle across the module boundary, and shows no screen without a game' {
        $r = & {
            . $script:doctorBundle -NoMain
            $screen = New-Object 'Collections.Generic.List[string]'
            $asked = New-Object 'Collections.Generic.List[string]'
            function Write-FpsLine { param([string[]]$Lines) foreach ($l in @($Lines)) { $screen.Add([string]$l) } }
            function Read-Host { param($Prompt) $asked.Add([string]$Prompt); '' }
            function Wait-FpsDoctor { param([int]$Seconds) }
            function Get-FpsLanguage { 'en' }
            # Nothing here reads this machine: what Main reads before the run
            # is replaced in this scope, and the game finder inside the module.
            # A real game finder once took a running process for a game and
            # the test measured it for a minute.
            function Read-FpsDoctorCpuContext { }
            function Read-FpsDoctorGpuContext { }
            function Read-FpsDoctorPcieContext { }
            function Read-FpsDoctorNetworkTargets { }
            $offered = Test-FpsDoctorOffered
            $null = Test-FpsDoctorLoaded
            . (Get-Command Invoke-FpsDoctorSampling -CommandType Function).Module { function Read-FpsDoctorGame { New-FpsDoctorUnmeasured 'no-game' } }
            Invoke-FpsDoctor -NoFix
            [pscustomobject]@{ Offered = $offered; Screen = ($screen -join ' '); Asked = $asked.Count; Strings = Get-FpsStrings -Language en }
        }
        $r.Offered | Should -BeTrue
        $r.Asked | Should -Be 1 -Because 'the frame tool is asked for before the run'
        $r.Screen | Should -Match 'No running game was found'
        $r.Screen | Should -Match ([regex]::Escape('Measuring starts in 10 seconds'))
        $r.Screen | Should -Not -Match ([regex]::Escape($r.Strings.'doctor.heading'))
    }

    It 'gives one hash when built twice, and no doctor without the switch' {
        $again = Join-Path $TestDrive 'doctor-bundle-2.ps1'
        (Invoke-FpsBuildAt $script:tweaksRoot $again -Build $script:doctorBuild -Extra @('-Doctor')).ExitCode | Should -Be 0
        (Get-FileHash -LiteralPath $again -Algorithm SHA256).Hash | Should -BeExactly (Get-FileHash -LiteralPath $script:doctorBundle -Algorithm SHA256).Hash
        $plain = Join-Path $TestDrive 'doctor-none.ps1'
        (Invoke-FpsBuildAt $script:tweaksRoot $plain -Build $script:doctorBuild).ExitCode | Should -Be 0
        [IO.File]::ReadAllText($plain, $script:utf8Strict).Contains("FpsLazyText['Doctor']") | Should -BeFalse
    }

    It 'refuses a doctor file with uncommitted changes' {
        $path = Join-Path $script:doctorCopy 'doctor/Health.ps1'
        $kept = [IO.File]::ReadAllBytes($path)
        [IO.File]::AppendAllText($path, "# changed`n", $script:utf8)
        try {
            $out = Join-Path $TestDrive 'doctor-refused.ps1'
            $r = Invoke-FpsBuildAt $script:tweaksRoot $out -Build $script:doctorBuild -Extra @('-Doctor')
            $r.ExitCode | Should -Not -Be 0 -Because ($r.Output -join "`n")
            Test-Path -LiteralPath $out | Should -BeFalse
        }
        finally { [IO.File]::WriteAllBytes($path, $kept) }
    }
}

Describe 'tools/build.ps1 security (U7b)' {
    BeforeAll {
        function script:New-TweakRoot([string]$Name, [string[]]$Relative) {
            $root = Join-Path (Join-Path $TestDrive $Name) 'tweaks'
            foreach ($rel in $Relative) {
                $file = Join-Path $root $rel
                New-Item -ItemType Directory -Path (Split-Path -Parent $file) -Force | Out-Null
                [IO.File]::WriteAllText($file, "{}`n", $script:utf8)
            }
            $root
        }
        function script:New-CommittedRoot([string]$Name, [string[]]$Relative) {
            $root = New-TweakRoot $Name $Relative
            $repo = Split-Path -Parent $root
            Invoke-Git $repo @('init', '-q')
            Invoke-Git $repo @('add', '-A')
            Invoke-Git $repo @('commit', '-q', '-m', 'fixture')
            $root
        }
    }

    It 'B1: refuses a tweak file whose name would inject code into the bundle and names the file' {
        $evil = "x'+`$(Write-Host PWNED-FROM-FILENAME)+'.json"
        $root = New-TweakRoot 'b1' @('net/ok.json', "net/$evil")
        $out = Join-Path $TestDrive 'b1-bundle.ps1'
        $r = Invoke-FpsBuildAt $root $out
        $r.ExitCode | Should -Not -Be 0 -Because ($r.Output -join "`n")
        ($r.Output -join "`n").Contains('PWNED-FROM-FILENAME') | Should -BeTrue -Because 'the message names the file'
        Test-Path -LiteralPath $out | Should -BeFalse -Because 'no bundle is written when a row is refused'
    }

    It 'B1: refuses ids that are not lower case letters, digits and underscore (<_>)' -ForEach @('Upper', 'with-dash', 'sp ace', 'dot.name') {
        $root = New-TweakRoot ('id-' + [guid]::NewGuid().ToString('N')) @("net/$_.json")
        $r = Invoke-FpsBuildAt $root (Join-Path $TestDrive ('id-' + [guid]::NewGuid().ToString('N') + '.ps1'))
        $r.ExitCode | Should -Not -Be 0 -Because ($r.Output -join "`n")
        ($r.Output -join "`n").Contains($_) | Should -BeTrue -Because 'the message names the file'
    }

    It 'B1: refuses a category folder that would inject code' {
        $root = New-TweakRoot 'b1cat' @('Net-Evil/ok.json')
        $r = Invoke-FpsBuildAt $root (Join-Path $TestDrive 'b1cat.ps1')
        $r.ExitCode | Should -Not -Be 0 -Because ($r.Output -join "`n")
        ($r.Output -join "`n").Contains('Net-Evil') | Should -BeTrue
    }

    It 'N3: -Tag and -BundleUrl with a trailing newline are refused' -ForEach @(
        @{ Tag = "v1.0`n"; Url = 'https://example.invalid/v1.0/b.ps1' },
        @{ Tag = 'v1.0'; Url = "https://example.invalid/v1.0/b.ps1`n" }
    ) {
        $dir = Join-Path $TestDrive ('n3-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $dir | Out-Null
        $r = Invoke-FpsBuild -Out (Join-Path $dir 'b.ps1') -Extra @('-RunOut', (Join-Path $dir 'run.ps1'), '-Tag', $Tag, '-BundleUrl', $Url)
        $r.ExitCode | Should -Not -Be 0 -Because ($r.Output -join "`n")
        Test-Path -LiteralPath (Join-Path $dir 'run.ps1') | Should -BeFalse
    }

    It 'R2r: refuses a -BundleUrl that <Why>, writing nothing' -ForEach @(
        @{ Why = 'names no tag'; Url = 'https://example.invalid/releases/download/fpstune.ps1' }
        @{ Why = 'names another tag'; Url = 'https://example.invalid/releases/download/v1.0.1/fpstune.ps1' }
        @{ Why = 'holds the tag only inside a longer segment'; Url = 'https://example.invalid/releases/download/v1.0.0-rc1/fpstune.ps1' }
        @{ Why = 'holds the tag only inside the file name'; Url = 'https://example.invalid/releases/download/fpstune-v1.0.0.ps1' }
        @{ Why = 'holds the tag in another letter case'; Url = 'https://example.invalid/releases/download/V1.0.0/fpstune.ps1' }
        @{ Why = 'holds the tag only in its query'; Url = 'https://example.invalid/releases/download/fpstune.ps1?tag=/v1.0.0/' }
    ) {
        $dir = Join-Path $TestDrive ('r2r-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $dir | Out-Null
        $r = Invoke-FpsBuild -Out (Join-Path $dir 'b.ps1') -Extra @('-RunOut', (Join-Path $dir 'run.ps1'), '-Tag', 'v1.0.0', '-BundleUrl', $Url)
        $r.ExitCode | Should -Not -Be 0 -Because ($r.Output -join "`n")
        ($r.Output -join "`n") | Should -Match 'v1\.0\.0'
        ($r.Output -join "`n") | Should -Match '-BundleUrl'
        @(Get-ChildItem -LiteralPath $dir -Force).Count | Should -Be 0 -Because 'neither the bundle nor run.ps1 is written'
    }

    It 'R2r: the same check holds without -RunOut' {
        $dir = Join-Path $TestDrive ('r2r-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $dir | Out-Null
        $r = Invoke-FpsBuild -Out (Join-Path $dir 'b.ps1') -Extra @('-Tag', 'v1.0.0', '-BundleUrl', 'https://example.invalid/releases/download/v1.0.1/fpstune.ps1')
        $r.ExitCode | Should -Not -Be 0 -Because ($r.Output -join "`n")
        @(Get-ChildItem -LiteralPath $dir -Force).Count | Should -Be 0
    }

    It 'R2r: builds when the tag is a path segment of -BundleUrl' {
        $dir = Join-Path $TestDrive ('r2r-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $dir | Out-Null
        $url = 'https://example.invalid/releases/download/v1.0.0/fpstune.ps1'
        $r = Invoke-FpsBuild -Out (Join-Path $dir 'b.ps1') -Extra @('-RunOut', (Join-Path $dir 'run.ps1'), '-Tag', 'v1.0.0', '-BundleUrl', $url)
        $r.ExitCode | Should -Be 0 -Because ($r.Output -join "`n")
        [IO.File]::ReadAllText((Join-Path $dir 'run.ps1')).Contains("'$url'") | Should -BeTrue
    }

    It 'N4: builds a committed clean tweak tree' {
        $root = New-CommittedRoot 'n4ok' @('net/a.json', 'net/b.json')
        $r = Invoke-FpsBuildAt $root (Join-Path $TestDrive 'n4ok.ps1')
        $r.ExitCode | Should -Be 0 -Because ($r.Output -join "`n")
    }

    It 'N4: an untracked tweak file fails the build and the message names it' {
        $root = New-CommittedRoot 'n4un' @('net/a.json')
        [IO.File]::WriteAllText((Join-Path $root 'net/untracked_row.json'), "{}`n", $script:utf8)
        $out = Join-Path $TestDrive 'n4un.ps1'
        $r = Invoke-FpsBuildAt $root $out
        $r.ExitCode | Should -Not -Be 0 -Because ($r.Output -join "`n")
        ($r.Output -join "`n").Contains('untracked_row.json') | Should -BeTrue
        Test-Path -LiteralPath $out | Should -BeFalse
    }

    It 'N4: a modified tweak file fails the build and the message names it' {
        $root = New-CommittedRoot 'n4mod' @('net/a.json', 'net/changed_row.json')
        [IO.File]::WriteAllText((Join-Path $root 'net/changed_row.json'), "{ }`n", $script:utf8)
        $r = Invoke-FpsBuildAt $root (Join-Path $TestDrive 'n4mod.ps1')
        $r.ExitCode | Should -Not -Be 0 -Because ($r.Output -join "`n")
        ($r.Output -join "`n").Contains('changed_row.json') | Should -BeTrue
    }

    It 'N4: a staged but uncommitted tweak file fails the build and the message names it' {
        $root = New-CommittedRoot 'n4st' @('net/a.json')
        [IO.File]::WriteAllText((Join-Path $root 'net/staged_row.json'), "{}`n", $script:utf8)
        Invoke-Git (Split-Path -Parent $root) @('add', '-A')
        $r = Invoke-FpsBuildAt $root (Join-Path $TestDrive 'n4st.ps1')
        $r.ExitCode | Should -Not -Be 0 -Because ($r.Output -join "`n")
        ($r.Output -join "`n").Contains('staged_row.json') | Should -BeTrue
    }

    It 'N4: a tweak file ignored by git fails the build and the message names it' {
        $root = New-CommittedRoot 'n4ig' @('net/a.json')
        $repo = Split-Path -Parent $root
        [IO.File]::WriteAllText((Join-Path $repo '.gitignore'), "ignored_row.json`n", $script:utf8)
        [IO.File]::WriteAllText((Join-Path $root 'net/ignored_row.json'), "{}`n", $script:utf8)
        Invoke-Git $repo @('add', '-A')
        Invoke-Git $repo @('commit', '-q', '-m', 'ignore')
        $r = Invoke-FpsBuildAt $root (Join-Path $TestDrive 'n4ig.ps1')
        $r.ExitCode | Should -Not -Be 0 -Because ($r.Output -join "`n")
        ($r.Output -join "`n").Contains('ignored_row.json') | Should -BeTrue
    }

    It 'N4: a tweak root outside any git work tree fails the build' {
        $root = New-TweakRoot 'n4nogit' @('net/a.json')
        $r = Invoke-FpsBuildAt $root (Join-Path $TestDrive 'n4nogit.ps1')
        $r.ExitCode | Should -Not -Be 0 -Because ($r.Output -join "`n")
    }
}

Describe 'run.ps1 bootstrap' {
    BeforeEach {
        Mock Invoke-RestMethod { throw 'network is mocked' }
        Mock Get-FpsHostFacts { New-HostFacts }
        $sid = $script:testSid
        Mock Get-FpsUserSid ({ $sid }.GetNewClosure())
        $system = $script:testSystem
        Mock Get-FpsSystemDirectory ({ $system }.GetNewClosure())
        Mock Invoke-WebRequest { throw 'network is mocked' }
        $script:savedProtocol = [Net.ServicePointManager]::SecurityProtocol
    }
    AfterEach {
        [Net.ServicePointManager]::SecurityProtocol = $script:savedProtocol
    }

    It 'contains only ASCII bytes' {
        if (-not (Test-Path -LiteralPath $script:runPath)) { throw "runtime/run.ps1 not found: $script:runPath" }
        $bytes = [IO.File]::ReadAllBytes($script:runPath)
        $bytes.Length | Should -BeGreaterThan 0
        @($bytes | Where-Object { $_ -gt 0x7F }).Count | Should -Be 0
    }

    It 'is a template with the three placeholders, parses and writes no file' {
        $text = Get-RunTemplate
        foreach ($p in '__FPS_RELEASE_TAG__', '__FPS_BUNDLE_URL__', '__FPS_BUNDLE_SHA256__') {
            $text.Contains($p) | Should -BeTrue -Because "$p is filled by tools/build.ps1"
        }
        $errors = $null
        $ast = [Management.Automation.Language.Parser]::ParseInput($text, [ref]$null, [ref]$errors)
        @($errors).Count | Should -Be 0
        $funcs = @($ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Name })
        $funcs -ccontains 'Test-FpsElevated' | Should -BeTrue
        $funcs -ccontains 'Get-FpsBundleBytes' | Should -BeTrue
        $writers = 'Out-File', 'Set-Content', 'Add-Content', 'New-Item', 'Export-Csv', 'Export-Clixml', 'Copy-Item', 'Move-Item', 'Tee-Object', 'Start-BitsTransfer'
        $commands = @($ast.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] }, $true) | ForEach-Object { $_.GetCommandName() } | Where-Object { $_ })
        @($commands | Where-Object { $writers -contains $_ }) | Should -BeNullOrEmpty
        $members = @($ast.FindAll({ param($n) $n -is [Management.Automation.Language.MemberExpressionAst] }, $true) | ForEach-Object { $_.Member.Extent.Text })
        @($members | Where-Object { @('DownloadFile', 'WriteAllBytes', 'WriteAllText', 'WriteAllLines', 'AppendAllText') -contains $_ }) | Should -BeNullOrEmpty
        @($ast.FindAll({ param($n) $n -is [Management.Automation.Language.FileRedirectionAst] }, $true)) | Should -BeNullOrEmpty
    }

    It 'when not elevated re-launches itself elevated with the one-liner and does nothing else' {
        Mock Test-FpsElevated { $false }
        Mock Start-Process { }
        Mock Get-FpsBundleBytes { throw 'must not download before elevation' }
        $run = New-FilledRun ('0' * 64)
        $r = Invoke-FilledRun $run
        Should -Invoke Start-Process -Times 1 -Exactly -ParameterFilter {
            $Verb -ceq 'RunAs' -and $FilePath -cmatch '(?i)powershell' -and ((@($ArgumentList) -join ' ') -cmatch '\|\s*iex')
        }
        Should -Invoke Get-FpsBundleBytes -Times 0 -Exactly
        Should -Invoke Invoke-RestMethod -Times 0 -Exactly
        Should -Invoke Invoke-WebRequest -Times 0 -Exactly
        @(Get-ChildItem -LiteralPath $r.Cwd -Force).Count | Should -Be 0
    }

    It 'starts powershell.exe by its full path under the system directory, never by a bare name (U5r)' {
        Mock Test-FpsElevated { $false }
        Mock Start-Process { }
        $null = Invoke-FilledRun (New-FilledRun ('0' * 64))
        Should -Invoke Start-Process -Times 1 -Exactly -ParameterFilter {
            $FilePath -ceq ($script:testSystem + '\WindowsPowerShell\v1.0\powershell.exe')
        }
    }

    It 'starts nothing when the system directory cannot be read (<Name>)' -ForEach @(
        @{ Name = 'empty'; Answer = '' }, @{ Name = 'nothing'; Answer = $null }
    ) {
        $system = $Answer
        Mock Get-FpsSystemDirectory ({ $system }.GetNewClosure())
        Mock Test-FpsElevated { $false }
        Mock Start-Process { }
        Mock Get-FpsBundleBytes { throw 'must not download before elevation' }
        $r = Invoke-FilledRun (New-FilledRun ('0' * 64))
        Should -Invoke Start-Process -Times 0 -Exactly
        Should -Invoke Get-FpsBundleBytes -Times 0 -Exactly
        $r.ExitCode | Should -Not -Be 0
    }

    It 'reads the system directory from Windows, not from the environment or the search path' {
        $text = Get-RunFunctionText 'Get-FpsSystemDirectory'
        $text | Should -Match ([regex]::Escape('[Environment]::SystemDirectory'))
        $text | Should -Not -Match '\$env:'
    }

    It 'the re-launch runs this same release: its address is the run.ps1 asset of the pinned tag' {
        Mock Test-FpsElevated { $false }
        Mock Start-Process { }
        $run = New-FilledRun ('0' * 64)
        $expected = "https://github.com/sungurerdim/fpstune/releases/download/$script:testTag/run.ps1"
        $url = & { . $run *> $null; $FpsRunUrl }
        $url | Should -BeExactly $expected
        Should -Invoke Start-Process -Times 1 -Exactly -ParameterFilter {
            ([string]@($ArgumentList)[-1]).EndsWith("irm $expected | iex", [StringComparison]::Ordinal)
        }
    }

    It 'hands the SID of the user who started it to the elevated process, ahead of the one-liner' {
        Mock Test-FpsElevated { $false }
        Mock Start-Process { }
        $null = Invoke-FilledRun (New-FilledRun ('0' * 64))
        Should -Invoke Start-Process -Times 1 -Exactly -ParameterFilter {
            $command = [string]@($ArgumentList)[-1]
            $command.StartsWith("`$env:FPSTUNE_USER_SID = '$script:testSid'; irm https://", [StringComparison]::Ordinal)
        }
    }

    It 'never writes a value that is not a SID into the elevated command (<_>)' -ForEach @("S-1-5'; Write-Host PWNED; '", '', 'S-1-5-21 1001', 'Administrator') {
        $bad = $_
        Mock Test-FpsElevated { $false }
        Mock Start-Process { }
        Mock Get-FpsUserSid ({ $bad }.GetNewClosure())
        $null = Invoke-FilledRun (New-FilledRun ('0' * 64))
        Should -Invoke Start-Process -Times 1 -Exactly -ParameterFilter {
            $command = [string]@($ArgumentList)[-1]
            $command.StartsWith('irm https://', [StringComparison]::Ordinal) -and -not $command.Contains('PWNED')
        }
    }

    It 'refuses tampered bytes: names SHA-256, exits non-zero, runs nothing' {
        $marker = Join-Path $TestDrive ('marker-' + [guid]::NewGuid().ToString('N') + '.txt')
        $good = "Set-Content -LiteralPath '$marker' -Value 'ran'`n"
        $bad = "Set-Content -LiteralPath '$marker' -Value 'tampered'`n"
        $served = $script:utf8.GetBytes($bad)
        Mock Test-FpsElevated { $true }
        Mock Start-Process { }
        Mock Get-FpsBundleBytes ({ , [byte[]]$served }.GetNewClosure())
        $run = New-FilledRun (Get-Sha256Hex $script:utf8.GetBytes($good))
        $r = Invoke-FilledRun $run
        Should -Invoke Get-FpsBundleBytes -Times 1 -Exactly -ParameterFilter { $Url -ceq $script:testUrl }
        Test-Path -LiteralPath $marker | Should -BeFalse -Because 'nothing runs on a hash mismatch'
        $r.ExitCode | Should -Not -Be 0
        ($r.Output -join "`n") -cmatch 'SHA-256' | Should -BeTrue -Because 'the refusal says why'
        Should -Invoke Start-Process -Times 0 -Exactly
    }

    It 'runs matching bytes as a scriptblock after enabling TLS 1.2 and writes no file' {
        $marker = Join-Path $TestDrive ('marker-' + [guid]::NewGuid().ToString('N') + '.txt')
        $payload = "Set-Content -LiteralPath '$marker' -Value 'ran'`n"
        $served = $script:utf8.GetBytes($payload)
        Mock Test-FpsElevated { $true }
        Mock Get-FpsBundleBytes ({ , [byte[]]$served }.GetNewClosure())
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls11
        $tempBefore = @(Get-ChildItem -LiteralPath $env:TEMP -File -Filter '*.ps1' -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
        $run = New-FilledRun (Get-Sha256Hex $served)
        $r = Invoke-FilledRun $run
        $tls12 = [Net.SecurityProtocolType]::Tls12
        ([Net.ServicePointManager]::SecurityProtocol -band $tls12) | Should -Be $tls12
        Test-Path -LiteralPath $marker | Should -BeTrue -Because ($r.Output -join "`n")
        @(Get-ChildItem -LiteralPath $r.Cwd -Force).Count | Should -Be 0
        $tempAfter = @(Get-ChildItem -LiteralPath $env:TEMP -File -Filter '*.ps1' -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
        @($tempAfter | Where-Object { $tempBefore -notcontains $_ }) | Should -BeNullOrEmpty
    }

    It 'decodes the bundle as UTF-8 so Turkish text survives download and decode' {
        $global:FpsTestTurkish = $null
        $payload = "`$global:FpsTestTurkish = '" + $script:turkish + "'`n"
        $served = $script:utf8.GetBytes($payload)
        Mock Test-FpsElevated { $true }
        Mock Get-FpsBundleBytes ({ , [byte[]]$served }.GetNewClosure())
        $run = New-FilledRun (Get-Sha256Hex $served)
        try {
            $r = Invoke-FilledRun $run
            $global:FpsTestTurkish | Should -BeExactly $script:turkish -Because ($r.Output -join "`n")
        }
        finally { Remove-Variable -Name FpsTestTurkish -Scope Global -ErrorAction SilentlyContinue }
    }

    Context 'no silent step and no bare error (#130 U5)' {
        BeforeAll {
            . ([scriptblock]::Create((Get-RunFunctionText 'Get-FpsRunText')))
            $script:runTurkishRe = '[' + (-join (@(0x00E7, 0x011F, 0x0131, 0x0130, 0x00F6, 0x015F, 0x00FC) | ForEach-Object { [char]$_ })) + ']'
        }

        It 'starts the elevated window so that it stays open, and says in the first one where the run continues (<Name>)' -ForEach @(
            @{ Name = 'en'; Turkish = $false }, @{ Name = 'tr'; Turkish = $true }
        ) {
            $facts = New-HostFacts @{ Turkish = $Turkish }
            Mock Get-FpsHostFacts ({ $facts }.GetNewClosure())
            Mock Test-FpsElevated { $false }
            Mock Start-Process { }
            $r = Invoke-FilledRun (New-FilledRun ('0' * 64))
            Should -Invoke Start-Process -Times 1 -Exactly -ParameterFilter { @($ArgumentList) -ccontains '-NoExit' }
            ($r.Output -join "`n").Contains((Get-FpsRunText -Key 'new-window' -Turkish $Turkish)) | Should -BeTrue -Because ($r.Output -join "`n")
            $r.ExitCode | Should -Be 0
        }

        It 'says so in one sentence when the administrator prompt is declined, and does not throw' {
            Mock Test-FpsElevated { $false }
            Mock Start-Process { throw 'The operation was canceled by the user.' }
            $r = Invoke-FilledRun (New-FilledRun ('0' * 64))
            ($r.Output -join "`n").Contains((Get-FpsRunText -Key 'elevation-declined' -Turkish $false)) | Should -BeTrue -Because ($r.Output -join "`n")
            $r.ExitCode | Should -Not -Be 0
        }

        It 'names the release tag before the download starts' {
            $served = $script:utf8.GetBytes("'ran'`n")
            Mock Test-FpsElevated { $true }
            Mock Get-FpsBundleBytes ({ , [byte[]]$served }.GetNewClosure())
            $r = Invoke-FilledRun (New-FilledRun (Get-Sha256Hex $served))
            $r.Output[0] | Should -BeExactly (Get-FpsRunText -Key 'downloading' -Turkish $false -Value $script:testTag)
            $r.Output[0].Contains($script:testTag) | Should -BeTrue
        }

        It 'a failed download ends with a sentence that names the tag, then the reason; nothing is run' {
            Mock Test-FpsElevated { $true }
            Mock Get-FpsBundleBytes { throw 'The remote name could not be resolved' }
            $r = $null
            { $r = Invoke-FilledRun (New-FilledRun ('0' * 64)) } | Should -Not -Throw
            $r = Invoke-FilledRun (New-FilledRun ('0' * 64))
            $text = $r.Output -join "`n"
            $text.Contains((Get-FpsRunText -Key 'download-failed' -Turkish $false -Value $script:testTag)) | Should -BeTrue -Because $text
            $text.Contains((Get-FpsRunText -Key 'reason' -Turkish $false -Value 'The remote name could not be resolved')) | Should -BeTrue -Because $text
            $r.ExitCode | Should -Not -Be 0
        }

        It 'an error inside the bundle ends with a sentence that names the tag, then the reason' {
            $served = $script:utf8.GetBytes("throw 'the bundle broke here'`n")
            Mock Test-FpsElevated { $true }
            Mock Get-FpsBundleBytes ({ , [byte[]]$served }.GetNewClosure())
            $run = New-FilledRun (Get-Sha256Hex $served)
            { $null = Invoke-FilledRun $run } | Should -Not -Throw
            $r = Invoke-FilledRun $run
            $text = $r.Output -join "`n"
            $text.Contains((Get-FpsRunText -Key 'run-failed' -Turkish $false -Value $script:testTag)) | Should -BeTrue -Because $text
            $text.Contains((Get-FpsRunText -Key 'reason' -Turkish $false -Value 'the bundle broke here')) | Should -BeTrue -Because $text
            $r.ExitCode | Should -Not -Be 0
        }

        It 'has every sentence in English and in Turkish, with the value in it (<_>)' -ForEach @('new-window', 'elevation-declined', 'downloading', 'download-failed', 'hash-mismatch', 'run-failed', 'reason') {
            $en = Get-FpsRunText -Key $_ -Turkish $false -Value 'VALUE-1'
            $tr = Get-FpsRunText -Key $_ -Turkish $true -Value 'VALUE-1'
            $en | Should -Not -BeNullOrEmpty
            $tr | Should -Not -BeNullOrEmpty
            $tr | Should -Not -BeExactly $en
            $en | Should -Not -MatchExactly $script:runTurkishRe
            if ($_ -cne 'downloading' -and $_ -cne 'reason') { $tr | Should -MatchExactly $script:runTurkishRe }
            if ('new-window', 'elevation-declined' -cnotcontains $_) {
                $en.Contains('VALUE-1') | Should -BeTrue
                $tr.Contains('VALUE-1') | Should -BeTrue
            }
        }
    }

    It 'N1: sends no default Windows credentials to a proxy' {
        $text = Get-RunTemplate
        $text -cmatch 'DefaultCredentials|DefaultNetworkCredentials' | Should -BeFalse
        $text -cmatch '(?i)\.Proxy\b' | Should -BeFalse -Because 'the session-global proxy object is left alone'
    }

    It 'N2: has no exit statement, so a refusal cannot close the host that ran it through iex' {
        $ast = [Management.Automation.Language.Parser]::ParseInput((Get-RunTemplate), [ref]$null, [ref]$null)
        @($ast.FindAll({ param($n) $n -is [Management.Automation.Language.ExitStatementAst] }, $true)) | Should -BeNullOrEmpty
    }

    It 'N2: under iex a tamper refusal leaves the host alive with a non-zero result and the message' {
        $served = $script:utf8.GetBytes("'tampered'`n")
        $run = New-FilledRun (Get-Sha256Hex $script:utf8.GetBytes("'good'`n"))
        $child = @'
function Facts-Stub { @{ LanguageMode = 'FullLanguage'; Edition = 'Desktop'; Major = 5; Minor = 1; Is64Bit = $true; Build = 22631; Turkish = $false } }
Set-Alias -Name Get-FpsHostFacts -Value Facts-Stub
function Test-Stub { $true }
function Bytes-Stub { , [byte[]][Convert]::FromBase64String($env:FPSTUNE_TEST_BYTES) }
Set-Alias -Name Test-FpsElevated -Value Test-Stub
Set-Alias -Name Get-FpsBundleBytes -Value Bytes-Stub
$global:LASTEXITCODE = 0
$captured = @(Invoke-Expression ([IO.File]::ReadAllText($env:FPSTUNE_TEST_RUN)) *>&1)
$captured | ForEach-Object { 'CAPTURED: ' + $_ }
'AFTER-IEX CODE=' + $global:LASTEXITCODE
'@
        $env:FPSTUNE_TEST_BYTES = [Convert]::ToBase64String($served)
        $env:FPSTUNE_TEST_RUN = $run
        try {
            $enc = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($child))
            $out = @(& powershell -NoProfile -ExecutionPolicy Bypass -EncodedCommand $enc 2>&1 | ForEach-Object { "$_" })
        }
        finally { Remove-Item Env:\FPSTUNE_TEST_BYTES, Env:\FPSTUNE_TEST_RUN -ErrorAction SilentlyContinue }
        $joined = $out -join "`n"
        $joined | Should -Match 'SHA-256'
        $joined | Should -Match 'AFTER-IEX CODE=[1-9]'
    }

    It 'N2: under iex the not-elevated path returns without closing the host' {
        $run = New-FilledRun ('0' * 64)
        $child = @'
function Facts-Stub { @{ LanguageMode = 'FullLanguage'; Edition = 'Desktop'; Major = 5; Minor = 1; Is64Bit = $true; Build = 22631; Turkish = $false } }
Set-Alias -Name Get-FpsHostFacts -Value Facts-Stub
function Test-Stub { $false }
function Sid-Stub { 'S-1-5-21-1-2-3-1001' }
Set-Alias -Name Get-FpsUserSid -Value Sid-Stub
function Start-Process { 'STARTED' }
Set-Alias -Name Test-FpsElevated -Value Test-Stub
Invoke-Expression ([IO.File]::ReadAllText($env:FPSTUNE_TEST_RUN))
'AFTER-IEX'
'@
        $env:FPSTUNE_TEST_RUN = $run
        try {
            $enc = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($child))
            $out = @(& powershell -NoProfile -ExecutionPolicy Bypass -EncodedCommand $enc 2>&1 | ForEach-Object { "$_" })
        }
        finally { Remove-Item Env:\FPSTUNE_TEST_RUN -ErrorAction SilentlyContinue }
        ($out -join "`n") | Should -Match 'AFTER-IEX'
    }
}

Describe 'run.ps1 preflight' {
    BeforeAll {
        . ([scriptblock]::Create((Get-RunFunctionText 'Get-FpsPreflightRefusal', 'Get-FpsRefusalText')))
        $script:reasons = 'language-mode', 'engine', 'bitness', 'windows'
        $script:turkishRe = '[' + (-join (@(0x00E7, 0x011F, 0x0131, 0x0130, 0x00F6, 0x015F, 0x00FC) | ForEach-Object { [char]$_ })) + ']'
    }

    It 'accepts Windows PowerShell 5.1, FullLanguage, 64-bit, Windows 11 (build <_>)' -ForEach @(22000, 22631, 26100) {
        Get-FpsPreflightRefusal -Facts (New-HostFacts @{ Build = $_ }) | Should -BeNullOrEmpty
    }

    It 'refuses <Name> as <Reason>' -ForEach @(
        @{ Name = 'ConstrainedLanguage'; Change = @{ LanguageMode = 'ConstrainedLanguage' }; Reason = 'language-mode' },
        @{ Name = 'RestrictedLanguage'; Change = @{ LanguageMode = 'RestrictedLanguage' }; Reason = 'language-mode' },
        @{ Name = 'PowerShell 7'; Change = @{ Edition = 'Core'; Major = 7; Minor = 4 }; Reason = 'engine' },
        @{ Name = 'an engine with no edition'; Change = @{ Edition = ''; Major = 4; Minor = 0 }; Reason = 'engine' },
        @{ Name = 'Desktop 5.0'; Change = @{ Minor = 0 }; Reason = 'engine' },
        @{ Name = 'a 32-bit process'; Change = @{ Is64Bit = $false }; Reason = 'bitness' },
        @{ Name = 'Windows 10 22H2'; Change = @{ Build = 19045 }; Reason = 'windows' },
        @{ Name = 'build 21999'; Change = @{ Build = 21999 }; Reason = 'windows' }
    ) {
        Get-FpsPreflightRefusal -Facts (New-HostFacts $Change) | Should -BeExactly $Reason
    }

    It 'judges the language mode first, because nothing else can be read without it' {
        $facts = New-HostFacts @{ LanguageMode = 'ConstrainedLanguage'; Edition = 'Core'; Major = 7; Is64Bit = $false; Build = 0 }
        Get-FpsPreflightRefusal -Facts $facts | Should -BeExactly 'language-mode'
    }

    It 'has one sentence per reason in each language: ASCII in English, Turkish letters in Turkish' {
        $facts = New-HostFacts @{ LanguageMode = 'ConstrainedLanguage'; Build = 19045 }
        $en = @($script:reasons | ForEach-Object { Get-FpsRefusalText -Reason $_ -Facts $facts -Turkish $false })
        $tr = @($script:reasons | ForEach-Object { Get-FpsRefusalText -Reason $_ -Facts $facts -Turkish $true })
        @($en + $tr | Sort-Object -Unique).Count | Should -Be 8
        foreach ($text in $en) {
            $text -cmatch '^[\x20-\x7E]+$' | Should -BeTrue -Because $text
            ($text -cmatch '^fpstune .+\.$' -and -not $text.Contains('. ')) | Should -BeTrue -Because "one sentence: $text"
        }
        foreach ($text in $tr) {
            $text -cmatch $script:turkishRe | Should -BeTrue -Because $text
            ($text -cmatch '^fpstune .+\.$' -and -not $text.Contains('. ')) | Should -BeTrue -Because "one sentence: $text"
        }
        ($en + $tr | Where-Object { $_.Contains('ConstrainedLanguage') }).Count | Should -Be 2 -Because 'the mode is named'
        ($en + $tr | Where-Object { $_.Contains('19045') }).Count | Should -Be 2 -Because 'the build is named'
    }

    It 'Get-FpsHostFacts reads only the engine, the language mode, the process and the OS build' {
        $facts = & ([scriptblock]::Create((Get-RunFunctionText 'Get-FpsHostFacts') + "`nGet-FpsHostFacts"))
        @($facts.Keys | Sort-Object) | Should -Be @('Build', 'Edition', 'Is64Bit', 'LanguageMode', 'Major', 'Minor', 'Turkish')
        $facts.Edition | Should -BeExactly ([string]$PSVersionTable.PSEdition)
        $facts.Major | Should -Be $PSVersionTable.PSVersion.Major
        $facts.LanguageMode | Should -BeExactly 'FullLanguage'
        $facts.Is64Bit | Should -Be ([Environment]::Is64BitProcess)
        $facts.Build | Should -Be ([Environment]::OSVersion.Version.Build)
        $facts.Turkish | Should -BeOfType [bool]
    }
}

Describe 'run.ps1 preflight in the flow' {
    BeforeEach {
        Mock Invoke-RestMethod { throw 'network is mocked' }
        Mock Invoke-WebRequest { throw 'network is mocked' }
        Mock Start-Process { }
        Mock Test-FpsElevated { $false }
        Mock Get-FpsBundleBytes { throw 'must not download on a refused host' }
        $script:savedProtocol = [Net.ServicePointManager]::SecurityProtocol
    }
    AfterEach {
        [Net.ServicePointManager]::SecurityProtocol = $script:savedProtocol
    }

    It 'refuses <Name>: one sentence, non-zero result, no elevation, no download' -ForEach @(
        @{ Name = 'ConstrainedLanguage'; Change = @{ LanguageMode = 'ConstrainedLanguage' }; Word = 'ConstrainedLanguage' },
        @{ Name = 'PowerShell 7'; Change = @{ Edition = 'Core'; Major = 7; Minor = 4 }; Word = 'Windows PowerShell 5.1' },
        @{ Name = 'a 32-bit process'; Change = @{ Is64Bit = $false }; Word = '64' },
        @{ Name = 'Windows 10'; Change = @{ Build = 19045 }; Word = 'Windows 11' },
        @{ Name = 'Windows 10 on a Turkish UI'; Change = @{ Build = 19045; Turkish = $true }; Word = 'gerekir' }
    ) {
        $facts = New-HostFacts $Change
        Mock Get-FpsHostFacts ({ $facts }.GetNewClosure())
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls11
        $r = Invoke-FilledRun (New-FilledRun ('0' * 64))
        $r.ExitCode | Should -Not -Be 0
        @($r.Output).Count | Should -Be 1 -Because ($r.Output -join "`n")
        $r.Output[0].Contains($Word) | Should -BeTrue -Because $r.Output[0]
        Should -Invoke Start-Process -Times 0 -Exactly
        Should -Invoke Get-FpsBundleBytes -Times 0 -Exactly
        [Net.ServicePointManager]::SecurityProtocol | Should -Be ([Net.SecurityProtocolType]::Tls11) -Because 'a refused host is left as it was'
    }

    It 'under iex a refusal leaves the host alive with a non-zero result' {
        $run = New-FilledRun ('0' * 64)
        $child = @'
function Facts-Stub { @{ LanguageMode = 'FullLanguage'; Edition = 'Core'; Major = 7; Minor = 4; Is64Bit = $true; Build = 22631; Turkish = $false } }
Set-Alias -Name Get-FpsHostFacts -Value Facts-Stub
function Start-Process { 'STARTED' }
$global:LASTEXITCODE = 0
$captured = @(Invoke-Expression ([IO.File]::ReadAllText($env:FPSTUNE_TEST_RUN)) *>&1)
$captured | ForEach-Object { 'CAPTURED: ' + $_ }
'AFTER-IEX CODE=' + $global:LASTEXITCODE
'@
        $env:FPSTUNE_TEST_RUN = $run
        try {
            $enc = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($child))
            $out = @(& powershell -NoProfile -ExecutionPolicy Bypass -EncodedCommand $enc 2>&1 | ForEach-Object { "$_" })
        }
        finally { Remove-Item Env:\FPSTUNE_TEST_RUN -ErrorAction SilentlyContinue }
        $joined = $out -join "`n"
        $joined | Should -Match 'CAPTURED: .*Windows PowerShell 5\.1'
        $joined | Should -Not -Match 'STARTED'
        $joined | Should -Match 'AFTER-IEX CODE=[1-9]'
    }
}

# The whole flow, as a user sees it: a bundle built by build.ps1 runs in a clean
# process, Enter is fed, and the printed screen is read. The fixture catalogue
# (fixtures/e2e) reads and writes memory only, so this needs no registry. The
# two things that need Windows are replaced in the child: the restore point
# (Confirm-FpsRestorePoint, Get-FpsRestoreCapability) and the keyboard.
Describe 'End to end: the bundle prints the whole screen' {
    BeforeAll {
        # build.ps1 takes only a committed, clean tweak tree: commit a copy of the fixture.
        $repo = Join-Path $TestDrive 'e2e-tweaks'
        New-Item -ItemType Directory -Path $repo | Out-Null
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'fixtures/e2e/tweaks') -Destination $repo -Recurse
        Invoke-Git $repo @('init', '-q')
        Invoke-Git $repo @('add', '-A')
        Invoke-Git $repo @('commit', '-q', '-m', 'e2e tweaks')
        $script:e2eBundle = Join-Path $TestDrive 'e2e-bundle.ps1'
        $r = Invoke-FpsBuildAt (Join-Path $repo 'tweaks') $script:e2eBundle
        $r.ExitCode | Should -Be 0 -Because ($r.Output -join "`n")

        $script:e2eChild = @'
$ErrorActionPreference = 'Stop'
$utf8 = New-Object System.Text.UTF8Encoding($false)
$text = $utf8.GetString([IO.File]::ReadAllBytes($env:FPSTUNE_TEST_BUNDLE))
. ([scriptblock]::Create($text)) -NoMain
$global:FpsE2E = @{}
$answers = New-Object 'Collections.Generic.Queue[string]'
foreach ($answer in $env:FPSTUNE_TEST_ANSWERS.Split('|')) { $answers.Enqueue($answer) }
function Get-FpsLanguage { $env:FPSTUNE_TEST_LANG }
function Get-FpsRestoreCapability { 'enabled' }
function Confirm-FpsRestorePoint { [pscustomobject]@{ Ok = $true; Reason = $null; Reused = $false; Sequence = 7; Time = (Get-Date) } }
function Read-Host { param($Prompt) Write-Host "${Prompt}: $($answers.Peek())"; $answers.Dequeue() }
$lines = @(& { Invoke-FpsMain } 6>&1 | ForEach-Object { "$_" })
$state = @($global:FpsE2E.Keys | Sort-Object | ForEach-Object { "$_=$($global:FpsE2E[$_])" }) -join ';'
[Convert]::ToBase64String($utf8.GetBytes((ConvertTo-Json -Compress -InputObject @{ Lines = $lines; State = $state; Left = $answers.Count })))
'@
        # Runs the bundle's main flow in a clean process; returns Lines, State, Left.
        function script:Invoke-E2E([string]$Language, [string[]]$Answers) {
            $enc = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($script:e2eChild))
            $env:FPSTUNE_TEST_BUNDLE = $script:e2eBundle
            $env:FPSTUNE_TEST_LANG = $Language
            $env:FPSTUNE_TEST_ANSWERS = $Answers -join '|'
            $saved = $env:FPSTUNE_USER_SID
            Remove-Item Env:\FPSTUNE_USER_SID -ErrorAction SilentlyContinue
            try { $out = @(& powershell -NoProfile -ExecutionPolicy Bypass -EncodedCommand $enc 2>&1 | ForEach-Object { "$_" }); $code = $LASTEXITCODE }
            finally {
                Remove-Item Env:\FPSTUNE_TEST_BUNDLE, Env:\FPSTUNE_TEST_LANG, Env:\FPSTUNE_TEST_ANSWERS -ErrorAction SilentlyContinue
                if ($null -ne $saved) { $env:FPSTUNE_USER_SID = $saved }
            }
            $code | Should -Be 0 -Because ($out -join "`n")
            $script:utf8.GetString([Convert]::FromBase64String($out[-1])) | ConvertFrom-Json
        }
        function script:Read-E2EJson([string]$Path) { [IO.File]::ReadAllText($Path, $script:utf8Strict) | ConvertFrom-Json }
        function script:Format-E2E([string]$Text, [object[]]$Values) { [string]::Format([Globalization.CultureInfo]::InvariantCulture, $Text, $Values) }
    }

    It 'prints header, summary, question, a line per row and the closing, at most 80 columns (<_>)' -ForEach @('en', 'tr') {
        $lang = $_
        $s = Read-E2EJson (Join-Path $script:runtimeRoot "strings/$lang.json")
        $row = @{}
        foreach ($name in 'fix_a', 'fix_b', 'fix_c', 'adapter', 'advanced', 'manual') {
            $row[$name] = Read-E2EJson (Join-Path $PSScriptRoot "fixtures/e2e/tweaks/sample/$name.json")
        }
        $r = Invoke-E2E $lang @('', $s.'main.advancedWord', '')
        $lines = @($r.Lines)
        $r.Left | Should -Be 0 -Because 'all three questions were asked: fix, advanced, copy the report'
        $r.State | Should -BeExactly 'adapter:{4D36E972-0001}=1;advanced=1;fix_a=1;fix_b=1' -Because 'fix_c writes nothing, by design of the fixture'

        foreach ($line in $lines) { $line.Length | Should -BeLessOrEqual 80 -Because $line }

        # Each of these appears, in this order. A long sentence is matched by its start: it wraps.
        $expected = @(
            'fpstune*'
            $s.'header.checking'
            (Format-E2E $s.'summary.checkedMany' 8)
            (Format-E2E $s.'summary.fixHeading' 4)
            "*$($row.adapter.title.$lang) - Ethernet 2"
            "*$($row.fix_b.title.$lang) $([WildcardPattern]::Escape($s.'summary.restartTag'))"
            (Format-E2E $s.'summary.advancedHeading' 1)
            "*$($row.advanced.title.$lang)"
            "*! $($row.advanced.riskNote.$lang.Substring(0, 40))*"
            (Format-E2E $s.'summary.manualHeading' 1)
            "   - $($row.manual.title.$lang)"
            "$((Format-E2E $s.applyPrompt 4).Substring(0, 40))*"
            $s.'progress.restoreTaking'
            $s.'progress.restoreDone'
            " ``[1/4``] $($s.statusFixed) * Ethernet 2: $($row.adapter.fixed.$lang.Substring(0, 20))*"
            " ``[2/4``] $($s.statusFixed) * $($row.fix_a.fixed.$lang)"
            " ``[3/4``] $($s.statusFixed) * $($row.fix_b.fixed.$lang)"
            " ``[4/4``] $($s.statusFailed) * $($row.fix_c.title.$lang.Substring(0, 30))*"
            "* $($s.'apply.reason.not-verified'.Substring(0, 30))*"
            (Format-E2E $s.'summary.advancedHeading' 1)
            "*: $($s.'main.advancedWord')"
            " ``[1/1``] $($s.statusFixed) * $($row.advanced.fixed.$lang)"
            (Format-E2E $s.'closing.done' 4, 1)
            "$((Format-E2E $s.'closing.failedName' $row.fix_c.title.$lang).Substring(0, 40))*"
            $s.applyReboot
            $s.'closing.undoNoSite'
            (Format-E2E $s.'summary.manualHeading' 1)
            " - $($row.manual.title.$lang)"
            "    3. $($row.manual.steps.$lang[2])"
            $s.'menu.heading'
            "  $($s.'main.copyWord')  *"
            "$($s.'menu.question'): "
        )
        $at = -1
        foreach ($like in $expected) {
            $next = -1
            for ($n = $at + 1; $n -lt $lines.Count; $n++) { if ($lines[$n] -clike $like) { $next = $n; break } }
            $next | Should -BeGreaterThan $at -Because "'$like' comes after line $at of:`n$($lines -join "`n")"
            $at = $next
        }
        $at | Should -Be ($lines.Count - 1) -Because 'the closing menu is the last thing on the screen'
    }

    It 'typing anything at the first question changes nothing' {
        $s = Read-E2EJson (Join-Path $script:runtimeRoot 'strings/en.json')
        $r = Invoke-E2E 'en' @('n')
        $r.State | Should -BeExactly ''
        @($r.Lines) | Should -Contain $s.applyCancelled
        @($r.Lines)[-1] | Should -BeLikeExactly '    3. *' -Because 'the steps of the manual setting are still shown'
    }
}
