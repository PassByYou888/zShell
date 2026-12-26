# zShell 跨平台测试报告（2026-12-26）

整理基线：`main` 分支整理前 HEAD 为 `44ed02c`。本页记录在 Linux 实机、Linux ARM64（QEMU 用户态仿真）以及 macOS / FreeBSD 交叉编译目标上的实测结果、编译器版本、复现命令与已知缺口。分级口径与 [PLATFORM_COMPATIBILITY.md](../PLATFORM_COMPATIBILITY.md) 一致：L1 运行级、L2 编译级、L3 源码可用未实测、L4 不支持。

> 范围说明：本报告的跨平台测试基线在 MCP 单元加入之前完成，覆盖当时全部 9 个控制台示例与 LCL GUI `lf_remote_studio`（仅 Windows）。2026-12-26 新增的原生 MCP 网关 `source/Z.Shell.MCP.pas`、`demos/lf_shell_mcp` 与 GUI ⑤ 区只在 Windows x64 完成编译与运行级测试（`scripts/test-mcp-agenthub.ps1` 26/26），尚未在 Linux / ARM64 / macOS / FreeBSD 重新构建，这些目标上的 MCP 支持记为 L3（源码可用、未实测）。

## 1. 结果总览

![zShell 跨平台测试矩阵：6 个目标、9 个控制台示例全部构建通过](diagrams/cross-platform-matrix.png)

- Windows x64：L1 运行级。Free Pascal 3.2.2（x86_64-win64）+ Lazarus `lazbuild`；当前共 11 个可执行文件（10 个控制台示例，含新增 MCP 网关 `lf_shell_mcp`，加 1 个 LCL GUI `lf_remote_studio`），跨平台基线时为 10 个；`shell_selftest` 43 项、双向文件收发 13 项、MCP + Z-AgentHub 26 项与 GUI 自检通过，见 [verification.md](verification.md)。
- Linux x86_64：L1 运行级（原生编译与运行）。Free Pascal 3.2.2（x86_64-linux）；9 个控制台示例全部编译通过，`shell_selftest` 输出 `RESULT  pass=43 fail=0`；`shell_cli`、`agent_tool_demo`、zIPC 跨进程、ZNetV2 跨进程、LingoFuse 跨进程（远程执行 + 产物取回/上传 + 错误密码拒绝）均通过。
- Linux ARM64：L1 运行级（交叉编译 + QEMU 6.2.0 用户态仿真，**不是物理 ARM64 硬件**）。Free Pascal 3.3.1（aarch64-linux 交叉编译器）；9 个控制台示例全部编译通过，`shell_selftest` 输出 `RESULT  pass=43 fail=0`；`shell_cli`、`agent_tool_demo`、LingoFuse 跨进程（ping、远程执行写文件、取回、上传、错误密码拒绝）通过。
- macOS x86_64：L2 编译级。Free Pascal 3.3.1（x86_64-darwin 交叉编译器）+ macOS SDK 14.2 + clang / LLD 14.0.0；9 个控制台示例全部编译链接通过，产物为 `Mach-O 64-bit x86_64 executable`；**未在 macOS 上运行**。
- macOS arm64（Apple Silicon）：L2 编译级。Free Pascal 3.3.1（aarch64-darwin 交叉编译器）+ 同一 SDK 与链接器；9 个控制台示例全部编译链接通过，产物为 `Mach-O 64-bit arm64 executable`；**未在 macOS 上运行**。
- FreeBSD x64：L2 编译级。Free Pascal 3.3.1（x86_64-freebsd 交叉编译器）+ clang / LLD 14.0.0 + FreeBSD sysroot；9 个控制台示例全部编译链接通过，产物为 FreeBSD 15.0 ELF 64 位可执行文件；**未在 FreeBSD 上运行**。
- LCL GUI `lf_remote_studio`：仅 Windows x64 完成 L1 实测（`--smoke` 10 项通过，五区界面 1240×1020）。Linux / macOS 未安装 LCL 组件，未编译、未运行，记为 L3。
- MCP 网关 `source/Z.Shell.MCP.pas` 与 `demos/lf_shell_mcp`：仅 Windows x64 完成 L1 实测（26 项端到端测试通过）；Linux / ARM64 / macOS / FreeBSD 未重新编译测试，记为 L3。
- Delphi（Win32 / Win64）与物理 ARM64 硬件：未测试，见第 6 节缺口。

> 说明：macOS 与 FreeBSD 的 L2 只证明「同一份源码在 FPC 3.3.1 交叉编译器下可以编译并链接为对应格式的可执行文件」，不等于已在真机运行通过；Linux ARM64 的 L1 来自 QEMU 用户态仿真，不等同于在 ARM64 开发板或服务器上的物理硬件实测。

## 2. 测试环境与工具链

- 测试机：Linux x86_64 虚拟机（4 核），Ubuntu 22.04.5 LTS，内核 6.6。
- 原生 Linux 编译器：Free Pascal 3.2.2（x86_64-linux，Delphi 模式 `-Mdelphi`）。
- 交叉编译器：Free Pascal 3.3.1（源码自建的交叉编译器，Delphi 模式），目标分别为 aarch64-linux、x86_64-darwin、aarch64-darwin、x86_64-freebsd。
- 交叉目标工具链：QEMU 6.2.0（`qemu-aarch64` 用户态）、clang / LLD 14.0.0、macOS SDK 14.2、FreeBSD sysroot（FreeBSD 15.0 版本号 1500068）。
- LingoFuse 与 LCL 在 Unix 下使用 `libz_ipc.so`；该动态库不在仓库二进制目录内，需按 `dep/zIPC/BUILD_LINUX.md` 从随仓 C++ 源码构建，并放到可执行文件同目录。本轮测试使用的 x86_64 与 arm64 `libz_ipc.so` 为提前构建好的产物。

## 3. Linux x86_64 原生测试（L1）

### 编译

9 个控制台示例全部编译成功：`shell_cli`、`agent_tool_demo`、`ipc_shell_server`、`ipc_shell_client`、`net_shell_server`、`net_shell_client`、`lf_shell_server`、`lf_shell_client`、`shell_selftest`。每个示例使用独立的 `-FU` 单元输出目录并加 `-O1`；多台程序共用同一单元输出目录时，FPC 3.2.2 会在 `Z.Core.BigList.inc` 偶发内部编译器错误，隔离后稳定。

### 运行结果

- `shell_selftest`：`RESULT  pass=43 fail=0`（A 本地会话、B 服务层协议、C zIPC、D ZNetV2、E LingoFuse TCP 五组全部通过）。
- `shell_cli -c "echo cli-works && uname -s"`：退出码 0，输出 `cli-works` 与 `Linux`。
- `agent_tool_demo`：退出码 0，49 行工具交互记录，末尾 `RESULT {"ok":true,...}`。
- zIPC 跨进程：`ipc_shell_client` ping 返回 `[pong] zShell service "zshell-ipc:..."`，`--exec` 输出 `ipc-exec-ok`，作业状态 `[job=job-1 state=done exit=0 ...]`。
- ZNetV2 跨进程：`net_shell_client` ping 返回 `[pong] zShell service "zshell-net:..."`，`--exec` 输出 `net-exec-ok`；错误 token 返回 `[error] unauthorized`，退出码 1。
- LingoFuse 跨进程（TCP 回环，接入密码鉴权）：`[ping]`、`[cmd] state=done exit=0`、`[fetch]`、`[upload]` 全部成功，退出码 0；取回产物 `render.txt` / `got.txt` 的 SHA-256 均为 `7f3ebc737d64a2f43b1399ac9ad96cf324f0ff51b983d86f26fe2d4fe7ac285a`，上传文件 `local_up.txt` / `remote_up.txt` 的 SHA-256 均为 `2171e3d23833bf7b4466e913567726826f297379e847ba3bf169cbb5cea31fbb`，字节完全一致；错误密码输出 `[error] connect failed: LF_PrepareDone failed: 127.0.0.1:19891`，退出码 1。

## 4. Linux ARM64 交叉编译与 QEMU 运行（L1，仿真）

### 编译

使用 aarch64-linux 交叉编译器（Free Pascal 3.3.1）与 GNU aarch64 交叉 binutils、`-XR` 指向 arm64 sysroot、`-Fl` 指向交叉 GCC 的库目录；9 个控制台示例全部编译成功。

### 运行结果（`qemu-aarch64 -L <arm64 sysroot>`）

- `shell_selftest`：`RESULT  pass=43 fail=0`。
- `shell_cli -c "echo arm64-cli-ok"`：退出码 0，输出 `arm64-cli-ok`。
- `agent_tool_demo`：退出码 0，49 行输出，末尾 `RESULT {"ok":true,...}`。
- LingoFuse 跨进程（两个 QEMU ARM64 进程经 TCP 回环，端口 19892、独立接入密码）：`[ping]`、`[cmd] state=done exit=0`、`[fetch] render_arm.txt -> got_arm.txt (19 bytes)`、`[upload] up_arm.txt -> remote_up_arm.txt (24 bytes)` 全部成功，退出码 0；`render_arm.txt` / `got_arm.txt` 的 SHA-256 均为 `96faa5ef5beaab752f9559757ffa66671a8e8e95b69ba05aa5cc455bc30a8233`，`up_arm.txt` / `remote_up_arm.txt` 的 SHA-256 均为 `509c05a8311d42fe8e6512975f1f495ae8390e9db8a8e1f4b763ab70e4d49a08`；错误密码连接失败，退出码 1。

边界：全部运行结果来自 QEMU 6.2.0 用户态指令翻译，未在物理 ARM64 设备上执行；`libz_ipc.so` 需使用 arm64 版本并置于可执行文件同目录。

## 5. macOS 与 FreeBSD 交叉编译（L2，仅编译链接）

### macOS x86_64 与 arm64

- 编译：Free Pascal 3.3.1 的 `ppcrossx64`（`-Tdarwin`，目标 x86_64-darwin）与 `ppcrossa64`（`-Tdarwin -Paarch64`，目标 aarch64-darwin），`-XLL` 使用 clang/LLD 链接，`-XR` 指向 macOS SDK 14.2，`-Fl` 追加 SDK 的 `usr/lib` 与 `usr/lib/system`。
- 链接适配：FPC 传给链接器的 `-macosx_version_min` / `-macos_version_min` 由 `ld64.lld` 包装脚本改写为 `-platform_version macos 11.0 14.2`；编译器、`strip`、`ld64.lld` 通过目标前缀（`x86_64-darwin-*` / `aarch64-darwin-*`）的包装脚本调用本机 clang 14 与 LLD 14。
- 结果：两个架构上 9 个控制台示例全部编译链接成功。
  - x86_64：`file` 显示 `Mach-O 64-bit x86_64 executable`，动态库依赖只有 `/usr/lib/libSystem.B.dylib`。
  - arm64：`file` 显示 `Mach-O 64-bit arm64 executable`，动态库依赖只有 `/usr/lib/libSystem.B.dylib`。
- 边界：未在 macOS 真机（Intel 或 Apple Silicon）上启动运行，未做 `shell_selftest` 运行验证，未编译 `lf_remote_studio`（需要 Lazarus LCL 的 macOS 组件），未生成或测试 `.app` 应用包。

### FreeBSD x64

- 编译：Free Pascal 3.3.1 的 `ppcrossx64`，参数 `-Tfreebsd -dFPC_USE_LIBC -XPx86_64-freebsd-`，`-XR` 指向 FreeBSD sysroot，`-Fl` 追加 sysroot 的 `usr/lib` 与 `lib`；链接器为 LLD 14（`-m elf_x86_64_fbsd -z notext`）。
- 结果：9 个控制台示例全部编译链接成功；`file` 显示 `ELF 64-bit LSB executable, x86-64, version 1 (FreeBSD), dynamically linked, interpreter /usr/libexec/ld-elf.so.1, for FreeBSD 15.0 (1500068)`。
- 边界：未在 FreeBSD 真机或虚拟机中运行；FreeBSD 的 `libz_ipc.so` 未构建与测试，zIPC 相关能力在 FreeBSD 上属于未验证范围。

## 6. 本轮修复的跨平台问题

Linux 原生编译与 macOS 交叉编译时发现并修复了 3 个跨平台缺陷（合计 4 个文件，其中 1 个是绑定副本），Windows 行为保持不变，并在 Windows 上回归通过：

- `source/Z.Shell.Session.pas`：`cd` 内建命令原先只剥离成对双引号，POSIX `sh` 风格的单引号路径（`cd 'dir'`）不会被解析为真实目录，导致 Linux 下 `shell_selftest` 的 `builtin cd` 用例失败。现改为同时剥离成对的双引号或单引号。
- `dep/zNetV2/source/Z.IPC.API.pas`（以及未参与编译的同名副本 `dep/zNetV2/source/sec/sec.IPC.API.pas`）：FPC/Linux 下 `GetModuleName(0)` 返回空字符串，导致「从可执行文件所在目录加载 `libz_ipc.so`」的回退路径退化为当前目录，不设置 `LD_LIBRARY_PATH` 时加载失败。现在 `GetModuleName(0)` 为空时改用 `ExtractFilePath(ExpandFileName(ParamStr(0)))` 拼接动态库名，可执行文件同目录放置 `libz_ipc.so` 即可加载。
- `dep/zNetV2/source/Z.ShellRunner.pas`：初始化段使用 RTL 类型 `signalhandler_t`，该类型仅 Linux RTL 声明，Darwin RTL 只有 `signalhandler`，导致 macOS 交叉编译失败。现改为可移植的 `signalhandler(SIG_IGN)`。

Windows 回归：改动后运行 `build.ps1` 编译全部 10 个可执行文件成功，`shell_selftest.exe` 输出 `RESULT  pass=43 fail=0`。对 `dep/zNetV2` 的这两处新改动已在 `THIRD_PARTY_NOTICES.md` 与 `docs/dependency-patch-znetv2.md` 补充声明。

## 7. 未覆盖与后续计划

- 物理 ARM64 设备（树莓派 / ARM 服务器）上的真实运行测试；本轮只有 QEMU 用户态仿真。
- macOS Intel 与 Apple Silicon 真机上的运行测试、`libz_ipc.so` 的 macOS 构建（zIPC 的 `BUILD_LINUX.md` 仅覆盖 Linux）、LCL GUI 的 macOS 构建。
- FreeBSD 真机运行与 `libz_ipc.so` 的 FreeBSD 构建。
- Linux / macOS 上的 LCL 图形界面 `lf_remote_studio` 构建与浅/深主题截图。
- 两台物理机经局域网的 LingoFuse 真实跨机链路与 GPU 节点实跑；本轮 LingoFuse 跨进程测试均为同机 TCP 回环（Linux ARM64 为同机两个 QEMU 进程）。
- Delphi（Win32 / Win64）编译与运行；并发压力、长时间稳定性与接近 64 MiB 上限的大文件传输基准。

## 8. 复现命令

以下命令在仓库根目录执行，尖括号为占位符。每个示例使用独立的 `-FU` 单元输出目录，避免 FPC 串行编译的内部错误。

### Linux x86_64 原生

```bash
fpc -Mdelphi -O1 \
  -Fi./source -Fi./dep -Fi./dep/zNetV2/source -Fi./dep/zNetV2/source/sec -Fi./dep/lingofuse \
  -Fu./demos -Fu./source -Fu./dep -Fu./dep/lingofuse -Fu./dep/zNetV2/source -Fu./dep/zNetV2/source/sec -Fu./dep/zIPC/source \
  -FU<独立的单元输出目录> -FE<输出目录> demos/shell_selftest/shell_selftest.lpr
cp <libz_ipc.so 所在目录>/libz_ipc.so <输出目录>/
./<输出目录>/shell_selftest
```

### Linux ARM64 交叉编译 + QEMU

```bash
ppcrossa64 -n -Mdelphi -O1 -XPaarch64-linux-gnu- \
  -Fi./source -Fi./dep -Fi./dep/zNetV2/source -Fi./dep/zNetV2/source/sec -Fi./dep/lingofuse \
  -Fu./demos -Fu./source -Fu./dep -Fu./dep/lingofuse -Fu./dep/zNetV2/source -Fu./dep/zNetV2/source/sec -Fu./dep/zIPC/source \
  -Fu<FPC 交叉编译器自带的 aarch64-linux RTL 与 packages 单元目录> \
  -XR<arm64 sysroot> -Fl<交叉 GCC 的 aarch64-linux 库目录> -Fl<arm64 sysroot>/lib \
  -FU<独立的单元输出目录> -FE<输出目录> demos/shell_selftest/shell_selftest.lpr
qemu-aarch64 -L <arm64 sysroot> <输出目录>/shell_selftest
```

### macOS x86_64 / arm64 交叉编译

```bash
# x86_64-darwin；arm64 将 ppcrossx64 换成 ppcrossa64，并加 -Paarch64、-XP 前缀换成 aarch64-darwin-
ppcrossx64 -n -Tdarwin -Mdelphi -O1 -XLL -XPx86_64-darwin- \
  -Fi./source -Fi./dep -Fi./dep/zNetV2/source -Fi./dep/zNetV2/source/sec -Fi./dep/lingofuse \
  -Fu./demos -Fu./source -Fu./dep -Fu./dep/lingofuse -Fu./dep/zNetV2/source -Fu./dep/zNetV2/source/sec -Fu./dep/zIPC/source \
  -Fu<FPC 交叉编译器自带的 x86_64-darwin RTL 与 packages 单元目录> \
  -XR<macOS SDK 目录> -Fl<macOS SDK 目录>/usr/lib -Fl<macOS SDK 目录>/usr/lib/system \
  -FU<独立的单元输出目录> -FE<输出目录> demos/shell_selftest/shell_selftest.lpr
```

需要把 `x86_64-darwin-clang` / `aarch64-darwin-clang`、`*-darwin-strip`、`*-darwin-ld64.lld` 包装脚本放在 `PATH` 前面；链接器包装脚本负责把 `-macosx_version_min` / `-macos_version_min` 改写为 `-platform_version macos 11.0 14.2`。

### FreeBSD x64 交叉编译

```bash
# 链接器与汇编器通过 x86_64-freebsd-* 包装脚本调用 clang / LLD 14
ppcrossx64 -n -Tfreebsd -Mdelphi -O1 -dFPC_USE_LIBC -XPx86_64-freebsd- \
  -Fi./source -Fi./dep -Fi./dep/zNetV2/source -Fi./dep/zNetV2/source/sec -Fi./dep/lingofuse \
  -Fu./demos -Fu./source -Fu./dep -Fu./dep/lingofuse -Fu./dep/zNetV2/source -Fu./dep/zNetV2/source/sec -Fu./dep/zIPC/source \
  -Fu<FPC 交叉编译器自带的 x86_64-freebsd RTL 与 packages 单元目录> \
  -XR<FreeBSD sysroot> -Fl<FreeBSD sysroot>/usr/lib -Fl<FreeBSD sysroot>/lib \
  -FU<独立的单元输出目录> -FE<输出目录> demos/shell_selftest/shell_selftest.lpr
```