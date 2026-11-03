# Editor playground surface brief

## Purpose and authority

**Mode: Operate.** This standalone surface lets developers and reviewers try the blocks editor: write and format a document, pause delivery, make concurrent edits in Alice and Bob, then resume to observe the merge. Each replica retains its own selection and undo history. The intended action is hands-on editing and comparison of the replicas.

The direction contract in `frontend/public/playground.html` inherits [Ourdocs’ visual system](../DESIGN.md): Feishu-inspired utility chrome, platform fonts, blue interaction states, pale gray workspace, thin separators, and white document surfaces. This is a local extension of that world; the signed-in application adds authenticated database persistence separately. [Editor integration documentation](editor.md) owns API and schema details.

## Layout and hierarchy

The 64px header contains the wordmark/home link, surface name, and persistent English/Chinese switch. A centered work area is capped at 1480px with 36px desktop gutters. The title and live sync status precede connection controls: pause/resume, deliver pending updates, queued-update count, and Bob’s unmount/remount action. Two equal columns, separated by 24px, expose both editors in the desktop first viewport.

Each bordered panel follows the same order: replica name and local read-only toggle; paragraph/heading selector, bold, italic, code, quote, undo and redo; link field with apply/remove actions; document canvas; writing/read-only state and a native document-tree disclosure. Instructional copy and an explicit memory-only preview note close the page. The sample includes a heading, prose and an italic quote.

At 1000px and below, gutters and canvas padding tighten to 24px and the column gap becomes 16px. At 760px and below, editors stack Alice then Bob, main gutters become 16px, header gutters become 20px, and toolbars and connection controls wrap. Bob moves below the first viewport to preserve useful reading space. At 600px and below, the canvas minimum height changes from 420px to 320px and its first-level heading reduces from 30px to 27px. Narrow layout is a responsive presentation, not mobile input-method certification.

## Local type and state decisions

Platform sans remains the sole UI/prose family, with platform monospace for code and document JSON. Compact 11–15px utilities support a 28px page title (25px narrow) and 16px canvas prose at 1.85 leading. Canvas headings use 30/24/20px; the wordmark uses 23px (21px narrow). These surface-specific steps preserve the existing compact-utility/spacious-reading distinction.

Blue still means interaction or selection. The local selection pair is `#c9dbff`/`#172c57`; paused sync uses amber `#875500` alongside explicit status text. Secondary grays (`#434c5c`, `#abb1be`, `#bdc8db`) distinguish utility text and controls; quotes use a quiet `#b4c4e8` rule. Inline code uses a 3px corner. Flat tonal separation carries structure without shadows.

Pressed formatting and locale buttons expose `aria-pressed`; unavailable controls dim and disable. Local read-only or composition state disables formatting/link edits, while undo/redo follow actual history availability. An invalid link exposes `aria-invalid`, a red field border and an alert message. Paused/connected status uses a status role and text as well as color.

## Input, focus and preview limits

Native buttons, selects, fields and disclosures retain keyboard operation. Controls show a 2px blue focus outline with a 3px offset; the editor shows an inset blue focus outline. Formatting commands restore editor focus while preserving its logical selection; the link input keeps ordinary form behavior. Enter splits blocks, Backspace joins them, and usual undo shortcuts act locally. Selection and composition use Custom Highlights, with a DOM caret; reduced motion disables caret blinking.

Run `npm run preview:editor`. No account, backend or database is needed. Two in-memory sessions exchange real binary yrs updates through a local queue; this is not a production collaboration service. Reload resets the sample. Unmounting Bob removes its browser binding while its session continues receiving updates. Local read-only is not authorization. Editing requires CSS Custom Highlights. Chromium uses native EditContext; Safari/Firefox use the editor-scoped shared-textarea adapter. Unsupported browsers receive a localized explanation. Composition preedit replaces its current range, and repeated spaces retain their width. Mobile keyboards, screen-reader editing and every OS input method are not certified.

## Recorded verification

The independent finish review in `.preview/editor-finish-review.md` returned **ship**, with no material fixes. It validated the desktop and 390px full-page captures in `.preview/editor-screenshots/desktop.png` and `mobile.png`, including readable stacking and no horizontal overflow. Existing evidence records 64 Chrome acceptance assertions, 20 passing native editor tests, and a successful final `moon check` / `moon fmt --check`. Browser coverage includes input, focus routing, selection, toolbar/form behavior, clipboard, local read-only updates, lifecycle, localization and Chinese composition with remote delivery.

The 26 findings in `.preview/editor-design-detector.json` are advisory local palette/type/radius differences from a degraded regex pass. The choices above are intentional surface additions; the detector does not establish a parser-clean or computed-contrast audit. The compatibility-input change adds cross-engine functional regression coverage; see [the integration verification instructions](editor.md#verification). Actual Safari operating-system IME behavior still needs manual acceptance; WebKit automation covers the adapter and recorded event orderings.

The scoped-input follow-up passed 68 native Chromium assertions, 130 forced-compatibility Chromium assertions, and 119 assertions each in Firefox and WebKit. A separate WebKit capture run also checked desktop/mobile overflow. Input coverage includes long preedit replacement, final-event orderings, cancellation, repeated commits, CRDT insertion positions, queued remote delivery, unmount/read-only transitions, and composition highlights bounded to the preedit after rendering. The 20 editor core/collaboration tests and workspace check/format checks passed. These automated results do not replace manual Safari operating-system IME acceptance.

The selection-flash follow-up first reproduced stale selection retention at compositionstart in WebKit, then passed 135 assertions each in WebKit and Firefox, 146 in forced-compatibility Chromium, and 68 in native Chromium. The regression checks synchronous selection removal and four consecutive animation frames for each selected preedit clause, while preserving its bounded underline and final Chinese commit. Actual Safari operating-system IME rendering remains a manual acceptance check.

The candidate-anchor follow-up reproduced the fixed-16px heading mismatch before the fix, then passed 158 assertions each in WebKit and Firefox, 169 in forced-compatibility Chromium, and 68 in native Chromium. Geometry checks cover headings, body text, empty paragraphs, moving between logical buffer rows, page scrolling, and selected preedit wrapping across visual rows. They inspect the real input anchor, font metrics and scroll position; system candidate-window pixels cannot be inspected by these browser tests and still need manual Safari IME acceptance.
