import AVFoundation
import CaptureCore
import Foundation
import Observation
import UIKit

/// Top-level state of the app: who is signed in and whether this phone may work.
@MainActor
@Observable
final class AppModel {
    /// Also reached by iOS when it wakes the app for uploads, before any screen exists.
    static let shared = AppModel()
    static let mobileDataKey = "upload-over-mobile"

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
    /// This phone in the server's phone list, as last answered.
    var listing = CaptureDevice.Listing.unavailable
    /// Tasks of the signed-in contributor on this phone. Set while the phase is `ready`.
    private(set) var tasks: TaskRepository?
    /// Recordings of this account on this phone. Set with `tasks`.
    private(set) var library: RecordingLibrary?
    private(set) var uploads: UploadQueue?
    private var reviews: ReviewRepository?
    private(set) var earnings: EarningsList?
    private var earningsRepository: EarningsRepository?
    private(set) var detection: Detection?
    /// Recordings that were already waiting when the contributor signed in again.
    private(set) var restored = 0
    private var hasSignedIn = false
    private var userID: String?
    private var isEndingSession = false

    func start() async {
        guard services == nil, phase == .launching else { return }
        guard let services = try? AppServices() else {
            phase = .misconfigured
            return
        }
        self.services = services
        services.chunks.setBackground(UIApplication.shared.applicationState == .background)
        await services.chunks.reset()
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

    /// All recordings on this phone, newest first.
    var recordings: [RecordingRecord] { uploads?.recordings ?? [] }

    func loadRecordings() async { await uploads?.reload() }
    func discard(_ recording: RecordingRecord) async { try? await uploads?.discard(recording.id) }

    /// The status of one recording on the server.
    func review(of recording: UUID) -> RecordingReview? {
        guard let reviews, let tasks else { return nil }
        return RecordingReview(id: recording, reviews: reviews, tasks: tasks, onError: { [weak self] in self?.report($0) },
                               onChange: { [weak self] in Task { await self?.uploads?.refreshHistory() } })
    }

    /// Only after the contributor confirmed it on a screen that names the number of recordings (SEC-APP-9).
    func signOutAndDelete() async {
        await uploads?.close()
        await library?.deleteAll()
        await signOut()
    }

    /// Uploads go on for a moment after the app has left the screen, and then through iOS.
    func setActive(_ isActive: Bool) {
        guard let services else { return }
        services.chunks.setBackground(!isActive)
        if isActive { Task { await detection?.sync() } }
        if isActive { services.chunks.time.end() } else if uploads?.isIdle == false { services.chunks.time.begin() }
        if !isActive, recordings.contains(where: \.state.isUnderway) { AppDelegate.scheduleUploads() }
    }

    func setMobileData(_ isAllowed: Bool) {
        UserDefaults.standard.set(isAllowed, forKey: Self.mobileDataKey)
        uploads?.allowsMobile = isAllowed
    }

    /// Returns when nothing is left that this phone could do now.
    func finishUploads() async {
        // The session, the recordings and the network state arrive within moments of a launch in the background.
        try? await Task.sleep(for: .seconds(5))
        while !Task.isCancelled, uploads?.isIdle == false { try? await Task.sleep(for: .seconds(1)) }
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
            await reviews?.close()
            reviews = nil
            await earningsRepository?.close()
            (earningsRepository, earnings) = (nil, nil)
            // The files stay, encrypted and locked to the account (SEC-APP-9).
            let uploads = uploads
            self.uploads = nil
            library = nil
            detection = nil
            restored = 0
            hasSignedIn = true
            await uploads?.close()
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
            listing = device.listing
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
        let detection = Detection(delivery: ModelDelivery(api: api, project: services.configuration.supabaseURL, transport: FileDownloader(),
                                                          store: services.models, device: Detection.device), library: library)
        self.detection = detection
        // iOS ends an app whose camera access is withdrawn in Settings.
        let cause: RecordingEvent.Interruption = PhoneState.access(.video) == .denied ? .permissionRevoked : .processKilled
        let tasks = tasks
        let uploader = RecordingUploader(api: api, project: services.configuration.supabaseURL, transport: services.transport, chunks: services.chunks)
        let reviews = ReviewRepository(capture: api, api: services.api, cache: services.database)
        self.reviews = reviews
        let earnings = EarningsRepository(capture: api, api: services.api, cache: services.database)
        earningsRepository = earnings
        self.earnings = EarningsList(repository: earnings, onError: { [weak self] in self?.report($0) })
        let uploads = UploadQueue(store: library, uploader: uploader, reviews: reviews, allowsMobile: UserDefaults.standard.bool(forKey: Self.mobileDataKey)) { task in
            try? await tasks?.tasks().value.first { $0.id == task }?.usableReservation(on: device, at: Date())?.id
        }
        uploads.onError = { [weak self] in self?.report($0) }
        self.uploads = uploads
        Task {
            try? await library.recover(closedBy: cause)
            await uploads.reload()
            Task { await detection.sync() }
            guard self.uploads === uploads else { return }
            if hasSignedIn { restored = recordings.count { $0.state.isUnderway } }
            uploads.start()
            for await network in PhoneState.uploadNetworks() {
                guard self.uploads === uploads else { return }
                uploads.network = network
            }
        }
    }
}
