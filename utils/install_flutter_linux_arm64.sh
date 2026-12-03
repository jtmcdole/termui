#!/usr/bin/env bash
set -euo pipefail

# Installs the current stable Flutter SDK for native Linux ARM64 runners via a
# shallow git clone of flutter/flutter verified against releases_linux.json,
# followed by `flutter precache --linux`.
#
# Removal trigger: replace this script and the setup-flutter-linux-arm64
# composite action with `subosito/flutter-action` (`architecture: arm64`) once
# `releases_linux.json` publishes `dart_sdk_arch: arm64` archives.

DEFAULT_RELEASES_BASE_URL="https://storage.googleapis.com/flutter_infra_release/releases"
DEFAULT_FLUTTER_REPO_URL="https://github.com/flutter/flutter.git"
VERSION_REGEX='^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$'
HASH_REGEX='^[0-9a-f]{40}$'

usage() {
  cat <<'EOF'
Usage: install_flutter_linux_arm64.sh [options]

Resolves the current stable Flutter release from releases_linux.json and
installs Flutter for Linux ARM64 using a verified shallow git clone plus
`flutter precache --linux`.

Options:
  -h, --help                     Show this help message and exit 0.
      --resolve-only             Resolve and validate current_release.stable
                                 metadata, printing version=<ver> and
                                 hash=<40-hex>, then exit.
      --install-dir <dir>        Destination parent directory (installs into
                                 <dir>/flutter). Required unless --resolve-only.
      --releases-base-url <url>  Base URL hosting releases_linux.json
                                 (default: https://storage.googleapis.com/flutter_infra_release/releases).
      --flutter-repo-url <url>   Flutter git repository URL or local path
                                 (default: https://github.com/flutter/flutter.git).
      --version <ver>            Pre-resolved Flutter version tag (requires --hash).
      --hash <40-hex>            Pre-resolved 40-char commit hash (requires --version).
EOF
}

require_arg_value() {
  local flag="$1"
  local remaining="$2"
  if [ "$remaining" -lt 2 ]; then
    echo "Error: missing value for ${flag}" >&2
    usage >&2
    exit 64
  fi
}

require_tool() {
  local tool="$1"
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "Error: ${tool} executable not found on PATH" >&2
    exit 1
  fi
}

validate_version() {
  local value="$1"
  local LC_ALL=C
  if [[ "$value" == *$'\n'* ]] || [[ ! "$value" =~ $VERSION_REGEX ]]; then
    echo "Error: invalid Flutter version '${value}'" >&2
    return 1
  fi
}

validate_hash() {
  local value="$1"
  local LC_ALL=C
  if [[ "$value" == *$'\n'* ]] || [[ ! "$value" =~ $HASH_REGEX ]]; then
    echo "Error: invalid Flutter commit hash '${value}'" >&2
    return 1
  fi
}

RESOLVE_ONLY=false
INSTALL_DIR=""
RELEASES_BASE_URL="$DEFAULT_RELEASES_BASE_URL"
FLUTTER_REPO_URL="$DEFAULT_FLUTTER_REPO_URL"
FLUTTER_VERSION=""
FLUTTER_HASH=""

while [ "$#" -gt 0 ]; do
  case "$1" in
    -h|--help)
      usage
      exit 0
      ;;
    --resolve-only)
      RESOLVE_ONLY=true
      shift
      ;;
    --install-dir)
      require_arg_value "$1" "$#"
      INSTALL_DIR="$2"
      shift 2
      ;;
    --install-dir=*)
      INSTALL_DIR="${1#*=}"
      shift
      ;;
    --releases-base-url)
      require_arg_value "$1" "$#"
      RELEASES_BASE_URL="$2"
      shift 2
      ;;
    --releases-base-url=*)
      RELEASES_BASE_URL="${1#*=}"
      shift
      ;;
    --flutter-repo-url)
      require_arg_value "$1" "$#"
      FLUTTER_REPO_URL="$2"
      shift 2
      ;;
    --flutter-repo-url=*)
      FLUTTER_REPO_URL="${1#*=}"
      shift
      ;;
    --version)
      require_arg_value "$1" "$#"
      FLUTTER_VERSION="$2"
      shift 2
      ;;
    --version=*)
      FLUTTER_VERSION="${1#*=}"
      shift
      ;;
    --hash)
      require_arg_value "$1" "$#"
      FLUTTER_HASH="$2"
      shift 2
      ;;
    --hash=*)
      FLUTTER_HASH="${1#*=}"
      shift
      ;;
    *)
      echo "Error: unknown argument: $1" >&2
      usage >&2
      exit 64
      ;;
  esac
done

if { [ -n "$FLUTTER_VERSION" ] && [ -z "$FLUTTER_HASH" ]; } || \
   { [ -z "$FLUTTER_VERSION" ] && [ -n "$FLUTTER_HASH" ]; }; then
  echo "Error: --version and --hash must be provided together" >&2
  exit 64
fi

if [ "$RESOLVE_ONLY" = false ] && [ -z "$INSTALL_DIR" ]; then
  echo "Error: --install-dir is required unless --resolve-only is specified" >&2
  usage >&2
  exit 64
fi

if [ -z "$RELEASES_BASE_URL" ]; then
  echo "Error: --releases-base-url must not be empty" >&2
  exit 64
fi

if [ "$RESOLVE_ONLY" = false ] && [ -z "$FLUTTER_REPO_URL" ]; then
  echo "Error: --flutter-repo-url must not be empty" >&2
  exit 64
fi

MANIFEST_DIR=""
STAGE_DIR=""
INSTALL_MOVED=false
INSTALL_COMPLETE=false
cleanup() {
  if [ -n "$MANIFEST_DIR" ] && [ -d "$MANIFEST_DIR" ]; then
    rm -rf "$MANIFEST_DIR"
  fi
  if [ -n "$STAGE_DIR" ] && [ -d "$STAGE_DIR" ]; then
    rm -rf "$STAGE_DIR"
  fi
  if [ "$INSTALL_MOVED" = true ] && [ "$INSTALL_COMPLETE" = false ] && [ -n "$INSTALL_DIR" ]; then
    rm -rf "${INSTALL_DIR}/flutter"
  fi
}
trap cleanup EXIT

resolve_from_manifest() {
  require_tool curl
  require_tool python3
  MANIFEST_DIR="$(mktemp -d)"

  local manifest_url="${RELEASES_BASE_URL%/}/releases_linux.json"
  local manifest_file="${MANIFEST_DIR}/releases_linux.json"
  if ! curl -fsSL --proto '=https,http' --proto-redir '=https,http' --retry 3 --retry-delay 1 --max-time 60 -o "$manifest_file" -- "$manifest_url"; then
    echo "Error: failed to fetch Flutter release manifest from ${manifest_url}" >&2
    exit 1
  fi

  local resolved
  if ! resolved="$(python3 - "$manifest_file" <<'PY'
import json
import re
import sys

version_re = re.compile(r"^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$")
hash_re = re.compile(r"^[0-9a-f]{40}$")

try:
    with open(sys.argv[1], "r", encoding="utf-8") as f:
        data = json.load(f)
except Exception as exc:
    sys.stderr.write(f"Error: invalid JSON in releases_linux.json: {exc}\n")
    sys.exit(1)

if not isinstance(data, dict):
    sys.stderr.write("Error: releases_linux.json root must be a JSON object\n")
    sys.exit(1)

current_release = data.get("current_release")
if not isinstance(current_release, dict):
    sys.stderr.write("Error: missing current_release object in releases_linux.json\n")
    sys.exit(1)

stable_hash = current_release.get("stable")
if not isinstance(stable_hash, str) or not hash_re.fullmatch(stable_hash):
    sys.stderr.write(
        f"Error: invalid or missing current_release.stable hash: {stable_hash!r}\n"
    )
    sys.exit(1)

releases = data.get("releases")
if not isinstance(releases, list):
    sys.stderr.write("Error: missing releases array in releases_linux.json\n")
    sys.exit(1)

matching = [
    entry
    for entry in releases
    if isinstance(entry, dict) and entry.get("hash") == stable_hash
]
entry = next(
    (item for item in matching if item.get("channel") == "stable"),
    None,
)
if entry is None:
    entry = next(
        (item for item in matching if item.get("channel") is None),
        None,
    )
if entry is None:
    sys.stderr.write(
        f"Error: no stable release entry matching hash {stable_hash} in releases_linux.json\n"
    )
    sys.exit(1)

version = entry.get("version")
if not isinstance(version, str) or not version_re.fullmatch(version):
    sys.stderr.write(
        f"Error: invalid or missing stable release version: {version!r}\n"
    )
    sys.exit(1)

print(f"version={version}")
print(f"hash={stable_hash}")
PY
  )"; then
    exit 1
  fi

  local key value
  while IFS='=' read -r key value; do
    case "$key" in
      version) FLUTTER_VERSION="$value" ;;
      hash) FLUTTER_HASH="$value" ;;
    esac
  done <<< "$resolved"
}

if [ -z "$FLUTTER_VERSION" ] || [ -z "$FLUTTER_HASH" ]; then
  resolve_from_manifest
fi

validate_version "$FLUTTER_VERSION"
validate_hash "$FLUTTER_HASH"

if [ "$RESOLVE_ONLY" = true ]; then
  printf 'version=%s\n' "$FLUTTER_VERSION"
  printf 'hash=%s\n' "$FLUTTER_HASH"
  exit 0
fi

require_tool git
mkdir -p "$INSTALL_DIR"
STAGE_DIR="$(mktemp -d "${INSTALL_DIR}/.flutter-stage.XXXXXX")"

git -c advice.detachedHead=false clone \
  --depth 1 \
  --branch "$FLUTTER_VERSION" \
  -- "$FLUTTER_REPO_URL" "${STAGE_DIR}/flutter"

ACTUAL_HASH="$(git -C "${STAGE_DIR}/flutter" rev-parse HEAD)"
if [ "$ACTUAL_HASH" != "$FLUTTER_HASH" ]; then
  echo "Error: Flutter checkout hash mismatch for version ${FLUTTER_VERSION}: expected ${FLUTTER_HASH}, got ${ACTUAL_HASH}" >&2
  exit 1
fi

git -C "${STAGE_DIR}/flutter" checkout -q -B stable HEAD

if [ ! -x "${STAGE_DIR}/flutter/bin/flutter" ]; then
  echo "Error: expected executable Flutter entrypoint not found at ${STAGE_DIR}/flutter/bin/flutter" >&2
  exit 1
fi

INSTALL_MOVED=true
rm -rf "${INSTALL_DIR}/flutter"
mv "${STAGE_DIR}/flutter" "${INSTALL_DIR}/flutter"

FLUTTER_BIN="${INSTALL_DIR}/flutter/bin/flutter"
"$FLUTTER_BIN" precache --linux
INSTALL_COMPLETE=true
