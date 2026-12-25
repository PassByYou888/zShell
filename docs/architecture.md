# zShell 核心设计

![zShell 远程执行架构](diagrams/architecture.png)

## 设计目标

zShell 的目标不是再写一个终端模拟器，而是提供一层可被程序、进程和智能体共同调用的 Shell 执行契约。调用方不关心命令是在本进程内直接跑、经同机共享内存发给守护进程，还是经 TCP 发给远端代理；它们看到的都是“打开会话、提交命令或作业、轮询结果、写 stdin、终止作业”这一组稳定语义。

## 分层

1. **执行层 `Z.Shell.Session.pas`**：负责单个会话的完整生命周期。它包装 ZNetV2 依赖里的 `Z.ShellRunner` 来启动真实子进程并收集标准输出与标准错误，同时自己实现会话级状态：工作目录、环境变量、历史、内置命令、作业表。
2. **协议层 `Z.Shell.Protocol.pas`**：定义 `TShellRequest` 与 `TShellResponse` 两个记录，封装为 DFE 文档或字节数组。所有传输都只搬运这两种帧，不直接触碰会话对象。
3. **服务层 `Z.Shell.Service.pas`**：`TShellService` 持有多个 `TShellSession`，用锁保护会话表；收到请求后按 `Op` 分发到打开会话、提交、状态、结果、杀作业、写 stdin、列作业、关闭会话等处理分支。
4. **传输适配层**：`Z.Shell.IPC.pas` 把请求/响应映射到 zIPC 的队列回调；`Z.Shell.Net.pas` 把请求/响应映射到 ZNetV2 的物理服务与客户端，服务端可配置 token 并在每次处理前校验 `Auth` 字段；`Z.Shell.LingoFuse.pas` 把 12 个操作映射为 LingoFuse TCP 网格上的 12 个同名 API（每操作一个 `cdecl` 回调），并新增 `get_file` / `put_file` 以 `Payload` 字节通道回传或上传文件（≤ 64 MiB），供「智能体机（无 GPU）远程调用 GPU 节点执行并取回产物」使用。为了两端都能简单收发文件，客户端可用 `EnableLocalApp('ZShellPeer', LocalDir)` 在同一网格里再发布一个只含 `ping` / `get_file` / `put_file` 的反向文件应用（本地 `TShellService` 处理），服务端用 attached 客户端通过 `SendFileToPeer` / `ReceiveFileFromPeer` 主动推送或拉取，四条路径见 [lingofuse-transport.md](lingofuse-transport.md) 5.1 节。LingoFuse 每进程只准备一次网格，同进程内的服务端与客户端通过 `ShellLFMeshPrepared` 复用；服务端对 `result` 强制 `WaitMS = 0`，避免占用有限的网格工作线程。
5. **智能体门面 `Z.Shell.Agent.pas`**：`TShellAgentTool` 直接持有一个本地 `TShellSession`，向上提供工具 Schema 与 JSON 结果，屏蔽底层记录和错误码细节。

## 会话模型

`TShellSession` 由一个会话 ID 标识，构造时可指定起始目录（为空时取当前进程目录）。会话内部维护：

- `WorkDir`：当前工作目录，通过 `cd`/`chdir` 修改，`pwd` 返回；相对路径按当前目录解析，`~` 解析到用户主目录。
- `Env`：会话级环境变量表，`set NAME=VALUE`（Windows 风格）与 `export NAME=VALUE`（Unix 风格）写入，`unset NAME` 删除，`env` 打印。环境变量只作用于当前会话，不污染宿主进程。
- `History`：已执行命令列表，`history` 打印。
- `Jobs`：该会话提交的后台作业集合，`jobs` 打印，`kill` 终止指定作业。

### 内置命令

`cd`、`chdir`、`pwd`、`set`、`export`、`unset`、`env`、`echo`、`help`、`history`、`jobs`、`kill` 由会话层直接解释执行，不启动外部进程。解析时只认简单命令形式：如果命令行包含管道、重定向、逻辑连接符、分号、括号、变量展开符号或反引号等 Shell 语法，则交由平台 Shell 处理，内置命令不截胡。

### 平台执行

- Windows：命令通过 `cmd.exe /d /s /c "..."` 执行。若会话存在环境变量覆盖，为了让 `cmd` 在展开 `%VAR%` 之前拿到新值，会话会把 `set "NAME=VALUE"` 行与用户命令写入一个临时 `.cmd` 包装文件并执行它，结束后删除该临时文件。
- Unix：命令通过 `/bin/sh` 执行，环境变量以 `export NAME='VALUE';` 前缀形式注入。

### 执行结果与超时

`TShellResult` 记录 `Ok`、`ExitCode`、`TimedOut`、`StdOut`、`StdErr`、`Error` 与 `DurationMS`。同步执行 `Execute(Command, TimeoutMS, R)` 在超时后终止子进程树并把 `TimedOut` 置真；正常跑完但退出码非零时仍返回已启动并结束，由调用方检查 `ExitCode` 或 `Ok`。

## 作业模型

异步作业有两种状态入口：会话的 `Submit(Command, JobName, TimeoutMS)` 返回一个 `TShellJob` 并立刻开始后台执行，作业线程 `TShellJobThread` 在独立线程里等待 `TShellRunner` 结束，期间由线程安全的 `TShellLineCollector` 收集输出行。

作业状态有四种：`jsRunning`、`jsDone`、`jsKilled`、`jsFailed`，协议文本分别为 `running`、`done`、`killed`、`failed`。`SnapshotState` 与 `SnapshotResult` 都在作业锁保护下读取，因此客户端轮询不会读到半更新状态。

作业相关操作：

- `FindJob`：按作业号查找。
- `WaitJob`：带毫秒上限等待作业结束。
- `KillJob`：请求终止；被杀作业最终进入 `killed`，错误文本为 `killed`。
- `WriteJobStdin` / `CloseJobStdin`：向运行中作业的标准输入写入数据或关闭输入流（例如配合 `findstr` 等从 stdin 读数据的程序）。
- `ListJobs`：按行输出作业号、状态、名称与命令行。

## 线程与并发

- 每个会话用临界区保护会话状态与临时包装文件序号；作业列表和结果分别有锁。
- 每个后台作业一个工作线程，阻塞等待子进程并收集输出，不占用调用线程或 zIPC 回调线程。
- `TShellService` 保护会话表；会话对象本身负责内部并发安全。
- zIPC 回调线程只做一件事：把请求交给服务层并尽快返回作业号，不在回调里等待长命令结束，避免堵死共享内存 RPC 回调。
- ZNetV2 服务端在每个请求处理前比对 `Auth` 与配置的 token；`QuietMode` 打开后不再输出 CrossSocket 调试日志，服务端标准输出只保留就绪行。

## 智能体工具层

`TShellAgentTool.DescribeTools` 输出一个 JSON 数组，描述 `shell_exec`、`shell_start_job`、`shell_job_status`、`shell_job_kill`、`shell_stdin`、`shell_stdin_close`、`shell_cd`、`shell_jobs` 等工具及其参数。每个工具方法返回统一结构的 JSON：包含 `ok`、`session_id`，命令类结果附带 `exit_code`、`timed_out`、`duration_ms`、`error`、`stdout`、`stderr`，作业类结果附带 `job_id`、`state`、`wait_ms`。这样智能体框架可以直接把返回值回填给模型，不需要解析人类可读文本。

## 跨平台约定

源码通过条件编译区分 Windows 与 Unix：Windows 分支使用 `Windows` / `Winapi.Windows` 单元，Unix 分支使用 `BaseUnix`。zShell 自身不直接调用平台 API 启动进程，而是复用 `dep/zNetV2/source/Z.ShellRunner.pas` 的跨平台实现。跨平台实测结果（Windows / Linux x86_64 / Linux ARM64 为 L1，macOS 与 FreeBSD 为 L2）见 [cross-platform-testing.md](cross-platform-testing.md)；Delphi 分支保留在源码中，未实测。