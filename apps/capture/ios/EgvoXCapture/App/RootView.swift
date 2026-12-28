import CaptureCore
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(LanguageSettings.self) private var text
    @Environment(\.palette) private var palette
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(palette.surfaceBase.ignoresSafeArea())
            .overlay {
                // Hides account data from the app switcher.
                if scenePhase != .active { SplashView() }
            }
            .onChange(of: scenePhase) { if scenePhase != .inactive { model.setActive(scenePhase == .active) } }
            .onChange(of: model.phase) { AccessibilityNotification.ScreenChanged().post() }
            .onReceive(NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification)) { _ in
                Task { await model.recordThermalState() }
            }
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .launching:
            SplashView()
        case .misconfigured:
            StatusScreen(icon: .alert, title: text(.configMissingTitle), message: text(.configMissingBody)) {}
        case .signedOut(let sessionExpired):
            SignInView(sessionExpired: sessionExpired)
        case .registering:
            ProgressLabel(key: .deviceRegisterProgress)
        case .registrationFailed(let error):
            RegistrationFailedView(error: error)
        case .deviceRevoked:
            StatusScreen(icon: .phone, title: text(.deviceRevokedTitle), message: text(.deviceRevokedBody)) {
                Button(text(.signinAction)) { Task { await model.signOut() } }.buttonStyle(.primary)
            }
        case .ready:
            ShellView()
        }
    }
}

struct SplashView: View {
    var body: some View {
        ZStack {
            BrandGradientView().ignoresSafeArea()
            Image("LaunchMark")
        }
        .accessibilityHidden(true)
    }
}

private struct RegistrationFailedView: View {
    let error: APIError
    @Environment(AppModel.self) private var model
    @Environment(LanguageSettings.self) private var text

    var body: some View {
        StatusScreen(icon: .phone, title: text(.deviceRegisterFailedTitle), message: message) {
            Button(text(.actionRetry)) { Task { await model.retryRegistration() } }.buttonStyle(.primary)
            Button(text(.signoutAction)) { Task { await model.signOut() } }.buttonStyle(.secondary)
        }
    }

    private var message: String {
        if error == .offline { return text(.deviceRegisterFailedBody) }
        let message = ErrorMessage(error)
        return message.body(text) ?? message.title(text)
    }
}
