# 截图说明（91 张）

全部截图位于 [`../demos/screenshots/`](../demos/screenshots/)，并已逐张带说明嵌在 [`../README.md`](../README.md) 与 [`../README_en.md`](../README_en.md) 末尾的图库里。本页说明它们的来源与可信度依据。

## 来源

- 取自母体 Windows 环境里各 suite 的 `Binary/` 输出目录（`<demos>` 为 Delphi、`<demos>` 为 Lazarus/FPC）：`<demos>\Render_Demo\Binary`、`<demos>\Render_Demo\Binary`、`<demos>\Chart_Demo\Binary`、`<demos>\Chart_Demo\Binary`、`<demos>\CVTool_Demo\Binary`、`<demos>\CVTool_Demo\Binary`、`<demos>\Nav_Demo\Binary`、`<demos>\h264_demo\Binary`、`<demos>\h265_demo\Binary`、`<demos>\MiniAudio_Demo\Binary`、`<demos>\MP3_Demo\Binary`、`<demos>\aac_demo\Binary`、`<demos>\flac_demo\Binary`、`<demos>\Opus_demo\Binary`，文件名形如 `_217_PrimitiveLanguage_screen.png`，是 demo 实际运行时自己写出的画面。
- 从这些目录的两千余张 `*_screen.png` 中按「每个模块都要有代表画面、同一画面在 Delphi / Lazarus 两端尽量都有」的原则精选出 **91 张**（Delphi 41、Lazarus 50）。

| 套件 | Delphi | Lazarus | 合计 |
| --- | --- | --- | --- |
| 渲染引擎与 UI（Render_Demo） | 19 | 14 | 33 |
| Chart 图表与 ScriptChart（Chart_Demo） | 8 | 4 | 12 |
| CVTool 计算机视觉（CVTool_Demo） | 8 | 6 | 14 |
| Nav 寻路与编队（Nav_Demo） | — | 6 | 6 |
| H.264（h264_demo） | — | 3 | 3 |
| H.265（h265_demo） | — | 3 | 3 |
| MiniAudio（MiniAudio_Demo） | — | 5 | 5 |
| MP3（MP3_Demo） | 6 | — | 6 |
| AAC（aac_demo） | — | 4 | 4 |
| FLAC（flac_demo） | — | 4 | 4 |
| Opus（Opus_demo） | — | 1 | 1 |
| **合计** | **41** | **50** | **91** |

（Lazarus 侧 MP3 demo 是编译通过、可运行的 6 台，但母体 `<demos>\MP3_demo\Binary` 目录中没有挑选到对应的 `*_screen.png`，所以 MP3 截图只有 Delphi 端；这是如实情况，没有用其它图补位。）

## 转换与校验

- 转换器：`<docs-kb>\_tools\png2jpg` 的 MemoryRaster 版命令行工具（源码与用法见 `<docs-kb>\_tools\png2jpg\README.md`），把 PNG 读成 `TMRaster`，按质量 50 存为 JPEG（4:2:0、标准量化表）。每张都是**真实截图直接转换**，没有裁剪、拼接、修图或 AI 生成。
- 校验：每张 JPG 转换后解析 JPEG SOF（`0xFFC0/0xC1/0xC2`）读回宽高，与源 PNG 的 IHDR 宽高逐一比对一致（91/91 全部一致）；同时确认文件非空、JPEG 起始标记 `FF D8` 正确。
- 体积：源 PNG 合计 **20,518,964 B** → JPG 合计 **7,069,145 B**（约 6.74 MB，压缩到约 34%）。
- 文件命名：`<delphi|lazarus>_<suite>_<demo 编号与短名>.jpg`，例如 `delphi_render_217_PrimitiveLanguage.jpg`、`lazarus_nav_401_PathFinding.jpg`。图库中的中文/英文说明逐张给出。

## 复现

转换脚本（记录用，路径为母体 Windows 绝对路径）：`<temp>\zgameware_stage0\shots.py`（清单 `SHOTS` 内嵌 91 条图注），以及生成图库的 `gen_gallery.py`。这些脚本不随仓库分发；图注与图片的对应关系见 README 图库。