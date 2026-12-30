import CaptureCore
import SwiftUI

/// The wallet of the account, what Capture may still add to it, and where that came from (CAPTURE_SCREEN_STATES.md §5.2).
struct EarningsView: View {
    let earnings: EarningsList
    let onOpen: (Earning) -> Void
    let onWithdraw: (Withdrawal) -> Void
    @Environment(LanguageSettings.self) private var text
    @Environment(\.palette) private var palette

    var body: some View {
        if earnings.isMissing {
            StatusScreen(icon: .earnings, title: text(.featureUnavailableTitle), message: text(.featureUnavailableBody)) {}
                .task { await earnings.refresh() }
        } else {
            ScrollView {
                // Not lazy: the accessibility audit cannot measure entries that larger text moves off the screen.
                VStack(alignment: .leading, spacing: Space.md) {
                    problem
                    if let balances = earnings.balances {
                        ForEach(balances) { balance in
                            let currency = balances.count > 1 ? balance.currency : nil
                            WalletCard(balance: balance, currency: currency, canWithdraw: earnings.canWithdraw) { onWithdraw(earnings.withdrawal(from: balance.region)) }
                            if balance.pending.recordings > 0 || balance.approved.recordings > 0 { CaptureEstimates(balance: balance, currency: currency) }
                        }
                        history
                        WebLink(key: .earningsReferral, path: "workspace", query: [URLQueryItem(name: "tab", value: "referral")])
                    } else if earnings.error == nil { ProgressLabel(key: .statusLoading) }
                }
                .padding(Space.lg)
            }
            .refreshable { await earnings.refresh() }
            .task { await earnings.refresh() }
        }
    }

    @ViewBuilder
    private var problem: some View {
        if let error = earnings.error {
            if error == .offline, let savedAt = earnings.savedAt { OfflineNotice(savedAt: savedAt) } else {
                ErrorNotice(message: ErrorMessage(error))
                Button(text(.actionRetry)) { Task { await earnings.refresh() } }.buttonStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var history: some View {
        SectionTitle(.earningsHistory)
        if earnings.history.isEmpty {
            Card {
                Text(text(.earningsEmptyTitle)).textStyle(.bodyStrong).foregroundStyle(palette.textPrimary)
                Text(text(.earningsEmptyBody)).textStyle(.body).foregroundStyle(palette.textSecondary)
            }
        }
        ForEach(earnings.history) { earning in
            Button { onOpen(earning) } label: { Card { EarningSummary(earning: earning) }.contentShape(Rectangle()) }.buttonStyle(.plain)
        }
        if let error = earnings.moreError { ErrorNotice(message: ErrorMessage(error)) }
        if earnings.isLoadingMore { ProgressLabel(key: .statusLoading) } else if earnings.hasMore {
            Button(text(.earningsMore)) { Task { await earnings.more() } }.buttonStyle(.secondary)
        }
    }
}

private struct SmallNote: View {
    private let content: String
    @Environment(\.palette) private var palette

    init(_ content: String) { self.content = content }

    var body: some View {
        Text(verbatim: content).textStyle(.bodySmall).foregroundStyle(palette.textSecondary).multilineTextAlignment(.leading)
    }
}

/// The currency is named only when there is more than one.
private struct CardTitle: View {
    let key: CaptureStringKey
    let currency: String?
    @Environment(LanguageSettings.self) private var text
    @Environment(\.palette) private var palette

    var body: some View {
        Text(verbatim: [text(key), currency].compactMap(\.self).joined(separator: " · ")).textStyle(.title).foregroundStyle(palette.textPrimary)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct AmountRow: View {
    let label: CaptureStringKey
    let minor: Int64
    let currency: String
    @Environment(LanguageSettings.self) private var text
    @Environment(\.palette) private var palette

    var body: some View {
        ValueRow(label: text(label)) { Text(text.money(minor, currency)).textStyle(.bodyStrong).foregroundStyle(palette.textPrimary) }
    }
}

/// The whole account. What Capture still expects has its own card, because the two may not be added up.
private struct WalletCard: View {
    let balance: Balance
    let currency: String?
    let canWithdraw: Bool
    let onWithdraw: () -> Void
    @Environment(LanguageSettings.self) private var text
    @Environment(\.palette) private var palette

    var body: some View {
        Card {
            CardTitle(key: .earningsAccount, currency: currency)
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(text(.earningsAvailable)).textStyle(.body).foregroundStyle(palette.textSecondary)
                Text(text.money(balance.availableMinor, balance.currency)).textStyle(.headline).foregroundStyle(palette.textPrimary)
            }
            .accessibilityElement(children: .combine)
            if balance.availableMinor < 0 { SmallNote(text(.earningsNegativeNote)) }
            SmallNote(text(.earningsAccountNote))
            if balance.payoutInProgressMinor > 0 { AmountRow(label: .earningsInProgress, minor: balance.payoutInProgressMinor, currency: balance.currency) }
            if balance.paidMinor > 0 { AmountRow(label: .earningsPaid, minor: balance.paidMinor, currency: balance.currency) }
            Button(text(.earningsWithdraw), action: onWithdraw).buttonStyle(.primary).disabled(!canWithdraw)
        }
    }
}

private struct CaptureEstimates: View {
    let balance: Balance
    let currency: String?
    @Environment(LanguageSettings.self) private var text

    var body: some View {
        Card {
            CardTitle(key: .earningsCapture, currency: currency)
            row(.earningsPending, balance.pending)
            row(.earningsApproved, balance.approved)
        }
    }

    @ViewBuilder
    private func row(_ label: CaptureStringKey, _ estimate: Balance.Estimate) -> some View {
        if estimate.recordings > 0 {
            VStack(alignment: .leading, spacing: Space.xs) {
                if let amount = estimate.netMinor { AmountRow(label: label, minor: amount, currency: balance.currency) } else { Paragraph(text(label)) }
                SmallNote(text(.earningsRecordings, text.number(Decimal(estimate.recordings))))
                SmallNote(estimate.netMinor == nil ? text(.earningsWithoutAmount, text.number(Decimal(estimate.withoutAmount))) : text(.earningsEstimateNote))
            }
            .accessibilityElement(children: .combine)
        }
    }
}

/// What the list and the details both say about an entry.
private struct EarningSummary: View {
    let earning: Earning
    @Environment(LanguageSettings.self) private var text
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(verbatim: title).textStyle(.bodyStrong).foregroundStyle(palette.textPrimary).multilineTextAlignment(.leading)
            SmallNote(text.dateTime(earning.createdAt))
            if earning.isAdjustment { SmallNote(text(.earningsAdjustment)) }
        }
        if earning.status != .notPayable {
            Text(text.money(earning.status == .reversed ? -earning.netMinor : earning.netMinor, earning.currency)).textStyle(.title).foregroundStyle(palette.textPrimary)
        }
        if earning.status == .waiting { SmallNote(text(.earningsEstimateNote)) }
        badge
    }

    private var title: String {
        earning.recordings.count == 1 ? earning.recordings[0].taskTitle : text(.earningsRecordings, text.number(Decimal(earning.recordings.count)))
    }

    private var badge: StatusBadge {
        switch earning.status {
        case .released: StatusBadge(icon: .success, label: .earningsStatusReleased, color: palette.successText)
        case .reversed: StatusBadge(icon: .alert, label: .earningsStatusReversed, color: palette.warningText)
        case .waiting: StatusBadge(icon: .pending, label: .earningsStatusWaiting, color: palette.infoText)
        case .notPayable: StatusBadge(icon: .close, label: .earningsStatusNotPayable, color: palette.textSecondary)
        case .unknown: StatusBadge(icon: .pending, label: .productionStepActive, color: palette.infoText)
        }
    }
}

/// How one amount came about (FR-C-74).
struct EarningView: View {
    let earning: Earning
    let onClose: () -> Void
    let onDecision: (UUID) -> Void
    @Environment(LanguageSettings.self) private var text
    @Environment(\.palette) private var palette

    var body: some View {
        ActionScreen(title: .earningsDetailTitle, onBack: onClose) {
            Card { EarningSummary(earning: earning) }
            if earning.unitsMilli > 0 || earning.hasAmount { Card { calculation } }
            if let reason = earning.reason {
                Card {
                    Paragraph(text(reason.label))
                    if reason == .other { WebLink(key: .settingsHelp, path: "resources") }
                }
            }
            if earning.recordings.count > 1 { SmallNote(text(.earningsSharedAmount)) }
            if earning.batchFiles > earning.recordings.count { SmallNote(text(.earningsOtherFiles)) }
            ForEach(earning.recordings) { recording in
                Card {
                    Text(verbatim: recording.taskTitle).textStyle(.bodyStrong).foregroundStyle(palette.textPrimary)
                    ServerStateBadge(state: recording.state, canSubmit: false)
                    Button(text(.earningsViewDecision)) { onDecision(recording.id) }.buttonStyle(.secondary)
                }
            }
        } actions: {}
    }

    @ViewBuilder
    private var calculation: some View {
        if earning.unitsMilli > 0 {
            ValueRow(label: text(.earningsUnits)) { Text(text.volume(earning.unitsMilli, earning.basis)).textStyle(.bodyStrong).foregroundStyle(palette.textPrimary) }
        }
        if earning.hasAmount {
            AmountRow(label: .earningsGross, minor: earning.grossMinor, currency: earning.currency)
            AmountRow(label: .earningsDeductions, minor: earning.deductionsMinor, currency: earning.currency)
            AmountRow(label: earning.isReversal ? .earningsNetReversed : .earningsNet, minor: earning.netMinor, currency: earning.currency)
        }
    }
}

private extension Earning.Reason {
    var label: CaptureStringKey {
        switch self {
        case .releaseWaiting: .earningsReasonReleaseWaiting
        case .adjustmentByFinance: .earningsReasonAdjustmentByFinance
        case .batchIncomplete: .earningsReasonBatchIncomplete
        case .milestoneReleased: .earningsReasonMilestoneReleased
        case .nothingAccepted: .earningsReasonNothingAccepted
        case .milestoneLimit: .earningsReasonMilestoneLimit
        case .noAmountChange: .earningsReasonNoAmountChange
        case .other: .earningsReasonOther
        }
    }
}

/// On Home while the account holds something. Estimates do not appear there.
struct BalanceSummary: View {
    let onOpen: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(LanguageSettings.self) private var text
    @Environment(\.palette) private var palette

    var body: some View {
        if let balance = model.earnings?.balances?.first, balance.availableMinor != 0 {
            Button(action: onOpen) {
                Card {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text(text(.homeBalanceAvailable)).textStyle(.body).foregroundStyle(palette.textSecondary)
                        Text(text.money(balance.availableMinor, balance.currency)).textStyle(.headline).foregroundStyle(palette.textPrimary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}
