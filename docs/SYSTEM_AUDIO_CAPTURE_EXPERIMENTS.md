# System audio diagnostics

Use synthetic audio to distinguish capture failures from mixing or transcription errors. Keep the following files together in a temporary directory.

- `demo.wav` is the final mix.
- `demo.mic.wav` is the microphone track.
- `demo.sys.wav` is the optional system track.

## Offline audit

From `swift/`, supply the path to a fixture or a directory containing several fixtures.

```sh
swift run Experiments capture-audit /path/to/fixtures/demo.wav
swift run Experiments capture-audit /path/to/fixtures
```

The audit examines up to 25 recent mixes. It reports duration, root mean square level, peak amplitude, and the fraction of samples above the activity threshold. It prints the report and its temporary file path. No transcription model is needed.

| Observation | What to check |
| --- | --- |
| Missing system track | System capture setting, permission, and startup errors |
| Silent track | Whether a sound played during the test and where it was routed |
| Quiet track | Relative level in the mix after automatic gain |
| Audible track and mix | Speech recognition or speaker identification |

## Controlled test

For a repeatable check of the mixer, run `swift test --filter mixAndRecovery`. The test generates a microphone tone and a stereo system tone, verifies the final duration and energy, then checks recovery and deletion.

To diagnose capture on a test Mac, use a short synthetic tone with a known output device. Observe the system waveform and compare the two tracks. ScreenCaptureKit prefers the display containing the pointer, falling back to the main display. Verify permission after changing the signing identity. The recorder reports decoded buffers, frames written, conversion failures, and audio levels to the system log.
