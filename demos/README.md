# demos —— 445 台演示工程

本目录是 zGameWare 引擎的演示工程全集：**Delphi 203 台 + Lazarus/FPC 242 台**，全部随仓库提交了工程文件（`.dproj` / `.lpi`），全部使用相对路径引用仓库根的 `src/` 与 `dep/`，不依赖任何构建产物。每台 demo 都对应 `src/` 中的一组 `GW.*` 单元，既是最小用法示例，也是改名的回归验证载体（两次全量编译 203/203、242/242 全绿）。

## 目录结构

- `demos/pmmake.pms` — PascalMake 工程脚本：pmmake demos\pmmake.pms 可重新生成全部 .dproj / .lpi
- `demos/delphi` — 203 台 Delphi 工程（每台一个目录：.dpr + .dproj + .fmx/.dfm + .res + .pas）
- `demos/delphi/Common` — Delphi 侧共享单元（如 Z.Busy、Z.Err、_MP3_Demo_Common 等，由部分 demo 引用）
- `demos/lazarus` — 242 台 Lazarus/FPC 工程（每台一个目录：.lpr + .lpi + .lfm + .res + .pas）
- `demos/lazarus/Common` — Lazarus 侧共享单元
- `demos/screenshots` — 91 张 demo 实拍截图（q50 JPG，已带说明嵌入根 README 图库）

demo 目录名即 `_编号_短名`，编号保留母体 suite 的原始编号（例如 `_217_PrimitiveLanguage`、`_601_CvTool_Overview`、`_951_MiniAudioHello`）。

## 套件清单

| suite（母体来源） | Delphi | Lazarus | 编号段 | 内容 |
| --- | --- | --- | --- | --- |
| Render_Demo（`<demos>`、`<demos>`） | 101 | 112 | `_217`–`_325` | 渲染引擎全景：图元语言、排版、矢量路径、纹理、相机、粒子、分形、光照、3D、场景节点、运动估计、图像处理、Chart 交叉实验、UI 窗口/控件实验台（`_323`、`_324`）等 |
| ZDB2_Demo 工具台（并入 Render 编号段） | 2 | 2 | `_1260`、`_1261` | `_1260_Fabric_Inspect_Demo`、`_1261_Doc_Import_Reconcile`（排障/文档导入核对工具台） |
| CVTool_Demo | 78 | 78 | `_601`–`_678` | CV 工具箱实验台：阈值、滤波、边缘、形态学、连通域、几何、角点、SIFT/SURF、Hough、模板匹配、光流、相机模型、二维码/条码等 |
| Chart_Demo | 17 | 18 | `_280`–`_297` | 图表引擎：总览、趋势、分布、分类器、金融蜡烛、仪表盘、主题、压力测试、分析台、3D 实体、景深 3D、2D/3D 特效、ScriptChart、相机实验台 |
| MiniAudio_Demo | 5 | 5 | `_950`–`_954` | 演示中心、Hello、播放器、合成器、空间音频 |
| MP3_Demo | — | 6 | `_990`–`_995` | HelloWorld、编码、解码、批量、SIMD 实验台、码率曲线 |
| aac_demo | — | 4 | `_996`–`_999` | HelloWorld、编码、解码、探测 |
| flac_demo | — | 4 | `_990`–`_993` | HelloWorld、编码、解码、压缩级别实验台 |
| h264_demo | — | 3 | `_001`–`_003` | 读写实验台、编码实验台、解码实验台 |
| h265_demo | — | 3 | `_001`–`_003` | 读写实验台、编码实验台、解码实验台 |
| Opus_demo | — | 1 | `_990` | Opus Studio |
| Nav_Demo | — | 6 | `_401`–`_406` | PathFinding、FlowField、Formation、GroupMarch、BioSteering、ScenePersist |
| **合计** | **203** | **242** | | **445 台** |

（Delphi 侧只有 Render / CVTool / Chart / MiniAudio 与 2 台 ZDB2 工具台，共 203 台；其余套件母体只提供 Lazarus 工程。）

## 构建

```powershell
# 整树（需要 pmmake.exe：https://github.com/PassByYou888/Z-PasMake）
pmmake --build-tree=demos\delphi  --jobs=6 --mode=Release
pmmake --build-tree=demos\lazarus --jobs=8 --mode=Release

# 单台
msbuild demos\delphi\_217_PrimitiveLanguage\_217_PrimitiveLanguage.dproj /p:Config=Release
lazbuild demos\lazarus\_217_PrimitiveLanguage\_217_PrimitiveLanguage.lpi
```

- 工程内搜索路径是相对路径：`..\..\..\src;..\..\..\dep;..\Common`（Delphi）与 `../../../src;../../../dep;Common`（Lazarus），所以整个仓库可以放在任意盘符/目录。
- 构建产物落在各 demo 自己的 `Temp/`、`Binary/`（`lib/`）目录，已被 `.gitignore` 忽略；整树构建峰值约 40 GB 磁盘。
- 重新生成工程文件：`pmmake demos\pmmake.pms`。

## 关于被剔除的 60 台 demo

首次基线编译中以下 demo 因依赖引擎闭包之外的 Z 子库或源缺陷失败，已从本目录删除（`pmmake.pms` 亦不含它们）：

| 被剔除 | 台数 | 原因 |
| --- | --- | --- |
| ZDB2 业务 DataSet 套件（`_1250_ZDB2_Components_Demo`、`_1251_ZDB2_Scale_Probe`、`_1252_ZDB2_Crash_Test`、`_1262`–`_1288` 等） | 21 × 2 端 = 42 | 依赖 `Z.ZDB2.DataSet.*` / `Z.ZDB2.Tool.CLI` 业务框架（`<core-lib>\ObjectData\ZDB2`），不在引擎闭包 |
| Learn 机器学习实验台（`_268_SpatialClusterLab`、`_269_SvmLab`、`_272_TspRouteLab`、`_273_PageRankLab`、`_274_DecisionTreeLab`、`_275_KMeansPaletteLab`） | 6 × 2 端 = 12 | 依赖 `<core-lib>\Learn` 库（188 文件 / 15 MB），不在引擎闭包 |
| Delphi 版 MP3_Demo（`_990`–`_995`，Delphi Demo 目录源） | 6 | 源码引用未定义的探测符号，基线即编译不过；Lazarus 版 6 台正常保留 |

## screenshots 与 media 的区分

- `demos/screenshots/`：**91 张**从母体 demo 运行输出精选的实拍截图（q50 JPG，约 6.74 MB），文件名 `<delphi|lazarus>_<suite>_<编号短名>.jpg`，全部在根 `README.md` / `README_en.md` 末尾图库中逐张说明。
- 部分 demo 目录内的 `media/*.png`（共 25 张）是这些程序**运行期读取的界面素材**，不是截图，请勿混淆。
- 本轮验证只做编译，未逐台运行 demo；仓库不含 `.exe` 等二进制构建产物。
