import CaptureCore
import SwiftUI

/// What this phone still has to send, and what the server has received.
struct ProductionView: View {
    private enum Segment: CaseIterable { case upload, status }

    let onReview: (RecordingRecord) -> Void
    @State private var segment = Segment.upload
    @Environment(AppModel.self) private var model
    @Environment(LanguageSettings.self) private var text

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.md) {
                Picker(text(.navProduction), selection: $segment) {
                    ForEach(Segment.allCases, id: \.self) { Text(text($0 == .upload ? .productionSegmentUpload : .productionSegmentStatus)).tag($0) }
                }
                .pickerStyle(.segmented)
                if let uploads = model.uploads {
                    switch segment {
                    case .upload: queue(uploads)
                    case .status: HistoryList(uploads: uploads)
                    }
                }
            }
            .padding(Space.lg)
        }
        .refreshable { if segment == .status { await model.uploads?.refreshHistory() } }
    }

    @ViewBuilder
    private func queue(_ uploads: UploadQueue) -> some View {
        if uploads.recordings.isEmpty { NothingRecorded() }
        ForEach(uploads.recordings) { recording in
            if recording.state.isSent { UploadCard(recording: recording, uploads: uploads) } else { UnsentCard(recording: recording) { onReview(recording) } }
        }
    }
}

private struct NothingRecorded: View {
    @Environment(LanguageSettings.self) private var text
    @Environment(\.palette) private var palette

    var body: some View {
        Card {
            SectionTitle(.productionEmptyTitle)
            Text(text(.productionEmptyBody)).textStyle(.body).foregroundStyle(palette.textSecondary)
        }
    }
}

/// Results of the review come with C10. Until then only the arrival is stated.
private struct HistoryList: View {
    let uploads: UploadQueue
    @Environment(LanguageSettings.self) private var text
    @Environment(\.palette) private var palette

    var body: some View {
        // What has not arrived yet belongs to the queue of the phone that sends it.
        let arrived = uploads.history?.filter { $0.isVerified || $0.state == "UPLOADED" }
        Group {
            if let error = uploads.historyError {
                ErrorNotice(message: ErrorMessage(error))
                Button(text(.actionRetry)) { Task { await uploads.refreshHistory() } }.buttonStyle(.secondary)
            }
            if let arrived {
                if arrived.isEmpty { NothingRecorded() }
                ForEach(arrived) { recording in
                    Card {
                        Text(text.dateTime(recording.createdAt)).textStyle(.bodyStrong).foregroundStyle(palette.textPrimary)
                        if recording.isVerified {
                            StatusBadge(icon: .success, label: .uploadStateUploaded, color: palette.successText)
                        } else { StatusBadge(icon: .pending, label: .uploadStateServerCheck, color: palette.infoText) }
                    }
                }
            } else if uploads.historyError == nil { ProgressLabel(key: .statusLoading) }
        }
        .task { await uploads.refreshHistory() }
    }
}

/// A state in words with an icon, so that color is never the only signal.
struct StatusBadge: View {
    let icon: Icon.Name
    let label: CaptureStringKey
    let color: Color
    @Environment(LanguageSettings.self) private var text

    var body: some View {
        HStack(spacing: Space.sm) {
            Icon(icon)
            Text(text(label)).textStyle(.label)
        }
        .foregroundStyle(color)
        .accessibilityElement(children: .combine)
    }
}

/// When it was recorded and how long it is.
private struct RecordingHeader: View {
    let recording: RecordingRecord
    @Environment(LanguageSettings.self) private var text
    @Environment(\.palette) private var palette

    var body: some View {
        if let staged = recording.staged {
            Text(text(.uploadItemTitle, text.date(staged.startedAt), text.time(staged.startedAt))).textStyle(.bodyStrong).foregroundStyle(palette.textPrimary)
                .accessibilityAddTraits(.isHeader)
            ValueRow(label: text(.reviewDuration)) { Text(text.length(staged.durationMS)).textStyle(.bodyStrong).foregroundStyle(palette.textPrimary) }
        } else { Text(recording.taskTitle).textStyle(.bodyStrong).foregroundStyle(palette.textPrimary) }
    }
}

/// The deadline that the server named, until it has registered the recording. The app computes none.
struct SendBefore: View {
    let recording: RecordingRecord
    @Environment(LanguageSettings.self) private var text
    @Environment(\.palette) private var palette

    var body: some View {
        if let end = recording.acceptUntil, recording.upload?.recordingID == nil, recording.upload?.problem == nil {
            Text(text(.uploadSendBefore, text.date(end), text.time(end))).textStyle(.bodySmall).foregroundStyle(palette.textSecondary)
        }
    }
}

/// Listed here because signing out would delete it too.
private struct UnsentCard: View {
    let recording: RecordingRecord
    let onReview: () -> Void
    @Environment(LanguageSettings.self) private var text
    @Environment(\.palette) private var palette

    var body: some View {
        Card {
            RecordingHeader(recording: recording)
            StatusBadge(icon: .pending, label: .uploadStateUnsent, color: palette.warningText)
            SendBefore(recording: recording)
            Button(text(.reviewTitle), action: onReview).buttonStyle(.secondary)
        }
    }
}

/// One recording on its way to the server, with the reason whenever it does not move.
struct UploadCard: View {
    let recording: RecordingRecord
    let uploads: UploadQueue
    @State private var asksForMobile = false
    @State private var isDiscarding = false
    @State private var error: ErrorMessage?
    @Environment(LanguageSettings.self) private var text
    @Environment(\.palette) private var palette

    private var total: Int { recording.uploadBytes }
    private var sent: Int { min(total, uploads.progress[recording.id] ?? recording.upload?.sentBytes ?? 0) }

    var body: some View {
        Card {
            RecordingHeader(recording: recording)
            SendBefore(recording: recording)
            switch recording.state {
            case .uploading:
                StatusBadge(icon: .upload, label: .uploadStateUploading, color: palette.infoText)
                progress
                note(.uploadResumable)
                Button(text(.uploadPause)) { run { await $0.pause(recording.id) } }.buttonStyle(.secondary)
            case .uploadPaused:
                StatusBadge(icon: .pause, label: .uploadStatePaused, color: palette.warningText)
                note(.uploadReasonUser)
                if sent > 0 { progress }
                Button(text(.uploadResume)) { run { await $0.resume(recording.id) } }.buttonStyle(.secondary)
            case .uploaded:
                StatusBadge(icon: .pending, label: .uploadStateVerifying, color: palette.infoText)
                note(.uploadVerifyingBody)
            case .checksumMismatch:
                StatusBadge(icon: .alert, label: .uploadStateRetry, color: palette.warningText)
                ErrorNotice(message: .text(.errorChecksumMismatch))
                retry
            case .uploadFailed: refused(recording.upload?.problem)
            default: waiting
            }
            if let error { ErrorNotice(message: error) }
            if recording.canDiscard { Button(text(.reviewDiscardAction)) { isDiscarding = true }.buttonStyle(.danger) }
        }
        .alert(text(.uploadMobileTitle, text.bytes(Int64(total - sent))), isPresented: $asksForMobile) {
            Button(text(.uploadMobileAction)) { run { await $0.allowMobile(recording.id) } }
            Button(text(.uploadWaitWifi), role: .cancel) {}
        } message: { Text(text(.uploadMobileBody)) }
        .alert(text(.reviewDiscardTitle), isPresented: $isDiscarding) {
            Button(text(.reviewDiscardAction), role: .destructive) { Task { await discard() } }
            Button(text(.reviewKeep), role: .cancel) {}
        } message: { Text(text(recording.isRegistered ? .uploadDiscardBody : .reviewDiscardBody, text.length(recording.staged?.durationMS ?? 0))) }
    }

    @ViewBuilder
    private var waiting: some View {
        StatusBadge(icon: .pending, label: .uploadStateWaiting, color: palette.infoText)
        if sent > 0 { progress }
        if uploads.network == .none { note(.uploadReasonOffline) } else if !uploads.mayUseNetwork(recording) {
            note(.uploadReasonWifi)
            // Some tasks forbid mobile data, whatever the contributor would pay.
            if recording.needsWiFi != true { Button(text(.uploadChangeNetwork)) { asksForMobile = true }.buttonStyle(.secondary) }
        }
        Button(text(.uploadPause)) { run { await $0.pause(recording.id) } }.buttonStyle(.secondary)
    }

    /// The video stays until the contributor throws it away (CAPTURE_SCREEN_STATES.md §4.3.1 and §4.4).
    @ViewBuilder
    private func refused(_ problem: Upload.Problem?) -> some View {
        switch (problem?.local, recording.upload?.recordingID) {
        case (.damagedFile?, _?):
            unsendable
            Text(text(.uploadDamagedDiscardBody)).textStyle(.body).foregroundStyle(palette.textPrimary)
        case (.damagedFile?, nil):
            unsent
            Notice(kind: .warning, title: nil, message: text(.reviewIntegrityFailed))
        case (.ended?, _):
            unsendable
            Text(text(.uploadEndedBody)).textStyle(.body).foregroundStyle(palette.textPrimary)
        case _ where !recording.canBeSentAgain:
            unsendable
            Text(text(.uploadTooLateBody)).textStyle(.body).foregroundStyle(palette.textPrimary)
        default:
            // Trying again may not help with these two, so the badge does not promise it.
            if problem?.refusal == .slotAlreadyRecorded || problem?.refusal == .taskNotEligible { unsent } else {
                StatusBadge(icon: .alert, label: .uploadStateRetry, color: palette.warningText)
            }
            if problem?.refusal == .taskNotEligible, let reasons = problem?.reasons, !reasons.isEmpty {
                Notice(kind: .warning, title: nil, message: reasons.map { text((CaptureTask.IneligibleReason(rawValue: $0) ?? .unknown).label) }.joined(separator: "\n"))
            } else { ErrorNotice(message: ErrorMessage(problem)) }
            retry
        }
    }

    private var unsent: some View { StatusBadge(icon: .pending, label: .uploadStateUnsent, color: palette.warningText) }
    private var unsendable: some View { StatusBadge(icon: .alert, label: .uploadStateUnsendable, color: palette.dangerText) }
    private var retry: some View { Button(text(.uploadRetry)) { run { await $0.retry(recording.id) } }.buttonStyle(.secondary) }

    private var progress: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            GeometryReader { geometry in
                Capsule().fill(palette.surfaceMuted)
                BrandGradientView().clipShape(Capsule()).frame(width: geometry.size.width * CGFloat(sent) / CGFloat(max(1, total)))
            }
            .frame(height: Space.sm)
            .accessibilityHidden(true)
            Text(text(.uploadBytes, text.bytes(Int64(sent)), text.bytes(Int64(total)))).textStyle(.bodySmall).monospacedDigit().foregroundStyle(palette.textSecondary)
        }
    }

    private func note(_ key: CaptureStringKey) -> some View { Text(text(key)).textStyle(.bodySmall).foregroundStyle(palette.textSecondary) }

    private func discard() async {
        error = nil
        do { try await uploads.discard(recording.id) } catch { self.error = ErrorMessage(error) }
    }

    private func run(_ action: @escaping @MainActor (UploadQueue) async -> Void) { Task { await action(uploads) } }
}

/// On Home while something is on its way. After signing in again it first says that nothing was lost (SEC-APP-9).
struct UploadsSummary: View {
    let onOpen: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(LanguageSettings.self) private var text
    @Environment(\.palette) private var palette

    var body: some View {
        if let uploads = model.uploads {
            let pending = uploads.recordings.filter(\.state.isSent)
            if !pending.isEmpty {
                Card {
                    if model.restored > 0 {
                        SectionTitle(.pendingRestoredTitle)
                        Text(text(.pendingRestoredBody, text.number(Decimal(pending.count)))).textStyle(.body).foregroundStyle(palette.textSecondary)
                    } else {
                        SectionTitle(.homeUploads)
                        state(pending, uploads)
                    }
                    Button(text(.signoutOpenUploads), action: onOpen).buttonStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private func state(_ pending: [RecordingRecord], _ uploads: UploadQueue) -> some View {
        let states = Set(pending.map(\.state))
        let waiting = pending.count { $0.state == .uploadQueued && uploads.network != .none && !uploads.mayUseNetwork($0) }
        if waiting > 0 {
            Text(text(.homeUploadsWaitingWifi, text.number(Decimal(waiting)))).textStyle(.body).foregroundStyle(palette.textSecondary)
        } else if !states.isDisjoint(with: [.uploadFailed, .checksumMismatch]) {
            if pending.contains(where: \.canBeSentAgain) {
                StatusBadge(icon: .alert, label: .uploadStateRetry, color: palette.warningText)
            } else {
                StatusBadge(icon: .alert, label: .uploadStateUnsendable, color: palette.dangerText)
            }
        } else if states.contains(.uploading) {
            StatusBadge(icon: .upload, label: .uploadStateUploading, color: palette.infoText)
        } else if states.contains(.uploadQueued) {
            StatusBadge(icon: .pending, label: .uploadStateWaiting, color: palette.infoText)
        } else if states.contains(.uploadPaused) {
            StatusBadge(icon: .pause, label: .uploadStatePaused, color: palette.warningText)
        } else { StatusBadge(icon: .pending, label: .uploadStateVerifying, color: palette.infoText) }
    }
}
