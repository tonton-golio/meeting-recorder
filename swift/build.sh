#!/bin/bash
set -eu
cd "$(dirname "$0")"
source ./app-bundle.sh

build_release "$@"

# A stable local signing identity lets macOS remember permissions across rebuilds.
identity="${SIGN_IDENTITY:-}"
if [[ -z "$identity" ]]; then
    identity=$(security find-identity -v -p codesigning 2>/dev/null |
        awk '/"MeetingRecorder Dev"/ { print $2; exit }')
fi
if [[ -z "$identity" || "$identity" == "-" ]]; then
    echo "Signing ad hoc. You may need to grant recording permissions again."
fi

# Prepare and verify the replacement before moving the installed copy.
destination="${INSTALL_DIR:-/Applications}"
mkdir -p "$destination"
work=$(mktemp -d "$destination/.meeting-recorder.XXXXXX")
app="$destination/$APP_NAME.app"
cleanup() {
    if [[ -d "$work/previous.app" && ! -e "$app" ]]; then
        mv "$work/previous.app" "$app" || return 1
    fi
    rm -rf "$work"
}
trap cleanup EXIT
assemble_app "$work/$APP_NAME.app" "${identity:--}"
if [[ -e "$app" ]]; then
    mv "$app" "$work/previous.app"
fi
mv "$work/$APP_NAME.app" "$app"
echo "Installed $app"
