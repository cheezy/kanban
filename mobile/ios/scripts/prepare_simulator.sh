#!/bin/bash
# Finds, or creates, the simulator a CI job tests on, boots it and prints its
# UDID on the last line of standard output.
#
#   prepare_simulator.sh "<device name>" <iOS version>
#   prepare_simulator.sh "iPad (A16)" 26.5
#
# CI run 46446890556 (2026-11-30) failed one job with "Unable to find a device
# matching the provided destination specifier": on that runner xcodebuild
# listed only the placeholder destinations, though the image was the one
# another job of the same run tested on. A runner can come up with no
# simulator devices, so the job makes its own rather than trusting the image
# to have one. Then every xcodebuild call names the device by its UDID, never
# by name and OS.
#
# Exit codes: 0 ready, 64 bad arguments, 69 no runtime or device type.
set -euo pipefail

if [ "$#" -ne 2 ] || [ -z "$1" ] || ! [[ "$2" =~ ^[0-9]+\.[0-9]+$ ]]; then
  echo "usage: $0 \"<device name>\" <iOS version, such as 26.5>" >&2
  exit 64
fi

device="$1"
os="$2"

# The identifier of the available iOS runtime with this version that can run
# the device, or nothing. A patch release counts: the 26.4 runtime's version
# is "26.4.1". The newest build of that version comes first. Xcode 27.2 also
# installs a 27.2 runtime for the iPhone Duo alone (iOS-27-2-iPhone19-4), whose
# build sorts after the main one, so a runtime counts only when it lists the
# device type (W3015).
runtime_id() {
  xcrun simctl list runtimes --json |
    jq -r --arg os "$os" --arg name "$device" '
      [.runtimes[]
        | select(.platform == "iOS" and .isAvailable)
        | select(.version == $os or (.version | startswith($os + ".")))
        | select(any(.supportedDeviceTypes[]?; .name == $name))]
      | sort_by(.buildversion) | last | .identifier // empty'
}

# CoreSimulator can still be loading its runtimes when a job starts, and lists
# none until it has. Ask again for up to a minute before giving up.
runtime=""
for _ in $(seq 1 12); do
  runtime="$(runtime_id)"
  [ -n "$runtime" ] && break
  echo "No iOS $os runtime listed yet; asking again in 5 seconds." >&2
  sleep 5
done

if [ -z "$runtime" ]; then
  echo "No iOS $os simulator runtime that runs \"$device\" is installed. Installed runtimes:" >&2
  xcrun simctl list runtimes >&2
  exit 69
fi

udid="$(
  xcrun simctl list devices --json |
    jq -r --arg runtime "$runtime" --arg name "$device" \
      '[.devices[$runtime][]? | select(.name == $name and .isAvailable)] | first | .udid // empty'
)"

if [ -z "$udid" ]; then
  type="$(
    xcrun simctl list devicetypes --json |
      jq -r --arg name "$device" '[.devicetypes[] | select(.name == $name)] | first | .identifier // empty'
  )"

  if [ -z "$type" ]; then
    echo "Xcode has no device type named \"$device\"." >&2
    exit 69
  fi

  echo "No \"$device\" on iOS $os; creating one." >&2
  udid="$(xcrun simctl create "$device" "$type" "$runtime")"
fi

echo "Booting \"$device\" on iOS $os ($udid)." >&2
xcrun simctl bootstatus "$udid" -b >&2
echo "$udid"
