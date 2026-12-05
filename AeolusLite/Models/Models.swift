import Foundation

// MARK: - 车辆模型

/// 云端下发的授权车辆信息
struct Vehicle: Codable, Identifiable, Equatable {
    /// 云端车辆唯一标识（真实环境对应 VIN 或车辆 ID）
    let id: String
    /// 车型名称，如 "奕炫 2020款 230T 自动炫悦版"
    let model: String
    /// 车牌号
    let plateNo: String
    /// 车架号
    let vin: String
}

/// 车辆实时状态（车况上报）
struct VehicleStatus: Codable, Equatable {
    /// 小电瓶电量百分比
    var batteryPercent: Int = 76
    /// 油量百分比
    var fuelPercent: Int = 58
    /// 是否已驻车（P 档 / 手刹拉起）
    var isParked: Bool = true
    /// 车门是否已上锁
    var isLocked: Bool = true
    /// 发动机是否运行中
    var engineRunning: Bool = false
    /// 空调是否开启
    var acOn: Bool = false
    /// 四轮胎压（bar），顺序：左前、右前、左后、右后
    var tirePressures: [Double] = [2.31, 2.29, 2.28, 2.30]
    /// 四轮胎温（℃）
    var tireTemps: [Int] = [17, 18, 16, 17]
    /// 总里程（km）
    var odometerKM: Double = 23_456
    /// 状态更新时间
    var updatedAt: Date = Date()

    static let sample = VehicleStatus()
}

// MARK: - 远程指令

/// 精简版保留的远程控制指令集合
enum RemoteCommand: String, CaseIterable, Identifiable {
    case unlock        // 解锁
    case lock          // 上锁
    case climate       // 空调
    case findCar       // 寻车
    case openTrunk     // 开后备箱
    case engineStart   // 启动
    case closeWindows  // 升车窗
    case ventWindows   // 车窗透气
    case openSunroof   // 开天窗
    case tiltSunroof   // 天窗翘起

    var id: String { rawValue }

    /// INGEEK 网关操作码。抓包数据5只实测到 operation=12（解锁/关锁之一，未确认）。
    /// 其余指令码待二次抓包确认；拿到后按实际值替换。返回 nil 表示尚未确认。
    var ingeekOperationCode: String? {
        switch self {
        case .unlock, .lock: return "12"   // ⚠️ 二选一待确认，需分别抓包
        default: return nil
        }
    }

    var title: String {
        switch self {
        case .unlock: return "解锁"
        case .lock: return "上锁"
        case .climate: return "空调"
        case .findCar: return "寻车"
        case .openTrunk: return "开后备箱"
        case .engineStart: return "启动"
        case .closeWindows: return "升车窗"
        case .ventWindows: return "车窗透气"
        case .openSunroof: return "开天窗"
        case .tiltSunroof: return "天窗翘起"
        }
    }

    /// SF Symbol 图标名（可按喜好替换）
    var icon: String {
        switch self {
        case .unlock: return "lock.open.fill"
        case .lock: return "lock.fill"
        case .climate: return "fan.fill"
        case .findCar: return "light.beacon.max.fill"
        case .openTrunk: return "car.side.fill"
        case .engineStart: return "power"
        case .closeWindows: return "arrow.up.to.line"
        case .ventWindows: return "wind"
        case .openSunroof: return "rectangle.topthird.inset.filled"
        case .tiltSunroof: return "arrowtriangle.up.fill"
        }
    }

    /// 执行前是否需要二次确认（危险操作）
    var requiresConfirm: Bool {
        switch self {
        case .engineStart, .openTrunk, .tiltSunroof, .openSunroof:
            return true
        default:
            return false
        }
    }
}

// MARK: - 账户模型

struct UserSession: Codable, Equatable {
    let phone: String
    let token: String
    let loginAt: Date
}
