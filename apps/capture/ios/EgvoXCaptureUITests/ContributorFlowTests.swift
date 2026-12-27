import XCTest

/// Runs against `StubServer`; the app must be built with its endpoints set to http://localhost:8099.
@MainActor
final class ContributorFlowTests: XCTestCase {
    private var server: StubServer!
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        server = try StubServer()
        app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)"]
        app.launch()
        // The Keychain keeps the session of an earlier test.
        if app.buttons["Open profile and settings"].waitForExistence(timeout: 5) { signOut() }
        XCTAssertTrue(app.textFields["signin.email"].waitForExistence(timeout: 20))
    }

    override func tearDown() async throws { server.stop() }

    private func signIn(password: String = "correct") {
        app.textFields["signin.email"].tap()
        app.textFields["signin.email"].typeText("contributor@example.invalid")
        app.secureTextFields["signin.password"].tap()
        app.secureTextFields["signin.password"].typeText(password + "\n")
    }

    private func signOut() {
        app.buttons["Open profile and settings"].tap()
        let button = app.buttons["account.signout"]
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        while !button.isHittable { app.swipeUp() }
        button.tap()
        app.alerts.buttons["Sign out"].tap()
        XCTAssertTrue(app.textFields["signin.email"].waitForExistence(timeout: 10))
    }

    private func see(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let element = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        XCTAssertTrue(element.waitForExistence(timeout: 10), "Not shown: \(text)", file: file, line: line)
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testSignInNavigateAndSignOut() throws {
        capture("1-sign-in")
        signIn()
        see("Under review")
        capture("2-home")
        for (tab, name) in [("Tasks", "3-tasks"), ("Record", "4-record"), ("Production", "5-production"), ("Earnings", "6-earnings")] {
            app.buttons[tab].tap()
            see("Not available in this version")
            capture(name)
        }
        app.buttons["Home"].tap()
        app.buttons["Open profile and settings"].tap()
        see("Other phone")
        capture("7-account")

        app.buttons["Remove access"].firstMatch.tap()
        see("Remove access for Other phone?")
        app.alerts.buttons["Remove access"].tap()
        XCTAssertTrue(app.staticTexts["Other phone"].waitForNonExistence(timeout: 5))

        app.buttons["Bahasa Indonesia"].tap()
        see("Profil dan pengaturan")
        capture("8-account-id")
        app.buttons["English"].tap()
        app.buttons["Close"].tap()
        signOut()
    }

    func testSessionSurvivesRelaunch() throws {
        signIn()
        see("Under review")
        app.terminate()
        app.launch()
        see("Under review")
        signOut()
    }

    func testWrongPasswordIsExplained() throws {
        signIn(password: "wrong")
        see("Email or password does not match.")
        capture("9-wrong-password")
    }

    func testSecondFactor() throws {
        let factor = #"[{"id":"0b1f0c5e-6d0f-4a53-9a43-0d2f6f3b2c11","factor_type":"totp","status":"verified"}]"#
        let path = "POST /auth/v1/factors/0b1f0c5e-6d0f-4a53-9a43-0d2f6f3b2c11"
        server.reply("POST /auth/v1/token", 200, StubServer.session(factors: factor))
        server.reply("\(path)/challenge", 200, #"{"id":"challenge"}"#)
        server.reply("\(path)/verify", 200, StubServer.session())
        signIn()
        let code = app.textFields["mfa.code"]
        XCTAssertTrue(code.waitForExistence(timeout: 10))
        capture("10-second-factor")
        code.typeText("123456")
        app.buttons["mfa.submit"].tap()
        see("Under review")
        signOut()
    }

    func testRevokedDeviceIsLockedOut() throws {
        server.reply("POST /api/v1/capture/devices", 409, #"{"error":{"code":"device_revoked","message":"m"}}"#)
        signIn()
        see("Access from this phone was removed")
        XCTAssertFalse(app.buttons["Tasks"].exists)
        capture("11-revoked")
        app.buttons["Sign in"].tap()
        XCTAssertTrue(app.textFields["signin.email"].waitForExistence(timeout: 10))
    }

    func testAccessibilityAudit() throws {
        try app.performAccessibilityAudit()
        signIn()
        see("Under review")
        try app.performAccessibilityAudit()
        app.buttons["Open profile and settings"].tap()
        see("Other phone")
        try app.performAccessibilityAudit()
        app.buttons["Close"].tap()
        signOut()
    }
}
