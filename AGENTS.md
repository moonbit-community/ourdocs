# Repository conventions

- Write repository documentation, code comments, commit messages, and MR descriptions in English.
- Interface text defaults to English. Use `frontend/i18n` for catalog lookup, interpolation, plural rules, locale metadata and browser language preferences. Keep translated strings with their owning product, editor or playground feature and follow `docs/i18n.md` when adding messages or languages.
- Use `@select.view` from `ourdocs/frontend/base_ui/select` for single-choice dropdowns in the app and playground. Blocks exposes a code language picker slot and uses a native fallback for standalone consumers.
- Keep product code in MoonBit: Rabbita on the JavaScript target and MoonBack on the native target. JavaScript is limited to browser interop and development/test scripts.
- Access the database through moondb. Keep authorization in backend space/document queries.
- Run the relevant module checks and tests; format MoonBit sources before submitting changes.
- Keep local credentials, databases, dependency caches, build output, and screenshots out of version control. Store browser captures under `.preview/` and use uploaded MR attachments for visual review.
