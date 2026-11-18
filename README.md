# Deploy

WebApp has a [connected development guide](Docs/ConnectedDevelopment.md), using SharedServices and the existing OIDC client with the `Compose/Overlays/ConnectedDevelopment.yml` and `Compose/Overlays/WebApp.yml` overlays. It includes the restricted remote-testing edge and optional tunnel.

The deployment and infrastructure rules for this repository and the Backend
and WebApp services are in [AGENTS.md](AGENTS.md). Chat responses about
deployment work follow [CHAT.md](CHAT.md).

See the [Deploy documentation index](Docs/README.md) for service architecture and connected-development guidance.

Everything needed to run Musify itself, in development and in production,
from the same set of compose files, no wrapper scripts, just `docker
compose`. Postgres, Zitadel, SeaweedFS, RabbitMQ and Jaeger are **not**
started here: they're shared infrastructure that lives in the separate
`SharedServices` repository and has to already be running (see its own
README). `../../SharedServices` below is just an example path, assuming
that repo happens to be checked out as a sibling of this one. Adjust it to
wherever you actually cloned it.

| File                 | Role                                                                                                                          |
| -------------------- | ----------------------------------------------------------------------------------------------------------------------------- |
| `Compose.yml`        | Musify's own services, including the one-shot bootstrap jobs. No published ports, no domains, no environment-specific values. |
| `Compose/Overlays/Development.yml` | Development overlay: publishes Musify's ports to the host. |
| `Compose/Overlays/Production.yml` | Production overlay: joins SharedServices' `infra-net` network. |
| `.env` / `.Env.Prod` | The values Compose interpolates. Not versioned; templates in `.Env.Example` / `.Env.Prod.Example`. |

The four applications (`api`, `worker`, `gateway`, `web-app`) sit behind
the `apps` compose profile, so a plain `up` starts only the one-shot
bootstrap jobs, the usual development setup, with the apps running from the
IDE.

### The one-shot bootstrap jobs

Five bootstrap services in `Compose.yml` run once and exit. Start them with the
base file and the chosen environment overlay:

| Service             | Does                                                                                                                                                                                              |
| ------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `wait-for-postgres` | Waits for SharedServices' Postgres to accept connections. Replaces an in-file health-check `depends_on`, which only works within the same compose file.                                          |
| `keys-init`         | Generates the RS256 stream-ticket key pair in `./Keys`, if it is not there already.                                                                                                               |
| `migrate`           | Applies the EF Core migrations from the Backend migrator image.                                                                       |
| `seaweedfs-init`    | Creates Musify's own bucket on the shared SeaweedFS, if it doesn't exist yet.                                                                                                                     |
| `zitadel-init`      | Creates the Musify project and its OIDC apps in the shared Zitadel (or reuses them), then writes `AUTH_CLIENT_ID` / `WEB_CLIENT_ID` / `WEB_CLIENT_SECRET` / `NATIVE_CLIENT_ID` into the env file. |

`api` and `worker` wait for `migrate`; `api` waits for `keys-init`
(`depends_on: condition: service_completed_successfully`). Nothing waits on
`zitadel-init`, `seaweedfs-init` or the shared infrastructure services
directly. Compose interpolates `${AUTH_CLIENT_ID}` once, when a command
starts, so a container that started in the _same_ `up` as `zitadel-init`
would still get the empty value it had before provisioning ran. That's why
bringing up the apps is a second command: by the time you run it,
`zitadel-init` has already finished and the env file has real values.

---

## Development

Start the separate `SharedServices` repository first, from wherever you
cloned it (see its own README for the exact command). Then, from this
repository's root:

```sh
docker compose -f Compose.yml -f Compose/Overlays/Development.yml -f Compose/Overlays/LocalBuild.yml up -d --build
docker compose -f Compose.yml -f Compose/Overlays/Development.yml -f Compose/Overlays/LocalBuild.yml --profile apps up -d --build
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
until SharedServices' Zitadel volume is wiped.

### Ports

| Service                 | Port                                         | Used by                          |
| ----------------------- | -------------------------------------------- | -------------------------------- |
| Musify.Api              | `5111`                                       | `/scalar/v1`, `/openapi/v1.json` |
| Musify.StreamingGateway | `8081`                                       | `/health`, `/media/...`          |
| web-app                 | `5174` (`npm run dev`) or `3000` (container) |                                  |

Postgres, Zitadel, SeaweedFS, RabbitMQ and Jaeger ports come from
SharedServices. See its own README for that table.

Host requirements: .NET 10 SDK, Node 22, Docker Desktop. ffmpeg is only
needed on the host if you run the Worker outside Docker; inside Docker its
image already has it.

### Why `host.docker.internal`

`PUBLIC_AUTH_URL` and `S3_PUBLIC_URL` point at `host.docker.internal`, which
resolves to the same address from the browser, from apps running on the host
and from inside the containers. That keeps the OIDC token issuer and the
presigned S3 URLs valid whichever way the apps are running, and is the same
address SharedServices' own dev ports are published on.

### Resetting

```sh
docker compose -f Compose.yml -f Compose/Overlays/Development.yml down          # stop, keep data
docker compose -f Compose.yml -f Compose/Overlays/Development.yml down -v       # stop, wipe Musify's own volumes
```

This only touches Musify's own containers and volumes. Resetting Zitadel or
SeaweedFS is done from the `SharedServices` repo instead.

---

## Production

Musify doesn't run its own nginx: the shared edge in SharedServices
(`edge/`) owns host ports 80/443, terminates TLS for every project's domains
and proxies to Musify's containers over `infra-net`. On a server with
domains:

1. Bring up the `SharedServices` repo first, with its own `.env.prod` filled
   in. It creates the `infra-net` network this stack joins.
2. Bring up its `edge/` (see SharedServices' README) and add Musify's
   vhosts and certificate there (`edge/conf.d/musify.conf`). The five
   public hostnames (web, api, stream, auth, s3) are independent: they
   don't need to share a root domain.
3. From this repository's root:

```sh
cp .Env.Prod.Example .Env.Prod
```

Replace every `*.example.com` with your domains (they must match the
edge's vhosts) and every `CHANGE_ME` with a random value
(`openssl rand -hex 24`). `chmod 600 .Env.Prod`.

Then:

```sh
docker compose --env-file .Env.Prod -f Compose.yml -f Compose/Overlays/Production.yml up -d
docker compose --env-file .Env.Prod -f Compose.yml -f Compose/Overlays/Production.yml --profile apps pull
docker compose --env-file .Env.Prod -f Compose.yml -f Compose/Overlays/Production.yml --profile apps up -d
```

The first command starts Musify's bootstrap jobs (`zitadel-init` and
`seaweedfs-init` reach Zitadel/SeaweedFS through the public `auth.`/`s3.`
URLs, so the edge has to be serving them by then). The next command pulls the
selected published application images, then the final command starts the
applications with the OIDC client ids produced by bootstrap. For updates, set
the new immutable image tags in `.Env.Prod`, pull, and run the `up` command; do
not build production images from a developer checkout.

Nothing in this stack publishes a port; everything is reachable only on the
internal `infra-net` network, through the edge.

### Continuous deployment

The combined checkout still contains a Gitea workflow that runs Backend and
WebApp checks and deploys on a successful push to `master`. It currently
builds source from the combined checkout through
`Compose/Overlays/LocalBuild.yml`.
When the independent repositories are published, move the checks into
Backend and WebApp and make Deploy's production workflow consume immutable
images. Keep the production `.Env.Prod` on the server and out of source
control. Configure repository destinations and image-publishing credentials
before switching the production workflow.

---

## Layout

```
Deploy/
├─ Compose.yml                     # bootstrap jobs and application services
├─ Compose/Overlays/               # Development, Production, and optional variants
├─ Config/Edge/                    # connected-development edge configuration
├─ Docker/ConnectedDevelopment/    # development-only image build files
├─ Scripts/                        # bounded deployment automation
├─ Docs/                           # maintained project docs; local notes and plans are ignored
├─ .Env.Example / .Env.Prod.Example
└─ Keys/                           # RS256 stream-ticket key pair (generated)
```

The standalone `Deploy` repository consumes published images from the
`Backend` and `WebApp` repositories. It has no application source build
contexts. The current combined checkout uses `Compose/Overlays/LocalBuild.yml` as a
temporary compatibility override until those image publishing pipelines are
active. Connected local development keeps its explicit source-build override
in `Compose/Overlays/ConnectedDevelopment.yml`.

### Independent image inputs

Set `BACKEND_MIGRATOR_IMAGE`, `BACKEND_API_IMAGE`, `BACKEND_WORKER_IMAGE`,
`BACKEND_GATEWAY_IMAGE` and `WEB_APP_IMAGE` in the Deploy environment. Use
immutable release tags so each deployment records the exact combination of
application versions. The normal dev and production Compose files only
consume these images; they do not check out or build application code.

The production order is: start `SharedServices` first; run Deploy's keys,
bucket and OIDC bootstrap; apply the Backend migrator image; start API, worker
and gateway; then start WebApp. API and worker wait for migrations, while API
and gateway wait for stream-ticket keys. WebApp uses a dedicated
`WEB_APP_SESSION_SECRET`. The Compose service is named `web-app`. Keep the
container name `musify-web-player` until the SharedServices edge upstream is
migrated; `SharedServices/edge/conf.d/musify.conf` still targets that name.

## Notes

- **S3 credentials, the Postgres admin user, the RabbitMQ user and the
  Zitadel masterkey** all live in SharedServices' own `.env`/`.env.prod` now.
  Deploy env files only duplicate the values that have to match (see
  the comments in `.Env.Example`).
- **Zitadel** runs `start-from-init`, which is idempotent: the same command
  works on an empty volume and on an existing one.
- **Re-running `zitadel-init`, `seaweedfs-init` or `migrate`** is safe: they
  reuse the existing project/apps/bucket by name, and `migrate` is a normal
  `dotnet ef database update`, a no-op once the schema is current.

### Anonymous preview configuration

Set `PLAYBACK_ALLOW_ANONYMOUS_LISTENING=true` and `PLAYBACK_ANONYMOUS_FRAGMENT_SECONDS=30` in the selected environment file to permit 30-second anonymous previews. Anonymous listening defaults to disabled. A zero duration retains unlimited anonymous playback when enabled. Recreate the API and worker after changing these settings; a database migration is not needed for this configuration. The WebApp obtains the effective preview duration from each stream response.

### Zitadel API audience

`AUTH_AUDIENCE` is the Musify Zitadel project ID and is separate from `AUTH_CLIENT_ID`, which identifies the Scalar OIDC application. Bootstrap writes both values. Existing installations should set the audience from the current project before recreating the API. Keep issuer and audience validation enabled; stale client IDs from an older identity database must not be reused after an infrastructure reset. WebApp client credentials must belong to that same current project.

The public Native application uses authorization code with PKCE and no client secret. New registrations include `http://127.0.0.1:17453/callback`, the legacy `musify://callback`, and Avalonia Android's `com.musify.app://oauth/callback`. Existing registrations are reused; add the Android callback to an older registration without removing its other callbacks. Configure the Windows Native client through its ignored `Properties/launchSettings.json`, using `NATIVE_CLIENT_ID` and the API project audience scope. No WebApp secret belongs in Native.

## Verification

Run `bash Scripts/verify.sh` from the repository root before finishing a change. Gitea Actions runs the same script on every push to `master` and on pull requests (`.gitea/workflows/ci.yml`; the Standards sync check needs the `MUSIFY_IC_STANDARDS_TOKEN` secret). See `AGENTS.md` for the list of steps.
