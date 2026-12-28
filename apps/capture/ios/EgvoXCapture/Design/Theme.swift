import SwiftUI

extension EnvironmentValues {
    /// Token palette for the current color scheme.
    var palette: CaptureTokens.Palette { CaptureTokens.palette(for: colorScheme) }
}

typealias Space = CaptureTokens.Space

/// Type scale from the design tokens, scaled with the user's text size.
struct TextStyle {
    let size: CGFloat
    let lineHeight: CGFloat
    let weight: Font.Weight
    let reference: Font.TextStyle

    private typealias Scale = CaptureTokens.TypeScale
    static let caption = TextStyle(size: Scale.captionSize, lineHeight: Scale.captionLineHeight, weight: Scale.captionWeight, reference: .caption)
    static let label = TextStyle(size: Scale.labelSize, lineHeight: Scale.labelLineHeight, weight: Scale.labelWeight, reference: .subheadline)
    static let bodySmall = TextStyle(size: Scale.bodySmallSize, lineHeight: Scale.bodySmallLineHeight, weight: Scale.bodySmallWeight, reference: .subheadline)
    static let body = TextStyle(size: Scale.bodySize, lineHeight: Scale.bodyLineHeight, weight: Scale.bodyWeight, reference: .body)
    static let bodyStrong = TextStyle(size: Scale.bodyStrongSize, lineHeight: Scale.bodyStrongLineHeight, weight: Scale.bodyStrongWeight, reference: .body)
    static let title = TextStyle(size: Scale.titleSize, lineHeight: Scale.titleLineHeight, weight: Scale.titleWeight, reference: .title3)
    static let headline = TextStyle(size: Scale.headlineSize, lineHeight: Scale.headlineLineHeight, weight: Scale.headlineWeight, reference: .title2)
}

private struct TextStyleModifier: ViewModifier {
    @ScaledMetric private var leading: CGFloat
    @Environment(\.legibilityWeight) private var legibilityWeight
    private let style: TextStyle

    init(_ style: TextStyle) {
        // Inter's natural line height is about 1.2 × its size.
        _leading = ScaledMetric(wrappedValue: max(0, style.lineHeight - style.size * 1.2), relativeTo: style.reference)
        self.style = style
    }

    func body(content: Content) -> some View {
        content.font(.custom(fontName, size: style.size, relativeTo: style.reference)).lineSpacing(leading)
    }

    private var fontName: String {
        if legibilityWeight == .bold { return "Inter-Bold" }
        return switch style.weight {
        case .bold: "Inter-Bold"
        case .semibold: "Inter-SemiBold"
        case .medium: "Inter-Medium"
        default: "Inter-Regular"
        }
    }
}

extension View {
    func textStyle(_ style: TextStyle) -> some View { modifier(TextStyleModifier(style)) }
}

/// Line icons from the asset catalog, the same set as the Web PWA.
struct Icon: View {
    enum Name: String {
        case home = "house", tasks = "list-checks", record = "video", production = "layers", earnings = "wallet"
        case show = "eye", hide = "eye-off", account = "user-round", close = "x", alert = "triangle-alert"
        case phone = "smartphone", external = "external-link"
        case pending = "clock", upload, pause, success = "circle-check"
        case voiceOn = "volume-2", voiceOff = "volume-x"
        case back = "chevron-left", expand = "chevron-down", check, unchecked = "square", checked = "square-check"
    }

    @ScaledMetric(relativeTo: .body) private var size = CaptureTokens.Size.icon
    private let name: Name

    init(_ name: Name) { self.name = name }

    var body: some View {
        Image(name.rawValue).resizable().scaledToFit().frame(width: size, height: size).accessibilityHidden(true)
    }
}

struct BrandGradientView: View {
    var body: some View {
        LinearGradient(stops: CaptureTokens.BrandGradient.stops, startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}
