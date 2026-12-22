#!/usr/bin/env bash
set -euo pipefail

SERVICE="${1:-all}"
TAG="${2:-}"

if [[ -n "${TAG}" && ! "${TAG}" =~ ^[a-zA-Z0-9._-]+$ ]]; then
  echo "Invalid image tag: ${TAG}" >&2
  exit 1
fi

if [[ ! -f .env ]]; then
  echo "Missing .env in $(pwd)" >&2
  exit 1
fi

update_env_tag() {
  local key="$1"
  local value="$2"
  if grep -q "^${key}=" .env; then
    sed -i "s|^${key}=.*|${key}=${value}|" .env
  else
    echo "${key}=${value}" >> .env
  fi
}

get_env_tag() {
  local key="$1"
  grep "^${key}=" .env | tail -n 1 | cut -d'=' -f2- || true
}

wait_healthy() {
  local svc="$1"
  local attempts=20
  for ((i = 1; i <= attempts; i++)); do
    local cid status
    cid="$(docker compose ps -q "${svc}" 2>/dev/null || true)"
    if [[ -n "${cid}" ]]; then
      status="$(docker inspect --format='{{.State.Status}}' "${cid}" 2>/dev/null || echo "missing")"
      if [[ "${status}" == "exited" || "${status}" == "dead" || "${status}" == "removing" ]]; then
        echo "[deploy] ${svc} container stopped unexpectedly (status=${status})" >&2
        return 1
      fi
      if [[ "${status}" == "running" ]]; then
        if [[ "${svc}" == "analyzer" ]]; then
          if docker compose exec -T analyzer python -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8000/ready', timeout=2)" >/dev/null 2>&1; then
            echo "[deploy] ${svc} is ready"
            return 0
          fi
        elif [[ "${svc}" == "be" ]]; then
          if docker compose exec -T be node -e "fetch('http://127.0.0.1:5000/ready').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))" >/dev/null 2>&1; then
            echo "[deploy] ${svc} is ready"
            return 0
          fi
        elif [[ "${svc}" == "nginx" ]]; then
          if docker compose exec -T nginx wget -qO- http://127.0.0.1:8080/health >/dev/null 2>&1; then
            echo "[deploy] ${svc} is ready"
            return 0
          fi
        else
          echo "[deploy] ${svc} is ${status}"
          return 0
        fi
      fi
    fi
    sleep 3
  done
  return 1
}

deploy_single() {
  local svc="$1"
  local env_key="$2"
  local new_tag="$3"
  local prev_tag
  prev_tag="$(get_env_tag "${env_key}")"

  if [[ -n "${new_tag}" ]]; then
    update_env_tag "${env_key}" "${new_tag}"
  fi

  echo "[deploy] Pulling ${svc} (${env_key}=${new_tag:-current})..."
  docker compose pull "${svc}"
  docker compose up -d --no-deps --force-recreate "${svc}"

  if ! wait_healthy "${svc}"; then
    echo "[deploy] ${svc} failed readiness check!" >&2
    if [[ -n "${prev_tag}" && "${prev_tag}" != "${new_tag}" ]]; then
      echo "[deploy] Rolling back ${svc} to ${prev_tag}..." >&2
      update_env_tag "${env_key}" "${prev_tag}"
      docker compose pull "${svc}"
      docker compose up -d --no-deps "${svc}"
    fi
    exit 1
  fi
}

sync_models() {
  mkdir -p ./models
  if [[ -f scripts/sync-model.py ]]; then
    set -a
    # shellcheck disable=SC1091
    source .env
    set +a
    if grep -qs '^PRONUNCIATION_MODEL_PATH=.' .env.analyzer && [[ -z "${PRONUNCIATION_MODEL_KEY:-}" || -z "${PRONUNCIATION_MODEL_SHA256:-}" ]]; then
      echo "[deploy] Missing PRONUNCIATION_MODEL_KEY or PRONUNCIATION_MODEL_SHA256 in .env" >&2
      exit 1
    fi
    python3 scripts/sync-model.py
  fi
}

case "${SERVICE}" in
  be)
    deploy_single "be" "BE_IMAGE_TAG" "${TAG}"
    ;;
  analyzer)
    sync_models
    deploy_single "analyzer" "ANALYZER_IMAGE_TAG" "${TAG}"
    ;;
  all)
    sync_models
    docker compose pull
    docker compose up -d --remove-orphans
    wait_healthy "analyzer"
    wait_healthy "be"
    wait_healthy "nginx"
    ;;
  *)
    echo "Usage: $0 <be|analyzer|all> [image_tag]" >&2
    exit 1
    ;;
esac

docker image prune -f >/dev/null || true
echo "[deploy] Completed successfully."
