# Nibble user guide

- [Start here](#start-here)
- [Notes and folders](#notes-and-folders)
- [Writing](#writing)
- [Columns](#columns)
- [Menu bar](#menu-bar)
- [Workspaces](#workspaces)
- [Keyboard shortcuts](#keyboard-shortcuts)
- [Settings](#settings)
- [Where your notes are saved](#where-your-notes-are-saved)
- [If something goes wrong](#if-something-goes-wrong)

## Start here

1. Open Nibble and choose a folder for your notes. It can be new, or one that already has Markdown (`.md`) files in it.
2. Press ⌘N and start typing. The first line is the note's title.

Nibble saves as you type. There is no Save command.

## Notes and folders

- **New note:** ⌘N. It goes into the folder selected in the sidebar.
- **New folder:** ⌥⌘N.
- **Rename, move, pin or trash:** right-click a note. Pinned notes stay at the top of the list.
- **Sort:** use the arrows above the list to sort by title, date created or date edited.
- **Search:** type in the search field. It looks through the titles and text of the whole workspace, and ignores capitals and accents.
- **Open in a new window:** ⌘-click the note.
- **Focus mode:** ⌃⌘F hides the sidebar. Press Esc to leave.

**Trash:** deleted notes and folders stay in Trash until you empty it. Restore puts an item back where it was. Emptying the Trash can't be undone.

## Writing

Type Markdown, or use the shortcuts. Symbols such as `**` hide when the cursor is somewhere else, and come back when you return to edit.

| You type | You get |
| --- | --- |
| `# Heading` to `###### Heading` | Headings, largest to smallest |
| `**bold**` or `__bold__` | Bold |
| `*italic*` or `_italic_` | Italic |
| `~~gone~~` | Strikethrough |
| `- item` | Bulleted list |
| `1. item` | Numbered list, which renumbers itself |
| `- [ ] task` or `[] task` | Checkbox |
| `> text`, or `/quote` and a space | Quote |
| `` `code` `` | Code within a line |
| ` ``` `, or `/code` and Return | Code block |
| `[text](https://example.com)` | Link |
| `---` | Divider line |

**Lists:** Return starts the next item, and Return on an empty item ends the list. Tab and ⇧Tab change the indent. ⌘L turns a line into a bullet, then a checkbox, then a checked one.

**Links:** ⌘-click opens a link. To make one, select some words and paste a web address over them.

**Code blocks:** add a language after the opening backticks, such as ` ```swift `. Without one, Nibble tries to work it out. It knows Swift, JavaScript, TypeScript, Python, shell, JSON, Go, Rust, Java, Kotlin, C, C++, HTML, CSS, SQL, Ruby and YAML.

**Copy a block:** move the pointer over a code block or quote and click its copy button. The copy leaves out the Markdown symbols.

**Fold:** click the arrow beside a heading, or beside a list item that has items under it. Long code blocks and quotes are shortened until you choose to show more.

**Paste:** ⌘V keeps formatting from web pages and other apps by turning it into Markdown. ⇧⌘V pastes plain text only. Images are not kept.

## Columns

A note can have up to four columns under one title.

- **Split at the cursor:** `⌥⌘\`. The text after the cursor moves to a new column.
- **Add an empty column:** click Add Column in the toolbar.
- **Move between columns:** ⌃⌥→ and ⌃⌥←.
- **Remove a column:** choose Format → Remove Column. Its text joins the column beside it.

In a narrow window, and in the menu bar popover, columns are stacked.

## Menu bar

Click the Nibble icon in the menu bar to see up to 50 recent notes, or to start a new one. Use ↑, ↓ and Return to open a note, and ⌘[ to go back to the list. Changes appear in the main window right away.

Turn on **Open at Login** in Settings to have it ready whenever you start your Mac.

## Workspaces

A workspace is a folder of notes. Click the workspace name at the top of the sidebar to switch, add, reorder or remove one, or to change its color. ⌘1 to ⌘9 switch between the first nine.

Removing a workspace only takes it out of Nibble. The folder and its notes stay on your disk.

## Keyboard shortcuts

You can change any of these in Settings → Shortcuts.

| Command | Shortcut |
| --- | --- |
| New Note | ⌘N |
| New Folder | ⌥⌘N |
| New Window | ⇧⌘N |
| Open Main Window | ⌘0 |
| Focus Mode | ⌃⌘F |
| Back to Notes (menu bar) | ⌘[ |
| Bold | ⌘B |
| Italic | ⌘I |
| Strikethrough | ⇧⌘X |
| Link | ⌘K |
| Checkbox | ⌘L |
| Code Block | ⌥⌘C |
| Quote | ⌘' |
| Copy Block | ⌥⇧⌘C |
| Paste as Plain Text | ⇧⌘V |
| Add Column | `⌥⌘\` |
| Remove Column | None |
| Next Column | ⌃⌥→ |
| Previous Column | ⌃⌥← |

## Settings

Press ⌘, to open Settings.

- **General:** font, text size, title size, line width, tab size, light or dark theme, background colors, and Open at Login.
- **Workspaces:** the color of each workspace.
- **Shortcuts:** the keys for each command.

## Where your notes are saved

Each note is one Markdown file in your workspace folder. Its name has the date and time it was created, a short code, and the title:

```text
20261219-143205-7f3a Groceries.md
```

When you change the title, the file is renamed to match. Files you add yourself keep their names until you change their title in Nibble.

You can edit the files in other apps, and Nibble picks up the changes. Columns are separated by a line that says `<!-- column -->`.

Two hidden folders sit beside your notes:

- `.trash` holds deleted notes until you empty the Trash.
- `.nibble` remembers pinned notes and folded sections.

**Back up** by copying the whole workspace folder. Nibble doesn't make backups or sync notes itself.

## If something goes wrong

**"This file isn't UTF-8 text"**
The file uses an older text format, so Nibble opens it for reading only, to avoid damaging it. Convert it to UTF-8 in another editor to make changes.

**"Not saved"**
Nibble couldn't write the file. The message gives the reason, such as a folder you don't have permission to change. Nibble keeps trying, so leave it open until the message goes away.

**The same note appears twice**
It changed in Nibble and in another app at the same time, so Nibble kept both versions. Right-click each one and choose Show in Finder: the other app's version has "conflict" in its file name. Copy over anything you need, then trash the extra one.

**A note is missing from the list**
Nibble lists only files ending in `.md`. It skips hidden files and links (symlinks) to files or folders elsewhere.

**macOS won't open the app**
A copy that wasn't approved by Apple is blocked on other Macs. If you trust where it came from, try to open it once, then go to System Settings → Privacy & Security and choose Open Anyway.
