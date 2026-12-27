import Foundation

/// The contract's timestamp format: UTC, millisecond precision, literal `Z`.
enum UTCTimestamp {
    private static let style = Date.ISO8601FormatStyle(includingFractionalSeconds: true)

    static func string(from date: Date) -> String { date.formatted(style) }
    static func date(from text: String) -> Date? { try? style.parse(text) }
}
