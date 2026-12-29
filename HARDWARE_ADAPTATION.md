# OnePlus 15 (PLK110) — 100% 全硬件 / 全模块适配流程与进度

## 状态一览（2026-12-29）

- [x] 启动与 AD296 显示：debug 镜像经官方 `init_boot` rescue 路径真机启动，AD296 点亮/显示正常（0013–0015）
- [x] Denial 首次启动与 OOBE（extroot）：2026-12-29 使用 v6-nodp 内核（`boot-debug-extroot-v6-nodp.img`，`0039` 禁用 `mdss_dp0`）+ `init_boot-extroot-earlylog.img` + 自定义 udev probe rootfs（外置 USB SSD 根）首次进入 Denial OOBE/桌面并可用（`/dev/dri/card0`、`msmdrmfb`、触摸/电源键、Wi-Fi、LTE/5G/VoLTE 数据、大部分传感器正常）；详见 `notes/extroot-v6-bringup.md`
- [x] 双槽共存（2026-12-29 已验证）：槽 A 保留 Android（crDroid 13.2 / Android 17），槽 B 为 Denial extroot 启动链（`boot_b` v6-nodp + `init_boot_b` `init_boot-extroot-earlylog.img` + 匹配的 `dtbo_b`/`vendor_boot_b` + `vbmeta_b` `flags=3` + 外置 USB SSD `PARTNAME=denial` 根），两槽均可启动；切换活动槽 `fastboot --set-active a`/`b` 与 TWRP `recovery_a` 已真机验证，自定义 `recovery_b` 切槽镜像尚不可用（M100 LZ4 修复进行中）；Android `userdata` 仍在内部存储。该 extroot 布局不改手机 GPT，社区内部 GPT 双系统仍未验证；权威说明见 `docs/FLASHING.md` §1.2/§2.5
- [ ] 完整 Denial 官方安装流程：官方安装屏/写入 `userdata` 或独立 `denial` 分区/锁屏尚未按官方流程验证（当前启动使用外置 SSD extroot 根）
- [ ] 显示运行时：面板运行时识别（0020）与刷新率规则（0022）已合入历史 v7.3 分支 HEAD `55c180ba5`（v7.4 迁移见 `notes/v74.md`）；2026-12-29 v6 真机确认 AD296 识别、DRM/card0 与默认 60 Hz 输出，Denial 显示设置可读到 60–144 Hz（165 Hz 缺失）；颜色映射仅紫/黑/绿（灰度正常）、开机动画起始花屏并停在末帧（单按电源键灭屏再亮后正常绘制进入 OOBE），待修复
- [ ] AOD / HBM / gamma / loading-effect / UIR / PWM mode2：内核已接部分控制，实际显示与真实 gamma 校准数据待真机/原厂数据
- [x] 触摸 / 按键（v6 复核）：2026-12-29 v6 真机触摸正常（日志 `synaptics_tcm_touch` 与 touch sampling audit），电源键灭屏/亮屏可用；振动既有记录可用；IR 发射与霍尔未验证
- [ ] 无线：WCN7860 PMU PDC（0017a）已合入；蓝牙 UART18 已核实，0017b 否决不应用；2026-12-29 v6 真机 Wi-Fi 正常（用户实测 + 日志 `ath12k_wifi7_pci`/`wlan0`/`wpa_supplicant`）；蓝牙/NFC 待真机
- [ ] 音频：0018 内核链路就绪；topology/UCM 未打包，voice profile（原厂 ACDB）缺失，通话路由未通；2026-12-29 为绕开 `audio-codec` udev trigger 挂起（M86：WCD9395 codec 触发 `wcd939x-usbss` 重置 USB-C 开关，疑似断开 USB SSD 根）在自定义 probe 中跳过 `audio-codec`，音频当前未启用/未验证
- [ ] 摄像头：0019 braun profile/role 就绪；四摄出流、对焦与色彩标定待真机，标定值不入库
- [ ] 基带：dmail 配置与 feature map 已补；2026-12-29 v6 真机用户确认 LTE/5G/VoLTE 数据正常（日志 modem up、`rmnet_ipa0`/`rmnet_ims0`/`rmnet_data0`）；通话音频与 GNSS 缺口仍在，短信/通话待真机
- [ ] 指纹：内核电源/复位/中断节点齐全；用户态 `sensor.conf`、签名 TA、gatekeeper 缺失
- [ ] 充电：PD 9 V/2 A、Qi、旁路/限充/OTG 已支持；SuperVOOC、PPS、UFCS、AirVOOC 等需固件协议与真机
- [ ] USB gadget 预设（0025）与校色工具（0024）：补丁已生成并静态验证，预设默认不启动，待 phonewave 应用/真机
- [ ] 离线验证与上游 PR：devices/check 在 `082c5e5fb` 通过；镜像静态/AVB 校验通过；上游 PR 待提交（见 `notes/upstream-pr-plan.md`）

本文档用于跟踪 OnePlus 15（PLK110，SM8850 / kaanapali / infiniti）在 **Denial Mobile（Linux Perpetua + Phonewave + 官方 init_boot 安装器）** 上的全硬件适配进度。

> 状态只按“有真机证据”更新；仅编译通过或配置存在不算完成。

最后更新：2026-12-29

## 0. 完成定义（Definition of Done）

一个硬件模块标记为 ✅，需要同时满足：

1. 内核/设备树必要驱动已编译进内核或模块，启动日志无对应 probe 错误。
2. 设备节点、sysfs、总线或用户态服务可见并可被 Denial / Phonewave 正常识别。
3. 真实功能测试通过（含输入输出、热插拔/重连等基本场景）。
4. 休眠/唤醒（s2idle）后功能保持可用，或已记录明确的例外。
5. 记录验证命令、结果、日志位置和已知限制；不把私有固件、设备备份或设备专属数据提交到公开仓库。

全机型 100% 适配完成还需满足：以上所有模块通过、无阻塞启动的回归问题、系统可正常升级/回滚、公开文档与实际状态一致。

状态图例：

- ✅ 真机已验证通过
- 🟡 代码/配置已准备好，等待真机验证
- ⚠️ 部分可用或有已知限制
- ⬜ 尚未开始或尚未验证
- ❌ 当前不可用

## 1. 当前总体进度

| 项目 | 状态 | 说明 |
| --- | --- | --- |
| 只读调研与恢复准备 | ✅ | 已确认 PLK110 分区、slot、设备树和关键差异；备份 boot chain / modem / bluetooth / persist / modemst 等并校验 |
| 内核与设备树构建 | 🟡 | 当前基线：Linux Perpetua `7.4.0`（2026-12-27 补丁迁至 `perpetua/v7.4`，见 `notes/v74.md` Part 1；补丁索引到 `0039` 见 `patches/README.md`）。v6-nodp extroot debug 构建在 v7.4 `96936b752` 之上依次叠加 `0030`（extroot host DTB）、`0031-dpu`、`0037-01`/`0037-02`（临时诊断）、`0038-v5d`（`qcom,dpu-disable-multirect`）、`0039`（禁用 `mdss_dp0`，提交 `24acf19e0`），内核横幅 `7.4.0 #1`（2026-12-29 真机验证，见 `notes/extroot-v6-build.md`、`notes/extroot-v6-bringup.md`）。历史 v7.3 分支：`7.3.10`，本地 `plk110` 在 `e82798fd6`（`0001`–`0015`）之上合入 `0017a`、`0018`、`0020`、`0022`（HEAD `55c180ba5`）；`0017b` 经 Android 运行时证据否决；`devices/check` 在 `082c5e5fb` 全部 ok（含 `panel-name-string`、dt-schema 无新增 finding）；checkpatch `0017a`/`0018`/`0022` 0/0，`0020` 0 errors/1 warning（binding 应拆分） |
| boot.img 打包与静态校验 | 🟡 | 已验证（真机）：2026-12-29 `boot-debug-extroot-v6-nodp.img`（SHA-256 `6a002fc3…`）+ `init_boot-extroot-earlylog.img`（`fb1f9af7…`）配自定义 udev probe rootfs 进入 Denial OOBE（见下方“当前产物”行）。非 extroot 0.2.0 daily/debug 镜像正在构建、release 0.2.0 待发布；2026-12-27 正常 v7.4 `boot-daily.img`（`1d93e85d…`）/`boot-debug.img`（`c535ecca…`）已构建并静态校验、未真机验证（`notes/v74.md` Part 2）；2026-12-25 含 0022 的 `1562eb59…`/`25844528…` 及更早的 `b653fdbb…`/`4ed15b5f…`、`c3715a73…`/`4d050850…`、`82d36503…`/`7d69a08d…` 均为历史镜像、未刷入真机 |
| Denial 通用镜像 | ✅ | `denial-mobile-2026.12.20.zip` 校验并解压，含 `userdata.img`、`init_boot.img`、`flash.sh`；0.2.0 官方镜像待发布/确认 |
| Denial 首次启动与 OOBE | ⚠️ | 2026-12-29 v6-nodp 内核 + `init_boot-extroot-earlylog.img` + 自定义 udev probe rootfs（外置 USB SSD 根）首次进入 Denial OOBE/桌面并可用，完成 first-user（用户 `aska`/加密/启动会话）、Settings/Sensors 应用与触摸交互；颜色映射仅紫/黑/绿（灰度正常）、开机动画花屏并停在末帧（单按电源键灭屏再亮后正常绘制进入 OOBE）、165 Hz 缺失、DP0 禁用临时 workaround、`audio-codec` 被 probe 跳过（详见 `notes/extroot-v6-bringup.md`） |
| AD296 面板核心初始化 | ✅ | `0013`–`0015` 修复后已在真机验证正常点亮与显示：2026-12-25 刷入 debug `7.3.10 #10`（默认刷新率；同批 daily `#16` 仅构建、未单独真机验证）；2026-12-29 v6-nodp 真机再次确认 `panel model: AD296` 与 `msmdrmfb`/DSI-1 输出（默认 60 Hz，colors 映射仍有问题，见 `notes/extroot-v6-bringup.md`） |
| AD296 AOD / low-power / HBM / gamma / dynamic-float | 🟡 | 补丁 `0004` 已接入 AD296 的 lp1/nolp、aod high/low、ulp、HBM、gamma 占位与 dynamic-float 序列并编译通过；尚未真机验证 |
| AD296 剩余显示特性（loading-effect/UIR、ADFR、timing-switch-compensation） | 🟡 | 补丁 `0006` 已接入精确命令表与可选 sysfs 控制；`0022` 已按原厂规则实现刷新率切换（源/目标含 165 Hz 用目标 compensation，其余目标 timing-switch；`timing_switch_compensation` 保留为强制 compensation 调试覆盖，见 `notes/display.md` Part 4）；仍未删除 compensation 数组末尾多余的 `04 FF 5A A5 00`、仍追加 `adfr-min-fps-5`，发送模式（HS/LP、wait）待确认；尚未真机验证 |
| AD296 PWM mode2 / bigdc / gamma 校准数据 | ⬜ | PWM mode2、big-DC 及真实 gamma 校准数据尚未移植；gamma 当前仅为 DTBO 全零占位，不建议启用 |
| 面板运行时识别（AD296 / AA601 / AC180） | 🟡 | 补丁 `0020` 通过 fdt-handoff `*-string` 传递 `oneplus,panel-name` 运行时选择面板，DT model 改为 `OnePlus 15 (infiniti)`；AD296 保持已验证配置，AA601 数值不变，AC180 新增 1264x2780@120 Hz RGB DSC（无 AOD/低功耗/ULP）；AA601 与 AC180 尚未真机验证 |
| 首启诊断与构建脚本 | ✅ | `scripts/bringup-check.sh`、`docs/FLASHING.md`（附录 A 首次启动验证清单）、`docs/BUILDING.md`、`scripts/build-boot-local.sh` 已就绪并通过脚本语法/端到端静态验证 |
| 全硬件功能验证 | 🟡 | 已通过官方 `init_boot` rescue 路径真机启动并验证 AD296 显示；2026-12-29 v6-nodp + 自定义 udev probe rootfs 首次进入 Denial OOBE/桌面，真机验证触摸/电源键、Wi-Fi、LTE/5G/VoLTE 数据与大部分传感器（见 `notes/extroot-v6-bringup.md`）；显示颜色映射（紫/黑/绿，灰度正常）、开机动画花屏/停在末帧、165 Hz 缺失、audio-codec/USBSS 根断开与标准 udev coldplug 仍待修复 |
| 公开文档与仓库 | ✅ | 中英文 README、`docs/archive/OUTLINE.md`、补丁与本文档整理在 `AskaEth/plk110-denial`（远端只保留脱敏版本）；上游 `denialwm/linux-perpetua` 已有 `devices/infiniti`，设备已列入 denialwm Perpetua 设备列表（21 devices） |
| 离线验证与上游 PR | 🟡 | `notes/offline-validation.md`、`notes/phonewave-offline-check.md`、`notes/upstream-pr-plan.md` 已完成；`devices/check` 在 `082c5e5fb` 全部 ok，新镜像通过离线静态/AVB 校验；上游 PR 待提交 |
| USB gadget 预设与校色工具 | 🟡 | `patches/0024` phone-display-color（按面板选择 QDCM 生成 GC LUT）与 `patches/0025` phonewave USB gadget 预设（默认不启动）已生成并离线验证，尚未应用到 phonewave/真机 |

当前产物（单一权威摘要，2026-12-29；完整表见 `notes/extroot-v6-build.md` §4、`notes/extroot-early-logging.md` §4 与 `notes/v74.md` Part 2）：

- **已验证 extroot debug 镜像对（2026-12-29，真机进入 Denial OOBE）**：`boot-debug-extroot-v6-nodp.img` SHA-256 `6a002fc3bd2c93b7d82f535bce685e98f076571a037d8d648e300a14f91fa211`（内核 `7.4.0`，提交 `24acf19e0`，含 `0039` 禁用 `mdss_dp0`）+ `init_boot-extroot-earlylog.img` SHA-256 `fb1f9af7921ccf6030f81fe6f80d437e97930eb28b6635afe63c320c14d991e4` + 自定义 udev probe rootfs（外置 USB SSD 根，见 `notes/extroot-v6-bringup.md`、`rootfs/extroot-udev/README.md`）。
- **待发布**：release `0.2.0` 尚未发布；非 extroot（内部 `userdata`/`denial` 官方安装流程）的 daily/debug 0.2.0 镜像正在构建，产物名与哈希待发布时补录。extroot 早期 `init_boot-extroot.img`（`32e75747…`，v2–v5 共用）及 `boot-debug-extroot-v2.img`（`f1d84635…`）为历史变体。
- **历史未刷真机镜像**：2026-12-25 `boot-daily.img`（`1562eb59…`）/`boot-debug.img`（`25844528…`，kernel `7.3.10`）；2026-12-27 正常 v7.4 `boot-daily.img`（`1d93e85d…`）/`boot-debug.img`（`c535ecca…`）。

## 2. 全硬件 / 全模块清单

下表按模块列出当前上游/本地准备状态与验证目标。所有“待真机”项目必须在首次启动后有实际日志或功能证据。

### 2.1 启动链、系统基础与存储

| 模块 | 当前状态 | 待做 / 风险 | 验证目标 |
| --- | --- | --- | --- |
| 原厂 ABL / A/B 槽位 | ⚠️ | 官方单系统流程只在活动槽写 `boot`/`init_boot` 并保留另一槽 Android；2026-12-25 已用 debug 镜像通过 rescue 启动，未写 `userdata`。2026-12-29 已验证外置 SSD extroot 双槽共存（槽 A Android crDroid 13.2，槽 B Denial extroot，两槽均可启动；`fastboot --set-active a`/`b` 与 TWRP `recovery_a` 切槽已验证；`recovery_b` 切槽镜像尚不可用，见 `docs/FLASHING.md` §1.2/§2.5）；社区内部 GPT 双系统布局仍未在 PLK110 验证（见 `docs/DUALBOOT.md`） | `fastboot getvar current-slot`、两槽重启测试（extroot 双槽已通过） |
| FDT handoff（内置 DT） | 🟡 | PLK110 bootargs 为 `oplusboot.prjname=24831`，补丁已加入；`0020` 新增 `*-string` 把 `panel-name` 传入内置 DT；需确认启动后确实切换内置 DT 并输出 `panel model: ...` | `/proc/device-tree/model`、dmesg 中 handoff 记录 |
| `boot.img` / `init_boot.img` | 🟡 | 用 PLK110 stock boot 模板打包；debug 镜像已通过官方 `init_boot.img` 启动到 rescue shell（2026-12-25）；2026-12-29 v6-nodp extroot debug 镜像 + `init_boot-extroot-earlylog.img` 从外置 SSD 启动到 Denial OOBE（仅 extroot debug 路径，外置根），并作为槽 B（`boot_b`/`init_boot_b` + 匹配 `dtbo_b`/`vendor_boot_b`/`vbmeta_b`）与槽 A Android 组成已验证双槽共存（见 `docs/FLASHING.md` §1.2/§2.5）；daily 镜像与内部 `userdata`/`denial` 完整安装流程仍未验证 | 启动进入安装屏、`fastboot getvar denial-install` |
| 官方 `init_boot` 安装器 / rescue | 🟡 | 原厂无 `denial` 分区，官方安装器与 `flash.sh` 不会创建或调整分区表；早期 init 先尝试 `denial` 再尝试 `userdata`，`flash.sh` 检查 `partition-size:denial` 自动选择（存在则写 `denial` 保留 Android `userdata`，否则写 `userdata` 并清空 Android 数据）；安装屏不写分区表也不写另一槽。社区内部 GPT 双系统布局见 `docs/DUALBOOT.md`（未在 PLK110 验证）；已验证的外置 SSD extroot 双槽共存不走安装屏/`flash.sh` 写根（见 `docs/FLASHING.md` §1.2/§2.5）；rescue shell 与 Type-C ACM 串口已验证（2026-12-25） | 安装屏、卷键进 rescue、`fastboot oem restore boot` |
| 启动动画 / 显示交接 | 🟡 | AD296 面板默认刷新率真机显示已验证；2026-12-29 v6 真机：`simplefb`→`msmdrmfb` 交接后开机动画起始花屏、播放结束停在末帧，单按电源键灭屏再亮后正常重绘进入 Denial OOBE（见 `notes/extroot-v6-bringup.md`、`notes/boot-animation-transition.md`） | 启动动画无花屏/不卡末帧，Denial 启动后接管显示 |
| UFS 4.1 / 分区解析 / ext4 | 🟡 | 上游 `devices/infiniti` 已配置；2026-12-29 v6 extroot 真机从外置 USB SSD 的 `denial` 分区（`/dev/sdg4`）挂载 ext4 根`/`并读写（2.9 s 找到、3.2 s 只读挂载并 remount rw，见 `notes/extroot-v6-bringup.md`）；内部 UFS `userdata`/`denial` 根挂载仍未按官方流程验证 | 挂载 `/`、读写与 trim/健康检查（内部根另行验证） |
| RTC / 时钟保持 | 🟡 | 依赖 PMK8850 SDAM 偏移；需验证跨重启时间 | 重启前后时间一致性 |
| watchdog / panic / pstore / 日志 | 🟡 | ramoops 动态保留内存节点与 debugfs/日志配置已就绪；待真机验证 | panic 恢复、pstore 日志可读 |
| zram / swap / 内存 | 🟡 | Phonewave 提供 zram-swap 服务 | `zramctl`、内存压力测试 |
| Denial 更新与回滚 | 🟡 | 依赖 `phonewave-boot` 的 trial 与保留镜像 | 更新失败自动回滚、`restore boot` |

### 2.2 显示、图形与输入

| 模块 | 当前状态 | 待做 / 风险 | 验证目标 |
| --- | --- | --- | --- |
| 面板 AD296 P-3-A0020 核心点亮 | ✅ | `0013`–`0015` 修复后已在真机验证正常点亮与显示（2026-12-25，默认刷新率，debug `7.3.10 #10` 真机刷入；同批 daily `#16` 仅构建）；`0020`/`0022` 保持 AD296 的 DSC/时序/初始化数值不变（0022 仅改刷新率切换规则），新镜像待回归 | 开机亮屏、颜色/分辨率正确、无花屏 |
| 面板 AA601 / AC180 与运行时识别 | 🟡 | `0020` 按 bootloader 传入的 `oneplus,panel-name` 运行时选择 AD296/AA601/AC180，DT model 改为 `OnePlus 15 (infiniti)`；AA601 数值未变，AC180 新增 1264x2780@120 Hz RGB DSC（无 AOD/低功耗/ULP）；AA601/AC180 均未真机验证 | 在 AA601/AC180 上确认 `panel model:` 日志、点亮与显示 |
| DSI / DSC / 60–165 Hz | 🟡 | AD296 native 4:2:2 DSC 与默认刷新率已在真机正常显示；2026-12-29 v6 真机：日志确认 `dsi-mode: set 1272x2772@60` 与 DSC `native_422=1 bpc=10` 默认模式输出，Denial 显示设置可读到 60–144 Hz，165 Hz 缺失；`0022` 已按原厂规则实现切换（源/目标含 165 Hz 用目标 compensation，其余目标 timing-switch；见 `notes/display.md` Part 4）；遗留：165 Hz 模式暴露待查、compensation 数组末尾多余 `04 FF 5A A5 00`、切换后无条件追加 `adfr-min-fps-5`、HS/LP 发送模式待确认 | `modetest` 列出模式（含 165 Hz）、关键刷新率切换 |
| 背光与亮度 | 🟡 | 沿用现有 DCS 背光控制；需确认 AD296 亮度范围 | 亮度调节、最低/最高亮度 |
| HBM / DC 调光 / gamma / 色彩 | 🟡 | HBM、gamma 占位、dynamic-float（`0004`）与 loading-effect/UIR（`0006`）已接入；PWM/DC mode2、big-DC 与真实 gamma 校准数据待补；`0024` phone-display-color 可按面板选择 QDCM 生成 GC LUT（离线验证，未真机）；2026-12-29 v6 真机画面颜色映射仅紫/黑/绿（灰度正常），Denial 扫描输出为 `XR30` Linear + DSC `native_422=1 bpc=10`，根因待查（此前 v3/v4 禁 UBWC/强制 LINEAR 仍花屏），见 `notes/extroot-v6-bringup.md` | 颜色映射正确、各亮度与色彩模式验证 |
| AOD / 息屏显示 | 🟡 | AD296 lp1/nolp、aod high/low、ulp 序列已加入 `0004`；`0006` 增加可选 timing-switch-compensation/ADFR 控制，`0022` 将 compensation 纳入原厂切换规则（sysfs 保留为调试覆盖）；pwm-mode2 AOD 路径待补；AC180 不提供 AOD/低功耗；未真机验证 | 锁屏息屏、唤醒恢复 |
| HDR / 色彩管理 | ⬜ | 面板节点含 HDR 属性；Denial 合成器侧需验证 | HDR 内容与 EDID/10-bit 输出 |
| GPU Adreno 840 | 🟡 | 需要内核 GPU 驱动 + Mesa/turnip + GPU 固件（已准备 tail 固件） | `glxinfo`/`vulkaninfo`、渲染与 suspend |
| 视频硬件编解码 | 🟡 | 依赖 Venus/视频驱动与固件 | H.264/HEVC/VP9/AV1 解码与编码 |
| DisplayPort over USB-C | 🟡 | 依赖 USB-C/DP PHY 与面板/合成器；2026-12-29 v6-nodp 临时禁用 `mdss_dp0`（`0039`）以解除 `msm_drm` deferred 阻塞，DP/DP 音频当前不可用，后续需研究 `aux_bridge`/DP 依赖并恢复 | 外接显示器、MST dock、DP 恢复 |
| 触摸 Synaptics S3910 (SPI) | ✅ | `syna,s3910`，SPI19，240 Hz；`notes/hardware.md` Part 1 离线审查无需内核改动；phonewave `FEATURES.md` 记录 2026-12-13 真机 Touch、亮屏唤醒、双击唤醒可用；2026-12-29 v6 extroot 真机复核触摸正常（`synaptics_tcm_touch`、touch sampling audit，见 `notes/extroot-v6-bringup.md` §3.3） | 单点/多点、边缘、休眠唤醒 |
| 电源键 / 音量键 / 组合键 | ✅ | 电源=PMK8850 pwrkey，音量+=pon_resin，音量-=PMH0101 GPIO6，Plus=TLMM97 `KEY_PROG1`；无 alert slider；`FEATURES.md` 记录 2026-12-13 Keys 可用 | 按键事件、长按、恢复组合键 |
| 指纹（OPLUS UFF） | 🟡 | DT/驱动/电源节点齐全（`OPLUS_UFF_FP`）；缺用户态 `sensor.conf`、签名 TA、`denial/fingerprint.json`、gatekeeper/secure-storage；已确认 Goodix GUM 超声（见 `notes/fingerprint-offline.md`）；`FEATURES.md` 记录 partial | 录入、解锁、失败重试 |
| 振动 / 线性马达 | ✅ | PMIH0108 LRA + `qcom-spmi-haptics` + `hapticd`；`FEATURES.md` 记录 2026-12-14 Haptics 可用（vmax 1600 mV，LRA 7690 us） | 触感反馈与强度 |
| 手写笔 / 触控笔（若适用） | ⬜ | 手机端通常无此配件；保持上游行为 | 如使用需验证 |

### 2.3 音频

| 模块 | 当前状态 | 待做 / 风险 | 验证目标 |
| --- | --- | --- | --- |
| WCD939x 音频编解码器 | 🟡 | 上游配置与 DT 节点已有；补丁 `0018` 增加 WCD939x HPH 播放链路、MBHC 阈值、IN1/IN2 路由与 codec↔USBSS graph；2026-12-29 为绕开 `audio-codec` udev trigger 挂起（M86：WCD9395 codec 触发 `wcd939x-usbss` 重置 USB-C 开关，疑似断开 USB SSD 根）在自定义 probe 中跳过 `audio-codec`，音频未启用/未验证 | `aplay -l`、录音与耳机 |
| TFA9865 扬声器功放 | 🟡 | `SND_SOC_TFA9865`、两台功放（I2C 0x34/0x35，复位 GPIO 2/160）已配置；UCM 需设置 Top=Left/Bottom=Right，I2S 使用 SD0 还是 SD1 待真机确认，驱动无原厂 ACF/保护 | 立体声播放、音量、无破音 |
| AudioReach / UCM / 拓扑 | 🟡 | topology/UCM 草稿（`notes/audio.md`，m4+alsatplg 离线编译通过）尚未接入正式镜像；`0018` 补 DMIC/VA Capture 内核链路；仍需补 DMIC/USB-C 耳机 UCM 与打包 | PipeWire/ALSA 播放、录音 |
| 麦克风 / 降噪 | 🟡 | 补丁 `0018` 增加 AMIC routing、VA DMIC0..3 与 VA Capture 链路；AMIC3/4/5 与 DMIC0..3 的物理位置及增益待真机确认；降噪/回声消除依赖 DSP 与语音配置 | 通话/录音/回声消除 |
| 通话音路由（callaudio） | ⬜ | 缺少 `devices/infiniti/audio/voice.toml`、`OnePlus-15-voice.bin`（依赖原厂 ACDB，当前不在 vault）与 UCM `Voice Call` verb；听筒走顶部 TFA9865 还是 WCD939x EAR 未确认 | 主听筒/免提/耳机切换 |
| USB-C / DisplayPort 音频 | 🟡 | 内核 DAI link 已加（补丁 `0012`）；`0018` 补 USB-C 模拟耳机（HPH/MBHC/USBSS）路径；topology/UCM 草稿未打包，未真机验证 | 外接显示器/耳机音频路由验证 |

### 2.4 无线连接、USB 与基带

| 模块 | 当前状态 | 待做 / 风险 | 验证目标 |
| --- | --- | --- | --- |
| Wi-Fi WCN7860 (ath12k) | 🟡 | 固件已从 `modem` 分区 `image/peach` 提取并打包；补丁 `0017a` 已补 `wcn7860-pmu` 的 AOSS PDC S2J1 配置（HEAD 已含）；`board-2.bin` 缺失会回退通用 `board.bin`（来自 slot B `bdwlan.elf`），非按 board id；`qcom,no-dbs` 未设置；2026-12-29 v6 真机用户确认 Wi-Fi 正常（日志 `ath12k_wifi7_pci` 固件加载、`wlan0`/`wlp1s0`、`wpa_supplicant`、Droidloom Wi-Fi 包加载）；扫描/吞吐/休眠重连待复核 | 扫描、连接、2.4/5/6 GHz、吞吐、休眠重连 |
| Bluetooth WCN7860 (hci_qca) | 🟡 | 已核实主线 `&uart18` 正确：Android 运行时 Bluetooth HAL 打开 `/dev/ttyHS0` → `1994000`（SE18/uart18）；`0017b`（迁移到 SE20/`uart20`）不应应用；`0017a` PDC 已合入；tail 使用通用 `brhbtnv20.bin`，board id 特定 NVM 待确认；当前镜像未真机验证 | 扫描、配对、音频、休眠重连 |
| NFC NXP SN220T | 🟡 | stock 为 SN220T（`nxp-nci`，i2c21 0x28，GPIO 34/35/75）；`NFC_NXP_NCI_I2C=m` 与 `neard` 在镜像中；未在当前 mainline 镜像复核；stock `nxp,sn-vbat`/GPIO174 未建模 | 读卡、开关、nfcpy/服务测试 |
| GNSS / GPS | ❌ | OnePlus 15 上 dmail 的 LOC session 被 modem 以 `GeneralError` 拒绝；需 QMI LOC 适配，离线配置不能解决 | 冷/热启动定位 |
| IR 红外发射 | 🟡 | `LIRC` + `IR_SPI` + `ir-spi` 节点/引脚已齐，`notes/hardware.md` Part 1 未发现内核缺口；尚未在 infiniti 真机验证；L9B 3.2 V 供电、默认占空比/极性待确认 | 发射与接收设备验证 |
| USB Device / Host / OTG | 🟡 | DWC3 + QMP USB3/DP PHY；OTG 反向 5 V 由 `qcom_battmgr` 支持；需 runtime PM 验证 | ADB/SSH gadget、U 盘、键盘、DP |
| USB PD 固定 9 V / 旁路 / 限充 | ✅ | mainline `qcom_battmgr` 支持 PD 9 V/2 A、`charge_behaviour=inhibit-charge`、75/80% 限充与 OTG boost；`FEATURES.md` 记录 devices-4 真机可用；当前新镜像待复核 | `phone-charge HOST`、PD 档位、重插保持 |
| 快充协议（PD/QC 12 V、PPS、UFCS、SuperVOOC、AirVOOC） | ❌ | 需要 ADSP 固件握手、认证、温控闭环与真实充电器；主线未实现，`notes/fastcharge.md` 给出缺口与验证计划，`patches/0021` 提供只读诊断工具 `phone-charge` | 需固件 + 真机 |
| Modem X85（QRTR/QMI/MBIM） | 🟡 | `modem` 固件由手机自身分区提供；`dmail/device.toml` 与 `modem=dmail` 已加入 boot tail；2026-12-29 v6 真机日志确认 modem 启动（`remoteproc1: powering up modem` → `remote processor modem is now up`）、`rmnet_ipa0`/`rmnet_ims0`/`rmnet_data0` 设备，用户确认 LTE/5G/VoLTE 数据正常；驻网/信号/SIM PIN 细节待单独记录 | 驻网、信号、SIM PIN |
| 通话 / 短信 / 移动数据 | 🟡 | 基带用户态配置已补入 tail；2026-12-29 v6 真机用户确认 LTE/5G/VoLTE 数据正常（日志见 `rmnet_ipa0`/`rmnet_ims0`/`rmnet_data0` 与 `com.android.imsserviceentitlement` 加载）；主/被叫与短信待实测；通话音频仍缺 voice profile 与 `Voice Call` UCM（`callaudio` 报告无对应声卡） | 主/被叫、短信、上下行数据 |
| SIM / 双卡 / 区域配置 | ⬜ | 固件与运营商配置需按区域验证 | 双卡切换、各卡数据 |
| eSIM | ⬜ | eUICC/modem 侧与用户态服务验证 | 配置文件下载与启用 |
| NFC / 安全元件 / eSE | ⬜ | 视系统服务与固件而定 | 安全支付/读卡场景 |

### 2.5 传感器、电源与散热

| 模块 | 当前状态 | 待做 / 风险 | 验证目标 |
| --- | --- | --- | --- |
| 加速度计 / 陀螺仪 (lsm6dsv) | 🟡 | ADSP + `hexagonrpcd` + `steinerd`；2026-12-29 v6 真机用户确认大部分传感器正常（日志见 `deniald::system_sensor: claimed ... orientation service="steinerd"` 与 `hexagonrpcd` 启动）；逐项传感器与休眠/重启回归待补 | 数据上报、自动旋转、休眠 |
| 磁力计 (ak09919) | 🟡 | 同上 | 指南针/方向数据 |
| 距离 / 屏下色温 (tcs3760) | 🟡 | 同上；环境光由 `wise_rgb` 提供 | 贴近熄屏、亮度联动 |
| 环境光 | 🟡 | 依赖面板点亮后的 `wise_rgb` | 自动亮度响应 |
| Hall / 皮套 / 磁吸检测 | 🟡 | 主线仅以 GPIO98 上报 `SW_LID`，未适配 vendor `magcvr_mkh100a` 阈值检测；未单独验证 | 开合皮套事件 |
| 电池电量 / 健康 | 🟡 | `qcom_battmgr-bat`（`oplus,mms_gauge` / `virtual_gauge`）提供电量/健康/充电阈值；`FEATURES.md` 记录 devices-4 Battery 可用；当前新镜像待复核 | 电量、温度、充电状态 |
| 有线充电 / 旁路 / 限充 | ✅ | PD 固定 9 V/2 A、`charge_behaviour=inhibit-charge` 旁路、75/80% 限充、OTG boost 由 `qcom_battmgr` 支持；`FEATURES.md` 记录 devices-4 真机可用 | 各档位、旁路供电、限充 |
| SuperVOOC / SVOOC 120 W | ❌ | 主线仅按普通墙充 2 A 处理；缺 `oplus,adsp-voocphy` 握手、曲线、温控与认证 | 需驱动/固件与真机 |
| 无线充电 NU1669（Qi + 反向无线） | ✅ | `nu1669-charger` 支持 Qi BPP/EPP 接收与反向无线 `tx_enable`；`FEATURES.md` 记录 devices-19 真机可用；主线不加载厂商 `oplus,fw_data`，FOD/磁吸对齐未实现；当前新镜像待复核 | 无线充电功率与热管理 |
| 无线快充 AirVOOC / AirSVOOC 50 W | ❌ | 需 NU1669 CP、`match-q` 认证、FOD 与温控策略；主线未实现 | 需固件 + 真机 |
| 充电限流 / 温度保护 | 🟡 | 连接器双 NTC 4 档过温限流由 `qcom-battmgr-input` 支持；BCL `=m`，阈值沿用 bootloader，主线每路 2 级（stock 3 级），rootfs 挂载后才加载 | 过温/限流策略 |
| 机身温度 / 热管理 | 🟡 | 多路热敏 + 加权热传感器；热敏 ADC 模块在 rootfs 挂载后才加载，早启阶段仅有 PMIC 告警与 `pmic_glink` | 压力测试、降频策略 |
| 振动反馈驱动 | ✅ | PMIH0108 haptics + `hapticd`；`FEATURES.md` 记录 2026-12-14 Haptics 可用 | 强度、频率、锁屏反馈 |
| 深睡 / s2idle | 🟡 | 依赖各模块 runtime PM 与固件；`FEATURES.md` 记录当前 s2idle 挂起/CX/DDR 不收敛（独立问题），无线侧需在 D3cold 下验证恢复 | 熄屏待机功耗、唤醒成功率 |

### 2.6 摄像头

| 模块 | 当前状态 | 待做 / 风险 | 验证目标 |
| --- | --- | --- | --- |
| 主摄 Sony IMX906 | 🟡 | `VIDEO_IMX906` + CAMSS + braun；`0019` 补 braun sensor profile（增益编码）与 `main` role；核心 DTS/config 齐全；预览/对焦/色彩标定待真机 | 预览、拍照、对焦 |
| 超广角 OmniVision OV50D40 | 🟡 | `VIDEO_OV50D40`；`0019` 补 `role="ultrawide"`；profile 已有；待真机 | 预览、拍照 |
| 长焦 Samsung S5KJN5 | 🟡 | `VIDEO_S5KJN5`；`0019` 补 profile 与 `telephoto` role；DT 未给 `vddm`，驱动会用 dummy regulator 并打印警告（可忽略/待确认同轨）；待真机 | 3.5x 光变、对焦 |
| 前摄 Sony IMX709 | 🟡 | `VIDEO_IMX709`；`0019` 补 braun sensor profile；未加 role（face 由 DT `orientation = <0>` 判定）；待真机 | 预览、拍照、录像 |
| 对焦马达 AK7375 / DW9719 | 🟡 | 驱动已配置；braun `[focus]` travel/start 标定待真机测量 | 自动对焦 |
| 主摄 EEPROM AT24 | 🟡 | AT24 QSC 模组校准数据读取；`persist/camera` 出厂字段可作真机对焦/视场标定起点，设备专属数值不入公开仓库 | 模组信息/校准 |
| 闪光灯 / 手电筒 | 🟡 | `pmh0101-flash-led` / `spmi-flash-led`；主线 binding 每 LED 最多 2 通道，厂商 `led-2` 四通道组合灯无法表达 | 闪光灯、手电筒 |
| 相机用户态（braun） | 🟡 | Denial 使用 `braun` 相机栈（直接走 `qcom-camss` media graph），不使用 libcamera；`0019` 已补三颗后摄 profile/role，zoom/色彩/对焦/LSC 标定与四摄分别出流待真机 | `braunctl list`、四摄拍照与切换 |

### 2.7 Android 兼容 / 加密 / 用户态

| 模块 | 当前状态 | 待做 / 风险 | 验证目标 |
| --- | --- | --- | --- |
| Droidloom Android 应用 | ⬜ | 依赖官方镜像与 Android 运行时组件 | 启动、窗口、通知、键盘 |
| Google 服务（如需要） | ⬜ | 由官方镜像对应包提供 | Play Store / 登录 |
| TrustZone 加密 / PIN | ⬜ | 依赖 `phonewave-encryption` / KeyMint 支持 | 重启解锁、恢复密钥 |
| 指纹解锁 / 锁屏 | ⬜ | 依赖指纹驱动与用户态 | PIN+指纹解锁 |
| 手动安装/更新/回滚 | ⬜ | 官方安装器与 `phonewave-boot` | 升级、回滚、恢复 |

## 3. 标准适配流程（每个模块按此执行）

### 阶段 0：只读调研与恢复

入口：设备可进入 bootloader / fastboot，有完整备份。

- 记录型号、当前 slot、bootloader 状态、系统基线。
- 备份 boot chain（`boot`、`init_boot`、`vendor_boot`、`dtbo`）并校验 SHA-256。
- 只读提取 `modem`、`bluetooth`、`persist` 等分区中需要的固件与配置，不写入这些分区。
- 确认是否存在名称精确为 `denial` 的分区；原厂 PLK110 没有该分区，且官方安装器与 `flash.sh` 不会创建或调整分区表。没有则确认授权清空/备份 `userdata`；社区双系统布局（自行缩小 `userdata` 并新建 `denial` 分区）见 `docs/DUALBOOT.md`，未在 PLK110 验证。

出口标准：存在已验证的恢复路径，所有私有材料已放入私有存放位置，未进入公开仓库。

### 阶段 1：设备树与驱动静态适配

- 从原厂 `dtbo` / `vendor_boot` 提取设备相关节点（面板、触摸、传感器、电源等）并对照上游 `devices/infiniti`。
- 只把设备真正需要的差异做成补丁；不引入板级 `of_machine_is_compatible()` 驱动判断、vendor 私有框架或树外模块。
- 更新 DT compatible、Kconfig/Makefile、设备配置片段（如 `devices/infiniti/kernel.config`）。
- 编译 `Image` 与 `modules`，检查无 error/warning，检查 DTB 中节点和 compatible 正确。

出口标准：内核与 DTB 编译通过，DT 节点、驱动 bind 设备和配置项均可在静态检查中确认。

### 阶段 2：boot 镜像与安装介质

- 使用 PLK110 原厂 `boot.img` 作为模板，保持 header/AVB 属性，不放宽分区表。
- 打包 `tail.erofs`（模块、必要的非私有固件与设备配置）；需要时对模块执行 `INSTALL_MOD_STRIP=1`。
- 生成并静态校验 `boot.img`：`avbtool verify_image`、`unpack_bootimg`、DTB 检查。
- 校验 Denial 通用镜像（`userdata.img`、`init_boot.img`、`flash.sh`）。

出口标准：安装文件哈希校验通过，boot 镜像大小不超过分区大小，AVB hash footer 通过验证。

### 阶段 3：首次启动与基础链路

- 刷入活动 slot 的 `boot` / `init_boot`，通过官方安装器写入根文件系统（存在 `denial` 时写入 `denial`，否则写入 `userdata`）。
- 验证 rescue、SSH、串口/日志、启动动画和 Denial 服务启动。
- 采集首次启动完整日志，确认没有 panics、probe defer 循环或固件加载错误。

出口标准：系统稳定启动到 Denial，能够 SSH 登录，重启/回滚路径可用。

### 阶段 4：按依赖顺序逐模块点亮

推荐顺序：显示 → 触摸/按键 → 存储/根文件系统 → 充电/电池/热管理 → Wi-Fi/蓝牙 → 音频 → 基带/通话/数据 → 传感器/马达/指纹 → GPU/视频 → 摄像头 → NFC/GPS/IR/USB/DP → 休眠/功耗 → Droidloom/加密。

每个模块严格按以下 gate 执行：

1. 内核配置/DT 存在且 probe 成功（dmesg、sysfs、`lsmod`）。
2. 设备节点或服务接口可见。
3. 功能测试通过（含边界场景和错误路径）。
4. 平板/手机差异项单独验证（如有）。
5. 更新本文件的模块状态与验证记录。

### 阶段 5：稳定性、功耗与回归

- s2idle 多次循环、插拔、开关无线电、温控压力测试。
- 关键模块在 suspend/resume 后的恢复。
- 回归：重启、OTA/更新、rescue、回滚、双槽切换。
- 记录剩余问题与可接受的限制，更新已知风险。

### 阶段 6：上游化与文档

- 将可复用的 PLK110 差异拆成最小补丁，向 Perpetua/Phonewave 上游提交 issue/PR。
- 保留私有固件、stock boot 模板和设备备份在私有位置，不进入公开仓库。
- 每次状态变化同步更新本文档、`docs/archive/OUTLINE.md`、英文/中文 README 和相关补丁说明。

## 4. 当前关键差异与已知风险（PLK110）

- **项目号差异**：PLK110 bootloader 为 `oplusboot.prjname=24831`，上游 DT 原只接受 `24863`；已在 `patches/` 提供补丁。区域 prjname 调研未发现可确认的其他值，不新增猜测值；面板差异改由运行时 `oneplus,panel-name` 覆盖。需真机确认 FDT handoff 确实生效。
- **面板差异与 `0020` 静态校验 caveat**：OnePlus 15 同主板可装 AA601、AD296 或 AC180 面板；PLK110 实测为 `AD296_P_3_A0020`（BOE，PanelID `0x00670400`）。补丁 `0020` 通过 fdt-handoff `*-string` 把 bootloader 的 `panel-name` 传入 DT，运行时选择面板，并把 DT model 改为 `OnePlus 15 (infiniti)`；AD296 数值保持不变，AA601 数值不变，AC180 新增 1264x2780@120 Hz RGB DSC（无 AOD/低功耗/ULP）。AD296 默认刷新率已在真机验证正常显示（debug `7.3.10 #10`）；AA601 与 AC180 尚未真机验证。**静态校验**：`0020` 早期版本曾使 `devices/check` 失败（非法正则与 `-string` 节点规则）；修正为 `".*-string$"` 并在 `devices/check` 增加 `-string` 校验后（HEAD `082c5e5fb`），重跑 `devices/check infiniti` 全部 ok，含 `panel-name-string` 与 dt-schema 无新增 finding。checkpatch 结果：`0017a`/`0018` 0 errors/0 warnings，`0020` 0 errors/1 warning（binding 应拆分为独立 patch）。
  - AD296 与 AA601 的 off-command、时序、DSC、PHY timings 和 timing-switch 命令一致，on-command 不同，60/90/120/144/165 各 timing 差异集中在 rate 设置命令块；
  - 补丁 `0004` 已接入 AD296 的 AOD / low-power / HBM / gamma 占位 / dynamic-float 序列；补丁 `0006` 已接入 loading-effect/UIR、ADFR min-fps、per-rate timing-switch 与可选 timing-switch-compensation；**PWM mode2 / big-DC / 真实 gamma 校准数据仍未移植**，gamma 序列在 DTBO 中为全零占位，拿到真实校准数据前不要启用；
  - `notes/display.md` Part 3/4 记录原厂抓取结果与 `0022` 实现：165 Hz 走 compensation、其余目标 timing-switch（`0022` 已实现，sysfs `timing_switch_compensation` 保留为强制 compensation 调试覆盖）；`compensation_60/90/120/165_cmds` 末尾仍比厂商多一包 `04 FF 5A A5 00`，切换后仍无条件追加 `adfr-min-fps-5`，发送模式（HS/LP、wait）待确认；上述遗留项尚未修改。
- **蓝牙 UART**：Android 运行时只读核实 Bluetooth HAL 打开 `/dev/ttyHS0` → `1994000`（SE18/`uart18`），与上游 `c147fba272` 及 FEATURES 真机记录一致；主线现有 `&uart18` 正确，补丁 `0017b`（迁移到 SE20/`uart20`）不应应用。`0017a` 仅补 WCN7860 PMU PDC，与 UART 无关，已合入。
- **固件基线**：PLK110 `modem` 分区固件哈希与上游默认基线不同；`stock-firmware` 只警告不阻止，但应使用 PLK110 自己的 `stock-firmware.sha256`。Wi-Fi/BT tail 目前使用来自 slot B 的通用 `board.bin`（`bdwlan.elf`）与 `brhbtnv20.bin`，非按 board id 的 `bdwlan.eXX`/`brhbtnv20.bXX`；真机需确认射频校准与灵敏度，必要时替换。
- **数据丢失风险**：原厂 PLK110 没有名称精确为 `denial` 的分区，官方安装器与 `flash.sh` 不会创建或调整分区表；早期 init 先尝试 `denial` 再尝试 `userdata`，`flash.sh` 检查 `partition-size:denial` 自动选择——存在则写入 `denial`（保留 Android `userdata`），不存在则写入 `userdata`（清空 Android 数据）。上游 `devices/infiniti/README` 按“Android `userdata` 旁存在独立 `denial` 分区”描述；社区内部 GPT 双系统布局见 `docs/DUALBOOT.md`，**未在 PLK110 验证**。2026-12-29 已验证的外置 SSD extroot 双槽共存（槽 A Android + 槽 B Denial extroot，不改手机 GPT、不写 Android 内部 `userdata`，见 `docs/FLASHING.md` §1.2/§2.5）与上述官方单系统流程、社区内部 GPT 布局是不同路径；在该 extroot 布局之外写非活动槽仍未验证。刷机前必须备份并确认。
- **安装器兼容性**：当前使用官方通用 `init_boot.img` 与 `userdata.img`；安装屏只接受 `flash userdata`（存在 `denial` 时实际写入 `denial`）等固定命令，不写分区表也不写另一槽；如后续自建 `userdata.img`，需在独立 Linux 环境按 Phonewave 镜像流程构建。
- **构建环境注意**：`erofs-utils 1.4` 不支持 `-b4096` 时需去掉该参数；模块必须 strip（`INSTALL_MOD_STRIP=1`），否则 tail 超出 boot 分区。
- **音频与充电缺口**：补丁 `0018` 已补耳机/HPH/MBHC/USBSS 与 DMIC/VA Capture 内核链路，但 topology/UCM 草稿未打包，voice profile 依赖原厂 ACDB；充电侧 PD 9 V/2 A、Qi、旁路、限充与反向无线已覆盖，PD/QC 12 V、PPS、UFCS、SuperVOOC、AirVOOC 与电池温度降流需固件与真机。详见 `notes/audio.md`、`notes/fastcharge.md` 与本文第 5 节。
- **上游状态**：上游 `denialwm/linux-perpetua` 已有 `devices/infiniti`，设备已列入 denialwm Perpetua 设备列表（21 devices）；安装介质与设备配置仍属于适配中状态，任何真机变化都要有日志与恢复证据。
- **USB gadget 预设（0025）**：`patches/0025-phonewave-usb-gadget-presets.patch` 增加可通过配置启用的 gadget 预设，默认不自动启动；待应用到 phonewave 与真机验证，详见 `notes/usb-gadget.md`。
- **校色数据与工具（0024）**：`patches/0024-phonewave-phone-display-color.patch` 按面板选择 QDCM 并生成 1024 项 GC LUT，离线验证通过；未在真机加载，详见 `notes/hardware.md` Part 3。

## 5. 能力缺陷与未验证项（原 CAPABILITY_GAPS.md）

最后更新：2026-12-29

范围：OnePlus 15（PLK110 / infiniti）Denial Mobile 适配中，当前已识别的能力缺陷、设计限制和必须真机/外部条件才能关闭的项目。状态以静态检查、公开参考实现与 2026-12-29 v6-nodp extroot 真机 bringup 为依据；已由 phonewave `FEATURES.md` 或 v6 真机记录的结果在表中标注，未真机验证的项目不标为可用。本节已与 §2、§6 同步，依据 `notes/{hardware,wireless,audio,panel-universal,fastcharge,display,v74,external-usb-root,extroot-v6-bringup}.md` 与 `patches/0017a`–`0039` 更新（补丁索引见 `patches/README.md`）。

### 5.1 基带 / 移动通信

| 能力项 | 类型 | 当前状态 | 原因 / 缺口 | 离线能否补 |
| --- | --- | --- | --- | --- |
| 2G / 3G / 4G / 5G 驻网、频段与载波聚合 | 部分真机验证 + 外部依赖 | 🟡 2026-12-29 v6 真机确认 LTE/5G/VoLTE 数据正常（用户实测 + modem up/`rmnet_*` 日志）；全频段/CA/2G/3G 未逐项验证 | 取决于 modem 固件、SIM、运营商、区域网络与射频校准；dmail 支持网络类型设置（含 5G SA/NSA 判定），但无法软件保证所有频段/运营商 | 只能补配置/诊断，实际能力必须真机与 SIM/网络验证 |
| 移动数据（rmnet + IPA） | 部分验证 | ✅ 2026-12-29 v6 真机确认正常 | `dmail/device.toml`（IPA/DPM/QMAP）与 `modem=dmail` 已加入 boot tail；v6 日志见 `remoteproc1` modem up、`rmnet_ipa0`/`rmnet_ims0`/`rmnet_data0`（`notes/extroot-v6-bringup.md` §3.4）；长时稳定/吞吐待补 | 配置已离线补；连通性已有真机证据，稳定性需复核 |
| 短信 SMS | 未验证 | 🟡 配置已补，待真机 | dmail 的 WMS 已实现，`dmail/device.toml` 与 `modem=dmail` 已补入 tail；依赖 SIM 解锁与驻网；候选补丁 `0034` 让 dmail 在 IMS 注册时走 IMS 发送 SMS（待应用/真机） | 配置已离线补；需真机收发验证 |
| 语音通话（CS/VoLTE） | 外部依赖 + 音频缺口 | 🟡 VoLTE 数据/IMS 能力有 v6 真机证据，语音通话与短信待真机 | `dmail/device.toml` 与 `modem=dmail` 已补；v6 确认 LTE/5G/VoLTE 数据正常（含 `com.android.imsserviceentitlement` 加载）；主/被叫与短信待实测，通话音频另见下行 | 基带配置可离线补；VoLTE 注册依赖运营商；通话音频需 voice profile/UCM |
| 通话音频（听筒/扬声器/麦克风/免提） | 能力缺口 | ⬜ 当前不可用（extroot 下音频整体未启用） | 补丁 `0018` 已补 HPH/耳机/MBHC/USBSS 与 AMIC/DMIC（VA Capture）内核链路，但仍缺 `devices/infiniti/audio/voice.toml`、`OnePlus-15-voice.bin`（依赖原厂 ACDB，当前不在 vault）与 UCM `Voice Call` verb；`callaudio` 无可切换 profile；听筒走顶部 TFA9865 还是 WCD939x EAR 未确认；2026-12-29 v6 extroot probe 跳过 `audio-codec`（WCD9395 probe 触发 `wcd939x-usbss` 重置 USB-C 开关，疑似断开 USB SSD 根，见下方 §5.4 与 `notes/extroot-v6-bringup.md` §4.4） | 可离线准备 topology/UCM 草稿与 voice profile 生成链；实际路由、回声消除和音量需真机调试 |
| 双卡双待 | 设计限制 | 🟡 仅单卡激活 | dmail 设计为一次启用一张 SIM，可通过设置切换卡槽，不支持同时双卡待机 | 需 dmail/用户态架构开发，非当前配置可补 |
| eSIM / eUICC | 未实现 | ⬜ 不可用 | 需要 LPA/eUICC 用户态服务与 modem 侧配置，当前未实现/未验证 | 不能仅靠当前离线配置补齐 |
| GNSS / 定位 | 能力缺陷/阻塞 | ❌ 当前不可用 | 见下方 §5.3.1：OnePlus 15 上 dmail 的 LOC session 被 modem 以 GeneralError 拒绝 | 需 QMI LOC 适配，离线配置不能解决 |
| 基带内核/DTS 链路（MPSS remoteproc、IPA、QRTR、rmnet） | 未验证 | 🟡 静态审查无缺口 | 设备树和模块已配置 `remoteproc_mpss`、`ipa`、`rmtfs_mem`、`rmnet`、`qrtr`、`q6v5_pas`、`CONFIG_QCOM_OPLUS_PROJECT` 等；与同 SoC 参考一致，PAS 认证与 modem 固件行为需真机 | 无需离线改 DTS；真机验证 |
| IMEI / modem feature map（`oplus-project`） | 集成缺口（已离线补，待真机） | 🟡 服务已加入 tail | `oplus-project` 只分配 SMEM item，不填充 XML `<Feature>`；无内容会导致 modem 无 IMEI。已加 `dmail/feature-map` + `oplus-feature-map.service`，启动 modem 前从 `oplusreserve1` 提取 XML 写入 sysfs | 离线逻辑已补；实际写入/IMEI 识别需真机 |

### 5.2 蓝牙与蓝牙音频

| 能力项 | 类型 | 当前状态 | 原因 / 缺口 | 离线能否补 |
| --- | --- | --- | --- | --- |
| 蓝牙控制器（WCN7860 / hci_qca） | 未验证 | 🟡 配置就绪（当前镜像待验证） | 固件 `brhbtfw20.tlv`/`brhbtnv20.bin` 已打包，`radio-addr` 设置地址；补丁 `0017a` 补 WCN7860 PMU PDC（HEAD 已含）；tail 使用通用 `brhbtnv20.bin`，board id 特定 NVM 待确认；当前构建未真机验证 | 需真机 |
| 蓝牙 UART 端口（WCN7860） | 已核实 | ✅ `uart18` 正确 | 2026-12-25 Android 运行时只读核实：Bluetooth HAL 打开 `/dev/ttyHS0` → `1994000`（SE18/`uart18`）；主线现有 `&uart18` 正确，`patches/0017b`（迁移到 SE20/`uart20`）不应应用 | — |
| SBC | 软件已支持 | 🟡 未真机协商验证 | PipeWire 基础 A2DP codec | 需耳机真机验证 |
| AAC | 软件已支持 | 🟡 未真机协商验证 | PipeWire/BlueZ AAC 支持，取决于耳机支持 | 需耳机真机验证 |
| aptX / aptX HD | 软件已支持 | 🟡 未真机协商验证 | PipeWire + libfreeaptx 提供 aptX/aptX HD/aptX LL 系列 | 需耳机真机验证 |
| LDAC | 软件已支持 | 🟡 未真机协商验证 | PipeWire + libldac；取决于耳机支持 | 需耳机真机验证 |
| **aptX Adaptive** | **能力缺陷** | ❌ 不支持 | 当前 PipeWire/libfreeaptx 无可用开源 Adaptive 编解码实现，镜像未包含对应插件 | 不能靠内核配置补；需要引入可用的编解码库/插件（受许可与实现限制） |
| **LHDC** | **能力缺陷** | ❌ 不支持 | 镜像和 PipeWire 未包含 LHDC 编解码库/插件，手机不会提供该 A2DP endpoint | 不能靠内核配置补；需要额外编解码实现与打包 |
| mSBC / LC3（HFP / LE Audio） | 软件已包含，硬件未验证 | 🟡 未验证 | HFP mSBC 和 LC3 软件 codec 已包含；LE Audio/LC3 实际可用性取决于 WCN7860 控制器与耳机 | 需真机验证 |

### 5.3 USB-C DisplayPort 音视频

| 能力项 | 类型 | 当前状态 | 原因 / 缺口 | 离线能否补 |
| --- | --- | --- | --- | --- |
| DP 视频输出（USB-C Alt Mode） | 未验证 | 🟡 配置就绪；v6 临时禁用 `mdss_dp0` | `mdss_dp0`、QMP combo PHY、PMIC GLINK connector、`typec_dp_altmode`/`wcd939x-usbss` 配置齐全；上游参考已验证 dock 输出，当前构建未真机验证。2026-12-29 v6-nodp 用补丁 `0039` 临时把 `&mdss_dp0` 设为 `disabled`，让 `msm_drm` 不再等待 deferred 的 `displayport-controller`/`aux_bridge` 而绑定 DSI+DPU；DP/DP 音频因此不可用，需研究 deferred 依赖后恢复（`notes/extroot-v6-bringup.md` §4.6） | 需真机与显示器/扩展坞验证；视频链路本身无明显软件缺口，但需先解决 `aux_bridge` deferred 阻塞 |
| **DP 音频输出** | **能力缺陷** | ❌ 当前不可用 | 内核 DAI link 已补（补丁 `0012`），`0018` 补 USB-C 模拟耳机（HPH/MBHC/USBSS）内核路径；但官方 rootfs 与 phonewave 尚未打包 OnePlus-15 的 AudioReach topology（`qcom/kaanapali/OnePlus-15-tplg.bin`）和 UCM（`OnePlus-15/HiFi.conf`）；草稿已离线编译（`0027`）但未打包/未真机验证；v6 下 `mdss_dp0` 被 `0039` 禁用，DP 音频同时不可用 | 可离线完成 topology/UCM 草稿并打包；实际出声需真机与支持音频的 DP sink |
| DP 音频高规格/多声道 | 限制 | ⬜ 未支持 | `sc8280xp` 机器驱动当前将 BE 固定为 48 kHz / 2 声道；需扩展 convert 属性或调整机器驱动 | 后续可修改驱动/DTS；非当前首要缺口 |
| USB ACM 串口 + ECM 网卡同时启用 | 部分真机验证 | 🟡 ACM 已可用，ECM 未验证 | debug 镜像已在真机通过 rescue shell 验证 Type-C ACM 串口可用（2026-12-25）；ECM 网卡尚未真机枚举验证；两版均保留 ACM+ECM，debug 额外启用 ACM 内核 console | 需真机验证 ECM |

#### 5.3.1 Wi-Fi 7 与 GNSS / GPS

| 能力项 | 类型 | 当前状态 | 原因 / 缺口 | 离线能否补 |
| --- | --- | --- | --- | --- |
| Wi-Fi（WCN7860 / ath12k） | 部分真机验证 | 🟡 2026-12-29 v6 真机确认 Wi-Fi 正常（用户实测 + `ath12k_wifi7_pci` 固件加载/`wlan0`/`wpa_supplicant` 日志） | `ath12k` + `ath12k_wifi7` 模块、`WCN7860/hw2.0` 固件（amss/m3/board/aux/regdb）和 PCIe 节点已打包；补丁 `0017a` 补 `wcn7860-pmu` AOSS PDC S2J1；`board-2.bin` 缺失会回退通用 `board.bin`（slot B `bdwlan.elf`），非按 board id；`qcom,no-dbs` 未设置；扫描/吞吐/6 GHz/休眠重连待复核 | 需真机；可先用 `iw`/`nmcli` 验证 |
| Wi-Fi/BT 固件与校准（board.bin / brhbtnv20.bin） | 风险 | 🟡 通用文件 | tail 使用通用 `bdwlan.elf` 与 `brhbtnv20.bin`，非 `bdwlan.eXX`/`brhbtnv20.bXX`；可能影响射频校准/灵敏度，需真机确认 board id | 确认后替换为 board-id 特定文件并补入 tail |
| Wi-Fi 7（802.11be / EHT） | 硬件/驱动支持，特性未逐项验证 | 🟡 部分验证参考 | ath12k 支持 802.11be（wifi7 模块），同 WCN7860 参考设备验证过 160 MHz EHT 2x2；320 MHz、MLO、6 GHz 与 AP/路由器/地区 regdb 相关，当前未逐项验证 | 需真机、Wi-Fi 7 路由器与法规配置验证；不能声称所有 Wi-Fi 7 特性“完美” |
| GNSS / GPS（modem QMI LOC） | 能力缺陷/阻塞 | ❌ 当前不可用（OnePlus 15 已知 session 拒绝） | `dmail/device.toml` 已补，但 `services/modem/dmail/src/location.rs` / `DESIGN.md` 记录：OnePlus 15（SM8850）可注册 privileged client，随后 LOC session 返回 `GeneralError`；上游参考 GNSS 为 partial，等 `linux-perpetua #144` 与 modem 相关 PR | 需要 QMI LOC client/session 协议工作或 modem/用户态适配；仅靠当前离线配置无法解决 |
| GNSS 冷启动辅助（XTRA/粗定位） | 限制 | ⬜ 未验证 | 依赖数据网络下载 XTRA、时间同步与可选 Wi-Fi 定位；无粗定位时冷启动可能需要数分钟 | 需要真机与网络条件验证 |

### 5.4 其他已明确的未完成项

| 能力项 | 类型 | 当前状态 | 原因 / 缺口 |
| --- | --- | --- | --- |
| 有线快充协议（PD/QC 12 V、PPS、UFCS、SuperVOOC 120 W） | 能力缺陷 | ❌ 未实现 | 主线仅支持 PD 固定 9 V/2 A（18 W 预算）与 5 V DCP；PD/QC 12 V（36 W）、PPS（11 V/5 A）、UFCS、SuperVOOC 需 ADSP 固件握手、认证与温控闭环；`notes/fastcharge.md` §4.3/§7 给出路线，需真实充电器与真机 |
| 无线快充（AirVOOC / AirSVOOC 50 W）、电池温度降流、无线 FOD / 磁吸对齐 | 能力缺陷 | ❌ 未实现 | mainline 支持 Qi BPP/EPP 与反向无线，但不发送厂商无线快充握手/FOD/CP 配置，也无电池温度到充电电流的链路；`magcvr_mkh100a` 未适配 |
| 已覆盖的充电能力 | 已验证（FEATURES 记录） | ✅ 主线已支持 | PD 固定 9 V/2 A、Qi BPP/EPP、反向无线、旁路（`charge_behaviour`）、75/80% 限充、连接器过温限流、OTG boost；`FEATURES.md` 记录 devices-4/devices-19 真机结果；`patches/0021` 新增只读诊断工具 `phone-charge`，当前新镜像待复核 |
| 音频用户态（topology / UCM / voice） | 能力缺口 | 🟡 草稿/部分 | `0018` 已补内核音频链路；topology/UCM 草稿离线编译通过但未打包；缺 `voice.toml`/`OnePlus-15-voice.bin`（原厂 ACDB 不在 vault）与 `VoiceCall` verb；TFA9865 I2S SD0/SD1、AMIC/DMIC 物理映射与增益、听筒路径待真机确认 |
| AD296 PWM mode2 / big-DC / 真实 gamma 校准数据；刷新率切换规则 | 能力缺陷 | ⬜ 未移植（切换规则 0022 已实现） | 缺少原厂校准数据与状态机；`0022` 已实现原厂切换规则（165 Hz 用目标 compensation、其余目标 timing-switch，见 `notes/display.md` Part 4），但 compensation 数组末尾多余 `04 FF 5A A5 00` 未删、切换后仍追加 `adfr-min-fps-5`、HS/LP 发送模式待确认；gamma 为全零占位，不建议启用 |
| 面板 AA601 / AC180 与运行时识别 | 未验证 | 🟡 代码就绪 | `0020` 已实现运行时 `oneplus,panel-name` 识别与 AC180 支持，DT model 改为 `OnePlus 15 (infiniti)`；仅 AD296 真机验证，AA601/AC180 未验证；AC180 无 AOD/低功耗/ULP |
| 相机标定与用户态 | 未验证/缺口 | 🟡 | Denial 使用 `braun` 相机栈；`0019` 已补 IMX906/IMX709/S5KJN5 的 sensor profile 与三颗后摄 role；三颗后摄 zoom/对焦/CCM/shading、前摄 role 与实拍调参需真机测量，设备标定值不入公开仓库 |
| 指纹用户态 | 未验证/缺口 | 🟡 内核就绪 / ⬜ 用户态 | DT/驱动/电源节点齐全，但缺 `fingerprint/sensor.conf`、签名 TA、`denial/fingerprint.json`、gatekeeper/secure-storage；已确认 Goodix GUM 超声（见 `notes/fingerprint-offline.md`） |
| 触摸 / 按键 / 振动 / IR / 霍尔及变体 | 部分已验证 | ✅/🟡 | `notes/hardware.md` Part 1：S3910 触摸、侧键、PMIH0108 振动有真机记录（FEATURES 2026-12-13/14）；2026-12-29 v6 extroot 真机复核触摸与电源键灭屏/亮屏正常（`notes/extroot-v6-bringup.md` §3.3）；IR 发射、霍尔阈值检测与 17×38 触摸变体（panel_type 10）未验证；触摸固件更新/恢复不支持 |
| 显示颜色映射（v6 真机） | 未解决缺陷 | ❌ 当前异常 | 2026-12-29 v6 真机画面颜色映射仅紫/黑/绿（灰度正常）；Denial 扫描输出 `XR30` Linear + DSC `native_422=1 bpc=10`，无 DPU/DSI 错误；v3（`0031-dpu` 禁 10-bit UBWC）与 v4（`0037-01` 全 RGB 强制 LINEAR）真机仍花屏，根因未定位，需围绕 8-bit 扫描/DSC 4:2:2/格式位序做 A/B（`notes/extroot-v6-bringup.md` §4.1、`notes/boot-animation-transition.md`） |
| 开机动画交接（fbdev → msmdrmfb） | 未解决缺陷 | ❌ 当前异常 | 2026-12-29 v6 真机：`simplefb`→`msmdrmfb` 后开机动画起始花屏、播放结束停在末帧；单按电源键灭屏再亮后正常重绘进入 OOBE；根因待采 boot-animation/fbdev 交接与首次 atomic commit 日志（`notes/extroot-v6-bringup.md` §4.2、`notes/boot-animation-transition.md`） |
| 刷新率模式表（165 Hz） | 能力缺口 | 🟡 165 Hz 缺失 | 2026-12-29 v6 真机 Denial 显示设置仅 60–144 Hz，165 Hz 模式未暴露；`0022` 切换规则已实现但需 `modetest`/`/sys/class/drm/card0-DSI-1/modes` 核对 AD296 165 Hz timing 与 panel `num_timings`（`notes/extroot-v6-bringup.md` §4.3） |
| `audio-codec` udev trigger / `wcd939x-usbss` 与 USB-C SSD 根 | 阻塞（extroot） | ❌ extroot 下触发会断开 SSD 根；当前跳过 `audio-codec` | 2026-12-29 M86 结论：触发 `audio-codec` 探测 WCD9395 codec 会使 deferred 的 `wcd939x-usbss`（`3-000e`）重新 probe，先清空 USB-C 开关再重建，走 USB-C 的 RTL9210B SSD 根（`/dev/sdg4`）被断开；当前 probe 跳过 `audio-codec`（音频未启用），标准 `systemd-udev-trigger` coldplug 仍不可用（`notes/extroot-v6-bringup.md` §4.4–§4.5、`rootfs/extroot-udev/README.md`） |
| 外置 USB SSD 根（extroot）用户态与 init | debug 原型已可用，非官方安装流程 | ⚠️ | extroot 需要主机准备 GPT `PARTNAME=denial` 的 SSD（`notes/external-usb-root.md` §6）、Android 侧 vold 弹出（§6.1）、extroot 内核配置片段 + extroot init_boot、以及 `rootfs/extroot-udev` 用户态改动（mask `systemd-udev-trigger`、心跳、udev probe）；不修改手机 GPT，官方安装屏/`flash.sh` 不写外置盘；2026-12-29 已验证槽 A Android + 槽 B extroot 双槽共存（见 `docs/FLASHING.md` §1.2/§2.5）；内部 `userdata`/`denial` 根仍是未验证的官方流程 |
| NFC 与无线前端 | 未验证/风险 | 🟡 | SN220T + `nxp-nci` i2c21 配置、`neard` 已在镜像，未在当前 mainline 镜像复核；stock `nxp,sn-vbat`/GPIO174 与 `nfc_bob1_cell` 未建模；Wi-Fi/BT 固件使用通用 board/NVM 文件 |
| 热管理 / BCL 早启 | 限制 | 🟡 | 热敏 ADC 模块在 rootfs 挂载后才加载，早启/救援阶段缺少 `skin`/`xo` critical 与口温限流；BCL `=m` 且主线每路 2 级（stock 3 级），阈值沿用 bootloader |
| 其他硬件模块（传感器服务、加密、Droidloom 等） | 未验证/部分缺口 | 🟡/⬜ | 详见本文第 2 节；需要真机逐项验证与后续修复 |

### 5.5 说明

- 标为“未验证”的项目表示代码/配置存在但没有真机证据，不等于已知可用。
- 标为“能力缺陷/设计限制/未实现”的项目才是当前没有实施方案或在现有架构下不能直接支持的能力。
- 标为“FEATURES 记录”的项目有 phonewave `FEATURES.md` 的真机记录；2026-12-29 v6-nodp extroot 真机结果见 `notes/extroot-v6-bringup.md`（触摸/电源键、Wi-Fi、LTE/5G/VoLTE 数据、大部分传感器、DRM/OOBE），其余项目仍需复核。
- 清单只记录通用 PLK110/项目状态，不包含设备序列号、IMEI、MAC、私有固件或本地路径。
- 关联文档：extroot 用户态改动 `rootfs/extroot-udev/README.md`；extroot 构建/产物 `notes/extroot-v6-build.md`、`notes/extroot-early-logging.md`；v7.4 迁移 `notes/v74.md`；补丁索引 `patches/README.md`。

## 6. 进度日志

### 2026-12-29

- **双槽共存（已验证）**：槽 A 保留 Android（crDroid 13.2 / Android 17），槽 B 配置 Denial extroot 启动链（`boot_b` 为 v6-nodp 内核 `boot-debug-extroot-v6-nodp.img`、`init_boot_b` 为 `init_boot-extroot-earlylog.img`、`dtbo_b`/`vendor_boot_b` 已按槽 B 匹配复制并校验、`vbmeta_b` `flags=3`，根在外置 USB SSD `PARTNAME=denial` 分区；Android `userdata` 仍在内部存储未被触碰）。两槽均已真机启动验证；切换活动槽 `fastboot --set-active a`/`b` 与 TWRP `recovery_a` 已验证，自定义 `recovery_b` 切槽镜像尚不可用（M100 LZ4 修复进行中）。该布局不修改手机 GPT，社区内部 GPT 双系统（`docs/DUALBOOT.md`）仍未验证；权威布局与 vbmeta 步骤见 `docs/FLASHING.md` §1.2/§2.5。
- **v6-nodp 真机 bringup / Denial OOBE**：刷入 `boot-debug-extroot-v6-nodp.img`（SHA-256 `6a002fc3bd2c93b7d82f535bce685e98f076571a037d8d648e300a14f91fa211`，内核 `24acf19e0`，`0039` 禁用 `mdss_dp0`）+ `init_boot-extroot-earlylog.img`（SHA-256 `fb1f9af7921ccf6030f81fe6f80d437e97930eb28b6635afe63c320c14d991e4`）+ 自定义 udev probe rootfs（mask `systemd-udev-trigger.service`，`/usr/local/sbin/extroot-udev-probe.sh` 逐项触发并跳过 `audio-codec`，`ALL PROBE DONE uptime=120.33`）。真机首次进入 Denial OOBE/桌面并可用（`phonewave-system/first-user` 创建用户 `aska`、加密、启动会话；Settings/Sensors 应用与 Wayland 客户端正常）。
- **显示/DRM 证据**：`panel model: AD296`；`msm_dpu` 绑定 DSI/GPU/GMU；`[drm] Initialized msm 1.13.0 for 9801000.display-controller on minor 0`；`msmdrmfb`；`/dev/dri/card0`、`renderD128`；`devices_deferred` 不再含 `9ad2000.displayport-controller`（仅 `aux_bridge`、`wcd939x-usbss`、`pmic_glink.altmode`、`111b8000.tn` 等）；Denial 合成器以 `XR30` Linear 1272x2772 + overlay `AR24` Linear 输出，DSC `native_422=1 bpc=10`，默认 `1272x2772@60`；`/sys/class/drm` 含 `card0-DSI-1` 与 `card0-Writeback-1`。
- **已验证功能**：触摸正常（`synaptics_tcm_touch`、touch sampling audit）；单按电源键灭屏/亮屏后正常绘制进入 OOBE；Wi-Fi 正常；LTE/5G/VoLTE 数据正常（modem up、`rmnet_ipa0`/`rmnet_ims0`/`rmnet_data0`、Droidloom Wi-Fi/IMS 包）；大部分传感器正常（`orientation` 由 `steinerd` 提供）；Denial 显示设置可读到 60–144 Hz，165 Hz 缺失。
- **剩余问题（详见 `notes/extroot-v6-bringup.md`）**：
  - 画面颜色映射仅紫/黑/绿（灰度正常），扫描为 `XR30`/`XR24` Linear + DSC `native_422=1 bpc=10`，根因待查（v3/v4 禁 UBWC/强制 LINEAR 仍花屏）；
  - 开机动画起始花屏、播放结束停在末帧，单按电源键灭屏再亮后正常重绘进入 OOBE；
  - 165 Hz 模式缺失，需 `modetest`/sysfs 模式表核对；
  - `audio-codec` udev trigger 挂起（M86 只读 survey：WCD9395 codec probe 触发 deferred `wcd939x-usbss` probe，重置 USB-C D+/D- 开关，疑似断开 RTL9210B USB SSD 根 `/dev/sdg4`，不是内核死锁；当前 workaround 为跳过 `audio-codec`，音频未启用）；
  - 标准 `systemd-udev-trigger` coldplug 仍不可用；`0039` 禁用 `mdss_dp0` 是临时 workaround，DP/DP 音频不可用，后续需研究 `aux_bridge`/DP deferred 依赖并恢复。
- **构建记录**：v6 离线构建与静态验证见 `notes/extroot-v6-build.md`（`0039-disable-mdss-dp0-drm-bind.patch`，提交 `24acf19e0`，两次重建产物一致）；早期 initramfs 日志方案见 `notes/extroot-early-logging.md`（`init_boot-extroot-earlylog.img`，`fb1f9af7…`）。

### 2026-12-25

- **0022 合入与最终镜像（待真机）**：`0022-ad296-refresh-rate-rules.patch` 实现原厂 AD296 刷新率切换规则（源/目标任一为 165 Hz 用目标 compensation，其余用目标 timing-switch；`timing_switch_compensation` 保留为强制 compensation 调试覆盖），已合入 WSL `plk110` HEAD `55c180ba5`，checkpatch 0 errors/0 warnings。`devices/check infiniti`（含 dt-schema）在 `082c5e5fb`（0020 正则/`-string` 修正后）全部 ok（含 `panel-name-string`、dt-schema 无新增 finding）。含 0022 的新镜像通过 AVB/解包静态校验：`boot-daily.img` SHA-256 `1562eb59178709011fc07f6e71c526eaa8cf1475a7cbbe8da79e29085115de5b`、`boot-debug.img` SHA-256 `258445285086f1b6b6af4094e562df75f04244892e980a5d300e6b9de43fd83f`；尚未刷入真机。详见 `notes/display.md` Part 4。
- **离线验证与文档合并**：新增 `notes/offline-validation.md`、`notes/phonewave-offline-check.md`、`notes/upstream-pr-plan.md`、`notes/usb-gadget.md`，以及 `patches/0024`（phone-display-color）与 `0025`（USB gadget 预设）；旧笔记已合并：`notes/display.md`（ad296-display-features/remaining-display/refresh-rate-capture/refresh-rate-impl/commands.txt）、`notes/audio.md`（+ dp-audio）、`notes/hardware.md`（touch-input/peripherals/color-calibration/android-vendor-baseline）；`docs/FLASHING.md` 并入首次启动清单（附录 A），`docs/PITFALLS.md` 并入 rescue DSC 调试命令（附录），`CAPABILITY_GAPS.md` 并入本文第 5 节。
- **真机首次启动**：仅刷入 `boot-debug.img`（kernel `7.3.10 #4`，2026-12-24 21:46 CST）+ 官方 `init_boot.img`（未刷 `userdata`），内核与 `init_boot` 正常启动到 rescue shell，Type-C ACM 串口可用；开机第一屏（bootloader splash）之后屏幕花屏（彩色条纹/雪花噪点，隐约可见 UI 轮廓）。原 Android 数据未改动。
- **第一次修复（失败）**：误判为 AD296 厂商 4:2:2 PPS 与主线 RGB 4:4:4 冲突，补丁 `0013-ad296-rgb-dsc-init.patch`（`2afe28eed`）按 AA601 上游方案裁剪初始化并换成 `0x80` RGB PPS，构建身份改为 `AskaEth@perpetua`；真机复测（kernel `#5`，串口全量日志已保存）仍然花屏，`dmesg`/`kms` 显示 DSI 命令模式与 DSC command-mode 配置正常但无效。
- **最终定位**：通过 GitHub 调研（`Freak21227/kernel` `dffa565`/`6e774c5be5`、`Sunshineix/pma120-uefi-build` panel XML）确认 AD296/AA601 原厂 PPS 为 **DSC 1.2 native 4:2:2**，主线 `dsi_populate_dsc_params()` 强制 `convert_rgb=1` 与 4:4:4 RC 表导致主机编码与面板解码不一致；同时 bootloader 留下的暖屏 DDIC 直接初始化会确定性白雪花屏，首次 prepare 需先发 DCS `0x28`(20 ms)+`0x10`(120 ms, HS) 再复位。回退 RGB 补丁，替换为 `0013-ad296-native-422-dsc.patch`（WSL `8500b18ff`）：AD296 使用 `bits_per_pixel=16<<4`、`native_422=1`，`dsi_host` 按 `DRM_DSC_1_2_422`（有效 bpp 查表）生成 PPS，离线生成的 94 字节 PPS 与原厂 `0x81` 完全一致；首次 prepare 增加暖屏下电步骤。详见 `notes/display.md` Part 1 第 6 节与 `docs/PITFALLS.md`。
- **重编**：daily/debug 两版镜像已重新构建（kernel `7.3.10`，`AskaEth@perpetua`）并通过 AVB/解包静态校验；`boot-daily.img` SHA256 `82d36503…`、`boot-debug.img` SHA256 `7d69a08d…`。待真机复测花屏是否消除；同时构建脚本已增加多硬件 profile（`profiles/infiniti-universal.conf`）用于 OnePlus 15 通用镜像，详见 `docs/BUILDING.md`。
- **第二次真机（失败）**：刷入 `0013` 镜像（kernel `#6`，2026-12-25 00:53 CST）+ 官方 `init_boot.img`，仍为花屏且更彻底（无 UI 轮廓，中上部偏紫）；串口日志 `串口日志` 出现 `enc35 frame done timeout` / `wait_for_idle ret:-110`，`dsi0_ctrl` 快照显示 `STATUS0=0x5`（CMD engine + MDP busy）、FIFO 全空，DSI 流几何正确但等不到 DPU 压缩数据。
- **第二轮定位（厂商源码对照）**：从 `OnePlusOSS/android_kernel_modules_and_devicetree_oneplus_sm8850`（`oneplus/sm8850_b_16.0.0_oneplus_15`）取得 AD296 panel dtsi 与 `sde_hw_dsc_1_2.c` / `sde_encoder_dce.c` / `dsi_panel.c`，确认 AD296 为 native 4:2:2、`qcom,mdss-dsc-bit-per-pixel=<8>`、`qcom,src-chroma-format=<1>`、topology `<2 2 1>`、链路 1112.6/1363.2 Mbps/lane。厂商在 `drm_dsc_config` 存 8<<4 后在 PPS/寄存器乘 2；主线 DRM 存 16<<4 而 DPU/DSI 仍按下游语义再乘 2，导致 `DSC_MAIN_CONF` bpp 32.0（厂商 16.0）、`initial_lines` 2（厂商 4）、DSI 链路 2.587 Gbps（厂商 1.1126）。
- **`0014` 修复**：新增 `patches/0014-ad296-native422-dpu-dsi-fix.patch`（WSL `3183069e3`，checkpatch 0/0）：`dpu_hw_dsc_1_2.c` 仅对 420 加倍、`dpu_encoder.c` 2 DSC→1 INTF 走 merge initial_lines 且不再二次加倍、`dsi_host.c` 对 422 使用有效 8 bpp、面板 5 档 vtotal 对齐厂商链路率。已重新构建 daily/debug 镜像（daily `7.3.10 #13 (AskaEth@perpetua)`，debug `7.3.10 #7 (AskaEth@perpetua)`）并通过 AVB/解包静态校验：`boot-daily.img` SHA256 `76089a43…`、`boot-debug.img` SHA256 `cdab2f51…`；已放到 Windows `Windows 测试目录`，待真机复测。详见 `notes/display.md` Part 1 第 7 节与 `docs/PITFALLS.md`。
- **第三次真机（0014，仍花屏）**：刷入 `0014` 镜像（kernel `#7`）后 `frame done timeout`/`wait_for_idle` 全部消失，DSI `STATUS0=0x0`，确认 DPU→DSI 取帧链路已通；画面仍错乱，屏幕上部呈横向花纹。日志 `串口日志`。
- **`0015` 修复与黑屏排查**：拉取一加 OSS 完整 `display-drivers/msm` 逐寄存器对比，0014 后仅剩 `ENC_DF_CTRL` BIT(12)（`FULL_ICH_PREC`，厂商对 bpc>8 置位）和 `DSC_CFG` BIT(17)（主线命令模式置位）两处差异。首次 0015（`d22c98bfa`）同时补 BIT(12) 并去掉 BIT(17)，真机刷入后全黑屏（无 frame done 超时、DSI 空闲），判定 BIT(17) 在主线命令模式不能去掉；恢复 BIT(17)、保留 FULL_ICH_PREC。真机验证使用带临时参数与日志的调试提交 `045d6de2e`（真机刷入 debug `#10`；同批 daily `#16` 仅构建），随后整理为最终提交 `e82798fd6` 移除临时 `module_param` 与日志；`patches/0015-dpu-dsc-full-ich-prec.patch` 已更新为干净版本。调试命令记录保留在 `docs/PITFALLS.md` 附录。详见 `notes/display.md` Part 1 第 7、8 节。

- **真机成功（显示正常）**：刷入 0015 调试构建（debug `7.3.10 #10` 真机验证；daily `#16` 为同批构建，未单独刷入验证），无需任何运行时参数，屏幕正常点亮并正常显示；日志显示 `dpu-dsc0/1: mode=0x3 bpp=0x100 lines=4 main_conf=0x205402ca enc_df=0x12bc1004 cfg=0x00023501`，无 frame done 超时/DPU 错误。结论：`FULL_ICH_PREC`（ENC_DF_CTRL bit12）与命令模式 `DSC_CFG BIT(17)` 两者都必须置位。随后移除临时调试参数/日志，重建最终干净镜像：daily `7.3.10 #17`（SHA256 `b653fdbb…`）/ debug `7.3.10 #11`（SHA256 `4ed15b5f…`），并整理文档、补丁与公开仓库。详见 `notes/display.md` Part 1 第 9 节；最终干净镜像 `#17`/`#11` 与 `0020` 后的新镜像 `#18`/`#12` 尚未真机验证（均为历史镜像，已被 0022 后新镜像 `1562eb59…`/`25844528…` 取代，见本日记录上方与第 1 节）。
- **离线适配更新**：本地 `plk110` 分支（当时 HEAD `3b0553505`，后由 `0022` 推进至 `55c180ba5`，见本日记录开头）在 `e82798fd6` 之上合入 `0018-audio`（WCD939x HPH/耳机/MBHC/USBSS graph、AMIC 与 VA DMIC/VA Capture、禁用未用 WSA macro）、`0020-panel-universal`（fdt-handoff `*-string` 传递 `oneplus,panel-name`，运行时识别 AD296/AA601/AC180，新增 AC180 1264x2780@120 Hz RGB DSC，DT model 改为 `OnePlus 15 (infiniti)`）与 `0017a-wcn7860-pmu-pdc`（WCN7860 PMU AOSS PDC S2J1）。`devices/check`（含 dt-schema）在 0020 修正后（HEAD `082c5e5fb`）重跑全部 ok（含 `panel-name-string`、dt-schema 无新增 finding）。checkpatch：`0017a`/`0018` 0 errors/0 warnings，`0020` 0 errors/1 warning（binding 应拆分为独立 patch）。`0017b` 蓝牙 UART 迁移经 Android 运行时只读核实否决：Bluetooth HAL 打开 `/dev/ttyHS0` → `1994000`（SE18/`uart18`），主线现有 `&uart18` 正确，该补丁不应用。
- **新增离线笔记与补丁**：`notes/hardware.md` Part 1（S3910/按键/振动/IR/指纹审查，无需内核补丁）、`notes/wireless.md`（Wi-Fi/BT/NFC 审计，含 PDC 与固件风险）、`notes/audio.md`、`notes/hardware.md` Part 2（+ `0019` phonewave braun 相机 sensor profile/role，不含设备标定值）、`notes/panel-universal.md`、`notes/fastcharge.md`（+ `0021` phonewave `phone-charge` 只读诊断工具）、`notes/display.md` Part 3 与命令表（原厂 Android 抓取：165 Hz 走 compensation、compensation 数组末尾多一包 `04 FF 5A A5 00`、切换规则待调整，当时未改驱动；切换规则后由 `0022` 实现）。
- **新镜像（待真机）**：2026-12-25 构建 `boot-daily.img`（daily `7.3.10 #18`，SHA-256 `c3715a73817c0520bfc52e0e04b3fb3709c43ec51c73c50b43db2ed53e111a99`）与 `boot-debug.img`（debug `7.3.10 #12`，`4d0508508128f9627826fe5aed6911384b126a3884863bc200c347951aff6f8e`），通过 AVB/解包静态校验；尚未刷入/真机验证（历史镜像，已被 `0022` 后新镜像 `1562eb59…`/`25844528…` 取代）。
- **充电与音频审计结论**：主线已覆盖 USB PD 9 V/2 A、NU1669 Qi BPP/EPP 与反向无线、旁路、75/80% 限充、连接器过温限流与 OTG boost（`FEATURES.md` 有 devices-4/devices-19 真机记录）；PD/QC 12 V、PPS、UFCS、SuperVOOC 120 W、AirVOOC 50 W、电池温度降流与无线 FOD 需固件握手/认证/温控与真机验证，未实现。音频 topology/UCM 草稿未打包，voice profile 依赖原厂 ACDB（当前不在 vault）。
- **上游**：`denialwm/linux-perpetua` 已有 `devices/infiniti`；设备已列入 denialwm Perpetua 设备列表（21 devices in Perpetua）。

### 2026-12-24

- 完成设备只读调研、boot chain / 固件 / 持久分区备份并校验。
- 完成 Perpetua `infiniti` 内核配置、`Image + modules` 编译（版本 `7.3.10`），补丁加入 `oplusboot.prjname=24831`。
- 使用 PLK110 原厂 boot 模板生成 `boot.img`，AVB/解包验证通过；整理私有 tail 固件（GPU、WiFi、蓝牙）。
- 校验并解压 Denial 官方 `denial-mobile-2026.12.20` 镜像。
- 补齐 DT 要求的 `qcom/kaanapali/oneplus/infiniti-vendor/vpu40_2v.mbn`（来自原厂 `/vendor/firmware`），更新 tail 并重新生成、静态校验 boot 镜像。
- 生成原厂 `dtbo` vs 上游设备树的差异清单 `docs/archive/DT_DIFF_CHECKLIST.md`，并补出 Phonewave tail 打包遗漏 VPU 路径的补丁 `0003`。
- 并行完成并集成：AD296 AOD/HBM/gamma/dynamic-float 驱动补丁 `0004` + notes；首启诊断脚本 `scripts/bringup-check.sh` 与 `docs/FLASHING.md` 附录 A（已修复 FDT 路径及告警级别）；脱敏构建脚本 `scripts/build-boot-local.sh` 与 `docs/BUILDING.md`；dt-bindings 扩展补丁 `0005`；静态检查记录 `docs/archive/STATIC_CHECKS.md`。
- `devices/check` 启用 dt-schema 后在当时代码基线通过（未含后续 `0020`；0020 修正后 `devices/check` 已通过（HEAD `082c5e5fb`），见第 1 节）；重新编译并打包 `boot.img`，AVB 静态校验通过。
- 同步更新进度表：AD296 核心显示、AOD/low-power/HBM/gamma/dynamic-float 标为 🟡（代码就绪待真机），PWM mode2/loading-effect/ADFR/gamma 校准数据标为 ⬜；首启诊断与构建脚本标为 ✅。
- 第二轮并行完成并集成：`0006` AD296 剩余显示特性（loading-effect/UIR、ADFR、timing-switch-compensation、per-rate timing-switch），集成时修复编译问题（`adfr_reg` 改用 `mipi_dsi_dcs_write_var_seq_multi`）后编译通过；`0001`/`0002`/`0003`/`0005` 补丁完成 commit description/Signed-off-by 与超长行清理，checkpatch 全部 0 errors / 0 warnings；`notes/patch-hygiene.md`、`notes/display.md` Part 2 已入库。
- 重新编译 `Image + modules` 并打包 `boot.img`，当时代码基线的 `devices/check`（含 dt-schema）与 AVB 静态校验均通过（后续 `0020` 引入的失败见第 1 节）。
- 构建策略更新：每次构建启动镜像默认生成 **daily（日用）** 与 **debug（调试）** 两版，输出 `boot-daily.img` / `boot-debug.img`；debug 版合并 `scripts/infiniti-debug.config`，额外启用 pstore/ftrace/printk caller/更大 log buffer，以及 `CONFIG_USB_F_ACM_CONSOLE`，通过通用 `init_boot` 创建的 `acm.usb0` 把 Type-C USB 端口作为内核串口控制台输出（`console=ttyGS0`）。补丁 `0007` 已加入；daily 版不自动开启 ACM 控制台。
- 按需求调整 debug 的 USB 策略：两个版本保留全部模块，驱动配置一致，开机均自动启用 ACM 串口与 ECM USB 网卡；debug 额外启用 `CONFIG_USB_F_ACM_CONSOLE=y` 将 ACM 注册为内核 console。补丁 `0008` 的延迟分配功能保留为可选（`CONFIG_USB_F_ECM_DEFER`，debugfs 开关 `usb_f_ecm_auto_enable`），但 daily/debug 默认均不启用该延迟。刷机教程见 `docs/FLASHING.md`。
- 从原厂 `dtbo` 提取 AD296 面板节点，比较 AD296/AA601 差异，生成 AD296 核心初始化序列并接入现有面板驱动；增量编译通过，生成 `patches/0002-drm-panel-oneplus-infiniti-Add-AD296-panel-support.patch`。
- 建立中英文 README、OUTLINE 与本进度文档，公开仓库只保留脱敏内容。
- 对照 Denial 官方手册 `install-on-a-phone` 校对 `docs/FLASHING.md`，补充官方安装屏命令边界、SSH 公钥/加密/恢复密钥、系统更新与 Packages 内核回滚细节；通用化槽位、分区、固件校验与自定义镜像更新说明：以 `current-slot` 动态判断槽位、按设备分区表选择 `denial`/`userdata`、保持 bootloader 解锁、启动槽 `modem` 固件校验语义，以及自定义 boot 不在官方签名更新源中。
- 新增能力缺陷清单（现并入本文第 5 节）：集中记录基带、蓝牙音频、USB-C DP 音视频及其他方面的能力缺陷、设计限制与未验证项。
- 离线收尾：补丁 `0009`（dt-bindings 允许 ramoops 动态保留内存）、`0010`（pstore/ram 支持动态 reserved-memory 区域）、`0011`（infiniti 增加 stock 布局的 ramoops 节点：2×512 KiB crash dump、256 KiB console、1 MiB pmsg）；补丁 `0008` 改用 debugfs 开关 `usb_f_ecm_auto_enable`，不再使用 module_param；debug 配置不启用该延迟，ACM 串口 console 与 ECM 同时自动启用。当时代码基线的 `devices/check`（含 dt-schema 与 hygiene）通过（0020 修正后 `devices/check` 已通过（HEAD `082c5e5fb`），见第 1 节）；daily/debug 两版镜像重编并通过 AVB/解包静态校验，模块清单一致（各 969 个模块）；`bringup-check.sh` 与 `docs/FLASHING.md` 附录 A 增加 ramoops / ECM 开关检查。
- 补充 DisplayPort 音频内核链路：补丁 `0012` 在 `sound` 节点增加 `DisplayPort Playback` DAI link（`mdss_dp0` ↔ `q6apmbedai DISPLAY_PORT_RX_0`），当时代码基线的 checkpatch 与 `devices/check` 通过（0020 修正后 `devices/check` 已通过（HEAD `082c5e5fb`），见第 1 节），两版镜像重编通过 AVB/解包校验；用户态 AudioReach topology 与 UCM 路由待补。 另已完成用户态调研与 OnePlus-15 topology/UCM 草稿（m4 展开及 `alsatplg` 离线编译通过，尚未接入正式镜像/根文件系统），详见 `notes/audio.md` Part 2。
- 基带离线补全：`phonewave/devices/infiniti/boot/tail/dmail/device.toml` 与 `phone.conf` 的 `modem=dmail` 已加入工作副本，`phonewave-tail` 检查通过；两版 boot 镜像已重新打包并包含该配置；GNSS 的 OnePlus 15 LOC session 拒绝（`GeneralError`）与通话 voice profile/UCM 列为待适配缺陷。
- 基带补充：新增 `dmail/feature-map` + `oplus-feature-map.service`，启动 modem 前把 `oplusreserve1` 中的 XML `<Feature>` 写入 `/sys/devices/platform/project-info/feature_map`（规避无 IMEI）；同步 PLK110 `stock-firmware.sha256` 并扩展 `required`；`bringup-check.sh`/首启清单改用 `dmailctl` 与 feature_map/rmtfs 检查；内审确认内核/DTS 基带链路无缺口（无需改 DTS，memshare 等下游节点不需要）。
- 上游 PR：`denialwm/linux-perpetua` 提交 PLK110 `prjname 24831`（PR #302）与 infiniti DisplayPort 音频 DAI link（PR #303）；`denialwm/phonewave` 提交 Draft PR #127（infiniti dmail 配置 + `oplusreserve1` feature map 写入）。DP 音频 topology/UCM 草稿因仍需真机确认 speaker/麦克风映射，暂未提交上游。
- **尚未执行真机刷机与硬件验证；AD296 PWM mode2/big-DC 与真实 gamma 校准数据仍需原厂数据/状态机，暂无法离线补齐。**

## 7. 进度更新规则

- 每个模块状态更新必须附带：日期、真机或静态验证方式、关键日志/命令结果摘要、剩余限制。
- 未在真机验证的项目一律保持 🟡/⬜，不提前标记 ✅。
- 公开文档不写入设备序列号、令牌、私有备份路径或本地开发环境细节。
- 任何会写入非易失分区的操作必须先在日志中写出分区、镜像、目标 slot、原因与恢复方法。
