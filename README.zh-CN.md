# 一加 15（PLK110）Denial Mobile 主线适配

[English](README.md) | [简体中文](README.zh-CN.md)

> **刷机请先看：[`docs/FLASHING.md`](docs/FLASHING.md) — OnePlus 15（PLK110）Denial Mobile 刷机教程**
> （daily/debug 双版本、官方 `init_boot` 安装流程、Type-C 串口日志、开机失败时的日志导出与恢复）。
>
> 测试版镜像与校验文件见 [Releases](https://github.com/AskaEth/plk110-denial/releases)（当前测试 tag：`v0.1.0-testing.3`）。

本仓库记录将 **Denial Mobile** 带到一加 15（PLK110，Qualcomm SM8850 / *kaanapali*，代号 *infiniti*）的工作笔记、补丁与工具，采用官方 `init_boot` 安装器路线：

- 内核：[`denialwm/linux-perpetua`](https://github.com/denialwm/linux-perpetua)（`perpetua/v7.3`）
- 设备集成与服务：[`denialwm/phonewave`](https://github.com/denialwm/phonewave)
- 合成器 / 移动外壳：[`denialwm/denial`](https://github.com/denialwm/denial)
- 安装指南：<https://manual.denialwm.org/docs/install-on-a-phone/>

## 当前状态

前期适配工作已完成。debug 启动镜像已通过官方 `init_boot` rescue 路径在真机启动：PLK110 的 AD296 面板已能正常点亮并显示（DSC 1.2 native 4:2:2）。完整 Denial 根文件系统写入 `userdata` 的安装流程尚未测试。完整的全模块适配清单与进度见 [`HARDWARE_ADAPTATION.md`](HARDWARE_ADAPTATION.md)。

- 上游 `linux-perpetua` 已包含 `devices/infiniti` 和
  `arch/arm64/boot/dts/qcom/kaanapali-oneplus-infiniti.dts`。
- 内核版本：`7.3.10+`（clang 19.0.1，Rust 1.99.1）。
- 本地 `boot.img`：96 MiB，AVB hash footer 验证通过，基于 PLK110 原厂 `boot` 模板构建，附带 22 MiB 的模块/固件 tail。

## PLK110 调研发现

- 一加 15 各区域版本的硬件相同，仅型号/代号与固件基线不同。
- PLK110 的 bootloader 传入 `oplusboot.prjname=24831`，而上游 DT 的 `fdt-handoff` 节点只接受 `24863`。如果不加入 `24831`，内核不会切换到内置设备树。对应补丁见 `patches/`。
- PLK110 原厂面板字符串为 `AD296_P_3_A0020`（BOE，PanelID `0x00670400`）。上游 Perpetua 只匹配 `oneplus,infiniti-aa601`（`AA601 P-7-A0020`），且不校验面板 ID。AD296 支持由补丁 `0002`/`0004`/`0006` 以及 native 4:2:2 DSC 修复 `0013`–`0015` 提供；已在真机 rescue 环境验证正常显示（默认刷新率）。
- PLK110 的 `modem` 分区固件与上游 CPH2747 基线不同；`stock-firmware` 的哈希不匹配只会打印警告，不会阻止启动，但应使用 PLK110 自己的 `stock-firmware.sha256`。
- 原厂一加 15 没有 `denial` 分区，官方安装器会把根文件系统写入 `userdata`，这会清空 Android 用户数据。

## 安全事项

- 通过官方安装器刷入 Denial 会替换当前活动槽位的 `boot` 和 `init_boot`，并把根文件系统写入 `userdata` 或 `denial`。
- 刷机前请备份 boot chain 分区（`boot`、`init_boot`、`vendor_boot`、`dtbo`）和用户数据；另一 A/B 槽位保留原 Android 引导链，但 `userdata` 可能被清空，且 TrustZone 密钥变化可能导致其加密数据无法解锁。
- 不要刷写 bootloader、分区表、`vbmeta`、`modem`、`bluetooth`、`persist` 或其他固件分区。
- 原厂 `boot.img`、固件、分区备份、设备序列号等私有数据以及令牌必须保存在本仓库之外。

## 文件结构

- [`README.zh-CN.md`](README.zh-CN.md) — 中文说明。
- [`OUTLINE.md`](OUTLINE.md) — 完整适配大纲、当前进展与构建记录。
- [`CAPABILITY_GAPS.md`](CAPABILITY_GAPS.md) — 已知能力缺陷、设计限制与未验证项清单。
- [`HARDWARE_ADAPTATION.md`](HARDWARE_ADAPTATION.md) — 100% 全硬件/全模块适配流程、状态清单与验证记录。
- [`DT_DIFF_CHECKLIST.md`](DT_DIFF_CHECKLIST.md) — 原厂 PLK110 设备树/DTBO 与上游设备树及固件的差异清单。
- [`STATIC_CHECKS.md`](STATIC_CHECKS.md) — 静态验证记录（dt-schema、checkpatch、构建）。
- [`docs/PITFALLS.md`](docs/PITFALLS.md) — 真机适配踩坑记录（AD296 白雪花屏、DSC 4:2:2 等）。
- [`docs/RESCUE_DSC_DEBUG.md`](docs/RESCUE_DSC_DEBUG.md) — rescue shell 下的 DSC 运行时调试参数与命令。
- [`docs/FIRST_BOOT_CHECKLIST.md`](docs/FIRST_BOOT_CHECKLIST.md) — 首次启动验证清单。
- [`docs/FLASHING.md`](docs/FLASHING.md) — daily/debug 双版本刷机教程（含 Type-C 串口控制台说明）。
- [`docs/BUILDING.md`](docs/BUILDING.md) — 构建依赖与 boot 镜像流程说明。
- `scripts/bringup-check.sh` — 刷机后只读诊断脚本。
- `scripts/build-boot-local.sh` — 脱敏的本地构建脚本（同时生成 daily/debug 两版启动镜像）。
- `scripts/infiniti-debug.config` — debug 版内核配置片段（pstore/ftrace + Type-C ACM 串口控制台）。
- `notes/dp-audio.md` — USB-C DisplayPort 音频适配说明与验证步骤。
- [`notes/baseband.md`](notes/baseband.md) — 基带与通话适配说明、离线补全项和阻塞清单。
- `notes/ad296-display-features.md` — AD296 显示特性移植说明。
- `notes/ad296-remaining-display.md` — AD296 loading-effect/UIR、ADFR、timing-switch compensation 说明。
- `notes/patch-hygiene.md` — checkpatch 与补丁可应用性清理记录。
- `patches/` — 面向 `linux-perpetua` 的 PLK110 补丁。

## 参考资料

- `infiniti-mainline/linux`、`infiniti-mainline/u-boot`、`infiniti-mainline/firmware-oneplus-infiniti`
- `mzakamin-hub/iceland-mainline` 与 `iceland-linux`（同 SM8850 平台）
- `map220v/sm8850-mainline`
- `LineageOS/android_kernel_oneplus_sm8850-devicetrees`

## 反馈问题

测试阶段发现的问题都可以直接提 [Issue](https://github.com/AskaEth/plk110-denial/issues)；提交时请附上设备型号、固件/系统版本、复现步骤和脱敏后的日志（删除序列号、MAC、IMEI 等信息）。我会抽时间尽快处理。
