# Deploy

Everything needed to run Musify itself, in development and in production, from
one set of Compose files and plain `docker compose`. It starts only Musify's
own containers: the one-shot bootstrap jobs (keys, migrations, bucket, OIDC
apps) and the four applications (API, worker, streaming gateway, WebApp).
PostgreSQL, Zitadel, SeaweedFS, RabbitMQ, Jaeger and the public edge are not
here: they come from the separate `VPS Services` repository, which has to be
running first.

## Quick start

```sh
cp .env.example .env
docker compose -f compose.yml -f compose/overlays/development.yml up -d
```

This runs the bootstrap jobs only; start the applications as a second command
(why is explained in [docs/bootstrap-jobs.md](docs/bootstrap-jobs.md)).
Production uses `--env-file .env.prod` and `compose/overlays/production.yml`,
see [docs/production.md](docs/production.md).

## What is in this repository

| Path | Role |
|---|---|
| `compose.yml` | Musify's services and bootstrap jobs. No published ports or domains. |
| `compose/overlays/` | One overlay per environment (development, production) and opt-in variants. |
| `config/edge/` | The development edge and Musify's vhost for the VPS Services edge. |
| `config/vps-services/` | Musify's registration file for VPS Services. |
| `docker/`, `scripts/` | Development-only images and bounded automation. |
| `.env.example`, `.env.prod.example` | Templates for the git-ignored `.env` and `.env.prod`. |

## Documentation

| Topic | File |
|---|---|
| Bootstrap jobs and the `apps` profile | [docs/bootstrap-jobs.md](docs/bootstrap-jobs.md) |
| Development: commands, ports, resetting | [docs/development.md](docs/development.md) |
| Production: order, edge, releases | [docs/production.md](docs/production.md) |
| Layout and image inputs | [docs/layout-and-images.md](docs/layout-and-images.md) |
| Configuration notes (audience, anonymous previews) | [docs/configuration-notes.md](docs/configuration-notes.md) |
| Connected development and remote testing | [docs/connected-development.md](docs/connected-development.md) |
| Repository rules | [AGENTS.md](AGENTS.md) |
