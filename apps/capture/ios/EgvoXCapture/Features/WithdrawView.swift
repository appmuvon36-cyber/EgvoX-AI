import CaptureCore
import SwiftUI

/// Asks EgvoX to pay out (CAPTURE_SCREEN_STATES.md §5.3). Payout accounts are added and changed on the web only.
struct WithdrawView: View {
    @Bindable var withdrawal: Withdrawal
    let onClose: () -> Void
    /// Set when the button was pressed with an amount that cannot be asked for, until the text changes.
    @State private var problem: String?
    @State private var asking: Int64?
    @State private var cancelling: Payout?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(LanguageSettings.self) private var text
    @Environment(\.palette) private var palette

    var body: some View {
        ActionScreen(title: .earningsWithdraw, onBack: onClose) {
            if let error = withdrawal.error {
                ErrorNotice(message: ErrorMessage(error))
                Button(text(.actionRetry)) { Task { await withdrawal.refresh() } }.buttonStyle(.secondary)
            }
            if let error = withdrawal.workError { ErrorNotice(message: ErrorMessage(error)) }
            message
            if withdrawal.isForbidden { WithdrawBlock(eligibility: nil) } else if let answer = withdrawal.answer { content(answer) } else if withdrawal.error == nil {
                ProgressLabel(key: .statusLoading)
            }
        } actions: {
            if !withdrawal.isForbidden, let answer = withdrawal.answer, answer.canRequest {
                Button(text(.earningsWithdraw)) { check(answer.eligibility) }.buttonStyle(.primary).disabled(!withdrawal.isReady)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .refreshable { await withdrawal.refresh() }
        .task { await withdrawal.refresh() }
        // Also after a visit to the web, where the payout account may have changed.
        .onChange(of: scenePhase) { if scenePhase == .active { Task { await withdrawal.refresh() } } }
        .onChange(of: withdrawal.typed) { problem = nil }
        .onChange(of: withdrawal.message) { announce() }
        .alert(text(.withdrawConfirmTitle, amount(asking)), isPresented: isPresented($asking), presenting: asking) { amount in
            Button(text(.earningsWithdraw)) { Task { await withdrawal.request(amount) } }
            Button(text(.actionCancel), role: .cancel) {}
        } message: { _ in Text(verbatim: [destination, text(.withdrawReviewNote)].compactMap(\.self).joined(separator: "\n\n")) }
        .alert(text(.withdrawCancelTitle), isPresented: isPresented($cancelling), presenting: cancelling) { payout in
            Button(text(.withdrawCancel), role: .destructive) { Task { await withdrawal.cancel(payout) } }
            Button(text(.withdrawCancelKeep), role: .cancel) {}
        }
    }

    @ViewBuilder
    private var message: some View {
        switch withdrawal.message {
        case .requested?: StatusBadge(icon: .success, label: .withdrawRequested, color: palette.successText)
        case .changed?: Notice(kind: .information, title: nil, message: text(.withdrawChanged))
        case .refused?: WithdrawBlock(eligibility: nil)
        case nil: EmptyView()
        }
    }

    @ViewBuilder
    private func content(_ answer: Withdrawal.Answer) -> some View {
        Card {
            ValueRow(label: text(.earningsAvailable)) {
                Text(text.money(answer.eligibility.payableMinor, answer.eligibility.currency)).textStyle(.bodyStrong).foregroundStyle(palette.textPrimary)
            }
            if answer.canRequest { form(answer.eligibility) }
        }
        if !answer.canRequest { WithdrawBlock(eligibility: answer.eligibility) }
        if !answer.payouts.isEmpty {
            SectionTitle(.withdrawHistory)
            ForEach(answer.payouts) { payout in PayoutCard(payout: payout, isReady: withdrawal.isReady) { cancelling = payout } }
        }
    }

    @ViewBuilder
    private func form(_ eligibility: PayoutEligibility) -> some View {
        let label = text(.withdrawAmount, eligibility.currency)
        LabelledField(label: label) {
            TextField("", text: $withdrawal.typed)
                .keyboardType(eligibility.isWhole ? .numberPad : .decimalPad)
                .disabled(withdrawal.isWorking)
                .accessibilityLabel(label)
                .accessibilityIdentifier("withdraw.amount")
        }
        if let problem { Text(verbatim: problem).textStyle(.bodySmall).foregroundStyle(palette.dangerText) } else if let minimum = eligibility.minimumMinor {
            Text(text(.withdrawMinimum, text.money(minimum, eligibility.currency))).textStyle(.bodySmall).foregroundStyle(palette.textSecondary)
        }
        if let destination { Paragraph(destination) }
        Text(text(.withdrawReviewNote)).textStyle(.bodySmall).foregroundStyle(palette.textSecondary)
    }

    private var destination: String? { withdrawal.answer?.destination.map { text(.withdrawTo, $0) } }

    private func check(_ eligibility: PayoutEligibility) {
        guard let range = eligibility.range else { return }
        let decimal = text.current.locale.decimalSeparator?.first ?? "."
        switch TypedAmount(withdrawal.typed, decimal: decimal, isWhole: eligibility.isWhole) {
        case .minor(let amount) where range.contains(amount): asking = amount
        case .minor(let amount) where amount > range.upperBound: say(text(.withdrawAmountHigh, text.money(range.upperBound, eligibility.currency)))
        case .notWhole: say(text(.withdrawAmountWhole))
        case .empty, .notANumber, .minor: say(text(.withdrawAmountLow, text.money(range.lowerBound, eligibility.currency)))
        }
    }

    private func say(_ problem: String) {
        self.problem = problem
        AccessibilityNotification.Announcement(problem).post()
    }

    /// The message is above what VoiceOver has in focus.
    private func announce() {
        let key: CaptureStringKey? = switch withdrawal.message {
        case .requested?: .withdrawRequested
        case .changed?: .withdrawChanged
        case .refused?: .withdrawBlockOther
        case nil: nil
        }
        if let key { AccessibilityNotification.Announcement(text(key)).post() }
    }

    private func amount(_ minor: Int64?) -> String { minor.map { text.money($0, withdrawal.answer?.eligibility.currency ?? "") } ?? "" }

    private func isPresented<Value: Sendable>(_ value: Binding<Value?>) -> Binding<Bool> {
        Binding { value.wrappedValue != nil } set: { if !$0 { value.wrappedValue = nil } }
    }
}

/// One reason, by the server's code. Its own sentence is only in English, so it is not shown.
private struct WithdrawBlock: View {
    let eligibility: PayoutEligibility?
    @Environment(LanguageSettings.self) private var text

    var body: some View {
        let (message, needsWeb) = reason
        Notice(kind: .information, title: nil, message: message)
        if needsWeb { WebLink(key: .verificationActionWeb, path: "earnings") }
    }

    private var reason: (String, Bool) {
        switch eligibility?.block {
        case .nothingPayable?: return (text(.withdrawBlockNothing), false)
        case .accountMissing?: return (text(.withdrawBlockAccount), true)
        case .payoutOpen?: return (text(.withdrawBlockOpen), false)
        case .coolingOff?: if let end = eligibility?.holdUntil { return (text(.withdrawBlockHold, text.date(end), text.time(end)), false) }
        case .belowMinimum?:
            if let eligibility, let minimum = eligibility.minimumMinor { return (text(.withdrawBlockMinimum, text.money(minimum, eligibility.currency)), false) }
        case nil: break
        }
        return (text(.withdrawBlockOther), true)
    }
}

private struct PayoutCard: View {
    let payout: Payout
    let isReady: Bool
    let onCancel: () -> Void
    @Environment(LanguageSettings.self) private var text
    @Environment(\.palette) private var palette

    var body: some View {
        Card {
            Text(text.money(payout.amountMinor, payout.currency)).textStyle(.title).foregroundStyle(palette.textPrimary)
            note(text.dateTime(payout.createdAt))
            badge
            if payout.status == .paid, let paidAt = payout.paidAt { note(text.dateTime(paidAt)) }
            if payout.status == .rejected, let reason = payout.decidedReason { Paragraph(reason) }
            if payout.isReturned { note(text(.withdrawReturnedNote)) }
            if payout.canCancel { Button(text(.withdrawCancel), action: onCancel).buttonStyle(.secondary).disabled(!isReady) }
        }
    }

    private func note(_ content: String) -> some View { Text(verbatim: content).textStyle(.bodySmall).foregroundStyle(palette.textSecondary) }

    private var badge: StatusBadge {
        switch payout.status {
        case .requested, .queued: StatusBadge(icon: .pending, label: .withdrawStatusReview, color: palette.infoText)
        case .approved: StatusBadge(icon: .check, label: .withdrawStatusApproved, color: palette.infoText)
        case .pendingProvider: StatusBadge(icon: .pending, label: .withdrawStatusSending, color: palette.infoText)
        case .paid: StatusBadge(icon: .success, label: .withdrawStatusPaid, color: palette.successText)
        case .rejected: StatusBadge(icon: .close, label: .withdrawStatusRejected, color: palette.dangerText)
        case .failed: StatusBadge(icon: .alert, label: .withdrawStatusFailed, color: palette.warningText)
        case .cancelled: StatusBadge(icon: .close, label: .withdrawStatusCancelled, color: palette.infoText)
        case .reversed: StatusBadge(icon: .alert, label: .withdrawStatusReturned, color: palette.warningText)
        case .unknown: StatusBadge(icon: .pending, label: .productionStepActive, color: palette.infoText)
        }
    }
}
