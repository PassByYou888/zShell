# zShell 示例说明

7 个示例都在 `demos/<name>/<name>.lpr`，共用仓库 `source/` 与 `dep/` 下的单元。按根目录 `README.md` 构建后，可执行文件位于输出目录（例如 `bin/`），`z_ipc_64.dll` 会与可执行文件放在同一目录，直接运行即可，无需手动配置 PATH。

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

## shell_selftest

端到端自测程序，无参数，直接运行：

```powershell
& .\bin\shell_selftest.exe
```

按 A、B、C、D 四组顺序测试并逐项打印 `PASS` 或 `FAIL`，最后输出 `RESULT  pass=33 fail=0`。四组分别是本地会话（15 项）、服务层协议（3 项）、zIPC（8 项）、ZNetV2（7 项）。自测内部会临时启动 zIPC 与 ZNetV2 服务并使用本地回环端口，不访问外部网络。若某一项失败，退出码非零。