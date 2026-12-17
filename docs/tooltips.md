# Global tooltips

The `frontend/base_ui/tooltip` package provides one application-wide tooltip lifecycle.
Mount its view once with the persistent application shell. The editor
playground mounts the same component. Feature views declare translated plain
text with the tooltip data attribute; the component observes dynamic elements
and message changes automatically.

Use data-tooltip for short, optional clarification. Give interactive elements
their own visible label, aria-label, or aria-labelledby. Essential instructions,
errors, and interactive help belong in the page or an explicit help control.
Tooltip text is never parsed as HTML. UI tooltips do not use title, x-title,
or a runtime title migration layer; page title elements and document titles
keep their separate meaning.

The MoonBit reducer owns hover/focus targets, dismissal and delayed work. The
initial reveal waits 500 ms; moving between visible hints waits 100 ms. A 140 ms
close grace period lets the pointer cross the gap and hover the tooltip itself.
Escape dismisses without moving focus and keeps the same trigger dismissed
until interest leaves it. Activation, pointer cancellation, window blur and
editor resize/drag activity dismiss pending and visible hints. Revisions prevent
stale callbacks from revealing removed or abandoned triggers.

Browser interop owns DOM discovery, native popovers and geometry. Each trigger
receives a stable plain-text tooltip node before interaction. The adapter
preserves authored ARIA, avoids repeating an identical accessible name, adds
aria-describedby only for a supplemental hint, and provides a tooltip-based
name for an otherwise unnamed interactive control. Hints never receive focus,
aria-expanded, aria-haspopup, or live-region announcements.

Native hint popovers put visible hints above ordinary application chrome
without closing an auto menu. Browsers without hint behavior use the native
manual fallback with the same lifecycle; browsers without popovers use an
explicit visibility fallback. Tooltips inside a modal dialog stay in that
dialog's DOM and accessibility scope. Unique CSS anchors place hints above
their trigger, flip below at the viewport edge, and follow scrolling. The
compatibility path measures the same placement on resize and captured scroll.
Existing anchor names are retained while a tooltip is open and restored on
close.

Tooltips use independent inverse surface, text and shadow tokens. Light
appearance uses a deep gray background with white text; dark appearance uses
a pale gray background with dark text. A compact downward shadow replaces the
ordinary menu edge and elevation. Both text pairs meet at least 4.5:1 contrast.
They wrap to the viewport, remain hoverable, use reduced-motion feedback, and
retain a system-color boundary in forced colors. Removing route content
disposes its tooltip and component-owned ARIA; unmounting the root subscription
also removes observers, listeners and pending browser frames.

Validation:

- MoonBit: moon test --target js frontend/base_ui/tooltip
- Chromium: npm run test:tooltips:browser against the editor playground
- WebKit: OURDOCS_EDITOR_BROWSER=webkit npm run test:tooltips:browser
- Anchor fallback: OURDOCS_ANCHOR_FALLBACK=1 npm run test:tooltips:browser
- Popover fallback: OURDOCS_ANCHOR_FALLBACK=1 OURDOCS_TOOLTIP_NO_POPOVER=1 npm run test:tooltips:browser

The browser checks cover dynamic labels, author-owned ARIA, delayed reveals,
Escape, pointer and keyboard interaction, nested triggers, menu/modal stacking,
dark appearance, viewport constraints, scrolling, and removal.
