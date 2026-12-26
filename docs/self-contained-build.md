# zShell 自包含构建：克隆即可编译

## 结论

zShell 仓库是一个自包含的 Pascal 工程：zShell 自身（`source/`）、十一个示例（`demos/`）与它们需要的全部 Z 系依赖（`dep/lingofuse`、`dep/zNetV2`、`dep/zIPC`）都在同一个仓库里，所有编译搜索路径和 `{$I}` 包含路径都是仓库内相对路径。用户只需要克隆这一个仓库，再有一个 FPC 3.2.2 编译器（图形界面示例另需 Lazarus 的 `lazbuild`），就能把十一个示例全部编译出来；不需要另外拉取或引用任何外部 Z 库源码目录。MCP 网关单元 `source/Z.Shell.MCP.pas` 只用仓库内已有单元与系统 `Sockets`，没有引入任何新的外部依赖。

![zShell 仓库自包含结构](diagrams/repo-structure.png)

## 随仓携带的依赖清单

- `dep/lingofuse/`：LingoFuse 依赖副本，4 个文件——`Z.LingoFuse_Core.pas`、`Z.LingoFuse_Export.pas`、`Z.Net.C4.LingoFuse.pas`、`Z.LingoFuse_System_ProcessID.inc`。提供 TCP 网格与跨语言调用；只把 3 个 `.pas` 里的 `{$I}` 包含路径改指向 `..\zNetV2\source\Z.Define.inc`，其余与上游一致。
- `dep/zNetV2/`：ZNetV2 依赖副本，约 46 MB。`source/`（26.1 MB，`Z.Core`、`Z.Net`、`Z.Net.C4`、`Z.IPC.API`、`Z.IPC.Helper`、`Z.ShellRunner` 等全部 Pascal 单元与 `.inc`）、`source/sec/`（13.0 MB，上游副库，按上游原样保留）、`binary/`（6.9 MB，含 `z_ipc_64.dll`、`z_ipc_32.dll` 等运行库与说明）、`docs/` 与上游 README、llms.txt。
- `dep/zIPC/`：zIPC 依赖副本，`source/` 里的 `z_ipc_api.h`、`z_ipc_api.cpp`、`z_ipc_client_impl.*`、`z_ipc_server_impl.*`、CMake 与 Linux 构建脚本，以及 `LICENSE`、`readme.md`、`BUILD_LINUX.md` 等说明。
- `LICENSES/` 与 `THIRD_PARTY_NOTICES.md`：MIT 许可全文（含 `MIT-LingoFuse.txt`、`MIT-zNetV2.txt`、`MIT-zIPC.txt`、`MIT-zShell.txt`）与逐项归属、修改声明。
- 唯一不随仓的是编译器本体：Windows x64 上的 Free Pascal 3.2.2，以及构建 `lf_remote_studio` 时用到的 Lazarus `lazbuild`。

`dep/` 里个别上游自带的说明文件（例如 `dep/zNetV2/source/include_path.txt`）仍保留上游作者机器上的历史路径文本，它们只是上游资料，不参与 zShell 的编译与构建。

## 三条路径来源全部是仓库内相对路径

- `build.ps1`：从脚本所在目录推导 `RepoRoot`，再拼接 `source`、`dep\zNetV2\source`、`dep\zNetV2\source\sec`、`dep\lingofuse` 作为 `-Fu`，`dep\zNetV2\source`、`dep\zIPC\source`、`dep\lingofuse` 作为 `-Fi`；`z_ipc_64.dll` 从 `dep\zNetV2\binary` 复制到输出目录。脚本内置守卫 `Get-RepoPath`：任何解析结果只要不在仓库根之下就立刻抛错停止；同时先核对随仓必需文件是否齐全，缺件时提示重新克隆完整仓库。
- `demos/pmmake.pms`：`unitpath` 登记 7 条相对路径，分别为 `.`、`..\source`、`..\dep`、`..\dep\lingofuse`、`..\dep\zNetV2\source`、`..\dep\zNetV2\source\sec`、`..\dep\zIPC\source`。
- 11 个 `demos/*/*.lpi`：`OtherUnitFiles` 与 `pmmake.pms` 一致，`IncludeFiles` 只用 `$(ProjOutDir)`，`UnitOutputDirectory` 指向 `..\Temp\dcu\<demo>`，`Target` 指向 `..\Binary\<demo>`，全部在仓库内。

## 自包含核验

### 一键自检脚本

`scripts/verify-selfcontained.ps1` 不调用编译器，只做静态核对：

- 25 项随仓必需文件是否存在（核心单元、LingoFuse 四件套、ZNetV2 关键单元、`z_ipc_64.dll`、`zIPC` 源码、许可与通知、`pmmake.pms`、`build.ps1`、`build.cmd`）。
- `demos/pmmake.pms` 的 7 条 `unitpath` 是否都落在仓库内且目录存在。
- 11 个 `.lpi` 里 99 条 `OtherUnitFiles` / `IncludeFiles` / `UnitOutputDirectory` / `Target` 路径是否都在仓库内、是否出现绝对路径或 UNC 路径。
- 全部 Pascal 源文件里的 555 处 `{$I}` / `{$INCLUDE}` 包含指令是否都能在仓库内解析到真实文件。
- 扫描 60 个构建输入与文档文本文件，确认没有残留的盘符绝对路径或 UNC 路径（包含新增的 `source/Z.Shell.MCP.pas`、`demos/lf_shell_mcp/`、`docs/mcp-api.md`、`scripts/test-mcp-agenthub.ps1`、`integrations/z-agenthub/` 等）。

在仓库根目录运行：

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\verify-selfcontained.ps1
```

当前仓库的实际输出：

```text
repo: <仓库路径>
required files : 25
pmmake paths   : 7
lpi files/paths: 11 / 99
include checks : 555
text files scan: 60
RESULT  SELF-CONTAINED: PASS (0 problems)
```

任何一项不满足都会打印具体文件、行号并以退出码 1 结束，例如某条 `unitpath` 被改成仓外路径、某个 `{$I}` 找不到文件、某份文档里写入了盘符绝对路径。

### 构建脚本内置守卫

`build.ps1` 在真正调用编译器之前完成两件事：

1. 必需文件检查：`source\Z.Shell.Protocol.pas`、`dep\lingofuse` 的 3 个 `.pas`、`dep\zNetV2\source\Z.Core.pas` / `Z.Net.pas` / `Z.ShellRunner.pas`、`dep\zNetV2\binary\z_ipc_64.dll`、`dep\zIPC\source\z_ipc_api.h` 缺任意一项就报 `Vendored file missing` 并退出，提示重新克隆完整仓库。
2. 越界守卫：`Get-RepoPath` 对每个搜索根目录做规范化与小写无关前缀比对，解析结果只要不在仓库根目录之下就报 `Refusing to use a path outside the repository` 并退出。

另外，`build.ps1` 不再写死任何盘符路径：默认输出目录改为 `%TEMP%\zshell_build`；FPC 查找顺序为 `-FpcPath` 参数、`LazarusDir` 环境变量、系统盘与 Program Files 下的标准 `lazarus` 目录、`PATH` 上的 `fpc`；`lazbuild` 从 FPC 路径向上逐级或从同一批 Lazarus 目录查找，最后回退 `PATH`；`-Demo` 支持逗号分隔，通过 `powershell -File` 调用时也能识别。

## 洁净克隆实测（2026-12-26）

验证方式：把仓库当成用户第一次拿到的样子，从远端匿名克隆到全新目录，不复用开发目录里的任何中间产物。

> 说明：下面这轮洁净克隆是在 MCP 单元加入之前（10 个示例）完成的。加入 `Z.Shell.MCP.pas` 与 `lf_shell_mcp` 后，仓库仍保持自包含：`scripts/verify-selfcontained.ps1` 输出 `lpi files/paths: 11 / 99`、`text files scan: 60`、`SELF-CONTAINED: PASS (0 problems)`；开发目录全量构建 11 个示例（10 个控制台 + 1 个 LCL GUI）与回归测试见 [verification.md](verification.md)。下一次发布前可按同样方法重跑一次洁净克隆复验。

- 克隆：对最终 `main`（提交 `39af0a2`）从 Gitee 匿名 HTTPS 执行 `git clone --depth 1` 到全新目录，得到 666 个文件，与 GitHub / Gitee 远端 `main` 一致。
- 零参数构建：在克隆目录不传任何参数直接运行 `build.ps1`，全部 10 个示例编译成功（9 个控制台示例由 `fpc.exe` 编译，`lf_remote_studio` 由 `lazbuild` 编译），耗时 191 秒，退出码 0；产物写入默认输出目录 `%TEMP%\zshell_build`，共 10 个 `.exe` 与 `z_ipc_64.dll`。
- 克隆产物自测：`shell_selftest.exe` 输出 `RESULT  pass=43 fail=0`；`lf_remote_studio.exe --smoke --log=...` 日志末尾 `RESULT  pass=10 fail=0 ok=true`。
- 静态自检：在克隆目录运行 `scripts/verify-selfcontained.ps1`，输出 `RESULT  SELF-CONTAINED: PASS (0 problems)`。
- 编译器打开文件核对（首次洁净克隆，提交 `461dcd6`，660 个文件）：用 `fpc.exe -Mdelphi -O2 -vt` 编译 `lf_shell_server` 并捕获 7183 行详尽日志，除 FPC 自身的 `fpc.cfg` 与 fppkg 配置路径外，所有被打开、读取、生成的源文件与单元文件都在克隆目录内或本次输出目录内，没有出现任何外部 Z 库路径。
- 另一次独立构建（开发目录，改后的 `build.ps1 -OutDir <新目录>`）：10 个示例全部通过（202 秒），`shell_selftest.exe` 输出 `RESULT  pass=43 fail=0`。

## 在 Windows 上一键构建

```powershell
git clone https://gitee.com/passbyyou888/zShell.git
cd zShell
powershell -ExecutionPolicy Bypass -File .\scripts\verify-selfcontained.ps1
powershell -ExecutionPolicy Bypass -File .\build.ps1
```

默认输出到 `%TEMP%\zshell_build`；想固定到仓库下的 `bin` 时加 `-OutDir .\bin`（已被 `.gitignore` 忽略）。只编译部分示例：

```powershell
powershell -ExecutionPolicy Bypass -File .\build.ps1 -OutDir .\bin -Demo lf_shell_server,lf_shell_client,lf_remote_studio
```

图形界面示例需要 Lazarus 提供的 LCL 组件包与 `lazbuild`；其余 10 个控制台示例（含 `lf_shell_mcp`）只需要 FPC 3.2.2。

## 依赖升级时的做法

1. 用上游新版本整体替换 `dep/lingofuse`、`dep/zNetV2`、`dep/zIPC` 中对应目录，保留 `dep/lingofuse` 的 3 处 `{$I}` 指向 `..\zNetV2\source\Z.Define.inc`。
2. 重新核对 `docs/dependency-patch-znetv2.md` 里的 `Z.Define.inc` 替换与 `Z.FP.Net.CrossSocket.Base.pas` 生命周期补丁是否仍需要。
3. 依次运行 `scripts/verify-selfcontained.ps1`、`build.ps1`、`shell_selftest.exe`（应为 `pass=43 fail=0`）以及 `docs/lingofuse-transport.md` 第 5 节的跨进程回环。
4. 如仓库结构或核验数字变化，运行 `scripts/make_docs_diagrams.ps1` 重绘 `docs/diagrams/` 下的图（当前 6 张：architecture / repo-structure / remote-flow / cross-platform-matrix / lf-file-exchange / mcp-agenthub），并同步更新本页数字。

## 边界

- Linux 与 macOS 未在本仓库实测。源码保留了 Unix `/bin/sh` 分支，zIPC 的 Linux 运行库需按 `dep/zIPC/BUILD_LINUX.md` 自行构建；本页的“克隆即可编译”结论以 Windows x64 + FPC 3.2.2 实测为准。
- 本页的 6 张图由 `scripts/make_docs_diagrams.ps1` 使用 System.Drawing 矢量绘制，不是 AI 生成图片，可随时从仓库重放。