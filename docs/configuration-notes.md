# Configuration notes

- **Admin credentials and the Zitadel masterkey** live only in VPS Services'
  own `.env`/`.env.prod`. Deploy env files hold Musify's own credentials (the
  `projects/musify.env` values VPS Services' `provision` creates: Postgres role
  `musify`, RabbitMQ user and vhost `musify`, its S3 identity limited to its
  bucket, and its project-scoped Zitadel PAT), never the admin accounts.
- **Zitadel** runs `start-from-init`, which is idempotent: the same command
  works on an empty volume and on an existing one.
- **Re-running `zitadel-init`, `seaweedfs-init` or `migrate`** is safe: they
  reuse the existing project/apps/bucket by name, and `migrate` is a normal
  `dotnet ef database update`, a no-op once the schema is current.

### Anonymous preview configuration

Set `PLAYBACK_ALLOW_ANONYMOUS_LISTENING=true` and `PLAYBACK_ANONYMOUS_FRAGMENT_SECONDS=30` in the selected environment file to permit 30-second anonymous previews. Anonymous listening defaults to disabled. A zero duration retains unlimited anonymous playback when enabled. Recreate the API and worker after changing these settings; a database migration is not needed for this configuration. The WebApp obtains the effective preview duration from each stream response.

### Zitadel API audience

`AUTH_AUDIENCE` is the Musify Zitadel project ID and is separate from `AUTH_CLIENT_ID`, which identifies the Scalar OIDC application. Bootstrap writes both values. Existing installations should set the audience from the current project before recreating the API. Keep issuer and audience validation enabled; stale client IDs from an older identity database must not be reused after an infrastructure reset. WebApp client credentials must belong to that same current project.

The public Native application uses authorization code with PKCE and no client secret. New registrations include `http://127.0.0.1:17453/callback`, the legacy `musify://callback`, and Avalonia Android's `com.musify.app://oauth/callback`. Existing registrations are reused; add the Android callback to an older registration without removing its other callbacks. Configure the Windows Native client through its ignored `Properties/launchSettings.json`, using `NATIVE_CLIENT_ID` and the API project audience scope. No WebApp secret belongs in Native.

## Anonymous preview configuration

Set `PLAYBACK_ALLOW_ANONYMOUS_LISTENING=true` and `PLAYBACK_ANONYMOUS_FRAGMENT_SECONDS=30` in the selected environment file to permit 30-second anonymous previews. Anonymous listening defaults to disabled. A zero duration retains unlimited anonymous playback when enabled. Recreate the API and worker after changing these settings; a database migration is not needed for this configuration. The WebApp obtains the effective preview duration from each stream response.

## Zitadel API audience

`AUTH_AUDIENCE` is the Musify Zitadel project ID and is separate from `AUTH_CLIENT_ID`, which identifies the Scalar OIDC application. Bootstrap writes both values. Existing installations should set the audience from the current project before recreating the API. Keep issuer and audience validation enabled; stale client IDs from an older identity database must not be reused after an infrastructure reset. WebApp client credentials must belong to that same current project.

The public Native application uses authorization code with PKCE and no client secret. New registrations include `http://127.0.0.1:17453/callback`, the legacy `musify://callback`, and Avalonia Android's `com.musify.app://oauth/callback`. Existing registrations are reused; add the Android callback to an older registration without removing its other callbacks. Configure the Windows Native client through its ignored `Properties/launchSettings.json`, using `NATIVE_CLIENT_ID` and the API project audience scope. No WebApp secret belongs in Native.
