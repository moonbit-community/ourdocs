# Authenticated document editor surface

## Direction

This is an Operate extension of the established Ourdocs paper, not a replacement visual identity. The user opens an existing space document, edits its body, and understands whether changes have reached durable storage. The sidebar, workspace back link, title, author metadata and language controls retain their incumbent roles.

The desktop composition places quiet save and online-member rows after metadata, followed directly by the document body. Formatting appears in a floating toolbar only for a noncollapsed local selection; block controls appear in the margin on hover. Prose stays on the same centered paper with the platform font stack and 16px reading text. Blue continues to identify actions and text selections. Save failures use the existing error color and actionable text. No new imagery or decorative motion is introduced.

At narrow widths the incumbent sidebar collapses into a header. Floating menus and the link form clamp to the viewport; the document stays unobstructed until an action needs controls. The document body retains its measure and avoids horizontal scrolling. Browser focus and composition remain owned by the existing editor adapter.

## Feedback and behavior

A connection label distinguishes connecting, catching up, live sync and reconnecting. A polite status region separately distinguishes unsaved changes, saving, saved, and save errors. A visible save/retry button appears next to it and disables during an outstanding acknowledgment or composition. Transport failures retain the editor and reconnect automatically; policy or invalid-state errors expose explicit retry. Navigation and sign-out request confirmation before discarding unsaved work. Locale changes preserve content, selection, undo history and outstanding work.

See [Document persistence](document-persistence.md) for authentication, version conflicts, storage and lifecycle details. The playground and authenticated editor share one formatting component in `frontend/editor_ui/`.

## Verification evidence

The production-build persistence acceptance suite covers reload and native-server restart recovery, two-user merges, local undo, typing during an acknowledgment, IME ownership, failure/retry, localization and narrow overflow. The existing workspace suite still covers navigation, route disposal and session boundaries. The realtime suite adds incremental delivery, handshake ordering, disconnect/reconnect, session revocation and malformed protocol traffic. Browser evidence stays under ignored `.preview/persistence-*` and `.preview/realtime-*` directories and is uploaded as MR attachments for review.

The UI finish review was performed in-thread after delegated review attempts returned acknowledgments instead of findings. Its disposition was **ship** for this local extension, with no material findings in the captured default layouts. This is not independent design approval or a claim to have certified OS-level IME, mobile keyboards or screen-reader editing.

## Online members and remote selections

The presence row sits between save status and the formatting toolbar. It reports distinct authenticated people, shows up to five named identity avatars and an overflow count, and annotates multiple windows belonging to one person. Offline status clears the roster and explains that member information is unavailable. English/Chinese copy comes from the locale catalogs.

Six muted identity colors pair an avatar with that person's remote caret and selection; color supplements the visible name. Peer selections use CSS Custom Highlights with lower priority than the local selection. Caret lines and short name tags use a pointer-transparent layer outside the text surface. Rendering waits for the matching document projection, clips to the editor boundary and clears during local composition; it never moves local focus or selection. Each mounted editor owns and disposes its peer highlight names and style registration.

This extends the existing paper and platform typography. The mechanical design detector was run once over the changed UI. Its whole-file findings were palette/type/radius advisories and preexisting font declarations, with no blocking finding; the presence palette and compact utility typography are intentional identity/utility treatments. Desktop and narrow browser captures are stored under ignored `.preview/realtime-*` and uploaded as MR evidence.


## Contextual block editing

The authenticated page and independent two-replica playground both compose `editor_ui.view(editor, language)`. The component owns a block rail, slash/type menu, selection toolbar and isolated link popover. Each mounted editor has its own state/subscription; no login, transport, persistence or route logic enters these controls. The shell includes a localized writing hint. Browser interop supplies viewport geometry, input routing and focus, while command selection/search/lifecycle stays in MoonBit.

A collapsed block prefix beginning with `/` opens type choices filtered by English/Chinese names and aliases. Arrow keys navigate, Enter/Tab confirms, and Escape closes without deleting the literal text. A typed space ends slash search. Hovering a block reveals Insert below and Block actions. Alt+F10 opens block actions without a mouse. The menu converts paragraph/heading/quote type, duplicates rich text and links, or deletes that block without taking a neighboring block's CRDT identity. Plus inserts a fresh paragraph after the target. The handle also supports [collaborative drag sorting](block-sorting.md), with a plain-text preview, blue insertion line, keyboard move actions and a compact vertical gutter when needed.

Selecting text shows type, bold, italic, inline code and link actions. Clicking a formatting button preserves the editor's Custom Highlights selection. Ctrl/Cmd+K opens the link form and transfers focus to its input. The form captures relative selection anchors with inward boundary associations, so boundary insertions received while it is open stay outside the intended link range when applied. Unseen remote insertions remain concurrent with formatting and follow yrs conflict rules; see [selection delivery verification](editor.md#component-commands-and-contextual-chrome). Unsafe URLs show a localized error; apply/remove return focus to the editor. Escape and outside focus/click dismiss the overlay. Type conversion, slash-trigger removal, duplication and deletion produce a single local undo item per action.

Composition takes priority over menu key routing. Editing chrome closes for IME or read-only state; native EditContext and the compatibility textarea retain input ownership. Scoped browser listeners and geometry observers are disposed with the component. CSS Anchor Positioning attaches floating panels to an invisible, out-of-flow selection anchor in the document's scroll chain. Selection/layout changes refresh its content coordinates; scrolling follows through CSS without periodically copying viewport coordinates into the UI model. If logical state temporarily leads the rendered DOM, an already positioned form keeps its last valid placement until new geometry is available, preserving native input focus. Block menus use their live block bounds; the plus/drag rail anchors directly to its hovered block and restores that block’s prior anchor style on cleanup. Native position fallbacks flip/clamp panels at viewport edges; browsers without the required anchor support use absolute positioning and scoped animation-frame scroll/resize updates. Menu keyboard navigation scrolls only its own option list, preserving the document scroll position. Menu options expose listbox/option and active-descendant state, cleared when closed or unmounted. Online presence and remote Custom Highlights remain independently owned.


The contextual-editing increment passed 26 assertions each in native Chromium, forced compatibility Chromium and WebKit. Existing editor acceptance passed 74 Chromium and 164 WebKit assertions. Persistence/workspace acceptance passed 52 and 53 assertions, and realtime/awareness acceptance passed 48. Later increments add [block sorting](block-sorting.md) and [nested bulleted and numbered lists](list-blocks.md), with their own browser/core coverage and realtime persistence checks. Table/code-block document types and native mobile keyboard certification remain outside scope.
