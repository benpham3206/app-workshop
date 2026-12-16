#!/bin/sh
# Sends one test push to this app, to try the token, the silent push, and a tap, with no server.
#
#   scripts/push.sh simulator [MESSAGE]
#   scripts/push.sh apple DEVICE_TOKEN --key AuthKey_ABC123.p8 --key-id ABC123 --team TEAMID [--production] [MESSAGE]
#   scripts/push.sh silent simulator
#
# `simulator` sends the push to the booted iOS Simulator with `xcrun simctl push`, which needs no key. Boot one, run the app
# on it, and turn a notification switch on first.
#
# `apple` sends it through Apple's service, to a real device, with a token key from your developer account (Certificates,
# Identifiers & Profiles, Keys, Apple Push Notifications service). The key stays on your disk: pass its path, and never put
# it in this repository. The device token is the one the app received; the Notifications screen can show it. The push goes
# to the development server unless you pass --production. App Store delivery needs the paid Apple Developer Program.
#
# `silent` sends a push with no alert and `content-available`, which the app's silent-push handler answers.
#
# The bundle id comes from BUNDLE_ID, else from product.json, else com.example plus the product's slug. APNS_HOST overrides
# the server name.
set -eu
CDPATH= cd "$(dirname "$0")/.."

usage() {
  sed -n '2,/^set -eu/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//' >&2
  exit 2
}

bundle() {
  if [ -n "${BUNDLE_ID:-}" ]; then printf '%s' "$BUNDLE_ID"; return; fi
  python3 - <<'PY'
import json
try:
    product = json.load(open("product.json"))["product"]
    print(product.get("bundle_id") or "com.example." + product["slug"], end="")
except (OSError, KeyError, ValueError):
    print("com.example.app", end="")
PY
}

# The payload as JSON. Arguments: kind (alert or silent), then the message.
payload() {
  python3 - "$1" "$2" <<'PY'
import json, sys
kind, message = sys.argv[1], sys.argv[2]
aps = {"content-available": 1} if kind == "silent" else {"alert": {"title": "Test", "body": message}, "sound": "default"}
print(json.dumps({"aps": aps}))
PY
}

# A provider token for Apple's service: ES256, signed with the .p8 key. openssl signs, and writes the signature as DER. A
# JWT wants the two 32-byte numbers side by side, so python3 puts them so. Arguments: key file, key id, team id.
token() {
  python3 - "$1" "$2" "$3" <<'PY'
import base64, json, subprocess, sys, time
key, key_id, team = sys.argv[1:4]

def b64url(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=")

def part(value):
    return b64url(json.dumps(value, separators=(",", ":")).encode())

signing = part({"alg": "ES256", "kid": key_id}) + b"." + part({"iss": team, "iat": int(time.time())})
der = subprocess.run(["openssl", "dgst", "-sha256", "-sign", key], input=signing, capture_output=True, check=True).stdout
index = 2 + (der[1] - 0x80 if der[1] & 0x80 else 0)
numbers = []
for _ in range(2):
    size = der[index + 1]
    numbers.append(der[index + 2:index + 2 + size].lstrip(b"\0").rjust(32, b"\0"))
    index += 2 + size
print((signing + b"." + b64url(b"".join(numbers))).decode(), end="")
PY
}

[ $# -ge 1 ] || usage
mode=$1; shift

case "$mode" in
  simulator|silent)
    kind=alert
    if [ "$mode" = silent ]; then
      [ "${1:-}" = simulator ] || usage
      kind=silent; shift
    fi
    file=$(mktemp "${TMPDIR:-/tmp}/push.XXXXXX")
    trap 'rm -f "$file"' EXIT
    payload "$kind" "${1:-A test notification.}" > "$file"
    xcrun simctl push booted "$(bundle)" "$file"
    ;;
  apple)
    [ $# -ge 1 ] || usage
    device=$1; shift
    key=; key_id=; team=; host=${APNS_HOST:-api.sandbox.push.apple.com}; message="A test notification."
    while [ $# -gt 0 ]; do
      case "$1" in
        --key) key=${2:?--key needs a path}; shift 2 ;;
        --key-id) key_id=${2:?--key-id needs the key id}; shift 2 ;;
        --team) team=${2:?--team needs your team id}; shift 2 ;;
        --production) host=${APNS_HOST:-api.push.apple.com}; shift ;;
        *) message=$1; shift ;;
      esac
    done
    [ -n "$key" ] && [ -n "$key_id" ] && [ -n "$team" ] || usage
    [ -r "$key" ] || { echo "Cannot read the key at $key." >&2; exit 1; }
    curl --silent --show-error --http2 --fail-with-body \
      --header "authorization: bearer $(token "$key" "$key_id" "$team")" \
      --header "apns-topic: $(bundle)" --header "apns-push-type: alert" \
      --data "$(payload alert "$message")" \
      "https://$host/3/device/$device"
    echo "Sent to $host."
    ;;
  *) usage ;;
esac
