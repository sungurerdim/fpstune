# Bundle builder (decision D3, unit U7 of #127). Windows PowerShell 5.1; ASCII only.
#
#   powershell -NoProfile -File runtime/tools/build.ps1 -Out <bundle.ps1> [-TweaksRoot <dir>]
#              [-RunOut <run.ps1> -Tag <tag> -BundleUrl <url>] [-SiteUrl <url>]
#              [-LazyModule <file.ps1>[,<file.ps1>...]] [-Doctor]
#
# -Tag and -SiteUrl are also written into the bundle, so the run prints its
# version and the catalogue address (where each setting has its revert command).
# -Tag and -BundleUrl together must agree: the tag is one whole segment of the
# URL's path (.../download/<tag>/<file>), or the build stops before it writes
# anything. A run.ps1 of one release can then not pin the bundle of another.
#
# A dev/release tool, not shipped and not part of the runtime: it writes its
# -Out and -RunOut files normally.
#
# Fail-closed inputs: every row id must match <category>:<name> in lower case
# letters, digits and underscore, and the tweak files must all be tracked and
# committed in git with a clean tree under -TweaksRoot (so the same commit
# always gives the same bundle). The runtime files that enter the bundle (the
# modules, the strings, the schema, and run.ps1 with -RunOut) must be tracked
# and committed too. Anything else stops the build, naming the file.
#
# The bundle is ONE script: a header that carries the schema version, then
# Catalogue, Detect, GameConfig, VendorGate, FramePacing, Nvidia, Summary,
# doctor/Report (the doctor's screen: pure formatters over the bundle's own
# strings), Journal, Apply, Main (this fixed order), then the
# strings (en, tr) and the tweak catalogue embedded as JSON text that the
# bundle parses when it loads, then the call that starts the main flow. It is
# UTF-8 without BOM with LF line endings. It is deterministic: inputs are
# read in ordinal order and nothing in it depends on the time or the machine.
# The build prints the bundle SHA-256 as 64 upper-case hex characters.
#
# -LazyModule keeps a module apart from the rest: its text is embedded as
# Base64 data, not as code, and Import-FpsLazyModule (Main.ps1) compiles it as
# its own script block when a row first needs it. A module that the machine
# refuses to compile or load then fails alone and the rest of the bundle runs.
# Such a module must stand alone: it cannot call the other bundle functions.
#
# -Doctor embeds the doctor (#131) the same way, as the ONE lazy module
# 'Doctor': the files of runtime/doctor/ that measure and judge, joined in the
# fixed order below, each under a heading line. They are one module because
# they share its state (Sampler.ps1 defines what the others read), so the
# order is not the caller's to choose.
param(
    [Parameter(Mandatory)][string]$Out,
    [string]$TweaksRoot,
    [string]$RunOut,
    [string]$Tag,
    [string]$BundleUrl,
    [string]$SiteUrl,
    [string[]]$LazyModule = @(),
    [switch]$Doctor
)

$ErrorActionPreference = 'Stop'
[Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::InvariantCulture

$runtime = Split-Path -Parent $PSScriptRoot
if (-not $TweaksRoot) { $TweaksRoot = Join-Path (Split-Path -Parent $runtime) 'tweaks' }
$urlRe = '^https://[A-Za-z0-9._~:/?#@!$&()*+,;=%-]+\z'
if ($RunOut -and (-not $Tag -or -not $BundleUrl)) { throw '-RunOut needs -Tag and -BundleUrl.' }
if ($Tag -and $Tag -cnotmatch '^[A-Za-z0-9._-]+\z') { throw "-Tag may hold only letters, digits, dot, underscore and hyphen: $Tag" }
if ($BundleUrl -and $BundleUrl -cnotmatch $urlRe) { throw "-BundleUrl must be an https URL without quotes or spaces: $BundleUrl" }
if ($Tag -and $BundleUrl) {
    # The path only: after https://<host>/ and before a query or a fragment.
    $segments = @((($BundleUrl -csplit '[?#]', 2)[0]).Split([char]47) | Select-Object -Skip 3)
    if ($segments -cnotcontains $Tag) { throw "-BundleUrl does not hold the tag '$Tag' as a segment of its path, so run.ps1 would pin another release: $BundleUrl" }
}
if ($SiteUrl -and $SiteUrl -cnotmatch $urlRe) { throw "-SiteUrl must be an https URL without quotes or spaces: $SiteUrl" }

. (Join-Path $runtime 'Catalogue.ps1')

$utf8 = New-Object Text.UTF8Encoding($false)
$lf = [string][char]10
$cr = [string][char]13

function Read-Text([string]$Path) {
    # UTF-8 read (a BOM is dropped), line endings folded to LF, one final LF.
    $text = [IO.File]::ReadAllText($Path, $utf8).Replace($cr + $lf, $lf).Replace($cr, $lf)
    $text.TrimEnd([char]10) + $lf
}

function Get-HereString([string]$Text, [string]$What) {
    # A single-quoted here-string ends at a line that starts with '@ : refuse text that has one.
    if (("`n" + $Text) -clike "*`n'@*") { throw "$What holds a line that starts with '@ and cannot be embedded." }
    "@'" + $lf + $Text + "'@"
}

function ConvertTo-SingleQuoted([string]$Value) {
    # A value placed inside '...' in generated code: a quote is doubled.
    $Value.Replace("'", "''")
}

function Assert-RowName($Row) {
    # Id, category and name come from file paths and are written into code: allow only the safe form.
    if ($Row.Id -cnotmatch '^[a-z0-9_]+:[a-z0-9_]+\z' -or
        $Row.Category -cnotmatch '^[a-z0-9_]+\z' -or
        $Row.Name -cnotmatch '^[a-z0-9_]+\z') {
        throw "Refusing tweak file '$($Row.Path)': its id '$($Row.Id)' is not <category>:<name> in lower case letters, digits and underscore."
    }
}

function Assert-TweaksCommitted([string]$Root, $Rows) {
    # Only committed files may enter the bundle: the tree must be clean and every row tracked.
    if (-not (Get-Command git -ErrorAction SilentlyContinue)) { throw 'git was not found; the tweak files cannot be checked as committed.' }
    $rootFull = (Resolve-Path -LiteralPath $Root).ProviderPath.TrimEnd([char]92, [char]47)
    $previous = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'   # git writes errors to stderr; the exit code decides
    try {
        $status = @(& git -C $rootFull status --porcelain --untracked-files=all -- . 2>$null | ForEach-Object { "$_" })
        $statusCode = $LASTEXITCODE
        $tracked = @(& git -C $rootFull ls-files -z -- . 2>$null | ForEach-Object { "$_" })
        $trackedCode = $LASTEXITCODE
    }
    finally { $ErrorActionPreference = $previous }
    if ($statusCode -ne 0) { throw "Tweak root is not inside a git work tree (git status failed): $rootFull" }
    $dirty = @($status | Where-Object { $_ -ne '' })
    if ($dirty.Count -gt 0) { throw ("Refusing to build: the tweak tree has untracked, modified or uncommitted files:`n" + ($dirty -join "`n")) }
    if ($trackedCode -ne 0) { throw "git ls-files failed for the tweak root: $rootFull" }
    $set = New-Object 'Collections.Generic.HashSet[string]' ([StringComparer]::Ordinal)
    foreach ($entry in ($tracked -join '').Split([char]0)) { if ($entry -ne '') { [void]$set.Add($entry) } }
    foreach ($row in $Rows) {
        $relative = $row.Path.Substring($rootFull.Length + 1).Replace([string][char]92, '/')
        if (-not $set.Contains($relative)) { throw "Refusing to build: tweak file is not tracked by git (untracked or ignored): $($row.Path)" }
    }
}

function Assert-FileCommitted([string]$Path) {
    # A runtime input must be tracked by git and equal to its committed content.
    if (-not (Get-Command git -ErrorAction SilentlyContinue)) { throw 'git was not found; the runtime files cannot be checked as committed.' }
    $dir = Split-Path -Parent $Path
    $name = Split-Path -Leaf $Path
    $previous = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'   # git writes errors to stderr; the exit code decides
    try {
        $null = & git -C $dir ls-files --error-unmatch -- $name 2>$null
        $trackedCode = $LASTEXITCODE
        $status = @(& git -C $dir status --porcelain -- $name 2>$null | ForEach-Object { "$_" } | Where-Object { $_ -ne '' })
    }
    finally { $ErrorActionPreference = $previous }
    if ($trackedCode -ne 0) { throw "Refusing to build: runtime file is not tracked by git: $Path" }
    if ($status.Count -gt 0) { throw "Refusing to build: runtime file has uncommitted changes: $Path" }
}

$modules = 'Catalogue', 'Detect', 'GameConfig', 'VendorGate', 'FramePacing', 'Nvidia', 'Summary', 'doctor/Report', 'Journal', 'Apply', 'Main'
$schemaPath = Join-Path (Join-Path (Split-Path -Parent $runtime) 'schema') 'tweak.schema.json'
$inputs = @($modules | ForEach-Object { Join-Path $runtime "$_.ps1" })
$inputs += @('en', 'tr' | ForEach-Object { Join-Path (Join-Path $runtime 'strings') "$_.json" })
$inputs += $schemaPath
if ($RunOut) { $inputs += Join-Path $runtime 'run.ps1' }
# -File hands a comma list over as one string.
$lazyPaths = [string[]]@($LazyModule | ForEach-Object { $_ -split ',' } | Where-Object { $_ } | ForEach-Object { (Resolve-Path -LiteralPath $_).ProviderPath })
[Array]::Sort($lazyPaths, [StringComparer]::Ordinal)
foreach ($path in $lazyPaths) {
    if ([IO.Path]::GetFileNameWithoutExtension($path) -cnotmatch '^[A-Za-z][A-Za-z0-9]*\z') { throw "Refusing lazy module '$path': its name may hold only letters and digits." }
}
$inputs += $lazyPaths
# Sampler first: it holds the state and the shapes every other doctor file uses.
$doctorFiles = 'Sampler', 'Throttle', 'Gpu', 'Network', 'Process', 'Health', 'PresentMon', 'Findings', 'Repair'
if ($Doctor) {
    foreach ($path in $lazyPaths) {
        if ([IO.Path]::GetFileNameWithoutExtension($path) -ceq 'Doctor') { throw "Refusing lazy module '$path': -Doctor already makes the module named Doctor." }
    }
    $inputs += @($doctorFiles | ForEach-Object { Join-Path (Join-Path $runtime 'doctor') "$_.ps1" })
}
foreach ($path in $inputs) { Assert-FileCommitted $path }

# The schema names its version; a schema that does not yet is version 1.
$schema = (Read-Text $schemaPath) | ConvertFrom-Json
$schemaVersion = 1
if ($schema.PSObject.Properties['schemaVersion']) { $schemaVersion = $schema.schemaVersion }
if (($schemaVersion -isnot [int] -and $schemaVersion -isnot [long]) -or $schemaVersion -lt 1) { throw "schemaVersion in $schemaPath must be a whole number of 1 or more." }

$sb = New-Object Text.StringBuilder
[void]$sb.Append('param([switch]$NoMain)' + $lf)
[void]$sb.Append('# fpstune bundle: generated by runtime/tools/build.ps1, do not edit.' + $lf)
[void]$sb.Append($lf)

foreach ($module in $modules) {
    $text = Read-Text (Join-Path $runtime "$module.ps1")
    [void]$sb.Append("# ---- $module ----" + $lf + $text + $lf)
}

[void]$sb.Append('# ---- embedded data ----' + $lf)
# Get-FpsCatalogue refuses the embedded rows unless this is the version it reads.
[void]$sb.Append("`$script:FpsEmbeddedSchemaVersion = [int]$schemaVersion" + $lf)
# Both values passed the patterns above, so neither can hold a quote.
[void]$sb.Append("`$script:FpsReleaseTag = '$Tag'" + $lf)
[void]$sb.Append("`$script:FpsSiteUrl = '$SiteUrl'" + $lf)
[void]$sb.Append('$script:FpsEmbeddedStrings = @{}' + $lf)
foreach ($language in 'en', 'tr') {
    $text = Read-Text (Join-Path (Join-Path $runtime 'strings') "$language.json")
    $null = $text | ConvertFrom-Json
    [void]$sb.Append("`$script:FpsEmbeddedStrings['$language'] = (" + (Get-HereString $text "strings/$language.json") + ') | ConvertFrom-Json' + $lf)
}

[void]$sb.Append('$script:FpsEmbeddedCatalogue = @()' + $lf)
$rowCount = 0
$rows = @(Get-FpsCatalogue -Root $TweaksRoot)
foreach ($row in $rows) { Assert-RowName $row }
Assert-TweaksCommitted $TweaksRoot $rows
foreach ($row in $rows) {
    $text = Read-Text $row.Path
    $null = $text | ConvertFrom-Json
    $rowCount++
    [void]$sb.Append('$script:FpsEmbeddedCatalogue += [pscustomobject]@{ ' +
        "Id = '$(ConvertTo-SingleQuoted $row.Id)'; Category = '$(ConvertTo-SingleQuoted $row.Category)'; Name = '$(ConvertTo-SingleQuoted $row.Name)'; Data = (" +
        (Get-HereString $text "tweak $($row.Id)") + ') | ConvertFrom-Json }' + $lf)
}
[void]$sb.Append($lf)

function Add-LazyModule([string]$Name, [string]$Text, [string]$What) {
    # One lazily loaded module as Base64 data; text that does not parse stops the build.
    $errors = $null
    [void][Management.Automation.Language.Parser]::ParseInput($Text, [ref]$null, [ref]$errors)
    if (@($errors).Count -gt 0) { throw "Lazy module '$What' does not parse: $($errors[0].Message)" }
    [void]$sb.Append("`$script:FpsLazyText['$Name'] = '" + [Convert]::ToBase64String($utf8.GetBytes($Text)) + "'" + $lf)
}

foreach ($path in $lazyPaths) {
    Add-LazyModule ([IO.Path]::GetFileNameWithoutExtension($path)) (Read-Text $path) $path
}
if ($Doctor) {
    $text = ''
    foreach ($name in $doctorFiles) {
        $text += "# ---- doctor/$name ----" + $lf + (Read-Text (Join-Path (Join-Path $runtime 'doctor') "$name.ps1"))
    }
    Add-LazyModule 'Doctor' $text 'runtime/doctor'
}
[void]$sb.Append('if (-not $NoMain) { Invoke-FpsMain }' + $lf)

$bundle = $utf8.GetBytes($sb.ToString())
$sha = [Security.Cryptography.SHA256]::Create()
try {
    $hash = -join @($sha.ComputeHash($bundle) | ForEach-Object { $_.ToString('X2', [Globalization.CultureInfo]::InvariantCulture) })
}
finally { $sha.Dispose() }

[IO.File]::WriteAllBytes($Out, $bundle)

if ($RunOut) {
    $template = Read-Text (Join-Path $runtime 'run.ps1')
    $filled = $template.Replace('__FPS_RELEASE_TAG__', $Tag).Replace('__FPS_BUNDLE_URL__', $BundleUrl).Replace('__FPS_BUNDLE_SHA256__', $hash)
    if ($filled.Contains('__FPS_')) { throw 'run.ps1 still holds a placeholder after filling.' }
    [IO.File]::WriteAllBytes($RunOut, [Text.Encoding]::ASCII.GetBytes($filled))
    Write-Output "run.ps1 written: $($filled.Length) chars"
}

Write-Output "bundle: $($bundle.Length) bytes, $rowCount tweak row(s)"
Write-Output "SHA-256 $hash"
