# zShell MCP API 与 Z-AgentHub 后台集成

> 适用版本：`main`（MCP 支持于 2026-12-26 加入）
> 相关文档：[lingofuse-transport.md](lingofuse-transport.md)（LingoFuse 传输与文件收发）、[UI_DESIGN.md](UI_DESIGN.md)（图形界面）、[verification.md](verification.md)（实测记录）
> 随仓配置示例：[integrations/z-agenthub/README.md](../integrations/z-agenthub/README.md)

## 1. 目标与总体架构

zShell 现在自带一个原生 **MCP（Model Context Protocol）网关**：把远程 zShell 节点（`lf_shell_server` 或内嵌同一套执行能力的 `lf_remote_studio`）的远程执行与文件收发能力，暴露为标准 MCP 工具。任何支持 MCP 的客户端都可以用标准 JSON-RPC 2.0 调用它；同时，zShell 可以直接挂到我们自己的 **Z-AgentHub** 后台：由 Z-AgentHub 通过 `sources.mcp_servers` 把 zShell 注册为外部 MCP 服务，工具自动进入 Hub 工具槽（命名为 `mcp__zshell__*`），再通过 Hub 的 `/mcp`（或 `/api/agents/*` 等 Z-AgentHub 入口）统一调度。

```
MCP 客户端 / Z-AgentHub  ──POST /mcp──▶  zShell MCP 网关  ──LingoFuse TCP──▶  远程 zShell 节点（GPU 机）
        ▲                                  │                                   │
        └──────── JSON-RPC result ◀────────┴──────── stdout / exit_code / 文件字节 ◀┘
```

![zShell MCP + Z-AgentHub 后台调度架构](diagrams/mcp-agenthub.png)

两个角色：

- **zShell MCP 网关**（`source/Z.Shell.MCP.pas` + `demos/lf_shell_mcp`，也可内嵌在 `lf_remote_studio` ⑤ 区）：
  - 对外提供 MCP Streamable HTTP（`POST /mcp`，单请求返回单个 JSON 响应）与 stdio（逐行 JSON-RPC）两种传输；
  - 内部通过 `TShellLFClient` 调用 LingoFuse TCP 网格上的远程节点，不直接在本机执行命令；
  - 让「智能体机直接挂远程 GPU 节点」和「Z-AgentHub 统一调度远程 GPU 节点」两种场景共用同一套工具定义。
- **Z-AgentHub 后台**（独立仓库 `Z-AgentHub`，不随 zShell 仓库打包）：在 `sources.mcp_servers` 中登记 zShell 网关的 URL 与 Bearer Token，启动后 Hub 会把六个 zShell 工具注册到自己的工具槽与 `/mcp` 端点。

## 2. 单元与程序

- `source/Z.Shell.MCP.pas`：纯 ASCII 源码，随仓即可编译，不引入新的外部依赖。包含：
  - 轻量 JSON 树解析/序列化（`TShellJson`、`JsonParse`、`JsonQuote` 等，支持 `\u` 代理对转 UTF-8）；
  - `TShellMCPCore`：MCP 方法分发（`initialize`、`ping`、`tools/list`、`tools/call`、`resources/list`、`prompts/list`、`notifications/*`）；
  - `TShellMCPHttpServer`：Streamable HTTP 监听器（`POST /mcp`、`GET /health`、`OPTIONS` 204），可选 Bearer / `X-MCP-Token` 鉴权；
  - `ShellMCPHttpPost`：供图形界面 ⑤ 区调用 Z-AgentHub `/mcp` 的轻量 HTTP POST 客户端（支持 `Content-Length` 与 chunked 响应）。
- `demos/lf_shell_mcp/lf_shell_mcp.lpr`：MCP 网关命令行程序，支持 HTTP 与 stdio 两种模式，随 `build.ps1` 一起编译（第 11 个示例）。
- `demos/lf_remote_studio`：图形界面 ⑤ 区「MCP API · Z-AgentHub 后台调用」把同一个 `TShellMCPHttpServer` 内嵌进窗口，可直接启动网关、列出 Hub 工具并经 Hub 远程执行命令。
- 集成配置示例：`integrations/z-agenthub/z_agenthub.zshell.json` 与说明 `integrations/z-agenthub/README.md`。

## 3. 传输与协议

### 3.1 Streamable HTTP

- 端点：`POST http://<host>:<port>/mcp`（MCP 请求）
- 健康检查：`GET http://<host>:<port>/health`（或 `GET /`）→ `{"ok":true,"service":"zshell-mcp","transport":"streamable-http","mcp_path":"/mcp","auth":true,"tools":6,"version":"1.0.0"}`（`auth` 反映是否启用了令牌；`service` 取 `--server-name`）
- 预检：`OPTIONS` 任意路径 → HTTP 204；`GET /health` 无需鉴权；非 POST 的其它方法返回 405；未知路径返回 404；请求体超过 8 MiB 返回 400。
- 请求头：`Content-Type: application/json`，`Accept: application/json, text/event-stream`
- 鉴权：启用令牌时需带 `Authorization: Bearer <token>` 或 `X-MCP-Token: <token>`；缺失或错误返回 HTTP 401 与 JSON-RPC 错误：

```json
{"jsonrpc":"2.0","id":null,"error":{"code":-32001,"message":"unauthorized"}}
```

- 响应：
  - 普通请求（`initialize`、`ping`、`tools/list`、`tools/call`、`resources/list`、`prompts/list`）返回 HTTP 200 与单个 JSON 响应（不是 SSE 流）；
  - 通知（`notifications/initialized` 等无 `id` 请求）返回 HTTP 202 空体；
  - 非法 JSON 返回 HTTP 200 与 JSON-RPC `-32700` 错误（`id` 为 `null`）。
- 协议版本：`initialize` 返回 `protocolVersion = "2025-06-18"`，`serverInfo = {"name":"zshell-mcp","version":"1.0.0"}`。
- 请求体上限 8 MiB。

### 3.2 stdio

```powershell
.\bin\lf_shell_mcp.exe --endpoint 127.0.0.1:19898 --password lf-pass-1 --stdio
```

- 标准输出仅输出逐行 JSON-RPC 消息（每行一个，UTF-8）；
- 诊断日志（`[node] ...`、`[ready] ...`）全部写到标准错误；
- 输入行首若带 UTF-8 BOM 会被剥离，空行忽略；
- stdin EOF 时退出。

### 3.3 启动参数（`lf_shell_mcp.exe`）

- `--endpoint <host:port>`：远程 `lf_shell_server` 的 LingoFuse 端点，默认 `127.0.0.1:9898`（即 `C_ZSHELL_LF_ADDR_DEFAULT`）。
- `--password <secret>`：LingoFuse 接入密码（与服务端一致）。
- `--app <name>`：目标应用名，默认 `ZShell`。
- `--session <id>`：默认 zShell 会话 ID，默认 `mcp`。
- `--cwd <dir>`：默认远程会话工作目录（为空时由服务端按默认 cwd 打开）。
- `--download-dir <dir>`：`zshell_get_file` 未指定 `local_path` 时的保存目录，默认当前目录。
- `--server-name <name>`：MCP `serverInfo.name`，默认 `zshell-mcp`。
- `--transport stdio|http`：传输模式，默认 `stdio`；也可用 `--stdio` 或 `--http` 直接指定。
- `--stdio`：stdio 模式。
- `--http <host:port>` / `--http-listen <host:port>`：Streamable HTTP 监听地址；未给地址而仅指定 `--transport http` 时默认 `127.0.0.1:19891`。
- `--http-path <path>`：MCP 路径，默认 `/mcp`。
- `--token <secret>`：HTTP 模式 Bearer / X-MCP-Token 令牌；为空则关闭鉴权（不建议）。
- `--run-ms <ms>`：HTTP 模式运行时长，`0` 表示一直运行；到时退出并打印 `[stopped] ...`。

`lf_shell_mcp.exe` 启动后会先连接远程节点并打印 `[node] zShell service "..." ...`；HTTP 就绪打印：

```text
[ready] zShell MCP http="http://127.0.0.1:19911/mcp" tools=6 token=True
```

## 4. 工具列表与返回格式

`tools/call` 的 `result` 为 MCP 标准内容信封：`result.content[0].text` 是一个紧凑 JSON 字符串（zShell 工具结果），`result.isError` 表示工具级错误（如未知工具）。`tools/call` 的 HTTP 状态码仍为 200。

- `zshell_ping`：探测远程 zShell 节点，返回节点信息与网关工具调用计数；无参数。
- `zshell_exec`：提交远程命令并轮询到结束，返回退出码、stdout、stderr、耗时；超时返回 `timed_out=true` 与 `state=timeout`。参数：`command`（必填）；`timeout_s`（默认 60，最大 600）；`session_id`；`cwd`。
- `zshell_put_file`：从网关所在机器上传本地文件到远程节点（≤ 64 MiB）。参数：`local_path`（必填）；`remote_path`（默认本地文件名）；`session_id`。
- `zshell_get_file`：从远程节点下载文件到网关所在机器（≤ 64 MiB）。参数：`remote_path`（必填）；`local_path`（默认 `download-dir` + 文件名）；`session_id`。
- `zshell_list_jobs`：列出指定远程会话已知的作业（文本）；参数：`session_id`。
- `zshell_kill_job`：终止远程会话中运行中的作业；参数：`job_id`（必填）；`session_id`。

`session_id` 省略时使用网关启动时的 `--session`；`zshell_exec` 的 `cwd` 仅在首次打开会话时生效。参数缺失、远程调用失败等工具级错误会令 `result.isError = true`，`content[0].text` 为错误说明。

### 4.1 工具返回 JSON 示例

`zshell_ping`：

```json
{"node_app":"ZShell","ok":true,"info":"zShell service \"ZShell\" pid=10280 sessions=1 requests=1","tool_calls":1}
```

`zshell_exec`（成功）：

```json
{"ok":true,"job_id":"job-1","session_id":"mcp","state":"done","exit_code":0,"duration_ms":123,"elapsed_ms":140,"timed_out":false,"stdout":"MCP-VIA-AGENTHUB\n","stderr":"","error":""}
```

`zshell_exec`（非零退出）：`isError` 仍为 `false`，业务结果里 `"ok": false` 与真实 `"exit_code": 7` 一并返回。stdout / stderr 过长时会被截断。

`zshell_put_file`：

```json
{"ok":true,"local_path":"...","remote_path":"mcp_in.bin","session_id":"mcp","bytes":512}
```

`zshell_get_file`：

```json
{"ok":true,"remote_path":"mcp_out.bin","local_path":"...","session_id":"mcp","bytes":512}
```

`zshell_list_jobs`：`{"ok":true,"session_id":"mcp","jobs":"...","error":""}`；`zshell_kill_job`：`{"ok":true,"job_id":"job-1","state":"...","error":""}`。

未知工具：`result.isError = true`，文本为 `unknown tool: <name>`。

## 5. 直接调用 MCP HTTP 的最小示例

以 PowerShell 为例（网关地址 `http://127.0.0.1:19911/mcp`，令牌 `mcp-demo-token`）：

```powershell
$url = 'http://127.0.0.1:19911/mcp'
$headers = @{ Authorization = 'Bearer mcp-demo-token' }

$init = @{
  jsonrpc = '2.0'; id = 1; method = 'initialize'
  params = @{ protocolVersion = '2025-06-18'; capabilities = @{}; clientInfo = @{ name = 'demo'; version = '1.0' } }
} | ConvertTo-Json -Depth 8 -Compress
Invoke-RestMethod -Method Post -Uri $url -Headers $headers -ContentType 'application/json' -Body $init

Invoke-RestMethod -Method Post -Uri $url -Headers $headers -ContentType 'application/json' -Body (
  @{ jsonrpc = '2.0'; method = 'notifications/initialized'; params = @{} } | ConvertTo-Json -Compress
)

Invoke-RestMethod -Method Post -Uri $url -Headers $headers -ContentType 'application/json' -Body (
  @{ jsonrpc = '2.0'; id = 2; method = 'tools/list' } | ConvertTo-Json -Compress
)

Invoke-RestMethod -Method Post -Uri $url -Headers $headers -ContentType 'application/json' -Body (
  @{ jsonrpc = '2.0'; id = 3; method = 'tools/call'
     params = @{ name = 'zshell_exec'; arguments = @{ command = 'echo hello-mcp'; timeout_s = 20 } } } |
  ConvertTo-Json -Depth 8 -Compress
)
```

最后一个请求的 `result.content[0].text` 即远程命令执行结果 JSON。

## 6. Z-AgentHub 作为后台

Z-AgentHub 自带 MCP 服务端（`src/hub_mcp_server.py`，`POST /mcp`，协议 `2025-06-18`）和 MCP 客户端（`src/hub_mcp.py` 的 `HttpMCPClient`）。它通过配置里的 `sources.mcp_servers` 主动连接 zShell MCP 网关，把工具名规范化为 `mcp__<server_id>__<tool_name>`：

```json
{
  "sources": {
    "mcp_servers": [
      {
        "id": "zshell",
        "language": "pascal",
        "transport": "http",
        "url": "http://127.0.0.1:19911/mcp",
        "headers": { "Authorization": "Bearer mcp-demo-token" },
        "risk": "execute",
        "timeout_s": 90
      }
    ]
  }
}
```

注册后的六个工具：

```text
mcp__zshell__zshell_ping
mcp__zshell__zshell_exec
mcp__zshell__zshell_put_file
mcp__zshell__zshell_get_file
mcp__zshell__zshell_list_jobs
mcp__zshell__zshell_kill_job
```

完整可运行配置见 `integrations/z-agenthub/z_agenthub.zshell.json`（从 Z-AgentHub 示例配置改为回环监听 + 演示令牌 + zShell MCP 条目）。运行步骤与排障见 `integrations/z-agenthub/README.md`。

边界说明：

- Z-AgentHub 是独立仓库的后台组件，zShell 只提供 MCP 服务端与集成配置示例，不把 Z-AgentHub 的 Python 源码复制进本仓库；
- AgentHub 的 `/mcp` 调用 `tools/call` 需要 `operator` 或 `admin` 令牌，`viewer` 只能 `initialize` / `tools/list`；
- zShell 网关使用 `risk: "execute"` 注册，便于 Hub 审阅高风险工具；
- 整条链路是 `Hub /mcp → zShell MCP 网关 → LingoFuse TCP → 远程 zShell 节点`，不是本地直连，也不是把 Hub 内嵌进 zShell。

## 7. 图形界面演示（`lf_remote_studio` ⑤ 区）

窗口底部新增第 ⑤ 张卡片「MCP API · Z-AgentHub 后台调用」：

1. ①～④ 区照常启动本机节点、连接、远程执行与取回预览；
2. ⑤ 区填写「MCP 监听端口」（默认 `19911`）与「MCP 访问令牌」（默认 `mcp-demo-token`），点**「启动 MCP 网关」**，状态变绿并显示 `运行中 :19911 · token=True`；
3. 填写「Z-AgentHub MCP 端点」（默认 `http://127.0.0.1:19251/mcp`）与「Hub Token」（默认 `zah-demo-token`），按 `integrations/z-agenthub/README.md` 启动 Z-AgentHub；
4. 点**「列出 MCP 工具」**，右侧结果区显示 `POST /mcp tools/list · zshell tools=6` 及六个工具名；
5. 输入要远程执行的命令（默认 `echo MCP-via-Z-AgentHub`），点**「经 Z-AgentHub 执行」**，结果区显示 ping / exec 的结果，底部状态栏显示 `Z-AgentHub → zShell → GPU 节点链路成功：...`。

自动化参数（追加在 `--auto` 上，用于截图与演示）：

- `--mcp-port=N`、`--mcp-token=T`：内嵌 MCP 网关监听端口与令牌；
- `--hub-url=URL`、`--hub-token=T`、`--hub-cmd=CMD`、`--hub-wait-ms=N`：Z-AgentHub 端点、令牌、远程命令与等待 Hub 就绪的最长时间（默认 25000 ms）。

`--auto` 会自动启动 ① 区节点、连接、执行 `--preset` 远程命令、取回预览、启动 ⑤ 区 MCP 网关，并等待 Z-AgentHub 就绪后调用 `mcp__zshell__zshell_ping` 与 `mcp__zshell__zshell_exec`。真实截图：

![lf_remote_studio 浅色主题（含 ⑤ MCP 区，经真实 Z-AgentHub 执行）](screenshots/lf_remote_studio_light.png)

![lf_remote_studio 深色主题（含 ⑤ MCP 区，经真实 Z-AgentHub 执行）](screenshots/lf_remote_studio_dark.png)

## 8. 端到端测试

正式脚本 `scripts/test-mcp-agenthub.ps1` 拉起真实进程（`lf_shell_server.exe` + `lf_shell_mcp.exe` + 本机 Z-AgentHub `hub_server.py`），共 26 项断言：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\test-mcp-agenthub.ps1 `
  -OutDir <输出目录> -AgentHubDir <Z-AgentHub 仓库目录> -PythonExe <python.exe>
```

`-AgentHubDir` 也可以用环境变量 `Z_AGENTHUB_DIR` 指定；`-PythonExe` 也可以用 `Z_AGENTHUB_PYTHON` 指定，省略时自动在 `PATH` 与系统盘 Python 目录查找。脚本结尾输出 `RESULT  zshell mcp + agenthub: PASS`。

覆盖项：

- HTTP `/health`、缺令牌 401、错令牌 401、`initialize`、`notifications/initialized` 202 空体、`tools/list` 六个工具、非法 JSON `-32700`；
- `zshell_ping` 返回远程节点信息；
- `zshell_put_file` 上传 512 字节二进制与批处理脚本；`zshell_exec` 在远程执行批处理并把输入复制成输出；`zshell_get_file` 取回后 SHA-256 与输入一致；
- `zshell_list_jobs` 列出远程作业；非零退出码 `exit_code=7` 且 `ok=false`；未知工具 `isError=true`；
- stdio 模式：stdout 仅 3 行 JSON-RPC（initialize / tools/list / ping），诊断在 stderr；
- 启动真实 Z-AgentHub 后：`GET /api/health`、`GET /api/tools` 出现六个 `mcp__zshell__*` 工具、Hub `/mcp` `initialize`（`z-agenthub`）与 `tools/list`；经 Hub `/mcp` 调用 `mcp__zshell__zshell_ping`、`mcp__zshell__zshell_exec`、`mcp__zshell__zshell_put_file` + `mcp__zshell__zshell_get_file` 往返内容一致。

实测结果：`pass=26 fail=0`（2026-12-26，Windows x64，FPC 3.2.2，Lazarus `lazbuild`，Z-AgentHub 源码运行于 Python 3.14）。同时 `lf_remote_studio.exe --auto --preset=2` 在真实 Z-AgentHub 在线时完成 ⑤ 区 ping / exec 并生成浅/深双主题截图。

## 9. 安全与边界

- MCP 网关自身不执行命令，只把请求经 LingoFuse 转给远程节点；真正的权限边界仍是远程节点的 zShell 权限以及节点接入密码。
- HTTP 网关默认只绑定 `127.0.0.1`；如需跨机访问，必须设置 `--token` 并只监听可信内网，或置于 TLS / VPN / 反向代理之后。HTTP 与 LingoFuse 都不加密。
- `zshell_exec` 可执行任意命令，`zshell_put_file` / `zshell_get_file` 可读写节点会话工作目录相对路径，文件上限 64 MiB；不要暴露给不受信任的客户端。
- HTTP MCP 监听器一次处理一个请求（单线程顺序处理），长命令执行期间后续请求会排队；需要并发请启动多个网关实例或等待后续改进。
- 本轮 MCP 新代码在 Windows x64 上实测；Linux / ARM64 / macOS / FreeBSD 尚未重新跑编译与运行级测试，源码保持纯 ASCII 与跨平台写法。
- Z-AgentHub 与 zShell 均未做公网级认证加固、TLS 与审计合规评估，示例令牌只用于本机演示，部署前请替换。