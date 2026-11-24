# Document comments

Open **Comments** from a document header to browse open discussions. Expand **Resolved comments** at the bottom to see resolved threads. Each list keeps its own pagination. Comment and reply timestamps show elapsed time. Hover over a timestamp or reach it with the keyboard to see the full date and time in your account's time zone.

Document editors can start whole-document discussions, reply, and resolve or reopen threads. Readers with a read-only grant can browse both lists and jump to quoted text. Close the panel to return focus to its opener or the document's Comments button.

To comment on text, select a range inside one text block and choose **Comment on selection** from the toolbar. The shortcut is Ctrl+Alt+M or Cmd+Option+M. Posting waits for the selected content to reach the server. Open comments underline their quoted text even with the panel closed. Click or tap a marked range to open its discussion. You can also open the **Comments** panel and select a discussion with the keyboard. The active discussion adds a light background to its quote. **View in document** reveals the range and closes the mobile drawer. Resolved comments clear the underline and can highlight their quote on demand through **View in document**.

While the document stays open, the panel keeps one new comment draft with its original quote and a reply draft for each thread. Use **Continue draft** or reopen the discussion to continue writing.

The server saves a short quote from the canonical document. A range remains attached while its original boundary characters survive in the same text block. Whole-block moves keep the range attached. A split across the boundaries, deletion, or dragging the quoted text can detach the range. A detached discussion keeps its quote and messages. Undo that recreates the boundary characters leaves the range detached.

Use **@username** in a message to notify an account that can read the document. A reply notifies the thread starter. Each recipient gets one notification per message, with mentions taking precedence over reply notifications. Entries in the notification bell open the thread directly. Text markers update while the page is visible, after reconnect, and after an anchored thread is posted, resolved, or reopened. The open panel also refreshes the displayed discussion or list.

MoonBack stores threads and messages through moondb. SQLite installs the comment tables when the server next opens the database. Authorized readers can list threads with a cursor or open a thread with paged replies. The server rechecks document access for each request. Trash and revoked grants hide the corresponding content and notifications. Publishing and replying use a request key so retrying a lost response returns the existing message. Posting a comment also records its notification entries in the same transaction.

Run the browser acceptance suite with `npm run test:documents:comments`. Set `OURDOCS_FORCE_FALLBACK=1` to exercise the compatibility editor input. Set `OURDOCS_COMMENTS_CAPTURE=1` to save desktop and mobile captures under the ignored `.preview/` directory.
