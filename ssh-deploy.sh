#!/bin/bash
set -euo pipefail
# usable as command in .ssh/authorized_keys or directly:
#   ./ssh-deploy.sh <project> [version] [ghcr-user] [ghcr-token]
# without a version it redeploys the already pulled images (no pull)

usage="Usage: $0 <project> [version] [ghcr-user] [ghcr-token]"

# When run over ssh the forced command replaces argv, so prefer it; locally use the script arguments
deploy_cmd="${SSH_ORIGINAL_COMMAND:-$*}"

if [[ -z "$deploy_cmd" ]]; then
  echo "$usage" >&2
  exit 1
fi

cd "$(dirname "$0")"

ts="$(date +%Y-%m-%d_%H:%M:%S)"
echo $ts: $deploy_cmd >> .ssh-deploy.log

read -r -a args <<< "$deploy_cmd"

export PROJECT=${args[0]:-}
export VERSION=${args[1]:-}
GHCR_USER=${args[2]:-}
GHCR_TOKEN=${args[3]:-}

if [[ -z "$PROJECT" ]]; then
  echo "$usage" >&2
  exit 1
fi

echo Deploying: $PROJECT $VERSION

if [ ! -z "$GHCR_USER" ]; then
    REGISTRY=ghcr.io
    echo "$GHCR_TOKEN" | docker login $REGISTRY -u "$GHCR_USER" --password-stdin
    trap 'docker logout "$REGISTRY"' EXIT
fi

compose="docker compose -f compose.yml -f compose.deploy.yml --env-file .env --env-file .env.prod"

cd "../$PROJECT"

if [[ -n "$VERSION" ]]; then
  $compose pull
fi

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
