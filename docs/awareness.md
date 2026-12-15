# Document awareness

Awareness is temporary room state for authenticated connections to one document. It shows online people, multiple open windows, remote carets and remote selections. It does not persist, advance document revisions, mark the editor dirty or enter undo history. The document CRDT and its durable acknowledgment protocol remain authoritative for content.

## Protocol and identity

Ourdocs extends its custom v1 envelope with Awareness (kind 7) and Presence (kind 8). A client advertises support by setting the initial Hello timestamp field to `awareness-v1`, `awareness-v1;block-order-v1` for [sorting-capable clients](block-sorting.md), `awareness-v1;block-order-v1;list-v1` for flat-list readers, `awareness-v1;block-order-v1;list-v2` for [nested-list readers](list-blocks.md), `awareness-v1;block-order-v1;list-v2;code-v1` for [code-capable clients](code-blocks.md), or the current `awareness-v1;block-order-v1;list-v2;code-v1;divider-v1` for [divider-capable clients](dividers.md). The server confirms the combined reader capabilities with a matching Hello reply before Sync. The server queues document Sync before enabling the peer and sends presence only to aware clients. Clients without the capability retain the old content protocol for schema-1 documents and are not included as aware members. This is a custom protocol, not y-websocket or Yjs awareness wire compatibility.

Client Awareness payloads are UTF-8 JSON `{ anchor, focus }`. Both fields are empty when the editor is unfocused, or both contain base64-encoded yrs v1 StickyIndex values. Only this connection's cursor can be changed. Client-supplied identity/name/color fields are ignored. Empty strings hide a cursor without removing the connected person.

Server Presence payloads are full JSON snapshots `{ self_id, members }`. Each member has `peer_id`, `user_id`, `name`, `color` and `cursor`. The peer ID identifies one connection; user ID/name come from the server-authenticated user. A stable six-color hash of the user ID gives a person the same color across windows. The UI counts distinct user IDs and displays window counts while each connection retains an independent cursor. The recipient's own cursor is excluded from remote rendering; another window of the same account can still appear.

An individual Awareness payload is at most 1,024 bytes. Each encoded anchor is at most 172 characters and decodes to at most 128 bytes. Both anchors must have valid yrs binary syntax. Presence snapshots contain at most 64 distinct positive peer IDs and at most 131,072 bytes, matching the room cap. Selection messages use sequence/revision zero, with empty envelope vector/timestamp. Malformed data closes the offending socket with code 1007; invalid envelope fields close it with 1002.

The server permits ten changed cursor messages per peer per second; the normal client coalesces changes at a minimum 150 ms interval. A single queued roster-refresh marker per recipient coalesces obsolete snapshots. The existing bounded writer queue/byte budget protects document delivery; a failed enqueue closes that peer so a reconnect can recover. Each actual roster delivery rechecks recipient authentication/membership and filters unauthorized source peers before disclosing names or selections.

## Lifetime and reconnect

Peers appear only after initial synchronization. Graceful close/navigation removes that connection and refreshes remaining rosters. A server-side heartbeat task checks authorization every five seconds and closes a connection after 30 seconds without application traffic. The existing client Ping/Pong and reconnect lifecycle keeps healthy sockets live. Idle expiry does not rely on a browser sending a final leave message.

A local disconnect immediately clears cached members and remote selections. A reconnect gets a fresh peer ID/roster and resends the current cursor after content has caught up. Expired/revoked sessions cannot continue reading or writing presence. Separate documents never share a roster. Server restart loses room presence and reconstructs it from newly authorized handshakes; the durable document remains in SQLite.

## Relative selections and input ownership

The collaboration adapter exports opaque binary relative anchors for its document-root text. Receivers resolve those against their own replica, verify the resolved branch and convert to document offsets only for painting. Concurrent insertion, deletion and undo move anchors with the CRDT. An anchor awaiting its causal content stays hidden and resolves after that content arrives; invalid/unrelated anchors do not paint at arbitrary fallback offsets.

The client sends a visible cursor only after its local edits have received durable acknowledgment, so ordinary presence cannot reference uncommitted local content. Selection-only changes do not create a content update. Focus/blur and page visibility control cursor visibility without changing who is connected. Incoming presence, content and acknowledgments defer during composition; only the latest full presence snapshot is retained, while causal content and acknowledgments stay in order. Pong receipt updates liveness without consuming the deferred queue. After composition, the provider imports causal content before resolving the latest roster. This prevents a busy room from exhausting the inbox during a long IME session without introducing preedit or unrelated remote selection rendering into the local buffer.

## Custom Highlights and rendering

Remote selections use **CSS Custom Highlights**, scoped by editor ID and color, with priority -1 so local selection has precedence. Ranges are StaticRanges bound to the current rendered text and rebuilt after a matching DOM update, scroll or resize. Different peers of the same person/color share a highlight registration containing their ranges; their carets remain separately identified.

A pointer-transparent, aria-hidden layer carries only caret lines and name tags; it does not draw selection rectangles or wrap document text. Names are inserted with textContent. The editor clips these tags to its own boundary and never changes local focus/selection to paint remote state. During composition or a model/DOM mismatch it removes peer highlights until safe to repaint. Unmount clears registered Highlight ranges, unregisters their names, removes its style/layer and cancels observers/frames. Cleanup also works when the browser lacks CSS.highlights and the editor displays its unsupported-browser message.

The avatar stack shows other people currently viewing the document. Its panel lists everyone online and shows window counts for accounts with multiple connections. The roster can include a contributor-list version so an open document can refresh the saved credits in **Document information** when someone contributes for the first time. Awareness does not implement typing indicators, pointer trails, follow mode or an activity-history log.

## Verification

`moon test` covers payload bounds, unique peer IDs and relative selection behavior. Native editor tests cover concurrent insertion/deletion/undo, unresolved anchors, unrelated roots and composition deferral; awareness leaves exported CRDT bytes/state vectors unchanged.

`npm run test:realtime:browser` covers two authenticated members, Custom Highlights plus named cursors, selection changes without a durable revision/dirty flag, multiple windows, leave/reconnect, spoofed identity fields, idle timeout, invalid cursors, access revocation, route cleanup, IME snapshot/heartbeat bursts, unsupported-browser navigation and the original content/restart/IME scenarios. Chromium and WebKit exercise native/compatibility input. `npm run test:persistence:browser` retains save, local selection/undo, navigation, language, layout and workspace coverage. Captures remain under ignored `.preview/`; browser automation does not certify every OS IME or mobile keyboard.
