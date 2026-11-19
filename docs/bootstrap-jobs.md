# Bootstrap jobs and applications

The four applications (`musify-api`, `worker`, `musify-gateway`, `musify-web-player`) sit behind
the `apps` compose profile, so a plain `up` starts only the one-shot
bootstrap jobs, the usual development setup, with the apps running from the
IDE.

## The one-shot bootstrap jobs

Five bootstrap services in `compose.yml` run once and exit. Start them with the
base file and the chosen environment overlay:

| Service             | Does                                                                                                                                                                                              |
| ------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `wait-for-postgres` | Waits for VPS Services' Postgres to accept connections. Replaces an in-file health-check `depends_on`, which only works within the same compose file.                                          |
| `keys-init`         | Generates the RS256 stream-ticket key pair in `./keys`, if it is not there already.                                                                                                               |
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
