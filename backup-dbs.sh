#!/bin/bash
set -euo pipefail
# Dump the database of every PostgreSQL container into
#   backups/<project>/<service>.<date>.dump
# and keep the last 7 days per service.
# Usage: ./backup-dbs.sh [container...]

cd "$(dirname "$(readlink -f "$0")")"

backup_dir="$PWD/backups"
keep=7
today="$(date +%F)"

if [[ $# -gt 0 ]]; then
  containers=("$@")
else
  mapfile -t containers < <(
    {
      docker ps --filter "label=com.docker.compose.service=postgres" --format '{{.Names}}'
      docker ps --format '{{.Names}} {{.Image}}' | while read -r name image; do
        image="${image##*/}"
        image="${image%%@*}"
        image="${image%%:*}"
        if [[ $image == postgres ]]; then
          echo "$name"
        fi
      done
    } | sort -u
  )
fi

if [[ ${#containers[@]} -eq 0 ]]; then
  echo "No PostgreSQL containers found; pass container names as arguments" >&2
  exit 1
fi

failed=0

for container in "${containers[@]}"; do
  project="$(docker inspect --format '{{index .Config.Labels "com.docker.compose.project"}}' "$container" 2>/dev/null || true)"
  service="$(docker inspect --format '{{index .Config.Labels "com.docker.compose.service"}}' "$container" 2>/dev/null || true)"
  env="$(docker inspect --format '{{range .Config.Env}}{{println .}}{{end}}' "$container" 2>/dev/null || true)"

  project="${project:-$container}"
  service="${service:-$container}"
  db_user="$(sed -n 's/^POSTGRES_USER=//p' <<< "$env" | head -n 1)"
  db_user="${db_user:-postgres}"
  database="$(sed -n 's/^POSTGRES_DB=//p' <<< "$env" | head -n 1)"
  database="${database:-$db_user}"

  dir="$backup_dir/$project"
  file="$dir/$service.$today.dump"
  tmp="$file.tmp"

  mkdir -p "$dir"
  rm -f "$tmp"

  echo "Backing up $container ($project/$service, database $database)"

  if ! docker exec -u postgres "$container" pg_dump -Fc -U "$db_user" "$database" > "$tmp"; then
    echo "  Dump failed" >&2
    rm -f "$tmp"
    rmdir "$dir" 2>/dev/null || true
    failed=1
    continue
  fi

  mv "$tmp" "$file"

  find "$dir" -maxdepth 1 -name "$service.*.dump" -printf '%f\n' |
    sort | head -n "-$keep" | while read -r old; do
      echo "  Removing $dir/$old"
      rm -f "$dir/$old"
    done
done

exit "$failed"
