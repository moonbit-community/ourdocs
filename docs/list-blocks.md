# List blocks

The editor supports bulleted and numbered lists with up to nine levels. Create them through the slash menu (`/bullet`, `/number`, or localized search), the block/Turn into menu, or Ctrl/Cmd+Shift+8 and Ctrl/Cmd+Shift+7. Keyboard conversion applies to selected text leaves and retains their existing depth. Menus convert one block at a time. Typing `-`, `*`, `+`, `1.`, `a.`, or `i.` followed by Space at the end of an otherwise empty paragraph creates a list and removes the literal prefix; undo restores the prefix and triggering Space. Rules are shared with [Markdown input shortcuts](markdown-input.md).

## Editing behavior

| Gesture | Result |
| --- | --- |
| Tab | Nest the current or selected list items and their descendants under the preceding item; the first item cannot create an orphan level |
| Shift+Tab | Promote the current or selected list items and their descendants one level; a top-level item becomes a paragraph |
| Enter | Split or continue the item at the current level, including from an empty item. Existing children follow the new item. |
| Shift+Enter | Insert a soft line break within the same item, without another marker |
| Backspace at the item start | Join a nonempty item to the immediately preceding item of the same depth and list type. Remove an empty middle item and return the caret to the preceding item. Turn an empty item at the end of the entire list into a paragraph in place. Use Shift+Tab to outdent. |
| Ctrl/Cmd+Shift+7 or 8 | Convert the selected leaves to numbered or bulleted items while retaining their levels |
| Alt+Shift+ArrowUp/Down | Move the focused item and its descendants past the preceding/following sibling |

Indentation is one local undo item. Multi-item selections exclude an item whose start is exactly the selection's end. A blocked indent or an indent beyond level nine leaves the whole selection unchanged. The list block menu shows a shortcut tip and offers Indent and Outdent for pointer and touch users. Read-only and composition state prevent structural mutation.

Parent duplication, deletion and sorting include all contiguous descendants. Duplication assigns fresh identities while retaining rich runs and relative levels. Moving a subtree retains existing identities, adopts the destination quote ancestry and adjusts the root to the destination item's level. A drop inside the source's own descendants is rejected. Existing block actions remain available for flat items.

Ordered markers cycle through decimal, lowercase letters and lowercase Roman numerals (`1.`, `a.`, `i.`). Unordered markers cycle through solid circles, hollow circles and squares. Native `ol`, `ul` and `li` elements provide the actual markers; each list item owns a separate content element so caret geometry never counts descendant text. Nested lists can mix ordered and unordered items. A paragraph, a change of kind at the same level, or a quote boundary splits a list group; each resulting ordered group starts at 1. Wrapped lines align with their item's text, including on narrow screens.

The list item block menu offers **Open content area** to create its content area or return to the existing one.

Rich runs, links, quote membership, UTF-16 selection, local undo/redo and remote input use the existing command pipeline. [Structured clipboard](clipboard.md) preserves selected list hierarchy and rich runs for internal/HTML interchange; plain-text export includes readable markers and indentation. Task checkboxes build on these rules; see [to-do list items](todo-lists.md). Custom start numbers and mobile keyboard certification remain outside this feature.

## Model and shared state

List leaves use `BulletedList`, `NumberedList`, or `NestedList(ordered, depth)` with depth 1 through 8. Flat kinds represent depth zero. List grouping is derived from contiguous leaves rather than separate shared container identities. The existing `block-kind` marker attribute uses integer 4 for bulleted items and 5 for numbered items; an independent `list-depth` integer preserves concurrent type and indentation changes. Subtree moves use one ordering intention containing the existing identities; they never recreate shared text characters.

A read-only projection resolves missing parents and depth gaps after concurrent deletion or moves. It does not emit normalization writes on import or render. When a later local structural command edits such a list run, the adapter materializes its currently visible depths in that command's transaction before applying the requested change. This prevents hidden historical depths from swallowing an indent and keeps the repair in the same local undo item. Untouched runs retain their history. Automatic yrs formatting cleanup is disabled because deleting a rich list and undoing it remotely must retain the formatting boundaries needed by the undo update.

Flat lists require editor schema 3; nested lists require schema 4. Order-only documents remain schema 2, and ordinary documents remain schema 1 until a newer feature is used. Durable document versions never decrease after undo or removal. Current clients and servers confirm `awareness-v1;block-order-v1;list-v2` before exchanging content. The server recognizes `list-v1` peers for schemas 1 through 3 and order-only peers for schemas 1 and 2. It closes insufficient readers before broadcasting newer content and rejects incompatible handshakes, updates and snapshots. A cached new page refuses a server that does not confirm the current capability.

## Persistence and recovery

The first accepted flat-list save activates database version 4. The first accepted nested-list save activates version 5, broadening `document_states.schema_version` to 1 through 4 in the same transaction as the canonical content save. Bytes, revisions, timestamps, sessions and foreign keys survive the migration. Failed or rejected saves roll back content and activation together. Ordinary startup of an existing database does not activate these features. `backend/migrations/004_lists.sql` and `005_nested_lists.sql` provide equivalent administrative migrations.

After nesting activates version 5, recovery requires a version-5-capable server. Older servers refuse the database; automatic deployment rollback preserves the live database and cannot undo feature activation. Retain a compatible recovery release or deliberately select a consistent backup, accounting for later writes. See [deployment recovery](deployment.md).

## Verification

Core and collaboration tests cover multi-item indentation, depth bounds, mixed kinds, rich splits, empty-item continuation and Backspace, read-only/composition guards, subtree operations, concurrent type/text edits, orphan repair, and local/remote undo. Store tests cover activation, rollback, metadata preservation and legacy-writer rejection. Realtime acceptance covers two-user delivery, isolation of older readers, snapshot rejection and restart/reload recovery.

Run `npm run test:editor:lists` and `npm run test:editor:nested-lists`. Both accept `OURDOCS_EDITOR_BROWSER=webkit`, `OURDOCS_EDITOR_POLYFILL=1`, `PLAYWRIGHT_CHANNEL=chrome` and `OURDOCS_EDITOR_URL`. The Editor CI matrix runs both suites in Chromium native and compatibility input modes. Nested acceptance exercises keyboard and menu indentation, three marker levels, wrapped CJK/emoji content, navigation, soft breaks, subtree actions, same-level continuation, Markdown prefixes and narrow-screen layout. Captures stay under ignored `.preview/editor-nested-lists-*` and are included in CI evidence.

## To-do items

[To-do list items](todo-lists.md) share the list hierarchy and structural editing rules, with independent per-item completion, native checkbox controls, and reversible `[ ]` and `[x]` shortcuts.
