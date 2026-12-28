import AVFoundation
import CallKit
import CaptureCore
import SwiftUI

/// The checklist, the countdown, the recording and what follows it. Leaving this view saves a recording in progress.
struct RecorderView: View {
    let flow: TaskFlow
    let onSent: () -> Void
    let onChooseTask: () -> Void
    @State private var recorder: Recorder?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(AppModel.self) private var model

    var body: some View {
        // Not a Group, which would pass onAppear and onDisappear on to every stage.
        ZStack {
            if let recorder {
                switch recorder.stage {
                case .preparing: PreflightView(flow: flow, onChooseTask: onChooseTask, recorder: recorder)
                case .countdown(let end): CountdownView(recorder: recorder, end: end)
                case .recording: RecordingView(recorder: recorder)
                case .paused(let reason): PausedView(recorder: recorder, reason: reason)
                case .finalizing: ActionScreen(title: .reviewTitle, onBack: nil) { ProgressLabel(key: .recordFinalizing) } actions: {}
                case .finished(let recording):
                    ReviewView(recording: recording, onClose: { flow.step = .detail }, onSent: onSent, onRetake: { recorder.prepareAgain() })
                case .failed: RecordingFailedView(recorder: recorder)
                }
            }
        }
        .onAppear(perform: open)
        .onDisappear {
            AppDelegate.turn(to: .portrait)
            recorder?.close()
            recorder = nil
            model.uploads?.isRecording = false
        }
        .onChange(of: scenePhase) { if scenePhase == .background { recorder?.appLeft(isInCall: CXCallObserver().calls.contains { !$0.hasEnded }) } }
        .onChange(of: recorder?.stage) { old, new in
            if let recorder { AppDelegate.turn(to: recorder.showsCamera ? recorder.profile.orientation : .portrait) }
            model.uploads?.isRecording = recorder?.isBusy ?? false
            if case .finished = new { Task { await model.loadRecordings() } }
            // Announcing a new screen over "Recording started" would cut that off.
            if old != nil, new != .recording { AccessibilityNotification.ScreenChanged().post() }
        }
    }

    private func open() {
        guard recorder == nil, let task = flow.task?.value, let bundle = flow.bundle, let tasks = model.tasks, let library = model.library,
              let reservation = task.summary.usableReservation(on: tasks.deviceID, at: Date()) else {
            if recorder == nil { flow.step = .detail }
            return
        }
        let created = Recorder(task: task, bundle: bundle, reservation: reservation, library: library, detection: model.detection)
        created.open()
        recorder = created
    }
}

struct CountdownView: View {
    let recorder: Recorder
    let end: Date
    @Environment(\.verticalSizeClass) private var heightClass
    @Environment(LanguageSettings.self) private var text
    @Environment(\.palette) private var palette

    var body: some View {
        if heightClass == .compact {
            HStack(spacing: Space.xl) {
                number.frame(maxWidth: .infinity)
                ScrollView {
                    VStack(alignment: .leading, spacing: Space.md) {
                        SectionTitle(.countdownTitle)
                        Paragraph(text(.countdownBody))
                        actions
                    }
                    .padding(.vertical, Space.lg)
                }
                .defaultScrollAnchor(.center)
                .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, Space.lg)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(palette.surfaceBase.ignoresSafeArea())
        } else {
            ActionScreen(title: .countdownTitle, onBack: nil) {
                VStack(spacing: Space.lg) {
                    number
                    Paragraph(text(.countdownBody)).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, Space.xxl)
            } actions: { actions }
        }
    }

    private var number: some View {
        TimelineView(.periodic(from: end.addingTimeInterval(-Double(Recorder.countdownSeconds)), by: 1)) { context in
            let left = max(1, Int(end.timeIntervalSince(context.date).rounded(.up)))
            // Read from arm's length, so it does not follow the text size.
            Text(String(left)).font(.custom("Inter-Bold", fixedSize: 144)).monospacedDigit()
                .foregroundStyle(palette.textPrimary)
                .minimumScaleFactor(0.5)
        }
    }

    @ViewBuilder
    private var actions: some View {
        Button(text(.preflightStart)) { Task { await recorder.skipCountdown() } }.buttonStyle(.primary)
        Button(text(.actionCancel)) { recorder.cancelCountdown() }.buttonStyle(.secondary)
    }
}

/// The live picture with solid bars at the edges. Nothing covers the middle, and the timer and stop are always there.
struct RecordingView: View {
    let recorder: Recorder
    @State private var confirmsStop = false
    @Environment(LanguageSettings.self) private var text
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var heightClass

    private typealias Colors = CaptureTokens.Camera

    var body: some View {
        ZStack {
            Colors.barSurface.ignoresSafeArea()
            if let session = recorder.previewSession { CameraPreview(session: session).ignoresSafeArea().accessibilityHidden(true) }
            if let guidance { ObjectBoxes(objects: guidance.objects, aspect: recorder.aspect).ignoresSafeArea() }
            VStack(spacing: 0) {
                top
                if recorder.alert != nil || recorder.prompt != nil { banner(recorder.alert, recorder.prompt?.prompt.text.text(text.code)) }
                Spacer(minLength: 0)
                bottom
            }
        }
        .alert(text(.recordStopTitle), isPresented: $confirmsStop) {
            Button(text(.recordStopNow), role: .destructive) { stop() }
            Button(text(.recordKeep), role: .cancel) {}
        } message: { Text(stopMessage) }
        // On a container of its own. Otherwise SwiftUI gives the action to every text, which then counts as a control.
        .accessibilityElement(children: .contain)
        .accessibilityAction(.magicTap) { confirmsStop = true }
    }

    private var isLarge: Bool { typeSize > .xxxLarge }

    /// Nil without a model, and while it gives no results.
    private var guidance: Guidance.View? { recorder.guidance.flatMap { $0.outage == nil ? $0 : nil } }

    private var top: some View {
        let layout = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.xs)) : AnyLayout(HStackLayout(spacing: Space.md))
        return layout {
            HStack(spacing: Space.sm) {
                RecordingDot()
                Text(text(.recordStatusRecording)).textStyle(.bodyStrong)
                Text(text.clock(recorder.durationMS)).textStyle(.bodyStrong).monospacedDigit()
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(text(.recordStatusA11y, text.length(recorder.durationMS)))
            .accessibilityAddTraits([.isStaticText, .updatesFrequently])
            // Easier to find by touch: the row itself is only as high as its text.
            .contentShape(.accessibility, Rectangle().inset(by: -Space.lg))
            if !isLarge { Spacer(minLength: 0) }
            Text(recorder.durationMS >= recorder.profile.minDurationMS ? text(.recordMinimumReached)
                : text(.recordTarget, text.clock(recorder.profile.minDurationMS), text.clock(recorder.maxDurationMS)))
                .textStyle(.label)
                .foregroundStyle(Colors.barTextSecondary)
        }
        .foregroundStyle(Colors.barText)
        .padding(Space.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Colors.barSurface.opacity(Colors.barOpacity).ignoresSafeArea(edges: .top))
    }

    private var bottom: some View {
        let layout = heightClass == .compact ? AnyLayout(HStackLayout(spacing: Space.lg)) : AnyLayout(VStackLayout(spacing: Space.md))
        return layout {
            VStack(spacing: Space.xs) {
                if let guidance { GuidanceChips(view: guidance, limit: isLarge || heightClass == .compact ? 2 : 4) } else if !isLarge || recorder.guidance != nil {
                    Text(text(.recordGuidanceOff))
                }
                // Both together would cover the middle of the picture at a large text size. Problems of the phone still show at the top.
                if recorder.guidance == nil || !isLarge { Text(phone.joined(separator: " · ")).multilineTextAlignment(.center) }
                if let isOn = recorder.isVoiceOn { voice(isOn) }
            }
            .textStyle(.bodySmall)
            .foregroundStyle(Colors.barTextSecondary)
            .frame(maxWidth: .infinity)
            StopButton(onStop: stop) { confirmsStop = true }
        }
        .padding(.horizontal, Space.lg)
        .padding(.vertical, heightClass == .compact ? Space.sm : Space.lg)
        .frame(maxWidth: .infinity)
        .background(Colors.barSurface.opacity(Colors.barOpacity).ignoresSafeArea())
    }

    /// Battery, temperature and storage.
    private var phone: [String] {
        let conditions = recorder.conditions
        return [conditions.batteryPercent.map { "\(text(.preflightBattery)) \(text.percent($0))" }, text(conditions.thermal.label),
                "\(text(.preflightStorage)) \(text.bytes(conditions.freeStorageBytes))"].compactMap(\.self)
    }

    private func voice(_ isOn: Bool) -> some View {
        HStack(spacing: Space.xs) {
            Icon(isOn ? .voiceOn : .voiceOff)
            if !isLarge { Text(text(isOn ? .recordVoiceOn : .recordVoiceOff)) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text(isOn ? .recordVoiceOn : .recordVoiceOff))
        .accessibilityAddTraits(.isStaticText)
    }

    /// There is one banner only. A prompt takes the place of the explanation of a warning.
    private func banner(_ alert: Recorder.Alert?, _ prompt: String?) -> some View {
        HStack(alignment: .top, spacing: Space.sm) {
            Icon(.alert)
            VStack(alignment: .leading, spacing: Space.xs) {
                if let alert { Text(text(alert.title)).textStyle(.label) }
                if let prompt {
                    Text(prompt).textStyle(alert == nil ? .label : .bodySmall)
                } else {
                    switch alert {
                    case .temperature?: Text(text(.recordAlertTemperatureBody)).textStyle(.bodySmall)
                    case .storage(let seconds?)?: Text(text(.recordAlertStorageBody, text.length(seconds * 1000))).textStyle(.bodySmall)
                    case .storage, .battery, nil: EmptyView()
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(Colors.onAlertSurface)
        .padding(Space.md)
        .background(Colors.alertSurface)
        .accessibilityElement(children: .combine)
    }

    private var stopMessage: String {
        let left = recorder.profile.minDurationMS - recorder.durationMS
        return left > 0 ? "\(text(.recordStopBelowMinimum, text.length(left + 999))) \(text(.recordStopBody))" : text(.recordStopBody)
    }

    private func stop() { Task { await recorder.stop() } }
}

private struct RecordingDot: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // Two steps instead of an endless animation, which would redraw every frame while the phone is busy recording.
    var body: some View {
        TimelineView(.periodic(from: .now, by: CaptureTokens.MotionSeconds.recordPulse)) { context in
            let isDim = !reduceMotion && Int(context.date.timeIntervalSinceReferenceDate / CaptureTokens.MotionSeconds.recordPulse).isMultiple(of: 2)
            Circle().fill(CaptureTokens.Camera.recordSolid)
                .overlay { Circle().strokeBorder(CaptureTokens.Camera.barText, lineWidth: 1) }
                .frame(width: Space.lg, height: Space.lg)
                .opacity(isDim ? 0.4 : 1)
        }
    }
}

/// Stops after it is held for a second. A tap, and assistive technology, ask first while the recording goes on.
private struct StopButton: View {
    let onStop: () -> Void
    let onTap: () -> Void
    @State private var isHeld = false
    @Environment(LanguageSettings.self) private var text

    var body: some View {
        VStack(spacing: Space.xs) {
            ZStack {
                Circle().fill(CaptureTokens.Camera.recordSolid)
                Circle().trim(from: 0, to: isHeld ? 1 : 0).stroke(CaptureTokens.Camera.barText, lineWidth: 6).rotationEffect(.degrees(-90)).padding(3)
                RoundedRectangle(cornerRadius: Space.xs).fill(CaptureTokens.Camera.onRecordSolid).frame(width: Space.xl, height: Space.xl)
            }
            .frame(width: CaptureTokens.Size.recordButton, height: CaptureTokens.Size.recordButton)
            Text(text(.recordHoldToStop)).textStyle(.label).foregroundStyle(CaptureTokens.Camera.barText)
        }
        .padding(.horizontal, Space.xl)
        .contentShape(Rectangle())
        .animation(isHeld ? .linear(duration: CaptureTokens.MotionSeconds.stopHold) : .easeOut(duration: CaptureTokens.MotionSeconds.micro), value: isHeld)
        .onTapGesture(perform: onTap)
        .onLongPressGesture(minimumDuration: CaptureTokens.MotionSeconds.stopHold, maximumDistance: 60) {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            onStop()
        } onPressingChanged: { isHeld = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text(.recordHoldToStop))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, onTap)
        .accessibilityIdentifier("record.stop")
    }
}

struct PausedView: View {
    let recorder: Recorder
    let reason: RecordingEvent.Interruption
    @Environment(\.openURL) private var openURL
    @Environment(LanguageSettings.self) private var text

    var body: some View {
        ActionScreen(title: .recordInterruptedTitle, onBack: nil) {
            Notice(kind: .warning, title: nil, message: text(reason.label))
            Paragraph(text(.recordInterruptedSaved, text.length(recorder.durationMS)))
            if reason == .permissionRevoked {
                Button(text(.actionOpenSettings)) { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }.buttonStyle(.secondary)
            }
        } actions: {
            Button(text(.recordResume)) { Task { await recorder.resume() } }.buttonStyle(.primary).disabled(!recorder.canResume)
            Button(text(.recordFinish)) { Task { await recorder.stop() } }.buttonStyle(.secondary)
        }
    }
}

private struct RecordingFailedView: View {
    let recorder: Recorder
    @Environment(LanguageSettings.self) private var text

    var body: some View {
        ActionScreen(title: .preflightTitle, onBack: { recorder.prepareAgain() }) {
            Notice(kind: .warning, title: text(.recordFailedTitle), message: text(.recordFailedEmptyBody))
        } actions: {
            Button(text(.reviewRetake)) { recorder.prepareAgain() }.buttonStyle(.primary)
        }
    }
}

extension RecordingEvent.Interruption {
    var label: CaptureStringKey {
        switch self {
        case .incomingCall: .recordInterruptedCall
        case .appBackgrounded: .recordInterruptedBackground
        case .permissionRevoked: .recordInterruptedPermission
        case .storageFull: .recordInterruptedStorage
        case .thermalCritical: .recordInterruptedThermal
        case .cameraUnavailable: .recordInterruptedCamera
        case .processKilled: .recordInterruptedProcess
        }
    }
}
