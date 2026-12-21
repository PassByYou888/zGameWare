# zGameWare 许可协议统一说明

> 适用项目：`zGameWare`（GitHub：`PassByYou888/zGameWare`）
> 规范版本：Z 系 GitHub 开源项目《许可协议统一规范》v1.0（2026-12-21）
> 整理基线：`main` 分支提交 `29166dd`（整理前 HEAD）；本文件只汇总许可事实，不替代根 `LICENSE` 与第三方许可原文，也不构成法律意见。

## 1. 结论速览

- 项目定位：Object Pascal 游戏引擎与多媒体技术栈（渲染、Chart、CVTool、音视频编解码、Nav、RULE）
- 根许可：**GPL-3.0-or-later**
- SPDX 标识：`GPL-3.0-or-later`
- 版权归属：Copyright (C) 2026 老张（PassByYou888）；第三方与 BASS 版权归各权利人
- 根许可全文：`LICENSE`（带项目归属头的完整 GPLv3 全文）
- 第三方材料登记：`THIRD_PARTY_NOTICES.md` 逐项清单 + `LICENSES/` 许可全文
- 许可结构：GPL-3.0-or-later 主许可 + 多个第三方/同作者组件原许可 + 可选专有 BASS 二进制（不在 GPL 范围）
- 商业分发关注度：**高**。GPL 项目中混有专有 BASS 二进制、旧 AES/Int128 来源未清、FFmpeg/Fev 派生、字体与加密残余，以及 H.264/H.265/AAC/MP3 专利体系。

## 2. 原创部分与许可范围

本仓库把母体 Z 系中游戏/图形/多媒体能力提取并统一改名为 `GW.*`；`src/` 既有作者原创的渲染引擎、UI、Chart、CVTool、Nav、RULE 与音频集成层，也有同作者已单独开源的音视频组件与多个第三方组件，`src/` 不是全部作者原创；`dep/` 为 Z 底座闭包。

## 3. 第三方组件与派生来源

- 同作者已开源组件的再集成：Z-H264、Z-H265、Z-Opus、Z-MP3、Z-AAC、Z-Flac、MiniAudioPortPascal，以及 Z-H265 派生的 HEVC 解码子集（`GW.h265.*`，LGPL-2.1-or-later）。
- 第三方图形/图像：AGG / AggPasMod（AGG 2.4 Public License）、pascal_jls（MIT）、CharLS 参考（BSD-3-Clause）、IJG JPEG（IJG License）、libwebp 派生（BSD-3-Clause，Google）、FFmpeg HEVC 派生部分（LGPL-2.1-or-later）、Fev H.264（GPLv3-or-later）。
- 基础组件：JsonDataObjects（MIT）、mbed TLS Blowfish（Apache-2.0）、MD5 汇编（MPL-2.0 或 LGPL-3.0-or-later）、libopus 1.5.2 移植（BSD-3-Clause）、MiniAudio 0.11.26（Unlicense / MIT-0）、Serpent 参考实现（上游未附明确许可）。
- `src/bass32.dll`、`src/bass64.dll`、`src/libbass.a`、`src/libbass.so`、`src/libbass.dylib`：un4seen developments 专有 BASS 音频库二进制，不属于 GPL 许可范围，仅作为可选运行时依赖随源码树提供（详见 notices §1.12）。
- 完整逐项文件范围、上游版权与修改声明见 `THIRD_PARTY_NOTICES.md` 与 `LICENSES/`。

## 4. 非代码资产、预编译产物与外部依赖

- 445 台演示的截图与示例素材；`src/` 内随附 BASS 专有二进制与若干 `.obj`/`.a`/`.dll`/`.so`/`.dylib` 预编译产物。
- FFmpeg 源码与共享库不在本仓库；`GW.h265.*` 只是 FFmpeg HEVC 派生实现。

## 5. 专利、标准与名称

- H.264/AVC、H.265/HEVC、AAC、MP3 等标准涉及独立专利许可体系；GPL 只涉及版权，不授予专利许可。
- 商业分发编解码器、BASS 或硬件产品前必须自行做专利与商业授权评估。

## 6. 分发义务与使用前自评

- 分发源码或二进制前：保留 `LICENSE`、版权声明与源文件头归属；随分发附带仓库现有 `THIRD_PARTY_NOTICES.md` 与 `LICENSES/` 中的第三方声明与全文。如项目为 GPL 许可，须按 GPLv3 提供对应源码并沿用同一许可。
- 修改第三方文件时：保留原版权头与许可声明，并注明修改内容与日期。
- 商业分发、闭源集成、应用商店或硬件内置前：逐项核对第 3、4、5 节的第三方条款与专利状态；GPL 项目不得把衍生作品改为闭源专有许可。
- 不接受任一残余风险时：先替换相关组件或取得授权，否则不要使用或分发。

## 7. 残余风险与待办

- `dep/Z.AES.pas` 与 `dep/Z.Int128.pas` 仍带 EldoS / eStreamSoftware 旧来源注释且未留档明确许可，尚未替换为 Z-H265 洁净实现。
- BASS 二进制为专有软件，不在 GPL 范围；闭源分发或商业发布前须单独取得 un4seen 授权，或移除 BASS 相关单元/二进制。
- `Z.Cipher.imp_TSerpent.inc`、内置位图字体等残余边界见 notices §2；历史密码与压缩实现未逐一审计。
- 只在 Windows x64 做编译验证；未逐台运行 demo，未验证 Linux/macOS。

## 8. 维护规则

- 根 `LICENSE` 是根许可的唯一权威文本；本文件只做汇总，冲突时以根许可与第三方原文为准。
- 新增或升级第三方代码、资源、预编译产物时，同步更新 `THIRD_PARTY_NOTICES.md`、`LICENSES/`、源文件头与本文件。
- 第三方许可不得被根许可覆盖或重写；不得删除上游版权头与许可文本。
- 修改本文件须更新整理日期与基线提交。

## 9. 声明

本文件不构成法律意见，不提供专利 FTO 分析，也不构成权利无瑕疵担保。采用前请按自身使用场景核对全部许可原文；有商业或合规疑问时咨询专业律师。
