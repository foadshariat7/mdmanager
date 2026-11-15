# MarkVault

A native macOS app for writing, organizing, and reading Markdown — fast, keyboard-driven, private, and fully
right-to-left aware (Persian, Arabic, Hebrew, Urdu, and mixed text). Your notes stay plain `.md` files in folders
you choose; nothing leaves your Mac.

Requires macOS 14 Sonoma or later. Universal (Apple silicon and Intel).

## User guide

The complete illustrated guide is in [docs/guide](docs/guide/README.md), in
[English](docs/guide/en.md) and [Persian (فارسی)](docs/guide/fa.md).

## Build and run

1. Open `Untitled Project.xcodeproj` in Xcode 27 or later.
2. Choose the **MyApp** scheme and press ⌘R.
3. Tests for the core library: `cd Packages/MarkVaultCore && swift test`.

Release builds, signing, and notarization: see `scripts/release.sh` and [docs/RELEASE_CHECKLIST.md](docs/RELEASE_CHECKLIST.md).

## Features

**Library** — open folders as vaults, each with its folders nested beneath it in alphabetical order; remove a vault
from the list or move its whole folder to the Trash (system and home folders are protected); drag notes between
vaults and folders (drop to move, hold ⌘ to copy; local images come along); create, rename, duplicate, move,
Trash with Undo, Reveal in Finder; tags (inline `#tags` and front matter), colour labels (mirrored as Finder tags),
favorites, recent notes, smart collections (saved searches); sort by name, date, size, or a custom order;
list, grid, and outline layouts.

**Viewing** — live preview with GitHub-flavored Markdown, task lists, footnotes, syntax highlighting (192
languages), math (KaTeX), Mermaid diagrams, callouts (`> [!NOTE]`), `:emoji:` shortcodes, local images;
themes (System, Paper, Sepia, Midnight, High Contrast) plus custom CSS; typography settings; Reader mode;
clickable outline. All bundled and offline; note content can never run scripts.

**Editing** — native editor with syntax colouring, line numbers, soft wrap, smart pairs, list continuation,
Tab/Shift-Tab nesting; Editor, Live (Markdown styled in place), Split (two-way scroll sync), and Preview modes;
formatting toolbar and Format menu; `/` insert menu; table helper; paste images (saved to `assets/`), paste
links over text, paste web content as Markdown; autosave, crash recovery, version history with diff and restore;
find & replace with regex across the vault.

**Copy & export** — copy as Markdown, plain text, rich text, HTML, Slack, Notion, Jira, or LinkedIn; one-click copy
of a code block, table, or section; export PDF, HTML (self-contained), Word, RTF, PNG, Markdown; print; export a
whole folder; share.

**Search** — instant full-text search with snippets; filters `tag:` `path:` `title:` `modified:7d` `has:task`
`lang:swift` `is:orphan` `"phrase"` `-word`; fuzzy Quick Open (⌘P) and command palette (⌘⇧P); Persian/Arabic
normalization (ي/ی, ك/ک, diacritics, ZWNJ); a persistent SQLite FTS5 index.

**Right-to-left** — automatic, LTR, or RTL per note (`dir:` front matter), per paragraph (`{dir=rtl}`), and a
global default; code, inline code, and math always stay left-to-right; mirrored lists, quotes, tables, callouts,
and task boxes; Persian or Arabic-Indic digits; bundled Vazirmatn, Noto Naskh Arabic, and Noto Sans Hebrew; the
interface itself in English, Persian, Arabic, and Hebrew, mirrored in right-to-left languages.

**Beyond the basics** — `[[wiki links]]`, backlinks, unlinked mentions, and an interactive graph; version
timeline with side-by-side diff; smart collections; Task Hub with due dates and priorities; presentation mode with
speaker notes, themes, and a presenter view; Focus mode with paragraph/sentence focus, word goals, and streaks;
quick capture (⌃⌥Space or the menu bar); editable front matter with a properties table; templates and daily notes;
split panes and pinned tabs; Link & Asset Doctor; smart drop of files, images, PDFs, and links; Spotlight,
Services, Shortcuts, Handoff, and Dock integration; optional on-device summaries, tag suggestions, and outlines;
Git status badges and commits.

## Keyboard shortcuts

Press ⌘/ in the app for the full, current list (shortcuts can be changed in Settings ▸ Keyboard shortcuts).

| Action | Default |
|---|---|
| New note / folder | ⌘N / ⇧⌘N |
| Today's note | ⇧⌘T |
| Quick Open / Command palette | ⌘P / ⇧⌘P |
| Find & replace in vault | ⌥⌘F |
| Bold / Italic / Inline code / Link | ⌘B / ⌘I / ⇧⌘C / ⌘K |
| Editor / Live / Split / Preview | ⌥⌘1 / ⌥⌘4 / ⌥⌘2 / ⌥⌘3 |
| Cycle writing direction | ⇧⌘D |
| Focus / Reader mode | ⌥⌘↩ / ⌥⌘R |
| Graph / Properties table | ⌥⌘G / ⌥⌘I |
| Present | ⌥⌘P |
| Export PDF / Print | ⇧⌘E / ⌃⌘P |
| Version history / Save version | ⌥⌘Y / ⌥⌘S |
| Quick capture (anywhere) | ⌃⌥Space |

## Screenshots checklist (for the website and App Store)

- [ ] Three-column window, light mode, English note with code, math, and a diagram
- [ ] Same in dark mode
- [ ] Persian note in Split mode (RTL editor + preview), interface in Persian
- [ ] Arabic or Hebrew interface (mirrored)
- [ ] Live mode
- [ ] Graph view
- [ ] Task Hub
- [ ] Presentation with presenter view
- [ ] Version history, side-by-side diff
- [ ] Quick capture panel over another app
- [ ] Properties table
- [ ] Settings ▸ Writing direction

## Project layout

See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md). Third-party components and licences are listed there.

## Privacy

No telemetry, no accounts. MarkVault never connects to the internet unless you turn on **Settings ▸ Privacy ▸ Show
images from the web in previews** (off by default); then only `https` images inside your notes are fetched, without
a referrer. Scripts and every other kind of remote content stay blocked either way. Version history, search index,
and settings live in the app's container on this Mac.

## Design decisions

- **⌘K inserts a link** (the convention in Markdown editors); the command palette is **⇧⌘P**, and both can be
  rebound in Settings ▸ Keyboard shortcuts.
- **Conflicts:** if a note changes on disk while you have unsaved edits, you choose **Merge** (combine both;
  overlapping edits are kept between `<<<<<<<` markers), **Keep Mine**, or **Use Disk Version**. Both versions are
  always saved to Version History first.
- **Read-only files** open for reading with a banner and a **Duplicate to Edit** button; nothing is written to them.
