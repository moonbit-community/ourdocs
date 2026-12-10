# MoonHub workflow deployment on moonhub-web

The development site is `https://ourdocs-dev.mooncakes.io`. `.github/workflows/deploy.yml` is the deployment entry point. A main push or successful MR merge creates a visible **Deploy Ourdocs** run in **Pipelines**. `workflow_dispatch` supports manual retry on main. The repository's default branch is main, not master.

## Execution and logs

MoonHub's **Pipelines → Settings → Run push workflows** setting must be enabled. Only eligible owner/admin pushes trigger execution under MoonHub's existing policy. The workflow uses the existing Runner provider with labels `self-hosted,linux,moonhub-build` and a fixed MoonBit version. Its steps show checkout, toolchain setup, checks/formatting, workspace/native editor tests, SSM client tests, and the SSM deployment in the pipeline UI.

The final step receives the immutable `${{ github.sha }}` and a repository secret scoped to main and `.github/workflows/deploy.yml`. `scripts/deploy-pipeline.mjs` signs AWS SSM requests with Node's standard library, submits **Ourdocs-Deploy version 1** on instance `i-0deb710f732cea73c` in `us-west-2`, reports the command ID/progress, prints the deployment log tail and requires an exact revision health marker before succeeding. It does not resubmit an ambiguous SendCommand request. Rerun a failed run after inspecting its existing SSM command.

The root-owned `/usr/local/sbin/ourdocs-pipeline-deploy` invokes `/usr/local/sbin/ourdocs-deploy revision SHA`. Full output is saved under `/var/log/ourdocs/deploy-SHA.*`; the last 16 KB, including success or rollback markers, appears in the pipeline log to stay within SSM's output bound. Cancellation of a pipeline does not undo a command already submitted to SSM. The host lock serializes in-flight deployment commands; inspect the recorded command before retrying.

The previous `ourdocs-cd.path` and `ourdocs-cd.timer` are disabled and removed during migration. No independent host polling or ref watcher deploys main. A commit without a successful deployment workflow does not automatically update the site.

## Host build and activation

The installed controller reads `/etc/ourdocs/deploy.env` and the local MoonHub bare repository. It accepts only a full lowercase SHA equal to main's current tip. A queued stale run reports `OURDOCS_DEPLOY_SUPERSEDED:SHA` and exits without deploying. It checks main again after the build, rejects rewritten history and takes an exclusive deployment lock. Explicit pipeline retries bypass the old periodic-check failure backoff. A pause marker fails a pipeline visibly instead of silently skipping it.

A dedicated `ourdocs-cd` BuildKit container is limited to 2 CPU and 4 GiB, with separate cache and no application data, host credentials or Docker socket mounted into the build. `deploy/Dockerfile` pins the compiler and build image, runs check/format, 25 JavaScript and 6 backend native tests, 21 native editor tests, deployment regressions and the release build. The builder stops after an attempt while retaining its cache. The Runner checks remain separately visible in the pipeline before host deployment begins. The Python-dependent controller/SQLite-backup regressions run in the isolated host build, which explicitly installs Python; the generic Runner runs the Node-only SSM client suite.

The release contains MoonBit native server/seeder executables, compiled frontend assets, `REVISION` and `/version.json`. For releases with `DB_MIGRATIONS`, the controller stops the application, creates a root-private consistent backup with SQLite's online backup API or `pg_dump`, and runs the versioned migrator as the `ourdocs` service account before activation. Earlier releases retain the online backup and restart sequence. The migrator reads the same runtime configuration as systemd and checks that `OURDOCS_DB` matches `OURDOCS_DATABASE`. Pending schema and data migrations commit together. Subsequent runs skip applied migrations, with a targeted search rebuild when a rolled back older binary rewrote the legacy index. If backup or migration fails, the controller starts the previous release and leaves the active symlink unchanged. See [PostgreSQL storage](postgresql.md) for the manual cutover and backup configuration. The attachment-aware controller also copies and verifies referenced FS objects and writes a storage manifest beside that snapshot; S3 objects require separate object-store backup/retention. See [Attachment service](attachments.md). After migration, the controller atomically changes `current`, restarts only `ourdocs.service`, and checks `/api/health` and the exact revision. Build failure preserves the running release; failed restart/health restores the previous symlink. Automatic rollback keeps the live database, so migrations must remain compatible with the retained binary.

Frontend releases contain a verified shell.json and immutable /shell/<build>/ resources. The updated controller carries previous public build directories into the next release so open pages can finish loading their pinned assets. Install the updated controller through the operator procedure when adopting this change on an existing host; the application workflow does not replace root-owned controller scripts. See [Public application updates](shell-updates.md) for online refresh, offline fallback and existing-profile migration.

## Credentials and authorization

The dedicated AWS IAM user `ourdocs-moonhub-deploy` has no console login. `deploy/pipeline-iam-policy.json` permits only SendCommand with the **Ourdocs-Deploy** document on **moonhub-web**, plus GetCommandInvocation (AWS does not support a per-command resource for that action). It cannot invoke arbitrary shell documents, change IAM or access application data. `deploy/ssm-document.json` accepts only a full SHA and invokes a fixed root-owned wrapper using SSM environment interpolation.

The **OURDOCS_DEPLOY_AWS** repository secret contains JSON with `accessKeyId` and `secretAccessKey`. Optional `sessionToken` is supported by the client. Its policy permits exactly branch `main` and workflow `.github/workflows/deploy.yml`; feature branches and MR checks cannot receive it. Never commit the JSON or print it. Rotate by creating a new dedicated key, saving the replacement secret with its current version, verifying a successful deployment, then deactivating/deleting the old key. Keep only deliberate active credentials. MoonHub masks issued secret values in pipeline logs; avoid transformed credential output.

The workflow has no personal AWS keys, no GitHub mirror and no management SSH access. Port 22 remains MoonHub's Git transport. Main code may build application artifacts, but installing or modifying the host controller, SSM document, nginx or systemd units remains an operator action through SSM.

## Runtime and persistence

`ourdocs.service` runs as non-login user `ourdocs`, listens on `127.0.0.1:4500`, and reads `/etc/ourdocs/runtime.env`. Nginx handles TLS, HTTP redirection and WebSocket upgrades. `OURDOCS_ORIGIN=https://ourdocs-dev.mooncakes.io` allows that exact browser origin and marks session cookies Secure. Only the state directory is writable to the service. The development seed imports advertised synthetic accounts only into an empty database; deployments never reset existing passwords, sessions or documents.

| Path | Purpose |
| --- | --- |
| `/srv/ourdocs/releases/<SHA>` | Immutable artifacts |
| `/srv/ourdocs/current` | Active release symlink |
| `/var/lib/ourdocs/ourdocs.sqlite` | Persistent database and sessions |
| `/var/lib/ourdocs/attachments` | Default private attachment objects and upload staging |
| `/srv/ourdocs/backups/<timestamp>-<SHA>.sqlite` | Restricted online database backup |
| `/var/lib/ourdocs-cd` | Deployment lock, failure record and pause marker |
| `/etc/ourdocs` | Root-private deployment/runtime settings |
| `/var/log/ourdocs/deploy-SHA.*` | Complete SSM build/deployment logs |
| `/srv/ourdocs/acme` | Certbot webroot; renewal reloads nginx |

Run one application process for live rooms with either PostgreSQL or local SQLite. Retain recovery releases/backups deliberately and prune only verified obsolete files. No account-wide Docker prune or MoonHub volume/provider modifications are part of deployment.

## Provisioning and migration

The main-push pipeline invokes a root-owned deployment controller installed separately from the application release. Before merging this change, install its reviewed `deploy/deploy.sh` and `deploy/ssm-deploy.sh` on the host with `deploy/install.sh`, then verify the controller version. This must happen before merge because the main-push workflow starts deployment immediately, while application releases do not replace root-owned scripts. The updated controller stops the service, backs up the configured database, runs the explicit migrator with the new release as the `ourdocs` account, then activates the release. A new SQLite database is initialized by that explicit command. If backup or migration fails, it restarts the previous service and leaves the current release active.

Manage moonhub-web through AWS SSM in account `242126390740`, region `us-west-2`. Requirements are Docker/Buildx, Git, curl, Python 3, Bash, flock, nginx, certbot and native runtime libraries. From a reviewed source snapshot:

```sh
sudo bash deploy/install.sh /absolute/path/to/compiler/ourdocs.git
```

The installer preserves existing runtime/operator settings and installs root-owned controller/wrapper and application unit. Provision `Ourdocs-Deploy` from `deploy/ssm-document.json` and the dedicated IAM identity from `deploy/pipeline-iam-policy.json`. Store its key JSON through the MoonHub secret CLI with `--branch main --workflow .github/workflows/deploy.yml`, then enable Run push workflows. Verify provider labels/scope before the first run.

During migration, stop/disable the legacy path and timer and wait for the old `ourdocs-cd.service` to be inactive. Remove those obsolete units, reload systemd and run the workflow. Do not enable the old triggers again: they bypass pipeline checks and visibility. The application continues serving its existing release while migration and the first workflow run are pending.

The current source path is `/var/lib/docker/volumes/moonhub-prod-20261028-120038-oeokqh_data/_data/repos/compiler/ourdocs.git`. If MoonHub's volume moves, update `/etc/ourdocs/deploy.env`. The A record points at `35.93.227.190`; update it if the instance address changes. Certbot renews the dedicated HTTPS certificate automatically.

## Retry, pause and recovery

Use MoonHub **Pipelines** to inspect the failed step and rerun the workflow. CLI equivalents are `moonhub ci list`, `ci view RUN`, `ci logs RUN --attempt ATTEMPT --after 0`, and `ci rerun RUN`, each with `--repo compiler/ourdocs`. A manual dispatch uses `ci run --branch main --workflow .github/workflows/deploy.yml`. The pipeline reports its SSM command ID; inspect an existing command before retrying after cancellation or a network failure.

Operator diagnostics through SSM:

```sh
systemctl status ourdocs.service --no-pager
journalctl -u ourdocs.service -n 100 --no-pager
ls -lt /var/log/ourdocs/
cat /srv/ourdocs/current/REVISION
curl --fail https://ourdocs-dev.mooncakes.io/version.json
```

Create `/var/lib/ourdocs-cd/paused` to reject future deployment commands; it does not cancel an already-running command. Remove it to resume and rerun through Pipelines. An operator can invoke `/usr/local/sbin/ourdocs-deploy revision FULL_MAIN_SHA` for emergency recovery; normal releases always use the workflow.

For a manual compatible-binary rollback, pause CD, wait for active SSM commands to finish, atomically select a retained release and restart the application. Keep deployments paused until main has the recovery fix. For database restoration, stop the application, preserve the current DB/WAL and restore a deliberately selected consistent backup with correct ownership. Restoring data may discard subsequent writes; do not copy a live WAL-backed main file as a backup.

[Block sorting](block-sorting.md) activates database version 3 only with the first accepted sorted save. Startup and health checks preserve version 2, so the previous release remains a recovery option until sorting is used. After activation, recovery requires a version-3-capable binary: the previous version-2 server refuses that database. Automatic health rollback retains the live database and cannot reverse this activation. Retain a compatible recovery release before exposing sorting, or deliberately select a consistent backup while accounting for writes made since that backup.

## Verification

`npm run test:deploy` runs the real Bash controller against isolated build/service boundaries plus the pipeline client tests. Coverage includes pinned-revision gating, superseded builds, lock/pause behavior, failure propagation, retry/backoff, health rollback, SQLite integrity/mode, SSM signing/polling, redaction, command confirmation and no blind command resubmission. `bash -n deploy/deploy.sh deploy/install.sh deploy/ssm-deploy.sh` validates shell syntax. End-to-end acceptance requires a visible successful main **push** run, matching public revision, healthy HTTPS/WebSocket behavior and preserved database/session state. A provisioned workflow alone is not acceptance.

[List blocks](list-blocks.md) similarly activate database version 4 on the first accepted list save. Ordinary startup leaves the current database version unchanged. Once activated, retain a version-4-capable recovery binary; rolling back to a sorting-only binary cannot open that database.

## Attachment runtime configuration

The server defaults to a private FS store next to the database. `OURDOCS_ATTACHMENTS_CONFIG` selects a protected JSON file with named FS/S3 stores and optional S3/CloudFront delivery; see [Attachment service](attachments.md). Keep FS roots and staging under systemd's writable state directory, or explicitly extend the unit for other mounts. Make configured credential/CDN key files readable by the service without exposing them to application assets. CloudFront signing requires `/usr/bin/openssl` (or its configured absolute path).

The updated nginx source allows 10 MiB streaming uploads on attachment-content paths while keeping the existing 3 MiB limit elsewhere. Align that location with a custom `max_bytes`/upload timeout when needed. Installing the nginx changes and attachment-aware backup controller is an operator step; ordinary application deployments do not update either host file. Retain storage volumes across deployments and restore SQLite together with its attachment snapshot/object-store retention.

## Image decoding runtime

[Image blocks](images.md) require FFmpeg and FFprobe on the runtime host, with defaults `/usr/bin/ffmpeg` and `/usr/bin/ffprobe`. Install the distribution packages before adopting image preparation, or configure `OURDOCS_FFMPEG`/`OURDOCS_FFPROBE` as absolute paths. The build image includes the tools for tests, but the exported native release uses the host installation. The installer verifies them. Images activate database version 8 on their first accepted document save; retain a compatible recovery binary after activation. Original and validated PNG object bytes both belong in attachment backups.
