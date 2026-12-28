import Foundation

/// The encoder's description of the video track. `configuration` is the contents of the `avcC` or `hvcC` box.
public struct VideoFormat: Codable, Equatable, Sendable {
    public let codec: DeviceRegistration.VideoMode.Codec
    public let width: Int
    public let height: Int
    public let configuration: Data

    public init(codec: DeviceRegistration.VideoMode.Codec, width: Int, height: Int, configuration: Data) {
        self.codec = codec
        self.width = width
        self.height = height
        self.configuration = configuration
    }
}

/// Consecutive frames that are stored together, in one `mdat` box.
struct FrameGroup: Codable, Equatable {
    /// Index into the list of formats. The encoder may describe the video anew after an interruption.
    let format: Int
    var sizes: [Int] = []
    /// Microseconds.
    var times: [Int64] = []
    /// Positions of key frames in this group.
    var keys: [Int] = []

    var storedSize: Int { MP4.boxHeader + sizes.reduce(0, +) }
}

/// A plain MP4 file with one video track. The media comes first and is only ever appended to; the index follows at the end
/// (ISO/IEC 14496-12). AVFoundation's own writers need a clear file on disk, and lose more when the app is closed.
enum MP4 {
    static let boxHeader = 8
    private static let timescale: UInt32 = 1_000_000

    static let start = box("ftyp", Data("mp42".utf8), u32(0), Data("mp42isom".utf8))

    static func mediaHeader(_ group: FrameGroup) -> Data { u32(UInt32(group.storedSize)) + Data("mdat".utf8) }

    /// At least as large as `index` for this many frames and groups.
    static func indexLimit(frames: Int, groups: Int, formats: [VideoFormat]) -> Int {
        1024 + frames * frameIndex + groups * groupIndex + formats.reduce(0) { $0 + 128 + $1.configuration.count }
    }

    static let frameIndex = 16, groupIndex = 20

    static func index(formats: [VideoFormat], groups: [FrameGroup], frameDuration: Int64) -> Data {
        let times = groups.flatMap(\.times)
        let duration = UInt64(times.last.map { $0 + frameDuration } ?? 0)
        let (width, height) = (formats.first?.width ?? 0, formats.first?.height ?? 0)

        var matrix = Data()
        for value: UInt32 in [0x10000, 0, 0, 0, 0x10000, 0, 0, 0, 0x4000_0000] { matrix += u32(value) }
        let noDates = u64(0) + u64(0)
        let movie = full("mvhd", version: 1, noDates, u32(timescale), u64(duration), u32(0x10000), u16(0x100), Data(count: 10), matrix,
                         Data(count: 24), u32(2))
        let track = full("tkhd", version: 1, flags: 3, noDates, u32(1), u32(0), u64(duration), Data(count: 16), matrix,
                         u32(UInt32(width) << 16), u32(UInt32(height) << 16))
        let media = full("mdhd", version: 1, noDates, u32(timescale), u64(duration), u16(0x55C4), u16(0))
        let handler = full("hdlr", u32(0), Data("vide".utf8), Data(count: 12), Data("EgvoX Capture\0".utf8))
        let source = box("dinf", full("dref", u32(1), full("url ", flags: 1)))
        let information = box("minf", full("vmhd", flags: 1, Data(count: 8)), source, samples(formats, groups, times, frameDuration))
        return box("moov", movie, box("trak", track, box("mdia", media, handler, information)))
    }

    private static func samples(_ formats: [VideoFormat], _ groups: [FrameGroup], _ times: [Int64], _ frameDuration: Int64) -> Data {
        var durations: [(count: UInt32, value: UInt32)] = []
        for (index, time) in times.enumerated() {
            let value = UInt32(index + 1 < times.count ? times[index + 1] - time : frameDuration)
            if durations.last?.value == value { durations[durations.count - 1].count += 1 } else { durations.append((1, value)) }
        }
        var layout: [(first: UInt32, samples: UInt32, format: UInt32)] = []
        var offsets = Data(), sizes = Data(), keys = Data()
        var position = start.count, frame = 0
        for (index, group) in groups.enumerated() {
            let entry = (first: UInt32(index + 1), samples: UInt32(group.sizes.count), format: UInt32(group.format + 1))
            if layout.last.map({ $0.samples != entry.samples || $0.format != entry.format }) ?? true { layout.append(entry) }
            offsets += u64(UInt64(position + boxHeader))
            position += group.storedSize
            for size in group.sizes { sizes += u32(UInt32(size)) }
            for key in group.keys { keys += u32(UInt32(frame + key + 1)) }
            frame += group.sizes.count
        }
        var tables = Data()
        tables += full("stsd", u32(UInt32(formats.count)), join(formats.map(description)))
        tables += full("stts", u32(UInt32(durations.count)), join(durations.map { join([u32($0.count), u32($0.value)]) }))
        tables += full("stss", u32(UInt32(keys.count / 4)), keys)
        tables += full("stsc", u32(UInt32(layout.count)), join(layout.map { join([u32($0.first), u32($0.samples), u32($0.format)]) }))
        tables += full("stsz", u32(0), u32(UInt32(times.count)), sizes)
        tables += full("co64", u32(UInt32(groups.count)), offsets)
        return box("stbl", tables)
    }

    private static func description(_ format: VideoFormat) -> Data {
        let entry = join([
            Data(count: 6), u16(1), Data(count: 16), u16(UInt16(format.width)), u16(UInt16(format.height)), u32(0x48_0000), u32(0x48_0000), u32(0), u16(1),
            Data(count: 32), u16(0x18), u16(0xFFFF),
        ])
        return switch format.codec {
        case .hevc: box("hvc1", entry, box("hvcC", format.configuration))
        case .h264: box("avc1", entry, box("avcC", format.configuration))
        }
    }

    // Lists of `Data` joined with `+` take the compiler seconds each.
    private static func join(_ parts: [Data]) -> Data { parts.reduce(into: Data()) { $0.append($1) } }

    private static func box(_ type: String, _ contents: Data...) -> Data {
        let size = contents.reduce(boxHeader) { $0 + $1.count }
        return join([u32(UInt32(size)), Data(type.utf8)] + contents)
    }

    private static func full(_ type: String, version: UInt8 = 0, flags: UInt32 = 0, _ contents: Data...) -> Data {
        box(type, join([u32(UInt32(version) << 24 | flags)] + contents))
    }

    private static func u16(_ value: UInt16) -> Data { withUnsafeBytes(of: value.bigEndian) { Data($0) } }
    private static func u32(_ value: UInt32) -> Data { withUnsafeBytes(of: value.bigEndian) { Data($0) } }
    private static func u64(_ value: UInt64) -> Data { withUnsafeBytes(of: value.bigEndian) { Data($0) } }
}
