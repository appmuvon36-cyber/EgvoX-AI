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
        phase = .registering
        let next: Phase
        do {
            let device = try await services.api.register(try DeviceProfile.registration(keychain: services.keychain))
            next = .ready(deviceID: device.id)
        } catch APIError.deviceRevoked {
            next = .deviceRevoked
        } catch {
            next = .registrationFailed(error as? APIError ?? .invalidResponse(requestID: nil))
        }
        // The session may have ended, or belong to someone else, by now.
        guard userID == user, phase == .registering else { return }
        phase = next
        await recordThermalState()
    }
}
