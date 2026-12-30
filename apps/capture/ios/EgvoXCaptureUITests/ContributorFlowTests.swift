import XCTest

/// Runs against `StubServer`; the app must be built with its endpoints set to http://localhost:8099.
@MainActor
final class ContributorFlowTests: XCTestCase {
    private static let email = "contributor@example.invalid"

    private var server: StubServer!
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        server = try StubServer()
        app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-headstrap-tutorial-seen", "NO"]
        app.launchEnvironment = ["EGVOX_TEST_SIGNING_KEYS": TaskFixture.signingKeys, "EGVOX_TEST_CAMERA": "1"]
        app.resetAuthorizationStatus(for: .camera)
        app.launch()
        // The Keychain keeps the session of an earlier test.
        if app.buttons["Open profile and settings"].waitForExistence(timeout: 5) { signOut() }
        XCTAssertTrue(app.textFields["signin.email"].waitForExistence(timeout: 20))
    }

    override func tearDown() async throws { server.stop() }

    private func signIn(password: String = "correct") {
        type(Self.email, into: app.textFields["signin.email"])
        type(password + "\n", into: app.secureTextFields["signin.password"])
        // After the sign-in, iOS may offer to save the password on top of the app, and takes its time on a slow machine.
        _ = app.buttons["Open profile and settings"].waitForExistence(timeout: 10)
        for _ in 0..<5 {
            for owner in [app!, Self.system] {
                let later = owner.buttons["Not Now"]
                guard later.exists else { continue }
                later.tap()
                _ = later.waitForNonExistence(timeout: 5)
                return
            }
            Thread.sleep(forTimeInterval: 1)
        }
    }

    private static let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    /// What is on the screen, with anything that iOS shows above the app.
    private var screen: String { "\(app.debugDescription.prefix(6000))\nSYSTEM \(Self.system.debugDescription.prefix(4000))" }

    /// On a slow machine a tap can come before the field is ready for the keyboard.
    private func type(_ text: String, into field: XCUIElement) {
        for _ in 0..<3 {
            field.tap()
            let focus = expectation(for: NSPredicate(format: "hasKeyboardFocus == true"), evaluatedWith: field)
            if XCTWaiter.wait(for: [focus], timeout: 5) == .completed { break }
        }
        field.typeText(text)
    }

    private func signOut() {
        // The account button is on Home only.
        if !app.buttons["Open profile and settings"].waitForExistence(timeout: 2) { tap("Home") }
        tap("Open profile and settings")
        let button = app.buttons["account.signout"]
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        while !button.isHittable { app.swipeUp() }
        button.tap()
        // A test that failed may have left a recording.
        let delete = app.alerts.buttons["Sign out and delete"]
        if delete.waitForExistence(timeout: 2) { delete.tap() } else { app.alerts.buttons["Sign out"].tap() }
        XCTAssertTrue(app.textFields["signin.email"].waitForExistence(timeout: 10))
    }

    private func see(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let element = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        XCTAssertTrue(element.waitForExistence(timeout: 10), "Not shown: \(text)\n\(screen)", file: file, line: line)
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
        // XCTest also lists the parts inside an element, with the same label.
        app.buttons["Production"].firstMatch.tap()
        see("No recordings yet")
        capture("5-production")
        server.reply(EarningsFixture.summaryRoute, 404, "{}")
        app.buttons["Earnings"].firstMatch.tap()
        see("Not available in this version")
        capture("6-earnings")
        app.buttons["Home"].firstMatch.tap()
        app.buttons["Open profile and settings"].tap()
        see("Other phone")
        XCTAssertTrue(app.descendants(matching: .any)["Privacy and account deletion"].firstMatch.exists)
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

    private func openTask() {
        app.buttons["Tasks"].firstMatch.tap()
        see(TaskFixture.title)
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", TaskFixture.title)).firstMatch.tap()
        see("Task details")
    }

    private func tap(_ label: String, file: StaticString = #filePath, line: UInt = #line) {
        let button = app.buttons[label].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 10), "No button: \(label)\n\(screen)", file: file, line: line)
        for _ in 0..<12 where !button.isHittable { app.swipeUp() }
        button.tap()
    }

    /// The boxes are toggles to assistive technology; XCTest may list them as switches or buttons.
    private func check(_ label: String) {
        let box = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@ AND (elementType == %d OR elementType == %d)", label,
                                                                        XCUIElement.ElementType.switch.rawValue, XCUIElement.ElementType.button.rawValue)).firstMatch
        XCTAssertTrue(box.waitForExistence(timeout: 10), "No box: \(label)\n\(screen)")
        for _ in 0..<12 where !box.isHittable { app.swipeUp() }
        box.tap()
    }

    func testReserveAgreeAndPrepare() throws {
        signIn()
        see("Under review")
        app.buttons["Record"].firstMatch.tap()
        see("Take a task before you record")
        capture("20-record-no-task")
        app.buttons["Tasks"].firstMatch.tap()
        see(TaskFixture.title)
        capture("21-tasks")
        app.buttons["Category"].firstMatch.tap()
        app.buttons["Laundry"].firstMatch.tap()
        see(TaskFixture.title)
        openTask()
        see("Fold the towel so that both hands stay visible.")
        capture("22-task")

        server.reply(TaskFixture.detailRoute, 200, TaskFixture.detail(reservation: "HELD"))
        server.reply("GET /api/v1/capture/tasks", 200, TaskFixture.list(reservation: "HELD"))
        tap("Take task")
        see("Reserved for")
        capture("23-reserved")

        tap("Prepare recording")
        see("Do not record people who have not given consent.")
        capture("24-consent")
        XCTAssertFalse(app.buttons["Agree and continue"].isEnabled)
        check("I have read and agree to these rules and documents.")
        XCTAssertFalse(app.buttons["Agree and continue"].isEnabled)
        check("I am at least 99 years old.")
        XCTAssertTrue(app.buttons["Agree and continue"].isEnabled)
        capture("25-consent-checked")
        server.reply(TaskFixture.detailRoute, 200, TaskFixture.detail(reservation: "HELD", accepted: true))
        tap("Agree and continue")

        see("This phone can record this task.")
        capture("26-phone-check")
        tap("Continue")
        see("Step 1 of 3")
        capture("27-headstrap")
        tap("Skip tutorial")
        see("uses the camera only while")
        capture("28-camera-permission")
        tap("Not now")
        see("Record a 5-second test")
        XCTAssertFalse(app.buttons["Start recording"].isEnabled)
        capture("29-preflight")
        app.buttons["Back"].tap()
        app.buttons["Back"].tap()
        app.buttons["Home"].firstMatch.tap()
        see("Active task")
        capture("30-home-active")
        signOut()
    }

    private func skipTutorial() {
        let skip = app.buttons["Skip tutorial"]
        guard skip.waitForExistence(timeout: 5) else { return }
        skip.tap()
        // A tap while the screen is still arriving can be lost.
        if !skip.waitForNonExistence(timeout: 3) { skip.tap() }
    }

    /// From a reserved task with accepted rules to the checklist, with camera access.
    private func openRecorder() {
        app.buttons["Record"].firstMatch.tap()
        tap("Prepare recording")
        see("Task details")
        tap("Prepare recording")
        see("This phone can record this task.")
        tap("Continue")
        skipTutorial()
        if app.buttons["Record a 5-second test"].waitForExistence(timeout: 3) { return }
        tap("Allow camera")
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons.matching(NSPredicate(format: "label IN {'Allow', 'OK'}")).firstMatch
        XCTAssertTrue(allow.waitForExistence(timeout: 10), app.debugDescription)
        allow.tap()
        see("Record a 5-second test")
    }

    /// The drawn frames are encoded at 1 Mbit/s, and the task takes 1 to 2 minutes.
    func testVideoSizeLimitIsSaidBeforeRecording() throws {
        server.reply("GET /api/v1/capture/tasks", 200, TaskFixture.list(reservation: "HELD"))
        server.reply(TaskFixture.detailRoute, 200, TaskFixture.detail(reservation: "HELD", accepted: true))
        server.reply(TaskFixture.bundleRoute, 200, TaskFixture.bundle(maxVideoBytes: 5_000_000))
        signIn()
        see("Under review")
        openRecorder()
        see("This phone cannot record this task right now.")
        XCTAssertFalse(app.buttons["Start recording"].isEnabled)
        capture("81-too-large")
        app.buttons["Back"].tap()
        server.reply(TaskFixture.bundleRoute, 200, TaskFixture.bundle(maxVideoBytes: 9_000_000))
        tap("Prepare recording")
        see("This phone can record this task.")
        tap("Continue")
        skipTutorial()
        see("can be up to 1 minute, 11 seconds")
        capture("82-shorter-maximum")
        let blocked = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'This phone cannot record this task right now.'"))
        XCTAssertEqual(blocked.count, 0)
    }

    func testRecordInterruptReviewAndRecover() throws {
        server.reply("GET /api/v1/capture/tasks", 200, TaskFixture.list(reservation: "HELD"))
        server.reply(TaskFixture.detailRoute, 200, TaskFixture.detail(reservation: "HELD", accepted: true))
        signIn()
        see("Under review")
        openRecorder()
        XCTAssertFalse(app.buttons["Start recording"].isEnabled, "The headstrap position is not confirmed yet")
        check("Both hands are in view")
        XCTAssertTrue(app.buttons["Start recording"].isEnabled)
        capture("40-preflight-ready")

        tap("Record a 5-second test")
        XCTAssertTrue(app.buttons["Play video"].waitForExistence(timeout: 30), screen)
        capture("41-test")

        tap("Start recording")
        see("Recording starts in")
        capture("42-countdown")
        tap("Cancel")
        see("Record a 5-second test")
        tap("Start recording")
        see("Recording starts in")
        let stop = app.buttons["record.stop"]
        XCTAssertTrue(stop.waitForExistence(timeout: 20), screen)
        sleep(4)
        capture("43-recording")

        // A tap asks first, and the recording goes on.
        stop.tap()
        see("Stop recording?")
        capture("44-stop-question")
        app.alerts.buttons["Keep recording"].tap()

        XCUIDevice.shared.press(.home)
        sleep(2)
        app.activate()
        see("The app moved to the background.")
        capture("45-paused")
        tap("Resume recording")
        XCTAssertTrue(stop.waitForExistence(timeout: 10))
        sleep(3)
        stop.press(forDuration: 1.5)
        XCTAssertTrue(app.staticTexts["Video file is complete"].waitForExistence(timeout: 30), screen)
        capture("46-review")
        tap("Play video")
        XCTAssertTrue(app.buttons["Pause video"].waitForExistence(timeout: 10), screen)

        // Another recording, during which the app is closed.
        tap("Record again")
        see("This cannot be undone.")
        app.alerts.buttons["Discard recording"].tap()
        see("Record a 5-second test")
        check("Both hands are in view")
        tap("Start recording")
        XCTAssertTrue(stop.waitForExistence(timeout: 20))
        sleep(4)
        app.terminate()
        app.launch()
        app.buttons["Record"].firstMatch.tap()
        see("The app was closed while recording.")
        capture("47-recovered")
        tap("Review recording")
        see("Video file is complete")
        tap("Discard recording")
        app.alerts.buttons["Discard recording"].tap()
        XCTAssertTrue(app.staticTexts["The app was closed while recording."].waitForNonExistence(timeout: 10))
        signOut()
    }

    func testTaskThatCannotBeTakenSaysWhy() throws {
        server.reply(TaskFixture.detailRoute, 200, TaskFixture.detail(reasons: ["identity_not_verified", "a_new_reason"]))
        signIn()
        see("Under review")
        openTask()
        see("Finish your identity verification.")
        XCTAssertFalse(app.buttons["Take task"].isEnabled)
        capture("31-ineligible")
        app.buttons["Back"].tap()

        server.reply(TaskFixture.detailRoute, 200, TaskFixture.detail(legal: false))
        openTask()
        see("Country rules are not available yet")
        XCTAssertFalse(app.buttons["Take task"].isEnabled)
        capture("32-rules-missing")
        app.buttons["Back"].tap()
        signOut()
    }

    func testUnsignedInstructionsStopTheTask() throws {
        server.reply(TaskFixture.detailRoute, 200, TaskFixture.detail(reservation: "HELD", accepted: true))
        server.reply(TaskFixture.bundleRoute, 200, TaskFixture.bundle(tampered: true))
        signIn()
        see("Under review")
        openTask()
        tap("Prepare recording")
        see("The recording instructions could not be verified. Download them again.")
        XCTAssertFalse(app.buttons["Continue"].exists)
        capture("33-signature-refused")
        app.buttons["Back"].tap()
        app.buttons["Back"].tap()
        signOut()
    }

    func testRegisteredPhoneOpensOffline() throws {
        server.reply("GET /api/v1/capture/tasks", 200, TaskFixture.list(reservation: "HELD"))
        server.reply(TaskFixture.detailRoute, 200, TaskFixture.detail(reservation: "HELD"))
        signIn()
        see("Under review")
        openTask()
        see("Reserved for")
        app.terminate()
        server.setOffline(true)
        app.launch()
        openTask()
        see("You are offline")
        see("Connect to the internet to check that this task is still open.")
        XCTAssertFalse(app.buttons["Release reservation"].isEnabled)
        capture("34-offline")
        server.setOffline(false)
        app.buttons["Back"].tap()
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

    /// Findings that were checked by hand and accepted. Evidence: docs/engineering/CAPTURE_PHASE_C2_IOS.md.
    private static func isReviewed(_ issue: XCUIAccessibilityAuditIssue) -> Bool {
        switch issue.element?.label {
        // The product name is part of the logo.
        case "Capture": issue.auditType == .contrast
        // An email address is not prose.
        case email: issue.auditType == .sufficientElementDescription
        // Tab labels stop growing at xLarge and use the large content viewer, like the system tab bar. Labels meet 4.5:1 and
        // icons 3:1; the audit measures both, and the shape behind the icon, as one text.
        case "Home", "Tasks", "Record", "Production", "Earnings": issue.auditType.isSubset(of: [.dynamicType, .contrast])
        // Drawn icon and label measured as one text: the white label on the dark bar has at least 12:1, the white square on red 6:1.
        case "Hold to stop": issue.auditType == .contrast
        default: false
        }
    }

    /// Reports every finding with its element instead of stopping at the first. A finding without an element cannot be
    /// traced and may be from a screen that was still changing, so the audit runs once more and the second result counts.
    private func audit(_ screen: String) throws -> [String] {
        let first = try findings(on: screen)
        guard first.contains(where: { $0.isGone }) else { return first.map { $0.text } }
        let second = try findings(on: screen)
        print("Audit repeated: \(first.map { $0.text }), then \(second.map { $0.text })")
        guard second.contains(where: { $0.isGone }) else { return second.map { $0.text } }
        let sizes = app.descendants(matching: .any).allElementsBoundByIndex.filter { !$0.label.isEmpty && $0.frame.height < 44 }
        return second.map { $0.text } + ["\(screen), low elements: \(sizes.map { "\($0.elementType.rawValue) \($0.label): \($0.frame)" })"]
    }

    private func findings(on screen: String) throws -> [(text: String, isGone: Bool)] {
        var findings: [(text: String, isGone: Bool)] = []
        try app.performAccessibilityAudit { issue in
            if Self.isReviewed(issue) { return true }
            let element = issue.element?.debugDescription.prefix(300)
            findings.append(("\(screen): \(issue.compactDescription) \(issue.detailedDescription) [\(element ?? "no element")]", element == nil))
            return true
        }
        return findings
    }

    /// The names are made up. The list exists only on the server (FR-C-07).
    func testRecommendedPhones() throws {
        func phone(_ last: Int, _ platform: String, _ brand: String, _ name: String, _ source: String = "published_specification") -> String {
            """
            {"id":"00000000-0000-4000-8000-0000000000f\(last)","platform":"\(platform)","brand":"\(brand)","name":"\(name)","recommendation":"recommended",
            "camera_note":{"en":"Synthetic note \(last)","id":"Catatan uji \(last)"},"verification":"\(source)"}
            """
        }
        let mine = phone(1, "ios", "Test brand", "Test phone One", "team_tested")
        let device = StubServer.device(StubServer.deviceID, "Test9,1", phone: ",\"phone_model\":" + mine)
        server.reply("POST /api/v1/capture/devices", 200, device)
        server.reply("GET /api/v1/capture/devices", 200, "{\"items\":[\(device)],\"next_cursor\":null}")
        let phones = [phone(2, "android", "Robot brand", "Robot phone"), mine, phone(3, "ios", "Test brand", "Test phone Two")]
        server.reply("GET /api/v1/capture/phone-models", 200, "{\"items\":[" + phones.joined(separator: ",") + "]}")
        signIn()
        see("Under review")
        app.buttons["Open profile and settings"].tap()
        see("Test brand Test phone One")
        see("Tested by the EgvoX team")
        tap("See recommended phones")
        see("Test phone Two")
        see("According to published specifications")
        XCTAssertFalse(app.staticTexts["Robot phone"].exists)
        capture("80-phones")
        let findings = try audit("phones")
        app.buttons["Android"].tap()
        if !app.staticTexts["Robot brand"].waitForExistence(timeout: 5) { app.buttons["Android"].tap() }
        see("Synthetic note 2")
        app.buttons["Back"].tap()
        see("Profile and settings")
        XCTAssertTrue(findings.isEmpty, findings.joined(separator: "\n"))
    }

    func testAccessibilityAudit() throws {
        var findings = try audit("sign-in")
        signIn()
        see("Under review")
        findings += try audit("home")
        app.buttons["Open profile and settings"].tap()
        // The audit changes the text size and restores it, and a tap during that relayout is lost.
        if !app.buttons["account.signout"].waitForExistence(timeout: 5) { app.buttons["Open profile and settings"].tap() }
        see("Other phone")
        findings += try audit("account")
        app.buttons["Close"].tap()
        app.buttons["Tasks"].firstMatch.tap()
        if !app.buttons["Category"].waitForExistence(timeout: 5) { app.buttons["Tasks"].firstMatch.tap() }
        see(TaskFixture.title)
        findings += try audit("tasks")
        app.buttons["Tasks"].firstMatch.tap()
        server.reply(TaskFixture.detailRoute, 200, TaskFixture.detail(reservation: "HELD"))
        openTask()
        see("Reserved for")
        findings += try audit("task")
        tap("Prepare recording")
        if !app.staticTexts["People nearby"].waitForExistence(timeout: 5) { tap("Prepare recording") }
        see("Do not record people who have not given consent.")
        findings += try audit("consent")
        app.buttons["Back"].tap()
        if !app.buttons["Prepare recording"].waitForExistence(timeout: 5) { app.buttons["Back"].tap() }
        app.buttons["Back"].tap()
        XCTAssertTrue(findings.isEmpty, findings.joined(separator: "\n"))
        signOut()
    }

    /// The countdown runs out by itself: on a slow machine it can end before a tap on its button.
    private func startRecording() {
        check("Both hands are in view")
        tap("Start recording")
        see("Recording starts in")
        XCTAssertTrue(app.buttons["record.stop"].waitForExistence(timeout: 20), screen)
    }

    private func discardReviewed() {
        tap("Discard recording")
        app.alerts.buttons["Discard recording"].tap()
        XCTAssertTrue(app.buttons["Open profile and settings"].waitForExistence(timeout: 2) || app.buttons["Back"].waitForExistence(timeout: 10))
        if app.buttons["Back"].exists { app.buttons["Back"].tap() }
        signOut()
    }

    func testCameraScreensAccessibilityAudit() throws {
        server.reply("GET /api/v1/capture/tasks", 200, TaskFixture.list(reservation: "HELD"))
        server.reply(TaskFixture.detailRoute, 200, TaskFixture.detail(reservation: "HELD", accepted: true))
        signIn()
        see("Under review")
        openRecorder()
        var findings = try audit("preparation")
        startRecording()
        findings += try audit("recording")
        XCUIDevice.shared.press(.home)
        sleep(2)
        app.activate()
        see("Recording paused")
        findings += try audit("paused")
        tap("Finish and review")
        XCTAssertTrue(app.staticTexts["Video file is complete"].waitForExistence(timeout: 30))
        findings += try audit("review")
        discardReviewed()
        XCTAssertTrue(findings.isEmpty, findings.joined(separator: "\n"))
    }

    /// Signs in, records a few seconds and opens the review.
    private func recordOne() {
        server.reply("GET /api/v1/capture/tasks", 200, TaskFixture.list(reservation: "HELD"))
        server.reply(TaskFixture.detailRoute, 200, TaskFixture.detail(reservation: "HELD", accepted: true))
        signIn()
        see("Under review")
        openRecorder()
        startRecording()
        sleep(3)
        app.buttons["record.stop"].press(forDuration: 1.5)
        see("Video file is complete")
    }

    func testSendPauseAndConfirm() throws {
        recordOne()
        see("until EgvoX has received the whole file")
        capture("60-review-send")
        let session = "POST /api/v1/capture/recordings/00000000-0000-4000-8000-0000000000aa/upload-session"
        server.reply(session, 503, "{}")
        tap("Send recording")
        see("Pause upload")
        tap("Pause upload")
        see("Paused by you.")
        capture("61-paused")
        let findings = try audit("uploads")

        app.terminate()
        app.launch()
        see("Open uploads")
        capture("62-home-uploads")
        app.buttons["Open profile and settings"].tap()
        see("Wi-Fi only")
        capture("63-settings")
        let button = app.buttons["account.signout"]
        for _ in 0..<12 where !button.isHittable { app.swipeUp() }
        button.tap()
        see("Recordings not yet uploaded: 1.")
        capture("64-sign-out-pending")
        app.alerts.buttons["Open uploads"].tap()

        server.restore(session)
        tap("Resume upload")
        see("No recordings yet")
        XCTAssertTrue(server.hasRecording)
        app.buttons["Status"].tap()
        see("Uploaded")
        capture("65-status")
        signOut()
        XCTAssertTrue(findings.isEmpty, findings.joined(separator: "\n"))
    }

    func testUploadGoesOnInTheBackground() throws {
        recordOne()
        server.delayChunks(1)
        tap("Send recording")
        see("Uploading")
        capture("66-uploading")
        XCUIDevice.shared.press(.home)
        for _ in 0..<90 where !server.hasRecording { sleep(1) }
        XCTAssertTrue(server.hasRecording)
        app.activate()
        see("No recordings yet")
        signOut()
    }

    func testRefusedRecordingStaysUntilSignOutDeletesIt() throws {
        recordOne()
        server.reply("POST /api/v1/capture/recordings", 409, #"{"error":{"code":"slot_already_recorded","message":"","details":{},"request_id":"test"}}"#)
        tap("Send recording")
        see("This reservation already has a recording.")
        see("Not sent yet")
        XCTAssertTrue(app.buttons["Discard recording"].exists)
        capture("67-refused")
        signOut()
        signIn()
        see("Under review")
        app.buttons["Production"].firstMatch.tap()
        see("No recordings yet")
        signOut()
    }

    /// The signed models are fetched for real; only what they would see is scripted.
    func testGuidanceIsShownAndReviewed() throws {
        app.terminate()
        app.launchEnvironment["EGVOX_TEST_DETECTOR"] = "1"
        app.launch()
        server.reply("GET /api/v1/capture/tasks", 200, TaskFixture.list(reservation: "HELD"))
        server.reply(TaskFixture.detailRoute, 200, TaskFixture.detail(reservation: "HELD", accepted: true))
        server.reply(TaskFixture.bundleRoute, 200, TaskFixture.bundle(guided: true))
        signIn()
        see("Under review")
        openRecorder()
        sleep(3)
        startRecording()
        see("Add some test light.")
        see("Towel, visible")
        see("Hands in view: 1")
        XCTAssertTrue(app.staticTexts["Phone suggestion"].exists)
        XCTAssertTrue(app.staticTexts["Voice on"].exists)
        capture("53-guidance-visible")
        see("Towel, not visible")
        see("Show the test towel.")
        capture("54-guidance-missing")
        var findings = try audit("guidance")
        app.buttons["record.stop"].press(forDuration: 1.5)
        see("Video file is complete")
        see("Phone suggestion. EgvoX QA makes the final decision.")
        see("Towel · Object not visible")
        see("Too dark")
        capture("55-guidance-review")
        findings += try audit("guidance review")
        discardReviewed()
        XCTAssertTrue(findings.isEmpty, findings.joined(separator: "\n"))
    }

    private func openStatus() {
        app.buttons["Production"].firstMatch.tap()
        app.buttons["Status"].tap()
        let card = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", TaskFixture.title)).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10), screen)
        card.tap()
        see("Recording status")
    }

    /// From an arrived recording through a revision and a dispute to recording again.
    func testRecordingGoesThroughQA() throws {
        server.reply(QAFixture.listRoute, 200, QAFixture.list(state: "SERVER_REGISTERED", canSubmit: true))
        server.reply(QAFixture.detailRoute, 200, QAFixture.detail(state: "SERVER_REGISTERED", canSubmit: true))
        server.reply(QAFixture.workOrderRoute, 200, QAFixture.workOrder(basis: "milestone"))
        server.reply(QAFixture.reasonsRoute, 200, QAFixture.reasons)
        server.reply(QAFixture.submitRoute, 201, QAFixture.created)
        signIn()
        see("Under review")
        XCTAssertFalse(app.staticTexts["Latest QA results"].exists)
        openStatus()
        see("The file check is done.")
        capture("70-ready-for-qa")
        var findings = try audit("status")

        tap("Send to QA")
        if !app.staticTexts["Recordings to send"].waitForExistence(timeout: 5) { tap("Send to QA") }
        see("Work Order milestone")
        see("Other test task")
        XCTAssertTrue(app.switches.allElementsBoundByIndex.isEmpty, "Nothing to tick: all are sent together")
        XCTAssertFalse(app.buttons["Send to QA"].isEnabled, "Two milestones: the contributor chooses")
        findings += try audit("submit")
        tap("2. Second part")
        XCTAssertTrue(app.buttons["Send to QA"].isEnabled)
        capture("71-submit")
        server.reply(QAFixture.detailRoute, 200, QAFixture.detail(state: "QA_PENDING", review: "submitted"))
        tap("Send to QA")
        see("Review target:")
        tap("Withdraw from QA")
        see("Withdraw from QA?")
        capture("72-withdraw")
        app.alerts.buttons["Keep in QA"].tap()
        app.buttons["Back"].tap()

        server.reply(QAFixture.listRoute, 200, QAFixture.list(state: "REVISION_REQUIRED"))
        server.reply(QAFixture.detailRoute, 200, QAFixture.detail(state: "REVISION_REQUIRED", review: "finalized", decision: "rework"))
        app.buttons["Home"].firstMatch.tap()
        see("Latest QA results")
        see("Revision requested")
        capture("73-home-decision")
        openStatus()
        see("The hands leave the picture")
        see("Another reason. Open Help to ask about it.")
        see("At 01:05")
        see("Revisions left: 1")
        capture("74-revision")
        findings += try audit("revision")

        tap("Dispute this result")
        let claim = app.descendants(matching: .any)["dispute.claim"].firstMatch
        if !claim.waitForExistence(timeout: 5) { tap("Dispute this result") }
        XCTAssertFalse(app.buttons["Send dispute"].isEnabled)
        findings += try audit("dispute")
        type("Both hands stay in the picture the whole time.", into: claim)
        XCTAssertTrue(app.buttons["Send dispute"].isEnabled)
        capture("75-dispute")
        server.reply(QAFixture.disputeRoute, 201, QAFixture.created)
        server.reply(QAFixture.detailRoute, 200, QAFixture.detail(state: "REVISION_REQUIRED", review: "finalized", decision: "rework", dispute: "opened"))
        tap("Send dispute")
        see("Dispute in progress")
        XCTAssertFalse(app.buttons["Dispute this result"].exists)
        capture("76-dispute-open")

        server.reply(TaskFixture.detailRoute, 200, TaskFixture.detail(reservation: "ACTIVE", accepted: true))
        tap("Record again")
        see("This phone can record this task.")
        app.buttons["Back"].tap()
        app.buttons["Back"].tap()
        signOut()
        XCTAssertTrue(findings.isEmpty, findings.joined(separator: "\n"))
    }

    private func serveEarnings() {
        server.reply(EarningsFixture.summaryRoute, 200, EarningsFixture.summary())
        server.reply(EarningsFixture.historyRoute, 200, EarningsFixture.history)
        server.reply(EarningsFixture.eligibilityRoute, 200, EarningsFixture.eligibility())
        server.reply(EarningsFixture.accountsRoute, 200, EarningsFixture.accounts)
        server.reply(EarningsFixture.payoutsRoute, 200, EarningsFixture.payouts(nil))
    }

    /// From the balance on Home through an entry and its decision to a withdrawal that is taken back.
    func testEarningsAndWithdrawal() throws {
        serveEarnings()
        server.reply(QAFixture.detailRoute, 200, QAFixture.detail(state: "ACCEPTED", review: "finalized", decision: "accepted"))
        server.reply(QAFixture.reasonsRoute, 200, QAFixture.reasons)
        signIn()
        let card = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Available balance")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10), screen)
        capture("80-home-balance")
        XCTAssertTrue(card.isHittable, screen)
        card.tap()
        see("77,000")
        see("Recordings without a calculated amount: 1")
        XCTAssertFalse(app.debugDescription.contains("5,500"), "An amount that leaves recordings out is not shown")
        capture("81-earnings")
        var findings = try audit("earnings")

        let entry = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", TaskFixture.title)).firstMatch
        for _ in 0..<12 where !entry.isHittable { app.swipeUp() }
        entry.tap()
        see("Earnings details")
        see("Before deductions")
        capture("82-earning")
        findings += try audit("earning")
        tap("View QA decision")
        see("Recording status")
        app.buttons["Back"].tap()
        see("Earnings details")
        app.buttons["Back"].tap()

        tap("Withdraw funds")
        see("To TEST ••••0000")
        findings += try audit("withdraw")
        let amount = app.descendants(matching: .any)["withdraw.amount"].firstMatch
        type("5000", into: amount)
        tap("Withdraw funds")
        see("Enter at least")
        capture("83-withdraw-low")
        type(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 4) + "22000", into: amount)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Enter at least")).firstMatch.waitForNonExistence(timeout: 5))
        tap("Withdraw funds")
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.alerts.firstMatch.label.contains("22,000"), app.alerts.firstMatch.label)
        capture("84-withdraw-confirm")
        server.reply(EarningsFixture.requestRoute, 201, "{}")
        server.reply(EarningsFixture.eligibilityRoute, 200, EarningsFixture.eligibility(reason: "payout_open"))
        server.reply(EarningsFixture.payoutsRoute, 200, EarningsFixture.payouts("queued"))
        app.alerts.buttons["Withdraw funds"].tap()
        see("Withdrawal requested")
        see("Your last withdrawal is still in progress.")
        see("Waiting for review")
        capture("85-withdraw-requested")
        findings += try audit("withdrawal requested")

        tap("Cancel withdrawal")
        see("Cancel this withdrawal?")
        server.reply(EarningsFixture.cancelRoute, 200, "{}")
        server.reply(EarningsFixture.eligibilityRoute, 200, EarningsFixture.eligibility())
        server.reply(EarningsFixture.payoutsRoute, 200, EarningsFixture.payouts("cancelled"))
        app.alerts.buttons["Cancel withdrawal"].tap()
        see("The amount is back in your balance.")
        app.buttons["Back"].tap()

        // The last balance stays readable, but nothing can be asked for without the server.
        server.setOffline(true)
        app.buttons["Home"].firstMatch.tap()
        app.buttons["Earnings"].firstMatch.tap()
        see("You are offline")
        see("77,000")
        XCTAssertFalse(app.buttons["Withdraw funds"].firstMatch.isEnabled)
        capture("86-earnings-offline")
        server.setOffline(false)
        signOut()
        XCTAssertTrue(findings.isEmpty, findings.joined(separator: "\n"))
    }

    func testCameraScreensDarkModeAndLargeText() throws {
        XCUIDevice.shared.appearance = .dark
        defer { XCUIDevice.shared.appearance = .light }
        app.terminate()
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        app.launch()
        server.reply("GET /api/v1/capture/tasks", 200, TaskFixture.list(reservation: "HELD"))
        server.reply(TaskFixture.detailRoute, 200, TaskFixture.detail(reservation: "HELD", accepted: true))
        signIn()
        see("Under review")
        openRecorder()
        capture("50-preparation-dark-large")
        startRecording()
        capture("51-recording-dark-large")
        XCTAssertTrue(app.buttons["record.stop"].isHittable)
        XCTAssertTrue(app.windows.firstMatch.frame.contains(app.buttons["record.stop"].frame), "\(app.buttons["record.stop"].frame)")
        app.buttons["record.stop"].tap()
        app.alerts.buttons["Stop now"].tap()
        XCTAssertTrue(app.staticTexts["Video file is complete"].waitForExistence(timeout: 30), screen)
        capture("52-review-dark-large")
        discardReviewed()
    }

    /// Screenshots for design review, and proof that the main actions stay reachable at a large text size.
    func testDarkModeAndLargeText() throws {
        XCUIDevice.shared.appearance = .dark
        defer { XCUIDevice.shared.appearance = .light }
        app.terminate()
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        app.launch()
        XCTAssertTrue(app.textFields["signin.email"].waitForExistence(timeout: 20))
        capture("12-sign-in-dark-large")
        signIn()
        see("Under review")
        capture("13-home-dark-large")
        app.buttons["Open profile and settings"].tap()
        see("Other phone")
        capture("14-account-dark-large")
        app.buttons["Close"].tap()
        openTask()
        capture("15-task-dark-large")
        app.buttons["Back"].tap()
        server.reply(QAFixture.listRoute, 200, QAFixture.list(state: "REVISION_REQUIRED"))
        server.reply(QAFixture.detailRoute, 200, QAFixture.detail(state: "REVISION_REQUIRED", review: "finalized", decision: "rework"))
        server.reply(QAFixture.reasonsRoute, 200, QAFixture.reasons)
        openStatus()
        capture("16-status-dark-large")
        see("Revisions left: 1")
        let again = app.buttons["Record again"]
        for _ in 0..<12 where !again.isHittable { app.swipeUp() }
        XCTAssertTrue(again.isHittable)
        capture("17-status-end-dark-large")
        app.buttons["Back"].tap()
        serveEarnings()
        app.buttons["Earnings"].firstMatch.tap()
        see("EgvoX account balance")
        capture("18-earnings-dark-large")
        tap("Withdraw funds")
        see("To TEST")
        capture("19-withdraw-dark-large")
        let withdraw = app.buttons["Withdraw funds"]
        for _ in 0..<12 where !withdraw.isHittable { app.swipeUp() }
        XCTAssertTrue(withdraw.isHittable)
        app.buttons["Back"].tap()
        signOut()
    }
}
