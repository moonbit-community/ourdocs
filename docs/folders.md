# Folders

Use the plus button beside **In this space** in the sidebar to create a document or folder at the root. Use a folder's actions menu to create a document or subfolder inside it. The workspace also has **New document** and **New folder** buttons for the directory it shows. In the sidebar, select a folder name to open its page. Select the current folder name again to collapse or expand its sidebar branch. The folder icon also toggles the branch. Use the path at the top of a folder or document to go back to an ancestor. On compact screens, the path shows the space root, immediate parent, and current item.

Drag a document onto a folder in the sidebar or contents list and release when the folder is highlighted. Hold the dragged document over a collapsed sidebar folder to reveal its children. In the sidebar, the insertion line follows the indentation of the destination list. Drop in the whitespace below the sidebar list to place the document at the end of the root list. **All documents** and the space name in the breadcrumb also accept drops to the root. On a touchscreen, drag the grip in the contents list. You can also select **Move to folder** from the document's actions menu. Use the folder's actions menu to rename or move a folder. A move keeps the original document and folder links, preserves sharing, and stays within the same space.

Drag a folder by its name or by its grip in the contents list. Drop when a line appears to place it among the folders at that level. In the sidebar, dropping over a document row places the folder after the folders at that level. The insertion line appears above the documents. Drop in the middle of a highlighted folder to move inside it, or in the whitespace below the sidebar list to place it at the end of the root folder list. A folder moves with its contents and collapses in the sidebar after a successful drop. To reorder from the keyboard, use the arrow keys on the grip or the **Move up** and **Move down** actions. The **Move folder** action can also change the parent.

Choose **Sort documents by name** from a folder's actions menu in the sidebar or contents list to save its direct documents in ascending title order. You can drag documents into a different order after sorting.

Space members manage folders. Someone with access through a document share can use the shared document without seeing the space's folder structure. Only empty folders may be deleted. Documents in Trash usually return to their folder when restored. If that folder has been deleted, they return to the space root.

The existing space-documents endpoint still returns the flat list of documents and includes a separate `structure` field for folders and document locations. Existing documents begin at the root. Folder storage is installed additively when the SQLite database is opened.

Run `npm run test:folders:browser` against an isolated preview database. Set `OURDOCS_BROWSER=webkit` to exercise the same flow in WebKit.
