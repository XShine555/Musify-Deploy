# Deploy

Musify's deployment. This file is the deployment policy for Deploy, Backend, and WebApp. Backend and WebApp agents follow it when their work affects runtime configuration, images, or deployment contracts.

## Scope

- Owns: Musify's Compose files, env templates, bootstrap jobs, release selection, and deployment docs.
- Runs only Musify's containers:
  - One-shot init jobs: `wait-for-postgres`, `seaweedfs-init`, `keys-init`, `migrate`, `zitadel-init`.
  - Applications: `musify-api`, `musify-worker`, `musify-gateway`, `musify-web-player`, behind the `apps` profile.
- VPS Services is the parent and a prerequisite. It owns PostgreSQL, Zitadel, SeaweedFS, RabbitMQ, Jaeger, the networks `infra-net` and `infra-storage`, and the public edge. Never copy one of them here.
- Musify registers itself on VPS Services; VPS Services knows nothing about Musify. Its public routing is `config/edge/musify.conf.example` here, copied to VPS Services' `edge/vhosts.d/`. Its credentials on shared services come from `config/vps-services/musify.env.example`, copied to VPS Services' `projects/musify.env`.
- Use published Backend and WebApp images. Normal Compose files never build from source or need sibling checkouts. A source-build override is clearly named (`compose/overlays/local-build.yml`) and only for local development or the migration window.
- Change infrastructure only when the requested work needs it.

## General rules

- Write all technical text in English. Use `-`, never the em dash.
- Never commit secrets, keys, tokens, or real connection strings.
- Comment only a decision, constraint, or workaround that the file cannot show.
- Folder and file names follow the standard conventions: lowercase `kebab-case` for folders and files, with no spaces. Names a tool requires keep their form (`README.md`, `AGENTS.md`, `compose.yml`, `Dockerfile` and `*.Dockerfile`, `.env*`, leading-dot names).
- Shell scripts are small and POSIX-compatible, start with `set -eu` (and `-o pipefail` when they use pipes), and never report success after a failed step.
- Line endings are LF.

## Infrastructure rules

### Parent and children

- VPS Services is the parent. It owns every base service: edge (reverse proxy, TLS), identity, object storage, database, message broker, tracing. No business logic.
- A project never runs its own copy of a base service. It joins the shared external network and runs only its own apps and init jobs. A new base service goes in the parent.
- A project creates its own resources on the shared services (database and role, identity apps, bucket, broker vhost) with idempotent init jobs, safe on every `up` and after a volume reset. It never uses an admin account or touches another project's resources.
- The parent does not know its consumers at all: no names, domains, upstreams or vhosts of a project live in it. A project registers itself by dropping its own files into the parent's `projects/` and `edge/vhosts.d/` and keeps the sources of those files in its own repo.
- Dependencies go one way: project to parent. Projects never depend on each other. A dependency across Compose projects is documented and checked by a wait or init job, not by `depends_on`.
- A service only one project needs stays in that project.

### Compose

- One Compose file per concern, one overlay per environment, joined with `-f`:
  - `compose.yml`: base, production shape. No published ports, domains, or dev tools.
  - `compose/overlays/<environment>.yml`: only the difference (ports, hostnames, dev services, source builds).
- Two modes, Development and Production, one documented command each. Prefer profiles and overlays to wrapper scripts. Split commands only for bootstrap order, security, or an external prerequisite, and say why.
- `musify.cmd` and `scripts/*.ps1` are the one-command Windows entry points (local, LAN, tunnel). They only assemble the documented Compose commands and the identity changes of remote mode; they hold no configuration of their own, keep PowerShell 5.1 compatible and print no secrets.
- A mode that exposes the stack (`lan`, `tunnel`) refuses to start with the template's secrets, never starts on its own, exposes only the routes it needs, and undoes what it changed in the shared services, also when it fails halfway. What it needs to undo is saved before the first change and removed only after a successful restore.
- Development: few setup steps, data kept across restarts, safe local defaults. Production: no dev tools, source mounts, or debug settings.
- Set `name:` on every Compose project.
- A source-build override is its own overlay, for local development only. Normal files use published images.

### Images

- Pin every image to a version, never `latest`. Use digests for releases. Services that belong together use the same version, changed in the same commit.
- Use trusted official images. Update them on purpose. Replace a version before its support ends. Install no extra packages at run time: choose an official image that already has the tool.
- Reproducible builds: no absolute paths or machine-specific assumptions. Use `.dockerignore`, copy only what the image needs, prefer multi-stage builds.

### Network and ports

- Containers talk by DNS name, never by IP. All projects share one DNS namespace, so cross-project calls use the unique `container_name`, not a generic service name.
- Name containers `<owner>-<service>` and name networks. The parent creates the shared network; projects declare it `external: true`.
- Only `musify-gateway` joins `infra-storage`, where the filer answers without credentials. Everything else uses the S3 API on `infra-net`.
- Publish a host port only when needed. In development bind to loopback (`127.0.0.1`, via `DEV_BIND_ADDRESS`). Production publishes only the edge ports 80 and 443.
- Never expose databases, brokers, internal APIs, or admin tools. Use HTTPS at public boundaries. Never turn off auth or TLS to simplify a deploy.

### Configuration and secrets

- Secrets come only from git-ignored env files (`.env`, `.env.prod`). Commit a `*.example` template with placeholders.
- No credentials in source, image layers, command output, or logs. No insecure production fallback for a required secret. Fail at startup when one is missing: a required secret is `${NAME:?message}` in Compose and empty in the production template.
- Each consumer gets its own credentials on a shared service, limited to its own resources. Admin credentials stay with the owner.
- Give a container only the secret files it reads, and keep secrets out of command lines and proxy logs (query strings carry tokens).
- Keep local secrets out of synchronized folders. Never reuse a development value in production.
- No duplicate or unused variables. Keep external contracts (network, container, host names) until their owners agree to change them.

### Data

- Data that must survive recreation lives in named volumes. Keep Development and Production data apart.
- Never remove volumes in a normal update, restart, or shutdown. Never run destructive data operations automatically. Document backup, restore, and what wiping each volume does.
- Run-time state (certificates, tokens, keys) is not versioned. Document where it lives.

### Init jobs and operations

- One responsibility per init job (wait for a service, create a bucket, register an app, migrate, generate keys). Idempotent. Exit non-zero with a clear message on failure, check every value it obtained, and write results only when all are good. Order with `depends_on: condition: service_completed_successfully` inside one Compose file.
- Every application has a health check, a memory limit and a process limit. Dependents wait for `service_healthy` (inside one Compose file).
- Log with rotation: `json-file`, `max-size`, `max-file`. Production avoids sensitive or excessive detail.
- Restart policy: `unless-stopped` for services, `"no"` for one-shot jobs. Handle shutdown signals, run as non-root when the image allows, use least privilege (`cap_drop: [ALL]` plus what is needed, `no-new-privileges`), jobs included. Only a job that writes files of the deploy user stays root (`keys-init`, `zitadel-init`). Do not rely on manual edits in a running container.
- Prefer mature, simple tools. Add a service or custom automation only for a real need.

### Routes

- API and gateway routes are lowercase `kebab-case`, so checks, proxy rules, and docs use the same spelling as the services. Routes that deployment depends on:
  - API readiness and public playback configuration: `/config/playback`.
  - Playback queue and presence: `/playback/queue`, `/playback/queue/commands`, `/playback/queue/checkpoint`, `/playback/devices`.
  - Authenticated SignalR hub, which a proxy must allow to upgrade to WebSocket: `/playback/hub`.
  - Gateway health: `/health`.
- Routes are not case-sensitive on the server, but proxy rules and generated clients are. Never write the old PascalCase forms (`/PlayBack/...`).

### Documentation and checks

- Keep the README aligned with the real setup: prerequisites, setup, start, stop, reset, logs, ports, persistent data, recovery, and what is shared versus per project.
- Before finishing, run `docker compose ... config -q` for each affected environment.
- Never say a deploy works without checking images, init jobs, health, and routing. Say which checks you could not run.

## Musify deployment

Environments:

- Development: `compose.yml` + `compose/overlays/development.yml` (publishes Musify's ports).
- Production: `compose.yml` + `compose/overlays/production.yml` (joins `infra-net`), with `--env-file .env.prod`.
- Opt-in overlays, documented in `docs/`: `connected-development`, `local-build`, `lan`, `remote-identity`, `wsl`.
- A plain `up` starts only the init jobs (the usual dev setup, with the apps running from the IDE). Starting the apps in Docker is a second command with `--profile apps`: Compose interpolates `${AUTH_CLIENT_ID}` when a command starts, and `zitadel-init` writes the client ids into the env file. Keep this split and explain it wherever commands are documented.
- This repo only starts, stops, or wipes Musify's own containers and volumes. Reset Zitadel or SeaweedFS from VPS Services.

Deployment order:

1. Confirm VPS Services, `infra-net` and `infra-storage` are ready.
2. Run the init jobs (stream-ticket keys, storage bucket, OIDC config).
3. Apply the selected Backend migrator image. Stop if it fails.
4. Start the API, worker, and streaming gateway.
5. Start WebApp after the API and OIDC settings are ready.

Releases and secrets:

- Releases are selected independently with immutable image tags or digests. Record the chosen versions in the deployment environment or release config.
- Never commit `.env`, production values, PATs, private keys, or session secrets. WebApp's session secret is separate from Backend credentials and is rotated through the deployment process.
- Do not depend on where another repo is cloned. Use explicit mounts or secret inputs for external files (such as the path to VPS Services' Zitadel PAT folder).
- Keep the shared edge's container name and network contract until it is migrated together with VPS Services.

## Verification

- Before finishing, run `docker compose ... --profile apps config -q` for each affected environment, never with the real `.env`. This checks syntax and interpolation, not a deployment.
  - Development: `--env-file .env.example -f compose.yml -f compose/overlays/development.yml`.
  - `musify up`: `--env-file .env.example -f compose.yml -f compose/overlays/local-build.yml -f compose/overlays/connected-development.yml -f compose/overlays/wsl.yml --profile remote`.
  - Production: `--env-file .env.prod.example --env-file tests/required-secrets.env.example -f compose.yml -f compose/overlays/production.yml`.
- After changing a script, run its test. They use fakes and never touch the running stack; the command is at the top of each file.
  - `scripts/zitadel-init.sh`: `tests/zitadel-init.sh`.
  - `scripts/musify.ps1`, `tunnel.ps1`, `stack-lib.ps1`: `tests/musify.test.mjs`.
  - `scripts/lan-forward.mjs`: `tests/lan-forward.test.mjs`.
- After changing `config/edge/`, run `nginx -t` on it in a throwaway container.
- Update the README when image names, ports, env variables, init job behavior, health checks, or rollout order change.
- Never say a deployment succeeded until the images, init jobs, migrations, health, and public routing are checked.

## Version control

- No AI `Co-Authored-By` trailer or other AI attribution in commits or pull requests.
- Commit messages in English, one logical change per commit.
- Never bypass hooks or verification (`--no-verify`).
- Touch only files that belong to the task. Leave unrelated modified files unstaged.
