# R4 安装器开发交接

**接手分支为 `refactor/r4-rust`，核心版本为 0.4.0，代码验收点为 `7253fe6`。** 当前已完成本地构建和离线回归。下一项是用本次构建的 EXE 在隔离的 Windows x64 环境手动验证安装、重启、输入和卸载。

[项目首页](../README.md) · [使用指南](USAGE.md) · [构建说明](../源码与构建脚本/BUILDING.txt) · [协作约定](../AGENTS.md) · [许可范围](../NOTICE.md)

## 先分清版本

| 参照点 | 用途 |
| --- | --- |
| `1288f9c` | 上游仓库的早期源码。与发布档内容有差异 |
| `restore/r4-source` · `2e92412` | 核对从 R4 还原的脚本和适配过的打包流程 |
| `fix/r4-installer-safety` · `7cab5af` | 对照 [R4 安全修复和向导调整](R4-REVIEW.md) |
| `3a9bebf` | Rust 0.3 独立核心，旧向导需要保留原配核心 |
| `36403df` | Rust 0.4 单文件安装器、卸载重试、自定义路径、日志导出和新界面 |
| `7253fe6` | 控件命名、入口状态拆分、清单一致性测试、区分 fork 和上游更新 |

旧的 `rust-installer` 分支是 0.2 系列原型。维护不同分支时先检查 `git status -sb` 和 `git worktree list`。查看本轮差异可用 `git diff --stat 3a9bebf..7253fe6`。

## 沿一次操作读代码

1. **生成与封装**　[build_core.py](../源码与构建脚本/build_core.py) 构建 x64 核心，写入摘要并组装卸载脚本。[build_variants.py](../源码与构建脚本/build_variants.py) 生成四份向导。[package_format.py](../源码与构建脚本/package_format.py) 封装向导、核心、载荷与解包工具。修改模板后必须重新生成，最终交付物是每个包型一个 EXE。
2. **打开向导**　[installer.ps1](../源码与构建脚本/ui/installer.ps1) 组装控件。[setup_gui.ps1](../源码与构建脚本/setup_gui.ps1) 的 `Get-SgInstallState` 检测安装。随后 [entry_actions.ps1](../源码与构建脚本/ui/entry_actions.ps1) 决定安装按钮、禁用原因和维护提示。修改提示时同时看 [preview_ui.ps1](../tests/preview_ui.ps1)。
3. **确认安装**　`Invoke-SgSelectedInstall` 再次核对目标。[install_safety.ps1](../源码与构建脚本/shared/install_safety.ps1) 协调注册和联网策略。[Rust 核心](RUST-CORE.md) 负责文件事务、注册表值和恢复。PowerShell 仍负责向导、系统操作编排和原生助手调用。搜狗引擎、注册助手和网页运行库没有完整源代码。
4. **卸载与重试**　[uninstall_host.ps1](../源码与构建脚本/shared/uninstall_host.ps1) 协调 Windows 操作。[removal_retry.ps1](../源码与构建脚本/removal_retry.ps1) 查找遗留清单。[removal](../native/src/removal/) 按版本、路径和摘要复核。重试只处理可确认归属的文件，不能重复清理个人资料。
5. **复现问题**　用「查看日志 → 复制 Issue 摘要」记录向导编号和错误。原文可能含个人路径。检查脱敏结果后再分享，详见[反馈模板](../.github/ISSUE_TEMPLATE/installer.md)。

## 常见故障的分界

| 现象 | 第一处检查 | 处理原则 |
| --- | --- | --- |
| 「请先恢复中断」 | Program Files 下 `SogouAI.InstallState` 里的 `active.json` | 同账户使用向导恢复，保留事务与备份 |
| 重开向导回到 C 盘 | `Get-SgInstallHistory` 读取的 `committed.json`，再查原路径的 `SGAI-files.json` | 历史只辅助选址。多处记录冲突时不得凭时间猜测删除目标 |
| IME 或 Resource.dll 被占用 | 记录原路径、版本、文件占用提示和是否重启 | 关闭旧向导并按提示重启，同版向导继续卸载。摘要变化的文件保留 |
| 找不到内置核心或摘要不符 | 构建输入和成品 SHA-256，是否混用了其他构建的脚本 | 从同一检出重新生成与打包，不跳过校验 |
| 日志和实际包型不同 | 查看日志标题的来源、当前向导编号和原安装包 | 本次无记录时可能显示同大版本的历史日志 |

## 从干净检出开始

需要 Windows PowerShell 5.1 x64、Python 3.12+ 和支持 2024 edition 的 Rust x64 工具链。下面的验证无需执行安装器。逐项运行，失败后先排查再继续。

```powershell
git status -sb
cargo fmt --manifest-path native/Cargo.toml -- --check
cargo test --locked --manifest-path native/Cargo.toml
python -X utf8 -I -B .\源码与构建脚本\build_core.py
powershell.exe -NoProfile -File .\tests\install_safety.tests.ps1
python -X utf8 -I -B .\源码与构建脚本\build_variants.py
powershell.exe -STA -NoProfile -File .\tests\preview_ui.ps1 -SaveImages
```

完整对照还需要两份 R4 发布档、指定版本的官方输入文件和运行库。按[构建说明](../源码与构建脚本/BUILDING.txt)准备输入并运行 `verify_r4.py --stage`、编译、打包和成品校验。使用新的输出目录，保留 SHA256SUMS.txt。若 Windows GNU 工具链提示 dlltool 无法启动 as，请先确认汇编器及其依赖可用，并将 CARGO_TARGET_DIR 指向纯英文路径。

## 验证记录与剩余工作

Codex 协助完成本轮 Rust 卸载、单文件封装、界面、回归测试及文档整理。以下均为隔离测试或构建检查。

- Rust 格式检查、14 项常规单测通过。另用四份实际载荷加同版核心，在临时目录验证两个 IME 和 Resource.dll 锁定、释放与重试。
- Windows PowerShell 5.1 安装保护测试通过。四份载荷分别通过旧版清单、路径找回、修改后保留和重试阻断测试。
- 四种向导在默认尺寸、800 × 600 和 800 × 560 通过界面测试。两份 R4 发布档组装对照通过，覆盖 18 种组件选择。
- 本次使用重新编译的向导和已核对的本地载荷打包。四个成品通过两种工具解包对照、内置核心通信与清理、损坏及截断检查。未提交成品和本地日志。
- 在仅含 Git 跟踪文件的副本中离线重编 Rust 核心，重新生成四份向导，默认尺寸预览和安装保护集成测试通过。两次构建的核心源码输入摘要一致，生成的 EXE 摘要不同。向导文本的差异限于核心摘要、关联脚本摘要和向导编号。请按同一批次的校验文件比对成品，不要混用不同批次的载荷和向导。

下列项目由人工在隔离环境验收。每次记录 Git 提交、安装包 SHA-256、向导编号、Windows 版本、引擎、包型和组件选择。

- [ ] 16.11 无组件版安装到 D 盘自定义目录，重启后在 32 位与 64 位程序试打、选词、打开设置。
- [ ] 保留个人资料卸载。遇占用时退出旧向导、重启，再次打开并确认找回原目录。验证已修改文件、词库和皮肤仍在。
- [ ] 在单独测试数据上验证资料清理的默认值、取消和二次确认，核对未知文件未被删除。
- [ ] 复测 11.0、可选组件、换装、修复与中断恢复。分别记录联网策略写入、系统生效状态和实际流量观察。
- [ ] 对安全软件告警保留检测名称、文件摘要和报告，未核实前暂停该包测试。对外分发前逐项核对第三方授权。

需要回退代码时先在独立分支对照相应提交。回退 Git 提交不会恢复已经修改的 Windows 文件、注册表或联网策略。系统恢复请使用同版向导及保留的备份。
