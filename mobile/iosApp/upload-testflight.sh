#!/usr/bin/env bash
# Builds the signed iOS app on this Mac and uploads it to App Store Connect (TestFlight / App Review).
# Same as ~/dev/XeroxPhaserPrint/iosApp/upload-testflight.sh and CzechDeclensionQuiz: needs Xcode, XcodeGen, JDK 21
# and the Infisical CLI logged in. The team's Apple Distribution certificate (IOS_DIST_P12_B64, IOS_DIST_P12_PASSWORD,
# IOS_DIST_CERT_ID) and the App Store Connect API key (ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_P8) come from Infisical
# through msec (~/dev/mobile-secrets): /shared/apple and /apps/statika.
# The "Statika App Store" profile is downloaded from App Store Connect with that key. A missing profile is an error
# in archive mode (which changes nothing in App Store Connect) and is created only in the upload modes.
# .github/workflows/testflight.yml is the manual fallback on GitHub; it needs the secrets in the repository.
#
# The normal entry point is fastlane (from mobile/): scripts/release.sh ios build build:<N> (archive) and
# scripts/release.sh ios beta build:<N> [dry_run:true] (archive + upload; a dry run only archives). The lanes also
# write iosApp/Statika/GoogleService-Info.plist from Infisical; run directly, the script expects it to be there.
# Usage (from mobile/): iosApp/upload-testflight.sh <build number> [archive|upload|all]   (default: archive)
# Exactly these arguments: anything else (a third argument, dry_run:true, --dry-run, an unknown mode) is refused
# with exit code 2 before anything happens. There is no default that uploads.
#   archive  signs and archives build/ios/Statika-<build>.xcarchive; sends nothing out (SKIP_DSYM_UPLOAD=YES: no
#            dSYM upload to Crashlytics, that happens only in mode all)
#   upload   exports that archive and uploads it (outward-facing: only when asked)
#   all      archive + upload (what `ios beta` without dry_run runs)
# upload and all work only when the real `ios beta` lane started the script (MSEC_LANE_UPLOAD=1 in its environment).
# The version is mobile/VERSION (shared with Android); the build number must grow with every upload.
set -euo pipefail
cd "$(dirname "$0")/.."
usage() { echo "usage: iosApp/upload-testflight.sh <build number> [archive|upload|all]   (default: archive)" >&2; exit 2; }
if [ $# -lt 1 ] || [ $# -gt 2 ]; then echo "expected 1 or 2 arguments, got $#" >&2; usage; fi
BUILD=$1; MODE=${2-archive}
case "$BUILD" in ""|*[!0-9]*) echo "the build number must be digits only, got '$BUILD'" >&2; usage ;; esac
case "$MODE" in archive|upload|all) ;; *) echo "unknown mode '$MODE'" >&2; usage ;; esac
# Upload modes run only for the real `ios beta` lane, which sets MSEC_LANE_UPLOAD=1 for this process; started by
# hand the script only archives. Checked before any secret is read.
if [ "$MODE" != archive ] && [ "${MSEC_LANE_UPLOAD:-}" != 1 ]; then
    echo "mode '$MODE' uploads to App Store Connect and runs only from the release lane: scripts/release.sh ios beta build:$BUILD" >&2
    exit 2
fi
echo "upload-testflight.sh: build $BUILD, mode $MODE" >&2
PROFILE_NAME="Statika App Store"
BUNDLE_ID=cz.usharik.statika
VERSION=$(tr -d '[:space:]' < VERSION)
[ -d /Applications/Xcode.app ] && export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
[ -z "$(git status --porcelain)" ] || echo "WARNING: uncommitted changes in the build of $(git rev-parse --short=8 HEAD)" >&2

if [ "$MODE" != upload ]; then
    # App Privacy and the privacy policy describe the build with Firebase: without the plist it must not ship.
    PLIST=iosApp/Statika/GoogleService-Info.plist
    # This script never writes the plist: the fastlane lanes do (Msec.firebase!), or msec for a direct run.
    [ -f "$PLIST" ] || { echo "$PLIST is missing: use scripts/release.sh ios build build:$BUILD, or write it with: msec firebase statika \"\$(git rev-parse --show-toplevel)\"" >&2; exit 1; }
    [ "$(plutil -extract BUNDLE_ID raw "$PLIST")" = "$BUNDLE_ID" ] || { echo "$PLIST is not for $BUNDLE_ID" >&2; exit 1; }
    # Release with REPLACE would run without ads (AdMobBridge.ifAvailable() = nil).
    if grep -qE '^\s*ADMOB_(APP|BANNER|INTERSTITIAL)_ID: *REPLACE' iosApp/project.yml; then
        echo "iosApp/project.yml still has the AdMob placeholders" >&2; exit 1
    fi
    python3 iosApp/store/tools/lint_privacy_manifest.py iosApp/Statika/PrivacyInfo.xcprivacy
fi

# Without the secrets in the environment the script starts itself again under msec, which takes them from Infisical.
# The restart happens once (MSEC_REEXEC): a second entry without the secrets is an error, not a loop.
if [ -z "${IOS_DIST_P12_B64:-}" ]; then
    [ -z "${MSEC_REEXEC:-}" ] || { echo "IOS_DIST_P12_B64 is not in Infisical (/shared/apple) or msec did not inject it" >&2; exit 1; }
    MSEC=${MSEC:-$(command -v msec || echo "$HOME/dev/mobile-secrets/bin/msec")}
    [ -x "$MSEC" ] || { echo "msec not found: git clone the owner's mobile-secrets into ~/dev/mobile-secrets (see mobile/AGENTS.md)" >&2; exit 1; }
    MSEC_REEXEC=1 exec "$MSEC" run statika -- "$PWD/iosApp/upload-testflight.sh" "$BUILD" "$MODE"
fi
for v in IOS_DIST_P12_PASSWORD ASC_KEY_ID ASC_ISSUER_ID ASC_KEY_P8; do
    [ -n "${!v:-}" ] || { echo "$v is not set: run through scripts/release.sh (Infisical)" >&2; exit 1; }
done
case "$ASC_KEY_ID" in *[!A-Za-z0-9]*) echo "ASC_KEY_ID has unexpected characters" >&2; exit 1 ;; esac

TMP=$(mktemp -d "${TMPDIR:-/tmp}/statika-sign.XXXXXX"); chmod 700 "$TMP"
TMP=$(cd "$TMP" && pwd -P)   # the canonical path: `security list-keychains` prints it that way
KEYCHAIN="$TMP/signing.keychain-db"; KEYCHAIN_PASSWORD=$(uuidgen)

# The user's keychain search list is shared by every build on this Mac (other apps sign in parallel), so it is
# never restored from a snapshot: this run's keychain is added to / removed from the CURRENT list, and the
# read-modify-write runs under the lock all the apps use. If the list cannot be read, it is not written.
keychain_list() {  # add | remove
    lockf -k -t 120 /tmp/msec-keychain-list.lock bash -c '
        mode=$1; mine=$2; list=()
        out=$(security list-keychains -d user) || { echo "cannot read the keychain search list: left unchanged" >&2; exit 1; }
        while IFS= read -r line; do
            line=${line#"${line%%[![:space:]]*}"}; line=${line#\"}; line=${line%\"}
            if [ -n "$line" ] && [ "$line" != "$mine" ]; then list+=("$line"); fi
        done <<<"$out"
        if [ "$mode" = add ]; then
            security list-keychains -d user -s "$mine" ${list[@]+"${list[@]}"}
        elif [ ${#list[@]} -gt 0 ]; then
            security list-keychains -d user -s "${list[@]}"
        fi' _ "$1" "$KEYCHAIN"
}
cleanup() {  # best effort: every step runs even if the one before failed, the temporary directory always goes
    set +e
    trap - EXIT INT TERM HUP
    keychain_list remove
    security delete-keychain "$KEYCHAIN" 2>/dev/null
    rm -rf "$TMP"
}
trap cleanup EXIT
trap 'cleanup; exit 130' INT
trap 'cleanup; exit 143' TERM
trap 'cleanup; exit 129' HUP

# The certificate in a throwaway keychain, with Apple's intermediates so the identity validates on a fresh Mac.
# The .p12 exists as a file only for the import (`security import` cannot read it from a pipe).
security create-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
security set-keychain-settings -lut 21600 "$KEYCHAIN"
security unlock-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
( umask 077; printf '%s' "$IOS_DIST_P12_B64" | base64 --decode > "$TMP/dist.p12" )
imported=0
security import "$TMP/dist.p12" -P "$IOS_DIST_P12_PASSWORD" -A -t cert -f pkcs12 -k "$KEYCHAIN" || imported=$?
rm -f "$TMP/dist.p12"
[ "$imported" = 0 ] || { echo "the distribution certificate could not be imported" >&2; exit 1; }
security set-key-partition-list -S apple-tool:,apple: -k "$KEYCHAIN_PASSWORD" "$KEYCHAIN" > /dev/null
for ca in AppleWWDRCAG3 AppleWWDRCAG6 AppleRootCA-G3; do
    curl -sSfL -o "$TMP/$ca.cer" "https://www.apple.com/certificateauthority/$ca.cer"
    security import "$TMP/$ca.cer" -k "$KEYCHAIN" -A > /dev/null 2>&1 || true
done
keychain_list add
security find-identity -v -p codesigning "$KEYCHAIN" | grep -q "Apple Distribution" || { echo "No valid Apple Distribution identity" >&2; exit 1; }

# The App Store profile from App Store Connect (ES256 JWT signed through openssl, the key goes in through a pipe,
# not a file); created for the bundle id and the team certificate IOS_DIST_CERT_ID when it does not exist yet.
python3 -I - "$TMP" "$PROFILE_NAME" "$BUNDLE_ID" "$MODE" <<'PY'
import base64, json, os, subprocess, sys, time, urllib.parse, urllib.request
tmp, name, bundle, mode = sys.argv[1:]; kid = os.environ["ASC_KEY_ID"]; iss = os.environ["ASC_ISSUER_ID"]
b64 = lambda b: base64.urlsafe_b64encode(b).rstrip(b"=").decode()
now = int(time.time())
header = b64(json.dumps({"alg": "ES256", "kid": kid, "typ": "JWT"}).encode())
claims = b64(json.dumps({"iss": iss, "aud": "appstoreconnect-v1", "iat": now, "exp": now + 600}).encode())
data = os.path.join(tmp, "jwt.bin"); open(data, "wb").write(f"{header}.{claims}".encode())
der = subprocess.run(["openssl", "dgst", "-sha256", "-sign", "/dev/stdin", data], input=os.environ["ASC_KEY_P8"].encode() + b"\n",
                     capture_output=True, check=True).stdout
i = 2; l = der[i + 1]; r = der[i + 2:i + 2 + l]; i += 2 + l; l = der[i + 1]; s = der[i + 2:i + 2 + l]
token = f"{header}.{claims}." + b64(r[-32:].rjust(32, b"\0") + s[-32:].rjust(32, b"\0"))
def api(path, body=None):
    req = urllib.request.Request("https://api.appstoreconnect.apple.com" + path, method="POST" if body else "GET",
                                 data=json.dumps(body).encode() if body else None,
                                 headers={"Authorization": "Bearer " + token, "Content-Type": "application/json"})
    return json.load(urllib.request.urlopen(req))["data"]
profiles = api("/v1/profiles?filter[name]=" + urllib.parse.quote(name)
               + "&filter[profileState]=ACTIVE&fields[profiles]=name,uuid,profileContent")
if profiles:
    profile = profiles[0]
elif mode == "archive":
    # archive mode is the dry run: it reads from App Store Connect and never creates anything there
    sys.exit(f"no active provisioning profile '{name}' in App Store Connect. Archive mode does not create it: "
             "create it in the developer portal, or let a real upload (mode all, on the owner's request) create it")
else:
    bundles = [b for b in api("/v1/bundleIds?filter[identifier]=" + bundle) if b["attributes"]["identifier"] == bundle]
    if not bundles: sys.exit(f"bundle id {bundle} is not registered (Certificates, Identifiers & Profiles)")
    profile = api("/v1/profiles", {"data": {"type": "profiles",
        "attributes": {"name": name, "profileType": "IOS_APP_STORE"},
        "relationships": {"bundleId": {"data": {"type": "bundleIds", "id": bundles[0]["id"]}},
                          "certificates": {"data": [{"type": "certificates", "id": os.environ["IOS_DIST_CERT_ID"]}]}}}})
    print("profile created")
open(os.path.join(tmp, "appstore.mobileprovision"), "wb").write(base64.b64decode(profile["attributes"]["profileContent"]))
print("profile:", profile["attributes"]["name"], profile["attributes"]["uuid"])
PY
PROFILES="$HOME/Library/MobileDevice/Provisioning Profiles"; mkdir -p "$PROFILES"
UUID=$(security cms -D -i "$TMP/appstore.mobileprovision" | plutil -extract UUID raw -)
cp "$TMP/appstore.mobileprovision" "$PROFILES/$UUID.mobileprovision"

ARCHIVE="$PWD/build/ios/Statika-$BUILD.xcarchive"
if [ "$MODE" = archive ] || [ "$MODE" = all ]; then
    export JAVA_HOME="${JAVA_HOME:-$(/usr/libexec/java_home -v 21 2>/dev/null || /usr/libexec/java_home)}"
    # msec also puts the Android AdMob ids (/apps/statika/config) into the environment under the names of the
    # build settings of iosApp/project.yml; the iOS ids are the ones in project.yml and must not be shadowed.
    unset ADMOB_APP_ID ADMOB_BANNER_ID ADMOB_INTERSTITIAL_ID
    # archive alone is the dry run: it must not send anything out (the dSYM upload to Crashlytics of project.yml)
    SKIP_DSYM=; [ "$MODE" != archive ] || SKIP_DSYM=SKIP_DSYM_UPLOAD=YES
    IOS_ADMOB_APP_ID=$(sed -n '/^        Release:/,/^  [A-Za-z]/p' iosApp/project.yml | sed -n 's/^ *ADMOB_APP_ID: *//p' | head -1)
    (cd iosApp && xcodegen generate)
    xcodebuild archive -project iosApp/Statika.xcodeproj -scheme Statika -configuration Release \
        -destination 'generic/platform=iOS' -archivePath "$ARCHIVE" \
        MARKETING_VERSION="$VERSION" CURRENT_PROJECT_VERSION="$BUILD" ${SKIP_DSYM:+"$SKIP_DSYM"} -quiet
    # Invalid privacy manifests are rejected only after the upload (ITMS-91064, TN3181); no ATT in this app.
    APP="$ARCHIVE/Products/Applications/Statika.app"
    fail=0
    while IFS= read -r m; do
        t=$(plutil -extract NSPrivacyTracking raw "$m" 2>/dev/null || echo absent)
        n=$(plutil -extract NSPrivacyTrackingDomains raw "$m" 2>/dev/null || echo 0)
        if [ "$t" = true ] && [ "$n" = 0 ]; then echo "$m: NSPrivacyTracking true without domains" >&2; fail=1; fi
        if [ "$t" != true ] && [ "$n" != 0 ]; then echo "$m: tracking domains without NSPrivacyTracking" >&2; fail=1; fi
    done < <(find "$APP" -name PrivacyInfo.xcprivacy)
    if plutil -extract NSUserTrackingUsageDescription raw "$APP/Info.plist" > /dev/null 2>&1; then
        echo "Info.plist has NSUserTrackingUsageDescription, but App Privacy says no tracking" >&2; fail=1
    fi
    if [ -z "$IOS_ADMOB_APP_ID" ] || [ "$(plutil -extract GADApplicationIdentifier raw "$APP/Info.plist")" != "$IOS_ADMOB_APP_ID" ]; then
        echo "GADApplicationIdentifier of the archive is not the Release ADMOB_APP_ID of iosApp/project.yml" >&2; fail=1
    fi
    [ $fail = 0 ] || exit 1
    echo "Archived $(plutil -extract ApplicationProperties.CFBundleShortVersionString raw "$ARCHIVE/Info.plist") ($(plutil -extract ApplicationProperties.CFBundleVersion raw "$ARCHIVE/Info.plist")): $ARCHIVE"
fi
if [ "$MODE" = upload ] || [ "$MODE" = all ]; then
    cat > "$TMP/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>upload</string>
  <key>teamID</key><string>B7PSU5B367</string>
  <key>signingStyle</key><string>manual</string>
  <key>provisioningProfiles</key><dict><key>$BUNDLE_ID</key><string>$PROFILE_NAME</string></dict>
  <key>uploadSymbols</key><true/>
  <key>manageAppVersionAndBuildNumber</key><false/>
</dict></plist>
PLIST
    # xcodebuild needs the API key as a file: the one msec made (ASC_KEY_PATH), otherwise one that lives for this command only
    KEY_FILE=${ASC_KEY_PATH:-}
    if [ -z "$KEY_FILE" ] || [ ! -f "$KEY_FILE" ]; then
        KEY_FILE="$TMP/AuthKey_$ASC_KEY_ID.p8"; ( umask 077; printf '%s\n' "$ASC_KEY_P8" > "$KEY_FILE" )
    fi
    exported=0
    xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist "$TMP/ExportOptions.plist" -exportPath "$TMP/export" \
        -authenticationKeyPath "$KEY_FILE" -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID" || exported=$?
    rm -f "$TMP/AuthKey_$ASC_KEY_ID.p8"
    [ "$exported" = 0 ] || exit "$exported"
    echo "Uploaded $VERSION ($BUILD); App Store Connect processes it in a few minutes."
fi
