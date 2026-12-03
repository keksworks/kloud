#!/bin/bash
set -euo pipefail
# usable as command in .ssh/authorized_keys or directly:
#   ./deploy-app.sh <project> [version] [ghcr-user] [ghcr-token]
# without a version it redeploys the already pulled images (no pull)
#
# Services that are exposed through Caddy (containers with a caddy label) are rolled blue-green: a second
# container of the same service is started with the new version and only after it stays up the previous one is
# stopped, so in-flight requests finish within the app's stop_grace_period. Other services (databases) are
# updated in place like before.

usage="Usage: $0 <project> [version] [ghcr-user] [ghcr-token]"

# When run over ssh the forced command replaces argv, so prefer it; locally use the script arguments
deploy_cmd="${SSH_ORIGINAL_COMMAND:-$*}"

if [[ -z "$deploy_cmd" ]]; then
  echo "$usage" >&2
  exit 1
fi

cd "$(dirname "$0")"

ts="$(date +%Y-%m-%d_%H:%M:%S)"
echo $ts: $deploy_cmd >> deploy-app.log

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

cd "../$PROJECT"
compose="docker compose -f compose.yml -f compose.deploy.yml"
if [[ -f .env.prod ]]; then
  compose+=" --env-file .env --env-file .env.prod"
fi

# One deploy at a time: a second one would scale the same service to 2 and stop the container of the first one
exec 9>.deploy.lock
if ! flock -n 9; then
  echo "Deploy of $PROJECT is already running" >&2
  exit 1
fi

# Seconds a freshly started container has to keep running before the previous one is stopped. Raise it when the app
# needs longer to start serving, otherwise requests can hit the new container before it accepts connections
ready_delay=${ROLL_READY_DELAY:-10}

# Services that are currently exposed through Caddy, these can be rolled without downtime
rolling_services() {
  $compose ps --format '{{.Service}}{{"\t"}}{{.Labels}}' |
    awk -F'\t' 'length($1) && $2 ~ /(^|,)caddy=/ {print $1}' | sort -u
}

# All containers of the service, also the ones left behind by an interrupted deploy
service_containers() {
  $compose ps -aq --no-trunc "$1"
}

# Waits until the container has been running without restarts for $ready_delay seconds, which is as close to
# "the app is serving" as we can get without app-specific health endpoints
wait_running() {
  local id=$1 second
  for ((second = 0; second < ready_delay; second++)); do
    [[ "$(docker inspect -f '{{.State.Status}}/{{.RestartCount}}' "$id" 2>/dev/null)" == "running/0" ]] || return 1
    sleep 1
  done
}

roll() {
  local service=$1 previous count id new
  previous=$(service_containers "$service")
  count=$(wc -w <<< "$previous")

  echo "Rolling $service: starting a new container next to the previous one"
  $compose up -d --wait --no-build --scale "$service=$((count + 1))" --no-recreate "$service"

  # the container that was not there before is the one just started
  for id in $(service_containers "$service"); do
    grep -qx "$id" <<< "$previous" || new=$id
  done
  if [[ -z "$new" ]] || ! wait_running "$new"; then
    echo "New $service container is not staying up, keeping the previous one" >&2
    [[ -n "$new" ]] && docker logs --tail 50 "$new" 2>&1 || true
    [[ -n "$new" ]] && docker rm -f "$new" >/dev/null
    return 1
  fi

  for id in $previous; do
    echo "Stopping previous $service container $id"
    docker stop "$id" >/dev/null
    docker rm "$id"
  done
}

# Replaces the local .env with the one shipped in the image, so compose sees the values of the version being
# deployed. Prod-specific overrides belong in compose.deploy.yml or .env.prod, they still take precedence.
extract_env() {
  local image id status
  for image in $($compose config --images); do
    id=$(docker create "$image" 2>/dev/null) || continue
    docker cp "$id:$(docker image inspect -f '{{.Config.WorkingDir}}' "$image")/.env" .env 2>/dev/null
    status=$?
    docker rm "$id" >/dev/null
    [[ $status == 0 ]] && return
  done
}

deploy() {
  local services others service
  services=$(rolling_services)
  if [[ -z "$services" ]]; then
    $compose up -d --wait --no-build --remove-orphans
    return
  fi

  others=$($compose config --services | grep -vxF -f <(echo "$services"))
  if [[ -n "$others" ]]; then
    $compose up -d --wait --no-build --remove-orphans $others
  fi
  for service in $services; do
    roll "$service"
  done
}

if [[ -n "$VERSION" ]]; then
  $compose pull
  # Tag the pulled version as latest too, so a later deploy or compose up without a version uses the same image
  for image in $($compose config --images); do
    if [[ "$image" == *":$VERSION" ]]; then
      docker tag "$image" "${image%:$VERSION}:latest"
    fi
  done
fi

# Pick up the .env of the pulled version before compose reads it
extract_env

if ! deploy; then
  echo "App failed to start, last logs:"
  $compose logs -n 50
  exit 1
fi

sleep 2
$compose logs -n 100
