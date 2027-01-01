# Changelog

## Pinfind 0.0.3 · build 44 · 2026-12-31

### 中文

- 新增可选的「使用 ⌘ 空格接管聚焦搜索」开关（默认关闭，需辅助功能权限），保留原快捷键，关闭或退出后自动交还系统，并在菜单栏提供权限与暂停重试提示。
- 精简状态栏菜单，移除自定义「开机启动」开关行（保留在「设置 → 通用」）。
- 修复 FSEvents 丢事件及祖先目录重扫漏报、增量合并中断残留、深目录文件描述符耗尽、以及 ExFAT 等卷上 NFD 目录名扫描与更新问题。
- 修复关闭设置窗口未提交排除扩展名阻塞更新、`.retryQuit` 阻塞提示未刷新、运行中切换语言后空态按钮错路由与相似图模式断裂，以及操作面板重复触发搜索。

### English

- Added an optional **Replace Spotlight on ⌘ Space** setting (off by default, requires Accessibility access) that preserves your regular global shortcut, restores ⌘ Space on disable or exit, and surfaces pause/permission status in the menu bar.
- Simplified the status bar menu by removing the custom Launch at Login switch row (still available in **Settings → General**).
- Fixed FSEvents overflow and ancestor rescan detection, interrupted merge cleanup, deep-tree file descriptor exhaustion, and NFD directory scanning/updates on normalization-sensitive volumes such as ExFAT.
- Fixed uncommitted excluded file types blocking updates after closing Settings, stale blocker status during update quit retries, live language switches breaking empty-state actions and similarity search, and duplicate refreshes from the action palette.

## Pinfind 0.0.2 · build 43 · 2026-12-31

### 中文

- 应用更名为 Pinfind，采用新的定位针和放大镜图标，沿用本分支的索引、偏好与快捷键。
- 新增正式版检查、跳过版本、签名更新和退出前的编辑与写入检查。
- 降低大型文件名索引的内存占用，加快拼音和类型筛选，改善目录替换后的结果刷新。

### English

- Renamed the app to Pinfind with a new pin and lens icon. Existing settings, shortcuts and indexes carry over from this fork.
- Added stable release checks, version skipping, signed in-app updates and safeguards for drafts and pending writes.
- Reduced large-index memory use, accelerated pinyin and file filters, and improved results after directory replacement.

[Upstream changelog through build 42](docs/references/CHANGELOG.md)
