# PLK110 / OnePlus 15 笔记索引

最后整理：2026-12-29

本目录保存 OnePlus 15（PLK110 / infiniti，SM8850 / kaanapali）Denial Mobile 主线适配的工作笔记。
同一主题的历史笔记已整合为带 **Part** 的单一文件；**整理只做归类、合并与去除真正的重复/过期表述，不删减技术深度**：所有寄存器/数值、命令序列、sha256、提交号、日期、失败签名、根因、风险、测试步骤与历史决策都保留在合并后的文件中。

阅读约定：

- `最后更新` / `日期` 标注在每篇开头；各 Part 内另有当时的基线提交与日期。
- 状态标记：**当前记录**（继续维护）、**历史快照**（保留证据，结论以更新文档为准）、**设计草图**（未实现）、**只读调查**（无代码改动）。
- 若同一文件不同 Part 的基线不同（例如 Phonewave main 从 `eb8a16e`/`01f2aba` 迁移到 `a111eae5a`），后出现的 Part 为最新状态，前文保留作逐项证据并在开头标注。

## 按类别索引

### 1. 显示与面板（Display / panel）

| 文件 | 内容 | 最近更新 | 状态 |
| --- | --- | --- | --- |
| [`display.md`](display.md) | AD296 显示特性（0004/0006）、DSC native 4:2:2 与 0013–0015 真机调试、刷新率抓取参考、`0022` 规则实现（Part 4）、M40 离线复核（Part 5）、逐包解码附录 | 2026-12-29 | 当前记录（含历史快照与 M40 复核；v6 真机显示状态见 `extroot-v6-bringup.md`） |
| [`panel-universal.md`](panel-universal.md) | 面板运行时识别（补丁 `0020`：AA601/AD296/AC180、fdt-handoff `*-string`、区域 prjname） | 2026-12-29 | 当前记录（AD296 识别路径已真机验证；AA601/AC180 待真机） |
| [`display-color-hdr-offline.md`](display-color-hdr-offline.md) | M57 离线调研：Denial rootfs 显示配置/denialctl、XR30+UBWC 花屏假设、原厂 AD296 HDR/色彩/刷新率数据、0031 补丁草案 | 2026-12-29 | 当前记录（离线调研；`0031-dpu` 已在 v3 真机验证仍花屏，当前显示问题见 `extroot-v6-bringup.md`） |
| [`display-upstream-survey.md`](display-upstream-survey.md) | M66 其他机型显示花屏修复调研：启动交接/首次上电 reset、DSC 格式、DPU multirect，及对 PLK110 的 P1/P2 候选方向 | 2026-12-28 | 当前记录（离线调研） |
| [`display-userspace-ab.md`](display-userspace-ab.md) | M68 Denial 用户态显示开关调研：`DENIAL_PLANES` 等隐藏变量、零刷写 A/B 配置与需改 deniald/smithay 源码的边界 | 2026-12-28 | 当前记录（离线调研） |
| [`boot-animation-transition.md`](boot-animation-transition.md) | M77 启动动画交接调研：boot-animation 仅经 fbdev 绘制、simplefb→msmdrmfb 交接与首次 atomic modeset/AD296 重初始化、颜色变化/花屏假设与诊断方案 | 2026-12-29 | 当前记录（离线调研） |
| [`display-community-survey-2.md`](display-community-survey-2.md) | M80 社区二轮调研：PR #393/#397（DSI 首次上电 reset）、boot-animation 2s 超时、SM8350 INTF_CONFIG2 残留、kaanapali dispcc clk ops 等新方向 | 2026-12-29 | 当前记录（离线调研） |

### 2. 音频（Audio）

| 文件 | 内容 | 最近更新 | 状态 |
| --- | --- | --- | --- |
| [`audio.md`](audio.md) | Part 1 音频适配审计（WCD939x/TFA9865/topology/UCM/voice/DP 音频）；Part 2 USB-C DisplayPort 音频；Part 3 补丁 `0027` 用户态离线打包验证（原 `audio-offline.md`，审计基准 2026-12-25） | 2026-12-29 | 当前记录 + 离线验证（VoiceCall/voice profile 以 `audio-voice-offline-prep.md` 与 `0033b` 为准；v6 extroot 真机跳过 `audio-codec` 尚未启用音频） |
| [`audio-voice-offline-prep.md`](audio-voice-offline-prep.md) | M59 离线音频准备：ACDB 调查、voice profile/callaudio/UCM、TFA9865 DAPM 修正草案、0033a/0033b 补丁 | 2026-12-28 | 当前记录（离线准备） |

### 3. 供电与充电（Charging / power）

| 文件 | 内容 | 最近更新 | 状态 |
| --- | --- | --- | --- |
| [`fastcharge.md`](fastcharge.md) | Part 1 快充协议审计（有线/无线/反向充电）；Part 2 PD 12 V / 电池温度降流 / 无线诊断离线设计草图（原 `charging-design.md`）；Part 3 反向无线工具 `phone-wls`（`0026`，原 `wireless-charge-tool.md`） | 2026-12-29 | 当前记录 + 设计草图（2026-12-29 标注 v7.3 审计基线；当前基线 v7.4） |
| [`charging-camera-offline-prep.md`](charging-camera-offline-prep.md) | M61 离线准备：SuperVOOC 120W/UFCS/PPS/PD12V/无线等原厂证据与主线差距、相机 EEPROM/LSC 解码与 `0035-phonewave-phone-camcal.patch` | 2026-12-29 | 当前记录（离线准备；LSC 以 `hardware.md` Part 5 为准） |

### 4. 无线（Wireless：Wi-Fi / 蓝牙 / NFC）

| 文件 | 内容 | 最近更新 | 状态 |
| --- | --- | --- | --- |
| [`wireless.md`](wireless.md) | Part 1 Wi-Fi/蓝牙/NFC 审计、WCN7860 PMU PDC、固件风险、蓝牙 UART18 核实；Part 2 Wi-Fi 热点 `0028` 离线验证与真机清单（原 `wifi-hotspot.md`） | 2026-12-29 | 当前记录（2026-12-29 标注 v7.3 审计基线；当前基线 v7.4） |
| [`wireless-gnss-offline-prep.md`](wireless-gnss-offline-prep.md) | M62 离线调研：Denial 蓝牙编解码器（aptX Adaptive/LHDC 缺失）、WiFi7 BDF/NVM、热点、GNSS/geoclue（`0036`）与传感器缺口 | 2026-12-28 | 当前记录（离线调研） |

### 5. 基带、通话与 IMS（Baseband / telephony）

| 文件 | 内容 | 最近更新 | 状态 |
| --- | --- | --- | --- |
| [`baseband.md`](baseband.md) | Part 1 Denial 基带/通话适配状态与阻塞；Part 2 外部 Droidspaces 基带切换脚本只读审计（M45，原 `baseband-script-audit.md`）；Part 3 dmail IMS/VoNR `0029` 移植（原 `dmail-ims-vonr.md`，M50 历史记录；`0029` 已合入 phonewave-main `infiniti-main`，风险见 `baseband-offline-prep.md`） | 2026-12-29 | 当前记录 + 离线审计（Part 3 顶部有时效说明） |
| [`baseband-offline-prep.md`](baseband-offline-prep.md) | M60 离线准备：0029 复核（P1 data-centric/PS_ONLY 等风险）、SMS/紧急呼叫/双卡/eSIM 缺口、QA/UI 清单、`0034-phonewave-dmail-sms-on-ims.patch` | 2026-12-28 | 当前记录（离线准备） |

### 6. 硬件外设与传感器（Hardware / peripherals）

| 文件 | 内容 | 最近更新 | 状态 |
| --- | --- | --- | --- |
| [`hardware.md`](hardware.md) | Part 1 触摸/按键/振动/红外/指纹审查；Part 2 摄像头/传感器/充电/USB-C 审查；Part 3 显示/相机原厂校色数据；Part 4 Android 只读基线；Part 5 相机 EEPROM / LSC 离线解码（M41，原 `camera-lsc.md`） | 2026-12-29 | 当前记录（含只读调查；LSC 公式全篇统一 MSB-first，指纹 worker 结论见 `fingerprint-offline-prep.md`） |
| [`fingerprint-offline.md`](fingerprint-offline.md) | 指纹用户态离线调查：Goodix GUM 超声确认、persist 标定、TA/worker 缺口、社区双系统参考（2026-12-25 M43） | 2026-12-29 | 只读调查（历史调查；worker 选择已由 `fingerprint-offline-prep.md` 定论为 `uff`，TA/固件等仍待真机/私有材料） |
| [`fingerprint-offline-prep.md`](fingerprint-offline-prep.md) | M58 离线准备：UFF worker/ABI（`uff` 唯一匹配；`goodix` 需 `tee-fp` 不存在）、`sensor.conf`/TA/固件、私有 QTEE FS/GPFS 与 persist 只读方案、`0032` 草稿补丁 | 2026-12-29 | 当前记录（离线准备） |

### 7. USB 与外部根文件系统（USB / external root）

| 文件 | 内容 | 最近更新 | 状态 |
| --- | --- | --- | --- |
| [`usb-gadget.md`](usb-gadget.md) | USB gadget 预设（`0025`，默认不启动）、configfs 路径、启用/恢复、真机验证 | 2026-12-25 | 当前记录 |
| [`external-usb-root.md`](external-usb-root.md) | 外置 USB SSD `denial` 分区根文件系统：可行性、内核配置片段、v7.4 extroot 构建、M55 早期 USB host/VBUS 修复 | 2026-12-29 | 当前记录（M54/M55 可行性、配置与 v1/v2 **历史构建**；§10/v2 已被 v3–v6 取代，当前见 `extroot-v6-bringup.md`） |
| [`extroot-v3-build.md`](extroot-v3-build.md) | M64 extroot debug v3：`0031-dpu` 10-bit UBWC 对齐 vendor 格式；真机仍花屏 | 2026-12-29 | **历史快照**（诊断变体，已被 v4/v5/v6 取代） |
| [`extroot-v4-build.md`](extroot-v4-build.md) | M65 extroot debug v4：RGB 全部强制 LINEAR + `0037` 显示调试日志；v5a–f/v6 基线 | 2026-12-29 | **历史快照**（诊断变体，真机仍花屏） |
| [`extroot-v5-build.md`](extroot-v5-build.md) | M67 extroot debug v5a–f 六个单变量诊断镜像（reset/PHY timing/8-bit/multirect/MDSS quirk/panel reset）；v6 基于 v5d | 2026-12-29 | **历史快照**（诊断变体，已被 v6 取代） |
| [`extroot-early-logging.md`](extroot-early-logging.md) | M79 initramfs 早期内核日志：切根前用预打开 `/dev/kmsg`/日志 fd 写 SSD `early-kmsg.log`，`init_boot-extroot-earlylog.img` 构建与 B 槽刷写/回滚 | 2026-12-29 | 当前记录（离线验证通过；已在 v6 真机使用，见 `extroot-v6-bringup.md`） |
| [`extroot-v6-build.md`](extroot-v6-build.md) | M85 extroot debug v6（nodp）离线构建：板级 DTS 禁用 `mdss_dp0`（`0039`）、`boot-debug-extroot-v6-nodp.img` 哈希与可复现性、静态验证 | 2026-12-29 | 当前记录（离线构建；已在真机验证） |
| [`extroot-v6-bringup.md`](extroot-v6-bringup.md) | 2026-12-29 v6-nodp + 自定义 udev probe rootfs 真机 bringup：`msm_drm`/`msmdrmfb` 绑定、Denial OOBE 可用、已验证硬件、剩余问题（颜色映射紫/黑/绿、开机动画花屏停末帧、165 Hz 被 DRM mode validation 剪掉、audio-codec 触发 USBSS 断开 USB-C SSD、DP0 workaround） | 2026-12-29 | **当前记录（真机验证，当前事实以此为准）** |

### 8. Phonewave 离线验证与补丁

| 文件 | 内容 | 最近更新 | 状态 |
| --- | --- | --- | --- |
| [`phonewave-offline-check.md`](phonewave-offline-check.md) | Part 1 rootfs/tail/stock 数据离线检查；Part 2 补丁 `0021`/`0024`/`0025` 应用与工具测试（原 `phonewave-offline-patches.md`）；Part 3 main 迁移到 `a111eae5a` 与 9 个候选补丁复核（原 `phonewave-main-migration.md`） | 2026-12-29 | 当前记录（Part 1 为历史快照，已标 v7.3/7.3.10 基线） |

### 9. 构建、验证与上游（Build / validation / upstream）

| 文件 | 内容 | 最近更新 | 状态 |
| --- | --- | --- | --- |
| [`v74.md`](v74.md) | Part 1 v7.4 kernel patch 移植（原 `v74-migration.md`）；Part 2 v7.4 daily/debug boot 镜像构建（原 `v74-build.md`）；Part 3 v7.4 extroot 花屏诊断（M56，原 `v74-display-regression.md`） | 2026-12-29 | 当前记录（Part 3 为**历史快照**，显示状态见 `extroot-v6-bringup.md`） |
| [`offline-validation.md`](offline-validation.md) | 离线验证记录：HEAD `3b0553505` 与本地 boot 镜像的 devices/check、DTB、tail、checkpatch 快照 | 2026-12-29 | **历史快照**（v7.3/7.3.10 基线已标注；结论以 `HARDWARE_ADAPTATION.md` 与 `display.md` Part 4/5 为准） |
| [`patch-hygiene.md`](patch-hygiene.md) | 补丁卫生检查记录：`0001`/`0002`/`0003`/`0005` checkpatch 清理与应用性验证 | 2026-12-24 | **历史快照** |
| [`upstream-pr-plan.md`](upstream-pr-plan.md) | 上游 PR 准备度评估：上游基线、重复项、拆分/变基要求、PR 分组与检查清单 | 2026-12-29 | 当前计划（评估基于 v7.3 @ `18f06e51e`，已标注；提交前需在 `perpetua/v7.4` 与当前 phonewave `main` 重跑） |
| [`slot-switcher.md`](slot-switcher.md) | 切槽专用最小 Linux recovery：PLK110 GPT 槽位属性 + UFS boot LUN 机制、静态 initramfs、SSD 持久化日志、dry-run/write 双镜像（M76：100MiB AVBf/NONE vbmeta、USB host 等待；M82：`/init` 极早期诊断 + pstore、镜像 `dbf52465…`/`2d63d1a4…`）、离线测试与 `recovery_b` 测试/回滚步骤 | 2026-12-29 | 当前记录（M82 重建离线测试通过；M76 dry-run 真机黑屏且无 SSD 日志，待按 §4 先刷 M82 dry-run 真机验证） |
| [`slot-switcher-incident-analysis.md`](slot-switcher-incident-analysis.md) | M70 切槽 recovery 真机事故只读分析：GPT 先于 UFS BLU 写、失败自动重启到非 Android B 槽、SG_IO 误判与安全修复要求 | 2026-12-28 | **历史快照**（事故分析；当前状态见 `slot-switcher.md` M82） |

### 重定向文件（兼容外部链接）

| 文件 | 指向 |
| --- | --- |
| [`phonewave-main-migration.md`](phonewave-main-migration.md) | `phonewave-offline-check.md` **Part 3** |
| [`v74-migration.md`](v74-migration.md) | `v74.md` **Part 1** |

这两个路径被 `patches/README.md` 引用，因此保留最小重定向文件。其余被 `README.md` / `README.zh-CN.md` / `HARDWARE_ADAPTATION.md` / `docs/` 引用的笔记
（`display.md`、`audio.md`、`hardware.md`、`wireless.md`、`baseband.md`、`panel-universal.md`、`fastcharge.md`、
`usb-gadget.md`、`offline-validation.md`、`phonewave-offline-check.md`、`upstream-pr-plan.md`、`patch-hygiene.md`、
`fingerprint-offline.md`、`external-usb-root.md`）均保留原文件名，外部链接无需修改。

历史上被合并的 `charging-design.md`、`wireless-charge-tool.md`、`camera-lsc.md` 不再存在单独文件；引用它们的笔记已在 M98 改为指向 `fastcharge.md` Part 2/Part 3 与 `hardware.md` Part 5（原 `v74-migration.md` 引用改为 `v74.md` Part 1）。

## 新读者建议阅读顺序

1. [`extroot-v6-bringup.md`](extroot-v6-bringup.md)：**当前真机事实**——v6-nodp + 自定义 udev probe rootfs 进入 Denial OOBE/桌面；已验证硬件与剩余问题（颜色映射紫/黑/绿、红色通道像是缺失、开机动画花屏停末帧、165 Hz 被 DRM mode validation 剪掉、`audio-codec` 触发 USBSS 断开 USB-C SSD、DP0 workaround）。
2. [`extroot-v6-build.md`](extroot-v6-build.md)、[`extroot-early-logging.md`](extroot-early-logging.md) 与 [`../rootfs/extroot-udev/README.md`](../rootfs/extroot-udev/README.md)：v6 构建（`0039` 禁 `mdss_dp0`）、早期日志 `init_boot-extroot-earlylog.img`、extroot rootfs 用户态改动（mask udev-trigger、heartbeat、udev probe 跳过 `audio-codec`）。
3. [`display.md`](display.md)、[`panel-universal.md`](panel-universal.md)、[`display-color-hdr-offline.md`](display-color-hdr-offline.md)、[`display-upstream-survey.md`](display-upstream-survey.md)、[`display-userspace-ab.md`](display-userspace-ab.md)、[`boot-animation-transition.md`](boot-animation-transition.md)、[`display-community-survey-2.md`](display-community-survey-2.md)：AD296 面板路径、刷新率规则与显示问题调研链路（M57→M80；当前结论仍以 `extroot-v6-bringup.md` 为准）。
4. [`hardware.md`](hardware.md)：触摸/按键/振动/红外/指纹、摄像头/传感器/充电/USB-C、校色数据与 Android 只读基线。
5. [`audio.md`](audio.md)、[`audio-voice-offline-prep.md`](audio-voice-offline-prep.md)、[`fastcharge.md`](fastcharge.md)、[`charging-camera-offline-prep.md`](charging-camera-offline-prep.md)、[`wireless.md`](wireless.md)、[`wireless-gnss-offline-prep.md`](wireless-gnss-offline-prep.md)、[`baseband.md`](baseband.md)、[`baseband-offline-prep.md`](baseband-offline-prep.md)、[`fingerprint-offline-prep.md`](fingerprint-offline-prep.md)：各子系统审计、离线准备与当前风险（0029 已合入 phonewave-main，P1 见 baseband-offline-prep）。
6. [`v74.md`](v74.md) 与 [`external-usb-root.md`](external-usb-root.md)：v7.4 迁移、镜像构建与 extroot 线演进（Part 3 / §10 为历史节点）；后续 v3–v5 诊断链路见对应 `extroot-v*-build.md`。
7. [`phonewave-offline-check.md`](phonewave-offline-check.md) 与 [`slot-switcher.md`](slot-switcher.md)：用户态补丁 `0003`/`0019`/`0021`/`0024`–`0029` 的离线应用与测试证据；slot-switcher M82 极早期诊断镜像（待真机 dry-run）。
8. [`offline-validation.md`](offline-validation.md)、[`patch-hygiene.md`](patch-hygiene.md)、[`slot-switcher-incident-analysis.md`](slot-switcher-incident-analysis.md)、[`upstream-pr-plan.md`](upstream-pr-plan.md)：历史验证快照、M70 事故分析与上游提交计划（需要追溯时再看）。

## 2026-12-29 外部项目版本引用同步记录（M105）

本次只同步外部项目版本引用（docs only），不改写历史快照与证据：

- **当前基线标注**：`fastcharge.md`、`upstream-pr-plan.md`、`audio.md`、`hardware.md`、`wireless.md`、`phonewave-offline-check.md`、`offline-validation.md`、`charging-camera-offline-prep.md` 补充 v7.3→v7.4 基线说明/行文口径；`display.md` Part 1 标注 `7.3.10` 构建为历史基线证据。历史提交号、行号、哈希与 `7.3.10` 路径全部保留。
- **归档大纲**：`docs/archive/OUTLINE.md` 归档横幅注明 `perpetua/v7.3` 与 `denial-mobile-2026.12.20.zip` 示例为 2026-12-24 历史时点信息，当前基线 `perpetua/v7.4`（kernel `7.4.0`），官方下载以 `manual.denialwm.org` 当前发布为准。
- **官方镜像示例**：`audio.md` 中“当前官方 userdata.img”改为明确指向 `denial-mobile-2026.12.20` 审计快照。

## 2026-12-29 M98 规范化整理记录

本次只做索引与口径规范化，保留全部技术细节、命令与哈希：

- **索引**：新增 `extroot-v3-build.md`、`extroot-v4-build.md`、`extroot-v5-build.md` 条目；修正 `baseband.md`、`fingerprint-offline.md`、`panel-universal.md`（补日期行）等日期/状态；`slot-switcher.md` 更新到 M82；`external-usb-root.md` 标明 §10/v2 为历史节点；补充 `rootfs/extroot-udev/README.md` 指引。
- **P0 口径**：`hardware.md` Part 5 §5 与 `charging-camera-offline-prep.md` 的 LSC 公式待办改为“已修正为 MSB-first”；`fingerprint-offline.md` 与 `hardware.md` §3.5/§4.5 的 worker 选择改为已定论 `uff`（`goodix` 需不存在的 `tee-fp`，见 `fingerprint-offline-prep.md`）；`baseband.md` Part 3 标明 `0029` 已合入 phonewave-main `infiniti-main`（`8b505d8`/`392bb92`）与 P1/P2 风险以 `baseband-offline-prep.md` 为准；`display-color-hdr-offline.md` 标明 `0031-dpu` 已在 v3 真机验证仍花屏、当前问题见 `extroot-v6-bringup.md`；`v74.md` Part 3 标明历史快照并指向 v6 链路；`external-usb-root.md` 标明 v2 历史节点。
- **时效横幅/历史标记**：`extroot-v3/v4/v5-build.md`、`slot-switcher-incident-analysis.md`、`patch-hygiene.md` 统一加历史快照标注；`audio.md` 加时效说明指向 `0033a`/`0033b`、`audio-voice-offline-prep.md` 与 v6 `audio-codec`/USBSS 现状；`display.md` 修正“当前最新镜像见 `offline-validation.md`”的误导表述。
- **未做（保留待后续）**：重复段落/哈希表合并、`patches/README.md` 0031 撞号与登记 `0035` 等 out-of-scope 事项；按 M96 建议保留各构建笔记独立文件与完整证据。

## 本次整理合并记录

| 原文件 | 合并到 |
| --- | --- |
| `display-refresh-rate-audit.md` | [`display.md`](display.md) Part 5（同时把 M40 修订落到 Part 2/3/4：compensation 末尾包与 DT/完整运行时一致、不要删除；`0x40`/`0x20` 是 msg.flags 不是 wait；`adfr-min-fps-5` 保持现状；HS/LP 发送方式待真机） |
| `audio-offline.md` | [`audio.md`](audio.md) Part 3 |
| `charging-design.md`、`wireless-charge-tool.md` | [`fastcharge.md`](fastcharge.md) Part 2、Part 3 |
| `wifi-hotspot.md` | [`wireless.md`](wireless.md) Part 2 |
| `baseband-script-audit.md`、`dmail-ims-vonr.md` | [`baseband.md`](baseband.md) Part 2、Part 3 |
| `camera-lsc.md` | [`hardware.md`](hardware.md) Part 5（同时修正 Part 3 示例中的 LSB-first 公式为 MSB-first，并更新 §3/§7 的 EEPROM 状态） |
| `phonewave-offline-patches.md`、`phonewave-main-migration.md` | [`phonewave-offline-check.md`](phonewave-offline-check.md) Part 2、Part 3（`phonewave-main-migration.md` 保留重定向） |
| `v74-migration.md`、`v74-build.md`、`v74-display-regression.md` | [`v74.md`](v74.md) Part 1、Part 2、Part 3（`v74-migration.md` 保留重定向） |

合并时仅移除各原文件顶部的重复标题层级、智能体工作日志式脚手架（如 `--- END READY-TO-COMMIT CONTENT ---`）以及被后续修订明确取代的错误表述；所有独特技术事实、命令、偏移/数值、哈希、日期与未决问题均保留在合并后的对应 Part 中。
