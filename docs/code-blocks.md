# Code blocks and incremental syntax highlighting

Code blocks retain a stable ID, language, optional filename and literal source, including embedded LF, indentation, trailing spaces and UTF-16 text. Code has no inline marks. The picker includes plain text, MoonBit, JavaScript, TypeScript, JSON, Python, Bash, Rust, Go, Java, C, C++, C#, Ruby, PHP, OCaml, WAT, Makefile, Assembly, Common Lisp and Scheme. Assembly uses a generic assembly grammar.

## Editing

Use `/code` or the block menu to create a MoonBit code block. The left side of the header shows the language's file icon and an optional filename field. Enter or blur saves the filename as collaborative metadata, independently of the source and language. On the right, the language selector, Copy code and Code settings appear when the pointer is over the block or a control receives keyboard focus. These actions are visible by default on touch screens. Word wrap and Show line numbers are saved with each code block and shared with collaborators. Line numbers start enabled and follow physical lines, including blank lines. Wrapping starts disabled. Read-only readers see the saved settings and can copy exact source. Controls use the English and Chinese catalogs.

Enter inserts LF and retains the current line's leading whitespace. Shift+Enter inserts a literal LF. Tab inserts two spaces or indents selected lines; Shift+Tab removes one indentation unit. Cmd/Ctrl+Enter creates a following paragraph without splitting the code. At the start of an empty code block, Backspace selects the block and a second press removes it. At the start of populated code, Backspace leaves the block in place. Formatting commands do not add inline marks. Converting between prose and code maps soft lines to/from LF, retaining the one-unit UTF-16 offset contract.

Cmd/Ctrl+A selects the current code block's source, or the block itself when empty. Press it again to select the document.

Limit maximum height lets code scroll once the block reaches an 800:480 width-to-height ratio. Drag the bottom edge or use Up and Down on the focused resize handle to set the block height, including when the source is short. Double-click the edge or press Enter on the handle to restore automatic sizing. The limit and custom height are shared with collaborators and saved with the document. Read-only viewers see the saved height.

Internal clipboard fragments preserve code kinds, languages, filenames and embedded LF independently of block separators. HTML exports `<pre><code class="language-…">`. HTML paste and Markdown fences recognize supported language names and aliases such as `c++`, `makefile` and `lisp`, and preserve literal source. Imported code with an unknown language becomes plain text. Rich content pasted into existing code is inserted as source text.

## Incremental worker

`editor/highlight_worker` is a MoonBit JavaScript executable. Its JavaScript bridge binds Tree-sitter APIs. MoonBit owns revisions, sequential edit validation, UTF-16 positions, capture categories and overlapping highlight resolution. The browser sends at most one request per block at a time and queues subsequent committed changes. It applies returned ranges only to matching source revisions. Scoped CSS Custom Highlights color source without adding syntax nodes or CRDT marks.

The code palettes adapt GitHub Light Default and GitHub Dark Default to the editor's token roles and follow the workspace appearance without reparsing.

The first `open` sends source once and creates a parser and tree. Later `edit` requests contain a base revision, a newer revision and sequential `{ start, end, text }` changes. Each change is relative to the preceding change's result. The worker validates the whole batch before committing it, rejecting invalid offsets, split surrogate pairs and oversized source. It calls `tree.edit` for every accepted change, then `parser.parse(source, oldTree)` once per batch and deletes the replaced tree. Viewport-only `query` requests and selection changes do not parse again. Changing language closes the old parser and starts a new generation.

The browser derives changed intervals from consecutive domain projections. Worker transport carries deltas, but the editor still projects complete text and Tree-sitter receives the worker's source string together with its edited old tree. Incremental parsing does not make projection, offset calculation or copying constant-cost.

Code near the viewport receives syntax ranges before it enters view. Short source is highlighted as a whole, and short unwrapped blocks keep their line numbers ready. Longer source is queried with a margin around the visible range. Idle parsers outside the margin are released. At most 16 blocks are open per editor. The worker independently limits documents to 32 and source to 2,097,152 UTF-16 units. Parsing has a 150 ms progress budget, querying a 200 ms budget, captures a 20,000 limit and transport a five-second watchdog. Missing resources, errors or exhausted budgets preserve editable source as plain text. Disposal terminates the worker, clears timers, removes styles and retires highlights.

MoonBit resolves overlapping captures with a sweep and priority queue in `O(n log n)`. Comments take precedence over tokens; tokens take precedence over broad string captures, preserving interpolation colors. Later captures win equal-priority ties. Results are sorted, non-overlapping and viewport-clipped; adjacent equal colors merge.

This version does not add block or line virtualization, document search, language autodetection, an LSP or completion. Source remains in the normal document DOM and existing selection model.

## Assets

The npm lockfile pins `web-tree-sitter` 0.27.2 and prebuilt grammar packages. Each worker shares grammar assets loaded on demand by language while keeping block parsers, queries and trees independent. `scripts/syntax-assets.mjs` assembles the required `/syntax/v1/` assets and the optional `/syntax/languages/` assets for previews, browser fixtures and production. TypeScript composes JavaScript and TypeScript highlight queries. The PHP grammar covers fenced code with or without opening tags. Packaged resources include third-party licenses and upstream grammar revisions.

`editor/syntax/moonbit.wasm` vendors the official Tree-sitter MoonBit GitHub Pages build from source revision `389cc6c59c1da40e1be1d0e7c78a2546f642bce0`, under the accompanying `MOONBIT-LICENSE`. The assembler verifies SHA-256 `da01afaedb937841e1d93f9e5c8df3d0cb659d329d2f37444d27087dfb0b9e67` without fetching from the mutable Pages URL. `editor/syntax/moonbit.scm` matches this grammar's node names; when replacing the grammar, review the query together with the new binary and checksum.

The offline shell includes the syntax manifest hash in its build identity. Installation verifies and caches the complete resource cohort before activation. Failed or mixed installs retain the preceding application build. Private document responses are not cached by the syntax resource path.

## Persistence and compatibility

Code requires document schema 5 and Hello capability `awareness-v1;block-order-v1;list-v2;code-v1`. Pre-code clients can open schemas they support but cannot read or write schema-5 content. The frontend checks loaded schemas and server confirmation before exchanging content.

The first accepted code save activates database version 6 and the schema-5 constraint in the same transaction as the canonical CRDT save. Startup leaves an older database's version unchanged. Failed saves roll back activation. Stored schemas never decrease after undo or conversion, protecting readers from retained CRDT feature history. Recovery after activation requires a database-version-6-capable binary and schema-5-capable clients.

## Verification

Run `moon check`, `moon fmt --check`, `moon test` and `moon test --target native editor/core editor/collab editor/sync`. Start `npm run preview:editor`, then run `npm run test:editor:code-block` and `npm run test:editor:syntax`. Both accept `OURDOCS_EDITOR_BROWSER=webkit` and `PLAYWRIGHT_CHANNEL=chrome`; code-block acceptance also supports `OURDOCS_EDITOR_POLYFILL=1`. Editor CI includes both new suites.

Worker acceptance compares incremental highlights and parse-error state with fresh parses in every grammar, checks retained-tree counters, viewport queries, stale revisions, atomic batch rejection and multiline Unicode changes. Core/collaboration tests cover literal source, indentation, conversions, clipboard, undo, moves, concurrent language changes and rejoining. Backend tests verify transactional activation, old-writer rejection and recovery. `npm run test:persistence:browser` additionally checks exact source and highlighting after reload and native server restart. Captures remain under ignored `.preview/editor-code-*` and are included in CI evidence.
