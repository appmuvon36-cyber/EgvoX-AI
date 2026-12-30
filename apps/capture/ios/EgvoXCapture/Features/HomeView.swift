import CaptureCore
import SwiftUI

struct HomeView: View {
    private enum Content: Equatable {
        case loading
        case loaded(VerificationStatus)
        case failed(ErrorMessage)
    }

    let tasks: TaskList
    let onOpen: (TaskSummary) -> Void
    let onStatus: (ServerRecording) -> Void
    let onUploads: () -> Void
    let onEarnings: () -> Void

    @State private var content = Content.loading
    @Environment(AppModel.self) private var model
    @Environment(LanguageSettings.self) private var text
    @Environment(\.palette) private var palette

    var body: some View {
        ScrollView {
            VStack(spacing: Space.md) {
                ForEach(tasks.active(on: model.tasks?.deviceID)) { ActiveTaskCard(task: $0, onOpen: onOpen, onExpired: { await tasks.load(model) }) }
                BalanceSummary(onOpen: onEarnings)
                UploadsSummary(onOpen: onUploads)
                LatestDecisions(onOpen: onStatus)
                Card {
                    Text(text(.verificationTitle)).textStyle(.title).foregroundStyle(palette.textPrimary).accessibilityAddTraits(.isHeader)
                    switch content {
                    case .loading: ProgressLabel(key: .statusLoading)
                    case .loaded(let status): verification(status)
                    case .failed(let error):
                        ErrorNotice(message: error)
                        Button(text(.actionRetry)) { Task { await load() } }.buttonStyle(.secondary)
                    }
                }
            }
            .padding(Space.lg)
        }
        .refreshable { await reload() }
        .task { await reload() }
    }

    @ViewBuilder
    private func verification(_ status: VerificationStatus) -> some View {
        HStack(spacing: Space.sm) {
            Icon(status.icon)
            Text(text(status.label)).textStyle(.bodyStrong)
        }
        .foregroundStyle(status == .approved ? palette.successText : palette.textPrimary)
        .accessibilityElement(children: .combine)
        if status != .approved {
            Text(text(.verificationWhy)).textStyle(.body).foregroundStyle(palette.textSecondary)
            WebLink(key: .verificationActionWeb, path: "account/verification")
        }
    }

    private func reload() async {
        async let tasks: Void = tasks.load(model)
        async let history: Void = refreshHistory()
        async let earnings: Void = refreshEarnings()
        await load()
        _ = await (tasks, history, earnings)
    }

    private func refreshHistory() async { await model.uploads?.refreshHistory() }

    private func refreshEarnings() async { await model.earnings?.refresh() }

    private func load() async {
        guard let api = model.services?.api else { return }
        if case .failed = content { content = .loading }
        do { content = .loaded(try await api.identityVerification()) } catch {
            guard !Task.isCancelled else { return }
            model.report(error)
            content = .failed(ErrorMessage(error))
        }
    }
}

private extension VerificationStatus {
    var icon: Icon.Name {
        switch self {
        case .approved: .success
        case .submitted, .underReview: .pending
        case .notStarted: .account
        case .changesRequested, .rejected, .suspended, .expired: .alert
        }
    }

    var label: CaptureStringKey {
        switch self {
        case .notStarted: .verificationNotStarted
        case .submitted: .verificationSubmitted
        case .underReview: .verificationUnderReview
        case .changesRequested: .verificationChangesRequested
        case .approved: .verificationApproved
        case .rejected: .verificationRejected
        case .suspended: .verificationSuspended
        case .expired: .verificationExpired
        }
    }
}
