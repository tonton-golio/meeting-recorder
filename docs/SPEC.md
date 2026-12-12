# Meeting Recorder 1.0.0

Meeting Recorder records microphone and optional system audio, transcribes speech locally, and exports Markdown. It runs on macOS 14 or later on Apple silicon. The first use of a model requires a download.

## Notch controls and main window

The notch panel sits at the top center of the display. Click its microphone to expand the recording controls, open a recent recording, manage voices, open Settings, or quit. Closing the main window leaves these controls available. On a display without a physical notch, the panel uses the same top-center position.

The main window groups recordings by date. Search matches titles, dates, and transcripts. Use **⌘R** to toggle recording in the window or **Control–Option–R** from another app. The global shortcut depends on macOS permission to monitor keyboard events.

During recording, the window shows elapsed time, an editable title, microphone levels, and system levels when enabled. Microphone permission is required. If system capture fails, the app warns that only the microphone may be available. The app checks available space before recording and transcription, with warnings below 500 MB and 4 GB respectively.

## Audio and transcription

1. AVFoundation records the microphone. Optional voice processing applies echo cancellation and noise suppression. ScreenCaptureKit captures system audio when enabled and permitted.
2. On stop, the recorder mixes audible tracks into a mono 16 kHz WAV. It retains separate tracks for source classification. If the system track is missing or silent, it copies the microphone recording.
3. WhisperKit transcribes the audio. The recording index stores the raw transcript and timed segments before speaker identification begins. **Complete Transcription** can resume this step after an interruption.
4. FluidAudio groups speech by voice. The app assigns each utterance to a speaker by its midpoint, using the nearest segment when necessary.
5. The app compares each voice against the local People library. Review the labels and optionally export Markdown.

Settings control the model, default language, vocabulary hints, automatic transcription, and automatic export. An individual recording can override the default language. Automatic export waits until all pending speakers have been confirmed, assigned, or skipped.

## Speaker review

Each profile holds one or more clips and their embeddings. Matching uses the highest cosine similarity to a stored sample, adjusted slightly for capture source. The app compares energy in the microphone and system tracks to classify each voice as Mic, System, Mixed, or Unknown.

The default automatic match threshold is **0.55**. If several speakers match one person, the strongest match takes priority. Suggestions use a default cutoff of **0.30**. Both settings can be adjusted. Assigning a clip to an existing profile with similarity below **0.45** prompts for confirmation.

Play a short preview, confirm a match, add a voice to an existing profile, create a person, or skip. Skipped and unresolved speakers can be reviewed again later. **People & Voices** supports playback, recording additional samples, recomputing embeddings, merging or splitting profiles, and deletion.

## Recording detail

Click a timestamp to play from that point. Select one or more transcript rows to reassign them. Consecutive utterances by the same speaker may be combined in exported text. Free-text edits invalidate the timed row data, so reassignment is unavailable after manual editing.

Title changes, notes, and transcript edits update the recording index and mark the export as pending. The notes panel is optional. Saving writes notes above the transcript. A matching people page in the configured folder turns a speaker label into an Obsidian link.

## Storage and recovery

The default folder is `~/.meeting-recorder/`. The recordings and Markdown folders can be changed in Settings. Choosing another recordings folder switches libraries without moving files.

```text
recordings/
  recordings.json
  20260410_103000.wav
  20260410_103000.mic.wav
  20260410_103000.sys.wav
people/
  people.json
  {person-id}/{sample-id}.caf
meetings/
  20260410_103000-q2-launch-planning.md
```

On startup, the app looks for unindexed recording WAVs and checks interrupted entries. If a final mix is missing, a readable microphone track can be recovered. An unreadable index is left untouched. Reopen a working library or restore the index before recording.

**Delete audio** removes the mix and separate tracks while keeping the transcript. **Remove recording** also removes the index entry. Both leave exported Markdown and saved voice profiles intact. Optional automatic retention runs on startup. Its **Everything** mode also removes matching Markdown exports. Manage voice samples separately in People.

## Example export

```markdown
---
date: 2026-04-10
title: "Q2 Launch Planning"
duration: "18 min"
speakers: ["[[alex-rivera|Alex Rivera]]", "Maya Chen"]
audio_file: "20260410_103000.wav"
tags: [meeting]
---

## Notes

Send eight invitations on Tuesday morning.

## Transcript

[[alex-rivera|Alex Rivera]] [00:00]
Let’s pick a date for the preview. Can we invite the first group on Tuesday?

[Maya Chen] [00:08]
Tuesday works. I’ll send the invitations in the morning and leave time for questions.
```
