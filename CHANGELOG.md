# Changelog

## Pinfind 0.0.6 · build 47 · 2027-01-02

### 中文

- 拖动搜索窗口的顶栏或底栏空白处，靠近屏幕中线时会自动吸附。按 ⌘0 回到中央，按 ⌘⇧P 钉住窗口，切换应用时也能保留搜索结果。
- 列表和宫格都支持按住 ⌘ 多选或按住 ⇧ 连选。按 ⌘K 可批量打开文件、复制路径或加入收集篮。结果刷新后会保留选择，执行操作前会重新核对文件。
- 首页可以显示最近搜索、收藏和最近打开的文件。在「设置 → 通用 → 隐私与历史记录」中，可分别控制记录和显示哪些内容。清空历史记录会保留收藏和已保存的搜索。
- 更新窗口沿用搜索主窗口的按钮和滚动效果。滚动版本说明时，版本号和操作按钮始终可见。下载时同时显示已下载大小、总大小和百分比。
- 修复搜索窗口开合时的偏移、滚动结束后部分结果不再刷新，以及操作菜单遮挡时按钮误亮的问题。
- 修复外置磁盘取消弹出后搜索未恢复、解锁后快捷键失效，以及部分非英文文件名仅改变大小写后索引未更新的问题。

### English

- Drag an empty part of the search header or footer to move the window. It snaps to the center lines of the screen. Press ⌘0 to center it or ⌘⇧P to keep it visible when switching apps.
- Use ⌘-click or ⇧-click to select multiple results in list and grid views. Press ⌘K to open files, copy paths or add items to a collection in one step. Pinfind preserves selections across refreshes and rechecks files before acting on them.
- Show recent searches, favorites and recently opened files on the home screen. Choose what to save and what to show in Settings → General → Privacy & History. Clearing history keeps favorites and saved searches.
- The update window now uses the search panel’s buttons and scrolling behavior. Versions and actions stay visible as you scroll the release notes. Downloads show the amount received, total size and percentage together.
- Fixed window drift when showing or hiding search, results that stopped refreshing after scrolling, and buttons lighting up behind menus.
- Fixed search failing to resume after a canceled drive ejection, shortcuts failing after unlocking the Mac, and missed index updates after case-only changes to some non-English filenames.

## Pinfind 0.0.5 · build 46 · 2027-01-01

### 中文

- 输入完整应用名（如 `X.app`）时，回车不会再误开名称仅部分匹配的应用。仍可手动选中并打开这些结果。
- 应用从列表中消失时，相关操作面板会关闭。启动期间连续按回车只发出一次请求，启动完成也不会关闭新的搜索窗口。
- 选中的文件被删除后，回车不会打开相邻文件。同一路径的文件被替换后，旧收藏不会打开或定位到新文件。
- 在 AI 对话中改搜其他关键词后立即按回车，不会再打开上一次的结果。恢复已保存的搜索、后退或前进时会回到正确的分类。
- 调整窗口宽度导致宫格换列时，原本可见的选中项会留在视野内。
- 修复「应用程序」按大小排序和筛选时把应用大小算作零的问题。列表和宫格会显示计算出的应用包大小。

### English

- Typing a full app name such as `X.app` and pressing Return no longer opens a partial match. You can still select and open those results manually.
- The actions panel closes when its app disappears. Repeated presses of Return send only one launch request while an app is opening, and completing a launch no longer hides a newer search.
- Deleting the selected file no longer selects a neighboring file. If another file takes its place at the same path, the old favorite can no longer open or reveal the replacement.
- Pressing Return immediately after changing an AI conversation query no longer opens the previous result. Saved searches, Back and Forward now restore the correct category.
- A visible selection stays in view when resizing the window changes the number of grid columns.
- Sorting and filtering by size in Applications now use the contents of each app bundle. List and grid views display the calculated sizes.

## Pinfind 0.0.4 · build 45 · 2027-01-01

### 中文

- 首页「应用程序」汇集多个安装位置的应用，支持别名、全拼和首字母搜索。即使文件索引尚未完成，也能浏览应用。
- 同名网页应用会标注来源浏览器，例如「X · Chrome」和「X · Ego」。快速启动中已显示的应用不再重复出现在文件列表里。输入 `X.app` 时，快速启动只匹配完整的应用包文件名。
- 修复后退或刷新时选错文件、快速启动与文件同时选中，以及结果变少后滚动越界的问题。切换列表和宫格时，选中项会自动滚动到可见位置。
- 收藏和历史记录会保留「仅此目录」或「包含子目录」的选择。位置菜单会勾选自然语言查询实际使用的目录。
- 修复后台刷新应用列表时，AI 对话搜索中出现应用并抢占回车操作的问题。
- 更新检查改用新的 Pinfind 仓库地址。首次启动时可从旧版复制本地数据并导入缺少的偏好设置，保留旧版数据目录。

### English

- Browse apps from multiple installation locations in Applications, even while file indexing is in progress. Search by alias, full pinyin or initials.
- Web apps with the same name now show their browser, such as X · Chrome and X · Ego. Apps shown in Quick Launch no longer appear twice. Typing `X.app` in Quick Launch now matches only the complete bundle filename.
- Fixed incorrect selections after going back or refreshing, simultaneous app and file selections, and scrolling past the last result when the list shrinks. Switching between list and grid keeps the selection in view.
- Saved searches and history now remember whether to include subfolders. The location menu reflects the folder used by natural language queries.
- Fixed background app refreshes inserting launchers into AI conversation results and intercepting Return.
- Update checks now use the new Pinfind repository. On first launch, Pinfind can copy local data and import missing preferences from the previous version while keeping the original data directory intact.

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
