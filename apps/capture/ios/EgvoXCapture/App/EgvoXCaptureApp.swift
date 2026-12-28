import SwiftUI

@main
struct EgvoXCaptureApp: App {
    @UIApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var model = AppModel.shared
    @State private var language = LanguageSettings()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .environment(language)
                .environment(\.locale, language.current.locale)
                .task { await model.start() }
        }
    }
}
