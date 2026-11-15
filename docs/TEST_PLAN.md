# Test plan

## Automated (run before every release)

`cd Packages/MarkVaultCore && swift test` — 99 tests covering:

- **File safety:** conflict detection on external edits, symlink escape refusal, invalid UTF-8 left untouched,
  BOM and CRLF preserved through saves, asset saving never overwrites.
- **Parsing and rendering:** front matter, tags (not in code), wiki/Markdown links, tasks (dates, priority,
  fences, CRLF), math, footnotes, callouts, emoji, Mermaid, table alignment, script escaping, CSP.
- **Rewrites:** link updates on rename/move (titles, paths, duplicates, Persian names), task toggles with line
  fingerprints, front-matter edits, direction markers, inbox appends, find & replace.
- **Exports:** Word package validity (unzip, XML parse, `textutil` read-back), CRC-32, Slack/Jira/LinkedIn.
- **Merge and privacy:** three-way merge (separate lines, overlaps, CRLF, appends/deletes); remote images blocked
  unless opted in, `http:`/`file:` never loaded; fast front-matter reader matches the full parser.
- **Print and PDF:** backgrounds print (checked tasks, code shading), a code block and its label stay on one page,
  bundled Arabic-script and Hebrew fonts come first so PDF text stays searchable.
- **Search:** query syntax, filters, ranking, fuzzy matching, persistent FTS5 index (reopen, normalize, remove).
- **RTL corpus:** Persian, Arabic, Hebrew, and mixed documents — directions, LTR code/math, tasks, search.
- **Robustness:** empty files, a 1 MB single line, 300-level lists, 200-level quotes, malformed tables,
  control and bidi-override characters, unclosed fences/math/front matter.
- **Performance:** 5 MB note render; 10,000 notes parsed, indexed, queried; 10,000 link resolutions.

## Manual (before each release; ~30 minutes)

Use a copy of a real vault plus the built-in Getting Started notes.

1. **First run:** onboarding appears; Open a Folder grants access; relaunch keeps the vault.
2. **Write:** type in Editor, Live, and Split; Return continues lists; Tab nests; `/` menu; smart pairs;
   ⌘B/⌘I/⇧⌘C; paste a screenshot (lands in `assets/`); paste from Safari (Markdown).
3. **RTL:** Persian note in Automatic and RTL; `{dir=ltr}` on one paragraph; ⇧⌘D cycles; Persian digits
   setting; launch with Persian/Arabic/Hebrew as first language — interface mirrors.
4. **Safety:** edit a note in another editor while it is open with unsaved changes — conflict banner; try Merge,
   Keep Mine, and Use Disk Version; both versions appear in Version History. Lock a file in Finder (Get Info ▸
   Locked) — it opens read-only with Duplicate to Edit. Force-quit while typing — text recovered on relaunch.
5. **Vaults:** open two vaults — each shows its own folders beneath it, alphabetically; drag a note onto the
   other vault (moves), ⌘-drag (copies, images included, existing names get a number), drag onto a folder of the
   open vault (moves, links update); Remove from List keeps the files; Move Folder to Trash… asks first and
   refuses Documents/Desktop/home; Help ▸ Show Getting Started Vault brings the sample vault back.
6. **Links:** rename a linked note — other notes update; Link & Asset Doctor finds and fixes a broken link.
7. **Search:** `tag:`, `has:task`, `modified:7d`; save as collection; Quick Open fuzzy.
8. **Tasks:** check off from Task Hub and from the preview; due dates group correctly.
9. **Export:** PDF (English and Persian: checked tasks visible, code blocks not split, Persian text selectable and
   searchable in Preview), HTML (open offline), Word (open in Pages/Word), RTF, PNG, Print; batch export a folder.
10. **Present:** speaker notes hidden from slides; presenter view on a second display.
11. **Integrations:** Spotlight finds a note; Services ▸ New Note from Selection; Shortcuts actions;
    ⌃⌥Space capture from another app; Finder shows label colours; Git badges and Commit in a repo.
12. **Accessibility:** VoiceOver reads toolbar buttons, task rows, graph summary; Interface text sizes;
    Reduce Motion; Increase Contrast; full keyboard navigation through menus and note list.
13. **Large vault:** a 10,000-note folder opens without blocking the UI; search stays responsive.

## Notes on UI test automation

An XCUITest target cannot be added to this project from the command line (see ARCHITECTURE.md); the flows
above were exercised with scripted accessibility automation during development. Adding a UI test target in
Xcode and porting the manual list into it is the recommended next step.
