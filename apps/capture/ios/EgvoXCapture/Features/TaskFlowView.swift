import CaptureCore
import Observation
import SwiftUI

/// One task from its detail to the preparation checklist: reserve, agree, verify the instructions, check the phone, prepare.
@MainActor
@Observable
final class TaskFlow {
    enum Step { case detail, consent, phoneCheck, mounting, permissions, preflight }
    enum Work { case taking, releasing, agreeing }

    let id: UUID
    var step = Step.detail
    private(set) var task: Loaded<CaptureTask>?
    private(set) var error: ErrorMessage?
    private(set) var work: Work?
    /// The rules changed while the contributor was reading them.
    private(set) var rulesChanged = false
    private(set) var bundle: TaskBundle?

    init(id: UUID) { self.id = id }

    /// Goes straight to the preparation of a task that the server has just sent, if this phone holds the slot.
    init(preparing task: CaptureTask, on device: UUID?) {
        id = task.id
        self.task = Loaded(task)
        if let device, task.summary.usableReservation(on: device, at: Date()) != nil { prepare() }
    }

    var isOffline: Bool { task?.savedAt != nil }

    func load(_ model: AppModel, _ language: String) async {
        await perform(model) { tasks in self.task = try await tasks.task(self.id, language: language) }
        // A reservation that ended closes the steps after it.
        if step != .detail, let tasks = model.tasks, task?.value.summary.usableReservation(on: tasks.deviceID, at: Date()) == nil { step = .detail }
    }

    func take(_ model: AppModel, _ language: String) async {
        await run(.taking, model, language) { tasks in try await tasks.reserve(self.id) }
    }

    func release(_ reservation: Reservation, _ model: AppModel, _ language: String) async {
        await run(.releasing, model, language) { tasks in try await tasks.release(reservation, of: self.id) }
    }

    func prepare() {
        error = nil
        step = task?.value.consent.isAccepted == true ? .phoneCheck : .consent
    }

    func agree(_ task: CaptureTask, _ model: AppModel, _ language: String) async {
        guard work == nil, let document = task.consent.document, let prohibited = task.consent.prohibitedScenes else { return }
        work = .agreeing
        defer { work = nil }
        var isOutdated = false
        await perform(model) { tasks in
            do {
                self.task = Loaded(try await tasks.consent(to: task, document: document, prohibitedScenes: prohibited))
                self.rulesChanged = false
                self.step = .phoneCheck
            } catch let error as APIError where error.captureRefusal == .consentOutdated {
                isOutdated = true
            }
        }
        if isOutdated { await reloadRules(model, language) } else if error != nil { await refresh(model, language) }
    }

    func reloadRules(_ model: AppModel, _ language: String) async {
        rulesChanged = true
        await load(model, language)
    }

    func loadBundle(_ model: AppModel) async {
        guard let task = task?.value, let verifier = model.services?.verifier else { return }
        bundle = nil
        await perform(model) { tasks in self.bundle = try await tasks.bundle(for: task, verifier: verifier) }
    }

    /// Runs one command. The server's view of the task is loaded afterwards, also when it refused.
    private func run(_ work: Work, _ model: AppModel, _ language: String, _ command: (TaskRepository) async throws -> Void) async {
        guard self.work == nil else { return }
        self.work = work
        defer { self.work = nil }
        await perform(model, command)
        await refresh(model, language)
    }

    /// Reloads the task and keeps the message of the command that was refused.
    private func refresh(_ model: AppModel, _ language: String) async {
        let refusal = error
        if refusal == .network { return }
        await load(model, language)
        if let refusal { error = refusal }
    }

    private func perform(_ model: AppModel, _ command: (TaskRepository) async throws -> Void) async {
        guard let tasks = model.tasks else { return }
        error = nil
        do { try await command(tasks) } catch {
            guard !Task.isCancelled else { return }
            if let error = error as? APIError { model.report(error) }
            self.error = ErrorMessage(error)
        }
    }
}

struct TaskFlowView: View {
    let flow: TaskFlow
    let onClose: () -> Void
    let onChooseTask: () -> Void
    /// A recording of this task is on its way.
    let onSent: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(LanguageSettings.self) private var text

    var body: some View {
        Group {
            if let task = flow.task?.value {
                switch flow.step {
                case .detail: TaskDetailView(flow: flow, task: task, onClose: onClose, onChooseTask: onChooseTask)
                case .consent: ConsentView(flow: flow, task: task, onChooseTask: onChooseTask)
                case .phoneCheck: PhoneCheckView(flow: flow, onChooseTask: onChooseTask)
                case .mounting: HeadstrapView(flow: flow)
                case .permissions: PermissionsView(flow: flow)
                case .preflight: RecorderView(flow: flow, onSent: onSent, onChooseTask: onChooseTask)
                }
            } else {
                ActionScreen(title: .taskDetailTitle, onBack: onClose) {
                    if let error = flow.error { ErrorNotice(message: error) } else { ProgressLabel(key: .statusLoading) }
                } actions: {
                    if flow.error != nil {
                        Button(text(.actionRetry)) { Task { await flow.load(model, text.code) } }.buttonStyle(.primary)
                    }
                }
            }
        }
        .task { if flow.task == nil { await flow.load(model, text.code) } }
        .onChange(of: flow.step) { AccessibilityNotification.ScreenChanged().post() }
    }
}

struct TaskDetailView: View {
    let flow: TaskFlow
    let task: CaptureTask
    let onClose: () -> Void
    let onChooseTask: () -> Void

    @Environment(AppModel.self) private var model
    @Environment(LanguageSettings.self) private var text
    @Environment(\.palette) private var palette

    var body: some View {
        let availability = model.tasks.map { task.availability(on: $0.deviceID, at: Date()) } ?? .closed
        ActionScreen(title: .taskDetailTitle, onBack: onClose) {
            if let time = flow.task?.savedAt {
                OfflineNotice(savedAt: time)
                Notice(kind: .information, title: nil, message: text(.taskOfflineCheck))
            }
            if let error = flow.error { ErrorNotice(message: error) }
            notice(availability)
            Card {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(task.summary.title).textStyle(.title).foregroundStyle(palette.textPrimary).accessibilityAddTraits(.isHeader)
                    TaskFacts(task: task.summary)
                    Text(text(.taskDeadline, text.dateTime(task.summary.windowEnd))).textStyle(.bodySmall).foregroundStyle(palette.textSecondary)
                    Text(text(.taskSlotsLeft, text.number(Decimal(task.summary.slotsRemaining)))).textStyle(.bodySmall).foregroundStyle(palette.textSecondary)
                }
            }
            Card {
                RewardLine(reward: task.summary.reward)
                Text(text(.taskRewardSource)).textStyle(.bodySmall).foregroundStyle(palette.textSecondary)
            }
            TaskSections(task: task, profile: flow.bundle?.profile)
        } actions: {
            actions(availability)
        }
        .refreshable { await flow.load(model, text.code) }
    }

    @ViewBuilder
    private func notice(_ availability: TaskAvailability) -> some View {
        switch availability {
        case .reservedHere(let reservation):
            HStack(spacing: Space.sm) {
                Icon(.pending)
                ReservationTimer(expiresAt: reservation.expiresAt) { await flow.load(model, text.code) }
            }
            .foregroundStyle(palette.textPrimary)
        case .reservedOnOtherPhone(let reservation):
            Notice(kind: .information, title: text(.taskReservedOtherDeviceTitle),
                   message: text(reservation.canRelease ? .taskReservedOtherDeviceBody : .taskReservedOtherDeviceActiveBody))
        case .closed: Notice(kind: .warning, title: nil, message: text(.errorTaskExpired))
        case .stopped: Notice(kind: .warning, title: text(.taskStoppedTitle), message: text(.taskStoppedBody))
        case .notOpen(let date): Notice(kind: .information, title: text(.taskOpens, text.dateTime(date)), message: text(.taskNotOpenBody))
        case .ineligible(let reasons):
            Notice(kind: .warning, title: text(.ineligibleTitle), message: reasons.map { text($0.label) }.joined(separator: "\n"))
            if reasons.contains(.identityNotVerified) { WebLink(key: .homeCheckVerification, path: "account/verification") }
        case .rulesMissing(let onlyAge): RulesMissingNotice(task: task, onlyAge: onlyAge)
        case .full: Notice(kind: .information, title: nil, message: text(.errorSlotsExhausted))
        case .available(let previousExpired):
            if previousExpired { Notice(kind: .information, title: nil, message: text(.errorReservationExpired)) }
        }
    }

    @ViewBuilder
    private func actions(_ availability: TaskAvailability) -> some View {
        switch flow.work {
        case .taking: ProgressLabel(key: .taskTakeProgress)
        default:
            switch availability {
            case .reservedHere:
                Button(text(.taskPrepare)) { flow.prepare() }.buttonStyle(.primary)
                    // Agreeing needs the server. Work under rules that were already accepted does not.
                    .disabled(flow.work != nil || (flow.isOffline && !task.consent.isAccepted))
                ReleaseButton(flow: flow)
            case .reservedOnOtherPhone: ReleaseButton(flow: flow)
            case .stopped, .closed, .full: Button(text(.recordNoTaskAction), action: onChooseTask).buttonStyle(.primary)
            case .notOpen, .ineligible, .rulesMissing, .available:
                Button(text(.taskTake)) { Task { await flow.take(model, text.code) } }.buttonStyle(.primary)
                    .disabled(flow.isOffline || !availability.canTake)
            }
        }
    }
}

/// Offered wherever a reservation cannot lead further, so that it does not hold a slot for nothing.
struct ReleaseButton: View {
    let flow: TaskFlow
    @State private var isConfirming = false
    @Environment(AppModel.self) private var model
    @Environment(LanguageSettings.self) private var text

    var body: some View {
        if flow.work == .releasing {
            ProgressLabel(key: .statusLoading)
        } else if let reservation = flow.task?.value.summary.reservation, reservation.canRelease {
            Button(text(.taskRelease)) { isConfirming = true }
                .buttonStyle(.secondary)
                .disabled(flow.isOffline)
                .alert(text(.taskReleaseTitle), isPresented: $isConfirming) {
                    Button(text(.taskRelease), role: .destructive) { Task { await flow.release(reservation, model, text.code) } }
                    Button(text(.actionCancel), role: .cancel) {}
                } message: { Text(text(.taskReleaseBody)) }
        }
    }
}

private extension TaskAvailability {
    var canTake: Bool { if case .available = self { true } else { false } }
}

struct RulesMissingNotice: View {
    let task: CaptureTask
    let onlyAge: Bool
    @Environment(LanguageSettings.self) private var text

    var body: some View {
        let country = (task.consent.document ?? task.consent.prohibitedScenes)?.country
        Notice(kind: .warning, title: text(.consentLegalMissingTitle),
               message: onlyAge ? text(.consentAgeMissingBody) : text(.consentLegalMissingBody, country.map(text.country) ?? text.places(task.summary)))
    }
}

extension CaptureTask.IneligibleReason {
    var label: CaptureStringKey {
        switch self {
        case .identityNotVerified: .ineligibleIdentityNotVerified
        case .countryNotAllowed: .ineligibleCountryNotAllowed
        case .countryNotSet: .ineligibleCountryNotSet
        case .workOrderNotActive: .ineligibleWorkOrderNotActive
        case .specificationChanged: .ineligibleSpecificationChanged
        case .specificationIncompatible: .ineligibleSpecificationIncompatible
        case .windowNotOpen: .ineligibleWindowNotOpen
        case .unknown: .errorTaskNotEligible
        }
    }
}

/// The sections of UI spec §4.D. The first one is open. Text from the server is shown as plain text.
private struct TaskSections: View {
    let task: CaptureTask
    let profile: CaptureProfile?
    @Environment(LanguageSettings.self) private var text

    var body: some View {
        Section(.taskSectionGoal, isExpanded: true) { Paragraph(task.purpose.text(text.code)) }
        if !task.steps.isEmpty {
            Section(.taskSectionSteps) {
                ForEach(Array(task.steps.enumerated()), id: \.offset) { Paragraph("\($0.offset + 1). \($0.element.text(text.code))") }
            }
        }
        if !task.requiredObjects.isEmpty {
            Section(.taskSectionObjects) { ForEach(task.requiredObjects, id: \.key) { Paragraph($0.label.text(text.code)) } }
        }
        if let procedure = task.procedure {
            Section(.consentTaskRules) { ProcedureText(procedure: procedure) }
        }
        Section(.taskSectionProhibited) {
            if let document = task.consent.prohibitedScenes { LegalDocumentText(document: document) } else { RulesMissingNotice(task: task, onlyAge: false) }
        }
        Section(.taskSectionMounting) { ForEach(task.summary.mounting, id: \.self) { Paragraph(text($0.label)) } }
        Section(.taskSectionFormat) {
            Paragraph(text.duration(of: task.summary))
            // Known only from the signed profile.
            if let profile { Paragraph("\(profile.minWidth) × \(profile.minHeight), \(profile.fps) fps") }
        }
        Section(.taskSectionAudio) { Paragraph(text(task.recordsAudio ? .taskAudioOn : .taskAudioOff)) }
        if !task.acceptanceCriteria.isEmpty {
            Section(.taskSectionAcceptance) {
                ForEach(Array(task.acceptanceCriteria.enumerated()), id: \.offset) { Paragraph($0.element.text(text.code)) }
            }
        }
    }

    private struct Section<Content: View>: View {
        private let title: CaptureStringKey
        private let content: Content
        @State private var isExpanded: Bool
        @Environment(LanguageSettings.self) private var text
        @Environment(\.palette) private var palette

        init(_ title: CaptureStringKey, isExpanded: Bool = false, @ViewBuilder content: () -> Content) {
            self.title = title
            self.content = content()
            _isExpanded = State(initialValue: isExpanded)
        }

        var body: some View {
            Card {
                DisclosureGroup(isExpanded: $isExpanded) {
                    VStack(alignment: .leading, spacing: Space.sm) { content }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, Space.sm)
                } label: {
                    Text(text(title)).textStyle(.bodyStrong).foregroundStyle(palette.textPrimary).multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .tint(palette.textSecondary)
            }
        }
    }
}

struct Paragraph: View {
    private let content: String
    @Environment(\.palette) private var palette

    init(_ content: String) { self.content = content }

    var body: some View { Text(verbatim: content).textStyle(.body).foregroundStyle(palette.textPrimary) }
}

struct ProcedureText: View {
    let procedure: CaptureTask.Procedure
    @Environment(LanguageSettings.self) private var text
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            Text(verbatim: procedure.title).textStyle(.bodyStrong).foregroundStyle(palette.textPrimary)
            Text(text(.consentSopVersion, String(procedure.version))).textStyle(.caption).foregroundStyle(palette.textSecondary)
            Paragraph(procedure.body)
        }
    }
}

/// Loads a published legal text when it is opened.
struct LegalDocumentText: View {
    let document: LegalDocument
    @State private var content: String?
    @State private var error: ErrorMessage?
    @Environment(AppModel.self) private var model
    @Environment(LanguageSettings.self) private var text

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            if let content {
                Paragraph(content)
            } else if let error {
                ErrorNotice(message: error)
                Button(text(.actionRetry)) { Task { await load() } }.buttonStyle(.secondary)
            } else {
                ProgressLabel(key: .statusLoading)
            }
        }
        .task(id: document.id) { await load() }
    }

    private func load() async {
        guard let tasks = model.tasks else { return }
        error = nil
        do {
            content = try await tasks.legalText(document)
            if content == nil { error = .text(.errorConsentOutdated) }
        } catch {
            guard !Task.isCancelled else { return }
            model.report(error)
            self.error = ErrorMessage(error)
        }
    }
}
