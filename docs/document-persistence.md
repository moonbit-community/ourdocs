# Document editing and persistence

The authenticated `/documents/:id` page mounts the same MoonBit/Rabbita blocks editor as the playground. Space members can edit the document body, format text, and undo their local edits. Titles and summaries remain metadata; document creation and real-time network collaboration are outside this increment.

## Storage and migration

Database access stays behind moondb, using SQLite for this deployment. `OURDOCS_DB` selects the database file; the preview runner defaults to `.preview/ourdocs.sqlite`. Configure an absolute path on persistent local storage when deploying. SQLite runs with foreign keys, WAL journaling, `synchronous=FULL`, and a busy timeout. Use a SQLite-aware backup or the SQLite backup API for a live database; copying only the main file while ignoring an active WAL is not a complete backup. Multiple machines must not share this database file over a network filesystem.

Schema version 2 adds `document_states`:

| Column | Contract |
| --- | --- |
| `document_id` | Primary key and cascading foreign key to `documents.id` |
| `state` | Raw BLOB containing a full yrs v1 update, including CRDT identities |
| `schema_version` | Editor document schema, currently 1 |
| `revision` | Server-controlled compare-and-swap counter, independent of CRDT state vectors |
| `updated_at` | Timestamp of the last committed save |

Startup installs the additive table for an existing database and refuses database versions newer than the server supports. On first authorized access, the server converts ordered legacy `blocks` into a single canonical CRDT document, preserving paragraph IDs and text. A unique insert chooses the winning state if initialization races. Every later access returns those same identities. The legacy rows remain for migration provenance but are no longer a writable source of document content. Initialization preserves the original document timestamp.

A save imports both submitted and existing state into a disposable yrs session. It never reconstructs CRDT state from a plain-text or JSON projection. Accepted changes and document metadata commit in one transaction; the HTTP success response is sent after commit. Deleting the document cascades to its stored state.

## HTTP contract

All endpoints require the existing authenticated session. Reads and writes verify space membership through backend queries; unauthorized and absent document IDs both return 404. Every space member currently has write access because this product has no viewer/editor role distinction. The header `X-Ourdocs-Request: 1` is required for mutations, matching the existing session endpoints. Responses use `Cache-Control: no-store`.

- `GET /api/documents/:id` returns `{ document, content }`. `content` contains `state`, `schema_version`, `revision`, and `updated_at`. The previous `blocks` response is replaced by this versioned state.
- `PUT /api/documents/:id/state` accepts `{ state, schema_version, revision }`. Binary bytes are base64 only in the JSON transport; they are decoded before storage.
- A successful save returns the committed `content`, including an incremented revision.
- An outdated revision returns HTTP 409 with the current `content`. It never overwrites the newer state. The browser imports that state and retries its merged full update.
- Malformed binary, invalid document projections, and unsupported schemas return 400. The bounded request stream is limited to 2,800,000 bytes and decoded/merged state to 2 MiB; oversized states return 413. Authentication failure returns 401.

This is a same-schema editor protocol, not a general-purpose untrusted CRDT ingestion service. Payload bounds and decoding/projection checks do not constitute a sandbox for every possible adversarial CRDT structure. Production deployment still needs ordinary request-rate and resource controls.

## Browser save lifecycle

The document component owns a fresh replica ID, one editor session, and a scoped save subscription. It subscribes to committed state changes, debounces automatic saves by 650 ms, and permits at most one request in flight. `Save now` bypasses the debounce. The UI distinguishes unsaved, saving, saved, and recoverable error states in English and Chinese. Navigation, browser unload, and sign-out warn before discarding unsaved changes. Accepting that warning deliberately discards local changes; a request already submitted to the server may still commit.

Edits made during an in-flight save remain dirty and trigger a subsequent save. An acknowledgment is tied to the captured outbound state, not byte equality against a newly decoded server replica: undo retention and garbage collection can encode equivalent CRDT states differently. The browser imports the returned state to retain merged remote content, while preserving its local selection and undo history. Three consecutive revision conflicts pause automatic retries and expose an explicit retry action.

Active composition is never saved. Responses arriving while composition owns the input buffer wait until composition finishes. Failed requests retain the editor and its undo history for explicit retry; a save-time 401 leaves the page open so the user can sign in in another tab without discarding work. Unsaved content is held in this page's memory, not an offline browser database, so force-closing the browser can lose unacknowledged changes.

On route disposal, subscriptions, input bindings, session history, and navigation-guard ownership are released. Late responses cannot update a new route. Acknowledged timestamps update the active page and the cached workspace document metadata without reloading the sidebar.

## Evolution

A full-state BLOB is the current durable authority. An incremental update log and periodic merged checkpoints can be added behind the storage interface when network collaboration or write volume requires them. Checkpointing must retain CRDT identities; a fresh CRDT rebuilt from visible text cannot replace a checkpoint while older replicas may reconnect. No update journal, version-history browser, awareness, WebSocket transport, or offline outbox is implemented here.

## Verification

Run `moon check`, `moon fmt --check`, and `moon test`. `npm run test:persistence:browser` builds production artifacts and runs an isolated native server against a new on-disk database. It checks authenticated loads/writes, initialization identity, malformed and oversized requests, reload and server-restart recovery, two-user revision conflicts, local undo after merging, typing during a save, save failure and retry, navigation guards, IME completion, rich-text restoration, localization, and narrow overflow. It also verifies SQLite stores a BLOB. The native Chromium run includes the existing workspace acceptance suite.

Use `OURDOCS_BROWSER=firefox` or `webkit` for compatibility engines, `OURDOCS_FORCE_FALLBACK=1` to force the compatibility adapter in Chromium, and `OURDOCS_PERSISTENCE_PORT` to select another test port. `PLAYWRIGHT_CHANNEL` and `PLAYWRIGHT_EXECUTABLE_PATH` select installed browser builds. Test databases, logs and screenshots stay under an ignored `.preview/persistence-*` directory. Browser automation does not certify every operating-system IME or mobile keyboard.
