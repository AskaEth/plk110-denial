# 外置 USB SSD 根文件系统（extroot）userspace 改动

本目录保存 v6 外置 SSD 启动 Denial 桌面时，真机验证可用的 Denial rootfs 用户态
改动文件与安装脚本。这些改动只针对**外置 USB SSD 作为根（extroot）**的 Denial
rootfs；**不要安装到内部 `userdata`/`denial` 的官方安装 rootfs**。官方单系统安装
流程端到端尚未验证（见 `../../HARDWARE_ADAPTATION.md` 状态一览与 `../../docs/FLASHING.md`），
内部根上是否不需要这些 workaround 未经真机对照验证；标准 udev coldplug、DRM 绑定与
音频在 extroot 下会触发下文的问题，因此本目录的文件是为 extroot 专门准备的。

真机验证记录见 `../../notes/extroot-v6-bringup.md`，已知问题与后续方向见该文档 §4。
对应真机验证镜像对为 `boot-debug-extroot-v6-nodp.img`（SHA-256 `6a002fc3…`）+ `init_boot-extroot-earlylog.img`（SHA-256 `fb1f9af7…`）；
构建与完整哈希见 `../../notes/extroot-v6-build.md` §4 与 `../../notes/extroot-early-logging.md` §4。

## 两种安装模式

`install.sh` 支持两种互斥模式，**默认保持真机验证过的自定义 probe 模式**：

| 模式 | 命令 | 做法 | 代价 / 适用 |
| --- | --- | --- | --- |
| 自定义 probe（默认） | `sh install.sh /mnt/denial` | mask `systemd-udev-trigger.service`，心跳 + `extroot-udev-probe.sh` 逐项触发并跳过 `audio-codec` | 已验证可进 Denial 桌面；音频未启用；标准 udev 不运行 |
| 标准 udev + audio-codec 隔离 | `sh install.sh --standard-udev /mnt/denial` | 安装 `modprobe.d` 黑名单/`install /bin/false` 与 udev 清除 `audio-codec` `MODALIAS` 规则，解除 `systemd-udev-trigger.service` mask，删除自定义 probe/心跳 | 标准 `systemd-udev-trigger` coldplug 可用；WCD9395 音频仍不可用（不加载 `snd-soc-wcd939x`）；USB-C 数据与 SSD 根保持不变；**尚未真机验证** |

两种模式都只用于外置 USB-C SSD 根（extroot）；内部 `userdata`/`denial` 根不使用本目录文件。
切换模式时 `install.sh` 会清理另一模式留下的文件（含 mask / 黑名单 / 规则）；`--uninstall`
删除两种模式安装的全部文件、链接与 mask。

## 必需改动一览（默认自定义 probe 模式）

| 改动 | 位置（rootfs 内） | 说明 |
| --- | --- | --- |
| mask `systemd-udev-trigger.service` | `/etc/systemd/system/systemd-udev-trigger.service -> /dev/null` | 禁止标准 coldplug，避免触发 `audio-codec` 挂起 |
| 心跳脚本 | `/usr/local/sbin/extroot-heartbeat.sh`（0755，root:0） | 记录 uptime/状态/日志；启动约 22 s 后拉起 udev probe |
| 心跳单元 | `/usr/lib/systemd/system/extroot-heartbeat.service`（0644，root:0） | `Type=simple`，`DefaultDependencies=no`，在 `sysinit.target` 前启动 |
| 启用心跳单元 | `/etc/systemd/system/sysinit.target.wants/extroot-heartbeat.service -> /usr/lib/systemd/system/extroot-heartbeat.service` | 让心跳随 `sysinit.target` 启动 |
| udev probe 脚本 | `/usr/local/sbin/extroot-udev-probe.sh`（0755，root:0） | 逐项触发平台设备，跳过 `audio-codec`，再按子系统触发其余设备 |

## 标准 udev 模式改动一览（`--standard-udev`）

| 改动 | 位置（rootfs 内） | 说明 |
| --- | --- | --- |
| modprobe 黑名单 | `/etc/modprobe.d/denial-extroot-audio-codec.conf`（0644，root:0） | `blacklist` + `install /bin/false` 阻止 `snd-soc-wcd939x` 与 `snd-soc-wcd939x-sdw` 加载 |
| udev 规则 | `/etc/udev/rules.d/60-denial-extroot-audio-codec.rules`（0644，root:0） | 在 `80-drivers.rules` 前清空 `platform` 设备 `audio-codec` 的 `MODALIAS`，阻止 udev kmod 自动加载 codec 驱动 |
| 解除 trigger mask | 删除 `/etc/systemd/system/systemd-udev-trigger.service -> /dev/null` | 恢复标准 `systemd-udev-trigger.service` coldplug |
| 不安装自定义 probe/心跳 | 删除 heartbeat 脚本、probe 脚本、unit 与 `sysinit.target.wants` 链接 | 标准 udev 自行完成设备枚举，不再需要约 120 s 的自定义 probe |

**权衡**：标准模式下 `snd-soc-wcd939x` 永不加载，`wcd939x-usbss` 保持 deferred，因此
WCD9395 音频在 extroot 上不可用；USB-C 数据/外置 SSD 根不会因 `wcd939x_usbss_set` 重置
USB-C 开关而断开。该模式作为未来/发布路径的标准 udev 替代方案提供，尚未经过真机验证；
默认仍建议使用已验证的自定义 probe 模式。内部根（非 extroot）不应安装本目录文件。

### 启动时序

1. `extroot-heartbeat.service` 由 `sysinit.target.wants` 拉起，脚本开始循环记录
   `/var/log/extroot-debug/heartbeat.log`、`status.log`、`journal-follow.log`，
   并周期性抓取 `dmesg`。
2. 当 `/proc/uptime` 秒数 `>= 22` 时，`extroot-heartbeat.sh` 后台启动一次
   `/usr/local/sbin/extroot-udev-probe.sh`（`started=1`，只跑一次）。
3. `extroot-udev-probe.sh` 先遍历 `/sys/bus/platform/devices/*`，逐设备执行
   `udevadm trigger --action=add --subsystem-match=platform --sysname-match=<name>`
   并 `udevadm settle`；遇到 `audio-codec` 直接记录 `SKIP_P audio-codec (known hang)` 跳过。
   平台设备完成后，再按子系统顺序触发：
   `auxiliary block mipi-dsi drm i2c spmi usb scsi net serio input iio sound thermal tty
   pci ufs mmc bluetooth phy regulator power_supply extcon leds hid nvmem tee remoteproc
   rpmsg watchdog pwm rtc misc`。
4. 完整 probe 约 120 s（日志 `FULL PROBE START` → `ALL PROBE DONE`），完成后
   `msm_drm`/`msmdrmfb` 绑定、`/dev/dri/card0` 与 Denial 会话可以继续到
   `graphical.target`。

## 为什么必须跳过 `audio-codec`

在 USB-C 外置 SSD 作为根的场景下，触发 `platform` 设备 `audio-codec`（`qcom,wcd9395-codec`）
会使 `snd_soc_wcd939x` 探测 WCD9395 codec，进而让 deferred 的 `wcd939x-usbss`（`3-000e`）
重新 probe；`wcd939x_usbss_set` 会先清空 USB-C 开关（关闭含 DNL/DPR D+/D- 的开关）再重建，
导致走 USB-C 高速数据线的外置 SSD（RTL9210B，`/dev/sdg4`）被断开，系统日志随之中断。
因此 probe 跳过 `audio-codec`，代价是本次启动不启用音频（`wcd939x-usbss` 保持
deferred）。这是当前 workaround，根因与长期方案见 `notes/extroot-v6-bringup.md` §4.4。

## 前置条件

- 目标 rootfs 根目录 `/` 必须属于 `root:0`（uid 0、gid 0），见安装脚本 `--chown`
  与警告；文件与脚本自身也要求 `root:0`（脚本 0755、unit 0644）。
- 目标 rootfs 是挂载到宿主机目录（如 `/mnt/denial`）的外置 SSD `denial` 分区；
  `install.sh` 拒绝直接操作 `/`。
- 内核与 `init_boot` 侧对应改动（缺一不可）：
  - extroot 内核配置：`scripts/infiniti-external-root.config`（`USB_UAS=y`、`QCOM_Q6V5_PAS=y`、
    `BATTERY_QCOM_BATTMGR=y`、extroot 专用 DTB `qcom/kaanapali-oneplus-infiniti-extroot`
    等，见 `notes/external-usb-root.md`）。v6 构建在此基础上叠加 `0030`、`0031-dpu`、
    `0037-01`/`0037-02`、`0038-v5d`、`0039`（`notes/extroot-v6-build.md`）。
  - v6 显示 workaround 补丁 `patches/0039-disable-mdss-dp0-drm-bind.patch`
    （禁 `mdss_dp0`，让 `msm_drm` 绑定 DSI+DPU；临时 workaround，DP/DP 音频不可用）。
  - extroot `init_boot`（`scripts/initramfs-init-extroot` / `scripts/build-init-boot-extroot.sh`），
    负责早于 Android `userdata` 找到并挂载 `denial` 分区。**与 v6-nodp 配套验证的镜像为
    `init_boot-extroot-earlylog.img`**（含静态 `/early-kmsg-reader`，SHA-256 `fb1f9af7…`，
    见 `notes/extroot-early-logging.md` §4）；`init_boot-extroot.img`（`32e75747…`）是
    v2–v5 共用的早期变体（无早期日志）。

## 安装 / 卸载

将外置 SSD 的 `denial` 分区挂载到宿主目录（在真机/维护系统上操作），以 root 执行：

```sh
# 先看会做什么（不需要 root，也不改文件）
sh install.sh --dry-run /mnt/denial

# 安装默认自定义 probe 模式（脚本 0755、unit 0644，创建 sysinit 链接与 udev-trigger mask，清理旧 debug 链接）
sh install.sh /mnt/denial

# 安装标准 udev 模式（黑名单 + udev 规则，解除 udev-trigger mask，移除自定义 probe/心跳）
sh install.sh --standard-udev /mnt/denial

# 根目录不是 root:0 时自动修正
sh install.sh --chown /mnt/denial

# 卸载：删除两种模式安装的文件、sysinit 链接、udev-trigger mask 与黑名单/规则
sh install.sh --uninstall /mnt/denial
```

脚本只写传入的已挂载目录，不修改运行中的宿主 `/`，不接触设备块设备或 SSD 分区表。
安装/卸载均为离线写入目标 rootfs，下次从该 SSD 启动时生效。

## 可选调试项

以下文件放在 `optional/`，不随 `install.sh` 默认安装；仅 bringup/排障时手动复制到
rootfs 对应路径：

| 可选文件 | 目标路径 | 用途 |
| --- | --- | --- |
| `optional/etc/systemd/journald.conf.d/20-persist.conf` | `/etc/systemd/journald.conf.d/20-persist.conf` | journald 持久化（`Storage=persistent`、`SyncIntervalSec=1s`、`SystemMaxUse=512M`、`RuntimeMaxUse=64M`），便于掉 SSD 后保留日志 |
| `optional/usr/local/sbin/extroot-debug-capture.sh` | `/usr/local/sbin/extroot-debug-capture.sh` | 简化的循环 dmesg+sync 抓取（早期调试；不建议与 heartbeat 同时常驻） |
| `optional/usr/local/sbin/extroot-snap.sh` | `/usr/local/sbin/extroot-snap.sh` | 一次性抓取状态快照到 `/var/log/extroot-debug/snap-*` |

其它历史调试项：

- 早期 unit `extroot-debug-capture.service` 及 `/etc/systemd/system/*.wants/` 下相关链接
  已废弃，`install.sh` 会自动清理这些 stale 链接。
- 历史 rootfs 使用过 `extroot-late20/45/90.timer` 延迟调试，真机 v6 已验证心跳+probe
  方案可工作，不需要这些 timer；若仍存在可手动删除对应 unit/timer 与 wants 链接。
- rootfs `fstab` 中去掉了 `x-systemd.growfs`（镜像由 `image/build` 填入 UUID 并首次
  挂载扩展到整分区）；该项按目标镜像实际情况处理，本目录不提供带机器 UUID 的 fstab。

## 回退（恢复标准 udev / 音频）

1. 在目标 rootfs 上运行 `sh install.sh --uninstall /mnt/denial`，会删除自定义脚本、
   unit、`sysinit.target.wants` 链接、`systemd-udev-trigger.service -> /dev/null` mask，
   以及标准 udev 模式的 `denial-extroot-audio-codec.conf` 与 udev 规则。
2. 若此前还启用了可选 `20-persist.conf` / debug-capture 脚本，一并手动删除。
3. 重新确认已修复 `audio-codec` / WCD9395 USBSS 与 SSD 断开问题后再从外置 SSD 启动；
   否则标准 `systemd-udev-trigger` coldplug 会再次在 `audio-codec` 挂起/断开 SSD。
   若只想临时恢复标准 udev 但保留音频禁用，可改用 `sh install.sh --standard-udev /mnt/denial`。
