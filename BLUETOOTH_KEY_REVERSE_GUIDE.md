# 蓝牙钥匙 BLE 逆向操作清单

> 整理时间：2026-12-04　目标：东风风神奕炫 2020 款蓝牙钥匙（INGEEK/道客 dk-car SDK）
> 用途：为「风神智控 Lite」的蓝牙钥匙功能提供真实协议依据（复刻你本人车辆的互操作）


---

## 📌 实车进展更新（2026-12-04 18:10）

**UUID 已实车确认！** 用户用 nRF Connect 连接官方 App 蓝牙钥匙所连的同一台车机（设备名 `F0E4A24DF60E`，iOS 系统蓝牙"已连接"），抓取到完整 GATT：

| 项目 | 实车确认值 |
|------|-----------|
| Service | `6E400001-B5A3-F393-E0A9-E50E24DCCA9E`（Nordic UART） |
| Write（App→车，RX） | `6E400002-B5A3-F393-E0A9-E50E24DCCA9E`，属性 Write / Write Without Response |
| Notify（车→App，TX） | `6E400003-B5A3-F393-E0A9-E50E24DCCA9E`，属性 Notify，CCCD `2902` |
| TX 首帧读到 | `5122001063BFC7E4E5093C025F5DCCA41BE968285c417e6b729b9275e33c4344ba0efc3` |

> 注：车机 TBox 支持多中心连接，所以官方 App 连着时 nRF 也能连上，不影响抓取。
> 之前从 APK 提取的 `63612D65...`（ca-evcp-001）等 UUID 可能属于其他通道或新版 SDK，奕炫 2020 款实际走 Nordic UART。

**已落地**：`BLEKeyManager.swift` 的三个 UUID 已替换为实车确认值。

**当前阶段**：UUID ✅ → 下一步抓 **指令码表 + 报文格式**（RX 写入了什么、TX 回应格式），见下方阶段 A4/B。

### 🔑 APK 明文深挖：指令码与报文帧（2026-12-04 18:16 补充）

从梆梆加固 dex 的残留明文字符串里，挖到了**挑战应答认证的指令码和报文模板**：

**认证流程指令码**：
```
7F2D  → 发起挑战（buildChallengeRKE7F2D，doChallengePerformAction "rke send 7f2d to vehicle"）
7F70  → 车机返回挑战数据（"Succeed to receive 7f70 data from vehicle"）
7F71  → App 应答挑战（buildChallengeRKE7F70 / buildRKE7F70 / buildIcceRKE7F70）
7F72  → 执行动作（"doChallengePerformAction, 7F72 time out"）
```

**报文帧模板（明文）**：
```
04030001007F71    ← 帧头 04 03 + 00 01 + 00 + 指令码 7F71
04037F72          ← 帧头 04 03 + 指令码 7F72
```
其他高频指令码：7F27(105次)、7F37、7F4D、7F3F、7F39、7F46、7F51、7F57、7F60 等。

**认证机制确认**：
- `ChallengeRkeResult`、`doChallengePerformAction`、`authAndShareKey`、`doShareKey`
- `libingeek-security-engine.so` → 加解密算法在 native 层
- 日志：`"doPerformAction, challenge parse 7f71 status is unPass"` → 挑战失败会拒绝

**意义**：这意味着即使用户没有安卓设备，我们已经从静态分析拿到了**协议框架**（帧头 + 指令码 + 挑战应答四步流程），只差每一步的具体数据字段（challenge 内容、加密后的应答）需要动态抓包。


### 下一步：用 HCI 抓"解锁时 App 往 RX 写入的字节"

因为 nRF 连上后只能看到 TX 通知，**看不到官方 App 写入 RX 的内容**。要拿写入报文：

1. **安卓手机**（推荐，免 root）：设置 → 开发者选项 → 开启「蓝牙 HCI 信息收集日志」→ 打开官方 App 执行解锁 → 取 `/sdcard/Android/data/bluetooth/btsnoop_hci.log`（部分机型在 `/sdcard/btsnoop_hci.log`）
2. 用 Wireshark 打开，过滤 `bthci_acl`，找 **Write Command** 且句柄对应 `6E400002` 的 Value 字段 → 即指令密文
3. 对比"解锁"和"上锁"两次写入的字节差异 → 定位操作码位置
4. 把抓到的报文发我，我结合 APK 里的 `IngeekBleRealCommand` 类还原码表

iOS 抓 HCI 需 Mac + 开发者模式（蓝牙日志），门槛高，优先用安卓。

---

## 一、为什么选蓝牙钥匙这条路

云端远程控制已确认走 INGEEK 端到端加密（见 `REMOTE_CONTROL_CAPTURE.md`），短期难复刻。
**蓝牙钥匙是独立通道，不依赖云端加密**，且已从 APK 提取到大量类结构，逆向成功率更高。

---

## 二、从 APK 已提取的线索（无需你动手，已完成）

### 2.1 关键类族（明文字符串，梆梆未加密这部分）

| 类名 | 作用 |
|------|------|
| `com.ingeek.ics.carkey.ble.tranport.ICSBleWorker` | **BLE 传输核心**（收发线程） |
| `com.ingeek.ics.carkey.ble.tranport.impl.BleInfo` | **BLE 设备信息**（含 UUID/特征值） |
| `com.ingeek.dks.DKSCarKey` | 蓝牙钥匙主入口（23+ 个 lambda） |
| `com.ingeek.idk.internal.blekey.*` | 蓝牙钥匙内部实现（KeyEnableState / BleConnectState） |
| `com.dftc.base_ble.constant.IngeekBleRealCommand` | **BLE 指令枚举**（解锁/上锁码表） |
| `com.dfrd.ble.ird.IrdBleClientV2` / `UUIDConstants` | IRD 蓝牙客户端 + **UUID 常量类** |
| `com.ingeek.ics.carkey.api.ICSKeyFactory` | 钥匙工厂（login/logout/initWithAppKey） |

### 2.2 候选 BLE UUID（已从 dex 提取）

**私有 UUID（高价值，解码后含 "ca-evcp-001" 车钥匙协议标识）**：
```
63612D65-7663-702D-3030-310110010000   → ASCII "ca-evcp-001..."
6361FFFA-7663-702D-3030-310110010000   → caÿúvcp-001（FFFA 疑似写特征）
6361FFFB-7663-702D-3030-310110010000   → caÿûvcp-001（FFFB 疑似通知特征）
```

**通用 BLE UUID（可能是标准服务或干扰项）**：
```
FF00/FF01/FF02、FFE0/FFE1、FFE8/FFE9/FFEA、FFF0/FFF1/FFF2、FFFD/FFFE、FC47
6e400001/2/3-b5a3-f393-e0a9-e50e24dcca9e  ← Nordic UART（常见透传）
```

> ⚠️ 具体哪组对应奕炫 2020 款，必须用实车验证（见第四节）。

### 2.3 关键日志锚点

`onBleNearbyCarUnlocked, carUUID=%s, unlockTime=%d` —— 近场解锁回调，可用于定位解锁逻辑。

---

## 三、所需的工具与环境

| 工具 | 平台 | 用途 | 获取 |
|------|------|------|------|
| **nRF Connect** (Android/iOS) | 手机 | 扫描 BLE、读服务/特征、收发报文 | 应用商店免费 |
| **抓包工具** | 电脑/手机 | 记录 HCI（可选，进阶） | 见 4.3 |
| **jadx**（已装） | 沙箱 | 反编译脱壳后的 dex | 已就绪 |
| **frida-dexdump** | 安卓真机 | 脱壳取真实 dex | 需 pip 安装 |
| 一台安卓手机 | — | 跑脱壳 + nRF 抓报文 | 普通手机开 USB 调试即可，无需 root |

---

## 四、操作步骤

### 阶段 A：用 nRF Connect 摸清实车 BLE 结构（不需要 root/脱壳，最先做）

**A1. 扫描车辆广播**
1. 手机安装 nRF Connect，打开蓝牙
2. 上车，车辆通电（或下车锁车后靠近）
3. 打开官方 App 的蓝牙钥匙页面，让手机与车建立连接
4. nRF Connect 切到 Scanner，找广播设备名含 `DF`/`Aeolus`/`VCP`/`evcp` 或 MAC 匹配的设备
5. 记录：设备名、MAC 地址、RSSI、广播数据里的 Service UUID

**A2. 连接并枚举 GATT**
1. 连上目标设备，展开服务列表
2. 重点找这些 Service：
   - `63612D65-7663-702D-3030-310110010000`（ca-evcp-001）
   - `0000FF00` / `0000FFE0` / `0000FFF0` / `6e400001`（Nordic UART）
3. 对每个可疑 Service，记录所有 Characteristic 的：
   - UUID
   - 属性（Read / Write / WriteWithoutResponse / Notify / Indicate）
   - 当前值
4. 判定：
   - **Write / WriteWithoutResponse** → App→车 的写特征（下发指令）
   - **Notify / Indicate** → 车→App 的通知特征（状态回应）

**A3. 观察认证握手**
1. 对 Notify 特征点订阅（下箭头图标）
2. 在官方 App 里执行一次"解锁"
3. nRF Connect 里观察 Notify 推送的字节流 —— 这就是**认证/指令回应报文**
4. 同时若能在 Write 特征看到 App 写入的数据（需 HCI 抓包，见 A4），即为**下发的加密指令**

**A4.（进阶）抓 HCI 看写入报文**
- Android：开发者选项 → 开启"蓝牙 HCI 信息收集日志"，复现操作后取 `/sdcard/Android/data/bluetooth/btsnoop_hci.log`
- iOS：用 Mac 的"蓝牙日志"或 Charles 抓不到 BLE（iOS 抓 HCI 需越狱或 PacketLogger + 开发者模式）
- 用 Wireshark 打开 btsnoop，过滤 `bthci_acl`，找 Write Command 的 Value 字段

### 阶段 B：脱壳取指令码表和算法（当 A 阶段知道了特征但不知报文格式时）

**B1. 安卓脱壳**
```bash
# 手机开 USB 调试，安装 frida 服务端 + frida-dexdump
pip3 install frida-tools frida-dexdump
adb devices
frida-dexdump -U -f com.dfcyc.app.dffs -d -o /tmp/dump
```
> 普通安卓手机即可，不需要 root；frida-dexdump 用 gadget attach 方式注入。

**B2. 反编译关键类**
```bash
# dump 出的 dex 用 jadx 反编译
jadx -j 4 -d dks_out /tmp/dump/*.dex
# 重点看这几个类：
#   com.ingeek.dks.DKSCarKey
#   com.ingeek.ics.carkey.ble.tranport.ICSBleWorker
#   com.dftc.base_ble.constant.IngeekBleRealCommand
#   com.dfrd.ble.ird.IrdBleClientV2 / UUIDConstants
```

**B3. 提取三张表**
1. **UUID 表**：确认实际用的 Service/Write/Notify UUID
2. **指令码表**：`IngeekBleRealCommand` 枚举里解锁/上锁/启动等对应的字节值
3. **报文格式**：`assembleCommand` / `getMRawBleCommand` 方法里的组包逻辑（帧头+指令+校验+加密）

### 阶段 C：把结果填进工程

拿到 UUID + 指令码 + 报文格式后，修改：
- `BLEKeyManager.swift`：`serviceUUID` / `writeCharacteristicUUID` / `notifyCharacteristicUUID`（当前是占位的 FF00/FF01/FF02）
- 新增 `BLEProtocol.swift`（如尚未建）：指令码表 + 组包函数 + 认证挑战应答逻辑
- 状态机（扫描→连接→认证→控车→断开）无需改动

---

## 五、时间/难度预估

| 阶段 | 耗时 | 难度 | 是否需要真机 |
|------|------|:---:|:---:|
| A. nRF 摸清 GATT 结构 | 0.5 天 | 低 | 需要车 |
| A4. HCI 抓写入报文 | 1 天 | 中 | 需要车 |
| B. 脱壳 + 反编译 | 1 天 | 中 | 需安卓手机 |
| C. 还原指令码/报文 | 2-3 天 | 中-高 | — |
| 填入工程 + 实车联调 | 1 天 | 中 | 需要车 |

**总计约 5-7 天**，主要瓶颈是反编译后的算法还原。

---

## 六、给你的最小行动清单（按顺序）

1. ✅ 手机装 nRF Connect
2. ☐ 上车，打开官方 App 蓝牙钥匙页
3. ☐ nRF 扫描 → 找到车辆设备 → 记录设备名/MAC
4. ☐ 连接 → 展开 GATT → 截图发我（我看哪些服务/特征是钥匙通道）
5. ☐ 订阅 Notify 特征 → 点一次解锁 → 记录推送字节
6. ☐（可选）安卓手机跑 frida-dexdump → dump 出 dex 发我 → 我反编译出指令码表

**第 4 步的 GATT 截图是关键**——有了它我就能把 BLE UUID 从"候选"变成"确定"，并把 `BLEKeyManager.swift` 的占位值替换成真实值。

---

## 七、合规边界

仅限分析你本人名下车辆、用于个人互操作研究；不分发协议实现、不用于非授权车辆、不绕过厂商服务条款。
