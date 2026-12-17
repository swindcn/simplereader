import Foundation
@preconcurrency import ReadiumShared

@MainActor
final class SpeechSessionCoordinator: ObservableObject {
    @Published private(set) var viewModel: ListeningViewModel?
    @Published private(set) var currentLocator: Locator?
    @Published var isListeningPresented = false
    @Published var errorMessage: String?

    var currentBookID: UUID? { viewModel?.bookID }

    private let repository: any BookRepository
    private let preferencesStore: PreferencesStore
    private let appStateRestorer: AppStateRestorer?
    private let publicationService: PublicationService
    private let serviceFactory: @MainActor (OpenedPublication, Book) -> (any SpeechService)?
    private let audioSessionFactory: @MainActor () -> any AudioSessionActivating
    private let onProgressSaved: @MainActor () -> Void
    private let onPlaybackChange: @MainActor (Bool) -> Void
    private let onVoiceChange: @MainActor (String?) -> Void
    private let onPlaybackStateChange: @MainActor (SpeechPlaybackState) -> Void
    private let finalizations = ProgressFinalizationQueue()
    private var remoteCommands: RemoteCommandController?

    var hasPendingProgressRetry: Bool { finalizations.pendingCount > 0 }

    init(
        repository: any BookRepository,
        preferencesStore: PreferencesStore? = nil,
        appStateRestorer: AppStateRestorer? = nil,
        publicationService: PublicationService = PublicationService(),
        serviceFactory: (@MainActor (OpenedPublication) -> (any SpeechService)?)? = nil,
        audioSessionFactory: @MainActor @escaping () -> any AudioSessionActivating = { SystemAudioSessionActivator() },
        onVoiceChange: @escaping @MainActor (String?) -> Void = { _ in },
        onPlaybackStateChange: @escaping @MainActor (SpeechPlaybackState) -> Void = { _ in },
        onPlaybackChange: @escaping @MainActor (Bool) -> Void = { _ in },
        onProgressSaved: @escaping @MainActor () -> Void = {}
    ) {
        self.repository = repository
        self.preferencesStore = preferencesStore ?? PreferencesStore()
        self.appStateRestorer = appStateRestorer
        self.publicationService = publicationService
        if let serviceFactory { self.serviceFactory = { publication, _ in serviceFactory(publication) } }
        else { self.serviceFactory = { Self.makeService(publication: $0, book: $1) } }
        self.audioSessionFactory = audioSessionFactory
        self.onProgressSaved = onProgressSaved
        self.onPlaybackChange = onPlaybackChange
        self.onVoiceChange = onVoiceChange
        self.onPlaybackStateChange = onPlaybackStateChange
        finalizations.onFailure = { [weak self] in
            self?.errorMessage = "无法保存听书进度，请重试。"
        }
    }

    func begin(
        book: Book,
        publication: OpenedPublication,
        locator: Locator?,
        startsPlayback: Bool = false
    ) {
        if let viewModel, Self.shouldReuseSession(
            bookID: book.id,
            existingBookID: viewModel.bookID,
            state: viewModel.state
        ) {
            isListeningPresented = true
            if startsPlayback {
                viewModel.togglePlayback()
            }
            return
        }
        endSession()

        let service = serviceFactory(publication, book)
        guard let service else {
            errorMessage = "这本书暂不支持听书。"
            return
        }

        let viewModel = ListeningViewModel(
            book: book,
            publication: publication,
            initialLocator: locator,
            repository: repository,
            service: service,
            preferencesStore: preferencesStore,
            appStateRestorer: appStateRestorer,
            audioSession: audioSessionFactory(),
            onProgressSaved: onProgressSaved
        )
        install(viewModel)
        isListeningPresented = true
        if startsPlayback {
            viewModel.togglePlayback()
        }
    }

    func begin(book: Book, presentsListening: Bool = true, startsPlayback: Bool = false) async {
        endSession()

        do {
            let publication = try await publicationService.open(at: book.canonicalFileURL)
            guard let service = serviceFactory(publication, book) else {
                errorMessage = "这本书暂不支持听书。"
                return
            }
            let locator: Locator?
            if let position = book.position {
                locator = try await publication.locator(from: position)
            } else {
                locator = nil
            }
            let viewModel = ListeningViewModel(
                book: book,
                publication: publication,
                initialLocator: locator,
                repository: repository,
                service: service,
                preferencesStore: preferencesStore,
                appStateRestorer: appStateRestorer,
                audioSession: audioSessionFactory(),
                onProgressSaved: onProgressSaved
            )
            install(viewModel)
            isListeningPresented = presentsListening
            if startsPlayback {
                viewModel.togglePlayback()
            }
        } catch {
            errorMessage = UserFacingError.readerOpenFailure(error).message
        }
    }

    @discardableResult
    func playFromPage(book: Book, publication: OpenedPublication, locator: Locator) -> Bool {
        if let viewModel, viewModel.bookID == book.id {
            return viewModel.restartFromPage(locator)
        }
        begin(book: book, publication: publication, locator: locator, startsPlayback: true)
        isListeningPresented = false
        return viewModel?.state.isPlaybackRequested == true
    }

    func restorePausedSession(book: Book, position: ReadingPosition, presentsListening: Bool = true) async {
        endSession()

        do {
            let publication = try await publicationService.open(at: book.canonicalFileURL)
            guard let service = serviceFactory(publication, book) else {
                errorMessage = "这本书暂不支持听书。"
                return
            }
            let locator = try await publication.locator(from: position)
            let viewModel = ListeningViewModel(
                book: book,
                publication: publication,
                initialLocator: locator,
                repository: repository,
                service: service,
                preferencesStore: preferencesStore,
                appStateRestorer: appStateRestorer,
                audioSession: audioSessionFactory(),
                onProgressSaved: onProgressSaved
            )
            install(viewModel)
            viewModel.restorePaused(at: locator)
            isListeningPresented = presentsListening
        } catch {
            errorMessage = UserFacingError.readerOpenFailure(error).message
        }
    }

    private func install(_ viewModel: ListeningViewModel) {
        let remoteCommands = RemoteCommandController { [weak viewModel] command in
            guard let viewModel else { return }
            switch command {
            case .play: viewModel.resume(announces: false)
            case .pause: viewModel.pause(announces: false)
            case .toggle: viewModel.togglePlayback(announces: false)
            case .next: viewModel.nextSentence(announces: false)
            case .previous: viewModel.previousSentence(announces: false)
            }
        }
        currentLocator = viewModel.currentLocator
        viewModel.onNowPlayingChange = { [weak self, weak viewModel] in
            guard let viewModel else { return }
            self?.currentLocator = viewModel.currentLocator
            self?.onVoiceChange(viewModel.activeVoiceIdentifier)
            self?.onPlaybackStateChange(viewModel.state)
            self?.onPlaybackChange(viewModel.state.isPlaying)
            remoteCommands.update(
                state: viewModel.state,
                metadata: viewModel.nowPlayingMetadata
            )
        }
        self.remoteCommands = remoteCommands
        self.viewModel = viewModel
        onVoiceChange(viewModel.activeVoiceIdentifier)
        onPlaybackStateChange(viewModel.state)
        onPlaybackChange(viewModel.state.isPlaying)
    }

    func dismissListening(flushesProgress: Bool = true) {
        isListeningPresented = false
        if flushesProgress {
            Task { await viewModel?.flushProgress() }
        }
    }

    func presentListening() {
        guard viewModel?.isMiniPlayerVisible == true else { return }
        isListeningPresented = true
    }

    @discardableResult
    func endSession() -> Locator? {
        onPlaybackStateChange(.stopped)
        onPlaybackChange(false)
        let endingViewModel = viewModel
        let finalLocator = endingViewModel?.currentLocator ?? currentLocator
        currentLocator = finalLocator
        endingViewModel?.teardown()
        if let endingViewModel {
            finalizations.enqueue {
                await endingViewModel.flushProgress()
            }
        }
        remoteCommands?.teardown()
        remoteCommands = nil
        viewModel = nil
        isListeningPresented = false
        return finalLocator
    }

    @discardableResult
    func flushProgress() async -> Bool {
        await viewModel?.flushProgress() ?? true
    }

    nonisolated static func shouldReuseSession(
        bookID: UUID,
        existingBookID: UUID,
        state: SpeechPlaybackState
    ) -> Bool {
        guard bookID == existingBookID else { return false }
        switch state {
        case .loading, .playing, .paused:
            return true
        case .stopped, .failed:
            return false
        }
    }

    func dismissError() { errorMessage = nil }

    func retryPendingProgress() {
        errorMessage = nil
        finalizations.retryAll()
    }

    private static func makeService(publication: OpenedPublication, book: Book) -> (any SpeechService)? {
#if DEBUG
        if ProcessInfo.processInfo.environment["PUREVOICE_UI_TEST_LISTENING"] == "1" {
            return DebugSpeechService()
        }
#endif
        guard let system = ReadiumSpeechService(publication: publication) else { return nil }
        return PiperVoiceProvider.route(system: system, publication: publication, book: book)
    }
}

@MainActor
final class ProgressFinalizationQueue {
    typealias Operation = @MainActor () async -> Bool

    var onFailure: (() -> Void)?
    var pendingCount: Int { operations.count }

    private var operations: [UUID: Operation] = [:]
    private var running: Set<UUID> = []

    func enqueue(_ operation: @escaping Operation) {
        let id = UUID()
        operations[id] = operation
        run(id)
    }

    func retryAll() {
        for id in operations.keys {
            run(id)
        }
    }

    private func run(_ id: UUID) {
        guard let operation = operations[id], !running.contains(id) else { return }
        running.insert(id)
        Task {
            let succeeded = await operation()
            running.remove(id)
            if succeeded {
                operations.removeValue(forKey: id)
            } else {
                onFailure?()
            }
        }
    }
}

#if DEBUG
@MainActor
private final class DebugSpeechService: SpeechService {
    private(set) var state: SpeechPlaybackState = .stopped
    var onStateChange: ((SpeechPlaybackState) -> Void)?
    let voices = [
        SpeechVoice(identifier: "debug-female", name: "小语", language: "zh-CN", gender: .female, quality: .high),
        SpeechVoice(identifier: "debug-male", name: "小宇", language: "zh-CN", gender: .male, quality: .medium)
    ]
    var rate: Double = 1
    var selectedVoiceIdentifier: String?

    private var locator: Locator?
    private var sentenceIndex = 0

    func start(from locator: Locator?) {
        self.locator = locator ?? makeLocator(progression: 0.1)
        publishPlaying()
    }

    func pause() {
        guard let utterance = state.utterance else { return }
        publish(.paused(utterance))
    }

    func resume() { publishPlaying() }
    func stop() { publish(.stopped) }

    func previous() {
        sentenceIndex = max(sentenceIndex - 1, 0)
        locator = makeLocator(progression: Double(sentenceIndex + 1) / 10)
        publishPlaying()
    }

    func next() {
        sentenceIndex += 1
        locator = makeLocator(progression: Double(sentenceIndex + 1) / 10)
        publishPlaying()
    }

    private func publishPlaying() {
        guard let locator else { return }
        publish(.playing(.init(text: "这是第 \(sentenceIndex + 1) 句测试听书内容。", locator: locator)))
    }

    private func publish(_ state: SpeechPlaybackState) {
        self.state = state
        onStateChange?(state)
    }

    private func makeLocator(progression: Double) -> Locator {
        Locator(
            href: AnyURL(string: "EPUB/chapter-1.xhtml")!,
            mediaType: .xhtml,
            locations: .init(progression: progression, totalProgression: progression)
        )
    }
}
#endif
