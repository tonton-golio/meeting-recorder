import AVFoundation
import Foundation
import SpeakerMatchingCore

@MainActor
class RecordingStore: ObservableObject {
    @Published var recordings: [RecordingEntry] = []

    @Published var errorMessage: String?
    private(set) var isReadOnly = false
    private var needsSave = false
    private var pendingSaveWork: DispatchWorkItem?
    private let saveDebounceInterval: TimeInterval = 0.2

    private var indexURL: URL {
        URL(fileURLWithPath: Preferences.shared.recordingsPath)
            .appendingPathComponent("recordings.json")
    }

    // MARK: - Load / Save

    /// Schedule a debounced save. Multiple rapid mutations coalesce into one write.
    private func scheduleSave() {
        needsSave = true
        pendingSaveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.flush()
        }
        pendingSaveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + saveDebounceInterval, execute: work)
    }

    /// Force-flush any pending debounced save immediately. Call on app quit.
    @discardableResult
    func flush() -> Bool {
        guard needsSave else { return !isReadOnly }
        pendingSaveWork?.cancel()
        pendingSaveWork = nil
        return save()
    }

    func load() {
        let dir = indexURL.deletingLastPathComponent()
        errorMessage = nil
        recordings = []
        isReadOnly = false
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            guard FileManager.default.fileExists(atPath: indexURL.path) else {
                scanForOrphanRecordings()
                return
            }
            let data = try Data(contentsOf: indexURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let entries = try decoder.decode([RecordingEntry].self, from: data)
            guard entries.allSatisfy(\.hasValidFilename), Set(entries.map(\.id)).count == entries.count else {
                throw CocoaError(.fileReadCorruptFile)
            }
            recordings = entries
            scanForOrphanRecordings()
        } catch {
            // Never replace an unreadable index with a scan of audio files.
            isReadOnly = true
            errorMessage = "Cannot open the recordings index. Choose another folder or restore the index. \(error.localizedDescription)"
        }
    }

    @discardableResult
    func save() -> Bool {
        guard !isReadOnly else { return false }
        do {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = .prettyPrinted
            let data = try encoder.encode(recordings)
            try data.write(to: indexURL, options: .atomic)
            needsSave = false
            return true
        } catch {
            needsSave = true
            errorMessage = "Cannot save the recordings index. \(error.localizedDescription)"
            return false
        }
    }

    // MARK: - CRUD

    func add(_ entry: RecordingEntry) {
        recordings.insert(entry, at: 0)
        scheduleSave()
    }

    func update(id: String, transcript: String? = nil, status: String? = nil, duration: Double? = nil, language: String?? = nil, notes: String?? = nil, rawSegmentsJSON: String?? = nil, unresolvedSpeakersJSON: String?? = nil, mergedSegmentsJSON: String?? = nil, micOnly: Bool? = nil) {
        guard let idx = recordings.firstIndex(where: { $0.id == id }) else { return }
        if let t = transcript { recordings[idx].transcript = t }
        if let s = status { recordings[idx].status = s }
        if let d = duration { recordings[idx].duration = d }
        if let l = language { recordings[idx].language = l }
        if let n = notes { recordings[idx].notes = n }
        if let r = rawSegmentsJSON { recordings[idx].rawSegmentsJSON = r }
        if let u = unresolvedSpeakersJSON { recordings[idx].unresolvedSpeakersJSON = u }
        if let m = mergedSegmentsJSON { recordings[idx].mergedSegmentsJSON = m }
        if let micOnly { recordings[idx].micOnly = micOnly }
        scheduleSave()
    }

    func rename(id: String, to newTitle: String) {
        guard let idx = recordings.firstIndex(where: { $0.id == id }) else { return }
        recordings[idx].title = newTitle
        scheduleSave()
    }

    /// Delete only audio files; keep the recording entry with transcript
    @discardableResult
    func deleteAudioFile(for entry: RecordingEntry) -> Bool {
        guard entry.hasValidFilename, !isReadOnly else { return false }
        let fm = FileManager.default
        do {
            for url in audioFileURLs(for: entry) where fm.fileExists(atPath: url.path) {
                guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                    throw CocoaError(.fileWriteInvalidFileName)
                }
                try fm.removeItem(at: url)
            }
            objectWillChange.send()
            return true
        } catch {
            errorMessage = "Cannot delete audio. \(error.localizedDescription)"
            return false
        }
    }

    func remove(_ entry: RecordingEntry) {
        guard deleteAudioFile(for: entry) else { return }
        recordings.removeAll { $0.id == entry.id }
        scheduleSave()
    }

    func recording(for id: String) -> RecordingEntry? {
        recordings.first { $0.id == id }
    }

    func audioURL(for entry: RecordingEntry) -> URL? {
        guard entry.hasValidFilename else { return nil }
        let url = URL(fileURLWithPath: Preferences.shared.recordingsPath)
            .appendingPathComponent(entry.filename)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    private func audioFileURLs(for entry: RecordingEntry) -> [URL] {
        let finalURL = URL(fileURLWithPath: Preferences.shared.recordingsPath)
            .appendingPathComponent(entry.filename)
        let stems = AudioSourceStemURLs.expectedSiblings(for: finalURL)
        return [finalURL, stems.microphoneURL, stems.systemURL]
    }

    // MARK: - Recovery

    @discardableResult
    func recoverInterruptedRecordings() -> Int {
        let dir = URL(fileURLWithPath: Preferences.shared.recordingsPath)
        var recoveredCount = 0
        for i in recordings.indices where recordings[i].status == "recording" {
            let url = dir.appendingPathComponent(recordings[i].filename)
            let fm = FileManager.default
            if !fm.fileExists(atPath: url.path) {
                let mic = AudioSourceStemURLs.expectedSiblings(for: url).microphoneURL
                if Self.wavDuration(url: mic) > 0 {
                    do {
                        try fm.copyItem(at: mic, to: url)
                        recordings[i].micOnly = true
                    } catch { errorMessage = "Could not recover microphone audio. \(error.localizedDescription)" }
                }
            }
            if fm.fileExists(atPath: url.path) {
                recordings[i].duration = Self.wavDuration(url: url)
                recordings[i].status = "recorded"
                recoveredCount += 1
            }
        }
        // Recover entries that crashed mid-transcription.
        // Only a timed checkpoint can resume diarization. A previous full transcript
        // may also be present when re-transcription was interrupted.
        for i in recordings.indices where recordings[i].status == "transcribing" {
            if recordings[i].rawSegmentsJSON != nil {
                recordings[i].status = "transcribed_raw"
            } else if recordings[i].transcript != nil {
                recordings[i].status = "transcribed"
            } else {
                recordings[i].status = "recorded"
            }
            recoveredCount += 1
        }
        if recoveredCount > 0 { save() }
        return recoveredCount
    }

    // MARK: - Retention Cleanup

    func performRetentionCleanup() {
        let days = Preferences.shared.retentionDays
        guard days > 0 else { return }

        guard let cutoff = Calendar.current.date(byAdding: .day, value: -days, to: Date()) else { return }
        let mode = Preferences.shared.retentionMode
        let expired = recordings.filter { $0.date < cutoff }
        guard !expired.isEmpty else { return }

        for entry in expired {
            guard deleteAudioFile(for: entry), mode == "all" else { continue }
            do {
                try MarkdownWriter.removePreviousExports(recordingID: entry.id)
                recordings.removeAll { $0.id == entry.id }
            } catch {
                errorMessage = "Could not remove expired export. \(error.localizedDescription)"
            }
        }
        save()
    }

    // MARK: - Orphan Scanning

    private func scanForOrphanRecordings() {
        let dir = URL(fileURLWithPath: Preferences.shared.recordingsPath)
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: [.creationDateKey]
        ) else { return }

        var changed = false
        let existingIDs = Set(recordings.map(\.id))
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyyMMdd_HHmmss"

        for file in files where file.pathExtension == "wav" {
            let id = file.deletingPathExtension().lastPathComponent
            // Arbitrary files in a custom folder must never enter automatic retention.
            guard id.range(of: #"^\d{8}_\d{6}(_[A-F0-9-]{36})?$"#, options: .regularExpression) != nil,
                  (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
            if existingIDs.contains(id) { continue }

            let date = df.date(from: id) ?? ((try? file.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? Date())
            recordings.append(RecordingEntry(
                id: id, filename: file.lastPathComponent, date: date,
                duration: Self.wavDuration(url: file), title: id,
                status: "recorded", transcript: nil
            ))
            changed = true
        }

        // Fill in missing durations
        for i in recordings.indices where recordings[i].duration == 0 {
            let url = dir.appendingPathComponent(recordings[i].filename)
            let dur = Self.wavDuration(url: url)
            if dur > 0 { recordings[i].duration = dur; changed = true }
        }

        if changed {
            recordings.sort { $0.date > $1.date }
            save()
        }
    }

    // MARK: - WAV Duration

    static func wavDuration(url: URL) -> Double {
        guard let file = try? AVAudioFile(forReading: url), file.processingFormat.sampleRate > 0 else { return 0 }
        return max(0, Double(file.length) / file.processingFormat.sampleRate)
    }
}
