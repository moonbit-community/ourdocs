# To-do list items

A task is a list item with an independent completion value. It uses the same document root, rich runs, stable block identity, list hierarchy, block actions, drag controller, input adapter, and local undo history as ordinary list items.

## Writing and completion

Insert To-do list from the slash menu (`/todo`, `/task`, or `/checklist` search), convert a text block through Turn into, or choose it from the shared Insert above/below submenu. Conversion retains text, marks, block identity, and existing list depth.

Typing `- [ ] ` or `- [x] ` at the start of a paragraph converts it into an unchecked or checked task. The final space triggers conversion. The existing hyphen-list shortcut may first remove `- `; a local, nonpersistent input state associates the following checkbox prefix with that typed hyphen. Standalone brackets, existing bullet items, `*`/`+` list prefixes, uppercase `X`, pasted text, inline-code prefixes, and code blocks never trigger task conversion. Undo restores the literal checkbox prefix; redo restores the task.

The pending shortcut recognizes only continuous input at the end of that prefix. Editing ordinary text, moving the caret, leaving the editor, navigating history, or receiving an edit to the prefix block cancels it. Unrelated remote edits and duplicate updates do not interrupt typing.

Each native checkbox has an accessible name from its task text, with a localized fallback for an empty item. Pointer clicks and Space change completion without replacing the text or logical selection. Native focus indication is preserved. Read-only and composition disable completion changes. Checked text is muted and struck through without modifying stored inline marks; nested children keep their independent appearance and completion.

Use `/due` inside a task or **Set due date** in its block menu. The `/date` form also offers **Set due date** when opened inside a task. Choose a date and optionally a time. The badge after the task text opens the deadline for rescheduling or clearing. Read-only viewers see the deadline and its status. Completing a task hides the overdue status and keeps the deadline.

A date-only deadline includes the entire day in the saved time zone. A deadline with a time stores a fixed instant and displays the original date and time. The form shows the time zone and asks for a different time when the chosen minute is skipped or repeated at a clock change. Deadline changes have local undo history, and updates to the text and completion can merge independently.

Enter splits or continues a task with a new unchecked item. The original item retains its completion, and continuing a parent inserts after its complete child subtree. Enter in an empty item and Backspace at its first position use ordinary list outdent/exit behavior. Tab and Shift+Tab share list indentation. Completing a parent never completes its children automatically.

Checked and unchecked siblings render in one native unordered list. Mixed task, bulleted, and numbered children retain their own families. Moving or deleting a parent uses the complete list subtree. Tasks inside quotes and table cells use the same rules and input root.

Task lists suppress ordinary bullet markers at every depth and retain an explicit list role for Safari accessibility when markers are hidden.

## Clipboard and collaboration

Internal fragments retain completion and depth. HTML export uses semantic list items with native disabled checkbox inputs and bounded task attributes; HTML import recognizes a checkbox only in the item's own content, excluding nested lists. Plain-text export uses `- [ ]` and `- [x]` markers. Pasting plain text does not run Markdown shortcuts.

The collaboration adapter stores completion as an independent `todo-checked` marker attribute. `SetTodoChecked` changes that attribute alone; text edits, list depth, and sibling/parent completion are untouched. Splitting and duplication preserve ordinary rich-text identities and history semantics. Completion and concurrent text/indentation edits converge, and undoing a local completion keeps remote text edits.

Tasks require `todo-v1` and document schema 9. The first accepted task update transactionally activates the schema-9 constraint at SQLite `user_version` 10. Existing table-capable readers still advertise schema 8 and cannot write task documents. Ordinary startup does not reset data or activate the new document schema.

Task deadlines use the separate `todo-due` marker attribute. Moving or indenting a task keeps its deadline. Enter continues with a new unchecked task without a deadline. Internal block copies retain the deadline. HTML and plain-text exports include its readable date and time. The first accepted deadline requires `todo-due-v1` and document schema 12 and activates SQLite `user_version` 13 in the same transaction. Removing a deadline does not lower a stored document schema.

## Verification

- `npm run test:editor:todos` checks native completion, keyboard Space, independent undo, Enter/outdent, strict Markdown input, semantic nesting, clipboard, conversion, read-only behavior, shared drag feedback/subtree moves, focus, and tasks in table cells.
- `npm run test:todos:persistence` uses a private database to verify save, reload, service restart, completion, list depth, stable identities, later editing, and old-writer rejection.
- Core and collaboration tests cover family/depth rules, checked-parent continuation, physical/ordered splitting, Markdown reversal, concurrent completion/text/indentation, and replica reload.

Editor CI runs task acceptance in native and compatibility input modes. Set `OURDOCS_EDITOR_BROWSER=webkit` for the standalone WebKit suite. Captures and isolated databases remain under ignored `.preview/` paths.
