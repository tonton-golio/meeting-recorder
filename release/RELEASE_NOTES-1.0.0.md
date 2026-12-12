# Meeting Recorder 1.0.0

Start a recording from the macOS notch, capture both sides of a call, and review a speaker-labeled transcript on your Mac. Save Markdown with timestamps, notes, and optional Obsidian links.

**Requires macOS 14 or later on Apple silicon.** Connect to the internet for the first model downloads.

1. Open `MeetingRecorder-1.0.0.dmg`, drag **Meeting Recorder** to **Applications**, and eject the image.
2. Open the installed app. It is ad-hoc signed and not notarized. If you trust the download and macOS blocks the first launch, use **System Settings → Privacy & Security → Open Anyway** and confirm.
3. Allow microphone access. For remote voices, also allow screen and system audio recording. Restart the app if the new permission hasn’t taken effect.

For a verified copy, this alternative removes quarantine and bypasses the first-launch check.

```sh
xattr -dr com.apple.quarantine "/Applications/Meeting Recorder.app"
```

SHA-256 (`MeetingRecorder-1.0.0.dmg`):

```
4c6698723c788b414e828fdbbf7d808c644e8151a72335467d6225558a7bb135
```

See the [build and installation guide](https://github.com/tonton-golio/meeting-recorder#readme) for source builds and packaging.
