# 补丁索引

最后更新：2026-12-29

状态说明：

- **已合入本地内核/phonewave**：已应用到本项目的 `linux-perpetua` 或 `phonewave` 工作分支，尚未全部上游化
- **已应用（phonewave）**：已在 phonewave 工作树/构建中使用
- **临时诊断/构建变体**：仅用于某条 debug/extroot 构建，不是最终修复
- **待应用**：补丁已完成审查/静态验证，尚未应用到 phonewave 构建或镜像
- **已否决**：经真机证据确认不应应用，移动至 `patches/rejected/`

> 上游 PR 状态与重复项见 [`../notes/upstream-pr-plan.md`](../notes/upstream-pr-plan.md)；补丁与内核版本关系见 [`../HARDWARE_ADAPTATION.md`](../HARDWARE_ADAPTATION.md)；v6-nodp extroot 构建（`0039`）见 [`../notes/extroot-v6-build.md`](../notes/extroot-v6-build.md) 与 [`../notes/extroot-v6-bringup.md`](../notes/extroot-v6-bringup.md)。

## 内核补丁（目标：`linux-perpetua`）

> **2026-12-27 主线迁移**：内核补丁已重基于 `perpetua/v7.4`（`2d4313f7f`，kernel 7.4.0）；`0001` prjname 改动已由上游 PR #302 合并，v7.4 不再应用但保留原文件供 v7.3 参考。迁移详情与验证见 [`../notes/v74.md`](../notes/v74.md) Part 1（`../notes/v74-migration.md` 为重定向）。

> Phonewave 补丁已核对/适配到当前上游 `main`（`a111eae5a`）：`0021`/`0028`/`0029` 因 README 与 dmail `phonebook` 上下文变化已重基，其余可原样应用；详见 [`../notes/phonewave-offline-check.md`](../notes/phonewave-offline-check.md) Part 3（`../notes/phonewave-main-migration.md` 为重定向）。

> **v6-nodp extroot debug 构建基线（2026-12-29，`7.4.0`）**：`96936b752` + `0030` + `0031-dpu` + `0037-01` + `0037-02` + `0038-v5d` + `0039`（提交 `24acf19e0`）。`0031-panel` 与 `0038-v5a/b/c/e/f` 是未进入该基线的候选/单变量诊断变体。


| 编号 | 文件 | 内容 | 状态 |
| --- | --- | --- | --- |
| 0001 | `0001-arm64-dts-qcom-kaanapali-oneplus-infiniti-accept-plk110-prjname.patch` | fdt-handoff 接受 PLK110 prjname `24831`/`24863` | v7.3 已合入本地内核；v7.4 由上游 PR #302 覆盖，不再应用（保留供参考） |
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
| 0030 | `0030-arm64-dts-qcom-kaanapali-oneplus-infiniti-extroot-default-usb-host.patch` | 新增 extroot 专用 DTB（`kaanapali-oneplus-infiniti-extroot.dts`，`&usb { role-switch-default-mode = "host"; }`），原 infiniti DTS 未改；仅当 extroot 片段设置 `CONFIG_BUILTIN_DTB_NAME` 时选用，正常构建不受影响 | 仅 extroot debug 变体使用；进入 v3/v4/v5/v6 extroot 构建 |
| 0031-dpu | `0031-dpu-restrict-10bit-ubwc-to-vendor-formats.patch` | 按 vendor 表把 10-bit UBWC 改为 ABGR/XBGR2101010，删除 XRGB/ARGB2101010 UBWC 项（XR30 modifier 查询回退 LINEAR） | 已用于 v3/v4/v5/v6 extroot 构建（`0037-01`/`0038-v5d`/`0039` 基线仍保留）；单独未解决花屏 |
| 0031-panel | `0031-panel-ad296-modeset-free-refresh-switch.patch` | AD296 同 link profile 内无 modeset 刷新率切换（统一 499258/611710 kHz，实现 `.set_refresh`/`.can_set_refresh`） | 未进入 v3–v6 构建；候选（离线验证，待真机） |
| 0037-01 | `0037-01-dpu-force-rgb-linear-debug.patch` | TEMP 诊断：从压缩格式表移除所有 RGB，全部 RGB 扫描强制 LINEAR | 临时诊断；已用于 v4/v5/v6 extroot 构建（真机仍花屏） |
| 0037-02 | `0037-02-display-debug-logging.patch` | TEMP 诊断：`dpu-plane`/`dpu-sspp`/`dpu-vid`/`dpu-dsc`/`dsi-*` 扫描与 DSC 日志 | 临时诊断；已用于 v4/v5/v6 extroot 构建（保留调试日志） |
| 0038-v5a | `0038-v5a-dsi-force-reset-on-first-poweron.patch` | TEMP v5a 单变量：PLK110 首次上电强制 DSI/PHY reset（PR #341 风格） | 临时诊断变体（未进入 v6 基线） |
| 0038-v5b | `0038-v5b-dsi-phy-save-load-boot-timing.patch` | TEMP v5b 单变量：handover 保存并加载 bootloader PHY lane timing | 临时诊断变体（未进入 v6 基线） |
| 0038-v5c | `0038-v5c-dpu-8bit-only-scanout-formats.patch` | TEMP v5c 单变量：扫描格式仅保留 8-bit RGB + YUV | 临时诊断变体（未进入 v6 基线） |
| 0038-v5d | `0038-v5d-dts-disable-dpu-multirect.patch` | TEMP v5d 单变量：DT `&mdss_mdp { qcom,dpu-disable-multirect; }` | 已进入 v5/v6 基线（v6 = v5d + `0039`） |
| 0038-v5e | `0038-v5e-mdss-kaanapali-power-cycle-quirk.patch` | TEMP v5e 单变量：kaanapali MDSS 域 power-cycle quirk | 临时诊断变体（未进入 v6 基线） |
| 0038-v5f | `0038-v5f-ad296-panel-reset-250ms.patch` | TEMP v5f 单变量：AD296 首次 warm-start 复位保持延长到 250 ms | 临时诊断变体（未进入 v6 基线） |
| 0039 | `0039-disable-mdss-dp0-drm-bind.patch` | `&mdss_dp0` 改为 `disabled`，解除 deferred DP/`aux_bridge` 对 `msm_drm` component master 的阻塞 | 临时 workaround；v6-nodp 构建（提交 `24acf19e0`），2026-12-29 真机进入 Denial OOBE；DP/DP 音频不可用 |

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
| 0032 | `0032-phonewave-infiniti-uff-fingerprint-prep.patch` | 指纹用户态草案（OPLUS UFF `sensor.conf`/TA 准备，离线草案） | 待应用；离线准备，缺私有 TA/标定材料（`notes/fingerprint-offline-prep.md`） |
| 0033a | `0033a-phonewave-infiniti-tfa9865-amp-switch-and-sd-line.patch` | TFA9865 功放开关与 I2S SD line 参数化（UCM/DAPM 草案） | 待应用；离线草案，待真机（`notes/audio-voice-offline-prep.md`） |
| 0033b | `0033b-phonewave-infiniti-voice-call-profile-and-ucm.patch` | 通话 voice call profile 与 `Voice Call` UCM 草案 | 待应用；缺原厂 ACDB voice profile，待真机 |
| 0034 | `0034-phonewave-dmail-sms-on-ims.patch` | dmail 在 IMS 注册时通过 IMS 发送 SMS | 待应用；离线验证，待真机/运营商（`notes/baseband-offline-prep.md`） |
| 0035 | `0035-phonewave-phone-camcal.patch` | 相机标定工具 `tools/phone-camcal`（EEPROM/LSC 离线解码） | 待应用；离线验证（`notes/charging-camera-offline-prep.md`） |
| 0036 | `0036-phonewave-geoclue-location.patch` | 镜像安装 GeoClue，配合 dmail location/weatherd | 待应用；离线调研（`notes/wireless-gnss-offline-prep.md`） |
