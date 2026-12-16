import AppKit
import WebKit

// Let WebKit keep the originating pane's authenticated request. A second
// request from URLSession would lose its ephemeral, path-scoped cookies.
@MainActor
final class Downloads: NSObject, WKDownloadDelegate {
  private struct Transfer {
    let temporary: URL
    let destination: URL
    let replacing: Bool
  }
  private var active: [WKDownload: Transfer] = [:]
  var isBusy: Bool { !active.isEmpty }

  func download(
    _ download: WKDownload, decideDestinationUsing response: URLResponse,
    suggestedFilename: String
  ) async -> URL? {
    guard let window = download.webView?.window else { return nil }
    if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
      fail("The server returned HTTP \(http.statusCode). Check your sign-in and try again.")
      return nil
    }

    let name = (suggestedFilename as NSString).lastPathComponent
    let manager = FileManager.default
    do {
      #if SMOKE
        // Never send an automated save to the user's Downloads folder.
        let folder = Routes.current.directory.appendingPathComponent("Downloads", isDirectory: true)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = folder.appendingPathComponent(name)
        print("Download destination", name)
      #else
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.canCreateDirectories = true
        panel.directoryURL = manager.urls(for: .downloadsDirectory, in: .userDomainMask).first
        guard await panel.beginSheetModal(for: window) == .OK, let destination = panel.url else {
          return nil
        }
      #endif
      // WKDownload requires a nonexistent destination. Leave an existing
      // file intact until the user-approved replacement finishes.
      let staging = try manager.url(
        for: .itemReplacementDirectory, in: .userDomainMask,
        appropriateFor: destination, create: true)
      let temporary = staging.appendingPathComponent(destination.lastPathComponent)
      active[download] = Transfer(
        temporary: temporary, destination: destination,
        replacing: manager.fileExists(atPath: destination.path))
      return temporary
    } catch {
      fail(error.localizedDescription)
      return nil
    }
  }

  func downloadDidFinish(_ download: WKDownload) {
    guard let transfer = active.removeValue(forKey: download) else { return }
    let manager = FileManager.default
    defer { try? manager.removeItem(at: transfer.temporary.deletingLastPathComponent()) }
    do {
      if transfer.replacing {
        _ = try manager.replaceItemAt(transfer.destination, withItemAt: transfer.temporary)
      } else {
        try manager.moveItem(at: transfer.temporary, to: transfer.destination)
      }
    } catch { fail(error.localizedDescription) }
  }

  func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
    if let transfer = active.removeValue(forKey: download) {
      try? FileManager.default.removeItem(at: transfer.temporary.deletingLastPathComponent())
    }
    if (error as? URLError)?.code != .cancelled { fail(error.localizedDescription) }
  }

  func download(
    _ download: WKDownload, decidedPolicyForHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest
  ) async -> WKDownload.RedirectPolicy {
    fail("The download was redirected. Check your sign-in and try again.")
    return .cancel
  }

  private func fail(_ message: String) {
    #if SMOKE
      fatalError(message)
    #else
      let alert = NSAlert()
      alert.messageText = "Download failed"
      alert.informativeText = message
      alert.runModal()
    #endif
  }
}
