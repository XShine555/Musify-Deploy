# Production

Musify runs no nginx of its own: the VPS Services edge owns ports 80 and 443 and proxies to Musify's containers over `infra-net`. Nothing in this stack publishes a port.

## Order

1. Bring up VPS Services with its `.env.prod`. It creates `infra-net` and `infra-storage`.
2. Register Musify there: copy `config/vps-services/musify.env.example` to VPS Services' `projects/musify.env`, fill it in and run its `up` again.
3. Bring up the VPS Services edge, then copy `config/edge/musify.conf.example` to its `edge/vhosts.d/musify.conf`, set the hostnames and certificate, and reload. VPS Services serves auth and s3 itself; Musify's web, api and stream hostnames are independent and need not share a root domain.
4. Create Musify's `.env.prod`: `cp .env.prod.example .env.prod`, replace every `*.example.com` with the domains in the vhost and the `CHANGE_ME` image tags, and fill in every empty secret with a random value (`openssl rand -hex 24`), then `chmod 600 .env.prod`. Leave `AUTH_*` and `WEB_CLIENT_*` empty: `zitadel-init` writes them. Compose refuses to start while a secret is empty.
5. Run (Docker Engine 25 and Compose 2.30 or later):

```sh
docker compose --env-file .env.prod -f compose.yml -f compose/overlays/production.yml up --abort-on-container-failure
docker compose --env-file .env.prod -f compose.yml -f compose/overlays/production.yml --profile apps pull
docker compose --env-file .env.prod -f compose.yml -f compose/overlays/production.yml --profile apps up -d
```

The first command runs the bootstrap jobs in the foreground and fails if one of them fails: do not go on until it succeeds. They reach Zitadel and SeaweedFS on their internal addresses. Then the images are pulled and the applications start with the client ids the bootstrap produced.

The limits per client in the vhost (`limit_req`, `limit_conn`) are a starting point: if the access log shows `429` for real users, raise them there.

## Updates

1. Write down the current image tags, and back up the database (below). A migration may not be reversible.
2. Set the new immutable image tags in `.env.prod`.
3. Run the three commands above. If a public URL changed, the first one also registers its callbacks.

When a deployment from before `infra-storage` is updated, VPS Services goes first (its `docs/operations.md`) and the three commands follow at once: in between, audio does not play. Update this repository before the Backend images, whose non-root user needs the key permissions that `keys-init` sets.

Never build production images from a developer checkout. There is no deployment workflow yet; when one exists it must deploy immutable images built by Backend and WebApp, keep `.env.prod` on the server and out of source control, and use publishing credentials configured outside the repository.

## Going back

If the new version did not run any new migration, or its migrations are compatible with the previous one, set the previous tags in `.env.prod` and run the last two commands. The migrator only goes forward. Otherwise restore the database too, which loses what was written since the backup:

```sh
# Before the update
docker exec infra-postgres pg_dump -U postgres -Fc musify_db > musify_db.dump

# To go back, with the previous tags already in .env.prod
docker compose --env-file .env.prod -f compose.yml -f compose/overlays/production.yml --profile apps down
docker exec -i infra-postgres pg_restore -U postgres --clean --create -d postgres < musify_db.dump
docker compose --env-file .env.prod -f compose.yml -f compose/overlays/production.yml --profile apps up -d
```

`postgres` is the superuser of VPS Services (`POSTGRES_USER` in its `.env.prod`). Its `scripts/backup.sh` covers the complete server, uploaded files included: run it regularly, and before an update that changes how files are stored.

## Keys and secrets

`.env.prod` and `keys/` exist only on the server. Keep a copy of both outside it, encrypted (a password manager, for example) and apart from the database backups.

- **Stream-ticket keys** (`keys/`): losing them is not serious. To rotate them, move both files away and run the three commands with `up -d --force-recreate musify-api musify-gateway` as the last one. Audio already playing has to ask for a new ticket.
- **WebApp client secret**: empty `WEB_CLIENT_SECRET` in `.env.prod` and run the three commands. `zitadel-init` generates a new one.
- **Session secret** (`WEB_APP_SESSION_SECRET`): change it and run the last command. Everyone has to sign in again.
- **Database, broker and storage**: change the value in VPS Services' `projects/musify.env` and in `.env.prod`, run VPS Services' `up` (with `--force-recreate seaweedfs` for the S3 keys, which are read when it starts), then the last command here.
