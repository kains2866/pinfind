<p align="center"><img src="docs/assets/icon.png" width="96" height="96" alt="Pinfind app icon"></p>
<h1 align="center">Pinfind</h1>
<p align="center"><strong>Fast local file search for Mac</strong><br>Find files by name, path, pinyin or initials. Search inside selected documents and screenshots.</p>
<p align="center"><a href="#download">Install and update</a> · <a href="#in-use">See it in use</a> · <a href="docs/GETTING-STARTED.md">Get started</a> · <a href="README.zh-CN.md">简体中文</a></p>
<p align="center">Native macOS · Apple silicon · Local processing · MIT source</p>

Press **⌘⇧L** and type a filename. Name search works without extra models or content folders.

| What you want to do | How Pinfind helps |
| --- | --- |
| **Find a file whose name you forgot** | Search words inside indexed screenshots, PDFs and documents, or narrow results by name, folder and type. |
| **Find a Chinese filename** | Try `项目纪要`, `xiangmujiyao` or `xmjy` for `项目纪要.md`. |
| **Gather material for your next task** | Collect results across searches and export their paths and selected excerpts in one list. |

<a id="download"></a>

## Try Pinfind

**Upgrading from 0.0.2 or 0.0.3?** These builds check the previous repository address. When the next release is available, quit Pinfind and install it once from [GitHub Releases](https://github.com/kains2866/pinfind/releases/latest). [Upgrade details](docs/UPDATES.md)

Requires Apple silicon and macOS 14 or later. Tested on macOS 27.0.1. The distribution package uses an Apple Development signature and has not been notarized by Apple.

1. [Download the Pinfind 0.0.3 DMG](https://github.com/kains2866/pinfind/releases/download/pinfind-v0.0.3/Pinfind-0.0.3.dmg). Open it, drag **Pinfind.app** to Applications and open the app from there. [Release notes](https://github.com/kains2866/pinfind/releases/tag/pinfind-v0.0.3) · [Build locally](#build)
2. If macOS cannot verify the developer on first launch, check the download source. If you trust the copy, go to **System Settings → Privacy & Security**, scroll to Security, click **Open Anyway** for Pinfind and confirm. [Apple’s instructions](https://support.apple.com/en-us/102445)
3. Press **⌘⇧L** and try a filename. For words inside files, add a folder in **Settings → Content** and let indexing finish. Press **⌘⇧Y** on a content match to see its text or jump to the relevant PDF page.

After the one-time upgrade, use **Check for Updates** in the menu bar or **Settings → About**. Pinfind checks GitHub at launch up to once every 24 hours. You can turn this off or skip a version. Signed builds verify the download and ask before quitting and reopening. Standard source builds offer a DMG download.

<a id="in-use"></a>

## Three ways to get back to work

### Find the file

Type part of a name, use pinyin initials, or search a phrase inside an indexed document
or screenshot. Select a result, preview it with **⌘Y**, then open it with **Return**.
Content search works after you add a folder and indexing finishes.

![Native dark list showing fictional project files](docs/assets/screenshots/search-dark-en.png)

### Jump to the matching passage

Select a text result and press **⌘⇧Y**. The preview shows the matching line or physical
PDF page. Use the arrows in a long text preview to move between passages. Previously
indexed text can also be searched while an external drive is disconnected.

### Bring the useful pieces together

Add a file with **⌘⇧C**, keep searching, then open the collection with **⌘⇧B**.
Export a list of file paths and selected excerpts for your project.
Originals stay in place; the export does not attach full file contents automatically.

![Native collection with fictional project materials](docs/assets/screenshots/collection-dark-en.png)

These native screenshots show the compact interface with fictional files and paths.
Pinfind hides the conversation category until you enable it. [Asset details](docs/assets/README.md).

<details>
<summary>More interface views: thumbnail grid and file actions</summary>

| Light grid · full-color file icons | Actions · pointer and keyboard |
| --- | --- |
| ![Light grid demo](docs/assets/screenshots/grid-light-en.png) | ![File actions demo](docs/assets/screenshots/actions-dark-en.png) |

Switch between list and grid in the toolbar. Open **Settings** at the bottom right
and select **General** to adjust appearance, language and the global shortcut. Light is the default.
The [About tab](docs/assets/screenshots/about-dark-en.png) includes the update preference and release links.
Right-click a result or press **⌘K** for its available actions.

</details>

## A few shortcuts

| Shortcut | Action |
| --- | --- |
| **⌘⇧L** | Show search (configurable) |
| **Return / ⌘Return** | Open / reveal in Finder |
| **⌘Y / Space** | Preview; press again to close (Space when browsing results) |
| **⌘K** | Actions for the selected result |
| **⌘⇧C / ⌘⇧B** | Add selected file to collection / open collection |
| **⌘⇧Y** | Open a reported PDF match page, or view extracted text when available |
| **⌘/** | Keyboard and search-syntax help |

<details>
<summary>More ways to search: filters, dates, similar images and external drives</summary>

- **Precise conditions:** combine filename/ID text with filters such as `ext:pdf` and `size:>10mb`. Sorting is separate from the filename/content matching mode.
- **Chinese date phrases:** `八月图片` and `八月的图片` mean images modified in August, across all years. The condition chip shows the date basis. `八月拍摄的图片` uses capture dates and requires readable photo metadata; modification dates do not replace missing capture dates.
- **Combined conditions:** `7月微信图片或视频，不超过2MB` and `大于10MB的PDF，不要合同` keep type, indexed modification date, size and text exclusions together. WeChat uses filename/path evidence, not message receipt time. Unsupported conditions remain visible. [Coverage](docs/references/validation/2026-10-18-natural-combinations-build35.md).
- **Similar images · Experimental:** opt in to local semantic search, download its ~865 MB model and index a folder. Describe an image or use **Find Similar Images**. Relevance varies; unindexed content is unavailable.
- **External drives:** keep an offline catalog and reconnect the drive to open files. Offline content depends on what was indexed while connected.
- **Everyday shortcuts:** app launching, drag and drop, favorites, saved searches, calculations such as `128*1.2` and supported unit conversions.

</details>

## Local processing, clear boundaries

OCR, document extraction and optional semantic inference run on your Mac. Content indexing
is limited to folders you choose. No analytics SDK, account requirement or cloud inference
is included. The local database holds **unencrypted extracted text** protected by user-only
filesystem permissions. [Privacy details](PRIVACY.md).

Optional model downloads use Hugging Face and its CDN. Update checks contact GitHub without sending filenames or queries.
Opening a web result or bookmark opens your browser. The update feed and installation behavior
are described in [updates](docs/UPDATES.md).

Extraction has file-size/page limits. Encrypted documents, cloud-only placeholders and some
formats are unsupported. Semantic search is experimental; complex natural-language conditions
and client navigation have documented limits. Network volumes and Intel Macs are outside
the current supported scope. [Upstream build 41 report](docs/references/validation/2026-10-20-release-readiness-build41.md).

<details>
<summary>Responsiveness and measurement scope</summary>

Filename/ID queries use the index directly; filter-only searches skip the semantic model.
Content work yields while you type, scroll or preview. Thumbnail work is limited to visible
items and cached, and background extraction has a shared concurrency budget.

In an isolated native window with 4.62 million synthetic entries, the hidden process’s physical footprint fell from 263.7 to 166.8 MiB. RSS was nearly unchanged. The [benchmark report](docs/PERFORMANCE.md) covers query latency, coverage and disk activity. Actual usage depends on the index and system memory pressure.

</details>

## Help keep Pinfind useful

If Pinfind helped you find something, a star or a short demo helps others discover it.
You can also [report a reproducible issue or contribute](CONTRIBUTING.md), test another
macOS version or improve a translation.

<a id="build"></a>

<details>
<summary>Build from source</summary>

Requires Apple silicon, macOS 14+, Xcode / Command Line Tools with Swift 5.10+,
Git and CMake. Ninja is optional on macOS. Run the following from Pinfind's source
directory. The first build fetches pinned llama.cpp source without model weights.

```sh
source scripts/swift-environment.sh
bash scripts/build-llama.sh
CI=true swift test --jobs 1
bash scripts/build-app.sh
open 'build/release/Pinfind.app'
```

See [development](docs/DEVELOPMENT.md) for packaging and module layout.
The website is maintained separately and is not included in this source tree.

</details>

[Version changes](CHANGELOG.md) · [Roadmap](docs/ROADMAP.md) · [Security](SECURITY.md)

## Open-source credits

Thank you to [Oil Find](https://github.com/oil-oil/oil-find),
[DigUp](https://github.com/ARahim3/DigUp), [llama.cpp](https://github.com/ggml-org/llama.cpp)
and their contributors for the foundations and tools that help make Pinfind possible.
Pinfind is independently maintained and builds on [Fox Find](https://github.com/Livindesign/fox-find) by Livindesign and contributors. [Upstream references](docs/references/README.md) · [Support the original authors](docs/references/SUPPORT.md)

[MIT License](LICENSE) · [Acknowledgments and origins](NOTICE.md) · [Component licenses](THIRD-PARTY-NOTICES.md)
