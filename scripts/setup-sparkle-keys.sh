#!/usr/bin/env bash
# Generates (or reuses) a Sparkle EdDSA (Ed25519) signing keypair for BlueFlip,
# writes SUPublicEDKey into Resources/Info.plist, and optionally uploads
# SPARKLE_PRIVATE_KEY to GitHub Actions secrets via `gh`.
#
# Usage:
#   ./scripts/setup-sparkle-keys.sh [--upload-secret] [--account <name>]
set -euo pipefail
cd "$(dirname "$0")/.."

UPLOAD_SECRET=0
ACCOUNT="blueflip"

while [[ $# -gt 0 ]]; do
    case "$1" in
        --upload-secret)
            UPLOAD_SECRET=1
            shift
            ;;
        --account)
            ACCOUNT="$2"
            shift 2
            ;;
        -h|--help)
            sed -n '2,8p' "$0" | sed 's/^# \{0,1\}//'
            exit 0
            ;;
        *)
            echo "Unknown argument: $1" >&2
            exit 1
            ;;
    esac
done

GEN_KEYS="$(find .build/artifacts -path '*/bin/generate_keys' -type f | head -n 1 || true)"
if [[ -z "$GEN_KEYS" || ! -x "$GEN_KEYS" ]]; then
    echo "Resolving SwiftPM packages to fetch Sparkle CLI tools..."
    swift package resolve
    GEN_KEYS="$(find .build/artifacts -path '*/bin/generate_keys' -type f | head -n 1 || true)"
fi

if [[ -z "$GEN_KEYS" || ! -x "$GEN_KEYS" ]]; then
    echo "Error: Could not find Sparkle generate_keys under .build/artifacts" >&2
    exit 1
fi

# Create key in login Keychain if not already present (no-op if it already exists).
"$GEN_KEYS" --account "$ACCOUNT" >/dev/null
PUB_KEY="$("$GEN_KEYS" --account "$ACCOUNT" -p | tr -d '\r\n')"

if [[ -z "$PUB_KEY" ]]; then
    echo "Error: Failed to read Sparkle public key from Keychain." >&2
    exit 1
fi

PLIST="Resources/Info.plist"
if /usr/libexec/PlistBuddy -c "Print :SUPublicEDKey" "$PLIST" >/dev/null 2>&1; then
    /usr/libexec/PlistBuddy -c "Set :SUPublicEDKey $PUB_KEY" "$PLIST"
else
    /usr/libexec/PlistBuddy -c "Add :SUPublicEDKey string $PUB_KEY" "$PLIST"
fi

echo "Updated $PLIST with SUPublicEDKey: $PUB_KEY"

if [[ "$UPLOAD_SECRET" -eq 1 ]]; then
    TMP_DIR="$(mktemp -d)"
    trap 'rm -rf "$TMP_DIR"' EXIT
    chmod 700 "$TMP_DIR"
    TMP_KEY="$TMP_DIR/sparkle_ed_key"
    "$GEN_KEYS" --account "$ACCOUNT" -x "$TMP_KEY"
    gh secret set SPARKLE_PRIVATE_KEY < "$TMP_KEY"
    echo "Uploaded SPARKLE_PRIVATE_KEY to GitHub Actions secrets."
else
    echo ""
    echo "Next step (after creating your GitHub repo):"
    echo "  ./scripts/setup-sparkle-keys.sh --upload-secret"
    echo "Or export manually to GitHub → Settings → Secrets and variables → Actions → SPARKLE_PRIVATE_KEY:"
    echo "  $GEN_KEYS --account $ACCOUNT -x /tmp/sparkle_ed_key && gh secret set SPARKLE_PRIVATE_KEY < /tmp/sparkle_ed_key && rm -f /tmp/sparkle_ed_key"
fi
