# Kloud

Docker Compose based infrastructure for a server/VPS for running other compose based apps.
Good for hosting multiple medium-load apps in e.g. Hetzner.

## Initial setup

* Clone this repo on your server
* Create "proxy" docker network (to expose services to internet)
    `docker network create proxy`
* Run support containers
    `docker compose up -d`

## Provided services

* Caddy - reverse proxy with automatic TLS, attach to `proxy` network and add docker labels to your app containers to expose them to internet
* Dozzle - web UI for viewing logs of all containers, [setup auth](https://dozzle.dev/guide/authentication)

## Enabling ssh deployment from e.g. Github Actions

The idea is that actions build a Docker image, push it to ghcr.io registry, the tell the server to pull and restart the app.

* On your own machine, generate a new ssh keypair for actions to use
  `ssh-keygen -t ed25519 -C github-actions-deploy`
* Add it to `~/.ssh/authorized_keys` on the server (so that the key allows to run a single script only):
  `restrict,command="/path/to/kloud/ssh-deploy.sh" YOUR-PUB-KEY-HERE`
* Then in github repo or organization add the secrets:
  * `DEPLOY_SSH_HOST` - the server user@hostname or IP
  * `DEPLOY_SSH_KEY` - the private key for the ssh keypair

TODO: 
* sample compose.yml for an app
* sample github action deploy.yml for an app

See compose files in [https://github.com/keksworks/storytracker](keksworks/storytracker) for examples.
