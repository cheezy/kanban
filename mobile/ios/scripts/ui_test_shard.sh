#!/usr/bin/env bash
# Prints the -only-testing arguments for one shard of the StrideUITests
# classes, for the XCUITest step in .github/workflows/ios.yml.
#
#   bash mobile/ios/scripts/ui_test_shard.sh <shard> <shards>
#
# <shard> counts from 1. The classes are read from the file names
# (StrideUITests/*UITests.swift), so a new suite is picked up without editing
# the workflow. Each class is weighed by its number of `func test` methods and
# dealt, heaviest first, to the shard with the least weight so far (ties go to
# the lower shard, then the class name decides the order), so the split is the
# same on every run and every class lands in exactly one shard.
set -euo pipefail

shard="${1:?shard number, from 1}"
shards="${2:?number of shards}"
case "$shard$shards" in *[!0-9]*) echo "shard and shards must be numbers" >&2; exit 64 ;; esac
if [ "$shard" -lt 1 ] || [ "$shard" -gt "$shards" ]; then
  echo "shard must be between 1 and $shards" >&2
  exit 64
fi

dir="$(cd "$(dirname "$0")/../StrideUITests" && pwd)"

for file in "$dir"/*UITests.swift; do
  name="$(basename "$file" .swift)"
  count="$(grep -c 'func test' "$file" || true)"
  printf '%s %s\n' "$count" "$name"
done |
  sort -k1,1nr -k2,2 |
  awk -v shard="$shard" -v shards="$shards" '
    {
      best = 1
      for (i = 2; i <= shards; i++) if (load[i] < load[best]) best = i
      load[best] += $1
      if (best == shard) print "-only-testing:StrideUITests/" $2
    }'
