# Markdown input shortcuts

The editor converts completed Markdown input into existing domain block kinds and inline marks. These are typing shortcuts, not a Markdown document parser or clipboard importer. Existing CRDT, persistence and schema contracts remain authoritative.

## Supported rules

| Typed input | Trigger | Result |
| --- | --- | --- |
| `#`, `##`, `###`, `####` at the start of a paragraph or heading | Space | Heading levels 1–4 |
| `[ ]` or `[x]` at the start of a paragraph, heading, or ordinary list item | Space | Unchecked or checked to-do item |
| `>` at the start of a paragraph | Space | One quote level around the paragraph |
| `-`, `*`, `+` at the start of a paragraph | Space | Bulleted list |
| `1.`, `a.`, `i.` at the start of a paragraph | Space | Numbered list, retaining the existing alphabetic-prefix aliases |
| Three backticks, optionally followed by a supported language | Enter | Code block |
| `---`, `***`, `___` as the whole paragraph | Space or Enter | Divider followed by a paragraph |
| `**text**` or `__text__` | Last marker character | Bold |
| `*text*` or `_text_` | Last marker character | Italic |
| `~~text~~` | Second closing tilde | Strikethrough |
| `$x^2$` | Closing dollar sign | Inline formula stored as TeX |
| A single backtick on either side of text | Closing backtick | Inline code |
| Two adjacent backticks after text on the same line | Second backtick | Empty inline code with the caret inside |
| `[text](URL)` | Closing parenthesis | Link with the existing safe-URL policy |

Block rules match the complete prefix before the input point. Heading, list, quote, and to-do conversions can retain an existing suffix. Fences and dividers require the entire paragraph to contain the marker. Quotes add one level and retain surrounding ancestry, bounded by the existing 32-level limit. Enter after conversion follows each existing block's editing rules.

Supported fence names are `text`, `moonbit`, `javascript`, `typescript`, `python`, `json` and `bash`; aliases include `txt`, `plain`, `mbt`, `js`, `ts`, `py`, `sh` and `shell`. An empty fence selects plain text. Unknown languages remain literal prose rather than silently selecting an unrelated grammar. Fence-created code uses the existing incremental syntax worker.

Inline recognition is conservative. It examines at most the current line's preceding 4,096 UTF-16 units, requires a completed one-character input at a collapsed range, and preserves surrounding text and existing marks. A pair of backticks at the start of a line stays literal so it can continue as a fence at the start of a paragraph. Other empty, edge-whitespace, escaped or ambiguous marker runs remain literal. Emphasis and nonempty code opening markers must follow a text boundary such as whitespace or punctuation; snake_case and markers inside words do not autoformat. Inline formulas use one dollar sign on each side and require nonempty, non-whitespace TeX. Existing inline-code, math and link ranges are excluded from other shortcuts. Link URLs must use the existing HTTP, HTTPS or mailto schemes; whitespace and parenthesized URLs are left literal in this first shortcut implementation. Nested formatting may complete from the inside out, preserving marks already present in the inner text.

The editor stores the TeX source with a `Math` mark. The writing surface keeps that source editable and shows its dollar delimiters as visual markers. Read-only views render it with KaTeX and include MathML for assistive technology. KaTeX's inline metrics participate in the browser's natural line layout, so taller formulas can increase the line height.

## Input boundaries

Only `Insert` and the browser's `InputText(start, end, text)` are eligible for shortcuts. `Replace`, `PasteText`, `PasteFragment`, imported remote updates and structural commands retain literal semantics. Clipboard content and pasted trigger characters do not run Markdown rules. Code blocks, atomic dividers, active composition, read-only input and replacement of a nonempty selection do not trigger automatic conversion. IME commits are not rescanned after composition.

The browser forwards input to MoonBit; it does not parse Markdown or manipulate syntax DOM nodes. A browser-reported caret is applied only if input retained its literal length, preventing old offsets from overriding a converted selection. The math mark is stored through the existing collaborative run attributes and remains compatible with documents that predate formulas. Formula documents advertise reader schema 14 so clients that do not understand math marks cannot overwrite them. Creating a code block or divider still activates that feature's existing reader requirements.

## Undo and collaboration

`State.input_steps()` plans literal insertion first, then an optional conversion. `State.apply()` combines those operation lists for pure-model consumers. The collaboration adapter commits the stages as two CRDT undo items while publishing only the final editor view for the input event. No document snapshot replaces shared history.

One Undo after conversion restores the complete Markdown source, including the trigger character. For example, undoing bold restores `**text**`; undoing a heading restores `## `; undoing a fence restores its language text and the entered newline. A second Undo removes the triggering input. Redo restores the same converted content and stable block identities. Explicitly grouped programmatic commands retain their caller-requested grouping. Undo does not immediately rerun the shortcut. Local undo preserves concurrent remote text and each peer's separate history.

Conversions remove only syntax markers, retain unmatched prefix/suffix characters and restore a collapsed caret at the resulting content. Automatic inline formatting does not carry its new mark into following input; unrelated typing marks remain intact. The empty inline code shortcut places the caret inside the new element so the next input fills it. Undo restores the two backticks and Redo reopens the empty element. The empty element belongs to the local editing session until it contains text. Native atom widths count in formatting offsets so a rule after a divider colors exactly the intended text.

## Verification

Run `moon check`, `moon fmt --check`, `moon test` and `moon test --target native editor/core editor/collab editor/sync`. The core and collaboration suites cover headings, nested quotes, all fence languages/aliases, emphasis, code, formulas, links, Unicode, bounded scanning, escapes, malformed/unsafe syntax, suffix preservation, inline marks after atomic blocks, literal paste/replacement/composition, one-step source restoration, redo, reordered blocks and concurrent remote edits.

Start `npm run preview:editor`, then run `npm run test:editor:markdown`. The suite supports `OURDOCS_EDITOR_BROWSER=webkit`, `OURDOCS_EDITOR_POLYFILL=1`, `PLAYWRIGHT_CHANNEL=chrome` and `OURDOCS_EDITOR_URL`. Editor CI includes native and compatibility input modes and uploads desktop/narrow captures under the existing code/clipboard evidence cohort. Local evidence remains in ignored `.preview/editor-markdown-*`. Persistence acceptance additionally types a heading and bold text, saves and reloads their native structure.
