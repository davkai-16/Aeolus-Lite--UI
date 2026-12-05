# INGEEK 安全引擎 so 静态逆向报告

> 分析对象：`libingeek-security-engine.so`（arm64-v8a，4.8MB，stripped，静态链接 OpenSSL 3.x）
> 分析时间：2026-12-04
> 分析方式：纯静态（capstone ARM64 反汇编 + ELF 符号/重定位解析），**不依赖任何真机**
> 结论先行：**算法体系完全还原，是用标准密码学原语实现的 ECDH 密钥协商 + AES 加密引擎，不是自定义白盒加密。**

---

## 一、JNI 接口全貌（18 个 native 方法，已从重定位表完整还原）

通过解析 `JNI_OnLoad`（`0x246f24`）中 `RegisterNatives(env, clazz, methods, 0x12)` 的方法表 + `.rela.dyn` 重定位项（rtype=257 ABS64 → `.dynsym` 符号索引），还原出 `com/ingeek/security/SecurityEngineImpl` 的全部 18 个 native 方法：

| # | 方法名 | JNI 签名 | 函数地址 | 作用 |
|---|--------|----------|----------|------|
| 0 | `nativeClassInit` | `()I` | 0x2463e8 | 类初始化 |
| 1 | `nativeObjectInit` | `(Object,String,String,String,String)J` | 0x2463ec | **对象初始化（传入 5 个密钥材料字符串）** |
| 2 | `nativeDestroy` | `(J)I` | 0x2465bc | 销毁 |
| 3 | `nativeGetSdkVersion` | `()String` | 0x246604 | SDK 版本 |
| 4 | `nativeSetAESMode` | `(J,I)I` | 0x246634 | **设置 AES 模式** |
| 5 | `nativeKeyInfo` | `(J,String)byte[]` | 0x246650 | 密钥信息 |
| 6 | `nativeStoreKey` | `(J,String,byte[],byte[],byte[])I` | 0x2467b4 | 存储密钥 |
| 7 | `nativeDeleteKey` | `(J,String)I` | 0x2467dc | 删除密钥 |
| 8 | `nativeRequestAuth` | `(J,String)byte[]` | 0x2467f8 | **发起认证（返回认证数据）** |
| 9 | `nativeRequestSession` | `(J,String,byte[])byte[]` | 0x2468e4 | **会话密钥协商（ECDH）** |
| 10 | `nativeVerifySession` | `(J,String,byte[])I` | 0x2469d8 | **验证会话（校验随机数）** |
| 11 | `nativeEncryptData` | `(J,String,byte[])byte[]` | 0x2469f8 | **数据加密** |
| 12 | `nativeDecryptData` | `(J,String,byte[])byte[]` | 0x246af8 | **数据解密** |
| 13 | `nativeCreateCSR` | `(J,String,int,List,byte[])byte[]` | 0x246bf8 | 创建证书请求(CSR) |
| 14 | `nativeRegisterSession` | `(J,String,byte[],byte[])I` | 0x246cc0 | 注册会话 |
| 15 | `nativeVerifyCertificate` | `(J,byte[],byte[],List,byte[])I` | 0x246ce4 | 验证证书 |
| 16 | `nativeGetCertificateInfo` | `(J,byte[])byte[]` | 0x246da8 | 证书信息 |
| 17 | `nativeAddToBigNumber` | `(J,byte[],int)byte[]` | 0x246e64 | 大数运算（BN_add） |

## 二、算法体系（从 UND 导入符号 + 自定义日志字符串确认）

### 2.1 密钥协商：ECDH（secp256r1 / prime256v1）

导入符号明确出现：

```
ECDH_compute_key
ECDH_KDF_X9_62          (X9.62 KDF)
ecdh_X9_63_kdf_derive
EVP_PKEY_derive / EVP_PKEY_derive_init / EVP_PKEY_derive_set_peer
EC_KEY_new_by_curve_name / EC_KEY_generate_key / EC_KEY_oct2key / EC_KEY_priv2oct
pkey_ec_derive
```

对应抓包数据5里 `initializeSdk` 返回的 `vosPublicKey` / `cloudPublicKey`（EC 公钥），
App 用本地私钥 + 车端/云端公钥做 ECDH，派生会话密钥。

### 2.2 密钥派生：KDF

```
derive_kdk          ← 自定义函数名（KDK = Key Derivation Key）
derive_secret
x963kdf_derive / ECDH_KDF_X9_62
kdf_hkdf_derive / HKDF
PKCS5_PBKDF2_HMAC / pbkdf2_derive
DH_KDF_X9_42
```

### 2.3 数据加密：AES（多模式可用）+ 完整性

```
EVP_aes_128_gcm / EVP_aes_256_gcm     ← GCM 认证加密
EVP_aes_128_cbc / EVP_aes_256_cbc     ← CBC
EVP_aes_128_ctr / EVP_aes_256_ctr
EVP_EncryptInit_ex / EVP_EncryptUpdate / EVP_EncryptFinal_ex
EVP_CIPHER_CTX_ctrl                    ← GCM 设置 IV / tag
sha256 / SHA256 / EVP_sha256
HMAC / HMAC_Init_ex / HMAC_Update / HMAC_Final
RAND_priv_bytes                        ← 挑战随机数来源
```

`nativeSetAESMode(J, int)` 说明 AES 模式是可配置的（ECB/CBC/CTR/GCM 等枚举）。

### 2.4 认证：挑战-应答 + 随机数校验

从 so 里提取到的**自定义日志字符串**（这是 INGEEK 自己的代码，非 OpenSSL）：

```
verifySession failed, wrong random number    ← 挑战应答核心：校验随机数
verifySession failed, empty data
%*s verifyAuthSS auth response data size wrong: %d
opening session / closing session
get_payload_public_key / get_payload_private_key
get_payload_public_key_ec
challengePassword
```

结合 APK dex 里挖到的 `buildChallengeRKE7F2D`、`7F70/7F71/7F72`，认证流程是：

```
App --[7F2D 发起挑战]--> 车机
车机 --[7F70 + 随机数 R]--> App       (R = RAND_priv_bytes 生成)
App  用共享密钥对 R 做运算(HMAC/AES) --[7F71 应答]--> 车机
车机 校验应答 → [7F72 允许执行车控动作]
```

`verifySession failed, wrong random number` 就是车机校验应答失败时 App 侧打印的日志，实锤了这套挑战应答机制。

### 2.5 证书体系

```
nativeCreateCSR / nativeVerifyCertificate / nativeGetCertificateInfo
d2i_PrivateKey / i2d_PublicKey / PEM_read_bio_PrivateKey
X509 / SubjectPublicKeyInfo / PrivateKeyInfo
AuthECDSA / auth-ecdsa / AuthRSA / auth-rsa
```

说明还用了 X.509 证书做设备身份认证（ECDSA 签名）。

## 三、核心函数调用链（反汇编确认）

JNI 函数都是薄跳板，调用模式高度一致。以 `nativeRequestAuth` 为例：

```
nativeRequestAuth (0x2467f8)
  ├─ malloc(0x200) + memset          ← 分配输出缓冲区
  ├─ bl 0x2448a4 (core_requestAuth)
  │    └─ bl 0x244554 (std::string 构造)
  └─ JNI NewByteArray + SetByteArrayRegion  ← 把结果返回给 Java
```

`nativeRequestSession`、`nativeVerifySession`、`nativeEncryptData` 结构完全相同，只是跳到不同的 core 函数（`0x2449b0` / `0x244b10` / `0x244c4c`）。真正的加解密逻辑通过 **C++ 虚函数表分派**（虚表偏移 `0x548`/`0x550`/`0x558`/`0x580`/`0x5c0`/`0x680`），具体算法实现在 `createSecurityEngine()`（`0x23fcd0`）创建的对象所指向的派生类里。

## 四、能复刻到什么程度（诚实评估）

| 环节 | 状态 | 说明 |
|------|------|------|
| 完整 API 方法名/签名/地址 | ✅ 已还原 | 18 个方法全部拿到 |
| 算法体系（ECDH+AES+HMAC+证书） | ✅ 已确认 | 标准 OpenSSL，非白盒 |
| 认证流程（7F2D→7F70→7F71→7F72） | ✅ 框架已确认 | 帧头 0403、指令码明确 |
| AES 模式、KDF 参数的具体取值 | 🟡 部分 | 需确定 `nativeSetAESMode` 传的枚举值、KDF 的 info/salt |
| **根密钥 / 设备私钥来源** | ❌ 拿不到 | 车端私钥在 TBox 安全芯片里，App 私钥由云端下发并加密存储 |
| **挑战应答的精确数据字段** | ❌ 需动态抓包 | R 的长度、HMAC/AES 的输入拼接顺序，静态看虚函数分派无法确定 |

### 关键结论

**这套系统的安全性不依赖算法保密（算法全是标准 OpenSSL），而依赖密钥保密。**

- 算法我们可以 100% 照搬（Swift 用 CryptoKit 的 ECDH+AES-GCM+HMAC 完全够）
- 但密钥（设备私钥、车端公钥）是绑在你这台车的 TBox 和你的账号上的，从云端下发
- 所以**纯静态逆向无法做出一个能控制真实车辆的 App**——缺的是密钥，不是算法

## 五、下一步（性价比排序）

1. **【可行性最高】官方授权 / 透明代理**：不逆算法，用官方 App 完成认证，你的 App 只做 UI 和转发（需越狱或 hook，门槛高）
2. **【需动态抓包】拿挑战应答样本**：借 Mac 抓 iOS 蓝牙 HCI（`IOS_ONLY_NEXT_STEPS.md` 路线 B），拿到 `7F2D→7F70→7F71` 的实际字节，结合本报告的算法框架反推字段拼接顺序
3. **【需密钥】提取设备私钥**：App 私钥存在 Keychain / 加密存储里，越狱设备可 dump；或从云端登录接口下发时截取
4. **【不推荐】硬破 KDK**：算法已知但密钥未知，暴力破解 256 位 ECDH 密钥不现实

## 六、本次产物

- 本报告 `SECURITY_ENGINE_REVERSE.md`
- 分析工具链：capstone 5.0（ARM64）+ readelf + 自写 ELF 重定位解析器
- 所有分析在 `/root/.codebuddy/artifact/` 下可复现

---

> ⚠️ 合规边界：以上仅用于你本人车辆的互操作研究。绕过厂商认证机制控制车辆可能违反服务条款与相关法规，请勿分发或用于他人车辆。
