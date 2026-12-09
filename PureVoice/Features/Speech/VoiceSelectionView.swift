import SwiftUI

struct VoiceSelectionView: View {
    @Environment(\.appStrings) private var strings
    @Environment(\.analyticsService) private var analytics
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    let voices: [SpeechVoice]
    let selectedVoiceIdentifier: String?
    var refreshVoices: (() -> [SpeechVoice])? = nil
    let onSelect: (String?) -> Void
    @State private var refreshedVoices: [SpeechVoice]?

    var body: some View {
        NavigationView {
            List {
                SystemVoicesSection(voices: refreshedVoices ?? voices, selectedVoiceIdentifier: selectedVoiceIdentifier) {
                    onSelect($0)
                    if let analytics {
                        analytics.recordVoice(.voiceSelected(.system), epoch: analytics.voiceOperationEpoch)
                    }
                    dismiss()
                }
            }
            .navigationTitle(strings.chooseVoice)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(strings.close) { dismiss() } } }
        }
        .navigationViewStyle(.stack)
        .analyticsScreen(.voices)
        .onAppear { refreshedVoices = refreshVoices?() }
        .onChange(of: scenePhase) { phase in
            if phase == .active { refreshedVoices = refreshVoices?() }
        }
    }
}

private struct SystemVoicesSection: View {
    @Environment(\.appStrings) private var strings
    let voices: [SpeechVoice]
    let selectedVoiceIdentifier: String?
    let onSelect: (String?) -> Void

    var body: some View {
        Section {
            VoiceChoiceButton(title: strings.systemDefault, selected: selectedVoiceIdentifier == nil) { onSelect(nil) }
                .accessibilityIdentifier("voices.system.default")
            ForEach(VoiceSelectionCatalog.systemVoices(voices)) { voice in
                VoiceChoiceButton(title: voice.name, selected: selectedVoiceIdentifier == voice.identifier,
                    detail: strings.systemVoiceQualityLabel(voice.quality)) { onSelect(voice.identifier) }
                    .accessibilityIdentifier("voices.system.\(voice.identifier)")
            }
            NavigationLink {
                SystemVoiceDownloadGuide()
            } label: {
                Label(strings.systemVoiceDownloadTitle, systemImage: "plus")
            }
            .accessibilityIdentifier("voices.system.downloadGuide")
        } header: {
            Text(strings.systemVoicesTitle)
        } footer: {
            Text(strings.systemVoiceQualityNote)
        }
    }
}

struct SystemVoiceDownloadGuide: View {
    @Environment(\.appStrings) private var strings
    var body: some View {
        List {
            Section {
                Text(strings.systemVoiceDownloadPath)
                Text(strings.systemVoiceDownloadDetails)
            }
            Section {
                Text(strings.systemVoiceAvailabilityNote)
                Link(strings.appleVoiceDownloadGuide, destination: strings.systemVoiceSupportURL)
            }
        }
        .navigationTitle(strings.systemVoiceDownloadTitle)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct VoiceTileChoice: Identifiable, Equatable {
    let voice: SpeechVoice?
    var id: String { voice?.identifier ?? "system-default" }
}

enum InlineVoiceCatalog {
    static func choices(_ voices: [SpeechVoice]) -> [VoiceTileChoice] {
        VoiceSelectionCatalog.systemVoices(voices).map { VoiceTileChoice(voice: $0) } + [.init(voice: nil)]
    }
    static func pageCount(_ voices: [SpeechVoice]) -> Int { (choices(voices).count + 3) / 4 }
    static func page(_ voices: [SpeechVoice], index: Int) -> [VoiceTileChoice] {
        let options = choices(voices)
        let start = min(max(0, index), pageCount(voices) - 1) * 4
        return Array(options.dropFirst(start).prefix(4))
    }
}

struct InlineVoicePageState {
    private(set) var page = 0
    private(set) var choices = [VoiceTileChoice(voice: nil)]
    private var initialized = false
    var pageCount: Int { (choices.count + 3) / 4 }
    var visibleChoices: [VoiceTileChoice] { Array(choices.dropFirst(page * 4).prefix(4)) }

    mutating func synchronize(voices: [SpeechVoice], selectedIdentifier: String?) {
        choices = InlineVoiceCatalog.choices(voices)
        if !initialized, let selectedIdentifier,
           let index = choices.firstIndex(where: { $0.voice?.identifier == selectedIdentifier }) {
            page = index / 4
        }
        initialized = true
        page = min(page, pageCount - 1)
    }

    mutating func advance() { page = (page + 1) % pageCount }
}

struct InlineVoicePicker: View {
    @Environment(\.appStrings) private var strings
    @Environment(\.analyticsService) private var analytics
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    let voices: [SpeechVoice]
    let selectedVoiceIdentifier: String?
    let refreshVoices: () -> [SpeechVoice]
    let onSelect: (String?) -> Void
    let onDownloadGuide: () -> Void
    @State private var pages = InlineVoicePageState()
    @State private var refreshedVoices: [SpeechVoice]?

    private var available: [SpeechVoice] { refreshedVoices ?? voices }
    private var selectedName: String {
        available.first { $0.identifier == selectedVoiceIdentifier }?.name ?? strings.systemDefault
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text(strings.voice)
                Spacer(minLength: 8)
                Text(selectedName)
                    .foregroundStyle(DesignTokens.onSurfaceVariant)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Button(action: onDownloadGuide) {
                    Image(systemName: "plus").font(.title3.weight(.semibold))
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel(strings.systemVoiceDownloadTitle)
                .accessibilityIdentifier("listening.voice.downloadGuide")
            }
            HStack(spacing: 8) {
                ForEach(pages.visibleChoices) { choice in
                    voiceButton(choice)
                }
                ForEach(pages.visibleChoices.count..<4, id: \.self) { _ in
                    Color.clear.frame(maxWidth: .infinity).frame(height: 88).accessibilityHidden(true)
                }
                Button {
                    pages.advance()
                    AccessibilityFeedback.impact(.light)
                    AccessibilityFeedback.announce(strings.voicePage(pages.page + 1, total: pages.pageCount))
                } label: {
                    Image(systemName: "chevron.right").font(.title3.weight(.semibold))
                        .frame(width: 44, height: 88)
                }
                .disabled(pages.pageCount <= 1)
                .accessibilityLabel(strings.nextVoicePage)
                .accessibilityValue(strings.voicePage(pages.page + 1, total: pages.pageCount))
                .accessibilityIdentifier("listening.voice.nextPage")
            }
        }
        .onAppear { refreshCatalog() }
        .onChange(of: voices) { _ in pages.synchronize(voices: available, selectedIdentifier: selectedVoiceIdentifier) }
        .onChange(of: scenePhase) { phase in
            if phase == .active { refreshCatalog() }
        }
    }

    private func voiceButton(_ choice: VoiceTileChoice) -> some View {
        let selected = choice.voice?.identifier == selectedVoiceIdentifier
        let name = choice.voice?.name ?? strings.systemDefault
        let gender = choice.voice?.gender ?? .unspecified
        return Button {
            onSelect(choice.voice?.identifier)
            AccessibilityFeedback.impact(.light)
            AccessibilityFeedback.announce(strings.currentVoiceAnnouncement(name))
            if let analytics {
                analytics.recordVoice(.voiceSelected(.system), epoch: analytics.voiceOperationEpoch)
            }
        } label: {
            VStack(spacing: 8) {
                Text(String(name.prefix(1)).uppercased()).font(.title3.weight(.semibold))
                    .lineLimit(1).minimumScaleFactor(0.5)
                Image(systemName: gender == .female ? "figure.stand.dress" : gender == .male ? "figure.stand" : "waveform")
                    .font(.system(size: 24, weight: .semibold))
            }
            .frame(maxWidth: .infinity).frame(height: 88)
            .foregroundStyle(tileForeground(gender))
            .background(tileBackground(gender), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(selected ? DesignTokens.primary : .clear, lineWidth: 2))
            .overlay(alignment: .topTrailing) {
                if selected {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 14))
                        .foregroundStyle(DesignTokens.primary).padding(4)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(strings.voiceTileLabel(name, gender: gender))
        .accessibilityValue(selected ? strings.currentVoiceAnnouncement(name) : "")
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .accessibilityIdentifier("listening.voice.\(choice.id)")
    }

    private func refreshCatalog() {
        let updated = refreshVoices()
        refreshedVoices = updated
        pages.synchronize(voices: updated, selectedIdentifier: selectedVoiceIdentifier)
    }

    private func tileBackground(_ gender: SpeechVoice.Gender) -> Color {
        switch gender {
        case .female: colorScheme == .dark ? Color(red: 0.36, green: 0.19, blue: 0.27) : Color(red: 0.96, green: 0.83, blue: 0.88)
        case .male: colorScheme == .dark ? Color(red: 0.12, green: 0.26, blue: 0.37) : Color(red: 0.83, green: 0.91, blue: 0.98)
        case .unspecified: DesignTokens.surfaceElevated
        }
    }

    private func tileForeground(_ gender: SpeechVoice.Gender) -> Color {
        switch gender {
        case .female: colorScheme == .dark ? Color(red: 1, green: 0.85, blue: 0.91) : Color(red: 0.49, green: 0.13, blue: 0.27)
        case .male: colorScheme == .dark ? Color(red: 0.83, green: 0.92, blue: 1) : Color(red: 0.08, green: 0.29, blue: 0.49)
        case .unspecified: DesignTokens.onSurface
        }
    }
}

private struct VoiceChoiceButton: View {
    @Environment(\.appStrings) private var strings
    let title: String
    let selected: Bool
    var detail: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 16) {
                Text(title).foregroundStyle(DesignTokens.onSurface)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 12)
                if let detail {
                    Text(detail).font(.subheadline).foregroundStyle(DesignTokens.onSurfaceVariant)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if selected {
                    Image(systemName: "checkmark").foregroundStyle(DesignTokens.primary).accessibilityHidden(true)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([title, detail].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}
