# Pinfind updates · 安装与更新

**Upgrading from 0.0.3 or earlier.** Versions 0.0.2 and 0.0.3 check the previous GitHub address and reject redirected metadata. Quit the old app, then manually install the DMG from [GitHub Releases](https://github.com/kains2866/pinfind/releases/latest) once. Starting with 0.0.4, Pinfind uses `io.github.kains2866.pinfind` and `kains-pinfind` links. macOS may ask for permissions again. Check Launch at Login after upgrading. Avoid running both versions at once.

**从 0.0.3 或更早版本升级。** 0.0.2 和 0.0.3 会拒绝仓库改名后的更新地址。请先退出旧版，再从[版本页](https://github.com/kains2866/pinfind/releases/latest)下载新版 DMG，手动安装一次。从 0.0.4 起，Pinfind 使用新标识 `io.github.kains2866.pinfind` 和 `kains-pinfind` 链接。macOS 可能要求重新授权，升级后请检查登录项。不要同时运行两个版本。

On first launch with the new identifier, Pinfind copies the previous local data directory if the destination is absent and imports missing preferences once. The old profile stays in place. Allow space for a second copy. The filename index may rebuild to apply the new exclusions. A separate CLI cache starts empty.

首次使用新标识启动时，如果新数据目录不存在，Pinfind 会复制上版的本地数据目录，并一次性导入缺少的偏好。旧版数据保留，请为副本留出空间。排除路径变化可能触发文件名索引重建。命令行工具使用独立的新缓存。

The standard release uses **Apple Development** signing without Apple notarization. On first launch, if macOS cannot verify the developer, verify the source and follow [Apple’s Open Anyway instructions](https://support.apple.com/en-us/102445) for Pinfind in **System Settings → Privacy & Security**. Sparkle verifies subsequent updates using Pinfind’s own public key.

常规分发包使用 **Apple Development** 签名，未经 Apple 公证。先从「应用程序」打开一次 Pinfind。如果系统提示无法验证开发者，确认来源可信后，在「系统设置 → 隐私与安全性」中找到 Pinfind，点「仍要打开」并确认。[首次打开说明](GETTING-STARTED.zh-CN.md#首次打开)。后续应用内更新由 Sparkle 使用 Pinfind 独立公钥验签。

## Checking and installing

| 设置 → 关于 | Settings → About |
| --- | --- |
| ![自动检查与手动检查入口](assets/screenshots/about-dark-zh.png) | ![Automatic checks and manual update controls](assets/screenshots/about-dark-en.png) |

- **Settings → About** and the menu bar share **Check for Updates**. Automatic checks run on launch when at least 24 hours have passed since the last automatic attempt. The time is recorded before the request, including when offline. Disabling the switch stops automatic checks. Closing an automatic offer skips that version. Manual checks ignore the interval, switch and skip record.
- [PinfindRelease](../Sources/PinfindApp/PinfindRelease.swift) uses an ephemeral, credential-free request with a 15-second timeout to `https://api.github.com/repos/kains2866/pinfind/releases/latest`. It validates the response origin, stable `pinfind-vX.Y.Z` tag, release page and unique uploaded nonempty DMG. Drafts, prereleases, malformed metadata and network failures cannot produce an up-to-date result. A 404 is reported separately.
- When Sparkle is absent or either signed-update attachment is unavailable or invalid, the only download action is the validated DMG for that tag. Release text is displayed as plain text. The full release link is built from the tag. GitHub source archives are never used.
- [UpdateManager](../Sources/PinfindApp/UpdateManager.swift) owns one session. **Update Now** pins `appcast.xml` and the ZIP to the selected tag. [UpdateTransfer](../Sources/PinfindApp/UpdateTransfer.swift) requires a signed full application item, the matching display version, an increasing integer build, and the exact ZIP URL and byte count. Sparkle 2.11.0 verifies feed signature, bundle identity, ZIP signature before extraction and application signature. Its own automatic checks, installs and profiling are disabled. The older JSON updater, installer and cleanup code remain disconnected.
- Cancel during checking or downloading. During extraction, cancellation takes effect at the next safe callback. After verification, choose **Quit and Update** or cancel. Signing and network failures leave the current app in place. Retry through a fresh check or download the verified release's DMG manually.

「设置 → 关于」和菜单栏共用一个检查入口。默认在启动时检查，每 24 小时最多一次。关闭自动提示会跳过该版本，手动检查仍可看到。点「现在更新」后会下载并验证新版本，再由你确认退出和安装。验证失败会保留旧版。普通源码构建或缺少有效更新附件时，可下载同一版本的 DMG 手动安装。

## Before quitting

The app checks again before consuming the install reply and when AppKit asks to terminate. Finish open sheets and shortcut edits, commit the exclusion field, and shorten any collection text that exceeds its saved limit. Wait for CSV, Markdown or file exports, external-drive preference writes, model downloads, indexing and conversation-cache cleanup. The panel can recheck after the work finishes. Clearing a blocker requires another confirmation. If installation was already scheduled, retry quitting when safe. Closing the progress window cannot silently approve a pending install.

Main and external indexes use their ordinary stop and synchronous save path. Content and conversation caches are derived data. Search text is transient. This flow never edits the original conversation files. See [Privacy](../PRIVACY.md).

## Build and verify the distribution package

The target is unsandboxed macOS 14+ on Apple silicon. [Development prerequisites](DEVELOPMENT.md) apply. The standard release requires an Apple Development identity and the Pinfind Sparkle signing key. Developer ID and Apple notarization are optional. The signed build pins the official SwiftPM binary and checksum in [Package.swift](../Package.swift). `scripts/embed-sparkle.sh` signs nested services, tools and the framework before the host. Ordinary `bash scripts/package.sh` uses no Sparkle signing key and creates a local preview ZIP with manual updates.

```bash
source scripts/swift-environment.sh
bash scripts/build-llama.sh
export PINFIND_SIGN_IDENTITY='Apple Development'
PINFIND_SPARKLE=1 CI=true swift test --jobs 1
python3 scripts/test_sparkle_update.py
bash scripts/build-updates.sh
version=$(plutil -extract CFBundleShortVersionString raw -o - Resources/Info.plist)
python3 scripts/verify-updates.py "dist/pinfind-v$version"
```

The disposable test requires a GUI session and a named signing identity. It builds two temporary hosts with the production driver, a random bundle identifier, a loopback feed and an ephemeral test key. It exercises bad feed and archive signatures, unrelated identifiers, downgrade, damaged app contents, interrupted downloads, two cancellation stages, blocked writes and drafts, and a denied quit. The upgrade case cancels a download, retries in the same process, then installs and restarts. The test checks request counts, the reopened path, preferences, the original sample file and signatures. It leaves the daily installation untouched.

The existing release key stays in the signing machine's Keychain under the account recorded in the [previous release reference](references/previous-release.plist). The appcast must identify the **current** bundle. Compare `generate_keys --account "$account" -p` against `SUPublicEDKey`, using the same account lookup as `scripts/build-updates.sh`. If it is missing, restore the backed-up identity. **Never generate a replacement key** to resolve a missing account. Keep an encrypted backup outside the repository. Never put a private key in source, build logs or release assets.

## Publish a stable release

1. Increment **both** `CFBundleShortVersionString` and `CFBundleVersion` in `Resources/Info.plist`. Update `CHANGELOG.md`, check the previous public version, and verify the intended commit. Reserve a new tag for each release. Keep the old assets intact.
2. Run the tests above and build into a new directory. The optional argument to `bash scripts/build-updates.sh` selects that directory. `scripts/verify-updates.py` compares the signed feed against the bundle ID, version, build, minimum OS, archive URL, size and signature, verifies nested code and compares app files in the ZIP and mounted DMG. Confirm the bundled licenses, launch and data continuity on an isolated Mac account before distribution.
3. For the standard Apple Development release, verify the app, Sparkle components, helper and DMG use the same signing identity. Keep the first-launch instructions and the notarization status current in both READMEs. Retain the exact signed XML and ZIP generated by the script.
4. Create a draft on `kains2866/pinfind` targeting the verified full commit SHA, with a changelog-only body. Use `pinfind-vX.Y.Z` and attach `Pinfind-X.Y.Z.dmg`, `Pinfind-X.Y.Z.zip` and `appcast.xml`. Compare filenames, sizes, uploaded state and hashes against `SHA256SUMS.txt`. The update URL must use `/releases/download/pinfind-vX.Y.Z/`.
5. After approval, mark the stable release as Latest. Verify the tag target and API metadata. Download all three assets into a fresh directory, check them against the original checksum file and run `python3 scripts/verify-updates.py <directory>`. Test upgrading the previous supported signed version in isolation. Confirm the reopened path, new build and preserved data.

If a release is unusable, stop promoting it and publish a corrected higher version and build. For a manual recovery, quit Pinfind and restore a known-good signed app from a verified local archive. Preserve the application data directory. Do not bypass signature validation or overwrite an old tag.
