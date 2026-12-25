# zShell 协议说明

## 帧格式

zShell 协议与传输无关，所有请求和响应都由 `Z.Shell.Protocol.pas` 编解码为 DFE 文档（`Z.DFE`），也可以打包为字节数组在 zIPC 或 ZNetV2 消息体中传递。DFE 是 Z 系自有的键值文档格式，不在本仓库展开。

`TShellRequest` 字段：

- `Op`：操作名，见下方操作列表。
- `SessionID`：会话标识；为空时服务层按操作要求决定使用默认会话或自动生成。
- `Cmd`：待执行命令字符串。
- `JobID`：作业标识，用于状态查询、结果、终止、stdin。
- `Data`：附带数据，目前用于 `stdin` 写入；也用于 `ping` 的客户端信息。
- `Name`：作业名称，仅作展示。
- `Cwd`：打开会话时的起始目录，也用于 `session_open` 指定目录。
- `TimeoutMS`：执行超时毫秒数，0 表示使用默认值。
- `WaitMS`：轮询结果时的等待上限毫秒数，0 表示立即返回。
- `Auth`：鉴权 token，网络传输时由服务端比对。
- `Payload`：二进制附带数据（`TBytes`），用于 `put_file` 上传文件内容，DFE 层以 `TMS64` 内存流读写，NUL 等任意字节值可无损往返；单次上限 `C_ZSHELL_MAX_PAYLOAD = 64 MiB`。

`TShellResponse` 字段：

- `Ok`：请求是否成功处理；作业异步结果中的 `Ok` 还表示作业本身是否成功结束。
- `Error`：错误文本；未授权为 `unauthorized`，被终止为 `killed`。
- `SessionID`、`JobID`：响应对应的会话与作业标识。
- `State`：作业状态文本 `running`、`done`、`killed`、`failed`。
- `ExitCode`：子进程退出码；被杀作业在示例里可能呈现为 32 位全 1（无符号 4294967295）或按平台约定值，调用方应结合状态判断。
- `TimedOut`：同步执行或作业是否超时。
- `StdOut`、`StdErr`：收集到的标准输出与标准错误文本。
- `DurationMS`：执行耗时毫秒数。
- `Text`：通用文本结果，用于 `ping`、`jobs`、`help` 等。
- `Payload`：二进制附带数据（`TBytes`），`get_file` 成功时返回文件原始字节（≤ 64 MiB）。

## 操作列表

- `ping`：健康检查，响应 `Text` 为服务名、进程号、会话数与累计请求数，例如 `zShell service "zshell" pid=1234 sessions=0 requests=3`；网络传输下仍需通过 token 校验。
- `session_open`：显式打开会话，可在 `Cwd` 指定起始目录，响应返回会话 ID，`Text` 为会话当前工作目录。
- `submit`：在会话中提交命令并立即返回作业号，响应 `State` 为 `running`；命令为空或创建作业失败时返回错误。命令在后台作业线程执行，结果通过后续 `status`/`result` 轮询；`TimeoutMS` 为负值表示不限制，0 表示使用默认行为。
- `status`：立即查询作业状态，不等待；作业已结束时一并填入退出码、是否超时、耗时与错误文本，`stdout`/`stderr` 需通过 `result` 获取。
- `result`：取作业结果；`WaitMS` 大于 0 时在最多 `WaitMS` 毫秒内轮询等待作业结束。作业仍在运行时 `State` 为 `running`，结束后返回退出码、`stdout`、`stderr`、耗时与是否超时。
- `kill`：终止指定作业。
- `stdin`：向指定作业写入 `Data`。
- `stdin_close`：关闭指定作业的标准输入。
- `jobs`：列出会话内作业。
- `close_session`：关闭并移除会话。
- `get_file`：读取远端文件并回传原始字节（`Resp.Payload`）。路径先按会话 ID 取会话，再相对会话当前工作目录解析（也接受绝对路径）；文件不存在、超出 64 MiB 上限等以 `get_file: ...` 形式写入 `Error`。
- `put_file`：把 `Req.Payload` 写入远端文件（相对会话工作目录解析），成功后 `Text` 给出写入字节数；超出上限写入 `put_file: ...` 错误。新增 `get_file` / `put_file` 只追加新操作名与新可选字段，不改变既有字段语义，符合下方“版本与兼容”约定。

## 状态映射

- `jsRunning` 对应 `running`。
- `jsDone` 对应 `done`。
- `jsKilled` 对应 `killed`。
- `jsFailed` 对应 `failed`。

`JobStateToText` 与 `TextToJobState` 提供双向转换。

## 传输映射

### zIPC（同机）

- 默认队列名 `zshell`，处理器名 `zshell/request`；演示程序中通过 `--queue` 指定独立队列名，避免不同实验互相干扰。
- 请求与响应以 DFE 文档形式通过 zIPC 队列发送；客户端 `TShellIPCClient.Call` 发出请求后等待回调返回响应。
- 客户端先调用 `Connect(QueueName, TimeoutMS)`，再调用 `Ping` 或 `Call`；服务端 `TShellIPCServer.Start` 注册处理器，`Stop` 注销并释放资源。
- 实测中 `submit` 由服务端立即返回作业号，随后客户端经同一通道轮询 `status`/`result`，同会话的 `set` 与后续命令能读到保留的变量。

### ZNetV2（网络）

- 默认命令名 `zshell/request`，服务端默认端口 `9840`；服务端构造时可指定监听地址、端口、token 与起始目录。
- 服务端使用 ZNetV2 的 `TPhysicsServer`，客户端使用 `TPhysicsClient`；FPC 下走 CrossSocket 后端。两边都启用 `QuietMode`，不打印底层连接日志。
- 每次请求都携带 `Auth`，服务端与配置 token 不一致时直接返回错误 `unauthorized`，不分配作业。
- 客户端 `Connect(Host, Port, Token, TimeoutMS)` 成功后可以 `Ping`、同步/异步执行或进入交互式会话；`TShellNetClient.Call` 将请求编码后发送并等待对应响应。
- 实测中错误 token 的 ping 返回未授权；正确 token 下同会话环境变量保留、退出码 0；服务端标准输出只有 `[ready]` 一行。

### LingoFuse（TCP 网格）

- 应用名默认 `ZShell`，服务端默认监听 `0.0.0.0:9898`，可选接入密码（LingoFuse `password` 选项）。
- 12 个操作与 12 个 LingoFuse API 同名一一对应：`ping`、`session_open`、`submit`、`status`、`result`、`kill`、`stdin`、`stdin_close`、`jobs`、`close_session`、`get_file`、`put_file`。服务端每个 API 注册一个 `cdecl` 回调，回调以 API 名覆写 `Req.Op` 后调用 `TShellService.HandleRequest`；请求与响应仍是 DFE 字节，`Payload` 随 DFE 一起搬运。
- 客户端 `TShellLFClient.Call` 把 `TShellRequest` 编码后调用同名 API 并解码响应；`Ping`、`GetFile`、`PutFile` 是便捷封装。`EnableLocalApp('ZShellPeer', LocalDir)` 会在 `Connect` 时用 `LF_PrepareClient(Endpoint, appHnd)` 把客户端自己的反向文件应用发布进同一网格，只暴露 `ping`、`get_file`、`put_file` 三个 API（本地 `TShellService` 处理，文件相对 `LocalDir` 解析）；服务端通过 attached `TShellLFClient` 调用它，`SendFileToPeer` / `ReceiveFileFromPeer` / `PeerAvailable` 是对应的服务端封装。四条路径：客户端 `--send`（`ZShell.put_file`）、客户端 `--recv`（`ZShell.get_file`）、服务端控制台 `send`（`ZShellPeer.put_file`）、服务端控制台 `recv`（`ZShellPeer.get_file`）。
- 网格工作线程有限，服务端对 `result` 强制 `WaitMS = 0`；客户端提交后轮询 `result`，不在网格回调里阻塞等待作业结束。
- 实测中同进程（自测）与跨进程（`lf_shell_server` + `lf_shell_client`，端口 19890）均完成 ping、会话、远程执行、二进制上传/回传、缺失文件报错与断开；密码错误时客户端连接失败并报 `LF_PrepareDone failed: <端点>`。两端双向文件收发由 `scripts/test-lf-file-exchange.ps1` 双进程四条路径实测（13 项断言通过）。详见 `docs/lingofuse-transport.md`。

## 版本与兼容

当前协议没有独立的版本号字段，靠字段可选与缺失取默认值保持前向兼容：解码时缺失字段保持默认值，响应解码同样宽容。新增操作应只追加新名称与新可选字段，不改变既有字段语义。