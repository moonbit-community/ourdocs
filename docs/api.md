# Ourdocs REST API and CLI

The public REST API starts at `/api/v1`. Visit `/api/v1/docs` on your Ourdocs server for the browsable reference or fetch `/api/v1/openapi.json` to import its generated OpenAPI contract.

## Authentication

Create a space-scoped token by following the [token setup instructions](mcp.md#create-and-revoke-a-token). The same token works with REST, the CLI, and MCP. Requests send `Authorization: Bearer TOKEN`. The service checks the selected spaces against current membership and filters out unavailable documents. Create and append require write access.

## REST endpoints

| Method | Path | Result |
| --- | --- | --- |
| `GET` | `/api/v1/spaces` | Token-accessible spaces. |
| `GET` | `/api/v1/spaces/{space_id}/documents?query=...` | A page of literal title and body-block matches. Optional `limit` (1–50, default 20) and `cursor`. |
| `GET` | `/api/v1/documents/{document_id}` | Markdown, document metadata, revision numbers, and conversion warnings. |
| `POST` | `/api/v1/spaces/{space_id}/documents` | New Markdown document. Send `title`, `markdown`, `request_id`, and an optional `folder_id`. Returns 201 for a new document and 200 for a retry. |
| `POST` | `/api/v1/documents/{document_id}/append` | Updated body revision. Send `markdown`, `expected_revision`, and `request_id`. |

Search may return an empty page with `has_more` set to `true`. Pass `next_cursor` on the next request. Document writes accept Markdown up to 512 KiB in JSON request bodies. The backend caps encoded bodies at 4 MiB. A reverse proxy can enforce a smaller limit.

The `request_id` is a caller-generated 32-character lowercase hexadecimal value. Reuse the same ID and input after a timeout or ambiguous result. Reusing an ID with different input returns 409 with `error.code` set to `idempotency_conflict`. A stale append returns 409 with `error.code` set to `revision_conflict` and `error.body_revision` set to the current revision. Read the document before deciding whether to submit a new append.

## CLI

Build the native client from the repository root and install it as `ourdocs`. Release bundles also include an `ourdocs` executable.

```sh
moon build backend/cli --release
mkdir -p "$HOME/.local/bin"
install -m 755 _build/native/release/build/ourdocs/backend/cli/cli.exe "$HOME/.local/bin/ourdocs"
```

Set `OURDOCS_URL` to the server origin and provide the token through `OURDOCS_TOKEN` in the process environment. Use `--url` to override the origin for a command. Remote servers require HTTPS. Plain HTTP is available for loopback preview servers.

```sh
ourdocs spaces
ourdocs search product "release notes" --limit 10
ourdocs read doc-123
ourdocs read doc-123 --markdown
ourdocs create product --title "Release notes" --file release.md --request-id 0123456789abcdef0123456789abcdef
printf '\n## Follow-up\n' | ourdocs append doc-123 --revision 1 --request-id fedcba9876543210fedcba9876543210
```

Successful commands write JSON to stdout. Use `read --markdown` for raw Markdown. Create and append read UTF-8 Markdown from stdin by default or from `--file PATH`. REST errors write JSON to stderr and exit with status 1. Argument or input errors also exit with a nonzero status.

Run `npm run test:mcp` to verify REST, the CLI, OpenAPI, and both MCP transports against a disposable SQLite fixture. Set `OURDOCS_TEST_PG_DSN` to run the same suite against a disposable PostgreSQL database.
