#!/bin/sh
set -eu

# Compiler and browser grandchildren can outlive their direct parent. Reap
# them before the next CI step consumes the same job's PID budget.
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
reaper="$root/.preview/editor-ci-deps/root/usr/bin/tini"
if [ "$(uname -s)" = Linux ] && [ -x "$reaper" ]; then
  exec "$reaper" -s -g -- "$@"
fi
exec "$@"
