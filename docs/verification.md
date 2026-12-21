# zShell 验证记录与边界

验证日期：2026-12-21。验证环境：Windows x64，Free Pascal 3.2.2 x86_64-win64，Delphi 模式（`-Mdelphi`）。构建输出放在本机临时目录，不写入仓库工作树。

## 构建验证

在仓库根目录执行构建脚本：

```powershell
powershell -ExecutionPolicy Bypass -File .\build.ps1 -OutDir <fresh-output-dir>
```

结果：7 个示例全部编译成功，`dep/zNetV2/binary/z_ipc_64.dll` 自动复制到输出目录。

- `shell_cli.exe`
- `agent_tool_demo.exe`
- `ipc_shell_server.exe`
- `ipc_shell_client.exe`
- `net_shell_server.exe`
- `net_shell_client.exe`
- `shell_selftest.exe`

说明：每台示例使用独立的 `units_<demo>` 单元输出目录；共用同一目录串行编译多台程序时，`Z.Core.BigList.inc` 偶发内部编译器错误 `200510011`。

## 端到端自测

```powershell
& <output-dir>\shell_selftest.exe
```

结果：最后一行 `RESULT  pass=33 fail=0`。覆盖分组：

- A 本地会话 15 项：内置命令、`cd`/`pwd`、环境变量 `set`/`export`/`unset`、`echo`、`help`、`history`、超时、后台作业、stdin 写入与关闭、`kill`、作业列表、同步执行结果结构等。
- B 服务层协议 3 项：DFE 编解码往返、字节打包往返、服务层请求分发。
- C zIPC 8 项：服务启动、客户端连接、ping、打开会话、提交、轮询结果、会话状态保留、未连接或错误调用处理。
- D ZNetV2 7 项：服务端监听、带 token 连接、ping、提交、异步结果、无 token 连接、未授权拒绝。

开启 `QuietMode` 后，CrossSocket 日志输出为 0 行。

## 跨进程实测

### zIPC

启动 `ipc_shell_server --queue zshell_e2e --run-ms 20000`，再用 `ipc_shell_client` 依次执行：

- `--ping`：返回 `pong`。
- `--session s1 --exec "echo hello-ipc"`：输出 `hello-ipc`，退出码 0。
- `--session s1 --exec "set IPC_VAR=persisted"`：退出码 0。
- `--session s1 --exec "echo %IPC_VAR%"`：输出 `persisted`，退出码 0。

服务端标准输出仅包含 `[ready]` 就绪行（含队列名、处理器名、进程号与工作目录）。

### ZNetV2

启动 `net_shell_server --host 127.0.0.1 --port 19941 --token t0ken --run-ms 15000`，再用 `net_shell_client` 依次执行：

- `--ping`（正确 token）：返回 `pong`。
- `--session n1 --exec "echo quiet-net"`：输出 `quiet-net`，退出码 0。
- `--session n1 --exec "set NET_VAR=remote-works"`：退出码 0。
- `--session n1 --exec "echo %NET_VAR%"`：输出 `remote-works`，退出码 0。
- `--ping`（错误 token）：输出 `[error] unauthorized`。

服务端标准输出只有 `[ready] zShell remote server listen=127.0.0.1:19941 ... auth=True` 一行。

## 本地 CLI 与智能体演示

- `shell_cli.exe -c "echo cli-works"` 退出码 0，输出 `cli-works`。
- `agent_tool_demo.exe` 退出码 0，共 49 行输出，包含工具 Schema 与 exec、后台作业、stdin、终止、列出作业的 JSON 结果。

## 未验证清单

- Linux、macOS、BSD：未实测。源码保留 Unix 分支，`dep/zIPC` 自带 Linux 构建脚本与 `BUILD_LINUX.md`，均需在目标平台重新编译与验证。
- Delphi Win32/Win64：未实测；源码按 Delphi 与 FPC 双编译器习惯书写，但本轮只用 FPC 3.2.2 编译。
- 高并发压力、长时间稳定性与大量会话场景：未做专项基准；当前验证以功能正确性为主。
- 安全渗透、TLS 加密传输、跨公网部署：不在本轮范围，相关风险见 `security.md`。