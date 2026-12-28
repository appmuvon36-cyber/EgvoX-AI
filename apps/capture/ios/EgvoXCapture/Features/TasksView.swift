import CaptureCore
import Observation
import SwiftUI

struct TaskFilter: Equatable {
    var category: TaskCategory?
    var duration: ClosedRange<Int>?
    var mounting: Mounting?

    func matches(_ task: TaskSummary) -> Bool {
        (category == nil || task.category == category) && (duration == nil || task.duration == duration)
            && (mounting == nil || task.mounting.contains(mounting!))
    }
}

extension TaskSummary {
    var duration: ClosedRange<Int> { minDurationMS...max(minDurationMS, maxDurationMS) }
}

/// The contributor's tasks, shared by the Home, Tasks and Record tabs.
@MainActor
@Observable
final class TaskList {
    enum Content: Equatable {
        case loading
        case loaded(Loaded<[TaskSummary]>)
        case failed(ErrorMessage)
    }

    private(set) var content = Content.loading
    var filter = TaskFilter()

    func load(_ model: AppModel) async {
        guard let tasks = model.tasks else { return }
        if case .failed = content { content = .loading }
        do { content = .loaded(try await tasks.tasks()) } catch {
            guard !Task.isCancelled else { return }
            model.report(error)
            content = .failed(ErrorMessage(error))
        }
    }

    func active(on device: UUID?) -> [TaskSummary] {
        guard let device, case .loaded(let tasks) = content else { return [] }
        return tasks.value.filter { $0.usableReservation(on: device, at: Date()) != nil }
    }
}

struct TasksView: View {
    @Bindable var tasks: TaskList
    let onOpen: (TaskSummary) -> Void
    @Environment(AppModel.self) private var model
    @Environment(LanguageSettings.self) private var text

    var body: some View {
        Group {
            switch tasks.content {
            case .loading: TaskSkeletons()
            case .failed(let error):
                StatusScreen(icon: .alert, title: text(.tasksErrorTitle), message: error.body(text) ?? error.title(text)) {
                    Button(text(.actionRetry)) { Task { await tasks.load(model) } }.buttonStyle(.primary)
                }
            case .loaded(let loaded) where loaded.value.isEmpty:
                StatusScreen(icon: .tasks, title: text(.homeEmptyTitle), message: text(.homeEmptyBody)) {
                    WebLink(key: .homeCheckVerification, path: "account/verification")
                }
            case .loaded(let loaded): list(loaded)
            }
        }
        .task { await tasks.load(model) }
    }

    private func list(_ loaded: Loaded<[TaskSummary]>) -> some View {
        let shown = loaded.value.filter(tasks.filter.matches)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: Space.md) {
                if let time = loaded.savedAt { OfflineNotice(savedAt: time) }
                FilterBar(filter: $tasks.filter, tasks: loaded.value)
                if shown.isEmpty {
                    Card {
                        SectionTitle(.tasksFilteredEmptyTitle)
                        Button(text(.tasksFilterReset)) { tasks.filter = TaskFilter() }.buttonStyle(.secondary)
                    }
                }
                ForEach(shown) { TaskCard(task: $0, onOpen: onOpen) }
            }
            .padding(Space.lg)
        }
        .refreshable { await tasks.load(model) }
    }
}

struct OfflineNotice: View {
    let savedAt: Date
    @Environment(LanguageSettings.self) private var text

    var body: some View {
        Notice(kind: .information, title: text(.statusOfflineTitle), message: text(.statusOfflineBody, text.dateTime(savedAt)))
    }
}

/// Options come from the tasks themselves. There is no sorting by price.
private struct FilterBar: View {
    @Binding var filter: TaskFilter
    let tasks: [TaskSummary]
    @Environment(LanguageSettings.self) private var text

    var body: some View {
        WrappingRow(spacing: Space.sm) { menus }
    }

    @ViewBuilder
    private var menus: some View {
        FilterMenu(title: .tasksFilterCategory, selection: $filter.category, options: unique(tasks.compactMap(\.category)) { $0.label(text.code) }) {
            $0.label(text.code)
        }
        FilterMenu(title: .tasksFilterDuration, selection: $filter.duration, options: durations.map(\.duration)) { duration in
            durations.first { $0.duration == duration }.map { text.duration(of: $0) } ?? ""
        }
        FilterMenu(title: .tasksFilterEquipment, selection: $filter.mounting, options: Mounting.allCases.filter { option in tasks.contains { $0.mounting.contains(option) } }) {
            text($0.label)
        }
    }

    /// One task for each distinct duration, shortest first.
    private var durations: [TaskSummary] {
        Dictionary(tasks.map { ($0.duration, $0) }) { first, _ in first }.values
            .sorted { ($0.minDurationMS, $0.maxDurationMS) < ($1.minDurationMS, $1.maxDurationMS) }
    }

    private func unique<Value: Hashable>(_ values: [Value], by label: (Value) -> String) -> [Value] {
        Set(values).sorted { label($0).localizedCompare(label($1)) == .orderedAscending }
    }
}

private struct FilterMenu<Value: Hashable>: View {
    let title: CaptureStringKey
    @Binding var selection: Value?
    let options: [Value]
    let label: (Value) -> String
    @Environment(LanguageSettings.self) private var text
    @Environment(\.palette) private var palette

    var body: some View {
        // A menu does not resize its own label with the text size, so the label is drawn here and the menu lies on top of it.
        HStack(spacing: Space.xs) {
            Text(selection.map(label) ?? text(title)).textStyle(.label)
            Icon(.expand)
        }
        .foregroundStyle(selection == nil ? palette.textPrimary : palette.textLink)
        .padding(.horizontal, Space.md)
        .frame(minHeight: CaptureTokens.Size.touchTarget)
        .background(palette.surfaceCard, in: Capsule())
        .overlay { Capsule().strokeBorder(selection == nil ? palette.borderControl : palette.textLink, lineWidth: selection == nil ? 1 : 2) }
        .accessibilityHidden(true)
        .overlay {
            Menu {
                Picker(text(title), selection: $selection) {
                    Text(text(.tasksFilterAll)).tag(Value?.none)
                    ForEach(options, id: \.self) { Text(label($0)).tag(Value?.some($0)) }
                }
            } label: {
                Color.clear.contentShape(Rectangle())
            }
            .accessibilityLabel(text(title))
            .accessibilityValue(selection.map(label) ?? text(.tasksFilterAll))
        }
    }
}

struct TaskCard: View {
    let task: TaskSummary
    let onOpen: (TaskSummary) -> Void
    @Environment(LanguageSettings.self) private var text
    @Environment(\.palette) private var palette

    var body: some View {
        Button { onOpen(task) } label: {
            Card {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(task.title).textStyle(.title).foregroundStyle(palette.textPrimary)
                    TaskFacts(task: task)
                }
                RewardLine(reward: task.reward)
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(text(.taskDeadline, text.dateTime(task.windowEnd)))
                    Text(text(.taskSlotsLeft, text.number(Decimal(task.slotsRemaining))))
                }
                .textStyle(.bodySmall).foregroundStyle(palette.textSecondary)
            }
            .multilineTextAlignment(.leading)
        }
        .buttonStyle(.plain)
    }
}

/// Category, duration, equipment and allowed location.
struct TaskFacts: View {
    let task: TaskSummary
    @Environment(LanguageSettings.self) private var text
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(([task.category?.label(text.code), text.duration(of: task)].compactMap(\.self) + task.mounting.map { text($0.label) }).joined(separator: " · "))
            if !task.allowedCountries.isEmpty { Text(text(.taskLocation, text.places(task))) }
        }
        .textStyle(.bodySmall).foregroundStyle(palette.textSecondary)
    }
}

struct RewardLine: View {
    let reward: Reward
    @Environment(LanguageSettings.self) private var text
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(text(.taskRewardLabel)).textStyle(.caption).foregroundStyle(palette.textSecondary)
            Text(text.money(reward)).textStyle(.bodyStrong).foregroundStyle(palette.textPrimary)
            Text(text.volume(reward)).textStyle(.bodySmall).foregroundStyle(palette.textSecondary)
        }
    }
}

private struct TaskSkeletons: View {
    @Environment(LanguageSettings.self) private var text
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(spacing: Space.md) {
            ForEach(0..<3, id: \.self) { _ in
                Card {
                    bar(width: 220)
                    bar(width: 160)
                    bar(width: 120)
                }
            }
            Spacer()
        }
        .padding(Space.lg)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text(.statusLoading))
    }

    private func bar(width: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: Space.xs).fill(palette.surfaceMuted).frame(maxWidth: width).frame(height: Space.lg)
    }
}

/// The time left on a reservation. At zero the server is asked again; the app does not decide the outcome itself.
struct ReservationTimer: View {
    let expiresAt: Date
    let onExpired: () async -> Void
    @Environment(LanguageSettings.self) private var text

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            Text(text(.homeReservationLeft, text.remaining(until: expiresAt, from: context.date))).textStyle(.label)
        }
        .task(id: expiresAt) {
            try? await Task.sleep(for: .seconds(max(0, expiresAt.timeIntervalSinceNow)))
            if !Task.isCancelled { await onExpired() }
        }
    }
}

struct ActiveTaskCard: View {
    let task: TaskSummary
    let onOpen: (TaskSummary) -> Void
    let onExpired: () async -> Void
    @Environment(LanguageSettings.self) private var text
    @Environment(\.palette) private var palette

    var body: some View {
        Card {
            SectionTitle(.homeActiveTask)
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(task.title).textStyle(.bodyStrong).foregroundStyle(palette.textPrimary)
                if let reservation = task.reservation {
                    ReservationTimer(expiresAt: reservation.expiresAt, onExpired: onExpired).foregroundStyle(palette.textSecondary)
                }
            }
            Button(text(.taskPrepare)) { onOpen(task) }.buttonStyle(.primary)
        }
    }
}

struct RecordView: View {
    let tasks: TaskList
    let onOpen: (TaskSummary) -> Void
    let onReview: (RecordingRecord) -> Void
    let onChooseTask: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(LanguageSettings.self) private var text

    var body: some View {
        let active = tasks.active(on: model.tasks?.deviceID)
        Group {
            if !active.isEmpty || model.recordings.contains(where: { !$0.state.isSent }) {
                ScrollView {
                    VStack(spacing: Space.md) {
                        ForEach(active) { ActiveTaskCard(task: $0, onOpen: onOpen, onExpired: { await tasks.load(model) }) }
                        SavedRecordingsCard(onOpen: onReview)
                        if active.isEmpty { Button(text(.recordNoTaskAction), action: onChooseTask).buttonStyle(.primary) }
                    }
                    .padding(Space.lg)
                }
            } else {
                switch tasks.content {
                case .loading: ProgressLabel(key: .statusLoading)
                case .failed(let error):
                    StatusScreen(icon: .alert, title: error.title(text), message: error.body(text)) {
                        Button(text(.actionRetry)) { Task { await tasks.load(model) } }.buttonStyle(.primary)
                    }
                case .loaded:
                    StatusScreen(icon: .record, title: text(.recordNoTaskTitle), message: text(.recordNoTaskBody)) {
                        Button(text(.recordNoTaskAction), action: onChooseTask).buttonStyle(.primary)
                    }
                }
            }
        }
        .task { await tasks.load(model) }
    }
}
