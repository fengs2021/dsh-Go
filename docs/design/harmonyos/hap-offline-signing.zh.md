# 离线 HAP 签名：不需要华为云登录

日期：2026-12-14。适用于 `port71` 的鸿蒙 HAP 出包。

## 1. 结论先说

签名**不需要登录华为云**。用 HoKit 1.8.10 留下的三份本地材料就能签：

```bash
bash scripts/sign-offline.sh hap-build/dsh-ohos-vNN-unsigned.hap
```

## 2. 从 HoKit 里剥出了什么

HoKit 的 GitHub 仓库（`yabi-zzh/HoKit`）只公开了 README，源码没放出。
但 1.8.10 的 `resources/app.asar` 可以解开（本机已有解包目录
`build/hokit/hokit-1.8.10/`），签名实现全在里面：

| 位置 | 内容 |
| --- | --- |
| `dist-electron/main/app.js` 的 `buildSignArgs` | 真正调签名器的参数 |
| 同文件 `runSignProcess` | 拉起 java 子进程、按包大小自适应超时 |
| 同文件 `ResignResourceManager` | `.cer` / `.p7b` 的缓存路径规则 |
| `resources/assets/tools/sign/libs/hap-sign-tool.jar` | 华为官方签名器 |
| `resources/assets/tools/sign/store/ho-kit.p12` | HoKit 自带密钥 |

核心就一行——调 `hap-sign-tool.jar sign-app`：

```
-jar hap-sign-tool.jar sign-app \
  -keyAlias hokit -keyPwd hokit9527 -keystorePwd hokit9527 \
  -signCode 1 -signAlg SHA256withECDSA -mode localSign \
  -appCertFile <证书链.cer> -profileFile <profile.p7b> \
  -keystoreFile ho-kit.p12 -inFile <in.hap> -outFile <out.hap>
```

HoKit 做的「重签」本质是：向华为云取 `.cer`（开发证书链）和 `.p7b`（profile），
然后调 jar 签名。**取材料那步需要登录，签名那步完全本地。**
而我们需要的材料它早就缓存在本机了。

## 3. 三份材料

| 材料 | 位置 | 说明 |
| --- | --- | --- |
| keystore | `C:\Users\liqih\AppData\Local\ho-kit-110\resources\assets\tools\sign\store\ho-kit.p12` | 别名 `hokit`，密码 `hokit9527` |
| 证书链 | `C:\Users\liqih\AppData\Local\ho-kit\sign\certs\hokit_debug_*.cer` | 3 段 PEM：Root CA → Developer Relations CA → 叶证书 |
| profile | `C:\Users\liqih\AppData\Local\ho-kit\sign\provisions\ccchimneyyy.dsh.go_*.p7b` | 华为云签发，绑定 bundle + udid + ACL |

### 3.1 三者必须配对

`sign-offline.sh` 会校验公钥一致：

- keystore 的公钥 = 证书链里**叶证书**的公钥；
- 叶证书 = profile 里 `bundle-info.development-certificate` 那张；

任何一环不匹配，`hap-sign-tool` 会报 `Profile cert must a cert chain`（只给叶证书时）
或签名失败。

本机实测：keystore 公钥 `2ecb7bb1…` = 叶证书公钥 = profile 内嵌证书公钥；
叶证书指纹 `67:A3:2D:40…`（subject `李奇华(2056100735602449281)\\,Development`）。

### 3.2 profile 的选法

文件名 `<bundle>_<deviceId>_<aclHash>.p7b` 里的 `deviceId` 是 **HoKit 自己的设备号**，
不是 hdc 的 udid。所以脚本按 bundle 前缀取候选，再读 profile 内部 `debug-info.device-ids`
过滤出绑定当前设备的那份；同一设备有多份时优先带 `SYSTEM_FLOAT_WINDOW` 的
（没有它「软件外悬浮窗」在正式包里没权限）。

### 3.3 有效期

当前用的 `ccchimneyyy.dsh.go_2056100736533584768_3f8daddd.p7b`：
type=debug，ACL 含 `SYSTEM_FLOAT_WINDOW` / `KEEP_BACKGROUND_RUNNING_SYSTEM` / `FILE_ACCESS_PERSIST`，
`not-after` = 1822913707（2027-12-07）。

## 4. 为什么不用 HapSigner

`tools/HapSigner-bin`（guantw/HapSign）也能签，但它每次都要访问华为云：
取证书链、取 profile 都得带 token，而**登录只下发了 access_token、没下发 refresh_token**
（`refresh_token` 长度为 0），过期后只能重新走网页授权。

离线方案不碰华为云，因此没有这个问题。

## 5. 什么时候仍需登录

只在下列情况需要重新从华为云签发 profile：

- 换 bundle（包名变了 = 另一个 App）；
- 换设备（profile 绑定 udid）；
- 要加新的 ACL；
- profile 过期（当前这份到 2027-12-07）。

届时用 `tools/HapSigner-bin/HapSigner.exe --profile --bundle-name <name> --out <x.p7b> --udid <udid> --acl <perm>`
生成后放进 `sign/provisions/` 即可（名字里的 aclHash 段不影响 hap-sign-tool）。

## 6. 已知坑

1. **2.0.x 的 asar 有调试端口 guard**：带 `--remote-debugging-port` 启动会 `process.exit(1)`，
   且 asar 有完整性校验，改字节整程序起不来。详见 `docs/design/hokit-cdp-1.8.10.zh.md`。
   本方案只用 1.8.10 目录里的**文件**，不需要启动 HoKit，所以不受影响。
2. **`.cer` 必须是完整链**：只放叶证书会报 `Profile cert must a cert chain`。
   HoKit 下发的 `.cer` 本来就是 3 段链，别自己拆。
3. **keystore 与证书链要同源**：HoKit 每次签名会从云端重新下发与该 keystore 配套的 `.cer`。
   本地这份 `hokit_debug_*.cer` 与 `ho-kit.p12` 是配套的（公钥已核对）。
4. **HoKit 1.8.10 必须放在 C 盘**：同一份目录放在 D 盘（工作区）时启动即退；
   放 `C:\Users\liqih\AppData\Local\ho-kit-110` 正常。
