# Connected development

Builds the WebApp from the sibling `WebApp` checkout and reuses Musify's existing database, RabbitMQ vhost, S3 bucket and Zitadel Web client. It creates no identity instance, resets no volume and regenerates no client secret. Credentials live only in the ignored `.env`; `WEB_APP_SESSION_SECRET` is a separate random key for this client.

## Start

`.\musify.cmd up` runs this flow (see [quick-start.md](quick-start.md)). To run it by hand, start VPS Services first, then from this repository:

```powershell
docker compose --env-file .env -f compose.yml -f compose/overlays/local-build.yml -f compose/overlays/connected-development.yml --profile apps up -d --build musify-api musify-worker musify-gateway musify-web-player musify-development-edge
```

With Docker Engine inside WSL, add `-f compose/overlays/wsl.yml`, which also publishes the development edge on the Docker bridge address.

Naming the services skips `zitadel-init` and `seaweedfs-init`; `musify up` runs them on a first run. Migrations are idempotent and keys are kept in `keys/`. The overlay joins `infra-net` (the gateway also `infra-storage`) and uses the project's real RabbitMQ vhost.

| Address | Purpose |
| --- | --- |
| `http://localhost:3000` | The connected client |
| `http://localhost:5111/config/playback` | API readiness and public playback configuration |
| `http://localhost:8081/health` | Audio gateway health |
| `http://localhost:8088/auth` | Restricted development proxy |
| `http://127.0.0.1:5184` | The illustrative preview, separate from this stack |

`AUTH_ALLOW_INSECURE_HTTP=true` allows the local HTTP issuer in the compiled development image. Without it HTTPS is required. The client still checks PKCE, state, nonce, callback origin and encrypted HttpOnly sessions.

`CONNECTED_BACKEND_CONTEXT` in `.env` selects the backend source used by the API, worker, gateway and migrator (default `../BackEnd`).

## Remote access

> A Quick Tunnel URL is public and unauthenticated: anyone with it reaches the development stack. Share it briefly, run `musify down` when done, and use a named tunnel behind Cloudflare Access for anything longer. `scripts/tunnel.ps1` uses the instance-admin PAT on purpose, because it changes the shared instance's issuer and Login V2 URLs: run it only against a development VPS Services.

The `remote` profile runs a Cloudflare Quick Tunnel to `musify-development-edge:8080`. Open it only with `musify up tunnel`, which first checks that no exposed secret has the template's value. Its container never restarts on its own.

- The edge routes only the application, the API under `/musify-api/` (for mobile clients, without its reference pages), public OIDC and login endpoints, signed storage transfers under Musify's bucket, and ticket-protected audio. It rejects administrative identity routes, the console, unsigned storage requests and bucket listings. Database, broker, tracing and filer are never proxied. Query strings, which carry credentials, are not logged, and published ports stay on loopback.
- It accepts 64 KB headers: the encrypted session cookie chunks of the OIDC callback overflow the 4 KB default (a real login returned 502). Keep these limits. Requests are capped at 100 MB.
- Storage accepts S3 presigned query authentication or the SDK's AWS4 header for GET, HEAD and PUT. SeaweedFS validates the signature. Do not rewrite a signed path or Host.
- Remote mode registers the tunnel origin on the existing Web OIDC application and sets Zitadel's issuer and login URLs to that HTTPS origin, so the client, API metadata, S3 signing and stream origin all use it. The worker keeps using the private S3 endpoint.

```powershell
.\musify.cmd up tunnel    # starts Musify, then runs scripts\tunnel.ps1 -Action Sync, which opens the tunnel
.\musify.cmd down         # runs scripts\tunnel.ps1 -Action Restore, which closes it, then stops Musify
```

- Quick Tunnel hostnames are random and change when the connector restarts, so run `up tunnel` again after every rotation and before sharing the link. A stable branded hostname needs a named tunnel with a Cloudflare account and a domain you control.
- `Sync` reads the hostname from the running connector, updates only the Musify Web application's callbacks (removing those of earlier tunnels and keeping the others) and the Login V2 URL, applies `compose/overlays/remote-identity.yml` to the existing `infra-dev` project, checks HTTPS discovery, rebuilds Musify's services with HTTPS public URLs (written to the generated `.env.stack`) and reloads the proxy. `Restore` closes the tunnel, starts the identity provider with its own configuration, always puts its own Login V2 URL back (`ZITADEL_LOGIN_BASE_URL` in VPS Services' `.env`) and removes the callbacks of every Quick Tunnel. It deletes the generated files only when all of that worked. `Sync` checks beforehand that `Restore` has what it needs, and runs it if any step fails. Existing databases, master key, users, volumes and clients stay intact, and PAT files are never printed or copied.
- The issuer change affects every project sharing the development identity provider: their issuer configuration must be synchronized before those clients are used.
- The generated URL is runtime state in the ignored `.env.remote-url`.

## Local network

`.\musify.cmd up lan` layers `compose/overlays/lan.yml` and `scripts/lan-forward.mjs`; see [quick-start.md](quick-start.md).

## Known issues

- The backend must match the shared database migrations. A mismatch (removed columns) makes authenticated Home return 500.
- The worker logs failures resolving legacy scheduled job types from the existing database. Nothing was deleted to hide them.
