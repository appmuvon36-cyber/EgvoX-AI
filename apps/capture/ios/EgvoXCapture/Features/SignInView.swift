import CaptureCore
import SwiftUI

struct SignInView: View {
    let sessionExpired: Bool

    @State private var challenge: MFAChallenge?
    @Environment(\.palette) private var palette

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                BrandLockup()
                if let challenge {
                    CodeForm(challenge: challenge) { self.challenge = nil }
                } else {
                    PasswordForm(sessionExpired: sessionExpired) { challenge = $0 }
                }
            }
            .frame(maxWidth: 480)
            .padding(.horizontal, Space.lg)
            .padding(.vertical, Space.xxl)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        // Links keep 4.5:1 only on the card surface.
        .background(palette.surfaceCard)
    }
}

private struct PasswordForm: View {
    let sessionExpired: Bool
    let onChallenge: (MFAChallenge) -> Void

    private enum Field { case email, password }

    @State private var email = ""
    @State private var password = ""
    @State private var showsPassword = false
    @State private var isBusy = false
    @State private var error: ErrorMessage?
    @FocusState private var focus: Field?
    @Environment(AppModel.self) private var model
    @Environment(LanguageSettings.self) private var text
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            FormHeader(title: text(sessionExpired ? .sessionExpiredTitle : .signinTitle),
                       message: text(sessionExpired ? .sessionExpiredBody : .signinSubtitle))
            if let error { ErrorNotice(message: error) }

            VStack(alignment: .leading, spacing: Space.lg) {
                LabelledField(label: text(.signinEmailLabel)) {
                    TextField("", text: $email)
                        .textContentType(.username)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.next)
                        .focused($focus, equals: .email)
                        .onSubmit { focus = .password }
                        .accessibilityLabel(text(.signinEmailLabel))
                        .accessibilityIdentifier("signin.email")
                }
                LabelledField(label: text(.signinPasswordLabel)) {
                    HStack(spacing: Space.sm) {
                        Group {
                            if showsPassword {
                                TextField("", text: $password).textInputAutocapitalization(.never).autocorrectionDisabled()
                            } else {
                                SecureField("", text: $password)
                            }
                        }
                        .textContentType(.password)
                        .submitLabel(.go)
                        .focused($focus, equals: .password)
                        .onSubmit(submit)
                        .accessibilityLabel(text(.signinPasswordLabel))
                        .accessibilityIdentifier("signin.password")

                        Button {
                            showsPassword.toggle()
                            focus = .password
                        } label: {
                            Icon(showsPassword ? .hide : .show)
                                .foregroundStyle(palette.textSecondary)
                                .frame(minWidth: CaptureTokens.Size.touchTarget, minHeight: CaptureTokens.Size.touchTarget)
                        }
                        .accessibilityLabel(text(showsPassword ? .signinPasswordHide : .signinPasswordShow))
                    }
                }
            }

            VStack(spacing: Space.md) {
                Button(text(.signinAction), action: submit)
                    .buttonStyle(.primary)
                    .disabled(isBusy)
                    .accessibilityIdentifier("signin.submit")
                if isBusy { ProgressLabel(key: .signinProgress) }
                WebLink(key: .signinForgot, path: "forgot-password")
                WebLink(key: .signinRegister, path: "register")
            }
        }
    }

    private func submit() {
        guard !isBusy else { return }
        let address = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard address.wholeMatch(of: /[^@\s]+@[^@\s]+\.[^@\s]+/) != nil else { return fail(.signinErrorEmailFormat, .email) }
        guard !password.isEmpty else { return fail(.signinErrorPasswordEmpty, .password) }
        error = nil
        isBusy = true
        focus = nil
        Task {
            defer { isBusy = false }
            do {
                if let challenge = try await model.signIn(email: address, password: password) {
                    password = ""
                    onChallenge(challenge)
                }
            } catch {
                self.error = ErrorMessage(error)
            }
        }
    }

    private func fail(_ key: CaptureStringKey, _ field: Field) {
        error = .text(key)
        focus = field
    }
}

private struct CodeForm: View {
    let challenge: MFAChallenge
    let onCancel: () -> Void

    @State private var code = ""
    @State private var isBusy = false
    @State private var error: ErrorMessage?
    @FocusState private var isFocused: Bool
    @Environment(AppModel.self) private var model
    @Environment(LanguageSettings.self) private var text

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            FormHeader(title: text(.mfaTitle), message: text(.mfaBody))
            if let error { ErrorNotice(message: error) }
            LabelledField(label: text(.mfaLabel)) {
                TextField("", text: $code)
                    .textContentType(.oneTimeCode)
                    .keyboardType(.numberPad)
                    .monospacedDigit()
                    .focused($isFocused)
                    .accessibilityLabel(text(.mfaLabel))
                    .accessibilityIdentifier("mfa.code")
                    .onChange(of: code) { code = String(code.filter { $0.isASCII && $0.isNumber }.prefix(6)) }
            }
            VStack(spacing: Space.md) {
                Button(text(.mfaAction), action: submit)
                    .buttonStyle(.primary)
                    .disabled(isBusy || code.count != 6)
                    .accessibilityIdentifier("mfa.submit")
                if isBusy { ProgressLabel(key: .signinProgress) }
                Button(text(.actionCancel), action: onCancel).buttonStyle(.secondary).disabled(isBusy)
            }
        }
        .onAppear { isFocused = true }
    }

    private func submit() {
        error = nil
        isBusy = true
        Task {
            defer { isBusy = false }
            do { try await model.completeSignIn(challenge, code: code) } catch {
                code = ""
                self.error = ErrorMessage(error)
                isFocused = true
            }
        }
    }
}

/// The EgvoX logo with the product name. It always stands on white, because the logo has no dark variant.
private struct BrandLockup: View {
    @Environment(LanguageSettings.self) private var text

    var body: some View {
        HStack(spacing: Space.sm) {
            Image("BrandMark").resizable().scaledToFit().frame(width: 56, height: 56)
            Text(verbatim: "Capture").textStyle(.headline).foregroundStyle(Color("LaunchBackground"))
        }
        .padding(.trailing, Space.md)
        .background(.white, in: RoundedRectangle(cornerRadius: CaptureTokens.Radius.control))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text(.appName))
        .accessibilityAddTraits(.isImage)
    }
}

private struct FormHeader: View {
    let title: String
    let message: String
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            Text(title).textStyle(.headline).foregroundStyle(palette.textPrimary).accessibilityAddTraits(.isHeader)
            Text(message).textStyle(.body).foregroundStyle(palette.textSecondary)
        }
    }
}

struct LabelledField<Content: View>: View {
    let label: String
    @ViewBuilder let content: Content
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            Text(label).textStyle(.label).foregroundStyle(palette.textPrimary).accessibilityHidden(true)
            content
                .textStyle(.body)
                .foregroundStyle(palette.textPrimary)
                .padding(.horizontal, Space.md)
                .frame(minHeight: CaptureTokens.Size.primaryButton)
                .background(palette.surfaceCard, in: RoundedRectangle(cornerRadius: CaptureTokens.Radius.control))
                .overlay {
                    RoundedRectangle(cornerRadius: CaptureTokens.Radius.control).strokeBorder(palette.borderControl, lineWidth: 1)
                }
        }
    }
}

/// Opens a page of the EgvoX Web app in the browser, where the user has their own session.
struct WebLink: View {
    let key: CaptureStringKey
    let path: String
    var query: [URLQueryItem] = []
    @Environment(AppModel.self) private var model
    @Environment(LanguageSettings.self) private var text
    @Environment(\.palette) private var palette

    var body: some View {
        if let configuration = model.services?.configuration {
            Link(destination: configuration.webPage(path, query: query, language: text.current.rawValue)) {
                HStack(spacing: Space.sm) {
                    Text(text(key)).textStyle(.label)
                    Icon(.external)
                }
                .foregroundStyle(palette.textLink)
                .frame(minHeight: CaptureTokens.Size.touchTarget)
            }
        }
    }
}
