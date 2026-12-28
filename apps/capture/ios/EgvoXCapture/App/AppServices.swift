import CaptureCore
import Foundation

/// Everything that needs a valid configuration, built once at launch.
struct AppServices: Sendable {
    let configuration: AppConfiguration
    let sessions: SessionManager
    let api: APIClient
    let keychain: Keychain
    let database: LocalDatabase
    /// Folder of the app for data that is not backed up.
    let support: URL
    let telemetry: TelemetryUploader
    let verifier: SignedArtifactVerifier
    let transport: URLSessionTransport
    let chunks: ChunkSender
    let models: ModelStore

    init(bundle: Bundle = .main) throws {
        #if DEBUG
        let allowsLoopback = true
        #else
        let allowsLoopback = false
        #endif
        configuration = try AppConfiguration(values: bundle.infoDictionary ?? [:], allowsLoopback: allowsLoopback)
        keychain = Keychain()
        support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        try InstallationGuard(directory: support, keychain: keychain).purgeLeftoversOfRemovedInstall()

        transport = URLSessionTransport()
        models = ModelStore(folder: support.appending(path: "Models", directoryHint: .isDirectory))
        chunks = ChunkSender(support: support, time: BackgroundTime())
        sessions = SessionManager(auth: AuthClient(configuration: configuration, transport: transport), store: keychain)
        api = APIClient(configuration: configuration, sessions: sessions, transport: transport, language: { AppLanguage.saved.rawValue })
        database = LocalDatabase(directory: support.appending(path: "Capture", directoryHint: .isDirectory), keychain: keychain)
        telemetry = TelemetryUploader(api: api, queue: database)

        guard let keys = bundle.url(forResource: "signing-keys", withExtension: "json") else { throw CocoaError(.fileNoSuchFile) }
        var trusted = try SigningKeys.parse(Data(contentsOf: keys))
        #if DEBUG
        trusted.merge(TestSupport.signingKeys) { pinned, _ in pinned }
        #endif
        verifier = SignedArtifactVerifier(trustedKeys: trusted)
    }
}
