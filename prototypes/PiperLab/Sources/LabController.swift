import AVFoundation
import SwiftUI
import Darwin

@MainActor
final class LabController: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    @Published var corpus = LabCorpus.long
    @Published var voice = LabVoice.kristin
    @Published var rate = 2.0
    @Published var minutes = 1
    @Published var running = false
    @Published var status = "Ready"
    @Published var currentText = ""
    @Published var report = LabReport()
    @Published var exportURLs: [URL] = []
    @Published var error: String?
    @Published private(set) var position = LabPosition(chapter: 0, sentence: 0)
    @Published private(set) var benchmarkMode = false
    private let synthesizer = PiperSynthesizer()
    private let audioEngine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let timePitch = AVAudioUnitTimePitch()
    private let systemSpeech = AVSpeechSynthesizer()
    private var runTask: Task<Void, Never>?
    private var monitorTask: Task<Void, Never>?
    private struct ScheduledSentence {
        let endFrame: Int64
        let entry: LabReadingEntry
    }
    private var scheduledSentences: [ScheduledSentence] = []
    private var token = UUID()
    private var ledger = PlaybackLedger()
    private var sampleRate = 22_050.0
    private var started = false
    private var interrupted = false
    private var runStarted = 0.0
    private var format: AVAudioFormat?
    private var previewURL: URL?

    override init() {
        super.init()
        systemSpeech.delegate = self
        NotificationCenter.default.addObserver(self, selector: #selector(audioInterrupted),
                                               name: AVAudioSession.interruptionNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(routeChanged),
                                               name: AVAudioSession.routeChangeNotification, object: nil)
    }

    func resetEngine() {
        guard !running else { return }
        Task { await synthesizer.reset(); status = "Engine unloaded" }
    }

    func compareSystemVoice() {
        guard !running else { return }
        stopAudio()
        do {
            try configureSession()
            let utterance = AVSpeechUtterance(string: corpus.sentences.joined(separator: " "))
            utterance.voice = AVSpeechSynthesisVoice(language: "en-US")
            utterance.rate = AVSpeechUtteranceDefaultSpeechRate
            status = "Apple system voice · 1x"
            systemSpeech.speak(utterance)
        } catch { self.error = error.localizedDescription }
    }

    var chapters: [LabChapter] { corpus.chapters }
    var canPreviousChapter: Bool { position.chapter > 0 && !benchmarkMode }
    var canNextChapter: Bool { position.chapter + 1 < chapters.count && !benchmarkMode }
    var canNextSentence: Bool { LabNavigation.nextSentence(after: position, chapters: chapters) != nil && !benchmarkMode }
    var positionLabel: String {
        guard chapters.indices.contains(position.chapter) else { return "No chapter" }
        return "Chapter \(position.chapter + 1)/\(chapters.count) · Sentence \(position.sentence + 1)/\(chapters[position.chapter].sentences.count)"
    }

    func corpusChanged() {
        guard !running else { return }
        position = .init(chapter: 0, sentence: 0)
        currentText = ""
        status = "Ready"
    }

    func previousChapter() {
        guard canPreviousChapter else { return }
        seek(to: .init(chapter: position.chapter - 1, sentence: 0), action: "previous-chapter")
    }

    func nextChapter() {
        guard canNextChapter else { return }
        seek(to: .init(chapter: position.chapter + 1, sentence: 0), action: "next-chapter")
    }

    func nextSentence() {
        guard !benchmarkMode, let next = LabNavigation.nextSentence(after: position, chapters: chapters) else { return }
        seek(to: next, action: "next-sentence")
    }

    func selectChapter(_ index: Int) {
        guard chapters.indices.contains(index), !benchmarkMode else { return }
        seek(to: .init(chapter: index, sentence: 0), action: "select-chapter")
    }

    private func seek(to destination: LabPosition, action: String) {
        let resume = running
        stop()
        position = destination
        currentText = chapters[destination.chapter].sentences[destination.sentence]
        if resume { start(startingAt: destination, navigationAction: action) }
        else { status = "Ready" }
    }

    func start(benchmarkOnly: Bool = false, maximumChunks: Int? = nil, startingAt: LabPosition? = nil, navigationAction: String = "start") {
        guard !running else { return }
        let initial = startingAt ?? position
        let entries = LabNavigation.entries(from: initial, chapters: chapters)
        guard !entries.isEmpty else { error = "Reading position is invalid."; return }
        systemSpeech.stopSpeaking(at: .immediate)
        stopAudio()
        token = UUID()
        let activeToken = token
        running = true
        benchmarkMode = benchmarkOnly
        position = initial
        currentText = entries[0].text
        interrupted = false
        ledger = PlaybackLedger()
        scheduledSentences = []
        started = false
        exportURLs = []
        report = LabReport()
        report.hardware = Self.hardware()
        report.os = UIDevice.current.systemVersion
        #if targetEnvironment(simulator)
        report.simulator = true
        #endif
        report.corpus = corpus.rawValue
        report.startingChapter = initial.chapter
        report.startingSentence = initial.sentence
        report.navigationAction = navigationAction
        report.voice = "Piper " + voice.rawValue
        report.mode = benchmarkOnly ? "Synthesis only (no playback)" : "Continuous playback"
        report.playbackRate = rate
        report.thermalStart = String(describing: ProcessInfo.processInfo.thermalState)
        report.lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
        if let url = Bundle.main.url(forResource: "assets", withExtension: "json", subdirectory: "Voice"),
           let data = try? Data(contentsOf: url),
           let assets = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if voice == .kristin {
                report.modelSHA256 = assets["modelSHA256"] as? String ?? "unknown"
            } else {
                let voices = assets["additionalVoices"] as? [[String: String]] ?? []
                report.modelSHA256 = voices.first { $0["voice"] == voice.rawValue }?["modelSHA256"] ?? "unknown"
            }
        }
        let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        previewURL = directory.appendingPathComponent("preview-\(report.runID).wav")
        report.plannedChunks = corpus.playsOnce ? entries.count : 0
        report.inputWords = entries.map(\.text).joined(separator: " ").split(whereSeparator: \.isWhitespace).count
        let playsOnce = corpus.playsOnce
        let selectedVoice = voice
        let duration = Double(minutes * 60)
        runStarted = ProcessInfo.processInfo.systemUptime
        status = "Preparing"
        runTask = Task {
            guard !Task.isCancelled, token == activeToken else { return }
            do {
                if !benchmarkOnly { try configureSession() }
                var index = 0
                while !Task.isCancelled && token == activeToken {
                    if let maximumChunks, index >= maximumChunks { break }
                    if playsOnce && index >= entries.count { break }
                    if !playsOnce && index > 0 && ProcessInfo.processInfo.systemUptime - runStarted >= duration { break }
                    while !benchmarkOnly && queueSeconds > report.bufferLimitPlayableSeconds {
                        try await Task.sleep(nanoseconds: 100_000_000)
                        try Task.checkCancellation()
                    }
                    let entry = entries[index % entries.count]
                    let text = entry.text
                    if benchmarkOnly { currentText = text; position = entry.position }
                    let chunk = try await synthesizer.generate(text, voice: selectedVoice, previewURL: index == 0 ? previewURL : nil)
                    try Task.checkCancellation()
                    guard token == activeToken else { return }
                    let seconds = Double(chunk.samples.count) / Double(chunk.sampleRate)
                    report.engineLoadSeconds += chunk.loadSeconds
                    if !benchmarkOnly { try schedule(chunk, entry: entry, token: activeToken) }
                    report.measurements.append(.init(index: index, characters: text.count, synthesisSeconds: chunk.elapsed,
                        audioSeconds: seconds, playbackRate: rate, sampleCount: chunk.samples.count,
                        queuePlayableSeconds: queueSeconds, observedFootprintMB: Self.footprintMB(),
                        chapterIndex: entry.position.chapter, sentenceIndex: entry.position.sentence))
                    status = benchmarkOnly ? "Synthesizing" : (started ? "Playing" : "Buffering")
                    index += 1
                    if !benchmarkOnly && !started && queueSeconds >= report.startupBufferPlayableSeconds { beginPlayback() }
                }
                if !benchmarkOnly {
                    if !started && ledger.scheduled > 0 { beginPlayback() }
                    status = "Finishing buffered audio"
                    while ledger.completed < ledger.scheduled {
                        try await Task.sleep(nanoseconds: 100_000_000)
                        try Task.checkCancellation()
                    }
                }
                guard token == activeToken else { return }
                finish("completed")
            } catch is CancellationError {
                // Stop already invalidated the generation and saved its partial report.
            } catch {
                guard token == activeToken else { return }
                self.error = error.localizedDescription
                finish("failed: \(error.localizedDescription)")
            }
        }
    }

    func stop() {
        systemSpeech.stopSpeaking(at: .immediate)
        guard running else { stopAudio(); status = "Stopped"; return }
        token = UUID()
        runTask?.cancel()
        finish(interrupted ? "interrupted" : "stopped")
    }

    private func configureSession() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .spokenAudio, options: [])
        try session.setActive(true)
    }

    private func preparePlayer(sampleRate: Double) throws {
        guard format == nil else { return }
        self.sampleRate = sampleRate
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1) else {
            throw LabError.message("Invalid audio format")
        }
        self.format = format
        audioEngine.attach(player)
        audioEngine.attach(timePitch)
        audioEngine.connect(player, to: timePitch, format: format)
        audioEngine.connect(timePitch, to: audioEngine.mainMixerNode, format: format)
        timePitch.rate = Float(rate)
        audioEngine.prepare()
        try audioEngine.start()
    }

    private var playerFrame: Int64? {
        guard started, let render = player.lastRenderTime,
              let time = player.playerTime(forNodeTime: render) else { return nil }
        return time.sampleTime
    }

    private var queueSeconds: Double {
        LabMetrics.playableSeconds(scheduled: ledger.scheduled, consumed: ledger.consumed(playerFrame: playerFrame), sampleRate: sampleRate, rate: rate)
    }

    private func schedule(_ chunk: SynthesizedChunk, entry: LabReadingEntry, token: UUID) throws {
        try preparePlayer(sampleRate: Double(chunk.sampleRate))
        guard Double(chunk.sampleRate) == sampleRate, let format,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(chunk.samples.count)),
              let destination = buffer.floatChannelData?[0] else { throw LabError.message("PCM buffer allocation failed") }
        if ledger.enqueue(frames: Int64(buffer.frameCapacity), playerFrame: playerFrame, started: started) {
            report.schedulingUnderruns += 1
        }
        buffer.frameLength = buffer.frameCapacity
        chunk.samples.withUnsafeBufferPointer { source in destination.update(from: source.baseAddress!, count: source.count) }
        let endpoint = ledger.scheduled
        scheduledSentences.append(.init(endFrame: endpoint, entry: entry))
        player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.token == token else { return }
                self.ledger.complete(through: endpoint)
                self.updateAudiblePosition()
            }
        }
    }

    private func beginPlayback() {
        player.play()
        started = true
        report.startToPlayerPlaySeconds = ProcessInfo.processInfo.systemUptime - runStarted
        let activeToken = token
        monitorTask?.cancel()
        monitorTask = Task {
            while !Task.isCancelled && running && token == activeToken {
                updateAudiblePosition()
                do { try await Task.sleep(nanoseconds: 50_000_000) } catch { return }
            }
        }
    }

    private func updateAudiblePosition() {
        let consumed = ledger.consumed(playerFrame: playerFrame)
        while let first = scheduledSentences.first, first.endFrame <= consumed {
            applyAudibleEntry(first.entry)
            scheduledSentences.removeFirst()
        }
        if let active = scheduledSentences.first {
            applyAudibleEntry(active.entry)
        }
    }

    private func applyAudibleEntry(_ entry: LabReadingEntry) {
        if position != entry.position { position = entry.position }
        if currentText != entry.text { currentText = entry.text }
    }

    private func finish(_ state: String) {
        stopAudio()
        running = false
        benchmarkMode = false
        report.status = state
        report.thermalEnd = String(describing: ProcessInfo.processInfo.thermalState)
        status = state == "completed" ? "Completed" : state.capitalized
        saveReport()
    }

    private func stopAudio() {
        monitorTask?.cancel()
        monitorTask = nil
        player.stop()
        audioEngine.stop()
        if format != nil {
            audioEngine.detach(player)
            audioEngine.detach(timePitch)
        }
        format = nil
        scheduledSentences = []
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func saveReport() {
        struct Export: Encodable {
            let report: LabReport
            let p50RTF: Double?
            let p95RTF: Double?
            let weightedRTF: Double?
            let worstRTF: Double?
            let peakObservedFootprintMB: Double?
            let notes: String
        }
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let document = Export(report: report, p50RTF: report.p50RTF, p95RTF: report.p95RTF,
                weightedRTF: report.totalRTF, worstRTF: report.measurements.map(\.rtf).max(),
                peakObservedFootprintMB: report.measurements.map(\.observedFootprintMB).max(),
                notes: "RTF excludes cold engine load and WAV writing, includes text frontend and ONNX generation. 2x uses TimePitch, not native 2x synthesis. Startup is player.play call, not measured acoustic onset. Underruns are scheduling estimates, not audible-gap measurements. Footprint is sampled after each chunk, not true peak. Simulator timings are not iPhone CPU benchmarks. Preview WAV is only the first chunk at 1x. Corpus text is built-in test text; no telemetry or network API.")
            let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            let url = directory.appendingPathComponent("report-\(report.runID).json")
            try encoder.encode(document).write(to: url, options: .atomic)
            exportURLs = [url]
            if let previewURL, FileManager.default.fileExists(atPath: previewURL.path) { exportURLs.append(previewURL) }
        } catch { self.error = "Report export failed: \(error.localizedDescription)" }
    }

    @objc private func audioInterrupted(_ notification: Notification) {
        guard notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue else { return }
        interrupted = true
        stop()
    }
    @objc private func routeChanged(_ notification: Notification) {
        guard notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue else { return }
        interrupted = true
        stop()
    }

    private static func hardware() -> String {
        var name = utsname()
        uname(&name)
        return withUnsafePointer(to: &name.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: 1) { String(cString: $0) }
        }
    }
    private static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }
}
