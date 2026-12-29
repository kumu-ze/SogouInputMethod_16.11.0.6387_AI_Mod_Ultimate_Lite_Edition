# R4 仓库协作指南

本文件给协助维护仓库的人和 AI 编码工具使用。先读[当前交接文档](docs/HANDOFF.md)，再按需对照[早期 R4 审查记录](docs/R4-REVIEW.md)。

## 动手前

1. 用 `git status -sb` 和 `git log -1 --oneline` 确认当前分支。保留已有改动。需要了解原版行为时，先对照 R4 还原提交 `2e92412` 或对应的发布档。
2. 区分来源。R4 内嵌的 PowerShell 可以从发布档核对。Python 打包流程经过适配。仓库没有搜狗输入引擎、官方注册助手和网页运行库的完整源代码。
3. 先说明影响哪些版本、包型和入口。涉及文件替换、卸载或联网行为时，先写出失败情形和期望保留的数据，再改实现。

## 去哪里改

| 任务 | 源文件或入口 |
| --- | --- |
| 窗口、布局、安装说明、插画与控件 | [界面模块](源码与构建脚本/ui/) 中的 installer.ps1、Window.cs、Winter.cs 和 Controls.cs |
| 按钮禁用原因、维护提示与待卸载状态 | [操作入口](源码与构建脚本/ui/entry_actions.ps1) 和 [状态测试](tests/preview_ui.ps1) |
| 日志筛选、导出和 Issue 摘要 | [日志窗口](源码与构建脚本/ui/LogWindow.cs)、[分享副本](源码与构建脚本/ui/LogReport.cs) 和 [界面测试](tests/preview_ui.ps1) |
| 向导事件、迁移、安装步骤 | `源码与构建脚本/setup_gui.ps1` 中的 `Invoke-SgSelectedInstall` 等函数 |
| 版本、主题、资源、内嵌脚本摘要 | `源码与构建脚本/build_variants.py`，原有两个生成命令仍可使用 |
| 命令行安装 | `源码与构建脚本/shared/install.ps1` |
| 文件计划、替换、备份和逐项回退 | [native/src/files.rs](native/src/files.rs) |
| 事务记录、提交及中断恢复 | [native/src/journal.rs](native/src/journal.rs) |
| 注册表值读写及视图选择 | [native/src/registry.rs](native/src/registry.rs) |
| Rust 构建、接口及核心摘要 | [build_core.py](源码与构建脚本/build_core.py) 与 [接口说明](docs/RUST-CORE.md) |
| 注册检查、调用 Rust 和原生助手顺序 | `源码与构建脚本/shared/install_safety.ps1` |
| 防火墙、hosts、限制更新、云组件及缓存 | `shared/ime_support.ps1`、`shared/cloud_maintenance.ps1`、`shared/network_cache.ps1`，均在源码目录下 |
| 卸载清单、两种注册视图、文件占用与重试 | [Rust 卸载模块](native/src/removal/) 和 [文件锁测试](native/src/removal/tests.rs) |
| Windows 卸载入口与重试界面 | [共用系统操作](源码与构建脚本/shared/uninstall_host.ps1)、[继续卸载](源码与构建脚本/removal_retry.ps1) 和 [入口测试](tests/removal_retry.tests.ps1) |
| 注册、修复清单和卸载入口模板 | `源码与构建脚本/pkg_stage_11/` 与 `pkg_stage_16/` |
| 文件筛选、组装、打包及校验 | `源码与构建脚本/build_11_packages.py` 和 `build_16_packages.py` |

卸载入口由 build_core.py 组装。两个 pkg_stage 目录里的 uninstall.ps1 是模板。修改共同流程请编辑 shared/uninstall_host.ps1。修改文件范围时核对 native/src/removal/catalog.json 和实际发布档。系统路径只能由 Rust 从 Windows 获取。项目中用于模拟 Windows 根目录的函数不得暴露为通信参数。

公共逻辑只维护一份。优先在共用模块修复，再核对两个版本的调用点。独立卸载器需要脱离解包目录运行，修改一版时检查另一版是否也受影响。生成文件放进 `build_tmp/`，成品放进 `dist/`。不要直接编辑生成的向导或把历史工具重新放回安装包。

## 命名与注释

- 控件名体现用途和类型，如 $installPathBox 和 $browseFolderButton。窗口、目录、已装程序和检测结果各用独立名称。仅在短循环或坐标计算中使用单字母。
- 共用检测结果驱动界面，执行前重新核对。不要通过按钮文字判断能否卸载。注释重点说明为什么要保留某个文件、拒绝某个状态或兼容旧记录。
- 新增第三方材料时先核对许可和来源，更新 [NOTICE.md](NOTICE.md)。不要用本仓库的许可代替第三方授权。

## 变更时要守住的行为

- 支持 Windows x64 和 Windows PowerShell 5.1。按 `.gitattributes` 保留换行和 UTF-8 BOM。改动 `uninstall.ps1` 后，用工作树实际字节的 SHA-256 更新同目录 `undo_install.ps1`，重新生成向导并检查摘要。
- Rust 核心使用标准输入输出通信，由向导核对内置数据块与落盘文件的 SHA-256。打包格式见 package_format.py，Windows 读取与清理见 embedded_core.ps1。成品目录不得附带独立核心。不要把可执行代码编码进 PowerShell，也不要为兼容旧包而跳过核心校验。不同构建使用独立的输出目录。
- Rust 测试只在临时目录和模拟注册表上操作。改动 JSON 格式时请同时测试旧版 R4 的中断记录、缺失与已变更的备份、进程退出后恢复和重试。
- GUI、命令行与修复入口共用同一套检查。两版都要核对 System32 和 SysWOW64 下的 IME 与代理程序，并分别读取 Registry64、Registry32 的实际注册路径。
- 修改文件前核对来源、目标、重解析点与已有内容。备份按批次隔离，写入前记录撤销信息。失败时逆序恢复。遇到并发改动或未完成的旧重启任务时，保留现场并提示用户。
- 在调用注册助手前验证预期联网策略。离线测试要区分策略写入、系统实际生效和抓包观察。报告观察期间的流量情况时，附上抓包或网络事件记录等证据。
- 默认保护词库、皮肤、备份、未知文件和用户改动。卸载按版本、登记位置、清单和摘要判断归属。清理个人资料必须让用户在界面里单独确认。
- 日志筛选仅用于查看。导出和 Issue 摘要只使用已载入的记录，保留原文。更改脱敏规则时用虚构数据测试，避免读取本机日志或改写系统剪贴板。
- 不要将用户词库、账号信息、本机日志、安装包、临时解包目录或新增二进制副本提交到仓库。

## 怎么验收

在仓库根目录按改动范围执行。详细输入和命令见[构建说明](源码与构建脚本/BUILDING.txt)。

```powershell
cargo fmt --manifest-path native/Cargo.toml -- --check
cargo test --locked --manifest-path native/Cargo.toml
python -X utf8 -I -B .\源码与构建脚本\build_core.py
powershell.exe -NoProfile -File .\tests\install_safety.tests.ps1
python -X utf8 -I -B .\源码与构建脚本\build_variants.py
powershell.exe -STA -NoProfile -File .\tests\preview_ui.ps1 -SaveImages
# 在完成单文件打包后，用实际的输出目录替换下方 dist。
powershell.exe -NoProfile -File .\tests\embedded_core.tests.ps1 -Directory .\dist
git diff --check
```

界面模块只做展示和页面切换。保留安装、卸载和系统操作的确认步骤。预览测试从生成的四份向导提取界面代码，使用模拟状态。检查 build_tmp/ui-preview 下的图片时，请核对按钮是否可见、警告文字是否完整、关闭或返回时是否误选了清理资料。

有两份原始发布档和本地构建输入时，继续运行完整对照。

```powershell
python -X utf8 -I -B .\源码与构建脚本\verify_r4.py .\build_tmp\R4\11.0.7z .\build_tmp\R4\16.11.7z --stage
```

测试不应静默启动安装器、修改系统输入法或清理个人资料。实机安装、卸载和清理应在使用者明确选择的测试环境中进行。

## 提交说明

按目的拆分目录调整、行为修复和验证。说明改了什么、为什么改、测试覆盖了哪些版本，以及哪些步骤仍未验证。如有 AI 协助，注明参与范围和人工需要复核的部分。明确区分代码审查、模拟测试、组装核对和真实系统测试。
