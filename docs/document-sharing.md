# Document sharing

A document author with access to its space can create a share link with **Read only** or **Can edit** permission. Opening the link while signed in claims it for the current account. Signed-out recipients continue the claim after signing in or registering. The document then opens at its normal URL, and claimed documents from other authors appear in **Shared with me**.

When the document author also owns the space, **Join space** creates a reusable invitation. A signed-in recipient sees the space name and confirms before joining as a member. Members can read and edit documents throughout the space, and the space opens after joining. The invitation appears alongside document links under **Active links**. Disabling an invitation stops future joins. Manage existing memberships from the space's **Members** page.

Links can be disabled independently of grants. Disabling a link stops future claims. Removing an account's grant removes access provided by sharing. An active link can still be claimed again. Repeated claims are idempotent, and a read-only claim preserves any existing edit permission. Space membership independently provides its existing access.

Viewers receive live updates and can read attachments. HTTP writes and WebSocket updates check document edit permission on the server. Sharing grants do not give space membership, permission to manage shares, or permission to move or trash the document. A grant-only reader gets attachment URLs that use authenticated document routes. Grant-only documents require an online check when reopened. Removing a grant disconnects open sessions whose access depended on that grant.

The server stores hashes of link secrets and creates the sharing tables additively. Share links use `/shared/<token>` and the server serves the entry page with `Cache-Control: no-store` and `Referrer-Policy: no-referrer`. The included Nginx configuration skips access logging for these paths. The authenticated claim sends the secret in its POST body and replaces the link with the document or space URL after success.

Run `npm run test:documents:sharing` to verify login and claim flows, permissions, live updates, and revocation against an isolated local database. Set `OURDOCS_FORCE_FALLBACK=1` to exercise the compatibility editor input.
