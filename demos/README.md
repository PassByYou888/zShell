# zShell 示例说明

11 个示例都在 `demos/<name>/` 下（`.lpr` 源码 + `.lpi` Lazarus 工程，GUI 示例另带 `.lfm` 窗体设计文件），共用仓库 `source/` 与 `dep/` 下的单元。按根目录 `README.md` 构建后，可执行文件位于输出目录（例如 `bin/`），`z_ipc_64.dll` 会与可执行文件放在同一目录，直接运行即可，无需手动配置 PATH。

示例分四类：本地/同机演示（`shell_cli`、`agent_tool_demo`、`ipc_shell_server` / `ipc_shell_client`）、网络演示（`net_shell_server` / `net_shell_client`）、LingoFuse TCP 网格远程执行演示（`lf_shell_server` / `lf_shell_client` / `lf_remote_studio`）、MCP 网关演示（`lf_shell_mcp`，以及 `lf_remote_studio` ⑤ 区内嵌网关）；`shell_selftest` 覆盖全部传输层的端到端自测。

## shell_cli

本地命令行执行器，用于验证会话模型与内置命令，不依赖 zIPC 或网络。

```powershell
.\bin\shell_cli.exe -c "echo hello"
.\bin\shell_cli.exe -f .\script.txt
.\bin\shell_cli.exe -t 5000 -c "ping -n 10 127.0.0.1"
.\bin\shell_cli.exe -C .\demos
.\bin\shell_cli.exe
```

- `-c <command>`：执行单条命令并打印结果，退出码反映执行结果。
- `-f <file>`：逐行执行脚本文件，所有行共享同一个会话，环境变量与工作目录在行间保留。
- `-t <ms>`：设置超时毫秒数；超时后返回超时状态并终止子进程。
- `-C <dir>`：指定会话起始目录。
- 不带参数：进入交互式 REPL，支持 `cd`、`set`、`export`、`env`、`help`、`history`、`jobs`、`kill` 等内置命令；`exit` 或 `quit` 退出。

## agent_tool_demo

模拟 AI 智能体调用 zShell 工具的演示，不依赖网络或外部服务。启动后先打印 `TShellAgentTool.DescribeTools` 返回的工具 Schema JSON，再按脚本执行一串工具调用：

1. `shell_exec` 同步执行 `echo` 与写环境变量命令。
2. `shell_start_job` 启动后台作业。
3. `shell_job_status` 带等待上限轮询作业结果。
4. `shell_stdin` 与 `shell_stdin_close` 向从标准输入读取数据的程序写入并关闭输入。
5. `shell_job_kill` 终止长运行作业并再次查询状态。
6. `shell_jobs` 列出当前会话全部作业。

每次调用都打印 `TOOL  名称 {参数}` 与 `RESULT {JSON}`。实测退出码 0，共 49 行输出。接入真实智能体框架时，把 `DescribeTools` 的输出注册为工具定义，把各工具方法的 JSON 返回值回填给模型即可。

## ipc_shell_server

同机 zIPC Shell 守护服务，把 `TShellService` 注册到指定 zIPC 队列。启动后打印就绪行：

```text
[ready] zShell zIPC server queue="zshell_demo" handler="zshell/request" pid=12345 cwd="..."
```

参数：

- `--queue <name>`：zIPC 队列名，默认 `zshell`；多组实验建议使用不同队列名。
- `--cwd <dir>`：默认会话起始目录，默认为当前目录。
- `--run-ms <ms>`：服务运行时长，到时自动退出；0 表示一直运行直到 Ctrl+C。

## ipc_shell_client

zIPC 客户端，向指定队列发送请求并轮询作业结果。

```powershell
.\bin\ipc_shell_client.exe --queue zshell_demo --ping
.\bin\ipc_shell_client.exe --queue zshell_demo --session s1 --exec "echo hello-ipc"
.\bin\ipc_shell_client.exe --queue zshell_demo --session s1 --exec "set IPC_VAR=persisted"
.\bin\ipc_shell_client.exe --queue zshell_demo --session s1 --exec "echo %IPC_VAR%"
.\bin\ipc_shell_client.exe --queue zshell_demo --session s1 --interactive
```

- `--queue <name>`：目标队列名，默认 `zshell`。
- `--session <id>`：会话标识；多次调用使用同一标识可共享工作目录与环境变量。
- `--timeout <ms>`：单条命令超时毫秒数。
- `--ping`：只做连通性探测并打印 `pong`。
- `--exec <command>`：执行单条命令，打印作业号、退出码、stdout/stderr。
- `--interactive`：交互式输入命令，持续使用同一会话。

## net_shell_server

ZNetV2 远程 Shell 代理服务端。启动后只打印一行就绪信息：

```text
[ready] zShell remote server listen=127.0.0.1:19941 auth=True ...
```

参数：

- `--host <addr>`：监听地址，默认 `127.0.0.1`。
- `--port <port>`：监听端口，默认 `9840`。
- `--token <secret>`：鉴权 token；设置后客户端必须携带相同值，否则拒绝。
- `--cwd <dir>`：默认会话起始目录。
- `--run-ms <ms>`：运行时长，到时自动退出；0 表示持续运行。

安全提醒：服务端会以自身账户权限执行任意命令，且传输未加密。仅建议监听回环或受信任内网，详见 `docs/security.md`。

## net_shell_client

ZNetV2 远程 Shell 客户端。

```powershell
.\bin\net_shell_client.exe --host 127.0.0.1 --port 19941 --token t0ken --ping
.\bin\net_shell_client.exe --host 127.0.0.1 --port 19941 --token t0ken --session n1 --exec "echo quiet-net"
.\bin\net_shell_client.exe --host 127.0.0.1 --port 19941 --token wrong --ping
.\bin\net_shell_client.exe --host 127.0.0.1 --port 19941 --token t0ken --interactive
```

- `--host`、`--port`：服务端地址与端口。
- `--token <secret>`：鉴权 token；错误时输出 `[error] unauthorized`。
- `--session <id>`：会话标识，同标识共享环境与目录。
- `--timeout <ms>`：命令超时毫秒数。
- `--ping`：连通与鉴权探测，成功输出 `pong`。
- `--exec <command>`：执行单条命令。
- `--interactive`：交互式远程 Shell。

## lf_shell_server

LingoFuse TCP 网格上的 zShell 远程执行节点，典型角色是「有 GPU、没有智能体的执行机」。启动后加入 LingoFuse 网格并把 zShell 的 12 个操作注册成同名 API（`ping`、`session_open`、`submit`、`status`、`result`、`kill`、`stdin`、`stdin_close`、`jobs`、`close_session`、`get_file`、`put_file`）。启动后打印：

```text
[ready] zShell LingoFuse server app="ZShell" listen=0.0.0.0:9898 advert=... auth=True pid=1234 cwd="..."
```

参数：

- `--app <name>`：LingoFuse 应用名，默认 `ZShell`。
- `--listen <addr:port>`：TCP 监听地址，默认 `0.0.0.0:9898`。
- `--advert <addr:port>`：向网格通告的地址；跨机部署时填其他机器可访问的本机地址，留空时由监听地址推导（`0.0.0.0` 换为 `127.0.0.1`）。
- `--password <secret>`：接入密码；设置后客户端必须携带相同值。
- `--cwd <dir>`：默认会话工作目录，远程命令、`get_file` 的相对路径与启动时的进程当前目录都以它为准（控制台命令里的相对路径也相对它解析）。
- `--peer-app <name>`：客户端反向文件应用名，默认 `ZShellPeer`。
- `--peer-wait-ms <ms>`：等待客户端反向应用出现/响应的毫秒数，默认 5000。
- `--run-ms <ms>`：运行时长，到时自动退出并打印 `[stopped] lf_calls=... requests=... sessions=...`；0 表示持续运行。

启动后打印 `[ready] ...` 与 `[console] peer-app="ZShellPeer" wait-ms=5000`，随后从标准输入读控制台命令（每行一条）：

- `send <local> [remote]`：把本地文件推给客户端反向应用（`remote` 缺省用本地文件名）。
- `recv <remote> [local]`：从客户端拉取文件写到本地（`local` 缺省用远程文件名）。
- `peers`：查看网格中是否存在客户端反向应用。
- `help`、`quit` / `exit`。

例：`send gpu_result.bin agent_received.bin`、`recv agent_input.bin agent_pulled.bin`。

安全提醒：与 `net_shell_server` 相同，拿到合法连接等价于拿到该账户的 Shell 权限；客户端启用反向应用后网格内成员也可读写其 `--local-dir`，且 LingoFuse 网格不加密；只用于受信任内网或 SSH 隧道，详见 `docs/security.md` 与 `docs/lingofuse-transport.md`。

## lf_shell_client

LingoFuse zShell 客户端，典型角色是「有智能体、没有 GPU 的调用机」。按命令行出现顺序执行动作，全部成功退出码 0，任一失败退出码 1；不带动作时默认执行一次 `--ping`。

```powershell
.\bin\lf_shell_client.exe --endpoint 192.168.1.20:9898 --password lf-pass-1 --ping
.\bin\lf_shell_client.exe --endpoint 192.168.1.20:9898 --password lf-pass-1 --cmd "powershell -NoProfile -ExecutionPolicy Bypass -File make_demo_png.ps1 -Out render_out.png" --recv render_out.png .\render_out.png
.\bin\lf_shell_client.exe --endpoint 192.168.1.20:9898 --password lf-pass-1 --send .\job.json job.json
.\bin\lf_shell_client.exe --endpoint 192.168.1.20:9898 --password lf-pass-1 --local-app ZShellPeer --local-dir .\agent --hold-ms 7000 --recv render_out.png
```

- `--app <name>`：目标应用名，默认 `ZShell`。
- `--endpoint <host:port>`：服务端 LingoFuse 端点，默认 `127.0.0.1:9898`。
- `--password <secret>`：接入密码。
- `--session <id>`：会话标识，默认 `default`。
- `--timeout <ms>`：单次调用与命令等待预算，默认 15000。
- `--ping`：调用 `ping` API 并打印 `[ping] zShell service "..." ...`。
- `--cmd <command>`：提交命令并轮询 `result`，打印 stdout/stderr 与 `[cmd] state=done exit=0 duration=...ms`。
- `--send <local> [remote]`：经 `put_file` 上传本地文件（≤ 64 MiB，二进制安全），`remote` 缺省为本地文件名，打印 `[send] local -> remote (N bytes)`；旧别名 `--upload <local> <remote>` 仍可用。
- `--recv <remote> [local]`：经 `get_file` 取回远程文件（≤ 64 MiB，二进制安全），`local` 缺省为远程文件名，打印 `[recv] remote -> local (N bytes)`；旧别名 `--fetch <remote> <local>` 仍可用。
- `--local-app <name>`：连接前登记客户端反向文件应用（默认名 `ZShellPeer`），服务端才能主动 `send` / `recv`；输出 `[local-app] name="..." active=True dir="..."`。
- `--local-dir <dir>`：反向应用的文件目录（不存在时自动创建，缺省为当前目录）；服务端按相对路径读写的文件都落在这里。
- `--hold-ms <ms>`：所有动作完成后保持连接并处理反向调用的毫秒数，结束时打印 `[hold] done local_calls=N`；服务端控制台要主动收发文件时必须加，否则客户端会在服务端调用前退出。

双向文件收发端到端验证脚本：`scripts/test-lf-file-exchange.ps1 -OutDir <输出目录>` 拉起真实双进程，覆盖客户端 `--send` / `--recv` 与服务端控制台 `send` / `recv` 四条路径并做 SHA-256 比对，共 13 项断言，通过输出 `RESULT  lf file exchange: PASS`。

## lf_shell_mcp

原生 MCP（Model Context Protocol）网关，把远程 zShell 节点的能力暴露为 6 个 MCP 工具，支持 Streamable HTTP（`POST /mcp`、`GET /health`）与 stdio 两种传输；可被任意 MCP 客户端直接调用，也可在 Z-AgentHub 后台的 `sources.mcp_servers` 中登记后统一调度。

```powershell
# HTTP 模式（推荐给 Z-AgentHub / 远程 MCP 客户端）
.\bin\lf_shell_mcp.exe --endpoint 127.0.0.1:19898 --password lf-pass-1 --session mcp --download-dir .\downloads --http 127.0.0.1:19911 --token mcp-demo-token
# stdio 模式（stdout 只输出 JSON-RPC 行，诊断写 stderr）
.\bin\lf_shell_mcp.exe --endpoint 127.0.0.1:19898 --password lf-pass-1 --stdio
```

参数：`--endpoint`（默认 `127.0.0.1:9898`）、`--password`、`--app`（默认 `ZShell`）、`--session`（默认 `mcp`）、`--cwd`（远程默认会话目录）、`--download-dir`（`zshell_get_file` 默认保存目录）、`--server-name`（默认 `zshell-mcp`）、`--transport stdio|http`、`--stdio`、`--http <host:port>` / `--http-listen <host:port>`（默认 `127.0.0.1:19891`）、`--http-path`（默认 `/mcp`）、`--token`（Bearer 或 `X-MCP-Token`）、`--run-ms`。

六个工具：`zshell_ping`、`zshell_exec`、`zshell_put_file`、`zshell_get_file`、`zshell_list_jobs`、`zshell_kill_job`。协议、工具参数与返回 JSON、Z-AgentHub 配置（`integrations/z-agenthub/`）见 `docs/mcp-api.md`。端到端测试 `scripts/test-mcp-agenthub.ps1` 同时拉起 `lf_shell_server.exe`、`lf_shell_mcp.exe` 与真实 Z-AgentHub，共 26 项断言，通过输出 `RESULT  zshell mcp + agenthub: PASS`。

## lf_remote_studio

LCL 图形界面演示「zShell 远程执行工作室 · LingoFuse TCP + MCP」，单窗口五张卡片：① 本机节点（启动/停止内置 `TShellLFServer`，模拟 GPU 执行端，默认监听 `0.0.0.0:19898`）→ ② 远程连接（填端点与密码，连接、Ping、断开）→ ③ 远程作业（选快捷示例或自填命令，点「远程执行」看输出）→ ④ 产物回传（点「取回并预览」把远程产物经 `get_file` 拉回并显示在预览区）→ ⑤ MCP API · Z-AgentHub 后台调用（内嵌 `TShellMCPHttpServer` 网关，默认端口 `19911`、令牌 `mcp-demo-token`；可列出 Z-AgentHub 注册的 MCP 工具并经 Hub 远程执行命令）。右上角可切换浅色/深色主题并记住选择；「生成演示图 render_out.png」示例由随附脚本 `scripts/make_demo_png.ps1` 用 System.Drawing 矢量绘制一张 960×540 的流程图 PNG，用于模拟 GPU 节点的产物，换成真实生图命令即可用于实际场景。

```powershell
.\bin\lf_remote_studio.exe                                # 本机同时演两端
.\bin\lf_remote_studio.exe --auto --preset=2 --theme=dark  # 自动演示：起节点 → 连接 → 远程出图 → 取回预览
.\bin\lf_remote_studio.exe --smoke --log=smoke.log         # 无界面自检，10 项断言
```

- `--auto --preset=N`：自动完成全流程，`N` 为快捷示例序号（默认 2 = 生成演示图）；随后自动启动 ⑤ 区 MCP 网关并等待 Z-AgentHub 就绪，经 Hub 调用 `mcp__zshell__zshell_ping` 与 `mcp__zshell__zshell_exec`。
- `--mcp-port=<port>`、`--mcp-token=<token>`、`--hub-url=<url>`、`--hub-token=<token>`、`--hub-cmd=<command>`、`--hub-wait-ms=<ms>`：⑤ 区 MCP 网关与 Z-AgentHub 调用参数（默认 `19911`、`mcp-demo-token`、`http://127.0.0.1:19251/mcp`、`zah-demo-token`、`echo MCP-via-Z-AgentHub`、`25000`）。
- `--shot=<png>`：保存纯客户区截图后退出；`--theme=light|dark` 本次主题覆盖；`--session=<name>` 本次应用名（避免同机串扰）。
- `--smoke`：内置 10 项自检（服务启动、连接、ping、session_open、submit + 异步结果、put_file、get_file 字节一致、缺失文件报错、远程出图脚本、预览解码）。

界面设计、点击路径与主题说明见 `docs/UI_DESIGN.md`，协议与部署见 `docs/lingofuse-transport.md`，MCP 与 Z-AgentHub 集成见 `docs/mcp-api.md` 与 `integrations/z-agenthub/README.md`；实机截图在 `docs/screenshots/lf_remote_studio_light.png` 与 `lf_remote_studio_dark.png`（1240×1020）。

## shell_selftest

端到端自测程序，无参数，直接运行：

```powershell
& .\bin\shell_selftest.exe
```

按 A、B、C、D、E 五组顺序测试并逐项打印 `PASS` 或 `FAIL`，最后输出 `RESULT  pass=43 fail=0`。五组分别是本地会话（15 项）、服务层协议（3 项）、zIPC（8 项）、ZNetV2（7 项）、LingoFuse TCP 传输（10 项：服务启动、客户端连接、ping、session_open、submit、异步结果、put_file、get_file 字节一致、get_file 缺失文件报错、断开）。自测内部会临时启动 zIPC、ZNetV2 与 LingoFuse 服务并使用本机端口，不访问外部网络。若某一项失败，退出码非零。两端双向文件收发（客户端反向应用 `ZShellPeer`）由双进程脚本 `scripts/test-lf-file-exchange.ps1` 单独覆盖。