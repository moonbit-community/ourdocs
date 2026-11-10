# Divider blocks

A divider is an atomic leaf with a stable block ID, represented as `Text(id, Divider, [])` in the existing domain tree. It has no text runs or formatting. Browser rendering uses a separator wrapper and a real `<hr>`; the rule has no text or placeholder DOM nodes.

## Creation and editing

Use `/divider` (or the localized Chinese name), or choose Divider in the block menu. An empty block becomes the divider; a populated block remains intact and a divider is inserted after it. In a list, insertion follows the selected item's descendants. A following paragraph is created and receives focus. The operation is one local undo unit.

Typing `---`, `***` or `___` at the start of an otherwise plain paragraph and then pressing Space or Enter creates a divider. Pasted text, code source and active composition do not trigger this shortcut. The shared [Markdown input planner](markdown-input.md) creates a separate conversion undo item; one Undo restores the marker and Space/Enter trigger.

Clicking the rule selects the complete block with a blue outline. Arrow navigation can select it atomically. Backspace or Delete removes the selected rule. Backspace at the start of the following paragraph, or Delete at the end of the preceding paragraph, removes the divider without merging the adjacent text. Typing over a selected divider converts it to a paragraph; Enter creates a paragraph after it. A collapsed insertion at either edge creates a paragraph on that side. Deleting a sole divider leaves an empty paragraph. Read-only mode permits selection and copy but no mutation.

The block rail supports duplication, deletion, keyboard movement and pointer dragging through the existing commands and CRDT order sequence. The drag preview displays a horizontal rule. Neighboring text identities and quote ancestry are retained.

## Selection, clipboard and collaboration

The logical input projection represents an atomic leaf with one U+FFFC unit. This provides two selection boundaries without adding text to the shared state or DOM. Browser ranges map those boundaries around the separator element. CRDT relative anchors map them around its existing marker. Copy exports internal divider structure, `<hr>` in HTML and `---` in plain text; the input projection's object character is not exported as divider source. HTML paste recognizes `<hr>`. Pasting a divider into code produces literal `---` text.

Insertion uses a native marker operation, preserving the reference leaf's characters even after block reordering or joined fragments. If a remote writer concurrently adds text to an empty leaf that becomes a divider, projection exposes the text as a paragraph rather than hiding or deleting it. Subsequent input and relative positions use the text offsets in this fallback.

Dividers require document schema 6 and Hello capability `awareness-v1;block-order-v1;list-v2;code-v1;divider-v1`. Code-only peers remain schema-5 readers and cannot read or overwrite divider documents. The first accepted divider save activates database version 7 inside the content transaction. Startup alone does not upgrade the database; failed saves roll back both activation and content. Stored schemas remain monotonic after deletion or undo. Recovery after activation requires a version-7-capable server and schema-6-capable clients.

## Verification

Run `moon check`, `moon fmt --check`, `moon test` and `moon test --target native editor/core editor/collab editor/sync`. Core and collaboration tests cover creation, shortcuts and exclusions, atomic selection/replacement endpoints, clipboard, undo/redo, moves, duplicate IDs, concurrent text and relative selections. A small exhaustive endpoint test compares 270 replacement combinations against the pure planner in physical and reordered layouts. Backend tests verify old-writer rejection, transactional activation, failure rollback and rejoining.

Start `npm run preview:editor`, then run `npm run test:editor:divider`. The suite supports `OURDOCS_EDITOR_BROWSER=webkit`, `OURDOCS_EDITOR_POLYFILL=1`, `PLAYWRIGHT_CHANNEL=chrome` and `OURDOCS_EDITOR_URL`. Editor CI runs native and compatibility Chromium acceptance and uploads divider captures with code/clipboard evidence. Captures remain under ignored `.preview/editor-divider-*`. The persistence acceptance suite also saves a divider next to code, rejects an old writer, reloads and restarts the native server.
