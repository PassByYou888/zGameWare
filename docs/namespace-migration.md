# 命名空间与迁移（`Z.*` → `GW.*`）

## 规则

- `src/`：524 个引擎文件（442 `.pas` + 82 `.inc`）经 PRP 从 `Z.*` 改名为 `GW.*`（此后因闭包外依赖剔除 `Chart.Learn`、`Chart.ScriptBoard` 2 个单元，现树为 522 个 `GW.*` 文件：440 `.pas` + 82 `.inc`），如 `Z.DrawEngine.pas` → `GW.DrawEngine.pas`、`Z.DrawEngine.UI.Window.pas` → `GW.DrawEngine.UI.Window.pas`、`Z.h264.Encoder.pas` → `GW.h264.Encoder.pas`、`Z.MemoryRaster.CVTOOL.Base.pas` → `GW.MemoryRaster.CVTOOL.Base.pas`。
- `dep/`：97 个共享 Z 底座文件**保留 `Z.*` 原名**（`Z.Core`、`Z.ZDB2`、`Z.Json`、`Z.MD5`、`Z.Cipher`、`Z.AES`、`Z.Int128`、`Z.Geometry*` …），它们属于整个 Z 系共享底座，改名会破坏与其它 Z 系仓库的同源关系。
- 引用写法：引擎单元 `uses GW.DrawEngine, GW.MemoryRaster, GW.MP3;`；底座单元 `uses Z.Core, Z.PascalStrings;`。
- 每个 `GW.*` 单元仍以 `{$I ..\dep\Z.Define.inc}` 引用共享编译开关；同目录 include 写成 `{$I GW.xxx.inc}`。

## 改名流水线（PascalUnitRewriteTool）

1. `source-data/pascal-unit-rewriter/job.json`：524 条 Unit 映射（`src\Z.*.pas` / `.inc` → `GW.*`），`symbols=[]`，`custom=[]`。
2. `PascalRewriteModelCli.exe validate --spec job.json` → `VALIDATION_OK`；`PascalRewriteModelCli.exe build --spec job.json` → `BUILD_OK`，产出 `zGameWare.OX2`（工作区）与 `zGameWare_Model.OX2`（执行模型：Unit 524 / Pattern 0 / Custom 0）。
3. `PRP.exe -M:zGameWare_Model.OX2 -D:<干净副本>`：改名 524 个文件并重写所有 `uses` / `include` 引用（日志约 70 秒，结尾 `done.`）。
4. PRP 已顺带改写了部分 demo 中的 `uses`（`GW.DrawEngine` 出现在 282 个 demo 文件中）；剩余 demo 引用由一次性脚本按同一映射补齐（441 个文件、681 处，最长优先匹配），最后全仓（`src` + `dep` + `demos`）复查旧引擎名残留为 **0**。

改名不改逻辑：除统一改名外，全树唯一的手工代码改动是 `src/GW.DrawEngine.UI.Window.pas` 第 903 行附近的 `PtrUInt(...)` → `NativeUInt(...)`（Delphi 37 不认识 `PtrUInt`），这处改动在母体上完成并重新导出。

## 快速对照表（按模块前缀）

| 旧（Z 系母体） | 新（本仓库） |
| --- | --- |
| `Z.Agg.*` | `GW.Agg.*` |
| `Z.MemoryRaster.*`（含 `Z.MemoryRaster.CVTOOL.*`） | `GW.MemoryRaster.*` |
| `Z.JLS.*` | `GW.JLS.*` |
| `Z.DrawEngine.*`（含 UI、Chart、ScriptChart、FMX/VCL/LCL 接口、H264/H265 显示） | `GW.DrawEngine.*` |
| `Z.h264.*` | `GW.h264.*` |
| `Z.h265.*` | `GW.h265.*` |
| `Z.MP3.*` | `GW.MP3.*` |
| `Z.AAC.*` | `GW.AAC.*` |
| `Z.FLAC.*` | `GW.FLAC.*` |
| `Z.Opus.*` | `GW.Opus.*` |
| `Z.MiniAudio.*` | `GW.MiniAudio.*` |
| `Z.Sound.*` | `GW.Sound.*` |
| `Z.Nav.*` | `GW.Nav.*` |
| `Z.RULE.*` | `GW.RULE.*` |
| `Z.ZDB2.Raster.pas` | `GW.ZDB2.Raster.pas` |
| `Z.Core`、`Z.PascalStrings`、`Z.UnicodeMixedLib`、`Z.Json`、`Z.ZDB2`、`Z.ZDB`、`Z.Cipher`、`Z.MD5`、`Z.AES`、`Z.Int128`、`Z.Geometry*`、`Z.Cadencer` … | **不变**（在 `dep/`） |

完整的 524 条映射请直接看 [`../source-data/pascal-unit-rewriter/job.json`](../source-data/pascal-unit-rewriter/job.json)。

## 迁移自己的工程

1. 全局替换旧单元前缀 → `GW.*`（上表）；`dep` 单元（`Z.Core` 等）保持原样。
2. 把 `src` 与 `dep` 加入工程搜索路径。
3. 若代码里通过 `uses Z.DrawEngine` 之类显式引用，可使用 `source-data/pascal-unit-rewriter/job.json` 的 `source` → `target` 做一次精确替换；对注释、界面字符串里的旧名替换不影响语义。