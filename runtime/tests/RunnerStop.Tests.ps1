# Regression guard: a run that stops early must not read as green.
# A test that throws PipelineStoppedException stops Pester and the script that
# called it; before the fix test.ps1 then ended with exit code 0 and printed no
# "Failed:" line. Each case starts test.ps1 as a process on a test file written
# to TestDrive, so the stop never reaches this run.
BeforeAll {
    $script:runner = Join-Path (Split-Path -Parent $PSScriptRoot) 'test.ps1'

    function script:Invoke-Runner([string]$Body) {
        $folder = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $folder | Out-Null
        $file = Join-Path $folder 'Case.Tests.ps1'
        [IO.File]::WriteAllText($file, $Body, (New-Object Text.UTF8Encoding($false)))
        # The runner writes its verdict to the error stream. Under Stop, Windows
        # PowerShell 5.1 turns a redirected error line of a program into a
        # terminating error; the exit code and the text are what is judged.
        $previous = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try { $output = @(& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $script:runner -Path $file 2>&1 | ForEach-Object { "$_" }) }
        finally { $ErrorActionPreference = $previous }
        [pscustomobject]@{ ExitCode = $LASTEXITCODE; Text = ($output -join [Environment]::NewLine) }
    }
}

Describe 'Runner on a run that stops early' {
    It 'ends non-zero and prints a failed count when a test stops the pipeline' {
        $r = Invoke-Runner "Describe 'd' {`n It 'one' { 1 | Should -Be 1 }`n It 'stops' { throw (New-Object System.Management.Automation.PipelineStoppedException) }`n It 'three' { 1 | Should -Be 1 }`n}`n"
        $r.ExitCode | Should -Not -Be 0 -Because $r.Text
        $r.Text | Should -Match 'Failed: 1' -Because $r.Text
        # Pester 6 catches the stop and fails that test; test.ps1's own guard
        # ('The run stopped before Pester reported a result.') covers older ways out.
        $r.Text | Should -Match '\[-\] d\.stops' -Because $r.Text
    }

    It 'still ends 0 on a green file' {
        $r = Invoke-Runner "Describe 'd' {`n It 'one' { 1 | Should -Be 1 }`n}`n"
        $r.ExitCode | Should -Be 0 -Because $r.Text
        $r.Text | Should -Match 'Failed: 0' -Because $r.Text
    }

    It 'still ends with the failed count on a red file' {
        $r = Invoke-Runner "Describe 'd' {`n It 'one' { 1 | Should -Be 2 }`n It 'two' { 1 | Should -Be 3 }`n}`n"
        $r.ExitCode | Should -Be 2 -Because $r.Text
    }
}
