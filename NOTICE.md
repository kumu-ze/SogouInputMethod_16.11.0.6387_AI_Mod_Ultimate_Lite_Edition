# 代码与素材来源

本分支由 [kumu-ze](https://github.com/kumu-ze) 维护，和搜狗官方没有隶属关系。感谢上游作者 [splanternQAQ](https://github.com/splanternQAQ) 和各位素材作者。

| 内容 | 来源及使用范围 |
| --- | --- |
| 上游工程、构建脚本及说明 | [上游仓库](https://github.com/splanternQAQ/SogouInputMethod_16.11.0.6387_AI_Mod_Ultimate_Lite_Edition) 的 [原始说明](https://github.com/splanternQAQ/SogouInputMethod_16.11.0.6387_AI_Mod_Ultimate_Lite_Edition/blob/1288f9cc123870fb34f6b8cbaf12aed458ad954f/README.md) 声明仅供学习交流，禁止倒卖、商用和二次打包售卖。保留上游及相关权利人的权利。 |
| R4 向导和维护脚本 | 从上游 11.0、16.11 的 [R4 发布档](https://github.com/splanternQAQ/SogouInputMethod_16.11.0.6387_AI_Mod_Ultimate_Lite_Edition/releases) 核对还原。还原基线为 `2e92412`，Python 打包流程有适配。 |
| 本分支新增实现 | Rust 文件事务与卸载、界面修改、测试和维护文档中可独立授权的新增部分，适用 [PolyForm Noncommercial 1.0.0](LICENSE)。改动沿革见[交接文档](docs/HANDOFF.md)。 |
| 软件与资源 | 搜狗输入法、程序组件、词库、图标、[皮肤编辑器](tools/skin-editor/)、[皮肤收藏](assets/skins/)、截图和归档材料的权利归相应权利人。保留文件及目录内的署名。 |
| 依赖与构建工具 | Rust 依赖版本以 [Cargo.lock](native/Cargo.lock) 为准。各依赖及 [PS2EXE](https://github.com/MScholtes/PS2EXE)、[7-Zip](https://www.7-zip.org/license.txt) 等分别适用其自身条款。发布前请核对实际随包内容所需的许可、署名和其他义务。 |

## 许可范围

[LICENSE](LICENSE) 收录标准英文原文，SPDX 标识为 `PolyForm-Noncommercial-1.0.0`。许可只涵盖本分支有权按该许可提供的新增部分。对混合来源的文件，上游原有部分及还原内容仍由相应权利人决定授权范围。该许可不能单独作为分发完整安装包的依据。

转发受许可内容时，请一并提供许可文本或[官方链接](https://polyformproject.org/licenses/noncommercial/1.0.0)，并保留许可要求传递的声明。具体条件以许可原文为准。

## 冬日版插画

以下为[向导主题配置](源码与构建脚本/build_variants.py)中的作品链接，保留上游署名。链接用于标识来源，不代表已取得再分发许可。

| 引擎 | 无组件版 | 可加组件版 |
| --- | --- | --- |
| 11.0 | [Pixiv 153634557](https://www.pixiv.net/artworks/153634557) | [Pixiv 153612548](https://www.pixiv.net/artworks/153612548) |
| 16.11 | [Pixiv 153682876](https://www.pixiv.net/artworks/153682876) | [X @SeKZpeODgeODjg](https://x.com/SeKZpeODgeODjg/status/2136138823830745162) |

发现遗漏或权利问题，请联系仓库维护者，并提供相关文件路径和来源。公开反馈时请勿附上身份证件、私人联系方式或未脱敏日志。
