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
if [ -f "$OURDOCS_DATABASE" ]; then
  backup="$OURDOCS_ROOT/backups/$(date -u +%Y%m%dT%H%M%SZ)-$revision.sqlite"
  python3 - "$OURDOCS_DATABASE" "$backup" <<'PY'
import sqlite3
import sys
with sqlite3.connect(sys.argv[1]) as source, sqlite3.connect(sys.argv[2]) as target:
    source.backup(target)
PY
  chmod 600 "$backup"
fi
release="$OURDOCS_ROOT/releases/$revision"
# Do not overwrite a previous immutable release when retrying a failed switch.
if [ -d "$release" ]; then
  [ "$(cat "$release/REVISION")" = "$revision" ]
else
  mv "$work/release" "$release"
  chmod -R a+rX,go-w "$release"
fi
switch_to() {
  ln -sfn "$1" "$OURDOCS_ROOT/current.next"
  mv -Tf "$OURDOCS_ROOT/current.next" "$OURDOCS_ROOT/current"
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
switch_to "$release"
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
