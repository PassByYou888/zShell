# Z-AgentHub 集成示例：zShell MCP 网关作为 Hub 的外部工具后端

本目录给出把 zShell 接入 Z-AgentHub 后台的最小可运行配置，对应 zShell 的 `source/Z.Shell.MCP.pas` 与 `demos/lf_shell_mcp`。

> Z-AgentHub 是独立仓库，不随 zShell 打包；这里只提供配置与操作说明。完整协议与工具说明见 [docs/mcp-api.md](../../docs/mcp-api.md)。

## 链路

```text
Z-AgentHub 后台 (/mcp, /api/tools)
        │  HttpMCPClient 读取 sources.mcp_servers
        ▼
zShell MCP 网关 http://127.0.0.1:19911/mcp   （lf_shell_mcp.exe 或 lf_remote_studio ⑤ 区）
        │  LingoFuse TCP（接入密码）
        ▼
远程 zShell 节点 lf_shell_server.exe（GPU 执行机）
```

## 文件

- `z_agenthub.zshell.json`：基于 Z-AgentHub 示例配置改写，监听 `127.0.0.1:19251`，演示令牌 `zah-demo-token`，并登记 zShell MCP 服务（`id=zshell`、`url=http://127.0.0.1:19911/mcp`、`Authorization: Bearer mcp-demo-token`、`risk=execute`）。

## 起步步骤

1. 准备三样东西：
   - zShell 构建输出目录（已编译 `lf_shell_server.exe` 与 `lf_shell_mcp.exe`，或直接用 `lf_remote_studio.exe` 的 ⑤ 区）；
   - Z-AgentHub 仓库目录（包含 `src/hub_server.py`）；
   - Python 3 可执行文件。

2. 启动远程 zShell 节点（终端 A）：

```powershell
.\lf_shell_server.exe --listen 127.0.0.1:19898 --advert 127.0.0.1:19898 --password lf-pass-1 --cwd .\work
```

3. 启动 zShell MCP 网关（终端 B）：

```powershell
.\lf_shell_mcp.exe --endpoint 127.0.0.1:19898 --password lf-pass-1 --session mcp --download-dir .\downloads --http 127.0.0.1:19911 --token mcp-demo-token
```

确认输出 `[ready] zShell MCP http="http://127.0.0.1:19911/mcp" tools=6 token=True`。也可以打开 `lf_remote_studio.exe`，在 ⑤ 区填相同端口与令牌后点「启动 MCP 网关」。

4. 启动 Z-AgentHub（终端 C）：

```powershell
python -X utf8 <Z-AgentHub目录>\src\hub_server.py --config integrations\z-agenthub\z_agenthub.zshell.json --quiet
```

配置文件里的 `workspace` 是相对路径 `.`，建议把 `--config` 指向一份复制到 Z-AgentHub 工作目录或其它位置的副本；如果直接传入本目录文件，Hub 的 `.z_agenthub/` 运行数据会落在启动时的工作目录下，请按需调整 `workspace` 与 `context` 路径。

5. 验证 Hub 已把 zShell 注册为工具：

```powershell
$h = @{ Authorization = 'Bearer zah-demo-token' }
Invoke-RestMethod -Uri http://127.0.0.1:19251/api/health -Headers $h
(Invoke-RestMethod -Uri http://127.0.0.1:19251/api/tools -Headers $h).tools |
  Where-Object { $_.name -like 'mcp__zshell__*' } | Select-Object -ExpandProperty name
```

应看到六个工具：`mcp__zshell__zshell_ping`、`mcp__zshell__zshell_exec`、`mcp__zshell__zshell_put_file`、`mcp__zshell__zshell_get_file`、`mcp__zshell__zshell_list_jobs`、`mcp__zshell__zshell_kill_job`。

经 Hub 的 `/mcp` 调用：

```powershell
$body = @{
  jsonrpc = '2.0'; id = 1; method = 'tools/call'
  params = @{ name = 'mcp__zshell__zshell_exec'; arguments = @{ command = 'echo MCP-via-Z-AgentHub'; timeout_s = 30 } }
} | ConvertTo-Json -Depth 8 -Compress
Invoke-RestMethod -Method Post -Uri http://127.0.0.1:19251/mcp -Headers $h -ContentType 'application/json' -Body $body
```

或在 `lf_remote_studio.exe` 的 ⑤ 区点击「列出 MCP 工具」与「经 Z-AgentHub 执行」。

## 自动化验证

不用手工起三个终端，直接运行仓库脚本即可完成上述链路的端到端断言（26 项）：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\test-mcp-agenthub.ps1 `
  -OutDir <zShell输出目录> -AgentHubDir <Z-AgentHub目录> -PythonExe <python.exe>
```

通过时末尾输出 `RESULT  zshell mcp + agenthub: PASS`。

## 安全提醒

- 演示令牌 `mcp-demo-token` / `zah-demo-token` 是公开写在仓库里的本机演示值，部署前必须替换成强随机值，或用 Z-AgentHub 的 `env:` 令牌引用方式注入。
- zShell MCP 网关与 Z-AgentHub 都默认只监听回环地址；HTTP 与 LingoFuse 都不加密。跨机部署应放在 TLS、VPN 或 SSH 隧道之后。
- `zshell_exec` 等价于远程节点账户的 Shell 权限，只应对受信任的调用方与后台开放。