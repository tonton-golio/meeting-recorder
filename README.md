# Meeting Recorder

Record both sides of a call from the macOS menu bar, review who said what, and save a timestamped Markdown transcript. Transcription and speaker matching run on your Mac.

[![Build](https://github.com/tonton-golio/meeting-recorder/actions/workflows/build.yml/badge.svg)](https://github.com/tonton-golio/meeting-recorder/actions/workflows/build.yml)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-blue)
![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-required-orange)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

## Download

[Download the latest release](https://github.com/tonton-golio/meeting-recorder/releases/latest) and choose the `.dmg` under **Assets**.

**Requirements** — An Apple Silicon Mac (M1 or later) running macOS 14 Sonoma or later. Connect to the internet for the first model downloads and when switching to a new model.

1. Open the downloaded DMG.
2. Drag **Meeting Recorder** onto the **Applications** folder in the disk image.
3. Eject the disk image and open **Meeting Recorder** from Applications.

### First launch

The app is **ad-hoc signed and not notarized by Apple**. Only proceed if you trust the download and have verified its source.

- In Finder, right-click **Meeting Recorder** in Applications and choose **Open**. Confirm if prompted.
- If macOS blocks the app because it cannot verify the developer, go to **System Settings → Privacy & Security** after the first launch attempt. Click **Open Anyway**, then confirm. See [Apple’s guide to opening downloaded apps](https://support.apple.com/en-us/102445).

For a verified copy, the following Terminal command removes the quarantine attribute from this app. It bypasses the first-launch check.

```sh
xattr -dr com.apple.quarantine "/Applications/Meeting Recorder.app"
```

### Permissions

| Permission | What it enables |
| --- | --- |
| Microphone | Required to record your voice or an in-person meeting. |
| Screen & System Audio Recording (Screen Recording on some versions) | Optional. Captures sound from other apps, including remote participants. Without it, recording continues with the microphone alone. |
| Notifications | Optional. Shows alerts when transcription starts or a file is saved. |

If system audio is missing after granting permission, quit and reopen the app. macOS may ask for permissions again after an update.

## Record and review

1. Get everyone’s permission to record. Start and stop from the menu bar or use **Control–Option–R**.
2. [WhisperKit](https://github.com/argmaxinc/WhisperKit) transcribes the audio on device. [FluidAudio](https://github.com/FluidInference/FluidAudio) separates speakers. The app uses the microphone and system audio tracks to help distinguish similar voices.
3. Review speaker labels, correct mistakes, and optionally save voice samples in **People** for future meetings.
4. Save the transcript as Markdown with YAML front matter and optional Obsidian links. Settings lets you choose the output folder, automatic transcription, automatic saving, and audio retention.

The default data folder is `~/.meeting-recorder/`. The `recordings/` folder holds the index, mixed audio and separate tracks. The `people/` folder holds voice samples and speaker profiles. Saved Markdown goes to `meetings/` by default. Keep these folders private.

## Build from source

Use Xcode with Swift 6.2 or later for the pinned dependencies. Swift Package Manager downloads dependencies on the first build.

```sh
git clone https://github.com/tonton-golio/meeting-recorder.git
cd meeting-recorder/swift
swift build -c release --product MeetingRecorder
```

This compiles the executable in `.build/release/`. To build and install a developer copy, run `./build.sh` from `swift/`. **This replaces any existing `/Applications/Meeting Recorder.app`.** The script uses a local `MeetingRecorder Dev` signing identity if available and otherwise signs ad hoc.

### Build the DMG

From `swift/`, run the packaging script directly. It builds and signs a fresh app under `swift/.dmg-stage/` and leaves installed apps untouched.

```sh
./package-dmg.sh
```

The script verifies the compressed disk image and writes it to the repository’s `release/` folder. For v1.0.0 the file is `release/MeetingRecorder-1.0.0.dmg`. If Finder automation or writable disk images are unavailable, the DMG uses the default Finder layout.

## Versioning

Releases use semantic versioning and Git tags of the form `vX.Y.Z`. Set `VERSION` in [swift/app-bundle.sh](swift/app-bundle.sh) for the app version and DMG filename. Increment `BUILD_NUMBER` for the internal bundle build. See the [changelog](CHANGELOG.md).

## Technical notes

- [Product specification](docs/SPEC.md)
- [Speaker identification and matching](docs/SPEAKER_IDENTIFICATION_EXPERIMENTS.md)
- [System audio capture diagnostics](docs/SYSTEM_AUDIO_CAPTURE_EXPERIMENTS.md)
- [Architecture and component guide](CLAUDE.md)

## License

[MIT](LICENSE)
