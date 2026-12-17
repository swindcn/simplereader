import SwiftUI

@main
struct PiperLabApp: App {
    var body: some Scene { WindowGroup { LabView() } }
}

struct LabView: View {
    @StateObject private var model = LabController()
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label("English (US) · Piper", systemImage: "waveform")
                    Text(model.status).foregroundStyle(.secondary).accessibilityIdentifier("lab.status")
                    #if targetEnvironment(simulator)
                    Label("Simulator", systemImage: "desktopcomputer").foregroundStyle(.orange)
                    #endif
                }
                Section("Test") {
                    Picker("Voice", selection: $model.voice) {
                        ForEach(LabVoice.allCases) { Text($0.name).tag($0) }
                    }
                    Picker("Text", selection: $model.corpus) {
                        ForEach(LabCorpus.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Picker("Playback", selection: $model.rate) {
                        Text("1x").tag(1.0)
                        Text("2x").tag(2.0)
                    }.pickerStyle(.segmented)
                    if model.corpus.playsOnce {
                        LabeledContent("Reading", value: "Full Passage")
                    } else { Picker("Duration", selection: $model.minutes) {
                        Text("1 minute").tag(1)
                        Text("5 minutes").tag(5)
                        Text("30 minutes").tag(30)
                    } }
                }.disabled(model.running)
                Section("Reading Position") {
                    Picker("Chapter", selection: Binding(get: { model.position.chapter }, set: { model.selectChapter($0) })) {
                        ForEach(model.chapters) { Text($0.title).tag($0.id) }
                    }.disabled(model.benchmarkMode)
                    Text(model.positionLabel).font(.caption).foregroundStyle(.secondary)
                    HStack(spacing: 12) {
                        Button { model.previousChapter() } label: { Image(systemName: "backward.end.fill").frame(maxWidth: .infinity, minHeight: 44) }
                            .disabled(!model.canPreviousChapter)
                            .accessibilityLabel("Previous chapter").help("Previous chapter")
                            .accessibilityIdentifier("lab.previousChapter")
                        Button { model.nextChapter() } label: { Image(systemName: "forward.end.fill").frame(maxWidth: .infinity, minHeight: 44) }
                            .disabled(!model.canNextChapter)
                            .accessibilityLabel("Next chapter").help("Next chapter")
                            .accessibilityIdentifier("lab.nextChapter")
                        Button { model.nextSentence() } label: { Image(systemName: "forward.frame.fill").frame(maxWidth: .infinity, minHeight: 44) }
                            .disabled(!model.canNextSentence)
                            .accessibilityLabel("Next sentence").help("Next sentence")
                            .accessibilityIdentifier("lab.nextSentence")
                    }.buttonStyle(.bordered)
                }
                Section {
                    Button { model.start() } label: { Label("Play Piper", systemImage: "play.fill") }
                        .disabled(model.running).accessibilityIdentifier("lab.play")
                    Button { model.start(benchmarkOnly: true) } label: { Label("Measure Synthesis", systemImage: "gauge.with.dots.needle.67percent") }
                        .disabled(model.running)
                    Button { model.compareSystemVoice() } label: { Label("Apple Voice · 1x", systemImage: "speaker.wave.2") }
                        .disabled(model.running)
                    Button(role: .destructive) { model.stop() } label: { Label("Stop", systemImage: "stop.fill") }
                    Button { model.resetEngine() } label: { Label("Unload Engine", systemImage: "arrow.counterclockwise") }
                        .disabled(model.running)
                }
                Section("Measurements") {
                    LabeledContent("Chunks", value: model.report.plannedChunks > 0 ? "\(model.report.measurements.count) / \(model.report.plannedChunks)" : "\(model.report.measurements.count)")
                    LabeledContent("Engine Load", value: seconds(model.report.engineLoadSeconds))
                    LabeledContent("Start to Play", value: model.report.startToPlayerPlaySeconds.map(seconds) ?? "—")
                    LabeledContent("RTF · p50", value: number(model.report.p50RTF))
                    LabeledContent("RTF · p95", value: number(model.report.p95RTF))
                    LabeledContent("Scheduling Underruns", value: "\(model.report.schedulingUnderruns)")
                    LabeledContent("Queue · Last Sample", value: seconds(model.report.measurements.last?.queuePlayableSeconds ?? 0))
                    LabeledContent("Footprint · Last Sample", value: String(format: "%.0f MB", model.report.measurements.last?.observedFootprintMB ?? 0))
                }
                if !model.currentText.isEmpty {
                    Section(model.benchmarkMode ? "Current Input" : "Reading Now") { Text(model.currentText).textSelection(.enabled) }
                }
                if model.corpus == .long {
                    Section("The Light at the River Station") {
                        ForEach(model.chapters) { chapter in
                            Text(chapter.title).font(.headline)
                            Text(chapter.sentences.joined(separator: " ")).textSelection(.enabled)
                        }
                    }
                }
                if !model.exportURLs.isEmpty {
                    Section { ShareLink(items: model.exportURLs) { Label("Export JSON + Preview WAV", systemImage: "square.and.arrow.up") } }
                }
            }
            .navigationTitle("Piper Lab")
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: model.corpus) { _ in model.corpusChanged() }
            .alert("Test Failed", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
                Button("OK") { model.error = nil }
            } message: { Text(model.error ?? "") }
            .task {
                if ProcessInfo.processInfo.environment["PIPER_LAB_SMOKE"] == "1" {
                    model.corpus = .short
                    model.start(maximumChunks: 12)
                }
            }
        }
    }
    private func seconds(_ value: Double) -> String { String(format: "%.2f s", value) }
    private func number(_ value: Double?) -> String { value.map { String(format: "%.3f", $0) } ?? "—" }
}
