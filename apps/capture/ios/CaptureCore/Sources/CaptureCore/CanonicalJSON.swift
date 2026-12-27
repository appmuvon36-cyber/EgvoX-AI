import Foundation

public enum JSONValue: Equatable, Sendable {
    case null
    case bool(Bool)
    case integer(Int64)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])
}

/// Strict reader for the canonical JSON of the Capture contract (packages/json-schemas/capture).
/// It accepts exactly one spelling of each document, so nothing has to be re-serialized to check it.
public struct CanonicalJSON {
    public struct NotCanonical: Error, Equatable {}

    static let maxBytes = 1_048_576
    static let maxDepth = 16
    static let maxInteger: Int64 = 9_007_199_254_740_991

    private let bytes: [UInt8]
    private var position = 0

    public static func parse(_ data: Data) throws -> JSONValue {
        guard data.count <= maxBytes, String(data: data, encoding: .utf8) != nil else { throw NotCanonical() }
        var reader = CanonicalJSON(bytes: [UInt8](data))
        let value = try reader.value(depth: 1)
        guard reader.position == reader.bytes.count else { throw NotCanonical() }
        return value
    }

    private init(bytes: [UInt8]) { self.bytes = bytes }

    private var next: UInt8? { position < bytes.count ? bytes[position] : nil }

    private mutating func accept(_ character: Character) -> Bool {
        guard next == character.asciiValue else { return false }
        position += 1
        return true
    }

    private mutating func expect(_ text: String) throws {
        for character in text where !accept(character) { throw NotCanonical() }
    }

    private mutating func value(depth: Int) throws -> JSONValue {
        guard let first = next else { throw NotCanonical() }
        switch Character(UnicodeScalar(first)) {
        case "{": return .object(try object(depth: depth))
        case "[": return .array(try array(depth: depth))
        case "\"": return .string(try string())
        case "t": try expect("true"); return .bool(true)
        case "f": try expect("false"); return .bool(false)
        case "n": try expect("null"); return .null
        default: return .integer(try integer())
        }
    }

    private mutating func object(depth: Int) throws -> [String: JSONValue] {
        guard depth <= Self.maxDepth else { throw NotCanonical() }
        try expect("{")
        var members: [String: JSONValue] = [:]
        if accept("}") { return members }
        var previous = ""
        repeat {
            let key = try string()
            // Strictly ascending keys rule out duplicates. Keys are ASCII, so byte order is string order.
            guard Self.isKey(key), previous.utf8.lexicographicallyPrecedes(key.utf8) else { throw NotCanonical() }
            previous = key
            try expect(":")
            members[key] = try value(depth: depth + 1)
        } while accept(",")
        try expect("}")
        return members
    }

    private static func isKey(_ key: String) -> Bool {
        guard (1...64).contains(key.utf8.count), let first = key.utf8.first, (0x61...0x7A).contains(first) else { return false }
        return key.utf8.allSatisfy { (0x61...0x7A).contains($0) || (0x30...0x39).contains($0) || $0 == 0x5F }
    }

    private mutating func array(depth: Int) throws -> [JSONValue] {
        guard depth <= Self.maxDepth else { throw NotCanonical() }
        try expect("[")
        var items: [JSONValue] = []
        if accept("]") { return items }
        repeat { items.append(try value(depth: depth + 1)) } while accept(",")
        try expect("]")
        return items
    }

    private mutating func integer() throws -> Int64 {
        let start = position
        _ = accept("-")
        let digits = position
        while let byte = next, (0x30...0x39).contains(byte) { position += 1 }
        let text = String(decoding: bytes[start..<position], as: UTF8.self)
        guard let number = Int64(text), (-Self.maxInteger...Self.maxInteger).contains(number) else { throw NotCanonical() }
        // No leading zeros and no negative zero.
        guard bytes[digits] != 0x30 || text == "0" else { throw NotCanonical() }
        return number
    }

    private mutating func string() throws -> String {
        try expect("\"")
        var content: [UInt8] = []
        while let byte = next {
            position += 1
            switch byte {
            case 0x22: return String(decoding: content, as: UTF8.self)
            case 0x5C: content.append(try escape())
            case 0..<0x20: throw NotCanonical()
            default: content.append(byte)
            }
        }
        throw NotCanonical()
    }

    private static let shortEscapes: [UInt8: UInt8] = [
        0x22: 0x22, 0x5C: 0x5C, 0x62: 0x08, 0x74: 0x09, 0x6E: 0x0A, 0x66: 0x0C, 0x72: 0x0D,
    ]

    private mutating func escape() throws -> UInt8 {
        guard let kind = next else { throw NotCanonical() }
        position += 1
        if let byte = Self.shortEscapes[kind] { return byte }
        guard kind == 0x75, position + 4 <= bytes.count else { throw NotCanonical() }
        let hex = String(decoding: bytes[position..<position + 4], as: UTF8.self)
        position += 4
        guard hex.hasPrefix("00"), hex.utf8.allSatisfy({ (0x30...0x39).contains($0) || (0x61...0x66).contains($0) }),
              let byte = UInt8(hex, radix: 16), byte < 0x20, !Self.shortEscapes.values.contains(byte) else { throw NotCanonical() }
        return byte
    }
}
