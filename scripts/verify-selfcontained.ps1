#requires -Version 5.1
<#
.SYNOPSIS
  Verifies that the zShell repository is self-contained: every dependency,
  search path and include file required to compile the demos lives inside the
  repository and no absolute path points outside of it.

.DESCRIPTION
  Checks performed:
    1. Vendored dependency folders and key files exist (dep\lingofuse,
       dep\zNetV2, dep\zIPC, runtime DLL, license texts).
    2. Every unitpath entry in demos\pmmake.pms resolves to a folder inside the
       repository.
    3. Every OtherUnitFiles / IncludeFiles / UnitOutputDirectory / Target entry
       in demos\*\*.lpi resolves inside the repository.
    4. Every {$I ...} / {$INCLUDE ...} directive in Pascal sources resolves to a
       file inside the repository.
    5. Build files (build.ps1, build.cmd, *.pms, demos\*\*.lpi, docs\*.md) do
       not contain drive-letter or UNC absolute paths.

  Exit code: 0 = PASS, 1 = FAIL.

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File .\scripts\verify-selfcontained.ps1
#>
param(
    [string]$RepoRoot = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ([string]::IsNullOrWhiteSpace($RepoRoot)) {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
}
$RepoRoot = [System.IO.Path]::GetFullPath($RepoRoot).TrimEnd('\', '/')
$rootWithSep = $RepoRoot + [System.IO.Path]::DirectorySeparatorChar

$problems = New-Object System.Collections.Generic.List[string]
$stats = [ordered]@{
    required_files = 0
    pms_paths = 0
    lpi_files = 0
    lpi_paths = 0
    includes = 0
    scanned_text_files = 0
}

function Get-RepoFullPath([string]$RelativeOrAbsolute) {
    return [System.IO.Path]::GetFullPath((Join-Path $RepoRoot $RelativeOrAbsolute))
}

function Test-InsideRepo([string]$FullPath) {
    return $FullPath.StartsWith($rootWithSep, [System.StringComparison]::OrdinalIgnoreCase)
}

function Add-Problem([string]$Message) {
    $script:problems.Add($Message)
}

# 1) Required vendored files ------------------------------------------------
$required = @(
    'source\Z.Shell.Protocol.pas',
    'source\Z.Shell.Session.pas',
    'source\Z.Shell.Service.pas',
    'source\Z.Shell.LingoFuse.pas',
    'dep\lingofuse\Z.LingoFuse_Core.pas',
    'dep\lingofuse\Z.LingoFuse_Export.pas',
    'dep\lingofuse\Z.Net.C4.LingoFuse.pas',
    'dep\lingofuse\Z.LingoFuse_System_ProcessID.inc',
    'dep\zNetV2\source\Z.Core.pas',
    'dep\zNetV2\source\Z.Define.inc',
    'dep\zNetV2\source\Z.Net.pas',
    'dep\zNetV2\source\Z.Net.C4.pas',
    'dep\zNetV2\source\Z.ShellRunner.pas',
    'dep\zNetV2\source\Z.IPC.API.pas',
    'dep\zNetV2\source\Z.FP.Net.CrossSocket.Base.pas',
    'dep\zNetV2\binary\z_ipc_64.dll',
    'dep\zIPC\source\z_ipc_api.h',
    'dep\zIPC\source\z_ipc_api.cpp',
    'LICENSES\MIT-LingoFuse.txt',
    'LICENSES\MIT-zNetV2.txt',
    'LICENSES\MIT-zIPC.txt',
    'THIRD_PARTY_NOTICES.md',
    'demos\pmmake.pms',
    'build.ps1',
    'build.cmd'
)
foreach ($rel in $required) {
    $stats.required_files++
    $full = Get-RepoFullPath $rel
    if (-not (Test-InsideRepo $full)) { Add-Problem ("required path escapes repo: {0}" -f $rel); continue }
    if (-not (Test-Path -LiteralPath $full -PathType Leaf)) { Add-Problem ("missing vendored file: {0}" -f $rel) }
}

# 2) pmmake.pms unitpath entries ---------------------------------------------
$pmsPath = Get-RepoFullPath 'demos\pmmake.pms'
if (Test-Path -LiteralPath $pmsPath -PathType Leaf) {
    $pmsText = [System.IO.File]::ReadAllText($pmsPath, [System.Text.Encoding]::UTF8)
    $m = [regex]::Match($pmsText, 'unitpath\s*=\s*([^;]+);')
    if (-not $m.Success) {
        Add-Problem 'pmmake.pms: unitpath entry not found'
    }
    else {
        foreach ($q in [regex]::Matches($m.Groups[1].Value, "'([^']+)'")) {
            $stats.pms_paths++
            $entry = $q.Groups[1].Value
            if ($entry -match '^[A-Za-z]:[\\/]' -or $entry -match '^[\\]{2}') {
                Add-Problem ("pmmake.pms: absolute unitpath entry: {0}" -f $entry)
                continue
            }
            $dir = [System.IO.Path]::GetFullPath((Join-Path (Join-Path $RepoRoot 'demos') $entry))
            if (-not (Test-InsideRepo $dir)) { Add-Problem ("pmmake.pms: unitpath escapes repo: {0}" -f $entry) }
            elseif (-not (Test-Path -LiteralPath $dir -PathType Container)) { Add-Problem ("pmmake.pms: unitpath folder missing: {0}" -f $entry) }
        }
    }
}

# 3) .lpi search paths -------------------------------------------------------
$lpiFiles = Get-ChildItem -LiteralPath (Join-Path $RepoRoot 'demos') -Recurse -File -Filter *.lpi |
    Where-Object { $_.FullName -notlike '*\Temp\*' }
foreach ($lpi in $lpiFiles) {
    $stats.lpi_files++
    $xml = [xml]([System.IO.File]::ReadAllText($lpi.FullName, [System.Text.Encoding]::UTF8))
    $projDir = $lpi.DirectoryName
    $nodes = $xml.SelectNodes('//OtherUnitFiles | //IncludeFiles | //UnitOutputDirectory | //Target/Filename')
    foreach ($node in $nodes) {
        $value = $node.GetAttribute('Value')
        if ([string]::IsNullOrWhiteSpace($value)) { continue }
        if ($value -match '^\$\(ProjOutDir\)') { continue }
        $stats.lpi_paths += 1
        foreach ($part in ($value -split ';')) {
            $p = $part.Trim()
            if ($p -eq '') { continue }
            if ($p -match '^[A-Za-z]:[\\/]' -or $p -match '^[\\]{2}') {
                Add-Problem ("{0}: absolute path in {1}: {2}" -f $lpi.Name, $node.Name, $p)
                continue
            }
            $full = [System.IO.Path]::GetFullPath((Join-Path $projDir $p))
            if (-not (Test-InsideRepo $full)) { Add-Problem ("{0}: path escapes repo ({1}): {2}" -f $lpi.Name, $node.Name, $p) }
        }
    }
}

# 4) {$I ...} include directives --------------------------------------------
$includeDirs = @(
    (Join-Path $RepoRoot 'dep\zNetV2\source'),
    (Join-Path $RepoRoot 'dep\lingofuse'),
    (Join-Path $RepoRoot 'dep\zIPC\source'),
    (Join-Path $RepoRoot 'source')
)
$pasExt = @('.pas', '.lpr', '.inc', '.pp')
$pascalFiles = Get-ChildItem -LiteralPath $RepoRoot -Recurse -File |
    Where-Object { $pasExt -contains $_.Extension.ToLowerInvariant() -and $_.FullName -notlike '*\demos\Temp\*' -and $_.FullName -notlike '*\.git\*' }
foreach ($pf in $pascalFiles) {
    $lines = [System.IO.File]::ReadAllLines($pf.FullName, [System.Text.Encoding]::UTF8)
    for ($i = 0; $i -lt $lines.Length; $i++) {
        foreach ($mm in [regex]::Matches($lines[$i], '\{\$(?:I|INCLUDE)\s+([^}\s]+)\}')) {
            $inc = $mm.Groups[1].Value.Trim('"')
            if ($inc -match '%') { continue }   # format strings such as {$I %s} in code generators
            $stats.includes++
            if ($inc -match '^[A-Za-z]:[\\/]' -or $inc -match '^[\\]{2}') {
                Add-Problem ("{0}:{1}: absolute include path: {2}" -f $pf.Name, ($i + 1), $inc)
                continue
            }
            $candidates = @((Join-Path $pf.DirectoryName $inc))
            foreach ($d in $includeDirs) { $candidates += (Join-Path $d $inc) }
            $found = $false
            foreach ($c in $candidates) {
                $cf = [System.IO.Path]::GetFullPath($c)
                if ((Test-InsideRepo $cf) -and (Test-Path -LiteralPath $cf -PathType Leaf)) { $found = $true; break }
            }
            if (-not $found) {
                Add-Problem ("{0}:{1}: include not found inside repo: {2}" -f $pf.Name, ($i + 1), $inc)
            }
        }
    }
}

# 5) Absolute path scan in build inputs and docs ------------------------------
$driveRe = '(?<![A-Za-z0-9_])[A-Za-z]:[\\/]'
$uncRe = '[\\]{2}[A-Za-z0-9._-]+[\\]'
$scanTargets = New-Object System.Collections.Generic.List[string]
foreach ($rel in @('build.ps1', 'build.cmd', 'demos\pmmake.pms', '.gitignore')) {
    $p = Get-RepoFullPath $rel
    if (Test-Path -LiteralPath $p -PathType Leaf) { $scanTargets.Add($p) }
}
$scanFiles = @()
$codeExt = @('.lpi', '.lpr', '.pas', '.lfm', '.inc', '.ps1')
$scanFiles += @(Get-ChildItem -LiteralPath (Join-Path $RepoRoot 'demos') -Recurse -File |
    Where-Object { $codeExt -contains $_.Extension.ToLowerInvariant() -and $_.FullName -notlike '*\Temp\*' })
$scanFiles += @(Get-ChildItem -LiteralPath (Join-Path $RepoRoot 'source') -File |
    Where-Object { $_.Extension.ToLowerInvariant() -eq '.pas' })
$scanFiles += @(Get-ChildItem -LiteralPath (Join-Path $RepoRoot 'docs') -Recurse -File |
    Where-Object { $_.Extension.ToLowerInvariant() -eq '.md' })
$scriptsDir = Join-Path $RepoRoot 'scripts'
if (Test-Path -LiteralPath $scriptsDir -PathType Container) {
    $scanFiles += @(Get-ChildItem -LiteralPath $scriptsDir -Recurse -File |
        Where-Object { @('.ps1', '.cmd', '.sh') -contains $_.Extension.ToLowerInvariant() })
}
$scanFiles += @(Get-ChildItem -LiteralPath $RepoRoot -File |
    Where-Object { @('.md', '.txt') -contains $_.Extension.ToLowerInvariant() })
foreach ($sf in $scanFiles) { $scanTargets.Add($sf.FullName) }
$seen = @{}
foreach ($f in $scanTargets) {
    $key = $f.ToLowerInvariant()
    if ($seen.ContainsKey($key)) { continue }
    $seen[$key] = $true
    $stats.scanned_text_files++
    $lines = [System.IO.File]::ReadAllLines($f, [System.Text.Encoding]::UTF8)
    for ($i = 0; $i -lt $lines.Length; $i++) {
        $line = $lines[$i]
        if ($line -match $driveRe) {
            Add-Problem ("{0}:{1}: drive-letter absolute path: {2}" -f $f.Substring($RepoRoot.Length + 1), ($i + 1), $line.Trim())
            continue
        }
        $isPascal = @('.pas', '.lpr', '.inc', '.lfm') -contains [System.IO.Path]::GetExtension($f).ToLowerInvariant()
        if ((-not $isPascal) -and ($line -match $uncRe)) {
            Add-Problem ("{0}:{1}: UNC path: {2}" -f $f.Substring($RepoRoot.Length + 1), ($i + 1), $line.Trim())
        }
    }
}

Write-Host ("repo: {0}" -f $RepoRoot)
Write-Host ("required files : {0}" -f $stats.required_files)
Write-Host ("pmmake paths   : {0}" -f $stats.pms_paths)
Write-Host ("lpi files/paths: {0} / {1}" -f $stats.lpi_files, $stats.lpi_paths)
Write-Host ("include checks : {0}" -f $stats.includes)
Write-Host ("text files scan: {0}" -f $stats.scanned_text_files)
if ($problems.Count -eq 0) {
    Write-Host 'RESULT  SELF-CONTAINED: PASS (0 problems)'
    exit 0
}
Write-Host ("RESULT  SELF-CONTAINED: FAIL ({0} problem(s))" -f $problems.Count)
$problems | Select-Object -First 40 | ForEach-Object { Write-Host ("  - {0}" -f $_) }
exit 1