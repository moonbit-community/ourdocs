# Folders

Open a space and choose **New folder**. Enter a folder to create documents or subfolders there. In the sidebar, select a folder name to open its page. Select the current folder name again to collapse or expand its sidebar branch. The folder icon also toggles the branch. Use the path at the top of a folder or document to go back to an ancestor. On compact screens, the path shows the space root, immediate parent, and current item.

Use a folder's actions menu to rename or move it. Use **Move to folder** from a document's actions menu to change its location. A move keeps the original document and folder links, preserves sharing, and stays within the same space.

Space members manage folders. Someone with access through a document share can use the shared document without seeing the space's folder structure. Only empty folders may be deleted. Documents in Trash usually return to their folder when restored. If that folder has been deleted, they return to the space root.

The existing space-documents endpoint still returns the flat list of documents and includes a separate `structure` field for folders and document locations. Existing documents begin at the root. Folder storage is installed additively when the SQLite database is opened.

Run `npm run test:folders:browser` against an isolated preview database. Set `OURDOCS_BROWSER=webkit` to exercise the same flow in WebKit.
