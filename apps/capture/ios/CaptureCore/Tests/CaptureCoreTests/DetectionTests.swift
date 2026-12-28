import Foundation
import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import CaptureCore

/// Thresholds here are synthetic and no recommendation (OD-C1). The vectors are shared with the Android app.
final class DetectionTests: XCTestCase {
    static func vectors(_ name: String) throws -> [String: Any] {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<7 { root.deleteLastPathComponent() }
        let data = try Data(contentsOf: root.appending(path: "packages/json-schemas/capture/test-vectors/\(name).json"))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func thresholds(_ value: Any?) throws -> CoverageThresholds {
        let values = try XCTUnwrap(value as? [String: Any])
        return CoverageThresholds(graceMS: values["grace_ms"] as! Int, missingMS: values["missing_threshold_ms"] as! Int, recoveryMS: values["recovery_ms"] as! Int)
    }

    /// As text, because numbers from JSON are not equal to an Int on every platform.
    private func text(_ value: Any?) -> [String: String]? { (value as? [String: Any])?.mapValues { "\($0)" } }

    private func describe(_ event: Coverage.Event?, of kind: String) -> [String: String]? {
        switch event {
        case .missing(let seenBefore): ["type": "\(kind)_missing", "cause": seenBefore ? "lost" : "never_seen"]
        case .recovered(let missing): ["type": "\(kind)_recovered", "missing_ms": "\(missing)"]
        case nil: nil
        }
    }

    // MARK: Coverage

    func testObjectCoverageVectors() throws {
        for vector in try XCTUnwrap(Self.vectors("object-coverage")["vectors"] as? [[String: Any]]) {
            let name = vector["name"] as! String
            let limits = try thresholds(vector["thresholds"]), gap = (vector["thresholds"] as! [String: Any])["max_result_gap_ms"] as! Int
            var coverage = Coverage(limits, maxGapMS: gap, startMS: 0)
            for step in vector["steps"] as! [[String: Any]] {
                let time = step["at_ms"] as! Int
                var event: Coverage.Event?
                switch step["input"] as! String {
                case "segment_started": coverage = Coverage(limits, maxGapMS: gap, startMS: time)
                case "unavailable": coverage.unavailable()
                case let input: event = coverage.result(input == "detected", at: time)
                }
                XCTAssertEqual(coverage.state.rawValue, step["state"] as? String, "\(name) at \(time)")
                XCTAssertEqual(coverage.isSearching, step["searching"] as? Bool, "\(name) at \(time)")
                XCTAssertEqual(describe(event, of: "object"), text(step["event"]), "\(name) at \(time)")
            }
        }
    }

    func testHandCoverageVectors() throws {
        let file = try Self.vectors("hand-coverage")
        let values = try XCTUnwrap(file["hands"] as? [String: Any]), gap = file["max_result_gap_ms"] as! Int
        let rules = HandRules(minHands: values["min_hands"] as! Int, minConfidencePermille: values["min_confidence_permille"] as! Int,
                              edgeMarginPermille: values["edge_margin_permille"] as! Int, nearEdgeMarginPermille: values["near_edge_margin_permille"] as! Int,
                              visible: try thresholds(values["visible"]), framed: try thresholds(values["framed"]))
        for vector in file["vectors"] as! [[String: Any]] {
            let name = vector["name"] as! String
            var coverage = HandCoverage(rules, maxGapMS: gap, startMS: 0)
            for step in vector["steps"] as! [[String: Any]] {
                let time = step["at_ms"] as! Int
                var events: [[String: String]] = []
                switch step["input"] as! String {
                case "segment_started": coverage = HandCoverage(rules, maxGapMS: gap, startMS: time)
                case "unavailable": coverage.unavailable()
                default:
                    let hands = (step["hands"] as! [[String: Any]]).map { hand in
                        let box = (hand["box_permille"] as! [Int]).map { Double($0) / 1000 }
                        return DetectedHand(score: Double(hand["confidence_permille"] as! Int) / 1000,
                                            box: DetectionBox(left: box[0], top: box[1], right: box[2], bottom: box[3]))
                    }
                    events = coverage.result(hands, at: time).map { requirement, event in
                        describe(event, of: "hands")!.merging(["requirement": requirement.rawValue]) { $1 }
                    }
                }
                XCTAssertEqual(coverage.visible.rawValue, step["visible"] as? String, "\(name) at \(time)")
                XCTAssertEqual(coverage.framed.rawValue, step["framed"] as? String, "\(name) at \(time)")
                XCTAssertEqual(coverage.trigger?.rawValue, step["trigger"] as? String, "\(name) at \(time)")
                XCTAssertEqual(coverage.isNearEdge, step["near_edge"] as? Bool, "\(name) at \(time)")
                XCTAssertEqual(events, (step["events"] as! [Any]).map { text($0)! }, "\(name) at \(time)")
            }
        }
    }

    // MARK: Bundle

    private static func bundle() throws -> ModelBundle {
        let envelope = try XCTUnwrap(vectors("model-bundle")["envelope"] as? [String: String])
        let payload = try XCTUnwrap(Data(base64URL: envelope["payload"]!))
        guard case .object(let document) = try CanonicalJSON.parse(payload) else { throw CocoaError(.coderInvalidValue) }
        return try ModelBundle(document)
    }

    func testUsableModelVectors() throws {
        let bundle = try Self.bundle()
        for vector in try XCTUnwrap(Self.vectors("model-bundle")["usable_models"] as? [[String: Any]]) {
            let device = vector["device"] as! [String: Any]
            let phone = ModelDevice(platform: try XCTUnwrap(.init(rawValue: device["platform"] as! String)), os: device["os"] as! Int,
                                    runtimes: device["runtimes"] as! [String: String], decoders: Set(device["decoders"] as! [String]),
                                    accelerators: Set((device["accelerators"] as! [String]).map { Accelerator(rawValue: $0)! }))
            let usable = bundle.usable(.objects, on: phone, revoked: Set((vector["revoked"] as! [String]).map { UUID(uuidString: $0)! }))
            let expected = vector["expect"] as? [String: String]
            XCTAssertEqual(usable?.model.versionID, expected.map { UUID(uuidString: $0["model_version_id"]!)! }, vector["name"] as! String)
            XCTAssertEqual(usable?.accelerator.rawValue, expected?["accelerator"], vector["name"] as! String)
            XCTAssertNil(bundle.usable(.hands, on: phone, revoked: []))
        }
    }

    func testDecoderUndoesTheLetterbox() throws {
        let model = try XCTUnwrap(Self.bundle().models.first { $0.platform == .ios })
        // A 640 by 320 picture fills the middle half of the square input. The second column is no class of this model.
        let found = try BoxesScoresV1.decode(boxes: [0.25, 0.5, 0.5, 0.9], scores: [0.8, 0.95], model: model, width: 640, height: 320)
        XCTAssertEqual(found.map(\.key), ["target_component"])
        XCTAssertEqual(found[0].score, 0.8, accuracy: 1e-6)
        XCTAssertEqual(found[0].box.top, 0.5, accuracy: 1e-6)
        XCTAssertEqual(found[0].box.bottom, 1, accuracy: 1e-6, "Never outside the picture")
        XCTAssertEqual(found[0].box.right, 0.5, accuracy: 1e-6)
        XCTAssertThrowsError(try BoxesScoresV1.decode(boxes: [0, 0, 1], scores: [], model: model, width: 1, height: 1) + BoxesScoresV1.decode(boxes: [0, 0, 1, 1, 0], scores: [1], model: model, width: 1, height: 1))
    }

    // MARK: Rules

    private static var times: [String: Any] { ["grace_ms": 200, "missing_threshold_ms": 500, "recovery_ms": 300] }

    private static func detection(_ change: (inout [String: Any]) -> Void = { _ in }) -> (inout [String: Any]) -> Void {
        var detection: [String: Any] = [
            "enabled": true, "model_version_id": "00000000-0000-4000-8000-000000000020", "evaluation_report_id": Fixture.document, "sample_hz": 5,
            "max_result_gap_ms": 500, "required_objects": [times.merging(["key": "target_component", "min_confidence_permille": 600]) { $1 }],
            "hands": ["min_hands": 1, "min_confidence_permille": 500, "edge_margin_permille": 20, "near_edge_margin_permille": 60, "visible": times, "framed": times],
        ]
        change(&detection)
        return { $0["detection"] = detection }
    }

    func testDetectionNeedsEveryDecision() throws {
        XCTAssertNil(try Fixture.profile().detection)
        XCTAssertEqual(try Fixture.profile(Self.detection()).detection?.roles, [.objects, .hands])
        XCTAssertEqual(try Fixture.profile(Self.detection { $0["hands"] = NSNull() }).detection?.roles, [.objects])
        XCTAssertThrowsError(try Fixture.profile(Self.detection { $0["max_result_gap_ms"] = nil }))
        XCTAssertThrowsError(try Fixture.profile(Self.detection { $0["evaluation_report_id"] = NSNull() }))
        XCTAssertThrowsError(try Fixture.profile(Self.detection { $0["sample_hz"] = ["owner_decision": "OD-C1"] }))
        XCTAssertThrowsError(try Fixture.profile(Self.detection { $0["hands"] = NSNull(); $0["required_objects"] = [Any]() }))
        let late = Self.times.merging(["key": "a", "min_confidence_permille": 600, "grace_ms": 501]) { $1 }
        XCTAssertThrowsError(try Fixture.profile(Self.detection { $0["required_objects"] = [late] }))
    }

    // MARK: Guidance

    private static let zero: Int64 = 7_000_000_000
    private static let box = DetectionBox(left: 0.2, top: 0.2, right: 0.4, bottom: 0.4)

    private func terms() throws -> GuidanceTerms {
        let model = try XCTUnwrap(Self.bundle().models.first { $0.platform == .ios })
        let usable = UsableModel(model: model, accelerator: .neuralEngine)
        return try XCTUnwrap(GuidanceTerms(XCTUnwrap(Fixture.profile(Self.detection()).detection), models: [.objects: usable, .hands: usable], labels: [:]))
    }

    private func time(_ milliseconds: Int) -> Int64 { Self.zero + Int64(milliseconds) * 1_000_000 }

    func testAnOutageIsLoggedOnceAndIsNeverAbsence() throws {
        var guidance = Guidance(try terms(), startMS: 0)
        let model = try terms().modelIDs[0]
        func objects(_ milliseconds: Int, _ scores: Double...) -> [RecordingEvent.Kind] {
            guidance.next(.objects(scores.map { DetectedObject(key: "target_component", score: $0, box: Self.box) }, frame: time(milliseconds)), zero: Self.zero)
        }
        XCTAssertEqual(guidance.view.objects[0].urgency, .unsure)
        XCTAssertEqual(objects(0, 0.59), [])
        XCTAssertEqual(guidance.view.objects[0].state, .unknown, "Not sure enough")
        XCTAssertEqual(objects(50, 0.3, 0.6), [])
        XCTAssertEqual(guidance.view.objects[0].box, Self.box)
        XCTAssertEqual(objects(100), [])
        XCTAssertNil(guidance.view.objects[0].box)
        XCTAssertEqual(guidance.next(.unavailable(.inferenceSlow, at: time(200)), zero: Self.zero), [.guidanceDegraded(.inferenceSlow)])
        XCTAssertEqual(guidance.next(.unavailable(.thermal, at: time(300)), zero: Self.zero), [])
        XCTAssertEqual(guidance.view.outage, .inferenceSlow)
        XCTAssertEqual(objects(150), [], "A frame from before the outage says nothing about now")
        XCTAssertEqual(objects(5000), [.guidanceRestored(degradedMS: 4800)])
        XCTAssertEqual(guidance.view.objects[0].state, .grace)
        XCTAssertEqual(objects(5500), [.objectMissing("target_component", model: model, seenBefore: true)])
        XCTAssertEqual(guidance.view.objects[0].urgency, .missing)
    }

    func testHandsAndModelsAreLoggedUnderTheirVersion() throws {
        let terms = try terms(), model = terms.modelIDs[1]
        var guidance = Guidance(terms, startMS: 0)
        XCTAssertEqual(guidance.next(.loaded(.hands), zero: Self.zero), [.modelActivated(model, bundle: terms.bundleVersionID, .neuralEngine)])
        func hand(_ milliseconds: Int, left: Double) -> [RecordingEvent.Kind] {
            guidance.next(.hands([DetectedHand(score: 0.9, box: .init(left: left, top: 0.2, right: 0.4, bottom: 0.4))], frame: time(milliseconds)), zero: Self.zero)
        }
        XCTAssertEqual(hand(0, left: 0.05), [])
        XCTAssertEqual(guidance.view.handCount, 1)
        XCTAssertTrue(guidance.view.handsNearEdge)
        XCTAssertEqual(hand(100, left: 0), [])
        XCTAssertEqual(hand(600, left: 0), [.handsMissing(.framed, model: model, seenBefore: true)])
    }

    func testNeedsAreHeldWhileNobodyCanTell() throws {
        var guidance = Guidance(try terms(), startMS: 0)
        func gone(_ milliseconds: Int) { _ = guidance.next(.objects([], frame: time(milliseconds)), zero: Self.zero) }
        gone(0)
        XCTAssertEqual(guidance.needs, [])
        gone(500)
        XCTAssertEqual(guidance.needs, [Need(.objectMissing, subject: "target_component")])
        _ = guidance.next(.unavailable(.thermal, at: time(600)), zero: Self.zero)
        XCTAssertEqual(guidance.needs, [Need(.objectMissing, subject: "target_component", isActive: false)])
    }

    func testMissingObjectsAreListedFirst() throws {
        func status(_ key: String, _ state: Coverage.State) -> Guidance.ObjectStatus { .init(key: key, label: nil, state: state) }
        let view = Guidance.View(objects: [status("a", .visible), status("b", .unknown), status("c", .missing), status("d", .missing)])
        let listed = view.listed(3)
        XCTAssertEqual(listed.objects.map(\.key), ["c", "d", "b"])
        XCTAssertEqual(listed.more, 1)
    }

    func testEventsFollowTheContract() throws {
        let model = UUID(), id = model.uuidString.lowercased()
        let cases: [(RecordingEvent.Kind, String, [String: Any])] = [
            (.modelActivated(model, bundle: model, .neuralEngine), "model_activated", ["model_version_id": id, "bundle_version_id": id, "accelerator": "neural_engine"]),
            (.guidanceDegraded(.lowPower), "guidance_degraded", ["cause": "low_power"]),
            (.guidanceRestored(degradedMS: 5), "guidance_restored", ["degraded_ms": 5]),
            (.objectMissing("a", model: model, seenBefore: false), "object_missing", ["object_key": "a", "model_version_id": id, "cause": "never_seen"]),
            (.objectRecovered("a", model: model, missingMS: 7), "object_recovered", ["object_key": "a", "model_version_id": id, "missing_ms": 7]),
            (.handsMissing(.framed, model: model, seenBefore: true), "hands_missing", ["requirement": "framed", "model_version_id": id, "cause": "lost"]),
            (.promptShown("a", catalog: model, [.voice, .visual]), "prompt_shown", ["prompt_key": "a", "catalog_version_id": id, "channels": ["voice", "visual"]]),
            (.promptSuppressed("a", catalog: model, .conditionCleared), "prompt_suppressed", ["prompt_key": "a", "catalog_version_id": id, "cause": "condition_cleared"]),
            (.qualityWarning(.unstable), "quality_warning", ["kind": "unstable"]),
            (.qualityRecovered(.tooDark, warningMS: 9), "quality_recovered", ["kind": "too_dark", "warning_ms": 9]),
            (.audioRouteChanged(.builtIn), "audio_route_changed", ["route": "built_in"]),
            (.guidanceDegraded(.voiceUnavailable), "guidance_degraded", ["cause": "voice_unavailable"]),
            (.handsRecovered(.visible, model: model, missingMS: 7), "hands_recovered", ["requirement": "visible", "model_version_id": id, "missing_ms": 7]),
        ]
        for (kind, type, data) in cases {
            let event = RecordingEvent(seq: 1, offsetMS: 2, at: referenceDate, kind: kind)
            let encoded = try ContractCoder.encoder.encode(event)
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
            XCTAssertEqual(object["type"] as? String, type)
            XCTAssertEqual(try JSONSerialization.data(withJSONObject: object["data"] as Any, options: .sortedKeys),
                           try JSONSerialization.data(withJSONObject: data, options: .sortedKeys))
            XCTAssertEqual(try ContractCoder.decoder.decode(RecordingEvent.self, from: encoded), event)
        }
    }

    // MARK: Delivery

    private actor Files: FileTransport {
        private(set) var requests: [URLRequest] = []
        private var answers: [(Int, Data)]
        init(_ answers: [(Int, Data)]) { self.answers = answers }

        func download(_ request: URLRequest, limit: Int) throws -> (status: Int, file: URL) {
            requests.append(request)
            let answer = answers.removeFirst(), file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            try answer.1.write(to: file)
            return (answer.0, file)
        }
    }

    private static let content = Data("model".utf8)

    /// The iOS model of the shared bundle, with a file that exists.
    private func delivery(_ answers: [(Int, Data)], revoked: [String] = [], host: String = "https://auth.example.invalid") async throws
        -> (ModelDelivery, ModelBundle, StubTransport, Files, URL) {
        var hash = TestHash()
        hash.update(Self.content)
        let digest = hash.hex(), size = Self.content.count
        let transport = StubTransport { request, _ in
            request.url?.lastPathComponent == "model-revocations"
                ? try json(200, ["checked_at": "2027-01-15T08:00:00.000Z", "revoked": revoked] as [String: Any])
                : try json(200, ["sha256": digest, "size_bytes": size, "url": "\(host)/file", "expires_at": "2027-01-15T08:05:00.000Z"] as [String: Any])
        }
        let configuration = try testConfiguration()
        let sessions = SessionManager(auth: AuthClient(configuration: configuration, transport: transport, now: { referenceDate }),
                                      store: MemoryStore(testSession()), now: { referenceDate })
        try await sessions.restore()
        let api = CaptureAPI(api: APIClient(configuration: configuration, sessions: sessions, transport: transport, language: { "en" }), deviceID: Fixture.device) {
            throw URLError(.unknown)
        }
        let shared = try XCTUnwrap(Self.bundle().models.first { $0.platform == .ios })
        let model = DetectionModel(shared, files: [.init(name: "main", format: "mlmodel", sha256: digest, size: size)])
        let files = Files(answers), folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let delivery = ModelDelivery(api: api, project: configuration.supabaseURL, transport: files, store: ModelStore(folder: folder) { TestHash() },
                                     device: .iOS(18, runtimes: ["coreml": "18.0"], decoders: [BoxesScoresV1.name], accelerators: [.cpu]))
        return (delivery, ModelBundle(versionID: try Self.bundle().versionID, models: [model]), transport, files, folder)
    }

    private func rules() throws -> DetectionRules { try XCTUnwrap(Fixture.profile(Self.detection { $0["hands"] = NSNull() }).detection) }

    func testAModelIsFetchedOnceAndOnlyWithARevocationList() async throws {
        let (delivery, bundle, _, files, _) = try await delivery([(403, Data()), (200, Self.content)])
        var ready = await delivery.prepare(bundle, try rules(), overMobile: false)
        XCTAssertTrue(ready.isEmpty, "The list was never read")
        await delivery.sync(unfinished: [])
        ready = await delivery.prepare(bundle, try rules(), overMobile: false)
        XCTAssertEqual(ready[.objects]?.accelerator, .cpu)
        ready = await delivery.prepare(bundle, try rules(), overMobile: true)
        XCTAssertEqual(ready.count, 1)
        let requests = await files.requests
        XCTAssertEqual(requests.count, 2, "One address had ended, and the file is kept")
        XCTAssertFalse(requests[0].allowsCellularAccess)
        XCTAssertNil(requests[0].value(forHTTPHeaderField: "Authorization"))
    }

    func testADamagedOrForeignFileIsNotUsed() async throws {
        let (damaged, bundle, _, _, folder) = try await delivery([(200, Data("other".utf8))])
        await damaged.sync(unfinished: [])
        let ready = await damaged.prepare(bundle, try rules(), overMobile: false)
        XCTAssertTrue(ready.isEmpty)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["index.json"])

        let (foreign, other, _, files, _) = try await delivery([(200, Self.content)], host: "https://elsewhere.invalid")
        await foreign.sync(unfinished: [])
        let none = await foreign.prepare(other, try rules(), overMobile: false)
        XCTAssertTrue(none.isEmpty)
        let requests = await files.requests
        XCTAssertTrue(requests.isEmpty)
    }

    func testARevokedModelIsDeletedUnlessARecordingUsesIt() async throws {
        let (delivery, bundle, _, _, folder) = try await delivery([(200, Self.content)])
        await delivery.sync(unfinished: [])
        _ = await delivery.prepare(bundle, try rules(), overMobile: false)
        func names() throws -> Int { try FileManager.default.contentsOfDirectory(atPath: folder.path).count }
        XCTAssertEqual(try names(), 2)
        try await delivery.store.revoke([bundle.versionID], inUse: [bundle.models[0].versionID])
        XCTAssertEqual(try names(), 2)
        let ready = await delivery.prepare(bundle, try rules(), overMobile: false)
        XCTAssertTrue(ready.isEmpty)
        try await delivery.store.revoke([bundle.versionID], inUse: [])
        XCTAssertEqual(try names(), 1)
        let reopened = await ModelStore(folder: folder) { TestHash() }.revoked
        XCTAssertEqual(reopened, [bundle.versionID])
    }

    #if canImport(CryptoKit)
    func testModelEnvelopeVectors() throws {
        let file = try Self.vectors("model-bundle"), signing = try Self.vectors("signing")
        let hex = Array(signing["test_public_key_hex"] as! String)
        let key = Data(stride(from: 0, to: hex.count, by: 2).map { UInt8(String(hex[$0...$0 + 1]), radix: 16)! })
        let verifier = SignedArtifactVerifier(trustedKeys: [signing["test_public_key_id"] as! String: key])
        XCTAssertNoThrow(try ModelBundle(verifier.open(file["envelope"] as! [String: String], as: .modelBundleManifest)))
        for vector in file["rejected_envelopes"] as! [[String: Any]] {
            XCTAssertThrowsError(try verifier.open(vector["envelope"] as! [String: String], as: .modelBundleManifest)) {
                XCTAssertEqual(($0 as? SignedArtifactVerifier.Failure)?.rawValue, vector["error"] as? String)
            }
        }
    }
    #endif
}

extension DetectionModel {
    fileprivate init(_ model: DetectionModel, files: [File]) {
        self.init(versionID: model.versionID, role: model.role, platform: model.platform, runtime: model.runtime, minRuntimeVersion: model.minRuntimeVersion,
                  minOS: model.minOS, accelerators: model.accelerators, files: files, inputWidth: model.inputWidth, inputHeight: model.inputHeight,
                  resize: model.resize, decoder: model.decoder, classes: model.classes)
    }
}
