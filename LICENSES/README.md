# LICENSES — 第三方许可全文与索引

本目录保存 zGameWare 仓库中非作者原创部分所对应的许可全文或标准许可文本。
根目录 `LICENSE` 是项目整体的 GPL-3.0-or-later 许可；本目录不改变任何上游许可。
逐文件归属、派生关系和兼容性说明见根目录 [`THIRD_PARTY_NOTICES.md`](../THIRD_PARTY_NOTICES.md)。

| 文件 | 对应组件 / 用途 |
| --- | --- |
| `LGPL-2.1.txt` | FFmpeg HEVC 表与参考实现派生部分（`src/GW.h265.*`，LGPL-2.1-or-later） |
| `LGPL-3.0.txt` | MD5 x64 汇编（`dep/Z.MD5*.obj`，MPL-2.0 或 LGPL-3.0-or-later 双许可，本仓库按 LGPL-3.0-or-later 使用） |
| `Apache-2.0.txt` | mbed TLS Blowfish 移植（`dep/Z.Cipher.imp_TBlowfish.inc`，Apache-2.0） |
| `BSD-3-Clause-libwebp.txt` | libwebp 参考实现派生部分（`src/GW.MemoryRaster.WEBP.*`，BSD-3-Clause） |
| `BSD-3-Clause-CharLS.txt` | JPEG-LS 算术编码缓存逻辑参考（CharLS，BSD-3-Clause） |
| `BSD-3-Clause-libopus.txt` | libopus 1.5.2 CELT 移植与数据表（`src/GW.Opus.*`，BSD-3-Clause） |
| `MIT.txt` | pascal_jls（`src/GW.JLS.*`，MIT）与 JsonDataObjects（`dep/Z.Delphi.JsonDataObjects.pas`，MIT） |
| `MIT-Z-audio-family.txt` | 作者音乐家族组件 Z-MP3 / Z-AAC / Z-Flac / MiniAudioPortPascal 的 MIT 许可（Copyright (c) 2026 老张） |
| `IJG.txt` | Independent JPEG Group JPEG 代码（`src/GW.MemoryRaster.JPEG.*`，IJG License） |
| `AGG-2.4.txt` | Anti-Grain Geometry 2.4 / AggPasMod（`src/GW.Agg.*`，AGG 2.4 Public License） |
| `miniaudio-upstream.txt` | miniaudio 0.11.26 上游 Unlicense / MIT-0 双许可说明 |

> **BASS 说明**：`src/bass32.dll`、`src/bass64.dll`、`src/libbass.a`、`src/libbass.so`、
> `src/libbass.dylib` 是 un4seen developments 的专有库二进制，**不在 GPL 范围内，也没有随仓库
> 分发许可文本**；其使用受 un4seen 的 BASS 许可约束（见 <https://www.un4seen.com/> 与
> `THIRD_PARTY_NOTICES.md` §1.12）。如果不想受该专有许可约束，可删除这些二进制并改用
> 纯 Pascal 的 `GW.MiniAudio.*` 后端。

如果未来新增或替换依赖，请同步更新本目录和 `THIRD_PARTY_NOTICES.md`。