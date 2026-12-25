# 第三方归属与许可通知

本仓库不是全部由 zShell 作者原创。`source/`、`demos/`、`docs/`、构建脚本与 `llms.txt` 为 zShell 原创；`dep/` 下是 Z 系上游依赖的随仓副本。本文件逐项列出第三方来源、许可、修改声明与残余边界。许可全文见 `LICENSES/`。

## 一、zShell 原创部分

- 文件范围：`source/Z.Shell.*.pas`（7 个单元）、`demos/` 下 10 个示例、`build.ps1`、`build.cmd`、`docs/`、`README*.md`、`demos/README*.md`、`llms.txt`、`.gitignore`。
- 版权：Copyright (c) 2026 老张 (PassByYou888)。
- 许可：MIT License，全文见根 `LICENSE` 与 `LICENSES/MIT-zShell.txt`。
- 说明：`source/` 依赖 zNetV2 的公共单元（`Z.Core`、`Z.PascalStrings`、`Z.Status`、`Z.DFE`、`Z.MemoryStream`、`Z.ShellRunner`）与 zIPC 的 Pascal 绑定（`Z.IPC.API`、`Z.IPC.Helper`）以及 LingoFuse 的网格单元，这些属于下方依赖副本，不是 zShell 原创。原创示例中还包含 LCL 图形界面 `demos/lf_remote_studio`（`.lfm` + `.pas`）及其矢量演示图脚本、`docs/screenshots/` 两张实机截图，均为作者原创资产。

## 二、dep/zNetV2

- 来源：Z 系上游仓库 zNetV2（`PassByYou888/zNetV2`），随仓副本包含 `source/`、`binary/`、`docs/`、`README.md`、`README_EN.md`、`llms.txt`、`LICENSE`。
- 版权：Copyright (c) 2026 老张。
- 许可：MIT License，上游许可原文保留在 `dep/zNetV2/LICENSE`，副本全文见 `LICENSES/MIT-zNetV2.txt`。
- 修改声明（zShell 项目为 FPC 与跨平台兼容所做）：
  - `dep/zNetV2/source/Z.Define.inc` 替换为 Z 系知识库规定的替换版（MD5 `DA6A5FD9DC60344B1DED002E1691243`），不是上游母体开发版。
  - `dep/zNetV2/source/Z.FP.Net.CrossSocket.Base.pas` 增加手动生命周期类 `TZManualLifecycleObject`，`TAbstractCrossSocket` 改继承该类，修复 FPC 下临时接口释放导致握手后立即断连的问题；详细根因与复核要求见 `docs/dependency-patch-znetv2.md`。
  - `dep/zNetV2/source/Z.IPC.API.pas`（及未编译的同步副本 `dep/zNetV2/source/sec/sec.IPC.API.pas`）：FPC 下 `GetModuleName(0)` 为空时回退到可执行文件路径加载 `libz_ipc.so`，修复 Linux 下不设 `LD_LIBRARY_PATH` 无法从同目录加载的问题。
  - `dep/zNetV2/source/Z.ShellRunner.pas`：SIGPIPE 处理从 `signalhandler_t` 改为可移植的 `signalhandler` 类型，修复 Darwin 交叉编译。
  - 其余 zNetV2 文件与上游拷贝保持一致；调试期间临时加过日志的文件已从上游源恢复。
- 依赖闭包说明：zShell 的 `uses` 闭包落在 `dep/zNetV2/source/` 与 `source/sec/`，其中 `Z.ShellRunner.pas` 提供跨平台子进程执行与管道收集。

## 三、dep/zIPC

- 来源：Z 系上游仓库 zIPC（`PassByYou888/zIPC`），随仓副本包含 `source/`（C/C++ 源码、`CMakeLists.txt`、`build_on_linux.sh`）、`LICENSE`、`readme.md`、`update.md`、`BUILD_LINUX.md`、`llms.txt`。
- 版权：Copyright (c) 2026 老张。
- 许可：MIT License，上游许可原文保留在 `dep/zIPC/LICENSE`，副本全文见 `LICENSES/MIT-zIPC.txt`。
- 修改声明：本副本与上游拷贝一致，zShell 未改动其源码。

## 四、dep/lingofuse

- 来源：Z 系上游 LingoFuse（Lingofuse 范式：TCP 网格、跨语言调用与 C ABI 导出），随仓副本包含 Z.LingoFuse_Core.pas、Z.LingoFuse_Export.pas、Z.Net.C4.LingoFuse.pas 与 Z.LingoFuse_System_ProcessID.inc 四个文件。
- 版权：Copyright (c) 2026 老张。
- 许可：MIT License，许可原文副本见 LICENSES/MIT-LingoFuse.txt（取自 LingoFuse 上游仓库根 LICENSE）。
- 修改声明（zShell 项目为随仓目录布局所做）：3 个 Pascal 单元（Z.LingoFuse_Core.pas、Z.LingoFuse_Export.pas、Z.Net.C4.LingoFuse.pas）中的 {} 包含路径改指向 ..\zNetV2\source\Z.Define.inc，以便直接复用 dep/zNetV2 中的同一份 Z.Define.inc；其余文件与上游拷贝一致。
- 依赖闭包说明：dep/lingofuse 依赖 dep/zNetV2/source（含 source/sec）下的网络与基础单元；zShell 的 Z.Shell.LingoFuse.pas 只调用其公开导出单元 Z.LingoFuse_Export.pas。
## 五、dep/zNetV2/binary 中的第三方原生二进制

`dep/zNetV2/binary/` 除了 Z 系自己的 `z_ipc_32.dll`、`z_ipc_32d.dll`、`z_ipc_64.dll`、`z_ipc_64d.dll` 外，还随上游 zNetV2 二进制目录携带以下第三方动态库与说明文档。它们不是 zShell 原创，zShell 的 10 个示例在运行时只依赖 `z_ipc_64.dll`，不链接下列内存分配器与压缩库。

- jemalloc：`jemalloc_IA32.dll`、`jemalloc_X64.dll`，说明见 `jemalloc4p.md`；上游为 Jason Evans / Facebook jemalloc，通常按 BSD-2-Clause 分发。
- tcmalloc minimal：`libtcmalloc_minimal_ia32.dll`、`libtcmalloc_minimal_x64.dll`，说明见 `tcmalloc4p.md`；上游为 Google gperftools tcmalloc，通常按 BSD-3-Clause 分发。
- mimalloc：`mimalloc64.dll`、`mimalloc32.dll`、`mimalloc-redirect.dll`、`mimalloc-redirect32.dll`，说明见 `mimalloc4p.md`；上游为 Microsoft mimalloc，按 MIT 分发。
- Snappy：`snappy_x64.dll`、`snappy_x86.dll`，说明见 `Z.Snappy.md`；上游为 Google Snappy，通常按 BSD-3-Clause 分发。

残余边界：以上第三方库的完整上游许可原文本轮未逐一放入 `LICENSES/`，只保留了上游 zNetV2 随附的说明文档并在此标注常见许可类型。商业分发或对许可链要求可证明的场景，请先到各上游仓库核对并补齐许可全文，或从副本中移除未使用的 DLL 后自行分发。

## 六、仍需注意的来源与合规边界

- zNetV2 与 zIPC 的 MIT 许可文本与上游一致，但本仓库不宣称对其上游全部历史文件的独立审计已经完成；如上游后续更新许可或归属，以对应上游仓库为准。
- zShell 协议、会话与作业管理代码为作者原创；如后续新增第三方代码、表、资源或预编译二进制，必须同步更新本文件、`LICENSES/`、源文件版权头与本清单。
- 本仓库不包含任何专利授权；ZNetV2 网络传输未加密，token 鉴权只解决调用授权，不构成传输安全或合规认证。
- 本文件不是法律意见，不构成权利无瑕疵担保；使用者应自行评估分发、闭源集成、商业部署与安全风险。

## 七、维护规则

1. 新增或升级任何第三方文件：先在 `THIRD_PARTY_NOTICES.md` 登记文件范围、版权、上游、许可、兼容性与修改声明。
2. 许可全文放入 `LICENSES/` 并在 `LICENSES/README.md` 建立索引；不得删除上游源文件头与许可文件。
3. 修改第三方源码时保留原版权头，并在本文件与源码注释中写明修改内容与日期。
4. 二进制第三方组件需同时保留其上游许可文本；无法确认许可时必须在 README 与本文件中显著披露，不得沉默处理。