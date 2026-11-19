# Development

Start the separate `VPS Services` repository first, from wherever you
cloned it (see its own README for the exact command). Then, from this
repository's root:

```sh
docker compose -f compose.yml -f compose/overlays/development.yml -f compose/overlays/local-build.yml up -d --build
docker compose -f compose.yml -f compose/overlays/development.yml -f compose/overlays/local-build.yml --profile apps up -d --build
```

The first command starts Musify's own bootstrap jobs (Postgres wait, keys,
migrations, the bucket, the Zitadel project/apps). The second builds and runs
`api`, `worker`, `gateway` and `WebApp` in Docker too. The local build override
temporarily uses the current combined checkout; the standalone Deploy repo will
consume published images. Skip it to run the
apps from the IDE instead (the usual dev loop):

```sh
dotnet run --project ../BackEnd/Hosts/Musify.Api               # :5111
dotnet run --project ../BackEnd/Hosts/Musify.StreamingGateway  # :8081
dotnet run --project ../BackEnd/Hosts/Musify.Worker             # background
npm --prefix ../WebApp run dev                                 # :5174
```

When running the apps from the IDE, `Musify.Api` reads `Authentication:*`
from user-secrets and `WebApp` reads its own `../WebApp/.env`, neither
looks at `.env`. Copy the four values `zitadel-init` wrote
(`AUTH_CLIENT_ID`, `WEB_CLIENT_ID`, `WEB_CLIENT_SECRET`, `NATIVE_CLIENT_ID`)
into `dotnet user-secrets set Authentication:ClientId <value> --project
../BackEnd/Hosts/Musify.Api` and into `../WebApp/.env` once. They stay valid
until VPS Services' Zitadel volume is wiped.

## Ports

| Service                 | Port                                         | Used by                          |
| ----------------------- | -------------------------------------------- | -------------------------------- |
| Musify.Api              | `5111`                                       | `/scalar/v1`, `/openapi/v1.json` |
| Musify.StreamingGateway | `8081`                                       | `/health`, `/media/...`          |
| web-app                 | `5174` (`npm run dev`) or `3000` (container) |                                  |

Postgres, Zitadel, SeaweedFS, RabbitMQ and Jaeger ports come from
VPS Services. See its own README for that table.

Host requirements: .NET 10 SDK, Node 22, Docker Desktop. ffmpeg is only
needed on the host if you run the Worker outside Docker; inside Docker its
image already has it.

## Why `host.docker.internal`

`PUBLIC_AUTH_URL` and `S3_PUBLIC_URL` point at `host.docker.internal`, which
resolves to the same address from the browser, from apps running on the host
and from inside the containers. That keeps the OIDC token issuer and the
presigned S3 URLs valid whichever way the apps are running, and is the same
address VPS Services' own dev ports are published on.

## Resetting

```sh
docker compose -f compose.yml -f compose/overlays/development.yml down          # stop, keep data
docker compose -f compose.yml -f compose/overlays/development.yml down -v       # stop, wipe Musify's own volumes
```

This only touches Musify's own containers and volumes. Resetting Zitadel or
SeaweedFS is done from the `VPS Services` repo instead.
