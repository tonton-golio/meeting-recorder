import AVFoundation
import FluidAudio
import Foundation
import SpeakerMatchingCore
import SwiftUI

@MainActor
class PeopleStore: ObservableObject {
    @Published private(set) var people: [Person] = []

    @Published var errorMessage: String?
    private var isReadOnly = false

    init(people: [Person] = []) {
        self.people = people
    }

    /// Marker for the embedding model currently in use. If this changes across
    /// app versions, stored samples with a different `modelVersion` should be
    /// re-embedded from their stored audio via `reembedSample(...)`.
    static let currentEmbeddingModelVersion = "fluidaudio-wespeaker-v1"

    private var peopleDir: URL {
        URL(fileURLWithPath: Preferences.peoplePath)
    }

    private var indexURL: URL {
        peopleDir.appendingPathComponent("people.json")
    }

    // MARK: - Load / Save

    func loadAll() {
        let fm = FileManager.default
        try? fm.createDirectory(at: peopleDir, withIntermediateDirectories: true)

        // Migrate legacy voice prints if needed
        migrateFromLegacyVoicePrints()

        guard fm.fileExists(atPath: indexURL.path) else { return }
        do {
            let data = try Data(contentsOf: indexURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            people = try decoder.decode([Person].self, from: data)
            people.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        } catch {
            isReadOnly = true
            errorMessage = "Cannot read the voice library. Its index has been left untouched. \(error.localizedDescription)"
        }
    }

    @discardableResult
    private func saveIndex() -> Bool {
        guard !isReadOnly else { return false }
        do {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = .prettyPrinted
            let data = try encoder.encode(people)
            try data.write(to: indexURL, options: .atomic)
            return true
        } catch {
            errorMessage = "Cannot save voice profiles. \(error.localizedDescription)"
            return false
        }
    }

    // MARK: - Person CRUD

    func createPerson(
        name: String,
        audioURL: URL,
        startTime: Double,
        endTime: Double,
        embedding: [Float],
        qualityScore: Float? = nil,
        captureSource: AudioCaptureSource? = nil
    ) async -> Person? {
        guard !isReadOnly else { return nil }
        let personID = UUID()
        let personDir = peopleDir.appendingPathComponent(personID.uuidString)
        try? FileManager.default.createDirectory(at: personDir, withIntermediateDirectories: true)

        let sampleID = UUID()
        let sampleURL = personDir.appendingPathComponent("\(sampleID.uuidString).caf")
        guard await extractAudioClip(from: audioURL, start: startTime, end: endTime, to: sampleURL) else { return nil }

        let sample = VoiceSample(
            id: sampleID,
            embedding: Self.normalize(embedding),
            duration: endTime - startTime,
            sourceRecordingID: audioURL.deletingPathExtension().lastPathComponent,
            createdAt: Date(),
            modelVersion: Self.currentEmbeddingModelVersion,
            qualityScore: qualityScore,
            captureSource: captureSource
        )

        let person = Person(
            id: personID,
            name: name,
            samples: [sample],
            createdAt: Date(),
            updatedAt: Date(),
            notes: nil
        )

        people.append(person)
        people.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        return saveIndex() ? person : nil
    }

    /// Create a person from an already-recorded audio clip file (e.g. from onboarding).
    /// The file is moved into the person's folder.
    func createPersonFromFile(
        name: String,
        existingClipURL: URL,
        duration: Double,
        embedding: [Float],
        qualityScore: Float? = nil,
        captureSource: AudioCaptureSource? = nil,
        notes: String? = nil
    ) -> Person? {
        guard !isReadOnly else { return nil }
        let personID = UUID()
        let personDir = peopleDir.appendingPathComponent(personID.uuidString)
        try? FileManager.default.createDirectory(at: personDir, withIntermediateDirectories: true)

        let sampleID = UUID()
        let sampleURL = personDir.appendingPathComponent("\(sampleID.uuidString).caf")
        let fm = FileManager.default
        do {
            try fm.moveItem(at: existingClipURL, to: sampleURL)
        } catch {
            errorMessage = "Cannot save sample. \(error.localizedDescription)"
            return nil
        }

        let sample = VoiceSample(
            id: sampleID,
            embedding: Self.normalize(embedding),
            duration: duration,
            sourceRecordingID: nil,
            createdAt: Date(),
            modelVersion: Self.currentEmbeddingModelVersion,
            qualityScore: qualityScore,
            captureSource: captureSource
        )

        let person = Person(
            id: personID,
            name: name,
            samples: [sample],
            createdAt: Date(),
            updatedAt: Date(),
            notes: notes
        )

        people.append(person)
        people.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        return saveIndex() ? person : nil
    }

    func rename(_ person: Person, to newName: String) {
        guard let idx = people.firstIndex(where: { $0.id == person.id }) else { return }
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        people[idx].name = name
        people[idx].updatedAt = Date()
        people.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        saveIndex()
    }

    func updateNotes(_ person: Person, notes: String) {
        guard let idx = people.firstIndex(where: { $0.id == person.id }) else { return }
        people[idx].notes = notes.isEmpty ? nil : notes
        people[idx].updatedAt = Date()
        saveIndex()
    }

    func delete(_ person: Person) {
        let personDir = peopleDir.appendingPathComponent(person.id.uuidString)
        do {
            if FileManager.default.fileExists(atPath: personDir.path) {
                try FileManager.default.removeItem(at: personDir)
            }
        } catch {
            errorMessage = "Could not delete voice profile. \(error.localizedDescription)"
            return
        }
        people.removeAll { $0.id == person.id }
        saveIndex()
    }

    // MARK: - Sample Management

    @discardableResult
    func addSample(
        to person: Person,
        audioURL: URL,
        startTime: Double,
        endTime: Double,
        embedding: [Float],
        qualityScore: Float? = nil,
        captureSource: AudioCaptureSource? = nil
    ) async -> Bool {
        guard !isReadOnly, people.contains(where: { $0.id == person.id }) else { return false }

        let personDir = peopleDir.appendingPathComponent(person.id.uuidString)
        try? FileManager.default.createDirectory(at: personDir, withIntermediateDirectories: true)

        let sampleID = UUID()
        let sampleURL = personDir.appendingPathComponent("\(sampleID.uuidString).caf")
        guard await extractAudioClip(from: audioURL, start: startTime, end: endTime, to: sampleURL) else { return false }
        // The list can be renamed, sorted, merged or deleted while export is suspended.
        guard let idx = people.firstIndex(where: { $0.id == person.id }) else {
            try? FileManager.default.removeItem(at: sampleURL)
            return false
        }

        let sample = VoiceSample(
            id: sampleID,
            embedding: Self.normalize(embedding),
            duration: endTime - startTime,
            sourceRecordingID: audioURL.deletingPathExtension().lastPathComponent,
            createdAt: Date(),
            modelVersion: Self.currentEmbeddingModelVersion,
            qualityScore: qualityScore,
            captureSource: captureSource
        )

        people[idx].samples.append(sample)
        people[idx].updatedAt = Date()
        return saveIndex()
    }

    /// Add a sample whose audio clip already exists at `existingClipURL`.
    /// The file is moved into the person's folder. Used by the live
    /// "record new sample" flow in PeopleSheet.
    @discardableResult
    func addSampleFromFile(
        to person: Person,
        existingClipURL: URL,
        duration: Double,
        embedding: [Float],
        qualityScore: Float? = nil,
        captureSource: AudioCaptureSource? = nil
    ) -> Bool {
        guard !isReadOnly, let idx = people.firstIndex(where: { $0.id == person.id }) else { return false }
        let personDir = peopleDir.appendingPathComponent(person.id.uuidString)
        try? FileManager.default.createDirectory(at: personDir, withIntermediateDirectories: true)

        let sampleID = UUID()
        let sampleURL = personDir.appendingPathComponent("\(sampleID.uuidString).caf")
        let fm = FileManager.default
        do {
            try fm.moveItem(at: existingClipURL, to: sampleURL)
        } catch {
            errorMessage = "Cannot save sample. \(error.localizedDescription)"
            return false
        }

        let sample = VoiceSample(
            id: sampleID,
            embedding: Self.normalize(embedding),
            duration: duration,
            sourceRecordingID: nil,
            createdAt: Date(),
            modelVersion: Self.currentEmbeddingModelVersion,
            qualityScore: qualityScore,
            captureSource: captureSource
        )

        people[idx].samples.append(sample)
        people[idx].updatedAt = Date()
        return saveIndex()
    }

    func removeSample(_ sample: VoiceSample, from person: Person) {
        guard let idx = people.firstIndex(where: { $0.id == person.id }) else { return }
        let personDir = peopleDir.appendingPathComponent(person.id.uuidString)
        let sampleFile = personDir.appendingPathComponent(sample.filename)
        do {
            if FileManager.default.fileExists(atPath: sampleFile.path) {
                try FileManager.default.removeItem(at: sampleFile)
            }
        } catch {
            errorMessage = "Could not delete voice sample. \(error.localizedDescription)"
            return
        }

        people[idx].samples.removeAll { $0.id == sample.id }

        if people[idx].samples.isEmpty {
            // No samples left — remove the person
            delete(people[idx])
        } else {
            people[idx].updatedAt = Date()
            saveIndex()
        }
    }

    // MARK: - Merge / Split

    /// Merge `source` into `destination`: moves all samples and deletes source.
    func merge(_ source: Person, into destination: Person) {
        guard source.id != destination.id else { return }
        guard let dstIdx = people.firstIndex(where: { $0.id == destination.id }),
              let srcIdx = people.firstIndex(where: { $0.id == source.id }) else { return }

        let samples = people[srcIdx].samples
        transfer(samples, from: source, to: destination.id) {
            people[dstIdx].samples.append(contentsOf: samples)
            people[dstIdx].updatedAt = Date()
            people.remove(at: srcIdx)
        }
    }

    func split(person: Person, sampleIDs: Set<UUID>, newName: String) {
        guard let index = people.firstIndex(where: { $0.id == person.id }) else { return }
        let samples = people[index].samples.filter { sampleIDs.contains($0.id) }
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !samples.isEmpty, !name.isEmpty else { return }
        let newPerson = Person(id: UUID(), name: name, samples: samples, createdAt: Date(), updatedAt: Date())
        transfer(samples, from: person, to: newPerson.id) {
            people[index].samples.removeAll { sampleIDs.contains($0.id) }
            people[index].updatedAt = Date()
            if people[index].samples.isEmpty { people.remove(at: index) }
            people.append(newPerson)
            people.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
    }

    /// Keep original clips until every copy and the updated index have succeeded.
    private func transfer(_ samples: [VoiceSample], from source: Person, to id: UUID, update: () -> Void) {
        let fm = FileManager.default
        let destination = peopleDir.appendingPathComponent(id.uuidString)
        let previous = people
        var copies: [URL] = []
        do {
            try fm.createDirectory(at: destination, withIntermediateDirectories: true)
            for sample in samples {
                let target = destination.appendingPathComponent(sample.filename)
                try fm.copyItem(at: sampleURL(for: sample, person: source), to: target)
                copies.append(target)
            }
            update()
            guard saveIndex() else { throw CocoaError(.fileWriteUnknown) }
        } catch {
            people = previous
            for url in copies { try? fm.removeItem(at: url) }
            errorMessage = "Could not move voice samples. \(error.localizedDescription)"
            return
        }
        for sample in samples {
            do { try fm.removeItem(at: sampleURL(for: sample, person: source)) }
            catch { errorMessage = "Could not remove the original sample. \(error.localizedDescription)" }
        }
        let directory = personDirectory(for: source)
        if (try? fm.contentsOfDirectory(atPath: directory.path).isEmpty) == true {
            try? fm.removeItem(at: directory)
        }
    }

    // MARK: - Voice Matching (max-over-samples)

    /// Best similarity between `embedding` and any sample of `person`.
    /// This is what matching uses — not the old mean "aggregate" vector —
    /// so a person with samples from different conditions (in-person / calls /
    /// headphones) can still be recognised in any of them. When the candidate
    /// source is known, a small same-source bonus/cross-source penalty is used
    /// as a tie-breaker.
    func bestSimilarity(embedding: [Float], source: AudioCaptureSource? = nil, to person: Person) -> Float {
        var best: Float = -1
        for sample in person.samples where !sample.embedding.isEmpty {
            let raw = Self.cosineSimilarity(embedding, sample.embedding)
            let s = SourceAwareScoring.adjustedSimilarity(
                rawSimilarity: raw,
                candidateSource: source,
                sampleSource: sample.captureSource
            )
            if s > best { best = s }
        }
        return best < 0 ? 0 : best
    }

    /// Default auto-match threshold. Lowered from 0.62 to 0.55 after empirical
    /// calibration on a cleaned People library showed 0.50 cosine margin between
    /// intra- and inter-person distributions.
    nonisolated static let defaultAutoMatchThreshold: Float = 0.55

    /// Two-tier matching: returns auto-match if above autoThreshold,
    /// plus recommendations above recommendThreshold sorted by score.
    func matchWithRecommendations(
        embedding: [Float],
        source: AudioCaptureSource? = nil,
        autoThreshold: Float = PeopleStore.defaultAutoMatchThreshold,
        recommendThreshold: Float = 0.30
    ) -> (match: Person?, recommendations: [SpeakerRecommendation]) {
        var bestMatch: (person: Person, score: Float)?
        var recommendations: [SpeakerRecommendation] = []

        for person in people {
            let score = bestSimilarity(embedding: embedding, source: source, to: person)
            if score > (bestMatch?.score ?? 0) {
                bestMatch = (person, score)
            }
            if score > recommendThreshold {
                recommendations.append(SpeakerRecommendation(person: person, similarity: score))
            }
        }

        recommendations.sort { $0.similarity > $1.similarity }

        if let best = bestMatch, best.score >= autoThreshold {
            // Auto-matched — filter out the matched person from recommendations
            let filtered = recommendations.filter { $0.person.id != best.person.id }
            return (best.person, filtered)
        }

        return (nil, recommendations)
    }

    /// Simple match (returns best match above threshold, or nil)
    func match(
        embedding: [Float],
        source: AudioCaptureSource? = nil,
        threshold: Float = PeopleStore.defaultAutoMatchThreshold
    ) -> Person? {
        let result = matchWithRecommendations(embedding: embedding, source: source, autoThreshold: threshold)
        return result.match
    }

    // MARK: - Name Lookup

    /// Case-insensitive, trim-matching lookup. Returns the first person whose
    /// name matches (used for duplicate-name guards in the confirmation UI).
    func personWithName(_ name: String) -> Person? {
        let needle = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return nil }
        return people.first { $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == needle }
    }

    // MARK: - Contamination Guard

    /// Default similarity below which `addSample` should warn the user that
    /// the new clip doesn't sound like this person's existing samples.
    /// Raised from 0.30 to 0.45 after clips from a different speaker
    /// scored 0.26–0.39 and some passed the old threshold.
    static let contaminationThreshold: Float = 0.45

    /// Max cosine similarity between `embedding` and the person's existing
    /// samples. Returns nil when the person has no samples yet (no guard).
    func similarityToExistingSamples(embedding: [Float], person: Person) -> Float? {
        guard !person.samples.isEmpty else { return nil }
        return person.samples.lazy.filter { !$0.embedding.isEmpty }
            .map { Self.cosineSimilarity(embedding, $0.embedding) }.max()
    }

    // MARK: - Calibration helpers

    /// Returns pairs of cosine similarities (intra, inter) computed from the
    /// current People library. Used to visualise how separable the library is
    /// and suggest thresholds. Samples with empty embeddings are skipped.
    struct CalibrationStats {
        var intra: [Float]   // cosines between samples of the same person
        var inter: [Float]   // cosines between samples of different people
        var suggestedThreshold: Float?
    }

    func calibrationStats() -> CalibrationStats {
        var intra: [Float] = []
        var inter: [Float] = []

        for p in people {
            let samples = p.samples.filter { !$0.embedding.isEmpty }
            if samples.count >= 2 {
                for i in 0..<samples.count {
                    for j in (i + 1)..<samples.count {
                        intra.append(Self.cosineSimilarity(samples[i].embedding, samples[j].embedding))
                    }
                }
            }
        }

        for i in 0..<people.count {
            for j in (i + 1)..<people.count {
                for a in people[i].samples where !a.embedding.isEmpty {
                    for b in people[j].samples where !b.embedding.isEmpty {
                        inter.append(Self.cosineSimilarity(a.embedding, b.embedding))
                    }
                }
            }
        }

        let suggested = Self.suggestThreshold(intra: intra, inter: inter)
        return CalibrationStats(intra: intra, inter: inter, suggestedThreshold: suggested)
    }

    /// Pick the threshold where FAR == FRR (equal-error rate) — coarse grid search.
    private static func suggestThreshold(intra: [Float], inter: [Float]) -> Float? {
        guard !intra.isEmpty, !inter.isEmpty else { return nil }
        var best: (threshold: Float, diff: Float) = (0.5, .greatestFiniteMagnitude)
        var t: Float = 0.30
        while t <= 0.90 {
            // FRR: intra-person falling below t (false reject)
            let frr = Float(intra.filter { $0 < t }.count) / Float(intra.count)
            // FAR: inter-person reaching or exceeding t (false accept)
            let far = Float(inter.filter { $0 >= t }.count) / Float(inter.count)
            let diff = abs(frr - far)
            if diff < best.diff { best = (t, diff) }
            t += 0.01
        }
        return best.threshold
    }

    // MARK: - Library Health

    enum HealthIssueKind {
        case duplicateName(name: String, personIDs: [UUID])
        case lowConsistency(personID: UUID, personName: String, meanIntraCosine: Float)
        case staleSamples(count: Int)
    }

    struct HealthIssue: Identifiable {
        let id = UUID()
        let kind: HealthIssueKind
        var message: String {
            switch kind {
            case .duplicateName(let name, let ids):
                return "Duplicate name \"\(name)\" (\(ids.count) entries) — merge to prevent mis-attribution"
            case .lowConsistency(_, let name, let mean):
                return "\"\(name)\" has low sample consistency (\(Int(mean * 100))%) — likely contaminated"
            case .staleSamples(let n):
                return "\(n) sample\(n == 1 ? "" : "s") on outdated embedding model — re-compute"
            }
        }
        var iconName: String {
            switch kind {
            case .duplicateName: return "person.2.fill"
            case .lowConsistency: return "exclamationmark.triangle.fill"
            case .staleSamples: return "clock.arrow.circlepath"
            }
        }
    }

    /// Cached health issues. Recomputed whenever `people` changes by callers.
    var healthIssues: [HealthIssue] {
        var issues: [HealthIssue] = []

        // Duplicate names (case-insensitive)
        var byName: [String: [UUID]] = [:]
        for p in people {
            let key = p.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            byName[key, default: []].append(p.id)
        }
        for (_, ids) in byName where ids.count > 1 {
            if let name = people.first(where: { $0.id == ids[0] })?.name {
                issues.append(HealthIssue(kind: .duplicateName(name: name, personIDs: ids)))
            }
        }

        // Low intra-person consistency
        for p in people {
            let samples = p.samples.filter { !$0.embedding.isEmpty }
            guard samples.count >= 2 else { continue }
            var sum: Float = 0
            var pairs = 0
            for i in 0..<samples.count {
                for j in (i + 1)..<samples.count {
                    sum += Self.cosineSimilarity(samples[i].embedding, samples[j].embedding)
                    pairs += 1
                }
            }
            let mean = pairs > 0 ? sum / Float(pairs) : 0
            if mean < 0.35 {
                issues.append(HealthIssue(kind: .lowConsistency(personID: p.id, personName: p.name, meanIntraCosine: mean)))
            }
        }

        // Stale samples
        let stale = staleSampleCount
        if stale > 0 {
            issues.append(HealthIssue(kind: .staleSamples(count: stale)))
        }

        return issues
    }

    var hasHealthIssues: Bool { !healthIssues.isEmpty }

    // MARK: - File Access

    func sampleURL(for sample: VoiceSample, person: Person) -> URL {
        peopleDir
            .appendingPathComponent(person.id.uuidString)
            .appendingPathComponent(sample.filename)
    }

    func personDirectory(for person: Person) -> URL {
        peopleDir.appendingPathComponent(person.id.uuidString)
    }

    // MARK: - Re-embed from stored audio

    /// Samples whose `modelVersion` doesn't match the current one.
    var staleSampleCount: Int {
        people.reduce(0) { count, p in
            count + p.samples.filter { ($0.modelVersion ?? "") != Self.currentEmbeddingModelVersion }.count
        }
    }

    /// Re-extract the embedding for a single sample from its stored audio using
    /// `diarizer`. Picks the highest-quality segment. Silently leaves the
    /// sample unchanged on failure.
    func reembedSample(_ sample: VoiceSample, for person: Person, using diarizer: OfflineDiarizerManager) async {
        let url = sampleURL(for: sample, person: person)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            let result = try await diarizer.process(url)
            // Prefer the highest-quality segment; fall back to first non-empty.
            let best = result.segments
                .filter { !$0.embedding.isEmpty }
                .max(by: { $0.qualityScore < $1.qualityScore })
            let newEmbedding: [Float]
            let newQuality: Float?
            if let best {
                newEmbedding = best.embedding
                newQuality = best.qualityScore
            } else if let db = result.speakerDatabase?.values.first(where: { !$0.isEmpty }) {
                newEmbedding = db
                newQuality = nil
            } else {
                return
            }

            guard let pIdx = people.firstIndex(where: { $0.id == person.id }),
                  let sIdx = people[pIdx].samples.firstIndex(where: { $0.id == sample.id }) else { return }
            people[pIdx].samples[sIdx].embedding = Self.normalize(newEmbedding)
            people[pIdx].samples[sIdx].modelVersion = Self.currentEmbeddingModelVersion
            if let q = newQuality { people[pIdx].samples[sIdx].qualityScore = q }
            people[pIdx].updatedAt = Date()
            saveIndex()
        } catch {
            NSLog("[PeopleStore] Re-embed failed for sample \(sample.id): \(error)")
        }
    }

    /// Extract a sub-clip of the recording, embed it via the diarizer, and
    /// add the result as a new VoiceSample on `person`. Used when the user
    /// manually reassigns transcript segments to a known Person — the
    /// corrected sample teaches the matcher for future recordings.
    /// Returns true on success.
    @discardableResult
    func learnSampleFromAudioRange(
        person: Person,
        audioURL: URL,
        startTime: Double,
        endTime: Double,
        captureSource: AudioCaptureSource?,
        using diarizer: OfflineDiarizerManager
    ) async -> Bool {
        guard FileManager.default.fileExists(atPath: audioURL.path),
              endTime > startTime else { return false }

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("learn-\(UUID().uuidString).caf")
        await extractAudioClip(from: audioURL, start: startTime, end: endTime, to: tempURL)
        defer { try? FileManager.default.removeItem(at: tempURL) }

        guard FileManager.default.fileExists(atPath: tempURL.path) else { return false }

        let embedding: [Float]
        let quality: Float?
        do {
            let result = try await diarizer.process(tempURL)
            let best = result.segments
                .filter { !$0.embedding.isEmpty }
                .max(by: { $0.qualityScore < $1.qualityScore })
            if let best {
                embedding = best.embedding
                quality = best.qualityScore
            } else if let db = result.speakerDatabase?.values.first(where: { !$0.isEmpty }) {
                embedding = db
                quality = nil
            } else {
                return false
            }
        } catch {
            NSLog("[PeopleStore] learnSampleFromAudioRange: diarize failed: \(error)")
            return false
        }

        return await addSample(
            to: person,
            audioURL: audioURL,
            startTime: startTime,
            endTime: endTime,
            embedding: embedding,
            qualityScore: quality,
            captureSource: captureSource
        )
    }

    /// Same as `learnSampleFromAudioRange` but creates the Person first.
    /// Returns the new Person on success.
    func learnNewPersonFromAudioRange(
        name: String,
        audioURL: URL,
        startTime: Double,
        endTime: Double,
        captureSource: AudioCaptureSource?,
        using diarizer: OfflineDiarizerManager
    ) async -> Person? {
        guard FileManager.default.fileExists(atPath: audioURL.path),
              endTime > startTime else { return nil }

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("learn-\(UUID().uuidString).caf")
        await extractAudioClip(from: audioURL, start: startTime, end: endTime, to: tempURL)
        defer { try? FileManager.default.removeItem(at: tempURL) }

        guard FileManager.default.fileExists(atPath: tempURL.path) else { return nil }

        let embedding: [Float]
        let quality: Float?
        do {
            let result = try await diarizer.process(tempURL)
            let best = result.segments
                .filter { !$0.embedding.isEmpty }
                .max(by: { $0.qualityScore < $1.qualityScore })
            if let best {
                embedding = best.embedding
                quality = best.qualityScore
            } else if let db = result.speakerDatabase?.values.first(where: { !$0.isEmpty }) {
                embedding = db
                quality = nil
            } else {
                return nil
            }
        } catch {
            NSLog("[PeopleStore] learnNewPersonFromAudioRange: diarize failed: \(error)")
            return nil
        }

        return await createPerson(
            name: name,
            audioURL: audioURL,
            startTime: startTime,
            endTime: endTime,
            embedding: embedding,
            qualityScore: quality,
            captureSource: captureSource
        )
    }

    /// Re-embed all samples and return the number of updated embeddings.
    @discardableResult
    func reembedAll(using diarizer: OfflineDiarizerManager) async -> Int {
        var count = 0
        let snapshot = people
        for person in snapshot {
            for sample in person.samples {
                let before = people.first(where: { $0.id == person.id })?
                    .samples.first(where: { $0.id == sample.id })?.embedding
                await reembedSample(sample, for: person, using: diarizer)
                let after = people.first(where: { $0.id == person.id })?
                    .samples.first(where: { $0.id == sample.id })?.embedding
                if let before, let after, before != after { count += 1 }
            }
        }
        saveIndex()
        return count
    }

    // MARK: - Math Utilities

    static func cosineSimilarity(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        let dot = zip(a, b).reduce(Float(0)) { $0 + $1.0 * $1.1 }
        let normA = sqrt(a.reduce(Float(0)) { $0 + $1 * $1 })
        let normB = sqrt(b.reduce(Float(0)) { $0 + $1 * $1 })
        guard normA > 0, normB > 0 else { return 0 }
        let value = dot / (normA * normB)
        return value.isFinite ? min(1, max(-1, value)) : 0
    }

    static func normalize(_ v: [Float]) -> [Float] {
        let norm = sqrt(v.reduce(Float(0)) { $0 + $1 * $1 })
        guard norm > 0 else { return v }
        return v.map { $0 / norm }
    }

    // MARK: - Audio Extraction

    @discardableResult
    private func extractAudioClip(from sourceURL: URL, start: Double, end: Double, to destURL: URL) async -> Bool {
        guard start >= 0, end > start, FileManager.default.fileExists(atPath: sourceURL.path) else {
            errorMessage = "No audio available for the voice sample."
            return false
        }
        let asset = AVURLAsset(url: sourceURL)
        let timeRange = CMTimeRange(
            start: CMTime(seconds: start, preferredTimescale: 1000),
            duration: CMTime(seconds: end - start, preferredTimescale: 1000)
        )

        guard let exportSession = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else { return false }
        exportSession.outputURL = destURL
        exportSession.outputFileType = .caf
        exportSession.timeRange = timeRange

        do {
            if #available(macOS 15.0, *) {
                try await exportSession.export(to: destURL, as: .caf)
            } else {
                await exportSession.export()
                if let error = exportSession.error { throw error }
            }
            guard try AVAudioFile(forReading: destURL).length > 0 else { throw CocoaError(.fileReadCorruptFile) }
            return true
        } catch {
            try? FileManager.default.removeItem(at: destURL)
            errorMessage = "Could not extract voice sample. \(error.localizedDescription)"
            return false
        }
    }

    // MARK: - Legacy Migration

    /// Migrate old VoicePrint data from ~/.meeting-recorder/voices/ to new People format
    private func migrateFromLegacyVoicePrints() {
        let legacyDir = URL(fileURLWithPath: Preferences.legacyVoicesPath)
        let fm = FileManager.default

        guard fm.fileExists(atPath: legacyDir.path),
              !fm.fileExists(atPath: indexURL.path) else { return }

        guard let files = try? fm.contentsOfDirectory(at: legacyDir, includingPropertiesForKeys: nil) else { return }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        for jsonFile in files where jsonFile.pathExtension == "json" {
            guard let data = try? Data(contentsOf: jsonFile),
                  let legacy = try? decoder.decode(LegacyVoicePrint.self, from: data) else { continue }

            let personID = legacy.id
            let personDir = peopleDir.appendingPathComponent(personID.uuidString)
            try? fm.createDirectory(at: personDir, withIntermediateDirectories: true)

            // Copy the audio sample
            guard !legacy.sampleFilename.contains("/"), legacy.sampleFilename != "..",
                  !legacy.sampleFilename.isEmpty else { continue }
            let legacySampleURL = legacyDir.appendingPathComponent(legacy.sampleFilename)
            let sampleID = UUID()
            let newSampleURL = personDir.appendingPathComponent("\(sampleID.uuidString).caf")
            if fm.fileExists(atPath: legacySampleURL.path) {
                try? fm.copyItem(at: legacySampleURL, to: newSampleURL)
            }

            let sample = VoiceSample(
                id: sampleID,
                embedding: Self.normalize(legacy.embedding),
                duration: 10, // approximate, legacy didn't store duration
                sourceRecordingID: nil,
                createdAt: legacy.createdAt,
                modelVersion: nil,
                qualityScore: nil,
                captureSource: nil
            )

            let person = Person(
                id: personID,
                name: legacy.name,
                samples: [sample],
                createdAt: legacy.createdAt,
                updatedAt: legacy.updatedAt,
                notes: nil
            )

            people.append(person)
        }

        if !people.isEmpty {
            people.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            saveIndex()
            print("Migrated \(people.count) voice prints to People format")
        }
    }
}

// Legacy model for migration only
private struct LegacyVoicePrint: Codable {
    let id: UUID
    var name: String
    var embedding: [Float]
    var sampleFilename: String
    var createdAt: Date
    var updatedAt: Date
}
