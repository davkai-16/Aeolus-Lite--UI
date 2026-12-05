import SwiftUI

@main
struct AeolusLiteApp: App {
    @StateObject private var store = UserSessionStore.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .preferredColorScheme(.dark)
                .tint(AppTheme.accent)
        }
    }
}
