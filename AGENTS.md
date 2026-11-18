# Repository conventions

- Write repository documentation, code comments, commit messages, and MR descriptions in English.
- Interface text defaults to English. Use namespaced keys from `frontend/i18n/` in views, keep translations in locale catalogs, and follow `docs/i18n.md` when adding messages or languages.
- Use `@select.view` from `ourdocs/blocks/select` for single-choice dropdowns. Do not render native `<select>` or call `@html.select` in product UI.
- Keep product code in MoonBit: Rabbita on the JavaScript target and MoonBack on the native target. JavaScript is limited to browser interop and development/test scripts.
- Access the database through moondb. Keep authorization in backend space/document queries.
- Run the relevant module checks and tests; format MoonBit sources before submitting changes.
- Keep local credentials, databases, dependency caches, build output, and screenshots out of version control. Store browser captures under `.preview/` and use uploaded MR attachments for visual review.
