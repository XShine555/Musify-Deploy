# Quick start

One command per mode. The scripts start VPS Services (Postgres, Zitadel, SeaweedFS, RabbitMQ, Jaeger) if it is not running, build Musify from the sibling checkouts and start the API, worker, gateway, WebApp and the restricted development edge.

```powershell
.\musify.cmd up            # local: this computer only
.\musify.cmd up lan        # the local network, for example Native on a phone
.\musify.cmd up tunnel     # the internet, through a Cloudflare Quick Tunnel
.\musify.cmd status        # mode, containers and addresses
.\musify.cmd logs musify-api   # follow logs (omit the service for all of them)
.\musify.cmd down          # stop Musify (add -Infra to stop VPS Services too)
.\musify.cmd infra up      # start VPS Services, or apply the changes in its files
```

`musify.cmd` runs `scripts/musify.ps1` (Windows PowerShell 5.1 or later). Switching mode is just another `up`: it first undoes what the previous mode changed outside Musify (identity provider addresses, trusted LAN address, tunnel). `-NoBuild` skips rebuilding the images.

If `up` says that the infrastructure has no `infra-storage` network, its checkout is from before that change: update it, run `.\musify.cmd infra up` and then `up` again. Its data stays.

## Requirements

- Docker reachable as `docker`. With Docker Engine inside WSL, run `scripts\windows\install-docker-shim.ps1` once: it writes `docker.cmd` into `%LOCALAPPDATA%\DockerWsl\bin`, adds that folder to the user PATH and forwards every call to the WSL distribution. Open a new terminal afterwards. `musify.cmd` also keeps the distribution running while Docker is in use.
- Node.js on Windows, only for `lan`.
- `Deploy\.env` created from `.env.example`, and `VPS Services\.env` created from its own `.env.example`. `INFRA_DIR` in `.env` is the VPS Services checkout: an absolute Windows path, or one relative to this folder (default `../VPS Services`).
- Musify registered in VPS Services: `config\vps-services\musify.env.example` copied to its `projects\musify.env`, with the same passwords and S3 keys as `Deploy\.env`.

## Secrets before lan or tunnel

The templates hold public values, which is fine while everything stays on this computer. `up lan` and `up tunnel` let other devices in, so they refuse to start, naming the variable, while a secret that protects something they expose is empty or still has the template's value. `up` (local) does not check.

A service that already exists keeps its old password until it is changed there too: editing the env file alone breaks the connection, or changes nothing. Generate values with `node -e "console.log(require('crypto').randomBytes(24).toString('hex'))"`. In an older infrastructure checkout without a `projects` folder, the values of `projects\musify.env` are the `MUSIFY_*` ones of its `.env`.

| Secret | How to change it |
|---|---|
| `WEB_APP_SESSION_SECRET` in `Deploy\.env` | Change it (32 characters or more) and run `musify up`. Everyone has to sign in again. |
| `S3_SECRET_KEY` in `Deploy\.env` | Put the same new value in `S3_SECRET_KEY` of VPS Services' `projects\musify.env`. Storage reads it when it starts: recreate it (`up -d --force-recreate seaweedfs` with VPS Services' own compose files), then run `musify up`. |
| `S3_SECRET_KEY` in VPS Services' `.env` | The storage administrator, used by nobody else. Change it and recreate storage in the same way. |
| `ZITADEL_ADMIN_PASSWORD` in VPS Services' `.env` | Zitadel reads it only when the instance is created. Change the password of the `admin` user in the identity console first, then write the new one in `.env`, which is what the check looks at. |

These are not reachable through `lan` or `tunnel`, so they are not checked, but they should not keep the public value either:

| Secret | How to change it |
|---|---|
| `POSTGRES_PASSWORD`, `RABBITMQ_DEFAULT_PASS` in `Deploy\.env` | Put the same new values in `DB_PASSWORD` and `RABBITMQ_PASSWORD` of `projects\musify.env` and start VPS Services again: its `provision` job applies them. Then run `musify up`. |
| `POSTGRES_PASSWORD` in VPS Services' `.env` | Read only when the volume is created. Change it first with `docker exec -it infra-postgres psql -U postgres -c "\password"`, then in `.env`, and start VPS Services again. |
| `RABBITMQ_DEFAULT_PASS` in VPS Services' `.env` | The same, with `docker exec -it infra-rabbitmq rabbitmqctl change_password <user>`. |
| `ZITADEL_MASTERKEY` | Cannot be changed: the identity database is encrypted with it. Only a new instance can have another one. |

## Modes

### local

Everything binds to `127.0.0.1`.

| Address | Purpose |
|---|---|
| `http://localhost:3000` | WebApp |
| `http://localhost:5111/scalar/v1` | API reference |
| `http://localhost:8081/health` | Streaming gateway |
| `http://localhost:8088/auth` | Restricted development proxy |
| `http://host.docker.internal:8080/ui/console` | Identity console |

`host.docker.internal` must resolve to `127.0.0.1` in the Windows hosts file; see [development.md](development.md).

### lan

Adds `compose/overlays/lan.yml` and starts `scripts/lan-forward.mjs`, a small Node forwarder bound only to this computer's LAN address (detected from the default route, or pass `-LanAddress 192.168.1.50`). It exposes the API (`5111`), the gateway (`8081`), the identity provider (`8080`), its login (`3900`) and storage (`8333`), rewriting `host.docker.internal` to the LAN address, which is also added to the identity provider's trusted domains until `down` or the next `up`. Of the identity provider only the sign-in routes pass, the same ones as in the tunnel (no console or administration API), and of storage only signed transfers of Musify's bucket. The API accepts tokens issued for that address (`Authentication:AdditionalIssuerAddresses`). In Native, point the API and issuer at `http://<LAN address>:5111` and `http://<LAN address>:8080`. The first run may ask Windows Firewall to allow `node.exe`. The forwarder logs to `.lan-forward.log` and stops with `down`.

- Everything travels over plain HTTP, passwords and tokens included: use it only on a network you trust, never on a public or shared one.
- With a VPN or several network cards, check the address it prints and pass `-LanAddress` if it is not the right one.

### tunnel

Starts the `musify-development-tunnel` Cloudflare container (the `remote` profile of `compose/overlays/connected-development.yml`) and `scripts/tunnel.ps1`, which registers the tunnel origin on the Musify Web OIDC application, points the shared identity provider's issuer and Login V2 URL at it, and recreates Musify's services with HTTPS public URLs. The address is printed at the end and kept in `.env.remote-url`.

- The address is public and unauthenticated, and it changes on every start. Run `down` when finished: it removes the tunnel and restores the identity provider's own addresses.
- The tunnel never starts on its own: after a restart of the computer or a crash it stays closed until the next `up tunnel`. The identity provider still points at the closed address until `down` or `up`.
- If a step fails, the script closes the tunnel and restores the addresses itself. If even that fails, it says so and keeps `.env.stack`: run `down` again until it succeeds.
- The issuer change affects every project that shares the development identity provider. Use it against a development VPS Services only. See [connected-development.md](connected-development.md).

## What the scripts keep

| File | Content |
|---|---|
| `.env` | Your configuration. Only the `zitadel-init` job writes to it: the client ids, on a first run. |
| `.env.stack` | The running mode and its overrides (LAN address, tunnel URLs). `down` removes it once everything is undone. |
| `.env.remote-url` | The current tunnel address, removed together with `.env.stack`. |
| `.lan-forward.*` | Forwarder process id and logs. |

On a first run, when `.env` has no `AUTH_CLIENT_ID` and `WEB_CLIENT_ID` yet, `up` runs all the bootstrap jobs first (see [bootstrap-jobs.md](bootstrap-jobs.md)): keys, database schema, bucket and, last, the identity applications, whose ids are written into `.env`. If one fails, `up` stops there and the next `up` does them again.
