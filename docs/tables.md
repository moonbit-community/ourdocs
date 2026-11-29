# Document tables

Tables are native document blocks. They share the document's input root, collaboration session, rich-text blocks, and undo history.

## Insert and edit

The slash menu and shared block insertion menus offer Table. A new table has three rows and three columns, defaults to centered block alignment, fills the document width, uses its first row as a header, and assigns its final column to absorb remaining width. Existing table alignment remains unchanged. Table actions independently toggle Header row and Header column. These change semantics and styling; they never hide or add data.

Tables, quotes, and text use the same capability-derived block actions. Insert above/below operates beside the selected structural block. The top-left grid selector selects the whole table and opens its floating toolbar. Its drag grip moves the complete subtree through the shared block drag controller. The selection toolbar's More menu contains header toggles, table alignment, a row-height reset, and Clear cells. The table block handle opens the structural block menu. A cell's child blocks use the existing global handle and container rules. Moving the last child out leaves an empty paragraph in the source cell.

Table borders follow the same block spacing as nearby paragraphs. The separate anchored control layer keeps axis controls paintable without extra top or bottom space in the document scroller. Revealing controls does not change document layout. Document, quote, and cell content share the same paragraph spacing; cell scopes do not override the block rhythm.

Axis controls sit outside the horizontal scroller and move with the document's scroll layer. Their own clip limits the column strip to the table viewport. Native CSS anchors attach them to the scroll viewport, rendered rows, and column tracks that share the grid's fixed/fill sizing. There is no JavaScript positioning fallback or automatic placement flipping for these controls. The control layer owns its gutter reserve; the content scroller has no negative margins or chrome padding, so nested scrollbars stay inside the cell content bounds. Control geometry cannot enlarge table scroll bounds; pointer hit testing and drag commands remain browser interop.

Row and corner controls use the viewport as their default scroll anchor. A row contributes only its vertical offset from the grid; this keeps page scrolling and table scrolling in one coordinate system. The layer's clipping edges follow the visible grid and viewport bounds, including centered and nested tables.

Column selectors have a dedicated clipping strip matching the horizontal viewport exactly. Insertion and resize controls remain in the outer control layer, which retains space for edge buttons. A partially visible column cannot paint selector background beyond either viewport edge.

Insertion, resize, and row/column reorder guides share a native anchored layer clipped to their owning table viewport. Browser interop selects the stable row or column anchor and before/after edge; it never writes guide coordinates. Visible guides follow page scrolling, table scrolling, and resize previews without waiting for another pointer event.

Enter creates a paragraph inside the cell. Tab and Shift+Tab navigate visible cells. Tab from the final cell enters the following block, creating a trailing paragraph if necessary. Backspace at the start of an empty cell moves to the end of the previous visible cell. From an empty first cell, Backspace moves to the end of the preceding block if one exists. At the start of a populated cell, the caret stays in place. Cmd/Ctrl+Enter in a top-level cell text block advances to the next column; at a row boundary it inserts a row below and enters its first cell.

## Width and cell styles

Rendering uses a native fixed-layout table and colgroup. Fixed columns store pixel widths; zero or one column can absorb the remainder with an 80-pixel minimum. Horizontal overflow belongs to the table scroller when its minimum exceeds available document width. Left/center table alignment is visible when the table is narrower than its container.

Nested tables use native horizontal scroll chaining. The inner table consumes wheel motion while it can scroll; when it has no horizontal overflow or reaches an edge, the gesture can continue in an ancestor table.

Every visible vertical cell border can resize the column to its left; every horizontal border can resize the row above. Selection handles retain their own hit targets. Merged cells expose only their real outer borders. Pointer resizing previews geometry and commits at release as one undoable action. Arrow keys also adjust a focused resize grip. Cancellation discards the preview. Resizing a fill column gives it a fixed width.

Row heights are content-respecting minimums stored by stable row identity. Content can expand beyond them without clipping. Double-clicking a border resets the preceding column to its default 120-pixel width or clears the preceding row's minimum. Double-clicking a column selector also assigns remaining-width fill; double-clicking a row selector clears its height. More includes selected-axis size reset, and the table block menu clears all row heights in one undoable action.

Horizontal and vertical alignment belong to stable cells. They move with the cells and share row, column, and rectangle commands. The alignment split control directly applies horizontal center. Its menu separates left/center/right from top/middle/bottom and leaves mixed groups unchecked.

Documents, quotes, and cells use one shared block flow: first and last children have no outer margin, and adjacent children share the twelve-pixel paragraph gap. This applies to prose, headings, quotes, lists, code, images, dividers, and nested tables without changing intrinsic block padding. Row and column selectors sit three pixels from the grid. Grid selections paint a translucent overlay above the complete cell subtree, preserving child backgrounds while tinting nested tables, media, and code consistently.

## Selections and controls

Numeric axis controls select rows or columns. Dragging a selector creates a contiguous range; Shift+click extends from the anchor. A cell's top-left control selects that cell. Dragging creates a rectangle; after selecting a cell, Shift+clicking another cell also selects the rectangle. Ordinary content clicks enter editing.

Drag selections and fill previews share midpoint thresholds on each axis. They expand only after crossing the next row or column midpoint and contract only after crossing the preceding midpoint. Shift-click remains immediate. Active row/column drop placeholders use a separate drag-feedback layer, so hiding passive hover controls cannot hide the destination.

Cell and axis selections, fill dragging, and axis reordering share one frame-based edge-scroll loop. Holding the pointer near a horizontal viewport edge scrolls the innermost table that can consume the gesture, then its ancestors; the page or a scrollable document container moves near a vertical edge. Selection endpoints and previews advance after each scroll even while the pointer stays still. Release, cancellation, blur, and unmount stop the loop.

All grid selections use one stable-ID anchor/focus model and one floating toolbar. Format buttons, the color split button, and palette are shared with text selection. Copy, formatting, colors, alignment, and clear apply to the full selection. Axis selections also support deletion and dragging the selected axis group. Less frequent actions live under More.

Effective selection kind follows expanded coverage: all cells use the whole-table toolbar and selector, all rows in a subset of columns use column controls, and all columns in a subset of rows use row controls. The same selectors highlight regardless of how the selection was made. Gesture endpoints and their source mode stay separate, so dragging or Shift-clicking back from a whole-table range can contract it again.

The toolbar stays outside the selection with an eight-pixel gap where space allows. Inside the document scrollport, the toolbar uses content coordinates and follows the document's overscroll motion. Standalone editors use CSS anchors where supported. The palette anchors horizontally to its color control and vertically outside its toolbar. Selection tools use the existing shared hover lock and hide block handles.

One unmerged cell selection exposes a bottom-right fill square. Dragging it previews a rectangle, then copies the source's complete rich blocks into independent destination cell scopes at release. Formatting and nested quote structure survive; cell alignment and row heights remain destination properties. Filling is one undo item and does not traverse merged cells. Escape or an interrupted pointer operation leaves content unchanged.

Menus and selection tools publish the shared hover lock. Passive block and table affordances obey it, including cell selectors, insertion points, and resize hints. Axis selectors remain explicit controls for their structural table owner: a grid selection, selected cell text, the table block menu, or any descendant block menu. Other tables stay locked. Hover entrance is delayed, exit retains a short grace period, and active pointer gestures preserve presence to avoid flicker.

Only a real hit on table content starts revealing passive axis controls. Their gutter and selectors retain an already visible table but cannot reveal hidden axis controls. Row and whole-table selectors stay inside the clipped control viewport when the grid scrolls horizontally. Cell child handles keep their existing shared DOM-owned hover regions.

Passive hover zones and actionable axis controls occupy separate anchored layers. Quote decoration wins passive table zones; revealed row and column buttons sit above decoration and remain clickable. Hidden axis buttons do not intercept pointer hits. The browser's actual DOM hit determines ownership in either case, including nested and clipped tables.

Resize, fill, and block/axis drags lease platform input through the shared editor bridge. The lease detaches EditContext or its textarea adapter, releases text focus, and rejects text input and paste without changing the logical selection. The final lease release restores typing after completion or cancellation. This avoids leaving an active, blinking text cursor underneath a pointer editing gesture.

The table block menu includes the reusable tips component. Each opening starts at a random tip, then advances every 15 seconds while unpaused. All tips share the largest message footprint, so rotation does not move the menu. Hover pauses the timer and reveals translucent previous/copy buttons. Both native text selection and copying the complete tip, including its light-bulb emoji, are supported. Shortcuts use shared platform-aware keycaps.

Blocks and axis groups share drag feedback and cleanup. After the drag threshold, the original handle or toolbar hides, content dims, a structural preview follows the pointer, and a line marks the destination. Escape, cancellation, blur, and invalid destinations leave content unchanged.

Dragging above or below a container targets its outer boundary before its descendants. Nested tables can move into document scope even when the outer table is the document's only block and has no neighboring paragraph. Quotes use the same boundary rule. Hidden resize grips never intercept a nested table's selector.

The visible block drop indicator and release command share one resolved destination plan, including stable target identity, structural scope, and before/after placement. Release commits the displayed plan without another hit test. If the target disappears or changes parent before release, the gesture cancels instead of moving into an unpreviewed scope.

## Merge and split

Rectangular selections offer Merge cells; selecting a merged cell offers Split cells. Merging preserves nonempty blocks and rich formatting in row-major order with stable identities. Redundant empty paragraphs are omitted. Splitting keeps combined content in the top-left cell and creates independent empty paragraphs in the other cells. Each operation undoes in one step.

Native rowspan/colspan renders merged regions recorded by stable row/column IDs. Intersecting selections expand around complete merged rectangles. Axis controls belong to the grid overlay, so merging never removes an axis control. Interior insertion extends a merged span. Deleting its original anchor preserves remaining content. Reordering expands intersected merges as structural groups.

Internal clipboard fragments preserve styles and merges while assigning new destination identities. HTML import/export supports bounded spans. Imported HTML still passes the inert, bounded parser and is never mounted directly.

Moving a container rebases its complete historical subtree, including markers in deleted rows or columns, in the same undo transaction. Dormant axes remain available to history but cannot place a live table during projection. Each cell's content is projected from its stored container path.

Row, column, and rectangular selections copy as table fragments through the same MIME codec as text selection. Native events, shortcuts, and toolbar buttons share the implementation. Pasting into prose inserts a table. Pasting into a grid selection requires matching dimensions and merged-cell topology and replaces content in one undo item. The paste button appears only for a known matching clipboard layout; the actual clipboard is rechecked before mutation. Source fixed widths and explicit remaining-width columns survive internal and HTML interchange; an unmarked HTML table never acquires a guessed fill column.

Selection toolbar group order is shared across text and grid hosts. Hosts supply only supported controls, and the shared layout places clipboard controls, text formatting, colors, alignment, and structural actions consistently.

## Collaboration and storage

Text remains in the existing document rich-text CRDT. The structural intention log ourdocs.tables.v1 records row/column changes, widths, headers, styles, merges, and splits by stable IDs. The existing undo manager tracks local commands, not remote updates. Concurrent row/column intersections use deterministic paragraph IDs and materialize when edited.

Explicit table removal retires the structure and historical cell contents, including removed axes, so hidden old markers cannot resurrect it. Authorization stays in backend space/document queries. Tables require document schema 8 and table-v1; SQLite schema activation transactionally advances its document-state constraint to user_version 9. The frontend derives its load capability from the shared protocol.

Limits are 200 rows, 32 columns, and 4,000 logical cells, plus existing document and clipboard bounds. Tables can be nested inside cells through insertion, drag and drop, or paste. Cell navigation and structural controls target the innermost table; copying, undo, collaboration and durable restoration preserve the complete subtree. The shared 32-level block nesting bound still applies.

## Verification

- npm run test:editor:tables covers grid editing, shared controls, selections, styles, widths, drag feedback, merge/split, undo, Unicode, and peer convergence.
- npm run test:editor:container-exit-drag covers extracting nested tables above and below table/quote containers without neighboring paragraphs, preserving source cell placeholders, peer convergence, and one-step undo.
- npm run test:editor:table-axis-scroll checks control geometry and actual selection hits while the page and nested tables scroll, including centered tables and CSS zoom. OURDOCS_EDITOR_ZOOMS selects a comma-separated zoom matrix.
- npm run test:editor:table-guides verifies insertion, resize, and reorder guides while the page and nested table viewports scroll.
- npm run test:tables:persistence verifies isolated database save, reload, server restart, subsequent editing, and merged/split recovery.
- npm run test:editor:ci includes tables with native and compatibility input alongside existing editor regressions.
- MoonBit core/collaboration tests cover concurrency, structural history, cell boundaries, anchor deletion, duplication, and clipboard. Backend tests cover transactional activation and reload.

OURDOCS_EDITOR_URL selects an existing playground; OURDOCS_EDITOR_BROWSER=webkit selects WebKit; OURDOCS_EDITOR_POLYFILL=1 selects compatibility input. Captures and isolated databases remain in ignored .preview directories.
