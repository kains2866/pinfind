# Product artwork

`icon.png` is rendered from the original [Pinfind artwork](../../Resources/Pinfind.svg).
`hero.png` is a historical Fox Find illustration based on the 0.8.6 native interface,
created with MangceAI. It uses fictional sample filenames and a tilted, exploded
frosted-glass composition to present the interface. It is not a literal screenshot
or a performance benchmark. It retains the previous brand mark.

`screenshots/` contains native DEBUG renders of the compact search interface in English and Chinese.
All six entries, their sizes/dates and the virtual `/Projects` directory are fictional.
No user's index, files, image thumbnails or desktop were captured. Generate them with
`python3 scripts/demo-screenshots.py` after building the pinned runtime. The list, grid
and actions come from actual AppKit views; offscreen captures use the stable opaque
snapshot backing instead of sampling the desktop behind the glass.

Conversation renders use fictional local records as well. The two collection images
come from `WorkflowToolsTests.testSyntheticWorkflowWindowsInBothLanguages` with
`FOX_WORKFLOW_SNAPSHOTS` set to a temporary output directory. Use the `collection-<language>-dark.png`
files for the corresponding `collection-dark-<language>.png` examples.

For `settings-light-<language>.png` and `about-dark-<language>.png`, run the
[Debug settings snapshot](../DEVELOPMENT.md) with `--state settings`, `--language en`
or `--language zh` and a temporary `LOCALFIND_TEST_PROFILE`. Use `--settings-page general
--appearance light` or `--settings-page about --appearance dark`. Omit `--settings-glass`
for these offscreen captures. The shortcut and update preferences are examples.
