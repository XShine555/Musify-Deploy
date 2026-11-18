# Deploy repository rules

These rules apply to the independent Deploy repository. This file is the
canonical deployment and infrastructure policy for Deploy and for all Backend
and WebApp services. Backend and WebApp agents must follow it whenever their
work affects runtime configuration, container images, or deployment contracts.

## Ownership and boundaries

- Own Compose files, environment templates, deployment workflows, bootstrap jobs, release selection, and deployment documentation.
- Consume published images from Backend and WebApp. The normal development and production Compose files must not build from their source trees or require sibling checkouts.
- Keep any source-build override clearly named and limited to local development or the temporary migration window.
- Treat SharedServices as a prerequisite that owns PostgreSQL, Zitadel, SeaweedFS, RabbitMQ, Jaeger, the shared Docker network, and the public edge.

<!-- BEGIN shared:general (generated from Standards/agents/general.md; edit it there) -->
## General rules

These rules apply to every Musify repository and to every language. Language-specific details live in the language rules. Apply them to new and touched code; do not start repository-wide rewrites of existing files unless the task asks for it. Generated files keep their generator's layout and naming, and are never edited by hand.

### Language and written text

- Write all written text in English: code, identifiers, comments, documentation (`AGENTS.md`, README files, plans, guides), error messages, log messages, diagnostics, scripts, configuration text, and commit messages. An explicitly requested exception may use another language.
- Keep official framework, tool, and API contract names unchanged.
- User-facing copy follows the product's localization requirements. It never determines the language of technical text.
- The language of the chat is not regulated by these rules. The language used in a conversation does not change the language of what is written to the repository: do not introduce Spanish or mixed-language documentation, comments, or messages.
- Use the ASCII hyphen (`-`) instead of an em dash (Unicode U+2014) in documentation, comments, developer-facing text, and user-facing copy.

### Code quality and maintainability

- Keep code clean, readable, maintainable, and consistently formatted. Prefer clear, maintainable solutions over quick workarounds, and avoid unnecessary duplication and unjustified complexity.
- Apply the Single Responsibility Principle. Separate validation, data access, transformations, state changes, transport, and presentation into readable logical blocks and focused methods, modules, or components. Avoid classes, methods, and files that take on unrelated responsibilities, and layers that only forward calls.
- Create files, directories, and abstractions only for a real responsibility or reuse. Avoid empty scaffolding, one folder per class, catch-all directories, and duplicated models or DTOs.
- Use descriptive names for variables, methods, classes, and properties. Avoid ambiguous names such as `x`, `tmp`, `aux`, `obj`, `res`, `cfg`, or `val` when a more precise meaning exists.
- Boolean names express a condition (`isLoading`, `hasSession`, `canUpload`). Avoid unnecessary negation and names that leave the meaning of `true` unclear.
- Include units in names when ambiguity is possible (`timeoutMilliseconds`, `durationSeconds`, `sizeBytes`).
- Name significant limits, durations, and domain values. Avoid scattered magic numbers and repeated configuration strings, but do not extract trivial literals into constants unless that adds meaning.
- Avoid nested conditional expressions, excessive chaining, and operators that hide side effects or branching. Introduce intermediate variables when they explain an operation's meaning.
- Prefer early returns for validation and error cases to reduce nesting.
- Do not mutate arguments or shared data unless mutation is an explicit part of the function's responsibility.
- Handle errors at the appropriate layer and keep useful diagnostic information. Do not replace failures with empty data, and do not catch exceptions only to ignore them. Expected or recoverable failures need explicit recovery.
- Keep one consistent style across the repository. Introduce a different pattern only when there is a clear technical reason, and document that reason.
- Review both file boundaries and function responsibilities before completing a change. Refactor violations in the touched feature instead of repeating them. Existing violations are not a precedent for new code.
- Never commit secrets, signing keys, `.env` files, tokens, or real connection strings. Use placeholders in samples and documentation, and never log credentials.

### Data modeling

- Make required data non-nullable by default. Do not make a field nullable or optional merely because a different operation does not use it.
- Use `null` only for meaningful absence in the domain or lifecycle, such as a missing related entity, an unsuccessful lookup, or no current queue entry. Document the meaning when it is not obvious.
- Do not replace `null` with empty strings, empty ids, fake objects, arbitrary defaults, or null-forgiving assertions. An empty collection is valid only when it represents a real empty result; it is not a substitute for required input. Use a default value only when the default is defined behavior, such as starting without shuffle.
- Model distinct operations with specific typed payloads or discriminated unions; keep only genuinely shared metadata in a common envelope. Avoid one request type with many mutually exclusive optional fields, because it hides invariants and permits invalid combinations.
- For partial changes, distinguish unchanged from explicitly cleared with a specific change or operation model, not by making every property nullable.
- Reject missing or null required input at the boundary, and update generated client contracts when a model changes.
- Model finite, application-defined sets (operation types, visibility, states, modes, sources, placements, upload stages, and other discriminators) as enums in C# or unions of string literals in TypeScript, never as free strings or collections of allowed strings. Use one enum or union per concept, and do not reuse a generic one for unrelated concepts. Reserve strings for real text, identifiers, and externally open-ended values.
- Convert external text and wire values into those closed types at one clearly defined boundary, validate input from clients and external data (including undefined numeric values and invalid defaults), and preserve existing wire and persistence contracts when introducing them.
- Give grouped values a name and a type that can evolve (a `record` in C#, a named type in TypeScript) instead of positional tuples.
- Do not use optional parameters to hide cases, and do not make a parameter nullable when a plain value already expresses "none". Cancellation is always passed explicitly.

### Comments

- Write comments only when they are strictly necessary: a decision, constraint, workaround, or non-obvious reason that the code and its names cannot express. Do not write documentation comments by default.
- Never write a comment that narrates what the next line does. Comments do not replace blank-line separation or good names.

### Logging

- Log what matters for diagnosing the application, at the right level: `Debug` for development detail (request flow, state transitions), `Information` for expected significant events (sign-in, upload completed, playback session started), `Warning` for recoverable problems (a retry, a fallback, an ignored stale response, an authorization failure), and `Error` for failures that the user sees or that lose data, always with the exception.
- Use structured message templates with named placeholders, never string interpolation. Name the entity and its id in the message.
- Never log tokens, passwords, authorization codes, or other secrets.

### Blocks and formatting

Code must never be a dense sequence of statements without spacing. Formatters normalize whitespace but do not decide which statements belong together: whoever writes the code must write that separation, in every change, including small edits.

- Write one statement per line. Never join statements with `;` on one line.
- Inside a function, separate conceptual steps with one blank line: read inputs, validate, load data, check existence and ownership, change state, perform the external operation, save or publish, and build or return the result.
- Keep the statements of one step together. Do not put a blank line between every statement, and do not put a whole function in one block. Do not add meaningless intermediate variables just to imitate an example.
- Leave a blank line after the closing `}` of a block (`if`, loops, `try`, and so on) when another statement follows in the same scope. `else`, `catch`, `finally`, and the `while` of a `do` loop stay attached to their block.
- Separate a guard clause (an early `return` or `throw`) from the code it protects, and leave a blank line before the final `return` when it follows a different step. A function with only one step needs none.
- Use exactly one blank line between blocks. No consecutive blank lines, and no blank line right after `{` or right before `}`.
- Write long argument lists, conditions, object initializers, collection literals, and call chains across several lines, one argument or clause per line, when a line passes the line width of the language or when that makes the parts easier to read.
- Before finishing, reread every touched function as a whole and check its blocks. Passing the formatter or the linter does not mean the code is well organized.

### Types and files

- Keep one top-level type per file, named after the file. Independently meaningful records, DTOs, interfaces, and enums also have their own named files. Do not collect unrelated types in generic `Contracts` or `Models` files.
- Keep small, consumer-specific data shapes and component prop types beside their consumer.

### Asynchronous work

- Never block on asynchronous work (`.Result`, `.Wait()`, `.GetAwaiter().GetResult()`, or an equivalent).
- Every task or promise has an owner: it is awaited, returned, or deliberately observed with its failures handled. No fire-and-forget work with unobserved exceptions.
- Run independent operations in parallel when useful. Keep operations sequential when they depend on earlier results, permissions, or state changes.

### Tooling

- A rule that a tool can check is enforced by that tool (`.editorconfig`, analyzers, ESLint, Prettier). The text explains why and gives the example; the tool makes it stick.
- The shared configuration files carry the header "Generated from Standards. Edit it there." Do not edit them in a project repository; change `Standards` and run its sync script.
- Line endings are LF in every repository, enforced by `.gitattributes` (`* text=auto eol=lf`) and `end_of_line = lf` in `.editorconfig`.
<!-- END shared:general -->

## Naming, quality, and scope

- Use clear, consistent names for services, containers, variables, files, and
  directories; follow each tool's official conventions unless this repository
  explicitly defines an exception.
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

## Deployment changes and verification

- Run `bash Scripts/verify.sh` before finishing a change. CI (Gitea Actions, `.gitea/workflows/ci.yml`) runs the same script on every push to `master` and on every pull request. It checks out Standards into `_standards` using the `MUSIFY_IC_STANDARDS_TOKEN` secret (a token with read access to the Standards repository, needed because the repository is private); without the secret the sync check is skipped with a message and the rest still runs.
- The script runs, in order, and reports every failed step at the end: `sync.mjs --check` for this repository; and `docker compose config -q` for the development (`.Env.Example` with `Compose/Overlays/Development.yml`) and production (`.Env.Prod.Example` with `Compose/Overlays/Production.yml`) models with the `apps` profile. Without Docker locally the Compose steps are skipped with a message; this is a syntax and interpolation check, not a deployment check.
- After a change in `Standards`, run `node ../Standards/scripts/sync.mjs` (without `--check`) to update the generated files.
- Update the deployment README when image names, ports, environment variables, bootstrap behavior, health checks, or rollout order changes.
- Review the fully merged Compose model and image references after changing Compose files.
- Do not claim a deployment succeeded until the selected images, bootstrap jobs, migrations, service health, and public routing have been checked.

<!-- BEGIN shared:version-control (generated from Standards/agents/version-control.md; edit it there) -->
## Version control

- Do not add an AI `Co-Authored-By` trailer, or any other AI attribution line, to commit messages or pull request descriptions. Commits carry only the human author.
- Write commit messages in English. Make one logical change per commit.
- Do not bypass hooks or verification (for example `--no-verify`).
- Change only files that belong to the task. Leave unrelated modified files untouched and unstaged.
<!-- END shared:version-control -->
