# Quick start

One command per mode. The scripts start VPS Services (Postgres, Zitadel, SeaweedFS, RabbitMQ, Jaeger) if it is not running, build Musify from the sibling checkouts and start the API, worker, gateway, WebApp and the restricted development edge.

```powershell
.\musify.cmd up            # local: this computer only
.\musify.cmd up lan        # the local network, for example Native on a phone
.\musify.cmd up tunnel     # the internet, through a Cloudflare Quick Tunnel
.\musify.cmd status        # mode, containers and addresses
.\musify.cmd logs api      # follow logs (omit the service for all of them)
.\musify.cmd down          # stop Musify (add -Infra to stop VPS Services too)
```

`musify.cmd` runs `scripts/musify.ps1` (Windows PowerShell 5.1 or later). Switching mode is just another `up`: it undoes what the previous mode changed. `-NoBuild` skips rebuilding the images.

## Requirements

- Docker reachable as `docker`. With Docker Engine inside WSL, run `scripts\windows\install-docker-shim.ps1` once: it writes `docker.cmd` into `%LOCALAPPDATA%\DockerWsl\bin`, adds that folder to the user PATH and forwards every call to the WSL distribution. Open a new terminal afterwards. `musify.cmd` also keeps the distribution running while Docker is in use.
- Node.js on Windows, only for `lan`.
- `Deploy\.env` created from `.env.example`, and `VPS Services\.env` created from its own `.env.example`. `INFRA_DIR` in `.env` is the VPS Services checkout relative to this folder (default `../VPS Services`).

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

Adds `compose/overlays/lan.yml` and starts `scripts/lan-forward.mjs`, a small Node forwarder bound only to this computer's LAN address (detected from the default route, or pass `-LanAddress 192.168.1.50`). It exposes the API (`5111`), the gateway (`8081`), the identity provider (`8080`) and its login (`3900`), rewriting `host.docker.internal` to the LAN address, which is also added to the identity provider's trusted domains. The API accepts tokens issued for that address (`Authentication:AdditionalIssuerAddresses`). In Native, point the API and issuer at `http://<LAN address>:5111` and `http://<LAN address>:8080`. The first run may ask Windows Firewall to allow `node.exe`. The forwarder logs to `.lan-forward.log` and stops with `down`.

### tunnel

Starts the `musify-development-tunnel` Cloudflare container (the `remote` profile of `compose/overlays/connected-development.yml`) and `scripts/tunnel.ps1`, which registers the tunnel origin on the Musify Web OIDC application, points the shared identity provider's issuer and Login V2 URL at it, and recreates Musify's services with HTTPS public URLs. The address is printed at the end and kept in `.env.remote-url`.

- The address is public and unauthenticated, and it changes on every start. Run `down` when finished: it removes the tunnel and restores the identity provider's own addresses.
- The issuer change affects every project that shares the development identity provider. Use it against a development VPS Services only. See [connected-development.md](connected-development.md).

## What the scripts keep

| File | Content |
|---|---|
| `.env` | Your configuration. Never modified by the scripts. |
| `.env.stack` | Overrides for the running mode (LAN address, tunnel URLs). Generated and removed by `down`. |
| `.env.remote-url` | The last tunnel origin, so the next run can replace its callbacks. |
| `.lan-forward.*` | Forwarder process id and logs. |

On a first run, when `.env` has no `AUTH_CLIENT_ID` and `WEB_CLIENT_ID` yet, `up` runs the bootstrap jobs first (see [bootstrap-jobs.md](bootstrap-jobs.md)); they write those values into `.env`.
