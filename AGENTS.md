# Deploy repository rules

These rules apply to the independent Deploy repository, Musify's deployment. This file is the canonical deployment policy for Deploy and for the Backend and WebApp services. Backend and WebApp agents must follow it whenever their work affects runtime configuration, container images, or deployment contracts.

## Ownership and boundaries

- Own Musify's Compose files, environment templates, deployment workflows, bootstrap jobs, release selection, and deployment documentation.
- Run only Musify's own containers: the one-shot init jobs (`wait-for-postgres`, `seaweedfs-init`, `keys-init`, `migrate`, `zitadel-init`) and the applications (`api`, `worker`, `gateway`, `web-app`). The applications sit behind the `apps` profile.
- Treat SharedServices as the parent and a prerequisite. It owns PostgreSQL, Zitadel, SeaweedFS, RabbitMQ, Jaeger, the shared Docker network `infra-net`, and the public edge. Never add a copy of one of them here. Musify's public routing is the site file `Edge/Sites/Musify.conf` in SharedServices, and its credentials on the shared services come from the `MUSIFY_*` settings there.
- Consume published images from Backend and WebApp. The normal development and production Compose files must not build from their source trees or require sibling checkouts. Keep any source-build override clearly named (`Compose/Overlays/LocalBuild.yml`) and limited to local development or the temporary migration window.
- Make infrastructure changes only when they relate to the requested work.

<!-- BEGIN shared:general (generated from Standards/Agents/General.md; edit it there) -->
## General rules

Base rules for every repository and every language. Language, framework, and infrastructure rules add to them. If two rules conflict, the more specific one wins, then the project's own `AGENTS.md`.

Apply the rules to new and touched code. Do not rewrite untouched files unless the task asks for it. Never edit generated files by hand.

### Language and text

- Write all technical text in English: code, comments, docs, logs, errors, scripts, commit messages.
- User-facing copy follows the product's localization. The language of the chat does not change the language of the repository.
- Keep official framework, tool, and API names unchanged.
- Use `-`, never the em dash.

### Code quality

- One responsibility per function, file, and component. Split validation, data access, transformation, state changes, and presentation.
- Create files, folders, and abstractions only for a real responsibility or real reuse. No empty scaffolding, no layer that only forwards calls.
- Use descriptive names. Booleans read as conditions. Add units when unclear.

  | Avoid | Use |
  | --- | --- |
  | `tmp`, `obj`, `res`, `cfg` | `pendingUpload`, `userProfile`, `response`, `retryOptions` |
  | `loading`, `notEnabled` | `isLoading`, `isDisabled` |
  | `timeout`, `size` | `timeoutMilliseconds`, `sizeBytes` |

- Name meaningful limits and durations (`maxRetries = 3`). Do not extract trivial literals.
- Return early on invalid input:

  ```ts
  // Wrong
  if (user) {
      if (user.isActive) {
          save(user);
      }
  }

  // Right
  if (!user || !user.isActive) {
      return;
  }

  save(user);
  ```

- Do not mutate arguments or shared data unless that is the function's job.
- Handle errors at the right layer and keep the diagnostic detail. Never swallow them:

  ```ts
  // Wrong
  try { return load(id); } catch { return []; }

  // Right: recover only when you can, otherwise let it reach the layer that can.
  ```

- Keep one style per repository. A different pattern needs a documented reason.
- Never commit secrets, keys, tokens, `.env` files, or real connection strings. Use placeholders. Never log credentials.

### Data modeling

- Required data is non-nullable. Use `null` only for real absence (no current item, lookup found nothing).
- Do not replace `null` with `""`, an empty id, a fake object, or a null-forgiving assertion (`!`).
- One payload per operation. Do not build one type with many optional fields:

  ```ts
  // Wrong
  type Command = { kind: string; trackId?: string; position?: number; volume?: number };

  // Right
  type Command =
      | { kind: 'Play'; trackId: string }
      | { kind: 'Seek'; position: number }
      | { kind: 'SetVolume'; volume: number };
  ```

- A closed set (state, mode, kind, source) is an enum or a union of literals, never a free string. Convert wire values at one boundary and validate external input.
- A partial update marks "unchanged" and "cleared" explicitly. Do not make every field nullable.
- Use a named type or record instead of a tuple. Do not use optional parameters to hide cases.

### Comments

- Comment only a decision, constraint, or workaround that the code and its names cannot show.
- Never narrate the next line. A comment does not replace a good name or a blank line.

### Logging

| Level | Use | Example |
| --- | --- | --- |
| Debug | Development detail | request flow, state change |
| Information | Expected, significant event | sign-in, upload completed |
| Warning | Recoverable problem | retry, fallback, stale response |
| Error | Failure the user sees or data loss, with the exception | save failed |

- Use templates with named placeholders, not string interpolation: `"Playlist {PlaylistId} not found"`.
- Never log tokens, passwords, or other secrets.

### Blocks and formatting

A formatter fixes whitespace. It does not decide which statements belong together. You do, in every change.

- One statement per line.
- One blank line between steps: read input, validate, load, check, change, save, return.
- Keep the statements of one step together. No blank line between every statement.
- Blank line after a closing `}` when more code follows. `else`, `catch`, `finally` stay attached.
- Blank line after a guard clause and before the final `return` (unless the function has one step).
- No double blank lines, none after `{` or before `}`.
- Long argument lists, conditions, and chains go one item per line.
- Before finishing, reread each touched function as a whole.

```ts
// Wrong
const user = await loadUser(id);
if (!user) return;
user.name = name; await save(user);
return user;

// Right
const user = await loadUser(id);

if (!user) {
    return;
}

user.name = name;
await save(user);

return user;
```

### Paths

Every folder and file name is PascalCase, with a lowercase extension. The only exception is everything inside `Src/`, `static/`, and `public/` of a web project, which follows the framework's convention.

```text
Docs/ConnectedDevelopment.md
Compose/Overlays/Production.yml
Scripts/Verify.sh
Api.Tests/PlaylistServiceTests.cs
Src/routes/user-settings/+page.svelte        (web project, inside Src/)
Src/lib/components/PlayerBar.svelte
Src/lib/stores/audio-player.svelte.ts
```

| Wrong | Right |
| --- | --- |
| `docs/connected-development.md` | `Docs/ConnectedDevelopment.md` |
| `compose_overlays/prod.yml` | `Compose/Overlays/Production.yml` |
| `my script.sh` | `MyScript.sh` |
| `Verify.SH` | `Verify.sh` |

Rules:

- No hyphens, underscores, or spaces. A dot separates PascalCase parts: `Api.Tests`, `Api.ConnectedDevelopment.Dockerfile`.
- A numeric prefix is allowed where order matters: `00-Common.conf`, `01-Default.conf` (two digits, hyphen, PascalCase).
- Tool-mandated names stay as the tool requires:
  - Leading-dot names and everything inside a leading-dot folder (`.gitea`, `.vscode`, `.env`, `.gitignore`).
  - `README.md`, `AGENTS.md`, `LICENSE`, `Dockerfile`, `compose.yml`, `package.json`, `tsconfig.json`, `appsettings.json`, `launchSettings.json`, `global.json`, `nuget.config`, `Directory.*.props`, lock files, and `<tool>.config.<ext>` (`vite.config.ts`).
  - Folders `node_modules`, `static`, `public`, `bin`, `obj`.
  - Compound extensions that tools pair by name: `Page.axaml.cs`, `Name.test.ts`, `Name.d.ts`.
- Generated files (EF Core migrations, generated API clients) keep the generator's names.
- Other justified exceptions go in `naming.allow` of the repository in `Standards/Repos.json`, with a reason.

Web projects (`naming.webSource` set in `Repos.json`), inside `Src/`, `static/`, and `public/`:

| What | Convention | Example |
| --- | --- | --- |
| Route folders | lowercase kebab-case (URL segments) | `Src/routes/user-settings` |
| Route special files | framework names | `+page.svelte`, `+layout.ts`, `+server.ts` |
| Components | PascalCase | `PlayerBar.svelte` |
| Modules, styles, assets, other folders | kebab-case | `audio-player.svelte.ts`, `theme-tokens.css`, `logo-dark.svg` |

The source root itself is named `Src/` (SvelteKit: `kit.files.src = 'Src'`); everything below it follows the table. Outside `Src/` a web project follows the general rule: `Docs/`, `Scripts/`, `Tests/`.

To add another framework, add its convention to this table and a new `webSource` value in `Scripts/CheckNames.mjs`.

Rename with `git mv`. On a case-insensitive file system a case-only rename takes two steps (`git mv a a.tmp && git mv a.tmp A`).

Check: `node <Standards>/Scripts/CheckNames.mjs --repo <Name>` (in CI add `--root <workspace>`). It lists each violation with the suggested name and exits with 1.

### Types and files

- One top-level type per file, named after the file. Records, DTOs, interfaces, and enums with their own meaning get their own file. No catch-all `Models` or `Contracts` files.
- Small types used by one consumer (props, local shapes) stay beside it.

### Asynchronous work

- Never block on async work (`.Result`, `.Wait()`, a sync wrapper).
- Every task or promise has an owner: awaited, returned, or observed with its failures handled. No fire-and-forget.
- Run independent work in parallel. Keep dependent work sequential.

### Tooling

- If a tool can check a rule (`.editorconfig`, analyzer, ESLint, Prettier), the tool enforces it. The text gives the reason and an example.
- Shared config files start with "Generated from Standards. Edit it there." Change `Standards`, then run its sync script. Do not edit them in a project.
- Line endings are LF everywhere (`.gitattributes`: `* text=auto eol=lf`, `.editorconfig`: `end_of_line = lf`).
<!-- END shared:general -->

<!-- BEGIN shared:infrastructure (generated from Standards/Agents/Infrastructure.md; edit it there) -->
## Infrastructure rules

For repositories that define containers: a shared-services repository (the parent, with the base services) and project deployments (children that use them). Facts of one project (service lists, ports, domains) go in that repository's own `AGENTS.md`, not here. Examples use Docker Compose; the same ideas apply to other orchestrators.

### Parent and children

- The parent owns every base service: edge (reverse proxy, TLS), identity, object storage, database server, message broker, tracing. It has no business logic.
- A project never runs its own copy of a base service. It joins the shared external network and runs only its own apps and init jobs. A new base service goes in the parent.
- A project creates its own resources on the shared services (database and role, identity apps, bucket, broker vhost) with idempotent init jobs, safe on every `up` and after a volume reset. It never uses an admin account and never touches another project's resources.
- The parent does not know its consumers, except the edge: one site file per project (`Edge/Sites/MyApp.conf`).
- Dependencies go one way: project to parent. A project never depends on another project. A dependency across Compose projects is documented and checked by a wait or init job, not by `depends_on`.
- A service that one project needs stays in that project and is documented as not shared.
- Both READMEs have a table of what is shared and what is per project.

### Compose files and environments

- One Compose file per concern, one overlay per environment, joined with `-f`:

  ```text
  compose.yml                       base, production shape
  Compose/Overlays/Development.yml  ports, hostnames, dev services
  Compose/Overlays/Production.yml
  ```

  ```powershell
  docker compose -f compose.yml -f Compose/Overlays/Development.yml up -d
  ```

- The base file has no published ports, domains, environment values, or dev tools. Overlays add only the difference.
- Two documented modes, Development and Production, one command each. Prefer profiles and overlays to wrapper scripts. Split commands only for bootstrap order, security, or an external prerequisite, and say why.
- Development: few setup steps, data kept across restarts, safe local defaults. Production: no dev tools, source mounts, or debug settings.
- Set `name:` on every Compose project, so it does not depend on the folder name.
- A source-build override is a separate overlay for local development. Normal files use published images.

### Images and versions

- Pin every image: `postgres:17-alpine`, not `postgres` or `latest`. Use digests for releases. Services that belong together use the same version, changed in the same commit.
- Use trusted official images. Update them on purpose. Do not install extra packages at run time.
- Reproducible builds: no absolute paths or machine-specific assumptions. Use `.dockerignore`, copy only what the image needs, and prefer multi-stage builds.

### Networking and ports

- Containers talk through DNS names, never fixed IPs. All projects share one DNS namespace, so cross-project calls use the unique `container_name`, not a generic name like `api`.
- Name containers `<owner>-<service>` (`infra-postgres`, `edge-nginx`, `myapp-api`) and name networks explicitly. The parent creates the shared network. Projects declare it `external: true`.
- Publish a host port only when needed. In development bind to loopback (`127.0.0.1`, via a variable such as `DEV_BIND_ADDRESS`). Production publishes only the edge ports 80 and 443.
- Do not expose databases, brokers, internal APIs, or admin tools. Use HTTPS at public boundaries. Do not turn off auth or TLS to simplify a deploy.

### Configuration and secrets

- Secrets come only from git-ignored env files (`.env`, `.env.prod`). Commit a `*.example` template with placeholders.
- No credentials in source, image layers, command output, or logs. No insecure production fallback for a required secret. Fail at startup when one is missing.
- Each consumer gets its own credentials on a shared service, limited to its own resources. Admin credentials stay with the owner.
- No duplicate or unused variables. Keep external contracts (network, container, host names) until their owners agree to change them.

### Data and volumes

- Data that must survive recreation lives in named volumes. Mark temporary data. Keep Development and Production data apart.
- Never remove volumes in a normal update, restart, or shutdown. Never run destructive data operations automatically. Document backup, restore, and what wiping each volume does.
- Run-time state (certificates, issued tokens, keys) is not versioned. Document where it lives.

### Init jobs

- One responsibility per job: wait for a service, create a bucket, register an app, run migrations, generate keys.
- Idempotent. Exit non-zero with a clear message on failure. Order them with `depends_on: condition: service_completed_successfully` inside one Compose file.
- Scripts are small, POSIX-compatible, and start with `set -eu`. Never report success after a failed step.

### Health and operations

- Every long-running service has a health check. Dependents wait for `service_healthy` (inside one Compose file).
- Log with rotation: `json-file`, `max-size`, `max-file`. Production avoids sensitive or excessive detail.
- Restart policy: `unless-stopped` for services, `"no"` for one-shot jobs. Handle shutdown signals, run as non-root when the image allows, and give volumes and networks least privilege. Do not rely on manual edits in a running container.
- Prefer mature, simple tools. Add a service or custom automation only for a real need.

### Documentation and verification

- The README matches the real setup: prerequisites, setup, start, stop, reset, logs, ports, persistent data, recovery.
- Before finishing, run `docker compose ... config -q` for each affected environment and check image references, variables, ports, volumes, and dependencies.
- Do not say a deploy works without checking images, init jobs, health, and routing. Say which checks you could not run.
<!-- END shared:infrastructure -->

## Musify deployment rules

### Environments

- Development: `compose.yml` plus `Compose/Overlays/Development.yml` (publishes Musify's ports to the host). Production: `compose.yml` plus `Compose/Overlays/Production.yml` (joins `infra-net`) with `--env-file .env.prod`. Other overlays (`ConnectedDevelopment`, `LocalBuild`, `RemoteIdentity`, `WebApp`, `Wsl2`) are opt-in and documented in the README.
- A plain `up` starts only the one-shot init jobs, which is the usual development setup with the applications running from the IDE. Starting the applications in Docker is a second command with `--profile apps`, because Compose interpolates `${AUTH_CLIENT_ID}` when a command starts, and `zitadel-init` writes the client ids into the env file. Keep that split and explain it wherever the commands are documented.
- Musify's own containers and volumes are the only things this repository starts, stops, or wipes. Resetting Zitadel or SeaweedFS is done from SharedServices.

### Deployment order

1. Confirm SharedServices and `infra-net` are ready.
2. Run Musify's init jobs for the stream-ticket keys, storage bucket, and OIDC configuration.
3. Apply the selected Backend migrator image and stop if it fails.
4. Start Backend API, worker, and streaming gateway.
5. Start WebApp after the API and OIDC settings are ready.

Keep application releases independently selectable with immutable image tags or digests. Record the chosen versions in the deployment environment or release configuration.

### Configuration and secrets

- Never commit `.env`, production values, PATs, private keys, or session secrets. Keep WebApp's session secret separate from Backend credentials and rotate it through the deployment process.
- Avoid paths that depend on where another repository happens to be cloned. Use explicit mounts or secret inputs for external files, such as the path to SharedServices' Zitadel PAT folder.
- Preserve the shared edge's container name and network contract until its configuration is migrated in coordination with SharedServices.

## Verification and delivery

- Run `bash Scripts/Verify.sh` before finishing a change.
- The script runs `Sync.mjs --check` and `CheckNames.mjs` for this repository, then `docker compose config -q` for the development (`.env.example` with `Compose/Overlays/Development.yml`) and production (`.env.prod.example` with `Compose/Overlays/Production.yml`) models with the `apps` profile. Without Docker locally the Compose steps are skipped with a message; this is a syntax and interpolation check, not a deployment check.
- After a change in `Standards`, run `node ../Standards/Scripts/Sync.mjs` (without `--check`) to update the generated files.
- Update the deployment README when image names, ports, environment variables, init job behavior, health checks, or rollout order change.
- Do not claim a deployment succeeded until the selected images, init jobs, migrations, service health, and public routing have been checked.

<!-- BEGIN shared:version-control (generated from Standards/Agents/VersionControl.md; edit it there) -->
## Version control

- Do not add an AI `Co-Authored-By` trailer, or any other AI attribution line, to commit messages or pull request descriptions. Commits carry only the human author.
- Write commit messages in English. Make one logical change per commit.
- Do not bypass hooks or verification (for example `--no-verify`).
- Change only files that belong to the task. Leave unrelated modified files untouched and unstaged.
<!-- END shared:version-control -->
