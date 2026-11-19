# Production

Musify runs no nginx of its own: the VPS Services edge owns ports 80 and 443 and proxies to Musify's containers over `infra-net`. Nothing in this stack publishes a port.

## Order

1. Bring up VPS Services with its `.env.prod`. It creates `infra-net`.
2. Register Musify there: copy `config/vps-services/musify.env.example` to VPS Services' `projects/musify.env`, fill it in and run its `up` again.
3. Bring up the VPS Services edge, then copy `config/edge/musify.conf.example` to its `edge/vhosts.d/musify.conf`, set the hostnames and certificate, and reload. VPS Services serves auth and s3 itself; Musify's web, api and stream hostnames are independent and need not share a root domain.
4. Create Musify's `.env.prod`: `cp .env.prod.example .env.prod`, replace every `*.example.com` with the domains in the vhost and every `CHANGE_ME` with a random value (`openssl rand -hex 24`), then `chmod 600 .env.prod`.
5. Run:

```sh
docker compose --env-file .env.prod -f compose.yml -f compose/overlays/production.yml up -d
docker compose --env-file .env.prod -f compose.yml -f compose/overlays/production.yml --profile apps pull
docker compose --env-file .env.prod -f compose.yml -f compose/overlays/production.yml --profile apps up -d
```

The first command runs the bootstrap jobs (`zitadel-init` and `seaweedfs-init` reach Zitadel and SeaweedFS through their endpoints, so the edge must already serve them). Then the images are pulled and the applications start with the client ids the bootstrap produced.

## Updates

Set the new immutable image tags in `.env.prod`, pull and run the `up` command. Never build production images from a developer checkout. There is no deployment workflow yet; when one exists it must deploy immutable images built by Backend and WebApp, keep `.env.prod` on the server and out of source control, and use publishing credentials configured outside the repository.
