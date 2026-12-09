import Foundation
import ImageIO
import UIKit
@preconcurrency import MediaPlayer

enum RemoteCommand: CaseIterable, Equatable, Hashable {
    case play
    case pause
    case toggle
    case next
    case previous
}

struct NowPlayingMetadata: Equatable {
    let title: String
    let author: String
    let rate: Double
    let isPlaying: Bool
    var chapterID: String? = nil
    var chapterTitle: String? = nil
    var chapterPercent: Int? = nil
    var bookID: UUID? = nil
    var coverURL: URL? = nil

    var lockScreenSubtitle: String {
        guard let chapterTitle, !chapterTitle.isEmpty else { return author }
        guard let chapterPercent, (0...100).contains(chapterPercent) else { return chapterTitle }
        return "\(chapterTitle) · \(chapterPercent)%"
    }

    func differsOnlyInProgress(from previous: Self) -> Bool {
        var comparison = self
        comparison.chapterPercent = previous.chapterPercent
        return comparison == previous
    }

    var systemFields: [String: Any] {
        [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyArtist: lockScreenSubtitle,
            MPMediaItemPropertyAlbumArtist: author,
            MPMediaItemPropertyAlbumTitle: title,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? rate : 0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: rate
        ]
    }
}

@MainActor
protocol RemoteCommandAdapting: AnyObject {
    var handler: ((RemoteCommand) -> Void)? { get set }
    func setEnabled(_ enabled: Bool, for command: RemoteCommand)
    func updateNowPlaying(_ metadata: NowPlayingMetadata?)
    func teardown()
}

@MainActor
final class RemoteCommandController {
    private let adapter: any RemoteCommandAdapting
    private let onCommand: (RemoteCommand) -> Void
    private var isTornDown = false
    private var lastCommandState: (active: Bool, requested: Bool)?
    private var lastMetadata: NowPlayingMetadata?
    private var hasUpdatedMetadata = false
    private let uptime: () -> TimeInterval
    private var lastMetadataTime: TimeInterval = -.infinity

    init(
        adapter: any RemoteCommandAdapting = MPRemoteCommandAdapter(),
        uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        onCommand: @escaping (RemoteCommand) -> Void
    ) {
        self.adapter = adapter
        self.uptime = uptime
        self.onCommand = onCommand
        adapter.handler = { [weak self] command in
            guard let self, !isTornDown else { return }
            onCommand(command)
        }
    }

    func update(state: SpeechPlaybackState, metadata: NowPlayingMetadata) {
        guard !isTornDown else { return }
        let isActive: Bool
        switch state {
        case .playing, .paused, .loading: isActive = true
        case .stopped, .failed: isActive = false
        }
        if lastCommandState?.active != isActive || lastCommandState?.requested != state.isPlaybackRequested {
            adapter.setEnabled(isActive && !state.isPlaybackRequested, for: .play)
            adapter.setEnabled(isActive && state.isPlaybackRequested, for: .pause)
            adapter.setEnabled(isActive, for: .toggle)
            adapter.setEnabled(isActive, for: .next)
            adapter.setEnabled(isActive, for: .previous)
            lastCommandState = (isActive, state.isPlaybackRequested)
        }
        let payload = isActive ? metadata : nil
        if !hasUpdatedMetadata || lastMetadata != payload {
            let now = uptime()
            if let payload, let lastMetadata, payload.differsOnlyInProgress(from: lastMetadata),
               now - lastMetadataTime < 3 { return }
            adapter.updateNowPlaying(payload)
            lastMetadata = payload
            hasUpdatedMetadata = true
            lastMetadataTime = now
        }
    }

    func teardown() {
        guard !isTornDown else { return }
        isTornDown = true
        adapter.handler = nil
        adapter.updateNowPlaying(nil)
        adapter.teardown()
    }
}

@MainActor
private final class MPRemoteCommandAdapter: RemoteCommandAdapting {
    var handler: ((RemoteCommand) -> Void)?

    private let center: MPRemoteCommandCenter
    private var targets: [(MPRemoteCommand, Any)] = []
    private var metadata: NowPlayingMetadata?
    private let artwork = NowPlayingArtworkCache()
    private var artworkImage: UIImage?
    private var mediaArtwork: MPMediaItemArtwork?

    init(center: MPRemoteCommandCenter = .shared()) {
        self.center = center
        install(center.playCommand, command: .play)
        install(center.pauseCommand, command: .pause)
        install(center.togglePlayPauseCommand, command: .toggle)
        install(center.nextTrackCommand, command: .next)
        install(center.previousTrackCommand, command: .previous)
    }

    func setEnabled(_ enabled: Bool, for command: RemoteCommand) {
        mpCommand(for: command).isEnabled = enabled
    }

    func updateNowPlaying(_ metadata: NowPlayingMetadata?) {
        self.metadata = metadata
        artwork.update(metadata) { [weak self] in self?.publishMetadata() }
        publishMetadata()
    }

    private func publishMetadata() {
        guard let metadata else {
            artworkImage = nil
            mediaArtwork = nil
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info = metadata.systemFields
        if let image = artwork.image {
            if artworkImage !== image {
                artworkImage = image
                mediaArtwork = NowPlayingArtworkProvider.artwork(for: image)
            }
            info[MPMediaItemPropertyArtwork] = mediaArtwork
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    func teardown() {
        artwork.update(nil) {}
        for (command, target) in targets { command.removeTarget(target) }
        targets.removeAll()
        handler = nil
    }

    private func install(_ command: MPRemoteCommand, command mappedCommand: RemoteCommand) {
        let target = command.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.handler?(mappedCommand) }
            return .success
        }
        targets.append((command, target))
    }

    private func mpCommand(for command: RemoteCommand) -> MPRemoteCommand {
        switch command {
        case .play: center.playCommand
        case .pause: center.pauseCommand
        case .toggle: center.togglePlayPauseCommand
        case .next: center.nextTrackCommand
        case .previous: center.previousTrackCommand
        }
    }
}

enum NowPlayingArtworkProvider {
    // MediaPlayer requests images on its access queue, not necessarily MainActor.
    private final class ImmutableImage: @unchecked Sendable {
        let image: UIImage
        init(_ image: UIImage) { self.image = image }
    }

    nonisolated static func imageRequestHandler(for image: UIImage) -> @Sendable (CGSize) -> UIImage {
        let snapshot = ImmutableImage(image)
        return { _ in snapshot.image }
    }

    @MainActor
    static func artwork(for image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size, requestHandler: imageRequestHandler(for: image))
    }
}

@MainActor
final class NowPlayingArtworkCache {
    struct Key: Equatable {
        let bookID: UUID?
        let title: String
        let url: URL?
    }
    private(set) var image: UIImage?
    private var key: Key?
    private var task: Task<Void, Never>?
    private let load: (URL) async -> UIImage?

    init(load: @escaping (URL) async -> UIImage? = { await thumbnail(at: $0) }) {
        self.load = load
    }

    func update(_ metadata: NowPlayingMetadata?, onChange: @escaping () -> Void) {
        let next = metadata.map { Key(bookID: $0.bookID, title: $0.title, url: $0.coverURL) }
        guard next != key else { return }
        task?.cancel()
        task = nil
        key = next
        image = nil
        guard let next else { return }
        image = Self.placeholder(title: next.title)
        guard let url = next.url, url.isFileURL else { return }
        task = Task { [weak self, load] in
            let decoded = await load(url)
            guard !Task.isCancelled, let self, self.key == next else { return }
            if let decoded { self.image = decoded; onChange() }
            self.task = nil
        }
    }

    static func thumbnail(at url: URL) async -> UIImage? {
        guard url.isFileURL else { return nil }
        let decoding = Task.detached(priority: .utility) { () -> CGImage? in
            guard !Task.isCancelled,
                  let source = CGImageSourceCreateWithURL(url as CFURL,
                      [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
            return CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 512,
                kCGImageSourceShouldCacheImmediately: true
            ] as CFDictionary)
        }
        let decoded = await withTaskCancellationHandler { await decoding.value }
            onCancel: { decoding.cancel() }
        guard !Task.isCancelled, let decoded else { return nil }
        return UIImage(cgImage: decoded)
    }

    static func placeholder(title: String) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let bounds = CGRect(x: 0, y: 0, width: 512, height: 512)
        return UIGraphicsImageRenderer(size: bounds.size, format: format).image { context in
            UIColor(red: 0.13, green: 0.30, blue: 0.28, alpha: 1).setFill()
            context.fill(bounds)
            let text = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1)).uppercased()
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 220, weight: .semibold), .foregroundColor: UIColor.white
            ]
            let size = (text as NSString).size(withAttributes: attributes)
            (text as NSString).draw(at: CGPoint(x: (512 - size.width) / 2, y: (512 - size.height) / 2),
                                    withAttributes: attributes)
        }
    }
}
