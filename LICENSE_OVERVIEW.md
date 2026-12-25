# zShell 许可协议统一说明

> 适用项目：`zShell`（GitHub：`PassByYou888/zShell`）
> 规范版本：Z 系 GitHub 开源项目《许可协议统一规范》v1.0（2026-12-21）
> 整理基线：`main` 分支提交 `0b0c1c1`（整理前 HEAD），2026-12-26 增补 LingoFuse 传输层后复核；本文件只汇总许可事实，不替代根 `LICENSE` 与第三方许可原文，也不构成法律意见。

## 1. 结论速览

- 项目定位：Object Pascal 远程命令执行与会话/作业管理服务（基于 zNetV2 + zIPC + LingoFuse）
- 根许可：**MIT**
- SPDX 标识：`MIT`
- 版权归属：Copyright (c) 2026 老张（PassByYou888）；第三方组件与原 DLL 版权归各权利人
- 根许可全文：`LICENSE`（MIT）
- 第三方材料登记：`THIRD_PARTY_NOTICES.md` 逐项清单 + `LICENSES/`（仅 MIT 文本，第三方二进制全文未备）
- 许可结构：MIT 主许可 + 随仓 zNetV2 / zIPC / LingoFuse / 第三方原生 DLL 各自许可
- 商业分发关注度：**中**。MIT 主许可，原创部分可审计；随仓第三方原生 DLL 的上游许可全文未逐一放入 `LICENSES/`，部分需事后补齐。

## 2. 原创部分与许可范围

`source/Z.Shell.*.pas`（7 个单元，新增 `Z.Shell.LingoFuse.pas`）、`demos/` 10 个示例（新增 `lf_shell_server`、`lf_shell_client`、`lf_remote_studio`）、`build.ps1`、`docs/`、`README*.md`、`llms.txt` 等由作者原创，按 MIT 发布。

## 3. 第三方组件与派生来源

- `dep/zNetV2`：MIT，上游许可原文在 `dep/zNetV2/LICENSE`，副本 `LICENSES/MIT-zNetV2.txt`；对其中一处运行时生命周期补丁与 `Z.Define.inc` 替换见 `docs/dependency-patch-znetv2.md`。
- `dep/zIPC`：MIT，上游许可原文在 `dep/zIPC/LICENSE`，副本 `LICENSES/MIT-zIPC.txt`。
- `dep/lingofuse`：LingoFuse（TCP 网格与跨语言调用）的随仓副本，MIT，版权 2026 老张，许可原文副本 `LICENSES/MIT-LingoFuse.txt`；仅把 3 个 Pascal 单元的 `{$I}` 包含路径改指向 `..\zNetV2\source\Z.Define.inc`，属于修改声明范围，详见 `THIRD_PARTY_NOTICES.md`。
- `dep/zNetV2/binary` 中的第三方原生二进制：常见许可类型在 notices 中标注，但完整上游许可原文未逐一放入 `LICENSES/`，只保留上游 zNetV2 随附说明；商业分发前需补证或移除未使用 DLL。
- zNetV2 与 zIPC 的 MIT 许可文本与上游一致，但未宣称对其全部历史文件完成独立审计。

## 4. 非代码资产、预编译产物与外部依赖

- 10 个示例（`demos/`）与构建脚本、`docs/screenshots/` 两张实机截图、`demos/lf_remote_studio/scripts/make_demo_png.ps1` 矢量绘图脚本；无 AI 生成图、模型、字体或大型素材。
- `dep/zNetV2/binary` 中的原生 DLL 随仓；`LICENSES/` 包含 MIT-zIPC、MIT-zNetV2、MIT-LingoFuse、MIT-zShell。

## 5. 专利、标准与名称

- 无额外专利声明；远程执行、鉴权与传输安全风险属于使用安全范畴，与许可无关但需重点关注。

## 6. 分发义务与使用前自评

- 分发源码或二进制前：保留 `LICENSE`、版权声明与源文件头归属；保留仓库现有 `THIRD_PARTY_NOTICES.md` 与 `LICENSES/`，并补齐尚未覆盖的第三方二进制许可全文。如项目为 GPL 许可，须按 GPLv3 提供对应源码并沿用同一许可。
- 修改第三方文件时：保留原版权头与许可声明，并注明修改内容与日期。
- 商业分发、闭源集成、应用商店或硬件内置前：逐项核对第 3、4、5 节的第三方条款与专利状态；GPL 项目不得把衍生作品改为闭源专有许可。
- 不接受任一残余风险时：先替换相关组件或取得授权，否则不要使用或分发。

## 7. 残余风险与待办

- 随仓第三方原生 DLL 的上游许可全文未逐一备齐（notices 明确残余边界）。
- zNetV2 仅做过一处运行时生命周期补丁；升级依赖副本时必须复核该补丁是否仍需要。
- Linux/macOS/BSD 与 Delphi 未实测；ZNetV2 传输本身不加密，token 鉴权不能防窃听，远程执行无沙箱。

## 8. 维护规则

- 根 `LICENSE` 是根许可的唯一权威文本；本文件只做汇总，冲突时以根许可与第三方原文为准。
- 新增或升级第三方代码、资源、预编译产物时，同步更新 `THIRD_PARTY_NOTICES.md`、`LICENSES/`、源文件头与本文件。
- 第三方许可不得被根许可覆盖或重写；不得删除上游版权头与许可文本。
- 修改本文件须更新整理日期与基线提交。

## 9. 声明

本文件不构成法律意见，不提供专利 FTO 分析，也不构成权利无瑕疵担保。采用前请按自身使用场景核对全部许可原文；有商业或合规疑问时咨询专业律师。
