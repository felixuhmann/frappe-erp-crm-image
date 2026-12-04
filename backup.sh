#!/usr/bin/env bash
set -euo pipefail
: "${COMPOSE_PROJECT_NAME:?exact Dokploy Compose project name}" "${RESTIC_REPOSITORY:?}" "${RESTIC_PASSWORD:?}" "${AWS_ACCESS_KEY_ID:?}" "${AWS_SECRET_ACCESS_KEY:?}"
site=erp.felixuhmann.com
mapfile -t ids < <(docker ps -q --filter "label=com.docker.compose.project=$COMPOSE_PROJECT_NAME" --filter label=com.docker.compose.service=backend)
[[ ${#ids[@]} == 1 ]] || { echo 'Expected exactly one running backend' >&2; exit 1; }
id=${ids[0]}
docker exec "$id" bench --site "$site" backup --with-files
# Docker forwards these exported variables for this invocation only. No secret literals in argv.
export RESTIC_REPOSITORY RESTIC_PASSWORD AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY
docker exec -e RESTIC_REPOSITORY -e RESTIC_PASSWORD -e AWS_ACCESS_KEY_ID -e AWS_SECRET_ACCESS_KEY "$id" restic backup --host felix-frappe16 --tag bench -- sites/common_site_config.json "sites/$site/site_config.json" "sites/$site/private/backups"
