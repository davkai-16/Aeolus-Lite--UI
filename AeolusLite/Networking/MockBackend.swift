import Foundation

/// 内置模拟云端：完整跑通「登录 → 获取车辆 → 查车况 → 下发指令」链路。
/// 模拟指令会真实改变本地车辆状态，控制按钮的效果可以在界面上看到。
@MainActor
final class MockBackend: ObservableObject {

    static let shared = MockBackend()

    /// Mock 短信验证码（界面上会提示）
    static let mockSMSCode = "123456"

    /// 车辆当前状态（模拟 TBox 上报）
    @Published var status = VehicleStatus.sample

    private var registeredPhone: String?
    private var pendingSMSCode: String?
    private var pendingPhone: String?

    private let vehicles: [Vehicle] = [
        Vehicle(
            id: "VIN-LGSPV4120K0000001",
            model: "奕炫 2020款 230T 自动炫悦版",
            plateNo: "鄂A·88888",
            vin: "LGSPV4120K0000001"
        )
    ]

    private init() {}

    // MARK: - 短信

    func sendSMSCode(phone: String) async throws {
        pendingPhone = phone
        pendingSMSCode = Self.mockSMSCode
        try await Task.sleep(for: .milliseconds(400))
    }

    var smsHint: String { "模拟验证码：\(Self.mockSMSCode)" }

    // MARK: - 登录

    func login(phone: String, password: String) async throws -> UserSession {
        try await Task.sleep(for: .milliseconds(700))
        // 模拟校验：密码不少于 6 位即通过（仅用于演示）
        guard password.count >= 6 else { throw APIError.invalidCredentials }
        registeredPhone = phone
        return UserSession(phone: phone, token: "mock-token-\(Int.random(in: 1000...9999))", loginAt: Date())
    }

    func login(phone: String, smsCode: String) async throws -> UserSession {
        try await Task.sleep(for: .milliseconds(700))
        guard smsCode == pendingSMSCode, phone == pendingPhone else {
            throw APIError.invalidCredentials
        }
        registeredPhone = phone
        return UserSession(phone: phone, token: "mock-token-\(Int.random(in: 1000...9999))", loginAt: Date())
    }

    // MARK: - 车辆

    func fetchVehicles() async throws -> [Vehicle] {
        try await Task.sleep(for: .milliseconds(500))
        return vehicles
    }

    func fetchStatus(vehicleID: String) async throws -> VehicleStatus {
        try await Task.sleep(for: .milliseconds(300))
        return status
    }

    // MARK: - 指令执行（改变模拟车况）

    func execute(command: RemoteCommand) async throws -> String {
        // 模拟 TBox 执行耗时
        try await Task.sleep(for: .seconds(1.2))

        switch command {
        case .unlock:
            guard status.isLocked else { throw APIError.commandRejected("车门已是解锁状态") }
            status.isLocked = false
            return "解锁成功"
        case .lock:
            guard !status.isLocked else { throw APIError.commandRejected("车门已上锁") }
            status.isLocked = true
            return "上锁成功"
        case .climate:
            status.acOn.toggle()
            return status.acOn ? "空调已开启" : "空调已关闭"
        case .findCar:
            return "车辆已闪灯鸣笛，请留意寻车"
        case .openTrunk:
            return "后备箱已打开"
        case .engineStart:
            guard status.isParked else { throw APIError.commandRejected("车辆未驻车，禁止远程启动") }
            status.engineRunning = true
            return "发动机已远程启动"
        case .closeWindows:
            return "车窗已全部升起"
        case .ventWindows:
            return "车窗已进入透气模式"
        case .openSunroof:
            return "天窗已打开"
        case .tiltSunroof:
            return "天窗已翘起"
        }
    }
}
