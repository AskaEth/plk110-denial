# 补丁索引

最后更新：2026-12-28

状态说明：

- **已合入本地内核/phonewave**：已应用到本项目的 `linux-perpetua` 或 `phonewave` 工作分支，尚未全部上游化
- **已应用（phonewave）**：已在 phonewave 工作树/构建中使用
- **待应用**：补丁已完成审查/静态验证，尚未应用到 phonewave 构建或镜像
- **已否决**：经真机证据确认不应应用，移动至 `patches/rejected/`

> 上游 PR 状态与重复项见 [`../notes/upstream-pr-plan.md`](../notes/upstream-pr-plan.md)；补丁与内核版本关系见 [`../HARDWARE_ADAPTATION.md`](../HARDWARE_ADAPTATION.md)。

## 内核补丁（目标：`linux-perpetua`）

> **2026-12-27 主线迁移**：内核补丁已重基于 `perpetua/v7.4`（`2d4313f7f`，kernel 7.4.0）；`0001` prjname 改动已由上游 PR #302 合并，v7.4 不再应用但保留原文件供 v7.3 参考。迁移详情与验证见 [`../notes/v74-migration.md`](../notes/v74-migration.md)。

> Phonewave 补丁已核对/适配到当前上游 `main`（`a111eae5a`）：`0021`/`0028`/`0029` 因 README 与 dmail `phonebook` 上下文变化已重基，其余可原样应用；详见 [`../notes/phonewave-main-migration.md`](../notes/phonewave-main-migration.md)。


| 编号 | 文件 | 内容 | 状态 |
| --- | --- | --- | --- |
| 0001 | `0001-arm64-dts-qcom-kaanapali-oneplus-infiniti-accept-plk110-prjname.patch` | fdt-handoff 接受 PLK110 prjname `24831`/`24863` | 已合入本地内核；与上游 PR #302 重复，不单独提交 |
| 0002 | `0002-drm-panel-oneplus-infiniti-Add-AD296-panel-support.patch` | AD296 面板基础支持 | 已合入本地内核；随 AD296 系列上游化 |
| 0004 | `0004-ad296-display-features.patch` | AD296 AOD/HBM/gamma/dynamic-float | 已合入本地内核；随 AD296 系列上游化 |
| 0005 | `0005-dt-bindings-panel-oneplus-infiniti-allow-ad296.patch` | AD296 binding | 已合入本地内核；随 AD296 系列上游化 |
| 0006 | `0006-ad296-remaining-display.patch` | AD296 loading-effect/UIR/ADFR/timing-switch | 已合入本地内核；随 AD296 系列上游化 |
| 0007 | `0007-usb-gadget-acm-serial-console.patch` | USB ACM 内核 console | 已合入本地内核 |
| 0008 | `0008-usb-gadget-f_ecm-defer-ecm-allocation.patch` | ECM 自动启用/defer 开关 | 已合入本地内核 |
| 0009 | `0009-dt-bindings-reserved-memory-ramoops-allow-dynamic-allocation.patch` | ramoops 动态保留内存 binding | 已合入本地内核 |
| 0010 | `0010-pstore-ram-support-dynamic-reserved-memory-regions.patch` | pstore/ram 动态 reserved-memory | 已合入本地内核 |
| 0011 | `0011-arm64-dts-qcom-kaanapali-oneplus-infiniti-add-ramoops-region.patch` | infiniti ramoops 保留内存节点 | 已合入本地内核 |
| 0012 | `0012-arm64-dts-qcom-kaanapali-oneplus-infiniti-add-displayport-audio-link.patch` | DisplayPort 音频 DAI link | 已合入本地内核；与上游 PR #303 重复 |
| 0013 | `0013-ad296-native-422-dsc.patch` | AD296 native 4:2:2 DSC（DSI/PPS） | 已合入本地内核 |
| 0014 | `0014-ad296-native422-dpu-dsi-fix.patch` | native 4:2:2 DPU/DSI 修正与链路率 | 已合入本地内核 |
| 0015 | `0015-dpu-dsc-full-ich-prec.patch` | DPU 10bpc FULL_ICH_PREC | 已合入本地内核 |
| 0017a | `0017a-wcn7860-pmu-pdc.patch` | WCN7860 PMU AOSS PDC（S2J1） | 已合入本地内核 |
| 0017b | `rejected/0017b-wireless-bt-uart.patch` | 蓝牙 UART 迁移到 SE20/uart20 | **已否决**：Android 运行时证实蓝牙使用 SE18/uart18 |
| 0018 | `0018-audio.patch` | 耳机/MBHC/USBSS/DMIC/VA 音频路径 | 已合入本地内核 |
| 0020 | `0020-panel-universal.patch` | fdt-handoff `*-string`、运行时面板识别（AD296/AA601/AC180）、DT model | 已合入本地内核（含 binding/`devices/check` 修正） |
| 0022 | `0022-ad296-refresh-rate-rules.patch` | AD296 刷新率切换规则（165 Hz compensation） | 已合入本地内核 |
| 0030 | `0030-arm64-dts-qcom-kaanapali-oneplus-infiniti-extroot-default-usb-host.patch` | 新增 extroot 专用 DTB（`kaanapali-oneplus-infiniti-extroot.dts`，`&usb { role-switch-default-mode = "host"; }`），原 infiniti DTS 未改；仅当 extroot 片段设置 `CONFIG_BUILTIN_DTB_NAME` 时选用，正常构建不受影响 | 新增（仅 extroot debug 变体使用；已用于 v7.4 extroot-v2 构建） |

## Phonewave 补丁

| 编号 | 文件 | 内容 | 状态 |
| --- | --- | --- | --- |
| 0003 | `0003-phonewave-infiniti-include-vpu-firmware-in-boot-tail.patch` | boot tail 加入 VPU 固件 | 已应用 phonewave；PR #52 已覆盖 |
| 0019 | `0019-phonewave-braun-infiniti-camera-profiles.patch` | braun 相机 sensor profile 与 infiniti roles | 待应用；PR #52 已有更完整版本 |
| 0021 | `0021-phonewave-phone-charge.patch` | 只读充电诊断工具 `tools/phone-charge` | 待应用；可独立提交上游 |
| 0024 | `0024-phonewave-phone-display-color.patch` | QDCM 解析/gamma LUT 工具 `tools/phone-display-color` | 待应用 |
| 0025 | `0025-phonewave-usb-gadget-presets.patch` | USB gadget 预设（默认不启动） | 待应用 |
| 0026 | `0026-phonewave-reverse-wireless.patch` | NU1669 反向无线安全开关与诊断工具 `tools/phone-wls` | 待应用；离线静态验证通过 |
| 0027 | `0027-phonewave-infiniti-audio-userspace.patch` | OnePlus 15 音频 topology/UCM 用户态草稿 | 待应用；离线静态验证，缺 ACDB/voice 与真机编译 |
| 0028 | `0028-phonewave-wifi-hotspot.patch` | Wi-Fi 热点用户态工具 `tools/phone-hotspot` + `dnsmasq`/`iptables-nft` 包依赖 | 待应用；离线静态验证通过，待真机 AP/DFS/AP+STA 验证 |
| 0029 | `0029-phonewave-dmail-ims-vonr.patch` | dmail IMS/VoLTE/VoNR 增强（IMSA 查询/订阅、WDS 动态 profile、多 bearer/236、PS 域策略、断线重建） | 待应用；WSL `cargo test` 199 passed、fmt 通过；待真机 SIM/运营商验证 |
