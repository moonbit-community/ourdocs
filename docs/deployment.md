# Continuous deployment on moonhub-web

The application is served at `https://ourdocs-dev.mooncakes.io`. MoonHub is the source of truth. Its default branch is **main**, not master. The deployment does not need GitHub mirroring, a CI access key, an administrative SSH listener, or a second copy of the production database.

## Trigger and build

The root-owned `ourdocs-cd.path` watches the bare repository's loose `refs/heads/main` and `packed-refs`. A managed push or MR merge updates that ref and starts `ourdocs-cd.service`. `ourdocs-cd.timer` checks again 30 seconds after the previous deployment check finishes, including after a reboot or a missed filesystem event. Other branches are not deployed. Any authorized main update is eligible, independently of the pushing account's pipeline-execution role.

The installed `/usr/local/sbin/ourdocs-deploy` reads `/etc/ourdocs/deploy.env`, takes an exclusive lock and archives the exact main commit. It never modifies MoonHub's bare repository. The main commit is checked again after the build; a superseded build is skipped so a queued older commit cannot replace the latest one. Rewritten history is rejected. No-change checks do not rebuild or restart the application. Failed commits retry after ten minutes or an operator retry; a new main commit is eligible immediately.

The dedicated `ourdocs-cd` BuildKit container is limited to 2 CPU and 4 GiB. It receives only the source snapshot, with no Docker socket, host credentials or application database. Its cache is separate from MoonHub's build. It stops after each deployment attempt while retaining its cache. `deploy/Dockerfile` pins the MoonBit toolchain and executes:

- `moon check`, `moon fmt --check`, and workspace tests.
- Native editor core, collaboration and sync tests.
- Deployment-controller behavioral tests.
- A release build of the JavaScript frontend and native server/seeder.

The release export contains executable binaries, public assets, `REVISION` and `/version.json`. Node.js and the compiler are build tools; the running product is the MoonBit native server plus compiled MoonBit frontend. Updating the host controller, systemd units or nginx configuration requires an explicit operator installation; repository pushes update application artifacts only.

## Runtime and data

`ourdocs.service` runs as the non-login `ourdocs` user, listens only on `127.0.0.1:4500`, and reads `/etc/ourdocs/runtime.env`. Nginx terminates TLS, redirects HTTP and forwards WebSocket upgrades. The configured HTTPS origin also marks session cookies Secure. The exact `OURDOCS_ORIGIN=https://ourdocs-dev.mooncakes.io` permits those browser connections. The service can write only its state directory; release files remain root-owned.

| Path | Purpose |
| --- | --- |
| `/srv/ourdocs/releases/<full SHA>` | Immutable binaries and assets |
| `/srv/ourdocs/current` | Atomic symlink to the active release |
| `/var/lib/ourdocs/ourdocs.sqlite` | Persistent SQLite database, including sessions and CRDT state |
| `/srv/ourdocs/backups/<timestamp>-<SHA>.sqlite` | Root-private SQLite backup made before a release switch |
| `/var/lib/ourdocs-cd` | Deployment lock, failure backoff and optional pause marker |
| `/etc/ourdocs` | Root-private operator and runtime settings |
| `/srv/ourdocs/acme` | ACME webroot; certbot manages certificate renewal |

The seeder imports the repository's synthetic accounts and sample documents only into an empty database. It never resets an existing database or its passwords. This is a development environment with the same sample sign-in accounts advertised by the preview UI; do not treat its sample credentials as private user authentication. Subsequent deployments and restarts retain documents and sessions.

Build failure leaves the existing service untouched. Before switching, the controller uses SQLite's online backup API, then atomically replaces `current`, restarts only `ourdocs.service`, and checks both `/api/health` and the exact `/version.json` revision. Failed restart/health restores the old symlink and restarts that release. It does not replace the live database during an automatic rollback. Schema changes must therefore remain backward compatible with the retained release; restoring a database backup is an explicit offline operation and can discard later writes.

Keep one application process for live rooms and local SQLite. Releases and backups are deliberately retained for recovery; inspect disk usage and prune only verified obsolete releases/backups. No account-wide Docker prune, MoonHub volume changes or controller changes are part of this deployment.

## Installation

Manage `moonhub-web` through AWS SSM, not SSH (port 22 is MoonHub's Git transport). The instance is `i-0deb710f732cea73c` in `us-west-2`. Host requirements are Docker Engine with Buildx, Git, curl, Python 3, Bash, flock, nginx, certbot and the native runtime libraries (glibc, libgcc, OpenSSL 3).

On the host, extract a reviewed deployment checkout, then run:

```sh
sudo bash deploy/install.sh /absolute/path/to/compiler/ourdocs.git
```

The installer creates its own service user, release/state directories, restricted BuildKit builder and root-owned units/controller. It preserves existing operator/runtime settings. Set `OURDOCS_SOURCE_REPOSITORY` to the real local bare repository path from MoonHub's `/data/repos/compiler/ourdocs.git` mount. Never edit refs or MoonHub's database directly.

Create the DNS A record for `ourdocs-dev.mooncakes.io` pointing at the host. Install an HTTP-only ACME server block before obtaining the certificate using the existing certbot account. Then install `deploy/nginx.conf`, run `nginx -t`, and reload nginx. The existing certificate-renewal hook reloads nginx after renewal. These files are separate from MoonHub's vhost.

After the deployment files are present on main:

```sh
sudo /usr/local/sbin/ourdocs-deploy retry
curl --fail http://127.0.0.1:4500/api/health
curl --fail https://ourdocs-dev.mooncakes.io/version.json
sudo systemctl enable --now ourdocs-cd.path ourdocs-cd.timer
```

Verify a real main update activates the service and produces `OURDOCS_DEPLOY_OK:<full SHA>` with that SHA returned by the public endpoint. Provisioning a timer or a successful build alone is not end-to-end acceptance.

## Logs, pause and retry

Run these in an SSM session:

```sh
systemctl status ourdocs.service ourdocs-cd.path ourdocs-cd.timer --no-pager
journalctl -u ourdocs-cd.service -n 150 --no-pager
journalctl -u ourdocs.service -n 100 --no-pager
cat /srv/ourdocs/current/REVISION
curl --fail https://ourdocs-dev.mooncakes.io/version.json
```

To pause new deployments, create `/var/lib/ourdocs-cd/paused`; this does not stop an attempt already running. Remove that marker and start `ourdocs-cd.service` to resume. Retry a failed commit immediately with `/usr/local/sbin/ourdocs-deploy retry`; it uses the same lock. A rewrite of main still requires operator investigation.

For a manual application rollback, pause CD, wait until `ourdocs-cd.service` is inactive, select a retained compatible release, atomically update `current` and restart `ourdocs.service`. Check health and the public version. Keep CD paused until main contains the recovery change or the old version will be deployed forward again. For a database restore, stop the application first, preserve the current database and WAL, restore a deliberately selected backup, restore ownership and verify integrity before starting. Do not copy a live WAL-backed main file as a backup.

## Local verification

`node --test scripts/deploy-test.mjs` exercises the real Bash controller with isolated Git/build/service boundaries: successful switch, failed-build preservation/backoff/retry, failed-health rollback, stale-build suppression, pause, history rewrite and initial-install failure. `bash -n deploy/deploy.sh deploy/install.sh` checks shell syntax. The real Linux build and a public HTTPS/WebSocket smoke test complete deployment acceptance.

## Provisioned environment and initial acceptance

The provisioned source repository is `/var/lib/docker/volumes/moonhub-prod-20261028-120038-oeokqh_data/_data/repos/compiler/ourdocs.git`. If MoonHub's data volume is moved, update `/etc/ourdocs/deploy.env` and reinstall the path unit before resuming CD. The A record currently points to `35.93.227.190`; update it if the instance's public address changes.

The initial main release `14ea62bd78b2e963645bf5626ca5d525d43097ca` was deployed through `ourdocs-cd.service`. Its public HTTPS health/version checks passed, and `ourdocs.service`, `ourdocs-cd.path` and `ourdocs-cd.timer` are enabled. The existing MoonHub login and runner controller remained healthy. The independent BuildKit resource limits are 2 CPU and 4 GiB.

Public Chromium acceptance verified HTTPS redirection, Secure/HttpOnly session cookies, two authenticated users exchanging WebSocket edits, durable reload, undo propagation and removal of the test edit, plus desktop/narrow rendering without browser exceptions. The TLS certificate uses the existing certbot account and automatic renewal. A follow-up main update is used to verify the automatic trigger and preservation of existing sessions/document state across deployment.
