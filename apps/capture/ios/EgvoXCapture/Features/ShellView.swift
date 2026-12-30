import CaptureCore
import SwiftUI

enum Tab: CaseIterable {
    case home, tasks, record, production, earnings

    var title: CaptureStringKey {
        switch self {
        case .home: .navHome
        case .tasks: .navTasks
        case .record: .navRecord
        case .production: .navProduction
        case .earnings: .navEarnings
        }
    }

    var icon: Icon.Name {
        switch self {
        case .home: .home
        case .tasks: .tasks
        case .record: .record
        case .production: .production
        case .earnings: .earnings
        }
    }
}

struct ShellView: View {
    @State private var tab = Tab.home
    @State private var showsAccount = false
    @State private var openTask: TaskFlow?
    @State private var openRecording: RecordingRecord?
    @State private var openReview: RecordingReview?
    @State private var openEarning: Earning?
    @State private var openWithdrawal: Withdrawal?
    @State private var segment = ProductionView.Segment.upload
    @State private var tasks = TaskList()
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette

    var body: some View {
        Group {
            // These screens are part of this tree, not sheets, so the app-switcher cover also hides them.
            if showsAccount {
                AccountView { showsAccount = false } onUploads: {
                    showsAccount = false
                    showUploads()
                }
            } else if let openTask {
                TaskFlowView(flow: openTask) { self.openTask = nil } onChooseTask: {
                    self.openTask = nil
                    tab = .tasks
                } onSent: {
                    self.openTask = nil
                    showUploads()
                }
            } else if let openRecording {
                ReviewView(recording: openRecording, onClose: { self.openRecording = nil }, onSent: {
                    self.openRecording = nil
                    showUploads()
                })
            } else if let openReview {
                RecordingReviewView(review: openReview, onClose: { self.openReview = nil }, onPrepare: { task in
                    openTask = TaskFlow(preparing: task, on: model.tasks?.deviceID)
                    self.openReview = nil
                    openEarning = nil
                })
            } else if let openEarning {
                EarningView(earning: openEarning, onClose: { self.openEarning = nil }, onDecision: { openReview = model.review(of: $0) })
            } else if let openWithdrawal {
                WithdrawView(withdrawal: openWithdrawal) { self.openWithdrawal = nil }
            } else {
                sections
            }
        }
        .onChange(of: showsAccount) { AccessibilityNotification.ScreenChanged().post() }
        .onChange(of: openRecording?.id) { AccessibilityNotification.ScreenChanged().post() }
        .onChange(of: openReview?.id) { AccessibilityNotification.ScreenChanged().post() }
        .onChange(of: openEarning?.id) { AccessibilityNotification.ScreenChanged().post() }
        .onChange(of: openWithdrawal?.id) { AccessibilityNotification.ScreenChanged().post() }
        .onChange(of: openTask?.id) { AccessibilityNotification.ScreenChanged().post() }
    }

    private func open(_ task: TaskSummary) { openTask = TaskFlow(id: task.id) }
    private func openStatus(_ recording: ServerRecording) { openReview = model.review(of: recording.id) }

    private func showUploads() {
        segment = .upload
        tab = .production
    }

    private var sections: some View {
        VStack(spacing: 0) {
            ScreenHeader(title: tab.title) {
                if tab == .home { HeaderButton(icon: .account, label: .navAccount) { showsAccount = true } }
            }
            Group {
                switch tab {
                case .home: HomeView(tasks: tasks, onOpen: open, onStatus: openStatus, onUploads: showUploads) { tab = .earnings }
                case .tasks: TasksView(tasks: tasks, onOpen: open)
                case .record: RecordView(tasks: tasks, onOpen: open, onReview: { openRecording = $0 }) { tab = .tasks }
                case .production: ProductionView(segment: $segment, onReview: { openRecording = $0 }, onStatus: openStatus)
                case .earnings:
                    if let earnings = model.earnings { EarningsView(earnings: earnings, onOpen: { openEarning = $0 }, onWithdraw: { openWithdrawal = $0 }) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            TabBar(selection: $tab)
        }
        .background(palette.surfaceBase)
    }
}

struct ScreenHeader<Trailing: View>: View {
    let title: CaptureStringKey
    var onBack: (() -> Void)?
    @ViewBuilder let trailing: Trailing
    @Environment(LanguageSettings.self) private var text
    @Environment(\.palette) private var palette

    var body: some View {
        HStack {
            if let onBack { HeaderButton(icon: .back, label: .actionBack, action: onBack) }
            Text(text(title)).textStyle(.headline).foregroundStyle(palette.textPrimary).accessibilityAddTraits(.isHeader)
            Spacer()
            trailing
        }
        .padding(.leading, onBack == nil ? Space.lg : Space.xs)
        .padding(.trailing, Space.lg)
        .padding(.vertical, Space.xs)
        .frame(minHeight: CaptureTokens.Size.touchTarget + Space.sm)
    }
}

struct HeaderButton: View {
    let icon: Icon.Name
    let label: CaptureStringKey
    let action: () -> Void
    @Environment(LanguageSettings.self) private var text
    @Environment(\.palette) private var palette

    var body: some View {
        Button(action: action) {
            Icon(icon)
                .foregroundStyle(palette.textPrimary)
                .frame(minWidth: CaptureTokens.Size.touchTarget, minHeight: CaptureTokens.Size.touchTarget)
        }
        .accessibilityLabel(text(label))
    }
}

private struct TabBar: View {
    @Binding var selection: Tab
    @Environment(LanguageSettings.self) private var text
    @Environment(\.palette) private var palette

    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            ForEach(Tab.allCases, id: \.self) { tab in
                Button { selection = tab } label: { label(tab) }
                    .buttonStyle(.plain)
                    .accessibilityShowsLargeContentViewer {
                        Image(tab.icon.rawValue)
                        Text(text(tab.title))
                    }
                    // The viewer wraps the button in a second element, so the tab is described as a single one here.
                    .accessibilityElement(children: .ignore)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { selection = tab }
                    .accessibilityLabel(text(tab.title))
                    .accessibilityAddTraits(selection == tab ? .isSelected : [])
            }
        }
        .padding(.vertical, Space.xs)
        .frame(minHeight: CaptureTokens.Size.navBar)
        .background(alignment: .top) {
            palette.surfaceCard
                .overlay(alignment: .top) { palette.borderSubtle.frame(height: 1) }
                .ignoresSafeArea(edges: .bottom)
        }
        // Tab labels stop growing here; larger sizes get the large content viewer on long press.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isTabBar)
    }

    private func label(_ tab: Tab) -> some View {
        VStack(spacing: Space.xs) {
            if tab == .record {
                Icon(tab.icon)
                    .foregroundStyle(palette.onAccent)
                    .frame(width: CaptureTokens.Size.touchTarget, height: CaptureTokens.Size.touchTarget)
                    .background(palette.accent, in: Circle())
            } else {
                Icon(tab.icon)
                    .padding(.horizontal, Space.md)
                    .padding(.vertical, Space.xs)
                    // The selected tab is marked by shape as well as color.
                    .background(selection == tab ? palette.surfaceMuted : .clear, in: Capsule())
            }
            Text(text(tab.title)).textStyle(.caption).lineLimit(1).minimumScaleFactor(0.8)
        }
        .foregroundStyle(selection == tab ? palette.textLink : palette.textSecondary)
        .frame(maxWidth: .infinity, minHeight: CaptureTokens.Size.touchTarget)
        .contentShape(Rectangle())
    }
}
