#!/bin/bash
# Checks that a release may start, before anything is installed or built, and
# prints the app's version on the last line of standard output.
#
#   release_check.sh "<tag>" [repository root]
#   release_check.sh android-v1.0.0
#   release_check.sh android-v1.0.0-beta.2
#   release_check.sh ""
#
# A tag is android-v and the version, with an optional label so that several
# builds of one version can each have a tag. Its version must be the
# versionName in mobile/android/app/build.gradle.kts, so a tag never uploads a
# bundle under another version's name. The file must set that version on one
# line only: a second line, in a build type, would build another version than
# the one checked. An empty tag is a manual run, which uploads nothing, so
# only the version is checked.
#
# The messages go to standard error as GitHub annotations. A tag that fails
# the pattern is never printed: its text is whatever the person who pushed it
# chose.
#
# Exit codes: 0 ready, 1 not ready, 64 bad arguments.
set -euo pipefail

if [ "$#" -lt 1 ] || [ "$#" -gt 2 ]; then
  echo "usage: $0 \"<tag, or empty for a manual run>\" [repository root]" >&2
  exit 64
fi

tag="$1"
root="${2:-$(cd "$(dirname "$0")/../../.." && pwd)}"
build="$root/mobile/android/app/build.gradle.kts"

if [ ! -f "$build" ]; then
  echo "::error::mobile/android/app/build.gradle.kts is missing." >&2
  exit 1
fi

# Gradle runs the file, so any line that names versionName could change it:
# versionNameSuffix in a build type does. Comment lines set nothing.
version="$(awk '
  /^[[:space:]]*(\/\/|\*|\/\*)/ { next }
  /versionName/ {
    set++
    if ($0 ~ /^        versionName = "[0-9.]+"$/) {
      found = $0
      gsub(/^[^"]*"|"$/, "", found)
    }
  }
  END { if (set == 1) print found }
' "$build")"

if ! [[ "$version" =~ ^[0-9]{1,4}\.[0-9]{1,4}\.[0-9]{1,4}$ ]]; then
  echo "::error::mobile/android/app/build.gradle.kts must set versionName once, in defaultConfig, as three numbers in quotes such as \"1.0.0\"." >&2
  exit 1
fi

if [ -n "$tag" ]; then
  if ! [[ "$tag" =~ ^android-v([0-9]{1,4}\.[0-9]{1,4}\.[0-9]{1,4})(-[0-9A-Za-z]+(\.[0-9A-Za-z]+)*)?$ ]]; then
    echo "::error::A release tag is android-v and a version, such as android-v1.0.0 or android-v1.0.0-beta.2." >&2
    exit 64
  fi

  tagged="${BASH_REMATCH[1]}"

  if [ "$tagged" != "$version" ]; then
    echo "::error::The tag is for version $tagged, but versionName in mobile/android/app/build.gradle.kts is $version." >&2
    exit 1
  fi
fi

echo "$version"
