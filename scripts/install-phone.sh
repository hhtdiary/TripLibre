#!/usr/bin/env bash
# Build, sign (free Personal Team is fine) and install HHT on the connected iPhone.
# Always installs a fresh, optimized (Release) build of the current checkout: a Debug build runs inference about
# 9x slower. If the build fails nothing is installed. CONFIG=Debug ./scripts/install-phone.sh for a debuggable build.
# Re-run every ≤7 days with a free Apple ID to renew the signature; app data is kept.
set -euo pipefail
cd "$(dirname "$0")/.."

tmp=$(mktemp)
xcrun devicectl list devices --json-output "$tmp" >/dev/null
udid=$(python3 - "$tmp" <<'PY'
import json, sys
devs = json.load(open(sys.argv[1]))["result"]["devices"]
phones = [d for d in devs
          if d.get("hardwareProperties", {}).get("reality") == "physical"
          and d.get("hardwareProperties", {}).get("platform") == "iOS"
          and d.get("connectionProperties", {}).get("tunnelState") != "unavailable"]
print(phones[0]["hardwareProperties"]["udid"] if phones else "")
PY
)
rm -f "$tmp"
if [[ -z "$udid" ]]; then
  echo "No iPhone found. Connect it by cable, unlock it, tap 'Trust', and make sure Developer Mode is on." >&2
  exit 1
fi
config=${CONFIG:-Release}
case "$config" in
  Release|Debug) ;;
  *) echo "CONFIG must be Release or Debug, not '$config'." >&2; exit 1 ;;
esac

commit=$(git rev-parse --short HEAD 2>/dev/null || echo unknown)
[[ -z "$(git status --porcelain 2>/dev/null)" ]] || commit="$commit + uncommitted changes"
echo "→ Building $config ($commit) for iPhone $udid"

app=.build-xcode/phone/Build/Products/$config-iphoneos/HHT.app
log=.build-xcode/phone-build.log
mkdir -p .build-xcode
# the exit status decides: an app left over from an earlier build must never be installed in place of a failed one
if ! xcodebuild -project HHT.xcodeproj -scheme HHT -configuration "$config" -destination "id=$udid" \
  -derivedDataPath .build-xcode/phone -allowProvisioningUpdates build >"$log" 2>&1; then
  grep -E "error:" "$log" | sort -u >&2 || tail -20 "$log" >&2
  echo "Build failed; nothing was installed. Full log: $log" >&2
  exit 1
fi
[[ -d "$app" ]] || { echo "Build finished but $app is missing. Full log: $log" >&2; exit 1; }

if [[ -n "${BUILD_ONLY:-}" ]]; then
  echo "✓ Built $app (BUILD_ONLY: not installed)"
  exit 0
fi
echo "→ Installing"
xcrun devicectl device install app --device "$udid" "$app" >/dev/null
echo "✓ Installed $config build ($commit). Data on the phone is preserved."
