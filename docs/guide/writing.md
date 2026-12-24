---
description: Markdown, lists, links, code blocks, folding and pasting.
---

# Writing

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

## Lists

Return starts the next item, and Return on an empty item ends the list. Tab and ⇧Tab change the indent. ⌘L turns a line into a bullet, then a checkbox, then a checked one.

## Links

⌘-click opens a link. To make one, select some words and paste a web address over them.

## Code blocks

Add a language after the opening backticks, such as ` ```swift `. Without one, Nibble tries to work it out. It knows Swift, JavaScript, TypeScript, Python, shell, JSON, Go, Rust, Java, Kotlin, C, C++, HTML, CSS, SQL, Ruby and YAML.

## Copy a block

Move the pointer over a code block or quote and click its copy button. The copy leaves out the Markdown symbols.

## Fold

Click the arrow beside a heading, or beside a list item that has items under it. Long code blocks and quotes are shortened until you choose to show more.

## Paste

⌘V keeps formatting from web pages and other apps by turning it into Markdown. ⇧⌘V pastes plain text only. Images are not kept.
