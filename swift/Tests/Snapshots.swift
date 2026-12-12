import SwiftUI
import Testing
import SpeakerMatchingCore
@testable import MeetingRecorder

extension RecorderTests {
    /// Opt in explicitly. The ordinary test suite never rewrites README assets.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["RENDER_SNAPSHOTS"] == "1"))
    func snapshots() async throws {
        try await withFixtures { _ in
            _ = NSApplication.shared
            NSApp.appearance = NSAppearance(named: .aqua)
            let date = try #require(Calendar.current.date(from: DateComponents(
                year: 2026, month: 4, day: 10, hour: 10, minute: 30)))
            let names = ["Alex Rivera", "Maya Chen", "Sam Patel", "Jordan Lee"]
            let people = names.map { Person(id: UUID(), name: $0, samples: [], createdAt: date, updatedAt: date) }
            let state = AppState(peopleStore: PeopleStore(people: people))
            let lines: [(Int, Double, String)] = [
                (0, 0, "Let’s pick a date for the preview. Can we invite the first group on Tuesday?"),
                (1, 8, "Tuesday works. I’ll send the invitations in the morning and leave time for questions."),
                (2, 17, "How many people should we invite? We have twelve spots in the first session."),
                (0, 25, "Let’s start with eight. That leaves a little room for anyone who brings a teammate."),
                (1, 33, "I’ll include a link to the guide. Sam, could you check the screenshots before Monday?"),
                (2, 42, "Sure. I’ll also try the setup on a smaller screen and flag anything that’s hard to read."),
                (0, 51, "Great. We’ll compare notes after the preview and decide when to open the next group.")
            ]
            let segments = lines.enumerated().map { index, line in
                PersistedSegment(index: index, startTime: line.1, endTime: line.1 + 6, text: line.2,
                                 speaker: names[line.0], personID: people[line.0].id)
            }
            let transcript = TranscriptionService.formatTranscriptText(from: segments)
            let data = try JSONEncoder().encode(segments)
            let titles = ["Q2 Launch Planning", "Design Review", "Weekly Check-in", "Workshop Recap"]
            let entries = titles.enumerated().map { index, title in
                RecordingEntry(id: "fixture\(index)", filename: "fixture\(index).wav",
                    date: date.addingTimeInterval(-Double(index) * 90_000),
                    duration: [1124, 1920, 820, 2525][index], title: title,
                    status: index == 2 ? "transcribed" : "saved", transcript: transcript,
                    mergedSegmentsJSON: String(decoding: data, as: UTF8.self))
            }
            state.recordingStore.recordings = entries
            let current = entries[0]
            state.selectRecording(current)
            let audio = URL(fileURLWithPath: Preferences.shared.recordingsPath).appendingPathComponent(current.filename)
            try Data().write(to: audio)
            state.player.totalDuration = current.duration
            state.player.currentTime = 42
            state.player.progress = 42 / current.duration

            try render(NotchView(state: state, expanded: true, toggle: {}), "notch-idle")
            state.isRecording = true
            state.elapsedString = "08:24"
            state.recordingStore.recordings[0].status = "recording"
            state.recordingStore.recordings[0].duration = 0
            try render(NotchView(state: state, expanded: true, toggle: {}), "notch-recording")
            state.isRecording = false
            state.recordingStore.recordings = entries

            try render(RecordingDetailView(state: state, entry: current)
                .frame(width: 740, height: 590), "recording-detail")

            let suggestions = [
                SpeakerRecommendation(person: people[1], similarity: 0.52),
                SpeakerRecommendation(person: people[3], similarity: 0.36)
            ]
            for index in 0..<3 {
                let start = Double(index * 8)
                let speaker = DetectedSpeaker(label: "Speaker \(index + 1)", embedding: [],
                    matchedPerson: index == 0 ? people[0] : nil, matchScore: index == 0 ? 0.94 : nil,
                    assignedName: index == 0 ? names[0] : "Speaker \(index + 1)",
                    sampleStartTime: start, sampleEndTime: start + 6,
                    captureSource: index == 0 ? .microphone : .system,
                    recommendations: index == 1 ? suggestions : [])
                state.pendingSpeakers.append(speaker)
            }
            try render(SpeakerConfirmationView(state: state).frame(width: 570), "speaker-review")
        }
    }

    private func render(_ view: some View, _ name: String) throws {
        let output = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("assets")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let host = NSHostingView(rootView: view.environment(\.colorScheme, .light)
            .environment(\.displayScale, 2)
            .padding(.horizontal, name.hasPrefix("notch") ? 24 : 0)
            .padding(.bottom, name.hasPrefix("notch") ? 24 : 0)
            .background(name.hasPrefix("notch") ? Color(red: 0.87, green: 0.91, blue: 0.97) : Color.white))
        host.appearance = NSAppearance(named: .aqua)
        host.frame.size = host.fittingSize
        host.layoutSubtreeIfNeeded()
        func prepare(_ layer: CALayer) {
            // Redraw text at 2× without clearing pre-rendered symbol images.
            if layer.contents == nil {
                layer.contentsScale = 2
                layer.setNeedsDisplay()
            }
            layer.sublayers?.forEach(prepare)
        }
        host.wantsLayer = true
        if let layer = host.layer { prepare(layer) }
        let size = host.bounds.size
        let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2),
            pixelsHigh: Int(size.height * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        bitmap.size = size
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let png = try #require(bitmap.representation(using: .png, properties: [:]))
        try png.write(to: output.appendingPathComponent("\(name).png"), options: .atomic)
    }
}
