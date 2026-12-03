#!/usr/bin/env bash
# Re-import keycloak/realm-ai-platform.json from scratch (Keycloak skips import if the realm exists).
set -euo pipefail
cd "$(dirname "$0")/.."
docker compose stop keycloak
docker compose exec -T postgres psql -U postgres -c 'DROP DATABASE IF EXISTS keycloak WITH (FORCE);' -c 'CREATE DATABASE keycloak;'
docker compose up -d --wait keycloak
