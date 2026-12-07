# Ourdocs

<!-- impeccable:product-schema 1 -->

## Platform
web

## Stack
MoonBit JS with Rabbita on the frontend; MoonBit native with MoonBack on the backend. Database access uses moondb, with moonsqlite / SQLite for local preview. Passwords use moonbitlang/x/bcrypt. The blocks editor uses moonbit-community/yrs, with full CRDT state persisted as a SQLite BLOB.

## Product Purpose
A block-based shared document product. Users sign in, enter their shared space, create and browse documents, edit titles, and write rich-text document bodies with automatic saving and recovery across reloads.

## Operating Context
A single local command prepares the database, imports preview fixtures, and starts the application. The login page displays the available test credentials.

## Capabilities and Constraints
Space membership controls document reads and writes. Each seeded user has a main space. Document creation uses retry-safe requests and opens an empty editor; titles use independent revisions with explicit conflict handling. Document bodies use the tree-based blocks editor; legacy paragraphs initialize canonical CRDT state once. Versioned saves and authenticated WebSocket updates merge concurrent body edits, retain local undo, and expose retryable errors. Sessions survive page reloads and can be revoked by signing out. Registration, invitations, role management and space switching remain deferred.

## Brand Commitments
The working name is ourdocs. The user selected a Feishu Docs-inspired interface: a light workspace, compact sidebar, blue accents, and generous reading space. UI copy defaults to English and supports a persistent English/Chinese language switch. Repository documentation, code comments, and MR descriptions are English.

## Evidence on Hand
All accounts and documents are synthetic local preview fixtures, not actual customers or business claims.

## Open Decisions
Account lifecycle and incremental-update retention remain future work. The development deployment, network collaboration and account-scoped browser draft recovery are implemented. See docs/document-persistence.md for persistence, docs/document-lifecycle.md for creation/titles, and docs/local-drafts.md for offline recovery and its storage/authorization limits.
