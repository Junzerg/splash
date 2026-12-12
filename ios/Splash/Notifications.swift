import SwiftUI
import UserNotifications

@MainActor
final class Alerts: NSObject, ObservableObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    struct Route: Equatable {
        let host, project, session: String
    }
    @Published var route: Route?
    @Published var token = ""
    @Published var failure: String?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        failure = nil
        token = deviceToken.map { String(format: "%02x", $0) }.joined()
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        failure = error.localizedDescription
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping @Sendable (UNNotificationPresentationOptions) -> Void
    ) {
        Task { @MainActor in completionHandler([.banner, .sound]) }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping @Sendable () -> Void
    ) {
        let info = response.notification.request.content.userInfo
        var destination: Route?
        if response.actionIdentifier == UNNotificationDefaultActionIdentifier,
           let host = info["host"] as? String, let project = info["project"] as? String,
           let session = info["session"] as? String {
            destination = Route(host: host, project: project, session: session)
        }
        // UIKit may update the restoration snapshot synchronously in this callback.
        Task { @MainActor [destination] in
            if let destination { self.route = destination }
            completionHandler()
        }
    }
}

struct AlertSettings: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @EnvironmentObject private var alerts: Alerts
    let host: String
    let name: String
    let operations: Operations
    @State private var finished = false
    @State private var pending = false
    @State private var issue: String?
    @State private var waiting = false

    var body: some View {
        NavigationStack {
            Form {
                Section(name) {
                    Toggle("Task completed", isOn: $finished)
                    Toggle("Approvals and questions", isOn: $pending)
                }
                Button("System notification settings") {
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                }
                if let message = issue ?? alerts.failure { Text(message).foregroundStyle(.red) }
                if waiting { ProgressView() }
            }
            .navigationTitle("Notifications")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await save() } }.disabled(waiting)
                }
            }
            .onAppear {
                finished = UserDefaults.standard.bool(forKey: host + ".done")
                pending = UserDefaults.standard.bool(forKey: host + ".pending")
            }
            .onChange(of: alerts.token) { if waiting { Task { await save() } } }
            .onChange(of: alerts.failure) { if alerts.failure != nil { waiting = false } }
        }
    }

    private func save() async {
        issue = nil
        do {
            if finished || pending {
                guard try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) else {
                    issue = "Enable notifications in Settings first."
                    return
                }
                if alerts.token.isEmpty {
                    waiting = true
                    alerts.failure = nil
                    UIApplication.shared.registerForRemoteNotifications()
                    return
                }
            }
            waiting = true
            try await operations.write(.init(kind: "notifications", token: alerts.token, host: host, finished: finished, pending: pending))
            UserDefaults.standard.set(finished, forKey: host + ".done")
            UserDefaults.standard.set(pending, forKey: host + ".pending")
            dismiss()
        } catch {
            issue = error.localizedDescription
            waiting = false
        }
    }
}
