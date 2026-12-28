#!/bin/bash
# Names each secret a release lacks, before anything is installed or built.
#
#   release_preflight.sh <NAME>...
#   STRIDE_UPLOAD_KEY_ALIAS=true STRIDE_UPLOAD_KEY_PASSWORD=false \
#     release_preflight.sh STRIDE_UPLOAD_KEY_ALIAS STRIDE_UPLOAD_KEY_PASSWORD
#
# Each NAME is an environment variable that holds "true" when the secret of
# that name is set. The workflow passes `${{ secrets.NAME != '' }}`, so this
# script is never given a secret's value and has none to print.
#
# Every name is checked before the script stops, so a run in a fork, where no
# secret is set, lists them all at once.
#
# Exit codes: 0 every secret is set, 1 at least one is missing, 64 bad
# arguments.
set -uo pipefail

if [ "$#" -eq 0 ]; then
  echo "usage: $0 <NAME>..." >&2
  exit 64
fi

for name in "$@"; do
  if ! [[ "$name" =~ ^[A-Z][A-Z0-9_]*$ ]]; then
    echo "usage: $0 <NAME>... (a name is capitals, digits and underscores)" >&2
    exit 64
  fi
done

missing=0

for name in "$@"; do
  if [ "${!name:-}" != "true" ]; then
    echo "::error::The secret $name is not set (docs/android-release.md)."
    missing=1
  fi
done

if [ "$missing" -eq 0 ]; then
  echo "Every secret the release reads is set."
fi

exit "$missing"
