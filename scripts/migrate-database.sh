#!/bin/sh
set -eu

if [ "$#" -ne 1 ]; then
  printf 'Usage: sh scripts/migrate-database.sh PATH_TO_SERVER_EXE\n' >&2
  exit 2
fi

exec "$1" migrate-database
