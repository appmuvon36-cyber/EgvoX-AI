import CryptoKit
import Foundation

/// Synthetic task data for UI tests. Signed with the published RFC 8032 test key, which is never in a release build.
enum TaskFixture {
    static let title = "Fold a towel"
    static let id = "00000000-0000-4000-8000-000000000006"
    static let reservationID = "00000000-0000-4000-8000-000000000007"
    static let workOrder = "00000000-0000-4000-8000-000000000008"
    private static let profileID = "00000000-0000-4000-8000-000000000001"
    private static let specificationID = "00000000-0000-4000-8000-000000000010"
    private static let documents = [("capture_consent", "00000000-0000-4000-8000-0000000000a1"),
                                    ("capture_prohibited_scenes", "00000000-0000-4000-8000-0000000000a2")]

    static let detailRoute = "GET /api/v1/capture/tasks/\(id)"
    static let bundleRoute = "GET /api/v1/capture/tasks/\(id)/bundle"

    static func reply(_ route: String) -> StubServer.Reply? {
        switch route {
        case "GET /api/v1/capture/tasks": return (200, list())
        case detailRoute: return (200, detail())
        case "POST /api/v1/capture/tasks/\(id)/reservations": return (201, text(reservation("HELD")))
        case "POST /api/v1/capture/tasks/\(id)/consent": return (200, detail(reservation: "HELD", accepted: true))
        case bundleRoute: return (200, bundle())
        case "GET /api/v1/capture/model-revocations": return (200, text(["checked_at": time(0), "revoked": [String]()]))
        case "GET /api/v1/capture/model-files/\(modelHash)":
            return (200, text(["sha256": modelHash, "size_bytes": model.utf8.count, "url": "http://localhost:8099\(modelPath)", "expires_at": time(300)]))
        case "GET \(modelPath)": return (200, model)
        default:
            guard let (kind, id) = documents.first(where: { route == "GET /api/v1/global/legal/\($0.0)" }) else { return nil }
            return (200, text(["id": id, "document_kind": kind, "title": "Test document", "body": "Synthetic text of \(kind) for tests."]))
        }
    }

    static func time(_ offset: TimeInterval) -> String {
        Date(timeIntervalSinceNow: offset).formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    }

    static func text(_ object: [String: Any]) -> String { String(decoding: canonical(object), as: UTF8.self) }

    /// Sorted keys without white space are canonical for this ASCII data.
    private static func canonical(_ object: [String: Any]) -> Data {
        try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
    }

    private static func reservation(_ state: String) -> [String: Any] {
        ["id": reservationID, "task_id": id, "work_order_id": workOrder, "device_id": StubServer.deviceID, "state": state, "expires_at": time(7200)]
    }

    private static func summary(_ state: String?) -> [String: Any] {
        ["id": id, "title": title, "category": ["slug": "laundry", "label_en": "Laundry", "label_id": "Cucian"], "work_order_id": workOrder,
         "mounting": ["head"], "min_duration_ms": 60_000, "max_duration_ms": 120_000, "allowed_countries": ["ID"], "window_start": time(-3600),
         "window_end": time(86_400), "slots_remaining": 3, "reservation": state.map(reservation) ?? NSNull(),
         "reward": ["price_basis": "clip", "currency": "IDR", "gross_minor": 100, "volume_milli": 1000, "terms_version": 1]]
    }

    static func list(reservation state: String? = nil) -> String { text(["items": [summary(state)], "next_cursor": NSNull()]) }

    static func detail(reservation state: String? = nil, accepted: Bool = false, reasons: [String] = [], legal: Bool = true) -> String {
        let references: [Any] = documents.map { kind, id in
            legal ? ["id": id, "kind": kind, "country_code": "ID", "locale": "en", "version": "1", "title": "Test document \(kind)"] as Any : NSNull()
        }
        func both(_ text: String) -> [String: String] { ["en": text, "id": text] }
        return text(summary(state).merging([
            "purpose": both("Fold the towel so that both hands stay visible."), "steps": [both("Lay the towel flat."), both("Fold it twice.")],
            "required_objects": [["key": "towel", "label": both("Towel")] as [String: Any]],
            "sop": ["version_id": workOrder, "version": 2, "title": "Test procedure", "body": "Synthetic procedure text for tests.", "sha256": ""] as [String: Any],
            // An impossible age, so that nobody mistakes it for a decision about OD-C5.
            "consent": ["accepted": accepted, "consent_document": references[0], "prohibited_scenes_document": references[1], "minimum_age": legal ? 99 : NSNull() as Any],
            "audio": "off", "acceptance_criteria": [both("Both hands are visible.")], "binding_version": 1, "profile_version_id": profileID,
            "ineligible_reasons": reasons,
        ]) { $1 })
    }

    // MARK: Signed bundle

    private static let signer: Curve25519.Signing.PrivateKey = {
        let hex = Array("9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60")
        return try! .init(rawRepresentation: Data(stride(from: 0, to: 64, by: 2).map { UInt8(String(hex[$0...$0 + 1]), radix: 16)! }))
    }()

    static var signingKeys: String { text(["keys": ["cap-000000-00": hex(signer.publicKey.rawRepresentation)]]) }

    private static func hex(_ data: some Sequence<UInt8>) -> String { data.map { String(format: "%02x", $0) }.joined() }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    private static func envelope(_ object: [String: Any]) -> [String: String] {
        let payload = canonical(object), type = object["artifact_type"] as! String
        let signature = try! signer.signature(for: Data("egvox-capture-signature-v1\n\(type)\ncap-000000-00\n".utf8) + payload)
        return ["schema_version": "1.0", "artifact_type": type, "alg": "Ed25519", "key_id": "cap-000000-00", "payload": base64URL(payload),
                "sha256": hex(SHA256.hash(data: payload)), "signature": base64URL(signature)]
    }

    // MARK: Guidance. Every value is synthetic and says nothing about OD-C1.

    private static let model = "synthetic model"
    private static let modelHash = hex(SHA256.hash(data: Data(model.utf8)))
    private static let modelPath = "/storage/v1/object/sign/capture-models/test"
    private static let modelBundleID = "00000000-0000-4000-8000-000000000020"
    private static let reportID = "00000000-0000-4000-8000-000000000021"

    private static var detection: [String: Any] {
        // Long enough for a slow test machine.
        let times: [String: Any] = ["grace_ms": 300, "missing_threshold_ms": 1000, "recovery_ms": 500]
        return [
            "enabled": true, "model_version_id": modelBundleID, "evaluation_report_id": reportID, "sample_hz": 5, "max_result_gap_ms": 3000,
            "required_objects": [times.merging(["key": "towel", "min_confidence_permille": 500]) { $1 }],
            "hands": ["min_hands": 1, "min_confidence_permille": 500, "edge_margin_permille": 20, "near_edge_margin_permille": 60, "visible": times, "framed": times] as [String: Any],
        ]
    }

    private static var modelBundle: [String: String] {
        func entry(_ role: String, _ version: String, _ key: String) -> [String: Any] {
            ["model_version_id": version, "role": role, "platform": "ios", "evaluation_report_id": reportID, "decoder": "boxes_scores_v1",
             "runtime": ["name": "scripted", "min_version": "1.0", "min_os": 17, "accelerators": ["cpu"]] as [String: Any],
             "files": [["name": "main", "format": "mlmodel", "sha256": modelHash, "size_bytes": model.utf8.count] as [String: Any]],
             "input": ["width": 320, "height": 320, "tensor": "uint8", "layout": "nhwc", "channels": "rgb", "resize": "letterbox", "pad_value": 0,
                       "mean_micro": [0, 0, 0], "std_micro": [1, 1, 1]] as [String: Any],
             "classes": [["index": 0, "key": key] as [String: Any]]]
        }
        return envelope([
            "schema_version": "1.0", "artifact_type": "model_bundle_manifest", "bundle_version_id": modelBundleID, "bundle_key": "ui-test", "version": 1,
            "models": [entry("objects", "00000000-0000-4000-8000-000000000022", "towel"), entry("hands", "00000000-0000-4000-8000-000000000023", "hand")],
        ])
    }

    private static let catalogID = "00000000-0000-4000-8000-000000000024"

    private static var catalog: [String: String] {
        func prompt(_ trigger: String, _ priority: String, _ sentence: String) -> [String: Any] {
            ["key": trigger, "trigger": trigger, "priority": priority, "cooldown_key": trigger, "channels": ["voice": true, "visual": true, "haptic": true],
             "text": ["en": sentence, "id": sentence]]
        }
        return envelope(["schema_version": "1.0", "artifact_type": "prompt_catalog", "catalog_version_id": catalogID, "version": 1,
                         "prompts": [prompt("object_missing", "high", "Show the test towel."), prompt("too_dark", "medium", "Add some test light.")]])
    }

    private static var guidance: [String: Any] {
        ["voice_enabled": true, "prompt_catalog_version_id": catalogID, "evaluation_report_id": reportID, "prompts_in_audio_track": false,
         "global_cooldown_ms": 1000, "cooldowns_ms": ["object_missing": 60_000, "too_dark": 60_000]]
    }

    /// The drawn picture is grey enough to count as dark.
    private static var quality: [String: Any] {
        ["enabled": true, "evaluation_report_id": reportID, "sample_hz": 5, "max_result_gap_ms": 3000, "too_bright": NSNull(), "camera_unstable": NSNull(),
         "too_dark": ["luma_max": 120, "pixels_permille": 500, "onset_ms": 500, "clear_ms": 500]]
    }

    static func bundle(tampered: Bool = false, guided: Bool = false, maxVideoBytes: Int = 1_900_000_000) -> String {
        let prompts: Any = guided ? catalog : NSNull()
        let models = guided ? [modelBundle] : []
        let profile = envelope([
            "schema_version": "1.0", "artifact_type": "capture_profile", "profile_version_id": profileID, "profile_key": "ui-test", "version": 1,
            "video": ["min_width": 640, "min_height": 360, "orientation": "landscape", "fps": 30, "codec": ["hevc", "h264"], "container": ["mp4", "mov"],
                      "min_duration_ms": 60_000, "max_duration_ms": 120_000, "audio": "off"] as [String: Any],
            "sensors": ["imu": false], "mounting": ["head"], "preflight": [String: Any](),
            "detection": guided ? detection : ["enabled": false, "model_version_id": NSNull(), "evaluation_report_id": NSNull(), "sample_hz": NSNull(), "required_objects": [Any]()] as [String: Any],
            "quality": guided ? quality : NSNull() as Any,
            "guidance": guided ? guidance : ["voice_enabled": false, "prompt_catalog_version_id": NSNull(), "evaluation_report_id": NSNull(), "prompts_in_audio_track": false,
                         "global_cooldown_ms": NSNull(), "cooldowns_ms": [String: Any]()] as [String: Any],
            "upload": ["network": "wifi_only", "chunk_bytes": 6_291_456] as [String: Any],
        ])
        let content = Data("{}".utf8), hash = hex(SHA256.hash(data: content))
        var manifest = envelope([
            "schema_version": "1.0", "artifact_type": "task_bundle_manifest", "task_id": id, "reservation_id": reservationID, "work_order_id": workOrder,
            "binding_version": 1, "device_id": StubServer.deviceID, "issued_at": time(-60), "expires_at": time(7200),
            "specification": ["version_id": specificationID, "sha256": hash], "sop": NSNull(),
            "prompt_catalog": guided ? ["version_id": catalogID, "sha256": catalog["sha256"]!] : NSNull() as Any,
            "models": models.map { ["version_id": modelBundleID, "sha256": $0["sha256"]!] },
            "capture_profile": ["version_id": profileID, "sha256": profile["sha256"]!],
        ])
        if tampered { manifest["signature"] = base64URL(Data(repeating: 1, count: 64)) }
        return text(["manifest": manifest, "capture_profile": profile, "prompt_catalog": prompts, "sop": NSNull(), "models": models, "max_video_bytes": maxVideoBytes,
                     "specification": ["version_id": specificationID, "sha256": hash, "content": base64URL(content)]])
    }
}
