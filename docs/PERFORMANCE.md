# Performance / 性能实测

## Saved filename indexes · 2026-12-31

The manager can reuse the filename bytes in its own private snapshots on the
startup data volume. It maps complete pages privately, copies the partial tail
and keeps space for inserts. A case-only rename dirties the affected pages.
Public imports, small or shared files, other devices and failed mappings keep
independent storage. A save still publishes a new file by atomic rename. It
prepares the new pages before trying to swap them in. A busy reader or a newer
event keeps the existing buffer. No periodic reads or new timers are required.

Run the [saved catalog benchmark](../Tests/FoxFindCoreTests/PublicSearchBenchmarkTests.swift)
on the startup volume with macOS process resource counters available.

```sh
FOX_SNAPSHOT_BENCHMARK=1 bash scripts/benchmark-search.sh
```

The command builds one synthetic snapshot in a separate process and alternates
the copy and mapping paths in six pairs of fresh Release test processes. Both
paths use the current matcher. Each trial checks result counts and IDs for a
unique English name, Chinese text, full pinyin, initials and a miss. The
`FOX_SNAPSHOT` lines include raw timings and process counters. A separate
query follows a full save. The timer excludes query parsing and UI rendering.

With the same matcher on both paths, six pairs before the metadata change
measured 224.53 versus 111.56 MiB of process footprint. Query P95 was 2.93
versus 2.97 ms over 360 queries per path. Both recorded zero query reads and
writes. Mapping alone showed no speed advantage in this sample.

For the following comparison the control instead compiled the original
`b76db41` core and matcher with the same test driver. Eight pairs used the
same cached snapshot of 4.6 million synthetic filenames. Times and process
counters are medians except for the pooled P95 of 480 queries per version.

| Measurement | b76db41 | afa83dc |
| --- | ---: | ---: |
| Test process physical footprint after load and hash | 224.55 MiB | 111.42 MiB |
| RSS increase during load and hash | 218.98 MiB | 218.84 MiB |
| Load and hash | 303.05 ms | 303.58 ms |
| First query after hash construction | 4.03 ms | 3.02 ms |
| Query median | 4.03 ms | 2.72 ms |
| Query P95 | 5.25 ms | 3.82 ms |
| Process energy for 60 queries including result checks | 3.102 J | 2.055 J |
| Full snapshot save | 24.38 ms | 29.03 ms |
| Process energy for one save | 0.069 J | 0.070 J |
| First query after save | 4.07 ms | 3.01 ms |

All five query types improved at P95. English, Chinese, full pinyin, initials
and missing-name searches took 5.28, 5.81, 4.83, 5.29 and 4.46 ms in the
control and 4.17, 3.95, 3.30, 3.38 and 2.73 ms in the updated version.

Seven of eight processes per version recorded no reads during the queries.
The remaining control recorded 48 KiB and the updated process 144 KiB.
Neither version wrote to disk during queries. Across all eight pairs, reads
during load, search, save and the first post-save query totaled 1,032 KiB
in the control and 352 KiB in the updated version. The earlier eight pairs
with `2c328c8` recorded zero query reads and writes for both versions, with
P95 of 4.33 and 3.10 ms. The counters include unrelated process activity.

The median full save took 4.65 ms and about 0.001 J more in the final version.
No trial recorded a disk read on the first query after a save.
The [manager](../Sources/FoxFindCore/IndexManager.swift) still checks for
changes every 30 minutes and skips unchanged snapshots. Scan completion and
shutdown can also trigger saves.

In four pairs comparing `b76db41` and `2c328c8`, each process loaded a fresh copy written
with `F_NOCACHE`. Mean process reads during load and hash were 196.57 MiB in
both versions. Median load and hash time fell from 462.03 to 455.83 ms. Both
recorded zero query reads and writes after load. These counters cover the
test process, including potential unrelated I/O.

Clean file-backed pages can remain resident and be reclaimed by macOS. The
footprint reduction therefore differs from the change in resident memory.
Under memory pressure macOS may need to read reclaimed pages again. These
short runs do not measure prolonged memory pressure, full desktop app memory,
personal file coverage or battery life. The speed and energy comparison includes
the ARM64 matcher improvement and cannot be attributed to mapping alone.

Large private buffers used during scans and compaction now use anonymous memory
that can be unmapped on publication. In two separate runs starting from a copied
catalog, the allocator retained about 225 MiB of process footprint after a save.
With anonymous memory the same transition reduced it to about 112 MiB. Both
versions published the same data and returned the correct first result.

### Memory after a full scan

The [scanner](../Sources/FoxFindCore/ScanWorker.swift) writes each worker's
records into anonymous 1 MiB blocks. The builder fills the final name offset
array directly. Blocks are released with the scan output. The public array
view remains available to callers that request it explicitly.

Four pairs of fresh Release processes compared `8b194b8` with `e608de5`.
Both already used mapped snapshots and the same matcher.
The test generated 4.6 million names, alternated entries between two worker
buffers, built the index and hash, saved a private snapshot and checked the
first query. It excluded filesystem enumeration. Median footprint after the
save fell from 541.68 to 115.74 MiB. Generation and construction took 1,122
versus 936 ms and 6.68 versus 5.69 J. First search medians were both 2.88 ms.
These measurements include temporary allocator caches that fresh loads avoid.

Another four pairs started with an existing mapped catalog, kept it searchable
while building its replacement, then released the old store before saving.
The block version still retained 221.51 MiB. Large metadata columns and lookup
tables now use anonymous mappings too. The final four pairs measured 651.03
MiB after publication for `8b194b8` and 115.89 MiB for `2c328c8`. Construction
time fell from 1,182 to 1,008 ms and process energy from 6.86 to 5.86 J. The
first query after saving returned the expected entry in all trials. Its median
fell from 4.20 to 3.04 ms. The control recorded 64 KiB of reads in one trial
and the updated version recorded none. The memory figures exclude the peak
while both catalogs are live and depend on when readers release the old store.

### File coverage after scanning and reloading

`b76db41` and `2c328c8` scanned the same temporary tree with one and four workers. A
separate manifest listed 8,192 files, 16 directories and the root. Filenames
included decomposed accents, repeated names in different directories, emoji,
dotfiles, extensionless names and Chinese. The tree also contained 16 excluded
`.tmp` files and one file in an excluded directory. The name data totaled
1,383,366 bytes, enough to exercise both block boundaries and mapped reloads.

All eight checks (two builds, two worker counts, before and after reloading)
found every expected path exactly once, resolved every path and returned no
extra entries. `项目纪要`, `xiangmujiyao` and `xmjy` each returned the same
1,024 paths every time. In the [live event tests](../Tests/FoxFindCoreTests/M7LiveTests.swift),
the initial, creation, mixed-change and restart inventories contained 11,
1,011, 511 and 511 expected files. Each had zero missing, stale, excluded or
duplicate results.

### Queries with many matches

In a 300,000-name in-memory catalog, `2c328c8` was slightly slower on two
filters. Median times for `kind:image` went from 1.228 to 1.277 ms and
`ext:pdf` from 3.022 to 3.049 ms. The batch filter already enforces both
kind constraints and removes deleted rows. For a single positive kind or
extension, `afa83dc` skips the redundant predicate pass and still checks the
exact extension. [Regression tests](../Tests/FoxFindCoreTests/M6Tests.swift)
compare result order and scores with the compound query path.

Eight new pairs ran 3,840 queries per version. All counts matched. Each cell
shows the medians of the eight per-process P50 and P95 measurements, in ms.

| Query | Matches | b76db41 P50 / P95 | afa83dc P50 / P95 |
| --- | ---: | ---: | ---: |
| `Product` | 50,000 | 1.443 / 1.501 | 1.382 / 1.458 |
| `产品` | 50,000 | 1.424 / 1.487 | 1.352 / 1.402 |
| `chanpinguihua` | 50,000 | 2.096 / 2.175 | 1.962 / 2.017 |
| `cpgh` | 50,000 | 2.162 / 2.237 | 2.100 / 2.168 |
| `ext:pdf` | 50,000 | 3.015 / 3.154 | 1.415 / 1.479 |
| `kind:image` | 50,000 | 1.232 / 1.311 | 1.102 / 1.140 |
| `README-000003` | 1 | 0.261 / 0.278 | 0.184 / 0.194 |
| `not-a-real-file` | 0 | 0.244 / 0.255 | 0.146 / 0.152 |

These runs isolate matching and ranking. Individual timings vary with host
scheduling. The saved-catalog and panel trials above and below used filename
queries, which do not pass through the single-filter shortcut.

### Hidden native window

A separate Release comparison used a saved flat catalog with 4,621,055 entries
including the root, 100,937,209 bytes of synthetic filenames and 8,652 alternate
keys. Each of four fresh processes per version loaded the same file, built its
lookup table, selected 20 disposable targets in a snapshot panel and hid it.
The panel settled for one second before a five-second idle sample. All 80
selections per version matched the expected path and enabled Open. Neither
version recorded any disk reads or writes during those idle samples.

| Snapshot panel process | b76db41 | 2c328c8 |
| --- | ---: | ---: |
| Median hidden physical footprint | 263.70 MiB | 166.83 MiB |
| Median hidden RSS | 349.30 MiB | 348.16 MiB |
| Median first selection across four launches | 62.90 ms | 53.08 ms |
| Median of the 76 subsequent selections | 18.53 ms | 16.69 ms |
| P95 of the 76 subsequent selections | 20.40 ms | 19.89 ms |

The first selection includes window startup work. All four trials include
that first selection in the correctness checks. The panel uses the same
in-process selection timing boundaries as the native benchmark below. The
96.87 MiB footprint reduction is close to the 96.26 MiB filename payload.
RSS fell by only 1.14 MiB. The observed footprint range for the updated
panel was 166.77 to 166.91 MiB. A running app can also hold previews,
additional volumes, content indexes and other data outside this sample.

The [window lifecycle tests](../Tests/FoxFindUITests/SearchStabilityTests.swift)
hold a weak reference to the previous catalog after a rescan. They check that
replacing the catalog releases the old one, including references from cached
results and inactive list or grid cells. An incremental change keeps the
presentation. After replacement while hidden, reopening resolves the selected
path in the new index and restores the viewport.

## Recovery after FSEvents overflow · 2026-12-31

A separate root event stream reported 54 `MustScanSubDirs | UserDropped`
notifications in four adjacent one-second buckets during a filesystem test.
The previous desktop build completed three full scans in a 125-second observation
window covering this activity. A process sample showed directory enumeration
under `IndexManager.beginRescan()`. Each stream can drop events independently,
so the observer cannot tell us which notifications reached that app.

The [recovery tests](../Tests/FoxFindCoreTests/M7LiveTests.swift) inject 54 root
losses 55 ms apart into a small private catalog. This interval lets each scan
finish before the next signal. The original implementation started 54 scans.
The updated manager started one and matched an independent scan. It waits for
400 ms without another drop and caps the scheduled delay at four seconds from
the first report. A busy queue may delay execution further. Root changes and
wrapped event IDs still trigger immediate recovery. Loss during an active scan
requests one follow-up scan. A saved catalog marked incomplete keeps its offline
entries and requires a fresh scan on the next online start.

```sh
source scripts/swift-environment.sh
nice -n 15 env -u CI swift test --jobs 1 --filter 'M7LiveTests.testDroppedEventBurst|M7LiveTests.testContinuousLoss|M7LiveTests.testStopDuringDropped|M7LiveTests.testT73'
```

This measures scheduling and recovery correctness. CPU and energy savings on
a full desktop catalog still require an extended run of the updated app.

## Native file selection with 4.6 million synthetic entries · 2026-12-31

The [Release panel benchmark](../Tests/FoxFindUITests/ResultMergeBenchmarkTests.swift)
uses a flat in-memory catalog with 20 real fixture paths spaced 230,000 rows apart.
The other rows are synthetic report names, approximately 10% Chinese. No personal
index is loaded. Use a new disposable directory on a Spotlight-indexed volume.

```sh
fixtures=$(mktemp -d "$PWD/../assets/fox-panel.XXXXXX")
for n in {1..20}; do printf 'Local search acceptance sample.\n' > "$fixtures/$(printf 'Foxfixture3829lab%03d.txt' "$n")"; done
FOX_PANEL_FIXTURES="$fixtures" bash scripts/benchmark-search.sh
```

On one Apple silicon Mac, all 20 queries selected the expected file. The catalog
arrays and lookup table reserved 281,283,851 bytes. That figure excludes AppKit,
temporary allocations and the rest of the process. The timer starts before setting
the full query and calling the panel's change handler. It includes a 5 ms polling
loop, path and count checks, layout, display, layer flush and checking that Open
is enabled. Results are cleared for 100 ms between queries. The first selection
took 60.90 ms. Across all 20, the median was 20.93 ms and P95 was 26.12 ms.

In a separate run on macOS 27.0.1, `mdfind` returned exactly the 20 fixture paths
before the system Spotlight window was opened with Command-Space. An external
Accessibility client set each full basename without its extension, clearing the
field for 100 ms between queries. It looked for the exact filename including
`.txt` in a result cell, ignoring inline completion. It then checked selection,
an enabled field and the `AXConfirm` action. All 20 matched. Median and P95 were
932.66 and 950.94 ms to the matching cell, 933.76 and 951.17 ms to the selection
check. The first selection took 551.99 ms. Neither test opened the file.

The panel benchmark does not automate Spotlight. System search includes its own
catalog, ranking, polling over process boundaries and any input delays. The Fox
Find measurement runs inside an isolated snapshot panel. These different workloads
cannot establish a speed ratio or the time from a physical keypress to a displayed
frame. Neither measures recall on a real disk.

## Live filename results and filesystem bursts · 2026-12-31

Run these Debug workloads separately on an idle Mac. They use disposable directories
and private test indexes. The manifest and rename tests use real macOS file events.
The AppKit panels use snapshot preferences. They send no system keyboard events
and open no search result.

```sh
source scripts/swift-environment.sh
bash scripts/build-llama.sh
nice -n 15 env FOX_INDEX_WORKLOAD=1 swift test --jobs 1 --filter 'M7LiveTests.testLiveManifest|M7LiveTests.testSiblingTreeWorkload'
nice -n 15 env FOX_LIVE_SEARCH=1 swift test --jobs 1 --filter InteractionStressTests.testFirstActionable
nice -n 15 env FOX_LIVE_SEARCH=1 swift test --jobs 1 --filter ContentIntegrationTests.testFilenameSearchInterrupts
```

The [manifest test](../Tests/FoxFindCoreTests/M7LiveTests.swift) checks individual file
paths against a list assembled independently of the scanner. The initial 11 files
include hidden names, two identical basenames, Chinese text, decomposed Unicode,
dependencies, an app bundle and an extensionless file. It also creates two excluded
files. After adding 1,000 files, the test deletes 250, moves 250, renames 250 and
moves 250 into the excluded directory. After shutdown, one file returns from the
excluded directory and another is deleted. All four stages matched (11, 1,011,
511 and 511 files) with zero stale, excluded, missing or duplicate paths.

The separate sibling-directory test submits 1,000 subtree events together, each
with one child. An initial before/after sample on Apple M5 measured 396/235 ms
to apply the batch. Allocator bytes in use above the pre-apply baseline, sampled
at the first merge and every 50 chunks, fell from 16,706,096 to 1,010,528.
The index arrays and hash occupied 76,237 bytes and the saved index used 55,299
bytes in both runs. Sampling misses transient peaks. These figures describe the
fixture and cannot estimate whole-app resident memory or battery life.

The [native panel workload](../Tests/FoxFindUITests/InteractionStressTests.swift)
indexes 3,001 files. It sets the field, invokes its normal change handler, waits
for exactly one selected online match with the expected path, then lays out,
draws and flushes the layer transaction. It checks that Open is enabled. The
5 ms run-loop polling interval adds measurement noise. Each group of 40 queries
uses a different numeric suffix per sample. The first query after the initial
scan took 32.46 ms. The scan took 287 ms in this run.

| Query or change | Samples | Median (ms) | P95 (ms) | Max (ms) |
| --- | ---: | ---: | ---: | ---: |
| `report` + suffix | 40 | 7.13 | 7.87 | 11.27 |
| `项目纪要` + suffix | 40 | 8.06 | 12.61 | 13.22 |
| `xiangmujiyao` + suffix | 40 | 12.75 | 13.72 | 14.64 |
| `xmjy` + suffix | 40 | 12.53 | 14.40 | 14.80 |
| Rename to updated index | 20 | 13.66 | 19.48 | 19.97 |
| Rename to updated selection, previous throttle | 20 | 1,002.88 | 1,008.76 | 1,011.21 |
| Rename to updated selection, active query | 20 | 351.36 | 357.94 | 363.96 |

Each rename starts after the preceding result becomes actionable. The active
startup-disk query uses a 350 ms minimum notification interval. A hidden panel
or an empty query keeps the one-second interval. A new query runs immediately.
The table excludes physical keystrokes, final display presentation, a full-disk
catalog, active document extraction and the Spotlight window. The scoped `MDQuery`
benchmark below has a different endpoint and cannot establish an interactive speed ratio.

The panel workload also hides the window, saves the private catalog and measures
CPU time and physical footprint in the test process. `FOX_LIVE_IDLE_SECONDS`
sets the hidden interval from 1 to 259,200 seconds (default 3). The test samples
at most 30 seconds apart, then renames a file while hidden and checks the selection
after reopening. Use `FOX_LIVE_IDLE_SECONDS=60` for a short check. Longer runs
need an awake Mac. The CPU percentage uses one core as 100%. Footprint includes
AppKit and XCTest. A sample can miss a transient peak.

In a 60-second run, the process averaged 0.19% CPU and its footprint went from
86.61 to 85.64 MiB. The saved index occupied 334,176 bytes. The rename-to-action
P95 was 357.72 ms. A minute of inactivity cannot establish daily power use or
long-term stability.

The [extraction test](../Tests/FoxFindContentTests/ContentIntegrationTests.swift)
starts a filename query on the first content publication. In one run, 1 of 120
text files had been indexed at input. The correct file was actionable after
46.14 ms. Typing gives the foreground search priority. Afterward the test checked
that all 120 bodies were searchable through a term absent from their filenames.
This is one interruption and recovery sample, with no OCR or model inference.

### Release matcher and scoped Spotlight recheck

The [Release tests](../Tests/FoxFindCoreTests/PublicSearchBenchmarkTests.swift)
used the `FOX_SPOTLIGHT_FIXTURES` command below. The in-memory catalog had
300,000 synthetic names and allocated 16,425,027 bytes for the index. Each of
eight queries returned its expected count on all 60 timed runs. P95 was 2.08 ms
for `Product`, 1.96 ms for `产品`, 2.85 ms for `chanpinguihua` and 3.05 ms for
`cpgh`. Each matched 50,000 files. The largest P95 was 3.96 ms for `ext:pdf`.

The separate scoped test waited for Spotlight to index all 3,000 files. It
alternated the order of the APIs and discarded the first timing per query. Each
cell below shows the median and P95 for the remaining 30 calls in milliseconds.
The test checks counts. It does not compare ranking or the time to first paint.

| Filename query | Matches in each engine | Fox Find | Spotlight synchronous `MDQuery` |
| --- | ---: | ---: | ---: |
| `预算-1428` | 1 | 0.051 / 0.105 | 195.681 / 207.400 |
| `invoice-2719` | 1 | 0.057 / 0.093 | 199.800 / 212.186 |
| `预算` | 1,500 | 0.177 / 0.229 | 196.769 / 223.041 |
| `invoice` | 1,500 | 0.165 / 0.213 | 204.522 / 222.356 |
| `missing739` | 0 | 0.050 / 0.093 | 199.601 / 227.710 |

## Compact search window · 2026-12-31

Three alternating Debug runs compared `39ce193` with the compact layout on the
same Apple M5 running macOS 27.0.1. Both builds ran the unmodified interaction
and scroll fixtures. Each cell gives the median of three run-level P95 values.
The screen was asleep during the older measurements farther down this page, so
this comparison uses a fresh build of the previous revision.

| Operation | Previous (ms) | Compact (ms) |
| --- | ---: | ---: |
| Search until the expected count, 12 photos | 13.41 | 6.30 |
| Switch list and grid | 18.78 | 17.78 |
| Scroll list, 299,999 matches | 6.63 | 6.13 |
| Scroll grid, 299,999 matches | 8.90 | 9.54 |
| Scroll apps list, 1,500 matches | 6.63 | 6.67 |
| Scroll apps grid, 1,500 matches | 9.01 | 9.72 |

The compact grid took about 0.6–0.7 ms longer per step at P95 in these runs.
Neither build recorded a loop interval above 25 ms during the four 180-step
workloads in each run. Scroll timing covers layout, drawing and layer submission.
Physical input, display presentation and full-disk search are outside this test.
The search fixture checks readiness in 5 ms run-loop increments and the previous
build ranged from 5.67 to 13.45 ms. Small differences are sensitive to scheduling.

Each interaction run exercised Quick Look, 40 view switches, queries and clears.
Peak footprint growth after warm-up stayed below 1 MiB. The longest compact view
switch took 42.21 ms. Quick Look's window appeared after 223–238 ms on the compact
build. In a separate run, 12 synthetic 4032 × 3024 JPEGs produced the first grid
thumbnail in 13.37 ms and all 12 in 34.40 ms. Cached refresh took 0.26 ms.

```sh
source scripts/swift-environment.sh
nice -n 15 env FOX_INTERACTION_STRESS=1 FOX_SCROLL_WORKLOAD=1 \
  swift test --jobs 1 --filter 'InteractionStressTests|ScrollWorkloadTests'
```

## Multi-disk search and Liquid Glass · 2026-12-31

Run these workloads separately on an idle Mac. The first command uses a temporary
SwiftPM package for Release measurements. The optional Spotlight run needs an
absolute path to an existing folder on an indexed volume. It creates and removes a
unique fixture subdirectory there. The interaction tests use Debug builds.

```sh
source scripts/swift-environment.sh
FOX_MERGE_BENCHMARK=1 bash scripts/benchmark-search.sh
# Optional comparison, after setting FOX_SPOTLIGHT_FIXTURES to the fixture parent
FOX_SPOTLIGHT_FIXTURES="${FOX_SPOTLIGHT_FIXTURES:?Set a fixture parent first}" bash scripts/benchmark-search.sh
nice -n 15 env FOX_INTERACTION_STRESS=1 FOX_UI_SMOKE=1 FOX_SCROLL_WORKLOAD=1 \
  FOX_THUMBNAIL_WORKLOAD=1 FOXFIND_GUIDE_PERF=1 FOX_CONTENT_PERF=1 FOXFIND_PERF=1 \
  swift test --jobs 1 --filter 'InteractionStressTests|ResponsivenessSmokeTests|ScrollWorkloadTests|testVisibleImageThumbnailLatency|testGuideScrollRenderingBudget|ContentPerformanceTests|testCombinedEntryPerformanceBudget|testRepeatableRenderingBenchmark'
```

### Search and result merging

Apple M5, macOS 27.0.1. The comparison uses the same 300,000 generated names
and query mix as the earlier fork run below. The baseline uses the implementation
at `1018b0f`. The final run includes `58060ed`. Each query ran once to warm up and
60 times for timing, with the index resident and result caching disabled.
All counts matched. Index arrays occupied 16,425,027 bytes in both builds.

| Query | Hits | Baseline median / P95 (ms) | Final median / P95 (ms) |
| --- | ---: | ---: | ---: |
| `Product` | 50,000 | 1.416 / 1.504 | 1.431 / 1.459 |
| `产品` | 50,000 | 1.391 / 1.439 | 1.397 / 1.423 |
| `chanpinguihua` | 50,000 | 7.773 / 8.051 | 2.059 / 2.101 |
| `cpgh` | 50,000 | 7.897 / 8.187 | 2.148 / 2.200 |
| `ext:pdf` | 50,000 | 2.877 / 3.003 | 3.126 / 3.207 |
| `kind:image` | 50,000 | 1.159 / 1.209 | 1.253 / 1.271 |
| `README-000003` | 1 | 0.259 / 0.282 | 0.271 / 0.274 |
| `not-a-real-file` | 0 | 0.243 / 0.252 | 0.255 / 0.257 |

The largest gains are in full spelling and initials. The two filter medians
increased about 8–9% relative to this baseline. Another run alongside the scoped
comparison measured 1.552 ms for `产品`, 2.338 ms for full spelling and 2.411 ms
for initials. Host scheduling varies between runs. These tests exclude scanning,
disk loading, provider wait time and UI presentation.

Three synthetic catalogs each returned 100,000 names. Each sample reuses the
three cached results, orders the first 5,000 globally and retains access to all
300,000. The content stage then adds nine prepared matches, six overlapping and
three new. Both stages have one warm-up and 20 measured runs. Heap delta is the
change in allocator bytes in use across the call with its result still alive.
Transient peaks and total process memory are outside this measurement.

| Stage | Baseline median / P95 (ms) | Final median / P95 (ms) | Median heap delta before → after (bytes) |
| --- | ---: | ---: | ---: |
| Catalog merge | 2.114 / 2.286 | 0.272 / 0.276 | 9,601,200 → 49,568 |
| Content append | 13.785 / 14.280 | 0.081 / 0.084 | 25,168,160 → 2,432 |

For one disk with 100,000 names, batches of 1, 2, 3, 8, 9 and 64 content hits
each added one new row. Final medians were 0.024, 0.037, 0.038, 0.039, 0.039
and 0.055 ms. Before the last adjustment the eight-hit case took 0.202 ms.
Long buffers now use one pass outside store locks, with cancellation checks
every 4,096 IDs. A bucket match still requires exact ID equality.

### Native interaction and background work

On Apple M5 with macOS 27.0.1, 40 search, view-switch and clear cycles over 12
generated JPEGs took **6.84 ms P95** from the search call until the requested
result count was available. Switching list and grid took **9.97 ms P95**, with
a 24.45 ms maximum. Peak footprint after warm-up rose by 0.36 MiB across the last
20 cycles. Opening the preview window took 28.14 ms. The content of that window
can finish loading later. The images were 4032 × 3024 pixels. Grid thumbnails
arrived in 10.82 ms for the first and 34.15 ms for all 12, with a 0.44 ms cached
refresh. The interaction fixture uses deterministic window backgrounds.

The separate scroll test uses the native window surface. It moves each viewport
180 times, counting main-thread layout, drawing and layer submission. The display
was asleep during this run. These measurements exclude final display presentation
and physical input latency.

| View | Rows | Work P95 (ms) | Maximum (ms) | Loop intervals over 25 ms |
| --- | ---: | ---: | ---: | ---: |
| List | 299,999 | 4.70 | 7.70 | 0 |
| Grid | 299,999 | 6.12 | 8.06 | 0 |
| Apps list | 1,500 | 4.66 | 8.01 | 0 |
| Apps grid | 1,500 | 6.78 | 12.91 | 0 |

The background scan checked 100,000 synthetic entries outside the configured
content folders in 21.81 ms. During a separate 300,000-entry traversal, 100 write
lock requests waited 0.039 ms at P95 and 0.082 ms at most. This measures candidate
selection and contention, excluding text extraction and OCR.

Metadata timings were more variable. In one Debug run with 400 generated JPEGs,
concurrent inspection took 73.7–102.2 ms versus 63.5–71.1 ms serially. A subsequent
run after file identity checks took 25.8–29.2 ms concurrently and 50.7–51.3 ms
serially. All 400 matches were recovered in each run. The four-worker limit bounds
outstanding I/O. A speedup for every folder is not established.

### Directory-scoped Spotlight comparison

Both APIs found the expected count on all 31 calls per term, alternating order.
These numbers include `MDQuery` service overhead. The fixture and measurement
method match the earlier comparison below. No user files were indexed for this test.

| Query | Hits | Fox first / median / P95 (ms) | Spotlight first / median / P95 (ms) |
| --- | ---: | ---: | ---: |
| `预算-1428` | 1 | 0.266 / 0.071 / 0.112 | 202.178 / 189.236 / 194.417 |
| `invoice-2719` | 1 | 0.068 / 0.069 / 0.108 | 191.205 / 194.258 / 206.424 |
| `预算` | 1,500 | 0.174 / 0.156 / 0.195 | 181.923 / 187.831 / 194.497 |
| `invoice` | 1,500 | 0.191 / 0.153 / 0.198 | 197.395 / 188.734 / 194.355 |
| `missing739` | 0 | 0.062 / 0.061 / 0.094 | 181.684 / 185.765 / 188.404 |

这些数字仅适用于同一合成目录、索引已就绪的同步调用。聚焦窗口可增量呈现结果，
不能据此推断整盘检索或用户从键入到看到首条结果的时间差。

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
