# Shared by build.sh and package-dmg.sh, both run from the swift directory.
APP_NAME="Meeting Recorder"
BUNDLE_ID="gg.anton.meeting-recorder"
VERSION="1.0.0"
BUILD_NUMBER="1"

build_release() {
    swift build -c release --product MeetingRecorder "$@"
}

assemble_app() {
    local app="$1" identity="$2" bundle
    mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
    cp .build/release/MeetingRecorder "$app/Contents/MacOS/"
    cp ../AppIcon.icns "$app/Contents/Resources/"
    for bundle in .build/release/*.bundle; do
        if [[ -d "$bundle" ]]; then
            cp -R "$bundle" "$app/Contents/Resources/"
        fi
    done

    cat > "$app/Contents/Info.plist" << PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
  "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleDisplayName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleExecutable</key>
    <string>MeetingRecorder</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <!-- LSUIElement removed: the app launches with a window and dock icon.
         MainView toggles NSApp.activationPolicy between .regular (window open)
         and .accessory (window closed, menu-bar-only). -->
    <key>NSMicrophoneUsageDescription</key>
    <string>Meeting Recorder needs microphone access to record your meetings.</string>
    <key>NSScreenCaptureUsageDescription</key>
    <string>Meeting Recorder captures system audio output so both sides of video calls are recorded.</string>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
PLIST

    printf 'APPL????' > "$app/Contents/PkgInfo"

    xattr -cr "$app"
    codesign --force --sign "$identity" --entitlements build/entitlements.plist "$app"
    codesign --verify --deep --strict "$app"
}
