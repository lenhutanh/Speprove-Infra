#!/usr/bin/env python3
import datetime
import hashlib
import hmac
import os
import sys
import urllib.parse
import urllib.request
from pathlib import Path


def _sign(key: bytes, msg: str) -> bytes:
    return hmac.new(key, msg.encode("utf-8"), hashlib.sha256).digest()


def _sigv4_headers(
    endpoint: str,
    bucket: str,
    object_key: str,
    access_key: str,
    secret_key: str,
    region: str = "auto",
) -> tuple[str, dict[str, str]]:
    parsed = urllib.parse.urlparse(endpoint.rstrip("/"))
    host = parsed.netloc
    clean_key = object_key.lstrip("/")
    canonical_uri = "/" + urllib.parse.quote(f"{bucket}/{clean_key}", safe="/-_.~")
    now = datetime.datetime.now(datetime.timezone.utc)
    amz_date = now.strftime("%Y%m%dT%H%M%SZ")
    date_stamp = now.strftime("%Y%m%d")
    payload_hash = hashlib.sha256(b"").hexdigest()

    canonical_headers = (
        f"host:{host}\n"
        f"x-amz-content-sha256:{payload_hash}\n"
        f"x-amz-date:{amz_date}\n"
    )
    signed_headers = "host;x-amz-content-sha256;x-amz-date"
    canonical_request = "\n".join(
        ["GET", canonical_uri, "", canonical_headers, signed_headers, payload_hash]
    )

    credential_scope = f"{date_stamp}/{region}/s3/aws4_request"
    string_to_sign = "\n".join(
        [
            "AWS4-HMAC-SHA256",
            amz_date,
            credential_scope,
            hashlib.sha256(canonical_request.encode("utf-8")).hexdigest(),
        ]
    )

    k_date = _sign(("AWS4" + secret_key).encode("utf-8"), date_stamp)
    k_region = _sign(k_date, region)
    k_service = _sign(k_region, "s3")
    k_signing = _sign(k_service, "aws4_request")
    signature = hmac.new(k_signing, string_to_sign.encode("utf-8"), hashlib.sha256).hexdigest()

    url = f"{parsed.scheme}://{host}{canonical_uri}"
    headers = {
        "x-amz-date": amz_date,
        "x-amz-content-sha256": payload_hash,
        "Authorization": (
            f"AWS4-HMAC-SHA256 Credential={access_key}/{credential_scope}, "
            f"SignedHeaders={signed_headers}, Signature={signature}"
        ),
    }
    return url, headers


def _sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest().lower()


def main() -> int:
    key = os.environ.get("PRONUNCIATION_MODEL_KEY", "").strip()
    expected_sha = os.environ.get("PRONUNCIATION_MODEL_SHA256", "").strip().lower()
    if not key or not expected_sha:
        print("[model-sync] PRONUNCIATION_MODEL_KEY or PRONUNCIATION_MODEL_SHA256 not set; skipping.")
        return 0
    if len(expected_sha) != 64:
        print("[model-sync] Invalid PRONUNCIATION_MODEL_SHA256 length", file=sys.stderr)
        return 1

    endpoint = os.environ.get("MODELS_R2_ENDPOINT", "").strip()
    bucket = os.environ.get("MODELS_R2_BUCKET", "speprove-models").strip()
    access_key = os.environ.get("MODELS_R2_ACCESS_KEY", "").strip()
    secret_key = os.environ.get("MODELS_R2_SECRET_KEY", "").strip()
    models_dir = Path(os.environ.get("MODELS_DIR", "./models"))
    models_dir.mkdir(parents=True, exist_ok=True)

    filename = Path(key).name
    target = models_dir / filename
    lock_file = models_dir / f"{filename}.sha256"

    if target.is_file() and _sha256_file(target) == expected_sha:
        lock_file.write_text(f"{expected_sha}  {filename}\n", encoding="utf-8")
        print(f"[model-sync] {filename} already up to date (SHA-256 verified).")
        return 0

    if not endpoint or not access_key or not secret_key:
        print("[model-sync] Missing MODELS_R2_ENDPOINT / ACCESS_KEY / SECRET_KEY", file=sys.stderr)
        return 1

    url, headers = _sigv4_headers(endpoint, bucket, key, access_key, secret_key)
    tmp_path = models_dir / f".{filename}.tmp"
    print(f"[model-sync] Downloading {bucket}/{key}...")
    req = urllib.request.Request(url, headers=headers, method="GET")
    try:
        with urllib.request.urlopen(req, timeout=300) as resp, tmp_path.open("wb") as out:
            while True:
                chunk = resp.read(1024 * 1024)
                if not chunk:
                    break
                out.write(chunk)
        actual_sha = _sha256_file(tmp_path)
        if actual_sha != expected_sha:
            tmp_path.unlink(missing_ok=True)
            print(
                f"[model-sync] SHA-256 mismatch: expected {expected_sha}, got {actual_sha}",
                file=sys.stderr,
            )
            return 1
        os.chmod(tmp_path, 0o644)
        tmp_path.replace(target)
        lock_file.write_text(f"{expected_sha}  {filename}\n", encoding="utf-8")
        print(f"[model-sync] Synced and verified {filename}.")
        return 0
    except Exception as exc:
        tmp_path.unlink(missing_ok=True)
        print(f"[model-sync] Download failed: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
