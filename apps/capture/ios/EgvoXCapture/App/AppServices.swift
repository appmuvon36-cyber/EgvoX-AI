import CaptureCore
import Foundation

/// Everything that needs a valid configuration, built once at launch.
struct AppServices: Sendable {
    let configuration: AppConfiguration
    let sessions: SessionManager
    let api: APIClient
    let keychain: Keychain
    let database: LocalDatabase
    let telemetry: TelemetryUploader

    init(bundle: Bundle = .main) throws {
        #if DEBUG
        let allowsLoopback = true
        #else
        let allowsLoopback = false
        #endif
        configuration = try AppConfiguration(values: bundle.infoDictionary ?? [:], allowsLoopback: allowsLoopback)
        keychain = Keychain()
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        try InstallationGuard(directory: support, keychain: keychain).purgeLeftoversOfRemovedInstall()

        let transport = URLSessionTransport()
        sessions = SessionManager(auth: AuthClient(configuration: configuration, transport: transport), store: keychain)
        api = APIClient(configuration: configuration, sessions: sessions, transport: transport, language: { AppLanguage.saved.rawValue })
        database = LocalDatabase(directory: support.appending(path: "Capture", directoryHint: .isDirectory), keychain: keychain)
        telemetry = TelemetryUploader(api: api, queue: database)
    }
}
