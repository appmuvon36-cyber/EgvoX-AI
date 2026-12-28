import Foundation

/// A running SHA-256.
public protocol ContentHash {
    mutating func update(_ data: Data)
    /// Lower-case hexadecimal digits.
    func hex() -> String
}

/// The cryptography of one recording.
public struct RecordingCrypto: Sendable {
    let cipher: PieceCipher
    let makeHash: @Sendable () -> any ContentHash
}

#if canImport(CryptoKit)
import CryptoKit

extension RecordingCrypto {
    private struct Hash: ContentHash {
        private var hash = SHA256()
        mutating func update(_ data: Data) { hash.update(data: data) }
        func hex() -> String { hash.finalize().map { String(format: "%02x", $0) }.joined() }
    }

    static let makeHash: @Sendable () -> any ContentHash = { Hash() }
    public init(key: Data) { self.init(cipher: .aesGCM(key: key), makeHash: Self.makeHash) }
    public static func newKey() -> Data { SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) } }
}
#endif

/// The files of one recording, in a folder of their own. All contents are encrypted.
public struct RecordingFiles: Sendable {
    let folder: URL
    let id: UUID
    let crypto: RecordingCrypto

    public init(folder: URL, record: RecordingRecord, crypto: RecordingCrypto) {
        self.folder = folder
        id = record.id
        self.crypto = crypto
    }

    init(folder: URL, id: UUID, crypto: RecordingCrypto) {
        self.folder = folder
        self.id = id
        self.crypto = crypto
    }

    public func openVideo() throws -> SealedFile {
        try SealedFile(url: folder.appending(path: "video"), label: "\(id.wire)/video", cipher: crypto.cipher)
    }

    func openSidecar(_ name: String = "sidecar") throws -> SealedLog {
        try SealedLog(url: folder.appending(path: name), label: "\(id.wire)/sidecar", cipher: crypto.cipher)
    }

    func openJournal() throws -> SealedLog {
        try SealedLog(url: folder.appending(path: "journal"), label: "\(id.wire)/journal", cipher: crypto.cipher)
    }

    /// Storage set aside while recording, so that a full phone can still finish the file.
    var reserve: URL { folder.appending(path: "reserve") }
}

/// What has to be known besides the media itself to finish a recording, also after the app was closed.
enum JournalEntry: Codable {
    case start(at: Date, frameDuration: Int64)
    case format(VideoFormat)
    case frames(FrameGroup)
    case event(RecordingEvent)
}
