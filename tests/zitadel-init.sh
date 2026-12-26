#!/bin/sh
# Runs scripts/zitadel-init.sh against a fake Zitadel, inside the job's own image and without a network:
#
#   docker run --rm --network none -v ./scripts:/scripts:ro -v ./tests:/tests:ro --entrypoint /bin/sh \
#     amazon/aws-cli:2.38.0 /tests/zitadel-init.sh
set -eu

export ZITADEL_API_URL=http://127.0.0.1:8080 PUBLIC_AUTH_URL=https://auth.example.com
export PUBLIC_API_URL=https://api.example.com PUBLIC_WEB_URL=https://web.example.com ZITADEL_DEV_MODE=false
ENV_FILE=/workspace/.env

mkdir -p /workspace /output
echo test-pat >/output/zitadel.pat
python3 /tests/fake-zitadel.py &
trap 'kill $!' EXIT
until curl -fs "$ZITADEL_API_URL/test/state" >/dev/null 2>&1; do sleep 0.2; done

failures=0
check() { # check <description> <command...>
  description=$1; shift
  if "$@"; then echo "ok   $description"; else echo "FAIL $description"; failures=$((failures + 1)); fi
}
reset() { curl -fsS -o /dev/null -X POST --data-raw "$1" "$ZITADEL_API_URL/test/reset"; }
state() { curl -fsS "$ZITADEL_API_URL/test/state" | jq -r "$1"; }
state_is() { [ "$(state "$1")" = "$2" ]; }
run() { sh /scripts/zitadel-init.sh >/tmp/output 2>&1; }
run_fails() { ! run; }
# CRLF, an old value and no newline at the end, as a hand-edited file may be.
write_env() { printf 'POSTGRES_PASSWORD=keep=me\\n$x\r\nAUTH_CLIENT_ID=old\r\nWEB_CLIENT_SECRET=%s\r\nLAST=1' "$1" >"$ENV_FILE"; }
env_has() { grep -qxF -- "$1" "$ENV_FILE"; }
env_unchanged() { [ "$(sha256sum <"$ENV_FILE")" = "$(sha256sum </tmp/before)" ]; }

write_env ''
reset '{}'
check 'first run succeeds' run
for line in 'POSTGRES_PASSWORD=keep=me\n$x' LAST=1 AUTH_CLIENT_ID=client-1 NATIVE_CLIENT_ID=client-2 WEB_CLIENT_ID=client-3 \
  WEB_CLIENT_SECRET=created-secret AUTH_AUDIENCE=p1; do
  check "the env file has ${line%%=*}" env_has "$line"
done
check 'the env file has no duplicates' [ "$(wc -l <"$ENV_FILE")" = 7 ]
check 'the output has no secret' sh -c '! grep -E "created-secret|test-pat" /tmp/output'
new_requests=$(state '.requests | length')

cp "$ENV_FILE" /tmp/before
apps=$(state '.apps | tojson')
reset "{\"apps\": $apps}"
check 'second run succeeds' run
check 'second run leaves the env file alone' env_unchanged
check 'second run changes no app' state_is '[.requests[] | select(startswith("PUT") and contains("/apps/"))] | length' 0
old_requests=$(state '.requests | length')

moved=$(printf '%s' "$apps" | jq -c 'map(.oidcConfig.devMode = true | .oidcConfig.redirectUris = ["https://old.example.com/x"] | .oidcConfig.accessTokenRoleAssertion = false)')
reset "{\"apps\": $moved}"
check 'run with outdated apps succeeds' run
check 'missing URLs are added and the others kept' state_is '.apps[2].oidcConfig.redirectUris | join(" ")' \
  'https://old.example.com/x https://web.example.com/auth/callback'
check 'dev mode and role assertion are corrected' state_is '[.apps[].oidcConfig | .devMode == false and .accessTokenRoleAssertion] | all' true

# Every request of a first run (no apps) and of a later one (apps, but no secret), failing in every way.
for failure in error empty html drop; do
  for scenario in "$new_requests []" "$((old_requests + 1)) $apps"; do
    count=${scenario%% *}
    existing=${scenario#* }
    for step in $(seq 1 "$count"); do
      write_env ''
      cp "$ENV_FILE" /tmp/before
      reset "{\"apps\": $existing, \"fail_at\": $step, \"failure\": \"$failure\"}"
      check "$failure at request $step/$count stops the job" run_fails
      check "  and leaves the env file alone" env_unchanged
      if [ "$existing" != '[]' ]; then check '  and creates no app' state_is '.apps | length' 3; fi
    done
  done
done

reset '{}'
printf 'S3_SECRET_KEY=CHANGE_ME\n' >"$ENV_FILE"
check 'a placeholder stops the job' run_fails
check 'and is named' grep -q 'S3_SECRET_KEY' /tmp/output
rm "$ENV_FILE"
check 'a missing env file stops the job' run_fails

[ "$failures" = 0 ] || { echo "$failures failed" >&2; exit 1; }
echo 'all passed'
