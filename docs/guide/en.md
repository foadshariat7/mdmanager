# MarkVault User Guide

*Every feature of MarkVault for Mac, explained with screenshots.*
*[راهنمای فارسی](fa.md) · Version 1.0 · macOS 14 Sonoma or later*

MarkVault is a Mac app for writing, organizing, and reading Markdown notes. Your notes stay as ordinary `.md`
files in folders you choose, so any other app can open them too, and nothing ever leaves your Mac. MarkVault is
fully right-to-left aware: Persian, Arabic, Hebrew, and Urdu work as well as English, even mixed in one sentence.

![The MarkVault window](images/en/01-overview.jpg)

## Contents

1. [The window at a glance](#1-the-window-at-a-glance)
2. [Getting started](#2-getting-started)
3. [Vaults and folders](#3-vaults-and-folders)
4. [The note list](#4-the-note-list)
5. [Writing: the four display modes](#5-writing-the-four-display-modes)
6. [Formatting and inserting](#6-formatting-and-inserting)
7. [What Markdown can show](#7-what-markdown-can-show)
8. [Right-to-left and other languages](#8-right-to-left-and-other-languages)
9. [Finding things](#9-finding-things)
10. [Links, backlinks, and the graph](#10-links-backlinks-and-the-graph)
11. [Tasks](#11-tasks)
12. [Properties (front matter)](#12-properties-front-matter)
13. [Your writing is safe](#13-your-writing-is-safe)
14. [Focus, reading, and goals](#14-focus-reading-and-goals)
15. [Presenting](#15-presenting)
16. [Copying and exporting](#16-copying-and-exporting)
17. [Quick capture](#17-quick-capture)
18. [Templates and daily notes](#18-templates-and-daily-notes)
19. [Working with the rest of your Mac](#19-working-with-the-rest-of-your-mac)
20. [Settings](#20-settings)
21. [Keyboard shortcuts](#21-keyboard-shortcuts)
22. [Questions and troubleshooting](#22-questions-and-troubleshooting)

---

## 1. The window at a glance

The window has three columns. Each can be resized by dragging its edge.

| Column | What it shows |
| --- | --- |
| **Library** (left) | Your vaults and their folders, the main sections (All notes, Favorites, Recently opened, Tasks), collections, labels, and tags. |
| **Note list** (middle) | The notes in the current section, folder, tag, collection, or search. |
| **Workspace** (right) | Tabs of open notes, the toolbar, the editor and/or preview, the inspector on the far right, and a status bar at the bottom. |

The **MarkVault** title sits in the middle of the toolbar. The button at the top left hides the library for more
room, and **Open Vault** sits at the top right.

The status bar along the bottom of a note shows its word count (and goal), characters, reading time, words
written today, your writing streak, the format (Markdown), the encoding (UTF-8), and the writing direction.

![The library sidebar](images/en/01b-sidebar.jpg)

## 2. Getting started

**First launch.** MarkVault opens with a short welcome and a built-in **Getting Started** vault of sample notes
(in English, Persian, Arabic, and Hebrew), so you can try everything before opening your own files.

**Open your own notes.** Click **Open Vault** in the toolbar, choose **File ▸ Open Vault…** (⌘O), or click
**+ Open vault** under the vault list. Pick any folder of Markdown files, such as a folder in Documents or iCloud
Drive. That folder becomes a *vault*. MarkVault remembers it, so it's there the next time you open the app.

**Create a note.** Press ⌘N (or click the pencil above the note list). Give it a name; it is saved as
`name.md` in the current folder. Everything you type is saved automatically, about a second after you stop.

**Open a note.** Click it in the note list. It opens in a tab; open as many tabs as you like. Your tabs, their
display modes, and the open vault are restored the next time you launch MarkVault.

## 3. Vaults and folders

A **vault** is a folder on your Mac that MarkVault shows. You can open as many as you like, and each one appears
under **VAULTS** with its folders listed beneath it, sorted alphabetically.

- Click a vault to open it. The green dot marks the open vault.
- Click the arrow ▸ beside a vault to show or hide its folders, even for a vault that isn't open.
- Click a folder to see only the notes inside it. Click the arrow beside a folder to show its subfolders.

**Right-click a vault** for:

| Command | What it does |
| --- | --- |
| **New Folder…** | Creates a folder at the top level of that vault. |
| **Reveal in Finder** | Shows the vault's folder in Finder. |
| **Remove from List** | Takes the vault off the list. **Its files are not touched.** |
| **Move Folder to Trash…** | After confirmation, moves the vault's whole folder (notes and every other file in it) to the Trash, where you can still put it back. MarkVault refuses for system folders, your home folder and its standard folders (Desktop, Documents, Downloads, iCloud Drive…), and whole disks. |

![A vault's right-click menu](images/en/21-vault-menu.jpg)

**Right-click a folder** for **New Note Here…**, **New Subfolder…**, **Export Folder** (every note in it, in a
format you choose), **Rename…**, **Reveal in Finder**, and **Move to Trash…**.

> **Tip:** Removed the Getting Started vault and want it back? Choose **Help ▸ Show Getting Started Vault**.

### The other sections of the library

| Section | Shows |
| --- | --- |
| **All notes** | Every note in the open vault. |
| **Favorites** | Notes you starred (☆ in the toolbar, or ⇧⌘L). |
| **Recently opened** | The notes you opened most recently. |
| **Tasks** | The Task Hub, every task across the vault (see [Tasks](#11-tasks)). |
| **Collections** | Saved searches that keep themselves up to date. Four come built in: *Modified this week*, *Unchecked tasks*, *Swift code*, and *Orphan notes* (notes no other note links to). Right-click a collection to rename or delete it. |
| **Labels** | Colour labels you have given notes (appears once you use one). |
| **Tags** | Every `#tag` in the vault. Click one to see its notes. |

## 4. The note list

The header shows the current section and how many notes are in it. Below it are the search field, the sort menu
(**NAME**, **DATE**, **SIZE**, or your own order), and three layouts: **List**, **Grid** (cards with a short
preview and tags), and **Outline** (notes grouped by folder).

![The note list as a grid](images/en/05-grid-layout.jpg)

Use the ↑ and ↓ keys to move through the list.

**Right-click a note** for **Open**, **Open in Second Pane** (two notes side by side), **Label** (a Finder-style
colour), **Rename…**, **Duplicate**, **Move to Folder…**, **Reveal in Finder**, and **Move to Trash**
(with Undo in the message that appears).

**Drag and drop:**

- Drag a note onto a folder or another vault to **move** it. Hold **⌘** while you drop to **copy** it instead
  (⇧ also moves). Images the note shows travel with it, and a name that's already taken gets a number, so nothing is
  overwritten. Moving within a vault updates links to the note automatically.
- Drop files from Finder onto the note list to import them: Markdown and text files become notes, and
  images, PDFs, and web links become notes that show or link to them.

## 5. Writing: the four display modes

Every note can be shown in four ways. Switch with the **Display mode** buttons above the note, the **View** menu,
or ⌥⌘1 to ⌥⌘4. Each tab remembers its own mode.

| Mode | Shortcut | Best for |
| --- | --- | --- |
| **Editor** | ⌥⌘1 | Writing Markdown with syntax colouring. |
| **Live** | ⌥⌘4 | Writing in a near-finished look: headings are large, bold is bold, and the Markdown symbols fade away except on the line you're editing. |
| **Split** | ⌥⌘2 | Editor and preview side by side. Scrolling either one scrolls the other. |
| **Preview** | ⌥⌘3 | Reading the finished note. |

![Editor mode](images/en/02-editor.jpg)

![Live mode](images/en/03-live.jpg)

![Preview mode showing code, math, and a diagram](images/en/04-preview.jpg)

**Editing helpers that work everywhere:**

- **Lists continue by themselves.** Press Return at the end of a list item to start the next one (with the next
  number in numbered lists). Press Return on an empty item to end the list.
- **Tab / ⇧Tab** indent and outdent list items (also ⌘] and ⌘[).
- **Smart pairs:** typing `(`, `[`, `"`, or `*` around selected text wraps it.
- **Line numbers, soft wrap, and text size** (Larger Text / Smaller Text) are in the **AA** (Appearance) menu in
  the toolbar.
- **Unlimited undo** with ⌘Z and ⇧⌘Z.

## 6. Formatting and inserting

The formatting bar above the editor and the **Format** menu do the same things:

| Command | Shortcut | Result |
| --- | --- | --- |
| Bold | ⌘B | `**text**` |
| Italic | ⌘I | `*text*` |
| Strikethrough | ⇧⌘X | `~~text~~` |
| Inline code | ⇧⌘C | `` `text` `` |
| Highlight | ⇧⌘H | `==text==` |
| Insert link | ⌘K | `[text](https://)` around the selection; if the selection is a web address, it becomes the link. |
| Link to note | ⇧⌘K | `[[Note name]]` |
| Heading 1 / 2 / 3 | ⌃⌘1 / ⌃⌘2 / ⌃⌘3 | `#`, `##`, `###` |
| Bulleted list / Numbered list / Task | ⇧⌘8 / ⇧⌘7 / ⇧⌘9 | `- `, `1. `, `- [ ] ` |
| Quote | ⌘' | `> ` |

### The slash menu

Type **/** at the start of a line to open a menu of everything you can insert: headings, lists, tasks, quotes,
code blocks, tables, callouts, math blocks, diagrams, images, dividers, links to notes, footnotes, today's date,
and the current time. Keep typing to filter it, then press Return.

![The slash menu](images/en/08-slash-menu.jpg)

### Tables

Insert a table from the slash menu or **Format ▸ Insert ▸ Table**. With the cursor in a table, **Format ▸ Table**
offers **Format Table** (⌥⇧⌘T, lines up the columns), **Add Row Below**, **Add Column After**, **Delete Row**,
and **Delete Column**.

### Pasting

- **Paste an image** (for example a screenshot): it's saved into an `assets` folder next to the note and linked
  in place.
- **Paste a web address over selected text** to turn the text into a link.
- **Paste from a web page**: the formatting is converted to clean Markdown.

## 7. What Markdown can show

| Feature | How to write it |
| --- | --- |
| Headings | `# Title`, `## Section`, `### Subsection` |
| Emphasis | `**bold**`, `*italic*`, `~~struck~~`, `==highlight==` |
| Links | `[text](https://…)`, `[[Another note]]`, `[[Another note#Heading]]` |
| Images | `![description](assets/picture.png)`; local images only, unless you allow web images in Settings |
| Tables | rows of `| cells |` with a `| --- |` line under the header; `:---:` centres a column |
| Code | `` `inline` `` or a fenced block with a language: ```` ```swift ````. 192 languages are highlighted. Each block has a **⧉ Copy** button. |
| Math | `$x^2$` inline or `$$ … $$` on its own lines (KaTeX) |
| Diagrams | a ```` ```mermaid ```` block: flowcharts, sequence diagrams, timelines, and more |
| Callouts | `> [!NOTE]`, `> [!TIP]`, `> [!WARNING]`, `> [!IMPORTANT]`, `> [!CAUTION]` |
| Tasks | `- [ ] to do`, `- [x] done`; click a box in the preview to tick it |
| Footnotes | `text[^1]` and, anywhere below, `[^1]: the note` |
| Emoji | `:smile:`, `:rocket:` and other shortcodes |
| Tags | `#idea`, `#project/alpha`; inline anywhere, or `tags: [a, b]` in the front matter |
| Front matter | a `---` block at the very top with `key: value` lines (see [Properties](#12-properties-front-matter)) |

Everything is drawn inside MarkVault with bundled components. Nothing is downloaded, and nothing in a note can
run code.

## 8. Right-to-left and other languages

MarkVault handles Persian, Arabic, Hebrew, and Urdu, including text that mixes them with English.

![A Persian note in Split mode](images/en/07-rtl-split.jpg)

**Direction of a note.** By default MarkVault looks at the first real letter (*Automatic*). To set it yourself,
use the direction button in the toolbar (**AUTO**, **RTL**, **LTR**), press ⇧⌘D to cycle, or add `dir: rtl` to
the note's front matter. The choice is saved in the note.

**Direction of one paragraph.** Put the cursor in the paragraph and choose **Format ▸ Paragraph Direction**
(Right to Left, Left to Right, Automatic, or Use Note Direction). In the file this adds `{dir=rtl}` at the end
of the paragraph.

**What stays left-to-right:** code, inline code, and math always read left-to-right, even inside a right-to-left
note. Lists, quotes, tables, callouts, and task boxes mirror to the right.

**Digits.** Settings ▸ Writing direction ▸ *Numbers in right-to-left text* can show Persian (۱۲۳) or Arabic-Indic
(١٢٣) digits in the preview. Your file is not changed.

**Fonts.** Vazirmatn, Noto Naskh Arabic, and Noto Sans Hebrew are built in, so notes look right on every Mac and
in exported PDFs (where the text stays searchable and copyable).

**The app in your language.** MarkVault's own interface is available in English, Persian, Arabic, and Hebrew,
and mirrors completely in the right-to-left ones. It follows your Mac's language (System Settings ▸ General ▸
Language & Region), or you can choose a language for MarkVault alone there.

**Searching** ignores the differences between Arabic and Persian letters (ي/ی, ك/ک), short vowels (diacritics),
and the zero-width non-joiner, so a search finds a word however it was typed.

## 9. Finding things

### Quick Open (⌘P)

Start typing any part of a note's name, or even just its initials, to jump to it.

![Quick Open](images/en/09-quick-open.jpg)

### Command palette (⇧⌘P)

Every command in MarkVault, searchable: new notes, exports, display modes, direction, Graph, Find & Replace, and
more. The palette also lists your notes and templates.

![The command palette](images/en/10-command-palette.jpg)

### Search and filters

Type in **Search your notes** at the top of the note list. Results update as you type and show matching snippets.
Combine words with filters:

| Filter | Finds notes… |
| --- | --- |
| `word` / `"exact phrase"` | containing the word / the exact phrase |
| `-word` | *without* the word |
| `tag:project` | tagged #project |
| `path:Research` | inside a folder (or whose path contains the text) |
| `title:plan` | whose name contains "plan" |
| `modified:7d` | changed in the last 7 days (also `today`, `yesterday`, `2w`, `3m`, `1y`, `>2026-01-01`, `<2026-06-30`) |
| `has:task` / `has:done` | with open / completed tasks |
| `has:image`, `has:link`, `has:code`, `has:math`, `has:table` | with that kind of content |
| `lang:swift` | with a code block in that language |
| `is:orphan` / `is:favorite` | that nothing links to / that you starred |

![Searching with a filter](images/en/11-search-filters.jpg)

Click **Save search as collection** (beside the search field) to keep a search in the library as a collection.

### Find & Replace (⌥⌘F)

Search **This note** or **All notes**, with **Regular expression**, **Match case**, and **Whole words** options.
Every match is listed with its note and line; **Replace All** asks before changing anything and saves a version
of each note it changes first.

![Find & Replace across the vault](images/en/12-find-replace.jpg)

## 10. Links, backlinks, and the graph

Type `[[` and start typing a note's name: suggestions appear, and Return inserts the link. Click a link in the
preview to open that note. If the note doesn't exist yet, MarkVault offers to create it. Renaming or moving a
note updates every link to it, after saving a version of each changed note.

### The inspector

The panel on the right of a note (toggle it with the button in the toolbar or **View ▸ Toggle Outline**) has three tabs:

- **Outline**: the note's headings; click one to jump there.
- **Links**: **LINKED FROM** (backlinks: every note that links here, with the sentence around the link),
  **UNLINKED MENTIONS** (notes that mention this note's name without linking; click **Link** to turn the mention
  into a link), and **IN THIS NOTE** (the links this note makes).
- **Details**: the note's direction, its front-matter properties (edit, add, or remove them right there), and
  statistics.

![Backlinks and unlinked mentions](images/en/06-links-backlinks.jpg)

### Graph (⌥⌘G)

A live map of how notes link to each other. Show **This note** and its neighbours (with a link **Depth** you
choose) or the **Whole vault**. Type in **Highlight notes** to light up matches, zoom with the slider or a
pinch, drag notes around, and click one to open it.

![The graph](images/en/13-graph.jpg)

## 11. Tasks

Any line like `- [ ] Call the printer` is a task, in any note. The **Tasks** section of the library collects
them all into the **Task Hub**:

- Tasks are grouped into **Overdue**, **Today**, **Next 7 days**, **Later**, and **No date**, plus **Done**.
- Switch between **Open**, **Done**, and **All**, or type in **Filter tasks**.
- Tick a task here and it is ticked in its note (MarkVault checks the line is still the same task first).
- Click the note name under a task to open the note at that line.

**Due dates and priority:** add `📅 2026-11-20`, `due:2026-11-20`, or `@2026-11-20` to give a task a due date,
and `!!` to mark it high priority.

![The Task Hub](images/en/15-task-hub.jpg)

## 12. Properties (front matter)

Front matter is an optional block at the very top of a note:

```yaml
---
title: Project plan
tags: [project, planning]
status: active
dir: rtl
goal: 500
---
```

MarkVault understands `tags`, `dir` (writing direction), `goal` (word goal), and `theme` (slide theme). You can
add any properties of your own. Edit them in the inspector's **Details** tab.

**Properties table (⌥⌘I)** shows the properties of every note side by side, like a spreadsheet. Filter it, sort
by any column, and click a note's name to open it.

![The properties table](images/en/16-properties-table.jpg)

## 13. Your writing is safe

- **Autosave:** everything is saved about a second after you stop typing, and again when you switch notes or quit.
- **Crash recovery:** unsaved text is kept in a separate recovery store until it's saved. After a crash or power
  cut, MarkVault brings it back and tells you so.
- **Version history (⌥⌘Y):** MarkVault keeps versions of each note: automatically while you write, before any
  change it makes for you (link updates, replace all, merges), and whenever you choose **File ▸ Save Version**
  (⌥⌘S). Open the history to see a timeline, compare a version with **Changes since**, **Side by side**, or
  **Full text**, then **Copy Text** or **Restore This Version** (your current text is saved as a version first).

![Version history](images/en/14-version-history.jpg)

- **If a note changes on disk while you're editing it** (in another app, or through sync), a banner offers:
  **Compare**, **Merge** (combines both, and marks any lines you both changed for you to choose), **Keep Mine**,
  or **Use Disk Version**. Both versions are always saved to history first.
- **Read-only files** (locked in Finder, or without permission) open for reading with a **Duplicate to Edit**
  button.
- **Link & Asset Doctor** (View menu, or *Check links and files* in the command palette) finds broken links,
  missing images, and unused files, and fixes them in one click, for example by pointing a link at the note with
  the closest name.

![Link & Asset Doctor](images/en/17-link-doctor.jpg)

## 14. Focus, reading, and goals

**Focus mode (⌥⌘↩)** hides everything except your words, keeps the line you're writing in the middle of the
screen (typewriter scrolling), and can dim everything except the current paragraph or sentence (choose in
Settings ▸ Focus and goals).

![Focus mode](images/en/19-focus-mode.jpg)

**Reader mode (⌥⌘R)** shows the finished note full-width, without any toolbars, for comfortable reading.

![Reader mode](images/en/20-reader-mode.jpg)

**Goals and streaks:** give a note a word goal with `goal: 500` in its front matter (or set a default for all
notes in Settings). The status bar shows progress as you write. Settings also has a daily goal; the status bar
counts the words you wrote today and how many days in a row you've reached your goal.

## 15. Presenting

Any note can become a slideshow. Separate slides with a line containing only `---`, then press **⌥⌘P** (or click
▶ in the toolbar).

![A slide](images/en/22-presentation.jpg)

- **Speaker notes:** click the **Slides & Speaker Notes** button in the toolbar (also in the View menu, the command
  palette, and the Present button's right-click menu) to see every slide beside a notes box, and type. Click a slide
  there to present from it. While presenting, type or change notes right in the presenter view. Notes show only in
  the presenter view; in the file they're saved as a `Note:` line at the end of each slide, which you can also type
  yourself.
- **Themes:** choose one from the 🎨 menu while presenting, or set `theme: midnight` (or `paper`, `sepia`,
  `high contrast`) in the front matter.
- **Moving around:** → or Space for next, ← for previous (mirrored for right-to-left decks), Home / End for the
  first / last slide, Esc or **Exit** to stop. Click a slide to advance.
- **Long slides scroll:** use the trackpad, ↑ / ↓, or Space (which scrolls a screen at a time before moving to
  the next slide).
- **Presenter view:** with a second display, slides go full screen there while your screen shows the current slide,
  the next slide, your notes, and a timer. Without one, open it from the 👤 button in the slide controls.

## 16. Copying and exporting

**Copy As** (the ⧉ menu in the toolbar, or **Note ▸ Copy As**) puts the whole note on the clipboard as:
**Markdown** (⌥⇧⌘C), **Plain Text**, **Rich Text** (⌃⇧⌘C, for Mail, Pages, or Word), **HTML Source**, or text
formatted for **Slack**, **Notion**, **Jira**, or **LinkedIn**.

In the preview, every code block, table, and section heading has a small **⧉ Copy** link that copies just that
part.

**Export** (File ▸ Export):

| Format | Notes |
| --- | --- |
| **PDF…** (⇧⌘E) | Paginated and styled; tasks, code shading, and right-to-left text included; text stays searchable. |
| **Web Page (HTML)…** | A single self-contained file that opens offline anywhere. |
| **Word Document…** | `.docx`, opens in Word and Pages. |
| **Rich Text (RTF)…** | For TextEdit and older apps. |
| **Image (PNG)…** | The whole note as one long picture. |
| **Markdown…** | A copy of the file. |
| **Export All Notes in Vault** | Every note in the chosen format, keeping the folder structure. |

**Print** with ⌃⌘P. **Share** a note through the share button in the toolbar's ⧉ menu.

## 17. Quick capture

Jot something down from anywhere, without switching to MarkVault: press **⌃⌥Space** in any app, or click the
tray icon in the menu bar. Choose **Note** or **Task**, type, and press ⌘Return.

![Quick capture](images/en/23-quick-capture.jpg)

By default captures are added to an **Inbox** note in your current vault. In Settings ▸ Quick capture you can pick
the vault, the inbox's name, and whether each capture becomes its own note instead.

## 18. Templates and daily notes

- **Today's note (⇧⌘T)** opens (or creates) a note for today in your **Daily** folder.
- **New from Template** (File menu) offers built-in **Meeting** and **Journal** templates plus any notes you put
  in your vault's **Templates** folder (**Create "Templates" Folder** makes it for you). A template called
  *Daily* shapes your daily notes.
- Templates can use placeholders: `{{title}}`, `{{date}}`, `{{time}}`, `{{weekday}}`, and `{{clipboard}}`.

The folder names for daily notes and templates can be changed in Settings ▸ Folders in each vault.

## 19. Working with the rest of your Mac

| Feature | How it works |
| --- | --- |
| **Spotlight** | Your notes appear in Spotlight searches (⌘Space). |
| **Services** | Select text in any app, then the app menu ▸ Services ▸ **MarkVault: New Note from Selection** or **MarkVault: Add to Inbox**. |
| **Shortcuts app** | Actions **Create MarkVault Note**, **Add to MarkVault Inbox**, and **Open Today's Note**, for your own automations or Siri. |
| **Finder tags** | Colour labels you give notes appear as Finder tags. |
| **Dock and Finder** | Drop a Markdown file or folder on MarkVault's Dock icon, or choose MarkVault in **Open With**. |
| **Handoff** | The note you're working on is offered to your other Apple devices. |
| **iCloud Drive, Dropbox, Git** | Notes are plain files, so any sync service works. If a vault is a Git repository, notes show **modified** and **untracked** badges, and **View ▸ Commit Changes…** makes a commit. |

**On-device smart tools** (off by default; turn them on in Settings): **View ▸ Smart Tools** can **Summarize** a
note, **Suggest Tags**, or **Generate Outline**, using only Apple's on-device language technology. Nothing is sent
anywhere.

## 20. Settings

Open with **MarkVault ▸ Settings…** (⌘,).

![Settings](images/en/24-settings.jpg)

| Section | Settings |
| --- | --- |
| **Appearance** | Preview theme (System, Paper, Sepia, Midnight, High Contrast), text size, and the size of the app's own interface text. |
| **Keyboard shortcuts** | Click any shortcut and press new keys to change it. |
| **Git** | Name and email used for commits. |
| **On-device smart tools** | Turn on summaries, tag suggestions, and outlines. |
| **Focus and goals** | What Focus mode keeps bright (*Everything*, *Current paragraph*, or *Current sentence*), daily word goal, default goal for each note. |
| **Writing direction** | Direction for notes that don't set one; digits in right-to-left text. |
| **Preview typography** | Typeface (System, Serif, Naskh, Rounded), line spacing, text width, and your own CSS to restyle the preview. |
| **Quick capture** | The shortcut, which vault captures go to, and whether they go to one inbox note or separate notes. |
| **Folders in each vault** | Names of the daily-notes and templates folders. |
| **Privacy** | *Show images from the web in previews* (off by default; when off, MarkVault never connects to the internet). |

## 21. Keyboard shortcuts

Press **⌘/** in MarkVault for this list at any time. Every shortcut can be changed in Settings.

![Keyboard shortcuts](images/en/18-shortcuts.jpg)

| Action | Shortcut |
| --- | --- |
| New note / New folder | ⌘N / ⇧⌘N |
| Today's note | ⇧⌘T |
| Open vault | ⌘O |
| Save / Save version | ⌘S / ⌥⌘S |
| Quick Open / Command palette | ⌘P / ⇧⌘P |
| Find & Replace | ⌥⌘F |
| Editor / Split / Preview / Live | ⌥⌘1 / ⌥⌘2 / ⌥⌘3 / ⌥⌘4 |
| Cycle writing direction | ⇧⌘D |
| Favorite | ⇧⌘L |
| Bold / Italic / Strikethrough / Highlight | ⌘B / ⌘I / ⇧⌘X / ⇧⌘H |
| Inline code / Insert link / Link to note | ⇧⌘C / ⌘K / ⇧⌘K |
| Heading 1–3 | ⌃⌘1 – ⌃⌘3 |
| Bulleted / Numbered list / Task | ⇧⌘8 / ⇧⌘7 / ⇧⌘9 |
| Quote | ⌘' |
| Indent / Outdent list item | ⌘] / ⌘[ |
| Format table | ⌥⇧⌘T |
| Copy as Markdown / Rich Text | ⌥⇧⌘C / ⌃⇧⌘C |
| Graph / Properties table | ⌥⌘G / ⌥⌘I |
| Focus mode / Reader mode | ⌥⌘↩ / ⌥⌘R |
| Start presentation | ⌥⌘P |
| Export PDF / Print | ⇧⌘E / ⌃⌘P |
| Version history | ⌥⌘Y |
| Close note | ⇧⌘W |
| Quick capture (from any app) | ⌃⌥Space |
| Keyboard shortcuts | ⌘/ |

## 22. Questions and troubleshooting

**Where are my notes stored?** Exactly where you put them: in the folders you opened as vaults. MarkVault only
keeps its own settings, version history, and search index in its container on your Mac.

**Does MarkVault need the internet or an account?** No. It works fully offline and has no accounts and no
tracking. The only optional connection is *Show images from the web in previews*.

**I deleted a note by mistake.** Click **Undo** in the message that appears, or find it in the Trash. Notes changed
by MarkVault can also be restored from **Version History**.

**A note changed on another Mac while I had it open.** Use the banner: **Merge** keeps both sets of changes. Nothing
is lost either way, because both versions go to the version history.

**An image doesn't show.** Run **Link & Asset Doctor**. It finds missing images and suggests the right file.

**The interface is in the wrong language.** MarkVault follows your Mac's language. In System Settings ▸ General ▸
Language & Region ▸ Applications, you can choose a language for MarkVault only.

**A shortcut clashes with another app.** Change it in Settings ▸ Keyboard shortcuts.
