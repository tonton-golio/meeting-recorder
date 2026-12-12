# Speaker identification experiments

The same speaker can sound different through a microphone and a call’s system audio. Meeting Recorder compares the energy of each speaker’s time windows in the two tracks. It treats the inferred source as a small adjustment to sample similarity.

| Comparison | Adjustment |
| --- | --- |
| Both microphone or both system | +0.02 |
| Microphone versus system | −0.03 |
| Mixed versus a single source | −0.01 |
| Both mixed or either unknown | 0 |

Scores are clamped to the range 0–1. The highest adjusted score across a person’s samples is used for matching.

## Reproduce the checks

Run these commands from `swift/` with synthetic fixtures.

```sh
swift run SpeakerMatchingCoreChecks
swift test
swift run Experiments source-audit /path/to/fixtures/demo.wav
swift run Experiments compare /path/to/fixtures/demo.wav
```

The first two commands use no speech models. The source audit runs speaker identification on a mixed WAV and compares the matching `.mic.wav` and `.sys.wav` tracks. The comparison runs speaker identification alone and with speech recognition. Both experiments can download models and print the temporary report location.

## Evaluate a change

Use labeled synthetic examples with separate microphone and system tracks. Include quiet speech, crosstalk, silence, and missing tracks. Record each expected speaker, inferred source, top score, and suggested label. Compare incorrect matches and missed matches at the same thresholds before and after the change.

The default match threshold is 0.55 and the recommendation cutoff is 0.30. In **Settings → Speaker Matching**, **Analyze library** compares scores within a profile and across profiles. Treat its suggested threshold as a starting point. Check mislabeled samples before lowering the threshold.
