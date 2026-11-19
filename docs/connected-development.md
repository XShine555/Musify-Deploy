# Connected development stack

This stack builds the independent SvelteKit client from the sibling `WebApp` repository and reuses Musify's existing PostgreSQL database, RabbitMQ virtual host, S3 bucket and Zitadel Web client. It does not create another identity instance, reset volumes or regenerate the existing client secret. Runtime credentials live only in the ignored `.env`; `WEB_APP_SESSION_SECRET` is a separate random session key for this client.

## Local startup

Start SharedServices first. Then run the commands from the Deploy repository root:

```powershell
docker compose --env-file .env -f compose.yml -f compose/overlays/connected-development.yml -f compose/overlays/web-app.yml --profile apps up -d --build musify-api worker musify-gateway musify-web-player musify-development-edge
```

The explicit service list avoids the administrative `zitadel-init` job. Existing credentials and registrations are reused. Database migrations remain idempotent and keys are retained in the ignored `keys/` directory. The connected overlay uses the shared `infra-net` network and the project's actual RabbitMQ virtual host.

| Address                                 | Purpose                                                                              |
| --------------------------------------- | ------------------------------------------------------------------------------------ |
| `http://localhost:3000`                 | Connected replacement client; remote mode authenticates on the public origin         |
| `http://localhost:5111/config/playback` | Local API readiness/public playback configuration                                    |
| `http://localhost:8081/health`          | Local audio gateway health                                                           |
| `http://localhost:8088/auth`            | Restricted development reverse proxy                                                 |
| `http://127.0.0.1:5184`                 | Existing illustrative development preview, separate from the connected Docker client |

`AUTH_ALLOW_INSECURE_HTTP=true` explicitly permits the existing local HTTP issuer in the compiled development image. HTTPS remains required when this setting is absent or false. SvelteKit's external redirects are restricted to the configured issuer origin for login and logout. The client still checks PKCE, state, nonce, callback origin and encrypted HttpOnly sessions.

## Remote access

> Security: a Quick Tunnel URL is public and unauthenticated; anyone who has it reaches the development stack. Share it only briefly, stop the `remote` profile when done, and prefer a named tunnel behind Cloudflare Access for anything longer. The sync script uses the instance-admin PAT on purpose (it changes the shared instance's issuer and Login V2 URLs); run it only against a development SharedServices.

The `remote` profile runs a Cloudflare Quick Tunnel to `musify-development-edge:8080`. The edge only routes the application, public OIDC/login endpoints, signed transfers under the Musify bucket, and ticket-protected audio. It rejects administrative identity routes, the identity console, unsigned storage requests and bucket listings. PostgreSQL, RabbitMQ, Jaeger, filer and raw backend routes are not public proxy destinations. Sensitive query strings are not written to access logs. The proxy accepts 64 KB upstream response headers and 64 KB individual request headers to support the encrypted session cookie chunks during the OIDC callback and subsequent authenticated requests. A default 4 KB upstream header buffer caused a real login callback to return 502; keep these limits when changing the proxy. Published Docker ports remain bound to loopback.

Remote mode registers the tunnel's public origin on the existing Musify Web OIDC application and configures Zitadel's issuer/login URLs to use that HTTPS origin. The client, API issuer metadata, S3 signing endpoint and stream origin use the same reachable origin. Existing local callbacks remain registered. The worker uses its private S3 endpoint for processing operations. Do not rewrite a signed storage path/Host.

```powershell
docker compose --env-file .env -f compose.yml -f compose/overlays/connected-development.yml -f compose/overlays/web-app.yml --profile apps --profile remote up -d --no-deps musify-development-tunnel
docker logs musify-development-tunnel
```

Synchronize the running tunnel after startup or a hostname change. Pass the location of the existing shared SharedServices checkout:

```powershell
.\scripts\sync-remote-development.ps1 -InfrastructurePath 'C:\path\to\SharedServices'
```

The script reads the latest hostname from the running connector, updates only the existing Musify Web application's callbacks and the instance Login V2 URL, and applies `compose/overlays/remote-identity.yml` to the existing `infra-dev` project. Its database, master key, users, volumes and clients remain intact. Administrative requests use loopback and the existing PAT files without printing or copying them. Existing client IDs/secrets and session credentials remain unchanged. The script removes its previous ephemeral callback when the hostname rotates, preserves local callbacks, checks HTTPS discovery, rebuilds Musify's own services and reloads the proxy to refresh container addresses. Re-running it with the current hostname has been verified.

The instance issuer change also affects other projects sharing this development identity provider. Their old issuer configurations must be synchronized before those clients are used; no other project client or user was edited by this operation. This overlay is for this shared development instance, not a separate production deployment.

Object transfers accept either S3 presigned query authentication or the backend SDK's AWS4 authorization header for GET/HEAD/PUT. SeaweedFS validates the signature; unsigned and forged requests are rejected. This allows the API to verify upload metadata with signed HEAD while bucket listings remain blocked.

The generated URL is runtime state in ignored `.env.remote-url`. Quick Tunnel hostnames change when the connector starts again; the matching origin/issuer/registrations must be synchronized after a change. Quick Tunnel names are assigned randomly by Cloudflare and cannot be chosen. Restarting the connector replaces an unsuitable name, but does not provide a stable branded address. A persistent branded hostname requires a named tunnel configured with a Cloudflare account and a controlled domain. Always run the synchronization script after rotating the connector before sharing the new link. Quick Tunnels have no uptime guarantee, and this edge caps requests at 100 MB. See [Cloudflare Quick Tunnels](https://developers.cloudflare.com/tunnel/get-started/quick-tunnels/) and [Zitadel external access](https://zitadel.com/docs/self-hosting/manage/custom-domain).

Stop only the remote connector without deleting data or stopping the shared infrastructure:

```powershell
docker stop musify-development-tunnel
```

## Verification and current boundaries

On 2026-10-09 the shared infrastructure, API, worker, gateway and replacement client started successfully. The database was already current; migrations did not reset it. API public configuration, gateway health, frontend health and discovery returned 200. Real local login reached the existing Zitadel Login V2 username page with the registered callback accepted. No user password was entered: token exchange, refresh and authenticated operations are still separate verification gates.

After the user's explicit administrative authorization, the public issuer and Login V2 URL were configured and the existing Web callback was extended. Real Chrome checks reach login and registration on the public HTTPS origin with all four OIDC flow cookies Secure and HttpOnly. The existing client secret authenticates successfully against real token introspection with an inactive probe token; no user session is created by that check. Signed SDK HEAD reaches real storage for a missing probe object, while unsigned and cryptographically forged requests return 403. No storage object was written. The native access page returns 200, anonymous BFF/audio access returns 401, and console/management/bucket-list routes remain blocked.

Initial automatic approval blocks were resolved by verifying the restricted tunnel destination and obtaining explicit user authorization for administrative identity configuration. A proposed backup of the entire environment was rejected; it was replaced with a backup containing only public origin/HTTPS settings. No credentials were duplicated. Full authorization-code exchange, refresh, authenticated catalog operations and end-to-end upload/processing still require a real user sign-in; these are not claimed as tested without one.

The worker logs also contain failures resolving legacy scheduled job types from the existing database. No jobs or database records were deleted to suppress them. New-upload end-to-end processing requires an authenticated upload test before it can be declared verified.

### Real login regression check

On 2026-10-09 a real administrative sign-in reproduced `upstream sent too big header` at `/auth/callback`. After increasing the proxy header buffers, the callback returned 303 and the browser received two Secure, HttpOnly encrypted session chunks. The connector was rotated and the new issuer, Login V2 URLs and callbacks were synchronized.

That check also exposed a separate backend/schema mismatch: this checkout's backend migrations end at `20260923203135_AddTrackIsExplicit`, but the shared database includes migrations through `20260925001154_AddTrackCoauthors`. Its later migrations deliberately removed `Mixes.Title`, `Mixes.Subtitle` and the track download/retry fields. The existing MusifyM reference backend matches those migrations, but its Docker build fails with NU1902/NU1903 because SixLabors.ImageSharp 2.1.13 is vulnerable and warnings are treated as errors. The attempted replacement was not deployed and its temporary build-context override was removed. The original running backend remains; authenticated Home currently returns 500 because its model expects removed columns. Resolve and verify the dependency update in the authoritative compatible backend before switching the connected deployment. Do not suppress the audit failures or roll the database back. No database rollback, migration or manual schema change was performed for this correction. End-to-end upload and processing remain separate checks.

### Compatible backend selection and ImageSharp licensing

The connected overlay supports `CONNECTED_BACKEND_CONTEXT` in the ignored `.env`. It selects the source tree used by API, worker, gateway and migrator together; the default is `../Backend`. The current setting points to the existing MusifyM reference backend, whose migrations match the shared database. `web-app` continues to build only the independent `web-app/` source. This prepares the replacement; it does not deploy an image until the dependency build succeeds. No migrations or user functional checks were requested for this continuation.

ImageSharp 2.1.13 has an Apache-2.0 license but fails the dependency audit. Patched ImageSharp 3.2.0 and 4.x use the Six Labors Split License and require an issued license key for direct dependencies at build time. Free eligibility must be confirmed; an issued Community key is still required. Do not silently purchase a license, assume eligibility, disable license checks or suppress the vulnerability audit. License keys must stay private and must not be copied into an image or committed. The user's license preference is pending before the image-processing dependency can be replaced or updated.

Sources: [ImageSharp licensing and key requirements](https://docs.sixlabors.com/articles/imagesharp/index.html), [ImageSharp 3.2.0 license](https://github.com/SixLabors/ImageSharp/blob/v3.2.0/LICENSE).

### Temporary development deployment with the existing ImageSharp version

The user requested rebuilding and deploying now while deferring the image-library decision. Connected development therefore uses `Api.ConnectedDevelopment.Dockerfile` and `Worker.ConnectedDevelopment.Dockerfile` in `docker/connected-development/`, with ImageSharp 2.1.13 unchanged. Restore and publish pass `WarningsNotAsErrors=NU1902%3BNU1903`: NuGet auditing remains enabled and reports the known moderate/high-severity vulnerabilities, while those two codes do not fail this temporary development build. Other warnings remain subject to the backend's original policy. The original backend Dockerfiles and package references are untouched; production builds must not use these development Dockerfiles. Replace this exception once a corrected image-library dependency is selected and licensed.

`CONNECTED_DOCKERFILE_ROOT` in the ignored environment points to this checkout's `` directory when `CONNECTED_BACKEND_CONTEXT` points to the external compatible source tree. Its fallback `../Deploy` supports the default local backend context. No library license was purchased or changed, no URL was rotated, and no database migration or rollback was performed. Functional login, Home, upload and playback validation is left to the user as requested.

The temporary rebuild completed successfully on 2026-10-09: API, worker, gateway and independent frontend images were built and their containers recreated. Nginx configuration validation and reload succeeded. Functional validation was not run, as requested.

### Home 502 after compatible backend deployment

The authenticated root page returned 502 because the new `/mixes` response provides `kind` (`Discovery` or `Daily`) instead of `title` and `subtitle`. All four Home API requests returned 200; the frontend mapper rejected the removed fields. The frontend contract was regenerated from the deployed loopback OpenAPI document. Home now labels mixes by their explicit kind, leaves the unavailable subtitle empty and keeps real tracks and artwork.

Regenerating the contract also required normalizing playlist path parameters to `id`, consuming direct search track/album responses, updating playlist metadata fields and its separate picture endpoint, and using the existing album track-association endpoint with `trackIds`. Upload still requires and validates a cover; its validated reservation type reflects those non-null fields. The current backend has no global playlist GET/search endpoint, so mixed discovery search leaves that collection empty instead of querying a removed endpoint. These follow-on operations require user functional checks; schema/type validation does not assert their behavior.

After redeploying the frontend, the isolated real sign-in reproduced callback 303 and authenticated root 200 with the Home rendered. Type checking reported zero errors/warnings, formatting validation passed, and the Docker production build succeeded. No upload, mutation or playback functional checks were run.
