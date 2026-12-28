import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import CaptureCore

private actor MemoryQueue: MetricQueue {
    private(set) var rows: [(id: Int64, metric: Metric)]
    init(count: Int) { rows = (0..<count).map { (Int64($0), Metric(.thermalState, value: 1, at: referenceDate)) } }
    func pending(limit: Int) -> [(id: Int64, metric: Metric)] { Array(rows.prefix(limit)) }
    func remove(_ ids: [Int64]) { rows.removeAll { ids.contains($0.id) } }
}

/// Request and response shapes follow packages/api-contracts/capture/openapi-c2-c5.draft.yaml.
final class EndpointTests: XCTestCase {
    private let deviceID = "0b1f0c5e-6d0f-4a53-9a43-0d2f6f3b2c11"

    private func api(_ handler: @escaping StubTransport.Handler) async throws -> (APIClient, StubTransport) {
        let transport = StubTransport(handler)
        let configuration = try testConfiguration()
        let auth = AuthClient(configuration: configuration, transport: transport, now: { referenceDate })
        let sessions = SessionManager(auth: auth, store: MemoryStore(testSession()), now: { referenceDate })
        try await sessions.restore()
        return (APIClient(configuration: configuration, sessions: sessions, transport: transport, language: { "en" }), transport)
    }

    private func device(_ id: String, revokedAt: Any = NSNull()) -> [String: Any] {
        ["id": id, "install_id": id, "platform": "ios", "model": "iPhone17,1", "os_version": "26.0", "app_version": "0.1.0",
         "integrity": ["status": "not_checked", "checked_at": NSNull()], "registered_at": "2027-01-15T08:00:00.000Z",
         "last_seen_at": "2027-01-15T08:00:00.250Z", "revoked_at": revokedAt]
    }

    private var registration: DeviceRegistration {
        DeviceRegistration(installID: UUID(uuidString: deviceID)!, model: "iPhone17,1", osVersion: "26.0", appVersion: "0.1.0",
                           capabilities: .init(videoModes: [.init(width: 1920, height: 1080, fps: 30, codec: .hevc),
                                                            .init(width: 1280, height: 720, fps: 480, codec: .h264)],
                                               imu: true, accelerators: [.gpu, .neuralEngine]))
    }

    func testRegisterMatchesContract() async throws {
        let response = device(deviceID)
        nonisolated(unsafe) let body = response
        let (api, transport) = try await api { _, _ in try json(200, body) }
        let registered = try await api.register(registration)
        XCTAssertEqual(registered.id, deviceID)
        XCTAssertEqual(registered.lastSeenAt.timeIntervalSince1970, 1_800_000_000.25, accuracy: 0.001)

        let requests = await transport.requests
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(request.url?.path, "/api/v1/capture/devices")
        XCTAssertNil(request.value(forHTTPHeaderField: "X-Egvox-Device-Id"))
        let sent = try XCTUnwrap(try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? NSDictionary)
        XCTAssertEqual(sent, [
            "install_id": deviceID, "platform": "ios", "model": "iPhone17,1", "os_version": "26.0", "app_version": "0.1.0",
            "capabilities": ["video_modes": [["width": 1920, "height": 1080, "fps": 30, "codec": "hevc"]], "imu": true,
                             "accelerators": ["gpu", "neural_engine"]],
        ] as NSDictionary)
    }

    func testRevokedRegistrationIsRefused() async throws {
        let (api, _) = try await api { _, _ in try json(409, ["error": ["code": "device_revoked", "message": "m"]]) }
        await assertThrows(APIError.deviceRevoked) { _ = try await api.register(self.registration) }
    }

    func testDeviceListFollowsCursorAndHidesRevoked() async throws {
        let other = "1b1f0c5e-6d0f-4a53-9a43-0d2f6f3b2c12"
        nonisolated(unsafe) let first: [String: Any] = ["items": [device(deviceID)], "next_cursor": "c2"]
        nonisolated(unsafe) let second: [String: Any] = ["items": [device(other, revokedAt: "2027-01-15T09:00:00.000Z")], "next_cursor": NSNull()]
        let (api, _) = try await api { request, _ in try json(200, request.url?.query == "cursor=c2" ? second : first) }
        let devices = try await api.devices()
        XCTAssertEqual(devices.map(\.id), [deviceID])
    }

    private func phone(_ values: [String: Any] = [:]) -> [String: Any] {
        ["id": "2c1f0c5e-6d0f-4a53-9a43-0d2f6f3b2c13", "platform": "android", "brand": "Brand", "name": "Phone 1 / Phone 2",
         "recommendation": "recommended", "camera_note": ["en": "Wide", "id": "Lebar"], "verification": "published_specification"].merging(values) { $1 }
    }

    /// Without the field the server has no list yet; null means that this phone is not on it.
    func testPhoneListIsOptional() async throws {
        func registered(_ entry: Any?) async throws -> CaptureDevice {
            var object = device(deviceID)
            object["phone_model"] = entry
            nonisolated(unsafe) let body = object
            return try await api { _, _ in try json(200, body) }.0.register(registration)
        }
        let without = try await registered(nil)
        XCTAssertEqual(without.listing, .unavailable)
        XCTAssertEqual(without.name, without.model)
        let unlisted = try await registered(NSNull())
        XCTAssertEqual(unlisted.listing, .notListed)
        let known = try await registered(phone(["recommendation": "known", "camera_note": NSNull(), "verification": "of_tomorrow", "name": "brand X"]))
        XCTAssertEqual(known.name, "brand X", "The brand is not repeated")
        XCTAssertEqual(known.listing.phone?.isRecommended, false)
        XCTAssertEqual(known.listing.phone?.isTested, false)
    }

    func testRecommendedPhones() async throws {
        nonisolated(unsafe) let body: [String: Any] = ["items": [phone(), phone(["platform": "ios", "verification": "team_tested"])]]
        let (api, transport) = try await api { _, _ in try json(200, body) }
        let phones = try await api.recommendedPhones(deviceID: deviceID)
        XCTAssertEqual(phones.map(\.isIPhone), [false, true])
        XCTAssertEqual(phones.map(\.isTested), [false, true])
        XCTAssertEqual(phones[0].fullName, "Brand Phone 1 / Phone 2")
        let requests = await transport.requests
        XCTAssertEqual(requests.first?.url?.path, "/api/v1/capture/phone-models")
        XCTAssertEqual(requests.first?.value(forHTTPHeaderField: "X-Egvox-Device-Id"), deviceID)
    }

    func testRevokeAcceptsEmptyResponse() async throws {
        let (api, transport) = try await api { _, _ in HTTPResult(status: 204) }
        try await api.revokeDevice(deviceID)
        let requests = await transport.requests
        XCTAssertEqual(requests.first?.httpMethod, "DELETE")
        XCTAssertEqual(requests.first?.url?.path, "/api/v1/capture/devices/\(deviceID)")
    }

    func testVerificationUsesNewestPersonalCase() async throws {
        let items = [("vendor_kyb", "approved"), ("identity_and_capability", "under_review"), ("identity_and_capability", "rejected")]
            .map { ["subject_type": "user", "case_type": $0.0, "status": $0.1] }
        let (api, _) = try await api { _, _ in try json(200, ["items": items]) }
        let status = try await api.identityVerification()
        XCTAssertEqual(status, .underReview)
        let (empty, _) = try await self.api { _, _ in try json(200, ["items": []]) }
        let none = try await empty.identityVerification()
        XCTAssertEqual(none, .notStarted)
    }

    func testTelemetryBatches() async throws {
        let (api, transport) = try await api { _, _ in HTTPResult(status: 202) }
        let queue = MemoryQueue(count: 250)
        try await TelemetryUploader(api: api, queue: queue).flush(deviceID: deviceID)
        let requests = await transport.requests
        let sizes = try requests.map { request in
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: [[String: Any]]])
            return try XCTUnwrap(body["metrics"]).count
        }
        XCTAssertEqual(sizes, [200, 50])
        XCTAssertEqual(requests.first?.value(forHTTPHeaderField: "X-Egvox-Device-Id"), deviceID)
        let left = await queue.rows.count
        XCTAssertEqual(left, 0)
        XCTAssertEqual(Metric(.thermalState, value: 1, at: referenceDate).at, "2027-01-15T08:00:00.000Z")
    }

    func testTelemetryKeepsQueueOfflineAndDropsRefusedContent() async throws {
        let (offline, _) = try await api { _, _ in throw URLError(.notConnectedToInternet) }
        let queue = MemoryQueue(count: 3)
        await assertThrows(APIError.offline) { try await TelemetryUploader(api: offline, queue: queue).flush(deviceID: self.deviceID) }
        var left = await queue.rows.count
        XCTAssertEqual(left, 3)
        let (refusing, _) = try await api { _, _ in try json(422, ["error": ["code": "VALIDATION_ERROR", "message": "m"]]) }
        try await TelemetryUploader(api: refusing, queue: queue).flush(deviceID: deviceID)
        left = await queue.rows.count
        XCTAssertEqual(left, 0)
    }
}
