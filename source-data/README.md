# source-data — 构建与改名数据源

本目录公开 `zGameWare` 发布树实际使用过的两组原始数据源，供审计与复现。
**这些文件是构建记录，内容中保留了当时的 Windows 绝对路径（`<core-lib>\…`、`<repos>\…`、`<workspace>`），
请勿把它们当作相对路径脚本直接运行。**

## 1. `codebuilder/` — CodeBuilder 导出配置

| 文件 | 说明 |
| --- | --- |
| `zGameWare.code_cfg` | `SourceCodeBuilderTool` 的生产配置（20 条规则，`Output_Path=<repos>\zGameWare`）。Rule_1~2 导出共享 Z 底座闭包到 `dep\`，Rule_3~20 导出引擎单元到 `src\` |

- 一次导出共选中 **653 个文件**：`src\` 556 个（443 个 `.pas` + 82 个 `.inc` + SIMD 汇编/COFF `.obj`/BASS 二进制/字体 `.RES` 等），`dep\` 97 个（47 `.pas` + 48 `.inc` + 2 `.obj`）。
- 源文件来自母体 `<core-lib>`（`<core-lib>\Render`、`<core-lib>` 根目录、`<core-lib>\h264`、`<core-lib>\h265`、`<core-lib>\Opus`、`<core-lib>\mp3`、`<core-lib>\aac`、`<core-lib>\flac`、`<core-lib>\MiniAudio`、`<core-lib>\CoreRULE`、`<core-lib>\Nav`、`<core-lib>\ObjectData` 等）及 `<core-lib>\Z.Define.inc`，由 `<core-lib>\zAI_Key\SourceCodeBuilderTool\Win64\Release\SourceCodeBuilderTool.exe <cfg> <out_dir> --log <log>` 导出；导出清单记录在仓库根的 `.scb_manifest`。
- 导出结果：`RESULT: SUCCESS`，`selected 653`，`directives bad 0`，`errors 0`。
- 导出后对母体的唯一改动：`<core-lib>\Render\Z.DrawEngine.UI.Window.pas` 第 903 行 `PtrUInt(...)` → `NativeUInt(...)`（Delphi 37 无 `PtrUInt`，改为双编译器通用写法），随后重新导出。
- 发布树中 `src\ZDrawEngineLCLOpenGL.pas`（Lazarus 包注册桩，无任何 demo 引用）已从发布树剔除，故现树 `src\` 为 555 个文件。
- 仓库根的 `.scb_manifest` 是 CodeBuilder 导出时写出的原始文件清单，其中记录的是导出当时的**旧 `Z.*` 文件名**（并且包含随后被剔除的注册桩等文件），仅作导出审计凭据，与当前改名后的 `GW.*` 树不是一一对应关系；当前树以 `src\`、`dep\` 目录为准。

## 2. `pascal-unit-rewriter/` — PascalUnitRewriteTool 任务单与模型

| 文件 | 说明 |
| --- | --- |
| `job.json` | `pascal-unit-rewrite/v1` 任务单：`src\` 下 524 个 `Z.*` 文件（442 `.pas` + 82 `.inc`）→ `GW.*`；`symbols=[]`、`custom=[]`；`dep\` 的 97 个 `Z.*` 基础单元**有意不改名** |
| `zGameWare.OX2` | CLI `build` 生成的编辑工作区（五流：Define / Unit / Pattern / Custom / Cfg），可被 GUI 建模器打开 |
| `zGameWare_Model.OX2` | `PRP.exe -M:` 使用的执行模型（三流：Unit 524 / Pattern 0 / Custom 0） |

- 建模命令：`PascalRewriteModelCli.exe validate --spec job.json` → `VALIDATION_OK`；`PascalRewriteModelCli.exe build --spec job.json` → `BUILD_OK`。
- 执行方式：`PRP.exe -M:zGameWare_Model.OX2 -D:<干净副本>`；PRP 对目录模式成功时退出码仍可能为 1，以日志结尾 `done.` 与产物为准。本次日志显示 524 个文件改名、大量 `rewrite uses`/`rewrite include` 记录，结束后 `src\` 中 `Z.*` 残留 0、`GW.*` 524 个。
- demo 侧的单元引用（demos 的 `.pas/.dpr/.lpr/.inc/.lfm/.fmx/.dfm`，含注释和界面字符串里的旧名）不在 PRP 模型内，由一次性脚本按同一份 `job.json` 映射表补齐：441 个文件、681 处；随后复查整个仓库（`src`+`dep`+`demos`）已无任何旧引擎单元名残留。
- 改名后 `src` 与 `dep` 的 include 指令：`{$I ..\dep\Z.Define.inc}` 保持相对路径不变，同目录 include 被 PRP 规范化为 `{$I GW.xxx.inc}`。

### 重跑前提（重要）

- `job.json` 的 `source` 指向 `<repos>\zGameWare\src\Z.*.pas`（母体旧名），这些文件在当前仓库中已被 PRP 改名为 `GW.*`，**因此不能对当前源码树原样重跑**。
- 如需重建：先用 `codebuilder/zGameWare.code_cfg` 从母体重新导出到干净目录 → 用 `job.json`/`zGameWare_Model.OX2` 跑 PRP →（新建副本）→ `pmmake` 重新生成工程 → 两次全量编译验证。