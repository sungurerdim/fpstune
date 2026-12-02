# fpstune bootstrap (decision D3, unit U7 of #127). ASCII only.
#
# This is a template: build.ps1 -RunOut fills the three placeholders below
# (release tag, bundle URL, bundle SHA-256 in upper-case hex).
#
#   irm https://github.com/sungurerdim/fpstune/releases/download/<tag>/run.ps1 | iex
#
# What it does, in this order:
#   1. preflight: refuses with one sentence unless this is Windows PowerShell
#      5.1 in FullLanguage mode, a 64-bit process, on Windows 11 (build 22000
#      or later); nothing else has happened at that point;
#   2. enables TLS 1.2;
#   3. when not elevated, starts itself again elevated with the same one-liner
#      and returns (nothing is downloaded before elevation); the elevated
#      process is told the SID of the user who started it;
#   4. downloads the bundle into memory (the only network call);
#   5. refuses to run it unless its SHA-256 equals the pinned value;
#   6. decodes it as UTF-8 and runs it as a script block.
# It writes no file. It never calls exit: it runs under `irm | iex`, where exit
# would close the user's shell before the message can be read. A refusal writes
# the message, sets $LASTEXITCODE to 1 and returns.
# It sends no Windows credentials to a proxy and leaves the session proxy alone.

$FpsReleaseTag = '__FPS_RELEASE_TAG__'
$FpsBundleUrl = '__FPS_BUNDLE_URL__'
$FpsBundleSha256 = '__FPS_BUNDLE_SHA256__'

# This file's own address, pinned to its tag: the elevated re-launch must run
# the release the user started, never a newer one.
$FpsReleasesUrl = 'https://github.com/sungurerdim/fpstune/releases'
$FpsRunUrl = "$FpsReleasesUrl/download/$FpsReleaseTag/run.ps1"

function Get-FpsHostFacts {
    # What the preflight judges: version numbers, enum names and booleans only.
    $mode = [string]$ExecutionContext.SessionState.LanguageMode
    $facts = @{
        LanguageMode = $mode
        Edition      = [string]$PSVersionTable.PSEdition
        Major        = $PSVersionTable.PSVersion.Major
        Minor        = $PSVersionTable.PSVersion.Minor
        Is64Bit      = $true
        Build        = 0
        Turkish      = (Get-UICulture).TwoLetterISOLanguageName -ceq 'tr'
    }
    # Outside FullLanguage a .NET type cannot be used, and the mode alone already refuses.
    if ($mode -ceq 'FullLanguage') {
        $facts.Is64Bit = [Environment]::Is64BitProcess
        $facts.Build = [Environment]::OSVersion.Version.Build
    }
    $facts
}

function Get-FpsPreflightRefusal {
    # The first reason this host cannot run fpstune, or nothing. The language
    # mode comes first: the other facts cannot be read without FullLanguage.
    param($Facts)
    if ($Facts.LanguageMode -cne 'FullLanguage') { return 'language-mode' }
    if ($Facts.Edition -cne 'Desktop' -or $Facts.Major -ne 5 -or $Facts.Minor -ne 1) { return 'engine' }
    if (-not $Facts.Is64Bit) { return 'bitness' }
    if ($Facts.Build -lt 22000) { return 'windows' }
}

function Get-FpsRefusalText {
    # One sentence per refusal. Turkish letters come from code points: this file is ASCII.
    param([string]$Reason, $Facts, [bool]$Turkish)
    if (-not $Turkish) {
        switch -CaseSensitive ($Reason) {
            'language-mode' { return "fpstune cannot run in this PowerShell because a security policy restricts it (language mode $($Facts.LanguageMode))." }
            'engine' { return 'fpstune needs Windows PowerShell 5.1: open Windows PowerShell from the Start menu and run the same line there.' }
            'bitness' { return 'fpstune needs the 64-bit Windows PowerShell, not the (x86) one: open Windows PowerShell from the Start menu and run the same line there.' }
            'windows' { return "fpstune needs Windows 11, and this PC runs an older Windows (build $($Facts.Build))." }
        }
    }
    $c = [char]0x00E7; $g = [char]0x011F; $i = [char]0x0131; $o = [char]0x00F6; $s = [char]0x015F; $u = [char]0x00FC
    switch -CaseSensitive ($Reason) {
        'language-mode' { return "fpstune bu PowerShell'de ${c}al${i}${s}amaz, ${c}${u}nk${u} bir g${u}venlik ilkesi onu k${i}s${i}tl${i}yor (dil modu $($Facts.LanguageMode))." }
        'engine' { return "fpstune i${c}in Windows PowerShell 5.1 gerekir: Ba${s}lat men${u}s${u}nden Windows PowerShell'i a${c}${i}p ayn${i} sat${i}r${i} orada ${c}al${i}${s}t${i}r${i}n." }
        'bitness' { return "fpstune i${c}in 64 bit Windows PowerShell gerekir, (x86) olan de${g}il: Ba${s}lat men${u}s${u}nden Windows PowerShell'i a${c}${i}p ayn${i} sat${i}r${i} orada ${c}al${i}${s}t${i}r${i}n." }
        'windows' { return "fpstune i${c}in Windows 11 gerekir, bu bilgisayarda ise daha eski bir Windows var (derleme $($Facts.Build))." }
    }
}

function Test-FpsElevated {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    [bool]$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-FpsUserSid {
    # The SID of the account this process runs as.
    [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
}

function Get-FpsBundleBytes {
    param([Parameter(Mandatory)][string]$Url)
    $client = New-Object Net.WebClient
    try {
        , [byte[]]$client.DownloadData($Url)
    }
    finally {
        $client.Dispose()
    }
}

function Get-FpsSha256Hex {
    param([Parameter(Mandatory)][byte[]]$Bytes)
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $hash = $sha.ComputeHash($Bytes)
        -join @($hash | ForEach-Object { $_.ToString('X2', [Globalization.CultureInfo]::InvariantCulture) })
    }
    finally {
        $sha.Dispose()
    }
}

$FpsHostFacts = Get-FpsHostFacts
$FpsRefusal = Get-FpsPreflightRefusal -Facts $FpsHostFacts
if ($FpsRefusal) {
    Write-Warning (Get-FpsRefusalText -Reason $FpsRefusal -Facts $FpsHostFacts -Turkish $FpsHostFacts.Turkish)
    $global:LASTEXITCODE = 1
    return
}

[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

if (-not (Test-FpsElevated)) {
    $oneLiner = "irm $FpsRunUrl | iex"
    # When another account approves the elevation, HKCU and the profile there are
    # not the player's. The elevated process gets this user's SID to tell
    # (Test-FpsOtherUser in the bundle). Only a well-formed SID enters the command.
    $sid = [string](Get-FpsUserSid)
    if ($sid -cmatch '^S-1-[0-9]+(-[0-9]+)+\z') { $oneLiner = "`$env:FPSTUNE_USER_SID = '$sid'; $oneLiner" }
    Start-Process -FilePath powershell -Verb RunAs -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-NoExit', '-Command', $oneLiner)
    return
}

$bytes = Get-FpsBundleBytes -Url $FpsBundleUrl
$actual = Get-FpsSha256Hex -Bytes $bytes
if ($actual -cne $FpsBundleSha256.ToUpperInvariant()) {
    Write-Warning "Refusing to run: the downloaded bundle does not match the pinned SHA-256 for $FpsReleaseTag. Nothing was run."
    $global:LASTEXITCODE = 1
    return
}

$text = (New-Object Text.UTF8Encoding($false)).GetString($bytes)
& ([scriptblock]::Create($text))
