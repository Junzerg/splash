func testId(_ name: String) -> String {
  "document.querySelector('[data-testid=\"\(name)\"]')"
}
let firstSession = testId("sidebar-session")
let loginToken = testId("login-token")
let loginSubmit = testId("login-submit")
let gatewaySignOut = testId("gateway-signout")
