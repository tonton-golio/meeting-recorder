# Meeting Recorder

Record both sides of a call from the macOS notch. Review a timestamped transcript, correct speaker labels, and save your notes as Markdown. Transcription and speaker matching run on your Mac.

[Download the latest release](https://github.com/tonton-golio/meeting-recorder/releases/latest) · [Changelog](CHANGELOG.md) · [Contributing](CONTRIBUTING.md) · [MIT license](LICENSE)

## Screenshots

<p>
  <img src="assets/notch-idle.png" width="46%" alt="Idle notch panel with recent recordings and a Record button">
  <img src="assets/notch-recording.png" width="46%" alt="Active notch panel showing elapsed time and Stop Recording">
</p>

**Recording detail** · Click a timestamp to play that part of the meeting.

![Q2 Launch Planning with speaker labels, transcript editing, and playback controls](assets/recording-detail.png)

**Speaker review** · Preview a voice, confirm a match, or name a new speaker.

<img src="assets/speaker-review.png" width="570" alt="Speaker review with a match, suggestions, and an unnamed voice">

All screenshots use fictional meetings and speakers.

## Install

Requires **macOS 14 or later on Apple silicon**. The first transcription and voice setup need an internet connection to download models. Switching models may require another download.

1. Choose the DMG under **Assets** on the [releases page](https://github.com/tonton-golio/meeting-recorder/releases).
2. Open it, drag **Meeting Recorder** to **Applications**, and eject the disk image.
3. Open **Meeting Recorder** from Applications.

The app is **ad-hoc signed and not notarized**. Only proceed with a copy you trust. If macOS blocks the first launch, try opening the app once, then go to **System Settings → Privacy & Security → Open Anyway** and confirm. See the [macOS first-launch guide](https://support.apple.com/en-us/102445).

For a verified copy, this alternative removes the quarantine attribute from the installed app and bypasses that first-launch check.

```sh
xattr -dr com.apple.quarantine "/Applications/Meeting Recorder.app"
```

## Record and review

1. Get everyone’s permission to record. Allow **Microphone** access. To include remote voices, also allow **Screen & System Audio Recording** (called **Screen Recording** on some versions). Quit and reopen the app if needed.
2. Click the microphone at the notch, then **Record**. On a display without a notch, the controls sit at the top center. Close the main window to keep the controls available. Use **⌘R** in the window or **Control–Option–R** from another app. The global shortcut may need Accessibility permission.
3. Click **Stop Recording**. By default, WhisperKit transcribes the audio and FluidAudio separates speakers. Confirm, change, or skip the suggested names. Reopen unresolved labels later with **Tag speakers**.
4. Edit the transcript, add notes, and save. Automatic saving waits for speaker review. **Settings** controls the model, language, automation, storage, and retention. Configure a people pages folder to link names to existing Obsidian notes.

The default data folder is `~/.meeting-recorder/`. The `recordings/` folder holds the index, mixed audio, and separate tracks. The `people/` folder holds voice profiles and clips. Markdown goes to `meetings/` by default. Keep these folders private. Deleting audio leaves saved voice samples and exported notes intact.

## Build from source

Use Xcode with Swift 6.2 or newer. From a checkout of this repository, build the release executables and run the checks.

```sh
cd swift
swift build -c release
swift run -c release SpeakerMatchingCoreChecks
swift test
```

Swift Package Manager fetches the pinned dependencies on the first build. The executable alone lacks the app bundle’s permission descriptions. To install a local app, run `./build.sh` from `swift/`. **This replaces any existing /Applications/Meeting Recorder.app** after verifying the new bundle. It uses a local `MeetingRecorder Dev` signing identity if available and otherwise signs ad hoc.

To build a DMG without installing anything, run `./package-dmg.sh` from `swift/`. It assembles a fresh ad-hoc signed bundle in a temporary staging folder and verifies the compressed image at `release/MeetingRecorder-1.0.0.dmg`. Use `DMG_LAYOUT=plain ./package-dmg.sh` to skip Finder automation and mounting.

See the [product specification](docs/SPEC.md), [speaker matching experiments](docs/SPEAKER_IDENTIFICATION_EXPERIMENTS.md), and [system audio diagnostics](docs/SYSTEM_AUDIO_CAPTURE_EXPERIMENTS.md).
