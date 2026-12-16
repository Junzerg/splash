func testId(_ name: String, data: [String: String] = [:], in parent: String = "document") -> String
{
  let filter = data.map { "[data-\($0.key)=\"\($0.value)\"]" }.joined()
  return "\(parent).querySelector('[data-testid=\"\(name)\"]\(filter)')"
}
let firstSession = testId("sidebar-session", data: ["session-id": "s_demo"])
let loginToken = testId("login-token")
let loginSubmit = testId("login-submit")
let gatewaySignOut = testId("gateway-signout")
let draftInput = testId("composer-input")
func librarySession(_ id: String) -> String {
  testId("library-session", data: ["session-id": id])
}
let filesTab = testId("tab", data: ["tab": "files"])
let reviewTab = testId("tab", data: ["tab": "review"])
let workspaceDownload = testId("workspace-download")
let chatFileDownload = testId("attachment-download")
let chatImageOpen = testId(
  "attachment-open", in: testId("attachment-card", data: ["kind": "image"]))
let chatOriginalDownload = testId("attachment-original-download")
let chatImageClose = testId("modal-close", in: testId("attachment-preview"))
let chatFileLink = testId("markdown-file-link")
let fixtureNode = testId("tree-node", data: ["path": "收成 + 01.bin"])
let previewDownload = testId("workspace-download", in: testId("session-tab-tools"))
let closeFixture = testId("tab-close", data: ["kind": "file", "path": "收成 + 01.bin"])
