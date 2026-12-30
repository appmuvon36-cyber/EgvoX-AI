import XCTest
@testable import CaptureCore

final class AppConfigurationTests: XCTestCase {
    private let valid: [String: Any] = [
        "EGVOX_API_URL": "https://api.example.invalid/",
        "EGVOX_SUPABASE_URL": "https://auth.example.invalid",
        "EGVOX_SUPABASE_PUBLISHABLE_KEY": "sb_publishable_test",
        "EGVOX_WEB_URL": "https://web.example.invalid",
    ]

    private func failure(_ changes: [String: Any]) -> AppConfiguration.Failure? {
        do { _ = try AppConfiguration(values: valid.merging(changes) { $1 }); return nil } catch { return error }
    }

    func testAcceptsHTTPSAndDropsTrailingSlash() throws {
        XCTAssertEqual(try AppConfiguration(values: valid).apiURL.absoluteString, "https://api.example.invalid")
    }

    func testMissingValuesFailClosed() {
        XCTAssertEqual(failure(["EGVOX_API_URL": ""]), .missing(.apiURL))
        XCTAssertEqual(failure(["EGVOX_SUPABASE_URL": "$(EGVOX_SUPABASE_URL)"]), .missing(.supabaseURL))
        XCTAssertEqual(failure(["EGVOX_SUPABASE_PUBLISHABLE_KEY": " "]), .missing(.supabasePublishableKey))
    }

    func testRejectsUnsafeURLs() {
        for url in ["http://api.example.invalid", "ftp://api.example.invalid", "https://", "api.example.invalid",
                    "https://user:pw@api.example.invalid", "https://api.example.invalid?x=1"] {
            XCTAssertEqual(failure(["EGVOX_API_URL": url]), .invalidURL(.apiURL), url)
        }
    }

    func testLoopbackIsOptIn() {
        let local = valid.merging(["EGVOX_API_URL": "http://localhost:8000"]) { $1 }
        XCTAssertThrowsError(try AppConfiguration(values: local))
        XCTAssertNoThrow(try AppConfiguration(values: local, allowsLoopback: true))
        let remote = valid.merging(["EGVOX_API_URL": "http://api.example.invalid"]) { $1 }
        XCTAssertThrowsError(try AppConfiguration(values: remote, allowsLoopback: true))
    }

    func testWebPagesFollowLanguage() throws {
        let configuration = try AppConfiguration(values: valid)
        XCTAssertEqual(configuration.webPage("register", language: "en").absoluteString, "https://web.example.invalid/register")
        XCTAssertEqual(configuration.webPage("register", language: "id").absoluteString, "https://web.example.invalid/id/register")
        XCTAssertEqual(configuration.webPage("workspace", query: [URLQueryItem(name: "tab", value: "referral")], language: "id").absoluteString,
                       "https://web.example.invalid/id/workspace?tab=referral")
    }

    func testRejectsPrivilegedKeys() {
        func jwt(role: String) -> String {
            let payload = Data("{\"role\":\"\(role)\"}".utf8).base64EncodedString()
                .replacingOccurrences(of: "=", with: "").replacingOccurrences(of: "+", with: "-")
            return "header.\(payload).signature"
        }
        XCTAssertEqual(failure(["EGVOX_SUPABASE_PUBLISHABLE_KEY": "sb_secret_" + "x"]), .privilegedKey)
        XCTAssertEqual(failure(["EGVOX_SUPABASE_PUBLISHABLE_KEY": jwt(role: "service_role")]), .privilegedKey)
        XCTAssertNil(failure(["EGVOX_SUPABASE_PUBLISHABLE_KEY": jwt(role: "anon")]))
    }
}
