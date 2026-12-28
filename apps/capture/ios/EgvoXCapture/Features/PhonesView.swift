import CaptureCore
import SwiftUI

/// Phones that suit Capture, from the server (FR-C-07). Advice only: no phone is refused for not being here.
struct PhonesView: View {
    private struct Brand: Identifiable {
        let id: String
        var phones: [PhoneModel]
    }

    let onBack: () -> Void
    @State private var phones: [PhoneModel]?
    @State private var error: ErrorMessage?
    @State private var showsIPhones = true
    @Environment(AppModel.self) private var model
    @Environment(LanguageSettings.self) private var text
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(spacing: 0) {
            ScreenHeader(title: .phonesTitle, onBack: onBack) {}
            ScrollView {
                VStack(alignment: .leading, spacing: Space.md) {
                    Paragraph(text(.phonesBody))
                    Picker(text(.phonesTitle), selection: $showsIPhones) {
                        Text(text(.phonesAndroid)).tag(false)
                        Text(text(.phonesIphone)).tag(true)
                    }
                    .pickerStyle(.segmented)
                    if let error {
                        ErrorNotice(message: error)
                        Button(text(.actionRetry)) { Task { await load() } }.buttonStyle(.secondary)
                    } else if phones == nil {
                        ProgressLabel(key: .statusLoading)
                    } else if brands.isEmpty {
                        Paragraph(text(.phonesEmpty))
                    }
                    ForEach(brands) { brand in
                        Card {
                            Text(verbatim: brand.id).textStyle(.title).foregroundStyle(palette.textPrimary).accessibilityAddTraits(.isHeader)
                            ForEach(brand.phones) { row($0) }
                        }
                    }
                }
                .padding(Space.lg)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(palette.surfaceBase)
        .accessibilityAction(.escape, onBack)
        .onAppear { AccessibilityNotification.ScreenChanged().post() }
        .task { await load() }
    }

    /// In the order of the server.
    private var brands: [Brand] {
        var brands: [Brand] = []
        for phone in phones ?? [] where phone.isIPhone == showsIPhones {
            if let index = brands.firstIndex(where: { $0.id == phone.brand }) { brands[index].phones.append(phone) } else {
                brands.append(Brand(id: phone.brand, phones: [phone]))
            }
        }
        return brands
    }

    private func row(_ phone: PhoneModel) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(verbatim: phone.name).textStyle(.bodyStrong).foregroundStyle(palette.textPrimary)
            if phone.id == model.listing.phone?.id { StateBadge(key: .settingsDeviceThis, kind: .neutral) }
            PhoneAdvice(phone: phone)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func load() async {
        guard let api = model.services?.api, case .ready(let device) = model.phase else { return }
        error = nil
        do { phones = try await api.recommendedPhones(deviceID: device) } catch {
            guard !Task.isCancelled else { return }
            model.report(error)
            self.error = ErrorMessage(error)
        }
    }
}

/// Why the camera suits Capture, and who says so.
struct PhoneAdvice: View {
    let phone: PhoneModel
    @Environment(LanguageSettings.self) private var text
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            if let note = phone.cameraNote { Text(verbatim: note.text(text.code)).textStyle(.body).foregroundStyle(palette.textPrimary) }
            Text(text(phone.isTested ? .phoneSourceTested : .phoneSourcePublished)).textStyle(.bodySmall).foregroundStyle(palette.textSecondary)
        }
    }
}
