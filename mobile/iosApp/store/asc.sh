#!/usr/bin/env bash
# Runs a command with the App Store Connect API key from Infisical through msec (~/dev/mobile-secrets: /shared/apple
# and /apps/statika), like the other apps of the team: ASC_KEY_ID, ASC_ISSUER_ID in the environment, the .p8 in a
# temporary file in ASC_KEY_PATH (deleted afterwards). Run from mobile/, e.g.
#   iosApp/store/asc.sh python3 iosApp/store/tools/asc_setup.py --bundle-id cz.usharik.statika status
# fastlane lanes go through scripts/release.sh instead (scripts/release.sh ios listing).
set -euo pipefail
[ $# -gt 0 ] || { echo "usage: $0 <command> [args…]" >&2; exit 2; }
# already under msec (for example started from scripts/release.sh): the key file is there
if [ -n "${ASC_KEY_PATH:-}" ] && [ -n "${ASC_KEY_ID:-}" ] && [ -n "${ASC_ISSUER_ID:-}" ]; then exec "$@"; fi
MSEC=${MSEC:-$(command -v msec || echo "$HOME/dev/mobile-secrets/bin/msec")}
[ -x "$MSEC" ] || { echo "msec not found: git clone the owner's mobile-secrets into ~/dev/mobile-secrets (see mobile/AGENTS.md)" >&2; exit 1; }
exec "$MSEC" run statika -- "$@"
