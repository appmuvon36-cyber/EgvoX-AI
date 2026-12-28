import Foundation
import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import CaptureCore

/// Answers by "METHOD last/two" of the path. Each list is used up to its last answer, which then stays.
private actor StubQA: HTTPTransport {
    struct Call { let route: String, query: String?, key: String?, body: String }

    private var answers: [String: [HTTPResult?]] = [:]
    private(set) var calls: [Call] = []

    /// Nil is a lost connection.
    func answer(_ route: String, _ results: HTTPResult?...) { answers[route] = results }
    func calls(_ route: String) -> [Call] { calls.filter { $0.route == route } }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        let route = (request.httpMethod ?? "") + " " + request.url!.path.replacingOccurrences(of: "/api/v1/", with: "")
        calls.append(Call(route: route, query: request.url!.query(), key: request.value(forHTTPHeaderField: "Idempotency-Key"),
                          body: String(decoding: request.httpBody ?? Data(), as: UTF8.self)))
        guard let left = answers[route], let next = left.first else { return HTTPResult(status: 404) }
        if left.count > 1 { answers[route] = Array(left.dropFirst()) }
        guard let next else { throw URLError(.notConnectedToInternet) }
        return next
    }
}

@MainActor
final class ReviewTests: XCTestCase {
    private static func id(_ number: Int) -> String { "00000000-0000-4000-8000-0000000001" + String(format: "%02d", number) }
    private static let recording = id(1), work = id(2), media = id(3), milestone = id(4), review = id(5), item = id(6)
    private static let route = "GET capture/recordings/\(recording)"

    private let server = StubQA()
    private let cache = MemoryCache()
    private var changes = 0

    private static func qa(_ values: [String: Any] = [:]) -> [String: Any] {
        ["can_submit": false, "review": NSNull(), "decision": NSNull(), "dispute": NSNull(), "revisions_used": 0, "revision_limit": NSNull(),
         "record_again_until": NSNull()].merging(values) { $1 }
    }

    private static func object(_ state: String = "SERVER_REGISTERED", isVerified: Bool = true, qa: [String: Any] = qa(), reasons: [String] = []) -> [String: Any] {
        ["id": recording, "client_recording_id": id(9), "task_id": Fixture.task.wire, "task_title": "Task", "work_order_id": work,
         "reservation_id": Fixture.reservationID, "state": state, "sha256_verified": isVerified, "pending_uploads": [String](), "media_file_id": media,
         "last_event_seq": 0, "reason_codes": reasons, "created_at": "2026-12-28T00:00:00.000Z", "updated_at": "2026-12-28T00:00:00.000Z",
         "technical_outcome": "fail", "qa": qa]
    }

    private static func decided(_ decision: String, review status: String = "finalized", dispute: [String: Any]? = nil, limit: Any = 2, again: Any = NSNull()) -> [String: Any] {
        let batch: [String: Any] = ["id": review, "item_id": item, "status": status, "submitted_at": "2026-12-28T01:00:00.000Z", "due_at": "2026-12-31T01:00:00.000Z"]
        let evidence: [[String: Any]] = [["at_ms": NSNull(), "note": "all"], ["at_ms": 65_000, "note": "here"]]
        let made: [String: Any] = ["decision": decision, "reason_codes": ["blur"], "notes": "N", "evidence": evidence, "decided_at": "2026-12-29T01:00:00.000Z"]
        let open: Any = dispute ?? NSNull()
        return qa(["review": batch, "decision": made, "dispute": open, "revisions_used": 1, "revision_limit": limit, "record_again_until": again])
    }

    private static func dispute(_ status: String, _ isMine: Bool) -> [String: Any] { ["id": id(8), "status": status, "includes_recording": isMine] }

    private func read(_ object: [String: Any]) throws -> RecordingDetail {
        try ContractCoder.decoder.decode(RecordingDetail.self, from: JSONSerialization.data(withJSONObject: object))
    }

    private func open() async throws -> RecordingReview {
        let configuration = try testConfiguration()
        let sessions = SessionManager(auth: AuthClient(configuration: configuration, transport: server), store: MemoryStore(testSession()), now: { referenceDate })
        try await sessions.restore()
        let client = APIClient(configuration: configuration, sessions: sessions, transport: server, language: { "en" })
        let capture = CaptureAPI(api: client, deviceID: Fixture.device) { throw APIError.offline }
        return RecordingReview(id: UUID(uuidString: Self.recording)!, reviews: ReviewRepository(capture: capture, api: client, cache: cache),
                               tasks: TaskRepository(api: capture, deviceID: Fixture.device, cache: cache, now: { referenceDate }), now: { referenceDate },
                               onError: { _ in }, onChange: { [unowned self] in changes += 1 })
    }

    private func labels() async throws {
        await server.answer("GET qa/reason-codes", try json(200, ["items": [["code": "blur", "label_en": "Blurred", "label_id": "Buram", "status": "inactive"]]]))
    }

    /// A Work Order with this recording, another one of the app and a file of the Marketplace.
    private func workOrder(milestones: Int = 1, basis: String = "duration") async throws {
        var steps: [[String: Any]] = [["id": Self.id(20), "sequence": 9, "title": "Old", "status": "superseded"]]
        for number in (0..<milestones).reversed() {
            let id = number == 0 ? Self.milestone : Self.id(20 + number)
            steps.append(["id": id, "sequence": number, "title": "M\(number)", "status": "pending"])
        }
        let files: [[String: Any]] = [["media_file_id": Self.id(30), "duration_ms": 1], ["media_file_id": Self.id(31), "duration_ms": NSNull()],
                                      ["media_file_id": Self.media, "duration_ms": 60_000]]
        let answer: [String: Any] = ["terms": ["unit_basis": basis], "milestones": steps, "eligible_files": files]
        await server.answer("GET work-orders/\(Self.work)/qa", try json(200, answer))
        var other = Self.object()
        other["id"] = Self.id(32)
        other["media_file_id"] = Self.id(31)
        await server.answer("GET capture/recordings", try json(200, ["items": [other, Self.object()], "next_cursor": NSNull()]))
    }

    // MARK: What the server says

    func testTimelineFollowsTheServer() throws {
        func steps(_ state: String = "SERVER_REGISTERED", isVerified: Bool = true, qa: [String: Any] = ReviewTests.qa()) throws -> [ReviewStep.State] {
            try read(Self.object(state, isVerified: isVerified, qa: qa)).timeline.map(\.state)
        }
        XCTAssertEqual(try steps("UPLOADED", isVerified: false), [.active, .waiting, .waiting, .waiting])
        XCTAssertEqual(try steps(), [.done(nil), .active, .waiting, .waiting])
        XCTAssertEqual(try steps("A_STATE_OF_TOMORROW"), [.done(nil), .active, .waiting, .waiting])
        XCTAssertEqual(try steps(qa: Self.qa(["can_submit": true])), [.done(nil), .done(nil), .ready, .waiting])
        XCTAssertEqual(try steps("QA_PENDING"), [.done(nil), .done(nil), .active, .waiting])
        XCTAssertEqual(try steps("PROCESSING_FAILED"), [.done(nil), .failed, .waiting, .waiting])
        XCTAssertEqual(try steps("ACCEPTED", qa: Self.decided("accepted")).last, .done(UTCTimestamp.date(from: "2026-12-29T01:00:00.000Z")))
        XCTAssertEqual(try read(Self.object("DISCARDED_BY_USER", isVerified: false)).timeline.map(\.kind), [.result])
        XCTAssertEqual(try read(Self.object("POLICY_BLOCKED")).timeline.map(\.kind), [.validation, .result])
    }

    func testDisputeIsOfferedOnlyOnAFinalBatchWithoutAnOpenOne() throws {
        func category(_ decision: String, review: String = "finalized", dispute: [String: Any]? = nil) throws -> String? {
            try read(Self.object(qa: Self.decided(decision, review: review, dispute: dispute))).qa.disputeCategory
        }
        XCTAssertEqual(try category("rework"), "rework_request")
        XCTAssertEqual(try category("rejected"), "rejection")
        XCTAssertNil(try category("accepted"))
        XCTAssertNil(try category("a_new_one"))
        XCTAssertNil(try category("rejected", review: "in_review"))
        for status in ["opened", "evidence_requested", "under_review", "decision_proposed", "appealed"] {
            XCTAssertNil(try category("rejected", dispute: Self.dispute(status, false)), status)
        }
        for status in ["resolved", "withdrawn"] { XCTAssertEqual(try category("rejected", dispute: Self.dispute(status, true)), "rejection") }
        XCTAssertNil(try read(Self.object()).qa.disputeCategory)

        func needsReply(_ status: String, _ isMine: Bool) throws -> Bool? { try read(Self.object(qa: Self.decided("rejected", dispute: Self.dispute(status, isMine)))).qa.dispute?.needsReply }
        XCTAssertEqual(try needsReply("evidence_requested", true), true)
        XCTAssertEqual(try needsReply("decision_proposed", false), false)
        XCTAssertEqual(try needsReply("under_review", true), false)
    }

    func testRevisionsLeftNeedALimitAndAnOpenSlot() throws {
        let until = "2027-01-20T00:00:00.000Z"
        func left(_ limit: Any, _ again: Any) throws -> Int? { try read(Self.object(qa: Self.decided("rework", limit: limit, again: again))).qa.revisionsLeft }
        XCTAssertEqual(try left(2, until), 1)
        XCTAssertEqual(try left(0, until), 0)
        XCTAssertNil(try left(NSNull(), until))
        XCTAssertNil(try left(2, NSNull()))
    }

    func testListReadsAServerWithoutTheNewFields() throws {
        var old = Self.object()
        for key in ["task_title", "updated_at", "media_file_id"] { old[key] = nil }
        let recording = try ContractCoder.decoder.decode(ServerRecording.self, from: JSONSerialization.data(withJSONObject: old))
        XCTAssertNil(recording.taskTitle)
        XCTAssertFalse(recording.canSubmit)
        XCTAssertEqual(recording.updatedAt, recording.createdAt)
        XCTAssertEqual(try ContractCoder.decoder.decode(ServerRecording.self, from: ContractCoder.encoder.encode(recording)), recording, "Survives the cache")
    }

    // MARK: What the contributor does

    func testReasonsHaveLabelsAndTheCopyIsReadableOffline() async throws {
        await server.answer(Self.route, try json(200, Self.object("REJECTED", qa: Self.decided("rejected"))), nil)
        try await labels()
        let first = try await open()
        await first.refresh()
        XCTAssertEqual(first.reasons?["blur"]?.id, "Buram")
        XCTAssertTrue(first.isReady)
        let query = await server.calls("GET qa/reason-codes").first?.query
        XCTAssertEqual(query, "include_inactive=true")
        let saved = await cache.entries.values.map { String(decoding: $0, as: UTF8.self) }.joined()
        XCTAssertFalse(saved.contains("technical"), "Results of automatic checks are not kept")

        let second = try await open()
        await second.refresh()
        XCTAssertEqual(second.detail, first.detail)
        XCTAssertEqual(second.reasons?["blur"]?.en, "Blurred")
        XCTAssertEqual(second.error, .offline)
        XCTAssertFalse(second.isReady, "Nothing can be sent on old data")
        second.openDispute()
        XCTAssertEqual(second.step, .status)
    }

    func testAMilestonePriceSendsOneBatch() async throws {
        await server.answer(Self.route, try json(200, Self.object(qa: Self.qa(["can_submit": true]))), try json(200, Self.object("QA_PENDING")))
        try await workOrder(milestones: 2, basis: "milestone")
        let model = try await open()
        await model.refresh()
        await model.chooseBatch()
        guard case .choosing(let batch) = model.step else { return XCTFail("\(model.step)") }
        XCTAssertEqual(batch.milestones.map(\.title), ["M0", "M1"])
        XCTAssertEqual(batch.items.map(\.id.wire), [Self.media, Self.id(31)], "This recording first, and no file of the Marketplace")

        let route = "POST work-orders/\(Self.work)/qa/reviews"
        await server.answer(route, nil, try json(201, ["id": Self.review]))
        await model.submit(batch.items.map(\.id), to: batch.milestones[0].id)
        XCTAssertEqual(model.workError, .offline)
        XCTAssertEqual(model.step, .choosing(batch))
        await model.submit(batch.items.map(\.id), to: batch.milestones[0].id)
        XCTAssertNil(model.workError)
        XCTAssertEqual(model.step, .status)
        XCTAssertEqual(model.detail?.state, "QA_PENDING")
        XCTAssertEqual(changes, 2)
        let calls = await server.calls(route)
        XCTAssertEqual(calls.count, 2)
        XCTAssertNotNil(calls[0].key)
        XCTAssertEqual(calls[0].key, calls[1].key, "A command without an answer keeps its key")
        let body = try JSONSerialization.jsonObject(with: Data(calls[0].body.utf8)) as? [String: Any]
        XCTAssertEqual(body?["milestone_id"] as? String, Self.milestone)
        XCTAssertEqual(body?["media_file_ids"] as? [String], [Self.media, Self.id(31)])
    }

    /// The second one gets no answer: only that one is sent again, with the same key.
    func testOtherPricesSendOneBatchPerRecording() async throws {
        await server.answer(Self.route, try json(200, Self.object(qa: Self.qa(["can_submit": true]))), try json(200, Self.object("QA_PENDING")))
        try await workOrder()
        let route = "POST work-orders/\(Self.work)/qa/reviews"
        let created = try json(201, ["id": Self.review])
        await server.answer(route, created, nil, created)
        let model = try await open()
        await model.refresh()
        await model.chooseBatch()
        guard case .choosing(let batch) = model.step else { return XCTFail("\(model.step)") }
        await model.submit(batch.items.map(\.id), to: batch.milestones[0].id)
        XCTAssertEqual(model.workError, .offline)
        XCTAssertEqual(model.step, .choosing(batch))
        await model.submit(batch.items.map(\.id), to: batch.milestones[0].id)
        XCTAssertEqual(model.step, .status)

        let calls = await server.calls(route)
        let files = try calls.map { call in
            let body = try JSONSerialization.jsonObject(with: Data(call.body.utf8)) as? [String: Any]
            return body?["media_file_ids"] as? [String]
        }
        XCTAssertEqual(files, [[Self.media], [Self.id(31)], [Self.id(31)]])
        XCTAssertNotEqual(calls[0].key, calls[1].key)
        XCTAssertEqual(calls[1].key, calls[2].key)
    }

    func testConflictSaysWhetherAnythingChanged() async throws {
        let open = try json(200, Self.object(qa: Self.qa(["can_submit": true])))
        await server.answer(Self.route, open, open, try json(200, Self.object("QA_PENDING")))
        try await workOrder()
        await server.answer("POST work-orders/\(Self.work)/qa/reviews", try json(409, ["error": ["code": "conflict"]]))
        let model = try await self.open()
        await model.refresh()
        for expected in [RecordingReview.Message.submitBlocked, .statusChanged] {
            await model.chooseBatch()
            await model.submit([UUID(uuidString: Self.media)!], to: UUID(uuidString: Self.milestone)!)
            XCTAssertEqual(model.message, expected)
            XCTAssertNil(model.workError)
            XCTAssertEqual(model.step, .status)
        }
        let keys = await server.calls("POST work-orders/\(Self.work)/qa/reviews").map(\.key)
        XCTAssertNotEqual(keys[0], keys[1], "A refused command is over")
        model.leave()
        XCTAssertNil(model.message)
    }

    func testAWorkOrderWithoutAnOpenMilestoneBlocks() async throws {
        await server.answer(Self.route, try json(200, Self.object(qa: Self.qa(["can_submit": true]))))
        try await workOrder(milestones: 0)
        let model = try await open()
        await model.refresh()
        await model.chooseBatch()
        XCTAssertEqual(model.message, .submitBlocked)
        XCTAssertEqual(model.step, .status)
    }

    func testWithdraws() async throws {
        var waiting = Self.decided("rework", review: "submitted")
        waiting["decision"] = NSNull()
        await server.answer(Self.route, try json(200, Self.object("QA_PENDING", qa: waiting)), try json(200, Self.object(qa: Self.qa(["can_submit": true]))))
        await server.answer("POST qa/reviews/\(Self.review)/withdraw", try json(200, ["id": Self.review]))
        let model = try await open()
        await model.refresh()
        XCTAssertEqual(model.detail?.canWithdraw, true)
        await model.withdraw()
        XCTAssertEqual(model.detail?.canWithdraw, false)
        XCTAssertEqual(model.detail?.qa.canSubmit, true)
    }

    func testDisputeKeepsItsTextUntilItIsAccepted() async throws {
        await server.answer(Self.route, try json(200, Self.object("REVISION_REQUIRED", qa: Self.decided("rework"))))
        await server.answer("POST qa/disputes", try json(422, ["error": ["code": "invalid"]]), try json(201, ["id": Self.id(8)]))
        try await labels()
        let model = try await open()
        await model.refresh()
        model.openDispute()
        model.claim = "  " + String(repeating: "👋🏽", count: 9) + "x "
        XCTAssertFalse(model.canDispute, "19 characters")
        model.claim += "y"
        XCTAssertTrue(model.canDispute, "The space inside counts")
        let claim = model.trimmedClaim
        await model.dispute()
        XCTAssertEqual(model.step, .disputing)
        XCTAssertNotNil(model.workError)
        XCTAssertEqual(model.trimmedClaim, claim)
        await model.dispute()
        XCTAssertEqual(model.step, .status)
        XCTAssertEqual(model.claim, "")
        let sent = await server.calls("POST qa/disputes")
        let body = try JSONSerialization.jsonObject(with: Data(sent[1].body.utf8)) as? [String: Any]
        XCTAssertEqual(body?["claim"] as? String, claim)
        XCTAssertEqual(body?["category"] as? String, "rework_request")
        XCTAssertEqual(body?["review_id"] as? String, Self.review)
        XCTAssertEqual(body?["item_ids"] as? [String], [Self.item])
        XCTAssertNotEqual(sent[0].key, sent[1].key)
    }

    func testRecordsAgainOnlyIntoTheSameSlot() async throws {
        await server.answer(Self.route, try json(200, Self.object("REVISION_REQUIRED", qa: Self.decided("rework", again: "2027-01-20T00:00:00.000Z"))))
        try await labels()
        var other = Fixture.reservation(state: "ACTIVE")
        other["id"] = Self.id(40)
        await server.answer("GET capture/tasks/\(Fixture.task.wire)", try json(200, Fixture.detail(reservation: Fixture.reservation(state: "ACTIVE"))),
                            try json(200, Fixture.detail(reservation: other)), try json(200, Fixture.detail(reservation: Fixture.reservation(state: "SUBMITTED"))), nil)
        let model = try await open()
        await model.refresh()
        let task = await model.recordAgain(language: "en")
        XCTAssertEqual(task?.id, Fixture.task)
        let blocked = await model.recordAgain(language: "en")
        XCTAssertNil(blocked)
        XCTAssertEqual(model.message, .otherSlotFirst)
        let ended = await model.recordAgain(language: "en")
        XCTAssertNil(ended)
        XCTAssertEqual(model.message, .statusChanged)
        let offline = await model.recordAgain(language: "en")
        XCTAssertNil(offline)
        XCTAssertEqual(model.workError, .offline, "The saved copy does not say whether the slot is open")
        XCTAssertEqual(changes, 0)
    }
}
