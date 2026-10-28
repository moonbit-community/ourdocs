# Ourdocs

<!-- impeccable:product-schema 1 -->

## Platform
web

## Stack
MoonBit JS with Rabbita on the frontend; MoonBit native with MoonBack on the backend. Database access uses moondb, with moonsqlite / SQLite for local preview. Passwords use moonbitlang/x/bcrypt. Future collaboration will use bobzhang/yrs.

## Product Purpose
A block-based shared document product. The first MR delivers the complete path from a seeded user signing in to entering their main shared space, listing documents, and reading a document.

## Operating Context
A single local command prepares the database, imports preview fixtures, and starts the application. The login page displays the available test credentials.

## Capabilities and Constraints
Space membership controls document access. Each seeded user has a main space. Documents contain ordered plain-text paragraph blocks with independent IDs. Sessions survive page reloads and can be revoked by signing out. Registration, creation, editing, invitations, space switching, and collaboration are deferred.

## Brand Commitments
The working name is ourdocs. The user selected a Feishu Docs-inspired interface: a light workspace, compact sidebar, blue accents, and generous reading space. UI copy defaults to English and supports a persistent English/Chinese language switch. Repository documentation, code comments, and MR descriptions are English.

## Evidence on Hand
All accounts and documents are synthetic local preview fixtures, not actual customers or business claims.

## Open Decisions
Production deployment, account lifecycle, and collaborative document storage will be addressed in later MRs.
