# Contributing to Meeting Recorder

Use an Apple silicon Mac with macOS 14 or later and Swift 6.2 or newer. Run these commands from `swift/` before submitting a change.

```sh
swift build -c release
swift run -c release SpeakerMatchingCoreChecks
swift test
```

To test app assembly without replacing an installation, use a temporary destination.

```sh
INSTALL_DIR="$(mktemp -d)" SIGN_IDENTITY=- ./build.sh
```

## Code guide

- `Sources/MeetingRecorderApp.swift` hosts the notch controls and the main window. `AppState` coordinates recording, selection, review, and export on the main actor.
- `AudioRecorder` combines microphone and optional system tracks. `TranscriptionService` transcribes, checkpoints, and identifies speakers. `SpeakerMatchingCore` compares the energy of the two tracks.
- `RecordingStore` owns the recording index. `PeopleStore` manages voice samples. `MarkdownWriter` exports notes, speaker names, and timestamps.
- `Resources/entitlements.plist` and `app-bundle.sh` are shared by both packaging scripts. Set the version and build number in the script. Local builds using a different bundle identifier have separate preferences and permission grants.

## Fixtures and screenshots

Use synthetic audio and temporary directories for tests. Keep personal recordings, transcripts, profiles, and diagnostic logs out of contributions.

Regenerate the four README images from the real SwiftUI views with this command from `swift/`.

```sh
RENDER_SNAPSHOTS=1 swift test --filter snapshots
```

The opt-in test uses a temporary preferences suite, fictional data, and an offscreen hosting view at 2× scale. It writes PNGs to `../assets/` without launching the app. Inspect all four before submitting UI changes.
