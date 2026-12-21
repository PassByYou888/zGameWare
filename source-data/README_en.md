# source-data — build and rename data sources

This folder publishes the two raw data sources actually used to produce the `zGameWare` release tree,
for audit and reproduction. **These files are build records and keep the original absolute Windows paths
(`<core-lib>\…`, `<repos>\…`, `<workspace>`); do not run them as-is.**

## 1. `codebuilder/` — CodeBuilder export configuration

| File | Purpose |
| --- | --- |
| `zGameWare.code_cfg` | Production config for `SourceCodeBuilderTool` (20 rules, `Output_Path=<repos>\zGameWare`). Rule_1–Rule_2 export the shared Z base closure into `dep\`; Rule_3–Rule_20 export the engine units into `src\` |

- One export selects **653 files**: `src\` 556 (443 `.pas` + 82 `.inc` + SIMD `.asm/.s/.obj`, BASS binaries, font `.RES`, …) and `dep\` 97 (47 `.pas` + 48 `.inc` + 2 `.obj`).
- Sources come from the `<core-lib>` mother library (`<core-lib>\Render`, `<core-lib>` root, `<core-lib>\h264`, `<core-lib>\h265`, `<core-lib>\Opus`, `<core-lib>\mp3`, `<core-lib>\aac`, `<core-lib>\flac`, `<core-lib>\MiniAudio`, `<core-lib>\CoreRULE`, `<core-lib>\Nav`, `<core-lib>\ObjectData`, …) plus `<core-lib>\Z.Define.inc`, exported with `SourceCodeBuilderTool.exe <cfg> <out_dir> --log <log>`. The exported file list is stored in `.scb_manifest` at the repository root.
- Result: `RESULT: SUCCESS`, `selected 653`, `directives bad 0`, `errors 0`.
- The only mother-library edit: `<core-lib>\Render\Z.DrawEngine.UI.Window.pas` line 903 `PtrUInt(...)` → `NativeUInt(...)` (Delphi 37 has no `PtrUInt`), then re-export.
- `src\ZDrawEngineLCLOpenGL.pas` (a Lazarus package registration stub not referenced by any demo) was dropped from the release tree, so `src\` now holds 555 files.
- The `.scb_manifest` at the repository root is the original file list written by CodeBuilder at export time. It records the **old `Z.*` names** as they were then (and also lists the stubs that were dropped afterwards); it is an export audit record only and does not correspond one-to-one with the renamed `GW.*` tree — the `src\` and `dep\` folders are authoritative.

## 2. `pascal-unit-rewriter/` — PascalUnitRewriteTool job and models

| File | Purpose |
| --- | --- |
| `job.json` | `pascal-unit-rewrite/v1` job: 524 `Z.*` files in `src\` (442 `.pas` + 82 `.inc`) → `GW.*`; `symbols=[]`, `custom=[]`; the 97 `Z.*` base units in `dep\` are **intentionally kept** |
| `zGameWare.OX2` | Workspace built by the CLI `build` command (five streams: Define / Unit / Pattern / Custom / Cfg), openable in the GUI |
| `zGameWare_Model.OX2` | Execution model for `PRP.exe -M:` (three streams: Unit 524 / Pattern 0 / Custom 0) |

- Modelling: `PascalRewriteModelCli.exe validate --spec job.json` → `VALIDATION_OK`; `PascalRewriteModelCli.exe build --spec job.json` → `BUILD_OK`.
- Execution: `PRP.exe -M:zGameWare_Model.OX2 -D:<clean copy>`. Directory mode may return exit code 1 even on success; rely on the trailing `done.` in the log and on the output files. In this run 524 files were renamed with many `rewrite uses` / `rewrite include` records; afterwards `src\` has 0 `Z.*` and 524 `GW.*` files.
- Demo-side unit references (`.pas/.dpr/.lpr/.inc/.lfm/.fmx/.dfm`, including old names in comments and UI strings) are outside the PRP model and were finished by a one-off script driven by the same `job.json` map: 441 files, 681 occurrences. A full re-scan of `src` + `dep` + `demos` finds no leftover old engine unit name.
- After renaming, `{$I ..\dep\Z.Define.inc}` stays relative; same-folder includes were normalised by PRP to `{$I GW.xxx.inc}`.

### Preconditions for re-running

- `job.json` points at `<repos>\zGameWare\src\Z.*.pas` (the old mother names). Those files are renamed to `GW.*` in this repository, so the job **cannot be replayed on the current tree**.
- To rebuild: re-export from the mother library with `codebuilder/zGameWare.code_cfg` into a clean folder → run PRP with `job.json` / `zGameWare_Model.OX2` on a fresh copy → regenerate project files with `pmmake` → run the two full build passes.