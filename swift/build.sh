#!/bin/bash
set -eu
cd "$(dirname "$0")"
source ./app-bundle.sh

build_release "$@"

# A stable local signing identity lets macOS remember permissions across rebuilds.
SIGN_HASH=$(security find-identity -v -p codesigning 2>/dev/null |
    awk '/"MeetingRecorder Dev"/ { print $2; exit }')
if [[ -z "$SIGN_HASH" ]]; then
    echo "Signing ad hoc. You may need to grant recording permissions again."
fi

APP="/Applications/$APP_NAME.app"
rm -rf "$APP"
assemble_app "$APP" "${SIGN_HASH:--}"
echo "Installed $APP"
