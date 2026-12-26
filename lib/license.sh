#!/usr/bin/env bash
# Optional license enforcement for paid builds.
#
# Hybrid enforcement (opt-in): set DEVTOOLS_ENFORCE=1.
#   1. Offline: if a signed license token is available (SPECTRE_LICENSE_TOKEN
#      or the cache file from a previous online check) and verifies against the
#      vendored public key and is within its expiry, allow without network.
#   2. Online: otherwise require DEVTOOLS_LICENSE_KEY and validate against
#      LICENSE_SERVER; on success, cache the returned signed token for offline
#      use. Falls back to online when offline tooling (openssl) is unavailable.
#
# Open source and source builds (DEVTOOLS_ENFORCE unset) are unaffected.

# Resolve the vendored public verification key (override: SPECTRE_LICENSE_PUBLIC_KEY).
spectre_license_public_key() {
  if [[ -n "${SPECTRE_LICENSE_PUBLIC_KEY:-}" ]]; then
    printf '%s' "$SPECTRE_LICENSE_PUBLIC_KEY"
    return 0
  fi
  local dir candidate
  dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)" || return 1
  candidate="${dir}/../pki/license_public_key.pem"
  if [[ -r "$candidate" ]]; then
    printf '%s' "$candidate"
    return 0
  fi
  return 1
}

# Cache file for the last issued token (override: SPECTRE_LICENSE_TOKEN_FILE).
spectre_license_token_file() {
  if [[ -n "${SPECTRE_LICENSE_TOKEN_FILE:-}" ]]; then
    printf '%s' "$SPECTRE_LICENSE_TOKEN_FILE"
    return 0
  fi
  printf '%s/spectre/license.token' "${XDG_DATA_HOME:-$HOME/.local/share}"
}

# Print the stored token (env override, else cache file). Empty if none.
spectre_license_stored_token() {
  if [[ -n "${SPECTRE_LICENSE_TOKEN:-}" ]]; then
    printf '%s' "$SPECTRE_LICENSE_TOKEN"
    return 0
  fi
  local f
  f="$(spectre_license_token_file)" || return 0
  [[ -r "$f" ]] && cat "$f" 2>/dev/null
  return 0
}

# Decode base64url into a file (binary-safe; never route through a bash var).
spectre_license_b64url_to_file() {
  local s="$1" out="$2"
  s="${s//-/+}"; s="${s//_/\/}"
  case $(( ${#s} % 4 )) in
    2) s="${s}==" ;;
    3) s="${s}=" ;;
  esac
  printf '%s' "$s" | base64 -d > "$out" 2>/dev/null
}

# Verify an Ed25519 compact token (header.payload.signature, base64url) against
# a PEM public key. Returns: 0 valid, 1 invalid, 2 verification tooling
# unavailable (caller should fall back to online).
spectre_license_verify_offline() {
  local token="$1" pubkey="$2"
  [[ -r "$pubkey" ]] || return 2
  command -v openssl >/dev/null 2>&1 || return 2
  # The key must actually be an Ed25519 key (otherwise verification is
  # unsupported, not "invalid").
  openssl pkey -pubin -in "$pubkey" -noout -text 2>/dev/null | grep -qi ED25519 || return 2
  case "$token" in
    *.*.*) ;;
    *) return 1 ;;
  esac
  local h p s rest
  h="${token%%.*}"; rest="${token#*.}"; p="${rest%%.*}"; s="${rest#*.}"
  [[ -n "$h" && -n "$p" && -n "$s" ]] || return 1
  local tmp
  tmp="$(mktemp -d 2>/dev/null)" || return 2
  if ! spectre_license_b64url_to_file "$s" "$tmp/sig"; then
    rm -rf "$tmp"; return 2
  fi
  [[ -s "$tmp/sig" ]] || { rm -rf "$tmp"; return 1; }
  printf '%s' "${h}.${p}" > "$tmp/msg"
  local rc=0
  openssl pkeyutl -verify -pubin -inkey "$pubkey" -rawin \
    -in "$tmp/msg" -sigfile "$tmp/sig" >/dev/null 2>&1 || rc=1
  rm -rf "$tmp"
  return $rc
}

# Best-effort expiry check (requires jq; if absent, assume not expired so a
# validly signed token still works offline rather than falsely denying).
# Returns 0 if expired, 1 otherwise/unknown.
spectre_license_token_expired() {
  local token="$1"
  command -v jq >/dev/null 2>&1 || return 1
  command -v openssl >/dev/null 2>&1 || return 1
  local rest p payload tmp exp
  rest="${token#*.}"; p="${rest%%.*}"
  tmp="$(mktemp 2>/dev/null)" || return 1
  if ! spectre_license_b64url_to_file "$p" "$tmp"; then
    rm -f "$tmp"; return 1
  fi
  # Offline boundary = earliest of exp and offline_until (SDK parity).
  exp="$(jq -r '([.exp, .offline_until] | map(select(. != null)) | min) // empty' "$tmp" 2>/dev/null)"
  rm -f "$tmp"
  [[ -z "$exp" || "$exp" == "null" ]] && return 1
  [[ "$(date +%s)" -ge "$exp" ]]
}

# Best-effort audience claim (requires jq; prints empty if unavailable).
spectre_license_token_aud() {
  local token="$1"
  command -v jq >/dev/null 2>&1 || return 0
  command -v openssl >/dev/null 2>&1 || return 0
  local rest p payload tmp aud
  rest="${token#*.}"; p="${rest%%.*}"
  tmp="$(mktemp 2>/dev/null)" || return 0
  if ! spectre_license_b64url_to_file "$p" "$tmp" 2>/dev/null; then
    rm -f "$tmp"; return 0
  fi
  aud="$(jq -r '.aud // empty' "$tmp" 2>/dev/null)"
  rm -f "$tmp"
  printf '%s' "$aud"
}

# Check the license when enforcement is enabled. Returns 0 if the build is not
# enforcing, or when a valid offline token or a valid online key is available.
spectre_require_license() {
  local product="${1:-spectre-security}"
  if [[ "${DEVTOOLS_ENFORCE:-0}" != "1" ]]; then
    return 0
  fi

  local key="${DEVTOOLS_LICENSE_KEY:-}"
  local token pubkey rc
  token="$(spectre_license_stored_token)"
  pubkey="$(spectre_license_public_key 2>/dev/null || true)"

  # 1) Offline: valid, unexpired cached token -> allow without network.
  if [[ -n "$token" && -n "$pubkey" ]]; then
    spectre_license_verify_offline "$token" "$pubkey"
    rc=$?
    if [[ $rc -eq 0 ]]; then
      local aud
      aud="$(spectre_license_token_aud "$token")"
      if [[ -n "$aud" && "$aud" != "$product" ]]; then
        rc=1 # token issued for a different product
      elif spectre_license_token_expired "$token"; then
        : # expired offline token -> try online refresh if a key is present
      else
        return 0
      fi
    elif [[ $rc -eq 1 && -z "$key" ]]; then
      echo "license token is invalid and no DEVTOOLS_LICENSE_KEY was provided (set DEVTOOLS_LICENSE_KEY or refresh your license)" >&2
      return 1
    fi
    # rc==2 (tooling unavailable) or rc==1 with a key -> fall through to online.
  fi

  # 2) Online: require the key, validate, and cache the returned token.
  if [[ -z "$key" ]]; then
    echo "DEVTOOLS_ENFORCE=1 but no valid offline license and DEVTOOLS_LICENSE_KEY is not set" >&2
    return 1
  fi
  local server="${LICENSE_SERVER:-https://arcvanti-devtools.fly.dev}"
  server="${server%/}"
  case "$server" in
    https://*|http://localhost*|http://127.0.0.1*|http://'[::1]'*) ;;
    *) echo "LICENSE_SERVER must use https" >&2; return 1 ;;
  esac
  local body response
  body=$(printf '{"key":"%s","product":"%s"}' "$key" "$product")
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

  # Best-effort: persist the signed token for future offline checks.
  if [[ -n "$pubkey" ]]; then
    local returned tf
    returned=$(printf '%s' "$response" \
      | sed -n 's/.*"token"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -1)
    if [[ -n "$returned" ]]; then
      tf="$(spectre_license_token_file 2>/dev/null || true)"
      if [[ -n "$tf" ]]; then
        mkdir -p "$(dirname "$tf")" 2>/dev/null && printf '%s' "$returned" > "$tf" 2>/dev/null || true
      fi
    fi
  fi
  return 0
}