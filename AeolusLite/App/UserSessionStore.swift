import Foundation
import SwiftUI

/// 全局会话：登录态、当前车辆，持久化到 UserDefaults（真实项目建议换 Keychain 存 token）
@MainActor
final class UserSessionStore: ObservableObject {

    static let shared = UserSessionStore()

    @Published private(set) var session: UserSession?
    @Published var vehicle: Vehicle?
    @Published var status: VehicleStatus = .sample

    var isLoggedIn: Bool { session != nil }
    var token: String? { session?.token }
    var phone: String { session?.phone ?? "" }

    private static let storageKey = "aeolus.lite.session"
    private static let vehicleKey = "aeolus.lite.vehicle"

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.storageKey),
           let saved = try? JSONDecoder().decode(UserSession.self, from: data) {
            session = saved
        }
        if let data = UserDefaults.standard.data(forKey: Self.vehicleKey),
           let saved = try? JSONDecoder().decode(Vehicle.self, from: data) {
            vehicle = saved
        }
    }

    func login(_ session: UserSession) {
        self.session = session
        if let data = try? JSONEncoder().encode(session) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
        // 登录成功后拉取授权车辆
        Task { await loadVehicles() }
    }

    func loadVehicles() async {
        do {
            let list = try await APIClient.shared.fetchVehicles()
            vehicle = list.first
            if let v = vehicle, let data = try? JSONEncoder().encode(v) {
                UserDefaults.standard.set(data, forKey: Self.vehicleKey)
            }
        } catch {
            // 车辆列表拉取失败不阻断登录，首页会显示重试入口
        }
    }

    /// 刷新车况（首页 30s 自动轮询 + 下拉刷新共用）
    func refreshStatus() async {
        guard let vehicle else { return }
        do {
            status = try await APIClient.shared.fetchStatus(vehicleID: vehicle.id)
        } catch {
            // 保持上一次状态，UI 提示刷新失败
        }
    }

    func logout() {
        session = nil
        vehicle = nil
        UserDefaults.standard.removeObject(forKey: Self.storageKey)
        UserDefaults.standard.removeObject(forKey: Self.vehicleKey)
        BLEKeyManager.shared.disconnect()
    }
}
