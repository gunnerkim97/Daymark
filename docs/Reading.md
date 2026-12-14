# Reading notes and answers

[Agents](Agents.md) and [Library](Library.md) share a native reader. Saved [Research](Research.md) answers use it in Library. A saved quote appears in a highlighted block. Source numbers stay beside the titles, with the website beneath each title. Reading a source inside Research still uses the original selectable text so a highlight points to an exact passage.

## Reading controls

- **Show source** displays the original stored text. **Show formatted text** returns to the reading view. Plain paragraphs without formatting do not need a switch. You can select individual paragraphs in either view.
- **Copy source** copies the entire original text, including pages outside the current view. **Copy code** copies the contents of one fenced block, including indentation and original line endings. The arrow button switches between wrapped code and full lines with horizontal scrolling.
- When a comparison table gets too wide, each row becomes a set of labeled fields. Numbered steps, checked items and unchecked items are read-only. In a completed agent run linked to a task, use **Save as → Task steps** to review suggested changes.
- In Library, a uniquely resolved `[[note title]]` opens the linked note. Select a website link in the document to review the actual address and host, copy the address or open it in your browser. The reader accepts HTTP and HTTPS addresses up to 4,096 UTF-8 bytes without embedded credentials. Inline images, page scripts and custom URL actions are inactive. Review the original text before using any commands it contains.

## Formatting support

Use one to six heading marks followed by a space, blank lines between paragraphs and `>` for quotations. Lists accept numbered and simple unordered markers, including `- [ ]` and `- [x]`. Inline emphasis, bold, code and `==highlighted text==` are supported. Fenced code can use backticks or tildes. A pipe table requires matching heading and separator rows with at least three hyphens per separator cell. The reader accepts two to twelve columns. Full HTML and advanced Markdown extensions are outside the supported set.

Documents above 128 KiB, 4,096 lines, 240 blocks or 384 table cells open as paged plain text. The page buttons move through the source without splitting a character. Individual passages of 16 KiB or more, or those with unusually dense markup, use literal inline text. Formatting and pagination do not change the stored text or the source sent to an agent.
