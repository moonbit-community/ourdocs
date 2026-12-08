# PostgreSQL storage

OurDocs supports PostgreSQL 18 through moondb and the native libpq client. Use an empty, dedicated UTF-8 database with ICU support and a login role that owns its `public` schema and application objects. Install the system libpq runtime on the application host. Homebrew's `libpq` works for local macOS builds. Set `OURDOCS_LIBPQ_PATH` to the absolute library path if libpq is installed outside the system and Homebrew locations.

Set `OURDOCS_PG_DSN` to a libpq service string such as `service=ourdocs`, or to a connection URI supplied by the environment. Keep credentials in protected service configuration. For systemd, point `PGSERVICEFILE` in the runtime environment at a service file readable by the `ourdocs` user. For a remote server use certificate verification in the libpq service configuration. The backend initializes the PostgreSQL schema on first connection. It uses a single connection and the existing single-process model for live document rooms. Use the same database for the server and maintenance commands.

When `OURDOCS_PG_DSN` is absent, the server and preview use SQLite as before. In PostgreSQL mode, `OURDOCS_DB` still anchors the default attachment and local mail directories. Keep it at the same path during cutover. The PostgreSQL server startup does not load demo fixtures. The preview runner can seed a disposable PostgreSQL database when `OURDOCS_PG_DSN` is set and does not support `--reset` in that mode.

## Manual cutover from SQLite

1. Provision PostgreSQL. Back up SQLite and its attachment objects before deploying the PostgreSQL-capable release with the existing SQLite configuration. Install the updated host deployment controller by following the operator steps in [Deployment](deployment.md). Keep the PostgreSQL connection settings private.
2. Before the cutover, stop the application to freeze writes. Use SQLite’s online backup API, for example `sqlite3 /var/lib/ourdocs/ourdocs.sqlite ".backup /path/to/backup.sqlite"`. Run `sqlite3 /path/to/backup.sqlite "PRAGMA journal_mode=DELETE"` on the backup to make it readable without WAL sidecar files. Retain the backup and the matching attachment backup or storage snapshot. If writes happened after the deployment backup, take a final snapshot while the application is stopped. The migration copies attachment metadata, so the referenced FS or S3 objects must remain available at the same configured locations.
3. With the service still stopped, run the deployed executable with the PostgreSQL destination configured in the operator environment. Pass a path to the backup that the migration process can read.

   ```sh
   OURDOCS_PG_DSN=service=ourdocs /srv/ourdocs/current/server.exe migrate-sqlite /path/to/backup.sqlite
   OURDOCS_PG_DSN=service=ourdocs /srv/ourdocs/current/server.exe migrate-sqlite /path/to/backup.sqlite --apply
   ```

   The first invocation initializes the destination schema if needed, checks the SQLite snapshot, imports rows, checks foreign keys, and rolls the rows back. Review its per-table counts before applying. The second invocation commits in one transaction. Both commands read the backup without changing its data and refuse populated destinations, apart from attachment store registrations that match the backup configuration. The copy retains CRDT bytes, account IDs, credentials and session hashes, grants, comment pagination positions, notification IDs, and attachment metadata. If the source contains a value PostgreSQL cannot represent, such as a NUL in a text field, the import fails with the table and row position.
4. Put `OURDOCS_PG_DSN` in the protected runtime environment. Set `OURDOCS_PG_BACKUP_SERVICE` in the host deployment configuration and configure its libpq service file for the same database. Install PostgreSQL client tools that can back up that server version. Start the service and check health, a pre-cutover session, a private document, comments, and an attachment. Keep the SQLite snapshot and its attachment backup until PostgreSQL recovery is verified.

The deployment controller uses `pg_dump` and reads attachment metadata from the same database snapshot. It retains a verified local copy of FS attachment objects and a manifest for S3 retention. Restore with `pg_restore --exit-on-error` into a PostgreSQL database created from `template0` and restore the corresponding attachment objects. Keep a PostgreSQL-capable release for binary rollback. Returning to SQLite after accepting PostgreSQL writes requires reconciling those writes.

## Space document search

Install `pg_search` 0.27 or later in the application database to enable BM25 search with Jieba tokenization. On startup the server indexes titles, saved body text, and existing comments. SQLite preview and PostgreSQL without the extension use literal matching.

`GET /api/spaces/:id/search?q=keyword` uses the signed-in session and returns up to 20 documents to members of that space. Results use the best matching source for each document, with titles first, body text next, and comments and replies last. Comment hits include the thread ID regardless of resolution status. Result snippets contain plain-text fragments with a match flag. Deleted documents are excluded and saved body edits update the index in the same transaction.

## Local verification

Create an empty PostgreSQL test database, install libpq, and run:

```sh
moon build --target native backend/server backend/seed
OURDOCS_TEST_PG_DSN=service=ourdocs-test node scripts/postgres-migration-test.mjs
OURDOCS_TEST_PG_DSN=service=ourdocs-test moon test backend/document_state_wbtest.mbt --filter "PostgreSQL preserves*"
```

Use a disposable database. The migration test seeds SQLite, creates documents, comments, share grants, and sessions, checks trial and apply behavior, and exercises the migrated data through the running backend. It leaves the imported fixtures in PostgreSQL for the CRDT regression test.
