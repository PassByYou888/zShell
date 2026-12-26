#requires -Version 5.1
<#
.SYNOPSIS
  Builds every zShell demo with Free Pascal (FPC 3.2.2, Delphi mode).

.DESCRIPTION
  Each demo is compiled into its own unit output directory (units_<demo>) below
  OutDir, because reusing one -FU directory across several FPC programs can hit
  an internal compiler error (200510011) on Z.Core.BigList.inc. The zIPC runtime
  DLL is copied next to the produced executables so the demos can be started
  directly from OutDir.

  Self-contained build: every dependency (dep\lingofuse, dep\zNetV2, dep\zIPC)
  lives inside this repository and every -Fu / -Fi path is derived from the
  repository root. The script refuses to run if a dependency folder is missing
  or if a search path would escape the repository, so a fresh clone builds
  without any external Z library tree.

  The repository itself may live on a shared/network drive; the default OutDir
  is a local temporary directory (%TEMP%\zshell_build on Windows).

.PARAMETER OutDir
  Directory that receives the executables, the copied z_ipc runtime DLL and one
  units_<demo> folder per demo. Defaults to %TEMP%\zshell_build on Windows and
  ./bin on other platforms.

.PARAMETER FpcPath
  Full path to fpc(.exe). When omitted the script looks for the Lazarus FPC
  3.2.2 installation (LazarusDir or the standard Lazarus folder on the system
  drive / under Program Files), then for fpc on PATH.

.PARAMETER LazbuildPath
  Full path to lazbuild(.exe), used only for the LCL GUI demo. When omitted the
  script derives it from FpcPath or looks it up on PATH.

.PARAMETER Demo
  Optional list of demo names to build (for example -Demo shell_cli,shell_selftest).
  When omitted all demos are built.

.PARAMETER Clean
  Remove existing units_<demo> folders before building.

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File .\build.ps1

.EXAMPLE
  .\build.ps1 -OutDir .\bin -Demo shell_cli,shell_selftest -Clean
#>
param(
    [string]$OutDir = '',
    [string]$FpcPath = '',
    [string]$LazbuildPath = '',
    [string[]]$Demo = @(),
    [switch]$Clean
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$RepoRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$AllDemos = @(
    'shell_cli',
    'agent_tool_demo',
    'ipc_shell_server',
    'ipc_shell_client',
    'net_shell_server',
    'net_shell_client',
    'lf_shell_server',
    'lf_shell_client',
    'lf_shell_mcp',
    'lf_remote_studio',
    'shell_selftest'
)

# LCL GUI demos are built with lazbuild from the pmmake-generated .lpi
# (they need the Lazarus component packages); everything else is a plain
# console program compiled directly with fpc.
$GuiDemos = @('lf_remote_studio')

if ([string]::IsNullOrWhiteSpace($OutDir)) {
    if ($env:OS -eq 'Windows_NT') {
        $OutDir = Join-Path ([System.IO.Path]::GetTempPath()) 'zshell_build'
    }
    else {
        $OutDir = Join-Path $RepoRoot 'bin'
    }
}

# Accept both "-Demo a,b" (single string when launched through powershell -File)
# and a real string array from an interactive session.
$Demo = @($Demo | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })
if ($Demo.Count -eq 0) {
    $Demo = $AllDemos
}
foreach ($name in $Demo) {
    if ($AllDemos -notcontains $name) {
        throw ("Unknown demo '{0}'. Known demos: {1}" -f $name, ($AllDemos -join ', '))
    }
}

# --- Self-contained guard -------------------------------------------------
# Every search path must stay inside the repository, and the vendored
# dependency folders must exist before compiling.
function Get-RepoPath {
    param([Parameter(Mandatory = $true)][string]$Relative)
    $full = [System.IO.Path]::GetFullPath((Join-Path $RepoRoot $Relative))
    $root = [System.IO.Path]::GetFullPath($RepoRoot).TrimEnd('\', '/')
    $sep = [System.IO.Path]::DirectorySeparatorChar
    if (-not $full.StartsWith($root + $sep, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw ("Refusing to use a path outside the repository: {0}" -f $full)
    }
    return $full
}

function Get-LazarusRoots {
    $roots = @()
    if (-not [string]::IsNullOrWhiteSpace($env:LazarusDir)) {
        $roots += $env:LazarusDir
    }
    foreach ($base in @($env:SystemDrive, $env:ProgramFiles, ${env:ProgramFiles(x86)})) {
        if (-not [string]::IsNullOrWhiteSpace($base)) {
            $roots += (Join-Path $base 'lazarus')
        }
    }
    if (-not [string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) {
        $roots += (Join-Path $env:LOCALAPPDATA 'Programs\Lazarus')
    }
    return $roots
}

$requiredRel = @(
    'source\Z.Shell.Protocol.pas',
    'dep\lingofuse\Z.LingoFuse_Core.pas',
    'dep\lingofuse\Z.LingoFuse_Export.pas',
    'dep\lingofuse\Z.Net.C4.LingoFuse.pas',
    'dep\zNetV2\source\Z.Core.pas',
    'dep\zNetV2\source\Z.Net.pas',
    'dep\zNetV2\source\Z.ShellRunner.pas',
    'dep\zNetV2\binary\z_ipc_64.dll',
    'dep\zIPC\source\z_ipc_api.h'
)
foreach ($rel in $requiredRel) {
    $p = Get-RepoPath $rel
    if (-not (Test-Path -LiteralPath $p -PathType Leaf)) {
        throw ("Vendored file missing: {0}. Clone the whole repository (dependencies ship inside dep\\)." -f $rel)
    }
}

if ([string]::IsNullOrWhiteSpace($FpcPath)) {
    $candidates = @()
    foreach ($root in (Get-LazarusRoots)) {
        $candidates += (Join-Path $root 'fpc\3.2.2\bin\x86_64-win64\fpc.exe')
        $candidates += (Join-Path $root 'fpc\3.2.2\bin\i386-win32\fpc.exe')
    }
    foreach ($c in $candidates) {
        if (Test-Path -LiteralPath $c -PathType Leaf) {
            $FpcPath = $c
            break
        }
    }
    if ([string]::IsNullOrWhiteSpace($FpcPath)) {
        $cmd = Get-Command fpc -ErrorAction SilentlyContinue
        if ($null -ne $cmd) {
            $FpcPath = $cmd.Source
        }
    }
}
if ([string]::IsNullOrWhiteSpace($FpcPath) -or -not (Test-Path -LiteralPath $FpcPath -PathType Leaf)) {
    throw 'fpc was not found. Pass -FpcPath <path-to-fpc>. FPC 3.2.2 x86_64-win64 is the validated compiler.'
}

New-Item -ItemType Directory -Force -Path $OutDir | Out-Null

$zNetSrc = Get-RepoPath 'dep\zNetV2\source'
$zNetSecSrc = Get-RepoPath 'dep\zNetV2\source\sec'
$zIpcSrc = Get-RepoPath 'dep\zIPC\source'
$lfSrc = Get-RepoPath 'dep\lingofuse'
$zShellSrc = Get-RepoPath 'source'

# zIPC runtime library used by the Pascal binding (Z.IPC.API loads it at runtime).
$runtimeDlls = @(
    (Get-RepoPath 'dep\zNetV2\binary\z_ipc_64.dll')
)
foreach ($dll in $runtimeDlls) {
    if (Test-Path -LiteralPath $dll -PathType Leaf) {
        Copy-Item -LiteralPath $dll -Destination (Join-Path $OutDir (Split-Path -Leaf $dll)) -Force
    }
}

$failed = @()
foreach ($name in $Demo) {
    $src = Join-Path $RepoRoot ("demos\{0}\{0}.lpr" -f $name)
    if (-not (Test-Path -LiteralPath $src -PathType Leaf)) {
        Write-Host ("[missing] {0}" -f $src)
        $failed += $name
        continue
    }

    $unitDir = Join-Path $OutDir ("units_{0}" -f $name)
    if (Test-Path -LiteralPath $unitDir) {
        if ($Clean) {
            Remove-Item -LiteralPath $unitDir -Recurse -Force
        }
    }
    New-Item -ItemType Directory -Force -Path $unitDir | Out-Null

    $exePath = Join-Path $OutDir ("{0}.exe" -f $name)
    if (Test-Path -LiteralPath $exePath) {
        Remove-Item -LiteralPath $exePath -Force
    }

    if ($GuiDemos -contains $name) {
        if ([string]::IsNullOrWhiteSpace($LazbuildPath)) {
            # Derive the Lazarus root from the fpc.exe location (walk up until
            # lazbuild.exe is found), then fall back to PATH.
            $lazCandidates = @()
            $dir = Split-Path -Parent $FpcPath
            for ($up = 0; $up -lt 6 -and -not [string]::IsNullOrWhiteSpace($dir); $up++) {
                $lazCandidates += (Join-Path $dir 'lazbuild.exe')
                $parent = Split-Path -Parent $dir
                if ($parent -eq $dir) { break }
                $dir = $parent
            }
            foreach ($root in (Get-LazarusRoots)) {
                if (-not [string]::IsNullOrWhiteSpace($root)) {
                    $lazCandidates += (Join-Path $root 'lazbuild.exe')
                }
            }
            foreach ($c in $lazCandidates) {
                if (-not [string]::IsNullOrWhiteSpace($c) -and (Test-Path -LiteralPath $c -PathType Leaf)) {
                    $LazbuildPath = $c
                    break
                }
            }
            if ([string]::IsNullOrWhiteSpace($LazbuildPath)) {
                $cmd = Get-Command lazbuild -ErrorAction SilentlyContinue
                if ($null -ne $cmd) { $LazbuildPath = $cmd.Source }
            }
        }
        $lpi = Join-Path $RepoRoot ("demos\{0}\{0}.lpi" -f $name)
        Write-Host ("[build] {0} (lcl, lazbuild)" -f $name)
        if ([string]::IsNullOrWhiteSpace($LazbuildPath) -or -not (Test-Path -LiteralPath $lpi -PathType Leaf)) {
            Write-Host ("[fail ] {0} (lazbuild or .lpi missing; run pmmake demos\pmmake.pms first)" -f $name)
            $failed += $name
            continue
        }
        Push-Location (Split-Path -Parent $lpi)
        try {
            & $LazbuildPath --build-all --bm=Release (Split-Path -Leaf $lpi) | Out-Null
            $code = $LASTEXITCODE
        }
        finally {
            Pop-Location
        }
        $builtExe = Join-Path $RepoRoot ("demos\Binary\{0}.exe" -f $name)
        if ($code -ne 0 -or -not (Test-Path -LiteralPath $builtExe -PathType Leaf)) {
            Write-Host ("[fail ] {0} (lazbuild exit {1})" -f $name, $code)
            $failed += $name
            continue
        }
        Copy-Item -LiteralPath $builtExe -Destination $exePath -Force
        # Demo asset: the remote render script the GUI runs as a remote command.
        $scriptSrc = Join-Path $RepoRoot ("demos\{0}\scripts\make_demo_png.ps1" -f $name)
        if (Test-Path -LiteralPath $scriptSrc -PathType Leaf) {
            Copy-Item -LiteralPath $scriptSrc -Destination (Join-Path $OutDir 'make_demo_png.ps1') -Force
        }
        Write-Host ("[ok   ] {0} -> {1}" -f $name, $exePath)
        continue
    }

    $fpcArgs = @(
        '-Mdelphi',
        '-O2',
        ('-Fu{0}' -f $zShellSrc),
        ('-Fu{0}' -f $zNetSrc),
        ('-Fu{0}' -f $zNetSecSrc),
        ('-Fu{0}' -f $lfSrc),
        ('-Fi{0}' -f $zNetSrc),
        ('-Fi{0}' -f $zIpcSrc),
        ('-Fi{0}' -f $lfSrc),
        ('-FU{0}' -f $unitDir),
        ('-FE{0}' -f $OutDir),
        ('-o{0}' -f $exePath),
        $src
    )

    Write-Host ("[build] {0}" -f $name)
    $fpcOut = & $FpcPath @fpcArgs 2>&1
    $code = $LASTEXITCODE
    if ($code -ne 0 -or -not (Test-Path -LiteralPath $exePath -PathType Leaf)) {
        Write-Host ("[fail ] {0} (fpc exit {1})" -f $name, $code)
        $fpcOut | Select-Object -Last 12 | ForEach-Object { Write-Host ("        {0}" -f $_.ToString()) }
        $failed += $name
    }
    else {
        Write-Host ("[ok   ] {0} -> {1}" -f $name, $exePath)
    }
}

if ($failed.Count -gt 0) {
    Write-Host ("Build failed for: {0}" -f ($failed -join ', '))
    exit 1
}

Write-Host ("All {0} demo(s) built in {1}" -f $Demo.Count, $OutDir)
Write-Host ("Self test: {0}" -f (Join-Path $OutDir 'shell_selftest.exe'))
exit 0