# CI/CD & VPS Deployment: Tasks

> Requirements: [requirements.md](./requirements.md). Design: [design.md](./design.md).

## Group 1. `[INFRA]` Repository scaffold & validation (AC2 to AC7)

- [x] 1. `[INFRA]` Create `docker-compose.yaml`, `nginx/default.conf.template`, `.env*.example`, and `.gitignore`.
- [x] 2. `[INFRA]` Add `scripts/setup-vps.sh` and `scripts/deploy.sh` with `/ready` check and automatic rollback.
- [x] 3. `[INFRA]` Add `.github/workflows/ci.yml` (`docker compose config`, `nginx -t`, `bash -n`, `gitleaks`) and `.github/workflows/deploy.yml` (`repository_dispatch` + `workflow_dispatch`).
- [x] 4. `[INFRA]` Write `README.md` runbook and `docs/specs/ci-cd-staging/`.

## Group 2. `[BE]` & `[AN]` Publish GHCR images & trigger CD (AC1)

- [x] 5. `[AN]` On branch `ci/cd-staging`, update `.github/workflows/ci.yml` to push `ghcr.io/<owner>/speprove-analyzer:<sha>` and `:latest` on `push` to `main`, then send `repository_dispatch` (`deploy-analyzer`) to `speprove-infra`.
- [x] 6. `[BE]` On branch `ci/cd-staging`, update `.github/workflows/ci.yml` to push `ghcr.io/<owner>/speprove-be:<sha>` and `:latest` on `push` to `main`, then send `repository_dispatch` (`deploy-be`) to `speprove-infra`.

## Group 3. `[OPS]` VPS provisioning & smoke test

- [ ] 7. `[OPS]` Create private GitHub repository `speprove-infra`, push `main`, and configure GitHub Secrets (`VPS_HOST`, `VPS_USER`, `VPS_SSH_KEY`, `INFRA_DISPATCH_TOKEN`).
- [ ] 8. `[OPS]` Run `scripts/setup-vps.sh` on the VPS, populate `.env`, `.env.be`, `.env.analyzer` (`chmod 600`), log in to GHCR, and run `bash scripts/deploy.sh all`.
- [ ] 9. `[OPS]` Verify HTTPS `https://<API_DOMAIN>/health`, `/ready`, and an end-to-end speaking submission with `AUDIO_GATE_ENABLED=true`.
