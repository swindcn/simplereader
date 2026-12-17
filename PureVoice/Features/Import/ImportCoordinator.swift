import Foundation
import UIKit

protocol ImportFileStoring: Sendable {
    func importOriginal(from sourceURL: URL, bookID: UUID) throws -> URL
    func canonicalURL(for bookID: UUID) -> URL
    func removeCanonicalFile(bookID: UUID) throws
    func removeUncommittedFiles(bookID: UUID) throws
}

extension ImportFileStoring {
    func removeUncommittedFiles(bookID: UUID) throws { try removeCanonicalFile(bookID: bookID) }
}

extension BookFileStore: ImportFileStoring {
    func removeUncommittedFiles(bookID: UUID) throws { try deleteBookFiles(bookID: bookID) }
}

actor ImportIO {
    private let fileStore: any ImportFileStoring
    private let detector: BookFormatDetector

    init(fileStore: any ImportFileStoring, detector: BookFormatDetector) {
        self.fileStore = fileStore
        self.detector = detector
    }

    func copyOriginal(from sourceURL: URL, bookID: UUID) throws -> URL {
        try fileStore.importOriginal(from: sourceURL, bookID: bookID)
    }

    func detect(at copiedFileURL: URL) throws -> BookFormat {
        try detector.detect(at: copiedFileURL)
    }

    func canonicalURL(for bookID: UUID) -> URL {
        fileStore.canonicalURL(for: bookID)
    }

    func removeCanonicalFile(bookID: UUID) throws {
        try fileStore.removeCanonicalFile(bookID: bookID)
    }

    func removeUncommittedFiles(bookID: UUID) throws {
        try fileStore.removeUncommittedFiles(bookID: bookID)
    }
}

protocol CanonicalPublicationConverting: Sendable {
    func convert(
        originalURL: URL,
        format: BookFormat,
        suggestedTitle: String,
        destinationURL: URL
    ) async throws
}

struct PublicationMetadata: Equatable, Sendable {
    let title: String
    let author: String?
    let coverURL: URL?
}

protocol PublicationOpening: Sendable {
    func openPublication(at canonicalURL: URL) async throws -> PublicationMetadata
}

@MainActor
final class ImportCoordinator: ObservableObject {
    @Published private(set) var state: ImportState = .idle
    @Published private(set) var retrySourceURL: URL?

    private let importIO: ImportIO
    private let converter: any CanonicalPublicationConverting
    private let publicationOpener: any PublicationOpening
    private let repository: any BookRepository
    private let stateObserver: @MainActor (ImportState) -> Void
    private let importRecoveryRecorder: @MainActor (Book.ID, URL?, ImportState) -> Void
    private let announce: @MainActor (String) -> Void
    private var isImporting = false
    private var catalogPreparationIDs: Set<UUID> = []

    init(
        fileStore: any ImportFileStoring,
        detector: BookFormatDetector,
        converter: any CanonicalPublicationConverting,
        publicationOpener: any PublicationOpening,
        repository: any BookRepository,
        stateObserver: @escaping @MainActor (ImportState) -> Void = { _ in },
        importRecoveryRecorder: @escaping @MainActor (Book.ID, URL?, ImportState) -> Void = { _, _, _ in },
        announce: @escaping @MainActor (String) -> Void = { message in
            UIAccessibility.post(notification: .announcement, argument: message)
        }
    ) {
        importIO = ImportIO(fileStore: fileStore, detector: detector)
        self.converter = converter
        self.publicationOpener = publicationOpener
        self.repository = repository
        self.stateObserver = stateObserver
        self.importRecoveryRecorder = importRecoveryRecorder
        self.announce = announce
    }

    func importBook(from sourceURL: URL) async throws {
        guard !isImporting else { throw ImportCoordinatorError.importInProgress }
        isImporting = true
        defer { isImporting = false }
        retrySourceURL = nil

        let bookID = UUID()
        var copiedOriginalURL: URL?
        var phase = ImportPhase.copy

        do {
            let book = try await preparePublication(from: sourceURL, bookID: bookID,
                onCopied: { copiedOriginalURL = $0 },
                onPhase: { nextPhase, state in
                    phase = nextPhase
                    transition(to: state, bookID: bookID, originalFileURL: copiedOriginalURL)
                })
            phase = .save
            try await repository.save(book)
            try Task.checkCancellation()
            transition(to: .completed(bookID), bookID: bookID, originalFileURL: copiedOriginalURL)
        } catch {
            let failure = await handleFailure(
                error,
                phase: phase,
                bookID: bookID,
                hasCopiedOriginal: copiedOriginalURL != nil
            )
            transition(to: .failed(failure), bookID: bookID, originalFileURL: copiedOriginalURL)
        }
    }

    /// Prepares files only. The catalog repository commits Book/binding/task atomically.
    func prepareCatalogBook(from sourceURL: URL, bookID: UUID) async throws -> Book {
        guard catalogPreparationIDs.insert(bookID).inserted else { throw ImportCoordinatorError.importInProgress }
        defer { catalogPreparationIDs.remove(bookID) }
        guard try await repository.book(id: bookID) == nil else { throw CatalogImportError.existingBook }
        do {
            return try await preparePublication(from: sourceURL, bookID: bookID, requiredFormat: .epub)
        } catch {
            try await importIO.removeUncommittedFiles(bookID: bookID)
            throw error
        }
    }

    func discardPreparedCatalogBook(bookID: UUID) async throws {
        guard !catalogPreparationIDs.contains(bookID) else { throw ImportCoordinatorError.importInProgress }
        guard try await repository.book(id: bookID) == nil else { return }
        try await importIO.removeUncommittedFiles(bookID: bookID)
    }

    private func preparePublication(
        from sourceURL: URL, bookID: UUID, requiredFormat: BookFormat? = nil,
        onCopied: (URL) -> Void = { _ in },
        onPhase: (ImportPhase, ImportState) -> Void = { _, _ in }
    ) async throws -> Book {
        try Task.checkCancellation()
        onPhase(.copy, .copying)
        let originalURL = try await importIO.copyOriginal(from: sourceURL, bookID: bookID)
        onCopied(originalURL)
        try Task.checkCancellation()
        onPhase(.detect, .detecting)
        let format = try await importIO.detect(at: originalURL)
        if let requiredFormat, format != requiredFormat { throw CatalogImportError.unsupportedFormat }
        try Task.checkCancellation()
        onPhase(.convert, .converting(format))
        let canonicalURL = await importIO.canonicalURL(for: bookID)
        try await converter.convert(originalURL: originalURL, format: format,
            suggestedTitle: sourceURL.deletingPathExtension().lastPathComponent, destinationURL: canonicalURL)
        try Task.checkCancellation()
        onPhase(.open, .openingPublication)
        let metadata = try await publicationOpener.openPublication(at: canonicalURL)
        try Task.checkCancellation()
        let title = metadata.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let author = metadata.author?.trimmingCharacters(in: .whitespacesAndNewlines)
        return Book(id: bookID,
            title: title.isEmpty ? sourceURL.deletingPathExtension().lastPathComponent : title,
            author: author.flatMap { $0.isEmpty ? nil : $0 } ?? "未知作者", format: format,
            originalFileURL: originalURL, canonicalFileURL: canonicalURL, coverFileURL: metadata.coverURL,
            position: nil, lastOpenedAt: nil, createdAt: Date())
    }

    func restoreInterruptedImport(bookID: Book.ID, originalFileURL: URL) {
        retrySourceURL = originalFileURL
        transition(to: .failed(.interrupted), bookID: bookID, originalFileURL: originalFileURL)
    }

    private func transition(to newState: ImportState, bookID: Book.ID? = nil, originalFileURL: URL? = nil) {
        state = newState
        switch newState {
        case .failed:
            retrySourceURL = originalFileURL
        case .completed, .idle:
            retrySourceURL = nil
        case .copying, .detecting, .converting, .openingPublication:
            break
        }
        stateObserver(newState)
        if let bookID {
            importRecoveryRecorder(bookID, originalFileURL, newState)
        }
        switch newState {
        case .completed:
            announce("导入完成")
        case let .failed(failure):
            announce(UserFacingError(importFailure: failure).accessibilityAnnouncement)
        case .idle, .copying, .detecting, .converting, .openingPublication:
            break
        }
    }

    private func handleFailure(
        _ error: Error,
        phase: ImportPhase,
        bookID: UUID,
        hasCopiedOriginal: Bool
    ) async -> ImportFailure {
        if phase == .save, let rollbackFailure = await rollbackSavedBook(bookID: bookID) {
            return .saveFailed(rollbackFailure)
        }

        if hasCopiedOriginal {
            do {
                try await importIO.removeCanonicalFile(bookID: bookID)
            } catch {
                return .cleanupFailed(
                    "清理 publication.epub 和封面失败：\((error as NSError).localizedDescription)"
                )
            }
        }
        return map(error, phase: phase)
    }

    private func rollbackSavedBook(bookID: UUID) async -> String? {
        let savedBook: Book?
        do {
            savedBook = try await repository.book(id: bookID)
        } catch {
            return "回滚失败：无法确认书籍记录状态，已保留 canonical 文件：\((error as NSError).localizedDescription)"
        }
        guard savedBook != nil else { return nil }

        do {
            try await repository.delete(id: bookID)
        } catch {
            return "回滚失败：无法删除已保存记录，已保留 canonical 文件：\((error as NSError).localizedDescription)"
        }

        do {
            guard try await repository.book(id: bookID) == nil else {
                return "回滚失败：书籍记录仍然存在，已保留 canonical 文件"
            }
        } catch {
            return "回滚失败：无法确认记录已删除，已保留 canonical 文件：\((error as NSError).localizedDescription)"
        }
        return nil
    }

    private func map(_ error: Error, phase: ImportPhase) -> ImportFailure {
        if error is CancellationError {
            return .cancelled
        }
        if let fileError = error as? BookFileError {
            switch fileError {
            case .tooLarge:
                return .tooLarge
            case .outOfSpace:
                return .outOfSpace
            case .missingExtension, .invalidExtension:
                return .copyFailed(String(describing: fileError))
            }
        }
        if case TXTConversionError.fileTooLarge = error {
            return .tooLarge
        }
        if case BookFormatDetectionError.unsupportedExtension = error {
            return .unsupported
        }
        if case BookFormatDetectionError.mobiPendingLegalApproval = error {
            return .mobiPendingLegalApproval
        }
        let message = (error as NSError).localizedDescription
        switch phase {
        case .copy:
            return .copyFailed(message)
        case .detect:
            return .detectFailed(message)
        case .convert:
            return .convertFailed(message)
        case .open:
            return .openFailed(message)
        case .save:
            return .saveFailed(message)
        }
    }
}

private enum ImportPhase: Equatable {
    case copy
    case detect
    case convert
    case open
    case save
}

enum CatalogImportError: Error { case existingBook, unsupportedFormat }
