# zGameWare 平台、编译器与兼容性统一规范

> 适用项目：`zGameWare`（GitHub：`PassByYou888/zGameWare`）
> 规范版本：Z 系 GitHub 开源项目《平台与编译器兼容性统一规范》v1.0（2026-12-21）
> 整理基线：`main` 分支提交 `29166dd`（整理前 HEAD）；证据来自仓库 README、`docs/`、`THIRD_PARTY_NOTICES.md` 与本次文件扫描。

## 1. 规范摘要

- 项目定位：Object Pascal 游戏引擎与多媒体技术栈（渲染、Chart、CVTool、音视频编解码、Nav、RULE）
- 实现语言：Object Pascal（Delphi 与 FPC Delphi 模式；含 x64 汇编与 `.obj`/C 静态库二进制）
- 已验证平台与编译器：见第 3 节（只列仓库有记录者）。
- 源码设计或可移植目标：1 条，见第 4 节。
- 明确不支持或未实测：2 条，见第 4 节。
- 统一结论：Windows x64 上 Delphi 37 203/203 与 Lazarus 242/242 编译通过（仅编译）；其他平台未验证。

## 2. 兼容性分级图例

- L1 运行级验证：已在目标 OS/CPU 上编译并实际运行测试、演示或自测通过。
- L2 编译级验证：已在目标 OS/CPU 上编译链接通过，但未运行或仅少量运行。
- L3 源码可用、未记录实测：源码或构建脚本面向该目标，但仓库内没有可核实的构建/运行记录；对外不宣称已支持。
- L4 明确不支持/不适用：编译期拒绝、文档明确不支持或不在项目职责范围。

## 3. 已验证环境

- Windows x64（Release）：Delphi 37.0 203/203 演示编译通过；FPC 3.2.2 + Lazarus 4.8 242/242 编译通过；改名前后两次全量编译全部通过。
- 只做编译验证，未逐台运行 demo；Lazarus 编译时移走本机 zlib 符号链接副本，证明 `src/` + `dep/` 自足。
- 工程由 `demos/pmmake.pms` 生成；203 个 `.dproj` 与 242 个 `.lpi` 全部使用相对路径。

## 4. 源码设计目标、未验证平台与不支持项

源码设计或可移植目标：

- 同一份 `GW.*` 源码同时被 Delphi 37（FMX/VCL 接口）与 FPC 3.2.2 / Lazarus 4.8（LCL + OpenGL 接口）编译；其他 OS 未验证。

未验证或明确不支持：

- Linux、macOS、移动端、非 x86_64：未验证。
- Delphi 版 MP3_Demo 6 台因源码引用已不存在的探测符号未通过基线编译，未纳入。

## 5. 编译器、语言模式与构建链

- Delphi 37.0（msbuild）与 Lazarus 4.8 / FPC 3.2.2；Win64 Release。
- `src/` 中混有 Delphi 与 FPC 兼容修补、`.asm`/`.obj`/`.s`/`.dll` 等二进制依赖；跨编译器时需保持 `dep/` 闭包完整。
- OpenGL 接口依赖 Lazarus OpenGLContext 或 Delphi FMX 上下文；BASS 为可选运行库。

## 6. 运行时与外部依赖

- Windows x64 桌面环境；FMX/VCL 或 LCL 控件库。
- 可选 BASS 专有 DLL（un4seen developments）；OpenAL/OpenGL 等系统库按演示而定。
- 无 FFmpeg 共享库时 HEVC/FFmpeg 相关功能不可用；音频编解码内部实现可直接使用。

## 7. 兼容性边界与已知限制

- 仅编译验证，未做运行期功能验收；部分演示需要特定运行库或数据。
- 第三方归属与专利风险高，见许可统一说明。

## 8. 构建与验证入口

- Lazarus：用 Lazarus 4.8 打开或 `lazbuild demos\lazarus\_217_PrimitiveLanguage\_217_PrimitiveLanguage.lpi`。
- Delphi 37：打开对应 `.dproj` 或按 README §6.2 用 msbuild 构建；批量构建用 `pmmake --build-tree=demos\delphi --mode=Release`。

## 9. 复核记录与维护规则

- 本文件整理日期：2026-12-21；整理前基线提交：`29166dd`。
- 本次整理只新增说明文档，不改动源码、工程文件或构建脚本，不把 L2/L3 结论升级为运行级验证。
- 若在目标平台完成真实运行验证，请补充：OS 与版本、CPU 架构、编译器与版本、构建命令、运行或自测结果、日期，再把相应目标从 L2/L3 上调。
- 新增目标平台、编译器版本或条件编译分支时，须同步更新本文件与 README；若只记录理论可移植性，必须明确标注 L3 而非“已支持”。
