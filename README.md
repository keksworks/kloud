# Kloud

Docker Compose based infrastructure for a server/VPS for running other compose based apps.
Good for hosting multiple medium-load apps in e.g. Hetzner.

## Provided services

* Caddy - reverse proxy with automatic TLS, attach to `proxy` network and add docker labels to your app containers to expose them to internet
* Dozzle - web UI for viewing logs of all containers and alerts, [setup auth](https://dozzle.dev/guide/authentication)
* `deploy-app.sh` - script for deploying apps from Github Actions via ssh

## Initial setup

* Clone this repo on your server
* Create "proxy" docker network (to expose services to internet)
    `docker network create proxy`
* Run support containers
    `docker compose up -d`

### Container logs (journald)

By default Docker stores container logs in `json-file` inside the container's own directory. Recreating a container deletes that file, so logs of the previous instance are lost. 

Change the default driver in `/etc/docker/daemon.json` (create the file if missing, merge with any existing keys):

```json
{
  "log-driver": "journald",
  "log-opts": {
    "tag": "{{or (index .ContainerLabels \"com.docker.compose.project\") .Name}}"
  }
}
```

* Restart Docker and recreate containers - the driver is chosen at container creation, so already running containers keep `json-file` until recreated (in each app directory):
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

    journalcrl -F CONTAINER_TAG
    journalcrl -F CONTAINER_NAME

## Enabling ssh deployment from e.g. Github Actions

The idea is that actions build a Docker image, push it to ghcr.io registry, the tell the server to pull and restart the app.

* On your own machine, generate a new ssh keypair for actions to use
  `ssh-keygen -t ed25519 -C github-actions-deploy`
* Add it to `~/.ssh/authorized_keys` on the server (so that the key allows to run a single script only):
  `restrict,command="/path/to/kloud/deploy-app.sh" YOUR-PUB-KEY-HERE`
* Then in github repo or organization add the secrets:
  * `DEPLOY_SSH_HOST` - the server user@hostname or IP
  * `DEPLOY_SSH_KEY` - the private key for the ssh keypair

See sample of `dozzle` service in [compose.yml](compose.html) how to expose your app to internet via caddy and proxy network. 

Full example in [keksworks/storytracker](https://github.com/keksworks/storytracker), check `compose.deploy.yml` and `.github/workflows/docker.yml`
