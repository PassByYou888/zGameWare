# 构建与验证记录

## 环境要求

| 项 | 要求 |
| --- | --- |
| 目标平台 | Windows x64（全部 demo 与 SIMD 汇编按 x86-64 准备；Linux/macOS 未实测） |
| Delphi | 37.0（Win64 目标，msbuild 17.14）；打开 `demos/delphi/*/*.dproj` 或命令行构建 |
| FPC / Lazarus | FPC 3.2.2 + Lazarus 4.8（`lazbuild`）；打开 `demos/lazarus/*/*.lpi` 或命令行构建 |
| 单元搜索路径 | 只需 `src/` 与 `dep/`（工程文件里已写成相对路径 `..\..\..\src;..\..\..\dep;..\Common`） |
| 外部依赖 | 无（BASS 是可选的专有后端，删除 `src/bass*.dll`、`libbass.*` 不影响编译，除 `GW.Sound.Bass*` 外无代码依赖它） |
| 内存/磁盘 | 建议 ≥ 16 GB 级内存、≥ 15 GB 空闲磁盘用于整树构建产物（每台 demo 的 `Temp/`、`Binary/` 合计约 40 GB 峰值） |

整树构建需要 `pmmake.exe`（[Z-PasMake](https://github.com/PassByYou888/Z-PasMake)，编译自 `<core-lib>\pascal_make_tool`）。`demos/pmmake.pms` 是工程脚本，`pmmake demos\pmmake.pms` 可按它重新生成全部 `.dproj` / `.lpi`。

## 命令

```powershell
# Delphi 整树（从 demos\delphi 读 203 个 .dproj）
pmmake --build-tree=demos\delphi --jobs=6 --mode=Release

# Lazarus 整树（从 demos\lazarus 读 242 个 .lpi）
pmmake --build-tree=demos\lazarus --jobs=8 --mode=Release

# 单台 demo
msbuild demos\delphi\_217_PrimitiveLanguage\_217_PrimitiveLanguage.dproj /p:Config=Release
lazbuild demos\lazarus\_217_PrimitiveLanguage\_217_PrimitiveLanguage.lpi
```

或直接用 IDE 打开任意 `.dproj` / `.lpi` 构建（工程内搜索路径均为相对路径，仓库放在任何目录都能编）。

## 验证轮次（如实记录）

| 轮次 | 树 | 编译器 | 结果 |
| --- | --- | --- | --- |
| 基线 1 | CodeBuilder 导出原树（`Z.*`） | Delphi 37.0，`--jobs=8` | 236 台 → 201 ok / 35 fail；按失败清单剔除 33 个超范围目录并修复 3 台后 **203/203 ok** |
| 基线 2 | CodeBuilder 导出原树（`Z.*`），第一次 | Lazarus 4.8 + FPC 3.2.2，`--jobs=8`，本机存在 `<zlib>` 符号链接 | 269 台全部 ok —— 但这是**假绿**：`<zlib>\root` 指向母体单元副本，掩盖了缺单元 |
| 基线 3 | 同上，移走 `<zlib>` 并清空 Temp/Binary 后 | 同上 | 269 → 242 ok / 27 fail（ZDB2 21 + Learn 6）→ 剔除 27 台后 **242/242 ok**，证明 `src/`+`dep/` 自足；随后还原 `<zlib>` |
| 改名后 1（作废） | PRP 改名后的树（`GW.*`） | Delphi + Lazarus 并行 | 磁盘被构建产物写满（free=0），Delphi 144/203、Lazarus 122/242，59 个写盘错误，**本轮作废**（日志 `delphi_prp`、`lazarus_prp`） |
| 改名后 2（有效） | 改名后干净树，独立构建目录 | Delphi 37.0，`--jobs=6` | **203/203 ok，failed=0，elapsed 782.7 s**（日志 `delphi_prp2`，2026-12-21） |
| 改名后 3（有效） | 同上 | lazbuild 4.8 + FPC 3.2.2，`--jobs=8` | **242/242 ok，failed=0，elapsed 1111.8 s**（日志 `lazarus_prp2`） |
| 自足性扫描 | 改名后两次编译产物 | — | 共扫描 132,847 个 `.ppu/.dcu/.o`，引用 `<zlib>` 路径的 **0** 个；Delphi 库搜索路径经注册表核对仅 IDE 自带目录 |

> 说明：以上均为**编译**验证。没有逐台运行 demo；也没有在 Linux/macOS 上实测。
>
> 改名后静态悬空引用复查另发现 2 个引用闭包外 `<core-lib>\Learn` 库的单元（`GW.DrawEngine.Chart.Learn.pas`、`GW.DrawEngine.Chart.ScriptBoard.pas`），已从发布树剔除；二者不被任何 demo 或其它单元引用，从未参与上述编译。

## 被剔除的超范围 demo（60 台）

- ZDB2 业务 DataSet 套件：21 台 × 2 端，依赖 `Z.ZDB2.DataSet.*` / `Z.ZDB2.Tool.CLI` 业务框架（`<core-lib>\ObjectData\ZDB2`），不在引擎闭包。
- Learn 机器学习实验台：6 台 × 2 端（`_268_SpatialClusterLab`、`_269_SvmLab`、`_272_TspRouteLab`、`_273_PageRankLab`、`_274_DecisionTreeLab`、`_275_KMeansPaletteLab`），依赖 `<core-lib>\Learn`（188 个文件 / 15 MB），不在引擎闭包。
- Delphi 版 MP3_Demo：6 台（`_990–_995`，Delphi Demo 目录源），源码引用未定义的探测符号，基线编译不过；Lazarus 版 6 台正常保留。

被剔除的 demo 目录已从仓库移除，`demos/pmmake.pms` 与 `.lpi/.dproj` 不含它们。

## 常见问题

**Q：为什么我在自己机器上编译某个 demo 提示找不到 `Z.Core` 或 `GW.DrawEngine`？**
把仓库根目录下的 `src` 与 `dep` 加入搜索路径；`.dproj/.lpi` 已经带了相对路径，若你把单个 demo 目录拷走，需要手动指回仓库。

**Q：为什么有一个 `GW.DrawEngine.UI.Window.pas` 的改动说明？**
母体原文件第 903 行用了 FPC 专有的 `PtrUInt(...)`，Delphi 37 不认识；改成 `NativeUInt(...)` 后两个编译器都通过，母体已同步修改。

**Q：`dep/` 里为什么还是 `Z.*` 名字？**
它们是 Z 系共享底座（`Z.Core`、`Z.ZDB2`、`Z.Json`、`Z.MD5`、`Z.Cipher` 等），整个 Z 系多个仓库共用；只有引擎命名空间的 `src/` 改成了 `GW.*`。详见 [namespace-migration.md](namespace-migration.md)。

**Q：BASS 的 dll 必须带吗？**
不必须。`GW.Sound.MiniAudio` 与 `GW.MiniAudio.*` 是纯 Pascal 的，只有使用 `GW.Sound.Bass` / `GW.Sound.Bass.API` 才需要 `bass64.dll`（32 位需要 `bass32.dll`）；BASS 二进制是 un4seen 专有软件，见 `THIRD_PARTY_NOTICES.md`。

**Q：构建时磁盘涨得很快？**
`pmmake` 会给每台 demo 生成 `Temp/` 与 `Binary/`（`.gitignore` 已排除），整树 Delphi+Lazarus 峰值约 40 GB。建议把构建输出放到空闲磁盘，或分批构建。