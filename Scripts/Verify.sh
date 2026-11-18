#!/usr/bin/env bash
# Verification for the Deploy repository. Run from anywhere: bash Scripts/Verify.sh
# Local (Windows Git Bash) and CI (Linux) run the same steps.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

REPO_NAME="Deploy"
FAILED_STEPS=()
SKIPPED_STEPS=()

# Converts a path to the form native tools expect (mixed Windows form under Git Bash, unchanged elsewhere).
native_path() {
  if command -v cygpath >/dev/null 2>&1; then
    cygpath -m "$1"
  else
    printf '%s' "$1"
  fi
}

# step "<name>" <command...>: runs the command, records a failure and continues with the next step.
step() {
  local name="$1"
  shift
  echo
  echo "==> $name"
  if "$@"; then
    echo "<== OK: $name"
  else
    echo "<== FAILED: $name"
    FAILED_STEPS+=("$name")
  fi
}

skip() {
  echo
  echo "==> SKIPPED: $1"
  SKIPPED_STEPS+=("$1")
}

finish() {
  echo
  echo "================ verify summary ($REPO_NAME) ================"
  if [ "${#SKIPPED_STEPS[@]}" -gt 0 ]; then
    printf 'skipped: %s\n' "${SKIPPED_STEPS[@]}"
  fi
  if [ "${#FAILED_STEPS[@]}" -gt 0 ]; then
    printf 'FAILED: %s\n' "${FAILED_STEPS[@]}"
    exit 1
  fi
  echo "All steps passed."
}


# --- Compose model: the merged configuration must resolve for each documented environment ---
compose_check() {
  local label="$1"
  local env_file="$2"
  shift 2

  step "docker compose config ($label)" docker compose --env-file "$env_file" "$@" config -q
}

if command -v docker >/dev/null 2>&1 && docker compose version >/dev/null 2>&1; then
  compose_check "development, with apps" .env.example -f compose.yml -f Compose/Overlays/Development.yml --profile apps
  compose_check "production, with apps" .env.prod.example -f compose.yml -f Compose/Overlays/Production.yml --profile apps
else
  echo
  echo "docker compose is not available: skipping the Compose model checks."
  SKIPPED_STEPS+=("docker compose config")
fi

finish
