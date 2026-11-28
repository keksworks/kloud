# Kloud

Docker Compose based infrastructure for a server/VPS for running other compose based apps.
Good for hosting multiple medum-load apps in e.g. Hetzner.

## Initial setup

* Clone this repo on your server
* Create "proxy" docker network (to expose services to internet)
    `docker network create proxy`
* Run support containers
    `docker compose up -d`

## Enabling ssh deployment from e.g. Github Actions

* On your own machine, generate a new ssh keypair for actions to use
  `ssh-keygen -t ed25519 -C github-actions-deploy`
* Add it to `~/.ssh/authorized_keys` on the server (so that the key allows to run a single script only):
  `restrict,command="/path/to/kloud/ssh-deploy.sh" ssh-ed25519 YOUR-KEY-HERE github-actions-deploy`
