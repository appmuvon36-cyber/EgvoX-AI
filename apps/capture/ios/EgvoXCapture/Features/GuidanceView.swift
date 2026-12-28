import CaptureCore
import SwiftUI

/// Frames around the required objects that are in the picture now (FR-C-43).
struct ObjectBoxes: View {
    let objects: [Guidance.ObjectStatus]
    /// Width by height of the recorded picture, which the live picture shows as a whole in the middle.
    let aspect: Double
    @Environment(LanguageSettings.self) private var text

    var body: some View {
        GeometryReader { geometry in
            let width = min(geometry.size.width, geometry.size.height * aspect), height = width / aspect
            ZStack(alignment: .topLeading) {
                ForEach(objects, id: \.key) { object in
                    if let box = object.box { frame(object, width * (box.right - box.left), height * (box.bottom - box.top)).offset(x: width * box.left, y: height * box.top) }
                }
            }
            .frame(width: width, height: height, alignment: .topLeading)
            .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
        }
        .allowsHitTesting(false)
        // The chips say the same in words.
        .accessibilityHidden(true)
    }

    private func frame(_ object: Guidance.ObjectStatus, _ width: Double, _ height: Double) -> some View {
        Rectangle().strokeBorder(CaptureTokens.Camera.objectVisible, lineWidth: 2)
            .overlay(alignment: .topLeading) {
                Text(text.name(of: object)).textStyle(.label).lineLimit(1)
                    .foregroundStyle(CaptureTokens.Camera.onObjectVisible)
                    .padding(.horizontal, Space.xs)
                    .background(CaptureTokens.Camera.objectVisible)
            }
            .frame(width: max(0, width), height: max(0, height))
    }
}

/// A chip for each required object and for the hands, the ones that need attention first. Colour never stands alone.
struct GuidanceChips: View {
    let view: Guidance.View
    /// How many objects are named.
    let limit: Int
    @Environment(LanguageSettings.self) private var text

    private typealias Colors = CaptureTokens.Camera

    var body: some View {
        let listed = view.listed(limit)
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(text(.advisoryLabel)).textStyle(.label).foregroundStyle(Colors.barTextSecondary)
            WrappingRow(spacing: Space.sm) {
                ForEach(listed.objects.filter { $0.urgency != .visible }, id: \.key, content: chip)
                if let count = view.handCount {
                    if view.handsNearEdge { warning(text(.recordHandsNearEdge)) } else { neutral(text(.recordHandsVisible, String(count)), .show) }
                }
                ForEach(listed.objects.filter { $0.urgency == .visible }, id: \.key, content: chip)
                if listed.more > 0 { neutral(text(.recordObjectsMore, String(listed.more)), .tasks) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func chip(_ object: Guidance.ObjectStatus) -> some View {
        let name = text.name(of: object)
        switch object.urgency {
        case .missing: warning(text(.recordObjectMissing, name))
        case .unsure: neutral(name, .pending)
        case .visible: tag(text(.recordObjectVisible, name), .check, Colors.objectVisible, Colors.onObjectVisible)
        }
    }

    private func warning(_ label: String) -> some View { tag(label, .alert, Colors.alertSurface, Colors.onAlertSurface) }
    private func neutral(_ label: String, _ icon: Icon.Name) -> some View { tag(label, icon, Colors.barSurface, Colors.barText) }

    private func tag(_ label: String, _ icon: Icon.Name, _ surface: Color, _ content: Color) -> some View {
        HStack(spacing: Space.xs) {
            Icon(icon)
            Text(label).textStyle(.bodySmall)
        }
        .foregroundStyle(content)
        .padding(.horizontal, Space.sm)
        .padding(.vertical, Space.xs)
        .background(surface, in: RoundedRectangle(cornerRadius: Space.sm))
        .overlay { RoundedRectangle(cornerRadius: Space.sm).strokeBorder(content.opacity(0.4), lineWidth: 1) }
        .accessibilityElement(children: .combine)
    }
}

/// What the phone noticed and asked for, in one list by time and apart from the facts of the recording: it decides nothing (FR-C-44).
struct AdvisoryCard: View {
    let recording: RecordingRecord
    let staged: StagedRecording
    @Environment(LanguageSettings.self) private var text
    @Environment(\.palette) private var palette

    var body: some View {
        let moments = staged.advisoryMoments
        if !moments.isEmpty {
            Card {
                Text(text(.advisoryNote)).textStyle(.label).foregroundStyle(palette.textPrimary)
                ForEach(Array(moments.enumerated()), id: \.offset) { _, moment in
                    let object = moment.object.map { recording.guidance?.labels[$0]?.text(text.code) ?? $0 }
                    let sentence = moment.prompt.flatMap { recording.sentences?[$0]?.text(text.code) }
                    Text(verbatim: [text.clock(moment.position), object, text(moment.label), sentence].compactMap(\.self).joined(separator: " · ")).textStyle(.bodySmall).foregroundStyle(palette.textSecondary)
                }
            }
        }
    }
}

extension LanguageSettings {
    fileprivate func name(of object: Guidance.ObjectStatus) -> String { object.label?.text(code) ?? object.key }
}
