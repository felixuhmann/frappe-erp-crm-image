# Dokploy handoff: ERPNext + Frappe CRM for Felix

**Decision (4 Dec 2026, 15:05 UTC): one Frappe bench, one site/database, both apps; `erp.felixuhmann.com` is canonical, CRM is `https://erp.felixuhmann.com/crm`.** Make `crm.felixuhmann.com` a browser shortcut to that URL. Use Dokploy **Docker Compose**, not **Stack**, on the existing single-node Swarm host. Build an amd64 image in CI and pull by digest. No need for another Traefik or a second Frappe installation.[18][24][25]

**Copy-ready files in this directory:** `apps.json`, `build.sh`, `compose.yaml`, `backup.sh`. Keep them together. The custom app image is **not published by this research task**. Registry ownership, credentials, DNS/certificate issuance, offsite bucket and live disk/RAM headroom are operator prerequisites.

## Versions verified from upstream (not guessed from `latest`)

| Component | Select | Published UTC / check |
|---|---|---|
| Frappe Framework | **v16.63.1** | 4 Dec, 10:32. Today's later patch, not v16.63.0.[1] |
| ERPNext | **v16.62.0** | 2 Dec. Current stable v16 line; explicitly requires Frappe `>=16.60.0,<17.0.0`.[2][19] |
| Frappe CRM | **v16.7.0** | 4 Dec, 10:12. Actual release manifest requires Frappe `>=16.0.0,<17.0.0`; do not follow older CRM `main`/v1 instructions.[3][16] |
| `frappe_docker` recipe | **`v4.4.0+f16`**, commit `305872d1881663307f6e811fad3377ea49214e19` | 3 Dec. Recipe release for framework v16; **not** a tag for `frappe/erpnext`.[4] |
| DB / queue | **MariaDB 11.8; Redis 8.6-alpine** | Official overrides. Supplied Compose pins registry index digests resolved on 4 Dec; both included linux/amd64. Keep upstream UTF-8 flags and `--innodb-snapshot-isolation=OFF`.[6][7][29] |

**Dokploy templates:** the official repo contains **both** `erpnext` (v15) and `erpnext-v16`. The v16 preset selects `frappe/erpnext:version-16`, `--install-app erpnext` **only**, plus create-site/configurator/migration toggles. The upstream recipe’s example environment also lists ERPNext v16.62.0.[12] Its migration (Dokploy template) can exit 0 when ping fails; its site initializer treats an existing directory as success. Useful starting point for ERPNext, **not verified working unchanged on Felix’s Dokploy version and not a ready ERPNext+CRM install**. Use the supplied file, not both configurations.[13][14][15]

## 1. Build once, off the VPS

The supplied app manifest is `[{"url":"https://github.com/frappe/erpnext","branch":"v16.62.0"},{"url":"https://github.com/frappe/crm","branch":"v16.7.0"}]`. Frappe itself is selected by `FRAPPE_BRANCH=v16.63.1`. The official stock image only includes Frappe and ERPNext. All app services, including nginx and workers, need **the same custom image** with both apps and frontend assets; never `bench get-app` into a running backend.[5][20]

On an amd64 CI runner with Git, `jq`, Docker Buildx and an authorized GHCR/Docker Hub login:

```bash
# Run from the delivered directory. Replace the owner with a registry namespace you control.
export REGISTRY_IMAGE=ghcr.io/YOUR-LOWERCASE-OWNER/frappe-erp-crm
export RUNNER_TEMP="${RUNNER_TEMP:-$PWD/build-work}"; mkdir -p "$RUNNER_TEMP"
bash build.sh
```

Use the printed `APP_IMAGE=…@sha256:…` **only after** the script passes its Python assertion on all three versions. It uses BuildKit `--secret id=apps_json`, the official **custom** Containerfile, and a recipe commit check. The **layered** recipe uses `FRAPPE_BRANCH` for both the Git ref and `FROM frappe/build:` / `frappe/base:` tags; blindly passing `v16.63.1` there assumes matching base tags. The custom recipe avoids this coupling. The resulting digest, not a mutable CI tag, is the deployment identity.[8][20][28] No combined public image was verified; do not substitute a random community image. Give Dokploy read-only registry access if private.

## 2. Capacity and routing preflight

The host figures are supplied, not a live check. At 75 GB and 51% used the rough free space is **36.75 GB**, before image pulls, growth or backups. Eight vCPUs and 15.6 GB **total** RAM are plausible for a small pilot, not proof it fits beside existing apps. **Planning estimate, not a vendor minimum:** budget 2–4 vCPUs under load, 4–6 GiB working RAM plus headroom; start only if `MemAvailable` is at least ~7 GiB at a representative busy time and no pressure/OOMs. Keep 15–20 GB free *after* projected image pulls (including the previous image), first site, local dump, attachments and growth. On a shared no-swap host, if the gate is tight, expand/attach storage or move the DB/bench before deployment. For comparison Frappe's conservative **dedicated database** guidance starts at 2 vCPUs, 8 GB RAM and 50 GB disk; this is not a measured small-site minimum.[26]

```bash
free -h; df -h /var/lib/docker; df -i /var/lib/docker; docker system df
# Inspect actual Docker root and storage if /var/lib/docker is not the mount in use.
docker info --format '{{.DockerRootDir}}'; docker stats --no-stream
docker network inspect dokploy-network --format '{{.Driver}} attachable={{.Attachable}}'
```

- Create a **Docker Compose** service from supplied `compose.yaml`. Use the Dokploy project name unchanged for future commands. No `ports:` mappings: **only frontend:8080** is routed. DB, caches, queue, app server and Socket.IO have no host ports. Compose `depends_on: service_healthy/service_completed_successfully` is intentional. Do not feed this directly to `docker stack deploy`: Stack has a different feature set and does not provide equivalent job ordering. Local volumes are node-local; no HA/failover is implied.[5][25]
- Verify the existing external Traefik network name and that standalone containers can attach (overlay needs `Attachable=true`). Only frontend joins this network; all Frappe services share a project-specific `bench` network. If the external network isn't attachable, use a Dokploy-supported dedicated isolated network to which Traefik is attached, update `TRAEFIK_NETWORK`, and verify Preview; do not recreate the shared network. Reject a preview that exposes DB/Redis on a shared edge network or disconnects frontend from `bench`.
- Dokploy **Domains**: host `erp.felixuhmann.com`, service `frontend`, container port **8080**, path `/`, upstream **HTTP**, HTTPS/Let's Encrypt on. Dokploy adds Traefik labels; use **Preview Compose** to confirm the Host router, actual network and target port. Do not add a competing manual router. Deploy the domain after initialization or restrict access to the operator until the setup wizard is complete.[31]
- Cloudflare: ERP A record → VPS IP (AAAA only if IPv6 really works). DNS-only during origin certificate issuance is the simplest path if using HTTP challenge; allow inbound 80/443. If enabling Cloudflare proxy afterward, use **Full (strict)**, not Flexible, and bypass caching for the dynamic ERP host. For CRM, use a **proxied** CNAME `crm` → `erp.felixuhmann.com`; Cloudflare → **Single Redirect**, custom expression `(http.host eq "crm.felixuhmann.com")`, static target `https://erp.felixuhmann.com/crm`, status **302** initially, preserve query **off**. This redirects every path to the landing page intentionally; link to the canonical host for deep links. Do not use the alias as an API endpoint. With this choice no CRM certificate, route or second site is needed **at origin**; Cloudflare edge must cover the alias.[30]
- `FRAPPE_SITE_NAME_HEADER=erp.felixuhmann.com` in the supplied front end must match the site directory, *not* `frontend` or `crm.felixuhmann.com`. Nginx already sends `/socket.io` to `websocket:9000` including the upgrade, Host, Origin and Frappe site header, and the rest to `backend:8000`. Don't strip paths or route all traffic to 8000/9000. The v16 recipe defaults to ignoring upstream forwarded protocol; the file enables it behind Traefik so Frappe sees HTTPS. Backend trusts proxy headers only on its non-published trusted application network. Do not use this topology on a network with untrusted sibling services. For client-IP attribution set `UPSTREAM_REAL_IP_ADDRESS` only to a verified trusted proxy address/range, and configure Cloudflare address trust at Traefik if proxied. Do not trust all source IPs for client identity.[5][9][22]

## 3. Bootstrap exactly once

Dokploy **Environment** (not a checked-in `.env`):

```dotenv
APP_IMAGE=<exact CI result: registry/repo@sha256:...>
DB_ROOT_PASSWORD=<unique long random password from password manager>
TRAEFIK_NETWORK=dokploy-network
GUNICORN_WORKERS=2
GUNICORN_THREADS=4
```

Keep `COMPOSE_PROFILES` **unset** in Dokploy. Do not set `ADMIN_PASSWORD` in global environment: bootstrap prompts interactively. The only required runtime secret above goes to MariaDB, not every app container. Limit operator access to Dokploy/Docker; Compose interpolation is not a secret vault.[25]

**Services:** `db`, `redis-cache` (disposable), `redis-queue` (persistent), one `configurator` (exit 0 after writing shared settings), `backend`, `frontend`, `websocket`, `queue-short` (`short,default`), `queue-long` (`long,default,short`), `scheduler`; `create-site` is opt-in. The recipe initializes `apps.txt`, DB/Redis addresses and Chromium path; keep image entrypoints for runtime assets. Keep one scheduler. Named volumes: `felix_frappe16_sites`, `felix_frappe16_db_data`, `felix_frappe16_redis_queue_data`, `felix_frappe16_logs`. Never reuse them in staging, mount a volume over `apps/`, or run `down -v` on production.[5][6][7] 

The custom image entrypoint links baked assets into `sites/assets`; check assets after upgrades.[21]

Deploy once. Use **the exact rendered Dokploy Compose file, its `.env`, working directory and project name** for commands, not a fresh project created by `docker compose` on another path. A wrong project name could put another DB container on the same explicitly named volume. Example shell helper:

```bash
cd "$DOKPLOY_DEPLOY_DIR"   # operator sets this from the actual deployment
: "${PROJECT:?copy the actual com.docker.compose.project label}" "${COMPOSE_FILE:?actual deployed compose filepath}"
dc() { docker compose --env-file .env -p "$PROJECT" -f "$COMPOSE_FILE" "$@"; }
dc ps -a                          # db/Redis healthy, configurator Exited (0)
dc logs --tail=40 configurator
dc exec -T backend bench version  # image contains all three; NOT proof of site install
# In an interactive operator terminal (TTY), once. Prompts for DB root and new Administrator password.
dc --profile bootstrap run --rm --no-deps create-site
S=erp.felixuhmann.com
dc exec -T backend bench --site "$S" list-apps
dc exec -T backend bench doctor
```

The job runs `bench new-site … --install-app erpnext --install-app crm` (supported repeatable option), sets `host_name`, enables the scheduler and lists apps. It refuses to overwrite an existing directory. If partially initialized, inspect DB/site state and which apps are installed; repair intentionally. On a healthy existing ERPNext site backed up first, `bench --site erp.felixuhmann.com install-app crm` installs only the missing app. Never retry with `--force` as an automatic fix.[10][23]

**Business configuration:** log in and complete ERPNext company setup. In ERPNext **CRM Settings**, enable **Frappe CRM Data Synchronization**, leave **Allowed Users empty** for same-site. In Frappe CRM `/crm` → Settings → Integrations → ERPNext → Enable, select Company, Update. Verify **Sync Products** and run **Sync Now**. Decide explicitly whether CRM should write products back to ERPNext; leave auto-create customer off unless requested. Same-site code enqueues product reconciliation and enforces ERPNext permissions. Separate sites use URL/API key/secret and an allowed user; customer/quotation flows exist, but **no product sync, sync log tab or quotation product prefill** according to Frappe. A CRM quotation button opens a form; it is not saved until someone saves it.[17][24]

**Acceptance before opening to staff:** verify `list-apps` includes frappe 16.63.1, erpnext 16.62.0, crm 16.7.0. Check canonical `/api/method/ping`, `/crm` after login, CRM JS/CSS 200, SSL/no mixed content, `curl -sSI https://crm.felixuhmann.com/` gives intended Location, and browser devtools shows a successful Socket.IO connection/upgrade. Test under a non-admin sales role: sync a disposable item → find CRM product → add to deal → open and **save** quotation → retrieve it from the deal. Confirm background job completed; a green container is insufficient. Verify persisted data after ordinary redeploy with identical volume names. Monitor backup age, OOMs, filesystem space, growing file logs and failed jobs.

## 4. Back up, restore, update

**Before first real data:** initialize an encrypted restic repository in off-host S3-compatible storage, with dedicated credentials, separate recovery password in a password manager and preferably versioned/immutable retention protected from the VPS account. Schedule `bash backup.sh` every six hours in a protected host job with exported `COMPOSE_PROJECT_NAME`, `RESTIC_REPOSITORY`, `RESTIC_PASSWORD`, `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`. The script takes `bench --site … backup --with-files` then sends the logical backups, site config and common config off-host; it fails on either error. Arrange alerting on failure **and no successful snapshot within 7 hours**. Keep the image digest, Compose and registry recovery access separately. Site config contains sensitive DB credentials and encryption material: do not publish it.[11][27]

- Suggested retention: 7 daily, 4 weekly, 6 monthly offsite; maintain via separate restic retention job and account. Limit local dumps to a few successful copies *after* confirming offsite backup. Monitor `/private/backups` and logs. A daily Dokploy snapshot of named volumes is an additional layer, not a substitute for MariaDB-consistent backups; never rely on live tar of `/var/lib/mysql`. Use cold or MariaDB-aware physical backups if faster DB recovery is needed.[11][25]
- Monthly restore drill on an isolated bench **with different volume names** and the recorded image. Restore the restic snapshot, create a fresh target site, keep its new DB connection credentials, securely restore the original site encryption key/backup encryption key where needed. Then `bench --site <test-site> restore <database.sql.gz> --with-public-files <public.tar> --with-private-files <private.tar>` using actual restored paths; run `bench --site <test-site> migrate`. Disable external email/webhooks in the test environment. Verify login, one record, its private attachment and a CRM-linked quotation. Measure recovery time. Don't bulk overwrite new connection details with an old site config.[23][27]
- Upgrade in a maintenance window: verified fresh logical backup + files/config first; test new digest and migration on restored staging copy; pause traffic and drain workers/jobs, switch all Frappe services to the new digest, run one explicit `bench --site erp.felixuhmann.com migrate`, resume and repeat acceptance. After schema change, rollback means restoring matching **database, files, config and old image**, not simply retagging. Don’t upgrade MariaDB major versions as a side effect of an app deploy.[10]

**Verification boundary:** official releases, tagged compatibility constraints, actual versioned Compose recipes and both Dokploy templates were inspected. The app manifest and production Compose were parsed; Docker Compose resolved all 11 services with the bootstrap profile; backup/build scripts passed Bash syntax checks. No target deployment, amd64 image push, browser integration, restore drill or VPS-specific capacity test was performed. High confidence in the versions and single-site architecture; readiness is conditional on the operator checks above.

## Sources

[1] https://github.com/frappe/frappe/releases/tag/v16.63.1 — frappe/frappe v16.63.1
[2] https://github.com/frappe/erpnext/releases/tag/v16.62.0 — frappe/erpnext v16.62.0
[3] https://github.com/frappe/crm/releases/tag/v16.7.0 — frappe/crm v16.7.0
[4] https://github.com/frappe/frappe_docker/releases/tag/v4.4.0%2Bf16 — Frappe Docker v4.4.0+f16
[5] https://github.com/frappe/frappe_docker/blob/305872d1881663307f6e811fad3377ea49214e19/compose.yaml — frappe/frappe_docker compose.yaml
[6] https://github.com/frappe/frappe_docker/blob/305872d1881663307f6e811fad3377ea49214e19/overrides/compose.mariadb.yaml — frappe/frappe_docker overrides/compose.mariadb.yaml
[7] https://github.com/frappe/frappe_docker/blob/305872d1881663307f6e811fad3377ea49214e19/overrides/compose.redis.yaml — frappe/frappe_docker overrides/compose.redis.yaml
[8] https://github.com/frappe/frappe_docker/blob/305872d1881663307f6e811fad3377ea49214e19/images/layered/Containerfile — frappe/frappe_docker images/layered/Containerfile
[9] https://github.com/frappe/frappe_docker/blob/305872d1881663307f6e811fad3377ea49214e19/resources/core/nginx/nginx-template.conf — frappe/frappe_docker resources/core/nginx/nginx-template.conf
[10] https://github.com/frappe/frappe_docker/blob/305872d1881663307f6e811fad3377ea49214e19/docs/04-operations/01-site-operations.md — frappe/frappe_docker docs/04-operations/01-site-operations.md
[11] https://github.com/frappe/frappe_docker/blob/305872d1881663307f6e811fad3377ea49214e19/docs/11-how-to/04-create-backups.md — frappe/frappe_docker docs/11-how-to/04-create-backups.md
[12] https://github.com/frappe/frappe_docker/blob/305872d1881663307f6e811fad3377ea49214e19/example.env — frappe/frappe_docker example.env
[13] https://github.com/Dokploy/templates/blob/508eccf9ee1cca2067242bbd2133d8c92c13d152/blueprints/erpnext-v16/template.toml — Dokploy/templates blueprints/erpnext-v16/template.toml
[14] https://github.com/Dokploy/templates/blob/508eccf9ee1cca2067242bbd2133d8c92c13d152/blueprints/erpnext-v16/docker-compose.yml — Dokploy/templates blueprints/erpnext-v16/docker-compose.yml
[15] https://github.com/Dokploy/templates/blob/508eccf9ee1cca2067242bbd2133d8c92c13d152/blueprints/erpnext/template.toml — Dokploy/templates blueprints/erpnext/template.toml
[16] https://github.com/frappe/crm/blob/8daa5cab2363f87a3de3be240b367eb75b3c61b0/pyproject.toml — frappe/crm pyproject.toml
[17] https://github.com/frappe/crm/blob/8daa5cab2363f87a3de3be240b367eb75b3c61b0/crm/fcrm/doctype/erpnext_crm_settings/erpnext_crm_settings.py — frappe/crm crm/fcrm/doctype/erpnext_crm_settings/erpnext_crm_settings.py
[18] https://github.com/frappe/crm/blob/8daa5cab2363f87a3de3be240b367eb75b3c61b0/README.md — frappe/crm README.md
[19] https://github.com/frappe/erpnext/blob/76df2a3f07707d8741862b28f2dfa18078763580/pyproject.toml — frappe/erpnext pyproject.toml
[20] https://github.com/frappe/frappe_docker/blob/305872d1881663307f6e811fad3377ea49214e19/images/custom/Containerfile — frappe/frappe_docker images/custom/Containerfile
[21] https://github.com/frappe/frappe_docker/blob/305872d1881663307f6e811fad3377ea49214e19/resources/core/main-entrypoint.sh — frappe/frappe_docker resources/core/main-entrypoint.sh
[22] https://github.com/frappe/frappe_docker/blob/305872d1881663307f6e811fad3377ea49214e19/resources/core/nginx/nginx-entrypoint.sh — frappe/frappe_docker resources/core/nginx/nginx-entrypoint.sh
[23] https://github.com/frappe/frappe/blob/042b58972f7c9292cbf629e4fbac336d29391195/frappe/commands/site.py — frappe/frappe frappe/commands/site.py
[24] https://docs.frappe.io/crm/erpnext — Frappe CRM ERPNext Integration
[25] https://docs.dokploy.com/docs/core/docker-compose — Docker Compose | Dokploy
[26] https://docs.frappe.io/framework/user/en/database-optimization-hardware-and-configuration — Database Optimization - Hardware and Configuration
[27] https://docs.frappe.io/framework/user/en/guides/basics/how-to-enable-backup-encryption — How to Enable Backup Encryption
[28] https://github.com/frappe/frappe_docker/blob/305872d1881663307f6e811fad3377ea49214e19/docs/02-setup/02-build-setup.md — frappe/frappe_docker docs/02-setup/02-build-setup.md
[29] https://github.com/frappe/frappe_docker/blob/305872d1881663307f6e811fad3377ea49214e19/docs/12-reference/07-mariadb-defaults.md — frappe/frappe_docker docs/12-reference/07-mariadb-defaults.md
[30] https://developers.cloudflare.com/rules/url-forwarding/single-redirects/create-dashboard — Create a redirect rule in the dashboard
[31] https://docs.dokploy.com/docs/core/docker-compose/domains — Domains | Dokploy
