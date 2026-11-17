# Document creation and titles

Space members can create documents from **New document** in the workspace. A successful request opens the document and focuses one empty paragraph in the existing editor. The default title follows the interface language at creation time; changing the interface language never translates an existing title. Click the document heading to edit its title, then use Save title or Enter. Cancel or Escape restores the last acknowledged title. Unsaved title drafts participate in the same navigation, sign-out and page-close guard as body edits.

Creation and title changes update the current sidebar and workspace list without reloading or remounting the body editor. Failed requests leave a retry action or the title draft available. Creating a document is not added to the document body's undo history, and body undo does not rename a document.

When a title request may have committed but its response is lost, the draft remains guarded even if it matches the previously acknowledged title. Saving always checks the server in that state; canceling reloads the latest metadata before closing the form. A failed reconciliation keeps the draft available. Completed metadata changes received before a space list finishes loading are replayed over that response, using title revisions and timestamps to avoid restoring stale labels.

## API and storage

Both endpoints require a live session, space membership in the backend query and `X-Ourdocs-Request: 1`. Private responses use `Cache-Control: no-store`. Missing and unauthorized resources both return 404. Metadata JSON streams are limited to 4 KiB. Titles are trimmed, single-line strings of 1–200 UTF-16 code units, with control characters rejected.

- `POST /api/spaces/:id/documents` accepts `{ request_id, title }`. The request ID is 32 lowercase hexadecimal characters, generated once per create action and reused for retries. A new document returns 201; a retry returns 200 and the current metadata of the same document. Request keys are scoped to the authenticated user and remain bound to their original space. A retry cannot restore or overwrite a subsequently renamed title.
- `PUT /api/documents/:id/title` accepts `{ title, title_revision }`. It returns updated metadata with an incremented title revision. A stale different title returns 409 and the latest metadata. An identical title returns 200 without another revision, including retries after a lost response. The conflict UI preserves the local draft and requires an explicit choice to keep the latest title or save the local title against the returned revision.

Every document metadata response now includes `title_revision`. Existing documents start at revision 1. Titles are metadata outside the body CRDT: renaming never rewrites body bytes, advances the body revision or enters its undo history. Body edits and title edits update the document's last-modified timestamp independently. Other open tabs obtain title changes when they next load the document; title metadata is not broadcast through the body WebSocket protocol.

Startup adds `document_title_versions` and `document_create_requests` with cascading document foreign keys. These are additive tables; document columns, existing rows, BLOBs and database/editor schema versions remain unchanged. Creation commits the metadata, retry record and canonical schema-1 empty CRDT state in one transaction. A failure rolls back all three. Existing document IDs and legacy paragraph migration remain unchanged.

## Validation

Backend tests cover membership, blank/oversized/multiline titles, user-scoped retry keys, creation rollback, initial canonical state, independent title revisions, stale writers and body preservation. `npm run test:documents:browser` builds the app and runs an isolated on-disk server with browser/API checks for duplicate clicks, lost-response retries and cancellation, typing immediately after creation, sidebar/list updates with delayed responses, conflicts, draft protection, locale changes and restart recovery. Set `OURDOCS_FORCE_FALLBACK=1` to use compatibility input, `OURDOCS_LIFECYCLE_PORT` to change the port, and `PLAYWRIGHT_CHANNEL=chrome` to use installed Chrome. Evidence stays under ignored `.preview/document-lifecycle-*`. Editor CI runs both input modes and uploads captures and server logs; it excludes generated assets and test databases.


## Space document management

Workspace rows and sidebar rows expose one shared sorting model. Drag the dedicated grip or focus it and use the up/down arrow keys. The midpoint drop marker and saved target share the same destination. Every document has a persistent position within its space, including before the first manual reorder. Opening an existing database captures its current list order for any documents without positions and preserves positions already saved. Orders persist across reloads and are visible to every collaborator. New documents insert at the start without rearranging existing documents. Invalid/duplicate/cross-space IDs are rejected atomically; concurrent additions remain at the end. Editing a title or body updates its metadata without changing its position.

Document actions can move a document to the space Trash after confirmation. This is a reversible soft deletion: canonical CRDT state, metadata, and attachment objects remain intact. Trashed documents are excluded from active listings, reads, writes, attachment access, and collaboration authorization. Active rooms are denied immediately. Other pages refresh space metadata periodically; deleting the open document returns its page to the workspace. Existing signed object-store URLs remain subject to their prior short expiry; the application cannot revoke an already-issued external signed URL before that expiry.

Trash is accessible from the sidebar and the workspace footer, including on mobile. Members can restore a document, retaining its original canonical state and order. No permanent-delete or automatic purge is exposed. Outsiders cannot read Trash, reorder, delete, or restore documents. The additive schema is mirrored in `015_document_management.sql`, and initial positions are captured by `016_stable_document_order.sql`. These changes do not alter document schema capability versions.

Run `npm run test:documents:management` for isolated delete/restore, ordering, mobile, and authorization acceptance. Store tests verify exact state recovery, shared sorting, failed-request rollback, and attachment/CDN-origin access after trash and restoration.
