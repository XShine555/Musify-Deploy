# Bootstrap jobs and applications

The applications (`musify-api`, `musify-worker`, `musify-gateway`, `musify-web-player`) sit behind the `apps` profile, so a plain `up` runs only the one-shot jobs below. That is the usual development setup, with the apps running from the IDE.

## One-shot jobs

| Job | Does |
| --- | --- |
| `wait-for-postgres` | Waits for the VPS Services Postgres. A `depends_on` cannot do it across Compose files. |
| `keys-init` | Generates the RS256 stream-ticket key pair in `./keys` if it is missing, and lets group `1654`, the non-root user of the .NET images, read the private key. |
| `migrate` | Applies the EF Core migrations from the Backend migrator image. |
| `seaweedfs-init` | Creates Musify's bucket with Musify's own S3 identity. |
| `zitadel-init` | `scripts/zitadel-init.sh`. Turns on "Assert Roles on Authentication" for the Musify project and creates its `administrator` role. Registers Musify's OIDC apps in its Zitadel project with Musify's project-scoped PAT, or completes the existing ones: adds the callback URLs they lack, and sets their role assertion and dev mode. Then writes `AUTH_CLIENT_ID`, `AUTH_AUDIENCE`, `WEB_CLIENT_ID`, `WEB_CLIENT_SECRET` and `NATIVE_CLIENT_ID` into the env file. |

- All jobs are idempotent: rerunning reuses what exists by name, and `migrate` is a no-op once the schema is current.
- `zitadel-init` stops with an error at the first answer it does not expect, when no env file is mounted, and when the file still has a `CHANGE_ME`. It writes the file once, at the end, so a failure leaves it as it was.
- After changing `PUBLIC_WEB_URL` or `PUBLIC_API_URL`, run `zitadel-init` again to register the new callbacks. It keeps the old ones: remove them in the Zitadel console when the old domain is no longer yours.
- `musify-api` and `musify-worker` wait for `migrate`; `musify-api` and `musify-gateway` wait for `keys-init`; `musify-web-player` waits until `musify-api` is healthy.
- Compose interpolates `${AUTH_CLIENT_ID}` once, when a command starts, so apps started in the same `up` as `zitadel-init` would get the empty value. That is why starting the apps is a second command, after the env file has real values.
