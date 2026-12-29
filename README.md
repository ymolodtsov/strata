# Strata

Strata is a native macOS outliner for writing, thinking, planning, and restructuring ideas quickly. It is inspired by tools like Workflowy, but built as a document-based Mac app with OPML files, native windows, native tabs, and standard keyboard shortcuts.

![Strata screenshot](assets/strata-screenshot.png)

## Features

- Open and save regular `.opml` documents.
- Keep multiple documents open in native macOS tabs.
- Focus on any node and navigate back with breadcrumbs.
- Select one or many nodes with keyboard or mouse.
- Copy, cut, paste, delete, complete, merge, reorder, indent, outdent, and drag selected nodes.
- Use rich inline formatting: bold, italic, highlight, and URL links.
- Type Markdown-like shortcuts such as `**bold**`, `*italic*`, and `==highlight==`; Strata converts them to rich text and removes the markers.
- Hide completed items from the View menu.
- Search the current outline.
- Export as plain text, Markdown, or HTML.

## Download

Download the latest build from [GitHub Releases](https://github.com/ymolodtsov/strata/releases).

Strata currently targets macOS 26 and later.

## Opening an Unsigned Build

Strata is not signed with a paid Apple Developer account yet. macOS Gatekeeper may block it the first time you open it.

If macOS says the app cannot be opened:

1. Open **System Settings**.
2. Go to **Privacy & Security**.
3. Scroll to the security message about Strata.
4. Click **Open Anyway**.

You can also Control-click `Strata.app`, choose **Open**, then confirm that you want to open it.

## File Format

Strata uses OPML as its primary file format. It stores Strata-specific state using custom OPML attributes:

- `_complete="true"` for completed nodes.
- `_collapsed="true"` for collapsed branches.
- `_strata_formatting="..."` for rich-text formatting and links, including bold, italic, underline, highlight, and links.
- `_note="..."` for node notes.

Other OPML apps should still be able to read the outline text, though they may ignore Strata-specific metadata.

### Import from Workflowy

Choose **OPML** in Workflowy’s Export or Export all dialog. In Strata, use the File menu.

- For a downloaded `.opml` file, choose **Import from Workflowy OPML…**.
- If you chose Copy in Workflowy, choose **Import Workflowy OPML from Clipboard**.

Strata opens an unsaved copy. Press ⌘S to save it under a new name. Use **Open** for regular OPML files. It keeps inline text literal and edits the file in place.

Import preserves hierarchy, repeated bullets, completed items, tags, multiline notes, bold, italic, underline, links and highlights. Notes use plain text and include labeled link destinations in parentheses. Dates, code, strikethrough and colored text keep their text without the original styling or behavior. Mentions without a name use the exported ID. Mirrored bullets become independent copies when the export contains no mirror identity.

## Build From Source

Requirements:

- macOS 26 or later
- Xcode with the macOS 26 SDK

Build a release app:

```sh
xcodebuild -project Strata.xcodeproj -scheme Strata -configuration Release -derivedDataPath build/DerivedData build
```

The built app will be at:

```sh
build/DerivedData/Build/Products/Release/Strata.app
```

## Regression checks

Run `bash Tests/run.sh` on macOS with Xcode. Pass an optional Workflowy export path to also check every item through a save and reload, e.g. `bash Tests/run.sh ~/Downloads/example.opml`. The checks use native AppKit views and write light and dark screenshots into the ignored `build/` folder.

## Status

Strata is early software. Core outlining behavior is in place, but polish and native document behavior are still being refined.
