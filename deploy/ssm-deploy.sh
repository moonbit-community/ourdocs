#!/usr/bin/env bash
# Root-owned entry point for the restricted Ourdocs-Deploy document.
set -Eeuo pipefail
umask 077
[[ $# = 1 && $1 =~ ^[0-9a-f]{40}$ ]] || { printf 'Expected a full commit SHA.\n' >&2; exit 2; }
revision=$1
mkdir -p /var/log/ourdocs
log=$(mktemp /var/log/ourdocs/deploy-"$revision".XXXXXX)
exec 3>&1
# SSM truncates stdout at 24 KB. Preserve the complete build log on the host
# and include the final health/rollback marker in the pipeline-visible tail.
trap 'result=$?; tail -c 16000 "$log" >&3; printf "\nDeployment log: %s\n" "$log" >&3; exit "$result"' EXIT
exec >"$log" 2>&1
/usr/local/sbin/ourdocs-deploy revision "$revision"
