# Production

Musify doesn't run its own nginx: the shared edge in VPS Services
(`edge/`) owns host ports 80/443, terminates TLS for every project's domains
and proxies to Musify's containers over `infra-net`. On a server with
domains:

1. Bring up the `VPS Services` repo first, with its own `.env.prod` filled
   in. It creates the `infra-net` network this stack joins.
2. Register Musify there: copy `config/vps-services/musify.env.example` to
   VPS Services' `projects/musify.env` (fill it in) and run its `up` again.
3. Bring up VPS Services' `edge/` (see its README), then copy
   `config/edge/musify.conf.example` to its `edge/vhosts.d/musify.conf`, set
   the hostnames and certificate, and reload. VPS Services serves auth and
   s3 itself; Musify's three hostnames (web, api, stream) are independent and
   don't need to share a root domain.
4. From this repository's root:

```sh
cp .env.prod.example .env.prod
```

Replace every `*.example.com` with your domains (they must match the
edge's vhosts) and every `CHANGE_ME` with a random value
(`openssl rand -hex 24`). `chmod 600 .env.prod`.

Then:

```sh
docker compose --env-file .env.prod -f compose.yml -f compose/overlays/production.yml up -d
docker compose --env-file .env.prod -f compose.yml -f compose/overlays/production.yml --profile apps pull
docker compose --env-file .env.prod -f compose.yml -f compose/overlays/production.yml --profile apps up -d
```

The first command starts Musify's bootstrap jobs (`zitadel-init` and
`seaweedfs-init` reach Zitadel/SeaweedFS through the public `auth.`/`s3.`
URLs, so the edge has to be serving them by then). The next command pulls the
selected published application images, then the final command starts the
applications with the OIDC client ids produced by bootstrap. For updates, set
the new immutable image tags in `.env.prod`, pull, and run the `up` command; do
not build production images from a developer checkout.

Nothing in this stack publishes a port; everything is reachable only on the
internal `infra-net` network, through the edge.

## Continuous deployment

There is no deployment workflow now. When one is added, make it deploy immutable
images built by Backend and WebApp, not source built from a developer checkout.
Keep the production `.env.prod` on the server and out of source
control. Configure repository destinations and image-publishing credentials
before switching the production workflow.
