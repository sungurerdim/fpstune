# test.ps1 -Shard <i>/<n> splits the test files over parallel CI jobs. The one
# property that matters: every file runs in exactly one shard. ASCII only.
BeforeAll {
    . (Join-Path (Join-Path (Split-Path -Parent $PSScriptRoot) 'tools') 'shard.ps1')
    $script:tests = $PSScriptRoot
    $script:all = @(Get-ChildItem -LiteralPath $script:tests -Recurse -File -Filter '*.Tests.ps1' | ForEach-Object { $_.FullName } | Sort-Object)
}

Describe 'Get-FpsTestShard' {
    It 'puts every test file in exactly one of <N> shards' -ForEach @(@{ N = 1 }, @{ N = 2 }, @{ N = 3 }, @{ N = 4 }) {
        $seen = @(foreach ($i in 1..$N) { Get-FpsTestShard -Path $script:tests -Shard "$i/$N" })
        @($seen | Sort-Object) | Should -Be $script:all
    }

    It 'gives the same split on every call' {
        (Get-FpsTestShard -Path $script:tests -Shard '2/3') | Should -Be (Get-FpsTestShard -Path $script:tests -Shard '2/3')
    }

    It 'spreads the largest files over the shards' {
        $first = @(1..3 | ForEach-Object { @(Get-FpsTestShard -Path $script:tests -Shard "$_/3")[0] })
        @($first | Select-Object -Unique).Count | Should -Be 3
        @(1..3 | ForEach-Object { @(Get-FpsTestShard -Path $script:tests -Shard "$_/3").Count } | Where-Object { $_ -eq 0 }).Count | Should -Be 0
    }

    It 'keeps a file given by name in one shard only' {
        $file = Join-Path $script:tests 'Shard.Tests.ps1'
        $seen = @(foreach ($i in 1..3) { Get-FpsTestShard -Path $file -Shard "$i/3" })
        $seen | Should -Be @($file)
    }

    It 'refuses <Spec>' -ForEach @(@{ Spec = '0/3' }, @{ Spec = '4/3' }, @{ Spec = '1' }, @{ Spec = 'a/b' }, @{ Spec = '1/0' }) {
        { Get-FpsTestShard -Path $script:tests -Shard $Spec } | Should -Throw
    }
}
