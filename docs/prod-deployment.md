# Speprove Production Deployment Guide

End-to-end production deployment guide for **Speprove** (`Nginx`, `speprove-be`, `speprove-analyzer`, `Redis`) on an Ubuntu 24.04 VPS (Azure VM / AWS EC2 / standard VPS) with **Cloudflare**, **MongoDB Atlas**, **Vercel**, and **GitHub Actions CI/CD**.

---

## 1. Architecture Overview

```text
User -> https://speprove.app (Vercel - Next.js FE)
     -> https://api.speprove.app (Cloudflare Proxy/SSL -> VPS Nginx :443)
          ├── speprove-be :5000 -> MongoDB Atlas / Cloudflare R2 / Redis
          └── speprove-analyzer :8000 (internal network, no internet)
```

* **Frontend:** Vercel (`https://speprove.app`, with `www.speprove.app` redirecting to `speprove.app`)
* **Backend & AI Analyzer:** Ubuntu 24.04 LTS (`x64`, 4 vCPU, 8–16 GB RAM)
* **Storage & CDN:** Cloudflare R2 (`https://cdn.speprove.app` for public assets; private buckets for audio and ONNX models)
* **Database:** MongoDB Atlas

---

## 2. Domain, Cloudflare & R2 Setup

### 2.1. Delegate Domain to Cloudflare
1. Add the root domain (`speprove.app`) to Cloudflare (Free plan).
2. On your domain registrar (e.g., Name.com / Namecheap), replace the default nameservers with the two nameservers provided by Cloudflare and wait for the zone status to become **Active**.

### 2.2. Create Cloudflare Origin Certificate
1. Go to **Cloudflare → `speprove.app` → SSL/TLS → Overview** and set encryption mode to **`Full (strict)`**.
2. Go to **SSL/TLS → Origin Server → Create Certificate** (15-year validity, covering `*.speprove.app` and `speprove.app`).
3. Save the **Origin Certificate** (`origin.pem`) and **Private Key** (`origin.key`).

### 2.3. Configure Cloudflare R2
1. Create buckets: `speprove-quarantine`, `speprove-private`, `speprove-public`, `speprove-models`.
2. Attach a custom domain to `speprove-public`: **R2 → `speprove-public` → Settings → Custom Domains → Connect Domain** → enter `cdn.speprove.app`.
3. Upload `wav2vec2-xlsr53-espeak-int8-v1.onnx` to `speprove-models/pronunciation/`.
4. Create **R2 API Tokens** under **R2 → Manage R2 API Tokens**:
   * Backend token: **Object Read & Write** permissions.
   * Model-sync token (or shared): **Object Read only** on `speprove-models`.

---

## 3. Provision VPS & Firewall Ports

### 3.1. Check Allowed Regions (if using Azure for Students)
```bash
az policy assignment list --query "[].parameters.listOfAllowedLocations.value" -o json
```

### 3.2. Create the VM
* **OS Image:** Ubuntu Server 24.04 LTS (`x64` Gen2)
* **Size:** 4 vCPU, 8–16 GB RAM (`x64`, e.g., `Standard_D4as_v4` or `D4ls_v5`)
* **Authentication:** SSH public key (`RSA`), user `ubuntu` (save the `.pem` private key)
* **Disk:** 64 GiB Standard SSD (delete with VM enabled)
* **Network:** Static Public IP (delete with VM enabled), disable auto-shutdown

### 3.3. Open Inbound Ports (Cloud Firewall / Security Group)
Ensure inbound rules allow `Source: Any` for:
* **`22/TCP`** (SSH & GitHub Actions CD)
* **`80/TCP`** (HTTP redirect)
* **`443/TCP`** (HTTPS)
* **`443/UDP`** (HTTP/3)

---

## 4. Configure Cloudflare DNS Records

In **Cloudflare → `speprove.app` → DNS → Records**, configure:

| Type | Name | Target / Value | Proxy Status |
| :--- | :--- | :--- | :--- |
| `A` | `api` | `<VPS_PUBLIC_IP>` | **Proxied (Orange cloud)** |
| `CNAME` | `@` | `<target.vercel-dns...>` | **DNS only (Grey cloud)** |
| `CNAME` | `www` | `<target.vercel-dns...>` | **DNS only (Grey cloud)** |
| `R2` | `cdn` | `speprove-public` *(auto-created in Step 2.3)* | **Proxied (Orange cloud)** |

---

## 5. Bootstrap & Harden the VPS

### 5.1. Store SSH Key Safely & Connect
On your local machine:
```bash
mkdir -p ~/.ssh
mv ~/Downloads/speprove-prod-key.pem ~/.ssh/
chmod 400 ~/.ssh/speprove-prod-key.pem
ssh -i ~/.ssh/speprove-prod-key.pem ubuntu@<VPS_PUBLIC_IP>
```

### 5.2. OS Updates, Swap & Fail2ban
Inside the VPS (`ubuntu@speprove-prod`):
```bash
sudo apt-get update && sudo apt-get upgrade -y
sudo apt-get install -y fail2ban unattended-upgrades htop

# Add 4GB swap as an OOM safety buffer
sudo fallocate -l 4G /swapfile
sudo chmod 600 /swapfile
sudo mkswap /swapfile
sudo swapon /swapfile
echo '/swapfile none swap sw 0 0' | sudo tee -a /etc/fstab

sudo systemctl enable --now fail2ban
```

### 5.3. Clone `Speprove-Infra` & Install Docker + UFW
```bash
sudo mkdir -p /opt/speprove
sudo chown ubuntu:ubuntu /opt/speprove
git clone https://github.com/lenhutanh/Speprove-Infra.git /opt/speprove
cd /opt/speprove
sudo bash scripts/setup-vps.sh ubuntu
exit
```
*(If `Speprove-Infra` is private, clone with a PAT URL `https://<PAT>@github.com/...`).*

Reconnect via SSH so the `docker` group takes effect:
```bash
ssh -i ~/.ssh/speprove-prod-key.pem ubuntu@<VPS_PUBLIC_IP>
```

### 5.4. Disable SSH Password & Root Login
```bash
cd /etc/ssh/sshd_config.d
echo "PasswordAuthentication no" | sudo tee 00-hard.conf
echo "PermitRootLogin no" | sudo tee -a 00-hard.conf
sudo systemctl restart ssh
cd /opt/speprove
```

---

## 6. Configure Secrets, Certs & Deploy Stack

### 6.1. Generate Internal Keys & Secrets
```bash
cd /opt/speprove
cp .env.example .env
cp .env.be.example .env.be
cp .env.analyzer.example .env.analyzer

# Generate EC P-256 keypair (formatted as single-line \n strings)
openssl ecparam -name prime256v1 -genkey -noout -out /tmp/k.pem
openssl pkcs8 -topk8 -nocrypt -in /tmp/k.pem -out /tmp/priv.pem
openssl ec -in /tmp/priv.pem -pubout -out /tmp/pub.pem
awk '{printf "%s\\n", $0}' /tmp/priv.pem; echo
awk '{printf "%s\\n", $0}' /tmp/pub.pem; echo

# Generate Redis password & JWT secrets
openssl rand -hex 24
openssl rand -hex 32
openssl rand -hex 32
```

### 6.2. Populate Environment Files
* **`nano .env`**:
  * `API_DOMAIN=api.speprove.app`
  * `GHCR_OWNER=lenhutanh`
  * `REDIS_PASSWORD=<24-byte hex string>`
  * `MODELS_R2_ENDPOINT`, `MODELS_R2_BUCKET=speprove-models`, `MODELS_R2_ACCESS_KEY`, `MODELS_R2_SECRET_KEY`, `PRONUNCIATION_MODEL_KEY`, `PRONUNCIATION_MODEL_SHA256`
* **`nano .env.be`**:
  * `APP_URL=https://speprove.app` *(Frontend URL used by BE for OAuth redirects)*
  * `CORS_ORIGINS=https://speprove.app`
  * `MONGODB_URI`, `DATABASE_NAME=speprove`
  * `PRONUNCIATION_PROVIDER=gop` *(or `azure`)*
  * `ACCESS_TOKEN_SECRET_SIGNATURE`, `REFRESH_TOKEN_SECRET_SIGNATURE` *(two 32-byte hex strings)*
  * `GROQ_API_KEY`, `AZURE_SPEECH_KEY`, `BREVO_API_KEY`, `PAYOS_*`, `GOOGLE_CLIENT_ID`, `GOOGLE_CLIENT_SECRET`
  * `GOOGLE_REDIRECT_URI=https://speprove.app/api/v1/auth/google/callback` *(goes through the web app's `/api` proxy, so the login cookies land on `speprove.app`)*
  * `ACCESS_TOKEN_COOKIE_LIFE=7d` *(same as `REFRESH_TOKEN_LIFE`; the web app sends visitors without this cookie to the login page)*
  * `STORAGE_ENDPOINT`, `STORAGE_ACCESS_KEY`, `STORAGE_SECRET_KEY`, `STORAGE_PUBLIC_BASE_URL=https://cdn.speprove.app`
  * `ANALYZER_JWT_PRIVATE_KEY="..."` *(paste single-line `\n` `priv.pem`)*
  * *(Do not duplicate `REDIS_PASSWORD` in `.env.be`; `docker-compose.yaml` injects it from `.env`)*
* **`nano .env.analyzer`**:
  * `JWT_PUBLIC_KEYS={"key-1":"..."}` *(paste single-line `\n` `pub.pem`)*
  * Uncomment `PRONUNCIATION_MODEL_PATH` and `PRONUNCIATION_MODEL_SHA256_PATH` if using the R2 ONNX model.

Remove temporary key files and lock file permissions:
```bash
rm -f /tmp/k.pem /tmp/priv.pem /tmp/pub.pem
chmod 600 .env .env.be .env.analyzer
```

### 6.3. Install Cloudflare Origin Certificate
```bash
mkdir -p certs
nano certs/origin.pem
nano certs/origin.key
sudo chown root:root certs/origin.key
sudo chmod 600 certs/origin.key
```

### 6.4. Log in to GHCR & Deploy
Create a GitHub Classic PAT with `read:packages` scope, then run:
```bash
echo "<GHCR_READ_PAT>" | docker login ghcr.io -u lenhutanh --password-stdin
bash scripts/deploy.sh all
```

Verify all services are healthy and reachable over HTTPS:
```bash
docker compose ps
curl -I https://api.speprove.app/health
```

---

## 7. Initialize MongoDB Atlas & Seed Data

1. In **MongoDB Atlas → Security → Network Access**: add `<VPS_PUBLIC_IP>/32`.
2. In **Security → Database Access**: create a database user (avoid special URL characters such as `@`, `/`, `#`, `%` in the password).
3. Run index synchronization and initial data seeding from the `be` container:
```bash
cd /opt/speprove
docker compose exec be node dist/scripts/sync-indexes.js
docker compose exec be node dist/scripts/seed.js
```

---

## 8. Configure Frontend (Vercel), Google OAuth & CI/CD

### 8.1. Vercel (`speprove-fe`)
* **Domains:** Connect `speprove.app` to `Production` and set `www.speprove.app` to redirect to `speprove.app`.
* **Environment Variables:**
  ```env
  NEXT_PUBLIC_URL=https://speprove.app
  NEXT_PUBLIC_API_ENDPOINT_URL=https://speprove.app
  NEXT_PUBLIC_BACKEND_API_URL=https://api.speprove.app
  ```
* `NEXT_PUBLIC_API_ENDPOINT_URL` is the web app's own address: its `/api` proxy forwards calls to `NEXT_PUBLIC_BACKEND_API_URL`, so the login cookies are readable by the pages. The backend then sees Vercel's IP, so per-IP limits are shared between visitors.
* Trigger a **Redeploy**.

### 8.2. Google Cloud Console (OAuth 2.0 Client ID)
* **Authorized JavaScript origins:** `https://speprove.app`, `https://api.speprove.app`
* **Authorized redirect URIs:** `https://speprove.app/api/v1/auth/google/callback`
* Ensure the OAuth consent screen is set to **Published** (Production).

### 8.3. GitHub Actions CI/CD
* **Repo `Speprove-Infra` → Settings → Environments → `production` (Environment secrets):**
  * `VPS_HOST`: `<VPS_PUBLIC_IP>`
  * `VPS_USER`: `ubuntu`
  * `VPS_SSH_KEY`: Contents of `speprove-prod-key.pem`
  * `VPS_PORT`: `22`
* **Repo `Speprove-BE` & `Speprove-Analyzer` → Settings → Secrets and variables → Actions (Repository secrets):**
  * `INFRA_DISPATCH_TOKEN`: Fine-grained PAT with `Contents: Read and write` permission on `Speprove-Infra`.

---

## 9. Cleanup / Teardown (Optional)

When decommissioning a temporary environment:
1. Delete the cloud resource group / VM instance (e.g., `rg-speprove-prod` on Azure).
2. Pause or terminate any paid MongoDB Atlas cluster if no longer needed.
