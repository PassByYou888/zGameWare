# demos — 445 demo projects

This folder is the complete demo set of the zGameWare engine: **203 Delphi + 242 Lazarus/FPC** projects. Every project ships its `.dproj` / `.lpi` with relative search paths pointing at the repository's `src/` and `dep/`, and no build artifacts are committed. Each demo maps to a group of `GW.*` units in `src/` — it is both a minimal usage sample and part of the rename regression (two full builds: 203/203 and 242/242 green).

## Layout

- `demos/pmmake.pms` — PascalMake project script: pmmake demos\pmmake.pms regenerates every .dproj / .lpi
- `demos/delphi` — 203 Delphi projects (one folder each: .dpr + .dproj + .fmx/.dfm + .res + .pas)
- `demos/delphi/Common` — shared Delphi units referenced by some demos (Z.Busy, Z.Err, _MP3_Demo_Common, …)
- `demos/lazarus` — 242 Lazarus/FPC projects (one folder each: .lpr + .lpi + .lfm + .res + .pas)
- `demos/lazarus/Common` — shared Lazarus units
- `demos/screenshots` — 91 real demo screenshots (q50 JPG, embedded with captions in the root README gallery)

Folder names are `_number_ShortName`, keeping the upstream suite numbering (e.g. `_217_PrimitiveLanguage`, `_601_CvTool_Overview`, `_951_MiniAudioHello`).

## Suites

| Suite (upstream source) | Delphi | Lazarus | Numbers | Content |
| --- | --- | --- | --- | --- |
| Render_Demo (`<demos>`, `<demos>`) | 101 | 112 | `_217`–`_325` | Render engine panorama: primitive language, typography, vector paths, textures, camera, particles, fractals, lighting, 3D, scene nodes, motion estimation, image processing, chart cross-experiments, UI window/widget labs (`_323`, `_324`) |
| ZDB2_Demo tool benches (merged into the Render numbering) | 2 | 2 | `_1260`, `_1261` | `_1260_Fabric_Inspect_Demo`, `_1261_Doc_Import_Reconcile` |
| CVTool_Demo | 78 | 78 | `_601`–`_678` | CV toolbox benches: thresholds, filters, edges, morphology, connected components, geometry, corners, SIFT/SURF, Hough, template matching, optical flow, camera models, QR/barcode, … |
| Chart_Demo | 17 | 18 | `_280`–`_297` | Chart engine: overview, trend, distribution, classifier, financial candles, dashboard, themes, stress test, analytics lab, solid 3D, depth 3D, 2D/3D effects, ScriptChart, camera lab |
| MiniAudio_Demo | 5 | 5 | `_950`–`_954` | Demo center, hello, player, synth, spatial audio |
| MP3_Demo | — | 6 | `_990`–`_995` | HelloWorld, encode, decode, batch, SIMD lab, bitrate curve |
| aac_demo | — | 4 | `_996`–`_999` | HelloWorld, encode, decode, probe |
| flac_demo | — | 4 | `_990`–`_993` | HelloWorld, encode, decode, compression level lab |
| h264_demo | — | 3 | `_001`–`_003` | Reader/Writer lab, encoder lab, decoder lab |
| h265_demo | — | 3 | `_001`–`_003` | Reader/Writer lab, encoder lab, decoder lab |
| Opus_demo | — | 1 | `_990` | Opus Studio |
| Nav_Demo | — | 6 | `_401`–`_406` | PathFinding, FlowField, Formation, GroupMarch, BioSteering, ScenePersist |
| **Total** | **203** | **242** | | **445 projects** |

## Building

```powershell
# whole tree (needs pmmake.exe: https://github.com/PassByYou888/Z-PasMake)
pmmake --build-tree=demos\delphi  --jobs=6 --mode=Release
pmmake --build-tree=demos\lazarus --jobs=8 --mode=Release

# single demo
msbuild demos\delphi\_217_PrimitiveLanguage\_217_PrimitiveLanguage.dproj /p:Config=Release
lazbuild demos\lazarus\_217_PrimitiveLanguage\_217_PrimitiveLanguage.lpi
```

- Search paths inside the projects are relative (`..\..\..\src;..\..\..\dep;..\Common` for Delphi, `../../../src;../../../dep;Common` for Lazarus), so the repository can live anywhere.
- Build outputs go to each demo's own `Temp/` and `Binary/` (`lib/`) folders and are ignored by `.gitignore`; a whole-tree build peaks at about 40 GB of disk.
- Regenerate project files with `pmmake demos\pmmake.pms`.

## The 60 demos that were removed

These demos failed the first baseline build because they depend on Z sub-libraries outside the engine closure or on broken sources; they were removed from this folder (and from `pmmake.pms`):

| Removed | Count | Reason |
| --- | --- | --- |
| ZDB2 business DataSet suite (`_1250_ZDB2_Components_Demo`, `_1251_ZDB2_Scale_Probe`, `_1252_ZDB2_Crash_Test`, `_1262`–`_1288`, …) | 21 × 2 ends = 42 | Depend on `Z.ZDB2.DataSet.*` / `Z.ZDB2.Tool.CLI` (`<core-lib>\ObjectData\ZDB2`), outside the engine closure |
| Learn ML labs (`_268_SpatialClusterLab`, `_269_SvmLab`, `_272_TspRouteLab`, `_273_PageRankLab`, `_274_DecisionTreeLab`, `_275_KMeansPaletteLab`) | 6 × 2 ends = 12 | Depend on the `<core-lib>\Learn` library (188 files / 15 MB), outside the engine closure |
| Delphi MP3_Demo (`_990`–`_995`, S: source) | 6 | Sources reference undefined probe symbols and do not compile at baseline; the 6 Lazarus builds are kept |

## screenshots vs. media

- `demos/screenshots/`: **91** curated real screenshots from demo runs on the upstream machine (q50 JPG, ≈ 6.74 MB), named `<delphi|lazarus>_<suite>_<number_shortname>.jpg`, each captioned in the gallery at the end of the root `README.md` / `README_en.md`.
- The `media/*.png` files inside some demo folders (25 in total) are **runtime UI assets** those programs read, not screenshots.
- Verification in this release is compile-only; demos were not executed one by one here, and no `.exe` or other build outputs are committed.
