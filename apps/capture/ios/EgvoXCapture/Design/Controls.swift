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
