#!/bin/sh
set -eu

# Compiler and browser grandchildren can outlive their direct parent. Reap
# them before the next CI step consumes the same job's PID budget.
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
reaper="$root/.preview/editor-ci-deps/root/usr/bin/tini"
if [ "$(uname -s)" = Linux ]; then
  # apt download-only skips packages already installed in the runner image.
  if [ ! -x "$reaper" ]; then reaper=$(command -v tini) || { echo 'Linux CI requires tini for child reaping.' >&2; exit 1; }; fi
  exec "$reaper" -s -g -- "$@"
fi
exec "$@"
