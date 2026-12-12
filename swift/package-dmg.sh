#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
source ./app-bundle.sh

build_release "$@"

release_dir="${RELEASE_DIR:-../release}"
mkdir -p .dmg-stage "$release_dir"
work=$(mktemp -d "$PWD/.dmg-stage/build.XXXXXX")
payload="$work/payload"
mount="$work/mount"
image="$work/writable.dmg"
name="MeetingRecorder-$VERSION.dmg"
mounted=false

cleanup() {
    if [[ "$mounted" == true ]]; then
        hdiutil detach "$mount" || return 1
    fi
    rm -rf "$work"
}
trap cleanup EXIT

mkdir "$payload" "$mount"
assemble_app "$payload/$APP_NAME.app" -
ln -s /Applications "$payload/Applications"

# Address the mounted copy by path, even if another volume has the same name.
set_finder_layout() {
    osascript - "$mount/$APP_NAME.app" <<'APPLESCRIPT'
on run argv
    set appFile to POSIX file (item 1 of argv) as alias
    with timeout of 15 seconds
        tell application "/System/Library/CoreServices/Finder.app"
            set imageDisk to disk of appFile
            open imageDisk
            delay 1
            set imageWindow to container window of imageDisk
            set current view of imageWindow to icon view
            set toolbar visible of imageWindow to false
            set statusbar visible of imageWindow to false
            set bounds of imageWindow to {160, 140, 700, 520}
            set viewOptions to icon view options of imageWindow
            set arrangement of viewOptions to not arranged
            set icon size of viewOptions to 112
            set position of item "Meeting Recorder.app" of imageDisk to {135, 160}
            set position of item "Applications" of imageDisk to {405, 160}
            update imageDisk without registering applications
            delay 1
            close imageWindow
            delay 2
        end tell
    end timeout
end run
APPLESCRIPT
}

if [[ "${DMG_LAYOUT:-finder}" != plain ]] &&
    hdiutil create -fs HFS+ -volname "$APP_NAME" -srcfolder "$payload" -format UDRW "$image" &&
    hdiutil attach -readwrite -nobrowse -mountpoint "$mount" "$image"; then
    mounted=true
    if ! set_finder_layout || [[ ! -f "$mount/.DS_Store" ]]; then
        echo "Finder layout unavailable. Using the default icon positions." >&2
    fi
    hdiutil detach "$mount"
    mounted=false
else
    # Some build environments allow file-based images but no virtual disks.
    echo "Using the default Finder layout." >&2
    image="$work/plain.dmg"
    hdiutil makehybrid -hfs -hfs-volume-name "$APP_NAME" -hfs-openfolder "$payload" \
        -o "$image" "$payload"
fi

hdiutil convert "$image" -format UDZO -o "$work/$name"
hdiutil verify "$work/$name"
mv -f "$work/$name" "$release_dir/$name"
echo "Created $release_dir/$name"
