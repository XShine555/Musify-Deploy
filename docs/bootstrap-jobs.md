# Bootstrap jobs and applications

The applications (`musify-api`, `worker`, `musify-gateway`, `musify-web-player`) sit behind the `apps` profile, so a plain `up` runs only the one-shot jobs below. That is the usual development setup, with the apps running from the IDE.

## One-shot jobs

| Job | Does |
| --- | --- |
| `wait-for-postgres` | Waits for the VPS Services Postgres. A `depends_on` cannot do it across Compose files. |
| `keys-init` | Generates the RS256 stream-ticket key pair in `./keys` if it is missing. |
| `migrate` | Applies the EF Core migrations from the Backend migrator image. |
| `seaweedfs-init` | Creates Musify's bucket with Musify's own S3 identity. |
| `zitadel-init` | Turns on "Assert Roles on Authentication" for the Musify project, creates its `administrator` role, and turns on role assertion in the tokens of every app. Registers Musify's OIDC apps in its Zitadel project (or reuses them) with Musify's project-scoped PAT, then writes `AUTH_CLIENT_ID`, `AUTH_AUDIENCE`, `WEB_CLIENT_ID`, `WEB_CLIENT_SECRET` and `NATIVE_CLIENT_ID` into the env file. |

- All jobs are idempotent: rerunning reuses what exists by name, and `migrate` is a no-op once the schema is current.
- `api` and `worker` wait for `migrate`; `api` and `gateway` wait for `keys-init`.
- Compose interpolates `${AUTH_CLIENT_ID}` once, when a command starts, so apps started in the same `up` as `zitadel-init` would get the empty value. That is why starting the apps is a second command, after the env file has real values.
