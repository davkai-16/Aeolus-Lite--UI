# iOS 端抓包数据分析报告（抓包数据4.zip）

> 分析时间：2026-12-04　数据来源：用户 iOS 端抓包（抓包时间 2026-12-02 07:28–07:29）
> App 版本：东风风神 4.8.1（iOS 27.0），逆向包名 `com.dfcyc.app.dffs`

---

## 一、结论先行（重要）

**这次抓包没有抓到"解锁/关锁"的实际控制指令下发请求。**

对 38 个请求逐一核对后，全部属于两类流量：

| 类别 | 数量 | 说明 |
|------|------|------|
| App 启动初始化（业务接口） | 7 | 版本检查 ×4、上传日志 ×2、车辆详情 ×1、车况查询 ×1 |
| 第三方 SDK 埋点/监控 | 31 | 友盟、阿里、腾讯云 Bugly、DataDog、火山引擎、观测云、哐叮日志 |

抓包时刻（07:28:21–07:29:19）用户并没有点击解锁/关锁按钮，因此没有产生远程控制请求。日志里出现的 `identifier = lock` 是 **iOS Siri 快捷指令（CarControl Widget）的静态配置项**，不是网络下发指令。

**但这份抓包仍然有价值**——它首次确认了 **iOS 端的真实网关和完整签名 header 结构**，这是之前 APK 逆向没能确定的。

---

## 二、重大发现：iOS 端接口体系与 Android 完全不同

这推翻了之前仅凭 APK 逆向得出的假设：

| 项目 | Android（APK 逆向推测） | **iOS（本次抓包实测确认）** |
|------|------------------------|---------------------------|
| 网关域名 | `dfpvappgw-pro.dfiov.com.cn` | **`fsapp.dfmc.com.cn`** |
| 接口形式 | RESTful 路径 `/gateway/micro/app/api/xxx` | **单一网关 `/gw/api` + body/header 里的 `api` 字段** |
| api 命名 | `login/fs/mobileLogin` | **`ly.mp.app.xxx`**（联友 szlanyou 体系） |
| 签名头 | 推测 AES/HMAC | **实测 MD5 体系 + 完整 header（见下）** |

> 结论：iOS 和 Android 走的是两套不同的网关和路由。做 iOS 版应以后者为准。

---

## 三、实测确认的完整请求格式

以 `fsapp.dfmc.com.cn/gw/api` 为统一入口，POST + JSON。

### 3.1 请求头（真实抓包，完整）

```
POST https://fsapp.dfmc.com.cn/gw/api HTTP/1.1
Host: fsapp.dfmc.com.cn
Content-Type: application/json
apptype: oneapp
clientId: app
appcode: app
appSkin: app
appversion: 4.8.1
apiversion: 1
appsystem: ios
apitype: 1
brand: 1
option: 2
lang: cn
uuid: e55b259dff0ff908980cf53687fff222
uid: 6179304
api: ly.mp.app.vehicle.control.fscarDetail     ← 接口名（关键）
sign: 8efaba253612d410876365df8aa4baff        ← 32位 MD5 签名
noncestr: F028B95319A14C57BA7329E0207DCFC3    ← 随机串（实测为固定设备ID）
timestamp: 1796196500877                       ← 毫秒时间戳
User-Agent: taroDemo/4.8.1 (iPhone; iOS 27.0; Scale/3.00)
```

### 3.2 请求体（真实抓包）

```json
{"appSkin":"app","vin":"LGJE1EE0XKM766321","deviceType":"1",
 "api":"ly.mp.app.vehicle.control.fscarDetail","projectType":"sapp",
 "appCode":"app","appversion":"4.8.1"}
```

`api` 字段在 header 和 body 中**同时出现**。

### 3.3 已确认的业务接口

| api 名 | 用途 | 响应示例 |
|--------|------|----------|
| `ly.mp.app.version.check` | 版本检查 | `{"graytabs":"0,1,2,3","msg":"成功","result":"1"}` |
| `ly.mp.app.version.uploadLog` | 上传日志（multipart） | — |
| `ly.mp.app.vehicle.control.fscarDetail` | 车辆详情 | `{"rows":{"vin":...,"iccid":...,"projectId":"dfx37","styleId":...}}` |
| `ly.mp.app.vehicle.control.fscarCondition` | 车况查询 | `{"msg":"未查询到有效合同信息"}` |

---

## 四、签名算法分析（部分攻克）

### 已确认

1. 签名是 **32 位十六进制 MD5**（header `sign` 字段）
2. 逆向字符串中发现签名相关类：`Lcom/szlanyou/discover/common/uploadfile/MD5Util;`、`Lcom/dftc/sound_clone/utils/SignatureUtilsNew$md5$1;`
3. `appKey = fs_ios`（body 中明文出现）
4. **sign 与 timestamp 强相关**：3 个 `version.check` 请求的 body、nonce 完全相同，仅 timestamp 不同，sign 各不相同

### 未攻克

用 3 个样本交叉验证了 **1008 种** MD5 拼接组合（body 原串/排序串/JSON、密钥在首尾各位置、候选密钥 20+ 个），**无一匹配**。说明签名不是简单 `MD5(参数+密钥)`，而是有自定义逻辑（可能多次哈希、密钥派生、或参数参与方式特殊）。

**要拿到精确算法，仍需 APK 脱壳后反编译 `SignatureUtilsNew.md5` / `MD5Util` 的具体实现。**

---

## 五、日志包里的额外收获（调试日志 zip 内明文）

`2_fsapp` / `4_fsapp` 是上传的调试日志（1.8MB），虽然 zip 二进制被抓包工具改写无法直接解压，但日志正文以明文嵌在文件中，.extract 到大量有价值信息：

- **登录 token 结构**：`dfTokenInfo` / `tokenInfo`，JWT（HS512），含 `aid/uid/lid/did/lty/jti/rti/exp`
- **车辆列表字段**：`vin`、`seriesName`（东风风神奕炫）、`styleName`（国Ⅵ 230T自动炫酷版）、`licence`（贵GTR198）、`projectId`（dfx37）、`bluetoothProvider`（0）、`enrollStatus`
- **车辆权限列表**（Flutter SDK 返回）：`bluetoothKey:true`、`remote:true`、`searchCar:true`、`diagnosis:true`、`otaManager:false` 等 —— 确认你的车支持蓝牙钥匙和远程控制
- **控制项列表**：蓝牙钥匙、远程控制、智能手表、行驶轨迹、驾驶习惯、安全码设置、车辆授权、一键寻车、车辆诊断等
- **iOS 蓝牙钥匙 SDK**：`libingeek-carkey` / `com.ingeek.ics.carkey.api.ICSKeyFactory`（与 APK 逆向一致）

---

## 六、下一步：如何抓到真正的解锁/关锁指令

这次没抓到的原因很可能是：抓包时没有实际点击控制按钮，或指令走的是**蓝牙通道**（本地 BLE，不产生 HTTP 流量）。

建议重新抓包时：

1. **确认走云端通道**：在车机/App 里确保手机有网络、车辆离线时才走云端；如果蓝牙已连接，指令会走 BLE（抓 HTTP 抓不到）
2. **Charles 过滤域名**：只保留 `fsapp.dfmc.com.cn`，避免埋点噪音
3. **点击前清空列表**，然后点击"解锁"，立刻观察新增请求
4. **找 `api` 字段**：真正指令的 api 名预计是 `ly.mp.app.vehicle.control.*` 下的某个值（如 `fscarControl`、`remoteCommand` 等）
5. 同时抓"解锁"和"关锁"两次，对比 body 差异 → 即可得到指令码字段

抓到后把新的 `request_response.txt` 发我，我即可把 `sendCommand` 的真实接口补进工程。
