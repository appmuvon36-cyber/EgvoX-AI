import Foundation

/// One device metric. The contract allows a closed list of names and integers only: no text, identity or location.
public struct Metric: Codable, Equatable, Sendable {
    public enum Name: String, Codable, Sendable {
        case cameraStart = "camera_start_ms"
        case framesDropped = "frames_dropped"
        case inferenceLatency = "inference_latency_ms"
        case uploadRecoveries = "upload_recovery_count"
        case thermalState = "thermal_state_level"
    }

    let name: Name
    let value: Int
    let at: String

    public init(_ name: Name, value: Int, at date: Date) {
        self.name = name
        self.value = max(0, value)
        at = UTCTimestamp.string(from: date)
    }
}

/// Durable queue of unsent metrics. The app implements this with its encrypted local database.
public protocol MetricQueue: Sendable {
    func pending(limit: Int) async throws -> [(id: Int64, metric: Metric)]
    func remove(_ ids: [Int64]) async throws
}

public struct TelemetryUploader: Sendable {
    static let batchSize = 200
    private struct Batch: Encodable { let metrics: [Metric] }

    private let api: APIClient
    private let queue: any MetricQueue

    public init(api: APIClient, queue: any MetricQueue) {
        self.api = api
        self.queue = queue
    }

    /// Sends everything queued. Metrics stay queued on a transient failure and are dropped when the server refuses their
    /// content, so one bad batch cannot block the queue.
    public func flush(deviceID: String) async throws {
        while true {
            let batch = try await queue.pending(limit: Self.batchSize)
            if batch.isEmpty { return }
            let body = try JSONEncoder().encode(Batch(metrics: batch.map(\.metric)))
            do {
                try await api.send(APIRequest(.post, "capture/telemetry", body: body, deviceID: deviceID))
            } catch {
                guard case .rejected(let status, _, _, _, _) = error, status == 413 || status == 422 else { throw error }
            }
            try await queue.remove(batch.map(\.id))
        }
    }
}
