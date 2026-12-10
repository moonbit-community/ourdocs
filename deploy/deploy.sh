#!/usr/bin/env bash
# Install root-owned; repository pushes do not replace this host controller.
set -Eeuo pipefail
umask 027
. "${OURDOCS_DEPLOY_CONFIG:-/etc/ourdocs/deploy.env}"
: "${OURDOCS_SOURCE_REPOSITORY:?}" "${OURDOCS_ROOT:?}" "${OURDOCS_STATE:?}" "${OURDOCS_DATABASE:?}"
branch=${OURDOCS_BRANCH:-main}
builder=${OURDOCS_BUILDER:-ourdocs-cd}
health_url=${OURDOCS_HEALTH_URL:-http://127.0.0.1:4500}
action=${1:-check}
[[ "$action" == check || "$action" == retry || "$action" == revision ]] || { printf 'Usage: ourdocs-deploy [check|retry|revision SHA]\n' >&2; exit 2; }
if [ "$action" = revision ]; then
  [[ $# = 2 && $2 =~ ^[0-9a-f]{40}$ ]] || { printf 'Expected a full commit SHA.\n' >&2; exit 2; }
fi
mkdir -p "$OURDOCS_STATE" "$OURDOCS_ROOT/releases" "$OURDOCS_ROOT/backups"
exec 9>"$OURDOCS_STATE/deploy.lock"
if [ "$action" = revision ]; then
  flock -w 2400 9 || { printf 'Timed out waiting for the deployment lock.\n' >&2; exit 1; }
  [ ! -f "$OURDOCS_STATE/paused" ] || { printf 'Deployment is paused.\n' >&2; exit 1; }
else
  flock -n 9 || exit 0
  [ ! -f "$OURDOCS_STATE/paused" ] || exit 0
fi
source_git() { git -c safe.directory="$OURDOCS_SOURCE_REPOSITORY" --git-dir="$OURDOCS_SOURCE_REPOSITORY" "$@"; }
revision=$(source_git rev-parse --verify "refs/heads/$branch^{commit}")
[[ "$revision" =~ ^[0-9a-f]{40}$ ]] || exit 1
if [ "$action" = revision ] && [ "$2" != "$revision" ]; then
  printf 'OURDOCS_DEPLOY_SUPERSEDED:%s\n' "$2"
  exit 0
fi
current=$(readlink -f "$OURDOCS_ROOT/current" 2>/dev/null || true)
if [ -n "$current" ] && [ -f "$current/REVISION" ] && [ "$(cat "$current/REVISION")" = "$revision" ]; then
  printf 'OURDOCS_DEPLOY_OK:%s (already deployed)\n' "$revision"
  exit 0
fi
if [ "$action" = check ] && [ -f "$OURDOCS_STATE/failed" ]; then
  read -r failed_revision failed_at < "$OURDOCS_STATE/failed"
  if [ "$failed_revision" = "$revision" ] && (( $(date +%s) - failed_at < ${OURDOCS_RETRY_SECONDS:-600} )); then
    exit 0
  fi
fi
service_stopped=0
if [ -n "$current" ] && [ -f "$current/REVISION" ]; then
  source_git merge-base --is-ancestor "$(cat "$current/REVISION")" "$revision" || {
    printf 'Refusing a rewritten deployment branch. Pause CD and inspect the requested rollback.\n' >&2
    exit 1
  }
fi
work=$(mktemp -d "$OURDOCS_ROOT/build.XXXXXX")
cleanup() {
  result=$?
  trap - EXIT
  if [ "$result" -ne 0 ]; then
    if [ "$service_stopped" = 1 ] && [ -n "$current" ]; then
      systemctl start ourdocs.service || true
    fi
    printf '%s %s\n' "$revision" "$(date +%s)" > "$OURDOCS_STATE/failed"
    printf 'OURDOCS_DEPLOY_FAILED:%s\n' "$revision" >&2
  fi
  docker buildx stop "$builder" >/dev/null 2>&1 || true
  rm -rf -- "$work"
  exit "$result"
}
trap cleanup EXIT
printf 'OURDOCS_BUILD:%s\n' "$revision"
mkdir "$work/source"
source_git archive "$revision" | tar -x -C "$work/source"
docker buildx build --builder "$builder" --progress plain \
  --file "$work/source/deploy/Dockerfile" --target release \
  --build-arg "OURDOCS_REVISION=$revision" \
  --output "type=local,dest=$work/release" "$work/source"
[ "$(cat "$work/release/REVISION")" = "$revision" ]
test -f "$work/release/server.exe" && test -x "$work/release/server.exe"
test -f "$work/release/seed.exe" && test -x "$work/release/seed.exe"
test -f "$work/release/public/app.js"
# Retain immutable public assets for requests already tied to an older page.
# Copy before activation; no application data or credentials live in this tree.
if [ -n "$current" ] && [ -d "$current/public/shell" ]; then
  mkdir -p "$work/release/public/shell"
  cp -an "$current/public/shell/." "$work/release/public/shell/"
fi
# A newer main wins over a build that was queued while it was current.
if [ "$(source_git rev-parse "refs/heads/$branch")" != "$revision" ]; then
  printf 'OURDOCS_DEPLOY_SUPERSEDED:%s\n' "$revision"
  exit 0
fi
release="$OURDOCS_ROOT/releases/$revision"
# Do not overwrite a previous immutable release when retrying a failed switch.
if [ -d "$release" ]; then
  [ "$(cat "$release/REVISION")" = "$revision" ]
else
  mv "$work/release" "$release"
  chmod -R a+rX,go-w "$release"
fi
runtime_config=${OURDOCS_RUNTIME_CONFIG:-/etc/ourdocs/runtime.env}
backup_service=${OURDOCS_PG_BACKUP_SERVICE:-}
if [ ! -r "$runtime_config" ]; then
  printf 'Missing runtime configuration: %s\n' "$runtime_config" >&2
  exit 1
fi
if [ -f "$runtime_config" ] &&
  grep -Eq '^[[:space:]]*OURDOCS_PG_DSN[[:space:]]*=' "$runtime_config"; then
  if [ -z "$backup_service" ]; then
    printf 'Set OURDOCS_PG_BACKUP_SERVICE before deploying in PostgreSQL mode.\n' >&2
    exit 1
  fi
elif [ -n "$backup_service" ]; then
  printf 'Set OURDOCS_PG_DSN before configuring PostgreSQL backups.\n' >&2
  exit 1
fi
if [ -n "$current" ] && [ -f "$release/DB_MIGRATIONS" ]; then
  service_stopped=1
  systemctl stop ourdocs.service
fi
if [ -n "$backup_service" ] || [ -f "$OURDOCS_DATABASE" ]; then
  suffix=sqlite
  if [ -n "$backup_service" ]; then suffix=pgdump; fi
  backup="$OURDOCS_ROOT/backups/$(date -u +%Y%m%dT%H%M%SZ)-$revision.$suffix"
  PGSERVICE="$backup_service" PGSERVICEFILE="${OURDOCS_PG_SERVICE_FILE:-/etc/ourdocs/pg_service.conf}" \
    python3 - "$OURDOCS_DATABASE" "$backup" "$suffix" <<'PYTHON'
import hashlib
import json
import os
from pathlib import Path
import re
import sqlite3
import subprocess
import sys

os.umask(0o077)
snapshot = Path(sys.argv[2])
metadata = None
if sys.argv[3] == "pgdump":
    # Take attachment metadata from exactly the snapshot archived by pg_dump.
    with subprocess.Popen(
        ["psql", "-XqAt", "-w", "-v", "ON_ERROR_STOP=1"],
        stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True,
    ) as session:
        session.stdin.write(
            "BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY; SELECT pg_export_snapshot();\n"
        )
        session.stdin.flush()
        pg_snapshot = session.stdout.readline().strip()
        if not re.fullmatch(r"[0-9A-Fa-f]+-[0-9A-Fa-f]+-[0-9]+", pg_snapshot):
            raise RuntimeError("Could not export PostgreSQL backup snapshot")
        with snapshot.open("xb") as archive:
            subprocess.run(
                ["pg_dump", "-w", "--format=custom", f"--snapshot={pg_snapshot}"],
                stdout=archive, check=True,
            )
            archive.flush()
            os.fsync(archive.fileno())
        session.stdin.write("""
            SELECT json_build_object(
                'stores', COALESCE((SELECT json_object_agg(id,identity) FROM public.attachment_stores), '{}'),
                'objects', COALESCE((SELECT json_agg(json_build_array(id,storage_id,object_key,size,sha256) ORDER BY id)
                                     FROM public.attachment_objects), '[]')
            );
            ROLLBACK;
        """)
        session.stdin.close()
        metadata = json.loads(session.stdout.readline())
        if session.wait() != 0:
            raise RuntimeError("Could not read PostgreSQL attachment metadata")
else:
    with sqlite3.connect(sys.argv[1]) as source, sqlite3.connect(snapshot) as target:
        source.backup(target)
        if target.execute("PRAGMA journal_mode=DELETE").fetchone() != ("delete",):
            raise RuntimeError("Could not make a standalone SQLite backup")
        os.chmod(snapshot, 0o600)
        tables = {row[0] for row in target.execute("SELECT name FROM sqlite_master WHERE type = 'table'")}
        if {"attachment_objects", "attachment_stores"}.issubset(tables):
            metadata = dict(
                stores=dict(target.execute("SELECT id, identity FROM attachment_stores")),
                objects=list(target.execute(
                    "SELECT id, storage_id, object_key, size, sha256 FROM attachment_objects ORDER BY id"
                )),
            )
if metadata is not None:
    directory = Path(str(snapshot) + ".attachments")
    directory.mkdir(mode=0o700)
    stores = metadata["stores"]
    manifest = []
    for object_id, store_id, key, size, digest in metadata["objects"]:
        if not re.fullmatch(r"[A-Za-z0-9-]{1,63}", store_id) or not re.fullmatch(r"objects/[a-f0-9]{64}", key):
            raise RuntimeError("Invalid attachment identity in database backup")
        identity = json.loads(stores[store_id])
        entry = dict(id=object_id, storage_id=store_id, object_key=key, size=size, sha256=digest)
        if identity[0] == "fs":
            destination = directory / store_id / key
            destination.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
            actual_digest = hashlib.sha256()
            actual_size = 0
            with open(Path(identity[1]) / key, "rb") as input_file, open(destination, "xb") as output_file:
                os.chmod(destination, 0o600)
                while chunk := input_file.read(1024 * 1024):
                    actual_size += len(chunk)
                    actual_digest.update(chunk)
                    output_file.write(chunk)
                output_file.flush()
                os.fsync(output_file.fileno())
            if actual_size != size or actual_digest.hexdigest() != digest:
                raise RuntimeError("Attachment backup failed integrity verification")
            entry["backup_path"] = str(destination.relative_to(directory))
        elif identity[0] != "s3":
            raise RuntimeError("Unknown attachment storage in database backup")
        manifest.append(entry)
    manifest_path = directory / "manifest.json"
    with open(manifest_path, "x") as output_file:
        os.chmod(manifest_path, 0o600)
        json.dump(dict(stores={key: json.loads(value) for key, value in stores.items()}, objects=manifest), output_file, indent=2)
        output_file.flush()
        os.fsync(output_file.fileno())
PYTHON
  chmod 600 "$backup"
fi
if [ -f "$release/DB_MIGRATIONS" ]; then
  printf 'OURDOCS_MIGRATE_DATABASE:%s\n' "$revision"
  systemd-run --quiet --wait --pipe --collect \
    --uid=ourdocs \
    --gid=ourdocs \
    --unit="ourdocs-migrate-$revision" \
    --property="EnvironmentFile=$runtime_config" \
    --setenv="OURDOCS_EXPECT_DB=$OURDOCS_DATABASE" \
    "$release/server.exe" migrate-database
fi
switch_to() {
  ln -sfn "$1" "$OURDOCS_ROOT/current.next" \
    && mv -Tf "$OURDOCS_ROOT/current.next" "$OURDOCS_ROOT/current"
}
healthy() {
  curl --fail --silent --show-error --max-time 5 "$health_url/api/health" >/dev/null \
    && curl --fail --silent --show-error --max-time 5 "$health_url/version.json" \
      | python3 -c 'import json,sys; sys.exit(json.load(sys.stdin).get("revision") != sys.argv[1])' "$1"
}
rollback() {
  if [ -n "$current" ]; then
    switch_to "$current"
    systemctl restart ourdocs.service
    printf 'OURDOCS_ROLLED_BACK:%s\n' "$(cat "$current/REVISION")" >&2
  else
    systemctl stop ourdocs.service
    rm -f "$OURDOCS_ROOT/current"
  fi
}
if ! switch_to "$release"; then
  exit 1
fi
service_stopped=0
if ! systemctl restart ourdocs.service; then
  rollback
  exit 1
fi
for attempt in $(seq 1 30); do
  if healthy "$revision"; then
    rm -f "$OURDOCS_STATE/failed"
    printf 'OURDOCS_DEPLOY_OK:%s\n' "$revision"
    exit 0
  fi
  sleep 1
done
rollback
exit 1
