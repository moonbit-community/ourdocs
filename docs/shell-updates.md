# Public application updates

The application has two independent versions: public frontend assets and authorized document data. Updating the frontend never clears private IndexedDB records, alters the current session, or reconstructs a document from rendered text.

## Publishing and loading

The build script scripts/shell-assets.mjs runs after compiling the application and syntax worker. It derives a build identity from the public inputs, writes immutable files under /shell/<build>/, binds HTML references and the ourdocs-build meta value to that build, and publishes shell.json with SHA-256 digests for every HTML/JS/CSS/icon/syntax resource. Running the publisher twice without input changes produces the same result. The original root assets remain available for old registration contracts.

The worker verifies the entire manifest and syntax manifest before publishing a completion marker. Concurrent checks share one installation promise. A completed build identity is immutable. Navigation and readiness revalidate cached resources rather than trusting the marker alone; missing or corrupt entries are repaired from that exact manifest when online. Navigation tries the current network manifest; if the full release cannot be verified, it uses a fully verified cached release, skipping an incomplete latest cache. Each versioned subresource verifies its own bytes and never falls through to another build.

The browser starts a syntax worker under the page's explicit build directory. That worker resolves its runtime, WASM and query resources relative to its own versioned URL. The standalone editor playground has no application-build meta value and continues using its existing development resources.

The deployment controller preserves previous immutable public directories before switching releases. This supports a page's versioned requests even before its service worker takes control. When installing this change on an already provisioned host, update the installed controller from deploy/deploy.sh through the existing operator installation procedure; changing repository source alone does not replace the root-owned host controller. Existing shell caches remain sufficient for pages already controlled by a completed worker.

## Existing profiles

Five-/six-hash registrations install through the compatibility path. Before activation, the new worker records existing legacy window/worker client IDs and their preceding immutable cache. Worker creation propagates its parent's cache identity. These bindings survive worker restarts in a separate public routing cache. New versioned requests carry their build in the URL and need no per-client in-memory mapping.

Activation uses skipWaiting and clients.claim without reloading any editor. A new navigation loads a verified current cohort, while an untouched old page keeps its existing resources. On the initial upgrade from a preceding worker, the refresh that discovers the compatibility worker can still display old HTML; a subsequent refresh uses the new policy without closing other tabs.

## Update action

The MoonBit update component polls installation readiness, uses locale-catalog messages, and offers “Save and refresh” only for a verified newer release. Browser interop performs registration, readiness messaging and the final guarded reload. The component owns saving/error state.

The button asks mounted body/title components to use their existing save commands. It waits for the current tab's unsaved map to clear, checks composition again at reload time, and remains open on failure. Editing may continue while saving; new edits keep the dirty guard set. A 15-second UI deadline returns a retryable error without canceling data synchronization. Body/title composition and an unresolved title conflict require the writer to finish or resolve that input first. The action does not force other tabs to save, reload or close.

## Verification

Node regressions cover immutable publishing, integrity failures, offline fallback, private API exclusions, client/worker routing and host asset retention. Browser upgrade acceptance uses real service workers and real workers across multiple simultaneous pages. Update UI acceptance uses the compiled application, native backend, an isolated SQLite database, held durable acknowledgments and conflicting title revisions. Existing persistence, document lifecycle and local draft suites use the same shell publisher as deployment.
