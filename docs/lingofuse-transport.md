# zShell over LingoFuse：跨机远程执行与双向文件收发

> 适用版本：zShell `main`（LingoFuse 传输层 + 双向文件收发加入后）。本文给出架构、Mermaid 流程图与时序图、LingoFuse API 映射、命令行与 GUI 示例、双向文件收发、安全边界和排障手册。
> 关联文档：[architecture.md](architecture.md)、[protocol.md](protocol.md)、[security.md](security.md)、[verification.md](verification.md)、[UI_DESIGN.md](UI_DESIGN.md)、[mcp-api.md](mcp-api.md)（在 LingoFuse 传输层之上暴露 MCP API 并接入 Z-AgentHub 后台）。

## 1. 要解决的问题

场景是“两台机器各缺一半”：

- A 机（智能体机）：跑着智能体 / 编排脚本，**没有 GPU**。
- B 机（执行机）：**没有智能体，但有 GPU**，能跑生图、推理、转码等命令行程序。

目标是在 A 机发出一条命令，让 B 机执行，再把 B 机生成的文件（例如一张 PNG）原样送回 A 机。zShell 原有的 zIPC（同机共享内存）与 ZNetV2（自有 TCP 协议）只能覆盖同机或单一自研网络栈；本轮把传输层接到 **LingoFuse 范式**上：LingoFuse 负责 TCP 网格内的服务发现、连接维护与跨语言调用，zShell 负责 Shell 协议、会话/作业管理以及二进制产物传输。两端都要能简单地收发文件：A 机既能给 B 机发输入文件、也能收 B 机产物；B 机既能从 A 机收文件、也能主动把结果推回 A 机。实现方式是同一条 TCP 连接上并存两个 zShell 应用：服务端 `ZShell`（12 个 API）与客户端 `--local-app ZShellPeer` 发布的反向文件应用（`ping` / `get_file` / `put_file`）。

```mermaid
flowchart LR
  subgraph A["A 机 · 智能体机（无 GPU）"]
    AG["智能体 / 脚本 / GUI"]
    CL["TShellLFClient<br/>LingoFuse 调用端"]
    AG --> CL
  end
  subgraph NET["LingoFuse TCP 网格"]
    M["LingoFuse Mesh<br/>host:port（默认 9898）<br/>应用名 ZShell · 12 个 API"]
  end
  subgraph B["B 机 · GPU 执行节点"]
    SV["TShellLFServer<br/>一个操作一个 API 回调"]
    SVC["TShellService<br/>会话 / 作业 / 文件通道"]
    SH["系统 Shell<br/>cmd.exe / sh<br/>生图命令等"]
    FS["工作目录<br/>render_out.png"]
    SV --> SVC --> SH --> FS
  end
  CL <-->|"LF_Call(op, payload)"| M
  M <-->|"LF 回调派发"| SV
  FS -->|"get_file 二进制回传"| SVC --> SV --> M --> CL
```

![zShell 双向文件通道：客户端 --send/--recv 与服务端 console send/recv 四条路径](diagrams/lf-file-exchange.png)

## 2. 分层与数据流

1. **线协议不变**：`Z.Shell.Protocol.pas` 的 `TShellRequest` / `TShellResponse` 仍然用 DFE 编码；LingoFuse 传输只是在调用载荷里携带同一份 DFE 字节，并把 `Op` 提升为 LingoFuse API 名（`ping`、`submit`、`result`、`get_file` 等 12 个）。服务端回调总是以 API 名为准覆写请求的 `Op`，客户端伪造 `Op` 不会越权。
2. **一操作一 API**：`Z.Shell.LingoFuse.pas` 中 `TShellLFServer.Start` 依次 `LF_CreateApp → LF_BindApp → LF_RegisterCall × 12 → LF_ResetPrepare → LF_PrepareService(listen, advert) → LF_PrepareClient(advert, nil) → LF_PrepareDone`，把每个 zShell 操作注册成名为 `ping`、`session_open`、`submit`、`status`、`result`、`kill`、`stdin`、`stdin_close`、`jobs`、`close_session`、`get_file`、`put_file` 的 API。
3. **二进制产物通道**：`get_file`（下载）与 `put_file`（上传）使用 `TShellRequest.Payload` / `TShellResponse.Payload`（`TBytes`，≤ 64 MiB）承载任意字节，DFE 层用 `TMS64` 内存流写出，NUL 等所有字节值可无损往返；超过上限或文件不存在返回带 `get_file: ` 前缀的错误文本。
4. **同进程复用**：LingoFuse 每个进程只能 `LF_PrepareDone` 一次，单元级标志 `ShellLFMeshPrepared` 让同一进程内的 `TShellLFClient` 直接复用已就绪的网格（GUI 演示即如此：一个窗口同时扮演两端）。
5. **非阻塞轮询**：LingoFuse 服务工作线程池有限，服务端对 `result` 操作强制把 `WaitMS` 置 0；客户端提交后按 20~50 ms 间隔轮询 `result`，避免占用网格工作线程。
6. **客户端反向应用**：`TShellLFClient.EnableLocalApp(AppName, Dir)` 在 `Connect` 前登记反向应用；连接时通过 `LF_PrepareClient(Endpoint, appHnd)` 把 `ZShellPeer`（`ping`、`get_file`、`put_file`，由本地 `TShellService` 处理）发布进同一个网格，文件默认落盘在 `Dir`（`--local-dir`）。服务端进程用 attached `TShellLFClient`（`ShellLFMeshPrepared` 已就绪）按应用名调用它：`TShellLFServer.SendFileToPeer` / `ReceiveFileFromPeer` / `PeerAvailable`。反向应用只在客户端进程存活且客户端已连接时可见（`LF_CheckApp('ZShellPeer') = 1`）。

### 2.1 远程执行 + 产物回传时序

```mermaid
sequenceDiagram
  autonumber
  participant Agent as A 机 TShellLFClient
  participant Mesh as LingoFuse TCP 网格
  participant Node as B 机 TShellLFServer
  participant Svc as TShellService / TShellSession
  participant Shell as B 机系统 Shell

  Agent->>Mesh: Connect(endpoint, password)
  Agent->>Mesh: Call("ping")
  Mesh->>Node: LFCb_Ping
  Node-->>Agent: "zShell service \"...\" pid=... sessions=... requests=..."
  Agent->>Mesh: Call("session_open", SessionID, Cwd)
  Mesh->>Node: LFCb_SessionOpen
  Node-->>Agent: Ok, SessionID, Text=工作目录
  Agent->>Mesh: Call("submit", Cmd="生图命令")
  Mesh->>Node: LFCb_Submit
  Node->>Svc: HandleRequest(submit)
  Svc->>Shell: 后台启动作业
  Svc-->>Agent: Ok, JobID, State=running
  loop 每 20~50 ms 轮询直到非 running 或超时
    Agent->>Mesh: Call("result", JobID, WaitMS=0)
    Node-->>Agent: State=running / done, ExitCode, StdOut, DurationMS
  end
  Agent->>Mesh: Call("get_file", "render_out.png")
  Mesh->>Node: LFCb_GetFile
  Node-->>Agent: Ok, Payload=PNG 原始字节（≤ 64 MiB）
  Agent->>Agent: 写本地缓存并加载预览 / 交给下游智能体
```

### 2.2 启动与关闭流程

```mermaid
flowchart TD
  S0["TShellLFServer.Create(Service, AppName)"] --> S1["Start(Listen, Advert, Password)"]
  S1 --> S2["LF_SetOption ConsoleOutput=False / Quiet=True / password"]
  S2 --> S3["LF_CreateApp + LF_BindApp"]
  S3 --> S4["LF_RegisterCall × 12（每操作一个 cdecl 回调）"]
  S4 --> S5["LF_ResetPrepare"]
  S5 --> S6["LF_PrepareService(Listen, Advert)"]
  S6 --> S7["LF_PrepareClient(Advert, nil)：自连以发布 API 广播"]
  S7 --> S8["LF_PrepareDone：就绪，Started=True"]
  S8 --> S9["Stop：LF_ExitMainThread → LF_FreeApp → LF_Shutdown"]
  C0["TShellLFClient.Create(AppName, Endpoint)"] --> C1{"ShellLFMeshPrepared？"}
  C1 -->|"是（同进程已有服务）"| C2["复用网格，轮询 LF_CheckApp 等应用出现"]
  C1 -->|"否"| C3["LF_SetOption + LF_ResetPrepare + LF_PrepareClient(Endpoint, nil) + LF_PrepareDone"]
  C2 --> C4["Connected=True"]
  C3 --> C4
```

### 2.3 双向文件收发时序（客户端反向应用）

```mermaid
sequenceDiagram
  autonumber
  participant A as A 机 lf_shell_client（--local-app ZShellPeer）
  participant Mesh as LingoFuse TCP 网格（一条连接）
  participant B as B 机 lf_shell_server（app ZShell）
  participant BC as B 机控制台（stdin）

  A->>Mesh: Connect + LF_PrepareClient(endpoint, ZShellPeer)
  A->>B: Call("ZShell" / ping 或 --send/--recv)
  B->>BC: 打印 [ready] + [console] peer-app="ZShellPeer"
  Note over A,B: ① 客户端 --send → put_file → B 的 --cwd 落盘
  Note over A,B: ② 客户端 --recv → get_file ← B 的 --cwd
  BC->>B: send gpu_result.bin agent_received.bin
  B->>Mesh: LF_CheckApp("ZShellPeer") + attached Call("put_file")
  Mesh->>A: LFCb_LocalPutFile → 本地 TShellService → 写入 --local-dir
  A-->>B: Ok
  BC->>B: recv agent_input.bin agent_pulled.bin
  B->>Mesh: Call("ZShellPeer" / get_file)
  Mesh->>A: LFCb_LocalGetFile → 读取 --local-dir → Payload
  A-->>B: Ok + Payload
  B->>B: 写入 --cwd / console 指定路径
  A->>A: --hold-ms 期间 CheckThreadSynchronize 保持回调可用
```

## 3. 能力清单

- **传输**：LingoFuse TCP 网格（`host:port`，默认服务端监听 `0.0.0.0:9898`；也支持 `ipc:name` 本机端点）。
- **鉴权**：`TShellLFServer.Start(..., APassword)` 透传 LingoFuse `password` 选项；密码不一致时客户端 `Connect` 失败并给出 `LF_PrepareDone failed: <端点>`。未设密码即不鉴权，仅限受信任内网。
- **远程执行**：提交命令、轮询结果、退出码、耗时、stdout/stderr 文本；会话工作目录可指定，同一会话的内置命令状态（`cd`、`set` 等）保留。
- **二进制产物**：`GetFile(RemotePath, Data, Error, SessionID)` 与 `PutFile(RemotePath, Data, Error, SessionID)`，单文件 ≤ 64 MiB，二进制安全。
- **两端都能收发**：客户端 `--send` / `--recv` 直接推拉 B 机文件；服务端控制台 `send` / `recv` 通过客户端反向应用 `--local-app ZShellPeer` 主动推送到 A 机、从 A 机取回文件（`SendFileToPeer` / `ReceiveFileFromPeer`），两端对等。
- **多端一致**：`ping`、`session_open`、`submit`、`status`、`result`、`kill`、`stdin`、`stdin_close`、`jobs`、`close_session` 与 zIPC / ZNetV2 共享同一 `TShellService` 实现与 DFE 帧格式。

## 4. 客户端 API（`Z.Shell.LingoFuse.pas`）

- `TShellLFServer.Create(AService = nil; AAppName = 'ZShell')`：`AService` 为空时内部自建并释放 `TShellService`，也可以注入已有服务（自测与 GUI 演示都注入 `TShellService.Create('...')`）。
- `Start(AListenAddr = '0.0.0.0:9898'; AAdvertAddr = ''; APassword = ''): Boolean`：`AAdvertAddr` 为空时由监听地址推导对外地址（`0.0.0.0` 换成 `127.0.0.1`；跨机部署时请显式传本机内网地址，例如 `192.168.1.20:9898`）。
- `Stop`；只读属性 `AppName`、`ListenAddr`、`AdvertAddr`、`Password`、`Started`、`LastError`、`CallCount`。
- `PeerAvailable(APeerApp = 'ZShellPeer'): Boolean`：网格里是否可见客户端发布的文件应用；`SendFileToPeer(APeerApp, ARemotePath, AData, out AError, ASessionID, ATimeoutMS): Boolean` 与 `ReceiveFileFromPeer(...)`：服务端进程内部创建 attached `TShellLFClient(APeerApp, FAdvertAddr)`，调用对方 `put_file` / `get_file`，超时取 `max(ATimeoutMS, 15000)` 毫秒；调用后即释放临时客户端（不拆网格）。
- `TShellLFClient.Create(AAppName = 'ZShell'; AEndpoint = '127.0.0.1:9898')`。
- `EnableLocalApp(AAppName = 'ZShellPeer'; ALocalDir = ''): Boolean`：必须在 `Connect` 之前调用；登记客户端自己的反向文件应用，`ALocalDir` 为空时用进程当前目录，文件路径相对该目录解析。同进程网格已被占用（attached 场景）时不重复发布，返回 `False` 且 `LocalActive = False`。
- `Connect(AEndpoint = ''; APassword = ''; TimeoutMS = 15000): Boolean`：设置端点/密码并加入网格，等待服务应用可见；同进程服务已就绪时直接复用网格；已启用反向应用时调用 `LF_PrepareClient(Endpoint, FAppHnd)` 发布它。
- `Disconnect`、`Connected`；只读属性 `AppName`、`Endpoint`、`Password`、`LastError`、`CallCount`；反向应用属性 `LocalAppName`、`LocalDir`、`LocalActive`、`LocalCallCount`（返回 `ping/get_file/put_file` 的有效调用计数）。
- `Call(Req; TimeoutMS = 15000): TShellResponse`：编码 DFE、调用同名 API、解码响应；客户端未连接时返回 `Error = 'lf client not connected'`。
- `Ping(out ServerInfo; TimeoutMS): Boolean`；`GetFile(...)`；`PutFile(...)`。
- `ShellLFDeriveAdvertAddr(ListenAddr): string`：把 `0.0.0.0:port` 或 `:port` 推导为 `127.0.0.1:port`，`ipc:name` 原样返回。

## 5. 命令行示例

先在输出目录构建（`powershell -ExecutionPolicy Bypass -File .\build.ps1 -OutDir <输出目录>`），两个控制台演示位于 `<输出目录>`：

- 启动执行节点（B 机 / GPU 机）：

  ```text
  lf_shell_server.exe --listen 0.0.0.0:19890 --advert 192.168.1.20:19890 --password lf-pass-1 --cwd <工作目录>
  ```

  就绪后打印一行 `[ready] zShell LingoFuse server app="ZShell" listen=0.0.0.0:19890 advert=... auth=True pid=... cwd="..."`，紧接着打印 `[console] peer-app="ZShellPeer" wait-ms=5000`，退出时打印累计 `lf_calls`、`requests`、`sessions`。启动后持续从标准输入读控制台命令（每条一行）：`send <local> [remote]` 把本地文件（相对 `--cwd`）推给客户端反向应用（`remote` 缺省用本地文件名）、`recv <remote> [local]` 从客户端拉文件写到本地（`local` 缺省用远程文件名）、`peers` 查看网格里是否有客户端反向应用、`help`、`quit` / `exit`。其他参数：`--app`、`--peer-app`（反向应用名，默认 `ZShellPeer`）、`--peer-wait-ms`（等待反向应用出现/响应的毫秒数，默认 5000）、`--run-ms`（定时退出，便于脚本化验收）。

- 在智能体机（A 机）发命令并取回产物：

  ```text
  lf_shell_client.exe --endpoint 192.168.1.20:19890 --password lf-pass-1 ^
      --ping ^
      --cmd "powershell -NoProfile -ExecutionPolicy Bypass -File make_demo_png.ps1 -Out render_out.png" ^
      --fetch render_out.png .\render_out.png ^
      --upload job.json remote_job.json
  ```

  客户端按命令行出现顺序执行动作（`--ping`、`--cmd`、`--send`、`--recv` 可任意排序），`--cmd` 打印 `[cmd] state=done exit=0 duration=...ms` 与 stdout/stderr，`--send` 打印 `[send] <本地> -> <远程> (N bytes)`，`--recv` 打印 `[recv] <远程> -> <本地> (N bytes)`；`--fetch` / `--upload` 保留为 `--recv` / `--send` 的旧别名（输出标签仍为 `[fetch]` / `[upload]`）；任一动作失败时最终以退出码 1 结束。其他参数：`--app`、`--session`（默认 `default`）、`--timeout`（默认 15000）；不带动作参数时默认执行一次 `--ping`。

#### 5.1 两端都能收发文件

| 方向 | 发起方命令 | 经过的 API | 落盘位置 |
| --- | --- | --- | --- |
| A → B | 客户端 `--send <本地> [远程]` | `ZShell.put_file` | B 机 `--cwd` 相对路径 |
| B → A | 客户端 `--recv <远程> [本地]` | `ZShell.get_file` | A 机 `<本地>` |
| B → A | 服务端控制台 `send <本地> [远程]` | `ZShellPeer.put_file` | A 机 `--local-dir` 相对路径 |
| A → B | 服务端控制台 `recv <远程> [本地]` | `ZShellPeer.get_file` | B 机 `--cwd` 相对路径 |

要让服务端控制台能主动推送/拉取，客户端需在 `Connect` 前启用反向应用，并在操作完成后保持连接一段时间让服务端的回调送达：

```text
rem A 机：登记反向应用 ZShellPeer（文件落在 .\agent），并保持连接 7 秒
lf_shell_client.exe --endpoint 192.168.1.20:19890 --password lf-pass-1 ^
    --local-app ZShellPeer --local-dir .\agent --hold-ms 7000 --recv render_out.png

rem A 机：把输入文件推给 B 机工作目录
lf_shell_client.exe --endpoint 192.168.1.20:19890 --password lf-pass-1 ^
    --local-app ZShellPeer --local-dir .\agent --hold-ms 7000 ^
    --send .\agent\agent_to_gpu.bin
```

```text
rem B 机控制台（lf_shell_server 运行中直接键入）
send gpu_result.bin agent_received.bin
recv agent_input.bin agent_pulled.bin
peers
quit
```

客户端会先打印 `[local-app] name="ZShellPeer" active=True dir="...\agent"`，收到服务端推送时打印 `[hold] serving local app "ZShellPeer" for 7000 ms`，结束时打印 `[hold] done local_calls=N`（`local_calls` 为反向应用实际处理的调用数）。未加 `--local-app` 时客户端不发布反向应用，服务端 `send/recv` 会等待 `--peer-wait-ms` 后报 `peer app "ZShellPeer" not found`。

> 调用时机：同一连接上不要同时双向发起 `LF_Call`。实测客户端正在 `--recv` 时服务端立刻执行控制台 `send`，客户端偶发 `lf: malformed or empty response frame`；让一端先完成再发起即可稳定——客户端先做完自己的 `--send/--recv` 进入 `--hold-ms` 窗口（看到 `[hold] serving local app`）后，再由服务端控制台执行 `send` / `recv`。`scripts/test-lf-file-exchange.ps1` 即按此顺序驱动。

- 双向文件收发端到端测试：`powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\test-lf-file-exchange.ps1 -OutDir <输出目录>` 拉起真实双进程（`lf_shell_server.exe` + `lf_shell_client.exe`），覆盖上表四条路径，用随机二进制（含 0..255 全值字节）做 SHA-256 比对，共 13 项断言，通过时输出 `RESULT  lf file exchange: PASS`；端口默认 `19000 + PID%1000`，可用 `-Port` 指定。
- 自测覆盖：`shell_selftest.exe` 的 `--- E. LingoFuse TCP transport ---` 段在同进程起服务 + 连网格，验证 ping、session_open、submit/异步结果、256 字节全值二进制 put/get 往返、缺失文件报错与断开，共 10 条 LingoFuse 断言（整包 `pass=43 fail=0`）；客户端反向应用与四条收发路径由上面的 `scripts/test-lf-file-exchange.ps1` 双进程端到端测试覆盖。

## 6. GUI 演示 `lf_remote_studio`

LCL 单窗口四区（详见 [UI_DESIGN.md](UI_DESIGN.md) 与 `demos/lf_remote_studio/`）：

- **① 本机节点 · 模拟 GPU 执行端**：填监听地址、应用名、接入密码，点「启动本机节点」在本机起 `TShellLFServer`；「停止」先断开客户端再停服务。
- **② 远程连接 · 智能体机 / 调用端**：填 `host:port` 端点、应用名、密码，点「连接远程节点」「Ping 探测」「断开」。可连本机节点，也可连另一台运行 `lf_shell_server` 的 GPU 机。
- **③ 远程作业**：快捷示例下拉（`echo remote-ok`、`hostname`、生成演示图 `render_out.png`、`ver`），编辑命令后点「远程执行」，输出区显示 stdout/stderr 与 `[done] state=... exit=... duration=...ms`。
- **④ 产物回传**：填远程文件名点「取回并预览」，经 `get_file` 拉回本机后解码进 `TImage` 预览，并显示文件大小与像素尺寸。

演示中的「模拟 GPU 出图」由 `demos/lf_remote_studio/scripts/make_demo_png.ps1` 用 System.Drawing 矢量绘制一张 960×540 的流程图 PNG（非 AI 生成图），作为远程 GPU 生成物的替身；替换为真实生图命令（Stable Diffusion、ComfyUI CLI 等）即可用于实际场景。

自动化开关：`--smoke`（内置 10 条断言，写 `--log=<路径>` 后退出）、`--auto --preset=N`（自动起本地节点、连接、执行示例、取回预览）、`--shot=<png>`（保存纯客户区截图后退出）、`--theme=light|dark`（临时主题，不写 ini）。诊断开关：环境变量 `ZSHELL_STUDIO_TRACE=1` 会在可执行文件旁追加 `lf_remote_studio_trace.log`。

## 7. 部署要点

1. **B 机（GPU 节点）**：用低权限专用账户运行 `lf_shell_server.exe`（或 GUI 演示中的本机节点）；`--listen 0.0.0.0:9898` 对外监听，`--advert` 填 A 机能访问到的 B 机地址；设 `--password`；把生图程序与脚本放进 `--cwd` 工作目录。需要主动给 A 机推文件时，在控制台用 `send` / `recv`（依赖 A 机启用 `--local-app`）。
2. **A 机（智能体机）**：把 `Z.Shell.*` 单元、`dep/lingofuse` 与 zNetV2 依赖编进自己的客户端，或用 `lf_shell_client.exe` / `lf_remote_studio.exe`；以 `session_open` 设好工作目录后提交命令，再 `GetFile` 取回产物。需要让 B 机主动收发文件时，在 `Connect` 前 `EnableLocalApp`（CLI 为 `--local-app`、`--local-dir`），并用 `--hold-ms` 或自建消息循环保持客户端在线。
3. **网络**：LingoFuse 网格不加密，跨机仅限受信任内网/VPN 或 SSH 隧道；不要把端口直接暴露公网。
4. **防火墙**：放行 B 机 TCP 9898（或自选端口）入站。
5. **跨平台**：Pascal 单元与 LCL 窗体均为跨平台写法；原生/交叉编译测试结果见 [cross-platform-testing.md](cross-platform-testing.md)（Windows 与 Linux x86_64、Linux ARM64 为 L1 原生运行，macOS 与 FreeBSD 为 L2 交叉链接）。

## 8. 安全边界

- LingoFuse 的 `password` 只解决“谁能调用这个应用”，不提供传输加密、前向保密或逐客户端权限；与 `docs/security.md` 中 ZNetV2 token 的边界相同。
- 拿到合法连接等价于拿到 B 机该账户的 Shell 权限；`get_file` / `put_file` 相对会话工作目录解析路径，不限制访问工作目录之外的绝对路径，部署时用低权限账户与目录权限兜底。
- 单文件上限 `C_ZSHELL_MAX_PAYLOAD = 64 MiB`；更大的产物应在 B 机侧分片或压缩后再取。
- **反向文件应用是额外暴露面**：客户端一旦启用 `--local-app`，网格内任何能调用 `ZShellPeer` 的进程都能对 A 机 `--local-dir`（以及相对它解析的任何路径）执行 `get_file` / `put_file`。只为需要收发文件的任务开启，`--local-dir` 用独立空目录，不要指向用户主目录或源码根，任务结束即断开；同样只应在受信任内网/VPN/SSH 隧道内使用。
- 演示密码 `lf-demo-pass`、`lf-pass-1` 只用于本机/实验网段。

## 9. 排障

- **启动即打印 `Quiet = True` 等状态噪音**：LingoFuse 的 `LF_SetOption` 会把选项状态写进 `Z.Status`；本实现先设 `ConsoleOutput = False` 再设 `Quiet = True`，并仅在 `PrepareDone` 之前设置（模拟主线程启动后 `LF_SetOption` 会被投递到消息队列阻塞等待）。重新编译后仍出现说明链接了旧单元文件，清理 `units_*` / `demos/Temp` 重编。
- **`LF_PrepareDone failed` / `connect failed`**：端点不可达、端口未放行、应用名不匹配或密码错误都会表现为 Prepare 失败；先用 `--ping` 或 `lf_shell_client --endpoint ... --password ...` 复核，再检查 B 机日志里的 `[ready]` 行。
- **连接成功但 `zShell app "ZShell" not found`**：服务端 `--app` 与客户端 `--app` 不一致，或 `--advert` 填了 A 机无法访问的地址（服务端靠自连 advert 发布 API）。
- **`get_file` 报 `not found` / `too large`**：远程文件相对会话工作目录（`session_open` 的 `Cwd` 或服务端 `--cwd`）解析；确认命令确实在该目录产出了文件，且大小 ≤ 64 MiB。
- **`get_file` 报 `lf call failed or timed out`**：网格在传输中抖动或文件过大导致超时，先缩短超时/减小文件，再检查 TCP 链路。
- **服务端控制台 `send` / `recv` 报 `peer app "ZShellPeer" not found`**：A 机客户端没有加 `--local-app`、`--local-app` 名字与服务端 `--peer-app` 不一致、客户端已先退出（`--hold-ms` 太短或没等控制台命令发出就断开），或客户端是 attached 复用网格（此时 `EnableLocalApp` 返回 False、`[local-app] active=False`）。先确认客户端输出 `[local-app] ... active=True`，再在 `--hold-ms` 窗口内执行控制台命令。
- **服务端控制台 `send` 报本地文件 `not found`**：控制台相对路径以 `--cwd` 为基准（启动时已设为进程当前目录），检查 `--cwd` 下确有该文件或改用绝对路径。
- **`[hold] done local_calls=0`**：服务端未发起任何反向调用，或调用到达时客户端 `--hold-ms` 已结束；加大 `--hold-ms` 并确认服务端 `send/recv` 输出了成功行。
- **客户端报 `lf: malformed or empty response frame`**：多为两端在同一连接上同时发起调用（客户端 `--recv` 与服务端控制台 `send` 重叠）。先让一端完成再发起；若服务端控制台从 UTF-8 文件重定向 stdin，首行可能带 BOM，服务器已自动剥离。
- **同一进程重复 `LF_PrepareDone`**：LingoFuse 每进程只准备一次网格；同进程内同时当服务端与客户端时统一复用 `ShellLFMeshPrepared`，不要自行绕过该标志重复初始化。
- **GUI 打开报 `Form resource ... not found`**：`.pas` 的 `implementation` 后缺少 `{$R *.lfm}`，或 `.lfm` 与单元同名规则不符（本工程为 `lfstudio.main.lfm` ↔ `unit LFStudio.Main`）。