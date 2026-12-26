# lf_remote_studio 界面设计说明（LCL 窗体）

> 适用程序：`demos/lf_remote_studio`（Lazarus/FPC LCL，Windows x64 实测）。
> 设计依据：Z 系 Lazarus/FPC（LCL）标准 UI 工艺（`91_LAZARUS_UI/LCL/standard-zstudio210.md`）：窗体与控件只写在 `.lfm` 设计文件里，`.pas` 只负责事件与状态；`Application.Scaled := False`；字号只用 `Font.Height`；配色与字体由独立主题单元下发（与 Z-Studio 2.10 同模式）。
> 相关文档：[lingofuse-transport.md](lingofuse-transport.md)（功能与协议）、[mcp-api.md](mcp-api.md)（MCP 协议、工具与 Z-AgentHub 集成）。

## 1. 设计目标

用一个窗口把“智能体机（无 GPU）→ LingoFuse TCP 网格 → GPU 执行节点 → 产物回传”这条链路演示清楚：

- 同一个程序既能当**GPU 执行端**（① 区启动本机节点），也能当**智能体机**（② 区连接远程节点）；也可只开一半，去连另一台机器上的 `lf_shell_server`。
- 五张卡片按操作顺序编号 ①→⑤：① 本机节点、② 远程连接、③ 远程作业、④ 产物回传，底部 ⑤ MCP API · Z-AgentHub 后台调用；每张卡片标题下方有一行角色说明，顶部副标题给出总体流程与 MCP/Z-AgentHub 用途。
- 每个动作都有可见的即时反馈：浅/深双主题、状态标签随操作更新、底部状态栏显示最后结果。

## 2. 窗体与布局

- 单元：`LFStudio.Main` ↔ 窗体资源 `lfstudio.main.lfm`（`{$R *.lfm}` 不可省略，否则运行时报 `Form resource TFormLFStudio not found`）。
- 窗体 `FormLFStudio`：`ClientWidth = 1240`、`ClientHeight = 1020`（`.lfm` 只写客户区尺寸，边框保持 LCL 默认可缩放样式；约束最小宽高 1160×960）、`Position = poScreenCenter`、`Caption = 'zShell 远程执行工作室 · LingoFuse TCP + MCP'`；`Application.Scaled := False`，`RequireDerivedFormResource := True`。
- 顶部 `PnlHeader`（高 76）：品牌标题 `LblBrand`（-23）、副标题 `LblSubtitle`（-14）、流程提示 `LblFlow`（-14）、右侧主题切换按钮 `BtnTheme`（「深色主题」/「浅色主题」）。
- 中部卡片（`TPanel` + `beNone` 细边框）：第一行 `PnlServer`（386×310，①）｜`PnlClient`（798×310，②）；第二行 `PnlJob`（720×340，③）｜`PnlArtifact`（468×340，④）；第三行通栏 `PnlMcp`（1200×226，⑤ MCP API · Z-AgentHub 后台调用，左半为网关与 Hub 调用控件、右半 `MemoMcp` 显示 MCP 调用结果）。
- 底部 `PnlStatus`：高 30，内含 `LblStatus`，显示当前阶段/结果（就绪、构建中、连接结果、执行结果、MCP/Hub 链路结果等）。
- 字号体系（`Font.Height`，单位像素）：窗口级 -16；品牌标题 -23；卡片标题 -17；说明文字/标签/输入框 -14（⑤ 区输入框与结果区 -14/-15）；主操作按钮 -15/-16。

### 2.1 控件清单

- `TPanel`：`PnlHeader`、`PnlServer`、`PnlClient`、`PnlJob`、`PnlArtifact`、`PnlMcp`、`PnlStatus` 共 7 个，卡片带细边框。
- `TLabel`：35 个，全部 `AutoSize = False`（固定矩形位置，避免不同机器字体度量变化挤乱布局）。
- `TButton`：13 个 — `BtnTheme`、`BtnStartServer`、`BtnStopServer`、`BtnConnect`、`BtnDisconnect`、`BtnPing`、`BtnRun`、`BtnClear`、`BtnFetch`、`BtnMcpStart`（启动 MCP 网关）、`BtnMcpStop`（停止）、`BtnHubTools`（列出 MCP 工具）、`BtnHubRun`（经 Z-AgentHub 执行）；主操作按钮用强调色。
- `TEdit`：13 个 — `EdtListen`（默认 `0.0.0.0:19898`）、`EdtApp`（`ZShell`）、`EdtServerPassword`（掩码输入）、`EdtEndpoint`（`127.0.0.1:19898`）、`EdtClientApp`、`EdtClientPassword`、`EdtCmd`、`EdtRemoteFile`（默认 `render_out.png`）、`EdtMcpPort`（`19911`）、`EdtMcpToken`（`mcp-demo-token`）、`EdtHubUrl`（`http://127.0.0.1:19251/mcp`）、`EdtHubToken`（`zah-demo-token`）、`EdtHubCmd`（`echo MCP-via-Z-AgentHub`）。
- `TComboBox`：`CmbPreset`（下拉选择）快捷示例：`echo remote-ok`（连通性冒烟）、`hostname`、生成演示图到 `render_out.png`（调用本目录 `make_demo_png.ps1`，模拟 GPU 节点出图）、`ver`；Unix 平台末项为 `uname -a`。
- `TMemo`：`MemoOutput` 作业输出区（只读、等宽字体），显示 stdout/stderr 与 `[done] state=… exit=… duration=…ms`；`LblJobState` 显示作业进行状态；`MemoMcp` 显示 MCP 网关 / Z-AgentHub 调用结果（压缩为工具名列表、ping 结果、exec 命令与 stdout，避免超出高度）。
- `TImage`：`ImgPreview` 产物预览区（等比缩放）；`LblArtifactInfo` 显示字节数与像素尺寸。
- `TTimer`：`TimerSmoke`（250 ms），轮询异步 `result`、刷新状态与 `--auto` 流程，不阻塞界面线程。定时器回调里调用 `Application.ProcessMessages` 时必须防止重入（`FAutoBusy` 守卫）。
- 线程模型：服务端 `TShellLFServer` 的回调在 LingoFuse 工作线程里跑，回调中只调用线程安全的 `TShellService.HandleRequest`；内嵌 MCP 网关 `TShellMCPHttpServer` 在自己的线程里把请求转给 `FLFClient`（`TShellLFClient` 内部按调用同步）；所有控件更新在 `TTimer`/按钮事件（主线程）里做。

## 3. 主题与配色语义

主题逻辑集中在 `lfstudio.theme.pas`：

- `TLFStudioPalette` 记录：`Bg`（窗体底色）、`Surface`（卡片面）、`SurfaceAlt`（卡片内输入区/输出区底）、`Header`、`Border`、`Text`（正文）、`Muted`（说明/次要文字）、`Accent`（主操作按钮）、`AccentSoft`、`Success`/`Warning`/`Danger`（状态文字语义色）、`InputBg`、`GridLine`、`StatusBg`/`StatusText`（底部状态栏）。
- `GLFPalette` 全局调色板；`SetLFTheme(ALight)` 只写颜色与字体，遍历 `.lfm` 中已存在的控件赋值，不创建控件。
- 本地声明 `RGB(r, g, b)` 辅助函数（LCL `TColor` 为 `$00BBGGRR`），不依赖 `Windows` 单元的 `RGB`，保证 Linux 可编译。
- 配色配方与 Z-Studio 2.10 一致：浅色为浅灰蓝底 + 白卡片 + 蓝强调（`Accent = RGB(15,108,189)`）；深色为深炭底 + 深灰卡片 + 亮蓝强调，正文与次要文字在深色下保持足够对比。
- 两种主题下，正文/标签文字与卡片、输入区的对比度均经实机截图核对；选择后再写入可执行文件同目录 `lf_remote_studio.ini` 的 `[ui] theme=light|dark`（命令行 `--theme=` 只作本次覆盖，不落盘）。
- 底部状态栏不是 `TStatusBar`，而是 `PnlStatus (TPanel)` + `LblStatus (TLabel)`，由 `SetStatus(Text, Kind)` 按语义色更新。这样深色主题下文字可显式控制颜色。

## 4. 点击路径（用途）

**本机一体化演示（一台电脑同时演两端）**

1. 启动 `lf_remote_studio.exe`。
2. ① 区确认「监听地址」`0.0.0.0:19898`、「应用名」`ZShell`、「接入密码」非空，点**「启动本机节点」**；状态变为已启动、底部状态栏显示服务就绪。
3. ② 区端点填 `127.0.0.1:19898`、应用名 `ZShell`、密码与 ① 区一致，点**「连接远程节点」**；可点「Ping 探测」看到 `zShell service "ZShell" pid=… sessions=… requests=…`。
4. ③ 区在「快捷示例」选「生成演示图 render_out.png · 模拟 GPU 节点出图」（选择后自动填入命令），点**「远程执行」**；输出区显示作业输出（含脚本回显 `render ok: render_out.png (960x540, N bytes)`）与 `state=done exit=0 duration=…ms`。
5. ④ 区「远程文件名」保持 `render_out.png`，点**「取回并预览」**；经 `get_file` 拉回本机后，右侧预览区显示 960×540 演示图，并标注字节数与像素尺寸。

**跨机真实场景（A 机连 B 机 GPU 节点）**

1. B 机运行 `lf_shell_server.exe --listen 0.0.0.0:19898 --advert <B机地址>:19898 --password <密码> --cwd <工作目录>`（或直接开 `lf_remote_studio.exe`，按①区启动本机节点）。
2. A 机打开 `lf_remote_studio.exe`，跳过 ① 区，直接在 ② 区端点填 `<B机地址>:19898` 与相同密码，点**「连接远程节点」**。
3. ③ 区把命令改成 B 机上的真实命令（例如调用 GPU 生图程序），点**「远程执行」**，等待 `[done]`。
4. ④ 区填 B 机产物文件名，点**「取回并预览」**查看图像；或在 A 机的智能体脚本里用 `TShellLFClient.GetFile` 直接拿字节。

**MCP API 与 Z-AgentHub 后台调用（⑤ 区，需先完成 ①② 区连接）**

1. ⑤ 区「MCP 监听端口」保持 `19911`、「MCP 访问令牌」保持 `mcp-demo-token`，点**「启动 MCP 网关」**；`LblMcpGatewayState` 变绿显示 `网关运行中 :19911 · token=True`。网关对外提供 `http://127.0.0.1:19911/mcp`，内部走当前已连接节点的 `FLFClient`。
2. 另起 Z-AgentHub（配置见 `integrations/z-agenthub/`），确认 ⑤ 区「Z-AgentHub MCP 端点」为 `http://127.0.0.1:19251/mcp`、「Hub Token」为 `zah-demo-token`。
3. 点**「列出 MCP 工具」**：右侧 `MemoMcp` 显示 `POST /mcp tools/list · zshell tools=6` 与六个 `mcp__zshell__zshell_*` 工具（日志压缩为 2 行显示）。
4. 「经 Hub 远程执行的命令」保持 `echo MCP-via-Z-AgentHub`，点**「经 Z-AgentHub 执行」**：`MemoMcp` 依次显示 `ping -> ok=true`、`$ echo ...`、`exec -> exit=0 ok=true`、`stdout: ...`；底部状态栏显示 `Z-AgentHub → zShell → GPU 节点链路成功：…`。
5. 结束时点**「停止」**关闭内嵌网关（断开连接、关闭窗口或切换主题前也会按序停止网关）。

**切换主题**：点右上角 `BtnTheme`，浅色「深色主题」、深色「浅色主题」，即时切换并记住选择。

## 5. 自动化参数与自检

- `--smoke`：不开窗口交互，循环驱动控件路径并断言，共 10 项：service start、client connect、ping、session_open、submit + 异步 result、put_file、get_file 字节一致、get_file 缺失文件报错、远程执行 PowerShell 出图脚本、产物预览解码成功。`--log=<路径>` 写逐项 PASS/FAIL 与 `RESULT pass=10 fail=0 ok=true` 汇总，进程退出码 0/1。
- `--auto --preset=N`：自动完成「启动本机节点 → 连接 → 选示例 N → 远程执行 → 取回预览」；随后自动启动 ⑤ 区 MCP 网关并轮询等待 Z-AgentHub `/api/health` 就绪（最长 `--hub-wait-ms` 毫秒），再调用 `mcp__zshell__zshell_ping` 与 `mcp__zshell__zshell_exec`。不带 `--shot` 时窗口保持打开供人工查看，带 `--shot=<png>` 时保存截图后自动退出。
- `--mcp-port=N`、`--mcp-token=T`：⑤ 区内嵌 MCP 网关监听端口与令牌（默认 `19911` / `mcp-demo-token`）。
- `--hub-url=URL`、`--hub-token=T`、`--hub-cmd=CMD`、`--hub-wait-ms=N`：Z-AgentHub MCP 端点、Hub Token、经 Hub 远程执行的命令、等待就绪时间（默认 `http://127.0.0.1:19251/mcp`、`zah-demo-token`、`echo MCP-via-Z-AgentHub`、`25000`）。
- `--shot=<png>`：纯客户区截图（`ClientRect` + `ClientToScreen` + `BitBlt`，先把窗口置顶 200 ms 再抓，抓完取消置顶），不含窗口边框、桌面或鼠标。
- `--theme=light|dark`：本次运行主题覆盖；`--session=<名>`：本次运行使用的应用名，避免与同机其他实验冲突。
- 诊断：环境变量 `ZSHELL_STUDIO_TRACE=1` 时向可执行文件同目录 `lf_remote_studio_trace.log` 追加启动、连接、轮询与错误日志。

## 6. 构建与工程要点

- 工程 `lf_remote_studio.lpi`（LCL 程序，`LCL` 包必需）；`demos/pmmake.pms` 自动发现 11 个 demo（同目录有 `.lfm` 即按 LCL 处理；本轮新增控制台 MCP 网关 `lf_shell_mcp`）。
- `build.ps1` 把 `lf_remote_studio` 归入 `$GuiDemos`：用 `lazbuild --build-all --bm=Release` 构建到 `demos\Binary\lf_remote_studio.exe`，再拷到输出目录，并拷 `scripts\make_demo_png.ps1`，保证「生成演示图」示例在输出目录可直接运行。
- `demos/lf_remote_studio/Z.Define.inc` 是垫片（`{$I ..\..\dep\zNetV2\source\Z.Define.inc}`），让 lazbuild 只传 `-Fi$(ProjOutDir)` 时也能找到 zNetV2 的 `Z.Define.inc`；`demos/pmmake.pms` 的 `unitpath` 同步加了 `..\dep\lingofuse` 与 zNetV2、zIPC 源码目录。
- `uses` 里 `SysUtils` 与 `Windows` 同时存在时，`DeleteFile`、`GetEnvironmentVariable` 会解析到 `Windows` 版本，需写成 `SysUtils.DeleteFile` / `SysUtils.GetEnvironmentVariable`；`TBitmap` 写成 `Graphics.TBitmap`。
- 截图入库位置：`docs/screenshots/lf_remote_studio_light.png`、`docs/screenshots/lf_remote_studio_dark.png`，均为 1240×1020 纯客户区实机截图（由 `--auto --preset=2 --shot=…` 在真实 Z-AgentHub 在线时自动生成，⑤ 区显示经 Hub 调用 ping 与 exec 的结果）。

## 7. 截图

浅色主题：

![lf_remote_studio 浅色主题](screenshots/lf_remote_studio_light.png)

深色主题：

![lf_remote_studio 深色主题](screenshots/lf_remote_studio_dark.png)