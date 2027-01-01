<p align="center"><img src="docs/assets/icon.png" width="96" height="96" alt="Pinfind 应用图标"></p>
<h1 align="center">Pinfind</h1>
<p align="center"><strong>在 Mac 上快速找文件</strong><br>按文件名、路径、全拼或首字母查找，也能在选定目录中搜索文档正文和截图文字。</p>
<p align="center"><a href="#download">安装与更新</a> · <a href="#in-use">看看怎么用</a> · <a href="docs/GETTING-STARTED.zh-CN.md">开始使用</a> · <a href="README.md">English</a></p>
<p align="center">原生 macOS · Apple 芯片 · 本机处理 · MIT 源码</p>

按 **⌘⇧L** 输入一部分文件名即可查找，无需下载模型或添加内容文件夹。

| 你想做什么 | Pinfind 怎么帮你 |
| --- | --- |
| **忘了文件名，找回那份文件** | 搜索已索引的截图、PDF 和文档里的文字，也能按名称、目录和类型缩小范围。 |
| **按拼音找中文文件** | 输入 `项目纪要`、`xiangmujiyao` 或 `xmjy`，都可以找到 `项目纪要.md`。 |
| **资料散在各处，为下一步整理好** | 跨多次搜索收集结果，统一导出文件路径与所选摘录。 |

<a id="download"></a>

## 开始体验

**从 0.0.2 或 0.0.3 升级**　这两个版本仍会检查旧仓库地址。下一版发布后，请退出 Pinfind，从[正式版页面](https://github.com/kains2866/pinfind/releases/latest)手动下载安装一次。[升级说明](docs/UPDATES.md)

支持 Apple 芯片和 macOS 14 或更高版本，已在 macOS 27.0.1 上测试。分发包使用 Apple Development 签名，未经 Apple 公证。

1. [下载 Pinfind 0.0.3 的 DMG](https://github.com/kains2866/pinfind/releases/download/pinfind-v0.0.3/Pinfind-0.0.3.dmg)，打开后将 **Pinfind.app** 拖到「应用程序」，再从那里打开。[版本说明](https://github.com/kains2866/pinfind/releases/tag/pinfind-v0.0.3) · [本地构建](#build)
2. 如果首次打开时 macOS 提示无法验证开发者，请先核实下载来源。确认可信后，到 **系统设置 → 隐私与安全性**，向下滚动到「安全性」，找到 Pinfind，点 **「仍要打开」** 并按提示确认。[Apple 的说明](https://support.apple.com/zh-cn/102445)
3. 按 **⌘⇧L** 输入文件名。要搜文件里的文字，请在「设置 → 内容」添加文件夹，等待索引完成。选中正文命中的文件后按 **⌘⇧Y** 查看文字或跳到 PDF 对应页。

完成这次手动升级后，可从菜单栏或「设置 → 关于」检查更新。默认在启动时检查 GitHub 正式版，每 24 小时最多一次。可关闭自动检查或跳过某一版。带更新器的版本会先验证下载，再由你确认退出、安装和重启。普通源码构建提供 DMG 下载。

<a id="in-use"></a>

## 三种场景，接着把事情做完

### 找回那份文件

输入文件名的一部分、拼音首字母，或已索引文档、截图中的一句话。
选中结果，按 **⌘Y** 预览，再按 **Return** 打开。
内容搜索需要先添加文件夹，并完成索引。

![原生深色列表，展示虚构的项目文件](docs/assets/screenshots/search-dark-zh.png)

### 跳到命中的段落

选中正文结果后按 **⌘⇧Y**，查看匹配的行或 PDF 物理页。长文本预览里可以用上下箭头
切换命中段落。拔出外置盘后，仍能找到之前索引过的文件名和缓存正文。

### 把有用的材料放到一起

按 **⌘⇧C** 加入文件，接着搜索，再按 **⌘⇧B** 打开收集篮。
导出路径清单和所选摘录，用于项目整理。
原文件保留在原位，导出时不会自动附上文件全文。

![原生收集篮，展示虚构的项目材料](docs/assets/screenshots/collection-dark-zh.png)

以上截图来自紧凑版原生界面，文件和路径均为虚构示例。
当前分支默认隐藏未启用的对话分类。[素材说明](docs/assets/README.md)。

<details>
<summary>更多界面：缩略图宫格与文件操作</summary>

| 浅色宫格 · 彩色文件图标 | 文件操作 · 鼠标与键盘均可用 |
| --- | --- |
| ![浅色宫格演示](docs/assets/screenshots/grid-light-zh.png) | ![文件操作菜单演示](docs/assets/screenshots/actions-dark-zh.png) |

工具栏可切换列表和宫格。打开右下角的**设置**，在「通用」调整外观、语言和全局快捷键。默认使用浅色。[「关于」](docs/assets/screenshots/about-dark-zh.png)提供更新开关和版本下载入口。
右键结果或按 **⌘K**，查看当前结果可用的操作。

</details>

## 常用按键

| 按键 | 功能 |
| --- | --- |
| **⌘⇧L** | 唤出搜索，可在设置更改 |
| **Return / ⌘Return** | 打开 / 在 Finder 中显示 |
| **⌘Y / 空格** | 预览，再按关闭；空格需先进入结果浏览状态 |
| **⌘K** | 当前结果的操作菜单 |
| **⌘⇧C / ⌘⇧B** | 将选中文件加入收集篮 / 打开收集篮 |
| **⌘⇧Y** | 打开 PDF 中对应的内容页；其他可用结果显示识别文字 |
| **⌘/** | 按键与搜索语法说明 |

<details>
<summary>更多查找方式：筛选、日期、相似图片与外置盘</summary>

- **明确条件：** 文件名、编号和 `ext:pdf`、`size:>10mb` 等筛选可组合使用。排序与「查找方式」分别设置。
- **中文日期：** `八月图片`、`八月的图片` 按所有年份的八月修改时间筛选，日期依据显示在标签中。`八月拍摄的图片` 则要求有真实拍摄日期，缺失时不会用修改时间替代。
- **组合条件：** `7月微信图片或视频，不超过2MB`、`大于10MB的PDF，不要合同` 会组合类型、索引中的修改日期、大小和文字排除。微信按文件名或路径筛选，不代表接收时间；未识别条件会提示。[覆盖范围](docs/references/validation/2026-10-18-natural-combinations-build35.md)。
- **相似图片 · 实验功能：** 需要主动开启本地语义搜索、下载约 865 MB 模型并为文件夹建立索引，再按描述或参考图找相似图片。相关性因素材而异，未索引的内容无法搜索。
- **外置盘：** 保留离线目录，接回硬盘后打开文件；离线内容取决于连接时已建立的索引。
- **日常操作：** 启动应用、拖放、收藏、保存搜索、`128*1.2` 等计算和部分单位换算。

</details>

## 本机处理，边界说清楚

OCR、文档提取和可选语义计算都在 Mac 上完成，内容索引只处理你选择的目录。
无需账号，没有集成统计 SDK 或云端推理。本地数据库保存**未加密的提取文字**，
通过当前用户专属文件权限保护。详见[隐私说明](PRIVACY.md)。

下载模型会连接 Hugging Face 及其 CDN。检查更新会连接 GitHub，不发送文件名和搜索词。
打开网页结果或书签时会唤起浏览器。[更新说明](docs/UPDATES.md)介绍下载与安装行为。

文档提取有大小和页数上限，加密文档、未下载的云文件和部分格式不支持。
语义搜索为实验功能，复杂自然语言条件和客户端跳转有明确边界。
网络卷和 Intel Mac 不在当前支持范围。详见[上游 build 41 验收记录](docs/references/validation/2026-10-20-release-readiness-build41.md)。

<details>
<summary>响应速度与测量范围</summary>

文件名和编号直接查询索引，纯筛选跳过语义模型。输入、滚动和预览期间，后台内容处理让出资源；
缩略图按可见区域加载并复用缓存，后台提取共用并发预算。

在约 462 万条合成记录的隔离原生窗口中，隐藏后的 Physical footprint 从 263.7 降至 166.8 MiB，RSS 基本不变。实际占用受索引和系统内存压力影响。[性能报告](docs/PERFORMANCE.md)还记录了查询延迟、路径覆盖和磁盘读取。

</details>

## 一起把 Pinfind 打磨好

如果 Pinfind 帮你找回了东西，欢迎 Star 或分享一段实际体验，让更多人发现它。
也欢迎[提交可复现的问题、参与开发](CONTRIBUTING.md)，测试其他 macOS 版本或改进翻译。

<a id="build"></a>

<details>
<summary>从源码构建</summary>

需要 Apple 芯片 Mac、macOS 14+、Swift 5.10+ 的 Xcode/命令行工具、Git 和 CMake。macOS 上可选用 Ninja。
在 Pinfind 源码目录执行以下命令。首次构建会获取固定版本的 llama.cpp 源码，不会下载模型权重。

```sh
source scripts/swift-environment.sh
bash scripts/build-llama.sh
CI=true swift test --jobs 1
bash scripts/build-app.sh
open 'build/release/Pinfind.app'
```

[开发文档](docs/DEVELOPMENT.md)介绍打包和模块划分。
网站独立维护，不包含在这个源码仓库中。

</details>

[版本更新](CHANGELOG.md) · [路线图](docs/ROADMAP.md) · [安全问题](SECURITY.md)

## 开源致谢

感谢 [Oil Find](https://github.com/oil-oil/oil-find)、[DigUp](https://github.com/ARahim3/DigUp)、
[llama.cpp](https://github.com/ggml-org/llama.cpp) 及其贡献者提供的基础与工具。
Pinfind 基于 Livindesign 与贡献者开发的 [Fox Find](https://github.com/Livindesign/fox-find)，由本项目独立维护。[上游参考资料](docs/references/README.md) · [支持原作者](docs/references/SUPPORT.md)

[MIT 许可](LICENSE) · [致谢与项目来源](NOTICE.md) · [组件许可](THIRD-PARTY-NOTICES.md)
