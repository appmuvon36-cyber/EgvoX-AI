import CaptureCore
import Foundation

/// Downloads model files without keeping cookies, credentials or answers.
struct FileDownloader: FileTransport {
    private let session: URLSession

    init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        session = URLSession(configuration: configuration)
    }

    func download(_ request: URLRequest, limit: Int) async throws -> (status: Int, file: URL) {
        let (file, response) = try await session.download(for: request, delegate: Limit(bytes: limit))
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (http.statusCode, file)
    }
}

/// Stops a file that is larger than the signed manifest says, and refuses to follow a redirect to another host.
private final class Limit: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let bytes: Int64
    private var observation: NSKeyValueObservation?

    init(bytes: Int) { self.bytes = Int64(bytes) }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        let bytes = bytes
        observation = task.observe(\.countOfBytesReceived) { task, _ in
            if task.countOfBytesReceived > bytes, (task.response as? HTTPURLResponse)?.statusCode == 200 { task.cancel() }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
