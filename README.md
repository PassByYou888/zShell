# zShell

> **Z 系开源项目导航**：本项目属于 Z 系开源生态。项目入口 [zpascal.net/capabilities.html?cat=systems](https://zpascal.net/capabilities.html?cat=systems) · 能力与下载总览 [zpascal.net](https://zpascal.net/) · 桌面工作台 [Z-Studio](https://zpascal.net/zstudio.html) · 开源主页 [GitHub @PassByYou888](https://github.com/PassByYou888) · 问题反馈 [Issues](https://github.com/PassByYou888/zShell/issues)

> 中文版：[README.md](README.md) | English version: [README_en.md](README_en.md)

> **开发理念：以人类为中心，借助 AI 的力量。** 老张的所有项目都坚持这一原则：离开 AI 之后，人类仍然可以胜任并接手现有的开发。例如，你现在使用一个仓库的代码继续开发，可以完全脱离 AI，依靠源码、文档和常规工程流程独立完成；AI 只是加速开发的力量，不是接手项目的门槛。

**zShell 是一个面向 AI Agent 与多进程程序组合的跨平台 Shell 执行库（Pascal / Delphi / Free Pascal）。** 它把“在本机或远端运行命令”封装成可复用的会话与作业对象，既能在单进程内嵌入为本地命令行执行器，也能通过 **zIPC**（同机共享内存 RPC）、**ZNetV2**（TCP 网络代理）或 **LingoFuse TCP 网格**把 Shell 能力开放给同机或远程的其它进程、工具与智能体。LingoFuse 传输层让「有智能体、没 GPU 的机器」可以把命令发给「没智能体、有 GPU 的机器」执行，并把生成的图片等二进制产物原样取回；两端都能收发文件。zShell 还自带原生 **MCP（Model Context Protocol）网关**（Streamable HTTP 与 stdio），可被任意 MCP 客户端直接调用，也能作为外部 MCP 服务接入 **Z-AgentHub** 后台统一调度。

核心库代码（`source/` 下 8 个单元）与 11 个示例程序采用 MIT 许可；`dep/zNetV2`、`dep/zIPC`、`dep/lingofuse` 是上游 Z 系依赖的随仓副本，保留各自的 MIT 归属与许可，详见 [授权与法律风险自评清单](#授权与法律风险自评清单使用前必读)。

## 界面预览：lf_remote_studio（远程执行工作室）

![lf_remote_studio 浅色主题](docs/screenshots/lf_remote_studio_light.png)

![lf_remote_studio 深色主题](docs/screenshots/lf_remote_studio_dark.png)

---

## 它解决什么问题

现在的程序越来越不像“一个应用”，而像一个主进程带着多个子进程、工具进程、远端执行端协同工作。要让这些进程安全、有序地跑 Shell 命令，通常会碰到同一堆问题：命令在哪个目录执行、环境变量怎么在会话间保留、长命令怎么超时和终止、后台作业怎么取输出、如何给智能体提供稳定的工具接口、如何跨进程跨机器复用同一套执行能力。

zShell 把这些事情统一到同一套模型里：

- **有状态会话 `TShellSession`**：每个会话维护独立的工作目录、环境变量表、命令历史和作业表，支持 `cd`、`set/export`、`unset`、`env`、`echo`、`help`、`history`、`jobs`、`kill` 等内置命令。
- **同步执行与异步作业**：同步执行支持毫秒级超时；异步作业立即返回 `job_id`，客户端轮询状态与结果，支持写入标准输入、关闭标准输入、强制终止。
- **一套服务层，多种接入方式**：`TShellService` 统一处理请求；上面可以套本地直接调用、zIPC 同机 RPC、ZNetV2 远程网络代理、LingoFuse TCP 网格，协议与行为一致。
- **LingoFuse 远程执行与双向文件收发**：`TShellLFServer` / `TShellLFClient` 把 zShell 的 12 个操作注册成 LingoFuse 同名 API，新增 `get_file` / `put_file`（≤ 64 MiB，二进制安全）在「智能体机（无 GPU）」与「GPU 执行节点」之间搬运命令与图片等产物；客户端 `--send` / `--recv` 可直接推拉文件，另可用 `--local-app ZShellPeer` 发布反向文件端点，服务端控制台 `send` / `recv` 也能主动向客户端发文件、从客户端取文件（`TShellLFServer.SendFileToPeer` / `ReceiveFileFromPeer`），两端都能收发。
- **面向智能体的工具门面 `TShellAgentTool`**：直接输出可供大模型 function calling 使用的工具描述 JSON，并把每个操作结果序列化为 JSON。
- **原生 MCP API 与 Z-AgentHub 后台**：`Z.Shell.MCP.pas` 实现 MCP Streamable HTTP（`POST /mcp`、`GET /health`）与 stdio 两种传输、Bearer / `X-MCP-Token` 鉴权与六个工具（`zshell_ping`、`zshell_exec`、`zshell_put_file`、`zshell_get_file`、`zshell_list_jobs`、`zshell_kill_job`）；`lf_shell_mcp.exe` 或 `lf_remote_studio` ⑤ 区启动网关，Z-AgentHub 通过 `sources.mcp_servers` 把工具注册为 `mcp__zshell__*` 后即可经 Hub 统一调度远程节点。详见 [docs/mcp-api.md](docs/mcp-api.md) 与 [integrations/z-agenthub/README.md](integrations/z-agenthub/README.md)。
- **跨平台设计**：Windows 使用 `cmd.exe` 执行，Unix 使用 `/bin/sh`；源码同时按 Delphi 与 FPC 两种编译器编写。2026-12-26 跨平台实测：Windows x64、Linux x86_64 为原生运行级（FPC 3.2.2，9 个控制台示例 + 自测 43 项通过）；Linux ARM64 为交叉编译 + QEMU 用户态仿真运行级（FPC 3.3.1）；macOS x86_64 / arm64（Apple Silicon）与 FreeBSD x64 为交叉编译链接级（FPC 3.3.1，未上真机）。详见 [docs/cross-platform-testing.md](docs/cross-platform-testing.md) 与 [PLATFORM_COMPATIBILITY.md](PLATFORM_COMPATIBILITY.md)。

---

## 架构总览

![zShell 远程执行架构：智能体机经 LingoFuse TCP 网格把命令发给 GPU 节点，再取回产物](docs/diagrams/architecture.png)

```mermaid
flowchart TD
  App["调用方：CLI / 智能体 / 业务进程"] --> Agent["Z.Shell.Agent<br/>JSON 工具门面"]
  App --> Service["Z.Shell.Service<br/>会话与作业路由"]
  App --> Local["Z.Shell.Session<br/>本地嵌入执行"]
  Agent --> Local
  Service --> Local
  Service --> Proto["Z.Shell.Protocol<br/>DFE 编解码"]
  Proto --> IPC["Z.Shell.IPC"]
  Proto --> Net["Z.Shell.Net"]
  Proto --> LF["Z.Shell.LingoFuse"]
  IPC --> ZIPC["zIPC 共享内存队列"]
  Net --> ZNet["ZNetV2 网络代理"]
  LF --> Mesh["LingoFuse TCP 网格<br/>12 个同名 API · 每操作一个回调"]
  Local --> Runner["Z.ShellRunner<br/>平台子进程与管道"]
  Runner --> OS["系统 Shell：cmd.exe / /bin/sh"]
```

传输层只负责把请求帧和响应帧送到对端：zIPC 走同机共享内存队列（默认队列 `zshell`、处理器 `zshell/request`），ZNetV2 走 TCP（默认命令 `zshell/request`、默认端口 `9840`，服务端可配置强鉴权 token），LingoFuse 走 TCP 网格（默认应用名 `ZShell`、默认端口 `9898`、可选接入密码，12 个 API 一一对应 12 个操作）。业务语义都在 `TShellService` 与 `TShellSession` 中，所以换传输不需要改调用逻辑。

跨机远程执行的完整流程如下（详见 [docs/lingofuse-transport.md](docs/lingofuse-transport.md)）：

```mermaid
sequenceDiagram
  autonumber
  participant Agent as 智能体机（无 GPU）TShellLFClient
  participant Mesh as LingoFuse TCP 网格
  participant Node as GPU 节点 TShellLFServer
  participant Shell as GPU 节点系统 Shell

  Agent->>Mesh: Connect(endpoint, password) + ping
  Agent->>Mesh: submit("生图命令")
  Mesh->>Node: 回调 submit → TShellService
  Node->>Shell: 后台启动作业
  loop 轮询 result 直到非 running
    Agent->>Mesh: result(job_id)
    Node-->>Agent: state=done, exit_code, stdout, duration_ms
  end
  Agent->>Mesh: get_file("render_out.png")
  Node-->>Agent: Ok + Payload 原始字节（≤ 64 MiB）
  Agent->>Agent: 落盘并预览 / 交给下游
```

![zShell 远程执行流程：一次真实回环的七个步骤](docs/diagrams/remote-flow.png)

### MCP 网关与 Z-AgentHub 后台调度

![zShell MCP 网关与 Z-AgentHub 后台调度架构](docs/diagrams/mcp-agenthub.png)

```mermaid
flowchart LR
  C["MCP 客户端 / Z-AgentHub 后台"] -->|"POST /mcp · JSON-RPC 2.0"| G["zShell MCP 网关<br/>Z.Shell.MCP.pas / lf_shell_mcp / GUI ⑤ 区"]
  G -->|"6 个 MCP 工具"| T["tools/call"]
  T -->|"LingoFuse TCP + 接入密码"| N["远程 zShell 节点<br/>lf_shell_server"]
  N --> S["系统 Shell / 文件系统"]
  N -->|"stdout / exit_code / 文件字节"| G
```

链路：MCP 客户端或 Z-AgentHub `/mcp` → zShell MCP 网关（默认示例 `127.0.0.1:19911/mcp`，Bearer 鉴权）→ LingoFuse TCP → 远程 zShell 节点执行命令并回传 stdout / 退出码 / 文件字节。Z-AgentHub 侧在 `sources.mcp_servers` 中登记 `id=zshell`、`transport=http`、`url` 与 `headers.Authorization`，Hub 自动把工具规范化为 `mcp__zshell__zshell_*` 并重新通过自己的 `/mcp` 暴露。端到端脚本 `scripts/test-mcp-agenthub.ps1` 拉起真实 `lf_shell_server.exe`、`lf_shell_mcp.exe` 与 Z-AgentHub，26 项断言全部通过。

---

## 目录结构

- `source/`：zShell 原创核心库，8 个 Pascal 单元。
- `demos/`：11 个可直接编译运行的示例与端到端自测（含 LCL 图形界面演示 `lf_remote_studio` 与 MCP 网关 `lf_shell_mcp`）。
- `integrations/z-agenthub/`：Z-AgentHub 后台集成示例配置 `z_agenthub.zshell.json` 与操作说明（Z-AgentHub 本体为独立仓库）。
- `dep/zNetV2/`：ZNetV2 依赖副本（源码、二进制运行库、自带文档与许可），其中 `Z.ShellRunner` 提供跨平台子进程执行与管道封装，`ZNetV2` 本身提供网络传输。
- `dep/zIPC/`：zIPC 依赖副本（C/C++ 源码、Pascal 侧使用的运行库与许可）。
- `dep/lingofuse/`：LingoFuse 依赖副本（`Z.LingoFuse_Core.pas`、`Z.LingoFuse_Export.pas`、`Z.Net.C4.LingoFuse.pas`、`Z.LingoFuse_System_ProcessID.inc`），提供 TCP 网格与跨语言调用；只改了 3 处 `{$I}` 路径指向 `dep/zNetV2/source/Z.Define.inc`。
- `docs/`：架构、协议、安全、LingoFuse 传输、MCP API、界面设计、依赖补丁说明、自包含构建说明与验证记录；`docs/screenshots/` 存实机截图，`docs/diagrams/` 存架构图、仓库结构图与流程图。
- `scripts/`：`verify-selfcontained.ps1`（自包含核验：依赖文件、搜索路径、包含指令、绝对路径扫描）、`make_docs_diagrams.ps1`（矢量重绘 `docs/diagrams/` 的图）、`test-lf-file-exchange.ps1`（13 项双向文件收发）与 `test-mcp-agenthub.ps1`（26 项 MCP + Z-AgentHub 端到端测试）。
- `build.ps1` / `build.cmd`：一键构建全部示例的 Windows 脚本。
- `LICENSE`、`THIRD_PARTY_NOTICES.md`、`LICENSES/`：许可与第三方归属材料。
- `llms.txt`：给大模型阅读的仓库速览。

![zShell 仓库自包含结构：依赖随仓、路径全相对、克隆即可编译](docs/diagrams/repo-structure.png)

---

## 核心单元

- `Z.Shell.Session.pas`：`TShellSession` 会话对象、`TShellJob` 异步作业、`TShellJobThread` 作业线程、`TShellResult` 执行结果、`TShellLineCollector` 线程安全输出收集器；内置命令解析、Windows `cmd.exe` 包装与 Unix `/bin/sh` 启动、超时终止、stdin 写入与关闭、作业列表。
- `Z.Shell.Protocol.pas`：请求/响应记录 `TShellRequest` / `TShellResponse`，操作常量，DFE 编解码与字节打包，JSON 字符串转义，作业状态文本映射。操作包括 `ping`、`session_open`、`submit`、`status`、`result`、`kill`、`stdin`、`stdin_close`、`jobs`、`close_session`、`get_file`、`put_file`；`Payload: TBytes` 承载二进制文件内容（上限 64 MiB）。
- `Z.Shell.Service.pas`：`TShellService`，线程安全地管理多个会话，把请求路由到对应会话并组装响应，支持 DFE 与字节两种入口，并实现 `get_file` / `put_file` 的相对会话目录读写。
- `Z.Shell.IPC.pas`：`TShellIPCServer` / `TShellIPCClient`，基于 zIPC 的请求/响应封装；zIPC 回调线程只投递请求，不在回调里阻塞等待作业完成。
- `Z.Shell.Net.pas`：`TShellNetServer` / `TShellNetClient`，基于 ZNetV2 的远程 Shell 代理，支持 token 鉴权与异步结果查询。
- `Z.Shell.LingoFuse.pas`：`TShellLFServer` / `TShellLFClient`，基于 LingoFuse TCP 网格的远程执行与产物回传；每操作一个 `cdecl` 回调，`result` 强制非阻塞轮询，`GetFile` / `PutFile` 提供二进制通道，同进程内用 `ShellLFMeshPrepared` 复用已就绪网格。
- `Z.Shell.Agent.pas`：`TShellAgentTool`，封装 `DescribeTools`、`RunCommand`、`StartJob`、`GetJob`、`KillJob`、`SendStdin`、`CloseStdin`、`ChangeDir`、`ListJobs` 等工具方法并输出 JSON。
- `Z.Shell.MCP.pas`：`TShellMCPCore`（JSON-RPC 2.0 分发、`initialize` / `ping` / `tools/list` / `tools/call` / `resources/list` / `prompts/list` 与通知、六个工具）、`TShellMCPHttpServer`（`POST /mcp`、`GET /health`、`OPTIONS`、Bearer / `X-MCP-Token` 鉴权与 401 `-32001`）、`ShellMCPHttpPost`（GUI ⑤ 区调用 Hub 的轻量客户端）与内置轻量 JSON 树解析/序列化；纯 ASCII 源码，无新增外部依赖。

---

## 快速开始

### 环境要求

- Windows 10/11 x64：完整运行级实测平台（FPC 3.2.2 + Lazarus `lazbuild`，含 LCL 图形界面 `lf_remote_studio`）。
- Linux x86_64：原生运行级实测平台（FPC 3.2.2，9 个控制台示例 + `shell_selftest` 43 项通过）；Linux ARM64 已用 FPC 3.3.1 交叉编译并在 QEMU 用户态仿真下跑通（非物理 ARM64 硬件）；macOS x86_64 / arm64 与 FreeBSD x64 仅完成交叉编译链接（L2，未上真机）。各平台工具链、复现命令与缺口见 [docs/cross-platform-testing.md](docs/cross-platform-testing.md)。
- Free Pascal 3.2.2 x86_64-win64（`fpc.exe`），Delphi 模式（`-Mdelphi`）。脚本按 `-FpcPath`、`LazarusDir`、系统盘/Program Files 下的标准 Lazarus 目录、`PATH` 的顺序自动寻找 FPC 3.2.2；也可手动指定。Linux 下的 `build.ps1` 不适用，请按 `docs/cross-platform-testing.md` 直接用 `fpc` 编译，并先按 `dep/zIPC/BUILD_LINUX.md` 构建 `libz_ipc.so` 放到可执行文件同目录。
- 仓库自包含：`dep/lingofuse`、`dep/zNetV2`、`dep/zIPC` 随仓携带，不需要安装或引用任何外部 Z 库源码目录，也不需要额外安装网络或 IPC 运行库（`dep/zNetV2/binary/z_ipc_64.dll` 随仓库提供并由构建脚本复制到输出目录）。克隆后可直接运行 `powershell -ExecutionPolicy Bypass -File .\scripts\verify-selfcontained.ps1` 自检，详见 [docs/self-contained-build.md](docs/self-contained-build.md)。

### 构建

```powershell
powershell -ExecutionPolicy Bypass -File .\build.ps1
```

或只构建部分示例到指定输出目录：

```powershell
.\build.ps1 -OutDir .\bin -Demo shell_cli,shell_selftest -Clean
```

脚本会做三件事：先校验自包含（`dep/` 必需文件齐全、所有 `-Fu` / `-Fi` 搜索路径都在仓库内，否则直接报错停下）；再为每个示例建立独立的 `units_<demo>` 单元输出目录；最后把 `z_ipc_64.dll` 复制到输出目录。默认输出到本机临时目录下的 `zshell_build`（Windows 为 `%TEMP%\zshell_build`），可用 `-OutDir` 覆盖。`-Demo` 支持逗号分隔（通过 `powershell -File` 调用也能识别）。下文示例命令假设输出目录是仓库下的 `bin`（即使用 `-OutDir .\bin`，该目录已被 `.gitignore` 忽略）；若使用默认临时目录，把命令里的 `.\bin\` 换成实际输出目录即可。之所以每个示例独立 `-FU` 目录，是因为多台 FPC 程序共用同一个单元输出目录连续编译时，`Z.Core.BigList.inc` 偶发内部编译器错误 `200510011`；隔离后 11 个示例全部稳定编译。

其中 10 个控制台示例（含 `lf_shell_mcp`）用 `fpc.exe` 编译；图形界面示例 `lf_remote_studio` 需要 Lazarus（脚本通过 `-LazbuildPath` 指定 `lazbuild.exe`，默认从 FPC 路径向上或从 Lazarus 目录查找），构建产物 `lf_remote_studio.exe` 与演示脚本 `scripts/make_demo_png.ps1` 会被复制到输出目录。`demos/pmmake.pms` 已登记全部 11 个工程，可用 `pmmake` 批量重建 `.lpi`。

不编译、只核对仓库是否自包含：

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\verify-selfcontained.ps1
```

该脚本检查 25 项随仓必需文件、`demos/pmmake.pms` 的 `unitpath`、11 个 `.lpi` 的搜索/输出路径、全部 `{$I}` 包含指令，并扫描构建文件与文档中是否残留绝对路径；通过时最后一行是 `RESULT  SELF-CONTAINED: PASS (0 problems)`。

### 运行自测

```powershell
& .\bin\shell_selftest.exe
```

预期最后一行输出 `RESULT  pass=43 fail=0`，覆盖五组：本地会话（内置命令、环境变量、目录切换、脚本、超时、后台作业、stdin、终止）、服务层协议、zIPC、ZNetV2（监听、带 token 连接、ping、提交、异步结果、无 token 连接、未授权拒绝）、LingoFuse TCP 传输（服务启动、客户端连接、ping、session_open、submit、异步结果、put_file、get_file 字节一致、缺失文件报错、断开）。

### 本地命令行

```powershell
.\bin\shell_cli.exe -c "echo hello"
.\bin\shell_cli.exe -f .\my_script.txt
.\bin\shell_cli.exe -t 5000 -c "ping -n 10 127.0.0.1"
.\bin\shell_cli.exe -C .\demos
.\bin\shell_cli.exe
```

`-c` 执行单条命令，`-f` 逐行执行脚本并共享同一个会话，`-t` 指定超时毫秒数，`-C` 指定起始目录，不带参数进入交互式 REPL。

### 同机 zIPC 服务

终端 A 启动服务：

```powershell
.\bin\ipc_shell_server.exe --queue zshell_demo --cwd . --run-ms 20000
```

终端 B 调用：

```powershell
.\bin\ipc_shell_client.exe --queue zshell_demo --ping
.\bin\ipc_shell_client.exe --queue zshell_demo --session s1 --exec "echo hello-ipc"
.\bin\ipc_shell_client.exe --queue zshell_demo --session s1 --exec "set IPC_VAR=persisted"
.\bin\ipc_shell_client.exe --queue zshell_demo --session s1 --exec "echo %IPC_VAR%"
```

同一个 `--session` 的多次调用共享工作目录与环境变量；每次调用返回作业号、退出码与 stdout/stderr。

### ZNetV2 远程 Shell 代理

终端 A 启动远程服务（只监听本机回环并开启 token 鉴权）：

```powershell
.\bin\net_shell_server.exe --host 127.0.0.1 --port 19941 --token t0ken --cwd . --run-ms 15000
```

终端 B 调用：

```powershell
.\bin\net_shell_client.exe --host 127.0.0.1 --port 19941 --token t0ken --ping
.\bin\net_shell_client.exe --host 127.0.0.1 --port 19941 --token t0ken --session n1 --exec "echo quiet-net"
.\bin\net_shell_client.exe --host 127.0.0.1 --port 19941 --token wrong --ping
```

最后一条会输出 `[error] unauthorized`。也可以使用 `--interactive` 进入交互式远程 Shell。

### 智能体工具演示

```powershell
.\bin\agent_tool_demo.exe
```

该示例先打印一组工具 JSON Schema，再按脚本模拟智能体依次调用 `shell_exec`、后台作业、stdin 写入、终止作业、查看作业列表，并打印每次调用的 JSON 结果，适合直接作为智能体接入 zShell 的参考。

### LingoFuse 远程执行：智能体机远程用 GPU 节点跑命令并取回产物

终端 A（有 GPU、没有智能体的执行节点）：

```powershell
.\bin\lf_shell_server.exe --listen 0.0.0.0:19890 --advert 192.168.1.20:19890 --password lf-pass-1 --cwd .\work --run-ms 60000
```

终端 B（有智能体、没有 GPU 的调用端，也可以是另一台机器）：

```powershell
.\bin\lf_shell_client.exe --endpoint 192.168.1.20:19890 --password lf-pass-1 --ping
.\bin\lf_shell_client.exe --endpoint 192.168.1.20:19890 --password lf-pass-1 --cmd "powershell -NoProfile -ExecutionPolicy Bypass -File make_demo_png.ps1 -Out render_out.png" --fetch render_out.png .\render_out.png
```

第一条打印 `[ping] zShell service "ZShell" pid=... sessions=... requests=...`；第二条在 GPU 节点执行出图脚本，打印 `[cmd] state=done exit=0 duration=...ms` 与脚本回显，再经 `get_file` 把 `render_out.png` 原样拉回本机（`[fetch] render_out.png -> .\render_out.png (N bytes)`）。

#### 两端都能收发文件

一条 LingoFuse TCP 连接上同时存在两个 zShell 应用：服务端 `ZShell`（12 个 API）与客户端反向应用 `ZShellPeer`（`ping`、`get_file`、`put_file`）。A、B 两端都能主动发文件和收文件：

![zShell 双向文件通道：客户端 --send/--recv 与服务端控制台 send/recv 四条路径](docs/diagrams/lf-file-exchange.png)

- **A 机 → B 机（客户端推送）**：`lf_shell_client --endpoint ... --send input.png [remote_name]`，经 `put_file` 写入 B 的 `--cwd`；省略远端名时使用本地文件名。
- **B 机 → A 机（客户端拉取）**：`lf_shell_client --endpoint ... --recv out.png [local.png]`，经 `get_file` 从 B 的 `--cwd` 取回；省略本地名时使用远端文件名。
- **B 机 ↔ A 机（服务端主动）**：A 机用 `--local-app ZShellPeer` 发布反向文件端点并保持连接，B 机服务端控制台用 `send` / `recv` 推拉文件：

```powershell
# A 机：发布反向文件端点并保持连接 60 秒，期间可被 B 机推入/取走 .\agent 目录里的文件
.\bin\lf_shell_client.exe --endpoint 192.168.1.20:19890 --password lf-pass-1 --local-app ZShellPeer --local-dir .\agent --hold-ms 60000

# B 机（lf_shell_server 控制台，标准输入）：把 GPU 产物推给 A 机，或从 A 机拉输入文件
send render_out.png render_from_gpu.png
recv agent_input.bin got_from_agent.bin
```

`--upload` / `--fetch` 继续保留为 `--send` / `--recv` 的旧别名，单文件上限均为 64 MiB（二进制安全）。双进程回环实测脚本为 `scripts/test-lf-file-exchange.ps1`：4 条路径逐文件 SHA-256 一致，13 项断言全部通过。

同一功能也有图形界面演示：

```powershell
.\bin\lf_remote_studio.exe      # ① 启动本机节点 → ② 连接远程节点 → ③ 选示例并远程执行 → ④ 取回并预览 → ⑤ MCP / Z-AgentHub
```

完整部署、API、排障与安全边界见 [docs/lingofuse-transport.md](docs/lingofuse-transport.md)，界面与点击路径见 [docs/UI_DESIGN.md](docs/UI_DESIGN.md)。

### MCP API 与 Z-AgentHub 后台：把远程节点作为标准 MCP 工具

终端 A（远程节点）与终端 B（MCP 网关）：

```powershell
# 终端 A：远程 zShell 节点（GPU 执行端）
.\bin\lf_shell_server.exe --listen 127.0.0.1:19898 --advert 127.0.0.1:19898 --password lf-pass-1 --cwd .\work

# 终端 B：zShell MCP 网关（HTTP 模式，Bearer 令牌）
.\bin\lf_shell_mcp.exe --endpoint 127.0.0.1:19898 --password lf-pass-1 --session mcp --download-dir .\downloads --http 127.0.0.1:19911 --token mcp-demo-token
```

网关就绪后打印 `[ready] zShell MCP http="http://127.0.0.1:19911/mcp" tools=6 token=True`。MCP 客户端向 `http://127.0.0.1:19911/mcp` 发送 `initialize`、`tools/list`、`tools/call`；也可改用 `--stdio` 把网关作为标准 MCP stdio 服务嵌入客户端。

接入 Z-AgentHub 后台：按 [integrations/z-agenthub/README.md](integrations/z-agenthub/README.md) 用示例配置 `integrations/z-agenthub/z_agenthub.zshell.json` 启动 Hub，Hub 会把六个工具注册为 `mcp__zshell__zshell_*` 并通过自己的 `/mcp` 统一调度。端到端验证：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\test-mcp-agenthub.ps1 `
  -OutDir .\bin -AgentHubDir ..\Z-AgentHub -PythonExe python
```

脚本共 26 项断言（HTTP 鉴权与协议、六个工具、文件上传/执行/下载 SHA-256、stdio、真实 Z-AgentHub 注册与经 Hub 调用），通过输出 `RESULT  zshell mcp + agenthub: PASS`。协议细节、工具参数、返回 JSON 与 GUI ⑤ 区点击路径见 [docs/mcp-api.md](docs/mcp-api.md)。

---

## 示例一览

- `demos/shell_cli`：本地命令行与 REPL，单条命令、脚本文件、超时、起始目录、交互模式。
- `demos/agent_tool_demo`：模拟 AI 智能体工具调用循环，输出工具 Schema 与 JSON 结果。
- `demos/ipc_shell_server`：同机 zIPC Shell 守护服务，支持队列名、起始目录、运行时长。
- `demos/ipc_shell_client`：zIPC 客户端，支持 ping、单条命令、指定会话与交互模式。
- `demos/net_shell_server`：ZNetV2 远程 Shell 代理服务端，支持监听地址、端口、token 鉴权、起始目录、运行时长。
- `demos/net_shell_client`：ZNetV2 远程客户端，支持 ping、单条命令、指定会话、token、交互模式。
- `demos/lf_shell_server`：LingoFuse TCP 网格远程执行节点（GPU 机角色），把 12 个 zShell 操作注册为同名 API，支持应用名、监听/通告地址、接入密码、工作目录、运行时长、对端应用名与等待时长，并在标准输入控制台提供 `send` / `recv` / `peers` 双向文件收发命令。
- `demos/lf_shell_client`：LingoFuse 远程调用端（智能体机角色），支持 `--ping`、`--cmd`、`--send`、`--recv`（`--upload` / `--fetch` 兼容别名）及 `--local-app` / `--local-dir` / `--hold-ms` 反向文件端点，按命令行顺序执行。
- `demos/lf_shell_mcp`：原生 MCP 网关，支持 Streamable HTTP（`POST /mcp`、`GET /health`、Bearer / `X-MCP-Token`）与 stdio，暴露 `zshell_ping`、`zshell_exec`、`zshell_put_file`、`zshell_get_file`、`zshell_list_jobs`、`zshell_kill_job` 六个工具，供 MCP 客户端与 Z-AgentHub 后台调用。
- `demos/lf_remote_studio`：LCL 图形界面「远程执行工作室」，五区卡片完成启动节点 → 连接 → 远程执行 → 取回并预览 → MCP 网关与 Z-AgentHub 调用，浅/深双主题，支持 `--smoke` 自检与 `--auto --shot` 截图。
- `demos/shell_selftest`：43 项端到端自测，覆盖五大层并打印逐项 PASS/FAIL 与汇总。

各示例参数与输出说明见 `demos/README.md`。

---

## 验证与边界

2026-12-26 跨平台测试结论（分级口径：L1 运行级、L2 编译级、L3 未实测；完整记录见 [docs/cross-platform-testing.md](docs/cross-platform-testing.md)）：

![zShell 跨平台测试矩阵：6 个目标、9 个控制台示例全部构建通过](docs/diagrams/cross-platform-matrix.png)

- Linux x86_64（L1，FPC 3.2.2 原生）：9 个控制台示例全部编译通过；`shell_selftest` 输出 `pass=43 fail=0`；`shell_cli -c "echo cli-works && uname -s"` 输出 `cli-works` 与 `Linux`；`agent_tool_demo` 退出码 0（49 行）；zIPC 与 ZNetV2 跨进程 ping / 执行命令 / 错误 token 拒绝通过；LingoFuse 跨进程 TCP 回环完成 ping、远程执行写文件、`--fetch` 取回、`--upload` 上传，取回与上传文件两侧 SHA-256 一致，错误密码连接失败并退出 1。
- Linux ARM64（L1，FPC 3.3.1 交叉编译 + QEMU 6.2.0 用户态仿真，非物理硬件）：9 个控制台示例全部编译通过；`shell_selftest` 输出 `pass=43 fail=0`；`shell_cli` 与 `agent_tool_demo` 正常；LingoFuse 两个 QEMU ARM64 进程间 ping、远程执行、取回、上传通过且 SHA-256 一致，错误密码被拒绝。
- macOS x86_64 与 macOS arm64（Apple Silicon）（L2，FPC 3.3.1 交叉编译 + macOS SDK 14.2 + clang/LLD 14）：各 9 个控制台示例全部编译链接通过，产物分别为 `Mach-O 64-bit x86_64 executable` 与 `Mach-O 64-bit arm64 executable`，动态库依赖仅 `libSystem.B.dylib`；未在 macOS 真机运行。
- FreeBSD x64（L2，FPC 3.3.1 交叉编译 + clang/LLD 14 + FreeBSD sysroot）：9 个控制台示例全部编译链接通过，产物为 FreeBSD 15.0 ELF 64 位可执行文件；未在 FreeBSD 上运行。
- 本轮为 Linux / macOS 交叉编译修复了 3 处跨平台缺陷：`cd` 同时剥离单引号与双引号（`source/Z.Shell.Session.pas`）、FPC/Linux 下 `GetModuleName(0)` 为空时回退到可执行文件路径加载 `libz_ipc.so`（`dep/zNetV2/source/Z.IPC.API.pas` 及同名副本）、SIGPIPE 处理改用可移植的 `signalhandler` 类型（`dep/zNetV2/source/Z.ShellRunner.pas`）；改动后 Windows `build.ps1` 全量回归通过，`shell_selftest.exe` 仍为 `pass=43 fail=0`。

本轮在 Windows x64 + FPC 3.2.2 上完成并通过的验证：

- `build.ps1` 在干净输出目录编译出全部 11 个可执行文件（10 个控制台示例，其中新增 MCP 网关 `lf_shell_mcp.exe`，另含 `lazbuild` 构建的 `lf_remote_studio.exe`）。
- `shell_selftest.exe` 输出 `pass=43 fail=0`（新增 LingoFuse TCP 传输组 10 项），开启静默模式后 CrossSocket 日志噪声为 0 行。
- zIPC 跨进程实测：`ipc_shell_server` + `ipc_shell_client` 的 ping、执行命令、同会话环境变量保留、退出码 0 均通过。
- ZNetV2 跨进程实测：`net_shell_server` + `net_shell_client` 的 ping、执行命令、同会话环境变量保留、错误 token 被拒绝均通过；服务端仅有 `[ready]` 就绪行。
- LingoFuse 跨进程实测（2026-12-26）：`lf_shell_server` 与 `lf_shell_client` 两个独立进程经 TCP 网格完成 ping、远程执行与产物取回；错误密码连接失败并报 `LF_PrepareDone failed`。
- LingoFuse 双向文件收发实测（2026-12-26）：`scripts/test-lf-file-exchange.ps1` 启动 `lf_shell_server` 与 `lf_shell_client` 两个真实进程，覆盖客户端 `--send` / `--recv` 与服务端控制台 `send` / `recv` 共 4 条路径（含 `--local-app ZShellPeer` 反向端点），逐文件 SHA-256 一致，13 项断言全部通过（`RESULT  lf file exchange: PASS`）；改动后 `shell_selftest` 回归仍为 `pass=43 fail=0`。
- MCP API 与 Z-AgentHub 后台实测（2026-12-26）：`scripts/test-mcp-agenthub.ps1` 启动真实 `lf_shell_server.exe`、`lf_shell_mcp.exe` 与 Z-AgentHub 后台，覆盖 HTTP `/health`、令牌鉴权 401、`initialize`（协议 `2025-06-18`）、通知 202、`tools/list`（6 个工具）、非法 JSON `-32700`、`zshell_ping`、`zshell_put_file` + `zshell_exec` + `zshell_get_file` 往返 SHA-256 一致、`zshell_list_jobs`、非零退出码、未知工具 `isError`、stdio 模式，以及 Hub `/api/health`、`/api/tools` 注册六个 `mcp__zshell__*` 工具并经 Hub `/mcp` 调用 ping / exec / put_file / get_file，26 项断言全部通过（`RESULT  zshell mcp + agenthub: PASS`）。
- `lf_remote_studio.exe --smoke` 输出 `RESULT pass=10 fail=0 ok=true`（服务启动、连接、ping、session_open、submit + 异步结果、put_file、get_file 字节一致、缺失文件报错、远程出图脚本、预览解码）；`--auto --preset=2` 在真实 Z-AgentHub 在线时完成 ⑤ 区 MCP 网关启动、工具列表与经 Hub 执行 `echo MCP-via-Z-AgentHub`，浅/深双主题 1240×1020 实机截图见 `docs/screenshots/`。
- `agent_tool_demo` 退出码 0，完整输出工具 Schema 与 49 行工具交互记录。
- 自包含洁净克隆复验（2026-12-26）：从 Gitee 匿名 `git clone --depth 1`（666 个文件）到全新目录，直接运行 `build.ps1` 编译全部 10 个示例通过（191 s），`shell_selftest.exe` 输出 `pass=43 fail=0`，`lf_remote_studio.exe --smoke` 输出 `pass=10 fail=0 ok=true`，`scripts/verify-selfcontained.ps1` 输出 `SELF-CONTAINED: PASS (0 problems)`；`fpc -vt` 编译日志显示除 FPC 安装配置外只打开克隆目录内的文件。

完整记录与数字见 [docs/verification.md](docs/verification.md) 与 [docs/cross-platform-testing.md](docs/cross-platform-testing.md)，自包含构建细节见 [docs/self-contained-build.md](docs/self-contained-build.md)。

未验证或需要使用者注意的边界：

- 物理 ARM64 设备、macOS 真机（Intel 与 Apple Silicon）与 FreeBSD 真机上的运行：尚未实测；Linux ARM64 的通过结果来自 QEMU 用户态仿真，macOS 与 FreeBSD 仅为交叉编译链接级（L2）。Linux / macOS 下的 LCL 图形界面 `lf_remote_studio` 未编译、未运行；Unix 下的 `libz_ipc.so` 需要按 `dep/zIPC/BUILD_LINUX.md` 自行构建，FreeBSD 的 `libz_ipc.so` 未构建与测试。
- Delphi（Win32/Win64）未实测，目前只验证 FPC 3.2.2（Windows x64、Linux x86_64 原生）与 FPC 3.3.1（交叉目标）。
- ZNetV2 与 LingoFuse 网格本身都不是加密传输；token / password 鉴权只能防止未授权调用，不能防止网络窃听或中间人攻击。不要把服务直接暴露到公网或不可信网络，应只监听回环、内网，或置于 TLS / VPN / 跳板机之后。
- 新增的 MCP 单元、`lf_shell_mcp` 与 GUI ⑤ 区目前只在 Windows x64 + FPC 3.2.2 / Lazarus 上完成编译与运行级实测；Linux、ARM64、macOS、FreeBSD 尚未用新 MCP 代码重跑跨平台构建与测试。MCP 网关默认只监听回环，示例令牌仅用于本机演示。
- 远程执行会以服务端进程的权限运行任意命令，命令字符串不做沙箱隔离与参数白名单；只应对受信任的客户端开放。
- zShell 对第三方依赖 `dep/zNetV2` 做了一处运行时生命周期补丁、`Z.Define.inc` 替换，以及两处跨平台修复（`GetModuleName(0)` 为空时回退可执行文件路径加载 `libz_ipc.so`、SIGPIPE 处理改用可移植的 `signalhandler` 类型），详见 `docs/dependency-patch-znetv2.md`；升级依赖副本时必须逐项复核这些改动是否仍需要。

---

## 授权与法律风险自评清单（使用前必读）

本清单不是法律意见，也不构成任何权利无瑕疵担保。使用者应自行评估并承担使用、修改与再分发的全部风险与合规义务。

- **许可模式**：`source/` 与 `demos/` 为作者原创，采用 MIT License（Copyright (c) 2026 老张 (PassByYou888)）；根 `LICENSE` 说明整体适用 MIT，第三方依赖部分保留其上游许可，不把这些依赖改写成 zShell 原创。
- **第三方依赖**：`dep/zNetV2`、`dep/zIPC` 与 `dep/lingofuse` 来自 Z 系同名上游仓库，均为 MIT License（Copyright (c) 2026 老张），覆盖源码、文档与二进制运行库；逐项文件、来源、修改声明见 `THIRD_PARTY_NOTICES.md`，许可全文见 `LICENSES/`（含 `MIT-LingoFuse.txt`）。
- **随附二进制**：`dep/zNetV2/binary/` 中除 `z_ipc_*` 外还包含 jemalloc、tcmalloc、mimalloc、Snappy 等第三方原生 DLL 与说明文档；它们不是 zShell 原创，上游许可（BSD-2-Clause、BSD-3-Clause、MIT 等）需自行核对并保留声明，商业分发前建议直接使用上游发布包或补齐完整许可文本。
- **修改声明**：依赖副本的一处运行时代码补丁（`dep/zNetV2/source/Z.FP.Net.CrossSocket.Base.pas`）与一处配置替换（`dep/zNetV2/source/Z.Define.inc`）属于 zShell 为适配 FPC 所做的修改；`dep/lingofuse/` 的 3 个 Pascal 单元仅把 `{$I}` 包含路径改指向 `..\zNetV2\source\Z.Define.inc`。以上均已在通知文件与源码注释中注明；其余依赖文件与上游拷贝一致。
- **安全与运维风险**：zShell 执行的是真实系统命令，远程模式等同于把服务端账户的 Shell 权限交给通过鉴权的客户端；请自行评估网络隔离、最小权限账户与审计要求。
- **无担保**：软件按“现状”提供，不附带任何明示或默示担保；使用者应自行在目标平台复测功能、性能与安全性。
- **快速自评**：会分发源码或二进制？保留根 `LICENSE`、`THIRD_PARTY_NOTICES.md` 与 `LICENSES/` 及源文件版权头；要闭源再分发？MIT 允许但必须保留版权与许可声明；要商业分发随附的第三方 DLL？先补齐对应上游许可文本；不接受以上任一风险？不要使用或分发，或先替换为自有实现。

---

## 相关项目与致谢

zShell 依赖并随仓附带 Z 系上游项目 **zNetV2**（网络传输、`Z.ShellRunner` 跨平台子进程执行、公共基础库）、**zIPC**（同机共享内存 RPC）与 **LingoFuse**（TCP 网格与跨语言调用，`dep/lingofuse`），以及 zNetV2 中的 `Z.IPC.API` / `Z.IPC.Helper` Pascal 绑定。感谢这些上游工作的积累。zShell 的定位是把它们组合成可嵌入、可远程、可供智能体调用的统一 Shell 执行层，并公开踩过的 FPC 接口生命周期坑与修复方案，方便后来者复用。

---

## 技术体系构成

按项目源码文件归类：

- 跨语言 RPC 与分布式体系（S07）
- 服务器体系：网络底层与 IO 引擎（S03）、传统 ZNet 直连网络（S04）、C4 服务器（S05）、服务器 VM（S06）
- 基础库体系（S01）
- 对象数据与存储体系（S02）
- 脚本引擎与 Pascal VM 体系（S08）

---

## 代码量统计

- 代码行（非空、非注释）：650,298 行
- 物理行：817,709 行
- 代码文件：556 个
- 语言构成：Pascal 646,665 行（99.4%）；C/C++ 2,548 行（0.4%）；ASM 830 行（0.1%）；Shell/Bat/PS 255 行（0.0%）
- 统计口径：代码行为非空且非注释行，不统计二进制、窗体与工程描述文件。

---

## AI 重生成成本假设估算

> 说明：本仓库代码不一定是全部由 AI 生成，很多可能由人工编写；以下仅为“如果本项目全部代码由 AI 从零重新生成”的假设性估算，不代表实际发生费用。价格按 2026 年 12 月 API 标价（1 美元 ≈ 7.1 元人民币）；假设白天工作（不使用 DeepSeek 夜间空闲折扣），按统计学估算，平均每个项目会失败 3 次以上；这里按 3 次失败保守计算（1 次成功 + 3 次失败重试，共 4 次尝试），每轮尝试按源码 token 的输入 5 倍、输出 2 倍计算，不含缓存与 Batch 折扣。
>
> 所有项目都不是凭空造出来的，而是在反反复复的失败、跌倒与重试中不断尝试做出来的，这也是 AI 智能体开发项目的常态。在智能体与 AI 时代普及之前，作者经常推翻自己的设计与架构；每一次推翻都是一次进步，每一次推翻也都是从头再来。大家可以从 ZServer4D，以及从 ZNet 到 ZNetV2 等项目的演进中看到这种蛛丝马迹。

- 源码规模：约 8,235,150 tokens（按 3.34 字符/token 抽样换算）
- 假设 token 消耗：输入约 164,703,000 tokens、输出约 65,881,200 tokens
- DeepSeek（deepseek-v4-pro 白天价）：约 ¥3,261（$459）
- Claude（Claude Sonnet 5.5/5.6）：约 ¥7,016（$988）
- GPT（GPT-6.2 Sol）：约 ¥7,016（$988）

---

## 关于作者

**老张（QQ: 600585）** — 独立开发者（PassByYou888），长期维护 Z 系开源项目。项目与反馈：<https://github.com/PassByYou888>。
