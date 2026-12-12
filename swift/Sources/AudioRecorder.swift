import AVFoundation
import Foundation
import SpeakerMatchingCore

func debugLog(_ message: String) {
    NSLog("%@", message)
}

@MainActor
class AudioRecorder: ObservableObject {
    @Published var isRecording = false

    // Mic recording (legacy AVAudioRecorder path).
    private var avRecorder: AVAudioRecorder?
    /// Voice-processed mic capture — used when Preferences.voiceProcessingEnabled
    /// is true. Provides Apple's built-in echo cancellation so speaker-on
    /// meetings don't bleed remote audio back into the mic stem.
    private var vpCapture: VoiceProcessedMicCapture?
    private(set) var startTime: Date?
    private(set) var recordingID: String?
    private(set) var filePath: URL?
    private(set) var duration: TimeInterval = 0

    // System-audio side channel (captures what would be heard through headphones/speakers)
    private var systemAudio: SystemAudioCapture?
    private var captureStart: Task<Void, Never>?
    private var systemAudioURL: URL?
    @Published var systemAudioWarning: String?      // non-nil if we couldn't start SCK

    /// Rolling history of mic audio levels (0–1) for waveform display.
    @Published var micLevelHistory: [Float] = []
    /// Rolling history of system audio levels (0–1) for waveform display.
    @Published var systemLevelHistory: [Float] = []
    private var meterTimer: Timer?
    private static let historySize = 50

    var elapsed: TimeInterval {
        guard let start = startTime, isRecording else { return 0 }
        return Date().timeIntervalSince(start)
    }

    func start() throws -> String {
        guard !isRecording else { throw RecorderError.alreadyRecording }
        systemAudioWarning = nil
        debugLog("[AudioRecorder] start() called — captureSystemAudio=\(Preferences.shared.captureSystemAudio) voiceProcessing=\(Preferences.shared.voiceProcessingEnabled)")

        let recordingsDir = URL(fileURLWithPath: Preferences.shared.recordingsPath)
        try FileManager.default.createDirectory(at: recordingsDir, withIntermediateDirectories: true)

        let base = Self.makeID()
        var id = base
        while [".wav", ".mic.wav", ".sys.wav"].contains(where: {
            FileManager.default.fileExists(atPath: recordingsDir.appendingPathComponent(id + $0).path)
        }) {
            id = base + "_" + UUID().uuidString
        }
        let micURL = recordingsDir.appendingPathComponent("\(id).mic.wav")
        let finalURL = recordingsDir.appendingPathComponent("\(id).wav")
        let sysURL = recordingsDir.appendingPathComponent("\(id).sys.wav")

        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatLinearPCM),
            AVSampleRateKey: 16000.0,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
        ]

        if Preferences.shared.voiceProcessingEnabled {
            // Voice-processed path: AVAudioEngine + AEC + noise suppression.
            // Falls back to AVAudioRecorder on failure (e.g. another app already
            // owns the input device with an incompatible voice-processing config).
            do {
                let capture = VoiceProcessedMicCapture()
                try capture.start(outputURL: micURL)
                vpCapture = capture
                debugLog("[AudioRecorder] Voice-processed mic capture started")
            } catch {
                debugLog("[AudioRecorder] Voice-processing capture failed (\(error)) — using AVAudioRecorder")
                avRecorder = try AVAudioRecorder(url: micURL, settings: settings)
                avRecorder?.isMeteringEnabled = true
                guard let recorder = avRecorder, recorder.record() else {
                    throw RecorderError.failedToStart
                }
            }
        } else {
            avRecorder = try AVAudioRecorder(url: micURL, settings: settings)
            avRecorder?.isMeteringEnabled = true
            guard let recorder = avRecorder, recorder.record() else {
                throw RecorderError.failedToStart
            }
        }

        recordingID = id
        filePath = finalURL
        startTime = Date()
        isRecording = true

        // Best-effort: set up system-audio capture (the other side of calls).
        // Assign systemAudio BEFORE startMetering() so the level callback wires up.
        if Preferences.shared.captureSystemAudio {
            let capture = SystemAudioCapture()
            capture.onCaptureIssueDetected = { [weak self] message in
                Task { @MainActor in
                    guard let self, self.recordingID == id else { return }
                    self.systemAudioWarning = message
                    debugLog("[AudioRecorder] System audio issue: \(message)")
                }
            }
            systemAudio = capture
            systemAudioURL = sysURL
        }

        startMetering()

        // Start the async capture after metering is wired up.
        if let capture = systemAudio {
            captureStart = Task { [weak self] in
                do {
                    try await capture.start(outputURL: sysURL)
                } catch {
                    self?.systemAudioWarning = error.localizedDescription
                    debugLog("[AudioRecorder] System audio capture failed: \(error)")
                }
            }
        }
        return id
    }

    func stop() async throws -> (id: String, url: URL, duration: TimeInterval, micOnly: Bool) {
        guard isRecording, let id = recordingID, let finalURL = filePath else {
            throw RecorderError.notRecording
        }
        stopMetering()
        let recordedDuration: TimeInterval
        if let vp = vpCapture {
            recordedDuration = vp.recordedDuration
            vp.stop()
        } else {
            recordedDuration = avRecorder?.currentTime ?? 0
            avRecorder?.stop()
        }
        let dur = recordedDuration > 0
            ? recordedDuration
            : Date().timeIntervalSince(startTime ?? Date())
        let sysURL = systemAudioURL
        let recordingsDir = finalURL.deletingLastPathComponent()
        let micURL = recordingsDir.appendingPathComponent("\(id).mic.wav")

        duration = dur
        isRecording = false
        avRecorder = nil
        vpCapture = nil
        recordingID = nil
        filePath = nil
        startTime = nil

        // Stop SCK capture then mix — awaited so the WAV is fully written before returning.
        let sysCapture = systemAudio
        systemAudio = nil
        systemAudioURL = nil

        // A rapid stop can arrive while ScreenCaptureKit is still obtaining permission.
        await captureStart?.value
        captureStart = nil
        if let sysCapture {
            await sysCapture.stop()
            let report = sysCapture.report()
            debugLog("[AudioRecorder] System audio report: \(report.logLine)")
            systemAudioWarning = systemAudioWarning ?? report.warningMessage
        }
        let micOnly = try await Task.detached(priority: .userInitiated) {
            try Self.produceFinalMix(micURL: micURL, sysURL: sysURL, finalURL: finalURL)
        }.value
        return (id, finalURL, dur, micOnly)
    }

    private static func makeID() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd_HHmmss"
        return f.string(from: Date())
    }

    // MARK: - Audio Level Metering

    private func startMetering() {
        micLevelHistory = Array(repeating: 0, count: Self.historySize)
        systemLevelHistory = Array(repeating: 0, count: Self.historySize)

        // Wire up system audio level callback
        if let capture = systemAudio, let id = recordingID {
            capture.levelCallback = { [weak self] level in
                Task { @MainActor [weak self] in
                    guard let self, self.recordingID == id else { return }
                    self.systemLevelHistory.append(level)
                    if self.systemLevelHistory.count > Self.historySize {
                        self.systemLevelHistory.removeFirst(self.systemLevelHistory.count - Self.historySize)
                    }
                }
            }
        }

        let timer = Timer(timeInterval: 0.08, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isRecording else { return }
                let normalized: Float
                if let vp = self.vpCapture {
                    normalized = vp.currentLevel
                } else if let rec = self.avRecorder {
                    rec.updateMeters()
                    let db = rec.averagePower(forChannel: 0)
                    normalized = max(0, min(1, (db + 50) / 50))
                } else {
                    return
                }
                self.micLevelHistory.append(normalized)
                if self.micLevelHistory.count > Self.historySize {
                    self.micLevelHistory.removeFirst(self.micLevelHistory.count - Self.historySize)
                }
                // If no system audio capture, still push zeros so the waveform stays aligned
                if self.systemAudio == nil || self.systemAudioWarning != nil {
                    self.systemLevelHistory.append(0)
                    if self.systemLevelHistory.count > Self.historySize {
                        self.systemLevelHistory.removeFirst(self.systemLevelHistory.count - Self.historySize)
                    }
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        meterTimer = timer
    }

    private func stopMetering() {
        meterTimer?.invalidate()
        meterTimer = nil
    }

    // MARK: - Offline mix of mic + system audio

    /// Produces the final 16kHz mono WAV at `finalURL` by summing mic + system audio.
    /// If the system-audio file is missing or empty, the mic recording is copied verbatim.
    /// Raw stems are retained next to the final file so speaker matching can
    /// infer whether a diarized voice came mostly from mic or system audio.
    nonisolated static func produceFinalMix(micURL: URL, sysURL: URL?, finalURL: URL) throws -> Bool {
        let fm = FileManager.default
        let sysSummary: AudioEnergySummary? = {
            guard let u = sysURL else { return nil }
            guard let attrs = try? fm.attributesOfItem(atPath: u.path),
                  let size = attrs[.size] as? NSNumber else { return nil }
            guard size.intValue > 4096 else { return nil }
            return try? AudioEnergyAnalyzer.summarize(url: u)
        }()
        if let sysSummary {
            debugLog("[AudioRecorder] System stem energy: duration=\(String(format: "%.2f", sysSummary.duration))s rms=\(String(format: "%.6f", sysSummary.rms)) peak=\(String(format: "%.6f", sysSummary.peak)) active=\(String(format: "%.3f", sysSummary.activeRatio))")
        }
        // Only publish complete files. Leave both original stems available on failure.
        let temp = finalURL.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).wav")
        defer { try? fm.removeItem(at: temp) }
        if let sysURL, sysSummary?.hasAudibleContent == true {
            do {
                try autoreleasepool {
                    try mix(micURL: micURL, sysURL: sysURL, finalURL: temp)
                }
                try fm.moveItem(at: temp, to: finalURL)
                return false
            } catch {
                debugLog("[AudioRecorder] Mix failed, falling back to mic: \(error)")
            }
        }
        try fm.copyItem(at: micURL, to: finalURL)
        return true
    }

    nonisolated private static func mix(micURL: URL, sysURL: URL, finalURL: URL) throws {
        let micFile = try AVAudioFile(forReading: micURL)
        let sysFile = try AVAudioFile(forReading: sysURL)

        // Final format: same as existing pipeline — 16kHz mono.
        let targetSR: Double = 16_000
        guard let outFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: targetSR,
            channels: 1,
            interleaved: false
        ) else { throw RecorderError.failedToMix }
        let writeSettings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatLinearPCM),
            AVSampleRateKey: targetSR,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
        ]
        let outFile = try AVAudioFile(forWriting: finalURL, settings: writeSettings)

        let micMono = try Self.readAndResample(file: micFile, to: outFormat)
        let sysMono = try Self.readAndResample(file: sysFile, to: outFormat)
        let sysGain = Self.systemMixGain(mic: micMono, system: sysMono)
        debugLog("[AudioRecorder] Mixing mic + system with systemGain=\(String(format: "%.2f", sysGain))")

        // Sum with soft clamp. System audio can arrive quieter than the mic,
        // so apply a bounded automatic gain before clamping.
        let n = max(micMono.frameLength, sysMono.frameLength)
        guard let mixed = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: n) else {
            throw RecorderError.failedToMix
        }
        mixed.frameLength = n
        guard let mixPtr = mixed.floatChannelData?[0],
              let micPtr = micMono.floatChannelData?[0],
              let sysPtr = sysMono.floatChannelData?[0] else {
            throw RecorderError.failedToMix
        }
        let micN = Int(micMono.frameLength)
        let sysN = Int(sysMono.frameLength)
        for i in 0..<Int(n) {
            let m = i < micN ? micPtr[i] : 0
            let s = i < sysN ? sysPtr[i] * sysGain : 0
            var v = m + s
            if v > 1.0 { v = 1.0 } else if v < -1.0 { v = -1.0 }
            mixPtr[i] = v
        }
        try outFile.write(from: mixed)
        if #available(macOS 15, *) { outFile.close() }
    }

    nonisolated private static func systemMixGain(mic: AVAudioPCMBuffer, system: AVAudioPCMBuffer) -> Float {
        let micStats = bufferStats(mic)
        let systemStats = bufferStats(system)
        guard systemStats.rms > 0.0002, systemStats.peak > 0.0005 else { return 1 }

        let targetRMS = max(0.03, min(0.08, micStats.rms * 0.9))
        let rmsGain = targetRMS / systemStats.rms
        let peakLimitedGain = 0.90 / max(systemStats.peak, 0.0001)
        return min(max(1, rmsGain), min(4, peakLimitedGain))
    }

    nonisolated private static func bufferStats(_ buffer: AVAudioPCMBuffer) -> (rms: Float, peak: Float) {
        guard let data = buffer.floatChannelData else { return (0, 0) }
        let frames = Int(buffer.frameLength)
        let channels = Int(buffer.format.channelCount)
        guard frames > 0, channels > 0 else { return (0, 0) }
        var sumSq: Float = 0
        var peak: Float = 0
        var count = 0
        for channel in 0..<channels {
            let p = data[channel]
            for frame in 0..<frames {
                let value = p[frame]
                sumSq += value * value
                peak = max(peak, abs(value))
                count += 1
            }
        }
        guard count > 0 else { return (0, 0) }
        return (sqrt(sumSq / Float(count)), peak)
    }

    nonisolated private static func readAndResample(file: AVAudioFile, to outFormat: AVAudioFormat) throws -> AVAudioPCMBuffer {
        let inFormat = file.processingFormat
        guard let frameCount = AVAudioFrameCount(exactly: file.length), frameCount > 0 else {
            throw RecorderError.failedToMix
        }
        let ratio = outFormat.sampleRate / inFormat.sampleRate
        let capacity = Double(frameCount) * ratio + 1024
        guard capacity > 0, capacity <= Double(UInt32.max),
              let converter = AVAudioConverter(from: inFormat, to: outFormat),
              let input = AVAudioPCMBuffer(pcmFormat: inFormat, frameCapacity: 4096),
              let output = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: AVAudioFrameCount(capacity)) else {
            throw RecorderError.failedToMix
        }

        // AVAudioFile may return fewer frames than requested before EOF. Feed
        // the converter in chunks, including the last partial buffer.
        var remaining = frameCount
        var readError: Error?
        var conversionError: NSError?
        let status = converter.convert(to: output, error: &conversionError) { requested, state in
            do {
                guard remaining > 0 else {
                    state.pointee = .endOfStream
                    return nil
                }
                try file.read(into: input, frameCount: min(requested, input.frameCapacity, remaining))
                remaining -= input.frameLength
                if input.frameLength > 0 {
                    state.pointee = .haveData
                    return input
                }
            } catch {
                readError = error
            }
            state.pointee = .endOfStream
            return nil
        }
        if let readError { throw readError }
        guard status != .error, remaining == 0, output.frameLength > 0 else {
            throw conversionError ?? RecorderError.failedToMix
        }
        return output
    }

    enum RecorderError: LocalizedError {
        case alreadyRecording, notRecording, failedToStart, failedToMix
        var errorDescription: String? {
            switch self {
            case .notRecording: return "No recording is active"
            case .alreadyRecording: return "Already recording"
            case .failedToStart: return "Failed to start audio recording"
            case .failedToMix: return "Failed to mix mic and system audio"
            }
        }
    }
}

// MARK: - Voice-Processed Mic Capture

/// Microphone capture using AVAudioEngine with the voice-processing input
/// node enabled. Engages Apple's acoustic echo cancellation + noise
/// suppression so that when the
/// user is on a call without headphones, the remote participants' voices
/// coming back through the mic are subtracted before reaching the file.
///
/// Writes a 16kHz mono int16 PCM WAV at the requested URL, matching the
/// format produced by the legacy `AVAudioRecorder` path so the rest of the
/// pipeline (mixer, diarizer, transcriber) doesn't have to know which
/// backend ran. Lock-protected internally because the tap callback fires
/// on the audio render thread.
final class VoiceProcessedMicCapture: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private var file: AVAudioFile?
    private var converter: AVAudioConverter?
    private let lock = NSLock()
    private var _level: Float = 0
    private var _outputFrames: Int64 = 0
    private let outputSampleRate: Double = 16_000

    var currentLevel: Float {
        lock.lock(); defer { lock.unlock() }
        return _level
    }

    /// Duration of audio committed to disk so far, in seconds. Computed
    /// from the output sample rate to stay accurate even if the input
    /// node negotiates a different rate (VPIO often selects 24kHz).
    var recordedDuration: TimeInterval {
        lock.lock(); defer { lock.unlock() }
        return Double(_outputFrames) / outputSampleRate
    }

    func start(outputURL: URL) throws {
        let input = engine.inputNode
        try input.setVoiceProcessingEnabled(true)

        // Clamp the "other audio" ducking to its minimum so VPIO doesn't drop
        // the system output level just to make AEC easier — that made the
        // meeting itself inaudible to the user. AGC is left at its default
        // (enabled) because disabling it produces a near-silent mic capture
        // on macOS — the input pre-amp is part of how VPIO surfaces audio.
        if #available(macOS 14.0, *) {
            input.voiceProcessingOtherAudioDuckingConfiguration =
                AVAudioVoiceProcessingOtherAudioDuckingConfiguration(
                    enableAdvancedDucking: false,
                    duckingLevel: .min
                )
        }

        let inputFormat = input.outputFormat(forBus: 0)
        debugLog("[VoiceProcessedMic] input format: sr=\(inputFormat.sampleRate) ch=\(inputFormat.channelCount)")

        let writeSettings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatLinearPCM),
            AVSampleRateKey: outputSampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
        ]
        let f = try AVAudioFile(forWriting: outputURL, settings: writeSettings)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0,
              let conv = AVAudioConverter(from: inputFormat, to: f.processingFormat) else {
            throw AudioRecorder.RecorderError.failedToStart
        }

        lock.lock()
        self.file = f
        self.converter = conv
        self._outputFrames = 0
        self._level = 0
        lock.unlock()

        input.installTap(onBus: 0, bufferSize: 4096, format: inputFormat) { [weak self] buffer, _ in
            self?.handle(buffer: buffer)
        }

        try engine.start()
    }

    func stop() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        lock.lock()
        file = nil
        converter = nil
        lock.unlock()
    }

    private func handle(buffer: AVAudioPCMBuffer) {
        let level = Self.normalizedLevel(buffer)
        let inFormat = buffer.format

        lock.lock()
        defer { lock.unlock() }

        _level = level
        guard let f = file, let conv = converter else { return }

        let outFormat = f.processingFormat
        let ratio = outFormat.sampleRate / inFormat.sampleRate
        let outCapacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio + 1024)
        guard let outBuf = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: outCapacity) else { return }

        var consumed = false
        var convError: NSError?
        let status = conv.convert(to: outBuf, error: &convError) { _, outStatus in
            if consumed {
                outStatus.pointee = .noDataNow
                return nil
            }
            consumed = true
            outStatus.pointee = .haveData
            return buffer
        }
        if status != .error, outBuf.frameLength > 0 {
            do {
                try f.write(from: outBuf)
                _outputFrames += Int64(outBuf.frameLength)
            } catch {
                NSLog("[VoiceProcessedMic] file write error: \(error)")
            }
        }
    }

    /// RMS-based 0–1 level, calibrated against the same -50dB → 0 floor
    /// AVAudioRecorder uses, so the waveform display behaves identically.
    private static func normalizedLevel(_ buffer: AVAudioPCMBuffer) -> Float {
        guard let data = buffer.floatChannelData else { return 0 }
        let frames = Int(buffer.frameLength)
        let channels = Int(buffer.format.channelCount)
        guard frames > 0, channels > 0 else { return 0 }
        var sumSq: Float = 0
        var count = 0
        for c in 0..<channels {
            let p = data[c]
            for i in 0..<frames {
                let v = p[i]
                sumSq += v * v
                count += 1
            }
        }
        guard count > 0 else { return 0 }
        let rms = sqrt(sumSq / Float(count))
        let db = rms > 0 ? 20 * log10f(rms) : -120
        return max(0, min(1, (db + 50) / 50))
    }
}
