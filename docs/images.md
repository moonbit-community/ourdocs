# Image blocks

Image blocks reference private document attachments. The domain model uses `Text(id, Image(attributes), [])`, where attributes contain `attachment_id`, `alt`, `width_percent` and optional `dimensions` (`width`/`height`). Dimension hints reserve layout space and do not authorize an image or replace validated attachment metadata. Original/derived object keys, binary contents, signed URLs, upload progress and decode state never enter the document, CRDT or undo history. The width setting defaults to 100% of the document column. Images shrink to fit that limit while keeping their aspect ratio, and their displayed width is capped at their intrinsic width. This release does not expose resize handles or alt-text editing.

## Insertion and editing

Use `/image` at the start of a paragraph, or choose Image in the block menu's Insert block above/below submenu. Directly activating either insertion parent creates a paragraph. The standalone editor playground does not offer image uploads because it has no authenticated attachment service.

Images are centered in their containing block by default. Use **Image alignment** in the image block menu to switch between left and center alignment. The setting is saved with the image block and supports undo.

Enable **HiDPI 2×** in the same menu to display an image at half its intrinsic width and height. Narrow containers can shrink it further. The viewer still uses the original pixel dimensions for its Actual size control.

Choose PNG, JPEG or WebP up to 10 MiB. The browser reads the selected image's dimensions, file header and digest before reserving a stable attachment ID, inserting a correctly proportioned image placeholder, and uploading the original. MoonBit identifies the supported format from the header bytes rather than the filename or browser MIME hint, so a WebP renamed with a PNG extension still uploads as WebP. The backend independently validates the upload and decodes its contents. Dimension hints survive reload, collaboration and undo. An empty insertion paragraph becomes the image; existing prose is preserved before a new image. A following paragraph receives the logical caret. A slash prefix is removed with insertion only if it still matches the captured text. Cancelling the file picker does not insert an image.

Uploads and validation occur outside document transactions. Local upload/validation failure exposes a retry button that reuses the same reservation and file while this document component remains mounted. Successfully prepared files are released from the local retry map. Pending file bytes are not persisted across page reloads in this release; offline upload recovery follows separately. A collaborator sees the shared placeholder and polls the attachment's image representation while upload/validation finishes.

Images reuse the editor's atomic-block projection: one logical U+FFFC input unit with two selection boundaries, no shared text runs, and a stable block marker. Clicking selects the image. Backspace at the start of the following paragraph or the image's trailing boundary first selects the image without changing shared content; another Backspace deletes it. One undo restores the same image. Keyboard navigation, Delete, Enter into a following paragraph, block menu movement, pointer sorting, duplication, deletion and local undo/redo reuse the same machinery as dividers. Input over a selected image replaces it with prose. Concurrent text cannot be hidden by an image conversion: the projection exposes that text as a paragraph. Upload completion only changes local media state; it cannot recreate a deleted/undone block or change its position.

Atomic blocks are excluded from local and remote text-highlight ranges, so selecting an image keeps its pixels visible and uses the block outline. Small pointer movement during a click and dragging within the image retain the complete atomic selection; dragging beyond its bounds extends selection into surrounding document content. Image retry buttons remain independent controls.

Internal same-document clipboard fragments preserve image attributes when the attachment is already represented in the target document. Copy embeds prepared PNG bytes in HTML through the authenticated document proxy. If the bytes are unavailable or exceed the clipboard budget, HTML uses the image description. Plain text always uses the description. HTML contains no private or signed media URLs. When pasting into OurDocs from another document, image references become alt text. The backend independently rejects references to attachments outside the document.

## Validated image representations

The [attachment service](attachments.md) retains originals as immutable downloads. Image presentation is a separate immutable PNG object associated through `attachment_images`:

| Method | Path | Behavior |
| --- | --- | --- |
| POST | `/api/documents/:id/attachments/:attachment/image` | Prepare a validated image from an uploaded original; retry-safe |
| GET | `/api/documents/:id/attachments/:attachment/image` | Authorized inline PNG download |
| POST | `/api/documents/:id/attachment-access` | With `representation: "image"`, return access URLs and trusted image dimensions |

Preparation requires current document membership and reservation ownership. An already prepared representation can be queried by other current members. Every new attempt has a fresh tracked object key and a lease. The service copies the original through the storage adapter, rechecks its SHA-256, probes its codec/dimensions, decodes one still frame, and re-encodes PNG without input metadata. It checks current session/membership again before publishing metadata. Concurrent preparations return a retryable busy response; failed objects remain tracked for delayed cleanup.

MoonBit owns authorization, limits, state, storage and subprocess orchestration. FFprobe and FFmpeg supply native image parsing and decoding. Only PNG, JPEG and WebP codecs are accepted. Dimensions are capped at 16,384 per axis and 16,777,216 total pixels, including the decoder's `max_pixels` option. Each codec subprocess uses a 128 MiB single-allocation limit, one decode/encode thread, strict decode errors and only local file/pipe protocols. PNG chunk CRCs/IEND, JPEG end markers and WebP RIFF length are checked before codec decoding, so a decoder cannot silently accept a truncated container. Probe stdout is capped at 4 KiB and each subprocess diagnostic stream at 64 KiB; overflow cancels the codec process. The probe/decode phase has a 15-second deadline; the full copy/decode/publication phase has a 30-second deadline. The allocation flag is not a total-process memory limit. Encoded presentation objects must fit the configured single-file limit; the representation contains one still frame and animated-image playback is not supported.

Presentation metadata comes from the successfully encoded PNG. Dimensions in the browser or input headers are not trusted as stored presentation metadata. Original and presentation bytes both count toward space quota; publication checks the current total transactionally. A ready attachment without a prepared representation remains an attachment download and cannot be served inline through this API.

Image responses use `image/png`, inline disposition and nosniff. FS proxy delivery rechecks document authorization. S3 signs the canonical PNG with inline/image response overrides. CloudFront uses the canonical object's key and protected origin; only objects registered in `attachment_images` receive inline origin headers. Original attachments retain download disposition. Backup includes both original and canonical objects using the existing attachment-object manifest.

## Access URL lifetime

Document GET responses include prepared image dimensions. The editor uses those dimensions and the stable same-origin image URL on its first render, with native lazy loading and asynchronous decode. The proxy checks current document access before revalidating the browser's private cached PNG. A matching ETag returns 304 without reading the stored image. The application shell service worker never handles these requests.

The document controller requests access in batches of up to 32 for images without prepared metadata or whose initial request failed. It checks the viewport and a 400px margin. Each block retains its own loaded source, retry budget and display status so a failed duplicate cannot cover a decoded image. Prepared dimensions and saved dimension hints reserve the image's aspect ratio while the bytes arrive. An image with neither uses a compact placeholder. During file uploads, the editor overlays progress and preparation status on the local image preview.

The controller interprets numeric server timestamps explicitly, including null expiry for proxy access. It derives local deadlines with a monotonic clock, subtracts request latency, and refreshes an unloaded resource when needed. Loaded images keep their `src` and do not refetch when a signature expires. An image load error invalidates its URL and forces one access refresh; a second error becomes a manual retry state. Reconnect/background resume revisits transient access failures, while denied/missing attachments stop automatic retries. Component disposal detaches events/observers, releases file references and ignores late callbacks.

## Image inspection and downloads

Single-click keeps the existing atomic image selection. Double-click an image, or use its View image button, to open the local image viewer. The viewer uses a native modal dialog above document content, including images inside quotes and table cells. Escape, the close button, or a click on the backdrop dismisses it; the browser restores focus to the stable image opener. While open it participates in the shared hover lock and keeps the editor behind it inert.

Images initially fit the available viewport without upscaling. The toolbar provides zoom, actual size, fit, and previous/next image actions. Arrow keys navigate document images; `+`/`-` zoom, `0` fits, and `1` shows actual size. Wheel/pinch zoom is centered on the pointer; drag pans enlarged images within their bounds. Viewport changes refit automatic sizing and constrain manual positioning. Gallery order follows document leaves, including containers. Removing or replacing the active image closes the stale viewer. Load failures expose retry. Viewer state is component-local and never changes content, shared selection, document revisions, or undo history.

The viewer shows up to three lines of image description, with an ellipsis for overflow. Hovering or focusing an image reveals the View image and Download icon buttons. They stay visible for touch input. Download fetches original attachment bytes through the existing authenticated document proxy and preserves the original filename. Temporary object URLs are revoked after the browser starts the download.

Run `npm run test:images:viewer`. The isolated browser suite verifies native focus/dismissal, zoom/pan, gallery navigation, nested images, original download bytes and filename, failures/retry, responsive controls, and unchanged durable state. Set `OURDOCS_FORCE_FALLBACK=1` for compatibility input or `OURDOCS_VIEWER_BROWSER=webkit` for WebKit.

## Compatibility and durability

Images require document schema 7 and Hello capability `awareness-v1;block-order-v1;list-v2;code-v1;divider-v1;image-v1`. Divider-only peers remain schema-6 readers and cannot overwrite image documents. The first accepted image state activates database version 8 in the same transaction; failed saves roll back feature activation. Stored schemas remain monotonic after deletion/undo. Startup adds representation tables without advancing an unused document schema. Recovery after image activation requires a database-version-8-capable server and schema-7-capable clients.

Dimension hints are optional additive image attributes. Existing image-v1 readers can ignore them, and readers of older image blocks accept their absence without a schema migration. Hints have the same dimension/pixel bounds as prepared images, but only decoded PNG dimensions are used as trusted presentation metadata.

A collaborative placeholder can refer to an existing attachment in the document or use a document-scoped clipboard ID before the reservation exists. The server rejects references to attachment IDs outside those cases before acknowledging a durable CRDT update. Completed original and presentation objects survive block deletion, preserving undo and collaborative history.

## Runtime and verification

Install FFmpeg/FFprobe on the runtime host before enabling image preparation. Defaults are `/usr/bin/ffmpeg` and `/usr/bin/ffprobe`; `OURDOCS_FFMPEG` and `OURDOCS_FFPROBE` can select other absolute paths. The local preview runner discovers installed tools. `OURDOCS_IMAGE_LIBRARY_PATH` is reserved for an isolated decoder library tree in unprivileged CI. The subprocess does not inherit unrelated runtime secrets. Missing decoder tools leave ordinary attachments/documents operational and return a retryable preparation failure.

The deployment builder installs FFmpeg for acceptance tests; exported releases still require the host runtime dependency. `deploy/install.sh` checks both tools. The Debian 12 CI helper downloads verified distribution packages into the job workspace, records every extracted shared-library directory (including private PulseAudio/BLAS paths), and checks that both decoder tools start with this isolated library path before image acceptance. The production host controller/nginx installation remains an operator step.

```sh
moon check
moon fmt --check
moon test
moon test editor/core editor/collab editor/sync --target native --release --strip -j 2
moon build --release
node --test scripts/attachment-api-test.mjs
OURDOCS_TEST_MINIO=1 node --test scripts/attachment-api-test.mjs
node scripts/image-block-browser-test.mjs
OURDOCS_FORCE_FALLBACK=1 node scripts/image-block-browser-test.mjs
```

Core/collaboration tests cover atom insertion/replacement, sole deletion, clipboard escaping, stable IDs, relative positions, moves, undo/redo, reload and concurrent prose. Backend tests cover attachment-reference authorization, old writers, transactional migration rollback, representation ownership/immutability and quotas. API tests cover PNG/JPEG/lossy-WebP/lossless-WebP, corrupted and oversized input, metadata stripping, inline proxy delivery, CloudFront and real MinIO. Browser acceptance covers plus/slash insertion, two collaborating users, Enter/prose, movement, delete/undo, reload/restart, upload failure retry, deletion while upload is in flight, responsive layout and outsider access. Captures remain in `.preview/image-blocks-*` and are included in CI evidence.

## Clipboard images and local previews

Paste a screenshot or clipboard PNG, JPEG, or WebP with the normal paste shortcut or the selection toolbar's Paste action. Native paste reads clipboard files; the toolbar reads image representations through the browser Clipboard API and may require clipboard permission. Internal Ourdocs rich fragments take priority over accompanying image representations. Plain-text paste and code blocks retain their text alternative. Browser interop extracts files; the document-scoped image controller handles validation, reservation, upload, and retries for both paste and file selection.

Image paste applies the entire fragment as one edit before starting attachment preparation. It splits prose at the caret or replaces the selection, preserves the order of text and images, and retains quote and table-cell scope. A paste accepts up to sixteen images, each within the existing 10 MiB PNG/JPEG/WebP limit. Supported remote HTML images are fetched through the document attachment service.

Each placeholder is a regular image block with a stable document-scoped attachment identity. The attachment reservation derives the same identity using the authenticated writer and paste request key. Collaborators can see, move, or remove the placeholder before the reservation exists. Images become viewable in the same blocks as preparation succeeds, without a second document edit or undo entry.

The inserting browser can show a temporary local preview after reading file dimensions. The block reports upload and preparation progress and keeps the local preview while the authorized representation decodes. Failures stay inside the image block with a retry action. Removing the last block that references an active paste stops its transfer, releases the local preview, and requests cancellation of its incomplete reservation. Undo can restore the same block and reopen that reservation while the document remains open. Object URLs, file bytes, and remote source URLs stay outside document content and collaboration state.

Run `npm run test:images:paste` for native clipboard events, toolbar paste, local previews during held transfers and representation loads, retry, undo, repeated paste and deletion during an upload, multiple images, quote/cell insertion, internal-fragment precedence, code-context fallback, and reload. Set `OURDOCS_FORCE_FALLBACK=1` to exercise compatibility input. The existing image block suite verifies file-picker previews and progress in both input modes.
