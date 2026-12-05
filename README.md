# 风神智控 Lite

东风风神奕炫 2020 款车主专用精简控车 App。只保留两大核心能力：

- **远程控制**：解锁/上锁、空调、寻车、后备箱、远程启动、车窗/天窗（云端通道）
- **蓝牙钥匙**：近场免流量控车（CoreBluetooth，私有协议占位 + 模拟协议全流程）

登录方式与官方「东风风神」App 一致：手机号 + 密码 / 短信验证码，从云端获取授权车辆信息。

> ⚠️ **使用声明**：本项目为个人学习用途，仅限控制**本人名下**车辆。对接官方云端接口可能违反官方服务条款，请自行评估风险；不要将任何账号凭据、接口签名逻辑用于商业用途或分发给他人。

---

## 一、运行

1. 用 **Xcode 16+** 打开 `AeolusLite.xcodeproj`（工程使用文件系统同步分组，源码目录自动纳入编译）
2. 选一个 iPhone 模拟器（iOS 17+），直接 **⌘R** 运行
3. 登录页为模拟云端：任意 11 位手机号 + ≥6 位密码即可登录；验证码登录的验证码是 `123456`
4. 首页即为参考视频同款布局：车型/油量/驻车状态 → 车辆俯视图 + 四角胎压 → 九宫格控制按钮
5. 点右上角电波图标进入**蓝牙钥匙页**，可体验「扫描 → 连接 → 钥匙认证 → 近场控车」全流程（模拟协议）

## 二、项目结构

```
AeolusLite/
├── App/                  应用入口、根路由、会话存储
├── Models/               车辆 / 车况 / 指令 / 会话模型
├── Networking/
│   ├── APIClient.swift   ★ 云端接口层（真实对接替换点全部集中在此）
│   └── MockBackend.swift 内置模拟云端（登录/车辆/指令全链路可跑）
├── Features/
│   ├── Login/            登录页（密码 / 短信双方式）
│   ├── Home/             控制台主页（SceneKit 3D 车模 + 圆形主控按钮 + 胶囊次级按钮）
│   └── BluetoothKey/     蓝牙钥匙页 + BLEKeyManager + 协议占位
├── Theme/                深色主题色板与按钮样式
└── Resources/Assets.xcassets
```

## 三、对接真实东风风神云端（TODO 清单）

所有替换点集中在 `Networking/APIClient.swift`，共 3 处：

| # | 位置 | 内容 |
|---|------|------|
| 1 | `liveBaseURL` | 用 **Charles / Fiddler** 对官方 App 抓包，拿到接口域名 |
| 2 | `sign(_:)` | 官方 App 的请求加签（通常是 timestamp + nonce + HMAC/AES，写在 header） |
| 3 | 各接口 TODO(3a–3f) | 把 DTO 字段替换成抓包到的真实 JSON 结构 |

抓包要点：官方 App 大概率有 **SSL Pinning**，需要用 Charles 的「SSL Proxying + 安装根证书」，若被 Pinning 拦截则需越狱设备绕过或用 Frida 脚本。模拟开关在设置面板：`云端接口使用 Mock 模拟` 关闭即走真实通道。

## 四、对接真实蓝牙钥匙协议

所有占位集中在 `Features/BluetoothKey/BLEKeyManager.swift` 顶部的 `BLEProtocol`：

| # | 占位项 | 获取途径 |
|---|--------|----------|
| 1 | Service / 写 / 通知 特征 UUID | 反编译官方 App 搜索 `CBUUID`，或用 **nRF Connect** 连车实测 |
| 2 | 指令码表（开锁/闭锁/启动） | BLE 空口抓包（如 nRF Sniffer）对比操作前后的报文 |
| 3 | 认证算法（挑战-应答） | 反编译分析；密钥通常由云端钥匙服务下发 |

拿到真实值后只需替换 `BLEProtocol` 中的常量与 `frame()` 组包函数，`BLEKeyManager` 的状态机无需改动。模拟开关在设置面板：`蓝牙钥匙使用模拟协议`。

## 五、编译验证（无 Mac 也能确认代码是否通过）

iOS/SwiftUI 工程**无法在 Linux 上真编译**（缺 iOS SDK）。两条验证路径：

**路径 A：GitHub Actions 云端编译（推荐，免费）**
1. 把本目录推到你的 GitHub 仓库（`.github/workflows/ios-build.yml` 已配好）
2. 每次 push 会自动用 macOS runner 执行 `xcodebuild`，编译失败会让 CI 变红并打印 `error:` 行
3. 也可在仓库 Actions 页手动点 "Run workflow"

**路径 B：本地有 Mac/Xcode**
```bash
xcodebuild -project AeolusLite.xcodeproj -target AeolusLite \
  -sdk iphonesimulator -configuration Debug build CODE_SIGNING_ALLOWED=NO
```

**路径 C：本地无 Xcode 的快速预检（仅抓语法层错误）**
```bash
python3 scripts/swift_syntax_check.py
```
> 注意：脚本只做括号/引号/注释配对，**不能替代真编译**（类型错误、SwiftUI API 签名抓不到）。

## 六、已知限制

- **3D 车模为 SceneKit 程序化生成的示意模型**（白色车身/深色座舱/贯穿尾灯，风格贴近奕炫），非官方 3D 素材。如拿到官方 USDZ/GLB 车模，替换 `Car3DView.swift` 中 `buildCarNode()` 即可（文件内有标注），拖拽/吸附/自动旋转逻辑不用动
- Mock 登录仅校验密码长度，不校验真实性
- 远程指令为「下发即成功」模拟；真实 TBox 指令通常异步（Init → 轮询执行结果），已在 `TODO(3f)` 标注
- Token 目前存 UserDefaults（演示用），上架前应换 **Keychain**
- 未接入推送（车辆报警/状态变更通知），官方 App 使用厂商推送通道


## 抓包分析

- `IOS_CAPTURE_ANALYSIS.md`：iOS 端抓包分析，确认真实网关与签名结构。


## 远程控制抓包分析

- `REMOTE_CONTROL_CAPTURE.md`：发现真实远程控制走 INGEEK 加密网关，详见文档。


## 蓝牙钥匙逆向

- `BLUETOOTH_KEY_REVERSE_GUIDE.md`：BLE 逆向操作清单。


## 安全引擎逆向

- `SECURITY_ENGINE_REVERSE.md`：INGEEK 安全引擎 so 逆向报告。

- `THIRD_PARTY_REFERENCE.md`：第三方车控客户端逆向思路借鉴。

## ★ 钥匙下发通道（最关键突破）

- `KEY_DISTRIBUTION_DISCOVERY.md`：从 APK 脱壳产物挖出完整钥匙分享/激活 API 地图（Hub 地址、18+ 路径、端到端流程）。核心结论——钥匙是云端可分享下发的，不需破解私钥。
