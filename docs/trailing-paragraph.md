# Continue writing below a document

Click or tap the empty writing area below the document to continue in a top-level paragraph. When the document ends in a nonempty paragraph, heading, list, quote, code block or divider, EnsureTrailingParagraph appends one empty root paragraph and moves the local caret into it. It inserts a structural marker through the existing collaboration adapter rather than simulating Enter or replacing the preceding block's text. Existing source, marks, identities and container ancestry remain intact.

An existing empty root paragraph is reused. Reusing it only changes local selection and clears typing marks; it emits no shared operation, save update or undo item. Whitespace-only paragraphs are authored content and are not reused. A paragraph inside a quote is not a root paragraph, so the action appends outside the entire quote.

The browser renders a virtual trailing line with a localized hint when no reusable paragraph exists. It has no block identity, source text or persisted state. Hovering reveals the hint without modifying the document. The placeholder disappears when a real empty root paragraph is available. The writing area stays reachable after long documents without requiring a permanent empty document block.

Only an unmodified primary click/tap that begins and ends below the final root container within the content column activates the command. The mouse gesture commits on release, with a four-pixel movement tolerance. Dragging into or out of the area, canceled capture, focus loss, modifier-assisted selection, right-click, read-only mode and composition do not append. Text-line side space, the left gutter and gaps inside the document retain their selection behavior. Click height never determines the number of inserted blocks.

Appending is one local undo item. Repeated clicks reuse the resulting paragraph. Concurrent remote changes remain CRDT edits, survive local undo, and persist across exported-state reload. If another edit has added text outside the creation item's local insertions, undo consumes that creation item while retaining the now-authored paragraph. An empty paragraph still undoes/redoes normally, as does an explicitly grouped local creation-and-typing action. Independent simultaneous appends on disconnected peers may create distinct paragraphs; the command does not remove a peer's independently authored block.

The browser adapter only decides whether the pointer gesture hit the trailing area. MoonBit owns the document command, root placement, identity allocation, mark reset and reuse policy. New root markers are inserted at the physical beginning and positioned through the existing block-order CRDT, so a peer's concurrent insertion at the previous text tail stays in its source block. This uses existing block-order reader capability (schema 2 for otherwise plain documents); it introduces no new schema or backend migration.

## Verification

The test:editor:trailing npm script covers real mouse/touch gestures, all existing final block families, nested quotes and lists, empty code, exact source preservation, caret/input ownership, reuse, undo/redo, peer convergence, range dragging, modifier clicks, cancellation, read-only/composition and localized desktop/narrow layouts. It accepts the same browser and compatibility switches as other editor suites and runs in both Chromium input modes in Editor CI. Captures and result JSON stay under ignored .preview/editor-trailing-*.

Core tests cover every final block kind, root placement, zero-operation reuse, typing marks and editing gates. Collaboration tests exercise quoted/reordered storage, remote edits, undo/redo, state-vector stability on focus and exported-state reload.
