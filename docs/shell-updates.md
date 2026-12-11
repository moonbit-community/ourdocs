# Public application updates

The application has two independent versions: public frontend assets and authorized document data. Updating the frontend never clears private IndexedDB records, alters the current session, or reconstructs a document from rendered text.

## Publishing and loading

The build script scripts/shell-assets.mjs runs after compiling the application and syntax worker. It derives a build identity from the public inputs, writes immutable files under /shell/<build>/, binds HTML references and the ourdocs-build meta value to that build, and publishes shell.json with SHA-256 digests for every HTML, JavaScript, CSS, icon, syntax, and font resource. Running the publisher twice without input changes produces the same result. The original root assets remain available for old registration contracts.

The worker verifies the files required at startup before publishing a completion marker. The startup manifest stays within the limit of 32 syntax files accepted by earlier workers. Concurrent checks share an installation when the browser supports Web Locks. A failed automatic installation stays recorded for that build across tabs and worker restarts. The app can install a newer build automatically, and the writer can use Force refresh to recover the current one. Navigation and readiness require a complete build and repair missing or corrupt entries from that exact build when online. If the current shell cannot be verified, navigation uses a verified cached shell. Each versioned subresource verifies its bytes against its own build. Large scripts, stylesheets, and WASM files have precompressed gzip representations. The manifest hashes the decoded bytes.

The browser starts a syntax worker under the page's explicit build directory. The editor loads the additional language grammars and queries on demand and checks them against the integrity values in the verified language registry. The service worker caches each optional resource after verifying its digest. Previously cached grammars work offline. A grammar unavailable offline leaves its code block editable as plain text. The standalone editor playground resolves the same resources relative to its development worker.

The deployment controller preserves previous immutable public directories before switching releases. This supports a page's versioned requests even before its service worker takes control. When installing this change on an already provisioned host, update the installed controller from deploy/deploy.sh through the existing operator installation procedure; changing repository source alone does not replace the root-owned host controller. Existing shell caches remain sufficient for pages already controlled by a completed worker.

## Existing profiles

Five-/six-hash registrations install through the compatibility path. Before activation, the new worker records existing legacy window/worker client IDs and their preceding immutable cache. Worker creation propagates its parent's cache identity. These bindings survive worker restarts in a separate public routing cache. New versioned requests carry their build in the URL and need no per-client in-memory mapping.

Activation uses skipWaiting and clients.claim without reloading any editor. A new navigation loads a verified current cohort, while an untouched old page keeps its existing resources. On the initial upgrade from a preceding worker, the refresh that discovers the compatibility worker can still display old HTML; a subsequent refresh uses the new policy without closing other tabs.

## Update action

The app checks for a new release in the foreground and after reconnecting. A toast announces the start of the background installation. After verification the app tells the writer that the next ordinary refresh will use the new version and offers “Save and refresh.” The component keeps the current editor open until the writer refreshes.

Both refresh actions ask mounted body and title components to use their existing save commands. They wait for the current tab's unsaved map to clear and check composition again at reload time. A 15-second deadline displays a retryable saving error. After the background installation fails, “Force refresh” unregisters the OurDocs service worker, removes its public resource caches and opens the same address from the network. Account cookies and local drafts are preserved. Other tabs keep their current page.

## Verification

Node regressions cover immutable publishing, integrity failures, offline fallback, private API exclusions, client/worker routing and host asset retention. Browser upgrade acceptance uses real service workers and real workers across multiple simultaneous pages. Update UI acceptance uses the compiled application, native backend, an isolated SQLite database, held durable acknowledgments and conflicting title revisions. Existing persistence, document lifecycle and local draft suites use the same shell publisher as deployment.
