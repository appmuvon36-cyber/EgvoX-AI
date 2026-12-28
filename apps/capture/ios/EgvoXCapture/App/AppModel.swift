import AVFoundation
import CaptureCore
import Foundation
import Observation

/// Top-level state of the app: who is signed in and whether this phone may work.
@MainActor
@Observable
final class AppModel {
    enum Phase: Equatable {
        case launching
        case misconfigured
        case signedOut(sessionExpired: Bool)
        case registering
        case registrationFailed(APIError)
        case deviceRevoked
        case ready(deviceID: String)
    }

    private(set) var phase: Phase = .launching
    private(set) var email = ""
    private(set) var services: AppServices?
    /// Tasks of the signed-in contributor on this phone. Set while the phase is `ready`.
    private(set) var tasks: TaskRepository?
    /// Recordings of this account on this phone. Set with `tasks`.
    private(set) var library: RecordingLibrary?
    private(set) var recordings: [RecordingRecord] = []
    private var userID: String?
    private var isEndingSession = false

    func start() async {
        guard services == nil, phase == .launching else { return }
        guard let services = try? AppServices() else {
            phase = .misconfigured
            return
        }
        self.services = services
        do { try await services.sessions.restore() } catch {
            // An unreadable session cannot be used or refreshed.
            try? services.keychain.clear()
        }
        for await state in await services.sessions.states() {
            await handle(state, services)
        }
    }

    /// Returns a challenge when the account needs a second factor.
    func signIn(email: String, password: String) async throws -> MFAChallenge? {
        try await services?.sessions.signIn(email: email, password: password)
    }

    func completeSignIn(_ challenge: MFAChallenge, code: String) async throws {
        try await services?.sessions.completeSignIn(challenge, code: code)
    }

    func signOut() async {
        guard let services, userID != nil else { return }
        isEndingSession = true
        if phase == .deviceRevoked {
            // The revoked installation stays revoked. The next sign-in registers a new one.
            try? services.keychain.remove(.installID)
        }
        await services.sessions.signOut()
    }

    func retryRegistration() async {
        guard let services else { return }
        await register(services)
    }

    /// Routes failures that change what the whole app may do. Everything else stays with the caller.
    func report(_ error: APIError) {
        if error == .deviceRevoked, userID != nil { phase = .deviceRevoked }
    }

    func loadRecordings() async {
        guard let library else { return }
        let found = (try? await library.recordings()) ?? []
        if self.library === library { recordings = found }
    }

    func discard(_ recording: RecordingRecord) async {
        try? await library?.delete(recording.id)
        await loadRecordings()
    }

    func recordThermalState() async {
        guard case .ready(let deviceID) = phase, let services else { return }
        let level = ProcessInfo.processInfo.thermalState.rawValue
        try? await services.database.enqueue(Metric(.thermalState, value: level, at: Date()))
        do { try await services.telemetry.flush(deviceID: deviceID) } catch {
            if let error = error as? APIError { report(error) }
        }
    }

    private func handle(_ state: SessionManager.State, _ services: AppServices) async {
        switch state {
        case .signedOut:
            let expired = userID != nil && !isEndingSession
            // Closed first, so an answer still on its way cannot be saved for the next account.
            await tasks?.close()
            tasks = nil
            // The files stay, encrypted and locked to the account (SEC-APP-9).
            library = nil
            recordings = []
            await services.database.wipe()
            isEndingSession = false
            userID = nil
            email = ""
            phase = .signedOut(sessionExpired: expired)
        case .signedIn(let id, let email):
            isEndingSession = false
            self.email = email
            // A token refresh also reports `signedIn`; only a new sign-in needs registration.
            guard userID != id else { return }
            userID = id
            // Not awaited: a sign-out must be handled even while registration is still running.
            Task { await register(services) }
        }
    }

    private func register(_ services: AppServices) async {
        guard phase != .registering, let user = userID else { return }
        // A phone that was registered before opens at once, also offline. Registration then runs in the background.
        let saved = (try? await services.database.cached(Self.deviceKey))?.data
        guard userID == user else { return }
        if let id = saved.flatMap({ UUID(uuidString: String(decoding: $0, as: UTF8.self)) }) { open(id, services) } else { phase = .registering }
        let next: Phase
        do {
            let device = try await services.api.register(try DeviceProfile.registration(keychain: services.keychain))
            guard let id = UUID(uuidString: device.id) else { throw APIError.invalidResponse(requestID: nil) }
            guard userID == user else { return }
            try? await services.database.cache(Data(device.id.utf8), for: Self.deviceKey)
            if phase == .registering { open(id, services) }
            await recordThermalState()
            return
        } catch APIError.deviceRevoked {
            next = .deviceRevoked
        } catch {
            next = .registrationFailed(error as? APIError ?? .invalidResponse(requestID: nil))
        }
        // The session may have ended, or belong to someone else, by now.
        guard userID == user, phase == .registering || next == .deviceRevoked else { return }
        phase = next
    }

    private static let deviceKey = "device"

    private func open(_ device: UUID, _ services: AppServices) {
        let api = CaptureAPI(api: services.api, deviceID: device) { try await DeviceProfile.registration(keychain: services.keychain) }
        tasks = TaskRepository(api: api, deviceID: device, cache: services.database)
        phase = .ready(deviceID: device.uuidString.lowercased())
        guard library == nil, let userID else { return }
        let library = RecordingLibrary(support: services.support, account: userID, keychain: services.keychain)
        self.library = library
        // iOS ends an app whose camera access is withdrawn in Settings.
        let cause: RecordingEvent.Interruption = PhoneState.access(.video) == .denied ? .permissionRevoked : .processKilled
        Task {
            try? await library.recover(closedBy: cause)
            await loadRecordings()
        }
    }
}
