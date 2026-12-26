#requires -Version 5.1
<#
.SYNOPSIS
  End-to-end test for zShell MCP gateway + Z-AgentHub MCP backend.

.DESCRIPTION
  Starts real processes:
    1. lf_shell_server.exe  - remote zShell node over LingoFuse TCP
    2. lf_shell_mcp.exe     - zShell MCP gateway (Streamable HTTP on /mcp)
    3. Z-AgentHub hub_server.py - our own Z-AgentHub backend, configured with
       sources.mcp_servers=[{id:"zshell", transport:"http", url:<gateway>}]
  Then verifies:
    * MCP initialize / notifications / tools/list / tools/call over HTTP
    * Bearer token rejection, unknown tool, malformed JSON
    * zshell_ping / zshell_exec / zshell_put_file / zshell_get_file / list_jobs
    * stdio transport (newline-delimited JSON-RPC)
    * Z-AgentHub /mcp exposes mcp__zshell__* tools and proxies calls through
      the Hub to zShell, including file upload + download with SHA-256 match.

  Requires: build.ps1 already produced lf_shell_server.exe and lf_shell_mcp.exe
  in -OutDir, and a local Z-AgentHub checkout (-AgentHubDir) with Python.

.PARAMETER OutDir
  Directory containing lf_shell_server.exe and lf_shell_mcp.exe.

.PARAMETER AgentHubDir
  Path to a Z-AgentHub checkout. Can also be set via Z_AGENTHUB_DIR.

.PARAMETER PythonExe
  Python 3 executable. Defaults to Z_AGENTHUB_PYTHON, python on PATH, or the
  python.exe under the system drive Python* folders.

.PARAMETER PortBase
  Base TCP port for server / MCP gateway / AgentHub (default derives from PID).

.PARAMETER KeepWork
  Keep the temporary test directory and logs after the run.

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File scripts\test-mcp-agenthub.ps1 -OutDir .\bin -AgentHubDir ..\..\Z-AgentHub
#>
param(
    [string]$OutDir = '',
    [string]$AgentHubDir = '',
    [string]$PythonExe = '',
    [int]$PortBase = 0,
    [switch]$KeepWork
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$RepoRoot = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
if ([string]::IsNullOrWhiteSpace($OutDir)) {
    $OutDir = Join-Path ([System.IO.Path]::GetTempPath()) 'zshell_build'
}
$OutDir = [System.IO.Path]::GetFullPath($OutDir)

function Resolve-Python {
    param([string]$Hint)
    $cands = New-Object System.Collections.Generic.List[string]
    if (-not [string]::IsNullOrWhiteSpace($Hint)) { $cands.Add($Hint) }
    if (-not [string]::IsNullOrWhiteSpace($env:Z_AGENTHUB_PYTHON)) { $cands.Add($env:Z_AGENTHUB_PYTHON) }
    $cmd = Get-Command python -ErrorAction SilentlyContinue
    if ($null -ne $cmd) { $cands.Add($cmd.Source) }
    $cmd3 = Get-Command python3 -ErrorAction SilentlyContinue
    if ($null -ne $cmd3) { $cands.Add($cmd3.Source) }
    if (-not [string]::IsNullOrWhiteSpace($env:SystemDrive)) {
        $cands.Add((Join-Path $env:SystemDrive 'Python314\python.exe'))
        $globs = @(Get-ChildItem -Path $env:SystemDrive -Directory -Filter 'Python3*' -ErrorAction SilentlyContinue)
        foreach ($g in $globs) { $cands.Add((Join-Path $g.FullName 'python.exe')) }
    }
    foreach ($c in $cands) {
        if (-not [string]::IsNullOrWhiteSpace($c) -and (Test-Path -LiteralPath $c -PathType Leaf)) { return $c }
    }
    throw 'python.exe not found. Pass -PythonExe <path-to-python.exe>.'
}

if ([string]::IsNullOrWhiteSpace($AgentHubDir)) {
    if (-not [string]::IsNullOrWhiteSpace($env:Z_AGENTHUB_DIR)) {
        $AgentHubDir = $env:Z_AGENTHUB_DIR
    }
    else {
        $guess = Join-Path (Split-Path -Parent $RepoRoot) 'Z-AgentHub'
        if (Test-Path -LiteralPath (Join-Path $guess 'src\hub_server.py') -PathType Leaf) { $AgentHubDir = $guess }
    }
}
if ([string]::IsNullOrWhiteSpace($AgentHubDir) -or -not (Test-Path -LiteralPath (Join-Path $AgentHubDir 'src\hub_server.py') -PathType Leaf)) {
    throw 'Z-AgentHub checkout not found. Pass -AgentHubDir <dir> or set Z_AGENTHUB_DIR.'
}
$AgentHubDir = [System.IO.Path]::GetFullPath($AgentHubDir)
$PythonExe = Resolve-Python $PythonExe

foreach ($exe in @('lf_shell_server.exe', 'lf_shell_mcp.exe')) {
    $p = Join-Path $OutDir $exe
    if (-not (Test-Path -LiteralPath $p -PathType Leaf)) {
        throw ("missing {0} in OutDir. Build it first: build.ps1 -OutDir <dir> -Demo lf_shell_server,lf_shell_mcp" -f $exe)
    }
}

if ($PortBase -le 0) {
    $PortBase = 21000 + (($PID % 1000) * 4)
}
$ServerPort = $PortBase
$McpPort = $PortBase + 1
$HubPort = $PortBase + 2
$McpToken = 'mcp-test-token-' + ($PID % 10000)
$HubToken = 'hub-test-token-' + ($PID % 10000)

$WorkId = [Guid]::NewGuid().ToString('N').Substring(0, 8)
$Work = Join-Path ([System.IO.Path]::GetTempPath()) ('zshell-mcp-test-' + $WorkId)
New-Item -ItemType Directory -Force -Path $Work | Out-Null
$RemoteDir = Join-Path $Work 'remote'
$DownloadDir = Join-Path $Work 'downloads'
$HubWs = Join-Path $Work 'hub_ws'
New-Item -ItemType Directory -Force -Path $RemoteDir, $DownloadDir, $HubWs | Out-Null

$script:Pass = 0
$script:Fail = 0
$script:FailLines = New-Object System.Collections.Generic.List[string]

function Check {
    param([string]$Name, [bool]$Cond, [string]$Detail = '')
    if ($Cond) {
        $script:Pass++
        Write-Host ('PASS  ' + $Name)
    }
    else {
        $script:Fail++
        $line = $Name + $(if ($Detail) { '  [' + $Detail + ']' } else { '' })
        $script:FailLines.Add($line)
        Write-Host ('FAIL  ' + $line)
    }
}

function Read-SharedText {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return '' }
    $share = [System.IO.FileShare]::ReadWrite -bor [System.IO.FileShare]::Delete
    $fs = New-Object System.IO.FileStream($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, $share)
    try {
        $sr = New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8, $true)
        try { return $sr.ReadToEnd() } finally { $sr.Close() }
    }
    finally { $fs.Close() }
}

function Wait-FileMatch {
    param([string]$Path, [string]$Pattern, [int]$TimeoutSec = 20)
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    while ((Get-Date) -lt $deadline) {
        try {
            $txt = Read-SharedText $Path
            if ($txt -match $Pattern) { return $true }
        }
        catch { }
        Start-Sleep -Milliseconds 150
    }
    return $false
}

function Invoke-HttpJson {
    param(
        [string]$Method,
        [string]$Url,
        [string]$Token = '',
        [object]$Payload = $null,
        [string]$RawBody = '',
        [int]$TimeoutSec = 120
    )
    $req = [System.Net.HttpWebRequest]::Create($Url)
    $req.Method = $Method
    $req.Timeout = $TimeoutSec * 1000
    $req.ReadWriteTimeout = $TimeoutSec * 1000
    if (-not [string]::IsNullOrWhiteSpace($Token)) {
        $req.Headers.Add('Authorization', 'Bearer ' + $Token)
    }
    $bodyText = ''
    if ($null -ne $Payload) {
        $bodyText = ($Payload | ConvertTo-Json -Depth 30 -Compress)
    }
    elseif (-not [string]::IsNullOrWhiteSpace($RawBody)) {
        $bodyText = $RawBody
    }
    if ($Method -ne 'GET') {
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($bodyText)
        $req.ContentType = 'application/json'
        $req.Accept = 'application/json, text/event-stream'
        $req.ContentLength = $bytes.Length
        $stream = $req.GetRequestStream()
        try { $stream.Write($bytes, 0, $bytes.Length) } finally { $stream.Close() }
    }
    $status = 0
    $respText = ''
    try {
        $resp = $req.GetResponse()
        try {
            $status = [int]$resp.StatusCode
            $reader = New-Object System.IO.StreamReader($resp.GetResponseStream(), [System.Text.Encoding]::UTF8)
            try { $respText = $reader.ReadToEnd() } finally { $reader.Close() }
        }
        finally { $resp.Close() }
    }
    catch [System.Net.WebException] {
        $webResp = $_.Exception.Response
        if ($null -eq $webResp) {
            throw
        }
        try {
            $status = [int]$webResp.StatusCode
            $reader = New-Object System.IO.StreamReader($webResp.GetResponseStream(), [System.Text.Encoding]::UTF8)
            try { $respText = $reader.ReadToEnd() } finally { $reader.Close() }
        }
        finally { $webResp.Close() }
    }
    $parsed = $null
    if (-not [string]::IsNullOrWhiteSpace($respText)) {
        try { $parsed = $respText | ConvertFrom-Json } catch { $parsed = $null }
    }
    return [pscustomobject]@{ Status = $status; Body = $respText; Json = $parsed }
}

function Mcp-Post {
    param([string]$Url, [string]$Token, [object]$Payload, [int]$TimeoutSec = 120)
    return Invoke-HttpJson -Method 'POST' -Url $Url -Token $Token -Payload $Payload -TimeoutSec $TimeoutSec
}

function Call-McpTool {
    param([string]$Url, [string]$Token, [string]$Name, [object]$Arguments, [int]$Id = 10, [int]$TimeoutSec = 120)
    $payload = @{
        jsonrpc = '2.0'
        id = $Id
        method = 'tools/call'
        params = @{ name = $Name; arguments = $Arguments }
    }
    return Mcp-Post -Url $Url -Token $Token -Payload $payload -TimeoutSec $TimeoutSec
}

function Get-DirectToolJson {
    param($Resp)
    $res = $Resp.Json.result
    if ($null -eq $res) { return $null }
    $txt = $res.content[0].text
    try { return ($txt | ConvertFrom-Json) } catch { return $null }
}

function Get-HubInnerJson {
    param($Resp)
    $res = $Resp.Json.result
    if ($null -eq $res) { return $null }
    $outerText = $res.content[0].text
    try {
        $outer = $outerText | ConvertFrom-Json
        if ($null -ne $outer.result) {
            return ($outer.result | ConvertFrom-Json)
        }
    }
    catch { }
    return $null
}

function Get-Sha256Hex {
    param([string]$Path)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $fs = [System.IO.File]::OpenRead($Path)
        try {
            $hash = $sha.ComputeHash($fs)
        }
        finally { $fs.Close() }
    }
    finally { $sha.Dispose() }
    return ([BitConverter]::ToString($hash) -replace '-', '').ToLowerInvariant()
}

$serverProc = $null
$mcpProc = $null
$hubProc = $null
$stdioProc = $null
$serverOut = Join-Path $Work 'server.out'
$serverErr = Join-Path $Work 'server.err'
$mcpOut = Join-Path $Work 'mcp.out'
$mcpErr = Join-Path $Work 'mcp.err'
$hubOut = Join-Path $Work 'hub.out'
$hubErr = Join-Path $Work 'hub.err'
$mcpUrl = 'http://127.0.0.1:' + $McpPort + '/mcp'
$healthUrl = 'http://127.0.0.1:' + $McpPort + '/health'
$hubBase = 'http://127.0.0.1:' + $HubPort
$hubMcp = $hubBase + '/mcp'

try {
    Write-Host ('work dir : ' + $Work)
    Write-Host ('out dir  : ' + $OutDir)
    Write-Host ('agenthub : ' + $AgentHubDir)

    # 1) Remote LingoFuse zShell node --------------------------------------
    $serverProc = Start-Process -FilePath (Join-Path $OutDir 'lf_shell_server.exe') -PassThru -WindowStyle Hidden `
        -ArgumentList @('--listen', ('127.0.0.1:' + $ServerPort), '--advert', ('127.0.0.1:' + $ServerPort),
                        '--password', 'mcp-lf-pass', '--cwd', $RemoteDir, '--run-ms', '150000') `
        -RedirectStandardOutput $serverOut -RedirectStandardError $serverErr
    Check 'server: LingoFuse zShell node ready' (Wait-FileMatch $serverOut '\[ready\] zShell LingoFuse server' 20) 'server.out'

    # 2) zShell MCP gateway (Streamable HTTP) ------------------------------
    $mcpProc = Start-Process -FilePath (Join-Path $OutDir 'lf_shell_mcp.exe') -PassThru -WindowStyle Hidden `
        -ArgumentList @('--endpoint', ('127.0.0.1:' + $ServerPort), '--password', 'mcp-lf-pass',
                        '--session', 'mcp', '--download-dir', $DownloadDir,
                        '--http', ('127.0.0.1:' + $McpPort), '--token', $McpToken, '--run-ms', '140000') `
        -RedirectStandardOutput $mcpOut -RedirectStandardError $mcpErr
    Check 'gateway: MCP HTTP server ready' (Wait-FileMatch $mcpErr '\[ready\] zShell MCP http=' 20) 'mcp.err'

    # --- direct MCP HTTP protocol checks ---------------------------------
    $r = Invoke-HttpJson -Method 'GET' -Url $healthUrl
    Check 'mcp http: GET /health ok' ($r.Status -eq 200 -and $r.Json.ok -eq $true -and $r.Json.tools -eq 6) ('status=' + $r.Status)

    $initPayload = @{ jsonrpc = '2.0'; id = 1; method = 'initialize'; params = @{ protocolVersion = '2025-06-18'; capabilities = @{}; clientInfo = @{ name = 'zshell-test'; version = '1.0' } } }
    $r = Mcp-Post -Url $mcpUrl -Token '' -Payload $initPayload
    Check 'mcp auth: missing token -> 401' ($r.Status -eq 401) ('status=' + $r.Status)

    $r = Mcp-Post -Url $mcpUrl -Token 'wrong-token' -Payload $initPayload
    Check 'mcp auth: wrong token -> 401' ($r.Status -eq 401) ('status=' + $r.Status)

    $r = Mcp-Post -Url $mcpUrl -Token $McpToken -Payload $initPayload
    Check 'mcp initialize: protocol + serverInfo' ($r.Status -eq 200 -and $r.Json.result.protocolVersion -eq '2025-06-18' -and $r.Json.result.serverInfo.name -eq 'zshell-mcp') ('status=' + $r.Status)

    $r = Mcp-Post -Url $mcpUrl -Token $McpToken -Payload @{ jsonrpc = '2.0'; method = 'notifications/initialized'; params = @{} }
    Check 'mcp notifications/initialized -> 202 empty' ($r.Status -eq 202 -and $r.Body -eq '') ('status=' + $r.Status)

    $r = Mcp-Post -Url $mcpUrl -Token $McpToken -Payload @{ jsonrpc = '2.0'; id = 2; method = 'tools/list' }
    $toolNames = @()
    if ($null -ne $r.Json.result) { $toolNames = @($r.Json.result.tools | ForEach-Object { $_.name }) }
    $expected = @('zshell_ping', 'zshell_exec', 'zshell_put_file', 'zshell_get_file', 'zshell_list_jobs', 'zshell_kill_job')
    $missing = @($expected | Where-Object { $toolNames -notcontains $_ })
    Check 'mcp tools/list: six zShell tools' ($r.Status -eq 200 -and $missing.Count -eq 0 -and $toolNames.Count -eq 6) ('got=' + ($toolNames -join ','))

    $r = Mcp-Post -Url $mcpUrl -Token $McpToken -RawBody '{"jsonrpc": "2.0", "id": 3, "method": '
    Check 'mcp malformed JSON -> -32700' ($r.Status -eq 200 -and $r.Json.error.code -eq -32700) ('status=' + $r.Status)

    $r = Call-McpTool -Url $mcpUrl -Token $McpToken -Name 'zshell_ping' -Arguments @{} -Id 4
    $pj = Get-DirectToolJson $r
    Check 'tool zshell_ping: ok + service info' ($r.Status -eq 200 -and $r.Json.result.isError -eq $false -and $pj.ok -eq $true -and $pj.info -match 'zShell service') ('text=' + $r.Body.Substring(0, [Math]::Min(180, $r.Body.Length)))

    # File upload -> remote exec -> file download through zShell MCP tools
    $inPath = Join-Path $Work 'mcp_input.bin'
    $outLocal = Join-Path $Work 'mcp_output_got.bin'
    $bytes = New-Object byte[] 512
    for ($i = 0; $i -lt $bytes.Length; $i++) { $bytes[$i] = [byte](($i * 7 + 13) % 256) }
    [System.IO.File]::WriteAllBytes($inPath, $bytes)
    $inHash = Get-Sha256Hex $inPath

    $r = Call-McpTool -Url $mcpUrl -Token $McpToken -Name 'zshell_put_file' -Arguments @{ local_path = $inPath; remote_path = 'mcp_in.bin' } -Id 5
    $uj = Get-DirectToolJson $r
    Check 'tool zshell_put_file: 512 bytes uploaded' ($r.Status -eq 200 -and $r.Json.result.isError -eq $false -and $uj.ok -eq $true -and $uj.bytes -eq 512) ('text=' + $r.Body)

    $jobCmd = Join-Path $Work 'mcp_job.cmd'
    $jobLines = @('@echo off', 'copy /b mcp_in.bin mcp_out.bin >nul', 'echo MCP-REMOTE-OK')
    [System.IO.File]::WriteAllLines($jobCmd, $jobLines, [System.Text.Encoding]::ASCII)
    $r = Call-McpTool -Url $mcpUrl -Token $McpToken -Name 'zshell_put_file' -Arguments @{ local_path = $jobCmd; remote_path = 'mcp_job.cmd' } -Id 6
    Check 'tool zshell_put_file: batch job uploaded' ($r.Status -eq 200 -and $r.Json.result.isError -eq $false) ('text=' + $r.Body)

    $r = Call-McpTool -Url $mcpUrl -Token $McpToken -Name 'zshell_exec' -Arguments @{ command = 'cmd /c mcp_job.cmd'; timeout_s = 30 } -Id 7
    $ej = Get-DirectToolJson $r
    Check 'tool zshell_exec: remote cmd exit 0 + stdout' ($r.Status -eq 200 -and $r.Json.result.isError -eq $false -and $ej.ok -eq $true -and $ej.exit_code -eq 0 -and $ej.stdout -match 'MCP-REMOTE-OK') ('text=' + $r.Body)

    $r = Call-McpTool -Url $mcpUrl -Token $McpToken -Name 'zshell_get_file' -Arguments @{ remote_path = 'mcp_out.bin'; local_path = $outLocal } -Id 8
    $gj = Get-DirectToolJson $r
    $outHash = ''
    if (Test-Path -LiteralPath $outLocal -PathType Leaf) { $outHash = Get-Sha256Hex $outLocal }
    Check 'tool zshell_get_file: downloaded bytes SHA-256 match' ($r.Status -eq 200 -and $r.Json.result.isError -eq $false -and $gj.ok -eq $true -and $outHash -eq $inHash) ('got=' + $outHash)

    $r = Call-McpTool -Url $mcpUrl -Token $McpToken -Name 'zshell_list_jobs' -Arguments @{} -Id 9
    $lj = Get-DirectToolJson $r
    Check 'tool zshell_list_jobs: lists remote job' ($r.Json.result.isError -eq $false -and $lj.ok -eq $true -and $lj.jobs -match 'job-1') ('text=' + $r.Body)

    $r = Call-McpTool -Url $mcpUrl -Token $McpToken -Name 'zshell_exec' -Arguments @{ command = 'cmd /c exit /b 7'; timeout_s = 20 } -Id 10
    $xj = Get-DirectToolJson $r
    Check 'tool zshell_exec: non-zero exit reported as ok=false' ($r.Status -eq 200 -and $r.Json.result.isError -eq $false -and $xj.ok -eq $false -and $xj.exit_code -eq 7) ('text=' + $r.Body)

    $r = Call-McpTool -Url $mcpUrl -Token $McpToken -Name 'no_such_tool' -Arguments @{} -Id 11
    Check 'tool unknown: isError=true' ($r.Status -eq 200 -and $r.Json.result.isError -eq $true) ('text=' + $r.Body)

    # --- stdio transport --------------------------------------------------
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = Join-Path $OutDir 'lf_shell_mcp.exe'
    $psi.Arguments = '--endpoint 127.0.0.1:' + $ServerPort + ' --password mcp-lf-pass --session mcpstdio --stdio'
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
    $psi.StandardErrorEncoding = [System.Text.Encoding]::UTF8
    $stdioProc = [System.Diagnostics.Process]::Start($psi)
    $stdioIn = @(
        '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"stdio-test","version":"1"}}}',
        '{"jsonrpc":"2.0","method":"notifications/initialized","params":{}}',
        '{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}',
        '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"zshell_ping","arguments":{}}}'
    )
    $stdinText = ($stdioIn -join "`n") + "`n"
    $stdinBytes = [System.Text.Encoding]::UTF8.GetBytes($stdinText)
    $stdinStream = $stdioProc.StandardInput.BaseStream
    $stdinStream.Write($stdinBytes, 0, $stdinBytes.Length)
    $stdinStream.Flush()
    $stdioProc.StandardInput.Close()
    $stdioOut = $stdioProc.StandardOutput.ReadToEnd()
    $stdioErr = $stdioProc.StandardError.ReadToEnd()
    $stdioProc.WaitForExit(20000) | Out-Null
    $stdioLines = @($stdioOut -split "`r?`n" | Where-Object { $_.Trim() -ne '' })
    $stdioOk = ($stdioLines.Count -eq 3)
    $stdioInit = $false
    $stdioTools = $false
    $stdioPing = $false
    foreach ($l in $stdioLines) {
        try {
            $o = $l | ConvertFrom-Json
            if ($o.id -eq 1 -and $o.result.serverInfo.name -eq 'zshell-mcp') { $stdioInit = $true }
            if ($o.id -eq 2 -and @($o.result.tools).Count -eq 6) { $stdioTools = $true }
            if ($o.id -eq 3 -and $o.result.isError -eq $false) {
                $txt = $o.result.content[0].text | ConvertFrom-Json
                if ($txt.ok -eq $true) { $stdioPing = $true }
            }
        }
        catch { }
    }
    Check 'stdio: 3 JSON-RPC responses on stdout only' ($stdioOk -and $stdioInit -and $stdioTools -and $stdioPing) ('lines=' + $stdioLines.Count + ' init=' + $stdioInit + ' tools=' + $stdioTools + ' ping=' + $stdioPing + ' out=' + $stdioOut.Substring(0, [Math]::Min(300, $stdioOut.Length)))

    # --- Z-AgentHub backend with zShell MCP server registered -------------
    $hubCfgSrc = Join-Path $AgentHubDir 'z_agenthub.json'
    $hubCfg = [System.IO.File]::ReadAllText($hubCfgSrc, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
    $hubCfg.workspace = $HubWs
    $hubCfg.deployment.host = '127.0.0.1'
    $hubCfg.deployment.port = $HubPort
    $hubCfg.deployment.auth = @{
        enabled = $true
        tokens = @(
            @{ token = $HubToken; user = 'admin'; role = 'admin'; tenant = 'default' },
            @{ token = ('viewer-' + $HubToken); user = 'viewer'; role = 'viewer'; tenant = 'default' }
        )
    }
    $hubCfg.context.memory_file = Join-Path $HubWs '.z_agenthub\memory.jsonl'
    $hubCfg.context.plan_file = Join-Path $HubWs '.z_agenthub\plan.json'
    $hubCfg.context.audit_file = Join-Path $HubWs '.z_agenthub\audit.jsonl'
    $hubCfg.evaluation.trace_file = Join-Path $HubWs '.z_agenthub\traces.jsonl'
    $hubCfg.evaluation.report_dir = Join-Path $HubWs '.z_agenthub\reports'
    if ($null -eq $hubCfg.sources) {
        $hubCfg | Add-Member -NotePropertyName sources -NotePropertyValue ([pscustomobject]@{})
    }
    $mcpServerCfg = @{
        id = 'zshell'
        language = 'pascal'
        transport = 'http'
        url = $mcpUrl
        headers = @{ Authorization = ('Bearer ' + $McpToken) }
        risk = 'execute'
        timeout_s = 90
    }
    $hubCfg.sources | Add-Member -NotePropertyName mcp_servers -NotePropertyValue @($mcpServerCfg) -Force
    $hubCfgPath = Join-Path $Work 'agenthub.zshell.json'
    $hubJsonText = $hubCfg | ConvertTo-Json -Depth 40
    [System.IO.File]::WriteAllText($hubCfgPath, $hubJsonText, (New-Object System.Text.UTF8Encoding($false)))

    $hubScript = Join-Path $AgentHubDir 'src\hub_server.py'
    $hubProc = Start-Process -FilePath $PythonExe -PassThru -WindowStyle Hidden `
        -ArgumentList @('-X', 'utf8', $hubScript, '--config', $hubCfgPath, '--quiet') `
        -RedirectStandardOutput $hubOut -RedirectStandardError $hubErr -WorkingDirectory $AgentHubDir

    $hubUp = $false
    $hubDeadline = (Get-Date).AddSeconds(30)
    while ((Get-Date) -lt $hubDeadline) {
        try {
            $hr = Invoke-HttpJson -Method 'GET' -Url ($hubBase + '/api/health') -Token $HubToken -TimeoutSec 5
            if ($hr.Status -eq 200 -and $hr.Json.ok -eq $true) { $hubUp = $true; break }
        }
        catch { }
        Start-Sleep -Milliseconds 400
    }
    $hubErrTail = ''
    try { $hubErrTail = Read-SharedText $hubErr } catch { $hubErrTail = '' }
    Check 'agenthub: hub HTTP server up with auth' ($hubUp) ('stderr=' + $hubErrTail.Substring(0, [Math]::Min(200, $hubErrTail.Length)))

    if ($hubUp) {
        $hr = Invoke-HttpJson -Method 'GET' -Url ($hubBase + '/api/tools') -Token $HubToken
        $apiTools = @()
        if ($null -ne $hr.Json -and $null -ne $hr.Json.tools) { $apiTools = @($hr.Json.tools | ForEach-Object { $_.name }) }
        $suffixes = @('exec', 'get_file', 'kill_job', 'list_jobs', 'ping', 'put_file')
        $missingHub = @()
        foreach ($s in $suffixes) {
            $n = 'mcp__zshell__zshell_' + $s
            if ($apiTools -notcontains $n) { $missingHub += $n }
        }
        Check 'agenthub /api/tools: registers six mcp__zshell__* tools' ($hr.Status -eq 200 -and $missingHub.Count -eq 0) ('missing=' + ($missingHub -join ','))

        $r = Mcp-Post -Url $hubMcp -Token $HubToken -Payload $initPayload
        Check 'agenthub /mcp initialize: serverInfo z-agenthub' ($r.Status -eq 200 -and $r.Json.result.serverInfo.name -eq 'z-agenthub') ('status=' + $r.Status)

        $r = Mcp-Post -Url $hubMcp -Token $HubToken -Payload @{ jsonrpc = '2.0'; id = 12; method = 'tools/list' }
        $hubToolNames = @($r.Json.result.tools | ForEach-Object { $_.name })
        $missingHub2 = @()
        foreach ($s in $suffixes) {
            $n = 'mcp__zshell__zshell_' + $s
            if ($hubToolNames -notcontains $n) { $missingHub2 += $n }
        }
        Check 'agenthub /mcp tools/list: exposes zShell tools via Hub' ($r.Status -eq 200 -and $missingHub2.Count -eq 0) ('missing=' + ($missingHub2 -join ','))

        $r = Call-McpTool -Url $hubMcp -Token $HubToken -Name 'mcp__zshell__zshell_ping' -Arguments @{} -Id 13
        $hp = Get-HubInnerJson $r
        Check 'agenthub /mcp -> zshell_ping returns remote info' ($r.Status -eq 200 -and $r.Json.result.isError -eq $false -and $null -ne $hp -and $hp.ok -eq $true -and $hp.info -match 'zShell service') ('text=' + $r.Body.Substring(0, [Math]::Min(220, $r.Body.Length)))

        $r = Call-McpTool -Url $hubMcp -Token $HubToken -Name 'mcp__zshell__zshell_exec' -Arguments @{ command = 'echo MCP-VIA-AGENTHUB'; timeout_s = 30 } -Id 14
        $he = Get-HubInnerJson $r
        Check 'agenthub /mcp -> zshell_exec runs remote command' ($r.Status -eq 200 -and $r.Json.result.isError -eq $false -and $null -ne $he -and $he.exit_code -eq 0 -and $he.stdout -match 'MCP-VIA-AGENTHUB') ('text=' + $r.Body.Substring(0, [Math]::Min(240, $r.Body.Length)))

        $hubIn = Join-Path $Work 'hub_input.txt'
        $hubBack = Join-Path $Work 'hub_roundtrip.txt'
        $hubText = 'zshell-via-agenthub-' + $WorkId
        [System.IO.File]::WriteAllText($hubIn, $hubText, (New-Object System.Text.UTF8Encoding($false)))
        $r = Call-McpTool -Url $hubMcp -Token $HubToken -Name 'mcp__zshell__zshell_put_file' -Arguments @{ local_path = $hubIn; remote_path = 'hub_roundtrip.txt' } -Id 15
        $hput = Get-HubInnerJson $r
        Check 'agenthub /mcp -> zshell_put_file uploads' ($r.Status -eq 200 -and $r.Json.result.isError -eq $false -and $null -ne $hput -and $hput.ok -eq $true -and $hput.bytes -eq $hubText.Length) ('text=' + $r.Body)

        $r = Call-McpTool -Url $hubMcp -Token $HubToken -Name 'mcp__zshell__zshell_get_file' -Arguments @{ remote_path = 'hub_roundtrip.txt'; local_path = $hubBack } -Id 16
        $hget = Get-HubInnerJson $r
        $backText = ''
        if (Test-Path -LiteralPath $hubBack -PathType Leaf) { $backText = [System.IO.File]::ReadAllText($hubBack, [System.Text.Encoding]::UTF8) }
        Check 'agenthub /mcp -> zshell_get_file round-trips content' ($r.Status -eq 200 -and $r.Json.result.isError -eq $false -and $null -ne $hget -and $hget.ok -eq $true -and $backText -eq $hubText) ('back=' + $backText)
    }
}
finally {
    foreach ($proc in @($stdioProc, $mcpProc, $serverProc, $hubProc)) {
        if ($null -ne $proc) {
            try {
                if (-not $proc.HasExited) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue }
            }
            catch { }
        }
    }
    $total = $script:Pass + $script:Fail
    Write-Host ''
    Write-Host ('RESULT  pass={0} fail={1} total={2}' -f $script:Pass, $script:Fail, $total)
    if ($script:Fail -eq 0) {
        Write-Host 'RESULT  zshell mcp + agenthub: PASS'
    }
    else {
        Write-Host 'RESULT  zshell mcp + agenthub: FAIL'
        foreach ($fl in $script:FailLines) { Write-Host ('  - ' + $fl) }
    }
    if ($KeepWork -or $script:Fail -gt 0) {
        Write-Host ('work dir kept: ' + $Work)
    }
    else {
        try { Remove-Item -LiteralPath $Work -Recurse -Force -ErrorAction SilentlyContinue } catch { }
    }
}
if ($script:Fail -gt 0) { exit 1 }
exit 0