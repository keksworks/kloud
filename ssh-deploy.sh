#!/bin/bash
set -euo pipefail
# set as command in .ssh/authorized_keys

if [[ -z "${SSH_ORIGINAL_COMMAND:-}" ]]; then
  echo "Interactive shell is disabled for this key." >&2
  exit 1
fi

ts="$(date +%Y-%m-%d_%H:%M:%S)"
echo $ts: $SSH_ORIGINAL_COMMAND >> ~/.ssh-deploy.log

read -r -a args <<< "$SSH_ORIGINAL_COMMAND"

export PROJECT=${args[0]}
export VERSION=${args[1]}
GHCR_USER=${args[2]:-}
GHCR_TOKEN=${args[3]:-}

echo Deploying: $PROJECT $VERSION

if [ ! -z "$GHCR_USER" ]; then
    REGISTRY=ghcr.io
    echo "$GHCR_TOKEN" | docker login $REGISTRY -u "$GHCR_USER" --password-stdin
    trap 'docker logout "$REGISTRY"' EXIT
fi

compose="docker compose -f compose.yml -f compose.deploy.yml --env-file .env --env-file .env.prod"

cd $PROJECT
$compose pull

mkdir -p logs
readarray -t services < <($compose config --services)
for svc in "${services[@]}"; do
  $compose logs -t "$svc" 2>&1 | gzip > "logs/${svc}-${ts}.log.gz"
done

if ! $compose up -d --wait --no-build --remove-orphans; then
  echo "App failed to start, last logs:"
  $compose logs -n 50
  exit 1
fi

sleep 2
$compose logs -n 100
