import Foundation

/// Reads `packages/json-schemas/capture/signing-keys.json`, which is bundled with the app: key ID to raw Ed25519 public key.
/// CI refuses a build that holds the public test key. While the file is empty no instructions can be opened, so no task can be recorded.
public enum SigningKeys {
    struct Invalid: Error {}
    private struct File: Decodable { let keys: [String: String] }

    public static func parse(_ file: Data) throws -> [String: Data] {
        try JSONDecoder().decode(File.self, from: file).keys.reduce(into: [:]) { keys, entry in
            guard entry.key.wholeMatch(of: /cap-\d{6}-\d{2}/) != nil, entry.value.wholeMatch(of: /[0-9a-f]{64}/) != nil else { throw Invalid() }
            let digits = Array(entry.value)
            keys[entry.key] = Data(stride(from: 0, to: 64, by: 2).map { UInt8(String(digits[$0...$0 + 1]), radix: 16)! })
        }
    }
}
