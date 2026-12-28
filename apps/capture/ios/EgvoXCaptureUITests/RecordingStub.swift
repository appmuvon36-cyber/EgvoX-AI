import CryptoKit
import Foundation

/// The recording endpoints and the storage behind them. The hash of what arrives is checked, as on the real server.
struct RecordingStub {
    typealias Answer = (status: Int, body: String, headers: [String: String])

    private struct File {
        let kind: String
        let size: Int
        let sha256: String
        var data = Data()
    }

    private static let id = "00000000-0000-4000-8000-0000000000aa"
    private static let storage = "/storage/v1/upload/resumable"

    private var files: [String: File] = [:]
    private var keys: [String: String] = [:]
    private var client: String?
    private var lastSeq = 0
    private(set) var verified: Set<String> = []

    var isVerified: Bool { verified.count == 2 }

    mutating func answer(_ route: String, _ headers: [String: String], _ body: Data) -> Answer? {
        let input = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
        let path = "POST /api/v1/capture/recordings/\(Self.id)"
        switch route {
        case "GET /api/v1/capture/recordings": return text(200, ["items": client == nil ? [] : [mirror()], "next_cursor": NSNull()])
        case "POST /api/v1/capture/recordings":
            client = input["client_recording_id"] as? String
            return text(201, mirror())
        case "\(path)/events":
            let events = input["events"] as? [[String: Any]] ?? []
            lastSeq = events.last?["seq"] as? Int ?? lastSeq
            return text(200, ["accepted": events.count, "duplicates": 0, "last_seq": lastSeq])
        case "\(path)/upload-session":
            let key = headers["idempotency-key"] ?? ""
            let session = keys[key] ?? UUID().uuidString.lowercased()
            keys[key] = session
            if files[session] == nil {
                files[session] = File(kind: input["kind"] as? String ?? "", size: input["size_bytes"] as? Int ?? 0, sha256: input["sha256"] as? String ?? "")
            }
            return text(201, ["id": session, "status": "created", "expires_at": "2030-01-01T00:00:00.000Z", "upload": [
                "protocol": "tus", "endpoint": "http://localhost:8099\(Self.storage)", "headers": ["x-signature": "test"], "metadata": ["objectName": session],
                "chunk_size": 40_000,
            ] as [String: Any]])
        case "\(path)/complete":
            guard let file = files[input["upload_session_id"] as? String ?? ""] else { return nil }
            let hash = SHA256.hash(data: file.data).map { String(format: "%02x", $0) }.joined()
            guard hash == file.sha256, file.data.count == file.size else {
                return text(422, ["error": ["code": "checksum_mismatch", "message": "", "details": [:] as [String: Any], "request_id": "test"] as [String: Any]])
            }
            verified.insert(file.kind)
            return text(200, mirror())
        case "POST \(Self.storage)":
            let name = (headers["upload-metadata"] ?? "").split(separator: " ").last.flatMap { Data(base64Encoded: String($0)) }.map { String(decoding: $0, as: UTF8.self) } ?? ""
            return (201, "", ["Location": "\(Self.storage)/\(name)"])
        default: break
        }
        let words = route.split(separator: " "), session = String(route.split(separator: "/").last ?? "")
        guard words.count == 2, words[1].hasPrefix(Self.storage), files[session] != nil else { return nil }
        if words[0] == "PATCH" {
            guard headers["upload-offset"] == String(files[session]!.data.count) else { return (409, "", [:]) }
            files[session]!.data += body
        }
        return (words[0] == "PATCH" ? 204 : 200, "", ["Upload-Offset": String(files[session]!.data.count)])
    }

    private func mirror() -> [String: Any] {
        ["id": Self.id, "client_recording_id": client ?? "", "task_id": Self.id, "state": isVerified ? "SERVER_REGISTERED" : "UPLOADING", "sha256_verified": isVerified,
         "pending_uploads": ["video", "sidecar"].filter { !verified.contains($0) }, "last_event_seq": lastSeq, "created_at": "2026-12-28T08:00:00.000Z"]
    }

    private func text(_ status: Int, _ object: [String: Any]) -> Answer {
        (status, String(decoding: try! JSONSerialization.data(withJSONObject: object), as: UTF8.self), [:])
    }
}
