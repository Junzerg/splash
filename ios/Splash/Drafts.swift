import SwiftUI
import CryptoKit

private let directory = URL.applicationSupportDirectory.appending(component: "Drafts")

struct DraftFile: Codable, Identifiable, Sendable {
    let id: UUID
    let name: String
    let size: Int
    var folder: URL { directory.appending(component: id.uuidString) }
    var url: URL { folder.appending(component: name) }

    init(name: String, data: Data) throws {
        self.id = UUID()
        self.name = name
        self.size = data.count
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
    }

    func remove() { try? FileManager.default.removeItem(at: folder) }
}

extension ConversationDraft {
    private static func location(_ server: String, _ session: String) -> URL {
        let key = SHA256.hash(data: Data((server + "\n" + session).utf8))
        return directory.appending(component: key.map { String(format: "%02x", $0) }.joined() + ".json")
    }

    static func load(server: String?, session: String) -> Self {
        guard let server, let data = try? Data(contentsOf: location(server, session)),
              var draft = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        if draft.sending { draft.sending = false; draft.deliveryUnknown = true }
        return draft
    }

    func persist(server: String?, session: String) {
        guard let server else { return }
        let url = Self.location(server, session)
        if isEmpty && reviewDraft == nil { try? FileManager.default.removeItem(at: url); return }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try JSONEncoder().encode(self).write(to: url, options: [.atomic, .completeFileProtection])
        } catch { NSLog("Could not save the local draft") }
    }
}

struct Delivery: Encodable, Sendable {
    struct File: Encodable, Sendable { let name: String; let data: Data }
    let session, request, text: String
    let files: [File]
    let steer: Bool

    static func encode(_ session: String, _ request: String, _ text: String, _ files: [DraftFile], _ steer: Bool) async throws -> Data {
        try await Task.detached {
            do {
                let inputs = try files.map { File(name: $0.name, data: try Data(contentsOf: $0.url)) }
                return try JSONEncoder().encode(Self(session: session, request: request, text: text, files: inputs, steer: steer))
            } catch { throw ConnectionError.messageRejected("Could not read attachments. Remove and reattach them.") }
        }.value
    }
}

struct Camera: UIViewControllerRepresentable {
    let complete: (UIImage?) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(complete) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}
    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let complete: (UIImage?) -> Void
        init(_ complete: @escaping (UIImage?) -> Void) { self.complete = complete }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { complete(nil) }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            complete(info[.originalImage] as? UIImage)
        }
    }
}
