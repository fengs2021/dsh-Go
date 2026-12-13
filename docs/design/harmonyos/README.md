# 鸿蒙本机运行时总览

HarmonyOS 版与 Android 版共享同一套 Flutter/Dart 界面与协议；宿主为 ArkTS（`app/ohos/`），本机引擎以同进程 Node 24.22.1（`--jitless`）运行（`runtime/ohos/`），手机操控替换为系统操作（`app/ohos/entry/src/main/ets/phone/`），并支持可选 Linux 环境（TinyEMU 客体，`runtime/ohos/linux/`）。用户侧差异见 `docs/guide/harmony/`。

## 架构全景

```mermaid
flowchart TD
  Flutter["Flutter 协议与共享界面"] --> Ark["ArkTS 宿主与 MethodChannel"]
  Flutter --> Remote["远程主机（SSH / Relay / WebRTC）"]
  Ark --> Installer["单归档 runtime.zip 逐文件核验安装"]
  Installer --> Tree["应用私有运行时树"]
  Ark --> Lazy["NativeHost 首次按需动态加载"]
  Lazy --> Host["libdsh_host.so（Ark N-API）"]
  Host -->|"C ABI dsh_node_start / stop"| Node["libnode.so（独立引擎线程）"]
  Tree --> Node
  Node --> Services["DSH / 虚拟进程 / Publication / Lifecycle / Capabilities"]
  Services -->|"loopback 鉴权 HTTP / WS"| Flutter
```

- **构建与门禁**：构建安装步骤见 [`app/ohos/README.md`](../../../app/ohos/README.md)；严格 ArkTS 编译用 `tooling/ohos/check-arkts.sh`；全量门禁用 `tooling/ohos/run-gates.sh`（[`GATES.zh.md`](../../../tooling/ohos/GATES.zh.md)）。
- **引擎补丁原则**：`runtime/patches/series` 为唯一顺序，`pins.json` 的 `targetSets.ohos` 在 Android 公共链后叠加 `ohos-*` 覆盖片；不得改变 Android 的运行时字节与行为。
- **能力边界**：鸿蒙版不提供无障碍手机操控、App 外悬浮桌宠/悬浮条、通知栏直接审批、App 内自更新与本机 pnpm 插件安装（可启停随包插件，或连接电脑管理）。

## 文档导航（本目录全量索引）

| 文档 | 内容 |
|---|---|
| [runtime-architecture.md](runtime-architecture.md) | 进程内 Node 宿主契约、N-API 符号隔离、HAP 原生库与单归档 `runtime.zip`、固定目录布局、托管技能安装、能力清单（`/dsh-go/v1/runtime-capabilities`）、前后台生命周期恢复与插件安装拒绝 |
| [platform-channels.md](platform-channels.md) | 全部 ArkTS MethodChannel / EventChannel 契约：网络、应用与深链、文件/相册/PDF/附件/WebView 文件选择、原生插件文件与媒体、通知、HMS 分享、性能与诊断、键盘几何、视频播放、图片快捷方式与伙伴桌面卡片 |
| [voice-and-speech.md](voice-and-speech.md) | 语音听写与录音（`dsh/voice`）、朗读与通话 PCM 播放（`dsh/speech`）、通话采集与能量判停、系统离线实时字幕（`dsh/streaming_asr`） |
| [speech-pcm.md](speech-pcm.md) | 朗读原生 PCM 后端底层契约（`runtime/tests/ohos/pcm-stream-native.py` 校验输入，保持原样） |
| [first-device.md](first-device.md) | 从 Linux 签名、旁加载 HAP 到鸿蒙设备与动效/日志采集实操指南 |
| [distribution-builds.md](distribution-builds.md) | 调试、指定设备发布（`device`）与上架构建（`store`）的签名材料与受限权限裁剪 |
| [device-validation.md](device-validation.md) | 真机验证清单、构建门与放行记录格式 |
| [background-continuous-task.zh.md](background-continuous-task.zh.md) | 后台长任务被冻结的真机现象与长时任务（continuous task）恢复路径 |
| [background-scheduling.zh.md](background-scheduling.zh.md) | 鸿蒙后台定时：WorkScheduler 能否解决「锁屏后不跑」（实验记录，未定论） |
| [baseline-merge-1.3.0.zh.md](baseline-merge-1.3.0.zh.md) | 跟随上游基线到 1.3.0 的合并与验证记录 |
| [container-apps-skill.zh.md](container-apps-skill.zh.md) | 内置 `zhuoyitong` 技能：在卓易通等安卓兼容容器里打开并操作安卓 App |
| [linux-retained-resume.zh.md](linux-retained-resume.zh.md) | Linux 环境 App 更新后不必重装：保留实例按崩溃恢复继续用 |
| [phone-native-control.zh.md](phone-native-control.zh.md) | 原生操作鸿蒙：读屏、点按、滑动、打字、截图、启停应用的能力现状 |
| [pip-float-window.zh.md](pip-float-window.zh.md) | 画中画悬浮小窗：应用内浮层 + `TYPE_FLOAT` 系统悬浮窗两套机制 |
| [plugin-archive-wasm.zh.md](plugin-archive-wasm.zh.md) | 插件归档策略：放行 WebAssembly，只拒原生 addon |
| [plugin-peer-graph.zh.md](plugin-peer-graph.zh.md) | 插件图的 peer 依赖按 npm 语义解析 |
| [reasoning-auto-translation.zh.md](reasoning-auto-translation.zh.md) | 思维链默认翻译：App 侧自动翻译与本地兜底通道 |
| [hap-offline-signing.zh.md](hap-offline-signing.zh.md) | 离线 HAP 签名：本地 keystore + 证书链 + profile 三件材料，不登录华为云 |
