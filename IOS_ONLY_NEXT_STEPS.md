# 没有安卓设备时的三条路（iOS 环境 BLE 逆向）

> 整理时间：2026-12-04　前提：你只有 iPhone + nRF Connect，无安卓设备

---

## 现状盘点（已经拿到的）

| 项目 | 状态 | 来源 |
|------|------|------|
| 车机设备 | ✅ `F0E4A24DF60E` | 系统蓝牙"已连接" + 你的确认 |
| GATT UUID | ✅ Nordic UART `6E400001/2/3` | nRF 实车抓取 |
| 认证流程指令码 | ✅ `7F2D→7F70→7F71→7F72` | APK 明文深挖 |
| 帧头模板 | ✅ `04 03 ...` | APK 明文 `04030001007F71` |
| **挑战载荷/加密应答** | ❌ 在 `libingeek-security-engine.so` | native 层加密 |
| **车控指令码** | ❌ 认证后走 7F72 的具体内容 | 需动态抓写入 |

核心缺口：**App 往 RX (`6E400002`) 写入的具体字节**。nRF 只能看 TX 通知，看不到官方 App 的写入。

---

## 路线 A：nRF Connect 主动探测（零成本，现在就能试）

**原理**：nRF 可以直接往 Write 特征写字节，观察 TX 回应。虽然不知道加密应答怎么构造，但可以先摸清车机的"脾气"。

**步骤**：
1. nRF 连上车机，订阅 TX (`6E400003`) 通知
2. 写入探测帧，例如 APK 里挖到的明文模板：`04-03-00-01-00-7F-71`（挑战应答），或最简单的 `04-03-7F-2D`（发起挑战）
3. 观察 TX 是否返回 `7F70` 挑战数据 —— 如果返回，说明车机进入了认证流程
4. 记录所有 TX 响应字节

**局限**：
- 如果你是**首次**连接（未配对），车机可能要求先做 shareKey（密钥下发），直接写 7F2D 可能无响应
- 挑战应答的加密计算在 native 层，就算拿到 7F70 的 challenge，也算不出 7F71 应答

**价值**：能验证帧格式是否正确、车机是否响应，为后续抓包铺路。**建议先花 10 分钟试一下**。

---

## 路线 B：借一台 Mac 抓 iOS 蓝牙 HCI（能拿到写入字节）

iOS 抓 BLE 流量需要 Mac，但**只要能借到一台 Mac（不用开发者账号）就能做**：

### 方法 B1：Bluetooth Explorer + PacketLogger（Apple 官方工具）
1. Mac 安装 **Additional Tools for Xcode** 里的 `Bluetooth Explorer`（免费，无需付费开发者账号）
2. iPhone 通过 USB 连 Mac
3. 打开 Bluetooth Explorer → Tools → **Bluetooth Packet Logger**
4. 选择设备为你的 iPhone，开始记录
5. iPhone 上打开官方 App，执行解锁/上锁
6. 停止记录，导出 HCI 日志（`.pklg` 格式）
7. 用 Wireshark 打开，过滤 `bthci_acl` 或 `btatt`，找到 **Write Command** 且句柄对应 `6E400002` 的 Value

### 方法 B2：macOS 自带的蓝牙日志命令
```bash
# 在 Mac 上开启蓝牙调试日志
sudo defaults write /Library/Preferences/com.apple.Bluetooth ControllerPowerState -int 1
sudo killall -HUP bluetoothd
# 日志位于 /var/log/bluetooth/ 下的 .pklg 文件
```
复现操作后把 `.pklg` 发我，我来分析。

> ⚠️ iOS 抓 HCI 的限制：只能抓到**Mac 自己**的蓝牙流量。要抓 iPhone 的，必须通过 USB 调试模式（B1 方法）或越狱。**B1 是最可行的**。

---

## 路线 C：不抓写入，直接还原 native 算法（最硬核但最彻底）

**原理**：`libingeek-security-engine.so` 里有认证算法。虽然这是 Android 的 so，但 iOS App 里也有对应的 OC/Swift 实现（同样的算法，跨平台一致）。

**做法**：
1. 用 `strings` + Ghidra 分析 `libingeek-security-engine.so`（我已下载 APK，so 文件在沙箱里）
2. 定位 `doChallengePerformAction`、`buildChallengeRKE7F71` 等函数
3. 还原 challenge → answer 的加密算法
4. 如果能还原，就可以**自己构造 7F71 应答**，完全不需要抓官方 App 的写入

**可行性评估（已完成第一轮分析）**：

我分析了 `libingeek-security-engine.so`（4.8MB，stripped）：
- ✅ **静态链接了完整 OpenSSL**（AES-128/256-GCM/CBC、ECDH、KDF、HMAC、SHA 全系列算法都在）
- ✅ 源码路径泄露：`/Users/qinbaoyuan/Workspace/Android/4.0.0/latest/idk_security_engine/src/core_engine/security_engine.cpp`
- ✅ JNI 类：`com/ingeek/security/SecurityEngineImpl`，方法经 `JNI_OnLoad` 动态注册
- ✅ 密钥派生线索：`derive_secret`、`derive_kdk`、`ECDH`、`HKDF`
- 结论：**用的是标准密码学原语（ECDH 派生 + AES），不是自定义白盒加密 → 理论上可还原**

**剩余工作**：需 Ghidra 反汇编 `JNI_OnLoad` 找动态注册的方法表，再逆向 `security_engine.cpp` 的调用逻辑。这是纯静态工作，不依赖你的任何设备，我可继续推进。

---

## 我的建议（按性价比排序）

| 顺序 | 路线 | 耗时 | 成功率 | 说明 |
|------|------|------|:---:|------|
| 1️⃣ | **路线 A：nRF 主动探测** | 10 分钟 | 中 | 零成本，先试帧格式对不对 |
| 2️⃣ | **路线 C：我分析 so** | 我来，你等 | 中-高 | 不用你动手，我先把算法难度摸清 |
| 3️⃣ | **路线 B：借 Mac 抓 HCI** | 半天 | 高 | 最直接，但需要 Mac |

**下一步你只需要做一件事**：告诉我要不要我现在就开始分析 `libingeek-security-engine.so`（路线 C）——这是**不需要你任何设备**的路，我这边就能推进。

---

## 附：挑战应答协议框架（已确认）

```
车机                              App
 │                                 │
 │◀──── 7F2D 发起挑战 ─────────────│  buildChallengeRKE7F2D
 │                                 │
 │───── 7F70 + challenge 数据 ────▶│  buildRKE7F70 / 解析 challenge
 │                                 │  ← 加密计算（native 层）
 │◀──── 7F71 + 加密应答 ───────────│  buildChallengeRKE7F70
 │                                 │
 │───── 认证结果 ──────────────────▶│  "challenge status is unPass"=失败
 │                                 │
 │◀──── 7F72 + 车控指令 ───────────│  执行解锁/上锁等
```

帧头：`04 03` + 指令码(2字节) + 载荷。已挖到的明文模板：`04030001007F71`、`04037F72`。
