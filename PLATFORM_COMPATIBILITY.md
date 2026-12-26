# zShell 平台、编译器与兼容性统一规范

> 适用项目：`zShell`（GitHub：`PassByYou888/zShell`）
> 规范版本：Z 系 GitHub 开源项目《平台与编译器兼容性统一规范》v1.0（2026-12-21；2026-12-26 增补 LingoFuse 传输层、LCL GUI 演示、MCP API 与跨平台测试后复核）
> 整理基线：`main` 分支整理前 HEAD 为 `44ed02c`；跨平台测试证据来自 [docs/cross-platform-testing.md](docs/cross-platform-testing.md) 与 [docs/verification.md](docs/verification.md)。

## 1. 规范摘要

- 项目定位：Object Pascal 远程命令执行与会话/作业管理服务（基于 zNetV2 + zIPC + LingoFuse TCP 网格，并提供原生 MCP API）
- 实现语言：Object Pascal（FPC 3.2.2 与 FPC 3.3.1 Delphi 模式实测；源码按 Delphi / FPC 双编译器书写，Delphi 未实测）
- 已运行级验证平台（L1）：3 个（Windows x64 原生、Linux x86_64 原生、Linux ARM64 交叉 + QEMU 用户态仿真），见第 3 节。
- 已编译级验证平台（L2）：3 个（macOS x86_64、macOS arm64、FreeBSD x64，均仅交叉编译链接），见第 3 节。
- 未实测或明确不支持：见第 4 节。
- 统一结论：Windows x64 上 FPC 3.2.2 + Lazarus 构建 11 个可执行文件（10 个控制台示例含新增 MCP 网关 `lf_shell_mcp`，1 个 LCL GUI `lf_remote_studio`）、43 项自检、LingoFuse 双向文件收发 13 项与 MCP + Z-AgentHub 26 项测试通过；Linux x86_64 原生与 Linux ARM64（QEMU 仿真）的跨平台测试基线（MCP 加入前）覆盖 9 个控制台示例、43 项自检与 LingoFuse 跨进程通过；macOS x86_64 / arm64 与 FreeBSD x64 上该基线 9 个控制台示例交叉编译链接通过但未运行。新增的 MCP 单元、`lf_shell_mcp` 与 GUI ⑤ 区只在 Windows x64 完成编译与运行级验证。

## 2. 兼容性分级图例

- L1 运行级验证：已在目标 OS/CPU 上编译并实际运行测试、演示或自测通过。
- L2 编译级验证：已在目标 OS/CPU 上编译链接通过，但未运行或仅少量运行。
- L3 源码可用、未记录实测：源码或构建脚本面向该目标，但仓库内没有可核实的构建/运行记录；对外不宣称已支持。
- L4 明确不支持/不适用：编译期拒绝、文档明确不支持或不在项目职责范围。

## 3. 已验证环境

### 3.1 L1 运行级

- Windows x64（x86_64-win64）+ Free Pascal 3.2.2 + Lazarus `lazbuild`：PASS（L1）。`build.ps1` 在干净输出目录编译出全部 11 个可执行文件（10 个控制台示例用 `fpc.exe`，含新增的 `lf_shell_mcp`；`lf_remote_studio` 用 `lazbuild` Release 构建，需要 LCL 包）。`shell_selftest.exe` 输出 `pass=43 fail=0`（A 本地会话 15、B 服务层协议 3、C zIPC 8、D ZNetV2 7、E LingoFuse TCP 10），静默模式 CrossSocket 日志噪声 0 行；zIPC 跨进程（ping、执行命令、同会话环境变量保留、退出码 0）与 ZNetV2 跨进程（含错误 token 拒绝）实测通过；`agent_tool_demo` 退出码 0（49 行工具交互记录）；`lf_shell_server` + `lf_shell_client` 跨进程（TCP 回环、接入密码、远程出图、`get_file`/`put_file` 字节一致、错误密码拒绝）通过；两端双向文件收发（客户端 `--send`/`--recv` 与服务端控制台 `send`/`recv`，经反向应用 `ZShellPeer`）由 `scripts/test-lf-file-exchange.ps1` 双进程实测 13 项断言通过；MCP 网关与 Z-AgentHub 后台由 `scripts/test-mcp-agenthub.ps1` 实测 26 项断言通过（HTTP/stdio、6 个工具、鉴权 401、文件往返 SHA-256、真实 Z-AgentHub 注册与经 Hub 调用）；`lf_remote_studio --smoke` 10 项通过，五区界面浅/深双主题 1240×1020 实机截图已核对。
- Linux x86_64（x86_64-linux）+ Free Pascal 3.2.2（原生）：PASS（L1，跨平台测试基线，当时仓库为 9 个控制台示例，尚未加入 MCP 网关）。9 个控制台示例全部编译通过；`shell_selftest` 输出 `pass=43 fail=0`；`shell_cli -c "echo cli-works && uname -s"` 输出 `cli-works` 与 `Linux`；`agent_tool_demo` 退出码 0（49 行）；zIPC 与 ZNetV2 跨进程 ping / 执行命令 / 错误 token 拒绝通过；LingoFuse 跨进程 TCP 回环（ping、远程执行写文件、`--fetch` 取回、`--upload` 上传、两侧 SHA-256 一致、错误密码退出 1）通过。`lf_remote_studio` 需要 LCL，未在 Linux 编译；新增的 `lf_shell_mcp` 本轮未在 Linux 重新编译测试；`libz_ipc.so` 使用预先构建的 x86_64 版并放在可执行文件同目录（该库不在仓库二进制目录内，需按 `dep/zIPC/BUILD_LINUX.md` 从随仓源码构建）。
- Linux ARM64（aarch64-linux）+ Free Pascal 3.3.1（交叉编译，QEMU 6.2.0 用户态仿真运行）：PASS（L1，仿真环境，**不是物理 ARM64 硬件**；跨平台测试基线同样未包含 MCP 网关）。9 个控制台示例全部编译通过；`shell_selftest` 输出 `pass=43 fail=0`；`shell_cli -c "echo arm64-cli-ok"` 输出 `arm64-cli-ok`；`agent_tool_demo` 退出码 0（49 行）；LingoFuse 两个 QEMU ARM64 进程经 TCP 回环完成 ping、远程执行写文件、`--fetch`、`--upload`，两侧 SHA-256 一致，错误密码退出 1。使用 arm64 版 `libz_ipc.so`（预先构建）并放在可执行文件同目录；`lf_remote_studio` 未编译；`lf_shell_mcp` 未编译测试。

### 3.2 L2 编译级（仅编译链接，未运行）

- macOS x86_64（x86_64-darwin）+ Free Pascal 3.3.1（交叉编译器，clang / LLD 14.0.0，macOS SDK 14.2）：PASS（L2，编译链接通过，未在 macOS 运行）。9 个控制台示例全部编译链接通过，产物为 `Mach-O 64-bit x86_64 executable`，动态库依赖仅 `/usr/lib/libSystem.B.dylib`；`shell_selftest` 未在 macOS 执行；`lf_remote_studio` 未编译。
- macOS arm64 / Apple Silicon（aarch64-darwin）+ Free Pascal 3.3.1（交叉编译器，clang / LLD 14.0.0，macOS SDK 14.2）：PASS（L2，编译链接通过，未在 macOS 运行）。9 个控制台示例全部编译链接通过，产物为 `Mach-O 64-bit arm64 executable`，动态库依赖仅 `/usr/lib/libSystem.B.dylib`；`shell_selftest` 未在 macOS 执行；`lf_remote_studio` 未编译。
- FreeBSD x64（x86_64-freebsd）+ Free Pascal 3.3.1（交叉编译器，clang / LLD 14.0.0，FreeBSD 15.0 sysroot）：PASS（L2，编译链接通过，未在 FreeBSD 运行）。9 个控制台示例全部编译链接通过，产物为 `ELF 64-bit LSB executable, x86-64, version 1 (FreeBSD)`，解释器 `/usr/libexec/ld-elf.so.1`；`shell_selftest` 未在 FreeBSD 执行；FreeBSD 的 `libz_ipc.so` 未构建与测试。

### 3.3 本轮跨平台修复对兼容性的影响

- `source/Z.Shell.Session.pas`：`cd` 同时剥离成对双引号与单引号（修复 POSIX 单引号路径用例），Windows 双引号行为不变。
- `dep/zNetV2/source/Z.IPC.API.pas` 及同名副本 `dep/zNetV2/source/sec/sec.IPC.API.pas`：FPC/Linux 下 `GetModuleName(0)` 为空时回退到 `ExtractFilePath(ExpandFileName(ParamStr(0)))` 加载 `libz_ipc.so`，不设 `LD_LIBRARY_PATH` 也能从可执行文件同目录加载。
- `dep/zNetV2/source/Z.ShellRunner.pas`：SIGPIPE 处理改用可移植的 `signalhandler` 类型（Darwin RTL 无 `signalhandler_t`）。
- Windows 回归：改动后 `build.ps1` 全量构建 10 个可执行文件成功，`shell_selftest.exe` 输出 `pass=43 fail=0`。

## 4. 源码设计目标、未验证平台与不支持项

源码设计或可移植目标（L3）：

- LCL 图形界面 `lf_remote_studio`（含新增 ⑤ 区）在 Linux / macOS 下的构建与运行未实测（需要对应平台的 Lazarus LCL 组件）。
- MCP 网关单元 `source/Z.Shell.MCP.pas` 与 `demos/lf_shell_mcp` 在 Linux / ARM64 / macOS / FreeBSD 下的构建与运行未实测（本轮只在 Windows x64 编译并测试；源码保持纯 ASCII 与跨平台写法）。
- Delphi（Win32/Win64）：未实测。
- 物理 ARM64 设备、macOS Intel 与 Apple Silicon 真机、FreeBSD 真机：本轮只有交叉编译（L2）或 QEMU 仿真（L1），未在真机运行。
- FreeBSD 的 zIPC 动态库（`libz_ipc.so`）未构建与测试。
- 两台物理机经局域网的 LingoFuse 真实跨机链路、GPU 节点实跑、高并发与长时间稳定性：未做专项验证。

未验证或明确不支持：

- 无 L4 明确拒绝的目标；上述未验证项对外不宣称已支持。

## 5. 编译器、语言模式与构建链

- 运行级实测：Free Pascal 3.2.2 x86_64-win64（`fpc.exe`）与 Free Pascal 3.2.2 x86_64-linux（`fpc`），Delphi 模式 `-Mdelphi`；Windows 上 `build.ps1` 查找常见 Lazarus FPC 3.2.2 路径或通过 `-FpcPath` 指定。
- 交叉编译实测：Free Pascal 3.3.1（源码自建交叉编译器，Delphi 模式）目标 aarch64-linux、x86_64-darwin、aarch64-darwin、x86_64-freebsd；链接器使用 clang / LLD 14.0.0 与 QEMU 6.2.0（仅 arm64 运行）。
- 依赖 `dep/zNetV2`、`dep/zIPC` 与 `dep/lingofuse` 源码副本；源码按 Delphi / FPC 双编译器书写但 Delphi 未验证。GUI 示例依赖 Lazarus LCL 包（运行时不需要额外 DLL，除既有的 `z_ipc_64.dll`）。
- Linux 跨平台构建命令与占位符说明见 [docs/cross-platform-testing.md](docs/cross-platform-testing.md) 第 8 节；每个示例使用独立的 `-FU` 单元输出目录并加 `-O1`，避免 FPC 3.2.2 串行编译内部错误。

## 6. 运行时与外部依赖

- Windows：`cmd.exe` 执行命令，zIPC 使用随仓 `z_ipc_64.dll`；Unix：`/bin/sh`，zIPC 使用需自行构建的 `libz_ipc.so`（放在可执行文件同目录）；依赖 zNetV2 网络库、zIPC 进程通信与随仓 Pascal 源码。
- 无需外部数据库或模型；运行用户权限即远程命令权限。

## 7. 兼容性边界与已知限制

- 运行级只覆盖 Windows x64（原生）、Linux x86_64（原生）与 Linux ARM64（QEMU 用户态仿真）；macOS x86_64 / arm64 与 FreeBSD x64 只完成交叉编译链接，未在真机运行；LCL 图形界面只在 Windows 验证；MCP 网关单元、`lf_shell_mcp` 与 GUI ⑤ 区只在 Windows x64 验证。
- 两台物理机经局域网的真实跨机链路、GPU 节点实跑均未实测（Linux 与 ARM64 的 LingoFuse 验证均为同机 TCP 回环，ARM64 为同机两个 QEMU 进程）。
- ZNetV2、LingoFuse 网格与 MCP 网关的明文 HTTP 传输均不加密，token/password 鉴权不防中间人，`get_file`/`put_file` 与远程执行均无沙箱；只应监听回环/内网或置于 TLS/VPN/跳板机之后。

## 8. 构建与验证入口

- Windows x64：安装 Lazarus（FPC 3.2.2）并加入 PATH，在仓库根执行 `build.ps1`（可传 `-FpcPath`、`-LazbuildPath`），产出 11 个可执行文件；`demos/pmmake.pms` 登记全部 11 个 `.lpi`。
- Linux x86_64：按 [docs/cross-platform-testing.md](docs/cross-platform-testing.md) 用 `fpc -Mdelphi -O1` 编译控制台示例（基线为 9 个；新增 `lf_shell_mcp` 尚未在 Linux 实测），按 `dep/zIPC/BUILD_LINUX.md` 构建 `libz_ipc.so` 并放到可执行文件同目录，运行 `shell_selftest` 自测。
- 交叉目标（Linux ARM64 / macOS x64 / macOS arm64 / FreeBSD x64）：按 [docs/cross-platform-testing.md](docs/cross-platform-testing.md) 第 8 节使用对应的 FPC 3.3.1 交叉编译器与 SDK / sysroot 编译（基线 9 个控制台示例，未包含新增 `lf_shell_mcp`）；Linux ARM64 产物可用 `qemu-aarch64 -L <sysroot>` 运行。

## 9. 复核记录与维护规则

- 本文件整理日期：2026-12-21，2026-12-26 增补跨平台测试复核，并补记 MCP API / Z-AgentHub 集成（仅在 Windows x64 实测，不计入跨平台结论）；整理前基线提交：`44ed02c`（首次整理基线为 `0b0c1c1`）。
- 本次增补同步记录跨平台修复与实测结果，不把 L2 结论升级为运行级验证；Linux ARM64 的 L1 明确标注为 QEMU 用户态仿真。
- 若在目标平台完成真实运行验证，请补充：OS 与版本、CPU 架构、编译器与版本（FPC 需带 OS/CPU 目标）、构建命令、运行或自测结果、日期，再把相应目标从 L2/L3 上调。
- 新增目标平台、编译器版本或条件编译分支时，须同步更新本文件与 README；若只记录理论可移植性，必须明确标注 L3 而非“已支持”。