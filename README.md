# speprove-infra

Production and staging deployment infrastructure for Speprove (`Nginx`, `speprove-be`, `speprove-analyzer`, and `Redis`) on a single VPS with Docker Compose and GitHub Actions CD.

Frontend (`speprove-fe`) deploys separately on Vercel/Cloudflare Pages. Persistent data lives in MongoDB Atlas and Cloudflare R2.

## Architecture

```text
Internet -> Cloudflare (DNS/SSL/WAF) -> VPS [ Nginx :443 (Origin Cert 15y) ]
                                                |
                                          (edge_public)
                                                v
                                       [ speprove-be :5000 ] -> MongoDB Atlas / Cloudflare R2 / Groq / Azure
                                           |            |
                                     (be_egress)  (analyzer_internal, internal: true)
                                           v            v
                                     [ redis:6379 ] [ speprove-analyzer:8000 ] (no Internet, no ports)
```

## First-Time VPS / EC2 Setup (Ubuntu 24.04)

Works identically on a standard VPS or an AWS EC2 Ubuntu instance. On AWS EC2, also open inbound ports `22`, `80`, and `443` in the instance Security Group. Cloudflare Proxy (orange cloud) must stay enabled for `API_DOMAIN` when using a Cloudflare Origin Certificate.

1. Bootstrap Docker, UFW, and `/opt/speprove` ownership for your deploy user (defaults to `$SUDO_USER`, e.g. `ubuntu` on EC2):
   ```bash
   sudo bash scripts/setup-vps.sh
   ```
   Log out and back in so the `docker` group membership takes effect.
2. Clone this private repo into `/opt/speprove`.
3. Create secret env files and Cloudflare Origin Certificate on the VPS (never commit):
   ```bash
   cd /opt/speprove
   cp .env.example .env
   cp .env.be.example .env.be
   cp .env.analyzer.example .env.analyzer
   mkdir -p certs
   # Save Cloudflare Origin Certificate (15y) into certs/origin.pem and certs/origin.key
   chmod 600 .env .env.be .env.analyzer
   sudo chown root:root certs/origin.key && sudo chmod 600 certs/origin.key
   ```
   `certs/origin.key` must be owned by `root:root` because the Nginx container runs with `cap_drop: [ALL]` (no `DAC_OVERRIDE`).
4. Generate an EC P-256 keypair for `BE -> Analyzer` auth:
   ```bash
   openssl ecparam -name prime256v1 -genkey -noout | openssl pkcs8 -topk8 -nocrypt -out /tmp/analyzer-private.pem
   openssl ec -in /tmp/analyzer-private.pem -pubout -out /tmp/analyzer-public.pem
   ```
   Put the private key in `.env.be` (`ANALYZER_JWT_PRIVATE_KEY`) and the public key in `.env.analyzer` (`JWT_PUBLIC_KEYS`), then delete `/tmp/analyzer-*.pem`.
5. Authenticate Docker on the VPS to pull private GHCR images:
   ```bash
   echo "<GHCR_READ_PAT>" | docker login ghcr.io -u <GITHUB_USER> --password-stdin
   ```
6. Start the stack:
   ```bash
   bash scripts/deploy.sh all
   ```

## GitHub Secrets Required

In **`speprove-infra`** (Environment: `production`):
- `VPS_HOST`: VPS IP or hostname
- `VPS_USER`: SSH deploy user
- `VPS_SSH_KEY`: Private SSH key for the VPS
- `VPS_PORT`: SSH port (optional, defaults to `22`)

In **`speprove-be`** and **`speprove-analyzer`**:
- `INFRA_DISPATCH_TOKEN`: Fine-grained PAT with `Contents: Read and write` on `speprove-infra` to trigger `repository_dispatch`.

## Manual Deploy & Rollback

Run via GitHub Actions (`Deploy` workflow -> `Run workflow`) or directly on the VPS:

```bash
cd /opt/speprove
bash scripts/deploy.sh be <previous-commit-sha>
bash scripts/deploy.sh analyzer <previous-commit-sha>
```

`scripts/deploy.sh` automatically checks `/ready` after starting a service and rolls back to the previous image tag if readiness fails.
