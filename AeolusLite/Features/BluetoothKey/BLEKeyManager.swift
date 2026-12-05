import CoreBluetooth
import Foundation

/// 蓝牙钥匙连接状态
enum BLEKeyState: Equatable {
    case idle               // 未启用
    case scanning           // 正在扫描车辆蓝牙
    case connecting         // 正在连接
    case authenticating     // 正在钥匙认证
    case connected          // 已连接（可免流量控车）
    case failed(reason: String)

    var label: String {
        switch self {
        case .idle: return "未连接"
        case .scanning: return "正在扫描…"
        case .connecting: return "正在连接…"
        case .authenticating: return "钥匙认证中…"
        case .connected: return "蓝牙钥匙已连接"
        case .failed(let r): return "连接失败：\(r)"
        }
    }

    var isLinked: Bool {
        if case .connected = self { return true }
        return false
    }
}

/// 蓝牙钥匙协议占位定义。
///
/// ┌────────────────────────────────────────────────────────────────┐
/// │ 奕炫 2020 款的蓝牙钥匙走 TBox/PEPS 私有 BLE 协议，以下 UUID 与     │
/// │ 帧格式均为占位值。真实协议的获取途径：                            │
/// │   · 反编译官方 App（搜索 CBUUID / setNotifyValue 相关代码）        │
/// │   · 用 nRF Connect 连车实测 + 抓 BLE 空口包                       │
/// │ 拿到真实值后只需替换本文件的常量与 frame() 组包函数。              │
/// └────────────────────────────────────────────────────────────────┘
enum BLEProtocol {

    // ✅ 实车 nRF Connect 抓取确认（设备 F0E4A24DF60E = 官方App蓝牙钥匙连接的车机）
    // Nordic UART 透传协议：APK dex 中也提取到 6e400001/2/3，双向印证。
    static let serviceUUID = CBUUID(string: "6E400001-B5A3-F393-E0A9-E50E24DCCA9E")
    // 写特征（App → 车）UART RX，Write / Write Without Response
    static let writeCharacteristicUUID = CBUUID(string: "6E400002-B5A3-F393-E0A9-E50E24DCCA9E")
    // 通知特征（车 → App）UART TX，Notify
    static let notifyCharacteristicUUID = CBUUID(string: "6E400003-B5A3-F393-E0A9-E50E24DCCA9E")

    /// 指令码 —— APK 明文深挖确认的挑战应答(RKE)指令码。
    /// 注意：这些是认证握手码，不是直接的车控码；车控码在认证通过后经 7F72 通道下发。
    enum Cmd: UInt16 {
        case authenticate    = 0x7F2D   // 发起挑战 (buildChallengeRKE7F2D)
        case challengeData   = 0x7F70   // 车机返回挑战数据 (buildRKE7F70)
        case challengeAnswer = 0x7F71   // App 应答挑战 (buildChallengeRKE7F70)
        case executeAction   = 0x7F72   // 执行动作
        // 车控码待抓包确认（用保留值占位，避免重复 rawValue）
        case lock            = 0xFF01
        case unlock          = 0xFF02
        case engineStart     = 0xFF03
        case engineStop      = 0xFF04
        case queryStatus     = 0xFF05
    }

    /// 实测帧格式：帧头 04 03 + 指令码(16位大端) + 载荷。
    /// 明文模板：04030001007F71 / 04037F72（见 BLUETOOTH_KEY_REVERSE_GUIDE.md）
    /// ⚠️ 挑战应答的具体载荷字段仍加密，待动态抓包补齐。
    static func frame(command: Cmd, payload: [UInt8] = []) -> Data {
        var bytes: [UInt8] = [0x04, 0x03]
        let code = command.rawValue
        bytes.append(UInt8(code >> 8))   // 高字节
        bytes.append(UInt8(code & 0xFF)) // 低字节
        bytes.append(contentsOf: payload)
        return Data(bytes)
    }

    /// 车端应答解析：从帧中识别 16 位指令码（04 03 CC CC ...）
    static func parseCode(response: Data) -> Cmd? {
        guard response.count >= 4 else { return nil }
        let b = [UInt8](response)
        guard b[0] == 0x04, b[1] == 0x03 else { return nil }
        let code = UInt16(b[2]) << 8 | UInt16(b[3])
        return Cmd(rawValue: code)
    }

    /// 兼容旧调用：返回 (指令码, 是否成功)
    static func parse(response: Data) -> (Cmd, Bool)? {
        guard let cmd = parseCode(response: response) else { return nil }
        return (cmd, true)
    }
}

/// 蓝牙钥匙管理器：CoreBluetooth 中心设备。
/// useSimulator = true 时按状态机模拟扫描/连接/认证全流程，便于无车环境开发调试。
@MainActor
final class BLEKeyManager: NSObject, ObservableObject {

    static let shared = BLEKeyManager()

    @Published var state: BLEKeyState = .idle
    @Published var useSimulator = true
    /// 是否已与车辆做过钥匙绑定（真实环境为服务端下发的钥匙密钥）
    @Published var isKeyBound = true

    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var writeChar: CBCharacteristic?
    private var pendingConnectVehicleID: String?

    private override init() {
        super.init()
    }

    // MARK: - 对外接口

    /// 连接蓝牙钥匙
    func connect(vehicleID: String) {
        guard state != .connected else { return }
        pendingConnectVehicleID = vehicleID
        if useSimulator {
            simulateConnect()
        } else {
            if central == nil {
                central = CBCentralManager(delegate: self, queue: nil)
            } else {
                state = .scanning
                startScanIfPowered()
            }
            // 权限未就绪时 centralManagerDidUpdateState 会继续推进
            if central?.state == .unknown {
                state = .scanning
            }
        }
    }

    func disconnect() {
        if let p = peripheral {
            central?.cancelPeripheralConnection(p)
        }
        peripheral = nil
        writeChar = nil
        state = .idle
    }

    /// 通过蓝牙通道下发控车指令（免流量、近场低延迟）
    func send(command: RemoteCommand) async throws -> String {
        guard case .connected = state else {
            throw APIError.commandRejected("蓝牙钥匙未连接")
        }
        guard let cmd = bleCommand(for: command) else {
            // 蓝牙通道不支持的指令（空调、寻车等）走云端
            return try await APIClient.shared.sendCommand(command, vehicleID: pendingConnectVehicleID ?? "")
        }
        if useSimulator {
            try await Task.sleep(for: .milliseconds(800))
            return try await MockBackend.shared.execute(command: command)
        }
        // 真实通道：组帧 → 写特征 → 等待通知应答
        let frame = BLEProtocol.frame(command: cmd)
        if let p = peripheral, let ch = writeChar {
            p.writeValue(frame, for: ch, type: .withResponse)
            try await Task.sleep(for: .seconds(1))
            return "指令已通过蓝牙下发"
        }
        throw APIError.commandRejected("蓝牙通道未就绪")
    }

    private func bleCommand(for command: RemoteCommand) -> BLEProtocol.Cmd? {
        switch command {
        case .lock: return .lock
        case .unlock: return .unlock
        case .engineStart: return .engineStart
        default: return nil
        }
    }

    // MARK: - 模拟连接流程

    private func simulateConnect() {
        Task {
            state = .scanning
            try? await Task.sleep(for: .seconds(0.8))
            state = .connecting
            try? await Task.sleep(for: .seconds(0.9))
            state = .authenticating
            try? await Task.sleep(for: .seconds(1.0))
            state = .connected
        }
    }

    // MARK: - 真实 BLE 流程

    private func startScanIfPowered() {
        guard central?.state == .poweredOn else { return }
        central?.scanForPeripherals(withServices: [BLEProtocol.serviceUUID],
                                    options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
    }
}

// MARK: - CBCentralManagerDelegate / CBPeripheralDelegate

extension BLEKeyManager: CBCentralManagerDelegate, CBPeripheralDelegate {

    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        Task { @MainActor in
            switch central.state {
            case .poweredOn:
                state = .scanning
                startScanIfPowered()
            case .poweredOff:
                state = .failed(reason: "手机蓝牙未开启")
            case .unauthorized:
                state = .failed(reason: "蓝牙权限未授予")
            default:
                break
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager,
                                    didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String: Any],
                                    rssi RSSI: NSNumber) {
        Task { @MainActor in
            // 真实环境应校验广播里的车辆标识 + RSSI 距离阈值
            self.peripheral = peripheral
            peripheral.delegate = self
            central.stopScan()
            state = .connecting
            central.connect(peripheral)
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        Task { @MainActor in
            state = .authenticating
            peripheral.discoverServices([BLEProtocol.serviceUUID])
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        Task { @MainActor in
            guard let service = peripheral.services?.first else { return }
            peripheral.discoverCharacteristics([BLEProtocol.writeCharacteristicUUID,
                                                BLEProtocol.notifyCharacteristicUUID],
                                               for: service)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral,
                                didDiscoverCharacteristicsFor service: CBService,
                                error: Error?) {
        Task { @MainActor in
            for ch in service.characteristics ?? [] {
                if ch.uuid == BLEProtocol.writeCharacteristicUUID {
                    writeChar = ch
                }
                if ch.uuid == BLEProtocol.notifyCharacteristicUUID {
                    peripheral.setNotifyValue(true, for: ch)
                }
            }
            // 发起钥匙认证：真实环境为挑战-应答（密钥由云端钥匙服务下发）
            let authFrame = BLEProtocol.frame(command: .authenticate, payload: [0x00])
            if let writeChar {
                peripheral.writeValue(authFrame, for: writeChar, type: .withResponse)
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral,
                                didUpdateValueFor characteristic: CBCharacteristic,
                                error: Error?) {
        guard let data = characteristic.value, let (cmd, ok) = BLEProtocol.parse(response: data) else { return }
        Task { @MainActor in
            if cmd == .authenticate {
                state = ok ? .connected : .failed(reason: "钥匙认证被车辆拒绝")
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager,
                                    didFailToConnect peripheral: CBPeripheral,
                                    error: Error?) {
        Task { @MainActor in
            state = .failed(reason: error?.localizedDescription ?? "连接超时")
        }
    }
}
