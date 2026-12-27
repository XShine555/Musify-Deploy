# Development

The scripts in [quick-start.md](quick-start.md) run the connected-development flow below with one command. This page describes the plain Compose commands.

Start VPS Services first (see its README). Then, from this repository:

```sh
docker compose -f compose.yml -f compose/overlays/development.yml -f compose/overlays/local-build.yml up -d --build
docker compose -f compose.yml -f compose/overlays/development.yml -f compose/overlays/local-build.yml --profile apps up -d --build
```

The first command runs the bootstrap jobs. The second builds and runs the API, worker, gateway and WebApp in Docker. The local-build overlay uses the sibling checkouts and goes away once images are published. Skip the second command to run the apps from the IDE:

```sh
dotnet run --project ../BackEnd/Hosts/Musify.Api               # :5111
dotnet run --project ../BackEnd/Hosts/Musify.StreamingGateway  # :8081
dotnet run --project ../BackEnd/Hosts/Musify.Worker
npm --prefix ../WebApp run dev                                 # :5174
```

From the IDE, `Musify.Api` reads `Authentication:*` from user-secrets and the WebApp reads its own `.env`; neither reads this `.env`. Copy the values `zitadel-init` wrote (`AUTH_CLIENT_ID`, `WEB_CLIENT_ID`, `WEB_CLIENT_SECRET`, `NATIVE_CLIENT_ID`) into them once. They stay valid until the VPS Services Zitadel volume is wiped.

## Ports

| Service | Port |
| --- | --- |
| Musify.Api | `5111` (`/scalar/v1`, `/openapi/v1.json`) |
| Musify.StreamingGateway | `8081` (`/health`, `/media/...`) |
| WebApp | `5174` (`npm run dev`) or `3000` (container) |

Ports are bound to `DEV_BIND_ADDRESS` (`127.0.0.1` by default). The shared services' ports come from VPS Services. Requirements: .NET 11 SDK, Node 24, Docker; ffmpeg only if the Worker runs outside Docker.

## Why `host.docker.internal`

`PUBLIC_AUTH_URL` and `S3_PUBLIC_URL` use `host.docker.internal`, which resolves to the same address from the browser, from apps on the host and from the containers. That keeps the OIDC issuer and the presigned S3 URLs valid however the apps run.

The filer is the exception, because it has no authentication: the gateway container reaches it through the `infra-storage` network, and a gateway run from the IDE on `localhost:8888`.

## Docker in WSL

With Docker Engine inside a WSL distribution, containers reach the host's published ports through `host.docker.internal` on the bridge address (`172.17.0.1`), so VPS Services needs its `compose.wsl.yml` overlay next to `compose.dev.yml`; the scripts add it automatically. The Windows hosts file must map `host.docker.internal` to `127.0.0.1` for the browser.

## Resetting

```sh
docker compose -f compose.yml -f compose/overlays/development.yml --profile apps down
```

This removes Musify's containers and no data: Musify has no volumes of its own. Its data is in the shared services (database, bucket, identity project), so reset it from VPS Services. Deleting `keys/` makes `keys-init` generate a new pair; restart the API and the gateway afterwards.
