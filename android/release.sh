#!/bin/bash
# Builds the release APK. Usage: ./release.sh 1.0.0 12     (version name, version code)
# Needs android/keystore.properties for a distributable build; without it the APK is debug-signed and for testing only.
set -e
cd "$(dirname "$0")"
export JAVA_HOME=${JAVA_HOME:-/opt/homebrew/opt/openjdk@17} ANDROID_HOME=${ANDROID_HOME:-$HOME/Library/Android/sdk}
# Everything that can be checked without a device: every module's unit tests (navigation, network security, data, playback), Android lint, and the dependency report, which stops the build
# when a library has a reported vulnerability or could not be checked. There is no switch around it; the only override is a signed, expiring entry in Scripts/risk-acceptances.json.
./gradlew testDebugUnitTest lintRelease
mkdir -p dist/security
python3 ../Scripts/audit-dependencies.py --strict --scope android --report "dist/security/dependencies-android-${1:-0.2.0}.json" --android-sbom "dist/security/sbom-android-${1:-0.2.0}.cdx.json" || { echo "✘ dependency check did not come back clean (see above)."; exit 1; }
# With a Fire TV or phone connected and CONNECTED=1, the tests that need a device run too.
[ "${CONNECTED:-}" = "1" ] && ./gradlew connectedDebugAndroidTest
# What's New: the notes for this exact version must exist, so the screen shown after an update never describes an older release.
python3 -I - "${1:-0.2.0}" ../macos/Resources/WhatsNew.json <<'PY' || { echo "error: macos/Resources/WhatsNew.json has no \"android\" entry for ${1:-0.2.0}. Add this release's notes (newest first) and build again." >&2; exit 1; }
import json, sys
v, path = sys.argv[1], sys.argv[2]
sys.exit(0 if any(r["version"] == v and r["rows"] for r in json.load(open(path))["android"]) else 1)
PY
./gradlew :app:assembleRelease -PappVersionName="${1:-0.2.0}" -PappVersionCode="${2:-1}"
APK=app/build/outputs/apk/release/app-release.apk
# The built-in TMDB token must be in no file git can see and in no string of the APK (pass or fail only; the token is never printed).
scripts/check-no-secrets.sh "$APK" || { echo "✘ secret scan failed."; exit 1; }
[ -f keystore.properties ] || echo "WARNING: no keystore.properties; this APK is signed with the debug key. Test only."
ls -l "$APK"
