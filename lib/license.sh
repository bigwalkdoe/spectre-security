#!/usr/bin/env bash
# Optional license enforcement for paid builds.
# Opt-in: set DEVTOOLS_ENFORCE=1 and DEVTOOLS_LICENSE_KEY to require a valid key.

spectre_require_license() {
  local product="${1:-spectre-k8s}"
  if [[ "${DEVTOOLS_ENFORCE:-0}" != "1" ]]; then
    return 0
  fi
  if [[ -z "${DEVTOOLS_LICENSE_KEY:-}" ]]; then
    echo "DEVTOOLS_ENFORCE=1 but DEVTOOLS_LICENSE_KEY is not set" >&2
    return 1
  fi
  local server="${LICENSE_SERVER:-https://arcvanti-devtools.fly.dev}"
  server="${server%/}"
  case "$server" in
    https://*|http://localhost*|http://127.0.0.1*|http://[::1]*) ;;
    *) echo "LICENSE_SERVER must use https" >&2; return 1 ;;
  esac
  local body response
  body=$(printf '{"key":"%s","product":"%s"}' "${DEVTOOLS_LICENSE_KEY}" "${product}")
  if command -v curl >/dev/null 2>&1; then
    response=$(curl -fsS --max-time 10 -X POST "${server}/license/validate" \
      -H 'Content-Type: application/json' -d "$body" 2>/dev/null) || {
      echo "license server unreachable" >&2; return 1; }
  elif command -v wget >/dev/null 2>&1; then
    response=$(wget -qO- --timeout=10 --header='Content-Type: application/json' \
      --post-data="$body" "${server}/license/validate" 2>/dev/null) || {
      echo "license server unreachable" >&2; return 1; }
  else
    echo "DEVTOOLS_ENFORCE=1 requires curl or wget for license validation" >&2
    return 1
  fi
  if ! printf '%s' "$response" | grep -q '"valid"[[:space:]]*:[[:space:]]*true'; then
    echo "invalid or expired license key (set DEVTOOLS_LICENSE_KEY or purchase a license)" >&2
    return 1
  fi
  return 0
}
