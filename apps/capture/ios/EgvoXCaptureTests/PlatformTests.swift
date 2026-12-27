import CaptureCore
import Security
import UIKit
import XCTest
@testable import EgvoXCapture

final class PlatformTests: XCTestCase {
    private var keychain = Keychain()
    private var directory = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        // A service of its own, so tests never touch the app's items.
        keychain = Keychain(service: "tests.\(UUID().uuidString)")
        directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        for item in Keychain.Item.allCases { try keychain.remove(item) }
        try? FileManager.default.removeItem(at: directory)
    }

    private var session: Session {
        Session(accessToken: "access", refreshToken: "refresh", expiresAt: Date(timeIntervalSince1970: 1_800_000_000), userID: "u", email: "e")
    }

    func testSessionRoundTripAndProtection() throws {
        XCTAssertNil(try keychain.load())
        try keychain.save(session)
        try keychain.save(session)
        XCTAssertEqual(try keychain.load(), session)

        let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: keychain.service,
                                      kSecAttrSynchronizable: kSecAttrSynchronizableAny, kSecReturnAttributes: true]
        var result: CFTypeRef?
        XCTAssertEqual(SecItemCopyMatching(query as CFDictionary, &result), errSecSuccess)
        let attributes = try XCTUnwrap(result as? [CFString: Any])
        XCTAssertEqual(attributes[kSecAttrAccessible] as? String, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
        XCTAssertNotEqual(attributes[kSecAttrSynchronizable] as? Bool, true)

        try keychain.clear()
        XCTAssertNil(try keychain.load())
    }

    func testReinstallDropsOldKeychainItems() throws {
        try keychain.save(session)
        let guardian = InstallationGuard(directory: directory, keychain: keychain)
        try guardian.purgeLeftoversOfRemovedInstall()
        XCTAssertNil(try keychain.load())

        try keychain.save(session)
        try guardian.purgeLeftoversOfRemovedInstall()
        XCTAssertEqual(try keychain.load(), session, "Later launches keep the session")
    }

    @MainActor
    func testInstallIDIsStable() throws {
        XCTAssertEqual(try DeviceProfile.installID(keychain), try DeviceProfile.installID(keychain))
    }

    private var metric: Metric { Metric(.thermalState, value: 2, at: Date(timeIntervalSince1970: 1_800_000_000)) }

    func testDatabaseIsSealedAndSurvivesReopen() async throws {
        let folder = directory.appending(path: "db", directoryHint: .isDirectory)
        let first = LocalDatabase(directory: folder, keychain: keychain)
        try await first.enqueue(metric)

        let bytes = try Data(contentsOf: await first.fileURL)
        XCTAssertNil(bytes.range(of: Data("thermal_state_level".utf8)))
        XCTAssertEqual(try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)

        let rows = try await LocalDatabase(directory: folder, keychain: keychain).pending(limit: 10)
        XCTAssertEqual(rows.map(\.metric), [metric])
    }

    func testRowsAreUnreadableWithoutTheirKey() async throws {
        let folder = directory.appending(path: "db", directoryHint: .isDirectory)
        try await LocalDatabase(directory: folder, keychain: keychain).enqueue(metric)
        try keychain.set(Data(repeating: 7, count: 32), for: .databaseKey)
        let rows = try await LocalDatabase(directory: folder, keychain: keychain).pending(limit: 10)
        XCTAssertTrue(rows.isEmpty)
    }

    func testWipeRemovesFileAndKey() async throws {
        let folder = directory.appending(path: "db", directoryHint: .isDirectory)
        let database = LocalDatabase(directory: folder, keychain: keychain)
        try await database.enqueue(metric)
        await database.wipe()
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        XCTAssertNil(try keychain.data(.databaseKey))
        let rows = try await database.pending(limit: 10)
        XCTAssertTrue(rows.isEmpty, "The store works again for the next account")
    }

    func testQueueIsBounded() async throws {
        let database = LocalDatabase(directory: directory.appending(path: "db", directoryHint: .isDirectory), keychain: keychain)
        for _ in 0..<(LocalDatabase.metricLimit + 5) { try await database.enqueue(metric) }
        let rows = try await database.pending(limit: LocalDatabase.metricLimit * 2)
        XCTAssertEqual(rows.count, LocalDatabase.metricLimit)
        XCTAssertEqual(rows.first?.id, 6)
    }
}

final class BundleTests: XCTestCase {
    func testEveryStringExistsInBothLanguages() {
        for language in AppLanguage.allCases {
            for key in CaptureStringKey.allCases {
                XCTAssertNotEqual(language.text(key), key.rawValue, "\(language) \(key)")
            }
        }
        XCTAssertEqual(AppLanguage.id.text(.settingsVersion, "1.0"), "Versi 1.0")
    }

    func testBrandFontIsBundled() {
        for name in ["Inter-Regular", "Inter-Medium", "Inter-SemiBold", "Inter-Bold"] {
            XCTAssertNotNil(UIFont(name: name, size: 16), name)
        }
    }

    func testBundleAsksForNoLocation() {
        let keys = (Bundle.main.infoDictionary ?? [:]).keys
        XCTAssertFalse(keys.contains { $0.hasPrefix("NSLocation") })
    }
}
