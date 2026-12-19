func testId(_ name: String, data: [String: String] = [:], in parent: String = "document", all: Bool = false) -> String
{
  let filter = data.map { "[data-\($0.key)=\"\($0.value)\"]" }.joined()
  return "\(parent).querySelector\(all ? "All" : "")('[data-testid=\"\(name)\"]\(filter)')"
}
let firstSession = testId("sidebar-session", data: ["session-id": "s_demo"])
let packingSession = testId("sidebar-session", data: ["session-id": "s_pack"])
let sessionSidebar = testId("session-sidebar-toggle")
let loginToken = testId("login-token")
let loginSubmit = testId("login-submit")
let gatewaySignOut = testId("gateway-signout")
let draftInput = testId("composer-input")
let attachmentInput = testId("composer-file-input")
let removeAttachment = testId("attachment-remove")
let miniWorkbench = testId("app")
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
let displayMath = testId("markdown-math", data: ["kind": "display", "status": "ready"])
let inlineMath = testId("markdown-math", data: ["kind": "inline", "status": "ready"])
let miniMore = testId("sidebar-more")
let miniLess = testId("sidebar-less")
let miniNotes = testId("tab", data: ["tab": "memos"])
let miniNote = testId("memos-item")
let miniQuote = testId("memos-quote")
let attachButton = testId("composer-attach")
let draftCards = testId("attachment-card", data: ["draft": "true"], all: true)
let draftNames = "Array.from(\(draftCards), card => \(testId("attachment-open", in: "card")).title)"
let removeCSV = testId("attachment-remove", in: "\(draftCards)[\(draftNames).indexOf('Harvest.csv')]")
let sendButton = testId("composer-send")
