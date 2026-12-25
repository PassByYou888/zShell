# zShell 平台、编译器与兼容性统一规范

> 适用项目：`zShell`（GitHub：`PassByYou888/zShell`）
> 规范版本：Z 系 GitHub 开源项目《平台与编译器兼容性统一规范》v1.0（2026-12-21；2026-12-26 增补 LingoFuse 传输层与 LCL GUI 演示后复核）
> 整理基线：`main` 分支提交 `0b0c1c1`（整理前 HEAD）；证据来自仓库 README、`docs/`、`THIRD_PARTY_NOTICES.md` 与本次文件扫描。

## 1. 规范摘要

- 项目定位：Object Pascal 远程命令执行与会话/作业管理服务（基于 zNetV2 + zIPC + LingoFuse TCP 网格）
- 实现语言：Object Pascal（FPC 3.2.2 Delphi 模式实测；源码按 Delphi / FPC 双编译器书写）
- 已验证平台与编译器：见第 3 节（只列仓库有记录者）。
- 源码设计或可移植目标：2 条，见第 4 节。
- 明确不支持或未实测：2 条，见第 4 节。
- 统一结论：Windows x64 上 FPC 3.2.2 + Lazarus 构建 10 个可执行文件（含 1 个 LCL GUI）、43 项自检与跨进程测试通过；Delphi/Linux/macOS/BSD 未验证。

## 2. 兼容性分级图例

- L1 运行级验证：已在目标 OS/CPU 上编译并实际运行测试、演示或自测通过。
- L2 编译级验证：已在目标 OS/CPU 上编译链接通过，但未运行或仅少量运行。
- L3 源码可用、未记录实测：源码或构建脚本面向该目标，但仓库内没有可核实的构建/运行记录；对外不宣称已支持。
- L4 明确不支持/不适用：编译期拒绝、文档明确不支持或不在项目职责范围。

## 3. 已验证环境

- Windows x64 + FPC 3.2.2：`build.ps1` 在干净输出目录编译出全部 10 个可执行文件（9 个控制台示例用 `fpc.exe`，`lf_remote_studio` 用 Lazarus `lazbuild` Release 构建，需要 LCL 包）。
- `shell_selftest.exe` 输出 `pass=43 fail=0`（新增 LingoFuse TCP 组 10 项），静默模式 CrossSocket 日志噪声 0 行；zIPC 跨进程（ping、执行命令、同会话环境变量保留、退出码 0）与 ZNetV2 跨进程（含错误 token 拒绝）实测通过；`agent_tool_demo` 退出码 0（49 行工具交互记录）；2026-12-26 增补：`lf_shell_server` + `lf_shell_client` 跨进程（TCP 回环、接入密码、远程出图、`get_file`/`put_file` 字节一致、错误密码拒绝）通过；`lf_remote_studio --smoke` 10 项通过，浅/深双主题实机截图已核对。

## 4. 源码设计目标、未验证平台与不支持项

源码设计或可移植目标：

- 源码含 `{$IFDEF MSWINDOWS}` 与 Unix `/bin/sh` 分支；zIPC 自带 Linux 构建脚本，但 Linux、macOS、BSD 未在本仓库实测。
- Delphi（Win32/Win64）未实测，本轮只验证 FPC 3.2.2 x86_64-win64。

未验证或明确不支持：

- Linux、macOS、BSD：未实测，需在目标平台自行编译与复测。
- Delphi Win32/Win64：未实测。

## 5. 编译器、语言模式与构建链

- 实测：Free Pascal 3.2.2 x86_64-win64（`fpc.exe`），Delphi 模式 `-Mdelphi`；`build.ps1` 会查找常见 Lazarus FPC 3.2.2 路径或通过 `-FpcPath` 指定。
- 依赖 `dep/zNetV2`、`dep/zIPC` 与 `dep/lingofuse` 源码副本；源码按 Delphi / FPC 双编译器书写但 Delphi 未验证。GUI 示例依赖 Lazarus LCL 包（运行时不需要额外 DLL，除既有的 `z_ipc_64.dll`）。

## 6. 运行时与外部依赖

- Windows：`cmd.exe` 执行命令；Unix：`/bin/sh`；依赖 zNetV2 网络库、zIPC 进程通信与随仓原生 DLL。
- 无需外部数据库或模型；运行用户权限即远程命令权限。

## 7. 兼容性边界与已知限制

- 仅 Windows x64 + FPC 3.2.2（及 Lazarus lazbuild）验证；Linux 下 LCL 窗体与 LingoFuse 网格未实测，两台物理机经局域网的真实跨机链路未实测。
- ZNetV2 与 LingoFuse 网格传输均不加密，token/password 鉴权不防中间人，`get_file`/`put_file` 与远程执行均无沙箱；只应监听回环/内网或置于 TLS/VPN/跳板机之后。

## 8. 构建与验证入口

- Windows x64：安装 Lazarus（FPC 3.2.2）并加入 PATH，在仓库根执行 `build.ps1`（可传 `-FpcPath`、`-LazbuildPath`），产出 10 个可执行文件；`demos/pmmake.pms` 登记全部 10 个 `.lpi`。
- 运行：`shell_selftest.exe` 自测；跨进程示例按 `demos/` 与 README 启动 server/client。

## 9. 复核记录与维护规则

- 本文件整理日期：2026-12-21，2026-12-26 增补复核；整理前基线提交：`0b0c1c1`。
- 本次整理只新增说明文档，不改动源码、工程文件或构建脚本，不把 L2/L3 结论升级为运行级验证。
- 若在目标平台完成真实运行验证，请补充：OS 与版本、CPU 架构、编译器与版本、构建命令、运行或自测结果、日期，再把相应目标从 L2/L3 上调。
- 新增目标平台、编译器版本或条件编译分支时，须同步更新本文件与 README；若只记录理论可移植性，必须明确标注 L3 而非“已支持”。
