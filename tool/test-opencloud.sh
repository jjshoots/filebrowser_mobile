#!/usr/bin/env bash
# Run the OpenCloud tests on Linux x86-64 with an isolated data directory.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
version=9.1.2
digest=463734af659bf802ac8ccd68767560189d86cf6d32bebe729ea60b1e14983768
name="opencloud-$version-linux-amd64"
binary="$PWD/build/$name"
mkdir -p build
if [[ ! -f "$binary" ]]; then
  curl -fsSL --retry 3 --max-time 300 -o "$binary.part" \
    "https://github.com/opencloud-eu/opencloud/releases/download/v$version/$name"
  mv "$binary.part" "$binary"
fi
printf '%s  %s\n' "$digest" "$binary" | sha256sum --check
chmod u+x "$binary"

# Keep the test proxy and internal services separate from other instances.
python3 - <<'PY'
import socket
for port in (19200, 9233, 9142, 9158):
    with socket.socket() as sock:
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        sock.bind(('127.0.0.1', port))
        sock.listen()
PY
work=$(mktemp -d)
cleanup() {
  if [[ -n "${pid:-}" ]]; then
    kill "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
  fi
  rm -rf -- "$work"
}
trap cleanup EXIT
export OC_CONFIG_DIR="$work/config" OC_DATA_DIR="$work/data"
export OC_BASE_DATA_PATH="$OC_DATA_DIR" OC_LOG_LEVEL=error
export PROXY_HTTP_ADDR=127.0.0.1:19200 PROXY_TLS=false
export OC_URL="http://$PROXY_HTTP_ADDR" OC_EXCLUDE_RUN_SERVICES=idp
export OC_INSECURE=true
mkdir "$OC_CONFIG_DIR" "$OC_DATA_DIR"
"$binary" init --insecure=true >"$work/init.log" 2>&1
"$binary" server >"$work/server.log" 2>&1 &
pid=$!
for attempt in {1..60}; do
  if ! kill -0 "$pid" 2>/dev/null; then
    echo 'OpenCloud stopped before the tests started.' >&2
    exit 1
  fi
  if curl --max-time 2 -fsS "$OC_URL/status.php" >/dev/null 2>&1 &&
      "$binary" auth-app create --user-name admin --expiration 15m >"$work/token" 2>/dev/null; then
    break
  fi
  if [[ "$attempt" == 60 ]]; then
    echo 'OpenCloud did not start within the time limit.' >&2
    exit 1
  fi
  sleep 1
done
OC_TEST_TOKEN=$(sed -n 's/.*: *//p' "$work/token" | tail -1)
test -n "$OC_TEST_TOKEN"
export OC_TEST_TOKEN OC_TEST_URL="$OC_URL"
flutter test --no-pub --tags integration --run-skipped -j 1 test/opencloud
