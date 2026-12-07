#!/usr/bin/env bash
# AI Platform - install / start the server on an AIR-GAPPED machine.
#
# Prerequisites on the server: Docker Engine + Docker Compose v2 (+ NVIDIA Container Toolkit for GPU).
# Copy the whole repository there, including airgap/dependencies/ (created by download_dependencies.py),
# and - separately - the model weights archive made by airgap/export_model.sh.
#
# Usage:
#   airgap/install_server.sh [--model-archive /path/ollama-models-qwen3.5-9b.tar.gz] [--cpu] [--skip-verify]
#
# Steps: verify SHA256SUMS -> docker load all images -> import model weights into the Ollama volume
#        -> docker compose up -d --wait -> wait for skills-seed -> print URLs and credentials.
set -euo pipefail
cd "$(dirname "$0")/.."
DEPS=airgap/dependencies
MODEL_ARCHIVE=""; CPU=0; VERIFY=1
while [[ $# -gt 0 ]]; do
  case "$1" in
    --model-archive) MODEL_ARCHIVE="$2"; shift 2;;
    --cpu) CPU=1; shift;;
    --skip-verify) VERIFY=0; shift;;
    -h|--help) sed -n '2,13p' "$0"; exit 0;;
    *) echo "unknown option $1" >&2; exit 2;;
  esac
done
COMPOSE=(docker compose -f docker-compose.yml)
[[ $CPU == 1 ]] && COMPOSE+=(-f docker-compose.cpu.yml)
step() { printf '\n\033[1;35m==> %s\033[0m\n' "$*"; }
envval() { grep -E "^$1=" .env 2>/dev/null | tail -1 | cut -d= -f2- || true; }

step "1/5 Verifying dependency checksums"
if [[ $VERIFY == 1 ]]; then
  [[ -f $DEPS/SHA256SUMS ]] || { echo "missing $DEPS/SHA256SUMS - run airgap/download_dependencies.py first" >&2; exit 1; }
  (cd $DEPS && sha256sum --quiet -c SHA256SUMS) && echo "all files OK"
else
  echo "skipped (--skip-verify)"
fi

step "2/5 Loading Docker images"
for f in $DEPS/images/*.tar.gz; do
  echo "docker load < $f"
  gunzip -c "$f" | docker load | sed 's/^/    /'
done

step "3/5 Model weights"
MODEL="$(envval OLLAMA_MODEL)"; MODEL="${MODEL:-qwen3.5:9b}"
TAG="$(envval OLLAMA_TAG)"; OLLAMA_IMAGE="ollama/ollama:${TAG:-0.40.19}"
VOLUME="ai-platform_ollama"
docker volume create "$VOLUME" >/dev/null
if [[ -n "$MODEL_ARCHIVE" ]]; then
  echo "importing $MODEL_ARCHIVE into volume $VOLUME"
  docker run --rm -v "$VOLUME":/root/.ollama -v "$(cd "$(dirname "$MODEL_ARCHIVE")" && pwd)":/in:ro \
    --entrypoint sh "$OLLAMA_IMAGE" -c "tar -xzf /in/$(basename "$MODEL_ARCHIVE") -C /root/.ollama"
fi
if docker run --rm -v "$VOLUME":/root/.ollama --entrypoint sh "$OLLAMA_IMAGE" \
     -c "find /root/.ollama/models/manifests -path '*/${MODEL%%:*}/*' 2>/dev/null | grep -q ."; then
  echo "model ${MODEL} present in volume $VOLUME"
else
  echo "WARNING: model ${MODEL} not found in volume $VOLUME."
  echo "         Re-run with --model-archive <file from airgap/export_model.sh>, otherwise chat requests will fail."
fi

step "4/5 Starting the platform"
"${COMPOSE[@]}" up -d --wait --wait-timeout 600 keycloak postgres ollama litellm open-webui
"${COMPOSE[@]}" up -d skills-seed skills-sync ollama-pull

step "5/5 Waiting for the skills seeding"
for _ in $(seq 1 60); do
  state="$(docker inspect -f '{{.State.Status}} {{.State.ExitCode}}' ai-platform-skills-seed-1 2>/dev/null || echo 'missing 1')"
  [[ "$state" == "exited 0" ]] && break
  if [[ "$state" == exited* ]]; then echo "skills-seed failed:"; docker logs ai-platform-skills-seed-1 2>&1 | tail -20; exit 1; fi
  sleep 5
done
docker logs ai-platform-skills-seed-1 2>&1 | tail -2 | sed 's/^/    /'

cat <<'EOF'

AI Platform is running.
  Open WebUI (chat)       http://localhost:3000      log in with Keycloak: admin/admin, user1/user1 ... user5/user5
  LiteLLM admin UI        http://localhost:4000/ui   admin/admin (or "Login with SSO")
  Keycloak admin console  http://localhost:8080      admin/admin (master realm)
Clients: opencode/v2/linux/install.sh --airgap   |   opencode\v2\windows\install.ps1 -Airgap   (opencode 1.x: opencode/v1/...)
Change all default passwords and secrets before real use (see .env.example and docs/INSTALLATION.md).
EOF
