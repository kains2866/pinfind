# Performance / 性能实测

## Local file search fork · 2026-12-31

`bash scripts/benchmark-search.sh` builds only the C and Swift search core and the benchmark
in Release mode. The full UI test suite uses Debug snapshot fixtures. On Apple M5, macOS
27.0.1, 300,000 synthetic names were already in memory. Each parsed query ran 60 times
after one warm-up, without a result cache. Allocation for filename and alternate-key arrays
fell from 18,250,027 to 16,425,027 bytes for this fixture. This excludes the mutable hash
table, other application allocations and files on disk. It does not measure resident memory.

| Query | Matches | Median (ms) | P95 (ms) |
| --- | ---: | ---: | ---: |
| `Product` | 50,000 | 1.67 | 1.99 |
| `产品` | 50,000 | 1.59 | 1.69 |
| `chanpinguihua` | 50,000 | 8.09 | 8.67 |
| `cpgh` | 50,000 | 8.19 | 8.63 |
| `ext:pdf` | 50,000 | 3.37 | 4.28 |
| `kind:image` | 50,000 | 1.34 | 1.49 |
| `README-000003` | 1 | 0.29 | 0.39 |
| `not-a-real-file` | 0 | 0.27 | 0.38 |

The candidate scan and final scoring both read the saved full spelling and initials.
Every sample checks its expected result count. The median averages the two middle samples.

Set `FOX_SPOTLIGHT_FIXTURES` to an absolute path on an indexed volume to opt into a
second benchmark. It creates 3,000 disposable files in a unique subdirectory, waits for
both indexes, checks the expected hit counts on every run and removes the fixture on exit.
Each engine gets one first query followed by 30 alternating runs per term. Fox Find parses
the term and searches its in-process index. Spotlight uses a new synchronous, directory-scoped
`MDQuery` for a case- and accent-insensitive filename substring, including service overhead.

| Query | Hits | Fox first / median / P95 (ms) | Spotlight first / median / P95 (ms) |
| --- | ---: | ---: | ---: |
| `预算-1428` | 1 | 0.238 / 0.060 / 0.107 | 187.435 / 183.913 / 188.599 |
| `invoice-2719` | 1 | 0.076 / 0.053 / 0.092 | 192.261 / 189.745 / 200.113 |
| `预算` | 1,500 | 0.180 / 0.165 / 0.219 | 182.208 / 182.325 / 193.610 |
| `invoice` | 1,500 | 0.174 / 0.165 / 0.224 | 186.292 / 188.654 / 202.654 |
| `missing739` | 0 | 0.061 / 0.045 / 0.087 | 182.943 / 181.227 / 188.229 |

两组测试均为合成数据。3000 个文件的对照测量同步查询接口，含 Spotlight 服务调用成本。
未测系统聚焦窗口的增量结果、键入至首屏显示、用户整盘索引、冷启动或正文查询。

## Historical upstream measurements

Fox Find 0.8.6 build 26 · 2026-10-17 · Apple M1 Pro, 16 GB · macOS 27.0.1 · Swift 6.2.3 · Debug.

固定合成数据，不扫描用户目录。下列数字表示指定测试的处理耗时，并不代表所有文件、所有设备或每次查询的速度。
These fixed synthetic workloads do not scan user folders. Results describe this device and these workloads, not every file, device or query.

## Filename search / 文件名搜索

300,000 filenames split evenly across six document/image categories. The index is already in memory; pinyin initialization and one warm-up query are excluded. Each query runs 60 times without a result cache. Timing covers the complete search call on a serial background queue, including dispatch overhead. Query results are materialized, not just counted.

| Query | Matches | Median | P95 |
| --- | ---: | ---: | ---: |
| `Product` | 50,000 | 28.35 ms | 30.39 ms |
| `产品` | 50,000 | 29.21 ms | 33.27 ms |
| `ext:pdf` | 50,000 | 125.56 ms | 133.80 ms |
| `kind:image` | 50,000 | 26.57 ms | 28.21 ms |
| `README-000003` | 1 | 8.20 ms | 8.26 ms |
| `not-a-real-file` | 0 | 8.08 ms | 8.36 ms |

Includes only indexed filename search. Initial disk scanning, index loading, UI debounce/presentation, OCR extraction and semantic inference are outside this measurement. 文件名查询中，返回大量结果的筛选耗时明显更长，不能用单文件查询代表全部场景。

## Scrolling / 滚动

300,000 index entries including one root and 1,500 synthetic apps. Four scenarios each perform 180 scroll steps in a native window. Timed work includes updating the viewport, layout/drawing and layer-transaction submission. It does not measure final compositor/GPU presentation, display FPS, physical input latency, or loading real app bundles.

| Scenario | Result count | Main-thread work P95 | Maximum | Main-loop intervals >25 ms |
| --- | ---: | ---: | ---: | ---: |
| List | 299,999 | 3.38 ms | 15.15 ms | 0 |
| Grid | 299,999 | 9.79 ms | 12.37 ms | 0 |
| Apps list | 1,500 | 5.61 ms | 9.25 ms | 0 |
| Apps grid | 1,500 | 9.30 ms | 12.12 ms | 0 |

## Thumbnails / 缩略图

12 generated gradient JPEGs at 4032 × 3024 pixels, newly created on each run. Timer starts when scrolling settles and ends when the actual image replaces the icon in the grid. First image: **23.21 ms**; all 12: **44.34 ms**. Another scroll cycle reuses those same image objects in **0.54 ms**, without decoding them again.

| Same fixture script | All 12 thumbnails |
| --- | ---: |
| Historical record before the build 25 preview-pipeline change | 190.30 ms |
| Current build 26 run | 44.34 ms |

This is approximately **77% less time**. The baseline is a retained historical measurement from the same script, **not a fresh A/B run in this session**. See the [build 25 record](validation/2026-10-17-grid-menu-build25.md). JPEG gradients compress differently from real photographs; these values do not predict RAW, network, cloud-only or third-party document-provider latency.

对比采用相同生成脚本的历史基线与本次测量，未重新运行旧版本。缓存复用和首次解码是两种操作；0.54 ms 不代表冷启动加载速度。

## Reproduce / 复测

```sh
bash scripts/build-llama.sh
CI=true FOX_SEARCH_BENCHMARK=1 swift test --filter PublicSearchBenchmarkTests
CI=true FOX_THUMBNAIL_WORKLOAD=1 FOX_SCROLL_WORKLOAD=1 swift test --filter 'GridIconTests|ScrollWorkloadTests'
```

These opt-in checks create synthetic fixtures and local test windows; they do not post keyboard or pointer events into other apps. The source tree and compile configuration, OS, concurrent work and hardware affect the numbers. No competing-product speed claim or measured human time-saving claim is made.

[Machine-readable measurements](benchmarks/build26.json) · [Benchmark code](../Tests/FoxFindCoreTests/PublicSearchBenchmarkTests.swift) · [Scroll workload](../Tests/FoxFindUITests/ScrollWorkloadTests.swift) · [Thumbnail workload](../Tests/FoxFindUITests/GridIconTests.swift).
