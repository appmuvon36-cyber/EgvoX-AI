import CaptureCore
import SwiftUI

/// The contributor agrees to exactly the texts shown here. Both boxes always start empty.
struct ConsentView: View {
    private enum Documents: Equatable {
        case loading
        case loaded(consent: String, prohibited: String)
        case missing(onlyAge: Bool)
        case failed(ErrorMessage)
    }

    let flow: TaskFlow
    let task: CaptureTask
    let onChooseTask: () -> Void

    @State private var documents = Documents.loading
    @State private var acceptsRules = false
    @State private var confirmsAge = false
    @Environment(AppModel.self) private var model
    @Environment(LanguageSettings.self) private var text
    @Environment(\.palette) private var palette

    var body: some View {
        ActionScreen(title: .consentTitle, onBack: { flow.step = .detail }) {
            if flow.rulesChanged { Notice(kind: .warning, title: text(.consentChangedTitle), message: text(.consentChangedBody)) }
            if let error = flow.error { ErrorNotice(message: error) }
            Card {
                reminder(.consentPeople, .consentPeopleBody)
                reminder(.consentScreens, .consentScreensBody)
            }
            if let procedure = task.procedure {
                Card {
                    SectionTitle(.consentTaskRules)
                    ProcedureText(procedure: procedure)
                }
            }
            switch documents {
            case .loading: ProgressLabel(key: .statusLoading)
            case .missing(let onlyAge): RulesMissingNotice(task: task, onlyAge: onlyAge)
            case .failed(let error):
                ErrorNotice(message: error)
                Button(text(.actionRetry)) { Task { await load() } }.buttonStyle(.secondary)
            case .loaded(let consent, let prohibited):
                if let first = task.consent.document, let second = task.consent.prohibitedScenes, let age = task.consent.minimumAge {
                    Text(text(.consentDocuments, text.country(first.country))).textStyle(.title).foregroundStyle(palette.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    document(first, consent)
                    document(second, prohibited)
                    Toggle(text(.consentCheckbox), isOn: $acceptsRules).toggleStyle(Checkbox())
                    Toggle(text(.consentAgeCheckbox, String(age)), isOn: $confirmsAge).toggleStyle(Checkbox())
                }
            }
        } actions: {
            if flow.work == .agreeing {
                ProgressLabel(key: .consentProgress)
            } else if case .loaded = documents {
                Button(text(.consentAction)) { Task { await flow.agree(task, model, text.code) } }.buttonStyle(.primary)
                    .disabled(!acceptsRules || !confirmsAge || flow.isOffline)
            } else if case .missing = documents {
                Button(text(.recordNoTaskAction), action: onChooseTask).buttonStyle(.primary)
                ReleaseButton(flow: flow)
            }
        }
        // Other versions, or another language, are other texts to agree to.
        .task(id: Shown(task: task, language: text.code)) { await load() }
    }

    private struct Shown: Equatable {
        let binding: Int
        let consent: UUID?
        let prohibited: UUID?
        let language: String

        init(task: CaptureTask, language: String) {
            binding = task.bindingVersion
            consent = task.consent.document?.id
            prohibited = task.consent.prohibitedScenes?.id
            self.language = language
        }
    }

    private func reminder(_ title: CaptureStringKey, _ body: CaptureStringKey) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(text(title)).textStyle(.bodyStrong).foregroundStyle(palette.textPrimary)
            Text(text(body)).textStyle(.body).foregroundStyle(palette.textSecondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func document(_ document: LegalDocument, _ body: String) -> some View {
        Card {
            Text(verbatim: document.title).textStyle(.bodyStrong).foregroundStyle(palette.textPrimary)
            Text(text(.consentDocumentVersion, document.version)).textStyle(.caption).foregroundStyle(palette.textSecondary)
            Paragraph(body)
        }
    }

    private func load() async {
        acceptsRules = false
        confirmsAge = false
        documents = .loading
        if case .rulesMissing(let onlyAge)? = task.consent.missing { return documents = .missing(onlyAge: onlyAge) }
        guard let tasks = model.tasks, let first = task.consent.document, let second = task.consent.prohibitedScenes else { return }
        do {
            let consent = try await tasks.legalText(first), prohibited = try await tasks.legalText(second)
            if let consent, let prohibited { return documents = .loaded(consent: consent, prohibited: prohibited) }
            await flow.reloadRules(model, text.code)
            // The same reference again means that the server is not consistent yet. Trying again is up to the contributor.
            if !Task.isCancelled { documents = .failed(.text(.errorConsentOutdated)) }
        } catch APIError.rejected(status: 404, _, _, _, _) {
            documents = .missing(onlyAge: false)
        } catch {
            guard !Task.isCancelled else { return }
            model.report(error)
            documents = .failed(ErrorMessage(error))
        }
    }
}
