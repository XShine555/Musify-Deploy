# Layout and image inputs

```
Deploy/
├─ compose.yml                     # bootstrap jobs and application services
├─ compose/overlays/               # Development, Production, and optional variants
├─ config/edge/                    # connected-development edge configuration
├─ docker/connected-development/    # development-only image build files
├─ scripts/                        # bounded deployment automation
├─ docs/                           # maintained project docs; local notes and plans are ignored
├─ .env.example / .env.prod.example
└─ keys/                           # RS256 stream-ticket key pair (generated)
```

The standalone `Deploy` repository consumes published images from the
`Backend` and `WebApp` repositories. It has no application source build
contexts. The current combined checkout uses `compose/overlays/local-build.yml` as a
temporary compatibility override until those image publishing pipelines are
active. Connected local development keeps its explicit source-build override
in `compose/overlays/connected-development.yml`.

## Independent image inputs

Set `BACKEND_MIGRATOR_IMAGE`, `BACKEND_API_IMAGE`, `BACKEND_WORKER_IMAGE`,
`BACKEND_GATEWAY_IMAGE` and `WEB_APP_IMAGE` in the Deploy environment. Use
immutable release tags so each deployment records the exact combination of
application versions. The normal dev and production Compose files only
consume these images; they do not check out or build application code.

The production order is: start `VPS Services` first; run Deploy's keys,
bucket and OIDC bootstrap; apply the Backend migrator image; start API, worker
and gateway; then start WebApp. API and worker wait for migrations, while API
and gateway wait for stream-ticket keys. WebApp uses a dedicated
`WEB_APP_SESSION_SECRET`. Service and container are both named `musify-web-player`: on the shared
`infra-net` a service name is a DNS alias, so generic names (`api`, `gateway`,
`web-app`) would clash with other projects. Musify's edge vhost (`config/edge/musify.conf.example`) targets that name.
