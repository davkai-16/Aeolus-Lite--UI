# 远程控制指令抓包分析报告（抓包数据5.zip）

> 分析时间：2026-12-04　抓包时间：2026-12-04 07:46:07–07:46:18（约11秒）
> 操作步骤：关后台、关蓝牙 → 打开 App → 进入远程控制 → 解锁车门 → 关闭车门
> App：东风风神 4.8.1 (iOS)，User-Agent `taroDemo/4.8.1`

---

## 一、重大突破：找到了真正的远程控制通道

这次抓到了**远程控制的真实网络请求**，与此前 fsapp 网关是完全不同的一套系统。

### 1.1 核心指令请求（文件 60）

```
POST https://idp-prd.dfiov.com.cn/sdk/apis/v3/business/operation HTTP/1.1
Host: idp-prd.dfiov.com.cn
appId: 022b476e0f4a3550
x-ingeek-timestamp: 1796348768298
x-ingeek-signature: 6d35fa9960104e96e859abbd9c84d769     ← 32位MD5签名（含密钥）
x-ingeek-requestid: r99qGpJfQlVD0M6PO8ImJ7mvYNxkmhyU
x-ingeek-deviceId: 7DE3E1419B88445FA8042305B3A57C94
x-ingeek-device: iPhone17,1
x-ingeek-os: 27.0
x-ingeek-color: orange
x-ingeek-transfer: TQcQg0CiotuK06mUuxjScXpcRfhabUEWJwfe3f4xe8t5hZ...（长加密串）
Data-Type: json
Content-Encoding: gzip

请求体：
{"operation":"12","parameters":"0DEB5DD8B63C0E496B73923BB32B0457...A39C"}

响应：
{"msg":"成功","code":0,"data":{"resData":"BE2B23C977C594BE74F35BF4165A5059"}}
```

**关键结构**：
- `operation`：操作码（本次抓到 `"12"`）
- `parameters`：**加密后的指令参数**（96 位十六进制，AES/ECC 密文，明文不可见）
- 响应 `resData` 也是加密的

### 1.2 密钥协商前置请求（文件 75 / 76）

在指令下发前 0.3 秒，App 调用了两个 SDK 初始化接口做密钥协商：

| 接口 | 返回 | 用途 |
|------|------|------|
| `dk1-api-pro.dfiov.com.cn/vs/sdk/v1/initializeSdk` | `vosPublicKey`（EC 公钥） | 车端/ vos 公钥（secp256r1） |
| `dk1-api-pro.dfiov.com.cn/hs/dksdk/v1/initializeSdk` | `cloudPublicKey`（EC 公钥） | 云端公钥（secp256r1） |

请求体：`{"thumbprint":"com.dfcyc.app.dffsapp"}`，header 带 `x-app-id: 022b476e0f4a3550`。

---

## 二、加密体系判断（这是能不能复刻的关键）

综合请求特征和 APK 逆向字符串，可以确认：

**远程控制走的是「道客 INGEEK / dk-car」车联网 SDK（版本 5.19.0-70956）的端到端加密通道。**

证据链：
- 域名 `idp-prd.dfiov.com.cn`、`dk1-api-pro.dfiov.com.cn`、`dh-api.dk-car.com`（响应里暴露的 hubEndpoint）
- header 前缀全是 `x-ingeek-*`
- APK 里存在完整 SDK 类族：`com.ingeek.dks.DKSCarKey`、`com.ingeek.ics.carkey.api.ICSKeyFactory`、`com.ingeek.idk.*`、`IngeekBleClient`、`IngeekBleRealCommand`
- `initializeSdk` 返回 EC 公钥 → 典型的 ECDH 密钥协商 + AES 对称加密

### 加密流程推测

```
1. initializeSdk 拿 vosPublicKey + cloudPublicKey（EC 公钥）
2. App 本地生成 EC 密钥对，ECDH 协商出共享密钥
3. 指令明文（operation + 参数）→ AES 加密 → parameters 密文
4. x-ingeek-signature = MD5(...)（含 appId/密钥）
5. x-ingeek-transfer = 另一层传输加密（RSA/ECC 公钥加密会话密钥）
```

### 复刻难度评估

| 环节 | 可否复刻 | 说明 |
|------|:---:|------|
| 网关地址、appId、header 结构 | ✅ 已拿到 | 本次抓包完整 |
| operation 操作码 | 🟡 部分 | 只抓到 `"12"` 一个，无法确认对应解锁还是关锁 |
| `parameters` 加密算法 | ❌ 难 | 在 INGEEK SDK native 层，需脱壳 + 逆向 ECDH/AES 实现 |
| `x-ingeek-signature` | ❌ 难 | 含密钥，1008 组合未命中，仅 1 样本 |
| `x-ingeek-transfer` | ❌ 难 | 非对称加密会话密钥，公钥加密无法逆向私钥 |

**结论**：这是一个**厂商级商用加密 SDK**，不是简单的 sign+MD5。完整复刻需要：
1. APK 脱壳，拿到 `com.ingeek.dks` / `com.ingeek.idk` 的 Java 实现
2. 或提取 native 库（`libingeek-*`）逆向 ECDH/AES 算法
3. 或从 SDK 厂商（道客）获取授权 SDK

---

## 三、为什么只抓到一条指令

你做了"解锁 + 关锁"两步，但只有一条 `operation=12` 请求。可能原因：

1. 第二步操作被 App 本地拦截（如车门状态未刷新、重复操作提示）
2. 第二次请求抓包工具漏抓（HTTP/2 + gzip 容易漏）
3. operation=12 是通用"车控"操作，参数里区分解锁/关锁（但参数已加密，看不到）

**建议**：再抓一次，两次操作之间等待 5 秒以上，确认每次点击都截图记录时间点，方便对齐抓包文件。

---

## 四、已确认的完整接口清单（本次）

| 序号 | 域名 | 接口 | 用途 |
|------|------|------|------|
| 60 | `idp-prd.dfiov.com.cn` | `/sdk/apis/v3/business/operation` | **★ 远程控制指令下发** |
| 75 | `dk1-api-pro.dfiov.com.cn` | `/vs/sdk/v1/initializeSdk` | 密钥协商（vosPublicKey） |
| 76 | `dk1-api-pro.dfiov.com.cn` | `/hs/dksdk/v1/initializeSdk` | 密钥协商（cloudPublicKey） |
| 51 | `fsapp.dfmc.com.cn` | `ly.mp.app.vehicle.control.fscarDetail` | 车辆详情 |
| 52 | `fsapp.dfmc.com.cn` | `ly.mp.app.vehicle.control.fscarCondition` | 车况查询 |
| 57/63 | `fsapp.dfmc.com.cn` | `ly.mp.app.user.pushDeviceId.bind` | 推送设备ID绑定 |
| 48/87 | `fsapp.dfmc.com.cn` | `ly.dfnv.app.advertisingScreen.homepageAdvertisementPopScreenV2` | 开屏广告 |
| 79 | `fsapp.dfmc.com.cn` | `ly.nv.app.msg.totalunreadsv2` | 未读消息数 |

另有 `api.map.baidu.com/sdkcs/verify`（百度定位 SDK 认证）、`dypnsapi.aliyuncs.com`（阿里号码认证）、`mpush-api.aliyun.com`（阿里推送）等第三方服务。

---

## 五、对工程的影响与建议

### 5.1 已落地到代码

`APIClient.swift` 已更新：远程控制入口改为 `idp-prd.dfiov.com.cn/sdk/apis/v3/business/operation`，并标注加密参数待补齐。

### 5.2 三条现实路径

| 路径 | 可行性 | 成本 |
|------|:---:|------|
| **A. 脱壳逆向 INGEEK SDK** | 中 | 需安卓真机 frida-dexdump + 数天逆向 ECDH/AES |
| **B. 申请官方 SDK 授权** | 低但最正规 | 联系道客/东风，拿 `com.ingeek.dks` SDK 授权 |
| **C. 保留 Mock + 蓝牙直控** | 高 | 云端加密绕不开，但蓝牙钥匙（BLE）可独立逆向，不走这套加密 |

**推荐 C 为主、A 为辅**：
- 云端远程控制因端到端加密，短期难以独立复刻，App 里保留"指令已下发"的 Mock 演示
- 蓝牙钥匙走的是 `com.ingeek.ics.carkey` BLE 协议（APPL 里 `libingeek-carkey.so`），可以通过 nRF Connect 抓 HCI 报文逆向，这条路不依赖云端加密
- 如果一定要云端控制，再投入脱壳逆向

---

## 六、关键标识汇总

```
appId          = 022b476e0f4a3550
thumbprint     = com.dfcyc.app.dffsapp
SDK version    = 5.19.0-70956
SDK vendor     = INGEEK / 道客 (dk-car.com)
VIN            = LGJE1EE0XKM766321
deviceId       = 7DE3E1419B88445FA8042305B3A57C94（本次抓包设备）
operation(抓到) = 12（解锁/关锁之一，未确认）
vosPublicKey   = MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEkM35XdG/V1H8OYIPoGYXXyVOLvlMrLltNMHm2xFJJvDDDqOaN6StXXxJUJWHz4iP27PRhqUbKEhwdrZ1qvnB8g==
cloudPublicKey = MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAE+Y23/V3zHqCRpE07QRJc2aHhlw7F2OJvMLGhik2w0S1BLTn5zmrPlB5TEfvqzZSYkJcqnZOyO+/HhwFH/ltbPw==
```

> ⚠️ 合规提醒：以上为分析你本人车辆的互操作用途，请勿外传密钥或用于非授权车辆。
