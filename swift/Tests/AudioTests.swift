import AVFoundation
import SpeakerMatchingCore
import Testing
@testable import MeetingRecorder

extension RecorderTests {
    private func tone(at url: URL, level: Float, stereo: Bool = false) throws {
        let frames: AVAudioFrameCount = stereo ? 48_000 : 16_000
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: Double(frames), channels: stereo ? 2 : 1))
        var settings = format.settings
        settings[AVLinearPCMIsNonInterleaved] = false
        let file = try AVAudioFile(forWriting: url, settings: settings)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        for i in 0..<Int(format.channelCount) {
            let channel = try #require(buffer.floatChannelData?[i])
            for frame in 0..<Int(frames) {
                channel[frame] = level * sin(Float(frame) * (stereo ? 0.1 / 3 : 0.1))
            }
        }
        try file.write(from: buffer)
    }

    @Test func mixAndRecovery() async throws {
        try await withFixtures { root in
            let folder = root.appendingPathComponent("recordings")
            let id = "20260410_103000"
            let final = folder.appendingPathComponent(id + ".wav")
            let stems = AudioSourceStemURLs.expectedSiblings(for: final)
            try tone(at: stems.microphoneURL, level: 0.1)
            try tone(at: stems.systemURL, level: 0.05, stereo: true)
            let micOnly = try AudioRecorder.produceFinalMix(micURL: stems.microphoneURL, sysURL: stems.systemURL, finalURL: final)
            #expect(!micOnly)
            #expect(try AudioEnergyAnalyzer.summarize(url: final).peak > 0.1)
            #expect(RecordingStore.wavDuration(url: final) == 1)
            let report = AudioSourceEnergyClassifier.analyze(finalAudioURL: final, windows: [0...1, 1e30...1e31])
            #expect(report.source == .microphone)
            try tone(at: folder.appendingPathComponent("unrelated.wav"), level: 0)
            let store = RecordingStore()
            store.load()
            #expect(store.recordings.map(\.id) == [id])
            store.update(id: id, status: "recording")
            try FileManager.default.removeItem(at: final)
            #expect(store.recoverInterruptedRecordings() == 1)
            #expect(store.recording(for: id)?.micOnly == true)
            #expect(try Data(contentsOf: final) == Data(contentsOf: stems.microphoneURL))
            store.update(id: id, transcript: "Prior text", status: "transcribing")
            #expect(store.recoverInterruptedRecordings() == 1)
            #expect(store.recording(for: id)?.status == "transcribed")
            store.update(id: id, status: "transcribing", rawSegmentsJSON: .some("[]"))
            #expect(store.recoverInterruptedRecordings() == 1)
            #expect(store.recording(for: id)?.status == "transcribed_raw")
            let record = try #require(store.recording(for: id))
            #expect(store.deleteAudioFile(for: record))
            #expect(stems.existingSystemURL == nil)
            #expect(stems.existingMicrophoneURL == nil)
            #expect(!record.audioFileExists)
            #expect(throws: (any Error).self) {
                try AudioRecorder.produceFinalMix(micURL: stems.microphoneURL, sysURL: nil, finalURL: final)
            }
            store.flush()
        }
    }

    @Test func failedMergeKeepsOriginals() async throws {
        try await withFixtures { root in
            let store = PeopleStore()
            let source = root.appendingPathComponent("source.wav")
            try tone(at: source, level: 0.1)
            let first = try #require(store.createPersonFromFile(name: "Maya Chen", existingClipURL: source,
                                                               duration: 1, embedding: [1, 0]))
            try tone(at: source, level: 0.1)
            let second = try #require(store.createPersonFromFile(name: "Sam Patel", existingClipURL: source,
                                                                duration: 1, embedding: [0, 1]))
            let sample = try #require(first.samples.first)
            let collision = store.sampleURL(for: sample, person: second)
            try Data().write(to: collision)
            store.merge(first, into: second)
            #expect(store.people.count == 2)
            #expect(FileManager.default.fileExists(atPath: store.sampleURL(for: sample, person: first).path))
            try FileManager.default.removeItem(at: collision)
            store.merge(first, into: second)
            #expect(store.people.count == 1)
            #expect(store.people.first?.samples.count == 2)
            store.split(person: second, sampleIDs: [sample.id], newName: "Maya Chen")
            #expect(store.people.count == 2)
        }
    }
}
