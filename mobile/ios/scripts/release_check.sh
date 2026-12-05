#!/bin/bash
# Checks that a release may start, before anything is installed or built, and
# prints the app's version on the last line of standard output.
#
#   release_check.sh "<tag>" [repository root]
#   release_check.sh ios-v1.0.0
#   release_check.sh ios-v1.0.0-beta.2
#   release_check.sh ""
#
# A tag is ios-v and the version, with an optional label so that several
# builds of one version can each have a tag. Its version must be the
# MARKETING_VERSION in mobile/ios/project.yml, so a tag never uploads a build
# under another version's name. The file must set that version on one line
# only, in the base of its top-level settings: a second line, in a target or
# a configuration, would build another version than the one checked. An empty
# tag is a manual run, which renews the signing and uploads nothing, so only
# the checks below it apply.
#
# fastlane's gems are installed only from mobile/ios/Gemfile.lock, which pins
# every one of them; without a lock that names fastlane the release stops
# here.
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
project="$root/mobile/ios/project.yml"

if [ ! -f "$project" ]; then
  echo "::error::mobile/ios/project.yml is missing." >&2
  exit 1
fi

# The lanes read the version from settings.base with a YAML parser, and Xcode
# lets a target or a configuration set it again. So the file may set it on
# one line only, however that line is spelled, and that line must be the
# quoted one in the top-level settings' base: then this script, the lanes and
# the build all read the same version.
version="$(awk '
  /^[^ #]/ { top = $0; second = "" }
  /^  [^ #]/ { second = $0 }
  /MARKETING_VERSION["'\'']? *:/ {
    set++
    if (top == "settings:" && second == "  base:" && $0 ~ /^    MARKETING_VERSION: "[0-9.]+"$/) {
      found = $0
      gsub(/^[^"]*"|"$/, "", found)
    }
  }
  END { if (set == 1) print found }
' "$project")"

if ! [[ "$version" =~ ^[0-9]{1,4}\.[0-9]{1,4}\.[0-9]{1,4}$ ]]; then
  echo "::error::mobile/ios/project.yml must set MARKETING_VERSION once, in the base of its top-level settings, as three numbers in quotes such as \"1.0.0\"." >&2
  exit 1
fi

if [ -n "$tag" ]; then
  if ! [[ "$tag" =~ ^ios-v([0-9]{1,4}\.[0-9]{1,4}\.[0-9]{1,4})(-[0-9A-Za-z]+(\.[0-9A-Za-z]+)*)?$ ]]; then
    echo "::error::A release tag is ios-v and a version, such as ios-v1.0.0 or ios-v1.0.0-beta.2." >&2
    exit 64
  fi

  tagged="${BASH_REMATCH[1]}"

  if [ "$tagged" != "$version" ]; then
    echo "::error::The tag is for version $tagged, but MARKETING_VERSION in mobile/ios/project.yml is $version." >&2
    exit 1
  fi
fi

if ! grep -q '^    fastlane (' "$root/mobile/ios/Gemfile.lock" 2>/dev/null; then
  echo "::error::mobile/ios/Gemfile.lock is missing or names no fastlane, so fastlane's gems are not pinned (docs/ios-release.md)." >&2
  exit 1
fi

# App Store Connect refuses a build with no icon. The run goes on, so that the
# signing and the build are still tried.
if grep -Eq "^ *ASSETCATALOG_COMPILER_APPICON_NAME: *(\"\"|''|~|null)? *(#.*)?\$" "$project"; then
  echo "::warning::The app has no icon, and App Store Connect refuses a build without one (docs/ios-release.md)." >&2
fi

echo "$version"
