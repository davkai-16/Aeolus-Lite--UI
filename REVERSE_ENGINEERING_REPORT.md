# 东风风神官方 App 逆向分析报告

> 目标：为「风神智控 Lite」复刻云端接口 + 蓝牙钥匙能力
> 样本：东风风神 Android 版 v4.8.2（包名 `com.dfcyc.app.dffs`，MD5 `24D14B434E374573787053C5453B795A`，344MB）
> 来源：腾讯应用宝官方 CDN（本次未使用用户上传，直接下载）
> 分析日期：2026-12-04

---

## 一、加固情况与脱壳结论

| 项目 | 结果 |
|------|------|
| 加固方案 | **梆梆加固（Secneo / Sophix）**，`com.secneo.apkwrapper` 壳 + `libDexHelper.so` |
| 壳 dex | 仅 5 个方法，真实 dex 隐藏在 classes.dex 尾部 `dexdata00` 段 |
| 静态 dex 提取 | ❌ 失败：`dexdata00` 段为加密数据，非 zlib/gzip 直接解压 |
| 字符串可得性 | ✅ **意外收获**：90 万行明文字符串可读（接口、类名、常量全在） |
| 真机脱壳 | 需安卓真机 + frida-dexdump（普通安卓手机开 USB 调试即可，无需越狱） |

**结论**：静态分析拿到了接口清单、类名体系、网关域名、BLE UUID；但**方法内部的加签算法和指令码表仍需脱壳或动态抓包**。

---

## 二、已提取的云端接口（可直接用）

### 网关域名（按优先级）

| 环境 | 地址 | 说明 |
|------|------|------|
| **生产** | `https://dfpvappgw-pro.dfiov.com.cn/` | ⭐ 正式环境 App 网关 |
| 生产备用 | `https://app-m.dfpv.com.cn/gateway/micro/app/api/` | 主站网关路径形式 |
| 性能/灰度 | `https://dfpvappgw-perf.dfiov.com.cn/` | 灰度环境 |
| 测试 | `https://m-dfpv-app-test.dfmc.com.cn/gateway/micro/app/api/` | 测试环境 |
| IVI 网关 | `http://dfpvivigw-pros.dfiov.com.cn/` | 车机侧网关 |
| 数字钥匙 | `https://dk1-api-pro.dfiov.com.cn` / `https://idp-prd.dfiov.com.cn` | 数字钥匙服务 |

### 登录与车辆

| 接口 | 用途 |
|------|------|
| `POST /gateway/micro/app/api/login/fs/snedMoblieLoginSms` | 获取短信验证码（注意官方拼写 snedMoblie） |
| `POST /gateway/micro/app/api/login/fs/mobileLogin` | 手机号 + 验证码/密码登录 |
| `POST /gateway/micro/app/api/windlink/mycar/loginBoTai` | 车控（博泰）服务登录，换取 WindLink Token |
| `POST /gateway/micro/app/api/windlink/mycar/activateCar` | 激活车辆车控服务 |
| `GET /gateway/micro/app/api/newcar/index/queryNewCarIndex` | 查询车辆首页信息（车况） |
| `GET /gateway/micro/app/api/newcar/TspVehicleRemoteConfig` | TSP 远程控制配置 |
| `GET /gateway/micro/app/api/customer/config` | 客户端配置 |

### 远程控制（核心）

| 接口 | 用途 |
|------|------|
| **`POST /api/remote-control/a/v1/sendVehicleCommand`** | ⭐ 下发远程控制指令 |
| `GET /api/vehicle/a/v1/getVehicleConfig` | 获取车辆配置/能力集 |
| `GET /device/vehicle/dfpv/getvehicledetail` | 获取车辆详情 |
| `GET /api/bluetooth/key/validDay` | 蓝牙钥匙有效天数 |
| `POST /api/vehicle/a/v1/keyFobOrNFC/keyId/freezeThawDel` | 钥匙冻结/解冻/删除 |

---

## 三、蓝牙钥匙体系（已识别的架构）

### 关键库与类名

| 类别 | 名称 |
|------|------|
| Native 库 | `libingeek-carkey.so`、`libingeek-security-engine.so`、`libdfrd-ble.so` |
| BLE 客户端 | `com.dfrd.ble_ingeek.IngeekBleClient`（华为/亿咖通方案）、`com.dfrd.ble.ird.IrdBleClientV1/V2` |
| 指令枚举 | `com.dftc.base_ble.constant.IngeekBleRealCommand`、`com.dfrd.ble_ingeek.bean.IngeekBleConstants$Command` |
| 指令转换 | `com.dfrd.ble_ingeek.utils.IngeekCommandConverter`、`assembleCommand()` |
| 数字钥匙 SDK | `com.ingeek.ics.carkey.api.impl.ICSICCECarKeyImpl`、`ICSCOT3CarKeyImpl`、`ICSKeyFactory` |
|  Flutter 插件 | `plugins.pauldemarco.com/flutter_blue`（部分蓝牙逻辑在 Flutter 层） |

### 提取到的 BLE UUID

```
0000FF00 / 0000FF01 / 0000FF02   ← Nordic UART 风格（疑似数据通道）
0000FFE0 / 0000FFE1              ← 常见 BLE 串口服务
0000FFF0 / 0000FFF1 / 0000FFF2   ← 私有服务
6e400001 / 6e400002 / 6e400003   ← Nordic UART Service（RX/TX）
0000FC47                         ← 疑似车控服务
63612D65-7663-702D-3030-310110010000 等 ← 亿咖通私有 UUID
```
> ⚠️ 具体哪个 UUID 对应奕炫 2020 款的钥匙通道，需用 nRF Connect 实车确认。

---

## 四、加签 / 加密线索

- 字符串里有 `amdc sign is null or appkey is empty`、`invalid appKey or appSecret. appKey:` → 存在 appKey/appSecret 体系
- 加密算法痕迹：`AESCCMMAC`、`AESCMAC`、`AESGMAC`、`HashMac*` 等大量 JCE 算法名
- 数字钥匙侧用 `com.ingeek.ics.security.Constants` + `DiTingSignatureProjectType`（叮叮签名项目类型）
- 具体签名算法实现在加密 dex 内，**静态拿不到**

---

## 五、可行性结论与下一步

| 目标 | 可行性 | 说明 |
|------|:---:|------|
| 云端接口地址 + 参数名 | ✅ 已拿到大半 | 上面表格可直接用 |
| 登录获取 token | 🟡 需抓包补参数 | 接口已知，字段需抓包确认 |
| 远程控制下发 | 🟡 需抓包 + 脱壳 | `sendVehicleCommand` 已知，body 结构与签名需补 |
| 蓝牙钥匙协议 | 🟡 需脱壳 + 实车 | 类名/UUID 已知，指令码与认证需从 dex 或实车抓包获取 |

### 推荐下一步（按投入从低到高）

1. **Charles 抓包**（不需要脱壳）：用一台安卓手机抓官方 App 登录 + 解锁/空调操作，一次拿到完整请求头签名、body 字段、token 流程。**这是性价比最高的一步。**
2. **frida-dexdump 脱壳**（需要安卓真机）：普通安卓手机开 USB 调试，跑 frida-dexdump 一条命令 dump 出真实 dex，我再反编译出完整的加签算法和 BLE 指令码。
3. **nRF Connect 实车**：扫描车辆 BLE，确认哪个服务 UUID 是钥匙通道，抓读写报文。

> ⚠️ 仅限本人车辆的互操作研究，请勿分发签名算法或用于其他用途。
