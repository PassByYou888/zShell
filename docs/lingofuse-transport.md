# zShell over LingoFuse：跨机远程执行与产物回传

> 适用版本：zShell `main`（LingoFuse 传输层加入后）。本文给出架构、Mermaid 流程图与时序图、LingoFuse API 映射、命令行与 GUI 示例、安全边界和排障手册。
> 关联文档：[architecture.md](architecture.md)、[protocol.md](protocol.md)、[security.md](security.md)、[verification.md](verification.md)、[UI_DESIGN.md](UI_DESIGN.md)。

## 1. 要解决的问题

场景是“两台机器各缺一半”：

- A 机（智能体机）：跑着智能体 / 编排脚本，**没有 GPU**。
- B 机（执行机）：**没有智能体，但有 GPU**，能跑生图、推理、转码等命令行程序。

目标是在 A 机发出一条命令，让 B 机执行，再把 B 机生成的文件（例如一张 PNG）原样送回 A 机。zShell 原有的 zIPC（同机共享内存）与 ZNetV2（自有 TCP 协议）只能覆盖同机或单一自研网络栈；本轮把传输层接到 **LingoFuse 范式**上：LingoFuse 负责 TCP 网格内的服务发现、连接维护与跨语言调用，zShell 负责 Shell 协议、会话/作业管理以及二进制产物传输。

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

## 2. 分层与数据流

1. **线协议不变**：`Z.Shell.Protocol.pas` 的 `TShellRequest` / `TShellResponse` 仍然用 DFE 编码；LingoFuse 传输只是在调用载荷里携带同一份 DFE 字节，并把 `Op` 提升为 LingoFuse API 名（`ping`、`submit`、`result`、`get_file` 等 12 个）。服务端回调总是以 API 名为准覆写请求的 `Op`，客户端伪造 `Op` 不会越权。
2. **一操作一 API**：`Z.Shell.LingoFuse.pas` 中 `TShellLFServer.Start` 依次 `LF_CreateApp → LF_BindApp → LF_RegisterCall × 12 → LF_ResetPrepare → LF_PrepareService(listen, advert) → LF_PrepareClient(advert, nil) → LF_PrepareDone`，把每个 zShell 操作注册成名为 `ping`、`session_open`、`submit`、`status`、`result`、`kill`、`stdin`、`stdin_close`、`jobs`、`close_session`、`get_file`、`put_file` 的 API。
3. **二进制产物通道**：`get_file`（下载）与 `put_file`（上传）使用 `TShellRequest.Payload` / `TShellResponse.Payload`（`TBytes`，≤ 64 MiB）承载任意字节，DFE 层用 `TMS64` 内存流写出，NUL 等所有字节值可无损往返；超过上限或文件不存在返回带 `get_file: ` 前缀的错误文本。
4. **同进程复用**：LingoFuse 每个进程只能 `LF_PrepareDone` 一次，单元级标志 `ShellLFMeshPrepared` 让同一进程内的 `TShellLFClient` 直接复用已就绪的网格（GUI 演示即如此：一个窗口同时扮演两端）。
5. **非阻塞轮询**：LingoFuse 服务工作线程池有限，服务端对 `result` 操作强制把 `WaitMS` 置 0；客户端提交后按 20~50 ms 间隔轮询 `result`，避免占用网格工作线程。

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

## 3. 能力清单

- **传输**：LingoFuse TCP 网格（`host:port`，默认服务端监听 `0.0.0.0:9898`；也支持 `ipc:name` 本机端点）。
- **鉴权**：`TShellLFServer.Start(..., APassword)` 透传 LingoFuse `password` 选项；密码不一致时客户端 `Connect` 失败并给出 `LF_PrepareDone failed: <端点>`。未设密码即不鉴权，仅限受信任内网。
- **远程执行**：提交命令、轮询结果、退出码、耗时、stdout/stderr 文本；会话工作目录可指定，同一会话的内置命令状态（`cd`、`set` 等）保留。
- **二进制产物**：`GetFile(RemotePath, Data, Error, SessionID)` 与 `PutFile(RemotePath, Data, Error, SessionID)`，单文件 ≤ 64 MiB，二进制安全。
- **多端一致**：`ping`、`session_open`、`submit`、`status`、`result`、`kill`、`stdin`、`stdin_close`、`jobs`、`close_session` 与 zIPC / ZNetV2 共享同一 `TShellService` 实现与 DFE 帧格式。

## 4. 客户端 API（`Z.Shell.LingoFuse.pas`）

- `TShellLFServer.Create(AService = nil; AAppName = 'ZShell')`：`AService` 为空时内部自建并释放 `TShellService`，也可以注入已有服务（自测与 GUI 演示都注入 `TShellService.Create('...')`）。
- `Start(AListenAddr = '0.0.0.0:9898'; AAdvertAddr = ''; APassword = ''): Boolean`：`AAdvertAddr` 为空时由监听地址推导对外地址（`0.0.0.0` 换成 `127.0.0.1`；跨机部署时请显式传本机内网地址，例如 `192.168.1.20:9898`）。
- `Stop`；只读属性 `AppName`、`ListenAddr`、`AdvertAddr`、`Password`、`Started`、`LastError`、`CallCount`。
- `TShellLFClient.Create(AAppName = 'ZShell'; AEndpoint = '127.0.0.1:9898')`。
- `Connect(AEndpoint = ''; APassword = ''; TimeoutMS = 15000): Boolean`：设置端点/密码并加入网格，等待服务应用可见；同进程服务已就绪时直接复用网格。
- `Disconnect`、`Connected`；只读属性 `AppName`、`Endpoint`、`Password`、`LastError`、`CallCount`。
- `Call(Req; TimeoutMS = 15000): TShellResponse`：编码 DFE、调用同名 API、解码响应；客户端未连接时返回 `Error = 'lf client not connected'`。
- `Ping(out ServerInfo; TimeoutMS): Boolean`；`GetFile(...)`；`PutFile(...)`。
- `ShellLFDeriveAdvertAddr(ListenAddr): string`：把 `0.0.0.0:port` 或 `:port` 推导为 `127.0.0.1:port`，`ipc:name` 原样返回。

## 5. 命令行示例

先在输出目录构建（`powershell -ExecutionPolicy Bypass -File .\build.ps1 -OutDir <输出目录>`），两个控制台演示位于 `<输出目录>`：

- 启动执行节点（B 机 / GPU 机）：

  ```text
  lf_shell_server.exe --listen 0.0.0.0:19890 --advert 192.168.1.20:19890 --password lf-pass-1 --cwd <工作目录>
  ```

  就绪后打印一行 `[ready] zShell LingoFuse server app="ZShell" listen=0.0.0.0:19890 advert=... auth=True pid=... cwd="..."`，退出时打印累计 `lf_calls`、`requests`、`sessions`。其他参数：`--app`、`--run-ms`（定时退出，便于脚本化验收）。

- 在智能体机（A 机）发命令并取回产物：

  ```text
  lf_shell_client.exe --endpoint 192.168.1.20:19890 --password lf-pass-1 ^
      --ping ^
      --cmd "powershell -NoProfile -ExecutionPolicy Bypass -File make_demo_png.ps1 -Out render_out.png" ^
      --fetch render_out.png .\render_out.png ^
      --upload job.json remote_job.json
  ```

  客户端按命令行出现顺序执行动作（`--ping`、`--cmd`、`--fetch`、`--upload` 可任意排序），`--cmd` 打印 `[cmd] state=done exit=0 duration=...ms` 与 stdout/stderr，`--fetch` 打印 `[fetch] render_out.png -> .\render_out.png (N bytes)`，`--upload` 打印 `[upload] job.json -> remote_job.json (N bytes)`；任一动作失败时最终以退出码 1 结束。其他参数：`--app`、`--session`（默认 `default`）、`--timeout`（默认 15000）；不带动作参数时默认执行一次 `--ping`。

- 自测覆盖：`shell_selftest.exe` 的 `--- E. LingoFuse TCP transport ---` 段在同进程起服务 + 连网格，验证 ping、session_open、submit/异步结果、256 字节全值二进制 put/get 往返、缺失文件报错与断开，共 10 条断言（整包 43 条）。

## 6. GUI 演示 `lf_remote_studio`

LCL 单窗口四区（详见 [UI_DESIGN.md](UI_DESIGN.md) 与 `demos/lf_remote_studio/`）：

- **① 本机节点 · 模拟 GPU 执行端**：填监听地址、应用名、接入密码，点「启动本机节点」在本机起 `TShellLFServer`；「停止」先断开客户端再停服务。
- **② 远程连接 · 智能体机 / 调用端**：填 `host:port` 端点、应用名、密码，点「连接远程节点」「Ping 探测」「断开」。可连本机节点，也可连另一台运行 `lf_shell_server` 的 GPU 机。
- **③ 远程作业**：快捷示例下拉（`echo remote-ok`、`hostname`、生成演示图 `render_out.png`、`ver`），编辑命令后点「远程执行」，输出区显示 stdout/stderr 与 `[done] state=... exit=... duration=...ms`。
- **④ 产物回传**：填远程文件名点「取回并预览」，经 `get_file` 拉回本机后解码进 `TImage` 预览，并显示文件大小与像素尺寸。

演示中的「模拟 GPU 出图」由 `demos/lf_remote_studio/scripts/make_demo_png.ps1` 用 System.Drawing 矢量绘制一张 960×540 的流程图 PNG（非 AI 生成图），作为远程 GPU 生成物的替身；替换为真实生图命令（Stable Diffusion、ComfyUI CLI 等）即可用于实际场景。

自动化开关：`--smoke`（内置 10 条断言，写 `--log=<路径>` 后退出）、`--auto --preset=N`（自动起本地节点、连接、执行示例、取回预览）、`--shot=<png>`（保存纯客户区截图后退出）、`--theme=light|dark`（临时主题，不写 ini）。诊断开关：环境变量 `ZSHELL_STUDIO_TRACE=1` 会在可执行文件旁追加 `lf_remote_studio_trace.log`。

## 7. 部署要点

1. **B 机（GPU 节点）**：用低权限专用账户运行 `lf_shell_server.exe`（或 GUI 演示中的本机节点）；`--listen 0.0.0.0:9898` 对外监听，`--advert` 填 A 机能访问到的 B 机地址；设 `--password`；把生图程序与脚本放进 `--cwd` 工作目录。
2. **A 机（智能体机）**：把 `Z.Shell.*` 单元、`dep/lingofuse` 与 zNetV2 依赖编进自己的客户端，或用 `lf_shell_client.exe` / `lf_remote_studio.exe`；以 `session_open` 设好工作目录后提交命令，再 `GetFile` 取回产物。
3. **网络**：LingoFuse 网格不加密，跨机仅限受信任内网/VPN 或 SSH 隧道；不要把端口直接暴露公网。
4. **防火墙**：放行 B 机 TCP 9898（或自选端口）入站。
5. **Linux**：Pascal 单元与 LCL 窗体均为跨平台写法（路径分隔符、命令示例按平台分支、主题单元不依赖 `Windows` 单元），但本轮只在 Windows x64 实测；Linux 侧需自备 FPC/Lazarus 并按 `demos/pmmake.pms` 重建后复测。

## 8. 安全边界

- LingoFuse 的 `password` 只解决“谁能调用这个应用”，不提供传输加密、前向保密或逐客户端权限；与 `docs/security.md` 中 ZNetV2 token 的边界相同。
- 拿到合法连接等价于拿到 B 机该账户的 Shell 权限；`get_file` / `put_file` 相对会话工作目录解析路径，不限制访问工作目录之外的绝对路径，部署时用低权限账户与目录权限兜底。
- 单文件上限 `C_ZSHELL_MAX_PAYLOAD = 64 MiB`；更大的产物应在 B 机侧分片或压缩后再取。
- 演示密码 `lf-demo-pass`、`lf-pass-1` 只用于本机/实验网段。

## 9. 排障

- **启动即打印 `Quiet = True` 等状态噪音**：LingoFuse 的 `LF_SetOption` 会把选项状态写进 `Z.Status`；本实现先设 `ConsoleOutput = False` 再设 `Quiet = True`，并仅在 `PrepareDone` 之前设置（模拟主线程启动后 `LF_SetOption` 会被投递到消息队列阻塞等待）。重新编译后仍出现说明链接了旧单元文件，清理 `units_*` / `demos/Temp` 重编。
- **`LF_PrepareDone failed` / `connect failed`**：端点不可达、端口未放行、应用名不匹配或密码错误都会表现为 Prepare 失败；先用 `--ping` 或 `lf_shell_client --endpoint ... --password ...` 复核，再检查 B 机日志里的 `[ready]` 行。
- **连接成功但 `zShell app "ZShell" not found`**：服务端 `--app` 与客户端 `--app` 不一致，或 `--advert` 填了 A 机无法访问的地址（服务端靠自连 advert 发布 API）。
- **`get_file` 报 `not found` / `too large`**：远程文件相对会话工作目录（`session_open` 的 `Cwd` 或服务端 `--cwd`）解析；确认命令确实在该目录产出了文件，且大小 ≤ 64 MiB。
- **`get_file` 报 `lf call failed or timed out`**：网格在传输中抖动或文件过大导致超时，先缩短超时/减小文件，再检查 TCP 链路。
- **同一进程重复 `LF_PrepareDone`**：LingoFuse 每进程只准备一次网格；同进程内同时当服务端与客户端时统一复用 `ShellLFMeshPrepared`，不要自行绕过该标志重复初始化。
- **GUI 打开报 `Form resource ... not found`**：`.pas` 的 `implementation` 后缺少 `{$R *.lfm}`，或 `.lfm` 与单元同名规则不符（本工程为 `lfstudio.main.lfm` ↔ `unit LFStudio.Main`）。