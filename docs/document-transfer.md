# Import and export documents

Open **Import Markdown** in a space or folder. Choose a UTF-8 Markdown file or a ZIP containing one Markdown file and its images. Review the destination, document title, text preview, and conversion notices. Confirm to create a new document in the chosen folder. The title starts from the Markdown filename. Headings in the file stay in the body.

Historical Feishu comments use the separate [comment migration command](comment-migration.md) after the documents are imported.

Choose **Export Markdown** from the actions menu beside a document in the sidebar or from the document’s toolbar. Documents with available images download as ZIP files that contain Markdown and the original PNG, JPEG, or WebP images at relative paths. Other documents download as Markdown files. The export uses the saved title and body. While edits to that document are syncing, you can wait in the dialog or select **Download synced version**. Signed-in recipients of a read-only share can export while their grant is active.

## Format and limits

The Markdown conversion supports headings, paragraphs, inline emphasis, code and formulas, links, nested lists, task checkboxes, quotes, fences, dividers, and ordinary GFM tables. Inline formulas retain their TeX source and render in read-only views. Conversion notices cover features such as merged cells, colors, due dates, and mentions. Remote images become links. Missing local images leave their label and filename in the text. Archive images are resolved relative to the Markdown file.

The Markdown limit is 512 KiB. A ZIP has a 32 MiB limit on both the file and its expanded entries, with up to 64 entries. Image files also follow the configured attachment size and space quota. Use ordinary unencrypted ZIPs with regular files and optional directories. The provided Nginx configuration allows the same upload size on the transfer routes.

## Persistence and verification

Confirmation resends the selected file with the preview digest and a retry ID. The server decodes images and writes the originals and PNG presentations through the private attachment store. After checking the destination again, one database transaction publishes the new document, initial collaboration state, attachment metadata, and retry receipt. The attachment sweeper tracks objects from interrupted imports. Export rechecks document access after reading private originals.

Run `moon test backend/transfer` for conversion tests and `npm run test:documents:transfer` for the Chromium browser regression. Set `OURDOCS_TRANSFER_BROWSER=webkit` to run the latter in WebKit. The browser fixture uses Python 3 to generate standard deflated ZIPs and verify the downloaded files independently. It exercises the real image decoder, folder placement, and read-only sharing.
