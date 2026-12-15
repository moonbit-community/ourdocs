# Accounts and spaces

Ourdocs supports self-service registration, verified-email sign-in, password recovery, personal spaces, additional spaces, and email-bound collaboration invitations. Demo users `alice`, `bob`, and `charlie` keep their existing passwords and shared documents.

## Accounts

Create an account at `/register` using a username, display name, email, and password. The email verification code expires in 30 minutes. Verification transactionally creates the account, an owned personal space, and membership, then issues a login session. An unverified registration cannot sign in. Usernames are case-insensitive and use 3–32 ASCII letters, digits, underscores, or hyphens; display names accept Unicode. Passwords have at least eight characters and at most 72 UTF-8 bytes, matching the existing bcrypt boundary. The password form supports password-manager autofill, paste, and a visibility toggle.

Sign in with a username or any verified email on the account and the account password. Users can change their username once in Profile settings by confirming their current password. The account ID, document ownership, memberships, and existing sessions are preserved. The previous username becomes available for another account immediately.

In Security settings, users can link additional email addresses by confirming their password and entering a code sent to the new address. A verified address belongs to one account at a time and can be used for sign-in, password recovery, and space invitations. Users confirm their password to remove an address and retain at least one verified address. Removing the primary address promotes the earliest verified address that remains. The primary address receives optional mention reminders.

Password recovery at `/forgot-password` returns the same accepted response for unknown emails and cooldowns. Reset codes are random, hashed in challenge storage, expire after 30 minutes, and are single-use. Completing recovery consumes outstanding reset and email-linking challenges across the account and revokes all previous sessions for that user. Other users remain signed in. A password-change notification is queued afterward.

Requests are bounded and rate-limited with persistent time windows. Issuance allows at most five codes per account and purpose per hour with a one-minute cooldown; IP-based limits also cover signup, login, verification, and recovery. Mutating JSON routes require the application's non-simple request header and reject cross-site fetch metadata. Verification and recovery codes are delivered by mail, never returned by public API responses. Delivered or invalidated secret message bodies are cleared from the database.

## Spaces and collaborators

Every verified new account starts in its personal space. Existing accounts receive a separate personal space without changing their current landing space or documents. Demo product and engineering teams retain explicit creator ownership. The sidebar space button opens a compact list with identity avatars, the current-space check, Create space, Collaborators, and Sign out. The list includes only spaces the account belongs to. Drag a row by its grip to reorder spaces, or focus the grip and use the up/down arrow keys. The account-scoped order is saved to the server and survives reloads; other collaborators keep their own order. Escape cancels a drag. Failed saves restore the previous order and show an error.

Creating a space makes the requester its owner and first collaborator. A user-scoped request ID makes creation safe to retry after a lost response. Members can read and edit documents in that space. Only its owner can issue or revoke invitations. Invitations are bound to a verified email, expire after seven days, and require explicit acceptance; receiving a link alone grants no document access. A new invitee can register and verify before returning to the pending invitation. Joining another space does not replace the personal space. Expired, revoked, reused, or wrong-email invitations do not grant membership.

## Email delivery

The service uses the same `moonbit-community/email` transport library as MoonHub. Account messages use a durable outbox with retry backoff and an expiring delivery lease. A restart can retry interrupted delivery. Expired challenges and revoked invitations are checked before delivery. The worker never prints codes or SMTP credentials in logs.

Configure the native server using:

| Variable | Purpose |
| --- | --- |
| `OURDOCS_MAIL_TRANSPORT` | `smtp`, `file`, or `disabled` |
| `OURDOCS_MAIL_DIR` | Private local directory for `.eml` files; defaults to `<database path>.mail` |
| `OURDOCS_SMTP_HOST` | SMTP hostname |
| `OURDOCS_SMTP_PORT` | SMTP port, default `587` |
| `OURDOCS_SMTP_SECURITY` | `starttls` (default), `tls`, or `plain` for loopback test servers only |
| `OURDOCS_SMTP_USERNAME` | Optional SMTP username |
| `OURDOCS_SMTP_PASSWORD` | SMTP password when authentication is enabled |
| `OURDOCS_MAIL_FROM` | Sender email address |
| `OURDOCS_ORIGIN` | Public application origin used for invitation links and secure cookies |
| `OURDOCS_TRUST_PROXY` | `1` trusts the last forwarded address appended by a loopback reverse proxy; `0` uses the TCP peer. Defaults to `1` for an HTTPS public origin and `0` otherwise |

Local preview defaults to file delivery. With the default database, open `.preview/ourdocs.sqlite.mail/*.eml` to read verification, recovery, and invitation messages. These files are development mail, stay outside version control and public assets, and must be treated as private. Other server invocations default to disabled mail unless configured. Disabled delivery leaves demo sign-in and document access available, while signup, recovery requests, and invitation creation show a configuration error rather than pretending to send mail. Production uses SMTP with TLS verification and should keep runtime configuration outside version control.

The account tables are additive and do not change document schema capability negotiation or reset existing data. `backend/migrations/012_accounts.sql` mirrors the original account schema; `013_space_order.sql` adds the account-scoped order preference. `017_account_usernames.sql` records each account's single username change. `018_account_emails.sql` backfills existing verified addresses and adds email-linking challenges. Current sessions and document authorization continue to use server-side account membership checks.

## Verification

- `moon test backend --strip -j 2` covers verification, expiry, reset isolation, invitation ownership/email binding, revocation, personal-space provisioning, demo preservation, and outbox cleanup.
- `node scripts/space-switcher-browser-test.mjs` covers popup placement and dismissal, keyboard navigation, persistent sorting, failed-save recovery, and mobile layout.
- `node scripts/accounts-browser-test.mjs` uses a private database and local mail directory for the full registration, personal-space, creation, invitation, recovery, and email-login journey.
- `node scripts/account-smtp-test.mjs` exercises actual SMTP message delivery against an isolated loopback SMTP server, including verification, password recovery, and the password-change notification.
- `node scripts/account-security-test.mjs` verifies separate proxy-client rate limits, resistance to spoofed forwarded prefixes, direct-preview limits, and disabled mail.

Tests do not send real email or mutate the local preview database. Captures and test mail remain under ignored `.preview/` directories.


## Personal settings and quick controls

Open the user avatar or name to edit Profile, Preferences, or Security. Profiles support a display name, a short bio, and uploading/removing a photo. The browser center-crops a selected PNG/JPEG/WebP to 256px PNG for preview. The server bounds the upload, verifies and re-encodes the image with the existing decoder, checks dimensions, and stores the result in SQLite. Avatar reads require authentication and a shared space or ownership of the account; a removed collaborator no longer receives the image through shared membership.

Language, IANA time zone, and appearance are account-scoped preferences. Appearance supports light, dark, and system modes across application chrome and the document editor. The page head restores the last local appearance before styles load; the server preference is authoritative after sign-in. System appearance responds to operating-system changes. Open **Preferences** from the account menu to change the language, time zone, or appearance. The account menu also offers **Light**, **Dark**, and **System** shortcuts that save the appearance immediately. The sign-in page has a language picker that saves the choice in the browser. Time zones use a searchable, keyboard-operated picker and are validated against the server's IANA zone data.

Security settings can change the password after verifying the current password, or sign out other sessions. Both actions preserve the current session; password changes also consume outstanding reset codes and queue a notification when the account has an email. Demo account credentials are retained unless deliberately changed by the signed-in user.

## Space settings

The space menu opens General and Collaborators settings. Only the owner can rename the space, update its description, select an icon/color, invite/revoke invitations, or remove collaborators. Names and identity changes update the workspace and switcher without a reload. Members can leave a space after explicit confirmation. Owners cannot remove themselves or leave; their personal space remains attached to their account. When a departing/removed member used that team as a landing space, the transaction redirects the account to its personal space before deleting membership. Backend document access checks remain authoritative for removed members.

The additive settings schema is mirrored in `014_settings.sql`. Settings and avatar bytes travel with the existing SQLite backup; no credential or image payload belongs in repository files. Personal deletion and destructive space deletion are intentionally not exposed by these basic settings.

## Layout stability

The root page, sidebar document list, space list, picker option lists, and editor menus use `scrollbar-gutter: stable` to preserve width when vertical scrollbars appear. Horizontal table/code scrollers, image panning layers, hidden editor input/overlay layers, and horizontal settings navigation keep their existing geometry.
