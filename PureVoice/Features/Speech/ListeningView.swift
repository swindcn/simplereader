import SwiftUI
import UIKit
import ImageIO

private struct ListeningArtwork: Sendable {
    let image: CGImage
    let tint: Color

    nonisolated init?(url: URL) {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 720,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { return nil }
        image = thumbnail
        // Group similar colors on a small sample so printed lettering has little weight.
        let side = 24
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
                                      bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
              let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else {
            tint = .gray
            return
        }
        context.draw(thumbnail, in: CGRect(x: 0, y: 0, width: side, height: side))
        var bins = [Int: (count: Int, r: Int, g: Int, b: Int)]()
        for i in stride(from: 0, to: side * side * 4, by: 4) where pixels[i + 3] > 200 {
            let r = Int(pixels[i]), g = Int(pixels[i+1]), b = Int(pixels[i+2])
            let key = (r / 32) * 64 + (g / 32) * 8 + b / 32
            let old = bins[key] ?? (0, 0, 0, 0)
            bins[key] = (old.0 + 1, old.1 + r, old.2 + g, old.3 + b)
        }
        guard let main = bins.values.max(by: { $0.count < $1.count }) else {
            tint = .gray
            return
        }
        let scale = Double(main.count * 255)
        tint = Color(red: Double(main.r) / scale, green: Double(main.g) / scale, blue: Double(main.b) / scale)
    }
}

struct ListeningView: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.appStrings) private var strings
    @ObservedObject var viewModel: ListeningViewModel
    let onBack: () -> Void
    let onEscapeToLibrary: () -> Void
    @State private var isManagingVoices = false
    @State private var chapterNotice: TransientNotice?
    @State private var artwork: ListeningArtwork?
    @ScaledMetric(relativeTo: .body) private var previewHeight: CGFloat = 92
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
            GeometryReader { viewport in
                ScrollView {
                    listeningContent(width: viewport.size.width, height: viewport.size.height)
                        .padding(.horizontal, viewport.size.width < 340 ? 10 : 20)
                        .padding(.vertical, 16)
                        .frame(maxWidth: .infinity)
                        .background(ListeningScrollViewProbe(scroller: accessibilityScroller))
                }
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
            artwork = nil
            guard let url = viewModel.coverURL else { return }
            let loaded = await Task.detached(priority: .userInitiated) {
                ListeningArtwork(url: url)
            }.value
            if !Task.isCancelled { artwork = loaded }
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

    @ViewBuilder
    private func listeningContent(width: CGFloat, height: CGFloat) -> some View {
        let coverHeight = min(210, max(144, height * 0.235))
        if #available(iOS 16, *) {
            // Leave at least 268 points per column after margins and spacing.
            let wide = horizontalSizeClass == .regular && width >= 600 && !dynamicTypeSize.isAccessibilitySize
            let layout = wide
                ? AnyLayout(HStackLayout(alignment: .top, spacing: 24))
                : AnyLayout(VStackLayout(spacing: 16))
            layout { listeningSections(coverHeight: wide ? 240 : coverHeight) }
                .frame(maxWidth: wide ? 960 : 580)
        } else {
            VStack(spacing: 16) { listeningSections(coverHeight: coverHeight) }
                .frame(maxWidth: 580)
        }
    }

    @ViewBuilder
    private func listeningSections(coverHeight: CGFloat) -> some View {
        VStack(spacing: 16) {
            bookIdentity(height: coverHeight)
            currentSentence
        }
        .frame(maxWidth: .infinity)
        VStack(spacing: 24) {
            primaryControls
            settings
        }
        .frame(maxWidth: .infinity)
        .excludingReadingGestures()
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

    private func bookIdentity(height: CGFloat) -> some View {
        let width = height * 2 / 3
        let tint = artwork?.tint ?? .gray
        return VStack(spacing: 16) {
            cover
                .frame(width: width, height: height)
                .overlay(alignment: .leading) {
                    LinearGradient(colors: [.black.opacity(0.15), .white.opacity(0.2), .clear],
                                   startPoint: .leading, endPoint: .trailing)
                        .frame(width: width * 0.06)
                }
                .overlay(alignment: .leading) {
                    Rectangle().fill(.black.opacity(0.4)).frame(width: 1)
                        .shadow(color: .white.opacity(0.64), radius: 1, x: 1)
                        .offset(x: width * 0.06)
                }
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .background {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(tint.opacity(0.78))
                        .scaleEffect(1.15)
                        .blur(radius: 21)
                        .allowsHitTesting(false)
                }
                .shadow(color: tint.opacity(0.50), radius: 10, y: 5)
                .shadow(color: .black.opacity(0.15), radius: 3, y: 2)
                .accessibilityHidden(true)
            VStack(spacing: 4) {
                Text(viewModel.title)
                    .font(.title2.bold())
                Text(viewModel.author)
                    .font(.subheadline)
                    .foregroundStyle(DesignTokens.onSurfaceVariant)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var cover: some View {
        if let artwork {
            Image(decorative: artwork.image, scale: 1)
                .resizable()
                .scaledToFill()
        } else {
            ZStack {
                DesignTokens.surfaceElevated
                Image(systemName: "book.closed.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(DesignTokens.onSurfaceVariant)
            }
        }
    }

    private var currentSentence: some View {
        Text(ListeningViewModel.sentencePreview(viewModel.currentSentence))
            .font(.system(.body, design: .serif))
            .multilineTextAlignment(.center)
            .lineLimit(4)
            .truncationMode(.tail)
            .frame(maxWidth: .infinity)
            .frame(height: previewHeight)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(DesignTokens.surfaceElevated)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(DesignTokens.outline.opacity(0.5)))
            .shadow(color: .black.opacity(0.05), radius: 5, y: 3)
            .accessibilityIdentifier("listening.currentSentence")
            .accessibilityHidden(true)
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
                prominent: true,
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
        prominent: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: systemName)
                    .font(.system(size: prominent ? 24 : 18, weight: .semibold))
                    .frame(width: prominent ? 62 : 46, height: prominent ? 62 : 46)
                    .background {
                        if prominent {
                            Circle().fill(LinearGradient(colors: [Color(red: 0.20, green: 0.43, blue: 1),
                                                                   Color(red: 0.08, green: 0.27, blue: 0.82)],
                                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                                .shadow(color: .blue.opacity(0.25), radius: 8, y: 4)
                        } else {
                            Circle().fill(DesignTokens.primary.opacity(0.1))
                        }
                    }
                    .foregroundStyle(prominent ? Color.white : DesignTokens.primary)
                    .frame(height: 62)
                Text(label)
                    .font(.caption)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, minHeight: 66, alignment: .top)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(DesignTokens.primary)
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
