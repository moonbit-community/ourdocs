# First milestone architecture

## Data model

`users` join `spaces` through `space_members`. Every user has a designated main space; a deferred composite foreign key guarantees that the user is a member of it. Both users and memberships are inserted in one seed transaction.

`documents` belong to a space and have an author, title, summary, and UTC update timestamp. `blocks` belong to a document and have an independent string ID, a constrained `paragraph` kind, a nonnegative position unique within the document, and plain-text content. The seed inserts blocks in reverse order so reads must use their position.

The repository methods operate through the moondb contract implemented by moonsqlite. SQL binds values as parameters. Space and document queries join `space_members` using the authenticated user ID. Unauthorized and absent resources both return 404.

The initial migration is mirrored in `backend/schema.mbt` so the native executable can initialize SQLite without depending on its current working directory. A new schema version should be introduced explicitly when the model changes.

## HTTP API

| Method | Path | Behavior |
| --- | --- | --- |
| GET | `/api/health` | Public readiness response |
| POST | `/api/login` | Validate `{username, password}` and issue an opaque session cookie |
| POST | `/api/logout` | Revoke the current session and clear its cookie |
| GET | `/api/me` | Return the signed-in user or 401 |
| GET | `/api/spaces/:id/documents` | Return space metadata and its flat document list for a member |
| POST | `/api/spaces/:id/documents` | Create a canonical empty document using a user-scoped retry key |
| GET | `/api/documents/:id` | Return document metadata and canonical versioned CRDT state for a member |
| PUT | `/api/documents/:id/title` | Rename a document using an independent title revision |
| PUT | `/api/documents/:id/state` | Commit a member’s CRDT state using revision compare-and-swap |
| GET | `/api/documents/:id/sync` | Upgrade a member’s same-origin connection to incremental WebSocket collaboration |

Mutation requests require `X-Ourdocs-Request: 1`. The server does not enable CORS, so cross-origin forms cannot supply the header and cross-origin browser fetches cannot pass preflight. Private responses use `Cache-Control: no-store`. Login errors are generic. API messages are English; the frontend maps status codes into localized UI messages.

Each sign-in generates a cryptographically random 256-bit token. Only its SHA-256 digest is stored with a seven-day expiry; the raw token lives in an HttpOnly, SameSite=Lax cookie. A new sign-in revokes the browser's previous token. Signing out deletes the session. Session state survives backend restarts because it is persisted in SQLite.

The cookie omits Secure for the HTTP loopback preview. [Accounts and spaces](accounts-and-spaces.md) add email verification, password recovery, rate limiting, personal-space provisioning, and collaboration invitations. Production origin and transport settings are described in [deployment](deployment.md).

## Document attachments

The private [attachment service](attachments.md) reserves stable document-scoped identities, validates streamed uploads and publishes immutable objects through FS or S3 storage. Metadata uses moondb with document membership authorization. Named stores retain old object locations when the default changes; proxy, S3 signed and CloudFront delivery share an expiring access contract. The [image block integration](images.md) adds atomic image references, validated PNG presentations and document-scoped upload/access state.

## Browser routes and localization

`/login` and `/` restore the session and enter its main space. `/spaces/:id` lists an accessible space. `/documents/:id` preserves a direct link across sign-in and reload. The server supplies the SPA entry point for these routes.

Rabbita renders semantic forms, document tables, links, and paragraph elements. Content is passed as text, never interpreted as HTML. The document page mounts the blocks editor and persists versioned CRDT state; see [Document editing and persistence](document-persistence.md). Navigation uses real links intercepted by Rabbita. Same-origin links use `nav.push_url`; the router subscribes to URL changes, including browser Back and Forward. External links use full navigation. Direct entry and explicit refresh still restore the persisted session.

English is the initial UI language. The language controls update the current view immediately, set the HTML language attribute, and store the preference in `localStorage`. Chinese translations cover navigation, sign-in, loading, errors, empty states, and document chrome. Document content and account names keep their stored values. Views reference namespaced keys from `frontend/i18n/`; separate locale catalogs contain translated templates. A single locale registry drives the language controls and supplies BCP 47 tags to date formatting and `Intl.PluralRules`. Named parameters allow translators to reorder dynamic content. Missing translations fall back to English. See [Localization](i18n.md) for the extension workflow.

## Component state and lifetime

The root composes reactive `Val[Html]` components instead of one application-wide model. Session state owns only identity, restoration, and logout; the router owns the current URL. The locale component owns its persisted preference, and the login component owns its credentials, pending state, and localized errors. Credentials are disposed on successful sign-in.

An authenticated workspace owns its space metadata and document-list resource. Its sidebar stays mounted during document navigation. A `Val.switch_by` branch creates a separate reader resource for each active document route; leaving the route disposes that reader and its state. Late responses from a disposed reader cannot replace the active document. Workspace and reader loading, errors, and retries belong to their respective resources. Language is passed as a reactive input so locale changes preserve component state.

The root `moon.work` includes the backend, frontend, and standalone editor modules. Builds, checks, tests, and formatting run from the repository root and honor each module's preferred target. Preview assets and executables come from the workspace `_build/` paths.

## Deliberately deferred

Document trees, search, pagination, and additional collaborator role management. Registration, password recovery, personal spaces, space creation/switching, and owner-managed invitations are described in [accounts and spaces](accounts-and-spaces.md). Space members can [create documents and edit titles](document-lifecycle.md); [local draft recovery](local-drafts.md) retains unsynced committed edits in account-scoped browser storage.

The separate `ourdocs/blocks` module and its local playground implement tree-based rich-text editing with a yrs adapter. The authenticated document page now composes this editor and persists its CRDT state in a separate table. See [Standalone blocks editor](editor.md) for that component boundary.

The additive version 2 database table stores full CRDT binary state as a BLOB. Legacy paragraphs initialize it once; later HTTP snapshots and WebSocket deltas enter the same durable authority. The browser uses one live provider instead of competing HTTP autosaves. Rooms track connections and a broadcast vector; committed SQLite state remains authoritative. See [Document persistence](document-persistence.md) for migration, authorization, save confirmation, conflict merging, and deployment contracts.


## Ephemeral document awareness

Authenticated WebSocket peers opt into awareness through their initial Hello. Room state identifies each connection independently and stamps every identity from the live authenticated user. Rosters are filtered by current session/membership authorization before transmission, coalesced per connection and removed on disposal or heartbeat timeout. No awareness value reaches the document store, SQLite BLOB, document revision or undo history. See [Awareness contract](awareness.md) for bounds, relative positions, IME and Custom Highlights ownership.
