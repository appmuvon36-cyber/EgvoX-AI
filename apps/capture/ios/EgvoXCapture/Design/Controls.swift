import SwiftUI

struct CaptureButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, danger }

    let kind: Kind
    @Environment(\.palette) private var palette
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .textStyle(.bodyStrong)
            .multilineTextAlignment(.center)
            .foregroundStyle(foreground)
            .padding(.horizontal, Space.lg)
            .padding(.vertical, Space.sm)
            .frame(maxWidth: .infinity, minHeight: CaptureTokens.Size.primaryButton)
            .background(background, in: shape)
            .overlay { shape.strokeBorder(kind == .primary ? .clear : palette.borderControl, lineWidth: 1) }
            .opacity(configuration.isPressed ? 0.8 : 1)
            .contentShape(shape)
            .animation(reduceMotion ? nil : .easeOut(duration: CaptureTokens.MotionSeconds.micro), value: configuration.isPressed)
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: CaptureTokens.Radius.control) }

    private var foreground: Color {
        guard isEnabled else { return palette.onActionDisabled }
        return switch kind {
        case .primary: palette.onActionPrimary
        case .secondary: palette.textLink
        case .danger: palette.dangerText
        }
    }

    private var background: Color {
        guard kind == .primary else { return palette.surfaceCard }
        return isEnabled ? palette.actionPrimary : palette.actionDisabled
    }
}

extension ButtonStyle where Self == CaptureButtonStyle {
    static var primary: CaptureButtonStyle { .init(kind: .primary) }
    static var secondary: CaptureButtonStyle { .init(kind: .secondary) }
    static var danger: CaptureButtonStyle { .init(kind: .danger) }
}

struct Card<Content: View>: View {
    @Environment(\.palette) private var palette
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) { content }
            .padding(Space.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.surfaceCard, in: RoundedRectangle(cornerRadius: CaptureTokens.Radius.card))
            .overlay {
                RoundedRectangle(cornerRadius: CaptureTokens.Radius.card).strokeBorder(palette.borderSubtle, lineWidth: 1)
            }
    }
}

/// An inline problem, stated in text with an icon so that color is never the only signal.
struct ErrorNotice: View {
    let message: ErrorMessage
    @Environment(\.palette) private var palette
    @Environment(LanguageSettings.self) private var text

    var body: some View {
        HStack(alignment: .top, spacing: Space.sm) {
            Icon(.alert)
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(message.title(text)).textStyle(.label)
                if let body = message.body(text) { Text(body).textStyle(.bodySmall) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(palette.dangerText)
        .padding(Space.md)
        .background(palette.dangerSurface, in: RoundedRectangle(cornerRadius: CaptureTokens.Radius.control))
        .overlay { RoundedRectangle(cornerRadius: CaptureTokens.Radius.control).strokeBorder(palette.dangerBorder, lineWidth: 1) }
        .accessibilityElement(children: .combine)
    }
}

/// A labelled progress line. It stays invisible for the first 300 ms so that fast responses do not flicker.
struct ProgressLabel: View {
    let key: CaptureStringKey
    @State private var isVisible = false
    @Environment(\.palette) private var palette
    @Environment(LanguageSettings.self) private var text

    var body: some View {
        HStack(spacing: Space.sm) {
            ProgressView().tint(palette.textSecondary)
            Text(text(key)).textStyle(.bodySmall).foregroundStyle(palette.textSecondary)
        }
        .opacity(isVisible ? 1 : 0)
        .accessibilityElement(children: .combine)
        .task {
            try? await Task.sleep(for: .milliseconds(300))
            isVisible = true
        }
    }
}

/// A full-screen state with an optional action.
struct StatusScreen<Actions: View>: View {
    let icon: Icon.Name
    let title: String
    let message: String?
    @ViewBuilder let actions: Actions
    @Environment(\.palette) private var palette

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: Space.lg) {
                    Icon(icon).foregroundStyle(palette.textSecondary)
                    VStack(spacing: Space.sm) {
                        Text(title).textStyle(.title).foregroundStyle(palette.textPrimary).accessibilityAddTraits(.isHeader)
                        if let message { Text(message).textStyle(.body).foregroundStyle(palette.textSecondary) }
                    }
                    .multilineTextAlignment(.center)
                    actions
                }
                .frame(maxWidth: 480)
                .padding(Space.lg)
                .frame(maxWidth: .infinity, minHeight: geometry.size.height)
            }
        }
        .background(palette.surfaceBase)
    }
}

/// A neutral or cautionary message with a title.
struct Notice: View {
    enum Kind { case information, warning }

    let kind: Kind
    let title: String?
    let message: String
    @Environment(\.palette) private var palette

    var body: some View {
        HStack(alignment: .top, spacing: Space.sm) {
            Icon(kind == .warning ? .alert : .pending)
            VStack(alignment: .leading, spacing: Space.xs) {
                if let title { Text(title).textStyle(.label) }
                Text(message).textStyle(.bodySmall)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(kind == .warning ? palette.warningText : palette.infoText)
        .padding(Space.md)
        .background(kind == .warning ? palette.warningSurface : palette.infoSurface, in: shape)
        .overlay { shape.strokeBorder(kind == .warning ? palette.warningBorder : palette.infoBorder, lineWidth: 1) }
        .accessibilityElement(children: .combine)
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: CaptureTokens.Radius.control) }
}

/// A screen with a header, scrolling content and actions. The actions stay at the bottom, except at large text sizes, where
/// they follow the content so that they do not cover it.
struct ActionScreen<Content: View, Actions: View>: View {
    let title: CaptureStringKey
    let onBack: (() -> Void)?
    @ViewBuilder let content: Content
    @ViewBuilder let actions: Actions
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var heightClass

    var body: some View {
        VStack(spacing: 0) {
            ScreenHeader(title: title, onBack: onBack) {}
            ScrollView {
                VStack(alignment: .leading, spacing: Space.md) {
                    content
                    if typeSize.isAccessibilitySize { VStack(spacing: Space.sm) { actions } }
                }
                .padding(Space.lg)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !typeSize.isAccessibilitySize {
                let layout = heightClass == .compact ? AnyLayout(HStackLayout(spacing: Space.md)) : AnyLayout(VStackLayout(spacing: Space.sm))
                layout { actions }
                    .padding(.horizontal, Space.lg)
                    .padding(.vertical, Space.md)
                    .frame(maxWidth: .infinity)
                    .background(palette.surfaceCard.ignoresSafeArea(edges: .bottom))
            }
        }
        .background(palette.surfaceBase)
        .accessibilityAction(.escape) { onBack?() }
    }
}

/// A label and its value or state side by side, or one above the other at large text sizes.
struct ValueRow<Value: View>: View {
    let label: String
    @ViewBuilder let value: Value
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.xs)) : AnyLayout(HStackLayout(spacing: Space.md))
        layout {
            Text(label).textStyle(.body).foregroundStyle(palette.textPrimary).frame(maxWidth: .infinity, alignment: .leading)
            value
        }
        .frame(minHeight: CaptureTokens.Size.touchTarget)
        .accessibilityElement(children: .combine)
    }
}

struct Checkbox: ToggleStyle {
    @Environment(\.palette) private var palette

    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(alignment: .top, spacing: Space.md) {
                Icon(configuration.isOn ? .checked : .unchecked).foregroundStyle(configuration.isOn ? palette.textLink : palette.textSecondary)
                configuration.label.textStyle(.body).foregroundStyle(palette.textPrimary).multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: CaptureTokens.Size.touchTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Places views next to each other and continues on the next line when they do not fit. The views keep their identity while
/// the text size changes, unlike in `ViewThatFits`.
struct WrappingRow: Layout {
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let frames = frames(subviews, width: proposal.width ?? .infinity)
        return CGSize(width: frames.map(\.maxX).max() ?? 0, height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, frames(subviews, width: bounds.width)) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }

    private func frames(_ views: Subviews, width: CGFloat) -> [CGRect] {
        var origin = CGPoint.zero, lineHeight: CGFloat = 0
        return views.map { view in
            var size = view.sizeThatFits(.unspecified)
            if size.width > width { size = view.sizeThatFits(ProposedViewSize(width: width, height: nil)) }
            if origin.x > 0, origin.x + size.width > width {
                origin = CGPoint(x: 0, y: origin.y + lineHeight + spacing)
                lineHeight = 0
            }
            defer { origin.x += size.width + spacing }
            lineHeight = max(lineHeight, size.height)
            return CGRect(origin: origin, size: size)
        }
    }
}
