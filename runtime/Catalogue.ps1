# Catalogue loader and command invoker (decisions D2/D3).
# Dot-sourced by the runtime; Windows PowerShell 5.1 compatible. Defines
# functions only, so loading it has no side effects.

# The tweak schema version this runtime reads. A bundle states the version of
# the rows it embeds (build.ps1 sets $script:FpsEmbeddedSchemaVersion).
$script:FpsSchemaVersion = 1
$script:FpsEmbeddedCatalogue = $null
$script:FpsEmbeddedSchemaVersion = $null

function Get-FpsCatalogue {
    <#
    .SYNOPSIS
      Loads every tweaks/<category>/<name>.json under a root folder.
    .DESCRIPTION
      The row id is "<category>:<name>" derived from the path; it is never read
      from the file. A file that is not valid JSON (or not a JSON object) makes
      the whole load fail with the file named, so a broken row can never be
      silently dropped; hidden files are listed for the same reason. Rows come
      back in ordinal path order.
      Without -Root it returns the rows embedded in the bundle (build.ps1 sets
      $script:FpsEmbeddedCatalogue); outside a bundle that is an error. Embedded
      rows are refused unless $script:FpsEmbeddedSchemaVersion is the integer
      $script:FpsSchemaVersion: rows of another schema are never half-read.
    #>
    [CmdletBinding()]
    param([string]$Root)

    if (-not $Root) {
        if ($null -eq $script:FpsEmbeddedCatalogue) {
            throw 'Get-FpsCatalogue needs -Root: this is not a bundle with an embedded catalogue.'
        }
        $embedded = $script:FpsEmbeddedSchemaVersion
        if ($embedded -isnot [int] -or $embedded -ne $script:FpsSchemaVersion) {
            throw "The embedded catalogue has schema version '$embedded'; this runtime reads schema version $($script:FpsSchemaVersion)."
        }
        foreach ($row in $script:FpsEmbeddedCatalogue) {
            [pscustomobject]@{ Id = $row.Id; Category = $row.Category; Name = $row.Name; Path = $null; Data = $row.Data }
        }
        return
    }
    if (-not (Test-Path -LiteralPath $Root -PathType Container)) {
        throw "Catalogue root not found: $Root"
    }
    $rootFull = (Resolve-Path -LiteralPath $Root).ProviderPath.TrimEnd('\', '/')

    $paths = [string[]]@(Get-ChildItem -LiteralPath $rootFull -Filter '*.json' -Recurse -File -Force | ForEach-Object { $_.FullName })
    [Array]::Sort($paths, [StringComparer]::Ordinal)

    foreach ($path in $paths) {
        $relative = $path.Substring($rootFull.Length + 1)
        $parts = $relative -split '[\\/]'
        if ($parts.Count -ne 2) {
            throw "Tweak file must be <root>/<category>/<name>.json: $path"
        }
        $category = $parts[0]
        $name = [IO.Path]::GetFileNameWithoutExtension($parts[1])

        try {
            $text = [IO.File]::ReadAllText($path, (New-Object Text.UTF8Encoding($false)))
            $data = $text | ConvertFrom-Json -ErrorAction Stop
        }
        catch {
            throw "Cannot parse tweak file '$path': $($_.Exception.Message)"
        }
        if ($data -isnot [pscustomobject]) {
            throw "Cannot parse tweak file '$path': the content is not a JSON object."
        }

        [pscustomobject]@{
            Id       = "${category}:${name}"
            Category = $category
            Name     = $name
            Path     = $path
            Data     = $data
        }
    }
}

function Invoke-FpsCommand {
    <#
    .SYNOPSIS
      Runs one catalogue command string and returns its output.
    .DESCRIPTION
      The string becomes a scriptblock with param($Instance, $Target) in front
      and runs with ErrorActionPreference=Stop, so any error is a failure. A
      native executable that exits non-zero is a failure too: it throws an
      ErrorRecord with the error id FpsNativeExit and the exit code in
      Exception.Data['ExitCode'], so callers tell it from any other error by
      that id and never by the message text. -OkExit names the other exit
      codes that mean success for this command (a row's okExit field): some
      tools report "done" with a code of their own. A command that does not
      parse throws before anything runs.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Command,
        $Instance,
        $Target,
        [int[]]$OkExit = @()
    )

    $scriptBlock = [scriptblock]::Create('param($Instance, $Target) ' + $Command)
    $global:LASTEXITCODE = 0
    $previous = $ErrorActionPreference
    $ErrorActionPreference = 'Stop'
    try {
        $output = @(& $scriptBlock $Instance $Target)
    }
    finally {
        $ErrorActionPreference = $previous
    }
    if ($global:LASTEXITCODE -ne 0 -and $OkExit -notcontains [int]$global:LASTEXITCODE) {
        $exitCode = [int]$global:LASTEXITCODE
        $exception = New-Object InvalidOperationException "A native command exited with code $exitCode."
        $exception.Data['ExitCode'] = $exitCode
        throw (New-Object Management.Automation.ErrorRecord $exception, 'FpsNativeExit', ([Management.Automation.ErrorCategory]::NotSpecified), $null)
    }
    $output
}
