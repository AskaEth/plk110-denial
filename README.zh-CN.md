# 一加 15（PLK110）Denial Mobile 主线适配

[English](README.md) | [简体中文](README.zh-CN.md)

> **刷机请先看：[`docs/FLASHING.md`](docs/FLASHING.md) — OnePlus 15（PLK110）Denial Mobile 单系统刷机教程**
> （daily/debug 双版本、官方 `init_boot` 安装流程、Type-C 串口日志、开机失败时的日志导出与恢复）。
> 已验证双槽共存（2026-12-29）：槽 A 保留 Android（crDroid 13.2 / Android 17），槽 B 从外置 USB SSD（extroot）启动 Denial；权威布局、切换方式与 `vbmeta` 步骤见 [`docs/FLASHING.md`](docs/FLASHING.md) §1.2/§2.5。
> 外置 USB SSD 根原型（extroot，已进入 Denial OOBE）是独立路径，见
> [`notes/external-usb-root.md`](notes/external-usb-root.md)、[`notes/extroot-v6-bringup.md`](notes/extroot-v6-bringup.md) 与 [`rootfs/extroot-udev/README.md`](rootfs/extroot-udev/README.md)。
> 进阶社区双系统布局（内部 GPT，未在 PLK110 验证）见 [`docs/DUALBOOT.md`](docs/DUALBOOT.md)。
>
> 测试版镜像与校验文件见 [Releases](https://github.com/AskaEth/plk110-denial/releases)
> （最近已发布 release：`v0.1.1`；`v0.2.0` 待发布）。非 extroot 的 0.2.0 daily/debug 镜像正在构建；
> 已验证的 extroot debug 镜像对见下方状态。

本仓库记录将 **Denial Mobile** 带到一加 15（PLK110，Qualcomm SM8850 / *kaanapali*，代号 *infiniti*）的工作笔记、补丁与工具，采用官方 `init_boot` 安装器路线：

- 内核：[`denialwm/linux-perpetua`](https://github.com/denialwm/linux-perpetua)（`perpetua/v7.4`，内核 `7.4.0`；补丁已于 2026-12-27 迁移到 v7.4，见 [`notes/v74.md`](notes/v74.md) Part 1；此前的 `perpetua/v7.3` 为历史基线）
- 设备集成与服务：[`denialwm/phonewave`](https://github.com/denialwm/phonewave)
- 合成器 / 移动外壳：[`denialwm/denial`](https://github.com/denialwm/denial)
- 安装指南：<https://manual.denialwm.org/docs/install-on-a-phone/>

## 当前状态

状态一览与逐模块细节以 [`HARDWARE_ADAPTATION.md`](HARDWARE_ADAPTATION.md) 为准（`2026-12-29`）；只有真机证据才算已验证。

- **extroot（外置 USB SSD 根，debug 原型）——已进入 Denial OOBE。** 2026-12-29 使用 v6-nodp 内核 `boot-debug-extroot-v6-nodp.img`（SHA-256 `6a002fc3…`，内核 `7.4.0`，提交 `24acf19e0`，含 `0039` 禁用 `mdss_dp0`）+ `init_boot-extroot-earlylog.img`（SHA-256 `fb1f9af7…`）+ 自定义 udev probe rootfs，从外置 USB SSD 启动并进入 Denial OOBE/桌面：`/dev/dri/card0`、`msmdrmfb`、触摸/电源键、Wi-Fi、LTE/5G/VoLTE 数据与大部分传感器正常。详见 [`notes/extroot-v6-bringup.md`](notes/extroot-v6-bringup.md)、[`notes/extroot-v6-build.md`](notes/extroot-v6-build.md) 与 [`notes/extroot-early-logging.md`](notes/extroot-early-logging.md)。
- **extroot 未决问题（2026-12-29）：** 画面颜色映射仅紫/黑/绿（灰度正常）；开机动画起始花屏并停在末帧（单按电源键灭屏再亮后正常重绘进入 OOBE）；165 Hz 缺失（165 时序未暴露）；`audio-codec` udev trigger 会重置 `wcd939x-usbss` USB-C 开关并可能断开 USB-C SSD 根，当前 probe 跳过 `audio-codec`，因此音频未启用，标准 `systemd-udev-trigger` coldplug 仍不可用；`0039` 禁用 `mdss_dp0` 为临时 workaround，DP/DP 音频暂不可用。详见 [`notes/extroot-v6-bringup.md`](notes/extroot-v6-bringup.md) §4。
- **双槽共存（2026-12-29 已验证）。** PLK110 两槽均可启动：槽 A 保留 Android（crDroid 13.2 / Android 17），槽 B 为 Denial extroot 启动链（`boot_b` v6-nodp、`init_boot_b` `init_boot-extroot-earlylog.img`、匹配的 `dtbo_b`/`vendor_boot_b`、`vbmeta_b` `flags=3`），根文件系统位于外置 USB SSD 的 `PARTNAME=denial` 分区。切换活动槽通过 `fastboot --set-active a`/`b` 或槽 A 的 TWRP `recovery_a` 已真机验证；自定义 `recovery_b` 切槽镜像尚不可用（M100 LZ4 修复进行中）。Android `userdata` 仍在手机内部存储，extroot 路径不写它。该布局不同于官方单系统流程，也不同于社区内部 GPT 双系统布局（[`docs/DUALBOOT.md`](docs/DUALBOOT.md)，仍未在 PLK110 验证）；在该已验证 extroot 布局之外写非活动槽仍有风险、未验证。权威说明见 [`docs/FLASHING.md`](docs/FLASHING.md) §1.2/§2.5。
- **官方单系统流程（内部 `userdata`/`denial`）。** 通过官方 `init_boot` 安装器把完整 Denial 根文件系统写入内部 `userdata`（或独立 `denial` 分区）的端到端流程仍未验证；上述 extroot 路径不修改手机 GPT，需要在主机准备 SSD 并在启动前于 Android 弹出 vold 挂载。面向非 extroot 流程的 daily/debug 0.2.0 镜像正在构建，release `0.2.0` 待发布。
- **内核基线。** Linux Perpetua `7.4.0`（clang 19.0.1 / Android clang r536225，Rust 1.99.1）。历史 2026-12-25 本地 `plk110` 分支（HEAD `55c180ba5`，kernel `7.3.10+`）新增音频（`0018`）、AA601/AD296/AC180 运行时面板识别（`0020`）、AD296 刷新率规则（`0022`）与 WCN7860 PMU PDC 修复（`0017a`）；蓝牙 UART 迁移 `0017b` 已被 Android 运行时证据否决。`devices/check` 在 `082c5e5fb` 通过。补丁状态到 `0039` 见 [`patches/README.md`](patches/README.md)。
- **内核与启动镜像。** 上游 `linux-perpetua` 已包含 `devices/infiniti` 和 `arch/arm64/boot/dts/qcom/kaanapali-oneplus-infiniti.dts`（denialwm Perpetua 设备列表 21 devices）。启动镜像基于 PLK110 原厂 `boot` 模板构建并通过 AVB/解包静态校验。真机已验证：上述 2026-12-29 extroot 镜像对。历史镜像：2026-12-25 `boot-daily.img`（`1562eb59…`）/`boot-debug.img`（`25844528…`，kernel `7.3.10`）仅构建并静态校验、未刷入真机；正常 v7.4 daily/debug 镜像（`1d93e85d…`/`c535ecca…`）于 2026-12-27 构建并静态校验（见 [`notes/v74.md`](notes/v74.md) Part 2），仍待真机验证。完整产物表以 [`HARDWARE_ADAPTATION.md`](HARDWARE_ADAPTATION.md) §1 与 extroot 构建笔记为准，本文只作摘要。

## PLK110 调研发现

- 一加 15 各区域版本的硬件相同，仅型号/代号与固件基线不同。
- PLK110 的 bootloader 传入 `oplusboot.prjname=24831`，而上游 DT 的 `fdt-handoff` 节点只接受 `24863`。如果不加入 `24831`，内核不会切换到内置设备树。对应补丁见 `patches/`。
- 一加 15 同主板可能装配 AA601、AD296 或 AC180 面板。bootloader 在命令行 `msm_drm.dsi_display0=` 中传入面板名，补丁 `0020` 通过 fdt-handoff `*-string` 将该名字传到 `oneplus,panel-name` 以在运行时选择面板，并把 DT model 改为 `OnePlus 15 (infiniti)`。AD296 支持由补丁 `0002`/`0004`/`0006` 以及 native 4:2:2 DSC 修复 `0013`–`0015` 提供；AD296 已在真机 rescue 环境验证正常显示（debug `7.3.10 #10` 构建，默认刷新率），并在 2026-12-29 v6-nodp extroot 启动中再次确认（`panel model: AD296`、DRM/`msmdrmfb` 绑定；颜色映射仍待解决）。AA601 与新增的 AC180 路径（1264x2780@120 Hz，RGB DSC，无 AOD/低功耗）尚未真机验证。
- 蓝牙使用 UART18（SE18，`1994000`）：Android 运行时核实 Bluetooth HAL 打开 `/dev/ttyHS0` → `1994000.qcom,qup_uart`。补丁 `0017b`（迁移到 SE20/`uart20`）不应用；补丁 `0017a` 补充 WCN7860 PMU PDC 配置，已包含在当前内核分支中。
- AD296 刷新率切换按补丁 `0022` 使用原厂规则：源/目标任一为 165 Hz 时发送目标 `timing-switch-compensation-command`，其余发送目标 `timing-switch-command`；`timing_switch_compensation` sysfs 保留为强制 compensation 的覆盖开关。真机切换尚未验证：2026-12-29 v6 extroot 启动中 Denial 显示设置可读到 60–144 Hz，165 Hz 模式缺失（未决问题，见 `notes/extroot-v6-bringup.md` §4.3 与 [`notes/display.md`](notes/display.md)）。
- PLK110 的 `modem` 分区固件与上游基线不同；`stock-firmware` 的哈希不匹配只会打印警告，不会阻止启动，但应使用 PLK110 自己的 `stock-firmware.sha256`。Wi-Fi/BT tail 目前使用来自 slot B 的通用 `board.bin`（`bdwlan.elf`）与 `brhbtnv20.bin`，真机确认 board id 后可能需要替换为对应文件。
- 主线已覆盖 USB PD 固定 9 V/2 A、NU1669 Qi BPP/EPP 与反向无线、旁路/限充、连接器过温限流与 OTG boost；PD/QC 12 V、PPS、UFCS、SuperVOOC 120 W、AirVOOC 50 W 与电池温度降流需要固件握手和真机工作。补丁 `0021` 增加只读诊断工具 `phone-charge`，详见 `notes/fastcharge.md`。
- 音频补丁 `0018` 增加 WCD939x HPH/耳机/MBHC/USBSS 与 AMIC/DMIC（VA Capture）链路。topology/UCM 草稿尚未打包，voice profile 依赖原厂 ACDB 数据；在外置 SSD extroot 路径上，因 WCD9395 codec probe 会重新触发 `wcd939x-usbss` 并重置 USB-C 开关、可能断开 SSD 根，当前 probe 跳过 `audio-codec`（音频未启用）。详见 `notes/audio.md` 与 `notes/extroot-v6-bringup.md` §4.4。
- 原厂一加 15 没有 `denial` 分区，官方单系统安装器会把根文件系统写入 `userdata`（清空 Android 数据），除非存在名称精确为 `denial` 的分区；`flash.sh` 通过检查 `partition-size:denial` 自动选择目标，两者都不会创建或调整分区表。完整说明、安全边界与备份步骤以 [`docs/FLASHING.md`](docs/FLASHING.md) §2.4/§3.2 为准。已验证双槽共存（2026-12-29：槽 A Android crDroid 13.2，槽 B Denial extroot 位于外置 USB SSD，切换用 `fastboot --set-active`/TWRP `recovery_a`；自定义 `recovery_b` 尚不可用）不改手机 GPT，Android `userdata` 仍在内部存储，见 [`docs/FLASHING.md`](docs/FLASHING.md) §1.2/§2.5。社区内部 GPT 双系统布局见 [`docs/DUALBOOT.md`](docs/DUALBOOT.md)（**未在 PLK110 验证**）。外置 USB SSD extroot 原型在主机准备 SSD，属于独立 debug 路径，并非官方安装器流程（见 [`notes/external-usb-root.md`](notes/external-usb-root.md) §6 与 [`rootfs/extroot-udev/README.md`](rootfs/extroot-udev/README.md)）。

## 安全事项

- 完整的安装/安全/备份步骤以 [`docs/FLASHING.md`](docs/FLASHING.md) 为准（§2.4 数据与安全边界、§2.5 `flags=3` vbmeta、§3.2 根文件系统写入目标）：官方安装器写入活动槽的 `boot`/`init_boot`，并把根文件系统写入 `denial`（若存在）否则写入 `userdata`（清空 Android 数据）；不会创建或调整分区表，也不会写另一槽。
- 刷机前备份 boot chain（`boot`、`init_boot`、`vendor_boot`、`dtbo`、`vbmeta`、`vbmeta_system`、`vbmeta_vendor`）和用户数据；另一 A/B 槽位保留原 Android 引导链，但官方流程中 `userdata` 可能被清空，且 TrustZone 变更可能导致其加密数据无法解锁。已验证的 extroot 双槽共存布局不写 Android 内部 `userdata`（[`docs/FLASHING.md`](docs/FLASHING.md) §1.2）。
- 不要刷写 bootloader、GPT、`modem`、`bluetooth`、`persist` 或其他固件分区；`persist` 只读（仅备份）。社区内部 GPT 双系统重分区风险高且**未在 PLK110 验证**（[`docs/DUALBOOT.md`](docs/DUALBOOT.md)）；已验证的外置 SSD extroot 双槽共存布局只配置槽 B 匹配的 `boot`/`init_boot`/`dtbo`/`vendor_boot`/`vbmeta` 并在主机准备 SSD，在该布局之外写非活动槽仍未验证。
- 原厂 `boot.img`、固件、分区备份、设备序列号等私有数据以及令牌必须保存在本仓库之外。

## 文件结构

完整笔记索引（含日期与状态）见 [`notes/README.md`](notes/README.md)；状态与逐模块证据见 [`HARDWARE_ADAPTATION.md`](HARDWARE_ADAPTATION.md)。

- [`docs/FLASHING.md`](docs/FLASHING.md) — 单系统刷机权威指南（官方 `init_boot` 安装器、数据/安全边界、vbmeta、Type-C 串口、日志导出、恢复，附录 A 首次启动验证清单）。
- [`docs/BUILDING.md`](docs/BUILDING.md) — 构建依赖、7.4 基线、extroot 构建/产物参考、硬件 profile。
- [`docs/DUALBOOT.md`](docs/DUALBOOT.md) — 内部 GPT 社区双系统布局（未在 PLK110 验证），区别于外置 SSD extroot 及 [`docs/FLASHING.md`](docs/FLASHING.md) §1.2/§2.5 的已验证双槽共存。
- [`docs/PITFALLS.md`](docs/PITFALLS.md) — 按日期记录的真机踩坑（AD296 白雪花屏、DSC 4:2:2、v6 `mdss_dp0`/`audio-codec`、颜色/开机动画/165 Hz）及 rescue shell DSC 调试命令。
- [`HARDWARE_ADAPTATION.md`](HARDWARE_ADAPTATION.md) — 状态一览、§1 当前产物、逐模块清单（§2）、能力缺陷（§5）与进度日志（§6）。
- [`rootfs/extroot-udev/README.md`](rootfs/extroot-udev/README.md) — 外置 USB SSD extroot rootfs 用户态改动（配套 v6-nodp + earlylog 镜像；不适用于内部官方 rootfs）。
- `patches/` — 面向 `linux-perpetua` 与 `phonewave` 的 PLK110 补丁（索引与状态见 [`patches/README.md`](patches/README.md)，到 `0039`；`0017b` 已被否决，位于 `patches/rejected/`）。
- [`vbmeta/`](vbmeta/README.md) — 关闭校验 vbmeta 镜像及校验/使用说明。
- `scripts/bringup-check.sh` — 刷机后只读诊断脚本。
- `scripts/build-boot-local.sh` — 脱敏本地构建脚本（daily/debug；支持 `--extra-config`、`--variant-suffix`、硬件 profile）。
- `scripts/infiniti-debug.config` / `scripts/infiniti-external-root.config` — debug 与 extroot 内核配置片段。
- `scripts/initramfs-init-extroot`、`scripts/build-init-boot-extroot.sh` — extroot initramfs 与 init_boot 重打包（含静态 `/early-kmsg-reader`）。
- 归档背景：[`OUTLINE.md`](docs/archive/OUTLINE.md)、[`DT_DIFF_CHECKLIST.md`](docs/archive/DT_DIFF_CHECKLIST.md)、[`STATIC_CHECKS.md`](docs/archive/STATIC_CHECKS.md)。

重点笔记（全部见 [`notes/README.md`](notes/README.md)）：

- [`notes/extroot-v6-bringup.md`](notes/extroot-v6-bringup.md) — 2026-12-29 v6-nodp extroot bringup 与 Denial OOBE；未决问题（§4）。
- [`notes/extroot-v6-build.md`](notes/extroot-v6-build.md) / [`notes/extroot-early-logging.md`](notes/extroot-early-logging.md) / [`notes/external-usb-root.md`](notes/external-usb-root.md) — extroot 构建、产物哈希、SSD 准备与早期日志。
- [`notes/v74.md`](notes/v74.md) — v7.4 迁移、正常 daily/debug 构建与显示回归。
- [`notes/display.md`](notes/display.md) — AD296 显示特性、刷新率与 `0022` 规则。
- [`notes/boot-animation-transition.md`](notes/boot-animation-transition.md)、[`notes/display-community-survey-2.md`](notes/display-community-survey-2.md)、[`notes/display-color-hdr-offline.md`](notes/display-color-hdr-offline.md)、[`notes/display-upstream-survey.md`](notes/display-upstream-survey.md) — 启动动画交接与显示颜色调研。
- [`notes/audio.md`](notes/audio.md)、[`notes/hardware.md`](notes/hardware.md)、[`notes/wireless.md`](notes/wireless.md)、[`notes/baseband.md`](notes/baseband.md)、[`notes/panel-universal.md`](notes/panel-universal.md)、[`notes/fastcharge.md`](notes/fastcharge.md)、[`notes/usb-gadget.md`](notes/usb-gadget.md) — 各子系统审计与缺口。
- [`notes/slot-switcher.md`](notes/slot-switcher.md)、[`notes/slot-switcher-incident-analysis.md`](notes/slot-switcher-incident-analysis.md)、[`notes/phonewave-offline-check.md`](notes/phonewave-offline-check.md)、[`notes/upstream-pr-plan.md`](notes/upstream-pr-plan.md)、[`notes/patch-hygiene.md`](notes/patch-hygiene.md) — 工具/离线验证、迁移记录与上游计划。
- 离线准备笔记（`audio-voice-offline-prep.md`、`baseband-offline-prep.md`、`charging-camera-offline-prep.md`、`fingerprint-offline-prep.md`、`wireless-gnss-offline-prep.md`、`fingerprint-offline.md`）见 [`notes/README.md`](notes/README.md)。

## 参考资料

- `infiniti-mainline/linux`、`infiniti-mainline/u-boot`、`infiniti-mainline/firmware-oneplus-infiniti`
- `mzakamin-hub/iceland-mainline` 与 `iceland-linux`（同 SM8850 平台）
- `map220v/sm8850-mainline`
- `LineageOS/android_kernel_oneplus_sm8850-devicetrees`

## 反馈问题

测试阶段发现的问题都可以直接提 [Issue](https://github.com/AskaEth/plk110-denial/issues)；提交时请附上设备型号、固件/系统版本、复现步骤和脱敏后的日志（删除序列号、MAC、IMEI 等信息）。我会抽时间尽快处理。
