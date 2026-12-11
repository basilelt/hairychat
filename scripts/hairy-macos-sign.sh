#!/usr/bin/env bash
set -euo pipefail

usage() {
  echo "usage: $0 import                         (env SIGN_P12_BASE64, SIGN_P12_PASSWORD; prints the identity hash)" >&2
  echo "       $0 sign <app> <identity> <entitlements>" >&2
  echo "       $0 notarize <app>                 (env NOTARY_KEY_ID, NOTARY_ISSUER_ID, NOTARY_KEY_PATH)" >&2
  echo "       $0 verify <app> <team-id>" >&2
  exit 2
}

fail() {
  echo "::error title=macOS signing::$*" >&2
  exit 1
}

import() {
  : "${SIGN_P12_BASE64:?SIGN_P12_BASE64 is empty}"
  : "${SIGN_P12_PASSWORD:?SIGN_P12_PASSWORD is empty}"
  local dir kc kcpw identity
  dir=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/sign.XXXXXX")
  kc="$dir/hairychat-sign.keychain-db"
  kcpw=$(openssl rand -hex 24)
  printf '%s' "$SIGN_P12_BASE64" | base64 --decode >"$dir/identity.p12"
  security create-keychain -p "$kcpw" "$kc"
  security set-keychain-settings -lut 21600 "$kc"
  security unlock-keychain -p "$kcpw" "$kc"
  security import "$dir/identity.p12" -k "$kc" -P "$SIGN_P12_PASSWORD" -f pkcs12 -T /usr/bin/codesign -T /usr/bin/security >/dev/null
  rm -f "$dir/identity.p12"
  security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$kcpw" "$kc" >/dev/null
  local existing=() k
  while IFS= read -r k; do
    k=${k//\"/}
    k=${k#"${k%%[![:space:]]*}"}
    [ -n "$k" ] && existing+=("$k")
  done < <(security list-keychains -d user)
  security list-keychains -d user -s "$kc" "${existing[@]}"
  identity=$(security find-identity -v -p codesigning "$kc" | awk '/^ *[0-9]+\) [0-9A-F]{40} "Developer ID Application/{print $2; exit}')
  [ -n "$identity" ] || fail "no Developer ID Application identity in the imported p12 (include the G2 intermediate)"
  if [ -n "${GITHUB_ENV:-}" ]; then
    echo "SIGN_KEYCHAIN=$kc" >>"$GITHUB_ENV"
  fi
  echo "$identity"
}

sign() {
  local app=${1:-} identity=${2:-} ent=${3:-} f n=0
  { [ -d "$app" ] && [ -n "$identity" ] && [ -f "$ent" ]; } || usage
  local opts=(--force --options runtime --timestamp --sign "$identity")
  while IFS= read -r -d '' f; do
    if file -b "$f" | grep -q '^Mach-O'; then
      codesign "${opts[@]}" "$f" || fail "codesign failed for $f"
      n=$((n + 1))
    fi
  done < <(find "$app/Contents" -type f -not -path "$app/Contents/MacOS/*" -print0)
  # nested bundles (frameworks, helper apps) deepest first, then the main app with its entitlements
  while IFS= read -r f; do
    codesign "${opts[@]}" "$f" || fail "codesign failed for $f"
    n=$((n + 1))
  done < <(find "$app/Contents" \( -name '*.framework' -o -name '*.app' -o -name '*.xpc' \) -type d | awk '{ print length, $0 }' | sort -rn | cut -d' ' -f2-)
  codesign "${opts[@]}" --entitlements "$ent" "$app" || fail "codesign failed for $app"
  echo "signed $n nested item(s) and $app"
}

notarize() {
  local app=${1:-} zip
  [ -d "$app" ] || usage
  : "${NOTARY_KEY_ID:?}" "${NOTARY_ISSUER_ID:?}" "${NOTARY_KEY_PATH:?}"
  zip="$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/notarize.XXXXXX")/app.zip"
  ditto -c -k --sequesterRsrc --keepParent "$app" "$zip"
  xcrun notarytool submit "$zip" --key "$NOTARY_KEY_PATH" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER_ID" --wait | tee "$zip.log"
  grep -q 'status: Accepted' "$zip.log" || fail "notarization was not accepted"
  rm -f "$zip" "$zip.log"
  xcrun stapler staple "$app"
}

verify() {
  local app=${1:-} team=${2:-} info gk
  { [ -d "$app" ] && [ -n "$team" ]; } || usage
  codesign --verify --deep --strict --verbose=2 "$app" || fail "codesign --verify failed for $app"
  info=$(codesign -dv --verbose=4 "$app" 2>&1)
  printf '%s\n' "$info"
  grep -q '^Authority=Developer ID Application' <<<"$info" || fail "$app is not signed with a Developer ID"
  grep -q "^TeamIdentifier=$team\$" <<<"$info" || fail "$app is not signed by team $team"
  grep -q 'flags=.*runtime' <<<"$info" || fail "$app has no hardened runtime"
  xcrun stapler validate "$app" || fail "$app has no stapled notarization ticket"
  gk=$(spctl --assess --type execute --verbose=4 "$app" 2>&1) || fail "Gatekeeper rejects $app: $gk"
  echo "$gk"
  grep -q 'source=Notarized Developer ID' <<<"$gk" || fail "Gatekeeper does not accept $app as notarized"
}

case "${1:-}" in
  import) import ;;
  sign) shift; sign "$@" ;;
  notarize) shift; notarize "$@" ;;
  verify) shift; verify "$@" ;;
  *) usage ;;
esac
