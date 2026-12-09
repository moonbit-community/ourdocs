# Structured clipboard

Copy, cut and paste operate on the editor's logical selection. The browser DOM is a view, not the source of copied content. `Snapshot.fragment()` slices the domain document into a versioned `Fragment`, including text runs, supported block kinds, relative list depths and quote containers. Backward selections and UTF-16 boundaries use the same point mapping as ordinary edits.

## Formats and interchange

Copy writes three representations during the native clipboard event. Copying a selection with images can then enrich the HTML with embedded PNGs.

| Format | Content |
| --- | --- |
| `application/x-ourdocs-fragment+json` | Version 1 domain fragment with open/closed edge information and fragment-local identities |
| `text/html` | Semantic paragraphs, headings, lists, quotes, formatted text, tables and embedded images. The `ace-table` class lets Feishu Docs paste editable document tables. |
| `text/plain` | Readable text with list numbers, indentation and quote prefixes; soft lines retain their continuation indentation |

The custom format is optional: browsers and intervening applications may remove it. Paste tries a valid supported internal fragment first, then HTML, then plain text. Our HTML representation also records slice edges in `data-ourdocs-fragment`, `data-open-start` and `data-open-end`; whitespace preservation uses `white-space:pre-wrap`. Ordinary HTML remains useful if a third party removes these attributes, but exact partial-block boundaries then depend on the remaining markup. No CRDT updates, source document identifiers, authorization data or remote history are placed on the clipboard.

List content paragraphs export as continuation lines within their parent list item. Marked wrappers let OurDocs rebuild the original paragraphs and rich child blocks when only HTML is available. Feishu preserves the continuation lines and nested lists, and promotes embedded tables and images to separate document blocks. Todo dates export as readable text with the original time zone for timed deadlines. OurDocs restores the deadline from the HTML metadata. Feishu shows it in the checklist item's text.

Outer tables paste into Feishu as editable document tables, including merged cells and rich cell content. An inner table exports its rows as grouped content within the containing cell so Feishu retains their contents. OurDocs reconstructs the nested grid, spans, and column widths from the HTML markers.

Clipboard HTML uses Feishu-compatible CSS values for all 15 text highlights, including translucent swatches. OurDocs keeps the semantic color keys for its own round trips and recognizes the corresponding CSS values when those keys are absent.

Only selected content is copied. Selecting a parent's text does not implicitly copy unselected descendants. Selected list runs are rebased so that a copied child does not require an absent parent. A partially selected quote container is opened; a wholly selected quote retains its container. Fragment IDs describe local topology and are replaced by destination IDs when pasted. Existing target text keeps its own identity.

## Insertion behavior

`PasteFragment` is a pure core command. It plans one text replacement plus scoped block-kind, list-depth, quote-path and inline-format operations; the collaboration adapter commits them in one yrs transaction. It never reconstructs the entire shared document. Unselected prefix/suffix characters and unrelated blocks survive, including after block reordering. Before a local structural edit, the adapter materializes projection-derived quote paths only in affected historical quote roots. This preserves visible quote fragments when a splice removes their gap or a moved block adopts a fragment's ancestry. These repairs share the edit's undo transaction; remote import and rendering remain read-only, ordinary inline edits leave the paths alone, and undo restores the original history. Undo removes the local paste while preserving concurrent remote input; redo and exported updates retain the structure.

- A single fragment with an open edge inserts inline, retaining the destination block kind and quote ancestry.
- Closed block edges create a boundary when surrounding text exists. Open edges join adjacent destination text. Pasting into an empty paragraph consumes that paragraph rather than creating padding blocks.
- List depths are relative to the copied list root. Pasting into a list adopts the destination depth, bounded by the existing nine-level limit. Normal list projection resolves the final hierarchy.
- The caret lands after the inserted fragment and before a surviving suffix block. Source marks affect only inserted characters; the prefix and suffix keep their own marks.
- The model stores a soft break as one U+2028 code unit. Rendering maps it to one LF code unit, preserving DOM offsets while making CSS create a visual line break. A trailing placeholder BR exposes the final empty visual row without adding a model character.
- Paste-as-plain-text bypasses both rich formats, retains destination typing marks and uses the existing multiline replacement semantics. It does not trigger [Markdown typing rules](markdown-input.md), including block prefixes or closing inline markers.
- Cut exports the fragment before deleting the selected range. If writing a standard clipboard format throws or the selection exceeds the copy limits, cut leaves the selection intact. Read-only editors permit copy, while cut and paste cannot mutate. Composition blocks structural clipboard mutation.

The browser's paste-as-plain-text shortcut is recognized by physical `KeyV` as well as the logical key, including macOS Option-modified input. The browser still owns invoking the clipboard operation; the editor does not read the clipboard asynchronously or install global interception for ordinary form controls.

## Object selection controls

Selections containing only atomic blocks use clipboard controls plus a direct Delete action. Delete applies the same selected-range command as Backspace, retaining an empty paragraph when the source container loses its final child. One undo restores the selected objects. Selecting a single object also exposes More actions, which opens the shared block menu for that selected identity. Duplication, structural movement, and sibling insertion remain in that menu; no action uses an unrelated hover target. Text and source-code selections keep their own applicable controls.

## Image files

When the host enables image attachments, native paste and the text selection toolbar also accept clipboard image files through the existing authenticated image-upload controller. Internal rich fragments retain priority, and code/plain-text paste keeps its text alternative. The insertion intent uses captured relative selection anchors, and local previews are not serialized into clipboard fragments or document state. See [Images](images.md#clipboard-images-and-local-previews) for formats, limits, progress, and URL lifetime.

Rich HTML can place clipboard image files, embedded image bytes, and remotely hosted images inside prose, tables, or list content. The server imports HTTPS images into the destination document's private attachments. The source must allow unauthenticated reads. When a source is unavailable, the image description remains in place and the surrounding blocks still paste.

## HTML import boundary

Browser interop parses HTML in an inert template and serializes a bounded tree. MoonBit owns tag semantics, whitespace handling, mark whitelists, fragment validation and insertion. Imported HTML is never mounted as editor content.

Feishu Docs HTML preserves checked tasks, lists with nested content, table spans, and supported widths and alignments. The importer reads visible HTML and drops the accompanying Feishu record payload.

Word clipboard HTML can store numbered and bulleted lists as styled paragraphs. The importer uses Word list definitions or marker text to rebuild the list, including nested levels and associated continuation paragraphs. It keeps common emphasis and Word's standard yellow highlight. Images can use embedded bytes, public HTTPS URLs, or accompanying clipboard files. A Word image that refers only to a local file keeps its description in place.

Standard rich HTML carries merged cells, column widths and cell alignment across editors. Import can use explicit column or cell widths, including percentages when the table has an absolute width. Export includes standard widths, borders and alignment alongside the editable Feishu table marker. Semantic lists, headings, links and inline marks remain available to desktop and web document editors.

Supported semantics are paragraphs, heading levels 1–3, mixed nested lists, quotes, code blocks, dividers, bold, italic, inline code, safe HTTP/HTTPS/mailto links and soft line breaks. Higher headings map to level 3. `<hr>` imports an atomic [divider](dividers.md) and exports as `---` in plain text. `<pre>` imports a code block and preserves literal whitespace and LF; recognized `language-*` classes on its `<code>` child select the language. A limited set of inline weight/style/whitespace hints helps with document-generated wrappers; arbitrary styling and event attributes are discarded. Block detection traverses wrappers, so a list inside `span`/`b` still retains its block boundary. Empty paragraphs, list items and headings remain explicit. Tables import as native grid blocks with bounded spans; nested lists, quotes and paragraphs in cells retain their order, marks and soft-line boundaries. Internal fragments preserve widths, styles and merges. See [Document tables](tables.md). Images retain their alt text. Scripts, styles, frames, embedded objects, SVG/math and form controls are ignored. Content following a child list is preserved after that child list instead of moving in front of it.

Incoming formats have a standard limit of 1,048,576 UTF-16 code units. With image attachments enabled, rich HTML paste accepts up to 33,554,432 UTF-16 code units and imports at most 16 images. Copy requires a valid fragment and plain-text output within the standard bound; over-limit JSON or HTML representations are omitted. DOM import permits at most 20,000 nodes and depth 64; internal JSON is checked for bounded depth/node count before typed decoding. A valid domain fragment has at most 10,000 text leaves, 32 quote levels and the existing list-depth/link constraints. Invalid or unsupported rich content falls back to a valid lower-priority format. If no usable format exists, paste leaves the selection unchanged.

Inline strikethrough imports from `<s>`, `<del>`, `<strike>` and CSS `line-through`, and exports as `<s>` in clipboard HTML.

This is interoperability for supported editor semantics, not a lossless importer for Word, Notion, Feishu or arbitrary HTML. Image sources, custom list start values and unsupported formatting remain subject to their import rules. Prose uses its existing supported schema; pasted code requires the [code-block schema and capability](code-blocks.md#persistence-and-compatibility).

## Verification

Run `npm run test:editor:clipboard`. `OURDOCS_EDITOR_URL`, `OURDOCS_EDITOR_BROWSER=webkit`, `OURDOCS_EDITOR_POLYFILL=1` and `PLAYWRIGHT_CHANNEL=chrome` follow the existing editor test conventions. The Editor CI matrix includes the suite in native and compatibility Chromium input modes, and uploads its result/failure evidence from ignored `.preview/editor-clipboard-*` directories.

Core tests cover slicing, serialization, validation and boundary behavior. Collaboration tests compare the pure command plan with committed shared state across open edges, quote ancestry and reordered ranges, including undo/redo, rejoining and concurrent suffix input. Browser acceptance covers internal and HTML-only round trips, nested lists, marks, empty blocks, UTF-16 content, cut, plain-text paste, read-only behavior, unsupported HTML and resource limits. Chromium acceptance also exercises trusted keyboard copy/cut/paste through the real browser clipboard across independent documents and into an ordinary textarea. On macOS, Playwright omits the plain-paste command mapping; that assertion supplies Chromium's native `pasteAndMatchStyle` command with its real key event. Synthetic clipboard events alone are not treated as system clipboard certification. Realtime acceptance covers peer delivery and full server restart/reload recovery.
