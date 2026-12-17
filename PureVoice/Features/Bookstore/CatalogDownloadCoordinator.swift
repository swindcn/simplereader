import Foundation

@MainActor
final class CatalogDownloadCoordinator: ObservableObject {
    @Published private(set) var records: [CatalogDownloadRecord] = []
    @Published private(set) var error: CatalogServiceError?
    private let environment: AppServiceEnvironment
    private let repository: any CatalogRepository
    private let downloader: any CatalogFileDownloading
    private let authorizer: any CatalogDownloadAuthorizing
    private let importer: CatalogImportCoordinator
    private let stagingRoot: URL
    private var activeIDs: Set<UUID> = []
    private var isPumping = false
    private var restored = false
    private var lastProgress: [UUID: Date] = [:]
    private var importTail: Task<Void, Never>?
    private var eventTask: Task<Void, Never>?
    private var importingKeys: Set<CatalogTransferKey> = []
    private var refreshedTransfers: Set<UUID> = []
    private var completionTask: Task<Void, Never>?
    private var completionRetryRequested = false
    private let now: () -> Date
    var onLibraryChanged: () -> Void = {}
    var onPhaseChanged: (CatalogDownloadRecord) -> Void = { _ in }

    init(environment: AppServiceEnvironment, repository: any CatalogRepository,
         downloader: any CatalogFileDownloading, authorizer: any CatalogDownloadAuthorizing,
         importer: CatalogImportCoordinator, stagingRoot: URL, now: @escaping () -> Date = Date.init) {
        self.environment = environment; self.repository = repository
        self.downloader = downloader; self.authorizer = authorizer
        self.importer = importer; self.stagingRoot = stagingRoot
        self.now = now
    }
    deinit { eventTask?.cancel(); completionTask?.cancel() }

    func restore() async {
        guard !restored else { return }
        restored = true
        do {
            records = try await repository.allTasks(environment: environment.rawValue)
            let snapshots = await downloader.snapshots()
            for snapshot in snapshots {
                if let key = snapshot.key,
                   var record = records.first(where: { $0.id == key.id && $0.generation == key.generation }),
                   [.queued, .downloading, .waitingForNetwork].contains(record.phase) {
                    record.phase = .downloading; record.backgroundTaskID = snapshot.taskID
                    if try await save(record) { activeIDs.insert(record.id); await downloader.resume(snapshot.taskID) }
                } else { await downloader.cancel(snapshot.taskID) }
            }
            for var record in records where ![.ready, .cancelled, .failed].contains(record.phase) && !activeIDs.contains(record.id) {
                let key = CatalogTransferKey(id: record.id, generation: record.generation)
                let file = stagingRoot.appendingPathComponent(key.filename)
                if FileManager.default.fileExists(atPath: file.path) {
                    await receive(.completed(key, file, 200))
                } else {
                    record.phase = record.bookSnapshot == nil ? .interrupted : .queued
                    record.backgroundTaskID = nil
                    record.stagingRelativePath = nil
                    if record.resumeData == nil { record.receivedBytes = 0 }
                    _ = try await save(record)
                }
            }
            removeOrphanStagingFiles()
            let stream = AsyncStream<CatalogTransferEvent> { continuation in
                Task { await downloader.setEventHandler { continuation.yield($0) } }
            }
            eventTask = Task { [weak self] in
                for await event in stream {
                    guard !Task.isCancelled, let self else { return }
                    await self.receive(event)
                }
            }
            await pump()
            retryCompletionReceipts()
        } catch { self.error = .unavailable; restored = false }
    }

    func add(_ book: CatalogBook) async throws {
        var input = CatalogDownloadRecord(environment: environment.rawValue, catalogBookID: book.id,
            editionVersion: book.editionVersion, expectedBytes: book.assets.epub.bytes, expectedSHA256: book.assets.epub.sha256)
        input.bookSnapshot = book
        var record = try await repository.enqueue(input)
        refreshedTransfers.remove(record.id)
        if record.bookSnapshot == nil, record.phase != .ready {
            record.bookSnapshot = book
            _ = try await repository.transition(record, expectedGeneration: record.generation)
        }
        await reload()
        await pump()
    }
    func cancel(_ record: CatalogDownloadRecord) async {
        do {
            guard let cancelled = try await repository.cancel(environment: environment.rawValue, catalogBookID: record.catalogBookID) else { return }
            activeIDs.remove(record.id)
            if let id = record.backgroundTaskID { await downloader.cancel(id) }
            let file = stagingRoot.appendingPathComponent(CatalogTransferKey(id: record.id, generation: record.generation).filename)
            try? FileManager.default.removeItem(at: file)
            if let id = cancelled.serverReservationID.flatMap(UUID.init(uuidString:)) {
                try? await authorizer.finish(id, cancelled: true)
            }
            await reload(); await pump()
        } catch { self.error = .unavailable }
    }
    func dismissError() { error = nil }

    func retryCompletionReceipts() {
        completionRetryRequested = true
        guard completionTask == nil else { return }
        completionTask = Task { [weak self] in
            guard let self else { return }
            var budget = 16
            var attempted = Set<UUID>()
            repeat {
                self.completionRetryRequested = false
                do {
                    let pending = try await self.repository.pendingCompletionReceipts(
                        environment: self.environment.rawValue, dueBefore: self.now(), limit: 16)
                    for receipt in pending where !attempted.contains(receipt.reservationID) && budget > 0 {
                        guard !Task.isCancelled else { break }
                        attempted.insert(receipt.reservationID)
                        budget -= 1
                        if receipt.expired(at: self.now()) {
                            try await self.repository.removeCompletionReceipt(receipt)
                            continue
                        }
                        do {
                            try await self.authorizer.finish(receipt.reservationID, cancelled: false)
                            try await self.repository.removeCompletionReceipt(receipt)
                        } catch CatalogServiceError.reservationNotFound {
                            try await self.repository.removeCompletionReceipt(receipt)
                        } catch CatalogServiceError.reservationInactive {
                            try await self.repository.removeCompletionReceipt(receipt)
                        } catch is CancellationError {
                            break
                        } catch {
                            try await self.repository.postponeCompletionReceipt(receipt, now: self.now())
                        }
                    }
                } catch {
                    // Receipt persistence failures leave the outbox intact for the next
                    // launch/foreground trigger; the already committed book stays readable.
                }
            } while self.completionRetryRequested && budget > 0 && !Task.isCancelled
            self.completionTask = nil
        }
    }

    func flushCompletionReceipts() async {
        retryCompletionReceipts()
        await completionTask?.value
    }
    func retry(_ record: CatalogDownloadRecord) async {
        guard let book = record.bookSnapshot else { error = .unavailable; return }
        do { try await add(book) } catch { self.error = .unavailable }
    }
    private func reload() async {
        do {
            let old = Dictionary(uniqueKeysWithValues: records.map { ($0.id, $0.phase) })
            records = try await repository.allTasks(environment: environment.rawValue)
            for record in records where old[record.id] != record.phase { onPhaseChanged(record) }
            onLibraryChanged()
        }
        catch { self.error = .unavailable }
    }
    @discardableResult
    private func save(_ record: CatalogDownloadRecord) async throws -> Bool {
        let saved = try await repository.transition(record, expectedGeneration: record.generation)
        if saved {
            if let index = records.firstIndex(where: { $0.id == record.id }) {
                let phaseChanged = records[index].phase != record.phase
                records[index] = record
                if phaseChanged { onPhaseChanged(record); onLibraryChanged() }
            }
        }
        return saved
    }
    private func pump() async {
        guard !isPumping else { return }
        isPumping = true
        defer { isPumping = false }
        while let next = CatalogDownloadScheduling.next(records, activeIDs: activeIDs).first {
            activeIDs.insert(next.id)
            var record = next
            do {
                guard let book = record.bookSnapshot else { throw CatalogServiceError.unavailable }
                try FileManager.default.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
                let capacity = try stagingRoot.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
                    .volumeAvailableCapacityForImportantUsage
                if let capacity, capacity < record.expectedBytes * 3 + 20 * 1_024 * 1_024 {
                    throw CocoaError(.fileWriteOutOfSpace)
                }
                let authorization = try await authorizer.authorize(book)
                try Task.checkCancellation()
                record.serverReservationID = authorization.reservationID.uuidString
                let key = CatalogTransferKey(id: record.id, generation: record.generation)
                let id = try await downloader.prepare(url: authorization.download.url, key: key, resumeData: record.resumeData)
                record.phase = .downloading; record.backgroundTaskID = id
                record.failureCode = nil
                if try await save(record) { await downloader.resume(id) }
                else { activeIDs.remove(record.id); await downloader.cancel(id) }
            } catch {
                activeIDs.remove(record.id)
                record.phase = .failed; record.failureCode = error is CatalogServiceError ? "authorization" : "network"
                _ = try? await save(record)
                self.error = (error as? CatalogServiceError) ?? .unavailable
            }
        }
    }
    func receive(_ event: CatalogTransferEvent) async {
        if case .finished(let identifier) = event {
            await importTail?.value
            CatalogDownloadAppDelegate.finish(identifier)
            return
        }
        let key: CatalogTransferKey
        switch event {
        case .waiting(let value), .progress(let value, _), .completed(let value, _, _), .failed(let value, _, _): key = value
        case .finished: return
        }
        guard var record = records.first(where: { $0.id == key.id && $0.generation == key.generation }),
              ![.cancelled, .ready, .failed].contains(record.phase) else {
            if case .completed(_, let file, _) = event { removeStaging(file) }
            return
        }
        switch event {
        case .waiting:
            guard record.phase == .downloading else { return }
            record.phase = .waitingForNetwork
            _ = try? await save(record)
        case .progress(_, let bytes):
            guard [.downloading, .waitingForNetwork].contains(record.phase) else { return }
            let wasWaiting = record.phase == .waitingForNetwork
            guard wasWaiting || Date().timeIntervalSince(lastProgress[record.id] ?? .distantPast) >= 0.5 else { return }
            record.phase = .downloading
            lastProgress[record.id] = Date()
            record.receivedBytes = min(max(bytes, 0), record.expectedBytes)
            _ = try? await save(record)
        case .failed(_, let code, let resumeData):
            guard [.downloading, .waitingForNetwork, .queued].contains(record.phase) else { return }
            activeIDs.remove(record.id)
            let hadResumeData = record.resumeData != nil
            record.phase = .interrupted; record.backgroundTaskID = nil
            record.resumeData = resumeData; record.failureCode = String(code)
            let retry = hadResumeData && refreshedTransfers.insert(record.id).inserted
            if retry { record.resumeData = nil; record.receivedBytes = 0 }
            _ = try? await save(record)
            if retry { await requeue(record) }
            await pump()
        case .completed(_, let file, let status):
            guard !importingKeys.contains(key), file.deletingLastPathComponent().standardizedFileURL == stagingRoot.standardizedFileURL else { return }
            activeIDs.remove(record.id)
            guard status == 200 || status == 206 else {
                removeStaging(file)
                record.phase = .interrupted; record.backgroundTaskID = nil; record.resumeData = nil
                record.failureCode = "http_\(status)"
                let retry = [401, 403].contains(status) && refreshedTransfers.insert(record.id).inserted
                if retry { record.receivedBytes = 0 }
                _ = try? await save(record)
                if retry { await requeue(record) }
                await pump(); return
            }
            record.phase = .verifying; record.backgroundTaskID = nil; record.resumeData = nil
            record.stagingRelativePath = file.lastPathComponent
            guard (try? await save(record)) == true else { removeStaging(file); return }
            importingKeys.insert(key)
            let previous = importTail
            importTail = Task { [weak self] in
                await previous?.value
                guard let self else { return }
                do {
                    if try await self.importer.importDownloadedFile(file, record: record) {
                        self.retryCompletionReceipts()
                    }
                } catch { self.error = .unavailable }
                self.removeStaging(file)
                self.importingKeys.remove(key)
                await self.reload()
            }
            await pump()
        case .finished: break
        }
    }
    private func removeStaging(_ url: URL) {
        guard url.deletingLastPathComponent().standardizedFileURL == stagingRoot.standardizedFileURL else { return }
        try? FileManager.default.removeItem(at: url)
    }
    private func removeOrphanStagingFiles() {
        let retained = Set(records.filter { ![.ready, .cancelled, .failed].contains($0.phase) }
            .map { CatalogTransferKey(id: $0.id, generation: $0.generation).filename })
        guard let files = try? FileManager.default.contentsOfDirectory(at: stagingRoot, includingPropertiesForKeys: nil) else { return }
        for file in files where file.pathExtension == "epub" {
            let stem = file.deletingPathExtension().lastPathComponent
            guard let split = stem.lastIndex(of: "-"),
                  let key = CatalogTransferKey(String(stem[..<split]) + ":" + String(stem[stem.index(after: split)...])),
                  file.lastPathComponent == key.filename, !retained.contains(key.filename) else { continue }
            removeStaging(file)
        }
    }
    private func requeue(_ record: CatalogDownloadRecord) async {
        // Compare-and-swap prevents a concurrent user cancellation from being revived.
        guard (try? await repository.restartInterrupted(record)) == true else { return }
        await reload()
    }
}
