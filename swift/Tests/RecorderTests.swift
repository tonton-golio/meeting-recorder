import Foundation
import Testing
@testable import MeetingRecorder

@Suite(.serialized) @MainActor
struct RecorderTests {
    /// Install isolated paths before constructing any app state or view.
    func withFixtures(_ body: (URL) async throws -> Void) async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let defaults = try #require(UserDefaults(suiteName: root.lastPathComponent))
        let preferences = Preferences(defaults: defaults, basePath: root.path)
        preferences.recordingsPath = root.appendingPathComponent("recordings").path
        preferences.meetingsPath = root.appendingPathComponent("meetings").path
        preferences.autoSave = false
        Preferences.shared = preferences
        defer { defaults.removePersistentDomain(forName: root.lastPathComponent) }
        try fm.createDirectory(atPath: preferences.recordingsPath, withIntermediateDirectories: true)
        try await body(root)
    }

    @Test func elapsed() {
        #expect(AppState.formatElapsed(3661) == "1:01:01")
    }
}

extension RecorderTests {
    private func entry(_ id: String, status: String = "saved") -> RecordingEntry {
        RecordingEntry(id: id, filename: id + ".wav", date: Date(timeIntervalSince1970: 1_700_000_000),
                       duration: 64, title: "Q2 Launch Planning", status: status, transcript: "Draft")
    }

    @Test func languageResolution() {
        #expect(TranscriptionService.resolveLanguageCode("English") == "en")
        #expect(TranscriptionService.resolveLanguageCode("Danish") == "da")
        #expect(TranscriptionService.resolveLanguageCode("German") == "de")
        #expect(TranscriptionService.resolveLanguageCode("en, da") == nil)
        #expect(TranscriptionService.resolveLanguageCode("unknown") == nil)
    }

    @Test func libraryIsolationAndEdits() async throws {
        try await withFixtures { root in
            let state = AppState()
            let first = entry("first")
            let second = entry("second")
            state.recordingStore.add(first)
            state.recordingStore.add(second)
            state.selectRecording(first)
            state.editTranscript("Revised", for: first.id)
            state.updateNotes(first, to: "Tuesday")
            state.selectRecording(second)
            state.editTranscript("Late edit", for: first.id)
            #expect(state.transcript == "Draft")
            state.isRecording = true
            state.selectRecording(first)
            state.removeRecording(second)
            #expect(state.selectedRecording?.id == second.id)
            state.isRecording = false
            let original = Preferences.shared.recordingsPath
            state.switchLibrary(to: root.appendingPathComponent("empty").path)
            #expect(state.recordingStore.recordings.isEmpty)
            #expect(state.selectedRecording == nil)
            state.switchLibrary(to: original)
            let saved = try #require(state.recordingStore.recording(for: first.id))
            #expect(saved.transcript == "Revised")
            #expect(saved.notes == "Tuesday")
            #expect(saved.status == "transcribed")
        }
    }

    @Test func damagedIndexAndUnsafePaths() async throws {
        try await withFixtures { root in
            let dir = root.appendingPathComponent("recordings")
            let index = dir.appendingPathComponent("recordings.json")
            let original = Data("invalid".utf8)
            try original.write(to: index)
            try Data().write(to: dir.appendingPathComponent("20260410_103000.wav"))
            let store = RecordingStore()
            store.load()
            #expect(store.isReadOnly)
            #expect(!store.save())
            #expect(try Data(contentsOf: index) == original)
            let unsafe = entry("../outside")
            #expect(!unsafe.hasValidFilename)
            #expect(!RecordingStore().deleteAudioFile(for: unsafe))
            let directory = dir.appendingPathComponent("folder.wav")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            let writable = RecordingStore()
            let recording = entry("folder")
            writable.add(recording)
            writable.remove(recording)
            #expect(writable.recordings.count == 1)
            #expect(writable.errorMessage != nil)
        }
    }

    @Test func markdownAndRetention() async throws {
        try await withFixtures { root in
            let fm = FileManager.default
            let recording = entry("20260410_103000")
            let prefs = Preferences.shared
            let dir = root.appendingPathComponent("meetings")
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            prefs.peoplePagesPath = dir.path
            try Data().write(to: dir.appendingPathComponent("maya-chen.md"))
            let unrelated = dir.appendingPathComponent(recording.id + "-manual.md")
            try Data("Keep".utf8).write(to: unrelated)
            let title = "Q2 \"Launch\"\nPlanning"
            let path = try MarkdownWriter.save(title: title, transcript: "[Maya Chen] [00:01]\nWelcome.",
                recordingID: recording.id, duration: 64, speakers: ["Maya Chen"], date: recording.date)
            let output = try String(contentsOfFile: path, encoding: .utf8)
            #expect(output.contains("[[maya-chen|Maya Chen]] [00:01]"))
            #expect(output.contains(#"title: "Q2 \"Launch\"\nPlanning""#))
            #expect(throws: (any Error).self) {
                try MarkdownWriter.save(title: String(repeating: "a", count: 300), transcript: "Test",
                                        recordingID: recording.id, duration: 10)
            }
            #expect(fm.fileExists(atPath: path))
            let updated = try MarkdownWriter.save(title: "Preview", transcript: "Test",
                                                   recordingID: recording.id, duration: 64)
            #expect(!fm.fileExists(atPath: path))
            #expect(fm.fileExists(atPath: unrelated.path))
            let store = RecordingStore()
            store.add(recording)
            prefs.retentionDays = 30
            prefs.retentionMode = "all"
            store.performRetentionCleanup()
            #expect(!fm.fileExists(atPath: updated))
            #expect(fm.fileExists(atPath: unrelated.path))
            #expect(store.recordings.isEmpty)
        }
    }

    @Test func speakerReviewAndReassignment() async throws {
        try await withFixtures { _ in
            let person = Person(id: UUID(), name: "Alex Rivera", samples: [], createdAt: Date(), updatedAt: Date())
            let state = AppState(peopleStore: PeopleStore(people: [person]))
            let segments = [
                PersistedSegment(index: 0, startTime: 0, endTime: 4, text: "Hello.", speaker: "Speaker 1"),
                PersistedSegment(index: 1, startTime: 6, endTime: 8, text: "Hi.", speaker: "Speaker 2")
            ]
            var rec = entry("demo")
            rec.mergedSegmentsJSON = String(decoding: try JSONEncoder().encode(segments), as: UTF8.self)
            state.recordingStore.add(rec)
            state.selectRecording(rec)
            let speaker = DetectedSpeaker(label: "Speaker 1", embedding: [], matchedPerson: person, matchScore: 0.57,
                assignedName: "Speaker 1", sampleStartTime: 0, sampleEndTime: 4, captureSource: .system, recommendations: [])
            state.pendingSpeakers = [speaker]
            state.confirmAllMatched()
            #expect(state.pendingSpeakers.isEmpty)
            #expect(state.transcript.contains("[Alex Rivera] [00:00]"))
            await state.reassignSegments([1], to: .existingSpeakerName("Maya Chen"))
            #expect(state.transcript.contains("[Alex Rivera] [00:00]"))
            #expect(state.transcript.contains("[Maya Chen] [00:06]"))
            state.recordingStore.flush()
        }
    }
}
