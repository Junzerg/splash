import CryptoKit
import XCTest

@MainActor
final class ConnectTests: XCTestCase {
    func testConnectAndLoadProjects() throws {
        let environment = ProcessInfo.processInfo.environment
        let url = try XCTUnwrap(environment["SPLASH_IOS_URL"], "Run via just ios-test")
        let token = try XCTUnwrap(environment["SPLASH_IOS_TOKEN"])
        let app = XCUIApplication()
        app.launch()
        continueAfterFailure = false

        let address = app.textFields["ios-connect-address"]
        let tokenField = app.secureTextFields["ios-connect-token"]
        let connect = app.buttons["ios-connect-submit"]

        let direct = app.buttons["ios-connect-direct"]
        if direct.exists || direct.waitForExistence(timeout: 3) { direct.tap() }
        XCTAssertTrue(address.waitForExistence(timeout: 15))
        XCTAssertFalse(app.webViews.firstMatch.exists)
        capture("ios-direct-connect", in: app)
        address.tap()
        // A freshly booted simulator can consume the first keyboard tap.
        if !app.keyboards.firstMatch.waitForExistence(timeout: 2) { address.tap() }
        address.typeText(url)
        XCTAssertEqual(address.value as? String, url)
        tokenField.tap()
        tokenField.typeText("wrong")
        connect.tap()

        let error = app.descendants(matching: .any)["ios-connect-error"].firstMatch
        XCTAssertTrue(error.waitForExistence(timeout: 15))
        capture("ios-direct-connect-error", in: app)
        XCTAssertEqual(error.label, "The server token did not match.")
        XCTAssertFalse(app.descendants(matching: .any)["ios-project-row"].firstMatch.exists)

        tokenField.tap()
        tokenField.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: "wrong".count))
        tokenField.typeText(token)
        connect.tap()

        let project = app.descendants(matching: .any)["ios-project-row"].firstMatch
        XCTAssertTrue(project.waitForExistence(timeout: 15))
        capture("ios-direct-projects", in: app)
        XCTAssertEqual(project.label, "Calculator Demo")
        XCTAssertFalse(app.webViews.firstMatch.exists)
    }

    func testGatewaySignInAndRecoverAfterExpiry() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let url = environment["SPLASH_IOS_GATEWAY"] else {
            throw XCTSkip("Set SPLASH_IOS_TINYAUTH to a Tinyauth v5 executable")
        }
        let token = try XCTUnwrap(environment["SPLASH_IOS_GATEWAY_TOKEN"])
        let username = try XCTUnwrap(environment["SPLASH_IOS_GATEWAY_USER"])
        let password = try XCTUnwrap(environment["SPLASH_IOS_GATEWAY_PASSWORD"])
        let totpSeed = try XCTUnwrap(environment["SPLASH_IOS_GATEWAY_TOTP_SEED"])
        let lifetime = try XCTUnwrap(TimeInterval(environment["SPLASH_IOS_GATEWAY_TTL"] ?? ""))
        continueAfterFailure = false

        let app = XCUIApplication()
        app.launchEnvironment["SPLASH_IOS_GATEWAY"] = url
        app.launch()
        let gateway = app.buttons["ios-connect-gateway"]
        if gateway.exists { gateway.tap() }
        let mac = app.buttons["ios-connect-host-mac"]
        XCTAssertTrue(mac.waitForExistence(timeout: 15))
        XCTAssertFalse(app.textFields["ios-connect-address"].exists)
        XCTAssertFalse(app.buttons["ios-connect-host-nuc"].isEnabled)
        XCTAssertFalse(app.buttons["ios-connect-host-go-rich-2"].isEnabled)
        mac.tap()
        XCTAssertTrue(mac.isSelected)
        capture("ios-gateway-connect", in: app)
        let tokenField = app.secureTextFields["ios-connect-token"]
        tokenField.tap()
        tokenField.typeText(token)
        app.buttons["ios-connect-submit"].tap()
        signInToTinyauth(username: username, password: password, totpSeed: totpSeed, captureLogin: true)

        let project = app.descendants(matching: .any)["ios-project-row"].firstMatch
        XCTAssertTrue(project.waitForExistence(timeout: 25))
        XCTAssertEqual(project.label, "Gateway Calculator")
        XCTAssertFalse(app.webViews.firstMatch.exists)

        // Relaunch with only the device's stored credentials.
        app.terminate()
        app.launch()
        XCTAssertTrue(project.waitForExistence(timeout: 10))
        XCTAssertEqual(project.label, "Gateway Calculator")
        capture("ios-gateway-projects", in: app)

        let error = app.descendants(matching: .any)["ios-connect-error"].firstMatch
        let refresh = app.buttons["ios-project-refresh"]
        try await Task.sleep(for: .seconds(lifetime + 1))
        refresh.tap()
        XCTAssertTrue(error.waitForExistence(timeout: 10))
        XCTAssertEqual(error.label, "Your session expired. Connect again to continue.")
        XCTAssertFalse(project.exists)
        XCTAssertFalse(tokenField.exists)
        capture("ios-gateway-expired", in: app)

        // The verified host token survives expiry and an app restart.
        app.terminate()
        app.launch()
        let forgetToken = app.buttons["ios-connect-forget-token"]
        XCTAssertTrue(forgetToken.waitForExistence(timeout: 10))
        XCTAssertFalse(tokenField.exists)
        let submit = app.buttons["ios-connect-submit"]
        XCTAssertTrue(submit.isEnabled)
        submit.tap()
        signInToTinyauth(username: username, password: password, totpSeed: totpSeed)
        XCTAssertTrue(project.waitForExistence(timeout: 25))
        XCTAssertEqual(project.label, "Gateway Calculator")
        XCTAssertFalse(app.webViews.firstMatch.exists)

        app.buttons["ios-project-server"].tap()
        XCTAssertTrue(forgetToken.waitForExistence(timeout: 10))
        forgetToken.tap()
        XCTAssertTrue(tokenField.waitForExistence(timeout: 10))
        XCTAssertFalse(submit.isEnabled)
    }

    private func signInToTinyauth(
        username: String, password: String, totpSeed: String, captureLogin: Bool = false
    ) {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let consent = springboard.buttons["Continue"]
        if consent.waitForExistence(timeout: 3) { consent.tap() }

        let safari = XCUIApplication(bundleIdentifier: "com.apple.SafariViewService")
        let browser = safari.webViews.firstMatch
        XCTAssertTrue(browser.waitForExistence(timeout: 20))
        let userField = browser.textFields.firstMatch
        XCTAssertTrue(userField.waitForExistence(timeout: 15))
        if captureLogin { capture("ios-gateway-browser-login", in: safari) }
        userField.tap()
        userField.typeText(username)
        let passwordField = browser.secureTextFields.firstMatch
        passwordField.tap()
        passwordField.typeText(password)
        browser.buttons["Login"].tap()

        let codeField = browser.textFields["XXXXXX"]
        XCTAssertTrue(codeField.waitForExistence(timeout: 15))
        codeField.tap()
        if captureLogin { capture("ios-gateway-browser-totp", in: safari) }
        codeField.typeText(oneTimeCode(seed: totpSeed))
    }

    private func oneTimeCode(seed: String) -> String {
        var counter = (UInt64(Date().timeIntervalSince1970) / 30).bigEndian
        let message = withUnsafeBytes(of: &counter) { Data($0) }
        let key = SymmetricKey(data: Data(seed.utf8))
        let digest = Array(HMAC<Insecure.SHA1>.authenticationCode(for: message, using: key))
        let offset = Int(digest[digest.count - 1] & 0x0f)
        let number = digest[offset..<(offset + 4)].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        return String(format: "%06d", (number & 0x7fffffff) % 1_000_000)
    }

    private func capture(_ name: String, in app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
