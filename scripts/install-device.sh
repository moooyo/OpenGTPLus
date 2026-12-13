#!/usr/bin/env bash
set -euo pipefail

# One-command build, sign, and install helper for deploying OpenGTPlus
# to a connected physical iOS device using LocalSigning.xcconfig.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
PROJECT_PATH="${REPO_ROOT}/OpenGTPlus.xcodeproj"
SCHEME="OpenGTPlus"
CONFIGURATION="Release"
XCCONFIG_PATH="${REPO_ROOT}/LocalSigning.xcconfig"
DEVICE_ID="${DEVICE_ID:-}"
LAUNCH_APP=0
KEEP_BUILD=0

usage() {
  cat <<'EOF'
Usage: ./scripts/install-device.sh [options]

Build, sign, and install OpenGTPlus onto a connected physical iOS device.

Options:
  -d, --device <UDID>          Target device UDID (auto-detected when omitted)
  -c, --configuration <NAME>   Build configuration: Release or Debug (default: Release)
  -x, --xcconfig <PATH>        Signing xcconfig path (default: ./LocalSigning.xcconfig)
  -l, --launch                 Launch the app on the device after installation
      --keep-build             Keep temporary DerivedData directory after finishing
  -h, --help                   Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    -d|--device)
      [[ $# -ge 2 ]] || { echo "Error: --device requires a value." >&2; exit 1; }
      DEVICE_ID="$2"
      shift 2
      ;;
    -c|--configuration)
      [[ $# -ge 2 ]] || { echo "Error: --configuration requires a value." >&2; exit 1; }
      CONFIGURATION="$2"
      shift 2
      ;;
    -x|--xcconfig)
      [[ $# -ge 2 ]] || { echo "Error: --xcconfig requires a value." >&2; exit 1; }
      XCCONFIG_PATH="$2"
      shift 2
      ;;
    -l|--launch)
      LAUNCH_APP=1
      shift
      ;;
    --keep-build)
      KEEP_BUILD=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Error: Unknown option '$1'." >&2
      usage >&2
      exit 1
      ;;
  esac
done

if [[ "${CONFIGURATION}" != "Release" && "${CONFIGURATION}" != "Debug" ]]; then
  echo "Error: Unsupported configuration '${CONFIGURATION}' (expected Release or Debug)." >&2
  exit 1
fi

# Ensure DEVELOPER_DIR points to a full Xcode installation when xcode-select
# defaults to CommandLineTools.
if [[ -z "${DEVELOPER_DIR:-}" ]]; then
  if ! xcodebuild -version >/dev/null 2>&1; then
    if [[ -d "/Applications/Xcode.app/Contents/Developer" ]]; then
      export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
    else
      echo "Error: Full Xcode installation not found. Set DEVELOPER_DIR or run xcode-select." >&2
      exit 1
    fi
  fi
fi

if [[ ! -d "${PROJECT_PATH}" ]]; then
  echo "Error: Xcode project not found at ${PROJECT_PATH}." >&2
  exit 1
fi

if [[ ! -f "${XCCONFIG_PATH}" ]]; then
  cat >&2 <<EOF
Error: Signing config not found at ${XCCONFIG_PATH}.

Create LocalSigning.xcconfig (git-ignored) at the repository root, for example:

  DEVELOPMENT_TEAM = YOUR_10_CHAR_TEAM_ID
  PRODUCT_BUNDLE_IDENTIFIER = com.yourname.opengtplus

For manual signing with a specific provisioning profile, also add:

  CODE_SIGN_STYLE = Manual
  CODE_SIGN_IDENTITY = Apple Development
  PROVISIONING_PROFILE_SPECIFIER = Your Profile Name
EOF
  exit 1
fi

TMP_ROOT="$(mktemp -d -t opengtplus-install)"
DERIVED_DATA="${TMP_ROOT}/DerivedData"
DEVICES_JSON="${TMP_ROOT}/devices.json"

cleanup() {
  if [[ "${KEEP_BUILD}" -eq 1 ]]; then
    echo "Kept build artifacts at: ${TMP_ROOT}"
  else
    rm -rf "${TMP_ROOT}"
  fi
}
trap cleanup EXIT

detect_device() {
  xcrun devicectl list devices --json-output "${DEVICES_JSON}" >/dev/null

  python3 -I - "${DEVICES_JSON}" <<'PY'
import json
import sys

with open(sys.argv[1], "r", encoding="utf-8") as fh:
    payload = json.load(fh)

devices = payload.get("result", {}).get("devices", [])
candidates = []
for dev in devices:
    hp = dev.get("hardwareProperties", {})
    cp = dev.get("connectionProperties", {})
    dp = dev.get("deviceProperties", {})
    if hp.get("reality") != "physical":
        continue
    if hp.get("platform") != "iOS":
        continue
    if cp.get("pairingState") != "paired":
        continue
    if cp.get("tunnelState") not in ("connected", "available"):
        continue
    udid = hp.get("udid") or dev.get("identifier")
    if udid:
        candidates.append((udid, dp.get("name", "iOS Device"), cp.get("tunnelState", "")))

if not candidates:
    sys.stderr.write(
        "Error: No connected physical iOS device found.\n"
        "Connect and unlock your iPhone, ensure Developer Mode is enabled, or pass --device <UDID>.\n"
    )
    sys.exit(2)

if len(candidates) > 1:
    connected = [c for c in candidates if c[2] == "connected"]
    if len(connected) == 1:
        print(f"{connected[0][0]}\t{connected[0][1]}")
        sys.exit(0)
    sys.stderr.write("Error: Multiple physical iOS devices detected. Specify one with --device <UDID>:\n")
    for udid, name, state in candidates:
        sys.stderr.write(f"  - {name}: {udid} ({state})\n")
    sys.exit(3)

print(f"{candidates[0][0]}\t{candidates[0][1]}")
PY
}

DEVICE_NAME=""
if [[ -z "${DEVICE_ID}" ]]; then
  DETECTED="$(detect_device)"
  DEVICE_ID="${DETECTED%%$'\t'*}"
  DEVICE_NAME="${DETECTED#*$'\t'}"
  echo "==> Target device: ${DEVICE_NAME} (${DEVICE_ID})"
else
  echo "==> Target device: ${DEVICE_ID}"
fi

XCODEBUILD_ARGS=(
  -project "${PROJECT_PATH}"
  -scheme "${SCHEME}"
  -configuration "${CONFIGURATION}"
  -destination "id=${DEVICE_ID}"
  -xcconfig "${XCCONFIG_PATH}"
  -derivedDataPath "${DERIVED_DATA}"
)

# Enable automatic provisioning updates unless the xcconfig explicitly selects Manual signing.
if ! grep -Eiq '^[[:space:]]*CODE_SIGN_STYLE[[:space:]]*=[[:space:]]*Manual([[:space:]]|$)' "${XCCONFIG_PATH}"; then
  XCODEBUILD_ARGS+=(-allowProvisioningUpdates)
fi

echo "==> Building ${SCHEME} (${CONFIGURATION})..."
xcodebuild "${XCODEBUILD_ARGS[@]}" build

APP_PATH="${DERIVED_DATA}/Build/Products/${CONFIGURATION}-iphoneos/${SCHEME}.app"
if [[ ! -d "${APP_PATH}" ]]; then
  echo "Error: Built app bundle not found at ${APP_PATH}." >&2
  exit 1
fi

echo "==> Installing $(basename "${APP_PATH}") onto ${DEVICE_ID}..."
xcrun devicectl device install app --device "${DEVICE_ID}" "${APP_PATH}"

if [[ "${LAUNCH_APP}" -eq 1 ]]; then
  BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "${APP_PATH}/Info.plist")"
  echo "==> Launching ${BUNDLE_ID}..."
  xcrun devicectl device process launch --device "${DEVICE_ID}" "${BUNDLE_ID}"
fi

echo "==> Done."
