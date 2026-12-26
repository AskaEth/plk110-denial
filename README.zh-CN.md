# 一加 15（PLK110）Denial Mobile 主线适配

[English](README.md) | [简体中文](README.zh-CN.md)

> **刷机请先看：[`docs/FLASHING.md`](docs/FLASHING.md) — OnePlus 15（PLK110）Denial Mobile 单系统刷机教程**
> （daily/debug 双版本、官方 `init_boot` 安装流程、Type-C 串口日志、开机失败时的日志导出与恢复）。
> 进阶社区双系统布局见 [`docs/DUALBOOT.md`](docs/DUALBOOT.md)（未在 PLK110 验证）。
>
> 测试版镜像与校验文件见 [Releases](https://github.com/AskaEth/plk110-denial/releases)（当前 release：`v0.1.1`）。

本仓库记录将 **Denial Mobile** 带到一加 15（PLK110，Qualcomm SM8850 / *kaanapali*，代号 *infiniti*）的工作笔记、补丁与工具，采用官方 `init_boot` 安装器路线：

- 内核：[`denialwm/linux-perpetua`](https://github.com/denialwm/linux-perpetua)（`perpetua/v7.3`）
- 设备集成与服务：[`denialwm/phonewave`](https://github.com/denialwm/phonewave)
- 合成器 / 移动外壳：[`denialwm/denial`](https://github.com/denialwm/denial)
- 安装指南：<https://manual.denialwm.org/docs/install-on-a-phone/>

## 当前状态

适配工作仍在进行中。debug 启动镜像已通过官方 `init_boot` rescue 路径在真机启动：PLK110 的 AD296 面板已能正常点亮并显示（DSC 1.2 native 4:2:2，默认刷新率）。2026-12-25 的本地内核分支（HEAD `55c180ba5`）新增音频路径（补丁 `0018`）、AA601/AD296/AC180 运行时面板识别与 DT model `OnePlus 15 (infiniti)`（`0020`）、AD296 刷新率切换规则（`0022`）以及 WCN7860 PMU PDC 修复（`0017a`）；蓝牙 UART 迁移补丁 `0017b` 已被 Android 运行时证据否决。`devices/check` 在 `082c5e5fb` 修正后对当前补丁系列通过。2026-12-25 构建并静态校验了新的 `boot-daily.img`（SHA-256 `1562eb59…`）与 `boot-debug.img`（`25844528…`），尚待真机验证。完整 Denial 根文件系统写入 `userdata` 的安装流程尚未测试。只有真机证据才算已验证；顶部状态一览、完整全模块适配清单、进度与能力缺陷见 [`HARDWARE_ADAPTATION.md`](HARDWARE_ADAPTATION.md)。

- 上游 `linux-perpetua` 已包含 `devices/infiniti` 和
  `arch/arm64/boot/dts/qcom/kaanapali-oneplus-infiniti.dts`；设备已列入 denialwm Perpetua 设备列表（21 devices）。
- 内核版本：`7.3.10+`（clang 19.0.1，Rust 1.99.1）。
- 启动镜像：基于 PLK110 原厂 `boot` 模板构建并通过 AVB/解包静态校验；2026-12-25 含 `0022` 的 daily/debug 镜像尚未刷入真机。

## PLK110 调研发现

- 一加 15 各区域版本的硬件相同，仅型号/代号与固件基线不同。
- PLK110 的 bootloader 传入 `oplusboot.prjname=24831`，而上游 DT 的 `fdt-handoff` 节点只接受 `24863`。如果不加入 `24831`，内核不会切换到内置设备树。对应补丁见 `patches/`。
- 一加 15 同主板可能装配 AA601、AD296 或 AC180 面板。bootloader 在命令行 `msm_drm.dsi_display0=` 中传入面板名，补丁 `0020` 通过 fdt-handoff `*-string` 将该名字传到 `oneplus,panel-name` 以在运行时选择面板，并把 DT model 改为 `OnePlus 15 (infiniti)`。AD296 支持由补丁 `0002`/`0004`/`0006` 以及 native 4:2:2 DSC 修复 `0013`–`0015` 提供；AD296 已在真机 rescue 环境验证正常显示（debug `7.3.10 #10` 构建，默认刷新率）。AA601 与新增的 AC180 路径（1264x2780@120 Hz，RGB DSC，无 AOD/低功耗）尚未真机验证。
- 蓝牙使用 UART18（SE18，`1994000`）：Android 运行时核实 Bluetooth HAL 打开 `/dev/ttyHS0` → `1994000.qcom,qup_uart`。补丁 `0017b`（迁移到 SE20/`uart20`）不应用；补丁 `0017a` 补充 WCN7860 PMU PDC 配置，已包含在当前内核分支中。
- AD296 刷新率切换按补丁 `0022` 使用原厂规则：源/目标任一为 165 Hz 时发送目标 `timing-switch-compensation-command`，其余发送目标 `timing-switch-command`；`timing_switch_compensation` sysfs 保留为强制 compensation 的覆盖开关。真机切换尚未验证，见 [`notes/display.md`](notes/display.md)。
- PLK110 的 `modem` 分区固件与上游基线不同；`stock-firmware` 的哈希不匹配只会打印警告，不会阻止启动，但应使用 PLK110 自己的 `stock-firmware.sha256`。Wi-Fi/BT tail 目前使用来自 slot B 的通用 `board.bin`（`bdwlan.elf`）与 `brhbtnv20.bin`，真机确认 board id 后可能需要替换为对应文件。
- 主线已覆盖 USB PD 固定 9 V/2 A、NU1669 Qi BPP/EPP 与反向无线、旁路/限充、连接器过温限流与 OTG boost；PD/QC 12 V、PPS、UFCS、SuperVOOC 120 W、AirVOOC 50 W 与电池温度降流需要固件握手和真机工作。补丁 `0021` 增加只读诊断工具 `phone-charge`，详见 `notes/fastcharge.md`。
- 音频补丁 `0018` 增加 WCD939x HPH/耳机/MBHC/USBSS 与 AMIC/DMIC（VA Capture）链路。topology/UCM 草稿尚未打包，voice profile 依赖原厂 ACDB 数据，详见 `notes/audio.md`。
- 原厂一加 15 没有 `denial` 分区，官方安装器会把根文件系统写入 `userdata`，这会清空 Android 用户数据。官方安装器与 `flash.sh` 不会创建或调整分区表；镜像早期 init 先尝试 `denial` 再尝试 `userdata`，`flash.sh` 通过检查 `partition-size:denial` 自动选择：存在则写入 `denial`（保留 Android `userdata`），不存在则写入 `userdata`（清空 Android 数据）。上游 `devices/infiniti/README` 按“Android `userdata` 旁存在独立 `denial` 分区”的布局描述。社区双系统布局（缩小 `userdata` + 新建名称精确为 `denial` 的 GPT 分区，一个槽位 Android、另一个槽位 Denial）见 [`docs/DUALBOOT.md`](docs/DUALBOOT.md)，**未在 PLK110 验证**。

## 安全事项

- 通过官方安装器刷入 Denial 会替换当前活动槽位的 `boot` 和 `init_boot`，并把根文件系统写入名称精确为 `denial` 的分区（若存在），否则写入 `userdata`（会清空 Android 数据）。官方安装器/`flash.sh` 不会创建或调整分区表；安装屏不会写分区表，也不会写另一槽。
- 刷机前请备份 boot chain 分区（`boot`、`init_boot`、`vendor_boot`、`dtbo`、`vbmeta`、`vbmeta_system`、`vbmeta_vendor`）和用户数据；另一 A/B 槽位保留原 Android 引导链，但 `userdata` 可能被清空，且 TrustZone 密钥变化可能导致其加密数据无法解锁。
- 官方流程中不要刷写 bootloader、分区表、`modem`、`bluetooth`、`persist` 或其他固件分区；官方安装器不会创建或调整分区表。社区双系统重分区（缩小 `userdata` 并新建 `denial` 分区）不属于官方流程，涉及高风险 GPT/FBE 修改，且**未在 PLK110 验证**，见 [`docs/DUALBOOT.md`](docs/DUALBOOT.md)。安装前必须备份并用与固件匹配的 `flags=3` vbmeta 关闭校验（见 `docs/FLASHING.md` §2.5）。
- 原厂 `boot.img`、固件、分区备份、设备序列号等私有数据以及令牌必须保存在本仓库之外。

## 文件结构

- [`README.zh-CN.md`](README.zh-CN.md) — 中文说明。
- [`OUTLINE.md`](docs/archive/OUTLINE.md) — 完整适配大纲、当前进展与构建记录。
- [`HARDWARE_ADAPTATION.md`](HARDWARE_ADAPTATION.md) — 顶部精简状态列表、100% 全硬件/全模块适配流程、进度日志与能力缺陷（第 5 节）。
- [`DT_DIFF_CHECKLIST.md`](docs/archive/DT_DIFF_CHECKLIST.md) — 原厂 PLK110 设备树/DTBO 与上游设备树及固件的差异清单。
- [`STATIC_CHECKS.md`](docs/archive/STATIC_CHECKS.md) — 静态验证记录（dt-schema、checkpatch、构建）。
- [`docs/FLASHING.md`](docs/FLASHING.md) — 单系统 daily/debug 双版本刷机教程（官方安装器，含 Type-C 串口控制台、日志导出与恢复），附录 A 为首次启动验证清单。
- [`docs/DUALBOOT.md`](docs/DUALBOOT.md) — 进阶社区双系统布局（缩小 `userdata`、新建 `denial` 分区、A/B 槽位切换；社区方案，未在 PLK110 验证）。
- [`docs/PITFALLS.md`](docs/PITFALLS.md) — 真机适配踩坑记录（AD296 白雪花屏、DSC 4:2:2 等），附录为 rescue shell DSC 调试命令。
- [`docs/BUILDING.md`](docs/BUILDING.md) — 构建依赖与 boot 镜像流程说明。
- `scripts/bringup-check.sh` — 刷机后只读诊断脚本。
- `scripts/build-boot-local.sh` — 脱敏的本地构建脚本（同时生成 daily/debug 两版启动镜像）。
- `scripts/infiniti-debug.config` — debug 版内核配置片段（pstore/ftrace + Type-C ACM 串口控制台）。
- [`notes/display.md`](notes/display.md) — AD296 显示特性、loading-effect/UIR/ADFR、刷新率抓取与 `0022` 规则、逐包解码命令。
- [`notes/audio.md`](notes/audio.md) — 音频路径、topology/UCM/voice 缺口与 USB-C DisplayPort 音频。
- [`notes/hardware.md`](notes/hardware.md) — 触摸/按键/振动/红外/指纹审查，摄像头/传感器/充电/USB-C 审查，显示/相机原厂校色数据与 Android 只读基线。
- [`notes/wireless.md`](notes/wireless.md) — Wi-Fi/蓝牙/NFC 审计、PMU PDC 修复、固件风险与蓝牙 UART18 核实。
- [`notes/baseband.md`](notes/baseband.md) — 基带与通话适配说明、离线补全项和阻塞清单。
- [`notes/panel-universal.md`](notes/panel-universal.md) — 运行时面板识别与 AC180 支持。
- [`notes/fastcharge.md`](notes/fastcharge.md) — 有线/无线快充审计与测试计划。
- [`notes/usb-gadget.md`](notes/usb-gadget.md) — USB gadget 预设（默认不启动）与验证步骤。
- [`notes/offline-validation.md`](notes/offline-validation.md) — 内核分支与本地 boot 镜像的离线验证记录。
- [`notes/phonewave-offline-check.md`](notes/phonewave-offline-check.md) — phonewave/rootfs 离线检查与 stock 数据可用性。
- [`notes/upstream-pr-plan.md`](notes/upstream-pr-plan.md) — 上游 PR 准备度与补丁分组计划。
- [`notes/patch-hygiene.md`](notes/patch-hygiene.md) — checkpatch 与补丁可应用性清理记录。
- `patches/` — 面向 `linux-perpetua` 与 `phonewave` 的 PLK110 补丁（含音频 `0018`、相机 profile `0019`、面板通用 `0020`、`phone-charge` `0021`、刷新率规则 `0022`、显示校色 `0024`、USB gadget 预设 `0025`；`0017b` 已被蓝牙 UART 证据否决，不得应用）。
- [`vbmeta/`](vbmeta/README.md) — 配套的关闭校验 vbmeta 镜像（A16/A17 来源与 avbtool 自造通用版）及校验/使用说明。

## 参考资料

- `infiniti-mainline/linux`、`infiniti-mainline/u-boot`、`infiniti-mainline/firmware-oneplus-infiniti`
- `mzakamin-hub/iceland-mainline` 与 `iceland-linux`（同 SM8850 平台）
- `map220v/sm8850-mainline`
- `LineageOS/android_kernel_oneplus_sm8850-devicetrees`

## 反馈问题

测试阶段发现的问题都可以直接提 [Issue](https://github.com/AskaEth/plk110-denial/issues)；提交时请附上设备型号、固件/系统版本、复现步骤和脱敏后的日志（删除序列号、MAC、IMEI 等信息）。我会抽时间尽快处理。
