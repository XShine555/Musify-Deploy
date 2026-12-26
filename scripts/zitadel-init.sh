#!/bin/sh
# Run by the zitadel-init job (compose.yml). Registers Musify's OIDC apps in its own Zitadel project, or
# completes the existing ones, and writes their ids to the env file mounted at /workspace/.env.
# The env file is written once, at the end, when every value is known: a failure leaves it as it was.
set -eu -o pipefail
umask 077

ENV_FILE=/workspace/.env
PAT_FILE=/output/zitadel.pat
WAIT_SECONDS=180
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

fail() { echo "zitadel-init: $*" >&2; exit 1; }
need() { [ -n "$2" ] && [ "$2" != null ] || fail "Zitadel returned no $1"; }

: "${ZITADEL_API_URL:?}" "${PUBLIC_AUTH_URL:?}" "${PUBLIC_API_URL:?}" "${PUBLIC_WEB_URL:?}" "${ZITADEL_DEV_MODE:?}"
[ -f "$ENV_FILE" ] && [ -w "$ENV_FILE" ] || fail "no writable env file is mounted at $ENV_FILE"
placeholders=$(sed -n 's/^\([A-Za-z0-9_]*\)=.*CHANGE_ME.*/\1/p' "$ENV_FILE" | tr '\n' ' ')
[ -z "$placeholders" ] || fail "replace CHANGE_ME in the env file first: $placeholders"

echo "==> waiting for Musify's Zitadel PAT"
deadline=$(( $(date +%s) + WAIT_SECONDS ))
until [ -s "$PAT_FILE" ]; do
  [ "$(date +%s)" -lt "$deadline" ] || fail "no zitadel.pat under ZITADEL_ADMIN_PAT_DIR/musify. VPS Services' provision creates it: check 'docker logs infra-provision'"
  sleep 3
done

# Zitadel finds its instance by the public host, also when it is called on its internal address.
public_host=${PUBLIC_AUTH_URL#*://}
public_host=${public_host%%/*}
printf 'Host: %s\nX-Forwarded-Proto: %s\n' "$public_host" "${PUBLIC_AUTH_URL%%://*}" >"$WORK/headers"

echo "==> waiting for Zitadel to answer at $ZITADEL_API_URL"
deadline=$(( $(date +%s) + WAIT_SECONDS ))
until curl -fsS --max-time 10 -o /dev/null -H "@$WORK/headers" "$ZITADEL_API_URL/.well-known/openid-configuration" 2>"$WORK/error"; do
  [ "$(date +%s)" -lt "$deadline" ] || fail "Zitadel did not answer: $(cat "$WORK/error")"
  sleep 3
done

# The PAT goes in a file, not in curl's arguments, where the process list would show it.
printf 'Content-Type: application/json\nAuthorization: Bearer %s\n' "$(tr -d '\r\n' <"$PAT_FILE")" >>"$WORK/headers"

# zitadel <method> <path> [body]: prints the JSON answer. Anything but a 2xx with a JSON object stops the job.
zitadel() {
  rm -f "$WORK/answer"
  code=$(curl -sS --max-time 30 -o "$WORK/answer" -w '%{http_code}' -X "$1" -H "@$WORK/headers" \
    ${3+--data-raw "$3"} "$ZITADEL_API_URL/management/v1$2") || fail "$1 $2 got no answer"
  case "$code" in
    2??) ;;
    *) fail "$1 $2 answered $code: $(jq -r '.message // empty' "$WORK/answer" 2>/dev/null || true)" ;;
  esac
  jq -e 'type == "object"' "$WORK/answer" >/dev/null 2>&1 || fail "$1 $2 answered $code without a JSON object"
  cat "$WORK/answer"
}

# find_id <search path> <name>: the id of the item with exactly that name, empty when there is none.
find_id() {
  zitadel POST "$1" "$(jq -n --arg name "$2" '{queries: [{nameQuery: {name: $name, method: "TEXT_QUERY_METHOD_EQUALS"}}]}')" |
    jq -r --arg name "$2" '.result // [] | map(select(.name == $name)) | first | .id // empty'
}

echo "==> project"
PROJECT_ID=$(find_id /projects/_search Musify)
# This account owns that one project, so it cannot create it.
[ -n "$PROJECT_ID" ] || fail "project Musify not found. Run VPS Services' provision first"
echo "  found (id $PROJECT_ID)"

# "Assert Roles on Authentication": without it tokens carry no urn:zitadel:iam:org:project:roles claim and
# nobody is an administrator.
echo "==> project role assertion"
project=$(zitadel GET "/projects/$PROJECT_ID" | jq '.project')
need project "$project"
if [ "$(printf '%s' "$project" | jq '.projectRoleAssertion == true')" = true ]; then
  echo "  already on"
else
  body=$(printf '%s' "$project" | jq '{
    name,
    projectRoleAssertion: true,
    projectRoleCheck: (.projectRoleCheck // false),
    hasProjectCheck: (.hasProjectCheck // false),
    privateLabelingSetting: (.privateLabelingSetting // "PRIVATE_LABELING_SETTING_UNSPECIFIED")
  }')
  zitadel PUT "/projects/$PROJECT_ID" "$body" >/dev/null
  echo "  turned on"
fi

# The role the Backend checks. A user without a role is a listener.
echo "==> administrator role"
role=$(zitadel POST "/projects/$PROJECT_ID/roles/_search" '{"queries":[{"keyQuery":{"key":"administrator","method":"TEXT_QUERY_METHOD_EQUALS"}}]}' |
  jq -r '.result // [] | map(select(.key == "administrator")) | first | .key // empty')
if [ -n "$role" ]; then
  echo "  exists"
else
  zitadel POST "/projects/$PROJECT_ID/roles" '{"roleKey":"administrator","displayName":"Administrator"}' >/dev/null
  echo "  created"
fi

# ensure_app <name> <settings>: creates the app, or adds to the existing one the URLs it lacks and sets its
# role assertion and dev mode. Everything else an existing app has is kept.
# Sets APP_ID, CLIENT_ID and, only for a new app, CLIENT_SECRET.
ensure_app() {
  echo "==> $1"
  CLIENT_SECRET=
  APP_ID=$(find_id "/projects/$PROJECT_ID/apps/_search" "$1")
  if [ -z "$APP_ID" ]; then
    body=$(jq -n --arg name "$1" --argjson settings "$2" '{
      name: $name,
      responseTypes: ["OIDC_RESPONSE_TYPE_CODE"],
      version: "OIDC_VERSION_1_0",
      devMode: ($ENV.ZITADEL_DEV_MODE == "true"),
      accessTokenType: "OIDC_TOKEN_TYPE_JWT",
      accessTokenRoleAssertion: true,
      idTokenRoleAssertion: true,
      idTokenUserinfoAssertion: true
    } + $settings')
    app=$(zitadel POST "/projects/$PROJECT_ID/apps/oidc" "$body")
    APP_ID=$(printf '%s' "$app" | jq -r '.appId')
    CLIENT_ID=$(printf '%s' "$app" | jq -r '.clientId')
    CLIENT_SECRET=$(printf '%s' "$app" | jq -r '.clientSecret // empty')
    need "app id for $1" "$APP_ID"
    need "client id for $1" "$CLIENT_ID"
    echo "  created (clientId $CLIENT_ID)"
    return
  fi

  current=$(zitadel GET "/projects/$PROJECT_ID/apps/$APP_ID" | jq '.app.oidcConfig')
  need "configuration for $1" "$current"
  CLIENT_ID=$(printf '%s' "$current" | jq -r '.clientId')
  need "client id for $1" "$CLIENT_ID"
  wanted=$(printf '%s' "$current" | jq --argjson settings "$2" '
    def add_missing($values): (. // []) as $present | $present + ($values - $present);
    ({
      responseTypes, grantTypes, appType, authMethodType, accessTokenType, idTokenUserinfoAssertion, clockSkew,
      additionalOrigins, skipNativeAppSuccessPage, backChannelLogoutUri, loginVersion
    } | with_entries(select(.value != null))) + {
      redirectUris: (.redirectUris | add_missing($settings.redirectUris)),
      postLogoutRedirectUris: (.postLogoutRedirectUris | add_missing($settings.postLogoutRedirectUris)),
      devMode: ($ENV.ZITADEL_DEV_MODE == "true"),
      accessTokenRoleAssertion: true,
      idTokenRoleAssertion: true
    }')
  # Zitadel leaves false and empty values out of its answers, and refuses an update that changes nothing.
  up_to_date=$(printf '%s' "$current" | jq --argjson wanted "$wanted" '
    . as $current | {redirectUris: [], postLogoutRedirectUris: [], devMode: false, accessTokenRoleAssertion: false, idTokenRoleAssertion: false}
    | to_entries | all(.key as $key | ($current[$key] // .value) == $wanted[$key])')
  if [ "$up_to_date" = true ]; then
    echo "  up to date (clientId $CLIENT_ID)"
  else
    zitadel PUT "/projects/$PROJECT_ID/apps/$APP_ID/oidc_config" "$wanted" >/dev/null
    echo "  updated (clientId $CLIENT_ID)"
  fi
}

ensure_app "Musify API (Scalar)" "$(jq -n '{
  redirectUris: [$ENV.PUBLIC_API_URL + "/scalar/", $ENV.PUBLIC_API_URL + "/scalar/oauth2-redirect.html"],
  postLogoutRedirectUris: [$ENV.PUBLIC_API_URL + "/scalar/"],
  grantTypes: ["OIDC_GRANT_TYPE_AUTHORIZATION_CODE"],
  appType: "OIDC_APP_TYPE_USER_AGENT",
  authMethodType: "OIDC_AUTH_METHOD_TYPE_NONE"
}')"
AUTH_CLIENT_ID=$CLIENT_ID

# Desktop loopback and mobile custom schemes.
ensure_app "Musify Native" '{
  "redirectUris": ["http://127.0.0.1:17453/callback", "musify://callback", "com.musify.app://oauth/callback"],
  "postLogoutRedirectUris": ["http://127.0.0.1:17453/logout", "musify://logout"],
  "grantTypes": ["OIDC_GRANT_TYPE_AUTHORIZATION_CODE", "OIDC_GRANT_TYPE_REFRESH_TOKEN"],
  "appType": "OIDC_APP_TYPE_NATIVE",
  "authMethodType": "OIDC_AUTH_METHOD_TYPE_NONE"
}'
NATIVE_CLIENT_ID=$CLIENT_ID

ensure_app "Musify Web" "$(jq -n '{
  redirectUris: [$ENV.PUBLIC_WEB_URL + "/auth/callback"],
  postLogoutRedirectUris: [$ENV.PUBLIC_WEB_URL + "/"],
  grantTypes: ["OIDC_GRANT_TYPE_AUTHORIZATION_CODE", "OIDC_GRANT_TYPE_REFRESH_TOKEN"],
  appType: "OIDC_APP_TYPE_WEB",
  authMethodType: "OIDC_AUTH_METHOD_TYPE_BASIC"
}')"
WEB_CLIENT_ID=$CLIENT_ID
WEB_CLIENT_SECRET=${CLIENT_SECRET:-$(sed -n 's/^WEB_CLIENT_SECRET=//p' "$ENV_FILE" | tail -n 1 | tr -d '\r')}
# Zitadel shows a secret only once. Without it in the env file, the only way is a new one.
if [ -z "$WEB_CLIENT_SECRET" ]; then
  WEB_CLIENT_SECRET=$(zitadel POST "/projects/$PROJECT_ID/apps/$APP_ID/oidc_config/_generate_client_secret" '{}' | jq -r '.clientSecret')
  need "secret for Musify Web" "$WEB_CLIENT_SECRET"
  echo "  new client secret"
fi

# ENVIRON, not `awk -v`, which would interpret backslashes in a secret. \r goes away because a file edited on
# Windows may have it.
AUTH_AUDIENCE=$PROJECT_ID
export AUTH_CLIENT_ID AUTH_AUDIENCE WEB_CLIENT_ID WEB_CLIENT_SECRET NATIVE_CLIENT_ID
awk '
  BEGIN { count = split("AUTH_CLIENT_ID AUTH_AUDIENCE WEB_CLIENT_ID WEB_CLIENT_SECRET NATIVE_CLIENT_ID", names, " ")
          for (i = 1; i <= count; i++) managed[names[i]] }
  { sub(/\r$/, ""); name = $0; sub(/=.*/, "", name) }
  index($0, "=") && name in managed { print name "=" ENVIRON[name]; written[name]; next }
  { print }
  END { for (i = 1; i <= count; i++) if (!(names[i] in written)) print names[i] "=" ENVIRON[names[i]] }
' "$ENV_FILE" >"$WORK/env"
# The file is a bind mount: its content can be replaced, but another file cannot be renamed over it.
cat "$WORK/env" >"$ENV_FILE"
echo "==> client ids written to the env file"
