# 搜狗拼音 R4 · Rust 重构版

适用于 Windows x64。这里是与仓库根目录 PowerShell 版并行维护的安装器工程。两个工程各自构建，生成的安装包都使用同一套 Windows 输入服务。**在同一台机器上请选用一种安装器，保留原安装包用于维护。**

Rust 0.4 负责文件写入、备份、注册表值、中断恢复和卸载时的文件核对。向导使用 Windows PowerShell 和 C# WinForms，PowerShell 负责协调输入服务、联网策略和原生助手。搜狗输入引擎沿用 R4，工程中不包含引擎源码和完整的官方程序文件。

## 选择安装包

11.0.0.4909 和 16.11.0.6387 各有两种包型。每个成品都是一个内含 Rust 核心的 EXE，使用时无需另装 Rust。

| 无组件版 | 可加组件版 |
| --- | --- |
| 保留本地拼音输入、设置和默认皮肤，限制已知搜狗程序联网。 | 可按需选择云同步、手写输入、颜文字与富输入。选择云同步会改变联网策略。 |
| ![16.11 无组件版向导](docs/images/16-lite-install.png) | ![16.11 可加组件版向导](docs/images/16-full-install.png) |

上图由界面测试生成，使用模拟数据。插画来源见[各版素材署名](源码与构建脚本/build_variants.py)。

## 安装和维护

1. 建议先在隔离的 Windows 环境测试。核对来源和 SHA-256，备份词库和皮肤。安装会更改输入服务、默认输入法、防火墙和 hosts。测试包未签名，遇到安全软件报警请停止并保留记录。
2. 从安装向导选择目录及组件。操作中断后，先在「维护管理」查看能否恢复中断。早期 Rust 0.2 原型请使用原工具维护。
3. 卸载遇到文件占用时，保存工作并重启，再打开原安装包。向导会根据历史记录查找包括 D 盘在内的自定义目录。核对清单后，可在「维护管理」继续卸载。重试只处理核实过的程序文件，不会再次清理个人资料。
4. 反馈问题时，请注明 **Rust 版**、引擎版本、包型、Windows 版本及复现步骤。在「查看日志」复制 Issue 摘要或导出日志，分享前检查用户名、路径等隐私信息。

## 从源码开始

从仓库根目录进入本目录。后续命令都在这里运行。若单独取出本工程，直接在含有本文件的目录打开 PowerShell。

```powershell
Set-Location -LiteralPath '.\rust重构版'
```

使用 Windows PowerShell 5.1 x64、Python 3.12 或更新版本、支持 2024 edition 的 Windows x64 Rust 工具链、Cargo 和 rustfmt。以下步骤编译核心、运行保护测试并预览四种界面，无需安装输入法。每一步成功后再执行下一步。

```powershell
cargo fmt --manifest-path native/Cargo.toml -- --check
cargo test --locked --manifest-path native/Cargo.toml
python -X utf8 -I -B .\源码与构建脚本\build_core.py
powershell.exe -NoProfile -File .\tests\install_safety.tests.ps1
python -X utf8 -I -B .\源码与构建脚本\build_variants.py
powershell.exe -NoProfile -STA -File .\tests\preview_ui.ps1 -SaveImages
```

界面截图在 `build_tmp/ui-preview/`。制作完整 EXE 还需要 ps2exe、7-Zip、系统 tar 和对应版本的外部输入。请先按[构建说明](源码与构建脚本/BUILDING.txt)准备文件，再编译向导、打包和校验。以 16.11 为例，接着执行以下命令。

```powershell
powershell.exe -NoProfile -File .\源码与构建脚本\compile_16.ps1
python -X utf8 -I -B .\源码与构建脚本\build_16_packages.py --output .\dist
```

## 并行维护

- [Rust 核心](native/src/)和[事务与卸载说明](docs/RUST-CORE.md)记录了恢复条件、文件归属和验证范围。[界面](源码与构建脚本/ui/)、[共享脚本](源码与构建脚本/shared/)和[测试](tests/)均在本工程内。
- 本目录的 `build_tmp/`、`dist/` 和 `Optional.zip` 与根目录 PowerShell 版分开使用。修改公共逻辑时请分别检查两份实现，尤其是脚本摘要、安装清单和卸载兼容性。
- 两版成品可能同名。并行发布时请在下载文件名中区分 Rust 和 PowerShell，并按最终文件名分别生成校验清单。不要混用两版的向导、核心和载荷。

本工程基于 splanternQAQ 的 R4 版本整理，Codex 协助重构与测试。仅供学习交流，禁止商用、倒卖及二次打包售卖。搜狗程序、插画和其他第三方资源的权利归各自权利人所有。
