# extroot v6 真机 bringup：msm_drm 绑定、Denial OOBE 与当前进度（2026-12-29）

最后更新：2026-12-29

范围：仅文档记录，未接触真机/SSD、未刷写、未 push；证据来自用户 2026-12-29 真机测试与
`Project/.summary/PLK110-denial/logs-b-v6/` 下的日志（`live.log`、`early-kmsg.log`、
`journal-follow.log`、`status.log`、`udev-probe.log`、`heartbeat.log`）。构建来源见
`notes/extroot-v6-build.md` 与 `patches/0039-disable-mdss-dp0-drm-bind.patch`。

**摘要**

- 2026-12-29 首次在真机上用 v6-nodp 内核 + 自定义 udev probe rootfs 进入 Denial
  OOBE/桌面并可用：完成 first-user（建用户 `aska`、加密、启动会话），触摸、Wi-Fi、
  LTE/5G/VoLTE 数据与大部分传感器正常。
- 关键进展：禁用 `mdss_dp0`（`0039`）后 `msm_drm` component master 绑定 DSI+DPU，
  `[drm] Initialized msm 1.13.0` 与 `msmdrmfb` 出现，`/dev/dri/card0`、`renderD128`
  可用，Denial 合成器成功接管 DSI-1。
- 自定义 udev probe rootfs：mask `systemd-udev-trigger.service`，改由
  `/usr/local/sbin/extroot-udev-probe.sh` 逐项触发平台设备，跳过 `audio-codec`
  （M86 已知触发挂起）；完整 probe 约 120 s 完成后 `graphical.target` 可达。
- 剩余主要问题：画面颜色映射仅紫/黑/绿（灰度正常）；开机动画起始花屏、播放完停在末帧，
  单按电源键灭屏再亮后正常绘制并进入 OOBE；刷新率列表可读到 60–144 Hz 但缺 165 Hz；
  `audio-codec` udev trigger 仍不可用（M86 结论：WCD9395 codec 触发 USBSS USB-C 开关
  重路由，疑似断开 USB SSD 根）；正常 `systemd-udev-trigger` coldplug 仍不可用；DP0
  禁用是临时工作区（workaround）。

## 1. 镜像、rootfs 与输入

| 项目 | 值 / 证据 |
| --- | --- |
| 内核镜像 | `boot-debug-extroot-v6-nodp.img`，100,663,296 B，SHA-256 `6a002fc3bd2c93b7d82f535bce685e98f076571a037d8d648e300a14f91fa211`（`notes/extroot-v6-build.md` §4） |
| init_boot | `init_boot-extroot-earlylog.img`，8,388,608 B，SHA-256 `fb1f9af7921ccf6030f81fe6f80d437e97930eb28b6635afe63c320c14d991e4`（`notes/extroot-early-logging.md` §4） |
| 内核提交 / 横幅 | `24acf19e0644c9e0d1dae5b83b81aa8f637e4260`（v5d `f58332f47` + `&mdss_dp0 status="disabled"`）；`Linux version 7.4.0 (AskaEth@perpetua) ... #1 SMP PREEMPT_DYNAMIC Tue Dec 29 07:53:29 UTC 2026` |
| 补丁 | `patches/0039-disable-mdss-dp0-drm-bind.patch`（`&mdss_dp0` 由 `okay` 改为 `disabled`） |
| rootfs 自定义 | 屏蔽 `systemd-udev-trigger.service`；`/usr/local/sbin/extroot-udev-probe.sh` 按平台设备顺序逐个触发 uevent 并跳过 `audio-codec`（status 中进程为 `/bin/sh /usr/local/sbin/extroot-udev-probe.sh`） |
| 根文件系统 | 外置 USB SSD `denial` 分区（`/dev/sdg4`）；日志确认 2.9 s 找到、3.2 s 只读挂载并 remount rw，14.9 s 由 `phone-init` 启动 systemd |

## 2. 启动链路与 udev probe 结果

- 普通 `systemd-udev-trigger` coldplug 在触发 `audio-codec` 时挂起（M84/M85/M86 记录：
  屏蔽 trigger 后系统不再冻结，但 DRM/Denial 未加载；M86 定位见 §4.4）。本次 rootfs
  继续屏蔽 `systemd-udev-trigger.service`，由 `extroot-udev-probe.sh` 主动枚举。
- `udev-probe.log` 证据：`FULL PROBE START uptime=22.05` → `SKIP_P audio-codec (known hang)`
  → `PLATFORM DONE uptime=84.63` → `ALL PROBE DONE uptime=120.33`（另一次运行
  `FULL PROBE START uptime=22.02` / `ALL PROBE DONE uptime=120.08`；两次运行分别约 187/185
  个 `BEFORE_P` 平台设备与 33 个 `BEFORE_S` 子系统/设备检查）。probe 完成后 systemd
  `graphical.target` 可达并启动 Denial。
- 本次启动 `devices_deferred` 不再出现 `9ad2000.displayport-controller`（仅剩
  `111b8000.tn`、`aux_bridge.aux_bridge.0`、`3-000e` `wcd939x-usbss`、
  `pmic_glink.altmode.0` 等）；`msm_drm` 不再等待 DP 组件。

## 3. 已验证的硬件 / 功能（2026-12-29 真机）

### 3.1 显示 / DRM

- 面板识别：`panel-oneplus-infiniti-aa601 9ac0000.dsi.0: panel model: AD296`。
- DRM 绑定与设备节点：
  - `msm_dpu 9801000.display-controller: bound 9ac0000.dsi (ops dsi_ops)`、`bound 3d00000.gpu`、
    `bound 3d37000.gmu`；
  - `[drm] Initialized msm 1.13.0 for 9801000.display-controller on minor 0`；
  - `msm_dpu 9801000.display-controller: [drm] fb0: msmdrmfb frame buffer device`；
  - `/dev/dri/card0`、`renderD128` 出现，`/sys/class/drm` 含 `card0-DSI-1`、
    `card0-Writeback-1`。
- 扫描格式与 DSC（0037-02 调试日志保留）：Denial 输出使用 `XR30` Linear `1272x2772`
  （overlay 为 `AR24` Linear，早期 fbdev 为 `XR24` Linear），`ubwc=0`、`multirect=0/0`；
  `dsi-mode: set 1272x2772 1272x2772@60 clock=499239 htotal=1326 vtotal=6275 dsc=1`；
  `dsi-dsc: params ... dsc=1.2 slice=636x22 count=2 bpp=16 bpc=10 chunk=636 native_420=0
  native_422=1 convert_rgb=0 block_pred=1 line_buf=11`。
- Denial 合成器进入：`DRM connector added DSI-1`、`connected KMS output DSI-1 ... width=1272
  height=2772 refresh_millihz=60000`；Vulkan 使用 `Adreno (TM) 840`；输出模式
  `1272x2772@60` 持续提交/绘制（阶段日志无 DRM/DPU 报错）。

### 3.2 Denial OOBE 与会话

- `phonewave-system/first-user aska Aska 17110 zh Asia/Shanghai` 执行成功，创建用户
  `aska`（uid 1000），随后 `first-user --encrypt`、`first-user --start`，`denial.service`
  重启后用户会话进入 `Denial graphical session` / `Current graphical user session`。
- 会话中启动 `settings`、`sensors` 等 Denial 应用，Wayland 客户端连接、XWayland、
  `deniald` 渲染与触摸投递正常；用户确认 OOBE 可进入并可操作。
- 电源键：用户确认开机动画停在末帧时单按电源键灭屏、再亮屏后画面正常重绘并进入 Denial
  OOBE；日志结尾 `deniald` 发出 poweroff（08:51:38）并正常结束会话。

### 3.3 触摸 / 按键

- 用户确认触摸正常；日志见 `synaptics_tcm_touch` 作为 libinput 输入设备加入
  （`event3`），`Touch sampling audit` 持续输出（p50 约 4.1 ms），Denial 应用交互正常。
  电源键、音量键设备在 libinput 注册（`pmic_pwrkey`/`pmic_resin`/
  `gpio-keys`）；电源键灭屏/亮屏行为已由用户实测。

### 3.4 无线 / 基带 / 传感器

- Wi-Fi：用户确认正常；日志见 `ath12k_wifi7_pci 0000:01:00.0` 固件加载、`wlan0` /
  `p2p-dev-wlp1s0` 设备创建、`wpa_supplicant` 运行、Droidloom Wi-Fi 服务包加载。
- LTE/5G/VoLTE 数据：用户确认正常；日志见 modem 启动（`remoteproc1: powering up modem`
  → `remote processor modem is now up`）、`rmnet_ipa0`/`rmnet_ims0`/`rmnet_data0` 网络设备、
  `droidloom` Wi-Fi/IMS 相关包与 `com.android.imsserviceentitlement` 加载成功，系统时间经
  NTP 同步。
- 传感器：用户确认大部分传感器正常；日志见主系统 `deniald::system_sensor: claimed a
  system sensor sensor="orientation" service="steinerd"`，`hexagonrpcd` 传感器服务随
  systemd 启动；Droidloom 容器侧有部分 Android HAL（sensors/wifi 等）不在 VINTF 的告警，
  主系统传感器以用户实测为准。
- 音频：本次 probe 跳过 `audio-codec`，未验证音频；`callaudio` 启动时报告缺少带
  `Voice Call` UCM verb 的声卡。

### 3.5 刷新率

- 用户实测 Denial 显示设置可读到 60–144 Hz，165 Hz 缺失；日志侧本次只捕获到默认
  `1272x2772@60` 的 modeset（`refresh_millihz=60000`），尚未有 `modetest`/sysfs 完整模式表
  证据。

## 4. 剩余问题与根因线索

### 4.1 颜色映射异常（当前最主要显示问题）

- 用户观察：画面颜色映射只剩紫/黑/绿三种，灰度图正常；不是此前 v3/v4 的彩色条纹/花屏，
  而是进入 Denial 后可辨认 UI、但颜色通道映射错误。m92 用户补充：红色基色似乎完全缺失
  （只见绿、紫/绿蓝与黑/灰度），可作为后续 8-bit/4:4:4 与 DSC 4:2:2 位序 A/B 的线索。
- 日志侧：Denial 扫描输出为 `XR30` Linear（10-bit RGB，`src_format=0x000276ff`），
  overlay 为 `AR24` Linear；DSI DSC 仍为 `native_422=1 bpc=10`（`convert_rgb=0`）。
  日志无 DPU/DSI 错误或 frame timeout。
- 关联历史：v3（禁 10-bit UBWC）与 v4（全 RGB 强制 LINEAR + 0037-02）真机仍花屏；v6
  保持 0037-01/0037-02 与 0038-v5d（禁 multirect）不变，仅禁 `mdss_dp0` 后 DRM 绑定成功，
  画面变为紫/黑/绿映射。灰度正常提示可能与 RGB 通道位序/10-bit 打包、DSC 4:2:2 色度
  转换或 DPU 扫描格式配置相关，但尚未定位根因，需要进一步实验确认。

### 4.2 开机动画花屏与停在末帧

- 用户观察：开机动画起始画面花屏；动画播放结束后停在最后一帧不再推进；单按电源键灭屏再
  亮屏后正常重绘并进入 Denial OOBE。
- 日志背景：`simplefb` 注册 `a8r8g8b8 1272x2772x32`（0.27 s），AD296 probe 0.38 s，
  `msmdrmfb` 0.45 s；`boot-animation` 在进入 Denial 前经 fbdev 绘制（见
  `notes/boot-animation-transition.md`）。动画停在末帧与首次 compositor modeset / 交接
  相关，具体根因待补日志（boot-animation/fbdev 交接、首次 atomic commit）。

### 4.3 缺失 165 Hz 模式

- 用户实测设置中只有 60–144 Hz；内核 `0022` 已实现 165 Hz 切换规则，但当前模式表/面板
  时序未暴露 165 Hz 模式。需在真机用 `modetest` / `/sys/class/drm/card0-DSI-1/modes`
  确认模式列表，并核对 AD296 165 Hz timing 与 panel `num_timings` 配置。
- **M89 只读根因（2026-12-29）**：不是 Denial 过滤。`panel-oneplus-infiniti-aa601.c:62-75`
  的 `AA601_MODE(165,2796)` 算出 `vsync_start=2752 < vdisplay=2772`，
  `drm_mode_validate_basic()`（`drm_modes.c:1672-1676`）返回 `MODE_V_ILLEGAL`，
  probe helper 因此剪掉该模式，connector 只剩 60/90/120/144。修复方向 =
  应用 `0031-panel` 并修正 165 模式 vsync 到 24 行 vblank 内（例如
  `vsync_start=2774, vsync_end=2776`）；预期 `/modes` 出现 1272x2772@165，
  `90/120` 无 modeset 切换、`144<->165` 走 compensation，`60<->144/165` 仍需完整 modeset。

### 4.4 `audio-codec` udev trigger 挂起（M86 结论）

- M86 只读 root-cause survey 结论：触发 `platform` 设备 `audio-codec` 会加载
  `snd_soc_wcd939x`（`qcom,wcd9395-codec` modalias）并探测 WCD9395 codec，注册 codec
  typec mux/switch、操作 reset GPIO 并完成 component master 注册；这使此前 deferred 的
  `wcd939x-usbss`（`3-000e`）重新 probe，其 `wcd939x_usbss_set` 会先清空 USB-C 开关
  （`SWITCH_SETTINGS_ENABLE=0x80` 关闭含 DNL/DPR D+/D- 的开关）再重建。外置 SSD 根
  （RTL9210B，`usb1-1` / `/dev/sdg4`）走 USB-C 高速数据线，SSD 被断开导致所有落盘日志
  停止（不是内核死锁/panic）。
- M91 复核（2026-12-29，对照 logs-b-m90/m91/m92 与内核源码）：最后一条 probe 行是
  `BEFORE_P audio-codec`，随后 SSD 日志全部停止；跳过 `audio-codec` 后 `3-000e wcd939x-usbss`
  保持 deferred、`/dev/sdg4` 存活并到达 `graphical.target`/Denial。源码链路：
  `wcd939x_probe`（`sound/soc/codecs/wcd939x.c`）注册 typec mux/switch 并复位共享 WCD9395，
  deferred `wcd939x-usbss` 随后清空 USB-C 开关（含 DNL/DPR D+/D-）并重配 DN/DP；
  仅 `snd-soc-wcd939x` 平台模块是触发源。
- 现状：本次 rootfs 的 probe 脚本跳过 `audio-codec`（`SKIP_P audio-codec (known hang)`），
  `wcd939x-usbss` 保持 deferred，SSD 根稳定，Denial 成功启动；代价是音频未启用。
- 待办：用串口/pstore 或无盘日志复现确认；长期需在保持 USB-C SSD 根在线的前提下安全
  probe/隔离 WCD9395 USBSS（M86 建议 workaround：在 USB-C 根模式下跳过 audio-codec
  uevent 或黑名单 `snd-soc-wcd939x`（+ `snd-soc-wcd939x-sdw`）；仅禁用 USBSS 不保证，
  因为 `wcd939x_reset` 仍会复位 WCD9395），之后再恢复音频适配。

### 4.5 正常 `systemd-udev-trigger` coldplug 仍不可用

- 直接使用标准 coldplug 会触发 §4.4 的 `audio-codec` 挂起；仅 mask trigger（M85）虽使
  系统保持运行，但 DRM/Denial 未加载。当前依赖自定义 `extroot-udev-probe.sh`（约 120 s）
  完成设备枚举。后续需在修复 audio-codec/USBSS 根因后恢复标准 udev coldplug，或把 probe
  脚本/product 化并缩短耗时。

### 4.6 DP0 禁用 workaround 与后续恢复

- 补丁 `0039` 把 `&mdss_dp0` 设为 `disabled`，使 `msm_drm` 不再等待 deferred 的
  `9ad2000.displayport-controller`/`aux_bridge`，从而绑定 DSI+DPU；副作用是 DisplayPort
  与 DP 音频不可用（板级 `dp-dai-link` 仍引用该 sound-dai）。
- 这是临时诊断/推进用 workaround；后续应研究 DP 组件 deferred 依赖（aux_bridge 无法
  获取 drm_bridge 的原因）并恢复 `mdss_dp0`/DP 功能，或在正式方案中安全延迟/隔离 DP。

## 5. 下一步优先级

1. **颜色映射**：围绕 XR30/XR24 Linear + DSC native 4:2:2 bpc=10 做 A/B（如强制 8-bit
   XR24 scanout、对比 DSC 4:2:2 与 RGB 4:4:4、检查 DPU CSC/格式位序），采集
   `/sys/kernel/debug/dri/0/{state,kms}` 与 Denial 合成器日志，定位紫/黑/绿映射根因。
2. **开机动画交接**：采集 boot-animation/fbdev 到 `msmdrmfb` 首次 modeset 的日志，验证
   花屏与停在末帧是否与首次 prepare/上电或 fbdev pitch/格式交接相关（参考
   `notes/boot-animation-transition.md`、`notes/display-community-survey-2.md`）。
3. **165 Hz 模式**：真机导出 DSI-1 mode list，核对 AD296 timing 表与 panel 驱动暴露的
   模式，补齐 165 Hz。
4. **audio-codec / USBSS**：按 §4.4 用串口或 tmpfs 日志确认 USB-C 开关重置与 SSD 断开，
   设计不依赖跳过 audio-codec 的长期方案；恢复后验证 audio 拓扑/UCM。
5. **恢复标准 udev / DP**：在根因修复后恢复 `systemd-udev-trigger` coldplug；研究
   `aux_bridge`/`mdss_dp0` deferred 依赖，撤销或正式化 `0039`。
6. **回归清单**：在干净启动下复核触摸、按键、Wi-Fi、LTE/5G/VoLTE、传感器与 OOBE 流程，
   并记录日志位置。

## 6. 证据与关联笔记

- 日志：`Project/.summary/PLK110-denial/logs-b-v6/udev-probe.log`（probe 进度与跳过
  audio-codec）、`status.log`（`/dev/dri`、card0、deferred、udev probe 进程、Denial 会话）、
  `live.log`（0 s 起完整内核日志含 DRM/DSI/DSC/AD296 与 USB SSD 枚举）、
  `journal-follow.log`（OOBE/first-user、Denial 会话、NetworkManager/modem/触摸、
  poweroff）、`early-kmsg.log` 与 `heartbeat.log`。
- 构建与补丁：`notes/extroot-v6-build.md`、`patches/0039-disable-mdss-dp0-drm-bind.patch`、
  `notes/extroot-early-logging.md`。
- 相关背景：`notes/display-color-hdr-offline.md`、`notes/boot-animation-transition.md`、
  `notes/display-community-survey-2.md`、`notes/audio.md`、
  `notes/external-usb-root.md`。
- 本次文档更新未接触或修改设备、SSD、槽位与任何私有数据。
