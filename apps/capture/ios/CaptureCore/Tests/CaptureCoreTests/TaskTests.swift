import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(CryptoKit)
import CryptoKit
#endif
@testable import CaptureCore

actor MemoryCache: CaptureCache {
    private(set) var entries: [String: Data] = [:]
    func cached(_ key: String) -> (data: Data, savedAt: Date)? { entries[key].map { ($0, referenceDate) } }
    func cache(_ data: Data?, for key: String) { entries[key] = data }
}

enum Fixture {
    static let device = UUID(uuidString: "00000000-0000-4000-8000-000000000009")!
    static let task = UUID(uuidString: "00000000-0000-4000-8000-000000000006")!
    static let reservationID = "00000000-0000-4000-8000-000000000007"
    static let document = "00000000-0000-4000-8000-0000000000a1"
    static let prohibited = "00000000-0000-4000-8000-0000000000a2"

    static func reservation(state: String = "HELD", device: String = Fixture.device.uuidString.lowercased(),
                            expires: String = "2027-01-15T09:00:00.000Z") -> [String: Any] {
        ["id": reservationID, "task_id": task.uuidString.lowercased(), "work_order_id": "00000000-0000-4000-8000-000000000008",
         "device_id": device, "state": state, "expires_at": expires]
    }

    static func summary(reservation: Any = NSNull(), windowEnd: String = "2027-01-20T00:00:00.000Z") -> [String: Any] {
        ["id": task.uuidString.lowercased(), "title": "Fold a towel", "category": ["slug": "laundry", "label_en": "Laundry", "label_id": "Cucian"],
         "work_order_id": "00000000-0000-4000-8000-000000000008", "mounting": ["head", "belt"], "min_duration_ms": 60_000,
         "max_duration_ms": 120_000, "allowed_countries": ["ID"], "window_start": "2027-01-01T00:00:00.000Z", "window_end": windowEnd,
         "slots_remaining": 3, "reservation": reservation,
         "reward": ["price_basis": "accepted_video_hour", "currency": "IDR", "gross_minor": 25_000_000, "volume_milli": 2500, "terms_version": 1]]
    }

    static func legal(_ id: String, _ kind: String) -> [String: Any] {
        ["id": id, "kind": kind, "country_code": "ID", "locale": "en", "version": "1", "title": "Document \(kind)"]
    }

    static func detail(reservation: Any = NSNull(), reasons: [String] = [], windowEnd: String = "2027-01-20T00:00:00.000Z") -> [String: Any] {
        summary(reservation: reservation, windowEnd: windowEnd).merging([
            "purpose": ["en": "Goal", "id": "Tujuan"], "steps": [["en": "One", "id": "Satu"]],
            "required_objects": [["key": "towel", "label": ["en": "Towel", "id": "Handuk"]]], "sop": NSNull(),
            "consent": ["accepted": false, "consent_document": legal(document, "capture_consent"),
                        "prohibited_scenes_document": legal(prohibited, "capture_prohibited_scenes"), "minimum_age": NSNull()] as [String: Any],
            "audio": "off", "acceptance_criteria": [["en": "Visible", "id": "Terlihat"]], "binding_version": 1,
            "profile_version_id": "00000000-0000-4000-8000-000000000001", "ineligible_reasons": reasons,
        ]) { $1 }
    }

    static func task(_ object: [String: Any]) throws -> CaptureTask {
        try ContractCoder.decoder.decode(CaptureTask.self, from: JSONSerialization.data(withJSONObject: object))
    }

    static let capabilities = DeviceRegistration.Capabilities(videoModes: [
        .init(width: 3840, height: 2160, fps: 24, codec: .hevc), .init(width: 1920, height: 1080, fps: 60, codec: .hevc),
    ], imu: false, accelerators: [])

    /// The shared example profile, with the audio policy decided unless told otherwise.
    static func profileObject(_ change: (inout [String: Any]) -> Void = { _ in }, audio: Any? = "off") throws -> [String: Any] {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<7 { root.deleteLastPathComponent() }
        let file = try Data(contentsOf: root.appending(path: "packages/json-schemas/capture/examples/capture-profile.json"))
        var profile = try XCTUnwrap(JSONSerialization.jsonObject(with: file) as? [String: Any])
        if let audio {
            var video = try XCTUnwrap(profile["video"] as? [String: Any])
            video["audio"] = audio
            profile["video"] = video
        }
        change(&profile)
        return profile
    }

    static func canonical(_ object: Any) throws -> Data {
        try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
    }

    static func profile(_ change: (inout [String: Any]) -> Void = { _ in }, audio: Any? = "off") throws -> CaptureProfile {
        guard case .object(let document) = try CanonicalJSON.parse(canonical(profileObject(change, audio: audio))) else { throw CocoaError(.coderInvalidValue) }
        return try CaptureProfile(document)
    }
}

final class TaskTests: XCTestCase {
    private func repository(cache: MemoryCache = MemoryCache(),
                            _ handler: @escaping StubTransport.Handler) async throws -> (TaskRepository, StubTransport) {
        let transport = StubTransport(handler)
        let configuration = try testConfiguration()
        let sessions = SessionManager(auth: AuthClient(configuration: configuration, transport: transport, now: { referenceDate }),
                                      store: MemoryStore(testSession()), now: { referenceDate })
        try await sessions.restore()
        let api = CaptureAPI(api: APIClient(configuration: configuration, sessions: sessions, transport: transport, language: { "en" }),
                             deviceID: Fixture.device) {
            DeviceRegistration(installID: Fixture.device, model: "m", osVersion: "26", appVersion: "1", capabilities: Fixture.capabilities)
        }
        return (TaskRepository(api: api, deviceID: Fixture.device, cache: cache, now: { referenceDate }), transport)
    }

    private static func refusal(_ status: Int, _ code: String) throws -> HTTPResult {
        try json(status, ["error": ["code": code, "message": "m"]])
    }

    func testTaskDecodesAndSurvivesTheCache() throws {
        let task = try Fixture.task(Fixture.detail(reservation: Fixture.reservation(), reasons: ["country_not_set", "new_reason"]))
        XCTAssertEqual(task.summary.mounting, [.head, .other])
        XCTAssertEqual(task.summary.reward.basis, .acceptedVideoHour)
        XCTAssertEqual(task.ineligibleReasons, [.countryNotSet, .unknown])
        XCTAssertNil(task.consent.minimumAge)
        XCTAssertFalse(task.recordsAudio)
        let copy = try ContractCoder.decoder.decode(CaptureTask.self, from: ContractCoder.encoder.encode(task))
        XCTAssertEqual(copy, task)
    }

    func testReservationIsUsableOnlyHereAndInTime() throws {
        func usable(_ reservation: Any, windowEnd: String = "2027-01-20T00:00:00.000Z") throws -> Bool {
            try Fixture.task(Fixture.detail(reservation: reservation, windowEnd: windowEnd)).summary
                .usableReservation(on: Fixture.device, at: referenceDate) != nil
        }
        XCTAssertTrue(try usable(Fixture.reservation()))
        XCTAssertTrue(try usable(Fixture.reservation(state: "ACTIVE")))
        XCTAssertFalse(try usable(NSNull()))
        for state in ["EXPIRED", "REVOKED_BY_OPS", "SOMETHING_NEW"] { XCTAssertFalse(try usable(Fixture.reservation(state: state)), state) }
        XCTAssertFalse(try usable(Fixture.reservation(device: Fixture.document)))
        XCTAssertFalse(try usable(Fixture.reservation(expires: "2027-01-15T08:00:00.000Z")))
        XCTAssertFalse(try usable(Fixture.reservation(), windowEnd: "2027-01-15T08:00:00.000Z"))
    }

    func testAvailability() throws {
        func state(_ change: (inout [String: Any]) -> Void) throws -> TaskAvailability {
            var object = Fixture.detail()
            var consent = object["consent"] as! [String: Any]
            consent["minimum_age"] = 1
            object["consent"] = consent
            change(&object)
            return try Fixture.task(object).availability(on: Fixture.device, at: referenceDate)
        }
        XCTAssertEqual(try state { _ in }, .available(previousExpired: false))
        XCTAssertEqual(try state { $0["reservation"] = Fixture.reservation(state: "EXPIRED") }, .available(previousExpired: true))
        XCTAssertEqual(try state { $0["reservation"] = Fixture.reservation(state: "RELEASED_BY_USER") }, .available(previousExpired: false))
        XCTAssertEqual(try state { $0["reservation"] = Fixture.reservation(state: "REVOKED_BY_OPS") }, .stopped)
        XCTAssertEqual(try state { $0["slots_remaining"] = 0 }, .full)
        XCTAssertEqual(try state { $0["ineligible_reasons"] = ["anything"] }, .ineligible([.unknown]))
        XCTAssertEqual(try state { $0["window_end"] = "2027-01-15T08:00:00.000Z" }, .closed)
        XCTAssertEqual(try state { $0["window_start"] = "2027-01-16T00:00:00.000Z" }, .notOpen(from: Date(timeIntervalSince1970: 1_800_057_600)))
        XCTAssertEqual(try state { $0["consent"] = Fixture.detail()["consent"] }, .rulesMissing(onlyAge: true))
        guard case .reservedHere = try state({ $0["reservation"] = Fixture.reservation(); $0["slots_remaining"] = 0 }) else { return XCTFail() }
        guard case .reservedOnOtherPhone = try state({ $0["reservation"] = Fixture.reservation(device: Fixture.document) }) else { return XCTFail() }
    }

    func testNothingIsSavedAfterTheSessionEnded() async throws {
        let cache = MemoryCache()
        let (tasks, _) = try await repository(cache: cache) { _, _ in try json(200, Fixture.detail()) }
        await tasks.close()
        _ = try await tasks.task(Fixture.task, language: "en")
        let entries = await cache.entries
        XCTAssertTrue(entries.isEmpty)
    }

    func testListFollowsCursorAndFallsBackToTheSavedCopyOnlyOffline() async throws {
        let cache = MemoryCache()
        let (online, transport) = try await repository(cache: cache) { request, _ in
            let isSecond = request.url?.query == "cursor=c2"
            return try json(200, ["items": [Fixture.summary()], "next_cursor": isSecond ? NSNull() : "c2"] as [String: Any])
        }
        let fresh = try await online.tasks()
        XCTAssertEqual(fresh.value.count, 2)
        XCTAssertNil(fresh.savedAt)
        let requests = await transport.requests
        XCTAssertEqual(requests.first?.value(forHTTPHeaderField: "X-Egvox-Device-Id"), Fixture.device.uuidString.lowercased())

        let (offline, _) = try await repository(cache: cache) { _, _ in throw URLError(.notConnectedToInternet) }
        let saved = try await offline.tasks()
        XCTAssertEqual(saved.value, fresh.value)
        XCTAssertEqual(saved.savedAt, referenceDate)

        let (failing, _) = try await repository(cache: cache) { _, _ in HTTPResult(status: 500) }
        do {
            _ = try await failing.tasks()
            XCTFail("A server error must not be hidden by old data")
        } catch { XCTAssertNotEqual(error, .offline) }
    }

    func testRefusedTaskIsForgotten() async throws {
        let cache = MemoryCache()
        let (online, _) = try await repository(cache: cache) { _, _ in try json(200, Fixture.detail()) }
        _ = try await online.task(Fixture.task, language: "id")
        var entries = await cache.entries
        XCTAssertEqual(entries.count, 1)
        let (closed, _) = try await repository(cache: cache) { _, _ in try Self.refusal(410, "task_expired") }
        do { _ = try await closed.task(Fixture.task, language: "id"); XCTFail("Expected a refusal") } catch {
            XCTAssertEqual(error.captureRefusal, .taskExpired)
        }
        entries = await cache.entries
        XCTAssertTrue(entries.isEmpty)
    }

    func testReservationKeyIsKeptUntilTheServerAnswers() async throws {
        let (tasks, transport) = try await repository { _, index in
            switch index {
            case 0: throw URLError(.timedOut)
            case 1: HTTPResult(status: 502)
            case 2: try Self.refusal(409, "slots_exhausted")
            default: try json(201, Fixture.reservation())
            }
        }
        for _ in 0..<3 { try? await tasks.reserve(Fixture.task) }
        try await tasks.reserve(Fixture.task)
        try await tasks.reserve(Fixture.task)
        let keys = await transport.requests.map { $0.value(forHTTPHeaderField: "Idempotency-Key") }
        XCTAssertNotNil(keys[0])
        XCTAssertEqual(Set(keys[0...2]).count, 1)
        XCTAssertEqual(Set(keys).count, 3, "A refused or finished command never reuses its key")
    }

    func testUnboundDeviceRegistersOnceAndRepeatsTheCommand() async throws {
        let (tasks, transport) = try await repository { request, index in
            if request.url?.path.hasSuffix("/capture/devices") == true {
                let id = Fixture.device.uuidString.lowercased()
                return try json(200, ["id": id, "model": "m", "last_seen_at": "2027-01-15T08:00:00.000Z", "revoked_at": NSNull()] as [String: Any])
            }
            return index == 0 ? try Self.refusal(403, "HTTP_ERROR") : try json(200, Fixture.detail())
        }
        _ = try await tasks.task(Fixture.task, language: "en")
        let paths = await transport.requests.compactMap { $0.url?.lastPathComponent }
        XCTAssertEqual(paths, [Fixture.task.uuidString.lowercased(), "devices", Fixture.task.uuidString.lowercased()])
    }

    func testCaptureRefusalDoesNotRegisterAgain() async throws {
        let (tasks, transport) = try await repository { _, _ in try Self.refusal(403, "task_not_eligible") }
        do { try await tasks.reserve(Fixture.task); XCTFail("Expected a refusal") } catch { XCTAssertEqual(error.captureRefusal, .taskNotEligible) }
        let count = await transport.requests.count
        XCTAssertEqual(count, 1)
    }

    func testConsentSendsTheVersionsThatWereShown() async throws {
        let (tasks, transport) = try await repository { _, _ in try json(200, Fixture.detail(reservation: Fixture.reservation())) }
        let task = try Fixture.task(Fixture.detail())
        _ = try await tasks.consent(to: task, document: XCTUnwrap(task.consent.document), prohibitedScenes: XCTUnwrap(task.consent.prohibitedScenes))
        let requests = await transport.requests
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(requests.first?.httpBody)) as? NSDictionary)
        XCTAssertEqual(body, ["binding_version": 1, "consent_document_id": Fixture.document, "prohibited_scenes_document_id": Fixture.prohibited,
                              "minimum_age_confirmed": true] as NSDictionary)
    }

    func testLegalTextMustBeTheReferencedVersion() async throws {
        let document = try XCTUnwrap(Fixture.task(Fixture.detail()).consent.document)
        let (current, transport) = try await repository { _, _ in try json(200, ["id": Fixture.document, "body": "Text"]) }
        let text = try await current.legalText(document)
        XCTAssertEqual(text, "Text")
        let requests = await transport.requests
        XCTAssertEqual(requests.first?.url?.query, "country=ID&locale=en")
        let (newer, _) = try await repository { _, _ in try json(200, ["id": Fixture.prohibited, "body": "Other"]) }
        let other = try await newer.legalText(document)
        XCTAssertNil(other)
    }

    // MARK: Profile, compatibility and preflight

    func testProfileReadsTheSharedExample() throws {
        let profile = try Fixture.profile()
        XCTAssertEqual(profile.fps, 30)
        XCTAssertEqual(profile.codecs, [.hevc, .h264])
        XCTAssertFalse(profile.recordsAudio || profile.prompts.voiceEnabled)
        XCTAssertNil(profile.minFreeStorageBytes)
    }

    func testProfileRefusesUndecidedAudioAndUnknownFields() {
        XCTAssertThrowsError(try Fixture.profile(audio: nil), "OD-C6 is still open in the example")
        // Later rules of the optional detection open too; a misspelled field still does not.
        func detection(_ name: String, _ value: Any) -> (inout [String: Any]) -> Void {
            { $0["detection"] = ($0["detection"] as! [String: Any]).merging([name: value]) { $1 } }
        }
        XCTAssertNoThrow(try Fixture.profile(detection("max_result_gap_ms", 1500)))
        XCTAssertNoThrow(try Fixture.profile(detection("hands", NSNull())))
        XCTAssertNoThrow(try Fixture.profile(detection("hands", ["min_hands": 2])))
        XCTAssertThrowsError(try Fixture.profile(detection("hand", NSNull())))
        XCTAssertNoThrow(try Fixture.profile { $0["quality"] = NSNull() })
        XCTAssertNoThrow(try Fixture.profile { $0["quality"] = ["sample_hz": 2] })
        XCTAssertThrowsError(try Fixture.profile { $0["extra"] = 1 })
        XCTAssertThrowsError(try Fixture.profile { $0["schema_version"] = "2.0" })
        XCTAssertThrowsError(try Fixture.profile { $0["mounting"] = [String]() })
        XCTAssertThrowsError(try Fixture.profile { $0["preflight"] = ["min_battery_percent": 101] })
    }

    func testCompatibility() throws {
        XCTAssertTrue(Compatibility(profile: try Fixture.profile(), capabilities: Fixture.capabilities).passes)
        let demanding = try Fixture.profile {
            $0["sensors"] = ["imu": true]
            var video = $0["video"] as! [String: Any]
            video["min_width"] = 3840
            video["min_height"] = 2160
            $0["video"] = video
        }
        let result = Compatibility(profile: demanding, capabilities: Fixture.capabilities)
        XCTAssertEqual(result.results.map(\.item), [.camera, .frameRate, .codec, .motionSensor])
        XCTAssertEqual(result.results.map(\.passes), [true, false, false, false], "4K exists on this phone, but not at 30 fps")
    }

    func testPreflightBlocksOnlyOnPublishedLimits() throws {
        let weak = PhoneConditions(hasCameraAccess: true, hasMicrophoneAccess: false, freeStorageBytes: 10, batteryPercent: 1, thermal: .critical)
        let open = Preflight(profile: try Fixture.profile(), conditions: weak)
        XCTAssertTrue(open.canStart)
        XCTAssertEqual(open.states, [.cameraAccess: .ready, .storage: .information, .battery: .information, .temperature: .information])

        let strict = try Fixture.profile({
            $0["preflight"] = ["min_free_storage_bytes": 100, "min_battery_percent": 20, "max_thermal_state": "fair"]
        }, audio: "on")
        let blocked = Preflight(profile: strict, conditions: weak)
        XCTAssertFalse(blocked.canStart)
        XCTAssertEqual(blocked.missingStorageBytes, 90)
        XCTAssertEqual(blocked.states, [.cameraAccess: .ready, .microphoneAccess: .blocked, .storage: .blocked, .battery: .blocked, .temperature: .blocked])
        let ready = PhoneConditions(hasCameraAccess: true, hasMicrophoneAccess: true, freeStorageBytes: 100, batteryPercent: 20, thermal: .fair)
        XCTAssertTrue(Preflight(profile: strict, conditions: ready).canStart)
    }

    func testSigningKeysFile() throws {
        XCTAssertEqual(try SigningKeys.parse(Data(#"{"keys":{}}"#.utf8)), [:])
        let hex = String(repeating: "0f", count: 32)
        XCTAssertEqual(try SigningKeys.parse(Data(#"{"keys":{"cap-202701-01":"\#(hex)"}}"#.utf8)), ["cap-202701-01": Data(repeating: 15, count: 32)])
        for entry in [#""other":"\#(hex)""#, #""cap-202701-01":"0f""#] {
            XCTAssertThrowsError(try SigningKeys.parse(Data("{\"keys\":{\(entry)}}".utf8)))
        }
    }

    #if canImport(CryptoKit)
    // MARK: Signed bundle

    /// The published RFC 8032 test key. It is never pinned in the app.
    private static let signer: Curve25519.Signing.PrivateKey = {
        let hex = Array("9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60")
        return try! .init(rawRepresentation: Data(stride(from: 0, to: 64, by: 2).map { UInt8(String(hex[$0...$0 + 1]), radix: 16)! }))
    }()
    private static let verifier = SignedArtifactVerifier(trustedKeys: ["cap-000000-00": signer.publicKey.rawRepresentation])

    private static func hash(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    private static func envelope(_ object: [String: Any]) throws -> [String: String] {
        let payload = try Fixture.canonical(object)
        let type = object["artifact_type"] as! String
        let signature = try signer.signature(for: Data("egvox-capture-signature-v1\n\(type)\ncap-000000-00\n".utf8) + payload)
        return ["schema_version": "1.0", "artifact_type": type, "alg": "Ed25519", "key_id": "cap-000000-00", "payload": base64URL(payload),
                "sha256": hash(payload), "signature": base64URL(signature)]
    }

    private static func bundle(manifest change: (inout [String: Any]) -> Void = { _ in }, specification: String = "{}") throws -> [String: Any] {
        let profile = try envelope(Fixture.profileObject())
        let content = Data("{}".utf8)
        let version = "00000000-0000-4000-8000-000000000010"
        var manifest: [String: Any] = [
            "schema_version": "1.0", "artifact_type": "task_bundle_manifest", "task_id": Fixture.task.uuidString.lowercased(),
            "reservation_id": Fixture.reservationID, "work_order_id": "00000000-0000-4000-8000-000000000008", "binding_version": 1,
            "device_id": Fixture.device.uuidString.lowercased(), "issued_at": "2027-01-15T07:00:00.000Z", "expires_at": "2027-01-15T09:00:00.000Z",
            "specification": ["version_id": version, "sha256": hash(content)], "sop": NSNull(),
            "capture_profile": ["version_id": "00000000-0000-4000-8000-000000000001", "sha256": profile["sha256"]!],
            "prompt_catalog": NSNull(), "models": [Any](),
        ]
        change(&manifest)
        return ["manifest": try envelope(manifest), "capture_profile": profile, "prompt_catalog": NSNull(), "sop": NSNull(), "models": [Any](),
                "specification": ["version_id": version, "sha256": hash(content), "content": base64URL(Data(specification.utf8))]]
    }

    private func open(_ object: [String: Any], at now: Date = referenceDate) throws -> TaskBundle.Failure? {
        let response = try JSONDecoder().decode(TaskBundleResponse.self, from: JSONSerialization.data(withJSONObject: object))
        let task = try Fixture.task(Fixture.detail(reservation: Fixture.reservation()))
        do {
            _ = try TaskBundle(response, verifier: Self.verifier, task: task, reservation: XCTUnwrap(task.summary.reservation), now: now)
            return nil
        } catch { return error as? TaskBundle.Failure }
    }

    func testBundleIsAcceptedOnlyForThisReservationPhoneAndRules() throws {
        XCTAssertNil(try open(Self.bundle()))
        for key in ["task_id", "reservation_id", "device_id"] {
            XCTAssertEqual(try open(Self.bundle { $0[key] = Fixture.document }), .otherSubject, key)
        }
        XCTAssertEqual(try open(Self.bundle { $0["binding_version"] = 2 }), .otherSubject)
        XCTAssertEqual(try open(Self.bundle(), at: referenceDate.addingTimeInterval(3600)), .expired)
        XCTAssertEqual(try open(Self.bundle(specification: "[]")), .contentMismatch)
        XCTAssertEqual(try open(Self.bundle { $0["sop"] = ["version_id": Fixture.document, "sha256": "00"] }), .contentMismatch)
        XCTAssertEqual(try open(Self.bundle { $0["capture_profile"] = ["version_id": Fixture.document, "sha256": "00"] }), .contentMismatch)
        XCTAssertNil(try open(Self.bundle { $0["models"] = [["version_id": Fixture.document, "sha256": "00"]] }), "A model never stops a recording")
        XCTAssertEqual(try open(Self.bundle { $0["extra"] = 1 }), .invalidDocument)
        var tampered = try Self.bundle()
        tampered["capture_profile"] = tampered["manifest"]
        XCTAssertEqual(try open(tampered), .signature(.typeMismatch))
    }

    func testBundleNamesTheLargestVideo() throws {
        func limit(_ value: Any?) throws -> Int {
            var object = try Self.bundle()
            object["max_video_bytes"] = value
            let response = try JSONDecoder().decode(TaskBundleResponse.self, from: JSONSerialization.data(withJSONObject: object))
            let task = try Fixture.task(Fixture.detail(reservation: Fixture.reservation()))
            return try TaskBundle(response, verifier: Self.verifier, task: task, reservation: XCTUnwrap(task.summary.reservation), now: referenceDate).maxVideoBytes
        }
        XCTAssertEqual(try limit(nil), 1_900_000_000)
        XCTAssertEqual(try limit(50_000_000), 50_000_000)
        XCTAssertEqual(try limit(5_000_000_000), 1_900_000_000)
    }

    func testBundleWorksOfflineUntilItExpires() async throws {
        let cache = MemoryCache()
        let task = try Fixture.task(Fixture.detail(reservation: Fixture.reservation()))
        let (online, _) = try await repository(cache: cache) { _, _ in try json(200, Self.bundle()) }
        _ = try await online.bundle(for: task, verifier: Self.verifier)
        let (offline, _) = try await repository(cache: cache) { _, _ in throw URLError(.notConnectedToInternet) }
        _ = try await offline.bundle(for: task, verifier: Self.verifier)
        await assertThrows(TaskBundle.Failure.signature(.untrustedKey)) {
            _ = try await offline.bundle(for: task, verifier: SignedArtifactVerifier(trustedKeys: [:]))
        }
        let expired = try Fixture.task(Fixture.detail(reservation: Fixture.reservation(expires: "2027-01-15T07:59:00.000Z")))
        await assertThrows(TaskBundle.Failure.expired) { _ = try await offline.bundle(for: expired, verifier: Self.verifier) }

        let (revoked, _) = try await repository(cache: cache) { _, _ in try Self.refusal(409, "reservation_expired") }
        do { _ = try await revoked.bundle(for: task, verifier: Self.verifier); XCTFail("Expected a refusal") } catch {}
        let entries = await cache.entries
        XCTAssertTrue(entries.isEmpty, "A refused reservation leaves no instructions behind")
    }
    #endif
}
