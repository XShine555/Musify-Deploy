# Layout and image inputs

```
compose.yml                    bootstrap jobs and applications
compose/overlays/              development, production and opt-in variants
config/edge/                   development edge and Musify's vhost for the VPS Services edge
config/vps-services/           Musify's registration file for VPS Services
docker/connected-development/  development-only image build files
scripts/                       bounded deployment automation
docs/                          maintained docs (local notes and plans are ignored)
keys/                          generated RS256 stream-ticket key pair (not versioned)
```

## Images

Set `BACKEND_MIGRATOR_IMAGE`, `BACKEND_API_IMAGE`, `BACKEND_WORKER_IMAGE`, `BACKEND_GATEWAY_IMAGE` and `WEB_APP_IMAGE` in the environment file, using immutable tags so each deployment records the exact combination of versions. The normal compose files only consume these images and never build application code. `compose/overlays/local-build.yml` and `compose/overlays/connected-development.yml` are the explicit source-build overrides for local use.

## Service names

On the shared `infra-net` a service name is a DNS alias, so Musify's services carry the project prefix (`musify-api`, `musify-gateway`, `musify-web-player`). Generic names would clash with other projects. The edge vhost targets those names. WebApp uses its own `WEB_APP_SESSION_SECRET`.
