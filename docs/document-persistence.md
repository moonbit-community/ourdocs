# Document editing, persistence and live collaboration

The authenticated `/documents/:id` page mounts the same MoonBit/Rabbita blocks editor as the playground. Space members can edit the document body, format text, and undo their own edits while other open copies receive incremental WebSocket updates. Titles and summaries remain metadata; [document creation and title editing](document-lifecycle.md) use separate authorized endpoints.

## Storage and migration

Database access stays behind moondb, using SQLite for this deployment. `OURDOCS_DB` selects the database file; the preview runner defaults to `.preview/ourdocs.sqlite`. Configure an absolute path on persistent local storage when deploying. SQLite runs with foreign keys, WAL journaling, `synchronous=FULL`, and a busy timeout. Use a SQLite-aware backup or the SQLite backup API for a live database; copying only the main file while ignoring an active WAL is not a complete backup. Multiple machines must not share this database file over a network filesystem.

Schema version 2 adds `document_states`:

| Column | Contract |
| --- | --- |
| `document_id` | Primary key and cascading foreign key to `documents.id` |
| `state` | Raw BLOB containing a full yrs v1 update, including CRDT identities |
| `schema_version` | Editor document schema: 1 for original documents, 2 after block sorting, 3 after flat-list use, 4 after nesting, 5 after code blocks, 6 after dividers |
| `revision` | Server-controlled commit counter, independent of CRDT state vectors |
| `updated_at` | Timestamp of the last committed change |

Startup installs the additive table for an existing database and refuses newer unsupported database versions. First authorized access converts ordered legacy `blocks` into one canonical CRDT document, preserving paragraph IDs, text and the original timestamp. A unique insert chooses the winner if initialization races. Later reads return those same identities; legacy rows remain only for migration provenance.

The first accepted sorted state activates database version 3 and broadens the editor-schema constraint inside the same save transaction. Ordinary startup does not upgrade an existing version-2 database. Sorted documents require order-capable clients and a version-3-capable recovery binary; see [block sorting](block-sorting.md) for protocol and rollback boundaries.

HTTP snapshots and WebSocket deltas enter one store method. It imports existing state into a disposable yrs session, integrates the incoming update, rejects missing causal dependencies or invalid document projections, and commits the merged BLOB and metadata in one transaction. The server acknowledges and broadcasts only after commit. Duplicate updates return the current state without advancing the revision. Checkpoints retain CRDT identities; they are never rebuilt from a plain-text or JSON projection. Deleting a document cascades to its stored state.

## HTTP contract

All private endpoints require the existing authenticated session. Reads and writes verify space membership through backend queries; unauthorized and absent document IDs both return 404. Every space member currently has write access because this product has no viewer/editor role distinction. HTTP mutations require `X-Ourdocs-Request: 1`. Responses use `Cache-Control: no-store`.

- `GET /api/documents/:id` includes `document`, `content`, and `contributors`. Content contains base64 `state`, `schema_version`, `revision`, and `updated_at`. The `contributors` field and `GET /api/documents/:id/contributors` return `{ version, people }` to authorized readers.
- `PUT /api/documents/:id/state` accepts `{ state, schema_version, revision }` for snapshot clients. The server decodes base64 before storage and preserves existing CRDT identities when merging.

The creator remains the document author. Each other account enters the contributor list on its first accepted change to the title or body. Attribution commits with the edit, survives later edits and undo, and grants no permissions. Opening a document, moving the caret, and retrying a save of unchanged content leave the list untouched. Attribution starts with new edits after this feature is deployed.
- A changed save returns committed content with an incremented revision. A duplicate save retains the revision.
- An outdated revision returns HTTP 409 with current content. The client can import it and retry its merged state. Accepted HTTP changes also notify active WebSocket peers.
- Malformed binary, missing dependencies, invalid projections, and unsupported schemas return 400. The bounded request stream is limited to 2,800,000 bytes and decoded/merged state to 2 MiB; oversized states return 413. Authentication failure returns 401.

## WebSocket contract

`GET /api/documents/:id/sync` upgrades an authenticated member connection. The exact `Origin` must match `OURDOCS_ORIGIN`, which defaults to `http://127.0.0.1:${OURDOCS_PORT}` (port 4500 by default). Configure the public origin when using a reverse proxy; it must forward WebSocket upgrades. Cookie authentication alone does not authorize a cross-origin connection. Authentication and membership are rechecked for inbound messages, before outbound data, and every five seconds while idle.

The local preview runner sets `OURDOCS_PREVIEW=1`. When the configured origin is either `http://127.0.0.1:${OURDOCS_PORT}` or `http://localhost:${OURDOCS_PORT}`, this permits both exact loopback origins on that port. Other schemes, ports and hostnames remain rejected. A custom public origin and a directly launched backend retain the exact-origin rule. Both local addresses share server documents, but their browser sessions and local drafts remain separate; preserve the original address when recovering unsynchronized work.

`npm run test:preview:origins` uses an isolated database and port to reproduce a rejected localhost handshake, retain a local edit, and reconnect the same page through the preview runner. It verifies bidirectional collaboration and presence across both local origins, edits made during a server restart, durable recovery, and rejected origins, anonymous sessions, account mismatches and unauthorized documents. `OURDOCS_BROWSER=webkit` and `OURDOCS_FORCE_FALLBACK=1` select compatibility coverage.

The pure `ourdocs/blocks/sync` package implements a custom binary protocol, separate from y-websocket. Every envelope contains:

| Field | Encoding |
| --- | --- |
| Magic/version | Bytes `OD`, followed by version 1 |
| Kind | One byte: Hello 0, Sync 1, Update 2, Ack 3, Broadcast 4, Ping 5, Pong 6, Awareness 7, Presence 8 |
| Sequence, revision, vector length, timestamp length | Four nonnegative 32-bit big-endian integers |
| Vector, timestamp, update | Length-delimited vector, UTF-8 timestamp, remaining yrs v1 update bytes |

The envelope is limited to 2,163,000 bytes, the vector to 65,536 bytes and the capability/timestamp field to 256 UTF-8 bytes. Text frames, incompatible envelopes, malformed vectors and invalid updates close the connection. Close codes distinguish protocol errors (1002), text frames (1003), invalid payloads (1007), lost access (1008) and excessive size (1009).

A client sends Hello with its state vector. Current clients advertise `awareness-v1;block-order-v1;list-v2;code-v1;divider-v1` and require a matching server Hello confirmation before exchanging content. Code-only clients advertise `awareness-v1;block-order-v1;list-v2;code-v1` and can access schemas 1 through 5. Nested-list clients advertise `awareness-v1;block-order-v1;list-v2` and can access schemas 1 through 4. Flat-list clients advertise `awareness-v1;block-order-v1;list-v1` and can access schemas 1 through 3. Older sorting-capable clients advertise `awareness-v1;block-order-v1` and can access schemas 1 and 2; original clients can access schema 1. The server queues Sync with the missing update, durable vector, revision and timestamp before making the peer eligible for broadcasts. The client imports Sync and submits its outstanding delta. Updates use increasing per-connection sequence numbers; the matching Ack includes the committed revision and any state missing from the sender. Broadcasts never acknowledge the recipient's local work. Diffs include deletions even when insertion vectors do not advance. Ping/Pong messages maintain idle connections.

Rooms hold peers and the last broadcast vector, not a second mutable CRDT authority. One bounded queue serializes writes per peer. There are at most 64 queued messages or 4,326,000 queued bytes, 64 peers per document and 1,024 peers per server. Slow peers disconnect and recover through a new handshake. Empty rooms are removed; server restarts recover from SQLite.

The collaboration route uses MoonBack's `cancel_on_shutdown` middleware. SIGINT/SIGTERM cancels the long-lived reader, writer and heartbeat tasks when shutdown begins, closes their sockets and removes room peers without occupying the HTTP request grace period. Acknowledged edits are already committed to SQLite; reconnecting clients recover them after restart.

## Browser lifecycle

Each document component owns one fresh replica ID, editor session and live provider. A 100 ms tick drains incoming packets and flushes committed edits, with at most one Update awaiting Ack. The save shortcut flushes immediately when ready; otherwise it reconnects. There is no competing HTTP autosave path. One localized icon-and-text status summarizes connection, acknowledgment, title, composition and error state.

The provider tracks local edit generations. Only a matching durable Ack acknowledges the generation captured for that send; edits made afterward remain dirty and trigger another update. Imports retain relative selection and local undo history. An initial Sync or a remote Broadcast cannot prematurely clear dirty work. Deletion-only edits are sent and persisted.

Transient disconnects retain local content and retry with bounded exponential backoff. Reconnection exchanges state vectors and resends unacknowledged changes. Invalid payload, size and access errors pause automatic retries and expose explicit retry. The browser WebSocket API does not expose HTTP handshake failure status; a rejected upgrade therefore remains a reconnecting state. A connection that loses access after upgrade reports the policy error. The provider sends application heartbeats every five seconds and reconnects after fifteen seconds without received traffic.

Automatic body synchronization waits for a 500 ms pause in edits. An explicit save can flush immediately; both paths wait for composition to finish. Incoming data, awareness snapshots and acknowledgments also wait while composition owns the input buffer; preedit is never sent. Navigation, browser unload and sign-out warn about unacknowledged edits. Completed [local recovery checkpoints](local-drafts.md) retain committed body updates and title drafts across page closure; a local write still in progress can be lost. Only a matching current-generation server acknowledgement permits compare-and-remove cleanup of body records. An update already submitted may still commit after navigation.

Disposal closes the socket, invalidates late callbacks, removes transport observers and navigation-guard ownership, and destroys the session. Acknowledged timestamps update document metadata without reloading the sidebar.

## Deployment boundaries

Run one native server process for live rooms and its local SQLite database. Independent server processes do not share broadcast state. A full merged BLOB is still written on every changed update; there is no incremental journal, periodic checkpoint worker or version-history UI. Online members and remote relative selections are ephemeral room state; see [Awareness](awareness.md). Payload limits and projection validation do not sandbox every adversarial CRDT structure. Production deployment needs ordinary request-rate and resource controls.

## Verification

Run `moon check`, `moon fmt --check`, and `moon test`. Run `npm run test:persistence:browser` for production-build HTTP validation, migration, on-disk reload/restart, local undo, edits during an acknowledgment, save retry, failed sign-out guards, IME, formatting, localization, raw SQLite BLOB storage and the workspace suite.

Run `npm run test:realtime:browser` for two authenticated peers, incremental binary updates, handshake ordering, durable acknowledgment, concurrent offline edits and reconnect, deletion-only undo, formatting, composition deferral, server restart, legacy HTTP compatibility, malformed protocol rejection, anonymous/non-member access, session revocation and route disposal.

Use `OURDOCS_BROWSER=firefox` or `webkit` for compatibility engines, `OURDOCS_FORCE_FALLBACK=1` for Chromium's compatibility input, and `OURDOCS_PERSISTENCE_PORT` or `OURDOCS_REALTIME_PORT` for separate ports. `PLAYWRIGHT_CHANNEL` and `PLAYWRIGHT_EXECUTABLE_PATH` select installed browser builds. Test databases, logs and captures stay under ignored `.preview/persistence-*` and `.preview/realtime-*` directories; visual review uses uploaded MR attachments. Browser automation does not certify every operating-system IME or mobile keyboard.

Awareness is negotiated with Hello timestamp `awareness-v1`, `awareness-v1;block-order-v1`, `awareness-v1;block-order-v1;list-v1`, `awareness-v1;block-order-v1;list-v2`, `awareness-v1;block-order-v1;list-v2;code-v1`, or the current `awareness-v1;block-order-v1;list-v2;code-v1;divider-v1` capability. Only opted-in clients receive Presence frames. Legacy clients can receive schema-1 document traffic; sorted schema-2, flat-list schema-3, nested schema-4 code schema-5 and divider schema-6 documents require the corresponding reader capability. Awareness never uses the document commit path or Ack sequence. The full [awareness contract](awareness.md) defines member identity, expiry, relative cursor encoding and Custom Highlights rendering.

[List blocks](list-blocks.md) activate database version 4 on the first accepted flat-list save and version 5 on the first accepted nested-list save, inside the content transaction. Nested-list peers confirm `list-v2` in addition to order support; `list-v1` peers cannot read or write schema-4 content. Failed saves roll back both canonical content and database activation.

[Code blocks](code-blocks.md) activate database version 6 on the first accepted code save, inside the same transaction. Schema-5 content requires `code-v1`; old clients cannot overwrite it. Source and language are canonical CRDT content; syntax trees and colors remain disposable browser state.

[Dividers](dividers.md) activate database version 7 on the first accepted divider save in the same transaction. Schema-6 content requires `divider-v1`; older readers and writers cannot access it. Divider identity and order are canonical CRDT content; its one-unit input placeholder is projection-only.

[Mentions](mentions-and-notifications.md) activate database version 12 and document schema 11. The `mention-v1` capability protects the inline identity from older clients. Queuing or canceling a mention notification is part of the document transaction. A successful save starts a five-minute cooldown before the notification appears in the inbox.
