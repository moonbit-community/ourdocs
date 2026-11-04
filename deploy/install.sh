#!/usr/bin/env bash
# Run through SSM on the existing host after reviewing the tracked controller.
set -Eeuo pipefail
[[ $EUID = 0 ]] || { printf 'Run this installer as root.\n' >&2; exit 1; }
repository=${1:?Usage: install.sh /absolute/path/to/compiler/ourdocs.git}
[[ "$repository" = /* && "$repository" != *[[:space:]]* ]] || exit 2
git -c safe.directory="$repository" --git-dir="$repository" rev-parse --verify refs/heads/main >/dev/null
root=$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
for tool in docker git curl python3 flock; do command -v "$tool" >/dev/null; done
getent group ourdocs >/dev/null || groupadd --system ourdocs
id ourdocs >/dev/null 2>&1 || useradd --system --gid ourdocs --home-dir /var/lib/ourdocs --shell /usr/sbin/nologin ourdocs
install -d -m 755 /srv/ourdocs /srv/ourdocs/releases /srv/ourdocs/acme
install -d -m 700 /srv/ourdocs/backups
install -d -m 750 -o ourdocs -g ourdocs /var/lib/ourdocs
install -d -m 750 /var/lib/ourdocs-cd /etc/ourdocs
if [ ! -f /etc/ourdocs/deploy.env ]; then
  sed "s|^OURDOCS_SOURCE_REPOSITORY=.*|OURDOCS_SOURCE_REPOSITORY=$repository|" "$root/deploy.env.example" > /etc/ourdocs/deploy.env
  chmod 600 /etc/ourdocs/deploy.env
fi
if [ ! -f /etc/ourdocs/runtime.env ]; then
  install -m 600 "$root/runtime.env.example" /etc/ourdocs/runtime.env
fi
install -m 755 "$root/deploy.sh" /usr/local/sbin/ourdocs-deploy
install -m 644 "$root/systemd/ourdocs.service" "$root/systemd/ourdocs-cd.service" "$root/systemd/ourdocs-cd.timer" /etc/systemd/system/
cat > /etc/systemd/system/ourdocs-cd.path <<UNIT
[Unit]
Description=Watch the Ourdocs main branch for deployment

[Path]
PathChanged=$repository/refs/heads/main
PathChanged=$repository/packed-refs
Unit=ourdocs-cd.service

[Install]
WantedBy=multi-user.target
UNIT
if ! docker buildx inspect ourdocs-cd >/dev/null 2>&1; then
  docker buildx create --name ourdocs-cd --driver docker-container \
    --driver-opt memory=4g --driver-opt cpu-period=100000 --driver-opt cpu-quota=200000
fi
# The runtime executables do not exist until the first successful build.
systemd-analyze verify /etc/systemd/system/ourdocs-cd.service /etc/systemd/system/ourdocs-cd.timer /etc/systemd/system/ourdocs-cd.path
if [ -x /srv/ourdocs/current/server.exe ]; then
  systemd-analyze verify /etc/systemd/system/ourdocs.service
fi
systemctl daemon-reload
systemctl enable ourdocs.service
printf 'Installed. Enable ourdocs-cd.path and ourdocs-cd.timer after the initial verified deployment.\n'
