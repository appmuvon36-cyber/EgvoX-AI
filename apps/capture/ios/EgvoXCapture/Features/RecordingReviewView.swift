import CaptureCore
import SwiftUI

/// Where one recording is in human QA, why it was decided that way, and what can be done now (CAPTURE_SCREEN_STATES.md §5.1).
struct RecordingReviewView: View {
    let review: RecordingReview
    let onClose: () -> Void
    let onPrepare: (CaptureTask) -> Void
    @Environment(\.scenePhase) private var scenePhase
    @Environment(LanguageSettings.self) private var text

    var body: some View {
        Group {
            switch review.step {
            case .status: ReviewStatusView(review: review, onClose: onClose, onPrepare: onPrepare)
            case .choosing(let batch): SubmitView(review: review, batch: batch)
            case .disputing: DisputeView(review: review)
            }
        }
        .task { await review.refresh() }
        .onDisappear { review.leave() }
        .onChange(of: scenePhase) { if scenePhase == .active { Task { await review.refresh() } } }
        .onChange(of: review.step) { AccessibilityNotification.ScreenChanged().post() }
        .onChange(of: review.message) { announce() }
    }

    /// The message is above what VoiceOver has in focus.
    private func announce() { if let message = review.message { AccessibilityNotification.Announcement(text(message.text)).post() } }
}

private extension RecordingReview.Message {
    var text: CaptureStringKey {
        switch self {
        case .statusChanged: .productionStatusChanged
        case .submitBlocked: .productionSubmitBlocked
        case .otherSlotFirst: .productionOtherSlotFirst
        }
    }
}

private struct ReviewStatusView: View {
    let review: RecordingReview
    let onClose: () -> Void
    let onPrepare: (CaptureTask) -> Void
    @State private var isWithdrawing = false
    @Environment(LanguageSettings.self) private var text
    @Environment(\.palette) private var palette

    var body: some View {
        ActionScreen(title: .productionDetailTitle, onBack: onClose) {
            if let error = review.error {
                ErrorNotice(message: ErrorMessage(error))
                Button(text(.actionRetry)) { Task { await review.refresh() } }.buttonStyle(.secondary)
            }
            if let message = review.message { Notice(kind: .information, title: nil, message: text(message.text)) }
            if let error = review.workError { ErrorNotice(message: ErrorMessage(error)) }
            if let detail = review.detail { content(detail) } else if review.error == nil { ProgressLabel(key: .statusLoading) }
        } actions: {
            if let qa = review.detail?.qa {
                if qa.canSubmit {
                    Button(text(.productionSubmitAction)) { Task { await review.chooseBatch() } }.buttonStyle(.primary).disabled(!review.isReady)
                } else if qa.recordAgainUntil != nil {
                    Button(text(.reviewRetake)) { Task { if let task = await review.recordAgain(language: text.code) { onPrepare(task) } } }
                        .buttonStyle(.primary).disabled(!review.isReady)
                }
            }
        }
        .refreshable { await review.refresh() }
        .alert(text(.productionWithdrawTitle), isPresented: $isWithdrawing) {
            Button(text(.productionWithdrawAction), role: .destructive) { Task { await review.withdraw() } }
            Button(text(.productionWithdrawKeep), role: .cancel) {}
        } message: { Text(text(.productionWithdrawBody)) }
    }

    @ViewBuilder
    private func content(_ detail: RecordingDetail) -> some View {
        Card {
            RecordingName(task: detail.taskTitle, date: detail.createdAt)
            ServerStateBadge(state: detail.state, canSubmit: detail.qa.canSubmit)
            if detail.qa.canSubmit { note(.productionSubmitBody) }
        }
        Card {
            ForEach(detail.timeline, id: \.kind) { StepRow(step: $0, review: detail.qa.review) }
            if detail.timeline.contains(where: { $0.kind == .processing && $0.state == .active }) { note(.productionCheckingNote) }
        }
        if detail.canWithdraw { Button(text(.productionWithdrawAction)) { isWithdrawing = true }.buttonStyle(.secondary).disabled(!review.isReady) }
        ReasonCard(detail: detail, labels: review.reasons)
        NextRecordingCard(detail: detail)
        dispute(detail.qa)
    }

    @ViewBuilder
    private func dispute(_ qa: RecordingDetail.QA) -> some View {
        if let dispute = qa.dispute, dispute.isOpen || dispute.includesRecording {
            Card {
                Paragraph(text(!dispute.isOpen ? .productionDisputeClosed : dispute.includesRecording ? .productionDisputeOpen : .productionDisputeOther))
                if dispute.needsReply { note(.productionDisputeReply) }
            }
        }
        if qa.disputeCategory != nil { Button(text(.productionDispute)) { review.openDispute() }.buttonStyle(.secondary).disabled(!review.isReady) }
    }

    private func note(_ key: CaptureStringKey) -> some View { Text(text(key)).textStyle(.bodySmall).foregroundStyle(palette.textSecondary) }
}

private struct StepRow: View {
    let step: ReviewStep
    let review: RecordingDetail.Review?
    @Environment(LanguageSettings.self) private var text
    @Environment(\.palette) private var palette

    var body: some View {
        HStack(alignment: .top, spacing: Space.md) {
            Icon(icon).foregroundStyle(color)
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(text(name)).textStyle(.bodyStrong).foregroundStyle(palette.textPrimary)
                ForEach(lines, id: \.self) { Text($0).textStyle(.bodySmall).foregroundStyle(palette.textSecondary) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    private var name: CaptureStringKey {
        switch step.kind {
        case .validation: .productionStepValidation
        case .processing: .productionStepProcessing
        case .qa: .productionStepQa
        case .result: .productionStepResult
        }
    }

    private var lines: [String] {
        switch step.state {
        case .done(let date): [date.map { text(.productionStepDone, text.dateTime($0)) } ?? text(.productionStepFinished)]
        case .ready: [text(.productionSubmitTitle)]
        case .waiting: [text(.productionStepWaiting)]
        case .failed: [text(.productionResultFailed)]
        case .active:
            if step.kind == .qa, let review {
                [review.isInReview ? text(.productionResultReview) : text(.productionSubmittedAt, text.date(review.submittedAt), text.time(review.submittedAt)),
                 text(.productionReviewDue, text.date(review.dueAt), text.time(review.dueAt))]
            } else { [text(.productionStepActive)] }
        }
    }

    private var icon: Icon.Name {
        switch step.state {
        case .done: .success
        case .failed: .alert
        case .active, .ready, .waiting: .pending
        }
    }

    private var color: Color {
        switch step.state {
        case .done: palette.successText
        case .failed: palette.warningText
        case .active, .ready: palette.infoText
        case .waiting: palette.textSecondary
        }
    }
}

/// Codes get the server's words. A reviewer's own words are shown as they are, without links.
private struct ReasonCard: View {
    let detail: RecordingDetail
    /// Nil until the server has named them, so that a known reason is not called unknown.
    let labels: [String: LocalizedText]?
    @Environment(LanguageSettings.self) private var text
    @Environment(\.palette) private var palette

    var body: some View {
        let decision = detail.qa.decision
        let codes = labels == nil ? [] : detail.reasons
        let isStopped = decision == nil && detail.state == "POLICY_BLOCKED"
        let notes = decision?.outcome == .accepted ? nil : decision?.notes
        let evidence = decision?.outcome == .accepted ? [] : decision?.evidence ?? []
        if !codes.isEmpty || notes != nil || !evidence.isEmpty || isStopped {
            Card {
                if !codes.isEmpty {
                    SectionTitle(decision?.outcome == .rework ? .productionReasonTitle : .productionReasonHeading)
                    ForEach(codes, id: \.self) { Paragraph(label($0) ?? text(.productionReasonUnknown)) }
                }
                if notes != nil || !evidence.isEmpty { SectionTitle(.productionNotesTitle) }
                if let notes { Paragraph(notes) }
                ForEach(Array(evidence.enumerated()), id: \.offset) { _, item in
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text(item.position.map { text(.productionEvidenceAt, text.clock($0)) } ?? text(.productionEvidenceWhole)).textStyle(.label)
                            .foregroundStyle(palette.textSecondary)
                        Paragraph(item.note)
                    }
                    .accessibilityElement(children: .combine)
                }
                if isStopped || codes.contains(where: { label($0) == nil }) { WebLink(key: .settingsHelp, path: "resources") }
            }
        }
    }

    private func label(_ code: String) -> String? {
        code == ReasonCode.dispute ? text(.productionReasonDispute) : labels?[code]?.text(text.code)
    }
}

/// Whether the slot takes another recording is the server's answer. Nothing is worked out here.
private struct NextRecordingCard: View {
    let detail: RecordingDetail
    @Environment(LanguageSettings.self) private var text

    var body: some View {
        if let end = detail.qa.recordAgainUntil {
            Card {
                if detail.state == "REVISION_REQUIRED", let left = detail.qa.revisionsLeft { Paragraph(text(.productionRevisionsLeft, text.number(Decimal(left)))) }
                Paragraph(text(.productionRecordAgainUntil, text.date(end), text.time(end)))
            }
        } else if detail.qa.decision?.outcome == .rejected {
            Card { Paragraph(text(.productionRejectedFinal)) }
        } else if detail.state == "REVISION_REQUIRED" {
            Card { Paragraph(text(.productionNoReplacement)) }
        }
    }
}

/// Everything that is ready is ticked. Only a single milestone chooses itself.
private struct SubmitView: View {
    let review: RecordingReview
    let batch: ReviewBatch
    @State private var left: Set<UUID> = []
    @State private var milestone: UUID?
    @Environment(LanguageSettings.self) private var text
    @Environment(\.palette) private var palette

    var body: some View {
        let target = batch.milestones.count == 1 ? batch.milestones.first?.id : milestone
        let chosen = batch.items.map(\.id).filter { !left.contains($0) }
        ActionScreen(title: .productionSubmitAction, onBack: { review.close() }) {
            if let error = review.workError { ErrorNotice(message: ErrorMessage(error)) }
            Card {
                SectionTitle(.productionSubmitSelect)
                ForEach(batch.items) { item in
                    Toggle(isOn: Binding { !left.contains(item.id) } set: { if $0 { left.remove(item.id) } else { left.insert(item.id) } }) { Text(verbatim: name(item)) }
                        .toggleStyle(Checkbox())
                }
            }
            if batch.milestones.count > 1 {
                Card {
                    SectionTitle(.productionSubmitMilestone)
                    ForEach(batch.milestones) { row($0, isSelected: $0.id == target) }
                }
            }
        } actions: {
            Text(text(.productionSubmitNote)).textStyle(.bodySmall).foregroundStyle(palette.textSecondary).frame(maxWidth: .infinity, alignment: .leading)
            Button(text(.productionSubmitAction)) { if let target { Task { await review.submit(chosen, to: target) } } }
                .buttonStyle(.primary)
                .disabled(target == nil || chosen.isEmpty || !review.isReady)
        }
    }

    private func name(_ item: ReviewBatch.Item) -> String {
        var parts = item.taskTitle.map { [$0] } ?? []
        parts.append(text.dateTime(item.recordedAt))
        if let length = item.durationMS { parts.append(text.length(length)) }
        return parts.joined(separator: " · ")
    }

    private func row(_ item: ReviewBatch.Milestone, isSelected: Bool) -> some View {
        Button { milestone = item.id } label: {
            HStack(spacing: Space.md) {
                Text(verbatim: "\(item.sequence). \(item.title)").textStyle(.body).foregroundStyle(palette.textPrimary)
                    .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                if isSelected { Icon(.check).foregroundStyle(palette.textLink) }
            }
            .frame(minHeight: CaptureTokens.Size.touchTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct DisputeView: View {
    @Bindable var review: RecordingReview
    @Environment(LanguageSettings.self) private var text
    @Environment(\.palette) private var palette

    var body: some View {
        ActionScreen(title: .productionDispute, onBack: { review.close() }) {
            if let error = review.error {
                ErrorNotice(message: ErrorMessage(error))
                Button(text(.actionRetry)) { Task { await review.refresh() } }.buttonStyle(.secondary)
            }
            if let error = review.workError { ErrorNotice(message: ErrorMessage(error)) }
            LabelledField(label: text(.productionDisputeClaim)) {
                TextField("", text: $review.claim, axis: .vertical)
                    .lineLimit(5...)
                    .padding(.vertical, Space.sm)
                    .accessibilityLabel(text(.productionDisputeClaim))
                    .accessibilityIdentifier("dispute.claim")
            }
            Text(text(.productionDisputeNote, text.number(Decimal(RecordingReview.claimLength.lowerBound)))).textStyle(.bodySmall).foregroundStyle(palette.textSecondary)
        } actions: {
            Button(text(.productionDisputeSend)) { Task { await review.dispute() } }.buttonStyle(.primary).disabled(!review.canDispute)
        }
        .scrollDismissesKeyboard(.interactively)
    }
}
