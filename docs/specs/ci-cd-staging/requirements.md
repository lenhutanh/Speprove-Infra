# CI/CD & VPS Deployment: Requirements

Ticket `ci/cd-staging`. Scope: `speprove-infra` (new private repo), `speprove-be` (push GHCR + trigger deploy), and `speprove-analyzer` (push GHCR + trigger deploy).

## 1. Goal

Automate building immutable Docker images on every merge to `main` and deploying them safely to a single VPS with strict network isolation, health verification, and fast rollback.

## 2. Acceptance Criteria

| # | WHEN | THEN |
| :--- | :--- | :--- |
| AC1 | A PR merges into `main` in `speprove-be` or `speprove-analyzer` | CI runs all checks, builds the Docker image, pushes it to GHCR tagged with both `github.sha` and `latest`, and dispatches a deploy event to `speprove-infra`. |
| AC2 | `speprove-infra` receives `deploy-be` or `deploy-analyzer` | Only `speprove-infra` holds VPS SSH credentials; it connects over SSH, pulls the exact `github.sha` image, updates only that service, and verifies `/ready`. |
| AC3 | A deployed service fails its `/ready` check | `scripts/deploy.sh` rolls back automatically to the previous image tag and exits non-zero. |
| AC4 | `speprove-analyzer` runs in production | It sits exclusively on `analyzer_internal` (`internal: true`), has no published ports, no outbound Internet, `read_only: true`, `init: true`, `cap_drop: [ALL]`, and bounded `tmpfs`. |
| AC5 | `redis` runs on the VPS for BullMQ | It uses `--appendonly yes`, `--maxmemory-policy noeviction`, password auth, persistent volume, and is never exposed on host ports. |
| AC6 | Traffic arrives at `API_DOMAIN` | Nginx terminates HTTPS with Cloudflare Origin Certificate, proxies to `be:5000` (including WebSocket/Socket.io), enforces a 20 MB body cap and rate limit, and hides `server_tokens`. |
| AC7 | `speprove-infra` CI runs on a PR | `docker compose config`, `nginx -t`, `bash -n`, and `gitleaks` all pass. |
