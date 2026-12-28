import CaptureCore
import UIKit

/// Sends parts of a file. While the app is open they go straight from memory. In the background iOS only sends files, so one
/// decrypted part is written to a private folder, handed to iOS, and deleted when it has left (SEC-APP-5). iOS stores the
/// request until then, including the short-lived upload token, which opens this one file only.
final class ChunkSender: NSObject, ChunkTransport, @unchecked Sendable {
    private struct Job {
        let file: URL
        let progress: @Sendable (Int) -> Void
        let continuation: CheckedContinuation<HTTPResult, any Error>
    }

    static let sessionIdentifier = "ai.egvox.capture.upload"

    let time: BackgroundTime
    private let folder: URL
    private let foreground: URLSession
    private let lock = NSLock()
    private var jobs: [Int: Job] = [:]
    private var isInBackground = false
    private lazy var background: URLSession = {
        let configuration = URLSessionConfiguration.background(withIdentifier: Self.sessionIdentifier)
        configuration.sessionSendsLaunchEvents = true
        configuration.isDiscretionary = false
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.timeoutIntervalForResource = 60 * 60
        return URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }()

    init(support: URL, time: BackgroundTime) {
        self.time = time
        folder = support.appending(path: "Outgoing", directoryHint: .isDirectory)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        foreground = URLSession(configuration: configuration)
        super.init()
    }

    /// Ends what an earlier run of the app left behind. The queue then asks the storage how much has arrived.
    func reset() async {
        for task in await background.allTasks { task.cancel() }
        try? FileManager.default.removeItem(at: folder)
    }

    func setBackground(_ value: Bool) { lock.withLock { isInBackground = value } }

    func send(_ request: URLRequest, body: Data, progress: @escaping @Sendable (Int) -> Void) async throws -> HTTPResult {
        guard lock.withLock({ isInBackground }) else {
            let (_, response) = try await foreground.upload(for: request, from: body, delegate: ProgressReporter(progress))
            return try Self.result(response)
        }
        let file = try write(body)
        let task = background.uploadTask(with: request, fromFile: file)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.withLock { jobs[task.taskIdentifier] = Job(file: file, progress: progress, continuation: continuation) }
                task.resume()
                // iOS takes over and wakes the app when the part has arrived.
                Task { @MainActor in time.end() }
            }
        } onCancel: { task.cancel() }
    }

    private func write(_ body: Data) throws -> URL {
        // Readable while the phone is locked, because iOS sends it then.
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        var directory = folder
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        let file = folder.appending(path: UUID().uuidString)
        try body.write(to: file, options: .completeFileProtectionUntilFirstUserAuthentication)
        return file
    }

    private static func result(_ response: URLResponse?) throws -> HTTPResult {
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        var headers: [String: String] = [:]
        for (name, value) in http.allHeaderFields {
            if let name = name as? String, let value = value as? String { headers[name] = value }
        }
        return HTTPResult(status: http.statusCode, headers: headers)
    }
}

extension ChunkSender: URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        lock.withLock { jobs[task.taskIdentifier]?.progress }?(Int(totalBytesSent))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        guard let job = lock.withLock({ jobs.removeValue(forKey: task.taskIdentifier) }) else { return }
        try? FileManager.default.removeItem(at: job.file)
        let result = Result { () throws -> HTTPResult in
            if let error { throw error }
            return try Self.result(task.response)
        }
        Task { @MainActor in
            time.begin()
            job.continuation.resume(with: result)
        }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        Task { @MainActor in AppDelegate.finishTransferEvents() }
    }
}

/// Reports sent bytes and refuses redirects, which the storage never issues.
private final class ProgressReporter: NSObject, URLSessionTaskDelegate {
    private let progress: @Sendable (Int) -> Void

    init(_ progress: @escaping @Sendable (Int) -> Void) { self.progress = progress }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        progress(Int(totalBytesSent))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// The short time that iOS gives an app to finish its work in the background.
@MainActor
final class BackgroundTime {
    private var identifier = UIBackgroundTaskIdentifier.invalid

    nonisolated init() {}

    func begin() {
        guard identifier == .invalid, UIApplication.shared.applicationState != .active else { return }
        identifier = UIApplication.shared.beginBackgroundTask(withName: "upload") { [weak self] in
            // iOS calls this on the main thread and ends the app if the time is not returned at once.
            MainActor.assumeIsolated { self?.end() }
        }
    }

    func end() {
        guard identifier != .invalid else { return }
        UIApplication.shared.endBackgroundTask(identifier)
        identifier = .invalid
    }
}
