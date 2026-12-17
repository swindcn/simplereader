import Foundation
import UIKit

struct CatalogTransferKey: Codable, Hashable, Sendable {
    let id: UUID
    let generation: Int64
    var description: String { "\(id.uuidString):\(generation)" }
    init(id: UUID, generation: Int64) { self.id = id; self.generation = generation }
    init?(_ description: String?) {
        guard let parts = description?.split(separator: ":"), parts.count == 2,
              let id = UUID(uuidString: String(parts[0])), let generation = Int64(parts[1]), generation >= 0 else { return nil }
        self.init(id: id, generation: generation)
    }
    var filename: String { "\(id.uuidString)-\(generation).epub" }
}

struct CatalogTransferSnapshot: Sendable {
    let taskID: Int
    let key: CatalogTransferKey?
}
enum CatalogTransferEvent: Sendable {
    case waiting(CatalogTransferKey)
    case progress(CatalogTransferKey, Int64)
    case completed(CatalogTransferKey, URL, Int)
    case failed(CatalogTransferKey, Int, Data?)
    case finished(String)
}
protocol CatalogFileDownloading: Sendable {
    func setEventHandler(_ handler: @escaping @Sendable (CatalogTransferEvent) -> Void) async
    func prepare(url: URL, key: CatalogTransferKey, resumeData: Data?) async throws -> Int
    func resume(_ id: Int) async
    func cancel(_ id: Int) async
    func snapshots() async -> [CatalogTransferSnapshot]
}

final class BackgroundCatalogDownloader: NSObject, CatalogFileDownloading, URLSessionDownloadDelegate, @unchecked Sendable {
    private let root: URL
    private let serviceRoot: URL
    private let environment: AppServiceEnvironment
    private let lock = NSLock()
    private var handler: (@Sendable (CatalogTransferEvent) -> Void)?
    private var buffered: [CatalogTransferEvent] = []
    private var session: URLSession?

    init(environment: AppServiceEnvironment, stagingRoot: URL) {
        root = stagingRoot
        serviceRoot = environment.serviceRoot
        self.environment = environment
        super.init()
    }
    private func configuredSession() -> URLSession {
        lock.lock()
        defer { lock.unlock() }
        if let session { return session }
        let configuration = URLSessionConfiguration.background(withIdentifier: Self.identifier(environment, testingNamespace: Self.testingNamespace))
        configuration.sessionSendsLaunchEvents = true
        configuration.waitsForConnectivity = true
        configuration.isDiscretionary = false
        configuration.httpMaximumConnectionsPerHost = 2
        configuration.timeoutIntervalForResource = 24 * 60 * 60
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .utility
        let created = URLSession(configuration: configuration, delegate: self, delegateQueue: queue)
        session = created
        return created
    }
    static func identifier(_ environment: AppServiceEnvironment, testingNamespace: String? = nil) -> String {
        let base = "com.simplevoice.reader.catalog-download.\(environment.rawValue)"
#if DEBUG && targetEnvironment(simulator)
        if let testingNamespace, let id = UUID(uuidString: testingNamespace) {
            return base + ".uitest." + id.uuidString.lowercased()
        }
#endif
        return base
    }
    private static var testingNamespace: String? {
#if DEBUG && targetEnvironment(simulator)
        ProcessInfo.processInfo.environment["PUREVOICE_UI_TEST_BOOKSTORE_SUITE"]
#else
        nil
#endif
    }
    func setEventHandler(_ handler: @escaping @Sendable (CatalogTransferEvent) -> Void) async {
        install(handler)
    }
    private func install(_ next: @escaping @Sendable (CatalogTransferEvent) -> Void) {
        lock.lock()
        handler = next
        let pending = buffered
        buffered.removeAll()
        // Keep buffered completion events ahead of newly delivered delegate events.
        pending.forEach(next)
        lock.unlock()
    }
    private func emit(_ event: CatalogTransferEvent) {
        lock.lock()
        if let handler { handler(event) }
        else {
            if case .progress = event { lock.unlock(); return }
            buffered.append(event)
        }
        lock.unlock()
    }
    func prepare(url: URL, key: CatalogTransferKey, resumeData: Data?) async throws -> Int {
        try CatalogDownloadAuthorization.validateURL(url, root: serviceRoot)
        let session = configuredSession()
        let task: URLSessionDownloadTask
        if let resumeData, resumeData.count <= 1_048_576 {
            task = session.downloadTask(withResumeData: resumeData)
        } else { task = session.downloadTask(with: url) }
        task.taskDescription = key.description
        return task.taskIdentifier
    }
    func resume(_ id: Int) async { await configuredSession().allTasks.first(where: { $0.taskIdentifier == id })?.resume() }
    func cancel(_ id: Int) async { await configuredSession().allTasks.first(where: { $0.taskIdentifier == id })?.cancel() }
    func snapshots() async -> [CatalogTransferSnapshot] {
        await configuredSession().allTasks.map { .init(taskID: $0.taskIdentifier, key: CatalogTransferKey($0.taskDescription)) }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard let key = CatalogTransferKey(downloadTask.taskDescription) else { return }
        emit(.progress(key, totalBytesWritten))
    }
    func urlSession(_ session: URLSession, taskIsWaitingForConnectivity task: URLSessionTask) {
        if let key = CatalogTransferKey(task.taskDescription) { emit(.waiting(key)) }
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let key = CatalogTransferKey(downloadTask.taskDescription) else { return }
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let destination = root.appendingPathComponent(key.filename)
            if FileManager.default.fileExists(atPath: destination.path) { try FileManager.default.removeItem(at: destination) }
            try FileManager.default.moveItem(at: location, to: destination)
            emit(.completed(key, destination, (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0))
        } catch { emit(.failed(key, (error as NSError).code, nil)) }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error, let key = CatalogTransferKey(task.taskDescription) else { return }
        let value = error as NSError
        let data = value.userInfo[NSURLSessionDownloadTaskResumeData] as? Data
        emit(.failed(key, value.code, data.flatMap { $0.count <= 1_048_576 ? $0 : nil }))
    }
    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        if let id = session.configuration.identifier { emit(.finished(id)) }
    }
}

@MainActor
final class CatalogDownloadAppDelegate: NSObject, UIApplicationDelegate {
    private static var completions: [String: () -> Void] = [:]
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        guard identifier.hasPrefix("com.simplevoice.reader.catalog-download.") else { completionHandler(); return }
        Self.completions[identifier] = completionHandler
    }
    static func finish(_ identifier: String) { completions.removeValue(forKey: identifier)?() }
}
