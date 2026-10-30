# Standalone blocks editor

The `ourdocs/blocks` workspace module provides a tree document model, a yrs collaboration adapter, and a Rabbita browser component. The playground uses two independent replicas of one document. The signed-in workspace remains a read-only application; its database schema and API are unchanged.

## Run the playground

```sh
npm run preview:editor
```

Open `http://127.0.0.1:4501`. No account, backend server, or database is required. Both replicas and their updates live in memory; reloading starts a new sample document. `OURDOCS_EDITOR_PORT` changes the port.

Write in either editor, select text to format it, and pause delivery to make concurrent changes. Resume sync to merge them, or deliver the pending batch while remaining paused. Each replica owns its selection and undo/redo history. Unmounting Bob's component disposes its browser binding while keeping its session and transport alive; remounting displays the current document.

## Boundaries and document authority

| Package | Responsibility |
| --- | --- |
| `ourdocs/blocks/core` | Serializable domain tree, validation, selection, and pure command planning; no DOM, Rabbita, or yrs dependency |
| `ourdocs/blocks/collab` | Committed yrs state, domain operations, projection, relative selection anchors, local undo, and binary update exchange |
| `ourdocs/blocks/browser` | Scoped Rabbita rendering, global EditContext routing, DOM geometry, Custom Highlights, clipboard, keyboard, and composition |
| `frontend/playground` | Local transport simulator, localized toolbars, read-only controls, and document inspection |

Commands pass through the core planner to produce semantic operations. The adapter applies those operations in a yrs transaction, then refreshes the domain projection from the committed shared state. Remote updates follow the same projection path. The domain tree is the interface used by commands, rendering, callbacks, and serialization; it contains no shared-type handles. Callers dispatch commands instead of modifying a returned projection and writing a second document back to yrs.

A `Snapshot` is a defensive copy of the current document, selection, and typing marks. It is a read interface, not an entry in a snapshot history stack. The planner currently traverses and copies the tree, and the adapter rebuilds the projection after transactions. This is an initial implementation for correctness, not an incremental renderer or a claim of constant cost on large documents.

## Domain tree and commands

`Document.blocks` contains `Block::Text(id, kind, runs)` and `Block::Quote(id, children)`. Text kinds are `Paragraph` and `Heading(1..3)`; runs carry any combination of `Bold`, `Italic`, `Code`, and `Link(url)`. Quotes contain blocks and may nest. Validation requires at least one text leaf, unique nonempty IDs, nonempty quotes, and at most 32 quote levels. Line separators belong between leaves, not inside a run. `Document::empty()` returns one empty paragraph.

A point identifies a text leaf by stable ID and a UTF-16 offset. A selection retains anchor and focus independently, including backward selections. `plain_text()` joins text leaves with one newline; the selection commands `Select(anchor, focus)` and `Replace(start, end, text)` use offsets into that string. Browser deletion and horizontal navigation use grapheme boundaries; core commands protect surrogate pairs. Browser selection geometry maps through nested inline elements into DOM text nodes.

Supported commands include insertion/replacement, backward and forward deletion, heading changes, inline marks, link removal, quote wrapping/unwrapping, undo/redo, composition boundaries, and read-only changes. Enter splits a leaf, retaining its ID and putting subsequent text in new paragraphs. Splitting preserves inline runs and the containing quote path. Deleting a block separator joins leaves; a cross-block replacement keeps the first leaf's identity and kind. Empty quote containers are pruned. Enter on an empty final quoted leaf exits its nearest quote and converts a heading to a paragraph in the same transaction. Quote wrapping operates on selected siblings; unwrapping removes the nearest quote shared by the selection.

Collapsed mark commands change local typing marks. Noncollapsed commands format the selected ranges. Links accept `http:`, `https:`, and `mailto:` only; the browser renders text through Rabbita rather than interpreting stored HTML. Clipboard import/export is plain text, with pasted line endings normalized into paragraphs.

## Create and mount a component

Add `ourdocs/blocks/core`, `ourdocs/blocks/collab`, and `ourdocs/blocks/browser` to the consuming package's imports. This repository resolves the local module through `moon.work`. Load `editor/theme.css` alongside the host application's styles.

Create one session per replica with a fresh, unique 53-bit client ID. Bootstrap the document once, then join other replicas from its full update. Independently constructing identical initial trees creates separate CRDT content and must not be used to join an existing document. Reopening a session should use a fresh client ID and an imported update; do not reuse an old ID with a reset local block counter.

```moonbit
let initial : @core.Document = {
  blocks: [@core.Block::paragraph("intro", "Write together.")],
}
let alice = @collab.Session::new(client_id=101UL, initial~).unwrap()
let bob = @collab.Session::join(client_id=202UL, alice.export_update()).unwrap()
```

Inside a Rabbita component scope, pass reactive accessible labels from the caller's locale catalogs:

```moonbit
let editor = @browser.create(
  alice,
  label=language.view(locale => @i18n.text(locale, "editor.left")),
  unsupported=language.view(locale => @i18n.text(locale, "editor.unsupported")),
)
```

Compose `editor.view` into the host view. `editor.state` exposes the current document/selection, read-only/composition state, and undo availability. `editor.read()` returns the current snapshot immediately. `editor.command(command)` returns a Rabbita command that dispatches and restores editor focus while retaining the logical selection; `editor.dispatch` dispatches without restoring focus. `editor.focus` is an explicit focus command. The optional `on_change` emitter receives a committed `Document` when the rendered document changes, including remote changes; multiple transactions before a render can coalesce into one notification. It is not an update transport or a durable event log.

The session can be controlled without a mounted view through `dispatch`, `view`, and keyed `observe`/`unobserve` callbacks. An initial `read_only=true` or `SetReadOnly(true)` prevents local edits and undo, while selection, copy, and remote imports continue. Switching to read-only ends composition and drains queued updates. Read-only mode is a UI capability, not server authorization.

One mounted component should own a session's local selection. Separate editor instances that need independent selections and histories should use separate sessions, even when their content is synchronized. Component unmount removes session observation, DOM listeners, observers, highlights, scheduled paints, and its input attachment. It does not destroy a caller-owned session. Unsubscribe transport observers and call `Session::destroy()` when the session itself is no longer needed; destruction is idempotent.

## Input and selection

The browser adapter owns one EditContext singleton per browser `Document`, shared by every mounted blocks component. The focused writable component attaches it; focus changes synchronize its text and selection. Ordinary form inputs keep their own browser input behavior. There is no hidden textarea or editable DOM subtree. Text events update the session synchronously before the next input event, while Rabbita renders the committed state afterward.

`CSS.highlights` paints the active editor's noncollapsed selection and IME underlines. A positioned DOM caret handles collapsed selections. The adapter calculates control, selection, and requested character bounds from DOM ranges for IME placement. Pointer dragging, word/block selection, keyboard selection, Home/End, vertical movement, and plain-text clipboard events update the logical selection. Resizing and scrolling schedule new geometry.

Composition events group one IME commit into one undo item. Incoming update bytes wait in that session while it composes, then import on composition end. Relative anchors resolve the selection against the merged text. Blurring, making an editor read-only, or unmounting its binding also finishes the composition lifecycle. Applications should finish composition before issuing unrelated programmatic document commands.

The current editing target is desktop Chrome/Edge with both EditContext and CSS Custom Highlights available. Feature detection renders a localized unsupported-browser message otherwise. Responsive screenshots verify layout at narrow widths; they do not certify mobile keyboards, touch editing, every OS input method, screen-reader editing, bidirectional text, or vertical writing. The browser suite exercises Chinese composition through Chrome's actual input/composition pipeline, not a full operating-system IME application.

## Shared schema v1

The adapter stores one yrs `Text` named `ourdocs.blocks.v1`, configured for UTF-16 offsets. Its ordered sequence contains one embedded marker followed by each text leaf's characters:

| Sequence item | Data and attributes |
| --- | --- |
| Block marker, length 1 | Embed `{ "block": id }`; `block-kind`: integer 0 for paragraph or 1–3 for heading; `quote-path`: array of outer-to-inner quote IDs |
| Text characters | `bold`, `italic`, `code`: boolean true when present; `link`: safe URL string when present |

Structural attributes are cleared on inserted text and inline attributes on markers. Characters keep their CRDT identities when a block splits or joins: splitting inserts a marker; joining removes a separator marker. This allows concurrent insertion into text that another peer is splitting or joining to survive the merge. Quote membership and block kind are shared marker attributes, so concurrent writes to the same attribute use yrs conflict resolution.

Contiguous leaves with the same quote path form domain containers. If concurrent membership changes split one quote into separate fragments, the projection assigns deterministic derived IDs to later fragments, using the original quote ID, first leaf ID, and depth with collision suffixes. Projection normalization emits no shared writes, avoiding peers racing to repair one another's structure. The schema currently has no general block-move operation, lists, tables, media, or arbitrary user-defined block types. Extending it requires explicit schema/version and concurrent-operation tests.

## Transport and history

`observe_updates(key, callback)` emits binary yrs v1 updates; enqueue delivery outside the observer instead of importing recursively inside an active transaction. Observers may see updates produced during remote imports. A transport should avoid redundant echo, but duplicate and reordered packets are tolerated. `unobserve_updates(key)` removes the subscription. `export_update()` exports a complete update, `state_vector()` returns a v1 vector, and `diff(vector)` produces the missing state. `receive(update)` imports bytes or queues them during composition. Malformed binary input returns an error.

Only schema-compatible peers belong to this channel. A binary update is not an authenticated or validated application-level command; `receive` is not a sandbox for arbitrary CRDT documents. A real provider must establish document identity, schema compatibility, authentication, authorization, persistence, delivery limits, reconnect handling, and awareness separately. The local playground has none of those services.

The adapter uses yrs UndoManager scoped to this document and tracking only the local `editor` origin. Bootstrap and remote imports never enter the local undo stack. Explicit command boundaries separate undo items, while composition updates share one item. Relative selections stored with undo items restore carets after remote changes. Each replica's undo removes its own changes while preserving concurrent remote edits.

History retains CRDT deltas and relative anchors, not `Array[Snapshot]` document copies. It still consumes memory: retained undo items keep deleted CRDT content available, and the number of undo items is not automatically capped. `Session::clear_history()` clears undo and redo without changing the current document, selection, or transport state; it notifies observers and rejects calls during composition or after disposal. A host can invoke it at an explicit retention boundary. `destroy()` releases the session's shared document and history. These operations do not promise immediate process-memory reduction, and a future bounded-retention policy or incremental projection should be measured on real document workloads.

## Verification

From the repository root:

```sh
moon check
moon test
moon fmt --check
moon test --target native editor/core editor/collab
```

For browser acceptance, start `npm run preview:editor` separately, then run:

```sh
npm ci
npx playwright install chromium
npm run test:editor:browser
# Or use an installed browser:
PLAYWRIGHT_CHANNEL=chrome npm run test:editor:browser
```

`OURDOCS_EDITOR_URL` changes the test URL. `OURDOCS_EDITOR_CAPTURE=1` enables desktop/mobile captures; `OURDOCS_EDITOR_SCREENSHOTS` changes their directory. Captures default to `.preview/editor-screenshots/`, are excluded from version control, and belong in uploaded MR attachments for review.

Core and adapter tests cover tree edits, run boundaries, safe links, snapshot isolation, local undo, relative selections, duplicate/reordered delivery, state-vector recovery, concurrent text/format/structure changes, IME update queues, history cleanup, and deterministic mixed-edit convergence. Browser tests cover actual EditContext input, singleton focus routing, selection highlights, caret geometry, toolbar and form focus, clipboard, read-only updates, lifecycle, localization, unsupported-browser behavior, and Chinese composition with remote delivery.
