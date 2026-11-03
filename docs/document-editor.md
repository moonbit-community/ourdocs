# Authenticated document editor surface

## Direction

This is an Operate extension of the established Ourdocs paper, not a replacement visual identity. The user opens an existing space document, edits its body, and understands whether changes have reached durable storage. The sidebar, workspace back link, title, author metadata and language controls retain their incumbent roles.

The desktop composition places a quiet save-status row after metadata, then the shared formatting/link toolbar, then the document body. Prose stays on the same centered paper with the platform font stack and 16px reading text. Blue continues to identify actions and text selections. Save failures use the existing error color and actionable text. No new imagery or decorative motion is introduced.

At narrow widths the incumbent sidebar collapses into a header. Formatting actions wrap; the link field and actions remain available. The document body retains its measure and avoids horizontal scrolling. Browser focus and composition remain owned by the existing editor adapter.

## Feedback and behavior

A connection label distinguishes connecting, catching up, live sync and reconnecting. A polite status region separately distinguishes unsaved changes, saving, saved, and save errors. A visible save/retry button appears next to it and disables during an outstanding acknowledgment or composition. Transport failures retain the editor and reconnect automatically; policy or invalid-state errors expose explicit retry. Navigation and sign-out request confirmation before discarding unsaved work. Locale changes preserve content, selection, undo history and outstanding work.

See [Document persistence](document-persistence.md) for authentication, version conflicts, storage and lifecycle details. The playground and authenticated editor share one formatting component in `frontend/editor_ui/`.

## Verification evidence

The production-build persistence acceptance suite covers reload and native-server restart recovery, two-user merges, local undo, typing during an acknowledgment, IME ownership, failure/retry, localization and narrow overflow. The existing workspace suite still covers navigation, route disposal and session boundaries. The realtime suite adds incremental delivery, handshake ordering, disconnect/reconnect, session revocation and malformed protocol traffic. Browser evidence stays under ignored `.preview/persistence-*` and `.preview/realtime-*` directories and is uploaded as MR attachments for review.

The UI finish review was performed in-thread after delegated review attempts returned acknowledgments instead of findings. Its disposition was **ship** for this local extension, with no material findings in the captured default layouts. This is not independent design approval or a claim to have certified OS-level IME, mobile keyboards or screen-reader editing.
