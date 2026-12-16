#!/usr/bin/env bash
# Run an isolated Quantum server with the sample files for integration tests.
# Use FB_TEST_VERSION to choose the server and FB_TEST_PORT to choose the port.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REL="${FB_TEST_VERSION:-1.4.0}"
PORT="${FB_TEST_PORT:-8080}"
if ! [[ "$PORT" =~ ^[1-9][0-9]{0,4}$ ]] || (( PORT > 65535 )); then
  echo "Use a test port from 1 to 65535." >&2
  exit 2
fi
case "$REL" in
  1.4.0|2.0.2) ;;
  *) echo "Unsupported Quantum version." >&2; exit 2 ;;
esac
WORK="$HERE/.quantum-test/$REL"
BIN="$WORK/fb-official"
CFG="$WORK/config-$PORT.yaml"
DATA="$WORK/fbdata"

# Pick the release asset for this host (assets are named <os>-<arch>-filebrowser).
os="$(uname -s | tr '[:upper:]' '[:lower:]')"
case "$(uname -m)" in
  arm64|aarch64) arch="arm64" ;;
  x86_64|amd64)  arch="amd64" ;;
  *) echo "unsupported arch: $(uname -m)" >&2; exit 1 ;;
esac
URL="https://github.com/gtsteffaniak/filebrowser/releases/download/v$REL-stable/$os-$arch-filebrowser"

setup() {
  mkdir -p "$WORK"
  if [ ! -x "$BIN" ]; then
    echo "Downloading Quantum $REL"
    curl -fsSL --retry 3 --max-time 300 -o "$BIN.part" "$URL"
    mv "$BIN.part" "$BIN"
  fi
  local digest
  digest=$(awk -v key="$REL/$os-$arch" '$2 == key {print $1}' "$HERE/tool/quantum.sha256")
  [[ -n "$digest" ]] || { echo "Missing checksum for $os-$arch." >&2; exit 1; }
  printf '%s  %s\n' "$digest" "$BIN" | shasum -a 256 -c -
  chmod +x "$BIN"
  if [ ! -f "$CFG" ]; then
    local network=server
    if [[ "$REL" == 2.* ]]; then network=http; fi
    cat > "$CFG" <<EOF
$network:
  listen: "127.0.0.1"
  port: $PORT
EOF
    if [[ "$network" == http ]]; then echo 'server:' >> "$CFG"; fi
    cat >> "$CFG" <<EOF
  sources:
    - path: "$DATA"
      name: "files"
auth:
  adminUsername: "admin"
  adminPassword: "admin12345"
  methods:
    password:
      enabled: true
      minLength: 5
      signup: false
EOF
  fi
  if [ ! -d "$DATA" ]; then
    mkdir -p "$DATA/Photos" "$DATA/Documents/Reports" "$DATA/Music"
    printf 'Hello from quantum migration test.\n' > "$DATA/readme.txt"
    printf 'alpha\n'          > "$DATA/Documents/alpha.txt"
    printf 'beta beta beta\n' > "$DATA/Documents/beta.md"
    printf 'Q3 financials\n'  > "$DATA/Documents/Reports/q3-report.txt"
    for n in 1 2 10; do printf 'img placeholder %s\n' "$n" > "$DATA/Photos/img$n.txt"; done
    # tiny 1x1 red PNG so image listing/preview has a real image
    python3 - "$DATA/Photos/red.png" <<'PY' 2>/dev/null || true
import sys,base64
open(sys.argv[1],'wb').write(base64.b64decode(
 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=='))
PY
  fi
  echo "setup ok: bin=$BIN cfg=$CFG data=$DATA"
}

case "${1:-run}" in
  setup) setup ;;
  run)   setup; cd "$WORK"; exec "$BIN" -c "$CFG" ;;
  *)     echo "usage: $0 {setup|run}" >&2; exit 2 ;;
esac
