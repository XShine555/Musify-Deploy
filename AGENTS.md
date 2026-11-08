# Deploy repository rules

These rules apply to the independent Deploy repository.

For user-facing conversation language, follow [CHAT.md](CHAT.md). This file is
the canonical deployment and infrastructure policy for Deploy and for all
Backend and WebApp services. Backend and WebApp agents must follow it whenever
their work affects runtime configuration, container images, or deployment
contracts.

## Language, quality, and scope

- Write deployment documentation, comments, configuration text, scripts,
  diagnostics, and logs in English. Use clear, consistent names for services,
  containers, variables, files, and directories; follow each tool's official
  conventions unless this repository explicitly defines an exception.
- Use PascalCase for project-owned directory names, file names, deployment
  routes, and every route segment. Keep lowercase file extensions. Preserve
  exact names required by a tool or host (for example `.gitignore`,
  `AGENTS.md`, and `README.md`); document any other required exception. Do not
  rename external service or API contracts unilaterally.
- Keep configuration readable and separated by responsibility. Prefer the
  simplest stable, standard solution; avoid unnecessary duplication,
  monolithic Compose files, long scripts, and unjustified infrastructure.
- Give every service one clear responsibility. Do not add services, proxies,
  orchestrators, dependencies, or custom automation without a technical need.
- Make infrastructure changes only when they relate to the requested work.

## Development and production environments

- Maintain two explicit modes: Development and Production. Each must have a
  clear, predictable selection mechanism and documented startup and shutdown
  procedures. Do not infer the active environment from scattered checks.
- Share a common Compose base and use explicit overlays, profiles, environment
  files, or equivalent supported mechanisms for environment-specific values.
  Keep Development and Production data, credentials, ports, and unsafe
  settings separate.
- Development should minimize setup steps, support useful logs and hot reload
  where appropriate, and preserve data across normal restarts. Provide safe
  local defaults without requiring external services when reasonable; clearly
  document required external dependencies.
- Production must not enable development tools, source mounts, debug settings,
  or development-only services. Use secure defaults and reproducible release
  inputs.
- Aim for one documented Compose command per environment to start the required
  services. Prefer Compose profiles and overlays over custom wrappers. Split
  commands only when the documented bootstrap order, security, or an external
  prerequisite requires it; explain that dependency and keep the remaining
  startup process simple.
- Name project-owned Compose files and their parent directories in PascalCase.
  If the base file is named `Compose.yml`, every command must pass it explicitly
  with `-f Compose.yml`; do not rely on Docker Compose's lowercase default-file
  discovery.

## Docker and Compose

- Docker Compose is the default way to run and deploy Musify services. Keep
  service configuration declarative and use official Compose features before
  writing custom scripts.
- Declare the services owned by this deployment, their networks, configuration,
  volumes, and dependencies. Use service DNS names for container-to-container
  communication, not fixed IPs. Publish host ports only when host access is
  required; keep internal services on private networks.
- Use health checks when they are needed to determine readiness. A running
  container is not necessarily ready. Configure startup dependencies against
  the appropriate health or successful-completion condition, while documenting
  dependencies owned by another Compose project.
- Keep builds reproducible and portable. Avoid absolute paths, machine-specific
  assumptions, and hidden local state. Use `.dockerignore`, copy only required
  files into images, use build cache effectively, and prefer multi-stage builds
  where they improve the production image without making maintenance harder.
- Pin base images and deployment images to controlled versions or immutable
  digests for releases. Use trusted official or vendor images, update them
  deliberately, and avoid installing unnecessary packages.

## Configuration, credentials, and security

- Keep non-sensitive defaults and documented variable names in
  `.env.example`-style templates. Keep actual development and production values
  outside version control; exclude secret files, keys, and credentials with
  `.gitignore` and the appropriate secret-management mechanism.
- Use separate protected configuration or secret stores for Production. Never
  place credentials in source, image layers, command output, or logs. Do not
  use insecure production fallbacks for required secrets.
- Validate required configuration at startup and fail clearly when a critical
  value is missing or invalid. Keep variable names descriptive and avoid
  duplicate or unused settings.
- Apply least privilege to containers, processes, file permissions, volumes,
  and networks. Run as non-root when supported. Do not expose databases,
  internal APIs, or administrative interfaces publicly unless explicitly
  required and protected. Use HTTPS at public boundaries.
- Do not disable authentication, authorization, TLS, or other controls merely
  to simplify deployment. Preserve external network and reverse-proxy contracts
  until coordinated changes are made with their owners.

## Data, service communication, and operations

- Store data that must survive container recreation in named volumes or another
  appropriate persistent store. Mark temporary data explicitly and keep
  Development and Production datasets separate.
- Never remove persistent volumes during normal update, restart, or shutdown
  procedures. Do not run destructive migrations or data operations
  automatically without appropriate safeguards. Document production backup
  and restore procedures and make them verifiable.
- Prefer internal service communication over published ports. Separate
  internal and externally reachable networks when it improves security. Add a
  reverse proxy or gateway only where the project needs one, and configure it
  according to security and performance best practices.
- Use standard container logging with useful context and appropriate levels.
  Development may be more verbose; Production must avoid sensitive or excessive
  detail. Add health and monitoring mechanisms when useful, without
  overbuilding observability for current needs.
- Configure appropriate restart policies, resource limits or reservations
  where justified, graceful signal handling, and orderly shutdown. Keep
  container changes declarative; do not depend on manual edits to running
  containers.

## Reproducibility, releases, and verification

- Automate repeatable work when it reduces operational steps. Keep scripts
  small, single-purpose, and explicit about failures. Do not hide errors or
  report success after a failed prerequisite.
- Use the same build inputs and procedures in CI/CD as locally where possible.
  Keep application image versions independently selectable and record the
  deployed combination. Document update and rollback steps when the service's
  criticality requires them.
- Before considering a deployment configuration change complete, validate the
  effective Compose model for each affected environment, image references,
  variables, ports, volumes, and dependency conditions. When the environment is
  available, verify startup, inter-service communication, health, logs,
  persistence, and recreation from a clean checkout. State clearly which
  checks could not be performed; do not claim an unverified deployment.
- Keep README instructions aligned with the actual configuration. Document
  prerequisites, environment setup, start/stop/rebuild/log commands, persistent
  data, migrations, and useful recovery steps so a new developer can follow the
  documented process from a clean checkout.
- Keep the default approach simple: use Docker Compose while it meets the
  project's needs. Prefer mature, widely documented tools and avoid
  over-engineering. Simplicity must not weaken Production security or
  stability.

## Ownership and boundaries

- Own Compose files, environment templates, deployment workflows, bootstrap jobs, release selection, and deployment documentation.
- Consume published images from Backend and WebApp. The normal development and production Compose files must not build from their source trees or require sibling checkouts.
- Keep any source-build override clearly named and limited to local development or the temporary migration window.
- Treat SharedServices as a prerequisite that owns PostgreSQL, Zitadel, SeaweedFS, RabbitMQ, Jaeger, the shared Docker network, and the public edge.

## Deployment order

1. Confirm SharedServices and `infra-net` are ready.
2. Run Musify bootstrap jobs for stream-ticket keys, storage bucket, and OIDC configuration.
3. Apply the selected Backend migrator image and stop if it fails.
4. Start Backend API, worker, and streaming gateway.
5. Start WebApp after the API and OIDC settings are ready.

Keep application releases independently selectable with immutable image tags or digests. Record the chosen versions in the deployment environment or release configuration.

## Configuration and secrets

- Commit templates and non-sensitive defaults only. Never commit `.env`, production values, PATs, private keys, or session secrets.
- Configure each environment through its own secret store or protected environment file.
- Keep WebApp's session secret separate from Backend credentials and rotate it through the deployment process.
- Avoid paths that depend on where another repository happens to be cloned. Use explicit mounts or secret inputs for external files.
- Preserve the shared edge's service name and network contract until its configuration is migrated in coordination with SharedServices.

## Changes and verification

- Update the deployment README when image names, ports, environment variables, bootstrap behavior, health checks, or rollout order changes.
- Review the fully merged Compose model and image references after changing Compose files.
- Do not claim a deployment succeeded until the selected images, bootstrap jobs, migrations, service health, and public routing have been checked.
