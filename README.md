# ourdocs

A block-based shared document app built with MoonBit. It supports sign-in, shared-space document creation and browsing, editable titles, and rich-text body editing with durable CRDT state. The interface defaults to English and can switch to Chinese; the preference persists across reloads.

## Stack

- Frontend: MoonBit JavaScript target and Rabbita 0.18.0
- Backend: MoonBit native target and MoonBack 0.9.0
- Database interface: moondb 0.3.2, with PostgreSQL 18 for server storage and moonsqlite 0.4.2 for SQLite preview
- Password hashing: moonbitlang/x/bcrypt, cost 12, randomly salted

A standalone `ourdocs/blocks` editor provides rich text, a tree document model, and collaboration through `moonbit-community/yrs`. The signed-in application uses the editor with authenticated database persistence; the local playground demonstrates in-memory replica exchange. See [Blocks editor](docs/editor.md) for architecture and integration contracts.

## Local preview

Install FFmpeg (including FFprobe) for image preparation. Install the MoonBit toolchain (`moonc v1.0.0-rc1+3c0520448`, matching CI and the deployment build, with `moon 0.1.20261126`), a native C toolchain, and Node.js 22 or newer. Install the pinned npm dependencies for syntax-highlighting assets before running either preview. No external database is required. The first build downloads MoonBit dependencies.

```sh
npm ci --ignore-scripts
node scripts/preview.mjs
```

Open `http://127.0.0.1:4500`. The runner builds the frontend and native backend, imports sample data into `.preview/ourdocs.sqlite` if it is empty, and serves both the UI and API from one local origin. Ctrl+C stops the server, including open document collaboration connections. The runner allows five seconds for child processes to stop, then terminates its remaining processes; a second interrupt terminates them immediately. Restarting preserves the data and existing sessions.

`http://localhost:4500` also supports collaboration. The runner sets `OURDOCS_PREVIEW=1` to allow both exact loopback origins on the selected port; a custom public `OURDOCS_ORIGIN` remains exact. Browser sessions and local recovery drafts belong to each origin separately. Keep using the same address while edits are awaiting synchronization.

| Username | Password | Main space |
| --- | --- | --- |
| `alice` | `Ourdocs123!` | Product & Design |
| `charlie` | `Ourdocs123!` | Product & Design |
| `bob` | `Ourdocs123!` | Engineering |

These credentials appear on the sign-in page. Demo accounts and documents remain available as synthetic preview fixtures. New users can [register and verify an email](docs/accounts-and-spaces.md), receive a private personal space, create additional spaces, and invite collaborators. Sign-in also accepts a verified email address; password recovery revokes previous sessions. Local preview writes verification and invitation mail to `.preview/ourdocs.sqlite.mail/`; production delivery uses configurable SMTP. English and Chinese interface choices do not translate user-authored document content.

Fresh preview databases include five working documents. The welcome note points to the other examples. Product direction puts a release table inside a list item. Design principles includes a navigable heading hierarchy and an attached diagram. Team notes has a checklist with a deadline, a teammate mention, and an anchored comment with a reply. Architecture includes named, syntax-highlighted code blocks. The seeder imports canonical editor state and a readable legacy text projection atomically. It runs on an empty database and preserves existing edits, passwords and sessions on restart. Backend migration tests can use the paragraph-only fixture through `Store::seed()`.

```sh
node scripts/preview.mjs --reset   # Replace the local preview database with fresh fixtures.
node scripts/preview.mjs --prepare # Build and seed without starting the server.
OURDOCS_PORT=4600 node scripts/preview.mjs
OURDOCS_DB=/path/to/preview.sqlite node scripts/preview.mjs
OURDOCS_PREVIEW_DIR=.preview/isolated OURDOCS_PORT=4600 node scripts/preview.mjs
```

`--reset` deletes the configured preview SQLite database, including sessions. Stop an active runner first. The runner refuses concurrent invocations sharing its preview directory. `OURDOCS_PREVIEW_DIR` selects an independent asset directory, runner lock and default database; it defaults to `.preview/`. Separate previews also need different ports, and an explicit `OURDOCS_DB` overrides the default database. The server binds to `127.0.0.1`. This command is intended for local evaluation.

Set `OURDOCS_PG_DSN` to run the preview on a disposable PostgreSQL database. See [PostgreSQL storage and manual migration](docs/postgresql.md).

Private document attachments support configurable FS/S3 stores, authorized downloads and expiring S3/CDN access URLs. Image blocks now use validated PNG representations with collaborative insertion, retry, movement and undo; see [Image blocks](docs/images.md). See [Attachment service](docs/attachments.md) for configuration, permissions and verification.

## Editor playground

```sh
npm run preview:editor
```

Open `http://127.0.0.1:4501` in a desktop browser with CSS Custom Highlights. Native EditContext is preferred; Safari/Firefox use the bundled editor-scoped textarea compatibility adapter. Alice and Bob have separate selections and undo histories. Pause sync, edit both copies, and resume to merge concurrent changes. The playground is in memory and resets on reload; it needs no database or sign-in. Its responsive layout also supports narrow screens, without implying mobile input-method support.

With the playground running, `PLAYWRIGHT_CHANNEL=chrome npm run test:editor:browser` runs browser acceptance checks. Set `OURDOCS_EDITOR_CAPTURE=1` to capture desktop/mobile screenshots under ignored `.preview/editor-screenshots/`. See [Blocks editor](docs/editor.md) for the full test and compatibility contract.

### Edit history stress tests

With the playground running, run `npm run test:editor:history`. Editor CI runs the short sequence with both browser input adapters. The browser generates nested lists, quotes, styled text, and different document sizes from a seed. It mixes clipboard operations, typing, deletion, formatting, and undo, and verifies the second editor reaches the same content. Between rounds it clears the document and measures the same short typing, Enter, and undo sequence. The report compares three initial probes with the last three probes and records individual edit latency and browser long tasks.

```sh
npm run test:editor:history -- --seed 23 --seed 947 --rounds 20 --scale 2 --strict-growth
OURDOCS_EDITOR_POLYFILL=1 npm run test:editor:history -- --seed 947 --rounds 20
```

Use `--app-url http://127.0.0.1:4600` with a dedicated seeded preview to include image placeholders, save acknowledgments, and reload. The suite creates a test document for each seed. With `--settle-every 4`, it waits for synchronization every four rounds and records the saved state size. Without that option it waits at the end, exercising a continuous editing burst.

Pass `--fixture-html` with an HTML clipboard capture ending in a plain paragraph to run the same generated actions against a specific document shape. Keep private captures under `.preview/`. The default fixtures are generated from the seed and contain synthetic data.

Replay a failure with the seed, rounds, scale, and input mode in its `.preview/editor-history-*/` report. An operation exceeding eight seconds stops the run and closes the browser process. Growth is reported when the aged median reaches 200 ms and is at least four times the initial median. Pass `--strict-growth` to make growth a failure, as CI does. Add `--profile` to keep a Chromium CPU profile of the last completed round, including when the following round times out.

Enter probes also record Chromium Event Timing when available, including input delay, event processing, and time to the next paint. The report separately records when the second line appears in the DOM and receives a rendering opportunity. Use `--enter-budget-ms 50` to require both the new line and its paint within 50 ms. For short or unsupported Event Timing samples, the following animation frame serves as a conservative estimate for paint.

## Agent interfaces

Use the [REST API and remote CLI](docs/api.md) or connect an [MCP client](docs/mcp.md). All three use the same space-scoped access tokens.

## Development checks

The root `moon.work` includes `backend`, `frontend`, and `editor`. Root commands select each module’s preferred target (native for the backend and JavaScript for the frontend/editor), share dependency resolution, and place outputs under the root `_build/` directory.

```sh
moon check
moon test
moon fmt --check
```

Frontend catalog tests check translation coverage, named placeholders, locale fallback, and plural rules, including a language with additional plural categories. Native tests use an in-memory SQLite database and cover membership, shared access, isolation, ordered blocks, password verification, import idempotency, session revocation and expiry, and main-space foreign key consistency.

`npm run test:preview` checks bounded process shutdown and runs browser acceptance with an isolated preview directory, fresh SQLite fixtures and an automatically selected port. It interrupts startup, tests shutdown before/after document input with a live WebSocket, checks direct backend SIGINT/SIGTERM handling, verifies runner lock removal, and restarts to verify saved content and sessions. Editor CI runs this suite and uploads its server logs. Logs and databases stay under ignored `.preview/preview-shutdown-*`. Install Playwright Chromium first, or set `PLAYWRIGHT_CHANNEL=chrome` to use installed Chrome.

For browser acceptance tests, start the local preview in another terminal, then run:

```sh
npm ci
npx playwright install chromium
npm run test:browser
```

To use an installed Chrome instead of downloading Chromium:

```sh
PLAYWRIGHT_CHANNEL=chrome npm run test:browser
```

The browser script exercises real HTTP and UI flows, language switching and persistence, localized errors, direct document links, SPA navigation and history, overlapping document requests, page reloads, logout, access isolation, and desktop/mobile overflow. Screenshots are saved locally under the ignored `.preview/screenshots/` directory; `OURDOCS_SCREENSHOTS` overrides the output directory. Keep captures out of version control and upload them as MR attachments for review. `OURDOCS_URL` changes the target preview URL.

## Layout

- `backend/`: typed repository, initial schema, test fixture import, native server, and tests
- `frontend/base_ui/`: reusable app components for menus, dialogs, fields, selection, tooltips, toasts, and related controls
- `frontend/i18n/`: shared catalog lookup, locale normalization, interpolation, plural rules, and browser language preference
- `frontend/product_locales/`: product-owned English and Chinese message catalogs
- `frontend/editor_ui/locales/{en,zh}.mbt`: editor-owned English and Chinese messages
- `frontend/playground/locales/`: playground-owned messages
- `frontend/main/`: scoped Rabbita session, router, login, locale, workspace, and reader components, plus browser bindings
- `frontend/public/`: static entry points, style tokens, and favicon
- `editor/`: independent tree model, yrs adapter, Rabbita browser component, theme, and tests
- `frontend/playground/`: two-replica editor preview and localized formatting controls
- `scripts/editor-preview.mjs`: standalone editor build and local server
- `scripts/editor-browser-test.mjs`: EditContext and collaboration acceptance checks
- `scripts/preview.mjs`: build, seed, run, and shutdown lifecycle
- `scripts/browser-test.mjs`: browser/API acceptance checks and screenshot capture
- `docs/architecture.md`: entities, endpoints, and access rules
- `docs/i18n.md`: translation keys, named parameters, and adding a language
- `docs/editor.md`: editor domain, public API, shared schema, input, history, and ownership

Repository documentation, comments, and MR descriptions use English. UI strings support English and Chinese.

## Document editing

The document page keeps [account-scoped local recovery drafts](docs/local-drafts.md) for body edits and titles. Once the application shell and local writes have completed, a previously opened document can recover after an offline page close/reopen. The UI distinguishes a completed local save from server synchronization. Other tabs' body edits merge through the existing CRDT protocol; recovered titles retain explicit conflict handling. Run `npm run test:drafts:browser` for isolated offline recovery acceptance.

Use **New document** in the workspace to create and open an empty document. Click its title to rename it; Save title/Enter commits the change and Cancel/Escape keeps the acknowledged title. Creation retries do not duplicate documents, and a concurrent rename asks which title to keep. See [Document creation and titles](docs/document-lifecycle.md) for API, storage, conflict and validation contracts. Run `npm run test:documents:browser` for isolated creation/title acceptance.

Space members can edit document bodies, format text, and undo their own changes. Type `/` at a block start for block choices, use its margin controls for insert/convert/duplicate/delete, and select text for the floating formatting toolbar. Ctrl/Cmd+K opens the contextual link form. These interactions are reusable MoonBit components shared with the playground. A WebSocket provider exchanges incremental CRDT updates between authenticated document copies and acknowledges edits after committing the merged BLOB to SQLite. Reconnecting copies recover server changes and resend unacknowledged local edits. Connection, saving status and recoverable errors appear beside the document toolbar. Online members, named remote carets and colored Custom Highlights selections show who is present and where they are editing; multiple tabs count as one person. See [Document persistence](docs/document-persistence.md) for storage, migration, transport and API details.

With the editor playground running, `npm run test:editor:interactions` checks contextual menus, focus, relative link selection, undo and narrow layout. Run `npm run test:persistence:browser` for isolated on-disk persistence and workspace acceptance. Run `npm run test:realtime:browser` for two-user live edits, reconnect, acknowledgment, local undo, IME and access-revocation checks. Both suites restart an isolated native server. Browser binaries must be installed for Playwright; use `PLAYWRIGHT_CHANNEL=chrome` to use an installed Chrome.

Use `@` in the editor to [mention a collaborator](docs/mentions-and-notifications.md). The bell in the top bar opens the account’s notifications.

Import and export individual documents as Markdown or ZIP files with images. See [Document import and export](docs/document-transfer.md).

## Deployment

The development deployment is `https://ourdocs-dev.mooncakes.io` on `moonhub-web`. `.github/workflows/deploy.yml` runs on main pushes through MoonHub Pipelines: Runner checks/tests precede an SSM deployment of the captured commit. Pipeline status, logs and rerun controls are visible in the repository. The host builds an isolated Linux release, backs up SQLite and verifies the new revision before success; failed activation restores the old binary. The previous host watcher/timer is disabled. See [Workflow deployment](docs/deployment.md) for credentials, installation, logs, retries and recovery.
