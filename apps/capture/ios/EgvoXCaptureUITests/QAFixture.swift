import Foundation

/// Synthetic QA of one recording, with a second recording and a Marketplace file in the same Work Order.
enum QAFixture {
    private static let id = "00000000-0000-4000-8000-0000000000b1", other = "00000000-0000-4000-8000-0000000000b2"
    private static let file = "00000000-0000-4000-8000-0000000000c1", otherFile = "00000000-0000-4000-8000-0000000000c2"
    private static let review = "00000000-0000-4000-8000-0000000000d1"

    static let listRoute = "GET /api/v1/capture/recordings"
    static let detailRoute = "GET /api/v1/capture/recordings/\(id)"
    static let reasonsRoute = "GET /api/v1/qa/reason-codes"
    static let workOrderRoute = "GET /api/v1/work-orders/\(TaskFixture.workOrder)/qa"
    static let submitRoute = "POST /api/v1/work-orders/\(TaskFixture.workOrder)/qa/reviews"
    static let disputeRoute = "POST /api/v1/qa/disputes"

    static var created: String { TaskFixture.text(["id": review, "status": "submitted"]) }

    static var reasons: String {
        TaskFixture.text(["items": [["code": "hands_out", "label_en": "The hands leave the picture", "label_id": "Tangan keluar dari gambar", "status": "inactive"]]])
    }

    static var workOrder: String {
        let files: [[String: Any]] = [["media_file_id": otherFile, "duration_ms": 61_000], ["media_file_id": "00000000-0000-4000-8000-0000000000c3"],
                                      ["media_file_id": file, "duration_ms": 90_000]]
        let milestones: [[String: Any]] = [["id": "00000000-0000-4000-8000-0000000000e1", "sequence": 1, "title": "First part", "status": "pending"],
                                           ["id": "00000000-0000-4000-8000-0000000000e2", "sequence": 2, "title": "Second part", "status": "pending"]]
        return TaskFixture.text(["milestones": milestones, "eligible_files": files])
    }

    static func list(state: String, canSubmit: Bool = false) -> String {
        var second = recording(state: "SERVER_REGISTERED")
        second.merge(["id": other, "media_file_id": otherFile, "task_title": "Other test task", "created_at": TaskFixture.time(-9000)]) { $1 }
        var first = recording(state: state)
        first["can_submit"] = canSubmit
        return TaskFixture.text(["items": [second, first], "next_cursor": NSNull()])
    }

    static func detail(state: String, canSubmit: Bool = false, review status: String? = nil, decision: String? = nil, dispute: String? = nil) -> String {
        let batch: [String: Any]? = status.map {
            ["id": review, "item_id": file, "status": $0, "submitted_at": TaskFixture.time(-3600), "due_at": TaskFixture.time(86_400)]
        }
        let evidence: [[String: Any]] = [["at_ms": 65_000, "note": "The left hand is not visible."]]
        let decided: [String: Any]? = decision.map {
            ["decision": $0, "reason_codes": ["hands_out", "a_new_code"], "notes": "Please keep both hands in view.", "evidence": evidence, "decided_at": TaskFixture.time(-600)]
        }
        let open: [String: Any]? = dispute.map { ["id": review, "status": $0, "includes_recording": true] }
        let qa: [String: Any] = ["can_submit": canSubmit, "review": batch ?? NSNull(), "decision": decided ?? NSNull(), "dispute": open ?? NSNull(),
                                 "revisions_used": 1, "revision_limit": 2, "record_again_until": decision == nil ? NSNull() : TaskFixture.time(86_400) as Any]
        return TaskFixture.text(recording(state: state).merging(["qa": qa]) { $1 })
    }

    private static func recording(state: String) -> [String: Any] {
        ["id": id, "client_recording_id": id, "task_id": TaskFixture.id, "task_title": TaskFixture.title, "work_order_id": TaskFixture.workOrder,
         "reservation_id": TaskFixture.reservationID, "state": state, "sha256_verified": true, "pending_uploads": [String](), "media_file_id": file,
         "last_event_seq": 3, "reason_codes": [String](), "created_at": TaskFixture.time(-7200), "updated_at": TaskFixture.time(-600)]
    }
}
