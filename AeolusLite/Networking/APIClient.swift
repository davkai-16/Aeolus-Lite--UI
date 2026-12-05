import Foundation

/// 云端 API 错误
enum APIError: LocalizedError {
    case notLoggedIn
    case invalidPhone
    case invalidCredentials
    case tokenExpired
    case commandRejected(String)
    case network(String)

    var errorDescription: String? {
        switch self {
        case .notLoggedIn: return "尚未登录"
        case .invalidPhone: return "手机号格式不正确"
        case .invalidCredentials: return "账号或密码错误"
        case .tokenExpired: return "登录已过期，请重新登录"
        case .commandRejected(let reason): return reason
        case .network(let msg): return "网络错误：\(msg)"
        }
    }
}

/// 云端接口层。
///
/// ┌────────────────────────────────────────────────────────────────┐
/// │ 域名/路由来自 iOS 端真实抓包（详见 IOS_CAPTURE_ANALYSIS.md）。     │
/// │ ⚠️ iOS 与 Android 是两套网关：                                   │
/// │   iOS 实测：fsapp.dfmc.com.cn/gw/api + body/header 带 api 字段    │
/// │   Android（APK 逆向推测）：dfpvappgw-pro.dfiov.com.cn/...         │
/// │ 远程控制另走 INGEEK/dk-car 加密网关（见 REMOTE_CONTROL_CAPTURE.md）：│
/// │   idp-prd.dfiov.com.cn/sdk/apis/v3/business/operation              │
/// │   指令 parameters 为 ECDH+AES 密文，签名带密钥 → 短期保留 Mock。    │
/// │ useMock=false 后走真实通道（需先补齐加密实现）。                    │
/// └────────────────────────────────────────────────────────────────┘
final class APIClient: @unchecked Sendable {

    static let shared = APIClient()

    // iOS 端实测网关（统一入口，靠 api 字段路由）
    private let liveBaseURL = URL(string: "https://fsapp.dfmc.com.cn/gw/api")!
    /// 车控指令同样走该网关（云端通道；蓝牙已连时 App 会走 BLE 而非 HTTP）
    private let controlBaseURL = URL(string: "https://fsapp.dfmc.com.cn/gw/api")!

    /// 实测请求头公共字段
    private let appKey = "fs_ios"
    private let appVersion = "4.8.1"
    private let projectType = "sapp"
    private let appCode = "app"
    private let clientId = "app"

    /// 远程控制加密网关（抓包数据5实测确认，INGEEK/dk-car SDK）
    private let idpBaseURL = URL(string: "https://idp-prd.dfiov.com.cn/sdk/apis/v3/business/operation")!
    private let ingeekAppId = "022b476e0f4a3550"
    private let ingeekThumbprint = "com.dfcyc.app.dffsapp"

    /// Mock 开关：true = 使用内置模拟云端；false = 走真实 HTTP 通道
    var useMock = true

    private let session: URLSession
    private let decoder = JSONDecoder()

    private init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 15
        session = URLSession(configuration: cfg)
    }

    // MARK: - 请求签名（对接真实云端时的加签挂点）

    /// 实测签名体系（见 IOS_CAPTURE_ANALYSIS.md）：
    /// header 需带 sign(32位MD5) / noncestr / timestamp / api 及一批固定公共字段。
    /// sign 与 timestamp 强相关且含密钥，1008 种组合爆破未命中 → 精确算法待脱壳。
    /// 这里先把结构全部搭好，sign 值预留挂点，拿到算法后填入 computeSign 即可。
    private func sign(_ request: inout URLRequest, api: String) {
        guard !useMock else { return }
        let ts = String(Int(Date().timeIntervalSince1970 * 1000))
        let nonce = UUID().uuidString.replacingOccurrences(of: "-", with: "").uppercased()

        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("oneapp", forHTTPHeaderField: "apptype")
        request.setValue(clientId, forHTTPHeaderField: "clientId")
        request.setValue(appCode, forHTTPHeaderField: "appcode")
        request.setValue("app", forHTTPHeaderField: "appSkin")
        request.setValue(appVersion, forHTTPHeaderField: "appversion")
        request.setValue("1", forHTTPHeaderField: "apiversion")
        request.setValue("ios", forHTTPHeaderField: "appsystem")
        request.setValue("1", forHTTPHeaderField: "apitype")
        request.setValue("1", forHTTPHeaderField: "brand")
        request.setValue("2", forHTTPHeaderField: "option")
        request.setValue("cn", forHTTPHeaderField: "lang")
        request.setValue("app", forHTTPHeaderField: "projectType")
        request.setValue(api, forHTTPHeaderField: "api")
        request.setValue(ts, forHTTPHeaderField: "timestamp")
        request.setValue(nonce, forHTTPHeaderField: "noncestr")
        request.setValue(UserSessionStore.shared.token ?? "", forHTTPHeaderField: "Authorization")

        // TODO(签名): 替换为官方 MD5 算法实现（见报告第四节）；当前为占位
        request.setValue(computeSign(api: api, ts: ts, nonce: nonce, body: request.httpBody),
                         forHTTPHeaderField: "sign")
    }

    /// 签名占位实现。拿到脱壳算法后替换本函数。
    private func computeSign(api: String, ts: String, nonce: String, body: Data?) -> String {
        // 官方为 32 位 MD5，含私有密钥与自定义拼接；爆破未命中，暂返回空占位。
        return ""
    }

    // MARK: - 通用执行

    private func execute(_ request: URLRequest, api: String) async throws -> Data {
        var req = request
        sign(&req, api: api)
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw APIError.network("无效响应")
        }
        switch http.statusCode {
        case 200..<300: return data
        case 401, 403: throw APIError.tokenExpired
        default: throw APIError.network("HTTP \(http.statusCode)")
        }
    }

    /// 裸执行（用于 INGEEK 网关，它有独立的 x-ingeek-* 签名体系，不走 fsapp 的 sign）
    private func executeRaw(_ request: URLRequest) async throws -> Data {
        let (data, resp) = try await session.data(for: request)
        guard let http = resp as? HTTPURLResponse else { throw APIError.network("无效响应") }
        switch http.statusCode {
        case 200..<300: return data
        case 401, 403: throw APIError.tokenExpired
        default: throw APIError.network("HTTP \(http.statusCode)")
        }
    }

    // MARK: - 登录 / 验证码

    /// 获取短信验证码
    func sendSMSCode(phone: String) async throws {
        guard phone.count == 11 else { throw APIError.invalidPhone }
        if useMock { try await MockBackend.shared.sendSMSCode(phone: phone); return }
        // iOS 实测网关为单一入口；登录类 api 名本次抓包未覆盖（缓存登录），暂用推测名
        let api = "ly.mp.app.login.snedMoblieLoginSms"
        var req = URLRequest(url: liveBaseURL)
        req.httpMethod = "POST"
        req.httpBody = try JSONEncoder().encode(["mobile": phone, "api": api,
            "appKey": appKey, "appCode": appCode, "appSkin": "app", "appversion": appVersion,
            "deviceType": "1", "projectType": projectType])
        _ = try await execute(req, api: api)
    }

    /// 密码登录
    func login(phone: String, password: String) async throws -> UserSession {
        guard phone.count == 11 else { throw APIError.invalidPhone }
        if useMock { return try await MockBackend.shared.login(phone: phone, password: password) }
        let api = "ly.mp.app.login.mobileLogin"
        var req = URLRequest(url: liveBaseURL)
        req.httpMethod = "POST"
        req.httpBody = try JSONEncoder().encode(["mobile": phone, "password": password, "api": api,
            "appKey": appKey, "appCode": appCode, "appSkin": "app", "appversion": appVersion,
            "deviceType": "1", "projectType": projectType])
        let data = try await execute(req, api: api)
        return try decoder.decode(UserSession.self, from: data)
    }

    /// 验证码登录
    func login(phone: String, smsCode: String) async throws -> UserSession {
        guard phone.count == 11 else { throw APIError.invalidPhone }
        if useMock { return try await MockBackend.shared.login(phone: phone, smsCode: smsCode) }
        let api = "ly.mp.app.login.mobileLogin"
        var req = URLRequest(url: liveBaseURL)
        req.httpMethod = "POST"
        req.httpBody = try JSONEncoder().encode(["mobile": phone, "verifyCode": smsCode, "api": api,
            "appKey": appKey, "appCode": appCode, "appSkin": "app", "appversion": appVersion,
            "deviceType": "1", "projectType": projectType])
        let data = try await execute(req, api: api)
        return try decoder.decode(UserSession.self, from: data)
    }

    // MARK: - 车辆信息与状态

    /// 获取授权车辆列表（账号下绑定的车）
    func fetchVehicles() async throws -> [Vehicle] {
        guard UserSessionStore.shared.isLoggedIn else { throw APIError.notLoggedIn }
        if useMock { return try await MockBackend.shared.fetchVehicles() }
        // iOS 实测：车辆列表走 fscarVehicleWidget / fscarDetail（见抓包日志）
        let api = "ly.mp.app.vehicle.control.fscarVehicleWidget"
        var req = URLRequest(url: liveBaseURL)
        req.httpMethod = "POST"
        req.httpBody = try JSONEncoder().encode(["api": api, "appCode": appCode, "appSkin": "app",
            "appversion": appVersion, "deviceType": "1", "projectType": projectType])
        let data = try await execute(req, api: api)
        return try decoder.decode([Vehicle].self, from: data)
    }

    /// 获取车辆实时状态
    func fetchStatus(vehicleID: String) async throws -> VehicleStatus {
        if useMock { return try await MockBackend.shared.fetchStatus(vehicleID: vehicleID) }
        // iOS 实测：车况查询接口
        let api = "ly.mp.app.vehicle.control.fscarCondition"
        var req = URLRequest(url: liveBaseURL)
        req.httpMethod = "POST"
        req.httpBody = try JSONEncoder().encode(["api": api, "vin": vehicleID, "appCode": appCode,
            "appSkin": "app", "appversion": appVersion, "deviceType": "1", "projectType": projectType])
        let data = try await execute(req, api: api)
        return try decoder.decode(VehicleStatus.self, from: data)
    }

    // MARK: - 远程控制

    /// 下发远程控制指令（远程启动、解锁、空调等）
    /// 返回：云端受理结果文案。真实 TBox 指令通常为异步，需轮询执行结果。
    func sendCommand(_ command: RemoteCommand, vehicleID: String) async throws -> String {
        if useMock { return try await MockBackend.shared.execute(command: command) }
        // 抓包数据5实测：远程控制走 INGEEK/dk-car 加密网关，不再是 fsapp 网关。
        // operation=12 为抓到的操作码（解锁/关锁之一）；parameters 为 ECDH+AES 密文。
        // ⚠️ 加密算法在厂商 SDK 内，短期无法独立复刻 → 此处保留结构 + Mock。
        var req = URLRequest(url: idpBaseURL)
        req.httpMethod = "POST"
        req.setValue(ingeekAppId, forHTTPHeaderField: "appId")
        req.setValue("json", forHTTPHeaderField: "Data-Type")
        req.setValue("gzip", forHTTPHeaderField: "Content-Encoding")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // TODO(加密): 1. initializeSdk 取 vos/cloud 公钥 2. ECDH 派生密钥
        //             3. AES 加密 operation+参数 → parameters 4. 生成 x-ingeek-signature/transfer
        let operation = command.ingeekOperationCode ?? ""   // 需按实测码表校正
        let parameters = ""  // 加密后的指令参数，待实现
        req.httpBody = try JSONEncoder().encode(["operation": operation, "parameters": parameters])
        let data = try await executeRaw(req)
        return String(data: data, encoding: .utf8) ?? "指令已下发"
    }
}
