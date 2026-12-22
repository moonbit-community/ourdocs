# Document attachment service

Attachments are private document resources with immutable file contents. The editor persists an `attachment_id` with the file name and size. It keeps local paths, object keys, signed URLs, binary contents and upload progress outside the document. The [image block integration](images.md) adds separate validated PNG representations, trusted dimensions, inline delivery and a browser access controller. Originals retain this download contract.

## API contract

All document endpoints require a valid `ourdocs_session`. Mutations and batch access requests require `X-Ourdocs-Request: 1`; callers should also send `X-Ourdocs-User` to bind work to their active account. Every operation joins the authenticated user to the document's space. Missing or unauthorized documents and unauthorized attachments return 404. Members can read metadata and completed files. Only the reservation creator can upload or cancel.

Missing attachments return 404 by default. A document member requesting metadata for a properly scoped clipboard image ID before reservation receives `{ "id": "…", "status": "pending" }`. Batch image access reports a per-attachment 409 and issues no URL until there is a prepared representation.

| Method | Path | Result |
| --- | --- | --- |
| POST | `/api/documents/:id/attachments` | Reserve an immutable attachment; 201 on creation, 200 on an exact retry |
| PUT | `/api/documents/:id/attachments/:attachment/content` | Stream binary content; 200 with ready metadata |
| GET | `/api/documents/:id/attachments/:attachment` | Read status and metadata |
| GET | `/api/documents/:id/attachments/:attachment/content` | Authorized streaming download, independent of the configured delivery mode |
| GET | `/api/documents/:id/attachments/:attachment/office-preview` | Read validated OOXML for the Office viewer with the same document permission as the original |
| DELETE | `/api/documents/:id/attachments/:attachment` | Cancel an incomplete upload; idempotent, completed attachments return 409 |
| POST | `/api/documents/:id/attachment-access` | Authorize up to 64 IDs and issue per-attachment access results |

Reservation input:

```json
{
  "request_id": "0123456789abcdef0123456789abcdef",
  "filename": "diagram.png",
  "size": 123456,
  "sha256": "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef",
  "content_type": "image/png"
}
```

The request ID is 16 random bytes encoded as 32 lowercase hex characters. It is scoped to the creator and document. Reusing a key with a different filename, size, digest or type returns 409, including after completion, cancellation or expiration. Use a new request ID when explicitly starting a replacement upload. Reservation and ready metadata have the same shape:

```json
{
  "id": "att-0123456789abcdef0123456789abcdef",
  "document_id": "welcome",
  "filename": "diagram.png",
  "size": 123456,
  "sha256": "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef",
  "content_type": "image/png",
  "status": "pending",
  "created_at": 1794445200,
  "expires_at": 1794531600
}
```

Times are numeric Unix seconds. `expires_at` on attachment metadata is the reservation deadline, not a deadline for a completed attachment. States are `pending`, `ready`, `cancelled` and `expired`. Uploads are whole-file retries. A retry of a ready upload still reads and validates the entire input but does not rewrite its object. Concurrent attempts return 409 with a retryable busy message. Interrupted and failed uploads remain pending until retried, cancelled or expired. Server restarts preserve reservations; an interrupted attempt's lease can take the upload timeout plus 60 seconds to expire.

Default limits are 10 MiB per file, 32 pending reservations per user, 1 GiB of pending plus completed attachment bytes per space, a 24-hour reservation deadline, four simultaneous uploads per process and a 120-second upload timeout. Space quota is reserved transactionally before accepting bytes. Expired and cancelled reservations release quota. Completed attachments continue to consume it.

An exact retry of a cancelled or expired clipboard reservation can reopen the same ID under the current quota and with a fresh deadline. Each upload still requires a fresh lease.

The service checks streamed size and SHA-256 with bounded memory, regardless of Content-Length. Reserve ordinary files as `application/octet-stream` and supported images with their PNG, JPEG or WebP MIME type. Image magic bytes must match the reservation. Original file downloads use `application/octet-stream`, `Content-Disposition: attachment` and `X-Content-Type-Options: nosniff`, with a restrictive CSP on proxied responses. The separate image representation API supplies decoder validation, pixel limits and trustworthy dimensions before inline delivery. See [Image blocks](images.md).

## Access URLs and renewal

Batch input is `{ "attachment_ids": ["att-..."] }`. Duplicate IDs share one result. The request authenticates the document; each entry then has an `access` value or an `error` with `status` and `message`. Partial failures do not prevent access to other entries.

```json
{
  "attachments": {
    "att-example": {
      "attachment_id": "att-example",
      "access": {
        "url": "https://private-assets.example.com/objects/example?...",
        "expires_at": 1794445320,
        "refresh_after": 1794445260,
        "server_time": 1794445200
      }
    },
    "att-missing": {
      "attachment_id": "att-missing",
      "error": { "status": 404, "message": "Attachment not found or access denied." }
    }
  }
}
```

The default signed URL TTL is 120 seconds. `refresh_after` is halfway through the actual lifetime. S3 temporary credential expiration clamps both times. Proxy access returns the stable authorized content endpoint and null expiration/refresh values; each download requires a current session and document membership. Authorization responses are never cached.

The image browser access manager scopes entries to the current account/document/attachment, merges requests, fetches before loading, checks after reconnect or background resume, and forces renewal at most once after a load failure. Already displayed images need not change `src` on every renewal. Access URLs and their expiration stay outside the CRDT and undo history. Every renewal rechecks document membership; signed URLs remain bearer credentials until they expire. Choose proxy delivery when authorization must be checked for each new download.

## Storage and delivery configuration

Without `OURDOCS_ATTACHMENTS_CONFIG`, a store named `local` uses an `attachments/` directory next to `OURDOCS_DB`. Set this environment variable to a private JSON file to configure named stores. See `deploy/attachments.fs.example.json` and `deploy/attachments.s3.example.json`.

Top-level settings:

| Key | Default | Constraint |
| --- | --- | --- |
| `default_store` | `local` in the implicit configuration | Must name an existing store |
| `stores` | One local FS store | 1 to 16 named storage instances |
| `temp_root` | `<database-directory>/attachments/tmp` | Private writable staging directory |
| `max_bytes` | 10485760 | 1 to 104857600 |
| `pending_per_user` | 32 | 1 to 1000 |
| `space_bytes` | 1073741824 | At least `max_bytes`, at most 1 TiB |
| `reservation_seconds` | 86400 | 60 to 604800 |
| `upload_timeout_seconds` | 120 | 5 to 600 |
| `url_ttl_seconds` | 120 | 30 to 3600 |

Each object records its storage instance and relative key. Changing `default_store` affects new upload attempts; completed objects keep their original location. Keep every registered store configured. Changing an existing identifier's filesystem root, S3 endpoint/region/bucket/prefix or addressing mode fails startup; use a new name for a different location. Delivery settings and credentials can change without moving objects. Storage migration and cross-document attachment linking are not exposed in this release.

An FS store uses `{ "driver": "fs", "root": "/var/lib/ourdocs/attachments", "delivery": { "mode": "proxy" } }`. Files are private, outside frontend assets, and have service-generated keys. Writes create a new object exclusively, synchronize the contents and containing directory, then publish database metadata. They never replace a completed object. Staging and object directories can be on different filesystems.

An S3 store accepts `endpoint`, `region`, `bucket`, optional `prefix` and `path_style` (default true). Origins require HTTPS except on loopback for integration tests. Prefixes are relative and end in `/`. Virtual-host addressing is available with `path_style: false`; use a regional endpoint to avoid redirects. TLS uses system trust and is always verified. Uploads go through the application, use SigV4, set `If-None-Match: *`, and confirm size/digest metadata with HEAD before committing ready. No direct browser PUT or public bucket is needed.

Credentials are provided through `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, optional `AWS_SESSION_TOKEN`, and numeric Unix-seconds `AWS_CREDENTIALS_EXPIRES_AT`. The environment variable names can be changed with `access_key_env`, `secret_key_env`, `session_token_env` and `expires_at_env`. Temporary credentials require an explicit expiration. Alternatively configure `credentials_file` with private JSON containing `access_key_id`, `secret_access_key`, optional `session_token` and numeric `expires_at`. The file is reread for every operation; an external credential provider can atomically replace it during rotation. This release does not query an instance metadata service. Give the runtime only PutObject/GetObject/DeleteObject access to the configured prefix; browser access uses authorized GET URLs. Do not print configuration files or signed URLs into logs.

Delivery is configured per store:

- `proxy`: authorized application download for either backend.
- `s3_signed`: S3 only; short-lived SigV4 GET with download and private-cache response overrides.
- `cloudfront`: short-lived RSA-2048/SHA-256 canned-policy URLs. Configure `base_url`, `key_pair_id`, `private_key_file` and optional absolute `openssl` path (default `/usr/bin/openssl`). The MoonBit service invokes that fixed executable directly without a shell; OpenSSL is the runtime RSA primitive. Private keys must be readable by the service. Startup signs a test resource and rejects invalid, encrypted or unsupported keys.

For CloudFront backed by S3, use a private bucket with OAC and set the distribution origin path to the S3 store's prefix (without its trailing slash). The delivery base URL maps `/<object_key>` to that store's objects. Restrict viewer access using the configured trusted key group, and keep content disposition/nosniff response headers in the edge response policy.

For CloudFront backed by FS, set the distribution origin path to `/api/attachment-origin/<store-id>` and configure a secret custom origin header `X-Ourdocs-CDN-Origin`. `origin_secret_env` names the environment variable containing this random secret (at least 32 characters). Requests to the origin endpoint need that secret and can only read objects already committed as ready. A logged-in browser session does not substitute for the origin secret. Require signed viewer requests on every applicable cache behavior; cached origin responses are immutable and do not themselves check viewer signatures. Protect origin transport with TLS. Never expose this origin path through a public unsigned distribution behavior.

## Persistence, cleanup and recovery

Opening a database does not activate the attachment block schema. The first accepted attachment block raises the document schema to 16 and the SQLite `user_version` to 17. The PostgreSQL migrator widens the allowed document schema before the release starts. After activation, use a recovery binary that supports those versions. Metadata, quota reservation, lease ownership and completion use moondb. No network/file streaming occurs inside a database transaction. Completion rechecks current session, membership, reservation deadline and attempt lease after I/O. Every attempt receives a fresh object key; cancelled, expired or superseded attempts cannot make attachments ready.

Uncommitted object keys are recorded before storage I/O and remain tracked across crashes or document deletion. A maintenance task collects expired attempts after a one-hour grace period, in batches of 100 per store, and removes stale staging files. Each store receives an equal share of a 30-second deletion budget, with at most five seconds per deletion. Unavailable stores retain retryable records while other stores continue, even if the failed store has a full batch of older attempts. Cleanup never deletes committed objects. Ready-object retention is deliberately indefinite until editor references and undo/history retention are modeled; deleting a block or document must not trigger immediate object deletion. Set lifecycle rules for incomplete S3 multipart uploads if your storage provider creates any internally; do not expire the completed `objects/` prefix independently of metadata.

Backups must retain the SQLite snapshot and every referenced immutable object, plus configuration identifying each store. The updated deployment controller copies FS objects referenced by its consistent SQLite backup into `<backup>.attachments/<store-id>/<object-key>` and writes `manifest.json`. S3 entries are listed in that manifest; retain their bytes with object-store backup/versioning and appropriate retention. Credentials and CDN keys remain separately managed secrets and are not copied into the backup. A missing, truncated or corrupt FS object fails backup before activation. Install the updated controller through the existing operator procedure before relying on these backups; an application deployment does not replace host controller scripts.

Restore the database and matching FS objects into their original configured store roots, preserve store identifiers, and verify object sizes and SHA-256 values against the manifest. Preserve S3 objects independently of release retention. Application rollback needs the same registered stores and a binary compatible with the live database. Losing the attachment volume while retaining only SQLite is not a complete recovery.

## Verification

```sh
moon check
moon fmt --check
moon test backend backend/attachment_storage
moon build backend/server backend/seed --release
node --test scripts/attachment-api-test.mjs
OURDOCS_TEST_MINIO=1 node --test scripts/attachment-api-test.mjs
```

The API suite requires Node.js 22.13 or newer (including `node:sqlite`) and OpenSSL; it does not need Python. The deployment-controller backup tests additionally require Python 3. The default API suite uses temporary databases and loopback servers under `.preview/attachment-api-*`. It independently verifies S3 request/query signatures and CloudFront RSA signatures, and covers downloads, exact retries, mismatched content, concurrent upload, interrupted streams, cancellation races, session/membership revocation during upload, database failure, restart and default-store switching. The optional MinIO test starts a disposable loopback-only container from the pinned existing image; it requires Docker and never accesses a configured application bucket. Unit tests cover quotas, metadata authorization, lease takeover, expiry, rollback, immutable local storage, unsafe configuration, path validation and rotating temporary credentials.

## Attachment blocks and Office previews

Drop files onto a visible block boundary in an editable document. Ourdocs uploads
non-image files as private attachments and inserts their cards in drop order.
Images use the existing image pipeline and its supported formats. Unsupported
images do not become generic attachments. A document can only reference ready
file attachments owned by that document. Viewers with document access can download
the original file. Markdown ZIP exports include file attachments as linked assets.

Word, Excel, and PowerPoint files open in a read-only Office Viewer surface
inside the attachment dialog. The API validates the package with
`moonbitlang/office-lib` and serves it to the browser for rendering with
`moonbit-community/office-viewer`. Word uses bundled fonts matched to the
pagination engine. Excel supports switching worksheets and scrolling the full
used range, including styles, merged cells, and frozen panes. PowerPoint renders
static slide layouts and provides thumbnail navigation. Rendering limitations
reported by the library appear in the viewer. Office viewable files are capped
at 10 MiB. The original download remains available.

PDF attachments open in the same viewer with scrollable pages, page navigation,
zoom, and fit to width. The viewer loads PDF.js and its fonts and codecs from the
application release. It reads the original through the authenticated download
endpoint, with a 32 MiB preview limit. Annotations and forms are disabled in
the viewer. Password-protected PDFs can be downloaded and opened in a separate
reader.

On Linux, legacy `.doc`, `.xls`, and `.ppt` previews require Bubblewrap and the
LibreOffice Writer, Calc, and Impress packages. The release includes the
`office-convert` launcher, which starts LibreOffice with a private profile, a
private job directory, and no network or access to other application files.
The service account must be able to create a Bubblewrap user namespace. To use a
different installation, set `OURDOCS_OFFICE_CONVERTER` to the absolute path of
an isolated converter that accepts a job directory, source extension, and target
extension. It reads `input.<source>` and writes `input.<target>` in that directory.
Exit status 69 signals an unavailable converter. Modern formats and original
file downloads work without this dependency.
