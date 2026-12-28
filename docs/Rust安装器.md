# Rust 离线安装器 0.2.1

## 旧版卸载时提示 SogouTSF.ime 拒绝访问

0.2.1 用于维护 0.2 已登记的离线安装。请保留原始安装记录和个人资料，在原 Windows 账户内打开 `SogouLite-Rust-0.2.1-x64.exe`。先保存工作，切换至其他输入法，再选择「安装与维护」→「卸载」。

工具先撤销当前用户的搜狗输入法及本工具写入的系统输入服务注册，然后尝试清理已登记的产品项、文件和规则。文件仍被占用时，工具保留已完成的停用操作，撤回本轮清理。出现「已完成停用步骤，卸载尚未完成」时，请重启 Windows 后再次用同一工具选择「卸载」。若显示中断恢复，请先按提示恢复。改为保留旧版本时，可使用「修复缺失项目」后再重启。

本次调整保留 0.2 的安装清单、完整操作顺序和恢复记录格式。不会强制结束进程、修改文件权限或写入重启删除队列。16 项本地测试包含临时目录真实文件锁、分步回退、进程中断和重试。下文记录了 16.11 在虚拟机上的卸载结果。此工具不用于维护 R4 安装器管理的版本。

仅用于 Windows x64 隔离验证。保留原始安装器 EXE，用同一 Windows 账户再次打开即可检查、修复、卸载或继续恢复。请勿在日常使用的系统上试装。

## 材料与构建

源包取自[上游 R4 发布](https://github.com/splanternQAQ/SogouInputMethod_16.11.0.6387_AI_Mod_Ultimate_Lite_Edition/releases/tag/R4_%E4%BF%AEbug%E5%90%84%E7%A7%8Dbug%EF%BC%8C%E5%88%A0%E9%99%A4%E4%B8%80%E4%BA%9B%E6%8C%89%E9%92%AE%EF%BC%8C%E9%87%8D%E5%86%99%E4%BA%86%E5%AE%89%E8%A3%85%E8%AF%B4%E6%98%8E)。两个压缩包含有第三方专有组件，请勿随代码上传或发布。下载后把 11.0.7z 存为 `.local/11.7z`，把 16.11.7z 存为 `.local/16.7z`。精确 URL、发布摘要和内层 7z 摘要在 [pack.py](../tools/pack.py) 中。

准备 x64 Rust、Windows SDK 的 rc.exe、Visual Studio 的 cvtres.exe、系统 tar.exe 和 Python 3.11+。在 x64 VS Developer PowerShell 中执行。使用 MinGW 且路径含中文时，可把 CARGO_TARGET_DIR 设到一个仅含 ASCII 的临时目录。

```powershell
python -I -B tools/pack.py
cargo test --locked --release --features bundled
cargo build --locked --release --features bundled
$exe = Resolve-Path target/release/sogou-setup.exe
$probe = Start-Process -FilePath $exe -ArgumentList '--verify' -WindowStyle Hidden -Wait -PassThru
$probe.ExitCode
```

默认输出在 target/release，如果指定了 CARGO_TARGET_DIR，请相应替换路径。校验退出码 0 表示通过。未启用 bundled 特性时不会开放系统安装。没有源包也可以运行 `cargo test --locked` 验证基础事务。

## 设计范围

- 只采用无组件版中清单列出的程序与系统文件，11.0 共 82 项，16.11 共 122 项。延用上游做法，在两个位数的 IME 目录放置同一份 Broker。构建时读取末尾载荷，排除原安装器、解压器和脚本，运行时 Rust 在内存解压并逐项验证。16.11 的两份菜单修改过的 SogouPY.ime 已失去原厂签名。摘要只能确认文件与清单一致。本地生成的安装器未签名。
- 仅支持全新安装。已有相同产品记录、旧版系统文件、相关待重启操作或目录冲突时拒绝覆盖。11.0 和 16.11 不能直接换装。未实现云组件、手写、旧版本迁移、文件关联、系统应用列表入口及官方助手注册。
- 固定安装到 Program Files (x86) 下的 SogouInput，按 Windows 系统目录定位两套 IME。先检查防火墙策略并为清单内 EXE 设置入站和出站阻止规则，逐条回读。不会写 hosts，也无法据此断言宿主应用加载的 DLL 或 IME 不联网。
- 注册表使用数据类型和原始值回读校验，包含两套 InProcServer32。0.2 通过系统 Windows PowerShell 内置 International 模块管理当前账户的输入法列表。只增减搜狗的输入法标识，要求已配置简体中文，移除时保留其他中文键盘。另用 [TSF 接口](https://learn.microsoft.com/en-us/windows/win32/api/msctf/nf-msctf-itfinputprocessorprofiles-isenabledlanguageprofile) 核对启用状态。不会主动替换默认输入法。
- 安装记录和互斥锁位于 64 位 Program Files 下的 SogouLite.Rust。事务开始时记录目标版本和操作清单摘要，每次写入前先持久化步骤编号。失败后逆序撤销，恢复遇到冲突时暂停并保留状态。卸载时用内置内容恢复本次已经删除的原版文件。未登记的文件不递归删除，清单内文件被改动时会中止操作。修复只补缺失项。
- 不读取或删除个人词库、皮肤、登录数据。保留没有登记的文件可能导致下一次全新安装因为目录非空而停止。不要直接清空目录或删除恢复记录。

## 验收边界

已用真实载荷在临时目录核对文件操作。故障测试覆盖中断重放、写入失败、恢复重试、修复、版本冲突、文件变更和并发锁。测试通过不代表 Windows 系统集成功能已经验收。

首次在 NAS 虚拟机中测试 0.1，16.11 在用户输入法激活后的回读校验中止。回退后复核的程序目录、系统 IME 文件、关键注册项、输入法列表、规则数量和 hosts 摘要均与基线一致。0.2 更新了语言列表处理和界面。

### 2026-12-29 虚拟机手动测试

- Windows 26H2 x64 26300.10251，16.11 无组件版全新安装完成，未重启。用户确认记事本可中文输入。安装器 0.2 SHA-256 为 `c6e0e6183bd4e559a74f23602afeb86a8d7b97fc22ff723057fc9c33e0ee5d5d`。
- 独立比对 122 个文件，大小及摘要全部一致。系统的两套 InProcServer32 分别指向 System32 和 SysWOW64。原有两项输入法保留，搜狗新增一项。默认输入法覆盖设置和 hosts 摘要未变。
- 8 个 EXE 各有入站和出站阻止规则，ActiveStore 中全部启用，路径匹配。没有抓包，不能据此判断输入引擎在其他宿主进程中的网络行为。
- 首轮 PowerShell 的 32 位测试超过 15 秒，后续改用独立 C# 进程，x86 与 x64 均成功创建 TSF 对象。

### 2026-12-29 旧版卸载与重启复查

- 0.2 卸载时遇到 System32 下的 SogouTSF.ime 拒绝访问。再次检查时，搜狗已不在用户键盘列表中，仍有 6 个进程加载输入法模块，122 个文件与清单的摘要全部一致。
- 关机后重新启动，确认两个 IME 均已解除占用。Codex 在原安装账户的交互桌面上操作 0.2.1 的图形界面，选择卸载 16.11.0.6387 并保留个人资料。工具报告完成 197 项变更与核对。测试用程序 SHA-256 为 `2e7e1eb76f13ecdd908bd1218d9dbb8a3a82c3119e32f20e56680a0d714ef5bc`。
- 再次重启 Windows 后独立复查。程序目录 114 个文件和系统目录 8 个文件均已移除。两套 COM、CTF 输入服务和产品注册项均已清除。ActiveStore 和 PersistentStore 中本工具的规则均为 0。原有两项中文键盘仍在。无搜狗待重启文件操作，维护记录中的 installed 和 pending 均为空。
- 本次验证覆盖解除占用后卸载旧版。占用期间的分步撤回与重试已通过本地文件锁测试，仍需在实际加载 IME 的应用中复测。未逐项比对用户私人词库，也未测试 R4 的覆盖安装。

后续在可还原的干净虚拟机分别测试两个版本。验证防火墙规则生效、32 位和 64 位应用的候选与上屏、重启后切换、文件占用导致的失败、关闭程序后的恢复、卸载后既有输入法与个人资料保留。检查真实网络流量时使用合成输入，避免输入个人信息。
