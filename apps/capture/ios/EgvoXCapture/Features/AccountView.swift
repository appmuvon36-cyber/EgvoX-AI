import CaptureCore
import SwiftUI

struct AccountView: View {
    let onClose: () -> Void
    let onUploads: () -> Void

    @State private var confirmsSignOut = false
    @State private var showsPhones = false
    @Environment(AppModel.self) private var model
    @Environment(LanguageSettings.self) private var text
    @Environment(\.palette) private var palette

    var body: some View {
        if showsPhones { PhonesView { showsPhones = false } } else { account }
    }

    private var account: some View {
        @Bindable var language = text
        return VStack(spacing: 0) {
            ScreenHeader(title: .profileTitle) { HeaderButton(icon: .close, label: .actionClose, action: onClose) }
            ScrollView {
                VStack(spacing: Space.md) {
                    Card {
                        Text(model.email).textStyle(.bodyStrong).foregroundStyle(palette.textPrimary)
                    }
                    Card {
                        SectionTitle(.settingsLanguage)
                        Picker(text(.settingsLanguage), selection: $language.current) {
                            ForEach(AppLanguage.allCases, id: \.self) { Text(text($0.nameKey)).tag($0) }
                        }
                        .pickerStyle(.segmented)
                    }
                    VoiceCard()
                    UploadNetworkCard()
                    StorageCard()
                    DevicesCard { showsPhones = true }
                    Card {
                        WebLink(key: .settingsLegal, path: "legal")
                        // App Store guideline 5.1.1(v): deletion has to be reachable from the app. The web page holds the request form.
                        WebLink(key: .settingsPrivacy, path: "workspace", query: [URLQueryItem(name: "tab", value: "settings")])
                        WebLink(key: .settingsHelp, path: "resources")
                    }
                    Button(text(.signoutAction)) { confirmsSignOut = true }
                        .buttonStyle(.danger)
                        .accessibilityIdentifier("account.signout")
                    Text(text(.settingsVersion, DeviceProfile.appVersion)).textStyle(.caption).foregroundStyle(palette.textSecondary)
                }
                .padding(Space.lg)
            }
        }
        .background(palette.surfaceBase)
        .accessibilityAction(.escape, onClose)
        .alert(text(.signoutTitle), isPresented: $confirmsSignOut) {
            if model.recordings.isEmpty {
                Button(text(.signoutAction), role: .destructive) { Task { await model.signOut() } }
            } else {
                Button(text(.signoutOpenUploads), action: onUploads).keyboardShortcut(.defaultAction)
                Button(text(.signoutDelete), role: .destructive) { Task { await model.signOutAndDelete() } }
            }
            Button(text(.actionCancel), role: .cancel) {}
        } message: {
            if !model.recordings.isEmpty { Text(text(.signoutPendingBody, text.number(Decimal(model.recordings.count)))) }
        }
    }
}

private struct VoiceCard: View {
    @AppStorage(VoiceSettings.isOnKey) private var isOn = true
    @AppStorage(VoiceSettings.volumeKey) private var volume = 1.0
    @Environment(LanguageSettings.self) private var text
    @Environment(\.palette) private var palette

    /// The switch is there for silence, so the lowest volume can still be heard.
    var body: some View {
        Card {
            Toggle(isOn: $isOn) { Text(text(.settingsVoice)).textStyle(.bodyStrong).foregroundStyle(palette.textPrimary) }
                .tint(palette.actionPrimary)
                .frame(minHeight: CaptureTokens.Size.touchTarget)
            Text(text(.settingsVoiceNote)).textStyle(.bodySmall).foregroundStyle(palette.textSecondary)
            if isOn {
                Text(text(.settingsVoiceVolume)).textStyle(.label).foregroundStyle(palette.textPrimary).accessibilityHidden(true)
                Slider(value: $volume, in: 0.1...1, step: 0.1)
                    .tint(palette.actionPrimary)
                    .frame(minHeight: CaptureTokens.Size.touchTarget)
                    .accessibilityLabel(text(.settingsVoiceVolume))
            }
        }
    }
}

private struct UploadNetworkCard: View {
    @Environment(AppModel.self) private var model
    @Environment(LanguageSettings.self) private var text
    @Environment(\.palette) private var palette

    var body: some View {
        if let uploads = model.uploads {
            Card {
                SectionTitle(.settingsUploadNetwork)
                ForEach([false, true], id: \.self) { allowsMobile in
                    let isSelected = uploads.allowsMobile == allowsMobile
                    Button { model.setMobileData(allowsMobile) } label: {
                        HStack(spacing: Space.md) {
                            Text(text(allowsMobile ? .settingsUploadMobile : .settingsUploadWifi)).textStyle(.body).foregroundStyle(palette.textPrimary)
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
        }
    }
}

private struct StorageCard: View {
    @State private var used: Int64?
    @Environment(AppModel.self) private var model
    @Environment(LanguageSettings.self) private var text
    @Environment(\.palette) private var palette

    var body: some View {
        Card {
            ValueRow(label: text(.settingsStorage)) {
                if let used { Text(text(.settingsStorageUsed, text.bytes(used))).textStyle(.body).foregroundStyle(palette.textSecondary) }
            }
        }
        .task(id: model.recordings.map(\.id)) { used = await model.library?.usedBytes() }
    }
}

struct SectionTitle: View {
    private let key: CaptureStringKey
    @Environment(LanguageSettings.self) private var text
    @Environment(\.palette) private var palette

    init(_ key: CaptureStringKey) { self.key = key }

    var body: some View {
        Text(text(key)).textStyle(.title).foregroundStyle(palette.textPrimary).accessibilityAddTraits(.isHeader)
    }
}

private struct DevicesCard: View {
    let onPhones: () -> Void
    @State private var devices: [CaptureDevice]?
    @State private var error: ErrorMessage?
    @State private var revoking: CaptureDevice?
    @State private var isBusy = false
    @Environment(AppModel.self) private var model
    @Environment(LanguageSettings.self) private var text
    @Environment(\.palette) private var palette

    var body: some View {
        Card {
            SectionTitle(.settingsDevices)
            if let error {
                ErrorNotice(message: error)
                Button(text(.actionRetry)) { Task { await load() } }.buttonStyle(.secondary)
            }
            if let devices {
                ForEach(devices) { row($0) }
                if model.listing != .unavailable { Button(text(.phonesAction), action: onPhones).buttonStyle(.secondary) }
            } else if error == nil {
                ProgressLabel(key: .statusLoading)
            }
        }
        .task { await load() }
        .alert(text(.settingsDeviceRevokeTitle, revoking?.name ?? ""), isPresented: isConfirming, presenting: revoking) { device in
            Button(text(.settingsDeviceRevoke), role: .destructive) { Task { await revoke(device) } }
            Button(text(.actionCancel), role: .cancel) {}
        } message: { _ in Text(text(.settingsDeviceRevokeBody)) }
    }

    private var isConfirming: Binding<Bool> {
        Binding { revoking != nil } set: { if !$0 { revoking = nil } }
    }

    /// This phone has no revoke button: signing out is the way to stop using it.
    @ViewBuilder
    private func row(_ device: CaptureDevice) -> some View {
        let isCurrent = model.phase == .ready(deviceID: device.id)
        VStack(alignment: .leading, spacing: Space.sm) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(verbatim: device.name).textStyle(.bodyStrong).foregroundStyle(palette.textPrimary)
                Text(isCurrent ? text(.settingsDeviceThis) : text(.settingsDeviceLastActive, lastActive(device)))
                    .textStyle(.bodySmall).foregroundStyle(palette.textSecondary)
            }
            .accessibilityElement(children: .combine)
            if isCurrent {
                switch device.listing {
                case .unavailable: EmptyView()
                case .notListed: Text(text(.phoneNotListed)).textStyle(.bodySmall).foregroundStyle(palette.textSecondary)
                case .listed(let phone):
                    if phone.isRecommended {
                        StateBadge(key: .phoneRecommended, kind: .good)
                        PhoneAdvice(phone: phone)
                    }
                }
            }
            if !isCurrent {
                Button(text(.settingsDeviceRevoke)) { revoking = device }.buttonStyle(.danger).disabled(isBusy)
            }
        }
    }

    private func lastActive(_ device: CaptureDevice) -> String {
        device.lastSeenAt.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: text.current.locale))
    }

    private func load() async {
        await perform { api in
            let devices = try await api.devices()
            self.devices = devices
            if let current = devices.first(where: { model.phase == .ready(deviceID: $0.id) }) { model.listing = current.listing }
        }
    }

    private func revoke(_ device: CaptureDevice) async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        await perform { api in
            try await api.revokeDevice(device.id)
            devices?.removeAll { $0.id == device.id }
        }
    }

    private func perform(_ work: (APIClient) async throws -> Void) async {
        guard let api = model.services?.api else { return }
        error = nil
        do { try await work(api) } catch {
            guard !Task.isCancelled else { return }
            if let error = error as? APIError { model.report(error) }
            self.error = ErrorMessage(error)
        }
    }
}
