# Code blocks and incremental syntax highlighting

Code blocks retain a stable ID, language, optional filename and literal source, including embedded LF, indentation, trailing spaces and UTF-16 text. Code has no inline marks. The searchable picker covers the 152 lexers in the pinned `@pierre/highlights` release, plus plain text. Common Lisp and Scheme retain separate document IDs and share a lexer in Pierre. The selector recognizes aliases such as `kt`, `tf` and `yml`.

## Editing

Use `/code` or the block menu to create a MoonBit code block. The left side of the header shows the language's file icon and an optional filename field. Enter or blur saves the filename as collaborative metadata, independently of the source and language. On the right, the language selector, Copy code and Code settings appear when the pointer is over the block or a control receives keyboard focus. These actions are visible by default on touch screens. Word wrap and Show line numbers are saved with each code block and shared with collaborators. Line numbers start enabled and follow physical lines, including blank lines. Wrapping starts disabled. Read-only readers see the saved settings and can copy exact source. Controls use the English and Chinese catalogs.

Enter inserts LF and retains the current line's leading whitespace. Shift+Enter inserts a literal LF. Tab inserts two spaces or indents selected lines; Shift+Tab removes one indentation unit. Cmd/Ctrl+Enter creates a following paragraph without splitting the code. At the start of an empty code block, Backspace selects the block and a second press removes it. At the start of populated code, Backspace leaves the block in place. Formatting commands do not add inline marks. Converting between prose and code maps soft lines to/from LF, retaining the one-unit UTF-16 offset contract.

Cmd/Ctrl+A selects the current code block's source, or the block itself when empty. Press it again to select the document.

Match brackets is a saved code block option that starts enabled. It highlights matching parentheses, square brackets, and braces next to the caret. Comments, strings, and regular expressions are excluded when the lexer identifies them. Expressions embedded in strings can match their delimiters.

File icons use the MIT-licensed Material Icon Theme, with a dedicated MoonBit icon. Exact filenames and recognized suffixes take priority over the selected language. The bundled icons work offline and use the theme's light variants when available.

Selections that cross block boundaries include whole code blocks. Text outside those blocks follows the selection endpoints, and selections within one code block use character offsets.

Limit maximum height lets code scroll once the block reaches an 800:480 width-to-height ratio. Drag the bottom edge or use Up and Down on the focused resize handle to set the block height, including when the source is short. Double-click the edge or press Enter on the handle to restore automatic sizing. The limit and custom height are shared with collaborators and saved with the document. Read-only viewers see the saved height.

Internal clipboard fragments preserve code kinds, languages, filenames and embedded LF independently of block separators. HTML exports `<pre><code class="language-…">`. HTML paste and Markdown fences recognize supported language names and aliases such as `c++`, `makefile` and `lisp`, and preserve literal source. Imported code with an unknown language becomes plain text. Rich content pasted into existing code is inserted as source text.

## Mermaid diagrams

Use `/mermaid` to insert an editable example, choose Mermaid in the code language picker, or import a `mermaid` fenced block. The floating layout control offers Source, Side by side and Preview. The split view stacks the two panes in narrow blocks. A reader can switch between the diagram and its source. Layout choices last while the document is open. Reopening or refreshing the document shows existing diagrams in Preview. Collaborators share the source.

The preview controls show zoom relative to the fitted view. Use the buttons or scroll over the diagram to zoom. Drag anywhere on the diagram canvas to pan, even when the diagram fits or is outside the canvas. Reset view restores 100% and recenters the diagram. In Preview layout, clicking the diagram selects the whole block. Backspace at the start of the following paragraph selects the diagram, and a second Backspace deletes it. When the following paragraph is empty, the first press also removes that paragraph.

The application loads its pinned Mermaid renderer when a preview approaches the viewport. An isolated browser frame generates SVG and the editor displays it as an image. The last measured dimensions sync with the document so a loading preview can reserve the same space on another device. An editor saves the dimensions after a successful render. A syntax error leaves the original source available for editing. Once the renderer is loaded and verified by the app shell, it can be reused offline. Markdown export preserves the Mermaid fence and its source.

## Incremental worker

`editor/highlight_worker` is a MoonBit JavaScript executable that uses Pierre's `LiveTokenizer`. MoonBit owns revisions, sequential edit validation, UTF-16 positions and token colors. The browser sends at most one request per block at a time and queues subsequent committed changes. It applies returned ranges only to matching source revisions. Scoped CSS Custom Highlights color the original source text nodes.

The code palettes adapt GitHub Light Default and GitHub Dark Default to the editor's token roles and follow the workspace appearance without reparsing.

The first `open` sends source once and creates a tokenizer. Later `edit` requests contain a base revision, a newer revision and sequential `{ start, end, text }` changes. Each change is relative to the preceding change's result. The worker validates the whole batch before committing it, rejecting invalid offsets, split surrogate pairs and oversized source. Pierre receives one UTF-16 replacement that covers the batch, then retokenizes from the change. Viewport-only `query` requests read retained results. Changing language starts a new generation.

The browser derives changed intervals from consecutive domain projections. Worker transport carries deltas. The editor still projects complete text, and the worker retains the source needed to validate and apply those deltas.

Code near the viewport receives syntax ranges before it enters view. Short source is highlighted as a whole, and short unwrapped blocks keep their line numbers ready. Longer source is queried with a margin around the visible range. The editor releases idle tokenizers outside the margin and keeps at most 16 blocks open. The worker independently limits documents to 32 and source to 2,097,152 UTF-16 units. Tokenization has a 150 ms budget, queries have a 200 ms budget, captures have a 20,000 limit, and transport has a five-second watchdog. The worker checks elapsed time after the synchronous tokenizer returns. Errors or exhausted budgets preserve editable source as plain text.

Pierre supplies ordered, disjoint token records. MoonBit clips and colors them in one pass, merging adjacent ranges of the same color.

The first bracket query for the current block and source revision builds a pair index in a linear stack pass over the tokenized source. The worker retains one index and resolves further caret lookups in constant time. Source edits invalidate the index. The lookup includes pairs outside the syntax viewport, while plain text code uses its literal characters.

This version does not add block or line virtualization, document search, language autodetection, an LSP or completion. Source remains in the normal document DOM and existing selection model.

## Assets

The npm lockfile pins `@pierre/highlights` 0.5.2. Its standalone WebAssembly bundle includes the lexers and loads once per worker. `scripts/code-language-catalog.mjs` generates the shared MoonBit catalog from the pinned package. Run it after updating the dependency, then run `moon fmt`. Asset packaging verifies the catalog and includes Pierre's license and notice.

`scripts/syntax-assets.mjs` packages the worker and the Pierre bundle in `/syntax/v1/`. The service worker still recognizes optional syntax assets in older installed builds.

The offline shell includes the syntax manifest hash in its build identity. Installation verifies and caches the complete resource cohort before activation. Failed or mixed installs retain the preceding application build. Private document responses are not cached by the syntax resource path.

## Persistence and compatibility

Code requires document schema 5 and Hello capability `awareness-v1;block-order-v1;list-v2;code-v1`. Pre-code clients can open schemas they support but cannot read or write schema-5 content. The frontend checks loaded schemas and server confirmation before exchanging content.

The first accepted code save activates database version 6 and the schema-5 constraint in the same transaction as the canonical CRDT save. Startup leaves an older database's version unchanged. Failed saves roll back activation. Stored schemas never decrease after undo or conversion, protecting readers from retained CRDT feature history. Recovery after activation requires a database-version-6-capable binary and schema-5-capable clients.

Saving a code block using a language outside the original catalog requires document schema 13 and adds `code-lang-v1` to the previous Hello capability string. The first accepted save or import of such a block activates database version 14 in the same transaction. Existing documents keep their schema until a change uses an expanded language. Inline formulas require reader schema 14 and activate database version 15.

## Verification

Run `moon check`, `moon fmt --check`, `moon test` and `moon test --target native editor/core editor/collab editor/sync`. Start `npm run preview:editor`, then run `npm run test:editor:code-block` and `npm run test:editor:syntax`. Both accept `OURDOCS_EDITOR_BROWSER=webkit` and `PLAYWRIGHT_CHANNEL=chrome`; code-block acceptance also supports `OURDOCS_EDITOR_POLYFILL=1`. Editor CI includes both new suites.

Worker acceptance opens the entire Pierre catalog and compares incremental highlights with fresh tokenization across representative languages. It covers string interpolation, viewport queries, stale revisions, atomic batch rejection and multiline Unicode changes. Backend tests verify transactional activation and old-writer rejection. `npm run test:persistence:browser` checks exact source and highlighting after reload and native server restart. Captures remain under ignored `.preview/editor-code-*`.
