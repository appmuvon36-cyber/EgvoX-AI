import Foundation

/// Authenticated encryption of one piece of a recording. The label is authenticated, so a piece cannot stand in for another.
public struct PieceCipher: Sendable {
    let overhead: Int
    let seal: @Sendable (_ clear: Data, _ label: Data) throws -> Data
    let open: @Sendable (_ sealed: Data, _ label: Data) throws -> Data
}

#if canImport(CryptoKit)
import CryptoKit

extension PieceCipher {
    /// AES-256-GCM with a random nonce for every piece.
    public static func aesGCM(key: Data) -> PieceCipher {
        let key = SymmetricKey(data: key)
        return PieceCipher(overhead: 28) { clear, label in
            try AES.GCM.seal(clear, using: key, authenticating: label).combined!
        } open: { sealed, label in
            try AES.GCM.open(try AES.GCM.SealedBox(combined: sealed), using: key, authenticating: label)
        }
    }
}
#endif

public enum SealedFileError: Error, Equatable, Sendable {
    /// A piece is missing or was changed.
    case damaged
}

/// An encrypted file of fixed-size pieces: contents are appended while recording and can be read at any position afterwards.
/// No clear copy ever reaches the disk. Used from one thread at a time.
public final class SealedFile {
    static let pieceSize = 65_536

    private let handle: FileHandle
    private let cipher: PieceCipher
    private let label: String
    private var fullPieces = 0
    /// Contents of the last, shorter piece.
    private var tail = Data()

    public var size: Int { fullPieces * Self.pieceSize + tail.count }

    /// Opens what survived of the file, or an empty one. A last piece that was cut off or damaged is left out.
    public init(url: URL, label: String, cipher: PieceCipher) throws {
        if !FileManager.default.fileExists(atPath: url.path) { try Data().write(to: url) }
        handle = try FileHandle(forUpdating: url)
        self.cipher = cipher
        self.label = label
        let stored = Int(try handle.seekToEnd())
        fullPieces = stored / sealedSize
        if stored % sealedSize > cipher.overhead, let last = try? piece(fullPieces, sealed: stored % sealedSize) {
            tail = last
        } else if fullPieces > 0, (try? piece(fullPieces - 1, sealed: sealedSize)) == nil {
            fullPieces -= 1
        }
    }

    deinit { try? handle.close() }

    /// Adds the contents or, when that fails, leaves the file as it was.
    func append(_ data: Data) throws {
        let before = (fullPieces, tail)
        do {
            tail.append(data)
            while tail.count >= Self.pieceSize {
                try write(tail.prefix(Self.pieceSize))
                tail = Data(tail.dropFirst(Self.pieceSize))
                fullPieces += 1
            }
            if !tail.isEmpty { try write(tail) }
        } catch {
            (fullPieces, tail) = before
            try? handle.truncate(atOffset: UInt64(fullPieces * sealedSize))
            if !tail.isEmpty { try? write(tail) }
            throw error
        }
    }

    func truncate(to size: Int) throws {
        guard size < self.size else { return }
        let pieces = size / Self.pieceSize
        let rest = size % Self.pieceSize == 0 ? Data() : try read(pieces * Self.pieceSize, count: size % Self.pieceSize)
        try handle.truncate(atOffset: UInt64(pieces * sealedSize))
        (fullPieces, tail) = (pieces, rest)
        if !rest.isEmpty { try write(rest) }
    }

    func synchronize() throws { try handle.synchronize() }

    /// Contents from `offset`, at most `count` bytes and never beyond the end.
    public func read(_ offset: Int, count: Int) throws -> Data {
        var result = Data()
        let end = min(offset + count, size)
        var position = offset
        while position < end {
            let index = position / Self.pieceSize
            let contents = index == fullPieces ? tail : try piece(index, sealed: sealedSize)
            let start = position % Self.pieceSize
            let part = contents.dropFirst(start).prefix(end - position)
            result.append(part)
            position += part.count
        }
        return result
    }

    private var sealedSize: Int { Self.pieceSize + cipher.overhead }

    private func write(_ clear: Data) throws {
        let sealed = try cipher.seal(Data(clear), name(fullPieces))
        try handle.seek(toOffset: UInt64(fullPieces * sealedSize))
        try handle.write(contentsOf: sealed)
    }

    private func piece(_ index: Int, sealed: Int) throws -> Data {
        try handle.seek(toOffset: UInt64(index * sealedSize))
        guard let data = try handle.read(upToCount: sealed), data.count == sealed, let clear = try? cipher.open(data, name(index)) else {
            throw SealedFileError.damaged
        }
        return clear
    }

    private func name(_ index: Int) -> Data { Data("\(label)/\(index)".utf8) }
}

/// An encrypted, append-only list of entries. Each one is on disk as soon as `append` returns, and reading stops at the
/// first entry that was cut off.
final class SealedLog {
    private let handle: FileHandle
    private let cipher: PieceCipher
    private let label: String
    private(set) var end: UInt64 = 0
    private(set) var count = 0

    init(url: URL, label: String, cipher: PieceCipher) throws {
        if !FileManager.default.fileExists(atPath: url.path) { try Data().write(to: url) }
        handle = try FileHandle(forUpdating: url)
        self.cipher = cipher
        self.label = label
    }

    deinit { try? handle.close() }

    func append(_ entry: Data) throws {
        let sealed = try cipher.seal(entry, name(count))
        do {
            try handle.seek(toOffset: end)
            try handle.write(contentsOf: withUnsafeBytes(of: UInt32(sealed.count).bigEndian) { Data($0) } + sealed)
        } catch {
            try? handle.truncate(atOffset: end)
            throw error
        }
        end += UInt64(4 + sealed.count)
        count += 1
    }

    func rollBack(to mark: (end: UInt64, count: Int)) throws {
        try handle.truncate(atOffset: mark.end)
        (end, count) = mark
    }

    func synchronize() throws { try handle.synchronize() }

    /// Reads all entries from the start. Later calls to `append` continue after the last one that is intact.
    func readAll(_ entry: (Data) throws -> Void) throws {
        (end, count) = (0, 0)
        let stored = try handle.seekToEnd()
        while end + 4 < stored {
            try handle.seek(toOffset: end)
            guard let prefix = try handle.read(upToCount: 4), prefix.count == 4 else { break }
            let length = prefix.reduce(0) { $0 << 8 | Int($1) }
            guard UInt64(length) <= stored - end - 4, let sealed = try handle.read(upToCount: length), sealed.count == length,
                  let clear = try? cipher.open(sealed, name(count)) else { break }
            try entry(clear)
            end += UInt64(4 + length)
            count += 1
        }
        try handle.truncate(atOffset: end)
    }

    private func name(_ index: Int) -> Data { Data("\(label)/\(index)".utf8) }
}
