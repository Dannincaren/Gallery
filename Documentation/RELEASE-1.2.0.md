# Gallery 1.2.0

## 下载与升级 · Downloads

适用于 macOS 14 及以上。点按  菜单中的「关于本机」查看芯片或处理器。

Requires macOS 14 or later. Check the chip or processor in  → About This Mac.

| Mac | 下载 · Download |
| --- | --- |
| Apple 芯片 · Apple silicon | [Gallery-macOS-arm64.zip](https://github.com/Dannincaren/Gallery/releases/download/v1.2.0/Gallery-macOS-arm64.zip) |
| Intel | [Gallery-macOS-x86_64.zip](https://github.com/Dannincaren/Gallery/releases/download/v1.2.0/Gallery-macOS-x86_64.zip) |

**从旧版升级**　请在本页手动选择对应的 ZIP。1.1.0 可从「检查更新」中的「版本说明」进入。先停用主题并正常退出 Gallery，再解压并替换「应用程序」里的 Gallery.app。现有主题库会保留。自 1.2.0 起，应用内下载会自动匹配这台 Mac 的芯片。

**Upgrading from an earlier release?** Choose the ZIP for your Mac on this page. In 1.1.0, use the release notes link after checking for updates. Stop the active theme, quit Gallery, unzip the download and replace Gallery.app in Applications. Your theme library stays in place. Starting with 1.2.0, in-app downloads select the build for your Mac.

## 简体中文

- **映射按素材分组。** 点按卡片或小图标即可编辑配对。已选光标排在列表开头，其他已配对光标会显示所属素材。支持模糊搜索、撤回、重做和恢复默认。共用同一素材的光标共享大小、热点和动画。
- **角色和版本更灵活。** 可以从任一动画状态新建角色，也能从其他主题添加版本。移除常态后，平时使用系统光标，其他状态的动画仍可生效。删除版本前可以核对预览。
- **帧序列可独立保存。** 最多 480 帧。移动帧保留编号，复制帧带副本号，追加帧接续之前的编号。支持撤回、重做和恢复原始帧。修复保存时可能卡住的问题。
- **日常使用。** 微调深浅色橱窗和提示按钮，改进摇动定位。菜单栏和启动选项可以启用上次使用的主题。加快点按反馈默认关闭。
- **性能。** 减少主题加载、素材分组和预览中的重复工作，优化动画调度，减少静止时的唤醒。

## English

- **Map by material.** Click a card or cursor icon to edit assignments. Selected cursors appear first, and other assigned cursors show their material. Search, undo, redo or restore default assignments. Cursors sharing a material share its size, hotspot and animations.
- **Manage roles and variants.** Create a role from any animation state or add a variant from another theme. Remove Normal to use the system cursor between animations. Review a variant before deleting it.
- **Save frame edits.** Sequences support up to 480 frames. Moving a frame keeps its number, copies get a suffix and appended frames continue the numbering. Undo, redo and restore the original sequence. This release also fixes a possible freeze when saving.
- **Everyday use.** Refined light and dark gallery cards, consistent dialog buttons and improved shake detection. The menu bar and launch options can apply the last used theme. Faster click feedback remains off by default.
- **Performance.** Reduced repeated work when loading themes, grouping materials and drawing previews. Refined animation timing and reduced idle wakeups.

两个安装包均采用临时签名，未经 Apple 公证。校验值见 [SHA256SUMS.txt](https://github.com/Dannincaren/Gallery/releases/download/v1.2.0/SHA256SUMS.txt)。Gallery 使用 macOS 私有光标接口，部分应用自行绘制的光标可能保持原样。

Both packages are ad-hoc signed and have not been notarized by Apple. See [SHA256SUMS.txt](https://github.com/Dannincaren/Gallery/releases/download/v1.2.0/SHA256SUMS.txt) for checksums. Gallery uses private macOS cursor interfaces. Some apps draw their own cursors and may keep their appearance.
