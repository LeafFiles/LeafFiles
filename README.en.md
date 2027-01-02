# LeafFiles

**Make file management on Mac easier** with a native macOS app for tabs, Android MTP access, archive previews and storage cleanup.

**English** | [简体中文](README.md)

[Product website](https://leaffiles.github.io/LeafFiles/en/) · [Latest release](https://github.com/LeafFiles/LeafFiles/releases/latest)

[![License: LeafFiles 1.0](https://img.shields.io/badge/License-LeafFiles%201.0-blue.svg)](LICENSE)
[![Platform](https://img.shields.io/badge/macOS-13.0%2B-black.svg)](#installation)
[![Swift](https://img.shields.io/badge/Swift-5-orange.svg)](#tech-stack)
[![Native tests](https://img.shields.io/badge/tests-native%20suite-blue.svg)](#testing)
[![Release](https://img.shields.io/github/v/release/LeafFiles/LeafFiles)](../../releases/latest)

LeafFiles brings everyday file browsing and organization into one window. Switch between folders in tabs, find files with the path bar and categories, review storage usage, organize app attachments and manage Android files. Supports Simplified Chinese, English and macOS dark mode.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/release-3.0-files-dark.png">
  <img src="docs/screenshots/release-3.0-home.png" alt="LeafFiles 3.0 main window. The light example shows Home. The dark example shows file cards and the inspector.">
</picture>

## License

Individuals and organizations may install the unmodified official app for free at work, including to manage files for paying clients. Anyone may inspect the source. Noncommercial use, modification, builds and free redistribution are permitted with the license and notices. Commercial use of the newly licensed source in products, paid services offering the software’s functionality, and resale require prior written permission from the relevant rights holder. Third-party components retain their own licenses. The full agreement is in Chinese.

[Full license](LICENSE) · [Commercial licensing inquiries](https://github.com/LeafFiles/LeafFiles/issues/new) · [MIT license for v2.8.1 and previously released versions](https://github.com/LeafFiles/LeafFiles/blob/v2.8.1/LICENSE)

---

## Table of Contents

- [Why](#why)
- [Features](#features)
- [Installation](#installation)
- [Build from Source](#option-2-build-from-source)
- [Testing](#testing)
- [Project Layout](#project-layout)
- [Tech Stack](#tech-stack)
- [FAQ](#faq)
- [Known Limitations](#known-limitations)

## Why

LeafFiles brings these everyday tasks together:

- Keep several tabs open in one window, each parked in a different folder
- Browse by "images / videos / documents / archives" instead of remembering which folder a file lives in
- See how much space a folder actually takes
- Find out where apps like WeChat or RedNote store their files
- Manage files on an Android tablet from your Mac

LeafFiles brings these tasks together in a native macOS interface, with file scanning and organization performed locally. It runs **without the App Sandbox** and can browse directories allowed by macOS permissions, including readable app data folders.

## Project status and maintenance

LeafFiles focuses on browsing, organizing and managing files. Maintenance priorities include interface improvements, performance and bug fixes. [Report an issue](https://github.com/LeafFiles/LeafFiles/issues)

## Unreleased changes on main

- Press Return or F2 to rename a selected file in place. Only the filename stem is selected. If you select the entire name and type a new one without an extension, LeafFiles preserves the original extension.
- When dragging to move an item to a folder that already contains its name, choose Keep Both, Stop, or Replace. Replace moves the existing item to the Trash.

Thanks to [@YGAS](https://github.com/YGAS) for reporting the lost extension and suggesting both improvements in [#23](https://github.com/LeafFiles/LeafFiles/issues/23).

## What’s new in v3.0.8

**Dragging between folder panes moves items on the same volume and copies them across volumes.** Hold Option (⌥) as you drop to keep the originals. Successful drops no longer show a result banner. Enable **Show split view transfer bar** in **Settings → General** to bring back the buttons.

Turn off **Show File Shelf overlay** in **Settings → File Shelf** to hide the notch and side handle. You can still access your files from the sidebar.

<img src="docs/screenshots/shelf-308-en.png" width="700" alt="File Shelf settings with Show File Shelf overlay switched off">

This release also fixes a buildup of temporary objects during background Android device checks. [Full v3.0.8 release notes](docs/releases/v3.0.8.md#english)

Thanks to [@YGAS](https://github.com/YGAS) for the [split view screenshot and suggestions #20](https://github.com/LeafFiles/LeafFiles/issues/20), [@tpxxn](https://github.com/tpxxn) for requesting a [File Shelf overlay switch #21](https://github.com/LeafFiles/LeafFiles/issues/21), and [@nailfaker](https://github.com/nailfaker) for sharing [heap samples and tracing the polling loop #22](https://github.com/LeafFiles/LeafFiles/issues/22).

### v3.0.7

Fixed an issue that made it difficult to rename a new folder right away. Press ⌘⇧N or choose **New Folder** from the toolbar or context menu. Type a name and press Return. The new folder stays selected, so you can press Return (the default) or F2 to rename it.

If the name is taken, the Rename dialog stays open so you can edit the name and try again.

<img src="docs/screenshots/rename-307.png" width="400" alt="Rename dialog with an editable name and a warning that the name is taken">

Thanks to everyone who reported this issue. [Full v3.0.7 release notes](docs/releases/v3.0.7.md#english)

### v3.0.6

Right-click a local file or folder and choose **Tags** to add a color or a custom name. Scroll down the sidebar to filter by color. Drag the handle next to **Tags** to move it to the top, as shown here.

![Seven tag colors in the sidebar and color dots beside file names](docs/screenshots/tags-306.png)

Revisit categories while cached results refresh in the background. New shortcuts open Documents, Downloads, Desktop and Utilities. Adjust Details text and icon sizes separately in Settings → General. This release also fixes missed clicks after repeated Show in Finder requests.

Thanks to @gongPing123456 for suggesting [category caching](https://github.com/LeafFiles/LeafFiles/issues/17) and [Finder tags](https://github.com/LeafFiles/LeafFiles/issues/18), and to @zoceany for the [shortcut and sizing suggestions](https://github.com/LeafFiles/LeafFiles/issues/19).

[Full v3.0.6 release notes](docs/releases/v3.0.6.md#english)

### v3.0.5

Create a folder, preview files, share, switch views and sort directly from the toolbar. Select one or more local items and click **Share** next to Quick Look to open the macOS share menu. In split view, only the active pane’s selection is included.

![File toolbar with two items selected](docs/screenshots/toolbar-305.png)

Thanks to [@gongPing123456 for the toolbar screenshot and suggestion](https://github.com/LeafFiles/LeafFiles/issues/16) and [@YGAS for suggesting split view restoration](https://github.com/LeafFiles/LeafFiles/issues/15), available since 3.0.4.

[Full v3.0.5 release notes](docs/releases/v3.0.5.md#english)

### v3.0.4

Leave the startup folder blank to restore split groups, colors and divider positions when you reopen LeafFiles. When LeafFiles handles **Show in Finder**, the folder button in your browser’s downloads selects the archive in its parent folder. Double-click it or press Space to preview it.

[Full v3.0.4 release notes](docs/releases/v3.0.4.md#english)

### v3.0.3

Create multiple split groups in one window, each with its own layout and color. Right-click a group marker or any of its tabs to change the color. Disk ejection runs in the background, and **Show in Finder** handling and default folder opening are configured separately.

[Full v3.0.3 release notes](docs/releases/v3.0.3.md#english)

### v3.0.2

This release fixes a startup hang that could occur when restoring multiple tabs. Set up the Codex custom file handler to reveal local files in LeafFiles by path from the file link’s **Open with** menu, regardless of extension.

[Full v3.0.2 release notes](docs/releases/v3.0.2.md#english) · [Codex file handler setup](#reveal-local-files-from-codex)

### v3.0.1

View up to four tabs in a split layout, with a tab bar that wraps in narrower windows. Eject a mounted DMG from its drive card or the sidebar. You can opt in to handling supported “Show in Finder” requests under **Settings → Default Applications → System Integration**. This release also fixes a crash when closing a Quick Look preview.

Thanks to [@tpxxn](https://github.com/tpxxn) for the suggestions and follow-up. [Issue #11](https://github.com/LeafFiles/LeafFiles/issues/11) · [Full v3.0.1 release notes](docs/releases/v3.0.1.md#english)

### v3.0.0

Version 3.0 redesigns Home, the sidebar and the inspector. In a folder, choose **View As → Columns** to follow its hierarchy, or switch to Cards for larger photo and PDF previews.

- **Arrange your sidebar.** Drag the three-line handle beside a group heading. A blue line shows where the group will land. Click the heading or its arrow to collapse the group.
- **Collect files from Finder.** Choose **Services → Add to LeafFiles Shelf** to group files from different folders by project. Copy or move a selection to one of your last five successful destinations.
- **See what a button does.** Hover over the sort direction button to see the current order and what a click will change. Turn tips off in **Settings → General → Hover tooltips**.

[Full v3.0.0 release notes in English](docs/releases/v3.0.0.md#english) · [Release verification](docs/qa/2026-12-04-release-3.0.0.md)

### v2.9.0

Open **Storage Cleanup → Software Cleanup** to analyze apps installed on this Mac. Browse their data folders and attributed downloads, or open QQ’s received-files view. File Shelf previews, search, split-workspace comparison and the transfer center have also been updated.

[Release notes and community credits](docs/releases/v2.9.0.md)

### v2.8.1

- To see the most recently modified items at the top, turn off **Folders First** in the sort menu, choose **Date Modified**, and switch to descending order. Folders First is on by default.
- The first time you open this version, the main window shows how to collect files in File Shelf. Choose **Open File Shelf** to try it or **Got It** to dismiss. The guide appears once across windows and restarts.

See the [v2.8.1 release notes](docs/releases/v2.8.1.md).

### v2.8.0 update

- Collect files in the File Shelf side drawer or at the top of the screen, then copy, move or share them.
- Search plain-text contents with highlighted matches and add multiple results to the shelf.
- Browse larger photo and PDF covers in Cards view. See mounted network locations and connection status in the sidebar.
- Return renames by default and can be set to open items in Settings. Changing the app icon preserves its Dock reference.

See the [v2.8.0 release notes](docs/releases/v2.8.0.md).

### v2.6.0 update

- Drag to select files in list and icon views. The first row stays visible when dragging toward the header, and Delete moves the selected files to the Trash.
- Choose and remember a default app inside LeafFiles. Preview files and folder contents in the inspector, and extract selected members of an archive.
- Rotate, resize or convert images. Merge PDFs, extract pages or rotate selected pages.
- Apply example rules in Batch Rename, create files from templates, and edit plain text in LeafFiles.

See the [v2.6.0 release notes](docs/releases/v2.6.0.md).

### v2.5.2 update

- Fixed a possible infinite loop when updating folder statistics after storage cleanup; improved open-file checks for large batches.
- Cleanup now shows a centered progress view and stop control, with results, scan details and history displayed within the page.
- Added archive progress feedback and stoppable batch deletion; simplified the bottom of the sidebar.
- Improved compatibility with file clipboard formats and UU Remote placeholders. UU Remote cross-device transfers still need further verification on real devices.

See the [v2.5.2 release notes](docs/releases/v2.5.2.md).

### v2.5.1 update

- Settings now opens inside the app from the sidebar or menu. Returning restores your tabs, split view and sidebars.
- The settings title bar matches the main window, with a simpler title and back control and keyboard shortcuts.
- Thanks to [@KaKi87](https://github.com/KaKi87) for suggesting in-app settings in [Issue #7](https://github.com/LeafFiles/LeafFiles/issues/7).

See the [v2.5.1 release notes](docs/releases/v2.5.1.md).

### v2.5.0 update

- Browse storage cleanup results by category; scan settings and software cleanup have been streamlined. Changed scan settings require a rescan.
- Application and category scan settings use sidebar navigation, and long paths are easier to read.
- The repository and website have moved to the LeafFiles organization; the old install command remains compatible.

See the [v2.5.0 release notes](docs/releases/v2.5.0.md).

### v2.4.0 update

- Browse two existing or new tabs side by side. The active pane is outlined, and sorting and view controls apply to it.
- Streamlined page controls and direct path entry, with Tab completion and click-away cancellation.
- Open the current category’s scan settings directly from its scan scope indicator.
- Tabs are retained after quitting; split groups need to be selected again after restarting.

See the [v2.4.0 release notes](docs/releases/v2.4.0.md).

### v2.3.3 update

- Improved folder dragging in icon view, with a move indicator over a destination folder and free arrangement on empty space.
- Choosing a sort order resets custom icon positions in the current folder.
- The drag preview retains the file name and improves the display after release.

See the [v2.3.3 release notes](docs/releases/v2.3.3.md) and [v2.3.2 release notes](docs/releases/v2.3.2.md).

### v2.3.2 update

- Choose the green leaf or classic yellow app icon in Settings → General → App Icon. LeafFiles restarts and updates the Dock, Finder and Launchpad icons; the app folder must be writable.
- Folder dragging now shows scissors over a destination, moves more smoothly and clears the drag image on release.
- Both icon variants are signature checked, and the selected icon is restored after updating when file operations finish.

See the [v2.3.2 release notes](docs/releases/v2.3.2.md) and [v2.3.1 release notes](docs/releases/v2.3.1.md).

### v2.3.1 update

- Save multiple scan folders independently for each category and configure a result limit or remove it.
- Right-click a sidebar category to open a dedicated scan settings dialog, with per-category and shared defaults.
- Access mounted visible volumes, including DMG images, from the sidebar and eject supported volumes using their context menu.
- Thanks to @xuchen521 for suggesting multiple scan paths, adjustable limits and easier access to disk images in [Issue #4](https://github.com/LeafFiles/LeafFiles/issues/4).

See the [v2.3.1 release notes](docs/releases/v2.3.1.md) and [v2.3.0 release notes](docs/releases/v2.3.0.md).

### v2.2.2 update

- **External volumes:** categories include visible mounted volumes, show results progressively, and refresh when volumes connect or disconnect.
- **Favorites:** new installations start with an empty list; existing favorites remain, with localized standard folder names.
- **Tabs:** drag to reorder, move a tab to a new window, or merge windows.
- **Double-click reliability:** restore the table action if it is reset and improve diagnostics. Thanks to [@xuchen521](https://github.com/xuchen521) for the report; confirmation on their device is still needed.

See the [v2.2.2 release notes](docs/releases/v2.2.2.md).

### v2.2.1 fixes

- **Fix unintended copies on drop:** dragging an item from the current folder into a subfolder moves it; dropping it on the current folder's empty area no longer creates a copy. Items dragged in from other folders are copied.
- **Safer handling:** unreadable dragged items and mixed sources prompt you to retry or drag separately. Move undo and transfer progress remain available.

See the [v2.2.1 release notes](docs/releases/v2.2.1.md), [release QA](docs/qa/2026-10-27-release-2.2.1.md), and [v2.2.0 release notes](docs/releases/v2.2.0.md).

### v2.2.0 interface update

- **Icon colors:** restore sidebar navigation and category colors. Quick Access uses blue for common locations, green for Pictures, orange for Movies and purple for Music.
- **Collapse and reopen panes in place:** arrow buttons on both dividers collapse the panes; reverse arrows remain at the edges to reopen them at their previous widths. Dragging, double-click reset and toolbar controls remain available.
- **Fix folder-icon flashes:** lists and grids show the macOS folder icon on the first frame while loading custom icons, removing the brief yellow placeholder during folder changes.
- Continue refining the interface, performance and stability of file management, while retaining community acknowledgments.

See the [v2.2.0 release notes](docs/releases/v2.2.0.md), [release QA record](docs/qa/2026-10-26-release-2.2.0.md) and [v2.1.0 release notes](docs/releases/v2.1.0.md).

![Home Quick Access and sidebar colors](docs/screenshots/home-quick-access-220.jpg)

## Features

### Saved workspaces and folder comparison

- Each pane shows its path. Enable **Show split view transfer bar** in **Settings → General**, then select files in the active folder to see the item count, direction, and destination. **Copy** keeps the originals. **Move Files** moves them to the other folder. Conflicting names are kept as separate items. In a single pane, right-click the files and choose **Move To…**, then verify the folder in the picker. Use ⌘Z to undo a completed local move.
- Open two folders in split view and choose **Save workspace** from the menu beside the grouped tabs. Open the saved pair from the sidebar to restore its folders, orientation, and focused pane. Right-click to rename or remove it. If a folder has moved or its drive is offline, you can reconnect that pane.
- Choose **Compare panes** from the same menu. Filter by status or switch to **All items** to select ordinary files for byte-by-byte verification. Comparison supports local and directly attached drives. Symbolic links, nested mounts, and packages appear as skipped entries.
- Check the source and destination, select missing files or empty folders, then choose **Preview copy**. Review the paths, count, and size before writing. Files retain their relative paths. If a destination appears after the preview, LeafFiles reports a conflict. Overlapping folders support read-only comparison.
- **Save search** in advanced search keeps the folder, filters, recursion, and text recognition options. Open the entry in the sidebar to search current files. Choose **Update saved search** to keep edits.
- Open **Transfer Center** in any window to see local copy, move, and missing-file jobs for this session. Jobs run in submission order and continue when you close the originating tab. Expand a result to reveal completed files or retry unfinished items.

### Folder views, document browsing, and handoff

- Use the toolbar to create a folder, preview a selection, switch views, or change the sort order. Select one or more local items and click **Share** next to Quick Look to open the macOS share menu. In split view, only the active pane’s selection is shared. In narrow windows, click the up/down arrows to see the current sort field.
- Icon and card views offer compact, standard, and large previews. Choose a density in the layout menu and save it with the folder’s display settings. File Search shows matches as they arrive and keeps existing results available while a larger scan runs.
- In a local folder, open the layout menu and choose **Remember Display for This Folder** to restore its layout and sort order across tabs. In Cards view, you can also enable photo covers for the subfolders in this folder.
- Choose **Browse Documents…** in the same menu to expand folders and preview documents side by side. The arrow keys change the selection and the full path stays visible.
- In the File Shelf, select files and choose **Create ZIP…** to package items from multiple folders. **Show Archive** reveals the result. **WeChat Files** on the home page opens the local attachment browser.
- Under **More Filters** in File Search, enable image text recognition to find words inside local PNG and JPEG images. Clear the local text index from the same controls. In **Settings → Shortcuts**, record a global shortcut to open File Search while LeafFiles runs in the background.

### Browsing & navigation

| Feature | Details |
| --- | --- |
| **Tabs** | Multiple tabs per window, each with its own directory, history, sort order and selection. `⌘T` to open, `⌘W` to close, right-click for "Close Others / Duplicate Tab". Use the split button to view two tabs side by side as a group. Opening or switching to another tab leaves the pair intact. |
| **Path bar** | Click the blank area or the pencil to enter a path. Supports `~`. Use the arrow keys to select a suggestion, Tab to complete it and Return to go there. |
| **File views** | Folders support Details, Icons, Cards and Columns. Icons and Cards offer three preview sizes. Columns shows the folder hierarchy side by side. Select a subfolder to see its contents in the next column. |
| **Categories** | 15 types — images, video, music, documents, spreadsheets, presentations, PDF, archives, code, ebooks, design assets, databases, fonts, disk images, executables — each with a count badge |
| **Search** | Dedicated native search sheet with an in-app scope picker, combined name/type/extension/size/date filters, cancellation and result location in a new tab |
| **Languages** | Follows system language by default. Choose Simplified Chinese or English in Settings → General → Language; changes apply immediately and persist. Unsupported system languages fall back to English |
| **Dark mode** | Home, file views and the inspector follow the macOS light or dark appearance. |

### File operations

| Feature | Details |
| --- | --- |
| Basics | Open, rename, create folder / text file, duplicate, copy / cut / paste, drag & drop, move to Trash |
| **Compress / extract** | Compress to zip (non-ASCII names stay intact); extract ZIP/ZIPX, RAR (including RAR5), 7Z, TAR, CAB, ARJ, LZH/LHA, CPIO, AR, DEB, RPM, XAR, standalone GZip/BZip2/XZ/Zstandard/LZMA/Unix compress and compressed TAR archives. Supports built-in archive/file preview, passwords, volumes, batches and cancellation. Extracts into a staging directory before committing; name collisions go to a separate "<name> extracted" folder — **nothing is ever overwritten** |
| **Thumbnails** | Real previews in the icon grid: images, video poster frames, and the first page of PDFs (generated by the system QuickLook framework, cached) |
| **Open With** | Lists the apps that can actually open the file, with search filtering. You can also set a default app **inside LeafFiles only** — macOS associations are untouched. The associated app's icon appears in the corner of the file icon |
| **Copy as** | Copy full path / file name / parent directory. `⌘C` also writes to the system clipboard so you can paste into other apps |

### Special pages

| Page | Details |
| --- | --- |
| **Home** | Quick-access tiles, favorites, and recent files (recently modified plus files opened inside LeafFiles, with a marker and a way to clear the history) |
| **This PC** | Drive cards with capacity bars (orange above 75%, red above 90%), used / free / total space, filesystem type; removable volumes can be ejected |
| **Applications** | Aggregates `/Applications` and `/System/Applications` with real system icons |
| **Storage cleanup** | One entry with General cleanup and Software cleanup for caches, logs, installers, large files and WeChat chat attachments; general cleanup and other apps’ caches support undo, while WeChat attachments can be recovered from Trash |
| **App Data** | Scans app data containers so you can jump straight into another app's files (e.g. WeChat). Empty shell containers are filtered out and UUID-only entries get their real app name |
| **Android device** | Browse an Android device over built-in MTP: list, upload, download, create, rename, copy / move, delete; multiple devices are distinguished by serial number |

### Extraction

![Default-app opening and embedded preview with generated sample files](docs/screenshots/archive-default-open.png)

Double-click a local archive, select one and press Space, or choose **Preview archive** from its context menu. Browse the built-in folder hierarchy using double-click, breadcrumbs and Up navigation, including empty folders. Search the entire archive by name/path with full paths in results. The table shows name, size and type; packed size, encryption and compression methods appear in Details. A custom default app takes priority over double-click preview.

A single click only selects a row. Double-click a file or click **Open with default app** to temporarily extract the selected member smaller than 64 MiB. LeafFiles file associations take priority, falling back to the macOS default. Text, Markdown, images, videos and other types retain their original names and extensions. Files at or above 64 MiB, unknown sizes and links show an extract-first prompt. External apps use read-only cached copies that survive closing the archive window; repeated opens in the same preview session reuse the copy. Later file opens reclaim previous sessions older than seven days or above a 512 MiB target. Files handed off during the current app run are protected, so the size target is not a hard cap. Edits are not written back to the archive.

Click **View selected file** or press Space for embedded Quick Look, limited to 64 MiB. Changing selection keeps the current preview; replacing or closing it removes its separate temporary copy. The preview can be collapsed, and **Extract All** offers extraction destinations. Use **Extract Selected** to save selected files or folders. The destination disk needs space to stage the full archive, and existing files are preserved.

Creating a ZIP excludes `.DS_Store`, `._*` and `__MACOSX` at every level, while preserving `.git`, `.env`, other hidden files, empty folders and symlinks. This also applies to combined selections from different directories; source files are not deleted.

Listing ordinary archives does not extract their members. Compressed TAR preview temporarily expands an intermediate archive, limited to 512 MiB and removed on close. Larger archives can still be extracted from the main context menu. Listings are limited to 100,000 entries / 32 MiB and fail explicitly if they cannot be parsed safely.

Added extraction formats: ZIPX, Zstandard (`.zst/.zstd`), LZMA, Unix compress (`.Z`), CAB, ARJ, LZH/LHA, CPIO, AR, DEB, RPM and XAR. Package formats expose archive contents only; no installation is performed. Codec and encryption variants depend on the bundled engine.

Use the context menu to extract here, into a separate folder, or to a location of your choice. Aggregated pages default to each archive's parent folder. Multiple selected archives are processed individually; completed results and per-archive failures remain visible. Cancel removes the current archive's staging data and retains previously completed archives.

The built-in destination picker supports **New Folder…** in the lower-left corner. Creating a folder opens it automatically; choose **Select Folder** to use it as the extraction destination. You can create nested folders in sequence. Name conflicts, invalid names and permission errors are reported without overwriting existing items.

Encrypted ZIP / 7Z / RAR archives prompt for a password with retry and cancel. Passwords are passed through stdin, never saved to settings or command-line arguments. Put all volumes in one folder: `.partNN.rar`, `.rar/.r00`, `.7z.001`, `.zip.001`, `.zipx.001`, and `.zip/.z01` (or `.zipx/.z01`) entries are recognized. Later parts resolve to the first part, and multiple selected parts of the same set are processed once. Missing volumes and damaged archives report errors.

Standalone `.gz/.bz2/.xz/.zst/.zstd/.lzma/.Z` streams produce the original file; `.tar.gz/.tgz`, `.tar.bz2/.tbz/.tbz2`, `.tar.xz/.txz`, `.tar.zst/.tar.zstd/.tzst`, `.tar.lzma/.tlz`, and `.tar.Z/.taz` are unpacked in two stages. Existing files and dangling symlinks are never overwritten. Paths are validated; extraction runs in a private directory on the destination volume with child-process writes confined to that directory. External links and path traversal are rejected. Ordinary ZIP files retain macOS metadata handling.

### Third-party engine

The app bundles the official universal macOS console [7-Zip 26.04](https://www.7-zip.org/), without requiring Homebrew or another app. 7-Zip Copyright (C) 1999–2026 Igor Pavlov. It is distributed under GNU LGPL 2.1 or later, BSD licenses and the unRAR restriction. See [provenance and source information](native/vendor/7zip/PROVENANCE.md), [license](native/vendor/7zip/License.txt), and the [corresponding source archive](https://github.com/ip7z/7zip/releases/download/26.04/7z2604-src.tar.xz). Notices are bundled with the app. Support depends on archive algorithms and encryption variants; unsupported variants report an error.

### Interface details

- **Empty-area context menu** — create folders or files, paste, sort, switch views, show hidden files, reveal in Finder and copy the current path
- **Manageable sidebar** — categories and favorites can be moved or removed from the context menu, or managed in a checkbox panel with up/down ordering
- **Add sidebar favorites directly** — right-click folders in Details or Icons view and choose **Add to Sidebar**, including multiple folders. Right-click empty space to add the current folder. Duplicates are skipped and your browsing location stays unchanged, with no system picker required. Only readable local folders are accepted; regular files, `.app` bundles, and Android paths are excluded. Favorites persist across launches; removing a shortcut leaves the folder intact. Home favorites and sidebar favorites are managed separately.
- **Organize by dragging** — Drag into a subfolder or between folder panes to move items on the same volume. LeafFiles copies across volumes or when the volume is unknown. Hold Option (⌥) as you drop to copy. Dropping on empty space in the original folder does not duplicate items. Drops from other folders outside LeafFiles are copied. Drag items from different sources separately.
- **Status bar & inspector** — item count, total size of the selection, free disk space; the inspector shows details for a single file

### Software cleanup (new in v1.3.0)

The sidebar has one **Storage cleanup** entry with the standard text color. Inside it, choose **Software cleanup**; its unified app picker lists WeChat alongside other apps. Unresolved bundle identifiers and helper, updater and extension processes are hidden. Choose WeChat or another detected app. Supported locations include Chrome, Edge, Brave, VS Code, Slack, Discord and Teams caches, plus recognized per-app cache and log folders. Only apps with readable cleanup folders appear; refresh the list to detect new folders.

WeChat keeps its existing attachment scanner and account/month filters. Except for Baidu Netdisk downloads, other apps scan only the selected app’s identified caches and logs, keep the last seven days by default, and skip running apps. Databases, accounts, configuration, offline data and other apps’ chat attachments are preserved. Switching apps cancels the old scan and clears its results, selection and pending confirmation. Filtering, exclusions, context menus, confirmation, Trash and undo remain available. Saved tabs retain the selected app.

**Baidu Netdisk downloads:** choose Baidu Netdisk in Software cleanup to list completed local downloads separately, without the 100 MB large-file threshold or cache age limit. Common home folders (`baidu`, `BaiduNetdisk`, `百度网盘`) and Netdisk subfolders of Downloads are detected automatically. Use the built-in folder picker for a custom download location; it must be an ordinary subfolder of your home, outside Library. The selected folder is saved. No download-history/account databases or cloud files are read. Incomplete tasks, hidden files, databases, credentials, symbolic links and hard links are skipped. Nothing is preselected; quit Baidu Netdisk before confirming a move to Trash. Undo is supported. General cleanup also detects common Netdisk download folders under a separate Netdisk downloads category.

**Storage cleanup** is the last sidebar item. It contains General cleanup for cross-app scans, installers and large personal files, and Software cleanup for individual apps.

### WeChat chat attachments

Storage cards show the size and file count of all scanned attachments, the current filter, and the selection. Chat databases are excluded. Scanning reports the space discovered so far; totals update after cleanup.

Open Storage cleanup at the bottom of the sidebar, select Software cleanup, and choose WeChat. Combine filename and file-type filters with size thresholds (10 MB / 100 MB / 1 GB) and modification age (30 / 90 / 180 days). Dates refer to filesystem modification times, not message timestamps.

Select one item and click Open Containing Folder, use its context menu, or click its Folder cell to open and activate a new LeafFiles tab at the real directory with the file selected. The original cleanup tab retains its filters, selection and scan results. Show in Finder remains available in the context menu.

Double-click an attachment to open it with the default app, or press Space for Quick Look. Local archives use built-in archive preview unless a custom default app is set. Filter by account, month, and attachment/cache source; scanning reports discovered files, sizes, and the current location. The shared file context menu supports Open With, copy, cut, copying paths or names, rename, duplicate, compress/extract, Get Info and Move to Trash. File changes refresh scan results. When compressing attachments from multiple folders, choose where to save the archive. Source folder names are preserved so attachments with identical names are kept.

Scanning uses the local filesystem: discover common WeChat containers and storage folders, merge custom sources, then collect ordinary files in recognized attachment folders, which can also include caches and thumbnails. Classification uses extensions and folder names; filters use filenames, sizes and modification times. Hidden files, package contents, symbolic links, databases, configuration and log folders are skipped. The app does not read chat databases or infer contacts or send/receive direction. Attachments only on a phone or not downloaded locally are absent.

Storage layouts vary between WeChat versions. If automatic discovery finds nothing, choose the actual WeChat data or attachment folder. Added folders persist; removing a source does not delete files. If a location cannot be read, grant LeafFiles Full Disk Access in System Settings and rescan.

Quit WeChat before cleaning. Cleanup requires confirmation and moves selected ordinary files to Trash. Chat databases are excluded; the corresponding attachments may no longer open in WeChat. Files whose paths, sizes or modification times changed since scanning are skipped, and failures are listed individually. The feature does not decrypt attachments, read message text or group files by contact.

The cleanup page hides folder search, creation, paste and view-mode controls. Filename and type filters remain visible; account, month, source, size and age are in **Advanced Filters**. Active filters appear as removable chips and can be reset together. Click any column header to switch ascending/descending order for name, type, size, modification date or location.

Use the top-left sidebar button to hide or show the entire left menu; expanding it restores its preferred width. Drag the sidebar and inspector dividers to resize them; double-click to reset. Preferred widths persist across launches and adapt to smaller windows. File and WeChat tables remember their column widths separately.

### Tabs, search and file organization

- In the file list, press Return or F2 to rename a selected item in place. Only the name before the extension is selected. Typing a new name without an extension after selecting all also preserves the extension. Press Return to confirm, Esc to cancel, or ⌘O or ⌘↓ to open a selected item outside the editor. To make Return open items, go to Settings → Keyboard Shortcuts. Use ⌘A to select files, Delete or ⌘Delete to move them to Trash after confirmation, Space to preview, and ⌘C / ⌘V to copy and paste. To move local files or folders, copy them, open the destination and press ⌥⌘V. Text fields retain their editing shortcuts; Android deletion still requires permanent-deletion confirmation.
- In icon view, drag a local item to empty space to arrange it freely. Positions are saved per folder in LeafFiles; use the background menu to reset them. Dropping onto a subfolder still moves files, and list view keeps its normal sort order.
- Sidebar and inspector visibility are remembered. Cut files and folders show a scissors badge until the clipboard changes or the move completes.
- The tab dropdown handles overflow while keeping the active tab visible. Pin tabs through their context menu or the dropdown. Reopen up to 20 recently closed tabs during the current run with the menu or `⌘⇧T`.
- Drag a tab onto another to reorder it, or use Move Tab Left / Right in its context menu. Pinned tabs remain before unpinned tabs and can be reordered within their own group. The order is saved with the session. The tab context menu can also move a tab to a new window or merge other windows into the current window while preserving browsing state.
- Sort order, view mode and hidden-file visibility are independent per tab. Session restore reapplies searches, size/date conditions, WeChat filters and pinned tabs. Up to 30 tabs are saved, including the active tab.
- `⌘F`, the top toolbar search button, the filter button beside folder search, or **File Organization Tools → Advanced Search** opens a dedicated LeafFiles search sheet. Choose the scope in-app and combine names, entry kinds, categories, extensions, sizes and modification dates. Enable **Include contents** to also match text inside plain text files up to 2 MB, including Markdown, CSV and code. Content matches show an excerpt beneath the file name, with the search term highlighted. Select multiple results to add them to the File Shelf. Names are optional when filters are active; date ranges include the whole selected day. Search can be limited to the current level or include subfolders and hidden files. Results support sorting, double-click opening, path copying and location in a new tab without changing the original tab’s filters.
- Select multiple local items and choose **Batch Rename** to preview replacements, prefixes, suffixes and numbering while preserving file extensions. Conflicts, invalid names and selections containing both folders and their contents are rejected. Existing files are never replaced; external conflicts trigger rollback attempts. Completed batches support `⌘Z` undo.
- **Find Duplicate Files** groups candidates by size, then hashes their complete contents with SHA-256. Symbolic links, package contents and hard links to the same file are skipped. The initial limit is 200,000 entries; cancellation, limits, unreadable files and changed files are reported. Preview results or open their containing folders in new tabs. Nothing is deleted automatically; redundant size describes logical bytes.
- WeChat storage cards and common filters remain visible. **Scan Details and Storage Breakdown** shows sources, access problems and type/month distributions. Click a group to filter it; the page also shows the last completed scan time.
- Local copies report actual byte progress. The result banner opens the destination in a new tab or retries unfinished items using the original copy/move mode, independently of subsequent clipboard changes.

### Browser memory and folder selection

The icon grid uses a native scroll container and creates only visible tiles and nearby rows. A bounded pool reuses row hosts and native text/icon controls instead of repeatedly rebuilding the whole SwiftUI grid while scrolling. System file icons are cached by file, version and size, with at most two concurrent loads and a 12 MiB cache budget. Missing default-app associations are cached too, avoiding repeated system queries while scrolling. Thumbnail generation is limited to four concurrent requests, with an LRU cache budget of 64 MiB, excluding images still displayed and the system Quick Look processes. Memory pressure clears both image caches. Cleanup modules initialize on first use.

Local directory, search and category results outside the three most recent tabs can be released after 60 seconds idle and reread when selected. Memory pressure prioritizes inactive tabs. Operations in progress and cleanup selections are preserved.

**Open Folder** uses LeafFiles's built-in picker. Browse, enter paths, show hidden folders or ⌘-select multiple folders; each opens in a new tab. Extraction destinations, Android downloads, WeChat folders, duplicate scan scopes and the startup folder also use this picker. Address resolution and suggestions run off the main thread. Invalid paths retain the current location; unreadable folders have a persistent retry state.

WeChat scans initially retain up to 20,000 candidates and visit up to 200,000 entries. The page labels partial results and storage totals. Increase the limit to rescan, up to 200,000 candidates and 2,000,000 entries.

### Category scan settings

Right-click a sidebar category and choose Scan Settings to configure locations and limits in a dedicated dialog; categories without an override inherit the shared defaults. Choose default locations or only the folders you add, selecting multiple folders at once or adding them in several steps. Unavailable external-drive paths remain saved. Set a per-category result limit from 1 to 1,000,000, or choose no limit. Unlimited scans traverse the selected locations deeply, may take longer and use more memory, and can be cancelled. Sidebar badges are bounded estimates and may be smaller than the category results.

### Scan and operation feedback

- Initial searches show up to 400 results; categories show up to 800 with an initial depth of 4. Each scan checks up to 100,000 entries. Result, depth, traversal, and unreadable-location limits are reported; **Load More / Scan Deeper** expands the scan. Large folders are processed instead of skipped. Sidebar counts describe the initial scope and show `800+` when capped.
- Categories include visible mounted volumes, with a separate scan allowance per root. External volume results appear as they are found, and mounting or ejecting a volume refreshes the scan. Favorites start empty for new users; existing favorites are kept.
- Searches can be cancelled. Refresh preserves the query, category, and ordering. Folder entry changes trigger automatic refresh.
- A shared file clipboard works across tabs and accepts files copied in Finder. A system clipboard change invalidates an old cut.
- Local copy/move tasks show progress, cancellation, and per-item outcomes. Cancellation takes effect after the current native file operation completes. Uncommitted copy staging is removed; completed items are retained.
- When dragging to move an item with a conflicting name, choose Keep Both, Stop, or Replace. Replace moves the existing item and its contents to the Trash. Command-Z undoes the move. Restore the original item from the Trash separately. Copies and other moves still keep both items by default.
- Command-Z undoes up to 30 rename/move operations from the current app session. Undo refuses to overwrite existing or replaced files and supports retry. Trash cleanup and permanent Android deletion are excluded.
- With no fixed startup folder, LeafFiles restores tabs, the active folder, sort order, and view. It also restores split groups, pane order, orientation, colors, divider positions, and the active pane. Up to 30 tabs are saved, with priority given to the active split group. A configured startup folder takes precedence. Missing paths fall back to Home.
- Folder sizes count logical bytes of ordinary files, including hidden contents, without following symlinks. Totals are marked partial if the initial 200,000-entry budget is reached, cancelled, or locations cannot be read. The budget can be expanded.
- Android deletion is permanent and requires an explicit confirmation at every entry point.

## Storage cleanup (new in v1.3.0)

Choose **Storage cleanup** at the bottom of the sidebar, select **General cleanup**, then start a scan. Review supported app caches and logs, installers in Downloads/Desktop, and large files in personal folders. Each category can be scanned separately. Browser rules target explicit cache locations and preserve profiles, databases and offline state. ZIP contents are inspected to distinguish installers from ordinary archives.

General cleanup also lists WeChat attachments under the WeChat source, without a minimum size or cache age limit. It reuses the dedicated scanner’s attachment rules and the custom folders saved in the WeChat page, without reading or decrypting chat databases. Attachments are scanned before high-volume caches and Netdisk downloads. If a combined scan reaches its limit, choose WeChat attachments in Scan settings. Scanning works while WeChat is running; quit WeChat before confirming cleanup. File identity and open-file checks still apply, and successful moves from General cleanup support `⌘Z` undo. Account and month filters remain available in Software cleanup → WeChat.

Sources use readable app names. Helpers with a confirmed parent app are grouped under that app; unidentified sources appear under Other apps instead of raw bundle identifiers. Personal folders retain their directory names. Actual file paths and cleanup revalidation remain intact.

Caches, logs and installers from the last 7 days are kept by default; the large-file threshold is 100 MB. Nothing is preselected. Filter by source, category or path, sort results, and review up to 200 rows per page. “Select All on This Page” and ⌘A select the current page. Changing pages clears the selection. Double-click to open; the context menu includes preview, copying paths, opening the containing folder in a new tab, and exclusions.

Before each move, LeafFiles rechecks file and parent identities, metadata, running applications and open-file state. Inconclusive checks keep the file. Confirmed files go to Trash, with session undo using `⌘Z`; cleanup never elevates privileges or empties Trash. Exclusions and the last 30 cleanup summaries stay on this Mac. Moving to Trash does not immediately free space, and APFS sharing makes disk usage an estimate. Cancellation, limits and inaccessible paths are reported as incomplete scans.

## Installation

### Requirements

| Item | Requirement |
| --- | --- |
| OS | macOS 13 (Ventura) or later |
| Architecture | Apple Silicon or Intel (universal binary) |
| Android | Bundled MTP; select USB File Transfer on the phone |
| Building from source (optional) | Xcode Command Line Tools — `xcode-select --install` |

A full Xcode install is not required, and neither is a paid Apple Developer account.

### One-command install (recommended)

The app is now named **LeafFiles**. The existing installation command remains valid. The installed bundle is `LeafFiles.app`; the installer migrates the old `WinFile.app`. The `WinFile.zip` assets and application identifier remain compatible. The repository has moved to `LeafFiles/LeafFiles`; the old repository URL and installation command remain available. See [name and update compatibility](docs/branding.md).

Quit LeafFiles and paste this into Terminal:

```bash
curl -fsSL https://raw.githubusercontent.com/LeafFiles/LeafFiles/main/install.sh | /bin/bash
```

Downloads the latest universal release for Apple Silicon and Intel; no Xcode or Homebrew required. The [installer](install.sh) checks SHA-256 and the bundle signature, installs into `/Applications`, preserves the previous app and leaves preferences intact. Failed replacement rolls back. If that directory is not writable, download the script and run `bash install.sh --dir "$HOME/Applications"`. Use `--no-open` to install without launching. Android uses bundled MTP; no extra tools or USB debugging are required.

See the [v1.1.0 release notes](docs/releases/v1.1.0.md) for WeChat Cleanup, Android browsing, RAR/7Z extraction and other improvements.

### Option 1: Download the release

Download `WinFile.zip` from [Releases](../../releases/latest), unzip it, and drag `LeafFiles.app` into Applications.

The current release is ad-hoc signed and has not been notarized with a Developer ID. If macOS blocks a browser download, first check the provided `WinFile.zip.sha256`, then follow the allow-opening steps in System Settings → Privacy & Security. Do not proceed with an unexpected source or a mismatched checksum.

### Option 2: Build from source

Builds produced on your own machine **don't carry the quarantine flag**, so the block above doesn't apply.

```bash
git clone https://github.com/LeafFiles/LeafFiles.git
cd LeafFiles

./native/build_native.sh            # build and install to /Applications
./native/build_native.sh --in-place # build into the project folder only
```

The build script generates the icon, compiles for arm64 and x86_64, merges them into a universal binary, assembles the app bundle, copies localizations, signs it (ad-hoc when no identity is available), then installs and registers it.

The first build downloads and verifies the pinned Sparkle SDK, then embeds the update framework. Release packaging uses the verified build in the system temporary directory; the project’s `LeafFiles.app` is a convenience copy.

### In-app updates (from v1.2.0)

LeafFiles checks GitHub’s latest stable release on each launch. The native update window offers Install Update, Skip This Version and Remind Me Later. After downloading and verifying the update, confirm installation and relaunch; active file operations finish before restarting. Disable launch checks in General settings or check manually from the app menu or Settings → About.

Users on v1.1.0 or earlier must upgrade to v1.2.0 (or later) manually once. See the [update and release workflow](docs/automatic-updates.md) and [v1.2.0 release notes](docs/releases/v1.2.0.md) for signing and release assets.

### Reveal local files from Codex

LeafFiles 3.0.2 and later accept an absolute local path. Add this entry to `~/.codex/config.toml` and restart the Codex desktop app. Choose **Reveal in LeafFiles** from the file link's **Open with** menu. LeafFiles selects files and app bundles in their parent folder and opens ordinary folders.

```toml
[desktop.custom_file_handlers.leaffiles_reveal]
label = "Reveal in LeafFiles"
icon = "/Applications/LeafFiles.app/Contents/Resources/AppIcon.icns"
command = "/Applications/LeafFiles.app/Contents/MacOS/WinFile"
args = ["--reveal"]
```

### Android setup

![Android public storage browsing](docs/screenshots/android-files.png)

1. Unlock the phone and connect it to the Mac with a USB data cable.
2. Select **File Transfer / Android Auto** in the phone’s USB settings and allow file access if prompted.
3. LeafFiles automatically shows the device and its exposed storage. Reconnecting does not require restarting LeafFiles.

The app bundles dynamically linked libmtp 1.1.23 and libusb 1.0.30 in both architectures. It uses MTP exclusively, without ADB, Homebrew or USB debugging. A separate helper isolates USB operations and enforces timeouts. Close other MTP applications if they have claimed the device.

Browsing, creation, renaming, upload, download, copying and deletion are supported. Moving within the phone requires device support; unsupported moves report an error without deleting the source. Copies download through a temporary Mac folder and upload through MTP, requiring local disk space. Uploads and downloads refuse to overwrite existing names; uploads do not follow symbolic links.

Only files exposed by the phone are visible. App-private data, `Android/data` and system folders may be restricted. This does not mount the complete Android filesystem.

### Adding sidebar favorites

Drag folders from LeafFiles’s detail list, icon view, or Finder into the sidebar. The highlighted area adds shortcuts without copying or moving the originals. Existing folders are deduplicated; regular files and application bundles are rejected.

Choose Add Folder in a favorite’s context menu or in Manage Sidebar to open the folder picker. Double-click a folder to browse, press Tab to complete a path, or use ⌘ to select multiple sibling folders.

### Android connection updates and opening files

Device insertion, removal and File Transfer readiness update automatically. A disconnected folder remains in its tab and reloads after reconnection and selecting File Transfer.

Videos open in the built-in player using MTP range reads and a shared RAM cache capped at 32 MiB. Double-click or choose Open to play; Space previews the video. Seeking reads the required ranges without creating a full video file on disk. Closing the player or changing the device connection cancels reads and releases the cache. Unsupported device reads or video encodings report an error without automatically downloading the file. Select one video at a time; use Download explicitly for external players.

Images and PDFs open in LeafFiles’s Quick Look panel by default: launching Preview can start a camera importer that exclusively claims the USB interface used by MTP. Other documents use their default Mac application; download explicitly for external image/PDF apps. Local file associations are unchanged.

Non-video files download a verified, read-only local copy with progress and cancellation. These copies are cached by device, path, MTP object identity, size and modification time; edits are never uploaded to Android. Save As or download to a normal folder for editing. This disk cache targets 2 GiB and removes copies older than seven days when preparing files. Copies opened in the current LeafFiles session are retained for external applications and may exceed that target. Files manually downloaded to a chosen folder are never automatically removed.

## Testing

```bash
./native/run_native_tests.sh
```

Add `--skip-device-tests` to skip real-device file operations and browsing when an Android device is connected.

Runs three modes in sequence: command-line logic tests → tests inside the real app bundle → UI smoke tests. If an MTP-ready Android device is connected, it also runs real device file operations.

The v2.9.0 release passed 1,664 checks each on Apple silicon and Intel/Rosetta, plus installer and signed-update checks. [Release QA](docs/qa/2026-12-02-release-2.9.0.md).

Final v2.2.0 release: **1,320 checks each on arm64 and Intel/Rosetta, 0 failures**, excluding physical-device operations. Four signature/tamper checks and eleven installation/migration/rollback scenarios passed. Pane collapse/reopening, width restoration and Home colors were verified in the interface. See the [release QA record](docs/qa/2026-10-26-release-2.2.0.md).

Final v2.0.4 release: **1,281 checks each on arm64 and Intel/Rosetta, 0 failures**, excluding physical-device operations. Four signature/tamper checks and eleven installation/migration/rollback scenarios passed. See the [release QA record](docs/qa/2026-10-25-release-2.0.4.md).

Final v2.0.3 release: **1,275 checks each on arm64 and Intel/Rosetta, 0 failures**, excluding physical-device operations. Four signature/tamper checks and eleven installation/migration/rollback scenarios passed. See the [release QA record](docs/qa/2026-10-24-release-2.0.3.md).

Final v2.0.2 release: **1,264 checks each on arm64 and Intel/Rosetta, 0 failures**, excluding physical-device operations. Four signature/tamper checks and eleven installation/migration/rollback scenarios passed. See the [release QA record](docs/qa/2026-10-24-release-2.0.2.md).

Final v2.0.1 release: **1,239 checks each on arm64 and Intel/Rosetta, 0 failures**, excluding physical-device operations. Four signature/tamper checks and eleven installation/migration/rollback scenarios passed. See the [release QA record](docs/qa/2026-10-24-release-2.0.1.md).

Final v2.0.0 release: **1,225 checks each on arm64 and Intel/Rosetta, 0 failures**, excluding physical-device operations. Four signature/tamper checks and six isolated installation/rollback scenarios passed. See the [interface and release QA record](docs/qa/2026-10-23-interface-refresh.md).

v1.5.0 feature validation: **1,220 logic checks** and **1,225 checks each in arm64 and Intel/Rosetta app bundles**, all passing; physical-device operations excluded. Real-window checks covered ZIPX member listing/filtering, embedded text/CSV previews, the built-in destination picker, extraction bytes and right-click source isolation. See the [archive-preview QA record](docs/qa/2026-10-23-archive-preview.md).

v1.4.1 fix validation: **1,162 logic checks**, **1,191 arm64 app-bundle checks with a physical Lenovo tablet**, and **1,167 Intel/Rosetta app-bundle checks** (physical-device operations excluded), all passing. Real-window checks covered repeated image opens/closes, PDF viewing and directory refresh; the fixed session logged no MTP library or directory-read errors. These feature checks used the same-source fix before the version bump. See the [v1.4.1 release notes](docs/releases/v1.4.1.md) for final release validation and the [image-preview QA record](docs/qa/2026-10-23-android-image-preview.md).

Regression coverage includes invalid mouse coordinates during app switching (NaN, infinity, and out-of-bounds values), event-monitor cleanup, and normal double-click behavior. See the [app-switch crash analysis and fix](docs/bugfixes/app-switch-crash.md).

The app binary itself also exposes a test entry point:

```bash
./LeafFiles.app/Contents/MacOS/WinFile --run-tests
```

## Project Layout

```
LeafFiles/
├── native/
│   ├── WinFile/                        # SwiftUI sources
│   │   ├── WinFileApp.swift            #   entry point, menu bar, commands
│   │   ├── MainView.swift              #   main UI (sidebar / tabs / toolbar / path bar / inspector)
│   │   ├── LayoutPreferences.swift     #   pane sizing and table column persistence
│   │   ├── PaneResizeHandle.swift       #   draggable dividers and accessibility
│   │   ├── SidebarView.swift           #   navigation sidebar (context menu move / remove)
│   │   ├── SidebarManagerSheet.swift   #   sidebar management panel (checkboxes + ordering)
│   │   ├── SidebarPreferences.swift    #   category visibility and order (persisted)
│   │   ├── FileViews.swift             #   detail table, icon grid, icons and badges
│   │   ├── InspectorView.swift         #   details pane
│   │   ├── HomeViews.swift             #   Home / This PC
│   │   ├── TabManager.swift            #   tab management
│   │   ├── BrowserSession.swift        # saved tabs and session restoration
│   │   ├── FileClipboard.swift         # shared tabs / system clipboard
│   │   ├── FileTransferService.swift   # transfer progress, cancellation and results
│   │   ├── FileOperationHistory.swift  # undo rename and move
│   │   ├── FileSearchCriteria.swift    # type / extension / size / date search filters
│   │   ├── FileSearchModel.swift       # independent search, progress, cancellation and limits
│   │   ├── FileSearchSheet.swift       # native search sheet and result actions
│   │   ├── BatchRenameService.swift    # batch rename preview, rollback and undo
│   │   ├── DuplicateFileService.swift  # content hashes and duplicate groups
│   │   ├── OrganizingSheets.swift      # file organizing tool sheets
│   │   ├── QuickLookService.swift      # Space preview
│   │   ├── DirectoryWatcher.swift      # directory change monitoring
│   │   ├── ActiveTabReader.swift       #   binds the UI to the active tab's model
│   │   ├── ContextMenuCatcher.swift    #   empty-area context menu (AppKit hit testing bridge)
│   │   ├── Dialogs.swift               #   rename / new item / open with
│   │   ├── SettingsView.swift          #   settings (general / sidebar / open with / diagnostics)
│   │   ├── PathField.swift             #   path field with Tab completion
│   │   ├── Models.swift                #   item model and file type database
│   │   ├── FileSystemService.swift     #   stateless file I/O (background-friendly)
│   │   ├── ArchiveService.swift        #   compression / extraction
│   │   ├── ArchiveExtraction.swift     #   passwords, volumes, staging and cancellation
│   │   ├── ThumbnailService.swift      #   QuickLook thumbnails (images / video / PDF)
│   │   ├── FileAssociations.swift      #   default open-with inside the app only
│   │   ├── DefaultAppService.swift     #   associated-app resolution and badge icon cache
│   │   ├── FSEngine.swift              #   favorites, icons, Trash, Launch Services
│   │   ├── AppDataService.swift        #   app data container scanning
│   │   ├── AppDataView.swift           #   app data page
│   │   ├── WeChatCleanupService.swift  # attachment scanning and cleanup
│   │   ├── WeChatCleanupModel.swift    # filters and scan state
│   │   ├── WeChatCleanupView.swift     # WeChat cleanup page
│   │   ├── BrowserModel.swift          #   browsing state (navigation / sort / selection / clipboard)
│   │   └── Android/                    #   Android device support (MTP)
│   ├── WinFileTests/                   # logic tests, UI snapshots and smoke tests
│   ├── Resources/                      # Chinese / English localizations
│   ├── Info.plist                      # app metadata
│   ├── build_native.sh                 # build script
│   ├── run_native_tests.sh             # test script
│   └── make_release.sh                 # release packaging script
├── docs/                               # icon and screenshots
├── tools/make_icon.py                  # icon generation (called during build)
├── LICENSE
└── README.md
```

Build artifacts (`LeafFiles.app/`) and release packages (`dist/`) are not committed — the scripts regenerate them.

## Tech Stack

| Area | Approach |
| --- | --- |
| UI | SwiftUI (`NavigationSplitView` / `Table` / a hand-rolled grid), AppKit for menus, clipboard, and Launch Services bridging |
| File I/O | `FileManager` + `URLResourceKey`; write operations run on background threads |
| Compression | System `zip` / `ditto` and bundled universal `7zz` |
| Thumbnails | QuickLook (`QLThumbnailGenerator`) for images, video posters, and PDF first pages |
| Icons | `NSWorkspace.icon(forFile:)`, preserving system icons including those inside Assets.car |
| Android | libmtp + libusb through a separate MTP helper |
| Localization | `Localizable.strings` (Simplified Chinese / English) with inline fallbacks in code |
| Build | Direct `swiftc` invocation, no Xcode project; `lipo` produces the universal binary |

## FAQ

**Why does macOS say the app is damaged?**

The app has no Apple Developer signature and isn't notarized, so macOS blocks it. The file isn't damaged — clear the quarantine flag once as shown in [Installation](#option-1-download-the-release).

**Why isn't this on the App Store?**

The App Store requires the App Sandbox, which would **permanently block** reading other apps' data containers — one of this project's core features. Publishing would also require a paid developer account (USD 99/year). So LeafFiles targets local use.

**Does Android access require USB debugging?**

No. Version 1.4.0 and later use MTP exclusively. Select File Transfer on the phone; installing ADB is unnecessary.

**Why do some system folders show "no permission"?**

macOS protects certain directories with TCC (e.g. Safari's container). Even with Full Disk Access granted, a few remain unreadable — that's a system limitation.

**Does changing the default app affect macOS?**

No. Defaults set inside LeafFiles are stored only in LeafFiles's own preferences and never call system-level association APIs. Finder and other apps keep their existing behavior.

**How do I open files from Finder in LeafFiles?**

- Right-click a supported archive and choose **Open With → LeafFiles** to preview it in a new tab. LeafFiles registers as an alternate viewer; you choose your default archive application.
- With **Handle “Show in Finder” with LeafFiles** enabled, clicking the folder icon in a browser’s downloads opens the containing folder and selects the archive. macOS can send identical events for opening and revealing files, so requests from other apps or unknown senders also select the archive first. Double-click or press Space to preview it.
- Select files or folders and choose **Services → Show in LeafFiles**. Each file is revealed and selected in a new tab; folders open in new tabs. Existing tabs are preserved, and multiple selections are supported.

Service registration can take a moment. If the entry is missing, check **System Settings → Keyboard → Keyboard Shortcuts → Services** and enable it. Finder's service label follows the system language; LeafFiles's own menu bar follows its language preference immediately.

Some system-provided window commands, input methods, dictation and third-party services may retain the system language.

## Known Limitations

| Item | Notes |
| --- | --- |
| First-launch block | Ad-hoc signed, not notarized; browser downloads may need approval through macOS settings |
| Android | Unlock the phone and select USB File Transfer; visible content depends on the device |
| System folders | A few TCC-protected directories stay unreadable |
| Not implemented | Tag colors, network locations (SMB/FTP) |

If this project helps you, a star is appreciated. Issues and suggestions are welcome.

### Tab switching and view reuse

The shared bars and sidebar stay mounted while switching tabs. Up to three recently used content views are reused to preserve native tables, icons and scroll state; closing a tab releases its view. Tabs outside that cache keep their browser models and rebuild their content on demand. Active-model refresh bursts are coalesced, and inactive tabs do not refresh the active page. Diagnostics are written in the background; normal use does not log every tab render.
