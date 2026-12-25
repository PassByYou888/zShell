# dep 依赖副本说明

本目录不是 zShell 作者原创代码，而是 Z 系上游依赖的随仓副本，用于让仓库自足构建、离线编译与复现。归属、修改声明与残余风险见仓库根目录 `THIRD_PARTY_NOTICES.md`，许可全文见 `LICENSES/`。

## zNetV2

- 路径：`dep/zNetV2/`
- 来源：Z 系上游仓库 zNetV2（`PassByYou888/zNetV2`）
- 版权与许可：Copyright (c) 2026 老张；MIT License（原文见 `dep/zNetV2/LICENSE`）
- 内容：`source/` Pascal 单元（含 zShell 使用的 `Z.Core`、`Z.DFE`、`Z.ShellRunner`、`Z.IPC.API`、`Z.IPC.Helper` 等）、`source/sec/` 副库、`binary/` 运行库与说明文档、`docs/` 上游文档、`README.md`、`README_EN.md`、`llms.txt`。
- zShell 所做修改：
  - `source/Z.Define.inc` 替换为规定的替换版，保证 FPC 下正常编译链接。
  - `source/Z.FP.Net.CrossSocket.Base.pas` 增加 `TZManualLifecycleObject` 手动生命周期类并让 `TAbstractCrossSocket` 继承它，修复 FPC 下临时接口释放导致握手后立即断连的问题。详见 `docs/dependency-patch-znetv2.md`。
  - 其余文件与上游拷贝一致。
- 第三方二进制：`binary/` 中除 `z_ipc_*` 外的 jemalloc、tcmalloc、mimalloc、Snappy DLL 属于各自上游项目，许可见 `THIRD_PARTY_NOTICES.md` 第四节。

## zIPC

- 路径：`dep/zIPC/`
- 来源：Z 系上游仓库 zIPC（`PassByYou888/zIPC`）
- 版权与许可：Copyright (c) 2026 老张；MIT License（原文见 `dep/zIPC/LICENSE`）
- 内容：`source/` C/C++ 源码与构建脚本、`readme.md`、`update.md`、`BUILD_LINUX.md`、`llms.txt`。
- zShell 所做修改：无，副本与上游一致。
- 运行时：Windows 下 Pascal 绑定加载 `dep/zNetV2/binary/z_ipc_64.dll`；Linux 需按 `dep/zIPC/BUILD_LINUX.md` 自行构建（本轮未实测）。

## 自包含与核验

`dep/` 是 zShell 唯一的第三方依赖来源：构建脚本 `build.ps1`、`demos/pmmake.pms` 的 `unitpath` 与 10 个 `demos/*/*.lpi` 只引用仓库内相对路径，不引用任何外部 Z 库源码目录。

- 在仓库根目录运行 `powershell -ExecutionPolicy Bypass -File .\scripts\verify-selfcontained.ps1`，会核对 25 项随仓必需文件、7 条 `unitpath`、10 个 `.lpi` 的 90 条路径、555 处 `{$I}` 包含指令，并扫描构建输入与文档是否残留绝对路径；当前输出 `RESULT  SELF-CONTAINED: PASS (0 problems)`。
- `build.ps1` 内置同样口径的守卫：`dep/` 缺件时提示重新克隆完整仓库，任一搜索路径解析到仓库外时直接拒绝编译。
- 洁净克隆实测（2026-12-26）：从 Gitee 匿名克隆 666 个文件到全新目录，`build.ps1` 用 191 秒编译出全部 10 个示例，自测 `pass=43 fail=0`，界面自检 `pass=10 fail=0 ok=true`。详见 `docs/self-contained-build.md`。

## 使用边界

依赖副本按各自上游 MIT 许可提供，不附带任何担保。升级任意依赖前先读 `docs/dependency-patch-znetv2.md` 的复核要求，并在目标平台重新运行 `shell_selftest.exe` 与跨进程示例。