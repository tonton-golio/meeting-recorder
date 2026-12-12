import Foundation

struct MarkdownWriter {

    static func save(
        title: String,
        transcript: String,
        recordingID: String,
        duration: TimeInterval,
        speakers: [String] = [],
        notes: String? = nil,
        date: Date = Date()
    ) throws -> String {
        guard !recordingID.isEmpty, !recordingID.contains("/") else { throw CocoaError(.fileWriteInvalidFileName) }
        let prefs = Preferences.shared
        let dir = URL(fileURLWithPath: prefs.meetingsPath)
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)

        let slug = slugify(title.isEmpty ? recordingID : title)
        let filename = "\(recordingID)-\(slug).md"
        let filepath = dir.appendingPathComponent(filename)

        // Resolve which speakers have a people page (for wikilinks)
        let linkedSpeakers = resolveLinkedSpeakers(speakers)

        // Apply wikilinks in transcript body
        // Transcript format: [Speaker Name] [MM:SS]
        // Replace [Speaker Name] with [[slug|Speaker Name]] (Obsidian alias syntax)
        let linkedTranscript = transcript.components(separatedBy: "\n").map { line in
            for (name, slug) in linkedSpeakers where line.hasPrefix("[\(name)] [") {
                return "[[\(slug)|\(name)]]" + line.dropFirst(name.count + 2)
            }
            return line
        }.joined(separator: "\n")

        let minutes = Int(exactly: (duration / 60).rounded(.towardZero)) ?? 0
        let durationStr = duration > 0 ? "\(minutes) min" : ""
        let audioFile = "\(recordingID).wav"
        // A JSON string is also a valid double-quoted YAML scalar.
        func quote(_ value: String) throws -> String {
            String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
        }
        let speakerEntries = try speakers.map { name in
            if let (_, slug) = linkedSpeakers.first(where: { $0.0 == name }) {
                return try quote("[[\(slug)|\(name)]]")
            }
            return try quote(name)
        }

        var lines: [String] = []
        lines.append("---")
        lines.append("date: \(dateISO(date))")
        lines.append("title: \(try quote(title))")
        lines.append("duration: \"\(durationStr)\"")
        if !speakerEntries.isEmpty {
            lines.append("speakers: [\(speakerEntries.joined(separator: ", "))]")
        }
        lines.append("audio_file: \(try quote(audioFile))")
        lines.append("tags: [meeting]")
        lines.append("---")
        lines.append("")

        if let notes = notes, !notes.isEmpty {
            lines.append("## Notes")
            lines.append("")
            lines.append(notes)
            lines.append("")
        }

        lines.append("## Transcript")
        lines.append("")
        lines.append(linkedTranscript)
        lines.append("")

        let content = lines.joined(separator: "\n")
        try content.write(to: filepath, atomically: true, encoding: .utf8)
        try removePreviousExports(recordingID: recordingID, keeping: filename)
        return filepath.path
    }

    /// Only delete files with the recorder's matching front matter, after the new write succeeds.
    static func removePreviousExports(recordingID: String, keeping filename: String? = nil) throws {
        let dir = URL(fileURLWithPath: Preferences.shared.meetingsPath)
        let fm = FileManager.default
        guard fm.fileExists(atPath: dir.path) else { return }
        let files = try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isRegularFileKey])
        for file in files where file.pathExtension == "md" && file.lastPathComponent.hasPrefix(recordingID + "-")
            && file.lastPathComponent != filename {
            guard try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { continue }
            let contents = try String(contentsOf: file, encoding: .utf8)
            guard contents.hasPrefix("---\n"), let end = contents.range(of: "\n---\n"),
                  contents[..<end.lowerBound].contains("\naudio_file: \"\(recordingID).wav\"\n") else { continue }
            try fm.removeItem(at: file)
        }
    }

    /// For each speaker name, check if a people page exists under peoplePagesPath.
    /// Returns array of (originalName, slug) for speakers that have a matching page.
    private static func resolveLinkedSpeakers(_ speakers: [String]) -> [(String, String)] {
        let pagesPath = Preferences.shared.peoplePagesPath
        guard !pagesPath.isEmpty else { return [] }

        let fm = FileManager.default
        let baseURL = URL(fileURLWithPath: pagesPath)
        guard fm.fileExists(atPath: baseURL.path) else { return [] }

        // Build a set of all .md file stems found recursively under peoplePagesPath
        let knownSlugs = collectPageSlugs(under: baseURL)

        var result: [(String, String)] = []
        for name in speakers {
            let slug = speakerSlug(name)
            if knownSlugs.contains(slug) {
                result.append((name, slug))
            }
        }
        return result
    }

    /// Recursively collect all .md file stems (without extension) under a directory.
    private static func collectPageSlugs(under dir: URL) -> Set<String> {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: dir,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        var slugs = Set<String>()
        for case let fileURL as URL in enumerator {
            if fileURL.pathExtension == "md" {
                slugs.insert(fileURL.deletingPathExtension().lastPathComponent)
            }
        }
        return slugs
    }

    /// Slug for matching speaker names to people page filenames:
    /// lowercase, spaces to dashes, strip non-alphanumeric except dashes.
    static func speakerSlug(_ name: String) -> String {
        name
            .folding(options: .diacriticInsensitive, locale: .current)
            .lowercased()
            .replacingOccurrences(of: #"[^a-z0-9\s-]"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"[\s]+"#, with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }

    /// Extract unique speaker names from transcript text
    static func extractSpeakers(from transcript: String) -> [String] {
        // Transcript format: [Speaker Name] [MM:SS]\nText
        let pattern = #"^\[(.+?)\] \[\d+:\d+\]"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .anchorsMatchLines) else {
            return []
        }
        let range = NSRange(transcript.startIndex..., in: transcript)
        var names = Set<String>()
        regex.enumerateMatches(in: transcript, range: range) { match, _, _ in
            if let nameRange = match.flatMap({ Range($0.range(at: 1), in: transcript) }) {
                let name = String(transcript[nameRange])
                // Skip generic speaker labels
                if !name.hasPrefix("Speaker ") && name != "Speaker" {
                    names.insert(name)
                }
            }
        }
        return names.sorted()
    }

    // MARK: - Helpers

    private static func dateISO(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    static func slugify(_ text: String) -> String {
        text
            .folding(options: .diacriticInsensitive, locale: .current)
            .lowercased()
            .replacingOccurrences(of: #"[^\w\s-]"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"[-\s]+"#, with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }
}
