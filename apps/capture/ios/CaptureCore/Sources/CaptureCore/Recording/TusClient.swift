import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Sends one part of a file. The app does this in memory while it is open, and through iOS's background transfers otherwise.
public protocol ChunkTransport: Sendable {
    /// `progress` reports the bytes of this part that have left the phone.
    func send(_ request: URLRequest, body: Data, progress: @escaping @Sendable (Int) -> Void) async throws -> HTTPResult
}

/// The part of TUS 1.0 that the storage needs. Only the storage of our own project is ever contacted, whatever an answer says.
struct TusClient: Sendable {
    enum Failure: Error, Equatable {
        /// The storage no longer knows this upload, or its token has ended. The file needs a new session.
        case gone
        /// The storage will never take this file.
        case refused
    }

    let project: URL
    let transport: any HTTPTransport
    let chunks: any ChunkTransport
    var overMobile = false

    /// Returns the address that takes the contents.
    func create(_ target: UploadTarget, size: Int) async throws -> URL {
        let endpoint = try trusted(target.endpoint)
        var request = request(endpoint, "POST", target)
        request.setValue(String(size), forHTTPHeaderField: "Upload-Length")
        let metadata = target.metadata.sorted { $0.key < $1.key }.map { "\($0.key) \(Data($0.value.utf8).base64EncodedString())" }
        request.setValue(metadata.joined(separator: ","), forHTTPHeaderField: "Upload-Metadata")
        let result = try await send(request)
        guard result.status == 201 else { throw Self.failure(result.status) }
        return try trusted(result.headers["location"].flatMap { URL(string: $0, relativeTo: endpoint)?.absoluteURL })
    }

    /// How much the storage has.
    func offset(_ target: UploadTarget, _ location: URL) async throws -> Int {
        let result = try await send(request(try trusted(location), "HEAD", target))
        guard result.isSuccess else { throw Self.failure(result.status) }
        return try Self.offset(of: result)
    }

    /// Sends the part that starts at `offset` and returns where the next one starts.
    func append(_ target: UploadTarget, _ location: URL, _ data: Data, at offset: Int, progress: @escaping @Sendable (Int) -> Void) async throws -> Int {
        var request = request(try trusted(location), "PATCH", target)
        request.setValue(String(offset), forHTTPHeaderField: "Upload-Offset")
        request.setValue("application/offset+octet-stream", forHTTPHeaderField: "Content-Type")
        let result: HTTPResult
        do { result = try await chunks.send(request, body: data) { progress(offset + $0) } } catch { throw Task.isCancelled ? CancellationError() : APIError.offline }
        // Another attempt got further, or not as far, as this phone thought.
        if result.status == 409 { return try await self.offset(target, location) }
        guard result.isSuccess else { throw Self.failure(result.status) }
        return try Self.offset(of: result)
    }

    private func request(_ url: URL, _ method: String, _ target: UploadTarget) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 60
        request.allowsCellularAccess = overMobile
        for (name, value) in target.headers { request.setValue(value, forHTTPHeaderField: name) }
        request.setValue("1.0.0", forHTTPHeaderField: "Tus-Resumable")
        return request
    }

    private func send(_ request: URLRequest) async throws -> HTTPResult {
        do { return try await transport.send(request) } catch { throw Task.isCancelled ? CancellationError() : APIError.offline }
    }

    private static func offset(of result: HTTPResult) throws -> Int {
        guard let offset = result.headers["upload-offset"].flatMap({ Int($0) }), offset >= 0 else { throw APIError.invalidResponse(requestID: nil) }
        return offset
    }

    private static func failure(_ status: Int) -> any Error {
        switch status {
        case 400, 401, 403, 404, 410: Failure.gone
        case 408, 423, 425, 429, 500...599: APIError.rejected(status: status, code: nil, message: nil, requestID: nil)
        default: Failure.refused
        }
    }

    /// `project.supabase.co`, or the host beside it that Supabase recommends for large files.
    private func trusted(_ url: URL?) throws -> URL {
        guard let url, let host = url.host(), let own = project.host(), url.scheme == project.scheme, url.port == project.port, url.user() == nil else {
            throw APIError.invalidResponse(requestID: nil)
        }
        let parts = own.split(separator: ".", maxSplits: 1)
        let direct = own.hasSuffix(".supabase.co") && parts.count == 2 ? "\(parts[0]).storage.\(parts[1])" : own
        guard host == own || host == direct else { throw APIError.invalidResponse(requestID: nil) }
        return url
    }
}
