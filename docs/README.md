# zShell 文档索引

- `architecture.md`：核心设计，会话模型、作业状态机、线程模型、内置命令与平台启动方式。
- `protocol.md`：请求/响应字段、操作列表、DFE 编解码与 zIPC / ZNetV2 / LingoFuse 三种传输的映射。
- `lingofuse-transport.md`：LingoFuse TCP 网格远程执行与双向文件收发的架构、Mermaid 流程图/时序图、12 个 API 与反向文件应用映射、CLI 与 GUI 示例、部署、安全边界与排障。
- `mcp-api.md`：原生 MCP 网关（Streamable HTTP 与 stdio）、鉴权与错误码、六个 MCP 工具参数与返回、Z-AgentHub 后台配置与启动顺序、`lf_remote_studio` ⑤ 区点击路径、26 项端到端测试与安全边界。
- `UI_DESIGN.md`：`lf_remote_studio` 界面设计说明，五区布局与控件清单、字号体系、浅/深主题配色语义、点击路径、MCP/Z-AgentHub 演示参数与构建要点。
- `security.md`：远程代理的信任模型、token / 接入密码鉴权边界、网络与权限风险。
- `dependency-patch-znetv2.md`：ZNetV2 依赖副本中 FPC 接口生命周期补丁的根因、改动与复核要求，以及 `Z.Define.inc` 替换说明。
- `self-contained-build.md`：仓库自包含说明与洁净克隆实测：随仓依赖清单、三条搜索路径来源、`build.ps1` 越界守卫、`scripts/verify-selfcontained.ps1` 自检输出、克隆即编译的一键步骤与依赖升级做法。
- `verification.md`：实测环境、命令、结果记录（含 LingoFuse 传输、MCP + Z-AgentHub 端到端、GUI 演示、自包含洁净克隆复验与跨平台测试摘要）与未覆盖平台清单。
- `cross-platform-testing.md`：2026-12-26 跨平台测试报告：Windows / Linux x86_64 / Linux ARM64（QEMU 仿真）/ macOS x86_64 与 arm64 / FreeBSD x64 的分级结论、工具链、SHA-256 对照、跨平台修复与占位符复现命令。
- `diagrams/`：`architecture.png`（远程执行架构）、`repo-structure.png`（仓库自包含结构）、`remote-flow.png`（远程执行流程）、`cross-platform-matrix.png`（跨平台测试矩阵与证据条）、`lf-file-exchange.png`（两端双向文件通道与四条路径）、`mcp-agenthub.png`（MCP 网关与 Z-AgentHub 后台调度架构），均由 `scripts/make_docs_diagrams.ps1` 矢量绘制。
- `screenshots/`：`lf_remote_studio` 浅色/深色实机截图（1240×1020，含 ⑤ MCP·Z-AgentHub 区）。

其它入口：根目录 `README.md` / `README_en.md`、示例说明 `demos/README.md` / `demos/README_en.md`、Z-AgentHub 集成示例 `integrations/z-agenthub/README.md`、第三方归属 `THIRD_PARTY_NOTICES.md`、许可全文 `LICENSES/README.md`、自包含核验脚本 `scripts/verify-selfcontained.ps1`、模型速览 `llms.txt`。