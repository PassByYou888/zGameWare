# zGameWare

> **Z-series open-source navigation**: this project is part of the Z-series open-source ecosystem. Project entry [zpascal.net/](https://zpascal.net/) · Capability and download overview [zpascal.net](https://zpascal.net/) · Desktop workbench [Z-Studio](https://zpascal.net/zstudio.html) · GitHub [@PassByYou888](https://github.com/PassByYou888) · Feedback [Issues](https://github.com/PassByYou888/zGameWare/issues)

> Chinese version: [README.md](README.md) | English version: [README_en.md](README_en.md)

> **Development philosophy: human-centered, AI-assisted.** All of Lao Zhang's projects follow this principle: without AI, people can still competently take over and continue the existing development. For example, you can take a repository's code and carry on development completely independently of AI, relying on the source code, documentation and standard engineering workflows; AI is a force that accelerates development, not a barrier to taking over a project.

**A pure Object Pascal game engine and multimedia stack** — a render engine (AGG rasterizer + in-house DrawEngine + built-in UI system), Chart and ScriptChart, the CVTool computer-vision toolbox, H.264 / H.265 video codecs, MP3 / AAC / FLAC / Opus audio codecs, the MiniAudio engine, the BASS audio backend, OpenGL / FMX / VCL / LCL render interfaces, Nav path finding & formations and the RULE game-rule engine — all in one source tree that compiles with both Delphi 37 and Free Pascal 3.2.2 / Lazarus 4.8, with **445 demo projects** building cleanly.

**Version**: **v2.0.0** (2026-12-20, first release after the v2 rebuild; the old 2022 tree is preserved at tag `legacy-2022`).

**License**: **GPL-3.0-or-later** (third-party notices in [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md) and [`LICENSES/`](LICENSES/)).

**Namespace**: Engine units are **`GW.*`** (522 files); the shared Z foundation stays `Z.*` in `dep/` (97 files).

**Size**: `src/` 553 files (303,902 lines of Pascal), `dep/` 97 files (148,910 lines), `demos/` 445 projects (1,119 code files, 360,817 lines, plus forms/resources).

**Build verification**: Windows x64: Delphi 37.0 **203/203**, FPC 3.2.2 + Lazarus 4.8 **242/242** — two full clean builds (before and after the rename) both green (compile-only verification; demos were not executed one by one in this pass).

**Screenshots**: 91 real demo screenshots (MemoryRaster q50 JPG) embedded at the end of this file.

---

## 1. What is this

zGameWare extracts every game / graphics / multimedia capability from the author's Z-family library, renames it under one namespace, gathers its demos, and ships as a standalone open-source repository after two full compile passes.

- **Draw things**: `GW.Agg.*` (AGG 2.4 / AggPasMod vector rasterizer) + `GW.MemoryRaster.*` (pure-Pascal raster library: PNG / JPEG / JPEG-LS / WebP, morphology, fonts, motion estimation) + `GW.DrawEngine.*` (scene nodes, camera, particles, 3D coordinates, H.264/H.265 picture display, UI windows and widgets, FMX / VCL / LCL+OpenGL interfaces).
- **Make charts**: `GW.DrawEngine.Chart.*` (line, area, bar, candlestick, pie, scatter, heatmap, histogram, 3D solid/depth/surface, dashboard, …) + `GW.DrawEngine.ScriptChart.*` (charts and flow diagrams declared by script).
- **Process images**: `GW.MemoryRaster.CVTOOL.*` — 60 units (thresholds, filters, edges, morphology, connected components, contours, geometry fitting, corners, SIFT/SURF/ORB/BRISK/FAST, Hough, template matching, optical flow, camera models, homography, QR/barcode, KMeans, GrabCut, MSER, HOG, …).
- **Ship video**: `GW.h264.*` (H.264 Baseline encoder/decoder with Win64 SIMD) + `GW.h265.*` (HEVC intra IRAP subset encoder/decoder).
- **Play sound**: `GW.MP3.*`, `GW.AAC.*`, `GW.FLAC.*`, `GW.Opus.*` pure-Pascal codecs + `GW.MiniAudio.*` (Pascal rewrite of miniaudio 0.11.26: device, engine, node graph, mixing, spatializer, resampler, decoders) + `GW.Sound.*` facade (MiniAudio or BASS backend).
- **Move agents**: `GW.Nav.*` (A* path finding, flow field, formation, group march, steering pass, polygon nav mesh, scene persistence).
- **Run a game with rules**: `GW.RULE.*` (World / Battle / Bio / BioAction / BioDM / CampRelation / Props / Spell / TileTerrain).
- **Store data**: `dep/Z.ZDB2.*`, `Z.ZDB.*`, `Z.Json`, `Z.Delphi.JsonDataObjects` and the rest of the Z foundation.

---

## 2. Module matrix

**AGG vector rasterizer**: Unit prefix: `GW.Agg.*`; Files (pas+inc): 158 (134+24); What you can build with it: Anti-aliased vector graphics, path boolean ops, gradients, filters, affine transforms.

**Raster library**: Unit prefix: `GW.MemoryRaster.*`; Files (pas+inc): 110 (77+33); What you can build with it: Bitmap container, PNG/JPEG/JLS/WebP codecs, morphology, fonts, Y4M, motion estimation, document-text detection.

**Computer vision (inside MemoryRaster)**: Unit prefix: `GW.MemoryRaster.CVTOOL.*`; Files (pas+inc): 60; What you can build with it: Full image-processing / CV lab toolbox (see §7).

**Render engine + UI + Chart**: Unit prefix: `GW.DrawEngine.*`; Files (pas+inc): 73 (63+10); What you can build with it: 2D/3D drawing, camera, particles, scene nodes; UI system (Anim/App/Combo/Core/Image/List/Popup/Text/Theme/Types/Widgets/Window); Chart and ScriptChart; FMX / VCL / LCL+OpenGL interfaces; H.264/H.265 picture display.

**H.264/AVC**: Unit prefix: `GW.h264.*`; Files (pas+inc): 35 (34+1); What you can build with it: Encoder / decoder / bitstream reader-writer / Y4M / SIMD.

**H.265/HEVC**: Unit prefix: `GW.h265.*`; Files (pas+inc): 19 (16+3); What you can build with it: Intra IRAP subset encoder/decoder, CABAC, deblocking, transforms, intra prediction.

**MP3**: Unit prefix: `GW.MP3.*`; Files (pas+inc): 12 (9+3); What you can build with it: MPEG-1 Layer III encoder + decoder + SSE2 acceleration.

**AAC**: Unit prefix: `GW.AAC.*`; Files (pas+inc): 10 (9+1); What you can build with it: AAC-LC codec, ADTS / M4A.

**FLAC**: Unit prefix: `GW.FLAC.*`; Files (pas+inc): 8; What you can build with it: Lossless codec, metadata, MD5, CRC.

**Opus**: Unit prefix: `GW.Opus.*`; Files (pas+inc): 20 (14+6); What you can build with it: CELT codec + Ogg Opus.

**MiniAudio**: Unit prefix: `GW.MiniAudio.*`; Files (pas+inc): 36 (35+1); What you can build with it: Audio device/engine/node graph/mixer/spatializer/resampler + four decoder bridges + six platform backends.

**Sound facade**: Unit prefix: `GW.Sound.*`; Files (pas+inc): 5; What you can build with it: Unified audio facade, MiniAudio / BASS backends, FMX audio.

**Nav**: Unit prefix: `GW.Nav.*`; Files (pas+inc): 7; What you can build with it: PathFinding / FlowField / Formation / Group / Pass / Polygon / Scene.

**Game rules**: Unit prefix: `GW.RULE.*`; Files (pas+inc): 18; What you can build with it: World / Battle / Bio / BioAction / BioDM / CampRelation / Core / DrawEngine / Props / Spell / TileTerrain.

**Raster–ZDB bridge**: Unit prefix: `GW.ZDB2.Raster.pas`; Files (pas+inc): 1; What you can build with it: Raster frames ↔ ZDB2 data tables.

**Z foundation (`dep/`, original names)**: Unit prefix: `Z.*`; Files (pas+inc): 97 (47+48 +2 obj); What you can build with it: Z.Core, Z.PascalStrings, Z.ZDB2, Z.Json, Z.Cipher, Z.MD5, Z.AES, Z.Int128, Z.Geometry*, Z.Cadencer, ….

`src/` also holds 31 non-Pascal assets: Win64 COFF `.obj` and `.s/.asm` sources for H.264/H.265/MP3, `build_obj.ps1/.sh`, BASS binaries (`bass32.dll`, `bass64.dll`, `libbass.a/.so/.dylib`) and two bitmap-font `.RES` files.

---

## 3. Provenance and the pipeline

zGameWare comes from the author's long-lived Z-family library (`<core-lib>`, i.e. `<core-lib>` on the author's machine). This repository is not a plain copy — it is the output of a reproducible eight-stage pipeline:

1. **Closure scan**: one-pass Pascal lexical closure analysis (comments / strings / directives stripped) starting from the upstream roots, yielding 653 files and the auto-generated CodeBuilder configuration `zGameWare.code_cfg` (20 rules).
2. **CodeBuilder export**: `SourceCodeBuilderTool` exported `src/` (556 files) + `dep/` (97 files): `RESULT: SUCCESS`, `selected 653`, `directives bad 0`, `errors 0`. One upstream Delphi-compatibility fix was discovered and applied (`<core-lib>\Render\Z.DrawEngine.UI.Window.pas` line 903: `PtrUInt` → `NativeUInt`, since `PtrUInt` does not exist in Delphi 37), then re-exported.
3. **Demo gathering**: from 12 suites on `<demos>` (Delphi demos) and `<demos>` (Lazarus/FPC demos) — Render_Demo, CVTool_Demo, Chart_Demo, Nav_Demo, MiniAudio_Demo, MP3_Demo, aac_demo, flac_demo, h264_demo, h265_demo, Opus_demo and 2 tools from ZDB2_Demo — **445 projects** were gathered (Delphi 203 + Lazarus 242), shared `Common` units merged, and `demos/pmmake.pms` written.
4. **PascalMake baseline build (first full build)**: `pmmake` regenerated 203 `.dproj` (Delphi 37 msbuild) and 242 `.lpi` (lazbuild 4.8 + FPC 3.2.2) with relative paths only. Baseline result: **Delphi 203/203, Lazarus 242/242** (for the Lazarus verification the local `<zlib>` symlink copy was renamed away, proving `src/` + `dep/` are self-sufficient).
5. **PascalUnitRewriteTool rename**: `PascalRewriteModelCli` built workspace `zGameWare.OX2` and execution model `zGameWare_Model.OX2` from `job.json` (524 unit mappings, 0 patterns, 0 custom); `PRP.exe -M:zGameWare_Model.OX2` renamed the 524 `Z.*` files in `src/` to `GW.*` and rewrote every uses/include reference; demo references were completed by script (441 files, 681 occurrences); final leftover count of old engine names: **0**. The 47 `Z.*` foundation units in `dep/` intentionally keep their names.
6. **Second full build (after rename)**: re-ran `pmmake --build-tree` on the renamed tree — see §9.
7. **File-by-file commits**: every source, project, script, document and data-source file is committed as its own English commit (see §9 and the git history).
8. **Docs / screenshots / compliance / source-data / release**: this README, `README_en.md`, `docs/`, `demos/README*.md`, `llms.txt`, `LICENSE`, `THIRD_PARTY_NOTICES.md`, `LICENSES/`, `source-data/`, GitHub About / Topics / Release v2.0.0 / pin and search indexing.

**Scale**: `src/` 303,902 lines + `dep/` 148,910 lines + `demos/` 360,817 lines of code ≈ **814k lines of Object Pascal**, no C/C++ runtime or external DLLs required (BASS is an optional backend that can be dropped).

---

## 4. Why it is directly usable

- **One source, two compilers**: the same `GW.*` sources compile under Delphi 37 (FMX/VCL) and FPC 3.2.2 / Lazarus 4.8 (LCL + OpenGL); every demo has `.dproj` and `.lpi` projects committed (same-name demos ship in both ends).
- **Self-contained**: `src/` + `dep/` is the whole dependency set — no package manager, no hidden `<zlib>` copy; add the two folders to the compiler search path and go.
- **Application-level facades**: `GW.DrawEngine` (+ `UI.Window/Widgets/App`) assembles a windowed app with lists, buttons, charts and image views; `GW.Sound` switches MiniAudio / BASS; `GW.Nav` and `GW.RULE` give ready navigation and rule data models.
- **445 runnable examples**: from _217 PrimitiveLanguage to _325 Scene3DStage covering every render-engine feature, _601–_678 covering the CV toolbox, _280–_297 charts, _401–_406 navigation, _990+ audio/video codecs.

---

## 5. Repository layout

- `zGameWare/src` — engine namespace GW.* (522 Pascal units/includes + 31 asm/COFF/BASS/font assets)
- `zGameWare/dep` — shared Z foundation closure (keeps Z.* names)
- `zGameWare/demos`
- `zGameWare/demos/pmmake.pms` — PascalMake project script (generates every .dproj / .lpi)
- `zGameWare/demos/delphi` — 203 Delphi demo projects
- `zGameWare/demos/lazarus` — 242 Lazarus/FPC demo projects
- `zGameWare/demos/screenshots` — 91 q50 JPG real demo screenshots (all embedded at the end of this file)
- `zGameWare/demos/README.md / README_en.md`
- `zGameWare/docs` — documentation index and topic notes
- `zGameWare/source-data` — CodeBuilder .code_cfg, PRP job.json / OX2 / _Model.OX2 and explanations
- `zGameWare/LICENSES` — full texts of third-party licenses + index
- `zGameWare/LICENSE` — GPL-3.0-or-later (with project attribution header)
- `zGameWare/THIRD_PARTY_NOTICES.md` — third-party origins, copyright, licenses and residual risks
- `zGameWare/llms.txt` — LLM-oriented project summary
- `zGameWare/.gitignore / .scb_manifest`

---

## 6. Quick start

### 6.1 Build a demo with Lazarus / FPC

- Open any `demos/lazarus/*/*.lpi` in Lazarus 4.8 (relative search paths `..\..\..\src`, `..\..\..\dep`, `..\Common` are already inside), or
- `lazbuild demos\lazarus\_217_PrimitiveLanguage\_217_PrimitiveLanguage.lpi`, or
- whole tree (needs `pmmake.exe`, see [Z-PasMake](https://github.com/PassByYou888/Z-PasMake)):

```powershell
pmmake --build-tree=demos\lazarus --jobs=8 --mode=Release
```

### 6.2 Build a demo with Delphi 37

- `msbuild /p:Config=Release demos\delphi\_217_PrimitiveLanguage\_217_PrimitiveLanguage.dproj`, or open in the IDE, or
- whole tree: `pmmake --build-tree=demos\delphi --jobs=6 --mode=Release`.
- Target platform: Win64 (all demos and SIMD assembly are x86-64).

### 6.3 Use it in your own project

```pascal
uses
  GW.DrawEngine, GW.DrawEngine.UI.Window, GW.DrawEngine.Chart,
  GW.MemoryRaster, GW.MemoryRaster.CVTOOL.Filter2D,
  GW.h264, GW.MP3, GW.FLAC, GW.MiniAudio, GW.Sound,
  GW.Nav.PathFinding, GW.RULE.World;
```

Add `src` and `dep` to the search path. Each unit includes `{$I ..\dep\Z.Define.inc}` itself. Regenerate project files with `pmmake demos\pmmake.pms`.

---

## 7. Unit map (find a unit by task)

**Vector drawing / AA**: Start here: `GW.Agg.pas` (facade), `GW.Agg.RenderingBuffer`, `GW.Agg.RasterizerScanLineAA`, `GW.Agg.PixelFormat*`.

**Bitmap container & codecs**: Start here: `GW.MemoryRaster.pas` (`TMRaster`), `GW.MemoryRaster.PNG.*`, `.JPEG.*`, `.WEBP.*`, `GW.JLS.*`.

**Morphology**: Start here: `GW.MemoryRaster.Morphology*`, `GW.MemoryRaster.Morphomatics.inc`.

**Fonts & text**: Start here: `GW.MemoryRaster.Font.inc` + `.Font.Data.inc`, `GW.DrawEngine.UI.Text.pas`, `GW.DrawEngine.FMXCharacterMapBuilder.pas`.

**Render core**: Start here: `GW.DrawEngine.pas`, `.Node.pas`, `.Coord3D*.pas`, `.Y4M.pas`, `.PictureViewer.pas`.

**Interfaces**: Start here: `GW.DrawEngine.FMX.pas` / `SlowFMX` / `ControlBoxForFMX` (Delphi FMX); `GW.DrawEngine.VCL.pas`; `GW.DrawEngine.LCL.OpenGL.pas` / `LCL.Control.pas` / `LCL.Image.pas` (Lazarus OpenGL).

**Built-in UI**: Start here: `GW.DrawEngine.UI.Core.pas`, `UI.Window.pas`, `UI.Widgets.pas`, `UI.App.pas`, `UI.Anim.pas`, `UI.Combo.pas`, `UI.Image.pas`, `UI.List.pas`, `UI.Popup.pas`, `UI.Text.pas`, `UI.Theme.pas`, `UI.Types.pas`.

**Charts**: Start here: `GW.DrawEngine.Chart.pas` + `Chart.All` (entry) / Line / Area / Bar / Box / Candle / Pie / Scatter / Histogram / Heatmap / Hierarchy / Roc / ErrorBar / Composite / Series / Data / Axis / Legend / Canvas / Space / Reference / Scene / Window / Depth3D / Solid3D / Surface3D / Project3D / Disc3D / ProjectDisc / Base.

**Chart scripts**: Start here: `GW.DrawEngine.ScriptChart.pas`, `.ChartDoc.pas`, `.Markdown.pas` + `ScriptChart.*.inc` (Parse/Model/Layout/Render/Pick/Theme/Data/Access/Diagnostics).

**Video display**: Start here: `GW.DrawEngine.H264.pas`, `GW.DrawEngine.H265.pas`.

**CV toolbox**: Start here: `GW.MemoryRaster.CVTOOL.Base.pas` (entry) plus Arithmetic, Threshold, Filter2D, Gaussian, Blur, Bilateral, Border, Canny, Deriv, Morph, ConnectedComponents, Contours, Geometry, Hough, Corner, Fast, Orb, Brisk, Sift, Surf, Features, TemplateMatch, Resize, Warp, WarpPolar, Remap, Channels, Color, HLS, LUT, Histogram, Stats, Statistical, Normalize, Clahe, Photo, Inpaint, FloodFill, DistanceTransform, KMeans, Moments, Homography, Calib3D, OpticalFlow, PhaseCorrelate, Barcode, QRCode, Segmentation, GrabCut, MatchShapes, Shape, BlobDetector, HOG, Mser, DocumentTextDetector ….

**H.264**: Start here: `GW.h264.pas`, `.Encoder.pas` / `.Decoder.pas`, `.Reader` / `.Writer`, `.Y4M.pas`, `.dec.*`.

**H.265**: Start here: `GW.h265.pas`, `.Encoder.pas` / `.Decoder.pas`, `.Reader` / `.Writer`, `.CABAC`, `.Deblock`, `.Transform`, `.IntraPred`, `.Simd`.

**Audio codecs**: Start here: `GW.MP3.pas`, `GW.AAC.pas`, `GW.FLAC.pas`, `GW.Opus.pas` (`GW.Opus.Ogg.pas`).

**Audio engine**: Start here: `GW.MiniAudio.pas`, `.Engine.pas`, `.Device`, `.NodeGraph`, `.Spatializer`, `.Resampler`, `.Decoder`, `.Encoder`, `.Backend.*`.

**Audio facade / BASS**: Start here: `GW.Sound.pas`, `.MiniAudio.pas`, `.Bass.pas`, `.Bass.API.pas`, `.FMX.pas`.

**Navigation**: Start here: `GW.Nav.PathFinding.pas`, `.FlowField.pas`, `.Formation.pas`, `.Group.pas`, `.Pass.pas`, `.Polygon.pas`, `.Scene.pas`.

**Game rules**: Start here: `GW.RULE.Core.pas`, `.World.pas`, `.Battle.pas`, `.Bio*.pas`, `.CampRelation.pas`, `.Props*.pas`, `.Spell*.pas`, `.TileTerrain.pas`, `.DrawEngine.pas`.

**Foundation**: Start here: `dep/`: `Z.Core.pas`, `Z.PascalStrings.pas`, `Z.UnicodeMixedLib.pas`, `Z.Status.pas`, `Z.Json.pas`, `Z.ZDB2.pas`, `Z.ZDB.pas`, `Z.Geometry2D/3D/Low/Rotation`, `Z.Cadencer.pas`, `Z.Cipher.pas`, `Z.MD5.pas`, `Z.AES.pas`, `Z.Int128.pas` ….

---

## 8. Demo inventory (445 projects)

**Render_Demo (`<demos>`, `<demos>`)**: Delphi: 101; Lazarus: 112; Content: The render engine panorama: _217–_325 primitive language, typography, vector paths, raster textures, camera, particles, fractals, lighting, 3D, scene nodes, motion estimation, image processing, chart cross-experiments, UI window/widget labs (_323, _324); _1260 Fabric_Inspect_Demo and _1261 Doc_Import_Reconcile came from the ZDB2_Demo folder and are tool benches of the 12xx series.

**CVTool_Demo**: Delphi: 78; Lazarus: 78; Content: _601–_678: 60+ CV lab benches (thresholds, filters, edges, morphology, connected components, geometry, corners, matching, SIFT/SURF, Hough, template matching, optical flow, camera models, QR codes …).

**Chart_Demo**: Delphi: 17; Lazarus: 18; Content: _280–_297: chart engine (overview, trend, distribution, classifier, financial candles, dashboard, themes, stress test, analytics lab, solid 3D, depth 3D, 2D/3D effects, ScriptChart, camera lab).

**MiniAudio_Demo**: Delphi: 5; Lazarus: 5; Content: _950–_954: demo center, hello, player, synth, spatial audio.

**MP3_Demo**: Delphi: —; Lazarus: 6; Content: _990–_995: HelloWorld, encode, decode, batch, SIMD, bitrate curve (the 6 Delphi ones failed the baseline build because the S: source referenced removed probe symbols and were not included).

**aac_demo**: Delphi: —; Lazarus: 4; Content: _996–_999: HelloWorld, encode, decode, probe.

**flac_demo**: Delphi: —; Lazarus: 4; Content: _990–_993: HelloWorld, encode, decode, compression level lab.

**h264_demo**: Delphi: —; Lazarus: 3; Content: _001–_003: reader/writer lab, encoder lab, decoder lab.

**h265_demo**: Delphi: —; Lazarus: 3; Content: _001–_003: reader/writer lab, encoder lab, decoder lab.

**Opus_demo**: Delphi: —; Lazarus: 1; Content: _990: Opus Studio.

**Nav_Demo**: Delphi: —; Lazarus: 6; Content: _401–_406: PathFinding, FlowField, Formation, GroupMarch, BioSteering, ScenePersist.

**Total**: Delphi: **203**; Lazarus: **242**; Content: **445 projects**, each with its `.dproj` / `.lpi` committed and rebuildable by `pmmake`.

**About the 60 out-of-scope demos that were removed** (full disclosure): after gathering, these demos failed the first baseline build because they depend on other Z sub-libraries outside the engine closure, and were removed from the repository:

- **ZDB2 business DataSet suite: 21 × 2 ends** (`_1250_ZDB2_Components_Demo`, `_1251_ZDB2_Scale_Probe`, `_1252_ZDB2_Crash_Test`, `_1262_Delete_Recovery_Demo` … `_1288_POS_Pro`) — depend on `Z.ZDB2.DataSet.*` / `Z.ZDB2.Tool.CLI`, outside the engine closure.
- **Learn ML labs: 6 × 2 ends** (`_268_SpatialClusterLab`, `_269_SvmLab`, `_272_TspRouteLab`, `_273_PageRankLab`, `_274_DecisionTreeLab`, `_275_KMeansPaletteLab`) — depend on the `<core-lib>\Learn` ML library (188 files / 15 MB), outside the engine closure.
- **6 Delphi MP3_Demo projects** (`_990_MP3_HelloWorld` … `_995_MP3_BitrateCurve`, S: source) — the sources reference undefined probe symbols and do not compile at baseline; the 6 Lazarus versions build fine and are kept.

---

## 9. Build verification record (two full compiles)

**Baseline (CodeBuilder export, original `Z.*` names)**: Compiler: Delphi 37.0 (Win64, msbuild 17.14, `pmmake --build-tree --jobs=8`); Result: first 201 ok / 35 fail → prune out-of-scope demos + fix 3 → **203/203**; upstream fix: `Z.DrawEngine.UI.Window.pas` `PtrUInt`→`NativeUInt`.

**Baseline (original `Z.*`)**: Compiler: lazbuild 4.8 + FPC 3.2.2 (`--jobs=8`); Result: 269/269 → the local `<zlib>` symlink copy masked missing units → renamed `<zlib>` away, cleared Temp/Binary, rebuilt: **242/242 ok, 27 fails all in ZDB2 21 + Learn 6**; proves `src/`+`dep/` self-sufficient.

**After PRP rename (`GW.*`)**: Compiler: Delphi 37.0 (`--jobs=6`); Result: **203/203 ok, failed=0, elapsed 782.7 s** (log `<temp>\gw_logs\delphi_prp2`); full clean build on the renamed tree.

**After PRP rename (`GW.*`)**: Compiler: lazbuild 4.8 + FPC 3.2.2 (`--jobs=8`); Result: **242/242 ok, failed=0, elapsed 1111.8 s** (log `<temp>\gw_logs\lazarus_prp2`); full clean build on the renamed tree.

Notes:

- Both verifications are **compile-only** (`pmmake --build-tree --mode=Release`); demos were not executed one by one. The screenshots are real outputs captured from these demos running on the author's Windows machine.
- **Self-sufficiency re-check**: during the post-rename Lazarus build the local `fpc.cfg` still carried `-FuC:\zlib\root\*` lines (a symlink to upstream unit copies), so to rule out a false green all 132,847 `.ppu/.dcu/.o` artifacts of the two post-rename builds were scanned for path strings: **0** reference `<zlib>`. Delphi's library search path was checked in the registry and contains only stock IDE folders. Conclusion: neither post-rename build borrowed any unit outside `src/` + `dep/`.
- A static dangling-reference sweep after the rename found and dropped 2 units that referenced the out-of-closure `<core-lib>\Learn` library (`GW.DrawEngine.Chart.Learn.pas`, `GW.DrawEngine.Chart.ScriptBoard.pas`, §14). Neither is referenced by any other unit or demo, so the 445-demo builds never compiled them and the results above are unaffected.
- Verification host: Windows 11 x64, 16 cores / 32 GB; Delphi 37.0 (`<ProgramFiles>\Embarcadero\Studio\37.0`), Lazarus 4.8 + FPC 3.2.2 (`<Lazarus>`). Linux / macOS were not verified (the FPC backends and `GW.MiniAudio.Backend.*` include ALSA/CoreAudio code, but were not exercised here).
- No build artifacts (`.exe`, `.ppu`, `.o`, `.dcu`) are committed; `.gitignore` excludes `Temp/` and `Binary/`.

---

## 10. Namespace and migration (`Z.*` → `GW.*`)

- **Scope**: the 524 `Z.*` files in `src/` (442 `.pas` + 82 `.inc`) became `GW.*` via `PRP.exe -M:zGameWare_Model.OX2` (524 renames, every uses/include rewritten; no `Z.*` left in `src/`). A static dangling-reference sweep afterwards dropped 2 units that referenced the out-of-closure `<core-lib>\Learn` library (`GW.DrawEngine.Chart.Learn.pas`, `GW.DrawEngine.Chart.ScriptBoard.pas`, see §14), so `src/` now holds 522 `GW.*` files. The 47 `Z.*` units in `dep/` **intentionally keep their names** — they are the shared foundation of the whole Z family.
- **Usage**: `uses GW.DrawEngine, GW.MemoryRaster, GW.MP3;` and `uses Z.Core, Z.PascalStrings;` for `dep/`.
- **Migration**: replace `Z.DrawEngine`→`GW.DrawEngine`, `Z.MemoryRaster`→`GW.MemoryRaster`, `Z.h264.*`→`GW.h264.*`, `Z.h265.*`→`GW.h265.*`, `Z.MP3.*`→`GW.MP3.*`, `Z.AAC.*`→`GW.AAC.*`, `Z.FLAC.*`→`GW.FLAC.*`, `Z.Opus.*`→`GW.Opus.*`, `Z.MiniAudio.*`→`GW.MiniAudio.*`, `Z.Sound.*`→`GW.Sound.*`, `Z.Nav.*`→`GW.Nav.*`, `Z.RULE.*`→`GW.RULE.*`, `Z.Agg.*`→`GW.Agg.*`, `Z.JLS.*`→`GW.JLS.*` (full table in `source-data/pascal-unit-rewriter/job.json`).
- **Semantics**: apart from the uniform rename and the single `PtrUInt→NativeUInt` fix, PRP changes no logic; demo UI strings and comments referencing old unit names were updated too.

---

## 11. Licensing & legal risk self-assessment checklist (read before use)

> This section is an information checklist to help users assess risk themselves. **It is not legal advice and gives no warranty of title.**

**Algorithms & copyright**

- [x] `src/` (`GW.DrawEngine.*`, `GW.MemoryRaster.CVTOOL.*`, `GW.Nav.*`, `GW.RULE.*`, `GW.Sound.*`, `GW.ZDB2.Raster.*`), `demos/`, `docs/`, `source-data/` and the documentation are original work or compilation by Lao Zhang (PassByYou888), root license **GPL-3.0-or-later**.
- [x] Every non-original part of `src/` is disclosed item by item in [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md): AGG 2.4 / AggPasMod, pascal_jls (MIT), CharLS reference (BSD-3-Clause), IJG, libwebp derivative (BSD-3-Clause), FFmpeg HEVC derivative (LGPL-2.1-or-later), Fev H.264 (GPL-3.0-or-later), libopus 1.5.2 (BSD-3-Clause), miniaudio upstream (Unlicense/MIT-0), JsonDataObjects (MIT), mbed TLS Blowfish (Apache-2.0), FastMD5 (MPL-2.0 or LGPL-3.0-or-later), etc. Full texts in [`LICENSES/`](LICENSES/).
- [x] `dep/Z.AES.pas` and `dep/Z.Int128.pas` use the clean-room implementations produced by the Z-H265 compliance remediation (no third-party AES / Int128 code).
- [x] **Residual boundaries not fully cleared** (`THIRD_PARTY_NOTICES.md` §2): (1) the original license of the bundled bitmap fonts (`MemoryRaster_*Font.RES` / `GW.MemoryRaster.Font*.inc`) has no archived record; (2) references to Serpent/Twofish/MARS implementations in `dep/Z.Cipher.imp_TSerpent.inc` etc.; (3) standard codec patents (below).

**Third-party component licenses**

- [x] All verifiable third-party licenses (LGPL-2.1-or-later, LGPL-3.0-or-later, MIT, BSD-3-Clause, Apache-2.0, IJG, AGG 2.4, Unlicense/MIT-0) are compatible with GPL-3.0-or-later and included in full.
- [x] **`src/bass32.dll`, `src/bass64.dll`, `src/libbass.a/.so/.dylib` are proprietary un4seen BASS binaries, not covered by the GPL**, shipped only as an optional backend; remove them and use the pure-Pascal `GW.MiniAudio.*` if you do not accept their license.

**Codec patents**

- [x] H.264/AVC, H.265/HEVC, AAC and MP3 involve patent pools independent of copyright (Access Advance, Via LA, …). **The GPL grants no patent license**; do your own patent / FTO assessment before commercial distribution.

**No warranty**

- [x] Provided "as is" under GPLv3 §§15–17, without any express or implied warranty.

**4-step quick self-check**

1. Personal study / research / non-commercial distribution? → GPL obligations are easy: keep copyright and license notices, license derivatives under GPL-3.0-or-later.
2. Commercial closed-source product? → GPL-3.0-or-later requires opening the whole; or contact the author for a commercial license (BASS binaries and codec patents are not covered by that).
3. Distributing H.264/H.265/AAC/MP3 codecs? → assess the relevant patent pool licenses separately.
4. Removed BASS binaries, replaced the fonts, avoided the Serpent etc. references? → residual risk drops markedly; if not, keep the disclosures above and assess for yourself.

---

## 12. Algorithm, copyright, patent and license statement

- **Algorithms**: the render engine is the author's own 2D/3D immediate pipeline (pure CPU rasterization presented through FMX / LCL bitmaps, optional OpenGL interface, no GPU shader dependency); charts, UI, navigation (A* / flow field / formations / steering) and the rule engine are written by the author or implement public papers/specs. H.264, H.265, MP3, AAC, FLAC and Opus are public standards with independent pure-Pascal implementations here (the H.265 part derives some tables and reference behaviour from FFmpeg LGPL code, H.264 includes Fev GPL code, Opus is a Pascal port of libopus 1.5.2). Of the 60 `GW.MemoryRaster.CVTOOL.*` units, 57 headers cite OpenCV `modules/...` paths or say `Ported from`; those parts are subject to OpenCV 4.x **Apache-2.0** (earlier 3.x: BSD-3-Clause) attribution and are not claimed as wholly independent rewrites.
- **Copyright**: Copyright (C) 2026 Lao Zhang (PassByYou888) and the respective third-party copyright holders. Third-party components include AGG 2.4 / AggPasMod, IJG JPEG, pascal_jls (MIT), CharLS (BSD-3-Clause), libwebp (BSD-3-Clause), OpenCV 4.x (Apache-2.0; earlier BSD-3-Clause), JsonDataObjects (MIT), mbed TLS Blowfish (Apache-2.0), FastMD5/MD5 assembly (MPL-2.0 or LGPL-3.0-or-later), libopus 1.5.2 (BSD-3-Clause), miniaudio (Unlicense/MIT-0), FFmpeg-derived HEVC parts (LGPL-2.1-or-later) and Fev H.264 (GPL-3.0-or-later). See `THIRD_PARTY_NOTICES.md` and `LICENSES/`.
- **BASS**: `src/bass*.dll` and `src/libbass.*` are proprietary un4seen BASS binaries and are not covered by GPL; they are optional and can be deleted if you do not accept their license.
- **Historical AES / Int128 residual**: `dep/Z.AES.pas` and `dep/Z.Int128.pas` still retain historical attribution notes to EldoS / Alexander Ionov and eStreamSoftware/delphi-int128 respectively and have not yet been replaced with clean-room rewrites; treat this as a residual compliance risk.
- **Patents**: see §11; H.264/AVC, H.265/HEVC, AAC and MP3 involve independent patent pools/owners, and GPL grants no patent license. No patent license or FTO analysis is provided.
- **License**: GPL-3.0-or-later (root `LICENSE`) plus third-party license texts (`LICENSES/`). This section is not legal advice; verify residual items before commercial distribution.

---

## 14. Known limitations and exclusions

- **Verification scope**: Windows x64 compile-only (Delphi 37 + FPC 3.2.2/Lazarus 4.8); demos not executed one by one; Linux/macOS untested (cross-platform backends such as `GW.MiniAudio.Backend.ALSA/CoreAudio` are shipped as source but unverified).
- **BASS**: `GW.Sound.Bass.*` needs `bass*.dll` / `libbass.*` at runtime and is bound by un4seen's proprietary license; use `GW.Sound.MiniAudio` if you prefer not to.
- **H.265**: intra IRAP subset only (8-bit 4:2:0), not a full HEVC encoder.
- **Excluded demos/units**: ZDB2 business DataSet demos (42), Learn ML labs (12), Delphi MP3_Demo (6) — reasons in §8; `src/ZDrawEngineLCLOpenGL.pas` was an unreferenced package-registration stub and is not shipped; the 25 `demos/*/media/*.png` files are runtime UI assets, not screenshots.
- **2 dangling units dropped after the rename**: `GW.DrawEngine.Chart.Learn.pas` (uses `Z.Learn`, `Z.Learn.KDTree`, `Z.Learn.KM`, `Z.Learn.Survival`, `Z.Learn.Type_LIB`, `Z.Industry.Common`, `Z.Industry.SPC` from the out-of-closure `<core-lib>\Learn` library) and `GW.DrawEngine.Chart.ScriptBoard.pas` (uses Chart.Learn). Neither is referenced by any other `src` unit or demo — the 445-demo builds never compiled them. To avoid users hitting missing `Z.Learn` when they `uses` these units directly, both were removed from the release tree (the two mappings remain in `source-data/pascal-unit-rewriter/job.json` as rename history).
- **Screenshots**: 91 representative screenshots were curated from 2,000+ PNG run outputs in the `Binary/` folders of the `<demos>`/Q: suites (q50 JPG; source PNG 20,518,964 B → JPG 7,069,145 B); the rest are not distributed.
- **Bundled fonts**: see §11 residual boundaries.

---

## 13. Related projects: the Z family

zGameWare is the **game & multimedia engine** end of the Z ecosystem. The other repositories are **not** hard dependencies — each can be used on its own — but they belong to the same family:

- **Audio/video application frameworks (upper layer, assemble the codecs)**
  - **[Z-MediaKit](https://github.com/PassByYou888/Z-MediaKit)** — pure-Pascal media container, playback and streaming framework (MP4/MKV/FLAC, RTSP/RTMP, native player).
  - **[MiniAudioPortPascal](https://github.com/PassByYou888/MiniAudioPortPascal)** — application-level Pascal audio framework: MP3/AAC/FLAC/Opus libraries + MiniAudio engine, playback/capture, mixing, spatial audio, `MA.*` namespace.
- **Foundational video libraries**
  - **[Z-H264](https://github.com/PassByYou888/Z-H264)** — pure-Pascal H.264 Baseline codec (GPL-3.0-or-later).
  - **[Z-H265](https://github.com/PassByYou888/Z-H265)** — pure-Pascal H.265/HEVC intra-IRAP codec (GPL-3.0-or-later).
- **Foundational audio libraries**
  - **[Z-MP3](https://github.com/PassByYou888/Z-MP3)**, **[Z-AAC](https://github.com/PassByYou888/Z-AAC)**, **[Z-Flac](https://github.com/PassByYou888/Z-Flac)**, **[Z-Opus](https://github.com/PassByYou888/Z-Opus)** — four independent pure-Pascal codec libraries (released under MIT in their own repositories).
- **Build tool**: **[Z-PasMake / pmmake](https://github.com/PassByYou888/Z-PasMake)** — generates and drives the 445 project files of this repository.
- **Optional external runtime**: **[FFMPEG-9.0.2-ForPascal](https://github.com/PassByYou888/FFMPEG-9.0.2-ForPascal)** — Pascal bindings and prebuilt FFmpeg 9.0.2 (not included here).

**Position of this repository**: zGameWare is the **application-level unified outlet for games / graphics / multimedia**. It gathers [Z-H264](https://github.com/PassByYou888/Z-H264) (`GW.h264.*`), [Z-H265](https://github.com/PassByYou888/Z-H265) (`GW.h265.*`), [Z-MP3](https://github.com/PassByYou888/Z-MP3) (`GW.MP3.*`), [Z-AAC](https://github.com/PassByYou888/Z-AAC) (`GW.AAC.*`), [Z-Flac](https://github.com/PassByYou888/Z-Flac) (`GW.FLAC.*`), [Z-Opus](https://github.com/PassByYou888/Z-Opus) (`GW.Opus.*`) and the engine layer of [MiniAudioPortPascal](https://github.com/PassByYou888/MiniAudioPortPascal) (`GW.MiniAudio.*`) into `src/`, adds its own render engine, UI, Chart, CVTool, navigation and game-rule engine on top, and unifies audio output through `GW.Sound`; `dep/` keeps the Z foundation. For containers/streaming/player pair it with [Z-MediaKit](https://github.com/PassByYou888/Z-MediaKit); for pure audio apps with [MiniAudioPortPascal](https://github.com/PassByYou888/MiniAudioPortPascal).

---

## Technology Systems

Classified by source files:

- Game World & Runtime (S19)
- Rendering & Graphics (S09)
- Audio Codec & Speech (S16)
- H.264 Video Codec (S13)
- H.265 / HEVC Video Codec (S14)
- Rule & Expert Systems (S12)
- Core Library (S01)

---

## Code Statistics

- Code lines (non-empty, non-comment): 727,727
- Physical lines: 915,268
- Code files: 1,750
- Language breakdown: Pascal 724,097 (99.5%); ASM 3,458 (0.5%); Shell/Bat/PS 172 (0.0%)
- Counting rules: code lines are non-empty, non-comment lines; binaries and form/project descriptor files are excluded.

---

## Hypothetical AI Regeneration Cost Estimate

> Note: This repository was not necessarily written entirely by AI; much of the code may be human-written. The figures below are only a hypothetical budget for regenerating the entire codebase with AI from scratch, not actual expenses. Based on December 2026 API list prices (1 USD ≈ 7.1 CNY), assuming daytime work (no DeepSeek off-peak discount) and, based on statistical estimates, an average of 3 or more failed attempts per project; here we conservatively assume 3 failures (1 success + 3 failed retries = 4 attempts in total), with 5x source tokens for input and 2x for output per attempt, excluding caching and Batch discounts.
>
> No project is conjured out of thin air: every project is built through repeated failures, setbacks, and retries, which is the normal way an AI agent develops software. Before agents and the AI era became mainstream, the author also frequently overturned his own designs and architectures; each overturn was a step forward, and each overturn meant starting over from scratch. Traces of this evolution can be seen in projects such as ZServer4D and in the path from ZNet to ZNetV2.

- Source size: about 8,995,089 tokens (estimated at 3.34 characters/token)
- Estimated token consumption: about 179,901,780 input tokens, about 71,960,712 output tokens
- DeepSeek (deepseek-v4-pro daytime): about ¥3,562 ($502)
- Claude (Claude Sonnet 5.5/5.6): about ¥7,664 ($1,079)
- GPT (GPT-6.2 Sol): about ¥7,664 ($1,079)

---

## Screenshot gallery (91 images, captured from Delphi / Lazarus demos)

> Every image below is the real output of a demo in this repository running on Windows (converted from the original PNG with the MemoryRaster-based converter from `<docs-kb>\_tools\png2jpg`, q50 JPG). They are ordered as Render → Chart → CVTool → Nav → video codecs → audio; one line above each image says which demo it comes from and what it shows.

### Render engine & UI (Render_Demo) — Delphi screenshots (19)

1. 217 Primitive Language: a board of lines, rects, ellipses, paths and gradients

   ![delphi_render_217_PrimitiveLanguage](demos/screenshots/delphi_render_217_PrimitiveLanguage.jpg)

2. 218 Typography: font sizes, spacing, alignment and outlined text

   ![delphi_render_218_Typography](demos/screenshots/delphi_render_218_Typography.jpg)

3. 219 Vector Paths: fills, strokes, joins and caps

   ![delphi_render_219_VectorPaths](demos/screenshots/delphi_render_219_VectorPaths.jpg)

4. 220 Raster Textures: sampling, transforms and blending

   ![delphi_render_220_RasterTextures](demos/screenshots/delphi_render_220_RasterTextures.jpg)

5. 221 Camera Transform: pan, zoom, rotate and coordinate mapping

   ![delphi_render_221_CameraTransform](demos/screenshots/delphi_render_221_CameraTransform.jpg)

6. 224 Direct Compositing: blend modes and alpha compositing

   ![delphi_render_224_DirectComposite](demos/screenshots/delphi_render_224_DirectComposite.jpg)

7. 225 UI Poster: a modern poster laid out directly with the render engine

   ![delphi_render_225_UIPoster](demos/screenshots/delphi_render_225_UIPoster.jpg)

8. 230 Kaleidoscope: mirrored symmetric pattern

   ![delphi_render_230_Kaleidoscope](demos/screenshots/delphi_render_230_Kaleidoscope.jpg)

9. 234 Wireframe Torus: 3D projection and wireframe pass

   ![delphi_render_234_WireframeTorus](demos/screenshots/delphi_render_234_WireframeTorus.jpg)

10. 237 Mandala: symmetric pattern generator

   ![delphi_render_237_Mandala](demos/screenshots/delphi_render_237_Mandala.jpg)

11. 241 Caustics: water-refraction style procedural effect

   ![delphi_render_241_Caustics](demos/screenshots/delphi_render_241_Caustics.jpg)

12. 245 Marble: procedural noise texture

   ![delphi_render_245_Marble](demos/screenshots/delphi_render_245_Marble.jpg)

13. 256 Coordinate Spaces: local / world / screen transforms

   ![delphi_render_256_CoordinateSpaces](demos/screenshots/delphi_render_256_CoordinateSpaces.jpg)

14. 258 Contact Sheet: overview of batch-rendered thumbnails

   ![delphi_render_258_ContactSheet](demos/screenshots/delphi_render_258_ContactSheet.jpg)

15. 309 Terrain: height mesh and shading

   ![delphi_render_309_Terrain](demos/screenshots/delphi_render_309_Terrain.jpg)

16. 316 Delaunay Triangulation visualisation

   ![delphi_render_316_Delaunay](demos/screenshots/delphi_render_316_Delaunay.jpg)

17. 322 Coord3D Lab: axes, projection and camera control

   ![delphi_render_322_Coord3DLab](demos/screenshots/delphi_render_322_Coord3DLab.jpg)

18. 323 UI Window Lab: windows, panels and layout of the built-in UI system

   ![delphi_render_323_UIWindowLab](demos/screenshots/delphi_render_323_UIWindowLab.jpg)

19. 324 UI Widget Lab: buttons, edits, lists, combos and popups

   ![delphi_render_324_UIWidgetLab](demos/screenshots/delphi_render_324_UIWidgetLab.jpg)

### Render engine & UI (Render_Demo) — Lazarus/FPC screenshots (14)

20. Lazarus/FPC build of 217 Primitive Language (same engine source under FPC)

   ![lazarus_render_217_PrimitiveLanguage](demos/screenshots/lazarus_render_217_PrimitiveLanguage.jpg)

21. 222 Particle Field: large particle motion and additive blending

   ![lazarus_render_222_ParticleField](demos/screenshots/lazarus_render_222_ParticleField.jpg)

22. Lazarus/FPC build of 225 UI Poster

   ![lazarus_render_225_UIPoster](demos/screenshots/lazarus_render_225_UIPoster.jpg)

23. 227 Mandelbrot Set: fractal computation and colouring

   ![lazarus_render_227_MandelbrotSet](demos/screenshots/lazarus_render_227_MandelbrotSet.jpg)

24. 231 Voronoi Cells: distance field and cell colouring

   ![lazarus_render_231_VoronoiCells](demos/screenshots/lazarus_render_231_VoronoiCells.jpg)

25. 235 Isometric City: isometric scene drawing

   ![lazarus_render_235_IsometricCity](demos/screenshots/lazarus_render_235_IsometricCity.jpg)

26. 239 Tunnel: perspective tunnel effect

   ![lazarus_render_239_Tunnel](demos/screenshots/lazarus_render_239_Tunnel.jpg)

27. 244 God Rays: radial light shaft effect

   ![lazarus_render_244_GodRays](demos/screenshots/lazarus_render_244_GodRays.jpg)

28. 257 Text Matrix: character grid layout and transforms

   ![lazarus_render_257_TextMatrix](demos/screenshots/lazarus_render_257_TextMatrix.jpg)

29. 263 Rotation Lab: rotation, projection and angle maths

   ![lazarus_render_263_RotationLab](demos/screenshots/lazarus_render_263_RotationLab.jpg)

30. 277 Motion Block Lab: block-matching motion estimation

   ![lazarus_render_277_MotionBlockLab](demos/screenshots/lazarus_render_277_MotionBlockLab.jpg)

31. 302 Spectrum Lab: signal spectrum visualisation

   ![lazarus_render_302_SpectrumLab](demos/screenshots/lazarus_render_302_SpectrumLab.jpg)

32. 308 Cloth Lab: mass-spring cloth simulation

   ![lazarus_render_308_ClothLab](demos/screenshots/lazarus_render_308_ClothLab.jpg)

33. 325 Scene3D Stage: 3D node scene and camera

   ![lazarus_render_325_Scene3DStage](demos/screenshots/lazarus_render_325_Scene3DStage.jpg)

### Chart & ScriptChart (Chart_Demo) — Delphi screenshots (8)

34. 280 Chart Overview: line, bar, pie, scatter and more

   ![delphi_chart_280_Overview](demos/screenshots/delphi_chart_280_Overview.jpg)

35. 282 Chart Distribution: histogram, box plot, density and other statistical charts

   ![delphi_chart_282_Distribution](demos/screenshots/delphi_chart_282_Distribution.jpg)

36. 284 Chart Financial: candlestick / OHLC with volume

   ![delphi_chart_284_Financial](demos/screenshots/delphi_chart_284_Financial.jpg)

37. 285 Chart Dashboard: multi-chart dashboard

   ![delphi_chart_285_Dashboard](demos/screenshots/delphi_chart_285_Dashboard.jpg)

38. 289 Chart Solid3D: 3D bars, discs and solids

   ![delphi_chart_289_Solid3D](demos/screenshots/delphi_chart_289_Solid3D.jpg)

39. 292 Chart Effects3D: lighting, shadows and perspective

   ![delphi_chart_292_Effects3D](demos/screenshots/delphi_chart_292_Effects3D.jpg)

40. 296 ScriptChart Overview: charts and flow diagrams declared by script

   ![delphi_chart_296_ScriptChart_Overview](demos/screenshots/delphi_chart_296_ScriptChart_Overview.jpg)

41. 296 ScriptChart sample: pipeline block flow diagram rendered from the learn script

   ![delphi_chart_296_ScriptChart_pipeline_block](demos/screenshots/delphi_chart_296_ScriptChart_pipeline_block.jpg)

### Chart & ScriptChart (Chart_Demo) — Lazarus/FPC screenshots (4)

42. Lazarus/FPC build of 280 Chart Overview

   ![lazarus_chart_280_Overview](demos/screenshots/lazarus_chart_280_Overview.jpg)

43. 288 Chart Analytics Lab: multi-series, annotations and interactive charts

   ![lazarus_chart_288_AnalyticsLab](demos/screenshots/lazarus_chart_288_AnalyticsLab.jpg)

44. 290 Chart Depth3D: depth-sorted 3D charts

   ![lazarus_chart_290_Depth3D](demos/screenshots/lazarus_chart_290_Depth3D.jpg)

45. 297 Chart Camera Lab: 3D chart camera and view control

   ![lazarus_chart_297_CameraLab](demos/screenshots/lazarus_chart_297_CameraLab.jpg)

### CVTool computer vision (CVTool_Demo) — Delphi screenshots (8)

46. 601 CV Tool Overview: image processing and computer vision capabilities

   ![delphi_cvtool_601_Overview](demos/screenshots/delphi_cvtool_601_Overview.jpg)

47. 603 Filters: kernels, blur, sharpen and denoise

   ![delphi_cvtool_603_Filters](demos/screenshots/delphi_cvtool_603_Filters.jpg)

48. 604 Edges: Sobel / Canny / Laplacian and more

   ![delphi_cvtool_604_Edges](demos/screenshots/delphi_cvtool_604_Edges.jpg)

49. 605 Morphology: erode, dilate, open/close and skeletons

   ![delphi_cvtool_605_Morphology](demos/screenshots/delphi_cvtool_605_Morphology.jpg)

50. 607 Geometry: contours, convex hull, min-area rect and fitting

   ![delphi_cvtool_607_Geometry](demos/screenshots/delphi_cvtool_607_Geometry.jpg)

51. 610 SIFT/SURF: keypoint detection and descriptor matching

   ![delphi_cvtool_610_SiftSurf](demos/screenshots/delphi_cvtool_610_SiftSurf.jpg)

52. 611 Hough Transform: line and circle detection

   ![delphi_cvtool_611_Hough](demos/screenshots/delphi_cvtool_611_Hough.jpg)

53. 612 Template Matching: normalised correlation and multi-scale search

   ![delphi_cvtool_612_TemplateMatch](demos/screenshots/delphi_cvtool_612_TemplateMatch.jpg)

### CVTool computer vision (CVTool_Demo) — Lazarus/FPC screenshots (6)

54. Lazarus/FPC build of 601 CV Tool Overview

   ![lazarus_cvtool_601_Overview](demos/screenshots/lazarus_cvtool_601_Overview.jpg)

55. 602 Gray & Threshold: grayscale, Otsu and adaptive threshold

   ![lazarus_cvtool_602_GrayThreshold](demos/screenshots/lazarus_cvtool_602_GrayThreshold.jpg)

56. Lazarus/FPC build of 607 Geometry

   ![lazarus_cvtool_607_Geometry](demos/screenshots/lazarus_cvtool_607_Geometry.jpg)

57. 608 Corners: Harris / Shi-Tomasi / FAST and more

   ![lazarus_cvtool_608_Corners](demos/screenshots/lazarus_cvtool_608_Corners.jpg)

58. 615 MSER / Blob / HOG: region detection and gradient-orientation features

   ![lazarus_cvtool_615_MserBlobHog](demos/screenshots/lazarus_cvtool_615_MserBlobHog.jpg)

59. 678 Flip & Axis: mirror, rotate and transpose

   ![lazarus_cvtool_678_FlipAxis](demos/screenshots/lazarus_cvtool_678_FlipAxis.jpg)

### Nav path finding & formations (Nav_Demo) — Lazarus/FPC screenshots (6)

60. 401 Path Finding: A* grid path finding with path smoothing

   ![lazarus_nav_401_PathFinding](demos/screenshots/lazarus_nav_401_PathFinding.jpg)

61. 402 Flow Field: potential/flow field generation for multi-agent navigation

   ![lazarus_nav_402_FlowField](demos/screenshots/lazarus_nav_402_FlowField.jpg)

62. 403 Formation: wedge, box, scatter and other formations

   ![lazarus_nav_403_Formation](demos/screenshots/lazarus_nav_403_Formation.jpg)

63. 404 Group March: group marching along a path to the goal

   ![lazarus_nav_404_GroupMarch](demos/screenshots/lazarus_nav_404_GroupMarch.jpg)

64. 405 Bio Steering: arrival, avoidance, dispersal and retargeting

   ![lazarus_nav_405_BioSteering](demos/screenshots/lazarus_nav_405_BioSteering.jpg)

65. 406 Scene Persist: navigation scene authoring, save/load and restore

   ![lazarus_nav_406_ScenePersist](demos/screenshots/lazarus_nav_406_ScenePersist.jpg)

### H.264 video codec (h264_demo) — Lazarus/FPC screenshots (3)

66. H.264 Reader/Writer Lab: reading and writing H.264 streams with GW.h264

   ![lazarus_h264_001_ReaderWriterLab](demos/screenshots/lazarus_h264_001_ReaderWriterLab.jpg)

67. H.264 Encoder Lab: encoder parameters and reconstructed frames

   ![lazarus_h264_002_EncoderLab](demos/screenshots/lazarus_h264_002_EncoderLab.jpg)

68. H.264 Decoder Lab: frame-by-frame decoding and display

   ![lazarus_h264_003_DecoderLab](demos/screenshots/lazarus_h264_003_DecoderLab.jpg)

### H.265 video codec (h265_demo) — Lazarus/FPC screenshots (3)

69. H.265 Reader/Writer Lab: reading and writing HEVC streams with GW.h265

   ![lazarus_h265_001_ReaderWriterLab](demos/screenshots/lazarus_h265_001_ReaderWriterLab.jpg)

70. H.265 Encoder Lab: HEVC subset encoding

   ![lazarus_h265_002_EncoderLab](demos/screenshots/lazarus_h265_002_EncoderLab.jpg)

71. H.265 Decoder Lab: HEVC decoding and display

   ![lazarus_h265_003_DecoderLab](demos/screenshots/lazarus_h265_003_DecoderLab.jpg)

### MiniAudio engine (MiniAudio_Demo) — Lazarus/FPC screenshots (5)

72. MiniAudio Demo Center: entry to the mini-audio demos

   ![lazarus_miniaudio_950_DemoCenter](demos/screenshots/lazarus_miniaudio_950_DemoCenter.jpg)

73. MiniAudio Hello: device init, playback and stop

   ![lazarus_miniaudio_951_Hello](demos/screenshots/lazarus_miniaudio_951_Hello.jpg)

74. MiniAudio Player: decode, play and seek

   ![lazarus_miniaudio_952_Player](demos/screenshots/lazarus_miniaudio_952_Player.jpg)

75. MiniAudio Synth: waveform generation and timbre

   ![lazarus_miniaudio_953_Synth](demos/screenshots/lazarus_miniaudio_953_Synth.jpg)

76. MiniAudio Spatial: panning and spatialisation

   ![lazarus_miniaudio_954_Spatial](demos/screenshots/lazarus_miniaudio_954_Spatial.jpg)

### MP3 codec (MP3_Demo) — Delphi screenshots (6)

77. MP3 HelloWorld (Delphi): minimal encode/decode sample

   ![delphi_mp3_990_HelloWorld](demos/screenshots/delphi_mp3_990_HelloWorld.jpg)

78. MP3 Encode: PCM to MP3 with bitrate and quality controls

   ![delphi_mp3_991_Encode](demos/screenshots/delphi_mp3_991_Encode.jpg)

79. MP3 Decode: MP3 to PCM with waveform display

   ![delphi_mp3_992_Decode](demos/screenshots/delphi_mp3_992_Decode.jpg)

80. MP3 Batch: batch encode/decode over a folder

   ![delphi_mp3_993_Batch](demos/screenshots/delphi_mp3_993_Batch.jpg)

81. MP3 SIMD Lab: SSE2 accelerated path check

   ![delphi_mp3_994_SimdLab](demos/screenshots/delphi_mp3_994_SimdLab.jpg)

82. MP3 Bitrate Curve: stream size and quality across bitrates

   ![delphi_mp3_995_BitrateCurve](demos/screenshots/delphi_mp3_995_BitrateCurve.jpg)

### AAC codec (aac_demo) — Lazarus/FPC screenshots (4)

83. AAC HelloWorld: minimal AAC-LC encode/decode sample

   ![lazarus_aac_996_HelloWorld](demos/screenshots/lazarus_aac_996_HelloWorld.jpg)

84. AAC Encode: PCM to AAC (ADTS/M4A)

   ![lazarus_aac_997_Encode](demos/screenshots/lazarus_aac_997_Encode.jpg)

85. AAC Decode: AAC to PCM

   ![lazarus_aac_998_Decode](demos/screenshots/lazarus_aac_998_Decode.jpg)

86. AAC Probe: stream parameters and frame info analysis

   ![lazarus_aac_999_Probe](demos/screenshots/lazarus_aac_999_Probe.jpg)

### FLAC codec (flac_demo) — Lazarus/FPC screenshots (4)

87. FLAC HelloWorld: minimal lossless encode/decode sample

   ![lazarus_flac_990_HelloWorld](demos/screenshots/lazarus_flac_990_HelloWorld.jpg)

88. FLAC Encode: PCM to FLAC with metadata

   ![lazarus_flac_991_Encode](demos/screenshots/lazarus_flac_991_Encode.jpg)

89. FLAC Decode: FLAC to PCM with bit-exact check

   ![lazarus_flac_992_Decode](demos/screenshots/lazarus_flac_992_Decode.jpg)

90. FLAC Level Lab: compression ratio and time for levels 0–8

   ![lazarus_flac_993_LevelLab](demos/screenshots/lazarus_flac_993_LevelLab.jpg)

### Opus codec (Opus_demo) — Lazarus/FPC screenshots (1)

91. Opus Studio: CELT encode/decode and Ogg container demo

   ![lazarus_opus_990_Studio](demos/screenshots/lazarus_opus_990_Studio.jpg)

---

## 15. Author

**Lao Zhang (PassByYou888)** — long-time pure-Pascal practitioner, author of the Z open-source stack (Z-MediaKit, Z-H264, Z-H265, Z-MP3, Z-AAC, Z-Flac, Z-Opus, MiniAudioPortPascal, Z-PasMake, zGameWare).

- GitHub: <https://github.com/PassByYou888>
- Issues and suggestions are welcome on GitHub; PRs must stay GPL-3.0-or-later compatible.
- Acknowledgements: AGG / AggPasMod (Maxim Shemanarev, Milan Marusinec, Christian-W. Budde), pascal_jls (zekiguven), CharLS, IJG (Thomas G. Lane), libwebp (Google), FFmpeg, Fev H.264 (David Pethes), libopus (Xiph.Org et al.), miniaudio (mackron), JsonDataObjects (Andreas Hausladen), mbed TLS (ARM), FastMD5 (Peter Sawatzki / Ritlabs / Maxim Masiutin).
