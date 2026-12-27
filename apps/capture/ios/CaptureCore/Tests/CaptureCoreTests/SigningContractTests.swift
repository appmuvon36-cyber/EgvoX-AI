import XCTest
@testable import CaptureCore

/// Runs the shared C1 vectors. The key in that file is public test material and must never be pinned in the app.
final class SigningContractTests: XCTestCase {
    private struct Vectors: Decodable {
        struct Canonical: Decodable { let name: String; let canonical: String }
        struct Rejected: Decodable { let name: String; let text: String }
        struct RejectedEnvelope: Decodable {
            let name: String
            let expected_type: String
            let error: String
            let envelope: [String: String]
        }
        let canonical_json: [Canonical]
        let rejected_json: [Rejected]
        let test_public_key_id: String
        let test_public_key_hex: String
        let envelopes: [[String: String]]
        let rejected_envelopes: [RejectedEnvelope]
    }

    private func vectors() throws -> Vectors {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<7 { root.deleteLastPathComponent() }
        let file = root.appending(path: "packages/json-schemas/capture/test-vectors/signing.json")
        return try JSONDecoder().decode(Vectors.self, from: Data(contentsOf: file))
    }

    func testCanonicalVectors() throws {
        let vectors = try vectors()
        XCTAssertFalse(vectors.canonical_json.isEmpty || vectors.rejected_json.isEmpty)
        for vector in vectors.canonical_json {
            XCTAssertNoThrow(try CanonicalJSON.parse(Data(vector.canonical.utf8)), vector.name)
        }
        for vector in vectors.rejected_json {
            XCTAssertThrowsError(try CanonicalJSON.parse(Data(vector.text.utf8)), vector.name)
        }
    }

    func testCanonicalValuesAndEdges() throws {
        func parse(_ text: String) throws -> JSONValue { try CanonicalJSON.parse(Data(text.utf8)) }
        XCTAssertEqual(try parse(#"{"a":[-1,true,null],"b":"é\n\u0001\""}"#),
                       .object(["a": .array([.integer(-1), .bool(true), .null]), "b": .string("é\n\u{1}\"")]))
        for text in ["", "{", "[1,]", "[01]", "[-0]", "[-]", "[1]x", #"["\u000a"]"#, #"["\u001F"]"#, #"["\u0041"]"#, "[\"a\nb\"]", #"{"":1}"#,
                     "[-9223372036854775808]"] {
            XCTAssertThrowsError(try parse(text), text)
        }
        XCTAssertNoThrow(try parse(String(repeating: "[", count: 16) + "1" + String(repeating: "]", count: 16)))
        XCTAssertThrowsError(try parse(String(repeating: "[", count: 17) + String(repeating: "]", count: 17)))
        XCTAssertThrowsError(try CanonicalJSON.parse(Data([0x22, 0xFF, 0x22])))
    }

    #if canImport(CryptoKit)
    private func verifier(_ vectors: Vectors) -> SignedArtifactVerifier {
        let hex = Array(vectors.test_public_key_hex)
        let key = Data(stride(from: 0, to: hex.count, by: 2).map { UInt8(String(hex[$0...$0 + 1]), radix: 16)! })
        return SignedArtifactVerifier(trustedKeys: [vectors.test_public_key_id: key])
    }

    private func failure(_ verifier: SignedArtifactVerifier, _ envelope: [String: String],
                         _ kind: SignedArtifactVerifier.Kind) throws -> SignedArtifactVerifier.Failure? {
        let data = try JSONEncoder().encode(envelope)
        do { _ = try verifier.open(data, as: kind); return nil } catch { return error }
    }

    func testSignedEnvelopes() throws {
        let vectors = try vectors()
        XCTAssertFalse(vectors.envelopes.isEmpty)
        for envelope in vectors.envelopes {
            let kind = try XCTUnwrap(SignedArtifactVerifier.Kind(rawValue: XCTUnwrap(envelope["artifact_type"])))
            XCTAssertNil(try failure(verifier(vectors), envelope, kind))
        }
    }

    func testRejectedEnvelopes() throws {
        let vectors = try vectors()
        XCTAssertFalse(vectors.rejected_envelopes.isEmpty)
        for vector in vectors.rejected_envelopes {
            let kind = try XCTUnwrap(SignedArtifactVerifier.Kind(rawValue: vector.expected_type))
            XCTAssertEqual(try failure(verifier(vectors), vector.envelope, kind)?.rawValue, vector.error, vector.name)
        }
    }

    func testNoPinnedKeysMeansNothingOpens() throws {
        let envelope = try XCTUnwrap(vectors().envelopes.first { $0["artifact_type"] == "capture_profile" })
        XCTAssertEqual(try failure(SignedArtifactVerifier(trustedKeys: [:]), envelope, .captureProfile), .untrustedKey)
    }
    #endif
}
