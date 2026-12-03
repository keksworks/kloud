# Kloud

Docker Compose based infrastructure for a server/VPS for running other compose based apps.
Good for hosting multiple medium-load apps in e.g. Hetzner.

## Provided services

* Caddy - reverse proxy with automatic TLS, attach to `proxy` network and add docker labels to your app containers to expose them to internet
* Dozzle - web UI for viewing logs of all containers and alerts, [setup auth](https://dozzle.dev/guide/authentication)
* `deploy-app.sh` - script for deploying apps from Github Actions via ssh
* `backup-dbs.sh` - daily PostgreSQL dumps with 7-day retention

## Setup

    git clone https://github.com/angryziber/kloud.git
    cd kloud
    sudo ln -s "$PWD/docker-logs.json" /etc/docker/daemon.json && sudo systemctl restart docker
    docker network create proxy
    docker compose up -d
    sudo ln -s "$PWD/backup-dbs.sh" /etc/cron.daily/kloud-backups

## Details

### Exposing apps via Caddy

Attach the app's containers to the `proxy` network and add caddy labels. See the `dozzle` service in [compose.yml](compose.yml) for a sample and [keksworks/storytracker](https://github.com/keksworks/storytracker) for a full app, check `compose.deploy.yml` and `.github/workflows/docker.yml`.

### Container logs (journald)

By default Docker stores container logs in `json-file` inside the container's own directory. Recreating a container deletes that file, so logs of the previous instance are lost.

The [docker-logs.json](docker-logs.json) symlink from Setup switches the default driver to `journald` and tags log entries with the compose project name. If `/etc/docker/daemon.json` already exists, merge the keys from `docker-logs.json` instead of symlinking.

* Restart Docker after changing the file and recreate containers - the driver is chosen at container creation, so already running containers keep `json-file` until recreated (in each app directory):
    `sudo systemctl restart docker`
    `docker compose up -d --force-recreate`
* Make the journal survive reboots too (`Storage=auto` keeps logs only in memory when `/var/log/journal` does not exist):
    `sudo mkdir -p /var/log/journal`
    `sudo systemctl restart systemd-journald`
  Optionally cap disk usage in `/etc/systemd/journald.conf` with e.g. `SystemMaxUse=2G`

### Reading logs

While the container exists, the usual commands still work:

    docker compose logs -tf <service>
    docker logs -f <container>

From the journal (also works after the container is gone):

    journalctl -t <project> -f                      # all containers of a compose project
    journalctl CONTAINER_NAME=<container-name>      # one container, also across deploys

List all available project tags or container names:

    journalctl -F CONTAINER_TAG
    journalctl -F CONTAINER_NAME

### Deployment from GitHub Actions

The idea is that actions build a Docker image, push it to ghcr.io registry, then tell the server to pull and restart the app.

* On your own machine, generate a new ssh keypair for actions to use
  `ssh-keygen -t ed25519 -C github-actions-deploy`
* Add it to `~/.ssh/authorized_keys` on the server (so that the key allows to run a single script only):
  `restrict,command="/path/to/kloud/deploy-app.sh" YOUR-PUB-KEY-HERE`
* Then in github repo or organization add the secrets:
  * `DEPLOY_SSH_HOST` - the server user@hostname or IP
  * `DEPLOY_SSH_KEY` - the private key for the ssh keypair

Apps reference the version in compose.yml, e.g. `image: ghcr.io/org/app:${VERSION:-latest}`. `deploy-app.sh` pulls
that version and also tags it `:latest` locally, so a later `docker compose up -d` or a deploy without a version uses
the same build.

### Prod environment variables

Prod-specific values (secrets, domain names, etc.) should be overridden in `compose.deploy.yml` in the project
directory on the server. That copy is applied on every deploy, so nothing has to be committed or passed in the
deploy command:

    services:
      app:
        environment:
          - SMTP_HOST=smtp.example.com

Optionally, a `.env.prod` file can be created in the same directory instead. `deploy-app.sh` passes it to compose
together with `.env` when it exists; without it compose loads only `.env`, which is its default.

When deploying a version, `deploy-app.sh` copies the app image's `/app/.env` into the project directory. The app
image is the only one tagged with that version (database images keep fixed tags), so compose starts the new version
with the values that were built into it. Values in `compose.deploy.yml` and `.env.prod` are applied on top and win
over the extracted file. A deploy without a version reuses the already tagged `latest` image, so `.env` stays valid.

### Blue-green rollouts

Services exposed through Caddy (their containers carry a `caddy` label) are not recreated in place. `deploy-app.sh`
starts a second container of the service with the new image, waits until it has been running without restarts for
`ROLL_READY_DELAY` seconds (default 10), and only then stops the previous container. Caddy gets both containers as
upstreams and keeps retrying the one that is still starting or already shutting down.

The previous container is stopped with the `stop_grace_period` from its compose service, so in-flight requests can
finish. For apps with long requests (e.g. long AI calls) set that above the longest request:

    services:
      app:
        stop_grace_period: 60s

and make the app itself wait the same time on SIGTERM (in Klite: `SHUTDOWN_TIMEOUT_SEC=60`).

Services without a `caddy` label (databases) are updated in place, and a project with no running containers yet is
just started normally. Only one deploy per project runs at a time (`.deploy.lock` in the project directory).

### Database backups

`backup-dbs.sh` dumps the database of every PostgreSQL container into `backups/<project>/<service>.<date>.dump` and keeps the last 7 days per service. The database is `POSTGRES_DB`, or `POSTGRES_USER` when not set. Dumps use the custom format, which is already compressed.

Containers are discovered automatically: compose services named `postgres` and containers running the `postgres` image. Pass container names to back up something else:

    ./backup-dbs.sh myapp-postgres myapp-db

It runs daily as root from `/etc/cron.daily` (see Setup), and exits non-zero when any dump fails, so failures show up in cron's output (mail or the journal).

`backups/` is gitignored.

Restore a database into an existing database of the same name (use the container's `POSTGRES_USER` for `-U`, `postgres` by default):

    docker exec -i myapp-db pg_restore -U app -d app --clean --if-exists < backups/myapp/db.2026-11-30.dump
