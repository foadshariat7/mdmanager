# Architecture

## Layers

```
mdmanager (SwiftUI + AppKit)                   Packages/MarkVaultCore (Swift package, tested)
├─ MyApp.swift            app, menus, Settings   ├─ FileService        sandbox-safe file I/O, atomic
├─ LibraryStore           @Observable state,     │                      coordinated saves, conflict checks
│                         services wiring        ├─ RecoveryService / HistoryService
├─ DocumentSession        one open note:         ├─ MarkdownRenderer   allowlisted HTML (swift-markdown)
│                         autosave, recovery,    ├─ MarkdownExtensions math, footnotes, callouts, emoji
│                         conflicts, history     ├─ VaultIndex         prose scanner, tags, wiki links,
├─ Views                  sidebar, list,         │                      search engine
│                         workspace, inspector…  ├─ SearchQuery / SearchIndexStore (SQLite FTS5)
├─ MarkdownEditor         NSTextView, Live mode, ├─ LinkRewriter / LinkIndex / LinkDoctor
│  LiveStyler             completion, smart keys ├─ Tasks / Presentation / Templates / Inbox / WritingStats
├─ MarkdownPreview        WKWebView, scroll sync ├─ EditorCommands / TableEditor / HTMLToMarkdown
├─ NoteExporter           PDF/HTML/RTF/PNG/print ├─ FormatConverter (Slack/Jira/LinkedIn) / DocxWriter
├─ MacIntegration         Spotlight, Services,   ├─ Bidi / Graph (ForceLayout) / SmartText / GitStatus
│                         Shortcuts, Finder tags └─ SafeRegex / LargeStack (deep-nesting safety)
└─ PreviewAssets          bundled JS/CSS/fonts
```

The core package holds every rule that decides what text is written or how it is rendered; the app layer
does I/O, UI, and platform integration. Data-changing logic is pure and covered by tests.

## Data model

- **Files are the source of truth.** Notes are `.md` files in user-chosen vault folders (security-scoped
  bookmarks). Front matter holds `dir`, `tags`, `goal`, `theme`, and any user properties.
- **SwiftData** (`SavedVault`, `NoteMetadata`): vault bookmarks, favorites, recent, colour labels, custom order.
- **Application Support** (outside vaults): recovery entries, version history, the per-vault FTS5 index.
- **UserDefaults**: settings, workspace (tabs, pins, panes, modes), collections, writing log, shortcuts.

## Safety

- Saves re-read the file inside an `NSFileCoordinator` write and refuse if it changed on disk. The conflict UI
  offers Merge (line-based three-way merge, `ThreeWayMerge`), Keep Mine, and Use Disk Version; both versions are
  preserved in history first.
- Files without write permission (or in a read-only folder) open read-only; edits and saves are blocked.
- Large notes stay responsive while typing: only edited lines are re-coloured (full pass after a pause), and word
  counts run off the main thread.
- Unsaved text is mirrored to recovery storage until saved; quit never discards it.
- Every rewrite of another note (link updates, replace, task toggles, doctor fixes) saves a version first and
  verifies the text it is changing (line fingerprints for tasks).
- Line endings and BOMs are preserved; invalid UTF-8 is refused, never rewritten.
- The preview runs only bundled scripts under a strict CSP; note HTML is escaped; links to other schemes are inert.
  Remote images are blocked unless the user opts in (then `https:` images only, no referrer).
- Non-fatal failures are logged with `os.Logger` (subsystem `MarkVault`).
- Rendering runs on a large-stack thread with nesting capped, so hostile files cannot crash the app.

## Third-party components (bundled, offline)

| Component | Version | Licence |
|---|---|---|
| swift-markdown (Apple, cmark-gfm) | 0.7.3 | Apache 2.0 |
| highlight.js | 11.11.1 | BSD-3-Clause |
| KaTeX | 0.16.11 | MIT |
| Mermaid | 11.4.1 | MIT |
| Vazirmatn, Noto Naskh Arabic, Noto Sans Hebrew | google/fonts @ 86aced9 | SIL OFL 1.1 |

Licence texts ship in the app bundle (`LICENSE-*.txt`, `*-OFL.txt`). npm packages were verified against registry
SHA-1 and SHA-512 checksums when added.

## Known limitations

- Quick Look and Share extensions are provided as code (`Extensions/`) because Xcode 27's new project format
  cannot be given new targets from the command line; adding them in Xcode takes a minute each.
- Live mode hides Markdown markers with tiny glyphs, so the caret steps through them invisibly.
- Mermaid diagrams cannot be placed in RTF or Word exports (their source is included instead); Word cannot
  typeset LaTeX, so math appears as TeX.
- Scrolling the preview with the keyboard does not move the editor (trackpad and mouse do).
