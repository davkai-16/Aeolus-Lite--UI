# 钥匙下发通道逆向突破：从「缺钥匙死局」到「完整 API 地图」

> 发现时间：2026-12-04
> 数据来源：本地保留的官方 APK 脱壳产物 `dexdata.bin`（142MB）提取的 90 万行字符串 + iOS 抓包数据 5
> 意义：这是整个项目最关键的突破——把此前"核心障碍是缺一把合法钥匙"的定性结论，推进为一张**可执行的钥匙下发/分享 API 地图**

---

## 〇、一句话结论

官方 App 里存在一整套**云端钥匙管理 API**：车主可通过短信验证码把蓝牙钥匙**分享给另一个手机号/用户**（即"共享钥匙"），被分享方**激活**后即可拿到一把官方云端合法签发的钥匙。

这正好印证了第三方案例（BYD 伪装手表领钥匙）的判断：**不需要破解车里的私钥，而是让云端合法下发钥匙**。东风风神的对应通道就是官方手册里的"车主钥匙共享"，我们已在 APK 中定位到它的完整类族、方法链和 API 路径。

---

## 一、抓包侧的直接线索（数据5）

`vs/sdk/v1/initializeSdk` 的响应里，此前被忽略的两个字段：

```json
{
  "hubEndpoint": "https://dh-api.dk-car.com",
  "physicalKeyManagementChannel": 1,
  "vosPublicKey": "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAE...",
  "traceURL": "https://dk-diting-pro.dfiov.com.cn/diting-collector-server-srv"
}
```

| 字段 | 含义 | 价值 |
|------|------|------|
| `hubEndpoint` | 道客（INGEEK）数字钥匙 Hub | **钥匙下发/分享都在 Hub 上**，是本次发现的网络入口 |
| `physicalKeyManagementChannel: 1` | 物理钥匙管理通道已启用 | 实锤该车型开通了钥匙管理通道 |

> 注意：现有抓包只是 SDK 初始化时**拿到**了 Hub 地址，还没真正调用钥匙分享接口——因为抓包时没进入"钥匙管理/分享"界面。这解释了为什么之前在抓包里找不到钥匙接口。

---

## 二、SDK 厂商确认：银基科技 INGEEK

`dk-car` / `dh-api` 属于**银基科技（INGEEK）**的数字钥匙方案。联网确认：

- 官网产品页：[ingeek.com/product](https://www.ingeek.com/product?tp=1) — DK System 三端软硬一体 + Device HUB 设备厂商集成平台，兼容 CCC/ICCE/ICCOA/自有协议
- 同厂通用 App：**乘趣 / 诺基数钥**（包名 `com.ingeek.nokey`），官方功能就是"云端存储数字钥匙 + 在线分享钥匙给亲友"
- 东风风神走的是 INGEEK 的 **hub5 / CCC / ICCOA / 自有协议** 多协议栈

**关键推论**：钥匙是**云端签发并存储**的，App 只是持有者。因此正确方向是走官方分享通道拿钥匙，而非逆向 carkey 私钥。

---

## 三、APK 里挖出的钥匙分享类族（核心成果）

### 3.1 东风自研封装层 `com.dfrd.ble_ingeek`

```
IngeekBleClient
├── initIngeekDK / loginToIngeekDK / startInitAndLogin  初始化并登录 INGEEK DK
├── getUserTicket                                       获取用户票据
├── queryLocalKeys                                      查询本地钥匙
├── requestShareKey / requestShareKeyV2                 ★ 请求分享钥匙
├── activateKey / activeKey                             ★ 激活钥匙
├── connectVehicleBle / connectVehicle                 连接车辆 BLE
├── sendCommand                                        发送车控指令
└── capabilities / queryCalibrationStatus ...          能力/校准
```

日志字符串实锤：`requestShareKey success` / `activateKey code = ` / `activateKey vin = ` / `activateKey walletCapability = `。

### 3.2 云端服务层 `com.dftc.base_ble.service`

```
BluetoothServiceManager（Retrofit 封装，excute / excuteCombined）
├── applyBluetoothKey / applyBluetoothKeyV1    申请蓝牙钥匙
├── activeBlueToothKeyV1 / V2                  激活蓝牙钥匙
├── queryBluetoothKeyListV1 / V2               查询钥匙列表
├── requestShareKey / requestShareKeyV2        ★ 请求分享钥匙
├── getPairingCode / getUserTicket             配对码 / 用户票据
├── updateBluetoothKey / dateUpdate            更新钥匙 / 日期
└── queryBluetoothServices / getValidDay ...   服务 / 有效期

BluetoothApiService（Retrofit 接口，见第四节 API 路径）
```

### 3.3 用户授权分享层 `com.dftc.authorize_user_old_car`（"授权老车用户"模块）

```
AuthAndShareKeyUseCase        ★ 授权并分享钥匙（authAndShareKeyToUser）
UserAuthorizeDetailActivity   UI：ingeekShareBleKey / startAuthAndShareKey
SendSmsDialog                 短信验证码对话框
ShareBluetoothKeyVerifySmsCodeParam  ★ 分享钥匙短信验证码校验参数
AddAndShareUserParam / AuthorizeUserParam / InviteListParam / GetShareDetailParam
```

### 3.4 INGEEK ICS CarKey 标准层 `com.ingeek.ics.carkey`

```
ICSCarKey / ICSCarKeyV3 / ICSCarKeyImpl        标准钥匙接口
ICSKeyManagerKeyType / KeyOperationType        钥匙类型 / 操作类型枚举
entity/ICSSharedKeyParameters / ICSAddedKeyParameters / ICSRedeemedKeyParameters
entity/FriendReceiveKeyResponse                ★ 好友接收钥匙响应
entity/hub5/  KeyCcc / KeyCot / KeyIcce / ICSKeySharingResponse / CotReceiveKeyRequest
实体：sharedDigitalKeyId / sharedDigitalKeyDataList / applierSubject
```

---

## 四、真实 API 路径清单（从 strings 直接提取）

### 4.1 蓝牙钥匙分享（东风/DFTC 侧）

| API 路径 | 用途 |
|----------|------|
| `api/bluetooth/key/share` | 蓝牙钥匙分享 |
| `api/v2/bluetooth/key/share` | 蓝牙钥匙分享 V2 |
| `api/bluetooth/key/validDay` | 钥匙有效期 |
| `api/bluetooth/key/dateUpdate` | 钥匙日期更新 |
| `api/bluetooth/key/apply`* | 申请蓝牙钥匙（类族推断） |

### 4.2 INGEEK hub5 / 标准协议侧（钥匙签发与接收）

| API 路径 | 用途 |
|----------|------|
| `api/device-oem/a/fast/v1/owner/share` | 车主分享钥匙 |
| `api/device-oem/a/fast/v1/friend/activateKey` | 好友激活钥匙 |
| `api/device-oem/a/fast/v1/owner/activateKey` | 车主激活钥匙 |
| `api/device-oem/a/fast/v1/owner/signVehicleCert` | 车辆证书签名 |
| `api/device-oem/a/v3/owner/device/terminate/friendKey` | 终止好友钥匙 |
| `api/ccc/a/v1/cot/owner/share` | CCC 车主分享 |
| `api/ccc/a/v1/cot/share/receiveKey` | CCC 接收钥匙 |
| `api/ccc/a/v2/apply/share/receiveKey` | 申请分享接收钥匙 |
| `api/ccc/a/v3/apply/share/attestation` | 分享证明 |
| `api/ccc/a/ccc/v1/activateKey` / `cot/v1/activateKey` | CCC 激活钥匙 |
| `api/ccc/a/cot/v1/key/download` | CCC 钥匙下载 |
| `api/ccc/a/v1/certificateMaterials/apply` | 申请证书材料 |
| `api/vehicleoem/a/v1/icce/downloadKey` | ICCOA 下载钥匙 |
| `api/vehicle/a/v1/query/key/status` | 查询钥匙状态 |
| `api/vehicle/a/v1/keyLearning` | 钥匙学习 |

### 4.3 钥匙分享 H5 页面

```
https://hybrid.fav-car.com/nub/key-share
https://integration-hybrid.fav-car.com/nub/key-share   （集成环境）
https://staging-hybrid.fav-car.com/nub/key-share       （预发环境）
```

> `nub/key-share` 是 INGEEK 的钥匙分享 H5，车主分享钥匙走的就是这个页面（对应官方手册"分享给手机号"）。

---

## 五、完整钥匙分享流程（拼图还原）

```
【车主侧】
1. 进入钥匙管理 → 分享钥匙 → 打开 H5: hybrid.fav-car.com/nub/key-share
2. 输入被分享人手机号 → 发送短信验证码（SendSmsForAddUserParam）
3. 校验验证码（ShareBluetoothKeyVerifySmsCodeParam）
4. authAndShareKeyToUser → api/bluetooth/key/share + api/device-oem/.../owner/share
5. 云端生成一把新钥匙，绑定给被分享手机号，下发凭证

【被分享方/新设备侧】
6. 收到短信 → 用自己账号登录
7. activateKey（activateKey code = / vin = / walletCapability =）
   → api/device-oem/a/fast/v1/friend/activateKey
8. 拿到本地钥匙（queryLocalKeys）→ 云端签发证书/密钥材料
9. 连接车辆 BLE → 7F2D 发起挑战 → 7F70 挑战数据 → 7F71 应答 → 7F72 执行
```

**这就是 BYD"伪装新设备领钥匙"模式在东风风神上的对应通道**——而且不需要伪装手表，直接用官方"分享给手机号"功能即可。

---

## 六、对项目的意义与下一步

### 已完成（本次）
- ✅ 定位钥匙下发 Hub：`dh-api.dk-car.com`
- ✅ 挖出钥匙分享完整类族与 18+ API 路径
- ✅ 拼出"分享 → 激活 → 挑战应答"的端到端流程
- ✅ 确认这是官方合法通道，不涉及破解私钥

### 关键待办（按可行性）

**路线 A：重抓"钥匙分享"过程的包（最高价值）**
- 用 Charles 抓官方 App：进入钥匙管理 → 分享钥匙给一个自己能收短信的手机号 → 走完 → 接收方激活
- 目标：拿到 `api/bluetooth/key/share` / `friend/activateKey` / `receiveKey` 的**完整请求体、签名、响应**
- 这是把上面 API 地图变成"可调用实现"的唯一缺口

**路线 B：分析 H5 分享页**
- WebFetch `https://hybrid.fav-car.com/nub/key-share`（可能需登录态）
- H5 页面通常把 API 调用逻辑写在 JS 里，比 native 更好逆向

**路线 C：保留现有 Mock**
- 如果不想深入授权通道，当前 Mock 演示版已是完整交付

### ⚠️ 现实约束（必须正视）
1. 分享需要**短信验证码**——需要你有第二张能收短信的卡（或接受验证码的手机号）
2. 被分享钥匙受官方有效期/次数限制（同一车最多分享 4 个手机号）
3. 钥匙材料最终存在安全芯片/系统钥匙串里，`activateKey` 后的密钥仍可能被 Android Keystore / iOS Keychain 保护，能否导出用于第三方 App 仍待验证

---

## 七、结论

**我们找到了正确的门。** 此前所有努力都卡在"没有车里私钥"，但这张 API 地图证明：东风风神的钥匙是**云端可分享、可下发**的。剩下的不再是密码学难题，而是**授权流程复刻**——抓一次分享过程的包，就能把最后一块拼图补齐。

> ⚠️ 合规边界：本研究仅限本人车辆的互操作实验，不分发、不用于他人车辆。云端接口调用需你自己账号授权，请遵守官方服务条款。
