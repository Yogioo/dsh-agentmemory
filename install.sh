#!/usr/bin/env bash
# dsh-agentmemory installer (Linux / macOS / Git Bash on Windows).
# Copies the plugin into a dsh profile's flat fallback directory and
# registers it in the profile's cordis.patch.yml. Dependency linking is
# best-effort only: dsh itself maintains the fallback links at every boot
# (POSIX symlinks; Windows junctions), so skipping the ln steps is fine.
#
# Windows PowerShell users: use install.ps1 instead of this script.
#
# Idempotent: safe to re-run; an existing `id: agentmemory` patch entry is
# left untouched (edit cordis.patch.yml by hand to change settings).
#
# Usage:
#   ./install.sh                          # local agentmemory (default)
#   ./install.sh --base-url https://<your-host>:9999
#   ./install.sh --api-key <secret>       # literal key, overrides env
#   ./install.sh --profile headless
#
# Env overrides: DSH_HOME, DSH_AM_BASE_URL, DSH_AM_API_KEY_ENV
set -euo pipefail

BASE_URL="${DSH_AM_BASE_URL:-http://localhost:3111}"
API_KEY_ENV="${DSH_AM_API_KEY_ENV:-AGENTMEMORY_SECRET}"
API_KEY=""
PROFILE="web"
DSH_HOME="${DSH_HOME:-$HOME/.dsh}"

usage() {
  sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'
  exit "${1:-0}"
}

while [ $# -gt 0 ]; do
  case "$1" in
    --base-url) BASE_URL="$2"; shift 2 ;;
    --api-key)  API_KEY="$2";  shift 2 ;;
    --profile)  PROFILE="$2";  shift 2 ;;
    --help|-h)  usage ;;
    *) echo "unknown option: $1" >&2; usage 1 ;;
  esac
done

echo "==> target profile: $PROFILE  baseUrl: $BASE_URL"

# --- locate the global dsh install (optional: for best-effort dep links) ---
DSH_BIN="$(command -v dsh || true)"
if [ -z "$DSH_BIN" ]; then
  echo "ERROR: 'dsh' not found on PATH. Install it first: npm i -g @deepseek-ai/dsh" >&2
  exit 1
fi
DSH_PKG="$(dirname "$(dirname "$(readlink -f "$DSH_BIN")")")"
echo "==> global dsh package: $DSH_PKG"

# --- copy plugin into the flat fallback directory --------------------------
SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET="$DSH_HOME/profiles/node_modules"
mkdir -p "$TARGET/@deepseek-ai"
mkdir -p "$TARGET/dsh-agentmemory"
cp -a "$SRC/lib/." "$TARGET/dsh-agentmemory/lib/"
cp -a "$SRC/package.json" "$TARGET/dsh-agentmemory/package.json"
echo "==> plugin copied to $TARGET/dsh-agentmemory"

# --- best-effort peer-dep links (usually already maintained by dsh boot) ----
for dep in dsh-tools schemastery; do
  LINK="$TARGET/@deepseek-ai/$dep"
  if [ -e "$LINK" ] || [ -L "$LINK" ]; then
    echo "==> $LINK already present — skipping (dsh boot maintains the fallback)"
  elif [ -d "$DSH_PKG/node_modules/@deepseek-ai/$dep" ]; then
    if ln -sfn "$DSH_PKG/node_modules/@deepseek-ai/$dep" "$LINK" 2>/dev/null; then
      echo "==> linked $dep (dsh would have created this at next boot anyway)"
    else
      echo "warning: could not link $dep — dsh will create it at next boot"
    fi
  else
    echo "warning: $DSH_PKG/node_modules/@deepseek-ai/$dep not found — dsh will create the link at next boot"
  fi
done

# --- register in the profile's cordis.patch.yml -----------------------------
PATCH="$DSH_HOME/profiles/$PROFILE/cordis.patch.yml"
mkdir -p "$(dirname "$PATCH")"

# meaningful lines = file minus comments and blanks
meaningful() {
  [ -f "$PATCH" ] && grep -vE '^\s*(#|$)' "$PATCH" || true
}

# 1) Surgical repair: dsh scaffolds new profiles with a bare `[]` placeholder,
#    and appending after it is invalid YAML ("end of the stream or a document
#    separator is expected"). Remove ONLY the scaffold line(s) in place —
#    comments and any other entries the user has are kept untouched.
if [ -f "$PATCH" ] && meaningful | grep -qE '^\s*\[\s*\]\s*$'; then
  sed -i -E '/^\s*\[\s*\]\s*$/d' "$PATCH"
  echo "==> repaired $PATCH (removed the default [] scaffold line)"
fi

# 2) Idempotent skip / error / append / create
if [ -f "$PATCH" ] && grep -qE '^\s*-\s*id:\s*agentmemory\s*$' "$PATCH"; then
  echo "==> $PATCH already has 'id: agentmemory' — leaving it untouched."
  echo "    (baseUrl/apiKey are read from there; edit the file to change them)"
elif [ -f "$PATCH" ] && [ -n "$(meaningful)" ] && ! meaningful | grep -qE '^-\s'; then
  echo "ERROR: $PATCH does not look like a top-level YAML list — add the entry manually:" >&2
  cat <<'EOF' >&2
- insert:
    - id: agentmemory
      name: dsh-agentmemory
      config:
        baseUrl: http://localhost:3111
        apiKeyEnv: AGENTMEMORY_SECRET
EOF
  exit 1
elif [ -f "$PATCH" ]; then
  {
    [ -s "$PATCH" ] && printf '\n'
    printf '%s\n' "- insert:"
    printf '%s\n' "    - id: agentmemory"
    printf '%s\n' "      name: dsh-agentmemory"
    printf '%s\n' "      config:"
    printf '%s\n' "        baseUrl: $BASE_URL"
    if [ -n "$API_KEY" ]; then
      printf '%s\n' "        apiKey: $API_KEY"
    else
      printf '%s\n' "        apiKeyEnv: $API_KEY_ENV"
    fi
  } >> "$PATCH"
  echo "==> registered in $PATCH"
else
  {
    printf '%s\n' "# dsh-agentmemory patch entry (installed by $(basename "$0"), $(date +%F))"
    printf '%s\n' "- insert:"
    printf '%s\n' "    - id: agentmemory"
    printf '%s\n' "      name: dsh-agentmemory"
    printf '%s\n' "      config:"
    printf '%s\n' "        baseUrl: $BASE_URL"
    if [ -n "$API_KEY" ]; then
      printf '%s\n' "        apiKey: $API_KEY"
    else
      printf '%s\n' "        apiKeyEnv: $API_KEY_ENV"
    fi
  } > "$PATCH"
  echo "==> registered in $PATCH"
fi

# --- next steps ---------------------------------------------------------------
echo
echo "Done. Next:"
if [ -n "$API_KEY" ]; then
  echo "  1. The secret is now in $PATCH (chmod 600 it if the file is world-readable)."
else
  echo "  1. Make sure the dsh process sees $API_KEY_ENV (systemd ignores ~/.bashrc):"
  echo "     add 'Environment=$API_KEY_ENV=<secret>' to your dsh.service and run"
  echo "     sudo systemctl daemon-reload"
fi
echo "  2. Restart dsh so the plugin code is loaded:  sudo systemctl restart dsh"
echo "     (cordis.patch.yml config edits hot-reload; a fresh plugin install needs a restart)"
echo "  3. Verify: ask any agent to call memory_health, or"
echo "     curl -s -H \"Authorization: Bearer \$$API_KEY_ENV\" $BASE_URL/agentmemory/health"
