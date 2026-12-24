# Standalone blocks editor

The `ourdocs/blocks` workspace module provides a tree document model, a yrs collaboration adapter, and a Rabbita browser component. The playground uses two independent replicas of one document. The signed-in workspace integrates the editor with authenticated WebSocket collaboration and versioned database persistence. The pure `sync` package defines the shared binary envelope; the frontend owns the network provider. See [Document persistence](document-persistence.md) for storage and transport contracts. `frontend/editor_ui` composes the contextual block/slash menus, selection toolbar and link form through one reusable `view` entry point; see [Editor interactions](document-editor.md). The playground remains an independent, in-memory demonstration.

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
| `ourdocs/blocks/browser` | Scoped Rabbita rendering, global input-context routing, DOM geometry, Custom Highlights, clipboard, keyboard, and composition |
| `frontend/playground` | Local transport simulator, localized toolbars, read-only controls, and document inspection |

Commands pass through the core planner to produce semantic operations. The adapter applies those operations in a yrs transaction, then refreshes the domain projection from the committed shared state. Remote updates follow the same projection path. The domain tree is the interface used by commands, rendering, callbacks, and serialization; it contains no shared-type handles. Callers dispatch commands instead of modifying a returned projection and writing a second document back to yrs.

A `Snapshot` is a defensive copy of the current document, selection, and typing marks. It is a read interface, not an entry in a snapshot history stack. The planner currently traverses and copies the tree, and the adapter rebuilds the projection after transactions. This is an initial implementation for correctness, not an incremental renderer or a claim of constant cost on large documents.

## Domain tree and commands

`Document.blocks` contains `Block::Text(id, kind, runs)` and `Block::Quote(id, children)`. Text kinds are `Paragraph`, `Heading(1..3)`, `BulletedList`, `NumberedList`, `NestedList(ordered, 1..8)`, `CodeBlock(language)` and `Divider`; prose runs carry any combination of `Bold`, `Italic`, `Underline`, `Strikethrough`, `Foreground`, `Background`, `Code`, `Math`, `Link(url)` and `Mention`. Math runs retain editable TeX source and render with KaTeX in read-only views. Adjacent list items render in native list containers; see [list blocks](list-blocks.md) for editing and compatibility behavior. Quotes contain blocks and may nest. Validation requires at least one text leaf, unique nonempty IDs, nonempty quotes, and at most 32 quote levels. LF separates prose leaves and is also allowed inside code runs. [Code blocks](code-blocks.md) retain literal source in one leaf and use incremental Pierre Highlights tokenization in a worker. [Dividers](dividers.md) are atomic leaves with empty runs; the input projection represents them with one object-replacement unit. `Document::empty()` returns one empty paragraph.

A point identifies a text leaf by stable ID and a UTF-16 offset. A selection retains anchor and focus independently, including backward selections. `plain_text()` joins text leaves with one newline; the selection commands `Select(anchor, focus)` and `Replace(start, end, text)` use offsets into that string. Browser deletion and horizontal navigation use grapheme boundaries; core commands protect surrogate pairs. Browser selection geometry maps through nested inline elements into DOM text nodes.

Mouse double-click selects a word using the browser's word segmentation, including punctuation, whitespace and joined emoji. Triple-click selects the current text leaf, including its soft lines but excluding nested list descendants. Dragging after a double- or triple-click extends by complete words or text leaves and can reverse direction. Mouse multi-click counts come from `mousedown`; pointer events retain capture, movement and cancellation. Losing window/editor focus, hiding the page, releasing the primary button or losing pointer capture ends the gesture without extending the retained selection. Single-click, Shift-click and pen gestures keep character selection. Read-only editors allow selection without changing content.

On touch screens, a swipe scrolls the page or table and preserves the current selection. A tap positions the caret when the finger lifts without opening the soft keyboard. A floating keyboard control appears while the editor owns focus and opens or dismisses the keyboard. With the keyboard open, an editing toolbar sits above it with undo, redo, bold, italic, and list indentation actions when the caret is in a list item. A double tap selects a word, and dragging either handle adjusts the selection across paragraphs. On narrow screens, the selection formatting toolbar still docks along the bottom edge.

Supported commands include insertion/replacement, backward and forward deletion, heading/list changes, inline marks, link removal, quote wrapping/unwrapping, undo/redo, composition boundaries, and read-only changes. Enter splits a leaf, retaining its ID and putting subsequent text in new paragraphs, or same-kind list items when splitting a list. Splitting preserves inline runs and the containing quote path. Deleting a block separator joins leaves; a cross-block replacement keeps the first leaf's identity and kind. Empty quote containers are pruned. Tab and Shift+Tab indent and outdent list selections with their descendants. Shift+Enter inserts a soft line break. Enter continues list items at their current level, including empty items. Enter on an empty final quoted paragraph or heading exits its nearest quote and converts a heading to a paragraph in the same transaction. Quote wrapping operates on selected siblings; unwrapping removes the nearest quote shared by the selection.

Collapsed mark commands change local typing marks. Noncollapsed commands format the selected ranges. Links accept `http:`, `https:`, and `mailto:` only; the browser renders text through Rabbita rather than interpreting stored HTML. Clipboard import/export supports versioned domain fragments, semantic HTML and readable plain text. Rich paste is one command/undo transaction, retains supported block structure and runs, and assigns destination identities. Plain-text paste normalizes line endings into new text leaves; multiline plain paste in a list continues that list kind. See [structured clipboard](clipboard.md) for edge behavior, import bounds and browser coverage.

## Create and mount a component

Add `ourdocs/blocks/core`, `ourdocs/blocks/collab`, and `ourdocs/blocks/browser` to the consuming package's imports. This repository resolves the local module through `moon.work`. Load the generated `editor.css` alongside the host application's styles. It combines the shared base UI components, their host token fallbacks, and `editor/theme.css`.

Create one session per replica with a fresh, unique 53-bit client ID. Bootstrap the document once, then join other replicas from its full update. Independently constructing identical initial trees creates separate CRDT content and must not be used to join an existing document. Reopening a session should use a fresh client ID and an imported update; do not reuse an old ID with a reset local block counter.

```moonbit
let initial : @core.Document = {
  blocks: [@core.Block::paragraph("intro", "Write together.")],
}
let alice = @collab.Session::new(client_id=101UL, initial~).unwrap()
let bob = @collab.Session::join(client_id=202UL, alice.export_update()).unwrap()
```

Inside a Rabbita component scope, pass reactive accessible labels from the host application's locale catalog. Replace `app.editor.left` with a key registered by that application:

```moonbit
let editor = @browser.create(
  alice,
  label=language.view(locale => @i18n.text(locale, "app.editor.left")),
  unsupported=language.view(locale => @i18n.text(locale, "editor.unsupported")),
)
```

Compose `editor.view` into the host view. `editor.state` exposes the current document/selection, read-only/composition state, and undo availability. `editor.read()` returns the current snapshot immediately. `editor.command(command)` returns a Rabbita command that dispatches and restores editor focus while retaining the logical selection; `editor.dispatch` dispatches without restoring focus. `editor.focus` is an explicit focus command. The optional `on_change` emitter receives a committed `Document` when the rendered document changes, including remote changes; multiple transactions before a render can coalesce into one notification. It is not an update transport or a durable event log.

The standalone editor provides a native code language control. Hosts can pass `code_language_picker` to render their own control with the supplied label, choices, current value, disabled state, and change emitter. The app and playground use the shared frontend Select through this slot.

The session can be controlled without a mounted view through `dispatch`, `view`, and keyed `observe`/`unobserve` callbacks. An initial `read_only=true` or `SetReadOnly(true)` prevents local edits and undo, while selection, copy, and remote imports continue. Switching to read-only ends composition and drains queued updates. Read-only mode is a UI capability, not server authorization.

One mounted component should own a session's local selection. Separate editor instances that need independent selections and histories should use separate sessions, even when their content is synchronized. Component unmount removes session observation, DOM listeners, observers, highlights, scheduled paints, and its input attachment. It does not destroy a caller-owned session. Unsubscribe transport observers and call `Session::destroy()` when the session itself is no longer needed; destruction is idempotent.

## Input and selection

The editor surface uses `caret-color: transparent` so its positioned DOM caret is the only local insertion marker. Native EditContext uses a `contenteditable="plaintext-only"` host with a collapsed DOM selection inside its editing root; Chromium uses that root to report the platform text-input type. Custom text ranges remain model-owned and painted with Custom Highlights. The compatibility path keeps its noneditable shadow host and real textarea, and read-only mode removes editable eligibility. This also hides any native DOM caret retained by an EditContext host. Ordinary form inputs retain their native caret.

Clicking the writing area below the final root block appends a top-level paragraph, or focuses an existing empty root paragraph without creating an update. The virtual continuation hint is local UI; drag selection, read-only/composition and document-internal gaps retain their existing behavior. See [Trailing paragraph](trailing-paragraph.md) for the gesture and history contract.

The browser adapter owns one input context per browser `Document`, shared by every mounted blocks component. Native EditContext is preferred. Where it is unavailable, `editor/browser/input_context.mbt` supplies an editor-scoped compatibility adapter with one real textarea, moved into the focused component's shadow root. A slot keeps the Rabbita-rendered document visible. Ordinary form inputs retain their native behavior; no browser prototypes or global EditContext constructor are patched. Read-only components have no input attachment, and unmounting the owner releases the shared textarea.

The compatibility adapter reads the textarea's actual value on `input` and emits a minimal replacement range. It never appends `compositionupdate.data` as a new insertion, and does not rewrite the textarea value or selection while the browser owns a composition. Composition start captures the original replacement range; commit replaces that range with the final text, cancellation restores the original text, and the same gesture's trailing input event is consumed without reverting queued remote changes. Fresh keydown and composition gestures remain independent, including consecutive identical Chinese characters. Focus handoff and disposal finish the active composition before releasing its input. This implements the editor's required contract, not the complete public EditContext API. The fallback textarea disables soft wrapping and matches the focused glyph's font and caret height. Its viewport exposes the active logical buffer row, anchored to the focused caret rather than the first rectangle of a selected preedit clause. Geometry updates wait for matching rendered text and follow scroll/resize without modifying the composition value or selection; the operating system chooses candidate-window placement near screen edges.

Selection and composition ranges use CSS Custom Highlights, with a positioned DOM caret. Selection and composition highlights use render-bound StaticRanges, rebuilt from logical offsets after DOM mutations. Input and selection changes clear stale highlights synchronously; painting waits for DOM text to match the committed projection. While composition owns input, its clause selection is not painted as an ordinary blue selection. These rules prevent transient whole-line highlights between input and render frames. Selection-only drag updates retain the same registered Highlight, add the new StaticRange before retiring the previous one, and skip unchanged ranges. Actual highlight removal clears its registered ranges before unregistering it, so Safari also invalidates cached painted fragments after its native context menu closes. Editor navigation retires native DOM selections inside its own surface without touching selections in unrelated controls. Text events update the session synchronously before the next input event; Rabbita renders the committed projection later. Remote imports queue while composition owns the buffer and drain at completion. Composition changes form one local undo item. Hosts should avoid unrelated programmatic document edits during composition. The document surface uses `white-space: break-spaces` so leading, repeated, trailing, and formatted whitespace retain visible width while wrapping.

Editing requires CSS Custom Highlights and is exercised on desktop Chromium, Firefox and WebKit. Feature detection renders a localized unsupported-browser message when highlights are unavailable. The suite uses Chromium's actual composition pipeline and recorded DOM composition/input orderings for the compatibility adapter on all three engines. WebKit automation does not certify Safari's operating-system IME integration; actual Safari Chinese input remains a manual acceptance step. Narrow screenshots verify layout, not mobile keyboards, touch editing, every OS input method, screen-reader editing, bidirectional text, or vertical writing.

## Shared schema

The adapter stores one yrs `Text` named `ourdocs.blocks.v1`, configured for UTF-16 offsets. Its ordered sequence contains one embedded marker followed by each text leaf's characters:

| Sequence item | Data and attributes |
| --- | --- |
| Block marker, length 1 | Embed `{ "block": id }`; `block-kind`: integer 0 for paragraph, 1–3 for heading, 4 for bulleted item or 5 for numbered item; `quote-path`: array of outer-to-inner quote IDs |
| Text characters | `bold`, `italic`, `underline`, `strikethrough`, `code`: boolean true when present; `link`: safe URL string when present |

Structural attributes are cleared on inserted text and inline attributes on markers. Characters keep their CRDT identities when a block splits or joins: splitting inserts a marker; joining removes a separator marker. This allows concurrent insertion into text that another peer is splitting or joining to survive the merge. Quote membership and block kind are shared marker attributes, so concurrent writes to the same attribute use yrs conflict resolution.

Contiguous leaves with the same quote path form domain containers. If concurrent membership changes split one quote into separate fragments, the projection assigns deterministic derived IDs to later fragments, using the original quote ID, first leaf ID, and depth with collision suffixes. Projection normalization emits no shared writes, avoiding peers racing to repair one another's structure. Block movement uses the separate order log described in [block sorting](block-sorting.md), flat list kinds require schema 3, and nested depths require schema 4. Tables use an additional structural intention log and schema 8; see [Document tables](tables.md). Images use schema 7. Arbitrary user-defined block types are unsupported. Extending it requires explicit schema/version and concurrent-operation tests.

## Transport and history

`observe_updates(key, callback)` emits binary yrs v1 updates; enqueue delivery outside the observer instead of importing recursively inside an active transaction. Observers may see updates produced during remote imports. A transport should avoid redundant echo, but duplicate and reordered packets are tolerated. `unobserve_updates(key)` removes the subscription. `export_update()` exports a complete update, `state_vector()` returns a v1 vector, and `diff(vector)` produces the missing state. `receive(update)` imports bytes or queues them during composition. Malformed binary input returns an error.

Only schema-compatible peers belong to this channel. A binary update is not an authenticated or validated application-level command; `receive` is not a sandbox for arbitrary CRDT documents. A real provider must establish document identity, schema compatibility, authentication, authorization, persistence, delivery limits, reconnect handling, and awareness separately. The local playground has none of those services.

The adapter uses yrs UndoManager scoped to this document and tracking only the local `editor` origin. Bootstrap and remote imports never enter the local undo stack. Adjacent typing in the same block shares an undo item until a pause of 500 ms, a selection change, focus loss, or another edit command. Each IME composition, paste, structural command, and Markdown conversion remains a separate step. Every edit is still sent as it happens. Relative selections stored with undo items restore carets after remote changes. Each replica's undo removes its own changes while preserving concurrent remote edits.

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
npx playwright install chromium firefox webkit
npm run test:editor:browser
# Or use an installed browser:
PLAYWRIGHT_CHANNEL=chrome npm run test:editor:browser
# Exercise the compatibility path even in Chromium:
PLAYWRIGHT_CHANNEL=chrome OURDOCS_EDITOR_POLYFILL=1 npm run test:editor:browser
OURDOCS_EDITOR_BROWSER=firefox npm run test:editor:browser
OURDOCS_EDITOR_BROWSER=webkit npm run test:editor:browser
```

`npm run test:editor:navigation` verifies vertical movement across paragraph margins, wrapped rows, empty lines and short lines; Shift selection and preferred horizontal positions; and matching caret heights in empty/populated paragraphs and headings. It accepts the same browser and compatibility switches as the main editor suite above.

`npm run test:editor:pointer-selection` uses browser mouse gestures to check double-/triple-click selection, word/paragraph dragging in both directions, inline formatting boundaries, Chinese/emoji, nested lists, soft lines, empty paragraphs, read-only selection and replacement/undo. It runs in both input modes in Editor CI and saves captures under ignored `.preview/editor-pointer-selection-*`.

`npm run test:editor:floating` measures selection-toolbar, link-form and type/drag-handle alignment on every page and nested scroll frame. It also checks that an open block menu holds background scrolling, verifies viewport bounds and checks scoped anchor cleanup. Set `OURDOCS_ANCHOR_FALLBACK=1` to exercise positioning without CSS Anchor Positioning. The native path uses `anchor-name`, `position-anchor`, `anchor()` and position-try fallbacks. An out-of-flow DOM proxy bridges the editor's logical selection without wrapping text or changing Custom Highlights.

`npm run test:editor:ci` starts and stops its own playground server. Chromium runs the full editor suite with native EditContext and repeats input-sensitive suites (typing, composition, selection, editing commands and clipboard) with the forced textarea adapter. Shared layout and pointer regressions run once. Set `OURDOCS_EDITOR_FULL_COMPATIBILITY=1` to repeat those shared suites locally with the textarea adapter. Editor CI runs two browser suites at a time within each input mode. Set `OURDOCS_EDITOR_WORKERS=2` to do the same locally; one worker is the default for debugging. The input modes and supplemental variants run in sequence so they can reuse evidence paths. Floating-position acceptance covers both native CSS anchors and forced fallback positioning. Use `OURDOCS_EDITOR_PORT` to change the preview port or `PLAYWRIGHT_CHANNEL=chrome` to use an installed Chrome. Server output is saved in `.preview/editor-ci/preview.log`. Individual suites remain available for Firefox and WebKit acceptance.

The [Editor CI workflow](../.github/workflows/editor-ci.yml) runs on merge requests, pushes to `main` and manual dispatch using MoonHub's `ubuntu-latest` runner. It checks formatting, runs workspace and native editor tests, installs the lockfile-pinned Chromium headless shell, and executes the browser matrix above. `scripts/editor-ci-deps.sh` downloads verified Ubuntu packages and extracts libraries and fonts into the ignored job workspace so the job can run without root access. Browser evidence and the preview log are uploaded as a CI artifact, including after a test failure.

`OURDOCS_EDITOR_URL` changes the test URL. `OURDOCS_EDITOR_CAPTURE=1` enables desktop/mobile captures; `OURDOCS_EDITOR_SCREENSHOTS` changes their directory. Captures default to `.preview/editor-screenshots/`, are excluded from version control, and belong in uploaded MR attachments for review.

Core and adapter tests cover tree edits, run boundaries, safe links, snapshot isolation, local undo, relative selections, duplicate/reordered delivery, state-vector recovery, concurrent text/format/structure changes, IME update queues, history cleanup, and deterministic mixed-edit convergence. Browser tests cover native and compatibility input, singleton focus routing, selection highlights, caret geometry, toolbar/form focus, clipboard, repeated whitespace, read-only updates, lifecycle, localization, unsupported-browser behavior, and Chinese composition with remote delivery. Compatibility regressions include long pinyin, both final-input/compositionend orderings, insertFromComposition, canceled replacements, back-to-back identical commits, undo/redo, queued remote updates and owner unmount during composition.


## Component commands and contextual chrome

`Session::dispatch_group` issues a bounded UI command sequence as one local undo unit; no state snapshot replaces CRDT history. `DeleteBlock(id)` removes the requested text leaf and its list descendants while retaining neighboring identities and prunes empty quote containers. Deleting the sole leaf leaves an empty paragraph. `DuplicateBlock(id)` copies the leaf and any list descendants with fresh IDs, retaining rich runs, kinds, depths and quote ancestry. Both have pure-domain projections and corresponding CRDT operations, and converge/undo through the existing adapter.

`browser.Editor` exposes its scoped DOM ID, command group emission, relative range capture/resolve and read-only viewport selection geometry. Range capture for a link form differs from caret awareness: inward boundary associations exclude boundary insertions received before applying the link. Resolving the anchors uses the current replica; an insertion that has not arrived yet remains concurrent with formatting and follows yrs formatting conflict rules. The interaction regression pauses transport, verifies that the insertion is still remote, explicitly delivers it while the form owns focus, and waits for both input state and the expected rich DOM projection before applying. Equal DOMs alone cannot prove delivery because both may still show the old document. The browser package still renders the document and owns input/Custom Highlights, while `frontend/editor_ui` owns localized editing controls. `editor_ui.view` composes shell/chrome/document/hint; `chrome` is available for hosts with a custom shell.

The component files are separated into controller/lifecycle, pure model and search, geometry/focus interop, reusable command menu, block rail, selection toolbar, link popover, icons and shell. UI operations emit core commands and never reach into the transport or database. The new browser interaction suite runs with native Chromium, forced compatibility Chromium and WebKit; existing selection/IME/persistence/realtime suites operate the same contextual controls via shared test helpers.

## Markdown typing

[Markdown input shortcuts](markdown-input.md) convert typed heading/list/quote prefixes, fences, dividers and inline emphasis/code/links into the existing native model. The shared input planner excludes paste, arbitrary replacement, code, active composition and read-only input. Each conversion is a separate undo item after its literal trigger: one Undo restores the complete source rather than deleting the trigger.

Candidate geometry is shared across the native and compatibility input paths. Replacing a noncollapsed selection anchors at its ordered insertion start regardless of selection direction. During composition, the active preedit endpoint supplies a caret-sized rectangle. Geometry is refreshed only against matching rendered text; native selection bounds no longer use the first rectangle of a possibly multiline range. The compatibility textarea still exposes its normalized native selection end row without rewriting its composition buffer.

The native input eligibility regression covers repeated editor switching, range selection, caret movement, read-only transitions and disposing the input owner. macOS input-source menus and candidate UI still require real-system verification; the user confirmed Chinese candidates and committed Chinese input on the updated local EditContext host.

## Table blocks

[Document tables](tables.md) describes native rendering, shared container and selection controls, cell alignment, merged cells, collaboration, and persistence verification.
