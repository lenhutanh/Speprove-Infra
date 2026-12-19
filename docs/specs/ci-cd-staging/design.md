# CI/CD & VPS Deployment: Design

Implements [requirements.md](./requirements.md) (AC1 to AC7).

## 1. Topology

- **FE (`speprove-fe`):** Deployed independently on Vercel / Cloudflare Pages.
- **Persistent state:** MongoDB Atlas (replica set + backups) and Cloudflare R2 (object storage).
- **VPS (Ubuntu 24.04, 4 vCPU / 8 GB RAM, Singapore):** Runs 4 containers via Docker Compose:
  - `nginx` (`edge_public`, ports `80`/`443`, Cloudflare Origin Cert, WebSocket/Socket.io, rate limit)
  - `be` (`edge_public`, `be_egress`, `analyzer_internal`)
  - `analyzer` (`analyzer_internal` only, `internal: true`, no Internet, no ports)
  - `redis` (`be_egress` only, AOF + `noeviction`, password-protected, no ports)

## 2. Deployment Flow

```mermaid
sequenceDiagram
    participant Dev as Owner
    participant App as speprove-be / speprove-analyzer
    participant GHCR as GitHub Container Registry
    participant Infra as speprove-infra (CD)
    participant VPS as Production VPS

    Dev->>App: Merge PR into main
    App->>App: CI checks (lint, types, tests, audit, gitleaks)
    App->>GHCR: Build & push image :sha and :latest
    App->>Infra: repository_dispatch (deploy-be / deploy-analyzer, image_tag=sha)
    Infra->>VPS: SSH -> git pull -> scripts/deploy.sh <service> <sha>
    VPS->>GHCR: docker compose pull <service>
    VPS->>VPS: docker compose up -d --no-deps <service> -> verify /ready (auto-rollback on failure)
```

## 3. Security Controls

- Source code is never deployed or built on the VPS; only immutable images from GHCR run.
- SSH credentials live exclusively in the private `speprove-infra` repository (`production` GitHub Environment).
- Runtime secrets stay on the VPS in `.env`, `.env.be`, and `.env.analyzer` (`chmod 600`, gitignored).
- UFW allows only `OpenSSH`, `80/tcp`, `443/tcp`, `443/udp`.
- Docker `json-file` log rotation (`max-size: 10m`, `max-file: 5`) prevents disk exhaustion.
