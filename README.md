# frappe-erp-crm-image

Combined Frappe v16 image (Frappe 16.63.1 + ERPNext 16.62.0 + Frappe CRM 16.7.0) for Felix's Dokploy server,
built from the official `frappe_docker` custom recipe (`v4.4.0+f16`) by GitHub Actions and pushed to
`ghcr.io/felixuhmann/frappe-erp-crm`. Deploy by digest (see the Actions run summary for `APP_IMAGE=`).

- `apps.json` – apps baked into the image
- `build.sh` – build/push/version check (run by `.github/workflows/build.yml`)
- `compose.yaml` – Dokploy Docker Compose stack (no secrets; `APP_IMAGE`/`DB_ROOT_PASSWORD` come from Dokploy env)
- `backup.sh` – offsite restic backup of bench backups
- `deploy.md` – full deployment and operations runbook

Serves `erp.felixuhmann.com`; `crm.felixuhmann.com` redirects to `https://erp.felixuhmann.com/crm`.
To upgrade: bump versions in `apps.json` / `build.sh`, push, then follow the upgrade section of `deploy.md`.
