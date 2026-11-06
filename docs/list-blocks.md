# List blocks

The editor supports flat bulleted and numbered list items. Create them from the slash menu (`/bullet`, `/number`, or localized search), the existing block/Turn into menu, or Ctrl/Cmd+Shift+8 and Ctrl/Cmd+Shift+7. Keyboard conversion applies to the selected text leaves. The menus keep their existing per-block conversion behavior.

## Editing behavior

- Enter splits a nonempty item into another item of the same kind. Rich runs, the original first-item ID, and quote ancestry survive the split. Multiline paste continues that list kind.
- Enter on an empty item converts it to a paragraph without inserting another block. Within a quote, the first Enter exits the list; another Enter can exit the quote.
- Backspace at the beginning of an item converts that item to a paragraph without deleting its text or joining the preceding item. Forward deletion across a separator still joins text into the first item's identity and kind.
- Inline marks, links, selection, composition, local undo/redo, duplication, deletion, and drag/keyboard block sorting use the existing block commands. Moving an item retains its list kind and adopts the destination's quote ancestry.
- Adjacent items of the same kind and quote parent render in one native `ul` or `ol`, with native `li` children and computed markers. A paragraph, another list kind, or a quote boundary splits the group. Converting or moving the separator can join groups again. Numbering restarts at 1 for each resulting ordered group.

Markers are not stored as typed text and are omitted from the existing plain-text clipboard format. Text wrapping aligns to the item content, while block controls leave room for the marker gutter on desktop and narrow layouts. This increment does not add nested lists, Tab indentation, task checkboxes, custom start numbers, or Markdown-prefix conversion.

## Model and shared state

List items are `Block::Text(id, BulletedList | NumberedList, runs)` leaves. Their stable identities, UTF-16 points and relative anchors use the same CRDT characters as paragraphs. Rendering groups adjacent items without introducing shared list-container identities or normalization writes. Existing quote containers can contain lists.

The existing `block-kind` marker attribute adds integer 4 for bulleted items and 5 for numbered items. Both physical and logically reordered split paths retain the list kind. List use requires editor schema 3. Order-only documents remain schema 2, and ordinary documents remain schema 1 until a newer feature is actually used. The durable schema version never decreases after undo or removal.

The client and server confirm `awareness-v1;block-order-v1;list-v1` before the new client sends updates. The server still recognizes legacy awareness-only and order-only peers for compatible documents. It closes peers whose declared schema is too old before broadcasting list state, rejects incompatible handshakes and snapshot writes, and rejects list updates from clients declaring an older schema. A cached new page refuses an older server that does not confirm list support.

## Persistence and recovery

The first accepted list save activates database version 4 in the same transaction as the canonical state update. The migration broadens `document_states.schema_version` to 1, 2 or 3 while preserving bytes, revisions, timestamps, sessions and foreign keys. Failed or rejected saves roll back both content and activation. Existing database startup does not activate list storage. `backend/migrations/004_lists.sql` is the equivalent administrative migration.

After activation, recovery requires a version-4-capable server. Older servers refuse the database; automatic deployment rollback preserves the live database and cannot undo this feature activation. Retain a compatible recovery release or deliberately select a consistent backup, accounting for later writes. See [deployment recovery](deployment.md).

## Verification

Core and collaboration tests cover conversion, rich splits and paste, empty-item exit, backward/forward deletion, quote membership, read-only state, sorted shared ranges, concurrent remote edits and local undo. Store tests cover version activation, rollback and legacy-writer rejection. Realtime acceptance covers broadcast, legacy peer isolation, snapshot rejection and restart/reload recovery.

`npm run test:editor:lists` exercises the real menus, shortcuts and input pipeline in the playground. It accepts `OURDOCS_EDITOR_BROWSER=webkit`, `OURDOCS_EDITOR_POLYFILL=1`, `PLAYWRIGHT_CHANNEL=chrome` and `OURDOCS_EDITOR_URL`. The Editor CI matrix runs the list suite in Chromium native and compatibility input modes. Desktop/narrow captures stay under ignored `.preview/editor-lists-*` and are uploaded with CI evidence.
