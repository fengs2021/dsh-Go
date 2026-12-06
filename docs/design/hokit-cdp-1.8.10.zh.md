# HoKit 与 CDP：为什么签名要固定 1.8.10

日期：2026-12-07。适用：`scripts/signNN.sh` 系列（经 CDP 9222 驱动 HoKit 重签 HAP）。

## 1. 结论先说

签名用的 HoKit **必须是 1.8.10**，且从工作区的解包目录启动：

```bash
bash scripts/ensure-hokit.sh              # 自动处理，一般不用手敲
```

它会在 `build/hokit/hokit-1.8.10/` 里带 `--remote-debugging-port=9222` 拉起一份 HoKit，
与系统里安装的版本互不干扰（读同一份用户数据，登录态沿用）。

## 2. 为什么不升 2.0.x

2.0.3 的 `resources/app.asar` 里有这段：

```js
if (we.isPackaged) {
  const e = ["remote-debugging-port", "remote-debugging-pipe", "inspect", "inspect-brk", "inspect-port"];
  (process.argv.some(t => e.some(n => t === `--${n}` || t.startsWith(`--${n}=`)))
   || e.some(t => we.commandLine.hasSwitch(t))) && process.exit(1);
}
```

只要命令行出现这些参数就 `process.exit(1)`。表现是：进程秒退、退出码 1、stderr 只有 VERBOSE 噪音、
CDP 端口永不监听——很容易被误判成「HoKit 坏了 / 没登录 / 桌面锁屏」。

1.8.10 的 asar 里搜不到 `remote-debugging-port`（0 次命中），也没有 `we.isPackaged`，所以能正常带端口启动。

## 3. 为什么不给 asar 打补丁

试过等长字节替换（`remote-debugging-port` → `remote-debugging-p0rt`，长度不变、偏移不变）：
替换成功，但 HoKit 直接起不来（进程数 0）——说明有 asar 完整性校验。
还原备份后无参数启动立刻正常（6 个进程），确认是补丁被拒，不是文件损坏。

**不要走这条路。**

## 4. 1.8.10 目录怎么来的（重建步骤）

```bash
cd build/hokit
gh release download v1.8.10 --repo yabi-zzh/HoKit --pattern 'HoKit-win-x64-1.8.10.exe'
# nsis 包要解两级：外层 → $PLUGINSDIR/app-64.7z → resources/app.asar
"C:/Program Files/7-Zip/7z.exe" x -y -o"C:/Users/<user>/AppData/Local/Temp/hk1" HoKit-win-x64-1.8.10.exe
"C:/Program Files/7-Zip/7z.exe" x -y -o"C:/Users/<user>/AppData/Local/Temp/hk2" \
  "C:/Users/<user>/AppData/Local/Temp/hk1/\$PLUGINSDIR/app-64.7z"
cp -r /mnt/c/Users/<user>/AppData/Local/Temp/hk2 build/hokit/hokit-1.8.10
```

约 429 MB（含 `resources/app.asar.unpacked` 里的原生模块）。

## 5. 排查时怎么快速分辨

| 现象 | 大概率原因 | 判定 |
| --- | --- | --- |
| 进程秒退、退出码 1、无日志 | 2.0.x 拦截调试参数 | 检查安装目录 exe 的 FileVersion；>= 2.0 就换 1.8.10 |
| notepad 也起不来 | Windows 桌面会话不可用（锁屏/远程断开） | 解锁屏幕，脚本会给 exit 3 |
| 进程在跑但 9222 不监听 | 没带参数，或旧实例占着 | 杀掉全部 HoKit 再按上面方式启动 |
| CDP 通了但签名报 `not logged in` | 刚启动，登录态还没加载完 | 等 8 秒重试（`aot-then-package.sh` 已内置 3 次重试） |

## 6. 卸载/升级 HoKit 时的注意

升级到 2.0.x **不影响**签名链路（我们用的是工作区那份 1.8.10），但会让手动开 HoKit 调试变不可能。
如果哪天 1.8.10 也失效，备选是找更早的 1.8.x，或者改用官方 AppGallery 签名工具做一次手工签名。
