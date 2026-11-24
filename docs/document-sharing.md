# Document sharing

A document author with access to its space can create a share link with **Read only** or **Can edit** permission. Opening the link while signed in claims it for the current account. Signed-out recipients continue the claim after signing in or registering. The document opens at its normal URL. Recipients outside the space find it in **Shared with me**. Space members find it in the space's document tree.

When the document author also owns the space, **Join space** creates a reusable invitation. The link opens the shared document and gives a signed-in recipient read-only access to it. A dialog names the space and lets the recipient join as a member or stay in the read-only document. Joining keeps the document open and gives the member access to read and edit other documents in the space. Existing members open the document directly.

The invitation appears under **Active links**. Disabling it stops future claims, including an invitation already open in a dialog. Use **Members** to remove space membership and **People with document link access** to remove an existing document grant.

Links can be disabled independently of grants. Disabling a link stops future claims. Removing an account's grant removes access provided by sharing. An active link can still be claimed again. Repeated claims are idempotent, and a read-only claim preserves any existing edit permission. Space membership independently provides its existing access.

Viewers receive live updates and can read attachments. HTTP writes and WebSocket updates check document edit permission on the server. Sharing grants do not give space membership, permission to manage shares, or permission to move or trash the document. A grant-only reader gets attachment URLs that use authenticated document routes. Grant-only documents require an online check when reopened. Removing a grant disconnects open sessions whose access depended on that grant.

The server stores hashes of link secrets and creates the sharing tables additively. Share links use `/shared/<token>` and the server serves the entry page with `Cache-Control: no-store` and `Referrer-Policy: no-referrer`. The included Nginx configuration skips access logging for these paths. The authenticated claim sends the secret in its POST body and replaces the link with the document URL after success.

Run `npm run test:documents:sharing` to verify login and claim flows, permissions, live updates, and revocation against an isolated local database. Set `OURDOCS_FORCE_FALLBACK=1` to exercise the compatibility editor input.
