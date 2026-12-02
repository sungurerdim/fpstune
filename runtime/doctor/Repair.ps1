# The Windows file repair (unit F1 of #131, decision D-13).
# Windows PowerShell 5.1; ASCII only.
#
# The one doctor file that starts a Windows tool which changes the machine:
# the component store repair and the system file check. Both are the old
# tree's maintenance items, which moved to the doctor. They run only when
# Invoke-FpsDoctorFixes (Findings.ps1) got $true from the user for this very
# repair, in this session; nothing is scheduled for the next start, and no
# disk check is ever started from here.

function Start-FpsDoctorTool {
    # Runs a Windows tool with its own output on the screen (it shows its own
    # progress; that text is never read here) and answers its exit code.
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string[]]$Arguments)
    $global:LASTEXITCODE = 0
    & $Path @Arguments | Out-Host
    [int]$LASTEXITCODE
}

function Invoke-FpsDoctorRepair {
    <#
    .SYNOPSIS
      Runs one repair now and answers its steps. Never throws.
    .DESCRIPTION
      'system-files': Windows repairs its component store, then checks its
      system files against it. Both tools run in this session by their full
      System32 path; nothing is scheduled for the next start (decision D-13).
      A step is Step, ExitCode and Ok, read from the exit code only (the
      component store tool answers 3010 when it is done and wants a restart).
      A tool that could not start is ExitCode -1. An unknown code runs nothing.
      -OnStep is called with the step name before each step.
    #>
    param(
        [Parameter(Mandatory)][string]$Code,
        [scriptblock]$Run = { param($Path, $Arguments) Start-FpsDoctorTool -Path $Path -Arguments $Arguments },
        [scriptblock]$OnStep
    )
    if ($Code -cne 'system-files') { return }
    $system32 = Join-Path ([string]$env:SystemRoot) 'System32'
    $steps = @(
        @{ Step = 'component-store'; Tool = 'Dism.exe'; Arguments = [string[]]@('/Online', '/Cleanup-Image', '/RestoreHealth', '/NoRestart'); OkExit = @(0, 3010) }
        @{ Step = 'system-files'; Tool = 'sfc.exe'; Arguments = [string[]]@('/scannow'); OkExit = @(0) }
    )
    foreach ($step in $steps) {
        $exit = -1
        # A hook that fails (no console) does not stop the repair that was confirmed.
        if ($OnStep) { try { $null = & $OnStep $step.Step } catch { $exit = -1 } }
        try { $exit = [int](@(& $Run (Join-Path $system32 $step.Tool) $step.Arguments)[-1]) } catch { $exit = -1 }
        [pscustomobject]@{ Step = $step.Step; ExitCode = $exit; Ok = ($step.OkExit -contains $exit) }
    }
}
