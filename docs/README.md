# zShell 文档索引

- `architecture.md`：核心设计，会话模型、作业状态机、线程模型、内置命令与平台启动方式。
- `protocol.md`：请求/响应字段、操作列表、DFE 编解码与 zIPC / ZNetV2 两种传输的映射。
- `security.md`：远程代理的信任模型、token 鉴权边界、网络与权限风险。
- `dependency-patch-znetv2.md`：ZNetV2 依赖副本中 FPC 接口生命周期补丁的根因、改动与复核要求，以及 `Z.Define.inc` 替换说明。
- `verification.md`：本轮实测环境、命令、结果记录与未覆盖平台清单。

其它入口：根目录 `README.md` / `README_en.md`、示例说明 `demos/README.md`、第三方归属 `THIRD_PARTY_NOTICES.md`、许可全文 `LICENSES/README.md`、模型速览 `llms.txt`。