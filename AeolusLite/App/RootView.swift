import SwiftUI

/// 根视图：未登录 → 登录页；已登录 → 控制台
struct RootView: View {
    @ObservedObject private var store = UserSessionStore.shared

    var body: some View {
        if store.isLoggedIn {
            HomeView()
        } else {
            LoginView()
        }
    }
}
