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
## 2026-12-26 增补：LingoFuse TCP 传输层与 lf_remote_studio

验证环境同上：Windows x64，FPC 3.2.2 x86_64-win64（控制台示例）+ Lazarus `lazbuild` Release（GUI 示例）。前文 2026-12-21 的 33 项记录保留作历史基线，本轮数字如下。

### 构建

`build.ps1 -OutDir <输出目录>` 在干净输出目录编译出全部 10 个可执行文件：原有 7 个 + `lf_shell_server.exe`、`lf_shell_client.exe`、`lf_remote_studio.exe`（最后者由 `lazbuild --build-all --bm=Release demos\lf_remote_studio\lf_remote_studio.lpi` 构建，并复制 `scripts\make_demo_png.ps1` 到输出目录）。`pmmake` 干跑 10 个工程全部 ok。

### 自测（同进程）

`shell_selftest.exe` 最后一行 `RESULT  pass=43 fail=0`：A 本地会话 15、B 服务层协议 3、C zIPC 8、D ZNetV2 7、**E LingoFuse TCP 传输 10**（服务启动、客户端连接网格、ping、session_open、submit、异步 result、put_file、get_file 字节完全一致、get_file 缺失文件报错、客户端正常断开）。LF 段使用端口 `18800 + (pid mod 500)` 与本机回环，不访问外网；实测服务端 ping 文本形如 `zShell service "selftest-lf" pid=... sessions=0 requests=0`。

### 跨进程实测（两个独立进程，TCP 回环）

启动 `lf_shell_server.exe --listen 127.0.0.1:19891 --advert 127.0.0.1:19891 --password lf-pass-2 --cwd <工作目录> --run-ms 30000`，再运行：

- `lf_shell_client.exe --endpoint 127.0.0.1:19891 --password lf-pass-2 --ping --cmd "powershell -NoProfile -ExecutionPolicy Bypass -File make_demo_png.ps1 -Out render_out.png" --fetch render_out.png got.png --upload srv.log up.log`：全部成功，退出码 0。
  - `[ping] zShell service "zshell-lf:ZShell" pid=... sessions=1 requests=0`
  - `render ok: render_out.png (960x540, 108341 bytes)` 与 `[cmd] state=done exit=0 duration=1157ms`
  - `[fetch] render_out.png -> got.png (108341 bytes)`，本地文件 108341 字节与远程一致
  - `[upload] srv.log -> up.log (153 bytes)`
- 错误密码：`lf_shell_client.exe --endpoint 127.0.0.1:19891 --password wrong --ping` → `[error] connect failed: LF_PrepareDone failed: 127.0.0.1:19891`，退出码 1。
- 服务端标准输出只有两行：`[ready] zShell LingoFuse server app="ZShell" listen=127.0.0.1:19891 advert=127.0.0.1:19891 auth=True pid=... cwd="..."` 与 `[stopped] lf_calls=10 requests=10 sessions=1`，无 CrossSocket / LingoFuse 状态噪音。

说明：以上为同一台 Windows 机器上的两个进程经 TCP 回环实测，覆盖了 TCP 网格、鉴权、回调派发、二进制载荷与进程隔离；**两台物理机经局域网的真实跨机链路尚未实测**，部署时需按 `docs/lingofuse-transport.md` 第 7 节放行防火墙端口并正确填写 `--advert`。

### GUI 演示 `lf_remote_studio`

- 构建：`build.ps1 -OutDir <输出目录> -Demo lf_remote_studio` 通过。
- 自检：`lf_remote_studio.exe --smoke --log=studio_smoke.log` 输出 `RESULT pass=10 fail=0 ok=true`：service start、client connect、ping、session_open、submit + 异步 result、put_file、get_file 字节一致、get_file 缺失文件报错、远程执行 PowerShell 出图脚本、产物预览解码成功。
- 实机截图：`--auto --preset=2 --theme=light|dark --shot=docs/screenshots/lf_remote_studio_light.png|_dark.png`，两张均为 1240×880 纯客户区截图，已目视核对浅色/深色下文字可读、预览区无白边、状态栏在深色主题下可读。

### 本轮未验证

- Linux/macOS 下的 GUI 窗体与 LingoFuse 传输未实测（源码保持跨平台写法，主题单元不依赖 `Windows` 单元）。
- 真实局域网两台物理机跨机、多客户端并发连接、接近 64 MiB 上限的大文件传输耗时与稳定性未做专项基准。

## 2026-12-26 增补：自包含与洁净克隆复验

目标：确认用户只拿一个仓库就能编译，不依赖任何外部 Z 库源码目录，并确认依赖（含 LingoFuse）确实随仓携带。

- 依赖清单核对：`dep/lingofuse`（4 个文件）、`dep/zNetV2`（`source` 26.1 MB、`source/sec` 13.0 MB、`binary` 6.9 MB）、`dep/zIPC`（C/C++ 源码与许可）全部在仓库内并由 git 跟踪；`git ls-files dep` 共 597 个文件。
- 静态自检：`scripts/verify-selfcontained.ps1` 输出 `required files : 25`、`pmmake paths : 7`、`lpi files/paths: 10 / 90`、`include checks : 555`、`text files scan: 53`、`RESULT  SELF-CONTAINED: PASS (0 problems)`。
- 洁净克隆终态复验：对最终 `main`（提交 `39af0a2`）从 Gitee 匿名 HTTPS `git clone --depth 1` 到全新目录，得到 666 个文件；不传任何参数直接运行 `build.ps1`，10 个示例全部编译成功（9 个 `fpc.exe` + 1 个 `lazbuild`），耗时 191 秒，退出码 0，产物写入默认目录下的 `zshell_build`，得到 10 个 `.exe` 与 `z_ipc_64.dll`。
- 克隆产物自测：`shell_selftest.exe` → `RESULT  pass=43 fail=0`；`lf_remote_studio.exe --smoke --log=...` → 日志末尾 `RESULT  pass=10 fail=0 ok=true`。
- 编译器打开文件核对（首次洁净克隆，提交 `461dcd6`，660 个文件）：`fpc.exe -Mdelphi -O2 -vt` 编译 `lf_shell_server`，日志 7183 行，除 FPC 自身的 `fpc.cfg` 与 fppkg 配置路径外，打开与生成的源文件、单元文件全部位于克隆目录或本次输出目录内。
- 开发目录独立构建复验：改后的 `build.ps1 -OutDir <新目录>` 编译 10 个示例成功（202 秒），`shell_selftest.exe` → `RESULT  pass=43 fail=0`。
- 构建脚本改动：`build.ps1` 默认输出目录改为 `%TEMP%\zshell_build`；FPC / lazbuild 自动查找不再写死盘符路径；新增随仓缺件检查与 `Get-RepoPath` 越界守卫；`-Demo` 支持逗号分隔（`powershell -File` 调用可识别）。`source/Z.Shell.Session.pas` 只改了一行注释措辞，无行为变化。
- 图表：`scripts/make_docs_diagrams.ps1` 用 System.Drawing 矢量绘制 `docs/diagrams/architecture.png`、`repo-structure.png`、`remote-flow.png`（1600×1000，非 AI 生成），三张均已目视核对。

## 2026-12-26 增补：跨平台测试（Linux x86_64 / Linux ARM64 / macOS / FreeBSD）

完整报告、工具链、SHA-256 对照与占位符复现命令见 [cross-platform-testing.md](cross-platform-testing.md)。本节记录要点，整理前基线提交为 `44ed02c`。

### 测试环境

- Linux x86_64 虚拟机，Ubuntu 22.04.5 LTS，内核 6.6，4 核。
- 原生编译器：Free Pascal 3.2.2（x86_64-linux，Delphi 模式）。
- 交叉编译器：Free Pascal 3.3.1（源码自建，Delphi 模式），目标 aarch64-linux、x86_64-darwin、aarch64-darwin、x86_64-freebsd。
- 其它工具链：QEMU 6.2.0 用户态、clang / LLD 14.0.0、macOS SDK 14.2、FreeBSD 15.0 sysroot。
- Unix 下 `libz_ipc.so` 需按 `dep/zIPC/BUILD_LINUX.md` 从随仓源码构建并放到可执行文件同目录；本轮使用预先构建的 x86_64 与 arm64 版本。

### Linux x86_64 原生（L1）

- 9 个控制台示例全部编译通过：`shell_cli`、`agent_tool_demo`、`ipc_shell_server`、`ipc_shell_client`、`net_shell_server`、`net_shell_client`、`lf_shell_server`、`lf_shell_client`、`shell_selftest`。
- `shell_selftest`：`RESULT  pass=43 fail=0`。
- `shell_cli -c "echo cli-works && uname -s"`：退出码 0，输出 `cli-works` 与 `Linux`。
- `agent_tool_demo`：退出码 0，49 行输出，末尾 `RESULT {"ok":true,...}`。
- zIPC 跨进程：ping 返回 `[pong] zShell service "zshell-ipc:..."`，`--exec` 输出 `ipc-exec-ok`，作业状态 `[job=job-1 state=done exit=0 ...]`。
- ZNetV2 跨进程：ping 返回 `[pong] zShell service "zshell-net:..."`，`--exec` 输出 `net-exec-ok`；错误 token 返回 `[error] unauthorized`，退出码 1。
- LingoFuse 跨进程 TCP 回环：`[ping]`、`[cmd] state=done exit=0`、`[fetch]`、`[upload]` 全部成功，退出码 0；取回文件与上传文件两侧 SHA-256 分别一致（取回 `7f3ebc73...`，上传 `2171e3d2...`，全文见 cross-platform-testing.md）；错误密码输出 `[error] connect failed: LF_PrepareDone failed: 127.0.0.1:19891`，退出码 1。

### Linux ARM64 交叉编译 + QEMU 用户态仿真（L1，非物理硬件）

- 9 个控制台示例全部编译通过。
- `qemu-aarch64 -L <arm64 sysroot>` 下：`shell_selftest` 输出 `RESULT  pass=43 fail=0`；`shell_cli -c "echo arm64-cli-ok"` 输出 `arm64-cli-ok`；`agent_tool_demo` 退出码 0，49 行输出。
- LingoFuse 两个 QEMU ARM64 进程经 TCP 回环：`[ping]`、`[cmd] state=done exit=0`、`[fetch] render_arm.txt -> got_arm.txt (19 bytes)`、`[upload] up_arm.txt -> remote_up_arm.txt (24 bytes)` 成功，退出码 0；取回产物与上传文件两侧 SHA-256 均一致（取回 `96faa5ef...`，上传 `509c05a8...`）；错误密码连接失败，退出码 1。

### macOS x86_64 与 macOS arm64（L2，仅编译链接）

- 使用 FPC 3.3.1 的 `ppcrossx64`（`-Tdarwin`）与 `ppcrossa64`（`-Tdarwin -Paarch64`），`-XLL` 链接、`-XR` 指向 macOS SDK 14.2；`ld64.lld` 包装脚本把 `-macosx_version_min` / `-macos_version_min` 改写为 `-platform_version macos 11.0 14.2`。
- 两个架构各 9 个控制台示例全部编译链接成功：x86_64 产物为 `Mach-O 64-bit x86_64 executable`，arm64 产物为 `Mach-O 64-bit arm64 executable`，动态库依赖只有 `/usr/lib/libSystem.B.dylib`。
- 未在 macOS 真机运行，未做运行级自测，未编译 `lf_remote_studio`。

### FreeBSD x64（L2，仅编译链接）

- 使用 FPC 3.3.1 的 `ppcrossx64`，`-Tfreebsd -dFPC_USE_LIBC -XPx86_64-freebsd-`，`-XR` 指向 FreeBSD sysroot，链接器为 LLD 14（`-m elf_x86_64_fbsd -z notext`）。
- 9 个控制台示例全部编译链接成功，产物为 `ELF 64-bit LSB executable, x86-64, version 1 (FreeBSD), interpreter /usr/libexec/ld-elf.so.1, for FreeBSD 15.0 (1500068)`。
- 未在 FreeBSD 上运行，FreeBSD 的 `libz_ipc.so` 未构建与测试。

### 本轮跨平台修复与 Windows 回归

- `source/Z.Shell.Session.pas`：`cd` 原先只剥离成对双引号，POSIX 单引号路径无法解析，导致 Linux `builtin cd` 自测失败；现同时剥离成对单引号与双引号。
- `dep/zNetV2/source/Z.IPC.API.pas`（以及未参与编译的同名副本 `dep/zNetV2/source/sec/sec.IPC.API.pas`）：FPC/Linux 下 `GetModuleName(0)` 返回空串，改为回退到 `ExtractFilePath(ExpandFileName(ParamStr(0)))` 加载 `libz_ipc.so`，无需设置 `LD_LIBRARY_PATH`。
- `dep/zNetV2/source/Z.ShellRunner.pas`：初始化段 `signalhandler_t` 仅 Linux RTL 声明，Darwin 只有 `signalhandler`，改为可移植的 `signalhandler(SIG_IGN)`。
- Windows 回归：改动后 `build.ps1` 全量编译 10 个可执行文件成功，`shell_selftest.exe` 输出 `RESULT  pass=43 fail=0`。
- 仍未验证：物理 ARM64 硬件、macOS 真机（Intel 与 Apple Silicon）、FreeBSD 真机、Linux/macOS 的 LCL GUI、两台物理机的真实跨机 LingoFuse 链路、Delphi。

## 2026-12-26 增补：两端双向文件收发（LingoFuse 反向应用）

目标：A 机（智能体机）与 B 机（GPU 执行机）都能简单地收发文件。客户端用 `EnableLocalApp('ZShellPeer', LocalDir)` 在同一条 TCP 连接上发布只含 `ping` / `get_file` / `put_file` 的反向文件应用；服务端用 attached 客户端调用它（`SendFileToPeer` / `ReceiveFileFromPeer` / `PeerAvailable`）。验证环境同上：Windows x64，FPC 3.2.2（控制台）+ Lazarus `lazbuild`（GUI）。

- 全量回归：`build.ps1 -OutDir <输出目录>` 10 个可执行文件全部构建成功；`shell_selftest.exe` 输出 `RESULT  pass=43 fail=0`；`lf_remote_studio.exe --smoke` 输出 `RESULT  pass=10 fail=0 ok=true`。
- 自包含：`scripts/verify-selfcontained.ps1` 输出 `required files : 25`、`pmmake paths : 7`、`lpi files/paths: 10 / 90`、`include checks : 555`、`text files scan: 55`、`RESULT  SELF-CONTAINED: PASS (0 problems)`。
- 双向文件收发端到端：`powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\test-lf-file-exchange.ps1 -OutDir <输出目录>` 拉起真实双进程（`lf_shell_server.exe` + `lf_shell_client.exe`），用随机二进制（含 0..255 全值字节）覆盖四条路径并做 SHA-256 比对，13 项断言全部 PASS，输出 `RESULT  lf file exchange: PASS`；连续 5 次运行 5/5 通过。脚本先等客户端打印 `[hold] serving local app` 再向服务端控制台写入 `send/recv/peers/help/quit`，避免同一连接上两端同时发起 `LF_Call`（实测重叠时会偶发空响应）；同时验证服务端能容忍 stdin 首行带 UTF-8 BOM 并正确剥离：
  - 客户端 `[local-app] name="ZShellPeer" active=True dir="...\agent"` 发布反向应用；服务端 `[peers] peer-app="ZShellPeer" available=True`。
  - 客户端 `--send <本地>`（单操作数，默认远程名）→ 上传到服务端 `--cwd`，SHA-256 一致；客户端 `--recv <远程> <本地>` → 取回并 SHA-256 一致。
  - 服务端控制台 `send gpu_result.bin agent_received.bin` → 经 `ZShellPeer.put_file` 推到客户端 `--local-dir`，SHA-256 一致；服务端控制台 `recv agent_input.bin agent_pulled.bin` → 经 `ZShellPeer.get_file` 从客户端拉回，SHA-256 一致。
  - 客户端 `--hold-ms` 保持连接并处理反向调用，结束打印 `[hold] done local_calls=...`；服务端 `quit` 后打印 `[stopped] lf_calls=... requests=... sessions=...`，两端退出码均为 0。
- 图示：`docs/diagrams/lf-file-exchange.png`（1600×1000，System.Drawing 矢量绘制，非 AI 生成），展示 A 机 / LingoFuse 网格 / B 机三卡片、四条路径与 13/13 证据条。
- 本轮未验证：反向应用在 Linux / ARM64 / macOS / FreeBSD 下的实际运行、两台物理机经局域网的跨机双向文件收发、接近 64 MiB 上限的大文件。

## 2026-12-26 增补：原生 MCP API 与 Z-AgentHub 后台调度

目标：给 zShell 增加标准 MCP API，并以自有 Z-AgentHub 后台统一调度远程节点。验证环境同上：Windows x64，FPC 3.2.2 x86_64-win64（控制台）+ Lazarus `lazbuild` Release（GUI），Z-AgentHub 源码运行于本机 Python 3.14。

### 实现

- `source/Z.Shell.MCP.pas`：纯 ASCII、无新增外部依赖；轻量 JSON 树解析/序列化（含 `\u` 代理对转 UTF-8）、`TShellMCPCore`（协议 `2025-06-18`，`initialize` / `ping` / `tools/list` / `tools/call` / `resources/list` / `prompts/list` 与通知）、6 个工具（`zshell_ping`、`zshell_exec`、`zshell_put_file`、`zshell_get_file`、`zshell_list_jobs`、`zshell_kill_job`）、`TShellMCPHttpServer`（`POST /mcp`、`GET /health`、`OPTIONS` 204，Bearer 或 `X-MCP-Token`，401 JSON-RPC `-32001`，通知 202 空体，非法 JSON `-32700`，请求体上限 8 MiB）与 `ShellMCPHttpPost`（供 GUI ⑤ 区调用 Hub）。
- `demos/lf_shell_mcp`：MCP 网关命令行程序（stdio 与 HTTP 两种传输）；stdio 模式剥离输入 UTF-8 BOM，stdout 只输出 JSON-RPC 行，诊断写 stderr。已生成 `.lpi` 并加入 `build.ps1` 的 `$AllDemos`，示例总数 11（10 个控制台 + 1 个 LCL GUI）。
- `demos/lf_remote_studio`：窗口扩为 1240×1020，新增 ⑤ 区「MCP API · Z-AgentHub 后台调用」（内嵌 `TShellMCPHttpServer` 网关，复用已连接的 `TShellLFClient`；可列出 Hub 注册的 MCP 工具并经 Hub 执行命令）；新增 CLI `--mcp-port= --mcp-token= --hub-url= --hub-token= --hub-cmd= --hub-wait-ms=`，`--auto` 自动等待 Hub 就绪。
- `integrations/z-agenthub/z_agenthub.zshell.json`：Z-AgentHub 集成示例（回环监听 `127.0.0.1:19251`、演示令牌、`sources.mcp_servers` 登记 `id=zshell` / `transport=http` / `url=http://127.0.0.1:19911/mcp` / `risk=execute`）。

### 编译与回归

- 全量 11 个示例从空输出目录构建成功：`build.ps1 -OutDir <全新输出目录>` 输出 `All 11 demo(s) built`（10 个控制台示例含 `lf_shell_mcp.exe`，另有 `lazbuild` 构建的 `lf_remote_studio.exe`）。
- 同一份新构建产物回归：`shell_selftest.exe` 输出 `RESULT  pass=43 fail=0`；`scripts/test-lf-file-exchange.ps1` 输出 `RESULT  lf file exchange: PASS`（13 项）；`lf_remote_studio.exe --smoke` 输出 `RESULT  pass=10 fail=0 ok=true`（新增 ⑤ 区未破坏原有 10 项自检）。
- 顺序修复：`ShellMCPHttpPost` 原先调用 `ParseHostPort(Host, Host, Port)`，因 `out` 参数与输入同变量被清空而报 `invalid host:port`，改用独立变量后 GUI → Z-AgentHub 真实链路跑通。

### 端到端测试（26 项）

`powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\test-mcp-agenthub.ps1 -OutDir <输出目录> -AgentHubDir <Z-AgentHub目录> -PythonExe <python.exe>`

脚本用动态本机端口启动真实 `lf_shell_server.exe` 与 `lf_shell_mcp.exe`，并启动真实 Z-AgentHub `hub_server.py`，逐项 PASS，结果 `RESULT  pass=26 fail=0 total=26`、`RESULT  zshell mcp + agenthub: PASS`。覆盖：

- HTTP：`GET /health`；缺令牌 401；错令牌 401；`initialize`（`protocolVersion=2025-06-18`、`serverInfo.name=zshell-mcp`）；`notifications/initialized` 返回 202 空体；`tools/list` 返回 6 工具；非法 JSON 返回 `-32700`；`zshell_ping`。
- 远程执行与文件：`zshell_put_file` 上传 512 字节随机二进制与批处理脚本；`zshell_exec` 远程执行批处理（把输入复制为输出）；`zshell_get_file` 取回后 SHA-256 与输入一致；`zshell_list_jobs`；非零退出码 `exit_code=7` 且 `ok=false`；未知工具 `isError=true`。
- stdio：3 条 JSON-RPC 请求得到 3 行响应，stdout 无日志污染。
- Z-AgentHub 后台：`/api/health`；`/api/tools` 出现六个 `mcp__zshell__zshell_*` 工具；Hub `/mcp` `tools/list`；经 Hub `/mcp` 调用 `mcp__zshell__zshell_ping`、`mcp__zshell__zshell_exec`、`mcp__zshell__zshell_put_file` + `mcp__zshell__zshell_get_file` 往返内容一致。
- 修复：PowerShell 5.1 `ProcessStartInfo` 不支持 `StandardInputEncoding`，stdio 测试改为向 stdin `BaseStream` 写无 BOM UTF-8；测试中读取被占用日志改为 `FileShare.ReadWrite|Delete`。

### GUI ⑤ 区与截图

- `lf_remote_studio.exe --auto --preset=2 --theme=light|dark --shot=...` 在真实 Z-AgentHub 在线时运行：⑤ 区显示 `网关运行中 :19911 · token=True`、`POST /mcp tools/list · zshell tools=6` 与六个工具名（压缩 2 行）、`ping -> ok=true`、`$ echo MCP-via-Z-AgentHub`、`exec -> exit=0 ok=true`、`stdout: MCP-via-Z-AgentHub`，底部状态栏显示 `Z-AgentHub → zShell → GPU 节点链路成功：echo MCP-via-Z-AgentHub`。
- 两张实机截图更新为 1240×1020 纯客户区，已目视核对浅/深主题下文字、卡片与结果区无截断：`docs/screenshots/lf_remote_studio_light.png`、`lf_remote_studio_dark.png`。
- 图示：`docs/diagrams/mcp-agenthub.png`（1600×1000，`scripts/make_docs_diagrams.ps1` 用 System.Drawing 矢量绘制，非 AI 生成），含 26/26 证据条。

### 本轮未验证

- MCP 新单元、`lf_shell_mcp` 与 GUI ⑤ 区只在 Windows x64 + FPC 3.2.2 / Lazarus 实测；Linux / ARM64 / macOS / FreeBSD 未用新 MCP 代码重新跑跨平台构建与运行级测试。
- 两台物理机经局域网的 MCP + Z-AgentHub 真实跨机链路、HTTP MCP 监听器多请求并发、公开网络下的 TLS / 鉴权加固未做专项验证。