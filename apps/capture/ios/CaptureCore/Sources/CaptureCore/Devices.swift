import Foundation

/// What this installation reports about itself. Untrusted by the server.
public struct DeviceRegistration: Encodable, Equatable, Sendable {
    public struct VideoMode: Encodable, Hashable, Sendable {
        public enum Codec: String, Encodable, Sendable { case hevc, h264 }
        public let width: Int
        public let height: Int
        public let fps: Int
        public let codec: Codec

        public init(width: Int, height: Int, fps: Int, codec: Codec) {
            self.width = width
            self.height = height
            self.fps = fps
            self.codec = codec
        }
    }

    public enum Accelerator: String, Encodable, Sendable { case gpu, neuralEngine = "neural_engine" }

    public struct Capabilities: Encodable, Equatable, Sendable {
        let videoModes: [VideoMode]
        let imu: Bool
        let accelerators: [Accelerator]

        /// The contract accepts at most 100 modes of at most 240 fps.
        public init(videoModes: [VideoMode], imu: Bool, accelerators: [Accelerator]) {
            self.videoModes = Array(videoModes.filter { (1...240).contains($0.fps) }.prefix(100))
            self.imu = imu
            self.accelerators = accelerators
        }

        private enum CodingKeys: String, CodingKey { case videoModes = "video_modes", imu, accelerators }
    }

    let installID: String
    let platform = "ios"
    let model: String
    let osVersion: String
    let appVersion: String
    let capabilities: Capabilities

    public init(installID: UUID, model: String, osVersion: String, appVersion: String, capabilities: Capabilities) {
        self.installID = installID.uuidString.lowercased()
        self.model = String(model.prefix(120))
        self.osVersion = String(osVersion.prefix(40))
        self.appVersion = String(appVersion.prefix(40))
        self.capabilities = capabilities
    }

    private enum CodingKeys: String, CodingKey {
        case installID = "install_id", platform, model, osVersion = "os_version", appVersion = "app_version", capabilities
    }
}

public struct CaptureDevice: Decodable, Equatable, Identifiable, Sendable {
    public let id: String
    public let model: String
    public let lastSeenAt: Date
    public let isRevoked: Bool

    private enum CodingKeys: String, CodingKey { case id, model, lastSeenAt = "last_seen_at", revokedAt = "revoked_at" }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        // The ID becomes a path segment and a header value.
        guard UUID(uuidString: id) != nil else {
            throw DecodingError.dataCorruptedError(forKey: .id, in: values, debugDescription: "Not a UUID")
        }
        model = try values.decode(String.self, forKey: .model)
        guard let seen = UTCTimestamp.date(from: try values.decode(String.self, forKey: .lastSeenAt)) else {
            throw DecodingError.dataCorruptedError(forKey: .lastSeenAt, in: values, debugDescription: "Not a UTC timestamp")
        }
        lastSeenAt = seen
        isRevoked = try values.decodeIfPresent(String.self, forKey: .revokedAt) != nil
    }
}

extension APIClient {
    private struct DevicePage: Decodable {
        let items: [CaptureDevice]
        let nextCursor: String?
        private enum CodingKeys: String, CodingKey { case items, nextCursor = "next_cursor" }
    }

    /// Registers or refreshes this installation. Idempotent on the install ID.
    public func register(_ device: DeviceRegistration) async throws(APIError) -> CaptureDevice {
        guard let body = try? JSONEncoder().encode(device) else { throw .invalidResponse(requestID: nil) }
        let registered: CaptureDevice = try await send(APIRequest(.post, "capture/devices", body: body))
        if registered.isRevoked { throw .deviceRevoked }
        return registered
    }

    /// The user's devices that still have access.
    public func devices() async throws(APIError) -> [CaptureDevice] {
        var devices: [CaptureDevice] = []
        var cursor: String?
        repeat {
            let page: DevicePage = try await send(APIRequest(.get, "capture/devices", query: cursor.map { [URLQueryItem(name: "cursor", value: $0)] } ?? []))
            devices += page.items
            cursor = page.nextCursor == cursor ? nil : page.nextCursor
        } while cursor != nil
        return devices.filter { !$0.isRevoked }
    }

    public func revokeDevice(_ id: String) async throws(APIError) {
        try await send(APIRequest(.delete, "capture/devices/\(id)"))
    }
}
