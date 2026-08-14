#!/usr/bin/env bash
# dsh-agentmemory installer — copy the plugin into a dsh profile's flat
# fallback directory, link its @deepseek-ai/* deps from the global dsh
# install, and register it in the profile's cordis.patch.yml.
#
# Idempotent: safe to re-run; an existing `id: agentmemory` patch entry is
# left untouched (edit cordis.patch.yml by hand to change settings).
#
# Usage:
#   ./install.sh                          # local agentmemory (default)
#   ./install.sh --base-url https://YOUR-HOST:9999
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

# --- locate the global dsh install (peer deps are linked from it) ----------
DSH_BIN="$(command -v dsh || true)"
if [ -z "$DSH_BIN" ]; then
  echo "ERROR: 'dsh' not found on PATH. Install it first: npm i -g @deepseek-ai/dsh" >&2
  exit 1
fi
DSH_PKG="$(dirname "$(dirname "$(readlink -f "$DSH_BIN")")")"
for dep in dsh-tools schemastery; do
  [ -d "$DSH_PKG/node_modules/@deepseek-ai/$dep" ] || {
    echo "ERROR: $DSH_PKG/node_modules/@deepseek-ai/$dep not found (dsh layout unexpected)" >&2
    exit 1
  }
done
echo "==> global dsh package: $DSH_PKG"

# --- copy plugin into the flat fallback directory --------------------------
SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET="$DSH_HOME/profiles/node_modules"
mkdir -p "$TARGET/@deepseek-ai"
mkdir -p "$TARGET/dsh-agentmemory"
cp -a "$SRC/lib/." "$TARGET/dsh-agentmemory/lib/"
cp -a "$SRC/package.json" "$TARGET/dsh-agentmemory/package.json"
echo "==> plugin copied to $TARGET/dsh-agentmemory"

# --- link peer deps from the global dsh install -----------------------------
ln -sfn "$DSH_PKG/node_modules/@deepseek-ai/dsh-tools"   "$TARGET/@deepseek-ai/dsh-tools"
ln -sfn "$DSH_PKG/node_modules/@deepseek-ai/schemastery" "$TARGET/@deepseek-ai/schemastery"
echo "==> linked @deepseek-ai/dsh-tools, @deepseek-ai/schemastery"

# --- register in the profile's cordis.patch.yml -----------------------------
PATCH="$DSH_HOME/profiles/$PROFILE/cordis.patch.yml"
mkdir -p "$(dirname "$PATCH")"

if [ -f "$PATCH" ] && grep -qE '^\s*-\s*id:\s*agentmemory\s*$' "$PATCH"; then
  echo "==> $PATCH already has 'id: agentmemory' — leaving it untouched."
  echo "    (baseUrl/apiKey are read from there; edit the file to change them)"
else
  if [ -f "$PATCH" ] && ! grep -qE '^-\s' "$PATCH"; then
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
  fi
  {
    [ -f "$PATCH" ] && [ -s "$PATCH" ] && printf '\n'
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
