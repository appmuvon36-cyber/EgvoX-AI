import Foundation
import Network

/// Answers the app's HTTP calls on localhost, so UI tests exercise the real app without a fake inside it.
final class StubServer: @unchecked Sendable {
    typealias Reply = (status: Int, body: String)

    static let port: NWEndpoint.Port = 8099
    private let listener: NWListener
    private let queue = DispatchQueue(label: "stub-server")
    private var overrides: [String: Reply] = [:]
    private(set) var isOffline = false

    init() throws {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        listener = try NWListener(using: parameters, on: Self.port)
        listener.newConnectionHandler = { [weak self] connection in
            guard let self, !self.isOffline else { return connection.cancel() }
            connection.start(queue: self.queue)
            self.receive(connection, Data())
        }
        listener.start(queue: queue)
    }

    func stop() { listener.cancel() }

    /// Replaces the answer for "METHOD /path".
    func reply(_ route: String, _ status: Int, _ body: String) { queue.sync { overrides[route] = (status, body) } }

    /// Drops every connection, which the app sees as a lost network.
    func setOffline(_ offline: Bool) { queue.sync { isOffline = offline } }

    private func receive(_ connection: NWConnection, _ buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            let buffer = buffer + (data ?? Data())
            if let (route, body) = Self.request(in: buffer) {
                let reply = self.overrides[route] ?? TaskFixture.reply(route) ?? Self.standard(route, body)
                let content = Data(reply.body.utf8)
                let head = "HTTP/1.1 \(reply.status) X\r\nContent-Type: application/json\r\nContent-Length: \(content.count)\r\nConnection: close\r\n\r\n"
                connection.send(content: Data(head.utf8) + content, completion: .contentProcessed { _ in connection.cancel() })
            } else if isComplete || error != nil {
                connection.cancel()
            } else {
                self.receive(connection, buffer)
            }
        }
    }

    private static func request(in buffer: Data) -> (route: String, body: String)? {
        guard let end = buffer.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let lines = String(decoding: buffer[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let length = lines.first { $0.lowercased().hasPrefix("content-length:") }
            .flatMap { Int($0.split(separator: ":")[1].trimmingCharacters(in: .whitespaces)) } ?? 0
        let body = buffer[end.upperBound...]
        guard body.count >= length else { return nil }
        let words = lines[0].split(separator: " ")
        let path = words[1].split(separator: "?")[0]
        return ("\(words[0]) \(path)", String(decoding: body, as: UTF8.self))
    }

    static let deviceID = "0b1f0c5e-6d0f-4a53-9a43-0d2f6f3b2c11"

    static func device(_ id: String, _ model: String) -> String {
        """
        {"id":"\(id)","install_id":"\(id)","platform":"ios","model":"\(model)","os_version":"26.0","app_version":"0.1.0",
        "integrity":{"status":"not_checked","checked_at":null},"registered_at":"2026-12-01T08:00:00.000Z",
        "last_seen_at":"2026-12-02T08:00:00.000Z","revoked_at":null}
        """
    }

    static func session(factors: String = "[]") -> String {
        """
        {"access_token":"test-access","refresh_token":"test-refresh","expires_in":3600,
        "user":{"id":"user-1","email":"contributor@example.invalid","factors":\(factors)}}
        """
    }

    private static func standard(_ route: String, _ body: String) -> Reply {
        switch route {
        case "POST /auth/v1/token":
            body.contains("wrong") ? (400, #"{"error_code":"invalid_credentials"}"#) : (200, session())
        case "POST /api/v1/capture/devices":
            (200, device(deviceID, "Test phone"))
        case "GET /api/v1/capture/devices":
            (200, "{\"items\":[\(device(deviceID, "Test phone")),\(device("1b1f0c5e-6d0f-4a53-9a43-0d2f6f3b2c12", "Other phone"))],\"next_cursor\":null}")
        case "GET /api/v1/verification/status":
            (200, #"{"items":[{"subject_type":"freelancer","case_type":"identity_and_capability","status":"under_review"}]}"#)
        case "POST /api/v1/capture/telemetry": (202, "")
        default: (204, "")
        }
    }
}
