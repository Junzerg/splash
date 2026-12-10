import SwiftUI

@main
struct SplashApp: App {
    var body: some Scene {
        WindowGroup {
            ContentUnavailableView {
                Label("Splash for iPhone", image: "SplashLogo")
                    .accessibilityIdentifier("ios-scaffold-title")
            } description: {
                Text("The native workspace is in development.")
            }
        }
    }
}
