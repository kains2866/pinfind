# Get started

## First launch

Quit this fork's older Fox Find app. Open the [Pinfind DMG](https://github.com/kains2866/fox-find/releases), drag **Pinfind.app** to Applications and open it from there. Your indexes and shortcuts carry over.

Pinfind uses an Apple Development signature and has not been notarized by Apple. If macOS cannot verify the developer, confirm that you trust the download, go to **System Settings → Privacy & Security** and click **Open Anyway** for Pinfind. Confirm when prompted. This option is usually available for about an hour after the launch attempt. macOS remembers the exception for this app. [Apple’s instructions](https://support.apple.com/en-us/102445)

For subsequent releases, [check for updates](UPDATES.md) in **Settings → About**.

## Guided tour

Pinfind includes a native getting-started guide, replayable from the menu bar or Settings. See [guide details](ONBOARDING.md).

## Find a filename or open an app

Open Pinfind, press **⌘⇧L**, and type a name. Use **Return** to open,
**⌘Return** to show in Finder, and **⌘Y** to preview. Switch to **Apps** to narrow
to applications. Your global shortcut can be changed in Settings.

Open **Settings** at the bottom right or press **⌘,**. Choose **Light**, **Dark** or
**System**. New profiles use Light with 60% Liquid Glass intensity. Slide to 0% for
a solid background. Reduce Transparency and Increase Contrast take precedence.
On a narrow window, the arrow beside the categories opens the full list.

Select an icon in the toolbar at the top of Settings. **General** includes language and the global shortcut. **Index** shows coverage and permissions. **Scope** controls included locations and exclusions. **Drives** manages external drives and offline catalogs. **About** lets you check for a stable release, turn off automatic checks and open the [release page](https://github.com/kains2866/fox-find/releases). See [how updates work](UPDATES.md).

To open Pinfind with **⌘ Space** as well, turn on **Replace Spotlight on ⌘ Space**
below **Global Shortcut** in **Settings → General**. Allow Pinfind in **System
Settings → Privacy & Security → Accessibility**, then return to Pinfind. If the
shortcut is paused, click **Retry**. If your global shortcut already uses ⌘ Space,
choose a different one first.

This option is off by default. Turning it off or quitting Pinfind restores the
usual behavior of ⌘ Space, even if Pinfind quits unexpectedly. Pinfind leaves
Spotlight settings and indexing unchanged.

![General settings with an example Option-Space shortcut](assets/screenshots/settings-light-en.png)

The **Find** menu controls matching: Automatic combines available sources;
Filenames searches names; Contents searches indexed extracted content.
It does **not** sort. Use **Sort** for name, date, size or relevance.
Clearing the query clears its results.

New profiles include dependency directories, package contents, your Library and system folders
in the filename index. macOS permissions and exclusions still apply. Turn off categories under
**Index Scope** to save memory. Files without extensions and unknown file types can match by name.
For `项目纪要.md`, try `xiangmujiyao` or `xmjy`.

## Search inside a document or image

1. Open Settings → Content and add one folder you recognize.
2. Allow that folder when macOS prompts. Wait for its indexed-file count to rise.
3. Search a distinctive word visible in a supported PDF, text document or image.
4. Right-click a result or press **⌘K** for available file operations.

Files outside the selected content folders will not produce content matches.
Search `合同` to match a word split by a single line break between Chinese characters.
**⌘⇧Y** opens the matched PDF page or extracted text. Large text previews start at the
matching passage. Clear **Related Passages Only** to read the full extracted text.

Extraction is limited to 64 MiB per file and 2 million characters. Plain text readers
inspect up to 8 MiB. PDFs allow 5,000 physical pages, including up to 20 pages of OCR.
Scanned pages can be located even when PDFKit has no selectable text to highlight.
Pages, Numbers, Keynote, XLS and PPT depend on the installed macOS importers and a local,
single-file document. Undownloaded cloud files are skipped during extraction and automatic preview.
Folder access alone does not add a folder to the content index.

## Find a file on a disconnected drive

Let the drive finish indexing while connected. Keep **Search saved catalogs after disconnecting drives**
enabled. Offline results show the drive name. You can search filenames and previously indexed text in
your content folders. Changing filters offline only hides or reveals saved entries. Reconnect to open
originals, pick up file changes or include folders that were excluded during the last scan.
Removing a content folder or clearing the content cache rebuilds the text index. In that case,
reconnect any offline drives to extract their text again. Changing offline filename filters keeps the cache.

## Description and similar-image search (experimental)

1. Add a content folder containing suitable photos or documents.
2. Enable **Local semantic search · Experimental** in Settings → Content.
3. Select **Download Local Models** (~865 MB); wait for model verification and
   some semantic segments to be indexed. An empty index cannot return matches.
4. In Automatic or Contents, describe something that is actually in that folder.
   A similar candidate is labeled as possibly related; verify it in preview.
5. For an image stored on this Mac, right-click → **Find Images Like This**. Or
   use the search toolbar's More menu to choose a reference image from disk.
6. Edit/clear the query or use the reference-image exit control to leave similarity search.

“Available locally” means a readable file on this Mac or a connected drive. It
does not mean pasting an image URL from the internet. Results depend on folder
coverage, indexing progress and model relevance; there is no guaranteed answer.

## Find an AI conversation

1. In Settings → **Chats**, enable local conversation search and select Codex, Claude Code or WorkBuddy.
2. Select **AI Conversations** in the main window and enter words from the title or messages. Multiple words must all appear. On a narrow window, open the arrow beside the categories to find it.
3. Press **Return** to open a supported desktop conversation. For CLI-only records, use **⌘K → Copy resume command** and run it yourself in Terminal.
4. **⌘Y** displays a local text preview; Space previews a selected result too. In that window, **Open original** switches to the source app and **Copy content** copies Markdown with source information. CLI-only records offer **Copy resume command**. **Esc** or **⌘W** closes the preview.
5. Clear the input to clear results, or enter `*` to list recent conversations.

This feature is off by default and requires no model download. It searches local records,
not every ChatGPT/Claude web history. Conversations have their own category, separate
from file type, folder and date filters. Supported routes open the conversation; precise
message navigation depends on the source app. The local text viewer selects the first keyword.
Long previews/copies have an explicit truncation notice. Disabling a source revokes cached
content access; clearing local copies removes only Pinfind's derived cache.

## Relevant PDF pages

Only results that report a page number have a page to jump to. Select one and use
**⌘⇧Y** or its matching-page action. The page is the physical PDF page, which can
differ from a printed page label. The file fingerprint is checked before opening;
search again if the PDF has changed. Other results may offer extracted text instead.

## Gather materials across searches

The collection is a temporary working list for a project. For example, find a brief,
then a reference image, then a relevant conversation excerpt without losing earlier picks.

1. Select a file and press **⌘⇧C**, or choose **Add to collection** in its action menu.
2. Continue searching. Press **⌘⇧B** to review collected files and excerpts.
3. Add a title and handoff note, remove unwanted entries, then copy the list
   (**⌘Return**) or save it (**⌘S**).
4. Attach the original files separately when another app or AI needs their full contents.

The export contains paths and selected excerpts, not full file bodies or bundled attachments.
Removing an entry leaves its original file untouched. This is separate from Favorites.
For an image, **Compare original candidates** lists candidates and available size/dimension
evidence; it does not establish authorship or overwrite a file.

## No results?

Check the selected type, location, date and matching mode. Remove a filter chip or
clear filters. For content, confirm that the folder was added, access is allowed,
indexing is not paused and the file is downloaded/readable. For capture-date photo
queries, check EXIF/capture metadata; modification time is a different condition.
For semantic search, confirm the model and segment count. Try a filename to
separate a filename-index problem from a content-index problem.

## Remove Pinfind

Quit Pinfind and move **Pinfind.app** from Applications to Trash. Search data is
kept unless you separately remove `~/Library/Application Support/io.github.kains2866.fox-find/`.
That directory belongs to this fork, not Oil Find. Removing it deletes Pinfind
indexes and catalogs, not your original documents. No upstream uninstall script
is included in this repository.
