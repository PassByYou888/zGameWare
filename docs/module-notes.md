# 模块备注与已知限制（如实披露）

本页集中记录各模块的能力边界、本轮验证中确认的事实与未验证项。使用前请一并阅读 README §11「授权与法律风险自评清单」与 `THIRD_PARTY_NOTICES.md`。

## 渲染引擎 / UI / Chart

- **渲染引擎（`GW.DrawEngine.*`）**：纯 CPU 光栅化的 2D/3D 即时绘制管线，画面通过 FMX（Delphi `GW.DrawEngine.FMX` / `SlowFMX` / `ControlBoxForFMX`）、VCL（`GW.DrawEngine.VCL`）或 Lazarus 的 OpenGL 窗口（`GW.DrawEngine.LCL.OpenGL` + `LCL.Control` / `LCL.Image`）呈现；无 GPU 着色器依赖。
- **UI 体系（`GW.DrawEngine.UI.*`）**：Core / Window / Widgets / App / Anim / Combo / Image / List / Popup / Text / Theme / Types。母体 LCL 包注册桩 `ZDrawEngineLCLOpenGL.pas` 无任何 demo 或代码引用，未纳入发布树。
- **Chart**：`GW.DrawEngine.Chart.*` 共 31 个文件，覆盖折线、面积、柱/箱/蜡烛、饼、散点、直方图、热力、层次、ROC、误差棒、复合图、3D 实体/景深/曲面、3D 投影等。原树中的 `Chart.Learn`（及依赖它的 `Chart.ScriptBoard`）引用了闭包外的 `<core-lib>\Learn` / `Z.Industry` 单元（`Z.Learn`、`Z.Learn.KDTree`、`Z.Learn.KM`、`Z.Learn.Survival`、`Z.Industry.Common`、`Z.Industry.SPC`），且不被任何其它单元或 demo 引用，改名后已从发布树**剔除**，因此现树不含这两个单元。
- **ScriptChart**：`GW.DrawEngine.ScriptChart.*` 共 13 个文件，把脚本声明的图表与流程图解析、布局、绘制。

## 光栅库与 CVTool

- **`GW.MemoryRaster.*`** 共 110 个文件，其中 `GW.MemoryRaster.CVTOOL.*` 60 个单元。CVTool 是「工具箱 + 实验台」性质：单元覆盖阈值、滤波、边缘、形态学、连通域、轮廓、几何拟合、角点、SIFT/SURF/ORB/BRISK/FAST、Hough、模板匹配、光流、相机模型、单应、二维码/条码、KMeans、GrabCut、MSER、HOG、文档文本检测等，但**仅为编译验证，没有做逐算法的精度基准或与 OpenCV 的对照测试**；图像类 demo 的实际输出见截图图库。
- **内置位图字体** `MemoryRaster_DefaultFont.RES` / `MemoryRaster_LargeFont.RES` 与 `GW.MemoryRaster.Font.Data.inc`：原始字体许可未留档，列在 `THIRD_PARTY_NOTICES.md` 残余边界。

## 视频编解码

- **H.264（`GW.h264.*`，35 个文件）**：Baseline profile 编码器 + 解码器 + 码流读写 + Y4M，带 Win64 SIMD（`.obj` 与 `.s/.asm` 源码，构建脚本 `build_obj.ps1/.sh`）。属于纯 Pascal 独立实现，部分源自 Fev H.264（GPL）。
- **H.265（`GW.h265.*`，19 个文件）**：**帧内 IRAP 子集**（8-bit 4:2:0），不是完整 HEVC 编码器；带 CABAC、去块、变换、帧内预测、SIMD。部分表与参考行为派生自 FFmpeg（LGPL-2.1-or-later）。
- 二者均为**编译验证**，本轮未逐台运行编码/解码 demo；截图来自母体运行输出。

## 音频

- **`GW.MP3.*` / `GW.AAC.*` / `GW.FLAC.*` / `GW.Opus.*`**：四个纯 Pascal 编解码器（Opus 为 libopus 1.5.2 的 Pascal 移植，CELT + Ogg 封装）。只做编译验证。
- **`GW.MiniAudio.*`**：miniaudio 0.11.26 的 Pascal 重写，36 个文件；含 Windows（WASAPI/DSound/WinMM）、ALSA、PulseAudio、CoreAudio 等后端代码，但**只在 Windows x64 上编译验证**，其它平台后端未实测。
- **`GW.Sound.*`**：统一门面，`GW.Sound.MiniAudio` 纯 Pascal；`GW.Sound.Bass.*` 需要 un4seen 的 `bass64.dll` / `bass32.dll`（或 `libbass.*`），受其专有许可约束，可删。
- **MP3_Demo 的 Delphi 端 6 台未纳入**：Delphi Demo 目录源引用未定义的探测符号，基线编译不过；Lazarus 端 6 台正常纳入并编译通过。

## 寻路与规则引擎

- **`GW.Nav.*` 7 个文件**：A* 寻路、流场、队形、群体、转向 pass、多边形导航网格、场景持久化；6 台 Nav demo（Lazarus 端）全部编译通过并各有截图。
- **`GW.RULE.*` 18 个文件**：World / Battle / Bio / BioAction / BioDM / CampRelation / Core / DrawEngine / Props 体系 / Spell 体系 / TileTerrain。本轮**没有为规则引擎单独保留 demo 套件**（母体 RULE 相关演示不在 12 个 suite 内），仅随 `src/` 全量编译通过；这一点如实说明。

## 数据存储

- `dep/Z.ZDB2.*`、`Z.ZDB.*`、`Z.Json` 等为 Z 底座共享单元，保留原名。ZDB2 的**业务 DataSet 框架不在闭包内**，因此依赖它的 21 台 × 2 端 demo 被剔除。
- `GW.ZDB2.Raster.pas` 是光栅与 ZDB2 数据表的桥接，1 个文件。

## 验证口径总结

| 项 | 状态 |
| --- | --- |
| Delphi 37.0 全量编译（改名后） | 203/203 通过 |
| FPC 3.2.2 / Lazarus 4.8 全量编译（改名后） | 242/242 通过 |
| 逐台运行 demo | 未做（截图取自母体运行输出） |
| Linux / macOS 实测 | 未做 |
| CV/图表/编解码的精度或性能基准 | 未做 |
| H.265 完整 profile | 不支持（仅帧内 IRAP 子集） |