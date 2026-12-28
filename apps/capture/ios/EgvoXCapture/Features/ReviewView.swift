import AVFoundation
import CaptureCore
import SwiftUI

/// One saved recording. Closing it keeps the video; only a confirmed discard deletes it.
struct ReviewView: View {
    let recording: RecordingRecord
    let onClose: () -> Void
    let onSent: () -> Void
    /// Set when the task is still open in front of the contributor.
    var onRetake: (() -> Void)?

    private enum Removal { case discard, retake }

    @State private var current: RecordingRecord?
    @State private var removal: Removal?
    @State private var isBusy = false
    @Environment(AppModel.self) private var model
    @Environment(LanguageSettings.self) private var text
    @Environment(\.palette) private var palette

    var body: some View {
        let recording = current ?? self.recording
        ActionScreen(title: .reviewTitle, onBack: onClose) {
            Text(recording.taskTitle).textStyle(.title).foregroundStyle(palette.textPrimary).accessibilityAddTraits(.isHeader)
            if let staged = recording.staged {
                if recording.endedBySize == true { Notice(kind: .information, title: nil, message: text(.reviewEndedSize, text.length(staged.durationMS))) }
                SealedPlayer(key: recording.id, format: staged.format, durationMS: staged.durationMS, marks: staged.interruptionMarks.map(\.position)) { try await files(recording) }
                HStack(spacing: Space.sm) {
                    Icon(.success)
                    Text(text(.reviewIntegrityOk)).textStyle(.label)
                }
                .foregroundStyle(palette.successText)
                Card {
                    ValueRow(label: text(.reviewDuration)) { value(text.clock(staged.durationMS)) }
                    ValueRow(label: text(.reviewInterruptions)) { value(text.number(Decimal(staged.interruptions))) }
                    ForEach(Array(staged.interruptionMarks.enumerated()), id: \.offset) { _, mark in
                        Text(verbatim: "\(text.clock(mark.position)) · \(text(mark.reason.label))").textStyle(.bodySmall).foregroundStyle(palette.textSecondary)
                    }
                }
                AdvisoryCard(recording: recording, staged: staged)
            } else {
                Notice(kind: .warning, title: nil, message: text(.reviewIntegrityFailed))
            }
        } actions: {
            if isBusy, recording.staged == nil { ProgressLabel(key: .recordFinalizing) }
            if recording.staged != nil {
                SendBefore(recording: recording).frame(maxWidth: .infinity, alignment: .leading)
                Text(text(.reviewSendNote)).textStyle(.bodySmall).foregroundStyle(palette.textSecondary).frame(maxWidth: .infinity, alignment: .leading)
                Button(text(.reviewSend)) { Task { await send(recording) } }.buttonStyle(.primary).disabled(isBusy)
            } else {
                Button(text(.actionRetry)) { Task { await finishAgain(recording) } }.buttonStyle(.primary).disabled(isBusy)
            }
            if onRetake != nil { Button(text(.reviewRetake)) { removal = .retake }.buttonStyle(.secondary).disabled(isBusy) }
            Button(text(.reviewDiscardAction)) { removal = .discard }.buttonStyle(.danger).disabled(isBusy)
        }
        .task {
            // Just recorded: said after the screen change, which would cut it off.
            guard onRetake != nil, self.recording.endedBySize == true, let staged = self.recording.staged else { return }
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { AccessibilityNotification.Announcement(text(.reviewEndedSize, text.length(staged.durationMS))).post() }
        }
        .alert(text(.reviewDiscardTitle), isPresented: Binding { removal != nil } set: { if !$0 { removal = nil } }, presenting: removal) { removal in
            Button(text(.reviewDiscardAction), role: .destructive) {
                Task {
                    await model.discard(recording)
                    if removal == .retake, let onRetake { onRetake() } else { onClose() }
                }
            }
            Button(text(.reviewKeep), role: .cancel) {}
        } message: { _ in
            // The length of a file that could not be completed is unknown.
            Text(recording.staged.map { text(.reviewDiscardBody, text.length($0.durationMS)) } ?? text(.reviewIntegrityFailed))
        }
    }

    private func value(_ value: String) -> some View { Text(value).textStyle(.bodyStrong).foregroundStyle(palette.textPrimary) }

    private func files(_ recording: RecordingRecord) async throws -> RecordingFiles {
        guard let library = model.library else { throw CocoaError(.fileNoSuchFile) }
        return try await library.files(for: recording)
    }

    private func send(_ recording: RecordingRecord) async {
        guard let uploads = model.uploads, !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        await uploads.reload()
        await uploads.send(recording.id)
        if uploads.recordings.first(where: { $0.id == recording.id })?.state.isSent != false { onSent() }
    }

    private func finishAgain(_ recording: RecordingRecord) async {
        isBusy = true
        defer { isBusy = false }
        if let result = try? await model.library?.finish(recording) { current = result }
        await model.loadRecordings()
    }
}

extension StagedRecording {
    var interruptionMarks: [(position: Int, reason: RecordingEvent.Interruption)] {
        positions.compactMap { position, kind in if case .interruptionBegan(let reason) = kind { (position, reason) } else { nil } }
    }

    var advisoryMoments: [(position: Int, object: String?, prompt: String?, label: CaptureStringKey)] {
        positions.compactMap { position, kind in
            switch kind {
            case .objectMissing(let key, _, _): (position, key, nil, .reviewMarkerMissing)
            case .objectRecovered(let key, _, _): (position, key, nil, .reviewMarkerRecovered)
            case .qualityWarning(.tooDark): (position, nil, nil, .reviewTooDark)
            case .qualityWarning(.tooBright): (position, nil, nil, .reviewTooBright)
            case .qualityWarning(.unstable): (position, nil, nil, .reviewUnstable)
            case .promptShown(let key, _, let channels) where channels.contains(.voice): (position, nil, key, .reviewMarkerPrompt)
            default: nil
            }
        }
    }

    /// Where events fall in the video, which does not contain the pauses themselves.
    private var positions: [(Int, RecordingEvent.Kind)] {
        var gaps = 0
        return events.map { event in
            if case .interruptionEnded(let gap) = event.kind { gaps += gap }
            return (max(0, min(durationMS, event.offsetMS - gaps)), event.kind)
        }
    }
}

/// Plays an encrypted video with a play button and a timeline.
struct SealedPlayer: View {
    let key: AnyHashable
    let format: VideoFormat
    let durationMS: Int
    var marks: [Int] = []
    let files: () async throws -> RecordingFiles

    @State private var player = AVPlayer()
    @State private var video: SealedVideo?
    @State private var position = 0.0
    @State private var isPlaying = false
    @State private var isDamaged = false
    @Environment(LanguageSettings.self) private var text
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            PlayerSurface(player: player)
                .aspectRatio(CGFloat(format.width) / CGFloat(max(1, format.height)), contentMode: .fit)
                .background(CaptureTokens.Camera.barSurface, in: RoundedRectangle(cornerRadius: CaptureTokens.Radius.card))
                .clipShape(RoundedRectangle(cornerRadius: CaptureTokens.Radius.card))
                .frame(maxWidth: .infinity, maxHeight: 480)
                .accessibilityHidden(true)
            if isDamaged { Notice(kind: .warning, title: nil, message: text(.reviewIntegrityFailed)) }
            GeometryReader { geometry in
                ForEach(Array(marks.enumerated()), id: \.offset) { _, mark in
                    Icon(.alert).foregroundStyle(palette.warningText)
                        .position(x: geometry.size.width * CGFloat(mark) / CGFloat(max(1, durationMS)), y: geometry.size.height / 2)
                }
            }
            .frame(height: marks.isEmpty ? 0 : CaptureTokens.Size.icon)
            .accessibilityHidden(true)
            Slider(value: Binding { position } set: { seek(to: $0) }, in: 0...Double(max(1, durationMS)))
                .tint(palette.actionPrimary)
                .accessibilityLabel(text(.reviewDuration))
                .accessibilityValue(text.length(Int(position)))
            Text(verbatim: "\(text.clock(Int(position))) / \(text.clock(durationMS))").textStyle(.bodySmall).monospacedDigit().foregroundStyle(palette.textSecondary)
                .accessibilityHidden(true)
            Button(text(isPlaying ? .reviewPause : .reviewPlay), action: toggle).buttonStyle(.secondary)
        }
        .task(id: key) { await load() }
        .onDisappear { player.replaceCurrentItem(with: nil) }
    }

    private func load() async {
        guard let files = try? await self.files(), let video = try? SealedVideo(files: files) else {
            isDamaged = true
            return
        }
        self.video = video
        let item = AVPlayerItem(asset: video.asset())
        player.replaceCurrentItem(with: item)
        while !Task.isCancelled {
            isDamaged = item.status == .failed
            isPlaying = player.timeControlStatus != .paused
            if isPlaying { position = min(Double(durationMS), item.currentTime().seconds * 1000) }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    private func toggle() {
        if isPlaying { return player.pause() }
        if position >= Double(durationMS) - 300 { seek(to: 0) }
        player.play()
    }

    private func seek(to milliseconds: Double) {
        position = milliseconds
        player.seek(to: CMTime(value: Int64(milliseconds), timescale: 1000), toleranceBefore: .zero, toleranceAfter: .zero)
    }
}

/// Recordings that have not been sent.
struct SavedRecordingsCard: View {
    let onOpen: (RecordingRecord) -> Void
    @Environment(AppModel.self) private var model
    @Environment(LanguageSettings.self) private var text
    @Environment(\.palette) private var palette

    var body: some View {
        ForEach(model.recordings.filter { !$0.state.isSent }) { recording in
            Card {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(recording.taskTitle).textStyle(.bodyStrong).foregroundStyle(palette.textPrimary)
                    if let staged = recording.staged {
                        Text(verbatim: "\(text.dateTime(staged.startedAt)) · \(text.clock(staged.durationMS))").textStyle(.bodySmall).foregroundStyle(palette.textSecondary)
                        if staged.isRecovered, case .interruptionBegan(let reason)? = staged.events.last(where: { if case .interruptionBegan = $0.kind { true } else { false } })?.kind {
                            Text(text(reason.label)).textStyle(.bodySmall).foregroundStyle(palette.warningText)
                        }
                    } else {
                        Text(text(.reviewIntegrityFailed)).textStyle(.bodySmall).foregroundStyle(palette.warningText)
                    }
                }
                Button(text(.reviewTitle)) { onOpen(recording) }.buttonStyle(.secondary)
            }
        }
    }
}
