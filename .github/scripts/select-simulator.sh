#!/usr/bin/env bash
set -euo pipefail

# Prefer the documented iPhone 15 destination. If a newer runner image no
# longer provides that device type, fall back to an available iPhone simulator
# so the build and test still run and give useful feedback.

if ! command -v xcrun >/dev/null 2>&1; then
  echo "xcrun is not available. Run this script on a macOS runner." >&2
  exit 1
fi

existing_iphone_15="$(
  python3 - <<'PY'
import json
import subprocess

output = subprocess.check_output(
    ["xcrun", "simctl", "list", "devices", "available", "--json"],
    text=True,
)
devices_by_runtime = json.loads(output).get("devices", {})
for devices in devices_by_runtime.values():
    for device in devices:
        if device.get("isAvailable", True) and device.get("name") == "iPhone 15":
            print("iPhone 15")
            raise SystemExit
PY
)"

if [ -n "$existing_iphone_15" ]; then
  echo "iPhone 15"
  exit 0
fi

runtime_id="$(
  python3 - <<'PY'
import json
import subprocess

output = subprocess.check_output(
    ["xcrun", "simctl", "list", "runtimes", "--json"],
    text=True,
)
runtimes = [
    runtime
    for runtime in json.loads(output).get("runtimes", [])
    if runtime.get("isAvailable") and runtime.get("platform") == "iOS"
]
runtimes.sort(
    key=lambda runtime: tuple(int(part) for part in runtime.get("version", "0").split(".")),
    reverse=True,
)
wanted_device_type = "com.apple.CoreSimulator.SimDeviceType.iPhone-15"
for runtime in runtimes:
    supported = {
        device.get("identifier")
        for device in runtime.get("supportedDeviceTypes", [])
    }
    if wanted_device_type in supported:
        print(runtime["identifier"])
        break
PY
)"

if [ -n "$runtime_id" ] && xcrun simctl create "iPhone 15" "com.apple.CoreSimulator.SimDeviceType.iPhone-15" "$runtime_id" >/dev/null 2>&1; then
  echo "iPhone 15"
  exit 0
fi

fallback_name="$(
  python3 - <<'PY'
import json
import subprocess

output = subprocess.check_output(
    ["xcrun", "simctl", "list", "devices", "available", "--json"],
    text=True,
)
devices_by_runtime = json.loads(output).get("devices", {})
names = [
    device.get("name", "")
    for devices in devices_by_runtime.values()
    for device in devices
    if device.get("isAvailable", True) and device.get("name", "").startswith("iPhone")
]
print(names[0] if names else "")
PY
)"

if [ -z "$fallback_name" ]; then
  echo "No available iPhone simulator found on this runner." >&2
  xcrun simctl list devices available >&2
  exit 1
fi

echo "iPhone 15 is not available on this runner image. Using '${fallback_name}'." >&2
echo "$fallback_name"
