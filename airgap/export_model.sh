#!/usr/bin/env bash
# AI Platform - export Ollama model weights for an air-gapped server (run on a machine WITH internet).
# The weights are deliberately kept out of airgap/dependencies/; write them wherever you like and carry
# the archive separately, then: airgap/install_server.sh --model-archive <archive>
#
# Usage: airgap/export_model.sh [model] [output.tar.gz]
#   default model: qwen3.5:9b   default output: ./ollama-models-<model>.tar.gz (current directory)
set -euo pipefail
MODEL="${1:-qwen3.5:9b}"
OUT="${2:-$PWD/ollama-models-${MODEL//[:\/]/-}.tar.gz}"
IMAGE="ollama/ollama:${OLLAMA_TAG:-0.40.19}"
VOL="aip-model-export-$$"
trap 'docker rm -f "$VOL" >/dev/null 2>&1 || true; docker volume rm "$VOL" >/dev/null 2>&1 || true' EXIT

docker volume create "$VOL" >/dev/null
docker run -d --name "$VOL" -v "$VOL":/root/.ollama "$IMAGE" >/dev/null
for _ in $(seq 1 30); do docker exec "$VOL" ollama list >/dev/null 2>&1 && break; sleep 1; done
docker exec "$VOL" ollama pull "$MODEL"
docker rm -f "$VOL" >/dev/null
mkdir -p "$(dirname "$OUT")"
docker run --rm -v "$VOL":/root/.ollama:ro -v "$(dirname "$OUT")":/out --entrypoint sh "$IMAGE" \
  -c "tar -czf /out/$(basename "$OUT") -C /root/.ollama models"
echo "exported $MODEL -> $OUT ($(du -h "$OUT" | cut -f1))"
