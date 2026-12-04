#!/usr/bin/env bash
# Run on an authorized, already registry-authenticated x86_64 CI runner with Docker Buildx.
set -euo pipefail
: "${REGISTRY_IMAGE:?e.g. ghcr.io/YOUR-LOWERCASE-OWNER/frappe-erp-crm}"
bundle=$(cd -- "$(dirname -- "$0")" && pwd)
: "${RUNNER_TEMP:?set to an empty writable build workspace}"
builddir=$(mktemp -d "${RUNNER_TEMP%/}/frappe-docker.XXXXXX")
git clone --depth 1 --branch 'v4.4.0+f16' https://github.com/frappe/frappe_docker.git "$builddir"
cd "$builddir"
test "$(git rev-parse HEAD)" = '305872d1881663307f6e811fad3377ea49214e19'
tag="${REGISTRY_IMAGE}:f16.63.1-e16.62.0-c16.7.0"
docker buildx build --platform linux/amd64 --file images/custom/Containerfile \
  --build-arg FRAPPE_BRANCH=v16.63.1 --build-arg CACHE_BUST=f16.63.1-e16.62.0-c16.7.0 \
  --secret "id=apps_json,src=$bundle/apps.json" --tag "$tag" --push --metadata-file build-metadata.json .
digest=$(jq -er '."containerimage.digest"' build-metadata.json)
ref="$REGISTRY_IMAGE@$digest"
docker pull --platform linux/amd64 "$ref"
docker run --rm --platform linux/amd64 --entrypoint ./env/bin/python "$ref" -c 'import frappe,erpnext,crm; v=(frappe.__version__,erpnext.__version__,crm.__version__); print(v); assert v == ("16.63.1","16.62.0","16.7.0"),v'
printf 'APP_IMAGE=%s\n' "$ref"
