# THIRD_PARTY_NOTICES — 第三方来源、版权与许可说明

本文档记录 `zGameWare` 仓库（GitHub: `PassByYou888/zGameWare`）中不属于作者
（老张 / PassByYou888）完全原创的代码、表格、算法移植、二进制与资源，以及它们各自的版权和许可。
**本文档与 `LICENSES/` 一起构成仓库的第三方许可合规材料；不是法律意见。**

## 0. 总体结论

- 本仓库以 **GPL-3.0-or-later** 分发；根目录 [`LICENSE`](LICENSE) 为带项目归属头的完整 GPLv3 全文。
- 下列第三方组件中，能够核实的许可（LGPL-2.1-or-later、LGPL-3.0-or-later、MIT、BSD-3-Clause、
  Apache-2.0、IJG、AGG 2.4 Public License、Unlicense/MIT-0）均与 GPL-3.0-or-later 兼容；
  许可全文已放在 [`LICENSES/`](LICENSES/)。
- `src/` 是引擎命名空间 `GW.*`（由母体 Z 系单元经 PascalUnitRewriteTool 统一改名而来），
  其中既有作者原创的渲染引擎、UI、图表、CV 工具、寻路、规则引擎与音频集成层，也有同作者此前
  已单独开源的编解码组件（Z-H264、Z-H265、Z-Opus、Z-MP3、Z-AAC、Z-Flac、MiniAudioPortPascal）
  以及多个第三方组件（AGG、pascal_jls、CharLS 参考、IjG、libwebp 派生、FFmpeg HEVC 派生、Fev H.264）。
  **`src/` 不是全部作者原创。**
- `dep/` 是编译与演示本库所必需的 **Z 底座闭包**（保留 `Z.*` 原名，不改名为 `GW.*`）：Z.Core、
  Z.ZDB2、Z.Cipher、Z.MD5、Z.Delphi.JsonDataObjects、Z.AES、Z.Int128 等 47 个单元 + 48 个 include
  + 2 个 `.obj`。
- **本仓库不包含 FFmpeg 源码或共享库**；`src/` 中与 FFmpeg 相关的只有由 Z-H265 项目派生的
  HEVC 解码子集（`GW.h265.*`，LGPL-2.1-or-later）。
- **`src/bass32.dll`、`src/bass64.dll`、`src/libbass.a`、`src/libbass.so`、`src/libbass.dylib`
  是 un4seen developments 的专有 BASS 音频库二进制，不属于 GPL 许可范围**，仅作为可选运行时
  依赖随源码树提供；详见 §1.12。
- 在合规整改中，`dep/Z.AES.pas` 与 `dep/Z.Int128.pas` 已采用 Z-H265 合规整改后的洁净实现
  （FIPS-197 AES 与 128 位整数，明确声明不使用第三方 AES / Int128 代码），不再包含来源未留档的
  第三方实现。`dep/` 中 `Z.Cipher.imp_TSerpent.inc`、内置位图字体资源等残余边界见 §2。
- H.264/AVC、H.265/HEVC、AAC、MP3 等标准涉及独立的专利许可体系，**GPL 只涉及版权，不授予专利许可**；
  商业分发编解码器前需自行做专利许可评估（详见 README 的风险自评清单与“专利”说明）。

## 1. 逐项归属与许可

### 1.1 zGameWare 本体（`src/GW.DrawEngine.*`、`src/GW.MemoryRaster.CVTOOL.*`、`src/GW.Nav.*`、`src/GW.RULE.*`、`src/GW.Sound.*`、`demos/`、`docs/`、`source-data/`、根文档）

- **文件**: `src/GW.DrawEngine.*` 75 个单元/包含文件（渲染引擎核心、FMX/VCL/LCL/OpenGL 接口、
  Chart 图表引擎、ScriptChart 图表脚本、UI 体系 Anim/App/Combo/Core/Image/List/Popup/Text/Theme/Types/Widgets/Window、
  H264/H265 画面显示、节点/3D/粒子/坐标等）；`src/GW.MemoryRaster.CVTOOL.*` 60 余个计算机视觉单元
  （滤波、边缘、形态学、连通域、几何、角点、匹配、Sift/Surf/Orb/Brisk/Fast、Hough、轮廓、
  模板匹配、光流、相机模型、单应、二维码/条码、KMeans、GrabCut、二维码等）；
  `src/GW.Nav.*` 7 个单元（A* 寻路、流场、队形、编队行进、集群场景）；`src/GW.RULE.*` 18 个单元
  （游戏规则引擎：World、Battle、Bio、BioAction、BioDM、CampRelation、Core、DrawEngine、Props 系列、
  Spell 系列、TileTerrain 等）；`src/GW.Sound.*` 5 个单元（音频门面、MiniAudio/BASS 后端与 FMX 音频）；
  `src/GW.ZDB2.Raster.pas`（光栅库与 ZDB2 的桥接）；`demos/` 445 台演示工程（Delphi 203 + Lazarus 242）；
  `source-data/`；`docs/`；根文档。
- **版权**: Copyright (C) 2026 老张 (PassByYou888)。
- **许可**: GPL-3.0-or-later（与根许可相同）。
- **说明**: 上述渲染引擎、UI、图表、CV、寻路、规则引擎为作者编写的纯 Pascal 代码，面向 Delphi 与
  Free Pascal/Lazarus 双编译器，运行在 Windows x64（FMX / VCL / LCL-GL 接口）。`GW.DrawEngine.*`
  的 OpenGL 后端通过 `OpenGLContext` 包（Lazarus）或 FMX 原生上下文（Delphi）获取 GL 上下文，
  不内嵌 GL 库本体。

### 1.2 H.264 / AVC 编解码器（`src/GW.h264.*`）

- **文件**: `src/GW.h264.*.pas` 34 个单元 + `GW.h264.Platform.inc`（编码器、解码器、宏块、
  运动估计/补偿、帧内预测、环路滤波、变换量化、码流读写、Y4M 等），以及同目录的 Win64 COFF `.obj`、
  `.s`/`.asm` 汇编源码（`h264_simd_x64.obj/.s`、`pixel_4x4_x64.obj/.s`、`pixel_x64.asm/.obj`、
  `frame_x64.asm/.obj`、`intra_pred_x64.asm/.obj`、`motion_comp_x64.asm/.obj`、`x64inc.asm`）。
- **来源**: `Z-H264` 项目（<https://github.com/PassByYou888/Z-H264>），GPL-3.0-or-later；
  其历史来源包含 David Pethes（Fev）的 H.264 代码（GPLv3-or-later）及作者老张的 Z 框架适配。
- **许可**: GPL-3.0-or-later，与根许可相同。
- **说明**: 保留原项目版权与许可；未在本仓库中重新声明为 MIT 或其他宽松许可。

### 1.3 H.265 / HEVC 编解码子集（`src/GW.h265.*`）

- **文件**: `src/GW.h265.*.pas` 16 个单元（`BitStream`、`CABAC`、`Deblock`、`Decoder`、`Encoder`、
  `Image_LIB`、`InterPred`、`IntraPred`、`Params`、`Reader`、`Residual`、`Simd`、`Tables`、`Transform`、
  `Types`、`Writer`）+ `GW.h265.CabacDec.Data.inc`、`GW.h265.Tables.Data.inc`、`GW.h265.Tables.Idct.inc`，
  以及 Win64 COFF `.obj` 与 `.s` 汇编（`h265_deblock_x64`、`h265_simd_x64`、`h265_xform_avx2`）。
- **上游版权**: FFmpeg `libavcodec/hevc_cabac.c` 等文件头声明
  `Copyright (c) 2012-2013 Guillaume Martres`、`Copyright (c) 2012-2013 Gildas Cocherel`，
  FFmpeg 项目及其贡献者保留其他版权。
- **上游许可**: FFmpeg 主体为 LGPL-2.1-or-later；另经 `Z-H265` 项目
  （<https://github.com/PassByYou888/Z-H265>，GPL-3.0-or-later）整理发布。
- **许可全文**: [`LICENSES/LGPL-2.1.txt`](LICENSES/LGPL-2.1.txt)。
- **修改声明**: Z-H265 在 2026 年对上述部分进行了 Pascal 化、HEVC 8-bit 4:2:0 intra-IRAP 子集裁剪、
  接口与命名重写及 Z 框架适配；原 FFmpeg 版权与 LGPL-2.1-or-later 提示保留在文件头。
  修改后的文件仍受 LGPL-2.1-or-later 与 GPL-3.0-or-later 约束。

### 1.4 libopus 1.5.2 移植（`src/GW.Opus.*`）

- **文件**: `src/GW.Opus.Bands.pas`、`CeltDecoder.pas`、`CeltEncoder.pas`、`Cwrs.pas`、`EntCode.pas`、
  `FFT.pas`、`Mdct.pas`、`QuantBands.pas`、`Rate.pas`、`Tables.pas`、`Types.pas`、`VQ.pas` 及数据表
  `GW.Opus.BandData.inc`、`BandsData.inc`、`CwrsData.inc`、`ModeData.inc`、`QuantData.inc`、`RateData.inc`
  （共 18 个文件，文件头已标注 libopus 来源）；`GW.Opus.pas`、`GW.Opus.Ogg.pas`（封装与 Ogg 容器）为作者原创。
- **上游版权**: Copyright 2001-2023 Xiph.Org, Skype Limited, Octasic, Jean-Marc Valin,
  Timothy B. Terriberry, CSIRO, Gregory Maxwell, Mark Borgerding, Erik de Castro Lopo, Mozilla, Amazon。
- **上游许可**: BSD-3-Clause（libopus 1.5.2），全文 [`LICENSES/BSD-3-Clause-libopus.txt`](LICENSES/BSD-3-Clause-libopus.txt)。
- **说明**: 不得以 Internet Society、IETF、IETF Trust 或具体贡献者名义为衍生品背书。Opus 专利说明见 <https://opus-codec.org/license/>。

### 1.5 Z-MP3（`src/GW.MP3.*`）

- **文件**: `src/GW.MP3.*.pas` 9 个单元、`GW.MP3.Filterbank.Tables.inc`、`GW.MP3.Tables.inc`、
  `GW.MP3.Simd.Obj.inc`，及同目录 `mp3_sse2_win64.obj`、`mp3_sse2_win64.s`、`mp3_sse2_x64.s.in`、
  `build_obj.ps1`、`build_obj.sh`。
- **版权/来源**: 老张（PassByYou888）纯 Pascal 实现（单独发布于 Z-MP3，MIT）；解码器算法遵循
  CC0 的 miniaudio / minimp3 血统，常量表取自其公开参考表；不含 miniaudio / minimp3 的 C 源码或外部库。
- **许可**: MIT（原项目）；在本仓库中作为 GPL-3.0-or-later 组合作品的一部分分发，
  原 MIT 条款保留，见 [`LICENSES/MIT-Z-audio-family.txt`](LICENSES/MIT-Z-audio-family.txt)。

### 1.6 Z-AAC（`src/GW.AAC.*`）

- **文件**: `src/GW.AAC.*.pas` 9 个单元、`GW.AAC.Tables.inc`。
- **版权/来源**: 老张（PassByYou888）纯 Pascal AAC-LC 编解码实现（单独发布于 Z-AAC，MIT）。
  个别注释引用参考实现语义，代码为独立编写，不含 FAAD2、fdk-aac、FFmpeg 源码。
- **许可**: MIT（原项目）；在本仓库中作为 GPL-3.0-or-later 组合作品的一部分分发，
  原 MIT 条款保留，见 [`LICENSES/MIT-Z-audio-family.txt`](LICENSES/MIT-Z-audio-family.txt)。

### 1.7 Z-Flac（`src/GW.FLAC.*`）

- **文件**: `src/GW.FLAC.*.pas` 8 个单元。
- **版权/来源**: 老张（PassByYou888）纯 Pascal FLAC 实现（单独发布于 Z-Flac，MIT），
  实现 RFC 9639 公开规范，不含 libFLAC、Xiph.Org 参考实现或 FFmpeg 源码。
- **许可**: MIT（原项目）；在本仓库中作为 GPL-3.0-or-later 组合作品的一部分分发，
  原 MIT 条款保留，见 [`LICENSES/MIT-Z-audio-family.txt`](LICENSES/MIT-Z-audio-family.txt)。

### 1.8 MiniAudio Pascal 移植（`src/GW.MiniAudio.*`）

- **文件**: `src/GW.MiniAudio.*.pas` 35 个单元（`Types`、`Device`、`DeviceIntf`、`Mp3`、`AAC`、`Flac`、
  `Opus`、`Pcm`、`PcmSource`、`RingBuffer`、`Resampler`、`Convert`、`ChannelConverter`、`Engine`、
  `NodeGraph`、`DataSource`、`Decoder`、`Encoder`、`Filters`、`Gain`、`Generation`、`Jobs`、
  `PagedBuffer`、`ResourceManager`、`Spatializer`、`Utils`、`Vfs`、`Wav`、`Backend.*`（AAudio/ALSA/
  CoreAudio/Null/WASAPI/WinMM）等）与 `GW.MiniAudio.Mp3.Tables.inc`。
- **来源**: 对 [mackron/miniaudio](https://github.com/mackron/miniaudio) 0.11.26 的纯 Pascal 重写/移植
  （原移植由作者完成，单独发布于 MiniAudioPortPascal，MIT）。
- **上游许可**: miniaudio 上游采用 Unlicense（公有领域）与 MIT-0 双许可；参见
  [`LICENSES/miniaudio-upstream.txt`](LICENSES/miniaudio-upstream.txt)。
- **说明**: 编解码桥接单元调用本仓库 `src/GW.MP3 / GW.AAC / GW.FLAC / GW.Opus` 单元；
  `GW.Sound.MiniAudio.pas` 是它在 `GW.Sound` 门面下的后端。

### 1.9 AGG / AggPasMod 与光栅库闭包（`src/GW.Agg.*`、`src/GW.MemoryRaster.*`、`src/GW.JLS.*`）

- **AGG / AggPasMod**: `src/GW.Agg.*`（134 个 `.pas` + 24 个 `.inc`）。Copyright (C) 2002-2005
  Maxim Shemanarev；Pascal port Copyright (c) 2005-2006 Milan Marusinec；AggPasMod fork
  Copyright (c) 2012-2017 Christian-W. Budde。Anti-Grain Geometry 2.4 Public License，
  全文 [`LICENSES/AGG-2.4.txt`](LICENSES/AGG-2.4.txt)。原版权头保留。
- **pascal_jls**: `src/GW.JLS.*`（10 个单元）与 `src/GW.MemoryRaster.pas` 的 JPEG-LS 兼容路径。
  Copyright (c) 2018 zekiguven（<https://github.com/zekiguven/pascal_jls>），MIT，见 [`LICENSES/MIT.txt`](LICENSES/MIT.txt)。
- **CharLS 参考**: `src/GW.JLS.BitIO.pas` 等中的 JPEG-LS 缓存算术逻辑参照 CharLS
  （<https://github.com/team-charls/charls>，BSD-3-Clause，Copyright (c) 2007, Jan de Vaan and Victor Derks），
  全文 [`LICENSES/BSD-3-Clause-CharLS.txt`](LICENSES/BSD-3-Clause-CharLS.txt)。
- **Independent JPEG Group (IJG)**: `src/GW.MemoryRaster.JPEG.*.pas`（`BitStream`、`Coder`、
  `ColorTransforms`、`DICT`、`Huffman`、`Image_LIB`、`Lossless`、`MapIterator`、`Marker`、`Type_LIB`、`JPEG`）。
  Copyright (C) 1991-1998, Thomas G. Lane；Pascal 翻译/整理含 Nils Haeck（SIMDesign）记录。
  IJG License，全文 [`LICENSES/IJG.txt`](LICENSES/IJG.txt)。
- **libwebp 参考实现派生**: `src/GW.MemoryRaster.WEBP.pas` 及 `GW.MemoryRaster.WEBP.*.inc`。
  Copyright (c) 2010, Google Inc. All rights reserved. BSD-3-Clause，全文
  [`LICENSES/BSD-3-Clause-libwebp.txt`](LICENSES/BSD-3-Clause-libwebp.txt)。不得使用 Google 名称背书。
- **PNG/Morphology 及其它 `GW.MemoryRaster.*` 单元**: 作者编写的纯 Pascal 光栅库
  （PNG 编解码、形态学分割、字体渲染、运动估计、文档文本检测等），除上述派生部分外为作者原创，
  按 GPL-3.0-or-later 分发。
- **内置位图字体资源**: `src/MemoryRaster_DefaultFont.RES`、`src/MemoryRaster_LargeFont.RES`、
  `src/GW.MemoryRaster.Font.inc`、`src/GW.MemoryRaster.Font.Data.inc`。来源边界见 §2.1。

### 1.10 Z 底座闭包（`dep/Z.*`，保留原名）

- **文件**: 47 个 `.pas` + 48 个 `.inc` + 2 个 `.obj`（`Z.MD5_32.obj`、`Z.MD5_64.obj`）。
- **作者原创单元**: `Z.Core`（含 20 个 `Z.Core.*.inc`）、`Z.PascalStrings`、`Z.UPascalStrings`、
  `Z.UnicodeMixedLib`、`Z.Status`、`Z.Json`、`Z.ZDB2`、`Z.ZDB.*`、`Z.MemoryStream`、`Z.MediaCenter`、
  `Z.Geometry2D/3D/Low/Rotation`、`Z.Cadencer`、`Z.Expression`、`Z.Parsing`、`Z.OpCode`、`Z.Number`、
  `Z.Compress`、`Z.LZ4_Pas`、`Z.Snappy_Pas`、`Z.UReplace`、`Z.IOThread`、`Z.Notify`、`Z.ListEngine`、
  `Z.HashList.Templet`、`Z.TextDataEngine`、`Z.Instance.Tool`、`Z.DFE`、`Z.FragmentBuffer`、
  `Z.MovementEngine`、`Z.BulletMovementEngine`、`Z.Line2D.Templet`、`Z.FPC.GenericList`、
  `Z.Status.Exception_Helper`、`Z.AES`、`Z.Int128` 等 —— 老张（PassByYou888）编写，GPL-3.0-or-later。
- **JsonDataObjects**: `dep/Z.Delphi.JsonDataObjects.pas`。Copyright (c) 2015-2016 Andreas Hausladen，
  MIT，见 [`LICENSES/MIT.txt`](LICENSES/MIT.txt)。
- **mbed TLS Blowfish**: `dep/Z.Cipher.imp_TBlowfish.inc`。F 函数逐字移植自 mbed TLS（ARM Limited），
  Apache-2.0，全文 [`LICENSES/Apache-2.0.txt`](LICENSES/Apache-2.0.txt)；文件头已保留归属与许可提示。
- **FastMD5 / MD5_Transform-x64**: `dep/Z.MD5.pas`、`dep/Z.MD5_32.obj`、`dep/Z.MD5_64.obj`。
  32 位算法 Peter Sawatzki；64 位与 Rtlabs 版本 Copyright (C) 2018-2020 Ritlabs, SRL；
  Copyright (C) 2020-2025 Maxim Masiutin。MD5_Transform-x64 为 MPL-2.0 或 LGPL-3.0-or-later 双许可；
  本仓库按 LGPL-3.0-or-later 使用，全文 [`LICENSES/LGPL-3.0.txt`](LICENSES/LGPL-3.0.txt)。文件头已保留归属提示。
- **Z.Cipher 其它算法**: `dep/Z.Cipher*.inc` 中的 DES/RC6/XXTEA/MARS/Twofish/Serpent/SHA 系列等
  为 Z 系历史整理代码，Serpent 的边界见 §2.2。

### 1.11 已替换 / 已清除来源风险的文件

- `dep/Z.AES.pas`：旧版本文件头称基于 EldoS / Alexander Ionov 的实现且未附带许可；本仓库采用
  Z-H265 合规整改后的独立编写 AES-128/192/256 实现（FIPS-197），文件头明确声明不使用第三方 AES 代码。
- `dep/Z.Int128.pas`：旧版本文件头称基于 `eStreamSoftware/delphi-int128`（上游未提供 LICENSE 文件）；
  本仓库采用 Z-H265 合规整改后的独立编写 128 位整数实现，不含该上游代码。
- 两个单元随本仓库按 GPL-3.0-or-later 分发。母体 `X:\` 根目录的同名文件仍为旧版，
  后续如回灌母体需按 Z-H265 / Z-MediaKit 合规记录同步替换。

### 1.12 BASS 音频库二进制（`src/bass32.dll`、`src/bass64.dll`、`src/libbass.a`、`src/libbass.so`、`src/libbass.dylib`）

- **来源**: un4seen developments 的 BASS 音频库（<https://www.un4seen.com/>），**专有软件，不是开源许可**。
- **文件**: `src/bass32.dll`、`src/bass64.dll`（Windows）、`src/libbass.so`（Linux）、`src/libbass.dylib`（macOS）、
  `src/libbass.a`；对应接口单元 `src/GW.Sound.Bass.API.pas`、`src/GW.Sound.Bass.pas` 为作者编写的
  动态绑定与封装（GPL-3.0-or-later）。
- **许可状态**: BASS 的二进制分发受 un4seen 的 BASS 许可约束（非商业使用免费；商业使用需购买许可）。
  **这些二进制文件不适用 GPL-3.0-or-later**，作为可选运行时后端原样随源码树提供；GPL 仅覆盖源码与
  作者编写的绑定单元。若你不接受 BASS 的专有许可，可在构建或分发时删除这些二进制文件，改用
  `GW.Sound.MiniAudio.pas` / `GW.MiniAudio.*` 这一纯 Pascal 开源后端（`GW.Sound.pas` 门面同时支持两者）。
- **说明**: BASS 仅是 `GW.Sound.Bass.*` 的运行时依赖；引擎核心、编解码器、渲染、UI、Chart、CV、Nav、
  RULE 均不依赖 BASS。

## 2. 仍需注意的来源/合规边界

1. **内置默认位图字体资源**
   - 文件：`src/MemoryRaster_DefaultFont.RES`、`src/MemoryRaster_LargeFont.RES`、
     `src/GW.MemoryRaster.Font.Data.inc`（及 `GW.MemoryRaster.Font.inc` 的字体渲染数据路径）。
   - 现状：由母体 `X:\zAI\FontBuild` 生成/整理，仓库内未记录原始字体名称与许可。
     商业发布前应补充原字体许可证明，或改用许可明确的开源字体重新生成替换。
2. **Serpent / MARS / Twofish 等候选密码算法的参考实现提示**
   - `dep/Z.Cipher.imp_TSerpent.inc` 注释写明 S-box/数据路径取自 Anderson、Biham、Knudsen 的
     Serpent 官方参考实现；Serpent 参考代码在原文件内没有单独许可声明，正式商业发布前
     应向上游确认或改写。`Z.Cipher.imp_TBlowfish.inc` 已按 mbed TLS Apache-2.0 归属。
     Mars/Twofish/RC6 等为 Z 系历史整理，未逐一追溯上游许可，使用前请自行评估。
3. **x265 兼容性文字**
   - 本仓库不包含 x265 源码；`src/GW.h265.*` 中关于 x265 的表述仅为码流一致性/测试对比，
     如未来引入任何 x265 派生代码，必须重评 GPLv2-only 与 GPLv3 的兼容性。
4. **标准专利**
   - H.264/AVC、H.265/HEVC、AAC、MP3 等标准存在独立于版权的专利许可池/专利权人
     （如 Access Advance、Via LA 等）；本仓库不提供专利授权或 FTO 分析，商业使用请咨询
     专业专利律师。Opus 与 FLAC 设计为免版税开放标准，但专利具有地域性和时效性，不作保证。
5. **同源仓库的许可说明**
   - 音频家族独立仓库（Z-MP3、Z-AAC、Z-Flac、Z-Opus、MiniAudioPortPascal）按 MIT 发布，
     Z-H264 / Z-H265 / Z-MediaKit 按 GPL-3.0-or-later 发布；在本仓库中它们作为 GPL-3.0-or-later
     组合作品的一部分出现，原始 MIT / BSD 条款继续适用于对应部分。两者不冲突：GPLv3 允许并入
     MIT / BSD-3-Clause 代码。
6. **母体来源与改名声明**
   - `src/` 与 `demos/` 的 `Z.*` → `GW.*` 单元名及引用由 `PascalUnitRewriteTool`（PRP）执行，
     任务单与执行模型公开于 `source-data/pascal-unit-rewriter/`；逻辑代码除统一改名与适配
     `GW.DrawEngine.UI.Window.pas` 的一处 Delphi 兼容修正（`PtrUInt` → `NativeUInt`）外未改动语义。

## 3. 维护规则

- 新增任何第三方代码、表、资源或二进制时，必须同时更新本文件和 `LICENSES/`，并在对应源文件保留
  原作者版权与许可提示。
- 禁止把来源不明或许可不兼容的代码（尤其 GPLv2-only 的 x265 代码）粘贴进本仓库。
- `dep/` 与 `src/` 为导出时计算出的依赖闭包快照，不从 Z 主库自动升级；升级需重算闭包并重新核对本文档。
- 本文档最后更新：2026-12-20。