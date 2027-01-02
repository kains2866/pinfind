# Privacy / 隐私

Pinfind processes filenames and selected file contents on your Mac. This build
has no analytics SDK, account login or cloud inference.

## What stays locally

- Filename/path, size, date and type indexes.
- Text extracted by Vision OCR and document readers from chosen content folders.
- Optional semantic vectors, snippets, page references and file fingerprints.
- Favorites, saved searches, preferences and external-drive catalogs.
- When enabled, local Codex, Claude Code and WorkBuddy conversation titles and
  visible user/assistant messages. This feature is off by default, with separate
  source switches. It does not read authentication files, hidden reasoning or tool
  output, and does not connect to providers to fetch cloud histories.

App data uses `~/Library/Application Support/io.github.kains2866.pinfind/`.
On the first [upgrade](docs/UPDATES.md) from builds through 44, the app copies its previous local profile into the new location if absent. This can include extracted content and conversation caches. The old directory stays on disk. Clearing the new profile does not clear the previous copy. Other products' profiles stay separate.
The content database contains **plaintext extracted
content**. Its folder/file permissions are restricted to the current user;
the database is not separately encrypted. Other software with access to your
user account may be able to read it. Removing the application does not delete it.

Content indexing is opt-in per folder. Name indexing may cover more locations,
subject to your settings and macOS permissions. macOS can ask for Downloads,
Documents or Desktop access. Full Disk Access is not required for basic use.
Cloud placeholders are not downloaded automatically for content extraction.

The optional **⌘ Space** shortcut is off by default. If you enable it and grant
Accessibility access, a macOS session event tap receives key presses and releases.
Pinfind checks key codes and the modifiers on Space to recognize this shortcut.
The tap does not read typed text, save keystrokes or send them anywhere. Turning
the option off or exiting Pinfind removes the tap. Your regular global shortcut
works without this permission. You can revoke access in **System Settings →
Privacy & Security → Accessibility**.

Conversation copies are stored in `ai-topics/index.sqlite` inside that directory. They are
compressed, **not encrypted**. Source databases and transcripts are read-only.
Disabling a source stops its searches; **Turn off and clear local conversation
copies** removes Pinfind's derived conversation cache, leaving original chats
untouched. Opening a conversation launches its original app; that app's own
network behavior applies. Copying content places the selected conversation in
the system clipboard, where other clipboard applications may access it.

## Network activity

- At launch, Pinfind checks the public GitHub Releases API for `kains2866/pinfind`
  at most once per 24 hours by default. Turn off **Settings → About → Check for
  Updates Automatically** to check manually only. Requests expose your IP address
  and normal network metadata. They carry no search queries, indexed files or chat
  data. The check uses an ephemeral session without cookies or credentials.
  Choosing **Update Now** contacts GitHub and its download CDN for the signed
  appcast and archive. Sparkle system profiling is disabled. Release links and
  manual DMG downloads open in your browser.

- Selecting **Download Local Models** connects to Hugging Face and its CDN to
  download pinned model files (~865 MB). Requests reveal normal connection data
  such as your IP address to those services. Files and search queries are not
  sent to a remote inference service. Model files are size/SHA-256 checked.
- Opening a web search result or bookmark launches your browser and the target
  site's normal privacy policy applies.
- Building from source fetches dependencies from GitHub; tool installation may
  use package registries. This is separate from app search activity.

## Your controls

In **Settings → General → Privacy & History**, you can separately stop saving
searches and recently opened files. Both are enabled by default. Pinfind keeps up
to 20 searches and 12 recently opened file paths in local preferences. It also
learns how to rank results from up to 1,000 query and target pairs. Turning either
setting off pauses this learning and keeps existing records. Home screen switches
only change which items appear. **Clear History** removes all three kinds of
records after confirmation. It keeps favorite files and saved searches.

Pause content indexing or remove content folders in Settings. Semantic indexing
can be disabled independently. Review the clearing/rebuilding dialogs before
deleting caches; they explain what is removed. Search data is not a backup of
your original files. Never include private file paths, OCR text or database files
in a public issue. See the getting-started guide for uninstall instructions.

文件与查询在本机处理。默认在启动时向 GitHub 检查 Pinfind 正式版，每 24 小时最多一次，可在「设置 → 关于」关闭。检查不会发送搜索内容、文件或对话。确认下载更新或本地模型时会联网，服务方可见 IP 地址。内容缓存保存未加密文字，
受当前用户的文件权限保护。退出/删除 App 不会自动删除缓存，目录权限可在系统设置撤销。
从 build 44 或更早版本[升级](docs/UPDATES.md)时，首次启动会在新目录不存在时复制旧版数据，可能包括已提取的正文和本地对话缓存。旧目录会保留。清除新版缓存不会删除旧版的副本。
本地 AI 对话搜索默认关闭，开启后仅只读指定来源的本地可见消息；压缩副本不加密，
可在设置中关闭并清除，原会话不受影响。复制内容会写入系统剪贴板。

在「设置 → 通用 → 隐私与历史记录」可以分别关闭搜索历史和最近打开的文件记录。两项默认开启，本机偏好设置中最多保留 20 条搜索、12 条最近打开的文件路径，以及用于结果排序的 1,000 组搜索词与打开目标。关闭任一项会暂停学习排序偏好，已有记录会保留。首页开关只影响显示。确认「清空历史记录」会删除这三类记录，保留收藏文件和已保存的搜索。

⌘ 空格接管默认关闭。开启并授权「辅助功能」后，Pinfind 通过 macOS 会话事件过滤器接收按键按下和松开事件，检查键码和空格键的修饰键来识别该组合键。过滤器不读取输入文字，不记录或上传按键。关闭开关或退出 Pinfind 即移除过滤器。普通全局快捷键无需此权限。你可以在「系统设置 → 隐私与安全性 → 辅助功能」撤销授权。
