# Layout and image inputs

```
compose.yml                    bootstrap jobs and applications
compose/overlays/              development, production and opt-in variants
config/edge/                   development edge and Musify's vhost for the VPS Services edge
config/vps-services/           Musify's registration file for VPS Services
scripts/                       bounded deployment automation
tests/                         checks of the scripts against fakes (see AGENTS.md)
docs/                          maintained docs (local notes and plans are ignored)
keys/                          generated RS256 stream-ticket key pair (not versioned)
```

## Images

Set `BACKEND_MIGRATOR_IMAGE`, `BACKEND_API_IMAGE`, `BACKEND_WORKER_IMAGE`, `BACKEND_GATEWAY_IMAGE` and `WEB_APP_IMAGE` in the environment file, using immutable tags so each deployment records the exact combination of versions. The normal compose files only consume these images and never build application code. `compose/overlays/local-build.yml` and `compose/overlays/connected-development.yml` are the explicit source-build overrides for local use.

## Service names

On the shared `infra-net` a service name is a DNS alias, so Musify's services carry the project prefix (`musify-api`, `musify-worker`, `musify-gateway`, `musify-web-player`). Generic names would clash with other projects. The edge vhost targets those names. WebApp uses its own `WEB_APP_SESSION_SECRET`.

`musify-worker` was called `worker`. A container created before the change still holds the name `musify-worker`, and Compose does not free it on its own: `musify up` and `musify down` remove it, but before a plain `docker compose up` run `docker rm -f musify-worker` once.

## Networks

Every service is on the project's network (`infra-net`, except in plain development). `musify-gateway` is also on `infra-storage`, which VPS Services creates: there it reads audio from SeaweedFS's filer (`infra-seaweedfs-filer:8888`). The filer asks for no credentials and holds every project's files, so nothing else joins that network. Without it Compose stops with `network infra-storage declared as external, but could not be found`: update VPS Services first.

## Users

The applications and `migrate` run as the non-root user that their images set. Their ports are above 1024 and they write only under `/tmp` and their home folder, inside the container. `keys-init` and `zitadel-init` stay root, with few capabilities, because they write to `keys/` and to the env file, which belong to the deploy user.

`keys/stream-private.pem` is `0640`, and its group is `1654` (`APP_UID` in the .NET images). `keys-init` sets this on every run and keeps the owner, so keys of earlier versions need nothing. Windows folders keep no Linux permissions: there the folder's own permissions protect the key.

## Health checks and limits

Every application has a health check: `/config/playback` for the API, `/health` for the gateway and the WebApp, and an open connection to RabbitMQ for the worker, which serves nothing over HTTP. The checks of the API and the gateway use the `bash` of the .NET images, the worker's uses `grep`, and the WebApp's uses `wget`: changing a base image can break them.

Memory and process limits, and a CPU weight below that of the shared services, are in `compose.yml`. Raise `mem_limit` there if a container is restarted for lack of memory (`docker inspect` shows `OOMKilled`).
