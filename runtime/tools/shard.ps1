# The test files of one shard, for test.ps1 -Shard <i>/<n>. ASCII only.
#
# Files are ordered by size, largest first (size follows run time closely
# enough), then dealt out in turn, so the split needs no list to maintain and a
# new test file is always in exactly one shard.
function Get-FpsTestShard {
    param([Parameter(Mandatory)][string[]]$Path, [Parameter(Mandatory)][string]$Shard)
    if ($Shard -cnotmatch '^([1-9][0-9]*)/([1-9][0-9]*)$') { throw "Invalid -Shard '$Shard'. Use <i>/<n>, for example 2/3." }
    $index = [int]$Matches[1]
    $count = [int]$Matches[2]
    if ($index -gt $count) { throw "Invalid -Shard '$Shard': $index is above $count." }
    $files = @(foreach ($p in $Path) {
            if (Test-Path -LiteralPath $p -PathType Container) { Get-ChildItem -LiteralPath $p -Recurse -File -Filter '*.Tests.ps1' }
            else { Get-Item -LiteralPath $p }
        })
    $ordered = @($files | Sort-Object -Property @{ Expression = 'Length'; Descending = $true }, @{ Expression = { $_.FullName.ToUpperInvariant() } } -Culture '')
    $n = 0
    foreach ($file in $ordered) {
        if (($n % $count) -eq ($index - 1)) { $file.FullName }
        $n++
    }
}
