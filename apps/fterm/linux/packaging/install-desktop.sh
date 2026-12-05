#!/usr/bin/env bash
set -euo pipefail

APP_ID="org.mcdole.fterm"
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
DATA_HOME="${XDG_DATA_HOME:-${HOME}/.local/share}"
DESKTOP_DST="${DATA_HOME}/applications/${APP_ID}.desktop"
ICON_ROOT_SRC="${SCRIPT_DIR}/share/icons/hicolor"
ICON_ROOT_DST="${DATA_HOME}/icons/hicolor"

UNINSTALL=0
BIN_PATH=""

usage() {
  cat << 'EOF'
Install or remove the FreeDesktop launcher and app icons for fterm.

Usage:
  ./install-desktop.sh [--bin <path>]
  ./install-desktop.sh --uninstall
  ./install-desktop.sh -h | --help

Options:
  --bin <path>  Executable path written to Exec= in the .desktop entry.
                Defaults to <bundle-dir>/fterm.
  --uninstall   Remove the installed .desktop entry and hicolor icons.
  -h, --help    Show this help message.
EOF
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --bin)
      if [ "$#" -lt 2 ] || [ -z "$2" ]; then
        echo "Error: --bin requires a non-empty path." >&2
        exit 2
      fi
      BIN_PATH="$2"
      shift 2
      ;;
    --uninstall)
      UNINSTALL=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Error: unknown option '$1'." >&2
      usage >&2
      exit 2
      ;;
  esac
done

refresh_caches() {
  if command -v update-desktop-database > /dev/null 2>&1; then
    update-desktop-database "${DATA_HOME}/applications" > /dev/null 2>&1 || true
  fi
  if command -v gtk-update-icon-cache > /dev/null 2>&1; then
    gtk-update-icon-cache -f -t "${ICON_ROOT_DST}" > /dev/null 2>&1 || true
  elif command -v gtk4-update-icon-cache > /dev/null 2>&1; then
    gtk4-update-icon-cache -f -t "${ICON_ROOT_DST}" > /dev/null 2>&1 || true
  fi
}

if [ "$UNINSTALL" -eq 1 ]; then
  rm -f \
    "${DESKTOP_DST}" \
    "${ICON_ROOT_DST}/192x192/apps/${APP_ID}.png" \
    "${ICON_ROOT_DST}/512x512/apps/${APP_ID}.png" \
    "${ICON_ROOT_DST}/scalable/apps/${APP_ID}.svg"
  refresh_caches
  echo "Removed ${APP_ID} desktop entry and icons from ${DATA_HOME}."
  exit 0
fi

DESKTOP_SRC="${SCRIPT_DIR}/share/applications/${APP_ID}.desktop"
if [ ! -f "${DESKTOP_SRC}" ]; then
  echo "Error: missing ${DESKTOP_SRC}." >&2
  exit 1
fi

if [ -z "${BIN_PATH}" ]; then
  BIN_PATH="${SCRIPT_DIR}/fterm"
fi

# Quote Exec= per FreeDesktop Desktop Entry spec if path contains spaces or reserved chars.
format_exec_path() {
  local raw="$1"
  if [[ "$raw" =~ [[:space:]\"\'\\\$\`\&\|\;\<\>\(\)\*\?\~\#] ]]; then
    local escaped="${raw//\\/\\\\}"
    escaped="${escaped//\"/\\\"}"
    escaped="${escaped//\`/\\\`}"
    escaped="${escaped//\$/\\\$}"
    printf '"%s"' "$escaped"
  else
    printf '%s' "$raw"
  fi
}

EXEC_VALUE="$(format_exec_path "${BIN_PATH}")"

mkdir -p \
  "${DATA_HOME}/applications" \
  "${ICON_ROOT_DST}/192x192/apps" \
  "${ICON_ROOT_DST}/512x512/apps" \
  "${ICON_ROOT_DST}/scalable/apps"

for rel in \
  "192x192/apps/${APP_ID}.png" \
  "512x512/apps/${APP_ID}.png" \
  "scalable/apps/${APP_ID}.svg"; do
  if [ -f "${ICON_ROOT_SRC}/${rel}" ]; then
    install -m 0644 "${ICON_ROOT_SRC}/${rel}" "${ICON_ROOT_DST}/${rel}"
  fi
done

EXEC_VALUE="${EXEC_VALUE}" awk '
  /^Exec=/ { print "Exec=" ENVIRON["EXEC_VALUE"]; next }
  { print }
' "${DESKTOP_SRC}" > "${DESKTOP_DST}"
chmod 0644 "${DESKTOP_DST}"

refresh_caches

echo "Installed ${DESKTOP_DST} (Exec=${EXEC_VALUE}) and hicolor icons in ${ICON_ROOT_DST}."
