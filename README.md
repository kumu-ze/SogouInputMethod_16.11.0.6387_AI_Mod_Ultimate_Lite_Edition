# 搜狗拼音 R4 · Rust 安装与维护

为 Windows x64 提供安装、试打、修复和卸载向导。每个版本只需下载一个 EXE，已内置 Rust 核心，无需另装 Rust。

[**查看 16.11 Beta 1 发布说明**](https://github.com/kumu-ze/SogouInputMethod_16.11.0.6387_AI_Mod_Ultimate_Lite_Edition/releases/tag/r4-rust-v0.4.0-beta.1) · [全部版本](https://github.com/kumu-ze/SogouInputMethod_16.11.0.6387_AI_Mod_Ultimate_Lite_Edition/releases) · [使用指南](docs/USAGE.md) · [开发交接](docs/HANDOFF.md)

> [!WARNING]
> 这是非官方预发布版，安装包未签名，完整的实机安装、重启试打和卸载流程仍待验证。请先备份词库与皮肤，在隔离的 Windows 测试环境中使用。遇到安全软件告警时，请停止操作并保留报告。

## 下载 16.11.0.6387

只用本地拼音，选 **Lite**。需要云同步、手写或颜文字，选 **Full**，安装时按需勾选组件。两版都保留本地词典、设置和默认皮肤。

| 无组件版 · Lite | 可加组件版 · Full |
| :---: | :---: |
| [![无组件版安装向导，显示本地输入和联网限制](docs/images/16-lite-install.png)](docs/images/16-lite-install.png) | [![可加组件版安装向导，显示三项可选组件](docs/images/16-full-install.png)](docs/images/16-full-install.png) |
| **[下载 Lite · 50.1 MiB](https://github.com/kumu-ze/SogouInputMethod_16.11.0.6387_AI_Mod_Ultimate_Lite_Edition/releases/download/r4-rust-v0.4.0-beta.1/SogouPinyin-16.11.0.6387-R4-Rust-0.4.0-beta.1-Lite-x64.exe)** | **[下载 Full · 113.9 MiB](https://github.com/kumu-ze/SogouInputMethod_16.11.0.6387_AI_Mod_Ultimate_Lite_Edition/releases/download/r4-rust-v0.4.0-beta.1/SogouPinyin-16.11.0.6387-R4-Rust-0.4.0-beta.1-Full-x64.exe)** |

截图来自 16.11 向导的模拟预览。当前预发布只提供 16.11。源码也支持构建 11.0.0.4909。

<details>
<summary>如何核对下载文件的 SHA-256</summary>

下载 [SHA256SUMS.txt](https://github.com/kumu-ze/SogouInputMethod_16.11.0.6387_AI_Mod_Ultimate_Lite_Edition/releases/download/r4-rust-v0.4.0-beta.1/SHA256SUMS.txt)，在下载目录打开 PowerShell，运行以下命令。

```powershell
Get-FileHash -Algorithm SHA256 .\SogouPinyin-16.11.0.6387-R4-Rust-0.4.0-beta.1-*.exe
```

按文件名找到对应的校验值，核对全部 64 位字符。若不一致，请勿运行。校验值用于检查下载内容与发布文件是否一致，不能代替数字签名。

</details>

## 第一次使用

1. 打开 EXE，核对检测到的版本和安装位置。需要查看每一步改动时，勾选「逐步确认安装」。
2. 确认组件后开始安装。向导会调整 Windows 输入服务、当前账户的默认输入法、防火墙和 hosts。联网限制只覆盖已知程序和域名，云功能可能发送输入内容。
3. 按提示重启，在记事本中切换到搜狗拼音，输入 `nihao` 并按空格，确认「你好」能正常上屏。保留同版 EXE，后续修复和卸载会用到。

**已经装好且能正常输入？** 无需为了更新向导重装。向导中的「上游更新」查询原作者的发布记录，本仓库的更新请看 [Releases](https://github.com/kumu-ze/SogouInputMethod_16.11.0.6387_AI_Mod_Ultimate_Lite_Edition/releases)。

## 遇到问题时

| 遇到的情况 | 建议操作 |
| --- | --- |
| 安装中途退出 | 用同一 Windows 账户重新打开向导，选择「维护管理 → 恢复中断」。保留安装记录和备份目录。 |
| 重启后仍没有候选，或选词无法上屏 | 打开与已装引擎版本一致的安装器，选择「维护管理 → 一键修复」。 |
| 卸载提示文件占用 | 关闭旧向导，保存工作并按提示重启。重新打开同版向导，核对找回的安装目录，选择「维护管理 → 继续卸载」。默认保留个人资料。 |
| 用过早期独立 Rust 0.1 或 0.2 测试版 | 先用原来的 `SogouLite-Rust-x64.exe` 恢复或卸载，重启后再打开新版向导。 |

需要反馈时，在「查看日志」中选择「复制 Issue 摘要」或「导出日志」。分享前请检查个人路径和账号信息，按[反馈模板](.github/ISSUE_TEMPLATE/installer.md)补充复现步骤。换装、恢复联网和清理资料的细节见[安装与维护指南](docs/USAGE.md)。

## 开发与维护

默认分支为 `refactor/r4-rust`。Rust 0.4 负责文件写入与恢复、注册表值操作和卸载清单核验。PowerShell 负责安装流程及 Windows 系统操作，界面使用 WinForms。输入引擎仍由搜狗提供。

| 任务 | 入口 |
| --- | --- |
| 从源码构建 | [环境与外部输入](源码与构建脚本/BUILDING.txt) · [生成四种向导](源码与构建脚本/build_variants.py) · [回归测试](tests/) |
| 修改向导 | [安装流程](源码与构建脚本/setup_gui.ps1) · [界面布局](源码与构建脚本/ui/installer.ps1) · [按钮状态](源码与构建脚本/ui/entry_actions.ps1) |
| 维护 Rust 核心 | [核心说明](docs/RUST-CORE.md) · [事务记录](native/src/journal.rs) · [卸载与重试](native/src/removal/) |
| 了解改动和测试范围 | [交接文档](docs/HANDOFF.md) · [协作指南](AGENTS.md) · [R4 审查记录](docs/R4-REVIEW.md) |
| 查找历史资料与资源 | [技术报告](docs/reports/) · [旧工程](archive/) · [皮肤收藏](assets/skins/) · [皮肤编辑器](tools/skin-editor/) |

GitHub 自动生成的源码压缩包不含完整构建输入。16.11 沿用 R4 对两份 `SogouPY.ime` 设置菜单入口的修改，原厂签名已失效。

## 许可与致谢

感谢 [splanternQAQ 的原项目](https://github.com/splanternQAQ/SogouInputMethod_16.11.0.6387_AI_Mod_Ultimate_Lite_Edition) 和各位素材作者。本项目与搜狗官方无隶属关系。

**仅供非商业使用，禁止倒卖和二次打包售卖。** 本仓库有权授权的新增代码和文档适用 [PolyForm Noncommercial 1.0.0](LICENSE)，具体允许的用途和机构范围以许可原文为准。上游代码、搜狗程序、插画和皮肤等材料保留各自的权利与许可条件，详见[第三方声明](NOTICE.md)。
