# ZNetV2 依赖副本修改说明：FPC 生命周期补丁、Define 替换与跨平台修复

本页记录 `dep/zNetV2` 相对上游拷贝的四类改动，以及为什么 zShell 必须带上它们。升级依赖副本时必须逐项复核。

## 改动一：`Z.Define.inc` 使用替换版

`dep/zNetV2/source/Z.Define.inc` 使用 Z 系知识库规定的替换版（来源为 Z 系构建工具的 `ZNetV2_ReplaceCode` 目录，MD5 为 `DA6A5FD9DC60344B1DED002E1691243`，14,290 字节，457 行）。这是 ZNetV2 在 FPC 下正确编译与链接的前置条件，不能退回上游母体开发版。

同时，`dep/zNetV2/source/Z.Net.PhysicsIO.pas` 使用带 MIT 归属头的成品版本（与上游 `R` 盘源目录一致），与替换版原料等价，均使用 CrossSocket 别名。

## 改动二：`Z.FP.Net.CrossSocket.Base.pas` 手动生命周期

### 现象

在 FPC 3.2.2 x86_64-win64 下用 ZNetV2 的 `TPhysicsClient` / `TPhysicsServer` 连接时：`Connect` 返回成功、`RemoteInited` 为真，但约 2 毫秒后 `Connected` 变为假并触发 `DoDisconnect`，握手刚完成连接就断开。用 Python TCP 中继观察，客户端在收到服务端 216 字节响应、并已发回 5 字节回执之后，自己向连接发了 RST。

### 根因

排查发现，`Z.FP.Net.CrossSocket.Base.pas` 中的 `TAbstractCrossSocket` 继承 `TInterfacedObject`，带有真实的引用计数；而 ZNet 的客户端与服务端都用裸指针持有驱动对象，靠 `DisposeObject` 手动释放生命周期。

FPC 处理 `(driver as ICrossSocket).Connect` 这类表达式时，会为临时接口变量在作用域结束生成一次 `_Release`，这里没有配对的 `_AddRef`。于是引用计数从 0 变成减一，提前触发对象销毁：`Destroy` 进入 `BeforeDestruction`，依次调用 `CloseAll`、`CloseAllConnections`、`Close`，把刚建好的 socket 关闭，表现为握手后立即断线。回溯栈指向 `TAbstractCrossSocket.Destroy`，并确认它发生在 BuildConnect 内的临时接口转换释放阶段。

### 修复方式

只改 `dep/zNetV2/source/Z.FP.Net.CrossSocket.Base.pas` 一个文件：

- 在类型区新增 `TZManualLifecycleObject = class(TObject, IInterface)`，作为手动生命周期基类。
- `QueryInterface` 用 `GetInterface` 实现，失败返回 `LongInt($80004002)`（E_NOINTERFACE）。
- `_AddRef` 与 `_Release` 恒返回 1：Windows 下用 `stdcall`，其它平台用 `cdecl`，与 FPC 接口调用约定匹配。
- 把 `TAbstractCrossSocket` 的继承从 `TInterfacedObject` 改为 `TZManualLifecycleObject`。

这样临时接口的 `_Release` 不再销毁驱动对象，对象生命周期仍由 ZNet 层的 `DisposeObject` 掌控。

### 修复后验证

- echo 最小测试程序连接保持，往返返回 `ECHO:hello`。
- `shell_selftest.exe` 的 ZNetV2 七项全部通过：监听、带 token 连接、ping、提交、异步结果、无 token 连接、未授权拒绝；总计 `pass=33 fail=0`。
- 跨进程实测 `net_shell_server` 与 `net_shell_client` 通过，包括同会话环境变量保留与错误 token 被拒绝。

### 复核要求

- 升级 `dep/zNetV2` 时，先对比 `Z.FP.Net.CrossSocket.Base.pas`；若上游已改为手动生命周期或修复了临时接口引用计数，可去掉本补丁，但必须重新跑全套自测与跨进程测试。
- 补丁只影响对象生命周期管理，不改协议、不改数据路径；如果出现新的断连现象，先确认该补丁仍生效。
- 不要顺手修改其它已经恢复原样的依赖文件（调试期间插入日志的 `Z.FP.Net.Client.CrossSocket.pas`、`Z.FP.Net.CrossSocket.Iocp.pas`、`Z.Net.imp_IO.inc` 等均已还原）。

## 改动三：`Z.IPC.API.pas` 动态库同目录加载回退（2026-12-26）

### 现象

FPC/Linux 下运行 zIPC 相关示例时，即使把 `libz_ipc.so` 放在可执行文件同目录，不设置 `LD_LIBRARY_PATH` 仍加载失败。

### 根因

`dep/zNetV2/source/Z.IPC.API.pas` 的 FPC 分支用 `GetModuleName(0)` 获取可执行文件路径来构造「同目录加载」路径；FPC/Linux 的 `GetModuleName(0)` 返回空字符串，导致路径退化为当前目录的 `libz_ipc.so`。

### 修复方式

- `dep/zNetV2/source/Z.IPC.API.pas`：FPC 分支先判断 `GetModuleName(0) <> ''`，为空时改用 `ExtractFilePath(ExpandFileName(ParamStr(0)))` 与默认库名拼接。
- `dep/zNetV2/source/sec/sec.IPC.API.pas` 是同一绑定的未编译副本，同步做相同改动以保持一致；实际参与编译的是 `source/Z.IPC.API.pas`。

### 验证

- Linux x86_64 与 Linux ARM64（QEMU）下不设置 `LD_LIBRARY_PATH`，`shell_selftest` 43 项通过，zIPC 跨进程 ping / exec 通过。
- Windows x64 回归：`build.ps1` 全量编译成功，`shell_selftest.exe` 输出 `pass=43 fail=0`。

## 改动四：`Z.ShellRunner.pas` SIGPIPE 信号类型（2026-12-26）

### 现象

macOS（Darwin）交叉编译 `Z.ShellRunner.pas` 时报 `signalhandler_t` 未声明。

### 根因

初始化段 `FpSignal(SIGPIPE, signalhandler_t(SIG_IGN))` 使用的 `signalhandler_t` 仅在 Linux RTL 中声明；Darwin RTL 提供的是 `signalhandler`。

### 修复方式

改为 `FpSignal(SIGPIPE, signalhandler(SIG_IGN))`，`signalhandler` 为可移植的 RTL 类型，Linux 上等价。

### 验证

- Linux x86_64 原生与 Linux ARM64（QEMU）`shell_selftest` 43 项通过。
- macOS x86_64 / arm64 与 FreeBSD x64 交叉编译链接 `shell_selftest` 等 9 个控制台示例通过（L2，未运行）。
- Windows x64 回归：`shell_selftest.exe` 输出 `pass=43 fail=0`。

### 复核要求

- 升级 `dep/zNetV2` 时对照这两处：若上游已在 `Z.IPC.API.pas` 处理 `GetModuleName(0)` 为空的情况、且 `Z.ShellRunner.pas` 已使用可移植类型或自带 Darwin 兼容分支，可去掉对应改动，但必须在 Linux 与 Windows 重新跑自测与跨进程测试。详细跨平台记录见 `docs/cross-platform-testing.md`。

## 改动归属与许可

上述改动是 zShell 项目为 FPC 与跨平台兼容做的修改，已在 `THIRD_PARTY_NOTICES.md` 中声明；`dep/zNetV2` 其余文件保持上游 ZNetV2 的 MIT 许可与归属，详见 `LICENSES/MIT-zNetV2.txt`。