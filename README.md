# zGameWare

> **Z 系开源项目导航**：本项目属于 Z 系开源生态。项目入口 [zpascal.net/](https://zpascal.net/) · 能力与下载总览 [zpascal.net](https://zpascal.net/) · 桌面工作台 [Z-Studio](https://zpascal.net/zstudio.html) · 开源主页 [GitHub @PassByYou888](https://github.com/PassByYou888) · 问题反馈 [Issues](https://github.com/PassByYou888/zGameWare/issues)

> 中文版：[README.md](README.md) | English version: [README_en.md](README_en.md)

> **开发理念：以人类为中心，借助 AI 的力量。** 老张的所有项目都坚持这一原则：离开 AI 之后，人类仍然可以胜任并接手现有的开发。例如，你现在使用一个仓库的代码继续开发，可以完全脱离 AI，依靠源码、文档和常规工程流程独立完成；AI 只是加速开发的力量，不是接手项目的门槛。

**纯 Object Pascal 游戏引擎与多媒体技术栈** —— 渲染引擎（AGG 光栅 + 自研 DrawEngine + 内置 UI 体系）、Chart 图表与 ScriptChart 图表脚本、CVTool 计算机视觉工具箱、H.264 / H.265 视频编解码、MP3 / AAC / FLAC / Opus 音频编解码、MiniAudio 音频引擎、BASS 音频后端、OpenGL / FMX / VCL / LCL 渲染接口、Nav 寻路与编队、RULE 游戏规则引擎，全部在同一棵源码树里，Delphi 37 与 Free Pascal 3.2.2 / Lazarus 4.8 双编译器、445 台演示工程一次编过。

**版本**：值：**v2.0.0**（2026-12-20，v2 重构后的第一个正式版；旧 2022 树保存在 tag `legacy-2022`）。

**许可**：值：**GPL-3.0-or-later**（第三方许可见 [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md) 与 [`LICENSES/`](LICENSES/)）。

**命名空间**：值：引擎单元 **`GW.*`**（522 个文件）；共享 Z 底座在 `dep/` 保留 `Z.*` 原名（97 个文件）。

**规模**：值：`src/` 553 个文件（303,902 行 Pascal）、`dep/` 97 个文件（148,910 行）、`demos/` 445 台工程（1,119 个代码文件 360,817 行 + 窗体/资源）。

**编译验证**：值：Windows x64：Delphi 37.0 **203/203**、FPC 3.2.2 + Lazarus 4.8 **242/242**，改名前后两次全量编译全部通过（只做编译验证，未逐台运行 demo）。

**截图**：值：91 张 demo 实拍截图（MemoryRaster q50 JPG）全部嵌在本文末尾。

---

## 1. 这是什么

zGameWare 是把母体 Z 系库中与「游戏 / 图形 / 多媒体」相关的全部能力提取、统一改名、归集 demo、并经过两次全量编译验证后形成的独立开源仓库。

它不是某一层的小库，而是一套**可以直接拿来做游戏、做可视化、做图像处理工具、做音视频小工具**的完整毕设级底座：

- 想要**画东西**：`GW.Agg.*`（AGG 2.4 / AggPasMod 矢量光栅化）+ `GW.MemoryRaster.*`（纯 Pascal 光栅库：PNG / JPEG / JPEG-LS / WebP / 形态学 / 字体 / 运动估计）+ `GW.DrawEngine.*`（场景节点、相机、粒子、3D 坐标、H.264/H.265 画面显示、UI 窗口与控件、FMX / VCL / LCL+OpenGL 三套接口）。
- 想要**出图表**：`GW.DrawEngine.Chart.*`（折线、面积、柱状、K 线、饼图、散点、热力、直方图、3D 实体/深度/曲面、仪表盘）+ `GW.DrawEngine.ScriptChart.*`（用脚本声明图表与流程图）。
- 想要**做图像处理**：`GW.MemoryRaster.CVTOOL.*` 60 余个单元（阈值、滤波、边缘、形态学、连通域、轮廓、几何拟合、角点、SIFT/SURF/ORB/BRISK/FAST、Hough、模板匹配、光流、相机模型、单应、二维码/条码、KMeans、GrabCut、MSER、HOG …）。
- 想要**放进视频**：`GW.h264.*`（H.264 Baseline 编解码，含 Win64 SIMD）+ `GW.h265.*`（HEVC 帧内 IRAP 子集编解码）。
- 想要**出声音**：`GW.MP3.*`、`GW.AAC.*`、`GW.FLAC.*`、`GW.Opus.*` 四个纯 Pascal 编解码器 + `GW.MiniAudio.*`（miniaudio 0.11.26 的 Pascal 重写：设备、引擎、节点图、混音、空间化、重采样、WAV/MP3/AAC/FLAC/Opus 解码）+ `GW.Sound.*` 统一门面（可切 MiniAudio 或 BASS 后端）。
- 想要**让角色动起来**：`GW.Nav.*`（A* 寻路、流场、队形、编队行进、集群转向、导航场景持久化）。
- 想要**做一款有规则的游戏**：`GW.RULE.*`（World / Battle / Bio / BioAction / BioDM / CampRelation / Props 体系 / Spell 体系 / TileTerrain）。
- 想要**存数据**：`dep/Z.ZDB2.*`、`Z.ZDB.*`、`Z.Json`、`Z.Delphi.JsonDataObjects` 等 Z 底座。

---

## 2. 模块矩阵

**AGG 矢量光栅化**：单元前缀：`GW.Agg.*`；文件数（pas+inc）：158（134+24）；你能拿它做什么：抗锯齿矢量图形、路径布尔、渐变、图像滤镜、Affine 变换。

**光栅库**：单元前缀：`GW.MemoryRaster.*`；文件数（pas+inc）：110（77+33）；你能拿它做什么：位图容器、PNG/JPEG/JLS/WebP 编解码、形态学分割、字体、Y4M、运动估计、文档文本检测。

**渲染引擎 + UI + Chart**：单元前缀：`GW.DrawEngine.*`；文件数（pas+inc）：73（63+10）；你能拿它做什么：2D/3D 绘制、相机、粒子、场景节点；UI 体系（Anim/App/Combo/Core/Image/List/Popup/Text/Theme/Types/Widgets/Window）；Chart 图表与 ScriptChart 脚本；FMX / VCL / LCL+OpenGL 接口；H.264/H.265 画面显示。

**计算机视觉（含在 MemoryRaster 110 内）**：单元前缀：`GW.MemoryRaster.CVTOOL.*`；文件数（pas+inc）：60；你能拿它做什么：图像处理与 CV 全链路实验工具（详见 §7）。

**H.264/AVC**：单元前缀：`GW.h264.*`；文件数（pas+inc）：35（34+1）；你能拿它做什么：编码器 / 解码器 / 码流读写 / Y4M / SIMD。

**H.265/HEVC**：单元前缀：`GW.h265.*`；文件数（pas+inc）：19（16+3）；你能拿它做什么：帧内 IRAP 子集编码/解码 / 码流读写。

**MP3**：单元前缀：`GW.MP3.*`；文件数（pas+inc）：12（9+3）；你能拿它做什么：MPEG-1 Layer III 编码 + 解码 + SSE2 加速。

**AAC**：单元前缀：`GW.AAC.*`；文件数（pas+inc）：10（9+1）；你能拿它做什么：AAC-LC 编解码、ADTS / M4A。

**FLAC**：单元前缀：`GW.FLAC.*`；文件数（pas+inc）：8；你能拿它做什么：无损编解码、元数据、MD5、CRC。

**Opus**：单元前缀：`GW.Opus.*`；文件数（pas+inc）：20（14+6）；你能拿它做什么：CELT 编解码 + Ogg Opus。

**MiniAudio**：单元前缀：`GW.MiniAudio.*`；文件数（pas+inc）：36（35+1）；你能拿它做什么：音频设备/引擎/节点图/混音/空间化/重采样 + 四种解码桥接 + 六平台后端。

**音频门面**：单元前缀：`GW.Sound.*`；文件数（pas+inc）：5；你能拿它做什么：统一音频门面，MiniAudio / BASS 后端，FMX 音频。

**寻路与编队**：单元前缀：`GW.Nav.*`；文件数（pas+inc）：7；你能拿它做什么：PathFinding / FlowField / Formation / Group / Pass / Polygon / Scene。

**游戏规则引擎**：单元前缀：`GW.RULE.*`；文件数（pas+inc）：18；你能拿它做什么：World / Battle / Bio / BioAction / BioDM / CampRelation / Core / DrawEngine / Props / Spell / TileTerrain。

**光栅 ZDB 桥接**：单元前缀：`GW.ZDB2.Raster.pas`；文件数（pas+inc）：1；你能拿它做什么：光栅帧与 ZDB2 数据表互转。

**Z 底座（`dep/`，保留原名）**：单元前缀：`Z.*`；文件数（pas+inc）：97（47+48 +2 obj）；你能拿它做什么：Z.Core、Z.PascalStrings、Z.ZDB2、Z.Json、Z.Cipher、Z.MD5、Z.AES、Z.Int128、Z.Geometry*、Z.Cadencer …。

`src/` 里另有 31 个非 Pascal 资产：H.264/H.265/MP3 的 Win64 COFF `.obj` 与 `.s/.asm` 汇编源码、`build_obj.ps1/.sh`、BASS 的 `bass32.dll`、`bass64.dll`、`libbass.a/.so/.dylib`，以及两个位图字体 `.RES`。

---

## 3. 上游来源与整理工作量

zGameWare 的源码来自作者（老张 / PassByYou888）长期维护的 Z 系母体库（`<core-lib>` 盘，本机 `<core-lib>`）。本仓库不是简单拷贝，而是一条可复现的八阶段流水线走出来的：

1. **闭包扫描**：从母体 `<core-lib>\Render`、`<core-lib>` 根目录、`<core-lib>\h264`、`<core-lib>\h265`、`<core-lib>\Opus`、`<core-lib>\mp3`、`<core-lib>\aac`、`<core-lib>\flac`、`<core-lib>\MiniAudio`、`<core-lib>\CoreRULE`、`<core-lib>\Nav`、`<core-lib>\ObjectData` 等目录出发，做一趟式 Pascal 词法闭包分析（去注释/字符串/指令），得到 653 个文件的依赖闭包，自动生成 CodeBuilder 配置 `zGameWare.code_cfg`（20 条规则）。
2. **CodeBuilder 导出**：`SourceCodeBuilderTool` 按配置导出 `src/`（556 文件）+ `dep/`（97 文件），统一对齐 `Z.Define.inc` include 相对路径、清洗开发期指令；导出日志 `RESULT: SUCCESS`、`selected 653`、`directives bad 0`、`errors 0`。期间发现并修正母体 1 处 Delphi 兼容问题（`<core-lib>\Render\Z.DrawEngine.UI.Window.pas` 第 903 行 `PtrUInt` → `NativeUInt`，FPC 专有类型 Delphi 37 不认识），重新导出。
3. **demo 归集**：从 `<demos>`（Delphi demos）与 `<demos>`（Lazarus/FPC demos）的 12 个 suite（Render_Demo、CVTool_Demo、Chart_Demo、Nav_Demo、MiniAudio_Demo、MP3_Demo、aac_demo、flac_demo、h264_demo、h265_demo、Opus_demo、ZDB2_Demo 中的 2 台 Fabric/Import 工具）归集 **445 台**演示工程：Delphi 203 + Lazarus 242，合并各 suite 的 `Common` 共享单元，写出 `demos/pmmake.pms`。
4. **PascalMake 基线编译（第一次全量）**：`pmmake` 用 `demos/pmmake.pms` 重新生成 203 个 `.dproj`（Delphi 37 msbuild）与 242 个 `.lpi`（lazbuild 4.8 + FPC 3.2.2），全部使用相对路径（`..\src`、`..\dep`、`Common`）。基线编译：**Delphi 203/203 通过，Lazarus 242/242 通过**（Lazarus 验证时特意把本机 `<zlib>` 符号链接副本改名移走，证明 `src/`+`dep/` 自足，不借任何外部单元副本）。
5. **PascalUnitRewriteTool 统一改名**：`PascalRewriteModelCli` 按 `job.json`（524 条 Unit 映射，0 Pattern，0 Custom）生成工作区 `zGameWare.OX2` 与执行模型 `zGameWare_Model.OX2`；`PRP.exe -M:zGameWare_Model.OX2 -D:<干净副本>` 把 `src/` 的 `Z.*` 单元与 include 改名为 `GW.*` 并重写全部 uses / include 引用；demo 侧引用（含注释、界面字符串）由脚本按同一映射补齐（441 文件、681 处），最终全树旧引擎名残留 **0**。`dep/` 的 47 个 Z 底座单元有意保留原名。
6. **第二次全量编译**：改名后的树重新用 `pmmake --build-tree` 编译 —— 见 §9。
7. **逐文件提交**：所有源码、工程、脚本、文档、数据源按「一个文件一个英文 commit」入库（详见 §9 与 git 历史）。
8. **文档 / 截图 / 合规 / 数据源 / 发布**：本 README、`README_en.md`、`docs/`、`demos/README*.md`、`llms.txt`、`LICENSE`、`THIRD_PARTY_NOTICES.md`、`LICENSES/`、`source-data/`，GitHub About / Topics / Release v2.0.0 / 置顶与搜索收录。

**规模感**：`src/` 303,902 行 + `dep/` 148,910 行 + `demos/` 代码 360,817 行 ≈ 81.4 万行 Object Pascal，全部由 Pascal 编写，不依赖任何 C/C++ 运行时或外部 DLL（BASS 为可选后端，可去掉）。

---

## 4. 拿来就能用：应用级统一出口

- **一套源码、两个编译器**：同一份 `GW.*` 源码同时被 Delphi 37（FMX/VCL 接口）和 FPC 3.2.2 / Lazarus 4.8（LCL + OpenGL 接口）编译通过，所有 demo 都有 Delphi 与 Lazarus 两个版本（或同一套 demo 的双工程）。
- **源码自足**：`src/` + `dep/` 就是全部依赖。没有 NuGet / vcpkg / apt 式的外部包，也没有隐藏的 `<zlib>` 副本；把这两个目录加进编译器的搜索路径即可。
- **上层直接可用的门面**：`GW.DrawEngine`（+`GW.DrawEngine.UI.Window/Widgets/App`）能直接搭出一个带窗口、列表、按钮、图表、图像显示的程序；`GW.Sound` 用一行切换 MiniAudio / BASS；`GW.Nav` 与 `GW.RULE` 直接给出寻路、队形与规则数据模型。
- **445 台演示工程就是 445 份可运行示例**：从 217 号「图元语言」到 325 号「3D 场景舞台」覆盖渲染引擎每个特性；601–678 号覆盖 CV 工具链；280–297 号覆盖图表；401–406 号覆盖寻路；990+ 号覆盖音频与视频编解码。

---

## 5. 仓库结构

- `zGameWare/src` — 引擎命名空间 GW.*（522 个 Pascal 单元/include + 31 个汇编/COFF/BASS/字体资产）
- `zGameWare/src/GW.Agg.*` — AGG 2.4 / AggPasMod 矢量光栅化
- `zGameWare/src/GW.MemoryRaster.*` — 光栅库（PNG/JPEG/JLS/WebP/形态学/字体/运动估计…）
- `zGameWare/src/GW.MemoryRaster.CVTOOL.*` — 计算机视觉工具箱
- `zGameWare/src/GW.DrawEngine.*` — 渲染引擎、UI 体系、Chart、ScriptChart、FMX/VCL/LCL+OpenGL 接口
- `zGameWare/src/GW.h264.* / GW.h265.*` — H.264 / H.265 编解码器（+ SIMD .obj/.s/.asm）
- `zGameWare/src/GW.MP3.* / GW.AAC.* / GW.FLAC.* / GW.Opus.*` — 四个纯 Pascal 音频编解码器
- `zGameWare/src/GW.MiniAudio.*` — miniaudio 0.11.26 Pascal 重写
- `zGameWare/src/GW.Sound.*` — 音频统一门面（MiniAudio / BASS 后端、FMX）
- `zGameWare/src/GW.Nav.*` — 寻路、流场、队形、编队行进、转向、场景持久化
- `zGameWare/src/GW.RULE.*` — 游戏规则引擎
- `zGameWare/src/(bass32.dll, bass64.dll, libbass.*, *.obj, *.s, *.asm, *.RES, build_obj.*)`
- `zGameWare/dep` — 共享 Z 底座闭包（保留 Z.* 原名）：Z.Core、Z.ZDB2、Z.Cipher、Z.MD5、Z.Delphi.JsonDataObjects…
- `zGameWare/demos`
- `zGameWare/demos/pmmake.pms` — PascalMake 工程脚本（生成全部 .dproj / .lpi）
- `zGameWare/demos/delphi` — 203 台 Delphi 演示工程（每个目录含 .dpr/.dproj/.fmx/.res + 源码）
- `zGameWare/demos/lazarus` — 242 台 Lazarus/FPC 演示工程（.lpr/.lpi/.lfm/.res + 源码）
- `zGameWare/demos/screenshots` — 91 张 q50 JPG 实拍截图（全部嵌在本文末尾）
- `zGameWare/demos/README.md / README_en.md`
- `zGameWare/docs` — 文档导航与专题说明
- `zGameWare/source-data` — CodeBuilder .code_cfg、PRP job.json / OX2 / _Model.OX2 及说明
- `zGameWare/LICENSES` — 第三方许可全文与索引
- `zGameWare/LICENSE` — GPL-3.0-or-later（带项目归属头）
- `zGameWare/THIRD_PARTY_NOTICES.md` — 第三方来源、版权、许可与残余风险
- `zGameWare/llms.txt` — 面向大语言模型的项目摘要
- `zGameWare/.gitignore / .scb_manifest`

---

## 6. 快速开始

### 6.1 用 Lazarus / FPC 编译某台 demo

1. 把 `src`、`dep` 与 `demos/lazarus/Common` 加进 Lazarus 工程的单元搜索路径（`demos/lazarus/*/*.lpi` 已写好相对路径）。
2. 直接打开任意 `.lpi` 用 Lazarus 4.8 构建，或命令行：`lazbuild demos\lazarus\_217_PrimitiveLanguage\_217_PrimitiveLanguage.lpi`。
3. 或整树构建（需要 `pmmake.exe`，源码见 [Z-PasMake](https://github.com/PassByYou888/Z-PasMake)）：

```powershell
pmmake --build-tree=demos\lazarus --jobs=8 --mode=Release
```

### 6.2 用 Delphi 37 编译某台 demo

1. `demos/delphi/*/*.dproj` 已带相对搜索路径 `..\..\..\src;..\..\..\dep;..\Common`，直接 `msbuild /p:Config=Release` 或 Delphi IDE 打开构建。
2. 整树：`pmmake --build-tree=demos\delphi --jobs=6 --mode=Release`。
3. 目标平台：Win64（全部 demo 与 SIMD 汇编均为 x86-64）。

### 6.3 在自己的工程里引用

```pascal
uses
  GW.DrawEngine, GW.DrawEngine.UI.Window, GW.DrawEngine.Chart,
  GW.MemoryRaster, GW.MemoryRaster.CVTOOL.Filter2D,
  GW.h264, GW.MP3, GW.FLAC, GW.MiniAudio, GW.Sound,
  GW.Nav.PathFinding, GW.RULE.World;
```

- 搜索路径只需 `src`、`dep` 两个目录（使用 `GW.DrawEngine.UI.*` / Chart 的 Form 时再加 `GW.DrawEngine.UI.Window` 等自身 uses 即可自动带上）。
- `{$I ..\dep\Z.Define.inc}` 由每个单元自行引用，无需手工配置。
- 重新生成工程文件：`pmmake demos\pmmake.pms`（规则见 `demos/pmmake.pms`）。

---

## 7. 单元地图（按任务找单元）

**矢量绘图 / 抗锯齿**：从这里开始：`GW.Agg.pas`（门面）、`GW.Agg.RenderingBuffer`、`GW.Agg.RasterizerScanLineAA`、`GW.Agg.PixelFormat*`。

**位图容器与编解码**：从这里开始：`GW.MemoryRaster.pas`（`TMRaster`）、`GW.MemoryRaster.PNG.*`、`GW.MemoryRaster.JPEG.*`、`GW.MemoryRaster.WEBP.*`、`GW.JLS.*`。

**形态学**：从这里开始：`GW.MemoryRaster.Morphology*`、`GW.MemoryRaster.Morphomatics.inc`。

**字体与文字渲染**：从这里开始：`GW.MemoryRaster.Font.inc` + `GW.MemoryRaster.Font.Data.inc`、`GW.DrawEngine.UI.Text.pas`、`GW.DrawEngine.FMXCharacterMapBuilder.pas`。

**渲染核心**：从这里开始：`GW.DrawEngine.pas`、`GW.DrawEngine.Node.pas`、`GW.DrawEngine.Coord3D*.pas`、`GW.DrawEngine.Y4M.pas`、`GW.DrawEngine.PictureViewer.pas`。

**接口层**：从这里开始：`GW.DrawEngine.FMX.pas` / `SlowFMX` / `ControlBoxForFMX`（Delphi FMX）；`GW.DrawEngine.VCL.pas`（VCL）；`GW.DrawEngine.LCL.OpenGL.pas`、`GW.DrawEngine.LCL.Control.pas`、`GW.DrawEngine.LCL.Image.pas`（Lazarus OpenGL）。

**内置 UI 体系**：从这里开始：`GW.DrawEngine.UI.Core.pas`、`UI.Window.pas`、`UI.Widgets.pas`、`UI.App.pas`、`UI.Anim.pas`、`UI.Combo.pas`、`UI.Image.pas`、`UI.List.pas`、`UI.Popup.pas`、`UI.Text.pas`、`UI.Theme.pas`、`UI.Types.pas`。

**图表**：从这里开始：`GW.DrawEngine.Chart.pas`（门面）、`Chart.All（总入口）/ Line / Area / Bar / Box / Candle / Pie / Scatter / Histogram / Heatmap / Hierarchy / Roc / ErrorBar / Composite / Series / Data / Axis / Legend / Canvas / Space / Reference / Scene / Window / Depth3D / Solid3D / Surface3D / Project3D / Disc3D / ProjectDisc / Base`。

**图表脚本**：从这里开始：`GW.DrawEngine.ScriptChart.pas`、`ScriptChart.ChartDoc.pas`、`ScriptChart.Markdown.pas` 及 `ScriptChart.*.inc`（Parse/Model/Layout/Render/Pick/Theme/Data/Access/Diagnostics）。

**视频显示**：从这里开始：`GW.DrawEngine.H264.pas`、`GW.DrawEngine.H265.pas`。

**图像处理 / CV**：从这里开始：`GW.MemoryRaster.CVTOOL.Base.pas`（入口）、`Arithmetic`、`Threshold`、`Filter2D`、`Gaussian`、`Blur`、`Bilateral`、`Border`、`Canny`、`Deriv`、`Morph`、`ConnectedComponents`、`Contours`、`Geometry`、`Hough`、`Corner`、`Fast`、`Orb`、`Brisk`、`Sift`、`Surf`、`Features`、`TemplateMatch`、`Resize`、`Warp`、`WarpPolar`、`Remap`、`Channels`、`Color`、`HLS`、`LUT`、`Histogram`、`Stats`、`Statistical`、`Normalize`、`Clahe`、`Photo`、`Inpaint`、`FloodFill`、`DistanceTransform`、`KMeans`、`ConnectedComponents`、`Moments`、`Homography`、`Calib3D`、`OpticalFlow`、`PhaseCorrelate`、`Barcode`、`QRCode`、`Segmentation`、`GrabCut`、`MatchShapes`、`Shape`、`BlobDetector`、`HOG`、`Mser`、`DocumentTextDetector` …。

**H.264**：从这里开始：`GW.h264.pas`、`GW.h264.Encoder.pas` / `Decoder.pas`、`GW.h264.Reader` / `Writer`、`GW.h264.Y4M.pas`、`GW.h264.dec.*`。

**H.265**：从这里开始：`GW.h265.pas`、`GW.h265.Encoder.pas` / `Decoder.pas`、`GW.h265.Reader` / `Writer`、`GW.h265.CABAC`、`Deblock`、`Transform`、`IntraPred`、`Simd`。

**音频编解码**：从这里开始：`GW.MP3.pas`、`GW.AAC.pas`、`GW.FLAC.pas`、`GW.Opus.pas`（`GW.Opus.Ogg.pas`）。

**音频引擎**：从这里开始：`GW.MiniAudio.pas`、`GW.MiniAudio.Engine.pas`、`Device`、`NodeGraph`、`Spatializer`、`Resampler`、`Decoder`、`Encoder`、`Backend.*`。

**音频门面 / BASS**：从这里开始：`GW.Sound.pas`、`GW.Sound.MiniAudio.pas`、`GW.Sound.Bass.pas`、`GW.Sound.Bass.API.pas`、`GW.Sound.FMX.pas`。

**寻路**：从这里开始：`GW.Nav.PathFinding.pas`、`GW.Nav.FlowField.pas`、`GW.Nav.Formation.pas`、`GW.Nav.Group.pas`、`GW.Nav.Pass.pas`、`GW.Nav.Polygon.pas`、`GW.Nav.Scene.pas`。

**游戏规则**：从这里开始：`GW.RULE.Core.pas`、`GW.RULE.World.pas`、`GW.RULE.Battle.pas`、`GW.RULE.Bio*.pas`、`GW.RULE.CampRelation.pas`、`GW.RULE.Props*.pas`、`GW.RULE.Spell*.pas`、`GW.RULE.TileTerrain.pas`、`GW.RULE.DrawEngine.pas`。

**底座**：从这里开始：`dep/`：`Z.Core.pas`、`Z.PascalStrings.pas`、`Z.UnicodeMixedLib.pas`、`Z.Status.pas`、`Z.Json.pas`、`Z.ZDB2.pas`、`Z.ZDB.pas`、`Z.Geometry2D/3D/Low/Rotation`、`Z.Cadencer.pas`、`Z.Cipher.pas`、`Z.MD5.pas`、`Z.AES.pas`、`Z.Int128.pas` …。

---

## 8. Demo 清单（445 台）

**Render_Demo（`<demos>`\、`<demos>`）**：Delphi：101；Lazarus：112；渲染引擎全景：217–325 号，图元语言 / 排版 / 矢量路径 / 渲染纹理 / 相机 / 粒子 / 分形 / 光照 / 3D / 场景节点 / 运动估计 / 图像处理 / Chart 交叉实验 / UI 窗口与控件实验台（323、324）等；1260/1261 号（Fabric_Inspect_Demo、Doc_Import_Reconcile）位于原 ZDB2_Demo 目录，属 12xx 系列工具台。

**CVTool_Demo**：Delphi：78；Lazarus：78；601–678 号：CV 工具链 60+ 个实验台（阈值、滤波、边缘、形态学、连通域、几何、角点、匹配、SIFT/SURF、Hough、模板匹配、光流、相机模型、二维码等）。

**Chart_Demo**：Delphi：17；Lazarus：18；280–297 号：图表引擎（总览、趋势、分布、分类器、金融 K 线、仪表盘、主题、压力测试、分析台、3D 实体、深度 3D、2D/3D 特效、ScriptChart 脚本图表、相机实验台）。

**MiniAudio_Demo**：Delphi：5；Lazarus：5；950–954：演示中心、Hello、播放器、合成器、空间音频。

**MP3_Demo**：Delphi：—；Lazarus：6；990–995：HelloWorld、编码、解码、批量、SIMD、码率曲线（Delphi 版 6 台因源码引用已不存在的探测符号未通过基线编译，未纳入）。

**aac_demo**：Delphi：—；Lazarus：4；996–999：HelloWorld、编码、解码、探测。

**flac_demo**：Delphi：—；Lazarus：4；990–993：HelloWorld、编码、解码、压缩级别。

**h264_demo**：Delphi：—；Lazarus：3；001–003：读写实验台、编码实验台、解码实验台。

**h265_demo**：Delphi：—；Lazarus：3；001–003：读写实验台、编码实验台、解码实验台。

**Opus_demo**：Delphi：—；Lazarus：1；990：Opus Studio。

**Nav_Demo**：Delphi：—；Lazarus：6；401–406：PathFinding、FlowField、Formation、GroupMarch、BioSteering、ScenePersist。

**合计**：Delphi：**203**；Lazarus：**242**；**445 台**；每台都有 `.dproj`（Delphi）或 `.lpi`（Lazarus）工程文件随仓库提交，用 `pmmake` 可一键重建。

**关于被删除的 60 个超范围 demo**（如实披露）：归集后首次基线编译中，下列 demo 因依赖引擎闭包之外的其他 Z 子库而失败，已从仓库删除并在 `demos/` 中不再出现：

- **ZDB2 业务 DataSet 套件 21 台 × 2 端**（`_1250_ZDB2_Components_Demo`、`_1251_ZDB2_Scale_Probe`、`_1252_ZDB2_Crash_Test`、`_1262_Delete_Recovery_Demo` … `_1288_POS_Pro` 等）——依赖 `Z.ZDB2.DataSet.*` / `Z.ZDB2.Tool.CLI` 业务框架，不在引擎闭包内。
- **Learn 机器学习实验台 6 台 × 2 端**（`_268_SpatialClusterLab`、`_269_SvmLab`、`_272_TspRouteLab`、`_273_PageRankLab`、`_274_DecisionTreeLab`、`_275_KMeansPaletteLab`）——依赖 `<core-lib>\Learn` 的 188 个文件 / 15MB ML 库，不在引擎闭包内。
- **Delphi 版 MP3_Demo 6 台**（`_990_MP3_HelloWorld` … `_995_MP3_BitrateCurve`，Delphi Demo 目录源）——源码引用未定义的探测符号，基线即编译不过；Lazarus 版 6 台正常保留。

---

## 9. 构建验证记录（两次全量编译）

**基线（CodeBuilder 导出原树 `Z.*`）**：编译器：Delphi 37.0（Win64，msbuild 17.14，`pmmake --build-tree --jobs=8`）；结果：首次 201 ok / 35 fail → 清理超范围 demo + 修复 3 台后 **203/203 通过**；母体修复：`Z.DrawEngine.UI.Window.pas` `PtrUInt`→`NativeUInt`。

**基线（原树 `Z.*`）**：编译器：lazbuild 4.8 + FPC 3.2.2（`--jobs=8`）；结果：269/269 通过 → 发现本机 `<zlib>` 符号链接副本掩盖缺单元 → 移走 `<zlib>`、清空 Temp/Binary 后重编：**242/242 通过、27 失败全部是 ZDB2 21 + Learn 6 超范围项**；证明 `src/`+`dep/` 自足。

**PRP 改名后（`GW.*`）**：编译器：Delphi 37.0（`--jobs=6`）；结果：**203/203 通过，failed=0，elapsed 782.7 s**（日志 `<temp>\gw_logs\delphi_prp2`）；改名后全量从零编译。

**PRP 改名后（`GW.*`）**：编译器：lazbuild 4.8 + FPC 3.2.2（`--jobs=8`）；结果：**242/242 通过，failed=0，elapsed 1111.8 s**（日志 `<temp>\gw_logs\lazarus_prp2`）；改名后全量从零编译。

说明：

- 两次验证都只做**编译**（`pmmake --build-tree --mode=Release`），没有逐台运行 demo；截图来自母体 Windows 环境下这些 demo 实际运行产生的输出。
- **自足性复核**：改名后这一轮 Lazarus 编译时本机 `fpc.cfg` 末尾仍带有 `-FuC:\zlib\root\*` 路径（指向母体单元副本的符号链接），为排除"假绿"，对该轮两次编译产生的 132,847 个 `.ppu/.dcu/.o` 产物做了路径扫描，引用 `<zlib>` 的为 **0** 个；Delphi 侧库搜索路径经注册表核对只有 IDE 自带目录。结论：两轮改名后全量编译均未借用 `src/`+`dep/` 之外的任何单元。
- 改名后另做了一次静态悬空引用复查，发现并剔除了 2 个引用闭包外 `<core-lib>\Learn` 库的单元（`GW.DrawEngine.Chart.Learn.pas`、`GW.DrawEngine.Chart.ScriptBoard.pas`，见 §14）；二者不被任何其它单元或 demo 引用，445 台 demo 的编译从未编译到它们，删除后不影响上述编译结果。
- 验证环境：Windows 11 x64 / 16 核 32GB；Delphi 37.0（`<ProgramFiles>\Embarcadero\Studio\37.0`）、Lazarus 4.8 + FPC 3.2.2（`<Lazarus>`）。Linux / macOS 未验证（FPC 后端与 `GW.MiniAudio.Backend.*` 含 ALSA/CoreAudio 代码，但本次未实测）。
- `demos/` 里不含任何 `.exe` / `.ppu` / `.o` / `.dcu` 构建产物（`.gitignore` 已排除 `Temp/`、`Binary/`）。

---

## 10. 命名空间与迁移说明（`Z.*` → `GW.*`）

- **改名范围**：`src/` 中 524 个 `Z.*` 文件（442 `.pas` + 82 `.inc`）→ `GW.*`，由 `PRP.exe -M:zGameWare_Model.OX2` 完成（日志 524 个文件改名，`rewrite uses` / `rewrite include` 记录完整，结束时 `src` 中无 `Z.*` 残留）。改名后又做了静态悬空引用复查，剔除了 2 个引用了闭包外 `<core-lib>\Learn` 库的单元（`GW.DrawEngine.Chart.Learn.pas`、`GW.DrawEngine.Chart.ScriptBoard.pas`，详见 §14），故当前树 `src/` 为 522 个 `GW.*` 文件。`dep/` 的 47 个 `Z.*` 基础单元（`Z.Core`、`Z.UnicodeMixedLib`、`Z.ZDB2`、`Z.MD5`、`Z.Cipher` …）**有意保留原名**：它们是整个 Z 系共享的底座闭包，改名会破坏与 Z 系其它仓库的同源关系。
- **引用方式**：`uses GW.DrawEngine, GW.MemoryRaster, GW.MP3;`；`dep` 单元仍按 `uses Z.Core, Z.PascalStrings;` 引用。单元名大小写不敏感，与文件名一致。
- **旧代码迁移**：把 `Z.DrawEngine` → `GW.DrawEngine`、`Z.MemoryRaster` → `GW.MemoryRaster`、`Z.h264.*` → `GW.h264.*`、`Z.h265.*` → `GW.h265.*`、`Z.MP3.*` → `GW.MP3.*`、`Z.AAC.*` → `GW.AAC.*`、`Z.FLAC.*` → `GW.FLAC.*`、`Z.Opus.*` → `GW.Opus.*`、`Z.MiniAudio.*` → `GW.MiniAudio.*`、`Z.Sound.*` → `GW.Sound.*`、`Z.Nav.*` → `GW.Nav.*`、`Z.RULE.*` → `GW.RULE.*`、`Z.Agg.*` → `GW.Agg.*`、`Z.JLS.*` → `GW.JLS.*` 即可（完整映射表见 `source-data/pascal-unit-rewriter/job.json`）。
- **保留原名的 dep 单元**：`Z.Core`、`Z.PascalStrings`、`Z.UPascalStrings`、`Z.UnicodeMixedLib`、`Z.Status`、`Z.Json`、`Z.ZDB2`、`Z.ZDB`、`Z.MemoryStream`、`Z.Geometry2D/3D/Low/Rotation`、`Z.Cadencer`、`Z.Expression`、`Z.Parsing`、`Z.OpCode`、`Z.Number`、`Z.Cipher`、`Z.Compress`、`Z.LZ4_Pas`、`Z.Snappy_Pas`、`Z.MD5`、`Z.AES`、`Z.Int128`、`Z.MediaCenter`、`Z.IOThread`、`Z.Notify`、`Z.ListEngine`、`Z.TextDataEngine`、`Z.MovementEngine`、`Z.BulletMovementEngine`、`Z.DFE`、`Z.FragmentBuffer`、`Z.Instance.Tool`、`Z.HashList.Templet`、`Z.Line2D.Templet`、`Z.FPC.GenericList`、`Z.Status.Exception_Helper`、`Z.UReplace`、`Z.ZDB2.FileEncoder`、`Z.ZDB2.Thread.Queue`、`Z.ZDB.*_LIB`、`Z.Delphi.JsonDataObjects` 等。
- **代码语义**：除统一改名与上述 1 处 `PtrUInt→NativeUInt` 外，PRP 不改变任何逻辑；demo 中引用旧单元名的界面文案与注释也已同步改为 `GW.*`。

---

## 11. 授权与法律风险自评清单（使用前必读）

> 本节是帮助使用者自行评估风险的信息清单，**不是法律意见，也不构成任何权利无瑕疵担保**。

**算法与著作权**

- [x] `src/`（`GW.DrawEngine.*`、`GW.MemoryRaster.CVTOOL.*`、`GW.Nav.*`、`GW.RULE.*`、`GW.Sound.*`、`GW.ZDB2.Raster.*`）、`demos/`、`docs/`、`source-data/` 与文档为作者老张（PassByYou888）原创或整理，根许可 **GPL-3.0-or-later**。其中 `GW.MemoryRaster.CVTOOL.*` 的 60 个单元有 57 个文件头引用 OpenCV `modules/...` 或标注 `Ported from`，相关部分适用 OpenCV 4.x **Apache-2.0**（早期 3.x BSD-3-Clause），不能声称为完全独立重写。
- [x] `src/` 中不是作者纯原创的部分已逐项披露：[`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md) 列明 AGG 2.4 / AggPasMod、pascal_jls（MIT）、CharLS 参考（BSD-3-Clause）、IJG、libwebp 派生（BSD-3-Clause）、FFmpeg HEVC 派生（LGPL-2.1-or-later）、Fev H.264（GPL-3.0-or-later）、libopus 1.5.2（BSD-3-Clause）、miniaudio 上游（Unlicense/MIT-0）、JsonDataObjects（MIT）、mbed TLS Blowfish（Apache-2.0）、FastMD5（MPL-2.0 或 LGPL-3.0-or-later）等，许可全文在 [`LICENSES/`](LICENSES/)。
- [!] **历史 AES / Int128 尚未清零**：`dep/Z.AES.pas` 与 `dep/Z.Int128.pas` 仍保留 EldoS / Alexander Ionov 与 eStreamSoftware/delphi-int128 的历史来源注释，尚未替换为洁净重写实现；按历史归属保留说明并列为残余合规风险。
- [x] 第三方来源还包括 OpenCV（OpenCV 4.x Apache-2.0，CVTool 57 个单元引用源码路径）、ALGLIB（如适用，GPL-2.0-or-later）、NLopt（MIT + Luksan LGPL-2.1-or-later）；相关许可全文与修改声明应在分发前核对并保留。
- [x] **未完全清零的残余边界**（见 `THIRD_PARTY_NOTICES.md` §2）：① 内置位图字体 `MemoryRaster_*Font.RES` / `GW.MemoryRaster.Font*.inc` 的原始字体许可未留档；② `dep/Z.Cipher.imp_TSerpent.inc` 等 Serpent/Twofish/MARS 参考实现提示；③ 标准编解码专利（见下）。

**第三方组件许可**

- [x] 所有能核实的第三方许可（LGPL-2.1-or-later、LGPL-3.0-or-later、MIT、BSD-3-Clause、Apache-2.0、IJG、AGG 2.4、Unlicense/MIT-0）均与 GPL-3.0-or-later 兼容，全文随附。
- [x] **`src/bass32.dll`、`src/bass64.dll`、`src/libbass.a/.so/.dylib` 为 un4seen 专有 BASS 二进制，不受 GPL 覆盖**，仅作可选后端；不接受其专有许可者可删除这些二进制，改用纯 Pascal 的 `GW.MiniAudio.*`。

**编解码专利**

- [x] H.264/AVC、H.265/HEVC、AAC、MP3 涉及独立于版权的专利池（Access Advance、Via LA 等），**GPL 不授予专利许可**；商业分发/使用前请自行做专利与 FTO 评估。Opus、FLAC 设计为免版税开放标准，但专利具有地域性和时效性，不作保证。

**无担保**

- [x] 本仓库按 GPLv3「现样提供」，不附带任何明示或默示担保（见 `LICENSE` 第 15–17 条）。

**4 步快速自评**

1. 你是**个人学习 / 研究 / 非商业分发**吗？→ GPL 义务容易满足：保留版权与许可声明、衍生作品同样 GPL-3.0-or-later 开源即可。
2. 你要**商业分发闭源产品**吗？→ GPL-3.0-or-later 要求整体开源；或联系作者另行取得商业许可（注意 BASS 二进制与编解码专利不在此列）。
3. 你要**分发 H.264/H.265/AAC/MP3 编解码**吗？→ 另行评估相应专利池许可。
4. 你删掉 BASS 二进制、替换内置字体、避开 Serpent 等存疑算法了吗？→ 如果做了，残余风险显著降低；没做，请保留上述披露并自行评估。

---

## 12. 算法、著作权、专利与许可说明

- **算法**：渲染引擎为作者自研的 2D/3D 即时绘制管线（无 GPU 着色器依赖，纯 CPU 光栅化 + FMX/LCL 位图呈现，可选 OpenGL 接口）；图表、UI、CV 工具箱、寻路（A*/流场/队形/转向）、规则引擎均为作者编写或按公开论文/规范实现。H.264、H.265、MP3、AAC、FLAC、Opus 为公开标准，本仓库为独立纯 Pascal 实现（其中 H.265 部分表与参考行为派生自 FFmpeg LGPL 代码，H.264 含 Fev GPL 代码，Opus 为 libopus 1.5.2 的 Pascal 移植）。
- **著作权**：Copyright (C) 2026 老张 (PassByYou888) 及各自第三方版权人（见 `THIRD_PARTY_NOTICES.md`）。
- **专利**：见 §11「编解码专利」；本仓库不提供任何专利授权或 FTO 分析。
- **许可**：GPL-3.0-or-later（根 `LICENSE`，带项目归属头）+ 第三方许可全文（`LICENSES/`）。

---

## 14. 已知限制与未纳入项

- **验证范围**：仅 Windows x64 编译验证（Delphi 37 + FPC 3.2.2/Lazarus 4.8），未逐台运行 demo，Linux/macOS 未实测；`GW.MiniAudio.Backend.ALSA/CoreAudio` 等跨平台后端代码已随源码提供但未验证。
- **BASS**：`GW.Sound.Bass.*` 需要 `bass*.dll`/`libbass.*` 在运行路径中，且受 un4seen 专有许可约束；不想用时改用 `GW.Sound.MiniAudio`。
- **H.265**：仅帧内 IRAP 子集（8-bit 4:2:0），非完整 HEVC 编码器。
- **未纳入的 demo / 单元**：ZDB2 业务 DataSet 演示 42 台、Learn 机器学习实验台 12 台、Delphi 版 MP3_Demo 6 台（原因见 §8）；`src/ZDrawEngineLCLOpenGL.pas` 包注册桩无引用已剔除；`demos/` 下 `*/media/*.png`（25 个）是 UI demo 的运行期素材，不是截图。
- **改名后剔除的 2 个悬空单元**：`GW.DrawEngine.Chart.Learn.pas`（uses `Z.Learn`、`Z.Learn.KDTree`、`Z.Learn.KM`、`Z.Learn.Survival`、`Z.Learn.Type_LIB`、`Z.Industry.Common`、`Z.Industry.SPC`，即闭包外 `<core-lib>\Learn` 库）与 `GW.DrawEngine.Chart.ScriptBoard.pas`（uses Chart.Learn）。这两个单元不被任何其它 `src` 单元或 demo 引用，445 台 demo 的两次全量编译从未编译到它们；为避免用户直接 uses 时缺少 `Z.Learn` 单元，已从发布树删除（`source-data/pascal-unit-rewriter/job.json` 中仍保留它们的两条映射，属改名历史）。
- **截图**：从 `<demos>`/Q: 两盘 suite 的 `Binary/` 目录共两千余张 demo 运行输出中，精选了 **91 张**代表性截图（q50 JPG，源 PNG 合计 20,518,964 B → JPG 合计 7,069,145 B）展示于文末；其余输出未随仓库分发。
- **内置字体**：见 §11 残余边界。

---

## 13. 相关项目：Z 系技术体系

zGameWare 是 Z 系生态在**游戏与多媒体引擎**方向的集成仓库。同体系其它仓库**没有强制代码依赖**、可各自单独使用，但技术上同属一个整体：

- **音视频应用框架（上层，集结编解码库）**
  - **[Z-MediaKit](https://github.com/PassByYou888/Z-MediaKit)** —— 纯 Pascal 音视频容器、播放与流媒体框架（MP4/MKV/FLAC、RTSP/RTMP、原生播放器）。
  - **[MiniAudioPortPascal](https://github.com/PassByYou888/MiniAudioPortPascal)** —— 应用级 Pascal 音频框架：MP3 / AAC / FLAC / Opus 四个音频库 + MiniAudio 引擎、播放采集、混音与空间音效，统一 `MA.*` 命名空间。
- **基础视频支持库**
  - **[Z-H264](https://github.com/PassByYou888/Z-H264)** —— 纯 Pascal H.264 Baseline 编解码库（GPL-3.0-or-later）。
  - **[Z-H265](https://github.com/PassByYou888/Z-H265)** —— 纯 Pascal H.265/HEVC 帧内 IRAP 编解码库（GPL-3.0-or-later）。
- **基础音频支持库**
  - **[Z-MP3](https://github.com/PassByYou888/Z-MP3)**、**[Z-AAC](https://github.com/PassByYou888/Z-AAC)**、**[Z-Flac](https://github.com/PassByYou888/Z-Flac)**、**[Z-Opus](https://github.com/PassByYou888/Z-Opus)** —— 四个互不依赖的纯 Pascal 音频编解码库（独立仓库按 MIT 发布）。
- **构建工具**：**[Z-PasMake / pmmake](https://github.com/PassByYou888/Z-PasMake)** —— 为本仓库 445 台 demo 生成并驱动 `.dpi`/`.lpi` 构建。
- **可选外部运行时**：**[FFMPEG-9.0.2-ForPascal](https://github.com/PassByYou888/FFMPEG-9.0.2-ForPascal)** —— FFmpeg 9.0.2 的 Pascal 动态绑定与预编译库（本仓库不包含）。

**本仓库在体系中的位置**：zGameWare 是**游戏 / 图形 / 多媒体的应用级统一出口**。它把 [Z-H264](https://github.com/PassByYou888/Z-H264)（`GW.h264.*`）、[Z-H265](https://github.com/PassByYou888/Z-H265)（`GW.h265.*`）与 [Z-MP3](https://github.com/PassByYou888/Z-MP3)（`GW.MP3.*`）、[Z-AAC](https://github.com/PassByYou888/Z-AAC)（`GW.AAC.*`）、[Z-Flac](https://github.com/PassByYou888/Z-Flac)（`GW.FLAC.*`）、[Z-Opus](https://github.com/PassByYou888/Z-Opus)（`GW.Opus.*`）以及 [MiniAudioPortPascal](https://github.com/PassByYou888/MiniAudioPortPascal) 的引擎层（`GW.MiniAudio.*`）集结到 `src/`，再叠加自研的渲染引擎、UI、Chart、CVTool、寻路与游戏规则引擎，并通过 `GW.Sound` 统一发声；`dep/` 则保留整套 Z 底座。音视频方向如需容器/推流/播放器可配合 [Z-MediaKit](https://github.com/PassByYou888/Z-MediaKit)；纯音频应用可配合 [MiniAudioPortPascal](https://github.com/PassByYou888/MiniAudioPortPascal)。

---

## 技术体系构成

按项目源码文件归类：

- 游戏世界与运行时体系（S19）
- 渲染与图形体系（S09）
- 音频编解码与语音体系（S16）
- H.264 视频编解码体系（S13）
- H.265 / HEVC 视频编解码体系（S14）
- 规则与专家系统体系（S12）
- 基础库体系（S01）

---

## 代码量统计

- 代码行（非空、非注释）：727,727 行
- 物理行：915,268 行
- 代码文件：1,750 个
- 语言构成：Pascal 724,097 行（99.5%）；ASM 3,458 行（0.5%）；Shell/Bat/PS 172 行（0.0%）
- 统计口径：代码行为非空且非注释行，不统计二进制、窗体与工程描述文件。

---

## AI 重生成成本假设估算

> 说明：本仓库代码不一定是全部由 AI 生成，很多可能由人工编写；以下仅为“如果本项目全部代码由 AI 从零重新生成”的假设性估算，不代表实际发生费用。价格按 2026 年 12 月 API 标价（1 美元 ≈ 7.1 元人民币）；假设白天工作（不使用 DeepSeek 夜间空闲折扣），按统计学估算，平均每个项目会失败 3 次以上；这里按 3 次失败保守计算（1 次成功 + 3 次失败重试，共 4 次尝试），每轮尝试按源码 token 的输入 5 倍、输出 2 倍计算，不含缓存与 Batch 折扣。
>
> 所有项目都不是凭空造出来的，而是在反反复复的失败、跌倒与重试中不断尝试做出来的，这也是 AI 智能体开发项目的常态。在智能体与 AI 时代普及之前，作者经常推翻自己的设计与架构；每一次推翻都是一次进步，每一次推翻也都是从头再来。大家可以从 ZServer4D，以及从 ZNet 到 ZNetV2 等项目的演进中看到这种蛛丝马迹。

- 源码规模：约 8,995,089 tokens（按 3.34 字符/token 抽样换算）
- 假设 token 消耗：输入约 179,901,780 tokens、输出约 71,960,712 tokens
- DeepSeek（deepseek-v4-pro 白天价）：约 ¥3,562（$502）
- Claude（Claude Sonnet 5.5/5.6）：约 ¥7,664（$1,079）
- GPT（GPT-6.2 Sol）：约 ¥7,664（$1,079）

---

## 截图图库（91 张，Delphi / Lazarus 实拍）

> 以下全部图片来自本仓库 demo 在 Windows 上实际运行的输出（原始 PNG 由 `<docs-kb>\_tools\png2jpg` 的 MemoryRaster 版转换器转为 q50 JPG），按「Delphi 渲染 → Lazarus 渲染 → Chart → CVTool → Nav → 视频编解码 → 音频」顺序排列；每张图上方一行说明它来自哪个 demo、做什么用。

### 渲染引擎与 UI 体系（Render_Demo） — Delphi 实拍（19 张）

1. 217 图元语言：直线、矩形、圆、路径、渐变等基础绘制图元的综合板

   ![delphi_render_217_PrimitiveLanguage](demos/screenshots/delphi_render_217_PrimitiveLanguage.jpg)

2. 218 排版与字体渲染：字号、字距、对齐、描边文字

   ![delphi_render_218_Typography](demos/screenshots/delphi_render_218_Typography.jpg)

3. 219 矢量路径：填充、描边、连接与端点

   ![delphi_render_219_VectorPaths](demos/screenshots/delphi_render_219_VectorPaths.jpg)

4. 220 位图纹理：采样、变换与混合

   ![delphi_render_220_RasterTextures](demos/screenshots/delphi_render_220_RasterTextures.jpg)

5. 221 相机变换：平移、缩放、旋转与坐标映射

   ![delphi_render_221_CameraTransform](demos/screenshots/delphi_render_221_CameraTransform.jpg)

6. 224 直接合成：混色模式与 Alpha 合成

   ![delphi_render_224_DirectComposite](demos/screenshots/delphi_render_224_DirectComposite.jpg)

7. 225 现代 UI 海报：用渲染引擎直接排版绘制

   ![delphi_render_225_UIPoster](demos/screenshots/delphi_render_225_UIPoster.jpg)

8. 230 万花筒：镜像对称图案

   ![delphi_render_230_Kaleidoscope](demos/screenshots/delphi_render_230_Kaleidoscope.jpg)

9. 234 线框圆环体：3D 投影与线框渲染

   ![delphi_render_234_WireframeTorus](demos/screenshots/delphi_render_234_WireframeTorus.jpg)

10. 237 曼陀罗：对称图案生成

   ![delphi_render_237_Mandala](demos/screenshots/delphi_render_237_Mandala.jpg)

11. 241 焦散效果：水体折射风格的程序纹理

   ![delphi_render_241_Caustics](demos/screenshots/delphi_render_241_Caustics.jpg)

12. 245 大理石：噪声程序纹理

   ![delphi_render_245_Marble](demos/screenshots/delphi_render_245_Marble.jpg)

13. 256 坐标空间：局部/世界/屏幕坐标系变换

   ![delphi_render_256_CoordinateSpaces](demos/screenshots/delphi_render_256_CoordinateSpaces.jpg)

14. 258 缩略联系表：批量渲染结果的拼贴总览

   ![delphi_render_258_ContactSheet](demos/screenshots/delphi_render_258_ContactSheet.jpg)

15. 309 地形：高度网格与着色

   ![delphi_render_309_Terrain](demos/screenshots/delphi_render_309_Terrain.jpg)

16. 316 Delaunay 三角剖分可视化

   ![delphi_render_316_Delaunay](demos/screenshots/delphi_render_316_Delaunay.jpg)

17. 322 3D 坐标实验台：坐标轴、投影与视角控制

   ![delphi_render_322_Coord3DLab](demos/screenshots/delphi_render_322_Coord3DLab.jpg)

18. 323 UI 窗口实验台：渲染引擎内置 UI 体系的窗口、面板与布局

   ![delphi_render_323_UIWindowLab](demos/screenshots/delphi_render_323_UIWindowLab.jpg)

19. 324 UI 控件库实验台：按钮、输入框、列表、下拉、弹层等控件

   ![delphi_render_324_UIWidgetLab](demos/screenshots/delphi_render_324_UIWidgetLab.jpg)

### 渲染引擎与 UI 体系（Render_Demo） — Lazarus/FPC 实拍（14 张）

20. Lazarus/FPC 版 217 图元语言（同一套引擎源码在 FPC 下的渲染结果）

   ![lazarus_render_217_PrimitiveLanguage](demos/screenshots/lazarus_render_217_PrimitiveLanguage.jpg)

21. 222 粒子场：大量粒子运动与叠加

   ![lazarus_render_222_ParticleField](demos/screenshots/lazarus_render_222_ParticleField.jpg)

22. Lazarus/FPC 版 225 UI 海报

   ![lazarus_render_225_UIPoster](demos/screenshots/lazarus_render_225_UIPoster.jpg)

23. 227 Mandelbrot 集：分形计算与着色

   ![lazarus_render_227_MandelbrotSet](demos/screenshots/lazarus_render_227_MandelbrotSet.jpg)

24. 231 Voronoi 单元：距离场与单元着色

   ![lazarus_render_231_VoronoiCells](demos/screenshots/lazarus_render_231_VoronoiCells.jpg)

25. 235 等距城市：等轴测场景绘制

   ![lazarus_render_235_IsometricCity](demos/screenshots/lazarus_render_235_IsometricCity.jpg)

26. 239 隧道：透视隧道效果

   ![lazarus_render_239_Tunnel](demos/screenshots/lazarus_render_239_Tunnel.jpg)

27. 244 体积光：放射光束效果

   ![lazarus_render_244_GodRays](demos/screenshots/lazarus_render_244_GodRays.jpg)

28. 257 文本矩阵：字符网格排版与变换

   ![lazarus_render_257_TextMatrix](demos/screenshots/lazarus_render_257_TextMatrix.jpg)

29. 263 旋转几何实验台：旋转、投影与角度计算

   ![lazarus_render_263_RotationLab](demos/screenshots/lazarus_render_263_RotationLab.jpg)

30. 277 运动块实验台：块匹配运动估计可视化

   ![lazarus_render_277_MotionBlockLab](demos/screenshots/lazarus_render_277_MotionBlockLab.jpg)

31. 302 频谱实验台：信号频谱可视化

   ![lazarus_render_302_SpectrumLab](demos/screenshots/lazarus_render_302_SpectrumLab.jpg)

32. 308 布料实验台：质点弹簧布料模拟

   ![lazarus_render_308_ClothLab](demos/screenshots/lazarus_render_308_ClothLab.jpg)

33. 325 3D 场景舞台：3D 节点场景与相机

   ![lazarus_render_325_Scene3DStage](demos/screenshots/lazarus_render_325_Scene3DStage.jpg)

### Chart 图表与 ScriptChart 脚本（Chart_Demo） — Delphi 实拍（8 张）

34. 280 图表总览：折线、柱状、饼图、散点等图表类型一览

   ![delphi_chart_280_Overview](demos/screenshots/delphi_chart_280_Overview.jpg)

35. 282 分布图：直方图、箱线、密度等统计图表

   ![delphi_chart_282_Distribution](demos/screenshots/delphi_chart_282_Distribution.jpg)

36. 284 金融图表：K 线 / 蜡烛图与成交量

   ![delphi_chart_284_Financial](demos/screenshots/delphi_chart_284_Financial.jpg)

37. 285 仪表盘：多图表组合看板

   ![delphi_chart_285_Dashboard](demos/screenshots/delphi_chart_285_Dashboard.jpg)

38. 289 3D 实体图表：柱体、饼块等 3D 实体

   ![delphi_chart_289_Solid3D](demos/screenshots/delphi_chart_289_Solid3D.jpg)

39. 292 3D 图表特效：光照、阴影与透视

   ![delphi_chart_292_Effects3D](demos/screenshots/delphi_chart_292_Effects3D.jpg)

40. 296 ScriptChart 图表脚本总览：用脚本声明图表与流程图

   ![delphi_chart_296_ScriptChart_Overview](demos/screenshots/delphi_chart_296_ScriptChart_Overview.jpg)

41. 296 ScriptChart 脚本示例：管线方块流程图（Learn 脚本渲染）

   ![delphi_chart_296_ScriptChart_pipeline_block](demos/screenshots/delphi_chart_296_ScriptChart_pipeline_block.jpg)

### Chart 图表与 ScriptChart 脚本（Chart_Demo） — Lazarus/FPC 实拍（4 张）

42. Lazarus/FPC 版 280 图表总览

   ![lazarus_chart_280_Overview](demos/screenshots/lazarus_chart_280_Overview.jpg)

43. 288 分析实验台：多序列、标注与交互式图表

   ![lazarus_chart_288_AnalyticsLab](demos/screenshots/lazarus_chart_288_AnalyticsLab.jpg)

44. 290 3D 景深图表：带深度排序的 3D 图表

   ![lazarus_chart_290_Depth3D](demos/screenshots/lazarus_chart_290_Depth3D.jpg)

45. 297 图表相机实验台：3D 图表相机与视角控制

   ![lazarus_chart_297_CameraLab](demos/screenshots/lazarus_chart_297_CameraLab.jpg)

### CVTool 计算机视觉工具箱（CVTool_Demo） — Delphi 实拍（8 张）

46. 601 CV 工具总览：图像处理与计算机视觉能力一览

   ![delphi_cvtool_601_Overview](demos/screenshots/delphi_cvtool_601_Overview.jpg)

47. 603 滤波器：卷积核、模糊、锐化、去噪

   ![delphi_cvtool_603_Filters](demos/screenshots/delphi_cvtool_603_Filters.jpg)

48. 604 边缘检测：Sobel/Canny/Laplacian 等

   ![delphi_cvtool_604_Edges](demos/screenshots/delphi_cvtool_604_Edges.jpg)

49. 605 形态学：腐蚀、膨胀、开闭运算与骨架

   ![delphi_cvtool_605_Morphology](demos/screenshots/delphi_cvtool_605_Morphology.jpg)

50. 607 几何测量：轮廓、凸包、最小外接矩形与拟合

   ![delphi_cvtool_607_Geometry](demos/screenshots/delphi_cvtool_607_Geometry.jpg)

51. 610 SIFT/SURF 特征：关键点检测与描述子匹配

   ![delphi_cvtool_610_SiftSurf](demos/screenshots/delphi_cvtool_610_SiftSurf.jpg)

52. 611 霍夫变换：直线与圆检测

   ![delphi_cvtool_611_Hough](demos/screenshots/delphi_cvtool_611_Hough.jpg)

53. 612 模板匹配：归一化相关与多尺度匹配

   ![delphi_cvtool_612_TemplateMatch](demos/screenshots/delphi_cvtool_612_TemplateMatch.jpg)

### CVTool 计算机视觉工具箱（CVTool_Demo） — Lazarus/FPC 实拍（6 张）

54. Lazarus/FPC 版 601 CV 工具总览

   ![lazarus_cvtool_601_Overview](demos/screenshots/lazarus_cvtool_601_Overview.jpg)

55. 602 灰度与阈值：灰度化、Otsu/自适应阈值

   ![lazarus_cvtool_602_GrayThreshold](demos/screenshots/lazarus_cvtool_602_GrayThreshold.jpg)

56. Lazarus/FPC 版 607 几何测量

   ![lazarus_cvtool_607_Geometry](demos/screenshots/lazarus_cvtool_607_Geometry.jpg)

57. 608 角点检测：Harris/Shi-Tomasi/FAST 等

   ![lazarus_cvtool_608_Corners](demos/screenshots/lazarus_cvtool_608_Corners.jpg)

58. 615 MSER / 斑点 / HOG：区域检测与梯度方向特征

   ![lazarus_cvtool_615_MserBlobHog](demos/screenshots/lazarus_cvtool_615_MserBlobHog.jpg)

59. 678 翻转与轴向变换：镜像、旋转、转置

   ![lazarus_cvtool_678_FlipAxis](demos/screenshots/lazarus_cvtool_678_FlipAxis.jpg)

### Nav 寻路与编队（Nav_Demo） — Lazarus/FPC 实拍（6 张）

60. 401 寻路：A* 网格寻路与路径平滑的可视化界面

   ![lazarus_nav_401_PathFinding](demos/screenshots/lazarus_nav_401_PathFinding.jpg)

61. 402 流场寻路：势场 / 流场生成与多单位导航

   ![lazarus_nav_402_FlowField](demos/screenshots/lazarus_nav_402_FlowField.jpg)

62. 403 队形：楔形、方阵、散开等编队布局

   ![lazarus_nav_403_Formation](demos/screenshots/lazarus_nav_403_Formation.jpg)

63. 404 编队行进：群体沿路径行军与到达判定

   ![lazarus_nav_404_GroupMarch](demos/screenshots/lazarus_nav_404_GroupMarch.jpg)

64. 405 生物转向：转向行为（抵达、避开、分散、重定向）

   ![lazarus_nav_405_BioSteering](demos/screenshots/lazarus_nav_405_BioSteering.jpg)

65. 406 场景持久化：导航场景编辑、保存/加载与恢复

   ![lazarus_nav_406_ScenePersist](demos/screenshots/lazarus_nav_406_ScenePersist.jpg)

### H.264 视频编解码（h264_demo） — Lazarus/FPC 实拍（3 张）

66. H.264 读写实验台：用 GW.h264 读/写 H.264 码流

   ![lazarus_h264_001_ReaderWriterLab](demos/screenshots/lazarus_h264_001_ReaderWriterLab.jpg)

67. H.264 编码实验台：编码参数与重建画面对比

   ![lazarus_h264_002_EncoderLab](demos/screenshots/lazarus_h264_002_EncoderLab.jpg)

68. H.264 解码实验台：逐帧解码与显示

   ![lazarus_h264_003_DecoderLab](demos/screenshots/lazarus_h264_003_DecoderLab.jpg)

### H.265 视频编解码（h265_demo） — Lazarus/FPC 实拍（3 张）

69. H.265 读写实验台：用 GW.h265 读/写 HEVC 码流

   ![lazarus_h265_001_ReaderWriterLab](demos/screenshots/lazarus_h265_001_ReaderWriterLab.jpg)

70. H.265 编码实验台：HEVC 子集编码

   ![lazarus_h265_002_EncoderLab](demos/screenshots/lazarus_h265_002_EncoderLab.jpg)

71. H.265 解码实验台：HEVC 解码与显示

   ![lazarus_h265_003_DecoderLab](demos/screenshots/lazarus_h265_003_DecoderLab.jpg)

### MiniAudio 音频引擎（MiniAudio_Demo） — Lazarus/FPC 实拍（5 张）

72. MiniAudio 演示中心：各音频演示入口

   ![lazarus_miniaudio_950_DemoCenter](demos/screenshots/lazarus_miniaudio_950_DemoCenter.jpg)

73. MiniAudio 入门：设备初始化、播放与停表

   ![lazarus_miniaudio_951_Hello](demos/screenshots/lazarus_miniaudio_951_Hello.jpg)

74. MiniAudio 播放器：解码 + 播放 + 进度控制

   ![lazarus_miniaudio_952_Player](demos/screenshots/lazarus_miniaudio_952_Player.jpg)

75. MiniAudio 合成器：波形发生与音色

   ![lazarus_miniaudio_953_Synth](demos/screenshots/lazarus_miniaudio_953_Synth.jpg)

76. MiniAudio 空间音频：声像定位与空间化

   ![lazarus_miniaudio_954_Spatial](demos/screenshots/lazarus_miniaudio_954_Spatial.jpg)

### MP3 编解码（MP3_Demo） — Delphi 实拍（6 张）

77. MP3 入门（Delphi）：最小可用编解码示例

   ![delphi_mp3_990_HelloWorld](demos/screenshots/delphi_mp3_990_HelloWorld.jpg)

78. MP3 编码：PCM → MP3，码率与质量设置

   ![delphi_mp3_991_Encode](demos/screenshots/delphi_mp3_991_Encode.jpg)

79. MP3 解码：MP3 → PCM 与波形显示

   ![delphi_mp3_992_Decode](demos/screenshots/delphi_mp3_992_Decode.jpg)

80. MP3 批量处理：目录批量编码/解码

   ![delphi_mp3_993_Batch](demos/screenshots/delphi_mp3_993_Batch.jpg)

81. MP3 SIMD 实验台：SSE2 加速路径验证

   ![delphi_mp3_994_SimdLab](demos/screenshots/delphi_mp3_994_SimdLab.jpg)

82. MP3 码率曲线：不同码率下的码流大小与质量

   ![delphi_mp3_995_BitrateCurve](demos/screenshots/delphi_mp3_995_BitrateCurve.jpg)

### AAC 编解码（aac_demo） — Lazarus/FPC 实拍（4 张）

83. AAC 入门：AAC-LC 编解码最小示例

   ![lazarus_aac_996_HelloWorld](demos/screenshots/lazarus_aac_996_HelloWorld.jpg)

84. AAC 编码：PCM → AAC（ADTS/M4A）

   ![lazarus_aac_997_Encode](demos/screenshots/lazarus_aac_997_Encode.jpg)

85. AAC 解码：AAC → PCM

   ![lazarus_aac_998_Decode](demos/screenshots/lazarus_aac_998_Decode.jpg)

86. AAC 探测：码流参数与帧信息分析

   ![lazarus_aac_999_Probe](demos/screenshots/lazarus_aac_999_Probe.jpg)

### FLAC 无损编解码（flac_demo） — Lazarus/FPC 实拍（4 张）

87. FLAC 入门：无损编解码最小示例

   ![lazarus_flac_990_HelloWorld](demos/screenshots/lazarus_flac_990_HelloWorld.jpg)

88. FLAC 编码：PCM → FLAC 与元数据写入

   ![lazarus_flac_991_Encode](demos/screenshots/lazarus_flac_991_Encode.jpg)

89. FLAC 解码：FLAC → PCM 与位精确校验

   ![lazarus_flac_992_Decode](demos/screenshots/lazarus_flac_992_Decode.jpg)

90. FLAC 压缩级别实验台：0–8 级压缩率与耗时

   ![lazarus_flac_993_LevelLab](demos/screenshots/lazarus_flac_993_LevelLab.jpg)

### Opus 编解码（Opus_demo） — Lazarus/FPC 实拍（1 张）

91. Opus 工作室：CELT 编解码与 Ogg 封装演示

   ![lazarus_opus_990_Studio](demos/screenshots/lazarus_opus_990_Studio.jpg)

---

## 15. 作者

**老张（PassByYou888）** —— 纯 Pascal 的长期实践者，Z 系开源技术栈（Z-MediaKit、Z-H264、Z-H265、Z-MP3、Z-AAC、Z-Flac、Z-Opus、MiniAudioPortPascal、Z-PasMake、zGameWare）作者。

- GitHub: <https://github.com/PassByYou888>
- 问题与建议：欢迎在 GitHub Issues 反馈；Pull Request 请保持 GPL-3.0-or-later 兼容。
- 致谢：AGG / AggPasMod（Maxim Shemanarev、Milan Marusinec、Christian-W. Budde）、pascal_jls（zekiguven）、CharLS、IJG（Thomas G. Lane）、libwebp（Google）、FFmpeg、Fev H.264（David Pethes）、libopus（Xiph.Org 等）、miniaudio（mackron）、JsonDataObjects（Andreas Hausladen）、mbed TLS（ARM）、FastMD5（Peter Sawatzki / Ritlabs / Maxim Masiutin）。
