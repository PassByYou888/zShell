#requires -Version 5.1
<#
.SYNOPSIS
  End-to-end test for symmetric zShell file exchange over LingoFuse (TCP).

.DESCRIPTION
  Starts lf_shell_server (GPU-side role) and lf_shell_client (agent-side role)
  as two real processes and verifies four file paths:

    agent  -> GPU   : client --send (one-operand form, remote name = local name)
    GPU    -> agent : client --recv (pull from server cwd)
    GPU    -> agent : server console "send" -> client reverse app (--local-app)
    agent  -> GPU   : server console "recv" <- client reverse app

  Every received file is compared with its source using SHA-256.
  The test is self-contained: it creates its temporary work folders and random
  binary payloads (including bytes 0..255) and does not touch the repository.

.PARAMETER OutDir
  Directory that contains lf_shell_server.exe and lf_shell_client.exe
  (default: %TEMP%\zshell_build).

.PARAMETER Port
  Loopback TCP port; default picks a free-ish value from the process id.
#>
param(
    [string]$OutDir = '',
    [int]$Port = 0
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ([string]::IsNullOrWhiteSpace($OutDir)) {
    $OutDir = Join-Path ([System.IO.Path]::GetTempPath()) 'zshell_build'
}
$serverExe = Join-Path $OutDir 'lf_shell_server.exe'
$clientExe = Join-Path $OutDir 'lf_shell_client.exe'
if (-not (Test-Path -LiteralPath $serverExe -PathType Leaf) -or
    -not (Test-Path -LiteralPath $clientExe -PathType Leaf)) {
    Write-Host ("[fail ] missing lf_shell_server.exe / lf_shell_client.exe in {0}" -f $OutDir)
    exit 2
}
if ($Port -le 0) {
    $Port = 19000 + ($PID % 1000)
}
$addr = "127.0.0.1:$Port"
$root = Join-Path ([System.IO.Path]::GetTempPath()) ("zshell-lf-file-exchange-" + [Guid]::NewGuid().ToString('N').Substring(0, 8))
$gpuDir = Join-Path $root 'gpu'
$agentDir = Join-Path $root 'agent'
New-Item -ItemType Directory -Force -Path $gpuDir, $agentDir | Out-Null

function New-RandomBinary {
    param([string]$Path, [int]$Length)
    $buf = New-Object byte[] $Length
    for ($i = 0; $i -lt 256; $i++) { $buf[$i] = [byte]$i }
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try {
        if ($Length -gt 256) {
            $rest = New-Object byte[] ($Length - 256)
            $rng.GetBytes($rest)
            [Array]::Copy($rest, 0, $buf, 256, $rest.Length)
        }
    }
    finally { $rng.Dispose() }
    [System.IO.File]::WriteAllBytes($Path, $buf)
}

function Get-Sha256 {
    param([string]$Path)
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
}

$failures = New-Object System.Collections.Generic.List[string]
function Assert-True {
    param([bool]$Condition, [string]$Name)
    if ($Condition) {
        Write-Host ("PASS  {0}" -f $Name)
    }
    else {
        Write-Host ("FAIL  {0}" -f $Name)
        $failures.Add($Name) | Out-Null
    }
}

function Assert-SameHash {
    param([string]$ExpectedPath, [string]$ActualPath, [string]$Name)
    if (-not (Test-Path -LiteralPath $ActualPath -PathType Leaf)) {
        Assert-True $false ("{0} (missing {1})" -f $Name, $ActualPath)
        return
    }
    Assert-True ((Get-Sha256 $ExpectedPath) -eq (Get-Sha256 $ActualPath)) $Name
}

$agentInput = Join-Path $agentDir 'agent_input.bin'
$agentSendSrc = Join-Path $root 'agent_to_gpu_src.bin'
$gpuResult = Join-Path $gpuDir 'gpu_result.bin'
New-RandomBinary $agentInput (40000 + (Get-Random -Minimum 0 -Maximum 20000))
New-RandomBinary $agentSendSrc (30000 + (Get-Random -Minimum 0 -Maximum 20000))
New-RandomBinary $gpuResult (50000 + (Get-Random -Minimum 0 -Maximum 20000))

$clientOut = Join-Path $root 'client.out'
$clientErr = Join-Path $root 'client.err'

function Read-SharedText {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return '' }
    $fs = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
    try {
        $sr = New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8)
        return $sr.ReadToEnd()
    }
    finally { $fs.Dispose() }
}

# Server stdin/stdout/stderr are kept open through .NET Process so console commands
# are sent only after the client has finished its own --send/--recv calls and is
# holding the connection (--hold-ms). Overlapping an outbound server call with an
# inbound client call on the same LingoFuse connection is avoided on purpose.
$serverPsi = New-Object System.Diagnostics.ProcessStartInfo
$serverPsi.FileName = $serverExe
$serverPsi.Arguments = ('--listen "{0}" --advert "{0}" --cwd "{1}" --run-ms 30000 --peer-wait-ms 10000' -f $addr, $gpuDir)
$serverPsi.WorkingDirectory = $root
$serverPsi.UseShellExecute = $false
$serverPsi.CreateNoWindow = $true
$serverPsi.RedirectStandardInput = $true
$serverPsi.RedirectStandardOutput = $true
$serverPsi.RedirectStandardError = $true
$server = New-Object System.Diagnostics.Process
$server.StartInfo = $serverPsi
$null = $server.Start()
Start-Sleep -Milliseconds 500

$client = Start-Process -FilePath $clientExe -WorkingDirectory $root -PassThru -NoNewWindow `
    -ArgumentList @('--endpoint', $addr, '--ping',
        '--send', 'agent_to_gpu_src.bin',
        '--recv', 'gpu_result.bin', 'agent\client_got_result.bin',
        '--local-app', 'ZShellPeer', '--local-dir', 'agent', '--hold-ms', '8000') `
    -RedirectStandardOutput $clientOut -RedirectStandardError $clientErr
# Windows PowerShell 5.1: cache the process handle so ExitCode is readable after exit.
$null = $client.Handle

# Wait until the client prints "[hold] serving local app" (its own actions are done).
$clientReady = $false
for ($i = 0; $i -lt 200; $i++) {
    if ((Read-SharedText $clientOut) -match '\[hold\] serving local app') { $clientReady = $true; break }
    if ($client.HasExited) { break }
    Start-Sleep -Milliseconds 100
}
Assert-True $clientReady 'client reaches hold window before server console acts'

$consoleLines = @(
    'send gpu_result.bin agent_received.bin',
    'recv agent_input.bin agent_pulled.bin',
    'peers',
    'help',
    'quit'
)
$consoleText = ($consoleLines -join "`r`n") + "`r`n"
Set-Content -LiteralPath (Join-Path $root 'server_stdin.txt') -Value $consoleText -Encoding ASCII -NoNewline
# .NET's StandardInput StreamWriter may prepend a UTF-8 BOM on first write; the server
# strips it, so writing through the writer directly exercises that BOM tolerance.
$server.StandardInput.Write($consoleText)
$server.StandardInput.Flush()
$server.StandardInput.Close()

$null = $server.WaitForExit(40000)
$serverExited = $server.HasExited
$serverCode = if ($serverExited) { $server.ExitCode } else { -1 }
$sOut = $server.StandardOutput.ReadToEnd()
$sErr = $server.StandardError.ReadToEnd()
if (-not $serverExited) { try { $server.Kill() } catch { } }
Set-Content -LiteralPath (Join-Path $root 'server.out') -Value $sOut -Encoding UTF8
Set-Content -LiteralPath (Join-Path $root 'server.err') -Value $sErr -Encoding UTF8

$null = $client.WaitForExit(40000)
$clientExited = $client.HasExited
$clientCode = $client.ExitCode
Write-Host ("[info ] server exited={0} code={1}; client exited={2} code={3}" -f $serverExited, $serverCode, $clientExited, $clientCode)
Assert-True ($serverExited -and ($serverCode -eq 0)) 'lf server exits cleanly after console quit'
Assert-True ($clientExited -and ($clientCode -eq 0)) 'lf client exits cleanly with exit code 0'

$cOut = Read-SharedText $clientOut
Assert-True ($sOut -match '\[peers\] peer-app="ZShellPeer" available=True') 'server sees client reverse app ZShellPeer'
Assert-True ($sOut -match '\[send\] gpu_result\.bin -> agent_received\.bin') 'server console send -> client reverse app'
Assert-True ($sOut -match '\[recv\] agent_input\.bin -> agent_pulled\.bin') 'server console recv <- client reverse app'
Assert-True ($cOut -match '\[local-app\] name="ZShellPeer" active=True') 'client publishes reverse file endpoint'
Assert-True ($cOut -match '\[send\] agent_to_gpu_src\.bin -> agent_to_gpu_src\.bin') 'client --send one-operand form (default remote name)'
Assert-True ($cOut -match '\[recv\] gpu_result\.bin -> .*client_got_result\.bin') 'client --recv from server'
Assert-True ($cOut -match '\[hold\] done local_calls=') 'client holds connection to serve reverse app'

Assert-SameHash $agentSendSrc (Join-Path $gpuDir 'agent_to_gpu_src.bin') 'agent -> GPU (client --send) SHA-256'
Assert-SameHash $gpuResult (Join-Path $agentDir 'client_got_result.bin') 'GPU -> agent (client --recv) SHA-256'
Assert-SameHash $gpuResult (Join-Path $agentDir 'agent_received.bin') 'GPU -> agent (server console send) SHA-256'
Assert-SameHash $agentInput (Join-Path $gpuDir 'agent_pulled.bin') 'agent -> GPU (server console recv) SHA-256'

Write-Host ''
if ($failures.Count -eq 0) {
    Write-Host 'RESULT  lf file exchange: PASS'
    try { Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue } catch { }
    exit 0
}
else {
    Write-Host ("RESULT  lf file exchange: FAIL ({0})" -f $failures.Count)
    Write-Host ("logs kept in {0}" -f $root)
    exit 1
}