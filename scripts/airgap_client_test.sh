#!/usr/bin/env bash
# Air-gap proof for the opencode client (CLIENT=v2, the default, or CLIENT=v1 for opencode 1.x).
#
# Creates a Docker network WITHOUT internet access (internal: true), attaches only Keycloak and LiteLLM
# to it, and in a clean container on that network:
#   1. proves the container has no internet access
#   2. installs opencode + plugin from airgap/dependencies (opencode/<CLIENT>/linux/install.sh --airgap)
#   3. runs the opencode end-to-end test offline: v2 -> scripts/e2e_opencode_v2.sh (logged out refused, /login via
#      Keycloak, one answer, /logout revokes); v1 -> scripts/e2e_opencode_tui.sh
# Requirements: the stack is running; airgap/dependencies populated (airgap/download_dependencies.py).
set -euo pipefail
cd "$(dirname "$0")/.."
REPO="$PWD"
NET=ai-platform-offline-test
IMAGE="ghcr.io/berriai/litellm:${LITELLM_TAG:-v1.108.0}"   # any glibc image with python3 works as the "client machine"
HOME_DIR="$(mktemp -d)"
CLIENT="${CLIENT:-v2}"
case "$CLIENT" in v1) E2E=e2e_opencode_tui.sh ;; v2) E2E=e2e_opencode_v2.sh ;; *) echo "CLIENT must be v1 or v2"; exit 1 ;; esac
cleanup() {
  docker network disconnect "$NET" ai-platform-keycloak-1 >/dev/null 2>&1 || true
  docker network disconnect "$NET" ai-platform-litellm-1 >/dev/null 2>&1 || true
  docker network rm "$NET" >/dev/null 2>&1 || true
  # files were created by the container user; remove them from inside a container
  docker run --rm -v "$HOME_DIR":/h --entrypoint sh "$IMAGE" -c 'rm -rf /h/* /h/.[!.]*' >/dev/null 2>&1 || true
  rmdir "$HOME_DIR" 2>/dev/null || true
}
trap cleanup EXIT

docker network create --internal "$NET" >/dev/null
docker network connect --alias keycloak "$NET" ai-platform-keycloak-1
docker network connect --alias litellm "$NET" ai-platform-litellm-1

docker run --rm --network "$NET" -e HOME=/home/u -e TERM=xterm-256color -e CLIENT="$CLIENT" -e E2E="$E2E" \
  -v "$REPO":/repo:ro -v "$HOME_DIR":/home/u -w /home/u --entrypoint bash "$IMAGE" -c '
set -e
# The platform URLs are http://localhost:8080 (Keycloak) and http://localhost:4000 (LiteLLM), exactly as on a
# workstation; forward them to the services on the isolated network.
python3 - <<PY &
import socket, threading
def pipe(a, b):
    # copy a -> b; on EOF half-close b (keep the other direction alive, e.g. streamed responses)
    try:
        while (d := a.recv(65536)):
            b.sendall(d)
        b.shutdown(socket.SHUT_WR)
    except OSError:
        pass
def serve(port, host):
    s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    s.bind(("127.0.0.1", port)); s.listen(64)
    while True:
        c, _ = s.accept(); u = socket.create_connection((host, port))
        threading.Thread(target=pipe, args=(c, u), daemon=True).start()
        threading.Thread(target=pipe, args=(u, c), daemon=True).start()
for port, host in ((8080, "keycloak"), (4000, "litellm")):
    threading.Thread(target=serve, args=(port, host), daemon=True).start()
threading.Event().wait()
PY
sleep 1
echo "--- 1. this container has no internet:"
if python3 -c "import urllib.request; urllib.request.urlopen(\"https://registry.npmjs.org\", timeout=5)" 2>/dev/null; then
  echo "[FAIL] internet reachable"; exit 1
else
  echo "[PASS] https://registry.npmjs.org unreachable"
fi
echo "--- 2. install from the air-gap bundle:"
cp -r /repo /tmp/repo
/tmp/repo/opencode/$CLIENT/linux/install.sh --airgap
. /home/u/.config/opencode/airgap.env
export PATH=/home/u/.opencode/bin:$PATH
echo "--- 3. opencode $CLIENT end-to-end (offline):"
/tmp/repo/scripts/$E2E
'
