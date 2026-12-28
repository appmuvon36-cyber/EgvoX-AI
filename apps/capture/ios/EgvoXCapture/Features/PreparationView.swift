import AVFoundation
import CaptureCore
import SwiftUI

/// Verifies the signed instructions, then compares this phone with them.
struct PhoneCheckView: View {
    let flow: TaskFlow
    let onChooseTask: () -> Void
    @AppStorage("headstrap-tutorial-seen") private var tutorialSeen = false
    @State private var showsPhones = false
    @Environment(AppModel.self) private var model
    @Environment(LanguageSettings.self) private var text

    var body: some View {
        if showsPhones { PhonesView { showsPhones = false } } else { check }
    }

    private var check: some View {
        let result = flow.bundle.map { Compatibility(profile: $0.profile, capabilities: DeviceProfile.capabilities) }
        return ActionScreen(title: .compatTitle, onBack: { flow.step = .detail }) {
            if let result, let profile = flow.bundle?.profile {
                Card {
                    ForEach(result.results, id: \.item) { check in
                        ValueRow(label: "\(text(check.item.label)): \(value(check.item, profile))") {
                            StateBadge(key: check.passes ? .compatPass : .compatFail, kind: check.passes ? .good : .bad)
                        }
                    }
                }
                if result.passes { Paragraph(text(.compatOk)) } else { Notice(kind: .warning, title: nil, message: text(.compatBlocked)) }
                if !result.passes, model.listing != .unavailable {
                    Button(text(.phonesAction)) { showsPhones = true }.buttonStyle(.secondary)
                }
            } else if let error = flow.error {
                ErrorNotice(message: error)
            } else {
                ProgressLabel(key: .taskBundleProgress)
            }
        } actions: {
            if let result {
                if result.passes {
                    Button(text(.actionContinue)) { next() }.buttonStyle(.primary)
                } else {
                    Button(text(.recordNoTaskAction), action: onChooseTask).buttonStyle(.primary)
                    ReleaseButton(flow: flow)
                }
            } else if flow.error != nil {
                Button(text(.actionRetry)) { Task { await flow.loadBundle(model) } }.buttonStyle(.primary)
            }
        }
        .task { await flow.loadBundle(model) }
    }

    private func next() {
        let isHeadstrap = flow.bundle?.profile.mounting.contains(.head) == true
        flow.step = isHeadstrap && !tutorialSeen ? .mounting : .permissions
    }

    private func value(_ item: Compatibility.Item, _ profile: CaptureProfile) -> String {
        switch item {
        case .camera: "\(profile.minWidth) × \(profile.minHeight)"
        case .frameRate: "\(profile.fps) fps"
        case .codec: profile.codecs.map { $0 == .hevc ? "HEVC" : "H.264" }.joined(separator: ", ")
        case .motionSensor: "IMU"
        }
    }
}

private extension Compatibility.Item {
    var label: CaptureStringKey {
        switch self {
        case .camera: .compatCamera
        case .frameRate: .compatFps
        case .codec: .compatCodec
        case .motionSensor: .compatSensor
        }
    }
}

struct StateBadge: View {
    enum Kind { case good, bad, neutral }

    let key: CaptureStringKey
    let kind: Kind
    @Environment(LanguageSettings.self) private var text
    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: Space.xs) {
            if kind != .neutral { Icon(kind == .good ? .check : .alert) }
            Text(text(key)).textStyle(.label)
        }
        .foregroundStyle(kind == .good ? palette.successText : kind == .bad ? palette.dangerText : palette.textSecondary)
    }
}

struct HeadstrapView: View {
    let flow: TaskFlow
    @State private var index = 0
    @AppStorage("headstrap-tutorial-seen") private var tutorialSeen = false
    @Environment(LanguageSettings.self) private var text
    @Environment(\.palette) private var palette

    private static let steps: [(title: CaptureStringKey, body: CaptureStringKey)] = [
        (.headstrapStep1Title, .headstrapStep1Body), (.headstrapStep2Title, .headstrapStep2Body), (.headstrapStep3Title, .headstrapStep3Body),
    ]

    var body: some View {
        ActionScreen(title: .headstrapTitle, onBack: { if index > 0 { index -= 1 } else { flow.step = .phoneCheck } }) {
            Text(text(.headstrapStepProgress, String(index + 1), String(Self.steps.count))).textStyle(.label).foregroundStyle(palette.textSecondary)
            Card {
                SectionTitle(Self.steps[index].title)
                Paragraph(text(Self.steps[index].body))
            }
        } actions: {
            Button(text(.actionContinue)) { if index + 1 < Self.steps.count { index += 1 } else { finish() } }.buttonStyle(.primary)
            Button(text(.headstrapSkip), action: finish).buttonStyle(.secondary)
        }
        .onChange(of: index) { AccessibilityNotification.ScreenChanged().post() }
    }

    private func finish() {
        tutorialSeen = true
        flow.step = .permissions
    }
}

/// Explains each permission before the system asks. "Not now" leads to the checklist, which then shows what is missing.
struct PermissionsView: View {
    let flow: TaskFlow
    @State private var media: AVMediaType?
    @Environment(LanguageSettings.self) private var text

    var body: some View {
        let isVideo = media != .audio
        ActionScreen(title: .preflightPermission, onBack: { flow.step = .phoneCheck }) {
            if media != nil {
                Card {
                    SectionTitle(isVideo ? .permissionCameraTitle : .permissionMicrophoneTitle)
                    Paragraph(text(isVideo ? .permissionCameraBody : .permissionMicrophoneBody))
                }
            }
        } actions: {
            if let media {
                Button(text(isVideo ? .permissionCameraAction : .permissionMicrophoneAction)) {
                    Task {
                        _ = await AVCaptureDevice.requestAccess(for: media)
                        next()
                    }
                }
                .buttonStyle(.primary)
                Button(text(.actionNotNow)) { flow.step = .preflight }.buttonStyle(.secondary)
            }
        }
        .onAppear(perform: next)
    }

    /// The microphone is asked for only when the profile records audio.
    private func next() {
        let needed: [AVMediaType] = flow.bundle?.profile.recordsAudio == true ? [.video, .audio] : [.video]
        media = needed.first { PhoneState.access($0) == .undecided }
        if media == nil { flow.step = .preflight }
    }
}

/// The checklist before recording, with the live picture and an optional test.
struct PreflightView: View {
    let flow: TaskFlow
    let onChooseTask: () -> Void
    @Bindable var recorder: Recorder
    @State private var showsPhones = false
    @State private var network: CaptureStringKey?
    @Environment(\.openURL) private var openURL
    @Environment(AppModel.self) private var model
    @Environment(LanguageSettings.self) private var text
    @Environment(\.palette) private var palette
    @Environment(\.verticalSizeClass) private var heightClass

    var body: some View {
        if showsPhones { PhonesView { showsPhones = false } } else { checklist }
    }

    private var checklist: some View {
        ActionScreen(title: .preflightTitle, onBack: { flow.step = .detail }) {
            if let profile = flow.bundle?.profile {
                let preflight = Preflight(profile: profile, conditions: recorder.conditions)
                if recorder.isExpired { ErrorNotice(message: .text(.errorReservationExpired)) }
                if case .ready(let files, let result) = recorder.test {
                    SealedPlayer(key: result.startedAt, format: result.format, durationMS: result.durationMS) { files }
                } else if let session = recorder.previewSession {
                    CameraPreview(session: session)
                        .overlay { HorizonGrid().stroke(CaptureTokens.Camera.barText.opacity(0.6), lineWidth: 1) }
                        .aspectRatio(profile.aspectRatio, contentMode: .fit)
                        .background(CaptureTokens.Camera.barSurface)
                        .clipShape(RoundedRectangle(cornerRadius: CaptureTokens.Radius.card))
                        .frame(maxWidth: .infinity, maxHeight: heightClass == .compact ? 240 : 480)
                        .accessibilityHidden(true)
                }
                if let reservation = flow.task?.value.summary.reservation {
                    ReservationTimer(expiresAt: reservation.expiresAt) { await flow.load(model, text.code) }
                }
                if !recorder.isTooLarge, recorder.maxDurationMS < profile.maxDurationMS {
                    Notice(kind: .information, title: nil, message: text(.preflightMaxLength, text.length(recorder.maxDurationMS)))
                }
                Card {
                    row(.preflightPermission, nil, preflight.states[.cameraAccess])
                    row(.permissionMicrophoneTitle, nil, preflight.states[.microphoneAccess])
                    row(.preflightStorage, storage(profile), preflight.states[.storage])
                    row(.preflightBattery, recorder.conditions.batteryPercent.map { text.percent($0) }, preflight.states[.battery])
                    row(.preflightTemperature, text(recorder.conditions.thermal.label), preflight.states[.temperature])
                    if let network { row(.preflightNetwork, text(.preflightNetworkInfo, text(network)), .information) }
                }
                if isHeadMounted {
                    Card {
                        SectionTitle(.preflightMounting)
                        Toggle(text(.preflightMountingConfirm), isOn: $recorder.seesHands).toggleStyle(Checkbox())
                    }
                }
                blockers(preflight)
                test
            }
        } actions: {
            if let reason { Notice(kind: .warning, title: nil, message: reason) }
            Button(text(.preflightStart)) { Task { await recorder.startCountdown() } }.buttonStyle(.primary).disabled(reason != nil || recorder.isTesting)
            if recorder.isTooLarge {
                Button(text(.recordNoTaskAction), action: onChooseTask).buttonStyle(.secondary)
                if model.listing != .unavailable { Button(text(.phonesAction)) { showsPhones = true }.buttonStyle(.secondary) }
            }
        }
        .task { for await current in PhoneState.networks() { network = current } }
    }

    private var isHeadMounted: Bool { recorder.profile.mounting.contains(.head) }

    /// The first thing in the way, in the order of the list after what cannot be put right, stated right above the button.
    private var reason: String? {
        if recorder.isTooLarge { return text(.preflightBlockedLength) }
        return recordingBlock ?? (isHeadMounted && !recorder.seesHands ? text(.preflightBlockedMounting) : nil)
    }

    /// What also prevents a test.
    private var recordingBlock: String? {
        let preflight = Preflight(profile: recorder.profile, conditions: recorder.conditions)
        let media = blockedMedia(preflight)
        if !media.isEmpty {
            return media.contains { PhoneState.access($0) == .undecided } ? "\(text(.preflightPermission)): \(text(.preflightStateRequired))" : text(.permissionDeniedBody)
        }
        if preflight.states[.storage] == .blocked { return text(.preflightBlockedStorage, text.bytes(preflight.missingStorageBytes)) }
        if preflight.states[.battery] == .blocked { return text(.preflightBlockedBattery) }
        if preflight.states[.temperature] == .blocked { return text(.preflightBlockedTemperature) }
        if !isSupported { return text(.preflightRecordingUnavailable) }
        return recorder.isCameraMissing ? text(.recordInterruptedCamera) : nil
    }

    /// The recorder writes MP4 without sound. The audio track waits for OD-C6.
    private var isSupported: Bool { !recorder.profile.recordsAudio && recorder.profile.containers.contains(.mp4) }

    @ViewBuilder
    private var test: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            switch recorder.test {
            case .running: ProgressLabel(key: .recordStatusRecording)
            case .saving: ProgressLabel(key: .recordFinalizing)
            case .failed: Notice(kind: .warning, title: nil, message: text(.recordFailedTitle))
            case .none, .ready: EmptyView()
            }
            Button(text(.preflightTest)) { Task { await recorder.runTest() } }.buttonStyle(.secondary).disabled(recordingBlock != nil || recorder.isTesting)
            Text(text(.preflightTestNote)).textStyle(.bodySmall).foregroundStyle(palette.textSecondary)
        }
    }

    @ViewBuilder
    private func row(_ label: CaptureStringKey, _ value: String?, _ state: Preflight.State?) -> some View {
        if let state {
            ValueRow(label: [text(label), value].compactMap(\.self).joined(separator: ": ")) {
                switch state {
                case .ready: StateBadge(key: .preflightStateOk, kind: .good)
                case .blocked: StateBadge(key: .preflightStateRequired, kind: .bad)
                case .information: StateBadge(key: .preflightStateInfo, kind: .neutral)
                }
            }
        }
    }

    private func storage(_ profile: CaptureProfile) -> String {
        let free = text.bytes(recorder.conditions.freeStorageBytes)
        return profile.minFreeStorageBytes.map { text(.preflightStorageValue, free, text.bytes(Int64($0))) } ?? free
    }

    private func blockedMedia(_ preflight: Preflight) -> [AVMediaType] {
        (preflight.states[.cameraAccess] == .blocked ? [.video] : []) + (preflight.states[.microphoneAccess] == .blocked ? [.audio] : [])
    }

    @ViewBuilder
    private func blockers(_ preflight: Preflight) -> some View {
        let blocked = blockedMedia(preflight)
        if let undecided = blocked.first(where: { PhoneState.access($0) == .undecided }) {
            Button(text(undecided == .video ? .permissionCameraAction : .permissionMicrophoneAction)) { flow.step = .permissions }.buttonStyle(.secondary)
        } else if !blocked.isEmpty {
            Button(text(.actionOpenSettings)) { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }.buttonStyle(.secondary)
        }
    }
}

private extension CaptureProfile {
    /// Of the video it asks for, whichever way round the numbers are.
    var aspectRatio: CGFloat {
        let ratio = CGFloat(max(minWidth, minHeight)) / CGFloat(min(minWidth, minHeight))
        return orientation == .landscape ? ratio : 1 / ratio
    }
}

extension PhoneConditions.Thermal {
    var label: CaptureStringKey {
        switch self {
        case .nominal: .preflightTemperatureNormal
        case .fair: .preflightTemperatureFair
        case .serious: .preflightTemperatureSerious
        case .critical: .preflightTemperatureHigh
        }
    }
}

/// Thirds, with the horizon through the middle.
private struct HorizonGrid: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            for part in [1.0 / 3, 0.5, 2.0 / 3] {
                path.move(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * part))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * part))
            }
            for part in [1.0 / 3, 2.0 / 3] {
                path.move(to: CGPoint(x: rect.minX + rect.width * part, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.minX + rect.width * part, y: rect.maxY))
            }
        }
    }
}
