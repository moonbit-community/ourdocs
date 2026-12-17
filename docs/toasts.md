# Toasts and document save feedback

The shared MoonBit package `frontend/base_ui/toast` owns notification state and renders
one named notification region at the application root. On desktop it is centered
24px below the viewport top. On narrow screens it sits 12px above the bottom
safe area, leaving the top navigation clear. Message text, leading icon and
close control align vertically in the center.

Use the show command with a stable ID, translated message, tone and duration.
The Info, Success and Error variants combine an icon with readable text.
Stable IDs replace an existing notice and reset its duration. Set duration to
zero for a persistent notice and use the dismiss command when its underlying
event resolves. The stack retains at most three notices.

Page components publish explicit action results through `@toast.show`. Show
success after the server confirms the action. Keep validation, retryable
errors, and feedback needed during a modal interaction near their controls.

Use `@copy.view` for copy buttons and `@copy.text` for plain-text clipboard
writes. Explicit copy actions share a notification ID and show success after
the clipboard accepts the write. The sharing sheet hosts its own notification
region so copying a link gives immediate feedback while the sheet is open.

Transient feedback pauses while hovered or keyboard-focused. Close buttons are
keyboard accessible, and manual dismissal restores focus to another toast or
the prior control. Notifications never take focus on appearance. Native manual
popovers keep toasts visible through ordinary page interaction; an explicit
visibility fallback supports browsers without popovers. Both themes use the
shared panel tokens and wrap within the viewport. CSS starting styles provide a 220ms fade and 8px settling motion. Exits remain mounted and inert for a shorter fade; revision tickets prevent a stale removal from deleting a reopened notice. Reduced motion retains a 100ms fade without translation.

A mounted polite live region provides the fallback when document.ariaNotify
is unavailable. Announcements contain the message without the close button
label. Modal dialogs suspend background presentation and expiry. Deferred
notices appear after the modal closes.

The document has one icon and label for its save state. Errors take priority,
followed by offline status, connecting/catching up, saving, pending edits, and
the confirmed saved state. The summary includes title drafts and composition,
so a pending title or missing body acknowledgment cannot claim all changes are
saved. Detailed failures and automatic-save behavior are available in the
focusable status tooltip. A retry button appears for body-save errors.

The regular Save now button and explanatory document footer are removed.
Ctrl+S and Cmd+S suppress the browser save dialog, invoke the existing body
flush/reconnect and title-save flow, and produce one deduplicated localized
notice. They do not create a second persistence path, submit IME preedit, or
implicitly overwrite a title conflict. Saving continues automatically and
normal background saves do not emit toasts.

Validation includes reducer tests, acknowledgment/title/offline status tests,
and npm run test:save-feedback:browser. Set OURDOCS_BROWSER=webkit for WebKit
or OURDOCS_TOAST_FALLBACK=1 for the no-popover and live-region fallbacks.
