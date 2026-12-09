# Import historical Feishu comments

The native migration command adds historical threads to documents already imported into OurDocs. It keeps thread and reply order, the Feishu author attribution, original message times, and the resolved state. When a quote identifies one text range in the saved document, the importer anchors the thread to that range. For threads without a matching text range, the comment panel keeps the imported quote. Imports run in one transaction and do not generate mentions, notifications, or email.

## Import documents and comments together

An operator can run `server.exe import-archive /path/to/directory` with the destination server's database and attachment-storage environment. The directory contains `comments.json`, `destination.json`, and a Markdown file or image ZIP per source document, named using the source document ID. The destination includes `space_id`, `owner_id`, `folder_name`, and an `entries` object keyed by source document ID. Each entry records `year`, `extension`, and the package's `sha256`.

The dry run validates the packages and reports document and image counts. Add `--apply` to create the destination folder and import the reports. Trailing retries with the same archive reuse completed documents and messages. The final JSON reports the new folder, document IDs, and comment counts. Keep a consistent destination backup before applying an archive.

## Import into a destination space

1. Use the same release for the destination server and the migration command. Build the command with `moon build backend/comment_migration --release`.
2. Import the document packages into the target space. Use the `document-reference.json` supplied with the comment export to fill `destination.template.json`. Set `space_id` and the ID of a space owner. For each Feishu document ID, enter the matched OurDocs document ID. The command checks the target space, matching document titles, and edit access. The destination file belongs to this environment.
3. Rehearse against a copy of the destination database using `OURDOCS_DB` for SQLite or `OURDOCS_PG_DSN` for PostgreSQL. The command reports new and existing messages, and the number of restored and unanchored selections. Archive files contain private document and account information and should be kept with the migration data.

Run the following examples from the repository root. Use the same command against the intended database and add `--apply` to commit after review.

~~~sh
export OURDOCS_DB=/path/to/destination.sqlite
_build/native/release/build/ourdocs/backend/comment_migration/comment_migration.exe \
  import /path/to/comments.json /path/to/destination.json
~~~

Replaying an archive reuses its stored thread and message IDs and adds new replies from the archive. Thread resolution and attribution changes already made in OurDocs remain in effect.

## Link a Feishu identity to a real account

The byline initially uses the verified source display name. The importer stores the Feishu identity separately from login accounts. The archive's source key identifies the Feishu tenant and app since the same person has a different Open ID in different apps. Keep this key when preparing a mapping.

Use `author-reference.json` and a trusted company directory or verified account ownership to check each pairing. Use display names for review and stable IDs for the mapping. If the production Feishu app has a different app ID, reconcile identities through a tenant User ID, a Union ID under the same provider, or an administrator-verified mapping. Use the export app's Open ID as the mapping key and the destination OurDocs user ID as the value.

Copy `accounts.template.json` and fill in the destination space, its owner, and the confirmed pairings. An operator can link a person once they have joined the destination space. Several verified source identities can point to the same member. Each pairing changes the live attribution of that identity's comments and lets ordinary future replies follow the member's notification settings. The original source label remains available for audit.

~~~json
{
  "space_id": "destination-space-id",
  "owner_id": "destination-owner-id",
  "source": "feishu:example.feishu.cn:cli_example",
  "accounts": {
    "ou_example": "destination-user-id"
  }
}
~~~

~~~sh
_build/native/release/build/ourdocs/backend/comment_migration/comment_migration.exe \
  link /path/to/accounts.json
~~~

Add `--apply` to commit the verified pairings. Replace `link` with `unlink` and pass the same pairings to restore their source attribution. To correct a pairing, unlink the previous account and apply the reviewed replacement.
