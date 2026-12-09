import SwiftUI
import UIKit

struct ListeningView: View {
    @Environment(\.appStrings) private var strings
    @ObservedObject var viewModel: ListeningViewModel
    let onBack: () -> Void
    let onEscapeToLibrary: () -> Void
    @State private var isManagingVoices = false
    @State private var chapterNotice: TransientNotice?
    @State private var coverImage: UIImage?
    @State private var accessibilityScroller = ListeningAccessibilityScroller()

    init(
        viewModel: ListeningViewModel,
        onBack: @escaping () -> Void,
        onEscapeToLibrary: @escaping () -> Void = {}
    ) {
        self.viewModel = viewModel
        self.onBack = onBack
        self.onEscapeToLibrary = onEscapeToLibrary
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(spacing: 24) {
                    bookIdentity
                    currentSentence
                    primaryControls
                        .excludingReadingGestures()
                    settings
                        .excludingReadingGestures()
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 24)
                .frame(maxWidth: 620)
                .frame(maxWidth: .infinity)
                .background(ListeningScrollViewProbe(scroller: accessibilityScroller))
            }
        }
        .background(DesignTokens.background.ignoresSafeArea())
        .readingGestures(isActive: !isManagingVoices && viewModel.errorMessage == nil,
                         action: handleReadingGesture)
        .transientNotice($chapterNotice)
        .speechRateRotor(title: strings.listeningRateRotor,
                         isActive: !isManagingVoices && viewModel.errorMessage == nil) {
            viewModel.adjustRateFromRotor(increases: $0, strings: strings)
        }
        .onAppear { viewModel.ensureStarted() }
        .task(id: viewModel.coverURL) {
            coverImage = viewModel.coverURL.flatMap { UIImage(contentsOfFile: $0.path) }
        }
        .onDisappear { Task { await viewModel.flushProgress() } }
        .sheet(isPresented: $isManagingVoices) {
            NavigationView {
                SystemVoiceDownloadGuide()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(strings.close) { isManagingVoices = false }
                        }
                    }
            }
            .navigationViewStyle(.stack)
            .appLanguage(strings.language)
        }
        .alert(strings.listeningNotice, isPresented: errorPresented) {
            Button(strings.retry) {
                viewModel.dismissError()
                viewModel.togglePlayback()
            }
            Button(strings.close, role: .cancel) { viewModel.dismissError() }
        } message: {
            Text(localizedErrorMessage)
        }
        .accessibilityAction(.magicTap) {
            AccessibilityFeedback.doubleLightPulse()
            viewModel.togglePlayback()
        }
        .accessibilityAction(.escape) {
            AccessibilityFeedback.impact(.medium)
            AccessibilityFeedback.announce(strings.savedAndReturnedToLibrary)
            onEscapeToLibrary()
        }
        .accessibilityScrollAction { edge in
            switch edge {
            case .leading:
                handleChapterNavigation(.next)
            case .trailing:
                handleChapterNavigation(.previous)
            case .top:
                accessibilityScroller.scroll(.up)
            case .bottom:
                accessibilityScroller.scroll(.down)
            }
        }
    }

    private var header: some View {
        HStack {
            Button(action: onBack) {
                Image(systemName: "chevron.backward")
                    .font(.system(size: 22, weight: .semibold))
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel(strings.backToReading)
            .accessibilityIdentifier("listening.back")
            Spacer()
            Text(strings.listen)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Color.clear.frame(width: 44, height: 44)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 12)
        .background(DesignTokens.surfaceElevated.opacity(0.94))
        .excludingReadingGestures()
    }

    private var bookIdentity: some View {
        VStack(spacing: 10) {
            cover
                .frame(width: 128, height: 176)
                .accessibilityHidden(true)
            Text(viewModel.title)
                .font(.title2.bold())
                .multilineTextAlignment(.center)
            Text(viewModel.author)
                .font(.body)
                .foregroundStyle(DesignTokens.onSurfaceVariant)
                .multilineTextAlignment(.center)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var cover: some View {
        if let image = coverImage {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .clipped()
                .cornerRadius(6)
        } else {
            ZStack {
                DesignTokens.surfaceElevated
                Image(systemName: "book.closed.fill")
                    .font(.system(size: 46))
                    .foregroundStyle(DesignTokens.onSurfaceVariant)
            }
            .cornerRadius(6)
        }
    }

    private var currentSentence: some View {
        Text(viewModel.currentSentence)
            .font(.title3)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: 88)
            .padding(16)
            .background(DesignTokens.surfaceElevated)
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(DesignTokens.outline.opacity(0.65), lineWidth: 1)
            )
            .cornerRadius(8)
            .accessibilityLabel(strings.currentSentenceAccessibility(viewModel.currentSentence))
            .accessibilityIdentifier("listening.currentSentence")
    }

    private var primaryControls: some View {
        HStack(alignment: .top, spacing: 8) {
            controlButton(
                systemName: "backward.end.fill",
                label: strings.previousChapterControl,
                identifier: "listening.previousChapter",
                action: { handleChapterNavigation(.previous) }
            )
            .disabled(!viewModel.canNavigateChapter(.previous))
            controlButton(
                systemName: viewModel.state.isPlaybackRequested ? "pause.fill" : "play.fill",
                label: viewModel.state.isPlaybackRequested ? strings.pause : strings.play,
                identifier: "listening.playPause",
                action: { viewModel.togglePlayback() }
            )
            controlButton(
                systemName: "forward.end.fill",
                label: strings.nextChapterControl,
                identifier: "listening.nextChapter",
                action: { handleChapterNavigation(.next) }
            )
            .disabled(!viewModel.canNavigateChapter(.next))
        }
        .frame(maxWidth: .infinity)
    }

    private func controlButton(
        systemName: String,
        label: String,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: systemName)
                    .font(.system(size: 28, weight: .semibold))
                    .frame(width: 52, height: 52)
                Text(label)
                    .font(.caption)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, minHeight: 86, alignment: .top)
            .contentShape(Rectangle())
        }
        .buttonStyle(.bordered)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }

    private var settings: some View {
        VStack(spacing: 20) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(strings.speechRate)
                    Spacer()
                    Text(strings.speechRateValue(viewModel.rate))
                        .foregroundStyle(DesignTokens.onSurfaceVariant)
                }
                HStack(spacing: 8) {
                    Button { adjustRate(-0.1) } label: {
                        Image(systemName: "tortoise.fill").font(.title3)
                            .frame(width: 44, height: 44)
                    }
                    .disabled(viewModel.rate <= 0.5)
                    .accessibilityLabel(strings.slowerSpeech)
                    .accessibilityIdentifier("listening.rate.decrease")
                    Slider(
                        value: Binding(
                            get: { viewModel.rate },
                            set: { viewModel.setRate($0, announces: false) }
                        ),
                        in: 0.5 ... 2,
                        step: 0.1
                    )
                    .accessibilityLabel(strings.speechRate)
                    .accessibilityValue(strings.speechRateValue(viewModel.rate))
                    .accessibilityIdentifier("listening.rate")
                    Button { adjustRate(0.1) } label: {
                        Image(systemName: "hare.fill").font(.title3)
                            .frame(width: 44, height: 44)
                    }
                    .disabled(viewModel.rate >= 2)
                    .accessibilityLabel(strings.fasterSpeech)
                    .accessibilityIdentifier("listening.rate.increase")
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 8)
                .background(DesignTokens.surfaceElevated, in: RoundedRectangle(cornerRadius: 8))
            }

            InlineVoicePicker(voices: viewModel.voices, selectedVoiceIdentifier: viewModel.selectedVoiceIdentifier,
                refreshVoices: { viewModel.refreshVoices() },
                onSelect: { viewModel.selectVoice(identifier: $0, announces: false) },
                onDownloadGuide: { isManagingVoices = true })
                .accessibilityIdentifier("listening.voice")
        }
    }

    private func adjustRate(_ delta: Double) {
        viewModel.setRate(viewModel.rate + delta, announces: false)
        AccessibilityFeedback.impact(.light)
        AccessibilityFeedback.announce(strings.speechRate + ", " + strings.speechRateValue(viewModel.rate))
    }

    private var errorPresented: Binding<Bool> {
        Binding(
            get: { viewModel.errorMessage != nil },
            set: { if !$0 { viewModel.dismissError() } }
            )
    }

    private var localizedErrorMessage: String {
        SpeechFailureNotice.localized(viewModel.errorMessage ?? strings.unknownError, language: strings.language)
    }

    private func handleChapterNavigation(_ direction: ReaderChapterDirection) {
        let outcome = viewModel.navigateChapterForAccessibility(direction)
        switch outcome {
        case let .moved(title):
            chapterNotice = nil
            AccessibilityFeedback.impact(.heavy)
            switch direction {
            case .previous:
                AccessibilityFeedback.announce(strings.previousChapterAnnouncement(title))
            case .next:
                AccessibilityFeedback.announce(strings.nextChapterAnnouncement(title))
            }
        case let .boundary(message), let .unavailable(message):
            let localized = strings.chapterNavigationNotice(message)
            chapterNotice = TransientNotice(message: localized)
            AccessibilityFeedback.notification(.warning)
            AccessibilityFeedback.announce(localized)
        }
    }

    private func handleReadingGesture(_ action: ReadingGestureAction) {
        switch action {
        case .togglePlayback:
            AccessibilityFeedback.doubleLightPulse()
            viewModel.togglePlayback()
        case .nextChapter: handleChapterNavigation(.next)
        case .previousChapter: handleChapterNavigation(.previous)
        case .returnToLibrary:
            AccessibilityFeedback.impact(.medium)
            AccessibilityFeedback.announce(strings.savedAndReturnedToLibrary)
            onEscapeToLibrary()
        }
    }
}

// Forward vertical VoiceOver commands to the native scroll view instead of
// treating them as playback commands on the containing screen.
@MainActor
final class ListeningAccessibilityScroller {
    weak var scrollView: UIScrollView?

    func scroll(_ direction: UIAccessibilityScrollDirection) {
        guard direction == .up || direction == .down else { return }
        _ = scrollView?.accessibilityScroll(direction)
    }
}

private struct ListeningScrollViewProbe: UIViewRepresentable {
    let scroller: ListeningAccessibilityScroller

    func makeUIView(context: Context) -> Probe {
        let view = Probe()
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        view.scroller = scroller
        return view
    }

    func updateUIView(_ view: Probe, context: Context) {
        view.scroller = scroller
        view.resolveScrollView()
    }

    final class Probe: UIView {
        weak var scroller: ListeningAccessibilityScroller?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            resolveScrollView()
        }

        override func didMoveToSuperview() {
            super.didMoveToSuperview()
            resolveScrollView()
        }

        func resolveScrollView() {
            var ancestor = superview
            while let view = ancestor {
                if let scrollView = view as? UIScrollView {
                    scroller?.scrollView = scrollView
                    return
                }
                ancestor = view.superview
            }
        }
    }
}
