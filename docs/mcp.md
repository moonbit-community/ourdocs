# Ourdocs MCP server

Ourdocs exposes MCP over Streamable HTTP at `/mcp` and over stdio through the existing native server executable. Both transports use the same tools, token scopes, space membership checks, document grants, and canonical CRDT state.

The HTTP endpoint accepts the MCP `2026-07-28` stateless protocol. It shares the Ourdocs MoonBack process and listener. The current handlers return JSON responses and do not use progress streams or long-running MCP subscriptions. Stdio uses the SDK transport and accepts the SDK's supported protocol eras.

## Create and revoke a token

Create a token while signed in to Ourdocs. The token is shown only in the creation response. Ourdocs stores its SHA-256 digest. Tokens expire after 90 days. By default, a token is limited to the user's main space. Pass `space_ids` to select the accessible spaces for the token. Read access is the default; set `write` to `true` only when the agent needs to create or append documents.

```sh
curl -X POST 'https://ourdocs.example/api/account/mcp-tokens' \
  -H 'Content-Type: application/json' \
  -H 'X-Ourdocs-Request: 1' \
  -b 'ourdocs_session=YOUR_SESSION_COOKIE' \
  --data '{"label":"Release assistant","write":true,"space_ids":["product"]}'
```

List active tokens with `GET /api/account/mcp-tokens`. The response includes each token's selected space IDs. Revoke one with `DELETE /api/account/mcp-tokens/:id`, using the returned token ID. These management routes require the signed-in browser session and the same request-source protection as other account mutations.

The token grants the selected scope and continues to obey the user's current space membership, document grants, and trash visibility. It also works with the [REST API and CLI](api.md). Revocation applies to new requests across these interfaces.

## Connect over Streamable HTTP

Configure an MCP client to connect to `https://ourdocs.example/mcp` and send the token as a Bearer credential. The MCP request's `Origin`, when present, must match the configured `OURDOCS_ORIGIN`. The `Host` header must also match that origin. The endpoint validates `MCP-Protocol-Version`, `Mcp-Method`, and, for named operations, `Mcp-Name` against the JSON-RPC body.

The token is an Ourdocs opaque Bearer token. OAuth discovery and interactive authorization are not implemented yet, so the MCP client must support a configured Bearer credential.

## Connect over stdio

Start the native server executable with the `mcp-stdio` argument and pass the database path and token in its environment. Set `OURDOCS_PG_DSN` to use PostgreSQL. Standard output carries MCP messages. Use HTTP for writes that need to update active collaboration rooms immediately.

```json
{
  "mcpServers": {
    "ourdocs": {
      "command": "/opt/ourdocs/current/server.exe",
      "args": ["mcp-stdio"],
      "env": {
        "OURDOCS_DB": "/srv/ourdocs/data/ourdocs.sqlite",
        "OURDOCS_MCP_TOKEN": "odmcp_TOKEN_VALUE"
      }
    }
  }
}
```

## Tools and resources

| MCP name | Scope | Purpose |
| --- | --- | --- |
| `list_spaces` | Read | List spaces available to the authenticated user. |
| `search_documents` | Read | Search titles and canonical body blocks in one space. Results include a literal excerpt, matching block ID, and body/title revisions. `limit` defaults to 20 and is capped at 50. |
| `read_document` | Read | Return Markdown, document metadata, body/title revisions, and conversion warnings. |
| `create_document` | Write | Create a Markdown document in a space or folder. Provide a stable 32-character lowercase hexadecimal `request_id` so a retry does not create a duplicate. |
| `append_document` | Write | Append Markdown when `expected_revision` matches the current body revision. A conflict returns the latest revision. Reuse the same request ID only for an exact retry. |
| `ourdocs://documents/{document_id}` | Read | Read an authorized Markdown snapshot with revision metadata. |

Search checks exact case-insensitive substrings in titles and CRDT text blocks. Each page scans up to 64 authorized documents. Follow `next_cursor` while `has_more` is true, even if a page has no matches. Search currently covers titles and body blocks. Append accepts Markdown text and does not upload image blocks. Deletion, sharing, and comment operations are not exposed through MCP.

## Local verification

Run `npm run test:mcp` for an isolated HTTP and stdio round trip, including space scoping, read-only tokens, revision conflicts, token revocation, and MCP 2026-07-28 request headers. Set `OURDOCS_TEST_PG_DSN` to a disposable PostgreSQL test database to run the same checks there. Start the native MCP server against a local preview database with `OURDOCS_MCP_TOKEN` set and `server.exe mcp-stdio`. For the remote endpoint, start the ordinary Ourdocs server and connect to `/mcp` on its configured origin.
