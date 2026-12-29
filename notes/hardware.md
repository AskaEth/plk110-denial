# 硬件外设、输入与人机接口适配

最后更新：2026-12-29（修正指纹 worker 结论指针与 Part 5 §5 的 LSC 修正状态）

本文件合并原 `notes/touch-input.md`、`notes/peripherals.md`、`notes/color-calibration.md`、`notes/android-vendor-baseline.md` 与 `notes/camera-lsc.md`，保留全部审计证据、命令与隐私规则。

> **基线说明（2026-12-29）**：Part 1/Part 2 的原始审计基于 v7.3 期 `linux-perpetua` 与本地 `7.3.10` 发布产物；当前内核基线为 `perpetua/v7.4`（kernel `7.4.0`，见 [`v74.md`](v74.md) Part 1）。文中 `7.3.10` 模块路径/版本与本地发布产物哈希为历史证据，保留不变。

- **Part 1**：触摸、侧键、振动、红外、指纹等输入设备审计
- **Part 2**：摄像头 / 传感器 / 充电 / 指纹 / USB-C 外设审计
- **Part 3**：相机与显示原厂校色数据调查
- **Part 4**：运行中 Android 厂商侧只读基线；**Part 5**：相机 EEPROM / LSC 离线解码（原 `notes/camera-lsc.md`，M41）

## Part 1：触摸与输入设备（原 notes/touch-input.md）

最后更新：2026-12-25

适用范围：OnePlus 15（PLK110 / infiniti，SM8850 / kaanapali），Denial Mobile + Linux Perpetua。

本轮按主线 Perpetua 内核与 phonewave boot tail 离线核对触摸、侧键、振动、红外、指纹等输入相关节点，并对照 OP15 vendor 设备树（`refs/op15-modules` 的 `infiniti-oplus-tp-24831.dtsi`、`oplus-misc-24831/24863.dtsi`、`canoe-mtp.dtsi`，以及 `device-backup/backup/dtbo_a.img` 反编译结果）与 vendor 驱动源码。

结论：触摸屏、侧键、振动马达、指纹平台节点在主线代码中均已完整接线，且 `phonewave/FEATURES.md` 的 infiniti 表已有真机记录（Touch / Keys / Haptics / 亮屏唤醒 / 双击唤醒均 works）。**红外发射节点与配置已存在但尚未在 infiniti 真机验证**（FEATURES 无红外行）。本轮不需要改内核 DTS/config，也没有生成 `patches/0016-*`；离线待确认项集中在红外发射、17×38 触摸变体（panel_type 10）与触摸固件维护策略（AC180 面板支持归属 M25），已在第 7、8 节列出。

### 1. 状态速览

| 设备/子系统 | 主线实现 | 真机状态 | 说明 |
| --- | --- | --- | --- |
| Synaptics S3910 触摸屏（SPI） | ✅ DTS + 驱动 + 模块 + 固件跟随均齐 | ✅ works（2026-12-13, devices-1） | `syna,s3910`，SPI19，240 Hz，亮屏/双击唤醒正常 |
| 侧键：电源 / 音量+ / 音量- / Plus Key | ✅ 完整 | ✅ works（2026-12-13, devices-1） | 电源=PMK8850 pwrkey，音量+=pon_resin，音量-=PMH0101 GPIO6，Plus=TLMM97 `KEY_PROG1` |
| 提示滑钮（alert slider） | — | — | vendor DT（24831/24863）中无滑钮节点；该机为 Plus Key 方案 |
| PMIH0108 LRA 振动 | ✅ DTS + `qcom-spmi-haptics` + 模块 | ✅ works（2026-12-14, devices-4） | vmax 1600 mV，LRA 7690 us（binding 要求 5 us 倍数） |
| 红外发射（IR LED，SPI16） | 🟡 DTS + `ir-spi` + 模块已齐 | 🟡 未在 infiniti 验证 | 与 vendor 的 `oplus,kookong_ir_spi` 同总线/同频率；stock DT 明确声明 3.2 V L9B 供电（vdd-type=2，vendor 驱动不切换）；默认占空比/极性待验证 |
| 指纹（OPLUS UFF） | ✅ DT + `oplus-uff-fp` 模块 | 🟡 partial | Goodix GUM 屏下超声（已确认，见 [`fingerprint-offline.md`](fingerprint-offline.md)），QTEE 内完成；`FEATURES.md` 记录等待内核 #143 与 phonewave PR |
| 霍尔/磁吸保护套（GPIO98） | 🟡 简单 `SW_LID` | 🟡 未单独验证 | vendor 用 `oplus,magcvr_mkh100a` 阈值检测；主线仅上报开关 |
| 触摸固件 | — 不加载/不刷写 | ✅ 控制器自带 flash 固件 | 主线驱动不 request_firmware；stock 的 `AA601` 升级路径不在 tail |
| 区域/面板变体 | 🟡 24831/24863 均接受 | 仅 AD296（BOE，18×39）面板实测 | 触摸按固件上报几何自适应；17×38（panel_type 10）未验证；AC180 面板支持归属 M25 显示/面板任务（M25 已实现运行时识别与 AC180 支持） |

### 2. 触摸屏（Synaptics S3910，SPI19）

#### 2.1 DTS 与硬件对照

主线 `linux-perpetua/arch/arm64/boot/dts/qcom/kaanapali-oneplus-infiniti.dts`：

- `&spi19`（`:2165`）下 `touchscreen@0`（`:2168-2188`）：
  - `compatible = "syna,s3910"`，`reg = <0>`，`spi-max-frequency = <19000000>`；
  - `interrupts-extended = <&tlmm 158 IRQ_TYPE_LEVEL_LOW>`，`reset-gpios = <&tlmm 159 GPIO_ACTIVE_LOW>`；
  - `vdd-supply = <&vreg_l4b_1p8>`，`avdd-supply = <&touch_avdd_2v8>`；
  - `panel = <&display_panel>`，`syna,report-rate = <3>`，`wakeup-source`；
  - `pinctrl-0 = <&ts_int_default>, <&ts_reset_default>`（`:2237`、`:2244`）。
- `touch_avdd_2v8`（`:126-137`）由 `pmh0110_d_e0_gpios 9` 使能，`startup-delay-us = 10000`，pinctrl `ts_avdd_en`（`:2091`）。
- SPI19 引脚沿用 `kaanapali.dtsi` 的 `qup_spi19_*`：GPIO48-51，`qup4_se0`，与 vendor 的 `qupv3_se19_spi` 覆盖一致。

vendor 对照（`refs/op15-modules/kernel_platform/qcom/opensource/devicetree/oplus/tp/infiniti-oplus-tp-24831.dtsi`）：

- `:126` `synaptics_tcm@0` / `:265` `synaptics_tcm_hbp@0`：IRQ 158 flags `0x2008`（level-low + oneshot），reset 159 active-low；`enable2v8_gpio = <&pmh0110_d_gpios 9 1>`，`vcc_1v8-supply = <&L4B>`。
- `:315-321` 实际启用的 `hbp_spi@0` 总线 `spi-max-frequency = <19000000>`、`bus,spi-mode = <0>`；`synaptics_tcm@0` 节点本身写 10 MHz（`status = "disabled"`），即 vendor 实际速率是 19 MHz，与主线一致。
- 时序：vendor `synaptics,power-delay-ms = <200>`、`reset-active-ms = <10>`、`reset-delay-ms = <80>`（`:298-302`）；主线常量 `SYNA_TCM_POWER_DELAY_MS=200`、`SYNA_TCM_RESET_ACTIVE_US=10000`、`SYNA_TCM_RESET_DELAY_MS=80`（`synaptics_tcm_spi.c:137-139`），一致。
- 引脚配置差异仅为风格：vendor `ts_int_active` 带 `input-enable`、`ts_reset_active` 带 `output-high`（`:355-380`）；主线依赖 TLMM 复位默认输入态，reset 由驱动以 `GPIOD_OUT_LOW` 接管。同 SoC 的 nx809j 也在主线用同类简化并工作，真机触摸已通过。

#### 2.2 驱动绑定检查

- 绑定 `Documentation/devicetree/bindings/input/touchscreen/syna,s3910.yaml` 的 required 为：`compatible`、`reg`、`interrupts`、`reset-gpios`、`vdd-supply`、`avdd-supply`。主线 DTS 使用 `interrupts-extended`（标准等价属性）且其余齐备；dt-schema 已知例外文件 `devices/infiniti/dt-schema.known` 不含触摸节点，说明 `devices/check` 无触摸告警。
- 可选属性 `panel`、`wakeup-source`、`syna,report-rate` 均被驱动读取：`synaptics_tcm_spi.c:1911`（`syna,report-rate`）、`:1907`/`:2043`（`drm_is_panel_follower` + `devm_drm_panel_add_follower`）、`:2028-2035`（`devm_device_init_wakeup` + `dev_pm_set_wake_irq`）。
- 驱动**不解析** `firmware-name`、`syna,tcm-*` 等 vendor 属性，也不请求固件；只要求全双工 SPI 和中断（`:1897-1901`）。vendor 常用的 `syna,*` 属性主线无需补齐。
- 报告率：驱动通过动态配置 `0xe6` 写入 `syna,report-rate`（`:90`、`:1675-1686`）。vendor `Syna_tcm_S3910.c:4947` 明确打印 `0x01:120HZ,0x02:180HZ,0x03:240HZ`，因此 DTS `<3>` = 240 Hz 正确。DTS 注释“firmware starts at 125 Hz”与 vendor 日志（120 Hz）不一致，仅是注释笔误，无功能影响。
- 报告布局：驱动上报前安装固定布局（普通 `syna_tcm_touch_config`，跟随面板时 `syna_tcm_gesture_config`，`:303-323`），并读取控制器返回的布局校验；几何尺寸（`max_x/max_y/max_objects`）从固件 app info 动态读取（`:1596-1601`），因此 18×39 与 17×38 两种 TP 都能自适应。
- 面板跟随：`display_panel` 节点在主线 `kaanapali-oneplus-infiniti.dts:1705`，compatible 为 `oneplus,infiniti-ad296`, `oneplus,infiniti-aa601`；驱动 `panel-oneplus-infiniti-aa601.c:2832` 匹配两者，`drm_is_panel_follower()` 只要存在 `panel` 属性即为真（`drm_panel.c:632`），触摸与面板上下电顺序已联动。

#### 2.3 配置、模块与 tail

- `devices/infiniti/kernel.config:7`：`CONFIG_TOUCHSCREEN_SYNAPTICS_TCM_SPI=m`。
- 本地发布产物 `releases/local-infiniti/daily/artifacts/kernel.config` 同样为 `=m`；`modules-root/lib/modules/7.3.10/` 含 `synaptics_tcm_spi.ko.zst`，`modules.alias` 有 `of:N*T*Csyna,s3910C* -> synaptics_tcm_spi`。
- `phonewave/devices/infiniti/device.toml`：`[touch] controller = "syna,s3910"`，与驱动/DT 一致。
- `phonewave/devices/infiniti/boot/tail/stock-firmware.conf` 只从 modem 分区提取 ADSP/CDSP/modem/IPA 固件；触摸固件不在 tail，也不被主线驱动请求（见第 7 节）。

### 3. 侧键与按键

| 按键 | 主线实现 | vendor 对照 | 状态 |
| --- | --- | --- | --- |
| 电源 | `pmk8850.dtsi:25-29` `pon_pwrkey`，`KEY_POWER` | `canoe-mtp` 编译 DT 中 `pwrkey` `linux,code = <0x74>`（KEY_POWER） | ✅ works |
| 音量+ | 主线 `kaanapali-oneplus-infiniti.dts:1998-2002` `&pon_resin` `linux,code = <KEY_VOLUMEUP>`，`status = "okay"` | 编译 DT `resin` `linux,code = <0x73>`（KEY_VOLUMEUP，115） | ✅ works |
| 音量- | `gpio-keys key-volume-down`（`:116-124`），`pmh0101_gpios 6` active-low，`debounce 32` | `canoe-mtp.dtsi:16-45` `vol_down`，GPIO6，`KEY_VOLUMEDOWN` | ✅ works |
| Plus Key | `gpio-keys key-plus`（`:97-105`），TLMM97 active-low，`KEY_PROG1`，wakeup | vendor `infiniti-oplus-tp-24831.dtsi:335-341`，TLMM97 active-low，`linux,code = <735>`（`BTN_TRIGGER_HAPPY32`） | ✅ works（FEATURES 明确按 `KEY_PROG1` 验证） |
| 霍尔/磁吸套 | `event-hall-sensor`（`:106-115`），TLMM98 active-low，`EV_SW`/`SW_LID` | vendor `oplus_magcvr_mkh100a`（tp dtsi `:516-523`）用 GPIO98 中断做磁吸检测 | 🟡 未单独验证 |

- **alert slider**：在 vendor `infiniti-oplus-tp-24831.dtsi`、`infiniti_overlay_common.dtsi`、`oplus-misc-24831/24863.dtsi`、`canoe-mtp.dtsi` 及 `dtbo_a.img` 反编译结果中都没有滑钮/三态键节点；24831/24863 的侧键只有音量+/音量-/电源/Plus Key。主线无遗漏。
- Plus Key 键值是有意与 stock 不同（stock 735，主线 `KEY_PROG1=148`），Denial 侧已按 `KEY_PROG1` 适配；若运行依赖 Android 键值的兼容层需注意这处差异。
- 物理引脚与 vendor 完全一致：TLMM97（Plus）、TLMM98（磁吸/霍尔）、PMH0101 GPIO6（音量-）、PMK8850 PON（电源/音量+）；pinctrl 见主线 `:1978-1995`（音量-）、`:2036-2056`（hall/key-plus）。

### 4. 振动马达（PMIH0108 Haptics）

- 主线 DTS `&pmih0108_e1_haptics`（`:1109-1116`）：`qcom,vmax-microvolt = <1600000>`、`qcom,lra-period-us = <7690>`、`status = "okay"`。
- 节点定义在 `pmih0108-kaanapali.dtsi:62-69`：`compatible = "qcom,pmih0108-haptics", "qcom,spmi-haptics"`，`reg = <0xf000>, <0xf100>`，`reg-names = "cfg", "ptn"`，中断 `fifo-empty`，挂在 `spmi_bus1` 的 `pmic@7`。
- 绑定 `Documentation/devicetree/bindings/input/qcom,spmi-haptics.yaml`：`qcom,vmax-microvolt` 须为 50000 的倍数（1600000 合法），`qcom,lra-period-us` 须为 5 的倍数且在 5..20475（7690 合法）。
- vendor `oplus-misc-24831.dtsi:1-15`：`qcom,vmax-mv = <1600>`、`qcom,lra-period-us = <7692>`、`qcom,fifo-vmax-mv = <8300>`、`qcom,vibrator-type = <816>`、`oplus,livetap_support` 等。vendor 7692 不是 5 的倍数，主线取最接近的 7690；其它 vendor 私有调参属性主线驱动不支持，但 `FEATURES.md` 记录基础 FF/触感在 devices-4 已工作。
- 配置：`devices/infiniti/kernel.config:36` `CONFIG_INPUT_QCOM_SPMI_HAPTICS=m`；发布产物另有 `CONFIG_INPUT_FF_MEMLESS=m`；模块 `qcom-spmi-haptics.ko` 已在 tail。驱动输入名 `"qcom-spmi-haptics"`（`qcom-spmi-haptics.c:1276`），与 `phonewave/devices/infiniti/device.toml` 的 `[haptics] input_name` 一致。

### 5. 红外发射（IR LED，SPI16）

- 主线 DTS `&spi16`（`:2131-2143`）：
  - `pinctrl-0 = <&ir_mosi_default>`（`:2043-2048`，仅 GPIO17，function `qup3_se3`，6 mA，bias-disable）；
  - `irled@0`：`compatible = "ir-spi-led"`、`reg = <0>`、`spi-max-frequency = <5000000>`、`power-supply = <&vreg_l9b_3p2>`。
  - GPIO16/18/19 已分别用于 WCN7860 的 `wlan_en`、`sw_ctrl`、`sw_ctrl_wl_cx`（`:1951-1966`），所以只接 MOSI 是正确的。
- vendor 对照：`dtbo_a.img` 反编译的 `fragment@24`（`qupv3_se16_spi`）为 `consumerIr@0`，`compatible = "oplus,kookong_ir_spi"`、`reg = 0`、`spi-max-frequency = 0x4c4b40`（5 MHz）、`ir-spi-mode = <0>`（SPI mode 0），节点本身无 `duty-cycle`/`led-active-low`/`power-supply` 属性。
- **ir 供电证据**：同一 stock `dtbo_a.img` 反编译的 `fragment@23` 有 `consumer_ir_core { compatible = "oplus,kookong_ir_core"; vdd-type = <0x02>; vdd-supply = <&pmh0101_l9>; vdd-min-vol = <0x30d400>; vdd-max-vol = <0x30d400>; }`。`0x30d400` = 3.2 V，`pmh0101_l9` 对应主线 `vreg_l9b_3p2`。`oplus_ir_core.c` 只在 `vdd_type == 0` 时 `regulator_get("vdd")`；stock 的 `vdd-type = 2`（`IR_NO_VDD_TYPE`）使 vendor 驱动不切换该 regulator，但 L9B 3.2 V 在 stock DT 中已有明确声明，并非推断。主线 `ir-spi` 每次发送前后 `enable/disable` L9B 是与之的差异点（L9B 同时供指纹与 stock SD 卡，依赖 regulator 引用计数）。
- 占空比默认：`oplus_consumer_ir/oplus_ir_core.h:20` 定义 `IR_DEFAULT_DUTY_CYCLE = 3`，`oplus_ir_spi.c:35` 注释为 `1/2 value is 2, 1/3 value is 3`（即 stock 默认 1/3 占空比）。
- 主线绑定 `Documentation/devicetree/bindings/leds/irled/ir-spi-led.yaml` 只要求 `compatible`/`reg`；`duty-cycle`、`led-active-low`、`power-supply` 可选。驱动 `drivers/media/rc/ir-spi.c`：
  - `:127-167` 读取 `power` regulator（DT `power-supply` 映射正确）、`duty-cycle`（缺省 50%）、`led-active-low`（缺省 false，即 active-high），默认 carrier 38000 Hz（`:22`）；每次发送前后 enable/disable regulator，传输速率 = carrier × 16。
  - **regulator 名称说明**：Perpetua 目标树 `drivers/media/rc/ir-spi.c:138` 使用 `devm_regulator_get(dev, "power")`，绑定 `Documentation/devicetree/bindings/leds/irled/ir-spi-led.yaml:37` 要求 `power-supply`；因此当前 DTS `power-supply = <&vreg_l9b_3p2>` 对 Perpetua 是正确的，无需补丁。vendor kernel_common 树的 `ir-spi` 使用 `irda_regulator`；两边属性名不同，不要把 vendor 树的属性名套到 Perpetua。该命名差异不影响上面关于 per-TX enable/disable L9B 的风险判断。
  - 与 vendor 默认 1/3 占空比相比，主线缺省 50%；实际发射时 LIRC 用户态可通过 `LIRC_SET_SEND_DUTY_CYCLE`/`--duty-cycle` 覆盖，所以 DTS 不需要为了 NEC 33% 改默认值。
- 配置与模块：`devices/infiniti/kernel.config:25-26` `CONFIG_LIRC=y`、`CONFIG_IR_SPI=m`；发布产物另有 `CONFIG_MEDIA_SUPPORT=m`、`CONFIG_RC_CORE=m`。`LIRC` 是 `if RC_CORE` 内的 bool，`lirc_dev.o` 编入 `rc-core.ko`（`drivers/media/rc/Makefile:6`）；tail 中 `ir-spi.ko.zst` 依赖 `rc-core.ko.zst`，`modules.alias` 含 `spi:ir-spi-led -> ir_spi`。
- 参考：同仓库 `vili`（Xiaomi 11T Pro）的 `ir-spi` 在主线已验证（`FEATURES.md:632`：38 kHz / 33% NEC 帧 268/268 正常，active-high MOSI 与 stock 一致）；infiniti 只是尚未做真机发射验证。
- 风险点：stock DT 已明确 L9B 3.2 V 供电，但 vendor（`vdd-type=2`）不开关它，主线 `ir-spi` 每次发送前后 enable/disable L9B 的行为尚未在真机验证（该轨与指纹共用；regulator 引用计数可保护指纹，仍需确认发送/指纹并发与上电时序）。若真机无光输出，优先检查 per-TX 开关 L9B 的影响、是否需要 `led-active-low`，以及用 `ir-ctl` 设 33% 占空比重试。

### 6. 指纹与其它输入节点

- 指纹：主线 DTS `fingerprint`（`:78-88`）`compatible = "oneplus,infiniti-fingerprint"`、`reset-gpios = <&tlmm 82 GPIO_ACTIVE_LOW>`、`interrupt-gpios = <&tlmm 99 GPIO_ACTIVE_HIGH>`、`vdd-supply = <&vreg_l9b_3p2>`、pinctrl `fingerprint_default`（`:2019-2033`）。
  - vendor `oplus-uff-24831.dtsi`：IRQ GPIO99、reset GPIO82，ldo 3.2 V，与主线一致；Goodix GUM 屏下超声传感器（已确认，见 [`fingerprint-offline.md`](fingerprint-offline.md)），传感器总线在 QTEE 内，Linux 只负责供电/复位/中断。
  - 主线驱动 `drivers/misc/oplus-uff-fp.c:267-330`，匹配表 `:371-372`；绑定 `Documentation/devicetree/bindings/misc/oneplus,aston-fingerprint.yaml` 与 DTS 完全一致；`devices/infiniti/kernel.config:30` `CONFIG_OPLUS_UFF_FP=m`，`oplus-uff-fp.ko` 在 tail。
  - 它不注册 Linux input 设备，不是触摸输入的一部分；`FEATURES.md` 记录 functional 仍为 partial（等内核 #143 与 phonewave 指纹 PR）。本轮无需改 DT。
- 磁吸/霍尔：主线 `event-hall-sensor` 用 `gpio-keys` 上报 `SW_LID`，vendor 的 `oplus,magcvr_mkh100a` 是带阈值/校准的磁吸检测驱动。主线是简化实现，未在 FEATURES 中单列验证；可能灵敏度/防抖与 stock 不同，属低优先级风险。
- 其它输入相关节点：`/proc/bus/input/devices` 预期出现 `gpio-keys`（音量-/Plus/霍尔）、`synaptics_tcm_spi`、`synaptics_tcm_gesture`、`qcom-spmi-haptics`；电源/音量+ 由 `pmk8350-pwrkey`/`pmk8350-resin` 提供。DTS 中无其它未接线的输入设备（NFC 等非输入子系统）。

### 7. 触摸固件、区域与面板变体

- **固件加载方式**：主线 `synaptics_tcm_spi` 不调用 `request_firmware`，控制器运行自身 flash 中的应用固件；若控制器停在 bootloader 模式，驱动只报 `failed to run application firmware` / `controller is in firmware mode` / `waits for a firmware download, which is not supported`（`synaptics_tcm_spi.c:1240-1265`）。所以 boot tail 不需要触摸固件，`stock-firmware.conf` 也未包含触摸固件。
- **stock 固件名**：vendor TP dtsi 声明 `firmware_name = "AA601"`（`:209`、`:292`）；AD296（BOE，18×39）实际是否使用该固件名尚未验证（与 `docs/archive/DT_DIFF_CHECKLIST.md:52` 的触摸行一致）。vendor 触摸通用驱动 `touchpanel_common_driver.c:1505-1640` 通过 `request_firmware()` 更新（`kernelFwUpdate` 发 uevent 供选择），即 Android 侧固件位于 vendor/odm 分区（常见 `/vendor/firmware` 或 `/odm/firmware`）。当前 `device-backup` 只备份了 boot/dtbo/vendor_boot/modem/bluetooth/persist，没有 vendor/odm 镜像，**离线无法确认/提取该固件文件（vendor 声明名 `AA601`）**；主线不需要它。若后续要支持离线刷触摸固件或修复控制器 bootloader 模式，需要从 stock 的 vendor/odm 重新提取，届时再补 `stock-firmware.conf` 或工具。
- **区域**：vendor 同一份 TP 配置支持 `platform_support_project = <24831 24863>`、`platform_support_project_dir = <24831 24831>`；`dtbo_a.img` 8 个 entry 中 `0x60ff`=24831（entry 0/3/5/7）、`0x611f`=24863（entry 1/2/4/6），触摸节点内容相同。主线 `0001` 补丁已让 `chosen/fdt-handoff` 接受两种 `oplusboot.prjname`。
- **面板/触摸型号变体**：vendor TP dtsi `panel_type = <3 10>`，子节点 `S3910_PANEL10 { touchpanel,tx-rx-num = <17 38>; }`，默认 `<18 39>`；`platform_support_project_commandline` 为 `mdss_dsi_panel_AD296_P_3_A0020_dsc_cmd` 与 `mdss_dsi_panel_AC180_P_3_A0020_dsc_cmd`。`dtbo_a.img` 中 stock 面板 DTB 覆盖 `AA601_P_7_A0020`、`AD296_P_3_A0020`、`AD296_P_3_A0020_evt`、`AC180_P_3_A0020` 四种。
  - 主线触摸驱动从固件 app info 读取 `max_x/max_y/max_objects`（`:1596-1601`），两套 TX/RX（18×39 / 17×38）共用同一报告布局，理论上都支持；实测机为 AD296（BOE，18×39），17×38 的 `panel_type 10` 仍未验证。
  - 主线显示面板驱动当前匹配 `oneplus,infiniti-ad296` 与 `oneplus,infiniti-aa601`（`panel-oneplus-infiniti-aa601.c:2832-2835`）；**AC180 面板已记录，归属 M25 显示/面板任务（M25 已实现运行时识别与 AC180 支持）**。触摸侧对 17×38（panel_type 10）仍需在对应模组真机确认。
  - vendor dtsi 的 `platform_support_project_commandline` 列 AD296/AC180，实测机为 AD296（BOE，18×39）；主线 panel 驱动另有 AA601 兼容项（AA601_P_7）；这些是不同批次的显示/触摸模组，非 region 差异。vendor 声明的 `firmware_name = "AA601"` 对 AD296 实际是否生效未验证（与 `docs/archive/DT_DIFF_CHECKLIST.md:52` 一致）。

### 8. 已就绪 vs 缺失/风险

已就绪（代码 + 配置 + 模块 + 真机已验）：

- Synaptics S3910 触摸屏（SPI19、19 MHz、IRQ 158、reset 159、L4B 1.8 V + PMH0110_D GPIO9 2.8 V、面板跟随、240 Hz、唤醒/双击）。
- 电源键、音量+、音量-、Plus Key（`KEY_PROG1`）；无 alert slider（硬件/DT 无此节点）。
- PMIH0108 LRA 振动（`qcom-spmi-haptics`，输入名与 `device.toml` 匹配）。
- 触摸/振动/指纹驱动模块均打入 tail，`modules.alias` 可自动加载；`stock-firmware.conf` 无需触摸固件。
- 指纹平台控制（DT/驱动/绑定/regulator 匹配，功能状态见 FEATURES partial）。

缺失/风险/待验证：

1. **红外发射未验证**：`ir-spi` 节点、引脚（GPIO17 MOSI，`qup3_se3`）、5 MHz、LIRC/RC_CORE 模块均齐；stock DT `fragment@23` 已明确 `consumer_ir_core` 使用 `pmh0101_l9`（主线 `vreg_l9b_3p2`，3.2 V），但 stock `vdd-type=2` 不切换它，主线 `ir-spi` 每次发送前后 enable/disable L9B（与指纹共用）是待验证差异；infiniti 真机 `/dev/lirc0` 与发射未验证，默认占空比 50% 与 stock 1/3 不同（可由用户态覆盖），极性亦未验证。
2. **17×38 触摸变体（panel_type 10）未验证**：主线触摸自适应固件几何与固定报告布局，需在对应模组真机确认；AC180 面板支持归属 M25 显示/面板任务（M25 已实现运行时识别与 AC180 支持）。
3. **触摸固件更新/恢复不支持**：主线不加载/刷写固件，依赖控制器 flash 内现有触摸固件（vendor 声明名为 `AA601`，AD296 实际使用未验证）；该固件不在当前备份与 tail 中。
4. **霍尔/磁吸（GPIO98）**：主线仅 `SW_LID` 简单开关，未像 vendor `magcvr_mkh100a` 做阈值/校准，未单独验证。
5. **指纹**：DT/驱动齐，但功能仍 partial（等待内核 #143 与 phonewave 指纹 PR），非 Linux input 设备。
6. 轻微差异（不影响功能）：Plus Key 主线 `KEY_PROG1` vs stock `BTN_TRIGGER_HAPPY32`；DTS 注释“125 Hz”应为 120 Hz；主线 pinctrl 简化（无 input-enable/output-high）但真机触摸已工作。

### 9. 真机验证命令（Denial 启动后）

```sh
# 1. 触摸屏 S3910：probe、几何、报告率、输入设备
dmesg | grep -iE 'spi19|synaptics|syna|TouchComm|touchscreen'
ls -l /sys/bus/spi/devices/
for d in /sys/bus/spi/devices/*; do
    [ -e "$d/report_rate" ] && { echo "== $d"; cat "$d/report_rate" "$d/gesture_state"; cat "$d/power/wakeup"; }
done
cat /proc/bus/input/devices | sed -n '/synaptics_tcm/,+12p'
evtest            # 若镜像有；否则 libinput debug-events / getevent -lt
# 触摸唤醒：熄屏后双击，或 `echo mem > /sys/power/state` 前确认 wakeup 已 enabled
dmesg | grep -iE 'report layout|invalid touch geometry|controller is in firmware mode|waits for a firmware download'

# 2. 侧键与霍尔
cat /proc/bus/input/devices | sed -n '/gpio-keys/,+15p'
evtest            # 逐个验证：
                  # 电源 KEY_POWER(116)、音量+ KEY_VOLUMEUP(115)、音量- KEY_VOLUMEDOWN(114)、
                  # Plus Key KEY_PROG1(148)、磁吸/霍尔 SW_LID；可用 hexdump -C /dev/input/eventX 观察

# 3. 振动（PMIH0108 LRA）
dmesg | grep -iE 'haptics|pmih0108|ff-memless'
cat /proc/bus/input/devices | sed -n '/qcom-spmi-haptics/,+10p'
systemctl status hapticd
fftest /dev/input/eventX   # 若镜像有 fftest；否则用 Denial 触觉反馈/震动测试触发

# 4. 红外发射（SPI16 + ir-spi + rc-core/lirc）
dmesg | grep -iE 'ir-spi|rc0|lirc|spi16'
ls -l /dev/lirc* /sys/class/rc/ 2>/dev/null
cat /sys/class/rc/rc0/name        # 预期 "IR SPI"
ir-ctl -d /dev/lirc0 --help       # v4l-utils；选项以本机版本为准
# 典型验证：载波 38000 Hz，占空比 33%，发一帧 NEC（用手机相机/红外接收头确认）
# ir-ctl -d /dev/lirc0 --carrier=38000 --duty-cycle=33 --send=nec:0x1234
# 可选：拔掉/禁用指纹再试，确认 L9B 3.2 V 供电与 led-active-low 极性

# 5. 指纹平台控制
dmesg | grep -iE 'oplus-uff-fp|fingerprint|infiniti-fingerprint'
ls -l /dev/fingerprint_dev   # 主线 misc 设备名，以此为准（vendor DT 节点名同为 fingerprint_dev）
ls -l /dev/uff_fp 2>/dev/null || true   # 仅备查：若驱动改用 uff_fp 名称
```

### 10. 证据索引

- 主线：`linux-perpetua/arch/arm64/boot/dts/qcom/kaanapali-oneplus-infiniti.dts:78-137, 1705-1725, 1951-1966, 1978-2056, 2091, 2131-2143, 2165-2189, 2237-2248`；`devices/infiniti/kernel.config:7,25,26,30,36`；`devices/infiniti/dt-schema.known`。
- 主线驱动/绑定：`drivers/input/touchscreen/synaptics_tcm_spi.c:90,137-146,303-323,1346,1533,1590,1675,1887-2050`；`Documentation/devicetree/bindings/input/touchscreen/syna,s3910.yaml`；`drivers/gpu/drm/panel/panel-oneplus-infiniti-aa601.c:2832-2835`；`drivers/media/rc/ir-spi.c:22,37-167`；`Documentation/devicetree/bindings/leds/irled/ir-spi-led.yaml`；`drivers/input/misc/qcom-spmi-haptics.c`；`Documentation/devicetree/bindings/input/qcom,spmi-haptics.yaml`；`drivers/misc/oplus-uff-fp.c:267-372`；`Documentation/devicetree/bindings/misc/oneplus,aston-fingerprint.yaml`。
- vendor 源码（`refs/op15-modules`，git 树）：`kernel_platform/qcom/opensource/devicetree/oplus/tp/infiniti-oplus-tp-24831.dtsi:28-341, 355-380, 423-470, 516-523`；`oplus/oplus_misc/oplus-misc-24831.dtsi:1-15`（24863 同）；`qcom/canoe-mtp.dtsi:16-45`；`vendor/oplus/kernel/touchpanel/oplus_touchscreen/Synaptics/Syna_tcm_S3910/synaptics_tcm_S3910.c:4947`；`vendor/oplus/kernel/touchpanel/oplus_touchscreen_v2/touchpanel_common_driver.c:1505-1640, 2836`；`vendor/oplus/sensor/kernel/oplus_consumer_ir/oplus_ir_spi.c:35`（1/3 占空比注释）与 `oplus_ir_core.h:20`（`IR_DEFAULT_DUTY_CYCLE = 3`）、`oplus_ir_core.c`（仅 `vdd_type == 0` 时取 regulator）。
- vendor stock DTBO：`device-backup/backup/dtbo_a.img` 反编译（临时目录，已清理）：fragment@23 `consumer_ir_core`（`vdd-type = <0x02>`、`vdd-supply = <&pmh0101_l9>`、`vdd-min/max-vol = <0x30d400>`）、fragment@24 `consumerIr@0`、fragment@42 TP 节点、fragment@43 Plus Key、fragment@45 synaptics-tcm；24831=`0x60ff` / 24863=`0x611f`。
- 本地构建/产物：`releases/local-infiniti/daily/artifacts/kernel.config`（IR_SPI=m、LIRC=y、RC_CORE=m、TOUCHSCREEN_SYNAPTICS_TCM_SPI=m、INPUT_QCOM_SPMI_HAPTICS=m、INPUT_FF_MEMLESS=m、OPLUS_UFF_FP=m）；`releases/local-infiniti/daily/modules-root/lib/modules/7.3.10/modules.alias`（syna,s3910 / ir-spi-led / infiniti-fingerprint）。
- 真机状态：`phonewave/FEATURES.md` “infiniti: OnePlus 15 (SM8850)” 表（Touch、Keys、Haptics、Wake from screen off、Fingerprint partial）；`vili` IR 行（`FEATURES.md:632`）。

## Part 2：外设适配审查（原 notes/peripherals.md）

最后更新：2026-12-25

适用范围：OnePlus 15（PLK110 / infiniti，SM8850 / kaanapali），Denial Mobile + Linux Perpetua。覆盖触摸、无线、音频、显示之外的其余外设：摄像头（IMX906 / OV50D40 / S5KJN5 / IMX709、AK7375 / DW9719、AT24 EEPROM、闪光灯、CAMSS）、ADSP 传感器、充电/电池/电量计/BCL/无线充电、热管理、UFF 指纹电源、USB/Type-C/DP Alt Mode，以及模块加载与固件/板级配置。

审查基线（历史快照；当前 `plk110` HEAD 为 `55c180ba5`，含 `0017a`/`0018`/`0020`/`0022`）：

- 内核/DTS：WSL `linux-perpetua`，`e82798fd6`（本地补丁 `0001`–`0015` 之上）。
- 配置：`devices/config infiniti` 在临时目录重新生成的 `.config`，以及 `releases/local-infiniti/daily/artifacts/kernel.config`、`modules-root/lib/modules/7.3.10/`。
- 厂商参考：`dtbo_a.img` 反编译的 `反编译的 entry0.dts`，以及 `device-backup/backup/persist.img`（只读检查）。
- Phonewave：WSL `phonewave`，`eb8a16e` + 未提交基线。

状态图例与 `HARDWARE_ADAPTATION.md` 一致：✅ 真机已验证、🟡 代码/配置已就绪待真机、⬜ 尚未完成或需真机/私有材料。

> **充电结论更新**：本 Part 2 基于较早基线，其中“SuperVOOC/旁路未实现、NU1669 固件可能需主机下发”的判断已被后续主线更新部分取代——`perpetua/v7.3` 已合入 `qcom_battmgr` 的旁路/限充/口温/OTG（PR #102）与 NU1669 收发（PR #163）（当前基线 `perpetua/v7.4` 继续包含，见 [`v74.md`](v74.md) Part 1），`FEATURES.md` 有真机记录；PD/QC 12 V、PPS、UFCS、SuperVOOC、AirVOOC 与电池温度降流仍未实现。以 [`notes/fastcharge.md`](fastcharge.md) 与 [`HARDWARE_ADAPTATION.md`](../HARDWARE_ADAPTATION.md) 当前状态为准。

### 1. 结论摘要

- **内核、DTS、配置侧没有发现需要修改的缺口**。四摄、AF、EEPROM、闪光灯、CAMSS + 外置 CSI2 PHY、ADSP 传感器、PMIC GLINK/battmgr、BCL、NU1669、热区、UFF 指纹、USB-C/DP Alt Mode 的 DT 节点和驱动绑定一一对应；`devices/config infiniti` 生成的配置中对应驱动全部为 `=y`/`=m`，`modules.alias` 含全部 OF modalias，`modules.dep.bin` 随 tail 打包。
- **离线可补的用户态缺口在摄像头**：`services/camera/braun/sensors/` 缺 IMX906、IMX709、S5KJN5 的 sensor profile。IMX906/IMX709 的增益编码 `16384 - 16384/gain` 没有线性最小值，braun 会退回“gain unknown, left at 1x”，自动曝光无法调模拟增益；`devices/infiniti/boot/tail/` 也缺少三颗后摄的 role 标定文件。已提供 `patches/0019-phonewave-braun-infiniti-camera-profiles.patch`。
- **需真机或私有材料的项**：SuperVOOC/私有快充协议（旁路/限充与 NU1669 收发已由主线支持，见上）、NU1669 芯片固件是否需主机下发、ADSP 传感器的 stock `vendor`/`odm` 配置与 `persist` 标定、指纹用户态（可信应用、标定、屏下位置）、相机色彩/对焦/LSC 标定。
- **低优先级观察（未改）**：
  - `s5kjn5` 驱动请求 `vddm`、`vddio1p2` 两路稳压器，但 DT 只给出 `vddio`/`vddd`/`vdda`/`afvdd`。`devices/infiniti/kernel.config` 构建中 `CONFIG_REGULATOR=y` 且 DT 环境允许 dummy regulator，驱动 probe 不会失败，只会在 dmesg 留下 “supply vddm not found, using dummy regulator”；`vddio1p2` 是 1.2 V I/O 模式专用，本机用 1.8 V I/O，可忽略。若确认 VDDM 与 `vreg_l1m_1p0` 同轨可再补 alias。
  - 主线 `nu1669-charger.c` 不加载厂商 DT 的 `oplus,fw_data`（见 4.3）。
  - 热敏电阻 ADC（`QCOM_SPMI_ADC5_GEN3`/`GENERIC_ADC_THERMAL`/`THERMAL_WEIGHTED_SENSOR`）是模块，rootfs 挂载前只有 PMIC 温度告警与 `pmic_glink` 在内核里；救援模式停留或早启阶段 `skin`/`xo` 90 °C critical 与 USB-C 口温限流尚未注册（见 4.6）。

### 2. 状态总表

| 子系统 | 状态 | 证据（文件:行） | 离线缺口 | 真机验证 |
| --- | --- | --- | --- | --- |
| CAMSS + 外置 CSI2 PHY + CCI | 🟡 | `kaanapali-oneplus-infiniti.dts:1150-1183,1184-1360`；`kaanapali.dtsi:3999-4148,4258-4490`；`camss.c:5736-5800,7192,7224`；`phy-qcom-mipi-csi2-core.c:477` | 无 | `media-ctl -p`，四摄出流 |
| 主摄 IMX906 + AT24 QSC + AK7375(DW9827C) | 🟡 | DTS `1188-1299,1230-1300`；`kernel.config:43,47,50`；`imx906.c:37-40,1975-1999`；`at24.c:206,274` | 已补 braun sensor profile 与 role | `v4l2-ctl`/`braunctl list` |
| 超广角 OV50D40 + DW9719 | 🟡 | DTS `1188-1228`；`kernel.config:39,48`；`ov50d40.c:27,60,2769` | 已补 role；profile 已有 | 同上 |
| 长焦 S5KJN5 + AK7375(DW9827C) | 🟡 | DTS `1307-1352`；`kernel.config:41,47`；`s5kjn5.c:40-48,5128-5142` | 已补 profile 与 role；`vddm` 仅 dummy 警告 | 同上 |
| 前摄 IMX709 + DW9719 | 🟡 | DTS `1603-1648`；`kernel.config:45,48`；`imx709.c:36-44,1803` | 已补 sensor profile | 同上 |
| 闪光灯 PMH0101 | 🟡 | DTS `1739-1761`、`pmh0101.dtsi:56-61`；`kernel.config` 继承 `CONFIG_LEDS_QCOM_FLASH=m`；厂商 DT `led-0..2` | 无（主线 binding 每 LED 最多 2 通道，厂商 led-2 四通道组合灯无法表达） | `/sys/class/leds`、手电筒 |
| 相机用户态 braun | 🟡 | `services/camera/braun/src/camera.rs:410-520`；`sensors/*.toml` | 本次补 3 个 profile + 3 个 role；zoom/色彩/对焦标定需真机 | `braunctl list`、拍照 |
| ADSP 传感器（lsm6dsv/ak09919/tcs3760/wise_rgb） | 🟡 | `phone.conf:4` `sensors=adsp`；`services/sensors/hexagonrpcd/stock-sensors`；`persist.img` 有 `sensors/registry/registry`、`sensors/sensors_list.txt`；`CONFIG_QCOM_FASTRPC=m`、`QCOM_Q6V5_PAS=m` | stock `vendor`/`odm` 配置与 persist 标定只在真机，不在仓库 | `systemctl status hexagonrpcd@adsp steinerd`、`steinerctl` |
| 霍尔/皮套 | 🟡 | DTS `97-114`（`event-hall-sensor`，GPIO 98，`SW_LID`） | 无 | `evtest` 开关皮套 |
| PMIC GLINK 充电/电量计 | 🟡 | DTS `335-401`；`qcom_battmgr.c:449,1166,4628,5241-5248`；`kernel.config` 继承 `QCOM_PMIC_GLINK=y`、`UCSI_PMIC_GLINK=y`、`BATTERY_QCOM_BATTMGR=m` | 主线已支持 PD 9 V/2 A、旁路（`charge_behaviour`）、75/80% 限充、4 档口温限流与 OTG boost（PR #102，`FEATURES.md` 真机记录）；SuperVOOC 等私有快充未实现（见 `notes/fastcharge.md`） | `/sys/class/power_supply/*` |
| BCL（PMIH0108 / PMH0101） | 🟡 | DTS `1076-1089,2152-2161`；`pmih0108.dtsi:52-59`；`kernel.config:33`；`qcom-bcl-hwmon.c:1455-1458` | 阈值沿用 bootloader；主线每路 2 级告警，厂商 DT 为 3 级 | `hwmon`/`thermal_zone` |
| 无线充电 NU1669 | 🟡 | DTS `1650-1668`；`kernel.config:63`；`nu1669-charger.c:1-21,767-830`；`panel-dtbo/entry0.dts:4641` `oplus,fw_data` | 主线驱动不加载 `oplus,fw_data`；磁吸对齐 `magcvr_mkh100a` 未适配 | `/sys/class/power_supply/wireless*` |
| 热管理（板/壳/皮/USB-C/XO） | 🟡 | DTS `276-332,536-730,1763-1800`；`kernel.config:22,53`；`persist.img` 温度通道数据 | 早启模块未内置（观察项） | `/sys/class/thermal/*` |
| UFF 指纹（电源/复位/中断） | 🟡 内核 / ⬜ 用户态 | DTS `78-89,2019-2036`；`kernel.config:30`；`oplus-uff-fp.c:370-375`；`persist.img` 有 `fingerprint/fingerprint_cali.bin`、`fp_cali_serial_number.txt` | tail 无 `fingerprint/sensor.conf`、签名 TA、`denial/fingerprint.json`、`gatekeeper`/`secure-storage`；传感器已确认 Goodix GUM 超声，待真机验证 | `ls /dev/fingerprint_dev`、`fprintd-list` |
| USB/Type-C/DP Alt Mode | 🟡 | DTS `335-401,1122-1148,1579-1600`；`kaanapali.dtsi:3926-3960,4943-5035`；`kernel.config:8`；`wcd939x-usbss.c:1004-1008` | 无离线缺口；wcd_usbss 无 reset GPIO 与厂商 `wcd939x_i2c@e` 一致 | `/sys/class/typec/port0/*`、`modetest` |
| 模块自动加载/固件/tail | 🟡 | `devices/infiniti/kernel.config`；`modules-root` 有 `modules.dep.bin`/`modules.alias`；`build-boot.sh:41,53`；`stock-firmware.conf:5-11` | 无 | `lsmod`、`dmesg` 查看固件/驱动加载 |

### 3. 内核 / DTS / 配置证据

#### 3.1 摄像头

- **CAMSS 拓扑**：`camss: isp@9253000`（`kaanapali.dtsi:3999`，`qcom,kaanapali-camss`）的 `port@1/3/4/5` 分别连到外置 CSI2 PHY `csiphy1/3/4/5` 的 `port@1`，PHY 的 `port@0` 再连传感器 endpoint（DTS `1150-1183` 与 `1360-1490`）。主线 `camss_parse_ports()` 在 `non-legacy` 路径下按“camss endpoint → 远端 PHY out → PHY port@0 → 传感器 endpoint”解析（`camss.c:5736-5800`），`camss_detect_legacy_phy()` 通过远端节点名 `phy` 判定；CSI PHY 由 `phy-qcom-mipi-csi2` 驱动（`phy-qcom-mipi-csi2-core.c:477` 匹配 `qcom,kaanapali-csi2-phy`）。
- **I2C/CCI**：`cci0`/`cci1`（`kaanapali.dtsi:4147`）兼容 `qcom,kaanapali-cci` + `qcom,msm8996-cci`，由 `i2c-qcom-cci.c:969-983` 的 `cci_v2_data` 驱动；前摄走 TLMM `i2c9`（`kaanapali.dtsi:799`，带 `qup_i2c9_data_clk` pinctrl）；NU1669 走 GENI master hub `i2c_hub_1`（`kaanapali.dtsi:1022-1085`，`i2c-qcom-geni.c:1441`）。
- **传感器节点与驱动绑定**：
  - OV50D40：`camera@22`（DTS `1198-1228`，CCI0 bus0，CSIPHY1 4-lane D-PHY，MCLK0 24 MHz）；驱动 supply `avdd/dvdd/dovdd` 与 DTS 一致；link-frequency `951000000` 与 `ov50d40.c:27` 一致；DT 自带 `ov50d40.toml` sensor profile。
  - IMX906：`camera@1a`（DTS `1261-1299`，CCI0 bus1，CSIPHY5 3-trio C-PHY，MCLK1 19.2 MHz）；`dovdd/avdd/avdd1p8/dvdd` 齐全；4 个 link-frequency 与 `imx906.c:79-84` 一致；`nvmem-cells = <&camera_main_qsc>` 指向 `eeprom@50` 的 `qsc@2210` 0xc00 字节（DTS `1243-1260`），与 `imx906.c:1994` 期望的 3072 字节一致；`atmel,24c256` 匹配 `at24.c:274`，`fixed-layout` 由 `CONFIG_NVMEM_LAYOUTS=y` 内置。
  - S5KJN5：`camera@2d`（DTS `1320-1352`，CCI1 bus0，CSIPHY3 3-trio C-PHY）；C-PHY link-frequency `998400000` 与 `s5kjn5.c:4386-4394` 匹配；`afvdd`、`vdda`、`vddd`、`vddio` 存在，`vddm`、`vddio1p2` 走 dummy regulator（第 1 节观察项）。
  - IMX709：`camera@10`（DTS `1616-1648`，`i2c9`，CSIPHY4 4-lane D-PHY）；`dovdd/avdd/dvdd` 齐全；link-frequency 与 `imx709.c:63-68` 一致。
  - AF：主摄/长焦 `asahi-kasei,ak7375`（DTS `1235-1241,1312-1318`），超广角/前摄 `dongwoon,dw9719`（`1190-1196,1609-1614`），vdd/vio 供应齐全；`ak7375.c:348-351`、`dw9719` 驱动绑定匹配。厂商 `persist/camera/*_camera_info.bin` 记录每颗摄像头的 VCM Id 等字段，与 DTS 注释“DW9827C 按 AK7375 操作、超广角 JD5516W 按 DW9719”的驱动映射相符（具体设备字段值不在此公开）。
  - 四颗驱动都调用 `v4l2_fwnode_device_parse()` 并注册 `v4l2_ctrl_new_fwnode_properties()`，DT 的 `orientation`/`rotation` 会被 braun 读到（`camera.rs:400-407`）。
- **配置**：`devices/infiniti/kernel.config:38-50` 显式启用四颗 sensor、AK7375/DW9719、AT24；`devices/config infiniti` 确认 `CONFIG_VIDEO_QCOM_CAMSS=m`、`CONFIG_PHY_QCOM_MIPI_CSI2=m`、`CONFIG_I2C_QCOM_CCI=m`、`CONFIG_CLK_KAANAPALI_CAMCC=y`、`CONFIG_MEDIA_CONTROLLER=y`、`CONFIG_VIDEO_V4L2_SUBDEV_API=y`。`modules-root/.../modules.alias` 含 `qcom,kaanapali-camss`、`qcom,kaanapali-csi2-phy`、`sony,imx906`、`ovti,ov50d40`、`samsung,s5kjn5`、`sony,imx709`、`asahi-kasei,ak7375`、`dongwoon,dw9719` 等别名；对应 `.ko.zst` 均在 tail 中。
- **闪光灯**：`&pmh0101_flash`（DTS `1739-1761`）启用 PMH0101 的 `led-0`（sources 1,4，黄色）与 `led-1`（sources 2,3，白色），参数与厂商 DT 一致（手电 500 mA、闪光 2 A、超时 1.28 s）。厂商 DT 还有 `led-2`（4 通道组合），但主线 `qcom,spmi-flash-led.yaml` 限定每个 LED `led-sources` 最多 2 项，当前无法表达，暂不启用；`CONFIG_LEDS_QCOM_FLASH=m`。
- **厂商 persist 标定**：`persist.img` `/camera/` 有 `eeprom_infinitimain_eeprom.bin`、`infinitiultrawide/tele/front_eeprom.bin`、`rear_camera_eeprom_data.bin`、`front_camera_eeprom_data.bin`、`LEDCalibrationData_back.bin`、`master/wide/tele.bin` 等。主摄 QSC 由内核经 AT24 直接读取；其余色彩/对焦/LSC 标定 braun 不解析这些厂商文件，需要真机测量生成 `braun/<id>.toml`（role 文件本次已除外）。

#### 3.2 ADSP 传感器

- `phone.conf:4` `sensors=adsp`，`tail-units` 启用 `hexagonrpcd@adsp.service`；`stock-sensors --dsp adsp` 从 `super` 的 `vendor`（`etc/sensors/config`、`etc/sensors/sns_reg_config`）、`odm`（`etc/sensors/config` 或 `etc/sensor/config`）和 `persist`（`sensors/registry/registry`、`factory_data`）复制到 `/run/hexagonrpcd`，等 `/dev/fastrpc-adsp*` 最多 30 s。
- 本机 `persist.img` 确有 `sensors/registry/registry`（36864 字节）、`sns_reg_version`、`parsed_file_list.csv`，以及 `sensors_list.txt`（含 `accel`、`gyro`、`mag`、`gyro_cal`、`mag_cal`、`proximity`、`wise_rgb`、`ambient_light_rear`、`rgb_rear`、`flicker_rear`、`spectral_rear` 等），说明默认“复制 persist registry”路径适用，不需要 `hexagonrpcd/registry.conf`（该文件只在 barbet 等自编译 registry 的机型存在，若误加会让 OnePlus ADSP 在 `SNS_REG_INIT` 断言）。`stock-sensors` 已含 OnePlus `odm/etc/sensor/config` 路径（hexagonrpcd 补丁 0002）。
- 内核侧：`CONFIG_QCOM_FASTRPC=m`、`CONFIG_QCOM_Q6V5_PAS=m`、`QCOM_Q6V5_ADSP=m`、`QCOM_RPROC_COMMON=m` 均启用；`&remoteproc_adsp` 的 `firmware-name` 与 `fastrpc` 节点（DTS 中 `adsp_rpc_remote_heap_mem` 8 MiB）在树内；`adsp.mdt`/`adsp_dtb.mdt` 在 `stock-firmware.conf` 的 `required` 中，`stock-firmware.sha256` 有基线哈希。
- `steinerd` 通过 D-Bus 按需启动（`services/sensors/steinerd/packaging/org.steinerd.service`）；`phone.conf` 无需 `steinerd=at-boot`，与其他 OnePlus/Kaanapali 机型一致。`phone.conf` README 说明传感器轴即屏幕轴，无需 `steinerd/top`。

#### 3.3 充电 / 电池 / 电量计 / 无线充电

- **PMIC GLINK / qcom_battmgr**：DTS `pmic_glink: pmic-glink`（`335-401`）使用 `oneplus,kaanapali-pmic-glink` + `qcom,kaanapali-pmic-glink`；属性 `monitored-battery`、`oneplus,series-cells = <2>`、`oneplus,wireless-receiver = <&wls_rx>`、`regulator-wls-boost`、`oneplus,wall-input-limit-microamp = <2000000>`、`oneplus,pd-9v-input-limit-microamp = <2000000>`、`oneplus,input-current-limits-microamp = <1500000 900000 500000 0>` 与 `qcom,pmic-glink.yaml` 及 `qcom_battmgr.c` 对应：
  - `oneplus,kaanapali-pmic-glink` 选择 `pmic_glink_oneplus_kaanapali_data`（`pmic_glink.c:449-455`）。
  - OPLUS 电量计：`oneplus,series-cells`（`qcom_battmgr.c:5241`）把固件单节读数换算为 2 串；`oneplus,wireless-receiver`（`qcom_battmgr.c:1166,5248`）注册无线输入；`oneplus,input-current-limits-microamp`（`qcom_battmgr.c:4628`）注册 `qcom-battmgr-input` cooling device，DTS 热区的 `<&pmic_glink 0 3>`（三档限流）与 `<&pmic_glink 4 4>`（停充）与之匹配。
  - 厂商 DT `oplus,adsp-voocphy`、`oplus,mms_gauge`、`oplus,virtual_gauge`、`oplus,vooc` 是 OPlus 私有充电框架；主线以 `qcom_battmgr` 的 OPLUS 分支替代电量计/无线输入/口温限流，**不实现 SuperVOOC/SVOOC 私有快充协议与旁路充电**（`qcom_battmgr.c:4130` 注释仅把非 PD 源识别为 `SuperVOOC/DCP wall charger`，按普通墙充 2 A 处理）。厂商 DT 没有 SC8547 电荷泵节点（使用 `oplus,adsp-voocphy`），因此 `CONFIG_CHARGER_SC8547` 未启用是正确的。
  - `battery: simple-battery` 仅 `charge-full-design-microamp-hours = <3650000>`（2 串，对应标称 7300 mAh），满足 `monitored-battery` 容量需求。
- **BCL**：DTS `&pmih0108_e1 { sensor@4700 }`（`1076-1089`）与 `&spmi_bus0 { pmic@1 { sensor@4700 } }`（`2152-2161`）分别对应 PMIH0108/PMH0101，兼容 `qcom,pmih0108-bcl`/`qcom,pmh0101-bcl`，`qcom-bcl-hwmon.c:1455-1458` 匹配，中断名 `max-min`/`critical` 符合 `qcom,pm7250b-bcl.yaml`；`CONFIG_SENSORS_QCOM_SPMI_BCL=m`（`kernel.config:33`）。厂商 DT 的 PMH0101 BCL 有 3 级告警，本机沿用 bootloader 阈值且主线只建模 2 级。
- **NU1669**：DTS `i2c_hub_1` 下 `wireless-charger@36`（`1650-1668`）与 `nuvolta,nu1669.yaml` 完全对应（`pg-gpios`、`enable-gpios`、`force-pd-gpios`、`tx-supply = <&wls_boost>`、事件中断 GPIO 169）；`CONFIG_CHARGER_NU1669=m`（`kernel.config:63`），驱动 `nu1669-charger.c:767-830` 读取这些 GPIO/regulator 并注册 `POWER_SUPPLY_TYPE_WIRELESS`。厂商 DT `oplus,nu1669@36` 含大块 `oplus,fw_data`（芯片固件镜像），主线驱动只读 SRAM 窗口的 `FW_VER`/状态（`nu1669-charger.c:655-672`）而不下发固件；若芯片断电后不保留固件，无线充电将无法启动，需真机确认（属于需真机/固件项，见 4.3）。
- **厂商 `oplus,adsp-voocphy` / `oplus,mms_gauge` / `oplus,virtual_gauge` 的替代关系**：主线上位由 `qcom_battmgr` 固件接口完成，无需新增主线驱动；其寄存器/策略表（`oplus,virtual_gauge` 的 `batt_capacity_mah = 0x1c84 = 7300`、各种温区曲线）不在主线实现范围内，仅影响私有快充/显示精度。

#### 3.4 热管理

- 热敏通道（DTS `276-332,1763-1800`）：`board_temp`/`skin_temp`/`usb_conn_l/r_temp`/`xo_temp` 走 `pmk8850_vadc` 的 `0x148/0x144/0x274a/0x275e/0x44`，`case_temp` 以 45:55 加权 `0x148` 与 `0x274d`（无线线圈）；通道号与厂商 DT `io-channels = <pmk8850_vadc 0x274a/0x275e>` 一致。驱动为 `qcom-spmi-adc5-gen3`、`generic-adc-thermal`、`thermal-weighted-sensor`，配置 `kernel.config:22,53` 与 base 配置均为 `=m`。
- 热区（DTS `536-730`）：`board-thermal` 4 档齿轮（CPU/GPU cooling maps）、`case-thermal`（仅报告）、`skin-thermal` 90 °C critical、`usb-conn-l/r-thermal` 50 °C 限流/60 °C 停充/70 °C 关机（cooling-device 与 `pmic_glink` 4 档一致）、`xo-thermal` 78 °C 降频/90 °C critical；另 `pmih0108-thermal`/`pmh0101-thermal`/`pm8010-n-thermal` 等 PMIC 热区来自 dtsi。
- 早启观察项：这些传感器/加权驱动均为模块，rootfs 挂载并启动 udev 前不会注册；救援模式或 rootfs 未挂载时只有 PMIC temp-alarm（`CONFIG_QCOM_SPMI_TEMP_ALARM=y`）与 `pmic_glink` 在内核。如果要求救援/充电早启阶段也启用 `skin`/`xo` critical 与口温限流，可在 `devices/infiniti/kernel.config` 将 `QCOM_SPMI_ADC5_GEN3`、`GENERIC_ADC_THERMAL`、`THERMAL_WEIGHTED_SENSOR` 改为 `=y`（本次未改，因不影响正常启动且其他 OnePlus 机型同样为 `=m`）。

#### 3.5 UFF 指纹

- 内核：DTS `fingerprint` 节点（`78-89`）`compatible = "oneplus,infiniti-fingerprint"`，`reset-gpios = <&tlmm 82>`、`interrupt-gpios = <&tlmm 99>`、`vdd-supply = <&vreg_l9b_3p2>`，pinctrl `2019-2036`；`oplus-uff-fp.c:370-375` 匹配，绑定 `oneplus,aston-fingerprint.yaml` 允许 `oneplus,infiniti-fingerprint`；`CONFIG_OPLUS_UFF_FP=m`（`kernel.config:30`），模块与 OF alias 均在 tail。驱动只管理电源/复位/中断（SPI 由 QTEE 持有），misc 设备由 `oplus-uff-fp.c:314` 注册为 `/dev/fingerprint_dev`。
- 厂商参考：`dtbo_a` `fingerprint_dev`（`entry0.dts:3645-3710`）为 `oplus,fp_spi`，IRQ GPIO 99、reset GPIO 82、LDO 3.2 V，与主线一致。
- **用户态缺口（无法离线补齐）**：`phonewave/devices/infiniti/boot/tail/` 没有 `fingerprint/sensor.conf`、`firmware/<trusted-app>`、`denial/fingerprint.json`，`phone.conf` 也未设 `gatekeeper=...`/`secure-storage=...`；`services/fingerprint/README.md` 现有 worker 只有 `uff`（aston Goodix G7s 光学）、`goodix`（nx809j Goodix GUM5228 超声）、`jiiov`、`g6`、`fpc`。传感器家族已确认为 Goodix GUM 屏下超声（`sensor_type=ultrasonic`、`fp_id=G_DOLPHIN_GUM_uff`、`UFF V1.0.0.0`，详见 [`fingerprint-offline.md`](fingerprint-offline.md)）；超声不需要光学 illumination。**worker 选择已由 M58 确定**（[`fingerprint-offline-prep.md`](fingerprint-offline-prep.md) §1）：内核 ABI（`oplus-uff-fp` / `oneplus,infiniti-fingerprint`）只匹配 `uff` worker，`goodix` worker 检查本机不存在的 `tee-fp`/`/dev/tee_fp`，`0032` 已把 `oneplus,infiniti-fingerprint` 加入 `id_table`。仍需从真机 `vendor`/`odm` 确认签名 TA/固件、`Project=`、屏下位置和 `phone.conf` 的 `gatekeeper`/`secure-storage` 后，才能写 `sensor.conf` 与 `denial/fingerprint.json`。

#### 3.6 USB / Type-C / DP Alt Mode

- DTS：`usb-c-connector`（`365-401`）port@0 HS 接 `usb_dwc3_hs`，port@1 SS 接 `usb_dp_qmpphy_out`，port@2 SBU 接 `wcd_usbss_sbu_mux`；`&usb`/`&usb_dp_qmpphy`/`&usb_hsphy` 在 `1122-1148` 启用，eUSB2 repeater 在 `1117-1120` 供电。`&i2c3` 下 `wcd_usbss: typec-mux@e`（`1579-1600`）`compatible = "qcom,wcd9395-usbss", "qcom,wcd9390-usbss"`，`mode-switch`/`orientation-switch`、port@0 接 connector port@2；`wcd939x-usbss.c:1004-1008` 匹配 fallback；绑定 `qcom,wcd939x-usbss.yaml` 允许该写法。厂商 `wcd939x_i2c@e` 只有 `vdd-usb-cp-supply`，无 reset GPIO，和本 DTS 一致。
- 驱动与配置：`kaanapali.dtsi:3926-3960` 的 `usb_hsphy`（`qcom,kaanapali-m31-eusb2-phy` + `sm8750`）、`usb_dp_qmpphy`（`qcom,kaanapali-qmp-usb3-dp-phy` + `sm8750`）分别由 `PHY_QCOM_EUSB2_REPEATER=y`、`PHY_QCOM_QMP_COMBO=y` 支持；`usb` 使用 `qcom,kaanapali-dwc3`（`CONFIG_USB_DWC3_QCOM=y`、`DWC3_DUAL_ROLE=y`、`USB_ROLE_SWITCH=y`）；`pmic_glink` 由 `CONFIG_QCOM_PMIC_GLINK=y`、`CONFIG_UCSI_PMIC_GLINK=y` 提供 UCSI Type-C 端口，`CONFIG_TYPEC_DP_ALTMODE=m` 随 tail 模块自动加载；`CONFIG_DRM_MSM_DP=y` 与 `&mdss_dp0`（DTS `okay`、link-frequencies）配合输出 DP；DP 音频 DAI link 见 `patches/0012` 与 `notes/audio.md` Part 2。
- 与 iceland/nx809j 相比，infiniti DTS 没有在 `&usb` 里显式写 `dr_mode = "otg"` 与 `role-switch-default-mode = "peripheral"`；`kaanapali.dtsi:5003` 已有 `usb-role-switch`，dwc3 默认 `dr_mode=otg`，且真机串口/SSH 已通过 Type-C 枚举（启动日志 acm.usb0），不缺功能；如后续发现拔插角色切换延迟可再显式补默认 peripheral。

#### 3.7 模块自动加载、固件与板级配置

- `devices/infiniti/kernel.config` 把设备自有驱动写为模块（摄像头、AF、EEPROM、NU1669、BCL、指纹、加权热传感器、ADC5、IR 等）；基础驱动（`DRM_MSM_DP=y`、`USB_DWC3_QCOM=y`、`QCOM_PMIC_GLINK=y`、`UCSI_PMIC_GLINK=y`、`PHY_QCOM_QMP_COMBO=y`、`QCOM_SPMI_ADC5=y`、`LEDS_QCOM_FLASH=m`、`BATTERY_QCOM_BATTMGR=m`、`QCOM_FASTRPC=m`、`I2C_QCOM_CCI=m`、`VIDEO_QCOM_CAMSS=m`、`PHY_QCOM_MIPI_CSI2=m`、`TYPEC_DP_ALTMODE=m` 等）来自 `arch/arm64/configs/defconfig`/`qcom.config`/`kaanapali.config`，在 `devices/config infiniti` 临时生成配置与 release 的 `artifacts/kernel.config` 中均确认存在。
- `modules-root/lib/modules/7.3.10/` 带完整 `modules.dep.bin`/`modules.alias`（由 `modules_install` 生成），`image/boot-tail` 整目录打入 tail，`modules.alias` 里摄像头、CSI PHY、CCI、闪光灯、BCL、ADC5、NVMe/传感器、NU1669、`oneplus,infiniti-fingerprint` 的 OF alias 齐全；因此 udev 可按 OF modalias 自动加载，无需 `modules.conf` 手工列表。`build-boot.sh:41,53` 把 GPU、Wi-Fi、蓝牙、VPU 固件与 `OnePlus-15-tplg.bin` 打进 tail。
- `stock-firmware.conf:5-11` 从 `modem` 分区 `image/` 只读提供 `adsp/adsp_dtb/cdsp/cdsp_dtb/modem/modem_dtb/ipa_fws` 到 `qcom/kaanapali/oneplus/infiniti`，`required` 包含 `adsp.mdt adsp_dtb.mdt modem.mdt modem_dtb.mdt ipa_fws.mdt`；`cdsp.mdt`/`cdsp_dtb.mdt` 在 `.sha256` 清单里但没有列为 `required`（缺 CDSP 不影响启动，可接受）。
- 外设驱动中只有 NU1669/相机标定/指纹 TA 涉及仓库外二进制：摄像头、传感器、AF、EEPROM、闪光灯、BCL、指纹电源、USB/DP 驱动都不请求 `request_firmware()`；传感器与相机标定走 `super`/`persist` 只读挂载与用户态服务。

### 4. 本次补丁与剩余项

#### 4.1 已补：`patches/0019-phonewave-braun-infiniti-camera-profiles.patch`

补丁针对 Phonewave 仓库，新增：

- `services/camera/braun/sensors/imx906.toml`、`imx709.toml`（`gain = 16384 / (16384 - code)`，1x–16x，源自 `imx906.c:37-40` / `imx709.c:36-40`）；
- `services/camera/braun/sensors/s5kjn5.toml`（`gain = code / 32`，源自 `s5kjn5.c:40-48`；AE 上限 16x）；
- `devices/infiniti/boot/tail/braun/imx906.toml`（`role = "main"`）、`ov50d40.toml`（`role = "ultrawide"`）、`s5kjn5.toml`（`role = "telephoto"`）。

原因：braun 无 profile 时对 `V4L2_CID_ANALOGUE_GAIN` 采用“最小码视为 1x 的线性模型”，IMX906/IMX709 增益范围最小值为 0（`camera.rs:431-446`），会直接得到 `gain unknown: left as it is`，自动曝光只剩曝光时间和数字增益；OV50D40 已有同名 profile，S5KJN5 若无 profile 会按线性/最小码 0x20 算出正确公式但缺少 `max_gain` 约束。增益公式取自 `imx906.c:37-40`、`imx709.c:36-40`、`s5kjn5.c:40-48`；`max_gain = 16` 与 `camera.rs:20` 的默认上限一致。`black = 64`、`white = 1000` 采用 braun 默认黑/白电平（`camera.rs:17-18`），未按实测调整，保留为需真机标定项。新增文件与现有 profile 格式一致，`braun` 的 `Makefile` 会自动安装 `sensors/*.toml`，tail 打包会自动带入 `devices/infiniti/boot/tail/braun/`。

应用与重建（在 phonewave 仓库）：

```sh
git -C phonewave apply --check \
    /path/to/patches/0019-phonewave-braun-infiniti-camera-profiles.patch
git -C phonewave am \
    /path/to/patches/0019-phonewave-braun-infiniti-camera-profiles.patch
image/pack braun
PERPETUA_BUILD=... PHONEWAVE_KERNEL=... PHONEWAVE_VAULT=... \
    devices/infiniti/boot/build-boot.sh <N>
```

#### 4.2 相机仍缺（需真机/测量）

- 三颗后摄的 `zoom`（视场比）、`[focus]` travel/start、`[[locus]]`、`[[ccm]]`、`[[shading]]`；`persist/camera/*_camera_info.bin` 里有每颗摄像头的出厂 VCM 位置字段（Macro/Inf/Middle Position）和 EFL 字段，可作为真机对焦行程/视场标定的起点（具体数值属于设备专属校准数据，不在此公开），但字段含义与 braun 的 0–1023 行程需对照驱动范围换算。
- 前摄 IMX709 只补了 sensor profile，未加 `devices/infiniti/boot/tail/braun/imx709.toml`（无 role；face 由 DT `orientation = <0>` 判定；色彩标定待真机）。
- 相机 `libcamera` 不在主线使用路径：Denial 的相机栈是 `braun`（`services/camera/braun`，直接走 `qcom-camss` media graph），无需额外 libcamera 配置。

#### 4.3 无线充电 NU1669（需真机确认）

- 厂商 DT `oplus,nu1669@36` 携带 `oplus,fw_data`；主线驱动不下载固件，只在 PG 上升沿读 `FW_VER`/`RPP_TYPE` 日志（`nu1669-charger.c:655-672`）。若真机 `/sys/class/power_supply/wireless*` 不出现或 `dmesg` 无 `on a BPP/EPP pad`，需确认芯片是否内置固件或从厂商分区提取并实现固件下发。
- 磁吸对齐（`oplus,magcvr_mkh100a`，厂商 `entry0.dts:4591`）未适配，仅影响磁吸配件识别，不影响 Qi 充电。

#### 4.4 充电协议（需用户态/新驱动）

- 主线 `qcom_battmgr` 实现 PD 9 V/2 A、旁路（`charge_behaviour=inhibit-charge`）、75/80% 限充、4 档口温限流、无线 Boost 与双串电量显示（PR #102）；SuperVOOC/SVOOC 的高压直充、ADSP voocphy、UFCS/PPS 及充电 IC 策略仍需 OPlus 私有协议支持，不在本次外设审查范围，也未见上游驱动。若需要这些快充能力，属于新驱动/用户态工作量；详见 [`notes/fastcharge.md`](fastcharge.md)。

#### 4.5 指纹用户态（需真机/私有材料）

- 传感器家族已确认为 Goodix GUM 屏下超声（详见 [`fingerprint-offline.md`](fingerprint-offline.md)）；worker 已确定为 `uff`（[`fingerprint-offline-prep.md`](fingerprint-offline-prep.md) §1：内核 ABI 只匹配 `uff`，`goodix` 需本机不存在的 `tee-fp`，`0032` 已加 compatible）；仍需从真机 `vendor`/`odm` 提取签名 TA/固件并确认 `Project=`/屏下位置，然后补：
  - `devices/infiniti/boot/tail/fingerprint/sensor.conf`；
  - 对应签名 TA（候选 `uff_face.*`/`uff_gx.*`/`uff_spi.*`，需 vendor/odm 确认；`goodixfp64.elf` 属 `goodix`/`tee-fp` 路径，当前不适用）；
  - `devices/infiniti/boot/tail/denial/fingerprint.json`（屏下位置/尺寸，光学还需 illumination 配置）；
  - 如用 Goodix/JIIOV；`phone.conf` 增加 `secure-storage=goodix`、`gatekeeper=goodix`/`keymint=qcom` 等（参照 `devices/nx809j/boot/tail/phone.conf`）。
- `persist.img` 的 `fingerprint/` 标定文件保留在手机上，由 `fingerprint` 包的 `calibration` 只读导入，不进仓库。

#### 4.6 早启热管理（可选）

- 如需在 rootfs 挂载前的救援/充电阶段也启用口温限流与 `skin`/`xo` critical，可在 `devices/infiniti/kernel.config` 将 `CONFIG_QCOM_SPMI_ADC5_GEN3`、`CONFIG_GENERIC_ADC_THERMAL`、`CONFIG_THERMAL_WEIGHTED_SENSOR` 由 `=m` 改 `=y`；需重编 Image/modules。当前未改，不影响正常启动。

### 5. 真机验证命令

#### 5.1 摄像头

```sh
dmesg | grep -iE 'camss|csiphy|cci|imx906|imx709|s5kjn5|ov50d40|ak7375|dw9719|at24|nvmem'
lsmod | grep -E 'qcom_camss|mipi_csi2|cci|imx|s5k|ov50|ak7375|dw9719|at24'
ls -l /usr/share/braun/sensors/{imx906,imx709,s5kjn5}.toml \
      /usr/lib/modules/$(uname -r)/braun/{imx906,ov50d40,s5kjn5}.toml
v4l2-ctl --list-devices
media-ctl -p -d /dev/media0
braunctl list
# 预期：4 个 sensor entity、各 CSIPHY/CSID/VFE 链路，且 braun 列出 main/ultrawide/telephoto/front
ls -l /sys/class/leds/*flash*; for l in /sys/class/leds/*flash*; do echo 1 > $l/brightness; sleep 1; echo 0 > $l/brightness; done
```

#### 5.2 传感器 / 霍尔

```sh
systemctl status hexagonrpcd@adsp.service hexagonrpcd-stock-sensors@adsp.service steinerd.service
journalctl -b -u hexagonrpcd@adsp -u hexagonrpcd-stock-sensors@adsp -u steinerd
ls -l /run/hexagonrpcd/sensors/config /run/hexagonrpcd/sensors/registry
steinerctl list   # 或 busctl tree org.steinerd /org/steinerd
evtest            # 开合皮套应出现 SW_LID
```

#### 5.3 充电 / 电池 / 无线 / BCL / 热管理

```sh
for p in /sys/class/power_supply/*; do echo "== $p"; cat $p/uevent; done
cat /sys/class/power_supply/battery/{status,current_now,voltage_now,charge_full_design,capacity}
dmesg | grep -iE 'qcom_battmgr|pmic_glink|nu1669|bcl|thermal|input suspended|connector'
cat /sys/class/typec/port0/{data_role,power_role}
for z in /sys/class/thermal/thermal_zone*; do printf '%s %s %s\n' "$z" "$(cat $z/type)" "$(cat $z/temp)"; done
for h in /sys/class/hwmon/hwmon*; do echo "$h: $(cat $h/name 2>/dev/null)"; done
# 无线充电：放上 Qi 板后
ls /sys/class/power_supply/ | grep -i wireless
dmesg | grep nu1669
```

#### 5.4 指纹

```sh
ls -l /dev/fingerprint_dev; dmesg | grep -iE 'uff|fingerprint'
systemctl status fprintd; fprintd-list "$USER"
```

#### 5.5 USB/Type-C/DP Alt Mode 与模块加载

```sh
ls /sys/class/typec/; cat /sys/class/typec/port0/{data_role,power_role,orientation}
lsusb -t; dmesg | grep -iE 'dwc3|qmp|xhci|ucsi|wcd939x|typec|altmode'
cat /sys/class/drm/card*-*/status
ls /usr/lib/modules/$(uname -r)/modules.{dep,alias}.bin
modinfo -F alias /usr/lib/modules/$(uname -r)/kernel/drivers/media/i2c/imx906.ko.zst
```

### 6. 无法离线完成项汇总

- SuperVOOC/SVOOC、PPS/UFCS/PD-QC 12 V 与 OPlus 私有充电策略/温区曲线（旁路、限充、口温限流已由主线支持）。
- NU1669 芯片固件（`oplus,fw_data`）是否需主机下发；磁吸对齐 `magcvr_mkh100a`。
- ADSP 传感器 stock `vendor`/`odm` 配置与 `persist` 标定实际读取、传感器数据上报与唤醒。
- 签名 TA/固件提取、标定导入、屏下位置与 Gatekeeper/安全存储配置（传感器家族已确认为 Goodix GUM 超声，见 [`fingerprint-offline.md`](fingerprint-offline.md)）。
- 相机色彩/对焦/LSC/视场标定（braun 的 `braun/<id>.toml` 与 sensor `max_gain` 实拍调整）。
- 实际射频/充电/外设功耗、s2idle 恢复与热区触发阈值需真机日志。

## Part 3：相机与显示原厂校色数据（原 notes/color-calibration.md）

最后更新：2026-12-25

适用范围：OnePlus 15（PLK110 / infiniti，SM8850 / kaanapali），AD296 面板（BOE，PanelID `0x00670400`）与四摄（IMX906 / OV50D40 / S5KJN5 / IMX709），mainline linux-perpetua + phonewave。

调查方式（全部只读，未修改分区或设置）：

- 运行中的 stock Android：`su -c` 只读查看 `/mnt/vendor/persist`、`/vendor`、`/odm`、`/sys/kernel/oplus_display`，以及 `dumpsys display` / `SurfaceFlinger`；需要解析的文件只复制到 `$TMPDIR` 临时目录，原位置不改动。
- WSL 离线材料：`device-backup/backup/persist.img`、`panel-dtbo/entry0.dts`（DTBO 反编译）、`refs/op15-modules`（vendor display-driver / display-devicetree）、`linux-perpetua`、`phonewave`。
- 设备唯一数据（面板序列号、CameraSN、QR/SN、persist 原始标定二进制）只在临时副本中检查格式，不写入本仓库；本笔记只记录路径、格式、数量、可用性与方法。

对应补丁：`patches/0024-phonewave-phone-display-color.patch`（phonewave，基于 `eb8a16e`；新增主机端 `tools/phone-display-color`，只解码 QDCM JSON 并在需要时输出 DPU 可用的 DRM gamma LUT，按 `panel_id` 选择面板对应的 QDCM 文件，不含任何设备或面板校准数据）。

### 1. 结论摘要

#### 1.1 显示（AD296）

- **真正可用的静态显示校色数据在 ODM**：`/odm/etc/display/qdcm_calib_data_AD296_P_3_A0020_dsc_cmd_mode_panel.json`（964 567 B，模型级文件，所有 PLK110 相同）。里面是 23 个 QDCM 模式及 `Common` 公共表：
  - `Common.PostBlendGC`：3 通道各 1280 项伽马修正表；前 1024 项是单调的 10-bit 输入→10-bit 输出表（R/G 最大 1023，B 最大 1001），正好匹配 mainline DPU GC 的 1024 项硬件 LUT；后 256 项为 HPM 附加表（0…约 90），DPU GC 不使用。
  - `Common.PostBlendGamut`：17×17×17（4913 节点）三维色域 LUT，每节点 3 个 12-bit（0–4095）R/G/B 输出值，共 14 739 个数值，R 维最快。
  - `Common.PostBlendIGC`：385 项逆伽马表（预定义 `Rec601`）；各模式另有 `Predefined: "sRGB"`/`"Rec601"` 与 385 项元数据。
  - `qdcm_sRGB`/`qdcm_P3` 与所有 HDR 模式显式启用 GC/Gamut/IGC；AD296 的 PCC（3×3 CTM）、DE、Dither、PA（记忆色）在 JSON 中均为关闭。
  - **待确认**：当前 stock 的 SurfaceFlinger 颜色模式为 SRGB（7），`DisplayColorSetting` 显示 303，对应 JSON 里的 `DefaultSRGB`（intent 303），但该模式在 JSON 中 GC/Gamut/IGC 为关闭。因此 stock 日常 SDR 路径究竟由 `Common` 表还是 OPlus displaycolorfeature 生效需实测确认；`Common.PostBlendGC` 仍是唯一可直接对应主线 DPU GC 的实测伽马表。
- **主线无需新内核补丁即可应用 GC 与 CTM**：`linux-perpetua` 的 `sm8750_dspp_sblk` 已定义 PCC 与 GC 两个 DSPP 子块（`drivers/gpu/drm/msm/disp/dpu1/dpu_hw_catalog.c:428-433`），`dpu_crtc.c:2116-2119` 在 `gc.base` 存在时调用 `drm_crtc_enable_color_mgmt(crtc, 0, true, 1024)`，即 CRTC 暴露标准 DRM `CTM` 与 1024 项 `GAMMA_LUT`；`dpu_crtc.c:839-871` 把每项按 10-bit 写入 GC。`patches/0024` 的 `phone-display-color --gamma-lut FILE` 会输出可直接加载的 `struct drm_color_lut[1024]`（每项 `r/g/b/0` 的 10-bit 值左移 6 位）。
- **逐面板数据在 persist，属于设备私有**：
  - `/mnt/vendor/persist/display/demura_config_<panel-hash><bin-id>` 共 5 个（每个 5 301 784 B）、`demura_merged_config_*`（7 680 B）、签名/公钥/校验日志、`demura_product_info.json`、`panel_id`（时间戳字符串）。文件头为 LE u32 `0x4d555241`（"MURA"）、u16 版本 3、u16 bin ID；5 个 bin 与 `BinNum: 5` 对应；数据区尺寸与 636×2772×3（1272 半宽 × 2772 × 3 通道）吻合，属于面板 mura 补偿表，不能提交到公开仓库。
  - `/mnt/vendor/persist/display/Loading_ON_*.odf` 共 5 个（各 510 B，变体 1/2 × 2nit/100nit/max）：4 B 标量 `1.0f` + 21 组（3×u32 RGB 码 + 3×float RGB 亮度 nits）+ 2 B 校验；覆盖白 255、灰 224…0（步长 32）与 Y/C/G/M/R/B 各两档，是面板 loading-effect/APL 相关亮度标定，同样按面板唯一处理。
- **厂商静态配置只在 vendor 镜像**：`/vendor/etc/display_apollo_list_AD296...xml`、`spr_cfg_*`、`ltm_config_*`、`/vendor/etc/displayconfig/display_id_*.xml`（122 点 `screenBrightnessMap`，实测亮度曲线到约 800 nits）以及 `refs/op15-modules/.../display-devicetree/oplus/panel/dsi-panel-AD296-P-3-A0020-*.dtsi`。后者含 loading-effect 页 1E/1F 命令、`oplus,pwm-switch-config = <0x06000067>`，而 `dsi-panel-gamma-compensation-command` 仍是全零占位。

#### 1.2 相机

- **persist 每机标定齐全但为私有/未文档化格式**：`/mnt/vendor/persist/camera/` 有 4 颗摄像头的 EEPROM 镜像（主/长焦各 32 767 B、超广角 16 383 B、前摄 8 447 B）及 `rear_*_camera_eeprom_data.bin` 镜像副本、AF/对焦 DAC、模组信息与二维码、LED、立体视觉/防抖、光谱与 ToF 等标定。原始文件与二维码/SN 都不得公开。
  - EEPROM 头之后（四颗均在 `0xd0` 起）可识别出 17 列镜头阴影（LSC）节点：每节点 5 字节 = 4 个低 8 位 + 1 个高 2 位打包字节（4 路 10-bit，约 0–1023），首行/次行呈对称的亮度渐变；`0xd0–0x524` 的完整 LSC 布局（13 行×17 列×4 通道 10-bit、MSB-first 打包、每 3 行 1 字节 `0xff` 页填充）、镜像映射与次级 13×17 u16 网格已在 Part 5（原 `notes/camera-lsc.md`）离线解码；4 通道 ↔ RGGB 对应、行列方向与光照分组等仍需对照厂商 HAL 或实测确认。
  - 主摄 QSC 在 `eeprom_infinitimain_eeprom.bin` 偏移 `0x2210`、长度 `0xc00`（3072 B），对应 DTBO `qsc_reg_addr = <0x2210>`、`qsc_data_size = <0xc00>`、`write_qsc_addr = <0x1000>`、`eeprom_slave_addr = <0xa0>`；主线 `imx906.c:67-69,1975-2004` 通过 DTS `qsc@2210` nvmem cell 读取并在 remosaic 模式写入 sensor `0x1000`（`imx906.c:1702-1705`）。其余三摄 DTBO 无 QSC 配置，主线 DTS 也只给主摄 `qsc` cell。QSC 是四合一像素灵敏度修正，**不是** CCM/白平衡表。
- **模型级静态调色在 ODM**：`/odm/etc/camera/dng/ColorMatrix1/2_{infinitimain,infinititele,infinitiultrawide}.txt`（各 92 B，9 个浮点的 3×3 相机→XYZ D50 矩阵）、`ToneCurve_*`（256 对曲线点）、`D28HUESATMap_*`/`D65HUESATMap_*`（各 43 200 个数的色相/饱和度表）；`/odm/etc/camera/config/infiniti*`（JSON 调参，含 `SUPER_NIGHT_CCM`、`SUPER_NIGHT_GAMMA/GAMMAY`、`NIGHT_AI_PURERAW_ENABLE_LSC`、`SHADING_TABLE_FIX_NUM_PARAM` 等 104 项）；`CameraHWConfiguration.config`（项目 24831，预映射 `awb_parameter_infiniti*.bin` 等）；`/odm/lib64/camera/` 的 `awb_parameter_infiniti*.bin`（10–46 MB）、`com.qti.tuned.inf*.bin`（4–18 MB）、`lib{aec,af,pd}CustomParam_Cam*.bin` 等 Qualcomm/OPlus 二进制调参。
- **DNG ColorMatrix 不能直接当 braun CCM**：它按 DNG 规范需要 `AsShotNeutral`/`ForwardMatrix` 的完整白平衡与标定流程；直接乘 XYZ→sRGB 得到的矩阵行和不为 1、非对角项过大（物理上不成立）。braun 的 `[[ccm]]` 需要白平衡后的相机 RGB→线性 sRGB 矩阵，应由实测或完整 DNG 流程推导。
- **braun 现状**：`services/camera/braun/src/profile.rs` 的校准文件为 `/etc/braun/<id>.toml`（否则取 `/usr/lib/modules/<release>/braun/<id>.toml`），支持 `role/zoom/rotation/[focus] travel/start/[[locus]] ct,rg,bg/[[ccm]] ct,m[9]/[[shading]] ct,red/green/blue[221]`；`camera.rs:171-221` 固定 `SHADING_COLUMNS=17`、`SHADING_ROWS=13`、`SHADING_NODES=221`；`isp.rs:889-901` 按 mired 插值 CCM。现有 `patches/0019` 只补了 sensor profile 与 role，没有 focus/CCM/locus/shading；本次没有在仓库写入任何设备标定值。

### 2. 显示校色数据

#### 2.1 QDCM 校准 JSON（ODM，模型级）

| 项目 | 内容 |
| --- | --- |
| 路径 | `/odm/etc/display/qdcm_calib_data_AD296_P_3_A0020_dsc_cmd_mode_panel.json`（AA601 对应文件 `..._AA601_P_7_A0020_...`，963 875 B） |
| 大小/格式 | 964 567 B，JSON；顶层为面板名、`Common`、`Version: 3`；各模式含 `Applicability`、`DynamicRange`、`WhitePoint: 6500` 及 `PostBlend*` 字段 |
| 编码 | 各 `PostBlend*` 的十六进制字符串是**按字节对交换**后的 UTF-8 JSON（偶数偏移，个别表为保留首字节后奇数偏移），补丁 0024 的工具同时尝试两种；少数字段是直接 JSON 或二进制 blob |
| 模式 | 23 个：SDR（`CWB_NO_effect`、`Standard/Default/Enhance` × `SRGB/P3`、`GameColorEnhance_*`、`qdcm_sRGB`、`qdcm_P3`、`native`）与 HDR（`d65_hdr*`、`dolby_d65_P3`、`hdr_d73*`） |
| 公共表 | `Common.PostBlendGC`：`Custom.0.lutR/G/B` 各 1280 项；`Common.PostBlendGamut`：`Custom.0` 14 739 个 12-bit 值（4913×3）；`Common.PostBlendIGC`：`Predefined.Rec601` 385 项 |
| 模式开关 | `qdcm_sRGB`（sRGB/Standard）、`qdcm_P3`（P3/Standard）和全部 HDR 模式：GC/Gamut/IGC `enable=true`；`DefaultSRGB`/`StandardSRGB`/`DefaultP3` 等：三者 `enable=false`（可能由 OPlus displaycolorfeature 或其他路径接管，见 §1.1 待确认项） |
| 其他后处理 | `PostBlendPCC`、`PostBlendDE`、`PostBlendDither`、`PostBlendPa`（记忆色肤色/天空/植被均 `enable=false`）、`PostBlendGameBlob`/`HdrBlob` 在 AD296 上无需套用；PCC 无可用 3×3 矩阵 |

QDCM 数据由 stock 的 `vendor.qti.hardware.display.color-service` / `libsdm-color.so`（字符串含 `/mnt/vendor/persist/display`、`qdcm_calib_data`、`Calib_Data`、`disp_user_calib_data`）与 `/odm/lib64/libstc_color_feature.so`（PostBlend Gamma/InverseGamma 配置）消费；`libsnapdragoncolor-manager.so` 读取 `/vendor/etc/snapdragon_color_libs_config.xml`。

#### 2.2 demura 校准（persist，面板唯一）

`/mnt/vendor/persist/display/`：

| 文件 | 大小/数量 | 说明 |
| --- | --- | --- |
| `demura_config_<panel-hash><bin-id>` | 5 个 × 5 301 784 B | 头 8 B：LE u32 `0x4d555241`（"MURA"）、u16 version=3、u16 bin ID；文件名后缀即 bin ID；数据区符合 636×2772×3 的半宽 mura 表尺寸；5 个 bin 对应 `BinNum: 5` |
| `demura_merged_config_*` | 1 个 × 7 680 B | 合并/打包后的参数块（对应所选 bin） |
| `demura_product_info.json` | 189 B | `TimeStamp`、`CameraSN`、`PannelID`、`ManuTime`、`BinNum`、`CheckSum`；含设备/面板唯一标识，私有 |
| `demura_publickey_*`/`demura_signature_*` | 各 5 个 | ECDSA P-256 公钥（PEM 文本）与签名，用于验证 config 文件 |
| `demura_calib_file_journal_*.xml` | 5 个 × 508 B | 含 Qualcomm 版权头的 `DemuraPanelInfo` 记录；私有 |
| `panel_id` | 25 B | 标定时间戳字符串（不是 DDIC panel ID）；私有 |

消费方（stock）：`vendor.oplus.hardware.displaypanelfeature-service`（字符串含 `/mnt/vendor/persist/display/demura_product_info.json`、`/sys/kernel/oplus_display/panel_id`、`/sys/kernel/oplus_display/spr`、`GetDisplayDemuraConfig`、`SetDisplayDemuraConfig`、`demura btb SN`/`demura camera SN`、`APOLLO_BACKLIGHT`）、`vendor.qti.hardware.display.demura-service`（向 `vendor.qti.hardware.display.demura.IDemuraFileFinder` 提供 config/signature/publickey 路径）与 `/vendor/lib64/libdemura_oem_plugin.so`（Demura XML/dbvgain 解析、按 DBV 的增益处理）。

主线当前：DPU 驱动没有暴露 demura LUT 的 DRM 属性或 DSPP demura 块；`refs/op15-modules/.../display-drivers/msm` 中的 demura 支持属于 Qualcomm SDE 侧（`sde_kms.c` splash demura / `iris` PQ），不在 mainline DPU 路径。因此 demura 只能先作为本地私有数据保留，待后续决定是否实现 DPU/demura 加载。

#### 2.3 loading-effect 标定（persist，面板唯一）

`/mnt/vendor/persist/display/Loading_ON_{1,2}_{2nit,100nit,max}.odf`：5 个文件，每个 510 B（`1_100nit`、`1_max`、`2_2nit`、`2_100nit`、`2_max`；变体 1 只有 100nit/max 两档，变体 2 有 2nit/100nit/max 三档）。

格式：4 B `float 1.0`，后接 21 组 24 B（3×u32 小端 RGB 码，后跟 3×float RGB 亮度 nits）以及末尾 2 B 校验。21 组为：

- 全白 255；
- 8 档灰阶 224、192、160、128、96、64、32、0（亮度随档位单调下降）；
- 12 档颜色：Y/C/G/M/R/B 各 255 与 128 两档。

这是按面板亮度点（2nit/100nit/max）测得的 loading-effect/APL 亮度标定，应与 DTBO/`display-devicetree` 的 `qcom,mdss-dsi-loading-effect-*`（页 1E/1F 命令，`dsi-panel-AD296-P-3-A0020-loading-effect.dtsi`）配套使用。主线面板驱动（`0006`）已移植 loading-effect DSI 命令表，但尚无用户态 APL 补偿使用这些 ODF 数据；数据本身面板唯一，保持私有。

#### 2.4 厂商静态面板配置与 sysfs

| 路径 | 大小/格式 | 用途/可用性 |
| --- | --- | --- |
| `/vendor/etc/display_apollo_list_AD296_P_3_A0020_dsc_cmd_mode_panel.xml` | 533 567 B | `Levels apollo="primary" range="1162"`，4675 行 `<Level>`，每行 10 个逗号数值（索引、DBV/电平、6 个归一化系数、末列为亮度值，最高 1800 nits）；APOLLO 背光/亮度表，模型级；主线未实现 |
| `/vendor/etc/spr_cfg_AD296_P_3_A0020_dsc_cmd_mode_panel.xml` | 3 258 B | 4 个 SPR 模式的 `SprConfig`（YYGM、2DAvgPhase1、相位/颜色相位偏移、PBA）；模型级；主线面板驱动不配置 SPR（stock 当前 `spr=0`） |
| `/vendor/etc/ltm_config_AD296_P_3_A0020_dsc_cmd_mode_panel.xml` | 1 789 B | LTM（局部对比/背光控制）参数表；模型级；主线未实现 LTM |
| `/vendor/etc/display_apollo_list_AA601...xml`、`spr_cfg_AA601...xml`、`ltm_config_AA601...xml` | 同上 | AA601 对应文件，AD296 不使用 |
| `/vendor/etc/displayconfig/display_id_*.xml` | 2 个 × 7 273 B | `screenBrightnessMap` 122 点（`value`→`nits`，约 1.0–800 nits），density mapping 等；当前显示 ID 对应文件可由 `dumpsys display` 的 `uniqueId` 匹配；模型级，可作为亮度曲线参考 |
| `/vendor/etc/display/DPU*.xml`、`pipe_config_DPU*.xml` 等 | 若干 | DPU 资源配置，不是色彩校准 |
| `/sys/kernel/oplus_display/*` | sysfs | `panel_id` 读为 3 字节 DDIC ID（`67 04 00`）；`spr=0`、`dither=1`、`high_precision_rscc_set=1`、`hbm=0`、`max_brightness=3515`、`adfr_config=0x6e41`、`temp_compensation_config=0`、`pwm_turbo=0`、`pwm_onepulse=0`、`aor=0`、`dim_alpha=0`。`panel_serial_number`、`panel_btb_sn`、`seed`、`dump_info` 等含设备/面板相关信息，私有 |
| DTBO 反编译 `panel-dtbo/entry0.dts` / `AD296_P_3_A0020.dts` | 文本 | `oplus,dsi-panel-gamma-compensation-command` 为全零占位（`entry0.dts` 对应 0004 说明）；`oplus,pwm-switch-config=0x06000067`、`pwm-switch-mode1-states-info=<2 1162 0>`；loading-effect 命令与 vendor dtsi 一致 |

**主线应用方式**：

1. **SDR 伽马（可立即使用）**：用 `patches/0024` 的 `phone-display-color` 从 ODM QDCM JSON 取出 `Common.PostBlendGC.Custom.0` 的前 1024 项，写为 `struct drm_color_lut[1024]`（每项小端 `r,g,b,0`，10-bit 值 `<< 6`）；在合成器或 DRM 工具中设置主 CRTC 的 `GAMMA_LUT` 属性即可由 DPU GC 生效。主线 DPU 对 1024 项按 `drm_color_lut_extract(..., 10)` 取 10-bit，与 QDCM 表位深一致。
2. **CTM（可选）**：DPU PCC 接受 3×3 矩阵，DRM `CTM` 元素为 S31.32 定点、驱动转成 18-bit S3.15（`dpu_crtc.c:811-835`）。AD296 的 QDCM PCC 未启用，JSON 只有 `WhitePoint: 6500`；如后续实测白点/色域偏差，可测出校正矩阵后通过同一 `CTM` 属性加载。
3. **面板内部 gamma**：主线面板驱动的 `gamma_compensation` sysfs（`0004`）仍然发送 DTBO 全零占位序列，不要启用；DPU GC 是独立的 post-blend 路径，不依赖该面板命令。
4. **SPR/LTM/demura/loading-effect**：主线 DPU 目前只暴露 PCC(CTM)+GC(GAMMA_LUT)，没有 IGC、3D LUT、demura、LTM 或 APL 补偿属性；这些表暂不接入。QDCM 的 `PostBlendGamut`（17³）/`PostBlendIGC` 可在以后补 DSPP 子块，或由合成器做 3D LUT 映射。

### 3. 相机校色数据

#### 3.1 persist 标定清单（`/mnt/vendor/persist/camera/`，只读可得，均为设备私有/需按字段判断）

| 文件 | 大小 | 格式/内容 | 主线可用性 |
| --- | --- | --- | --- |
| `eeprom_infinitimain_eeprom.bin` | 32 767 B | 模组头 + QR/SN + 多块标定；`0x2210` 起 0xc00 B QSC；`0xd0` 起为 4 通道 10-bit 打包的 17 列 LSC 行（见 §3.2、Part 5） | 主摄 QSC 已由 `imx906.c` nvmem 读取；LSC 与次级网格已离线解码（Part 5），待生成/验证 braun shading |
| `eeprom_infinititele_eeprom.bin` | 32 767 B | 同上结构（无 QSC）；含 LSC 与模组标定 | LSC 已解码（Part 5）；其余为私有 |
| `eeprom_infinitiultrawide_eeprom.bin` | 16 383 B | 同上结构（无 QSC） | 同上 |
| `eeprom_infinitifront_eeprom.bin` | 8 447 B | 同上结构（无 QSC）；LSC 行在 `0xd0` 起连续可辨 | LSC 已解码（Part 5）；其余为私有 |
| `rear_camera_eeprom_data.bin`、`rear_second_camera_eeprom_data.bin`、`rear_third_camera_eeprom_data.bin`、`front_camera_eeprom_data.bin` | 32 767 / 16 383 / 32 767 / 8 447 B | 与上述 4 个 eeprom 文件头部/大小对应（镜像副本） | 同上 |
| `Rear_camera_info.bin`、`Rear_second_camera_info.bin`、`Rear_third_camera_info.bin`、`Front_camera_info.bin` | 240 / 246 / 238 / 238 B | 文本键值：`SensorName`、`EepromName`、`SensorVersion`、`VCM Id`、`Lens Id`、`QrCode`、`Macro/Inf/Middle Position`、`EFL`、`Macro/Inf Distance` | `Macro/Inf Position` 可生成 braun `[focus] travel`（需按单位换算/方向验证）；`QrCode` 私有 |
| `rear_camera_af_code.json`、`rear_second_camera_af_code.json`、`rear_third_camera_af_code.json` | 464 / 455 / 463 B | JSON：`mCameraId`（2/3/4）、`mModuleInfDac`、`mModuleMacroDac`、`mPhoneInfDac`、`mPhoneMacroDac`、重力/温度补偿、`mQrCode` | 对焦行程/温漂标定来源；设备私有，仅本机使用 |
| `DAC_code.bin`、`mtDAC_code.bin`、`mwDAC_code.bin`、`mtDAC105_code.bin` | 各 8 B | 两个 u16（双/多摄 AF DAC 基准） | 私有，AF 调参参考 |
| `mas_calibration.txt`、`cam_tele_gyro_offset.txt`（及 `_bak`） | 各 85 B | NUL 分隔的 17 个 16-bit 值（OIS/陀螺/磁校准相关） | 私有；主线 OIS/防抖尚未接入 |
| `LEDCalibrationData_back.bin`、`rear_camera_1_dual_led_calibration.bin`、`rear_camera_2_dual_led_calibration.bin` | 各 16 B | u32 + 3×float（LED 颜色/增益校准） | 私有；闪光灯白平衡参考 |
| `mwStereoParams*.bin`、`mtStereoParams*.bin`、`stereoParams_aftersale.bin` | 3 230 / 2 578 B | 双摄立体标定（主-超广/主-长焦），/odm 有同名副本 | 私有；braun 未做立体 |
| `spectrum_cali_data` | 2 996 B | JSON：`cali_3000k_data`/`cali_6000k_data`/`cali_gold_*` 全为零，`cali_average_data` 有 28 个非零 gain 值（F1..F8 光谱通道） | 仅光谱传感器（TCS3449）校准，不是相机 CCM/LSC |
| `spectrum_sn.json`、`spectrum_test_data`、`spectrum_sensor_sn.json` | 33 / 1 844 / 10 B | 光谱传感器 SN/测试/校准数据 | 私有 |
| `rear_camera_SN.bin`、`rear_second_camera_SN.bin`、`rear_third_camera_SN.bin`、`front_camera_SN.bin` | 各 23 B | 摄像头 SN | 私有，禁止公开 |
| `master.bin`、`wide.bin`、`tele.bin`、`*_aftersale.bin` | 各 42 B | 文本行（版本、模组 ID、VCM/AF 与 QR 字符串） | 私有 |
| `tof8801_clock_trim.bin`、`tof8801_fac_calib.bin`、`tof_result.json`、`laser_*.txt`、`cam_tele_gyro_offset.txt` | 5–843 B | ToF/激光/防抖标定 | 私有；未接入 |
| `dual_calibration/`、`front_dual_calibration/`、`megvii/` | 空目录 | — | — |

另 `/mnt/vendor/persist/engineermode/test_record/` 有 `DE_MURA_PANEL_TEST`、`DE_MURA_PHONE_TEST`、`LCD_COLOR_TEST`、`LCD_BACKLIGHT_TEST`、`CAMERA_TEST`、`*_FLASH_CALIBRATE_TEST` 等工厂测试记录（测试结果，不是标定表）。

#### 3.2 EEPROM 结构要点

- 文件头（约 `0x00–0xcf`）：版本/模组字段、`VCM Id`/`Lens Id`（与 `*_camera_info.bin` 对应）、镜头/对焦相关小端 u16 表；`0xb0` 附近是 QR/模组二维码字符串（私有）；四颗摄像头布局相似。
- 从 `0xd0` 起为完整的 **13 行 × 17 列 × 4 通道 10-bit** LSC 表（四颗摄像头相同）：每节点 5 字节，行 = 17×5 = 85 B，每 3 行后有一个 `0xff` 页填充字节（第 4 行起为 `0x125`/`0x17a`/`0x1d0`…，到 13 行结束于 `0x524`；并非与其它块交错）。**高 2 位为 MSB-first**：

  ```text
  byte0..3 = 通道 0..3 的低 8 位
  byte4    = 通道 0..3 的高 2 位，依次位于 bit7-6 / 5-4 / 3-2 / 1-0
  value[c] = byte[c] | (((byte4 >> (6 - 2*c)) & 3) << 8)
  ```

  原 LSB-first 公式（`>> (2*c)`）只在对称高字节时碰巧成立。按 MSB-first 解码后四颗摄像头 221 个节点均平滑对称、中心达 1023；完整布局、后续 13×17 u16 网格及未决问题见本文 Part 5（原 `notes/camera-lsc.md`）。**尚未确认**：4 通道 ↔ RGGB 对应、行列方向、u16 网格语义与光照分组；在对照 stock 效果/实测前不要按固定偏移生成 braun 标定文件。
- 主摄 QSC：`eeprom_infinitimain_eeprom.bin[0x2210:0x2e10]`（3072 B）。`panel-dtbo/entry0.dts:21349-21692` 的 `qcom,eeprom0`/`cam-sensor0` 给出 `enable_qsc_write_in_advance=1`、`qsc_reg_addr=0x2210`、`eeprom_slave_addr=0xa0`、`qsc_data_size=0xc00`、`write_qsc_addr=0x1000`；`linux-perpetua/arch/arm64/boot/dts/qcom/kaanapali-oneplus-infiniti.dts:1306-1342` 的 `eeprom@50` + `camera_main_qsc: qsc@2210` 与之对应。QSC 是 sensor 内部四像素灵敏度修正，不是色彩矩阵，已由主线 `imx906.c` 处理。
- 其余标定块（AWB/CCM/PD/AF 等）在 EEPROM 后的位置与编码未在 vendor OSS 中定义；Qualcomm/OPlus 的 `libmmcamera_*`/`com.qti.sensormodule.*` 与 `awb_parameter_*` 二进制才是其消费方。

#### 3.3 ODM/vendor 静态调色（模型级，不是逐机标定）

| 路径 | 格式/规模 | 说明与可用性 |
| --- | --- | --- |
| `/odm/etc/camera/dng/ColorMatrix1/2_{infinitimain,infinititele,infinitiultrawide}.txt` | 各 92 B，9 个逗号浮点 | DNG 3×3 相机→XYZ D50 矩阵（1/2 对应两个标定光源）；无前摄；不能直接作为 braun CCM（需完整 DNG 白平衡/前向矩阵或实测校准） |
| `/odm/etc/camera/dng/{D28,D65}HUESATMap_*`、`ToneCurve_*` | HUESAT 各 43 200 个数；ToneCurve 256 对（2 302 B） | DNG 渲染用色相/饱和度表与色调曲线；模型级参考 |
| `/odm/etc/camera/config/infiniti{main,tele,ultrawide,front}` | JSON，各 20–35 KB | 104 项调参：`SUPER_NIGHT_CCM`（程序默认单位阵）、`SUPER_NIGHT_GAMMA/GAMMAY`、`NIGHT_AI_PURERAW_ENABLE_LSC`、`SHADING_TABLE_FIX_NUM_PARAM`、`TR_SUPPORT_SET_FACECCM_PARAMS`、`HYBRIDRAW_SR_GAMMA_X` 等；模型级，含少量标量/曲线，不等于完整 CCM/LSC 表 |
| `/odm/etc/camera/CameraHWConfiguration.config` | 312 KB 文本 | `[Project Info] Project = 24831`、`SensorNameList`、`[PreMmapRanges]` 列出 `awb_parameter_infiniti*.bin`、`libaec/af/pdCustomParam_Cam*.bin` 等路径与区间；模型级 |
| `/odm/etc/camera/OplusSingleDefault.xml`、`OplusMultiDefault.xml`、`OplusSATPortrait.xml` | 22–34 KB XML | OPlus CHI 管线描述（节点/端口/PruneRule，含 `3DLutPreview`/`3DLutVideo` 开关）；模型级；不含具体 LUT 数据 |
| `/odm/etc/camera/DitherTabU8`、`neon_yuv_LUT_64.bin`、`*_mapxy_33x25.bin`、`distortionParams.bin`、`mtStereoParams*.bin`、`mwStereoParams*.bin`、`video_facelut*.json`、`video_MLFT_Post_*.json` | 6.6 KB–819 KB / 1–2 MB | 抖动、YUV 转换 LUT、畸变网格（33×25×2 float）、立体参数、视频 AI LUT 等；模型级/二进制，braun 目前不使用 |
| `/odm/lib64/camera/awb_parameter_infiniti{main,ultrawide,tele,front}.bin` | 10 657 764–45 693 096 B | Qualcomm AWB 参数二进制（PreMmapRanges 预映射）；模型级，需 QCOM AWB 算法解析；不可直接用于 braun |
| `/odm/lib64/camera/com.qti.tuned.{infmain,inftele,infultrawide,inffront}.bin`、`com.qti.sensormodule.infiniti*.bin`、`lib{aec,af,pd}CustomParam_Cam*.bin` | 0.4–17.7 MB / 3.9–17.8 MB | QCOM/OPlus 调参/模组/3A 参数二进制；模型级；不可直接读成 CCM/LSC |
| `/vendor/lib64/camera/com.qti.tuned.default.canoe.bin` 等 | 1–1.3 MB | QCOM 默认调参（非 PLK110 专用） |

#### 3.4 与 braun 的对应关系

- braun 需要的每机数据与来源：
  - `role`/`zoom`/`rotation`：`patches/0019` 已补 role；`zoom` 与 `rotation` 可按 `*_camera_info.bin` 的 EFL/视场或 DT `orientation`/`rotation` 核对。
  - `[focus] travel`/`start`：`Rear_camera_info.bin` 的 `Inf Position`/`Macro Position`/`Middle Position` 及 `rear_*_af_code.json` 的 `mModule*Dac`/`mPhone*Dac` 是逐机对焦 DAC；可在本机生成 `/etc/braun/<id>.toml` 的 `travel`/`start`，并做 AF 扫频验证方向与夹取范围。不要把这些数值写进 `devices/infiniti/boot/tail/` 公共文件。
  - `[[shading]]`：来源应为 EEPROM 的 17×13 四通道 LSC（§3.2）或本机实测；braun 需要 `red/green/blue` 各 221 个增益（通常以中心/最大值为基准取倒数并归一化），并可按多组光照分块提供多个 `ct`。解析器完成前只记录方法，不生成猜测数据。
  - `[[ccm]]` 与 `[[locus]]`：ODM DNG 矩阵不能直接换算为 braun CCM（§1.2）；locus（灰点 R/G、B/G 随色温）与 CCM 需用灰卡/ColorChecker 在至少两个光源（如 2800 K、6500 K）实测，或用完整 DNG 流程推导后验证。`config/infiniti*` 的 `SUPER_NIGHT_CCM` 只是程序占位，不是标定 CCM。
  - QSC 已由内核 `imx906` 处理，无需 braun 配置。
- 现状：braun 在无校准文件时使用灰世界白平衡 + 原始颜色 + 无 LSC（`camera.rs:194-205`），`/etc/braun/<id>.toml` 覆盖 tail 文件。建议本机先补 focus，再测 shading/CCM/locus 后写入私有 `/etc/braun/` 或私有 tail 数据，仓库只保留 role/profile（`0019`）。

### 4. 提取与验证命令

以下命令只读；输出先写入 `$TMPDIR`（Termux 的临时目录），检查完删除，`panel_serial_number`/`panel_btb_sn`/`demura_product_info.json`/`camera/*_SN.bin`/`af_code.json` 不打印到公开日志。

```sh
# 显示：persist 与 vendor/odm 清单（不打印序列号/标定内容）
su -c 'ls -la /mnt/vendor/persist/display /odm/etc/display /vendor/etc/displayconfig'
su -c 'cat /sys/kernel/oplus_display/panel_id; cat /sys/kernel/oplus_display/spr; cat /sys/kernel/oplus_display/max_brightness'

# 取一份临时副本（面板唯一文件留在 $TMPDIR，不提交）
D=$TMPDIR/colormatch; mkdir -p "$D"
su -c 'cat /odm/etc/display/qdcm_calib_data_AD296_P_3_A0020_dsc_cmd_mode_panel.json' > "$D/qdcm_AD296.json"
su -c 'cd /mnt/vendor/persist/display && tar cf - demura_config_* demura_merged_config_* Loading_ON_*.odf' | tar xf - -C "$D"

# 显示：解码 QDCM 并生成 DPU GC 1024 项 DRM gamma LUT（需补丁 0024）
tools/phone-display-color --file "$D/qdcm_AD296.json" --mode qdcm_sRGB --gamma-lut "$D/gc.lut"
# 或直接从 stock Android 读取（只读 SSH；按 /sys/kernel/oplus_display/panel_id 选择：
#   67 04 00 → 匹配文件名中的 AD296，避免与同时存在的 AA601 QDCM 文件混淆）
tools/phone-display-color HOST --mode qdcm_sRGB --gamma-lut "$D/gc.lut"
# 多个候选且 panel_id 未知/无匹配时工具会报错退出，需显式指定 --panel AD296/AA601：
tools/phone-display-color HOST --panel AD296 --mode qdcm_sRGB --gamma-lut "$D/gc.lut"
# 本地模拟多文件选择（不依赖手机）：root 内含 sys/kernel/oplus_display/panel_id 与
# odm/etc/display/qdcm_calib_data_{AA601,AD296}_...json，DISPLAY_COLOR_ROOT 指向该 root
DISPLAY_COLOR_ROOT="$D/mockroot" tools/phone-display-color --local \
  --mode qdcm_sRGB --gamma-lut "$D/gc.lut"
# 校验：8192 B = 1024 × struct drm_color_lut(4×u16)
stat -c '%s' "$D/gc.lut"; xxd -l 32 "$D/gc.lut"

# 相机：persist 清单（只列大小/格式，不输出内容）
su -c 'ls -la /mnt/vendor/persist/camera'
su -c 'for f in /mnt/vendor/persist/camera/eeprom_infiniti*eeprom.bin; do s=$(stat -c%s "$f"); echo "$f $s"; done'

# 主摄 QSC 偏移与长度（只读样本，不打印整表）
su -c 'xxd -s 0x2210 -l 16 /mnt/vendor/persist/camera/eeprom_infinitimain_eeprom.bin'
# 解码一个 EEPROM LSC 节点（5 字节 → 4×10-bit；合成示例，实际从本地文件读取）
python3 - <<'EOF'
b = bytes([0x12, 0x34, 0x56, 0x78, 0x9b])   # 合成字节，非设备数据
v = [b[i] | (((b[4] >> (6 - 2*i)) & 3) << 8) for i in range(4)]   # MSB-first（见 §3.2 / Part 5）
print(v)                                      # [530, 308, 598, 888]
EOF

# 当前 stock 颜色模式/亮度映射（只读）
su -c 'dumpsys display | grep -i -E "ColorMode|mActiveColorMode|mNits|mSupportedColorModes"'
su -c 'dumpsys SurfaceFlinger | grep -i -A8 "color modes"'
```

补丁验证（离线）：`git apply --check` 在 phonewave `eb8a16e` 通过；`sh -n tools/phone-display-color` 通过；在临时副本的 AD296 QDCM JSON 上运行 `--mode qdcm_sRGB --gamma-lut` 输出 8192 B，LUT 前 1024 项与源表相等（10-bit 左移 6 位）；模式选择/空模式错误路径已验证。多面板选择用本地模拟 root 验证：同时放置 AA601 与 AD296 两个 QDCM JSON、`panel_id` 为 `67 04 00` 时 `--local` 选中 AD296；`--panel AA601` 选中 AA601；`panel_id` 未映射且有多个候选时报错退出（rc=1）；只有一个候选时自动选中；`panel_id` 为 AD296 但没有 AD296 文件时报错退出（rc=1）。

### 5. 隐私规则

**禁止提交到公开仓库**：

- persist/display：`demura_config_*`、`demura_merged_config_*`、`demura_signature_*`、`demura_publickey_*`（公钥本身虽非秘密，但文件名/内容与面板哈希关联）、`demura_calib_file_journal_*.xml`、`demura_product_info.json`、`panel_id`、`Loading_ON_*.odf`；
- 运行时 sysfs：`panel_serial_number`、`panel_btb_sn`、`seed` 等可能关联面板的字段不要整段粘贴日志；
- persist/camera：全部原始 EEPROM/QSC、`*_camera_info.bin`（含 QrCode）、`rear_*_af_code.json`、`*_SN.bin`、`master/wide/tele*.bin`、`mas_calibration.txt`、`cam_tele_gyro_offset.txt`、`LEDCalibrationData*`、`spectrum_*`、`tof*`、`laser_*`、`*StereoParams*`；`distortionParams.bin`/`*_mapxy_*` 若来自本机测量也不公开；
- 面板/相机二维码字符串、CameraSN、PannelID、IMEI/IMSI/ICCID/MAC 等任何标识。

**可以公开**：文件路径、大小、魔数/头结构、字段名、表项数/位深/范围、模式名、格式说明、无数据的解析/应用工具代码（如 `patches/0024`）、静态 OSS/vendor 配置的路径与用途。需要保存本机原始副本时放在私有 `.summary`/vault（不纳入 git），分析用 `$TMPDIR` 临时副本并在结束前删除；提交前用 `git status` 检查没有临时产物。

### 6. 后续步骤

1. **显示 SDR 校准落地**：用 `patches/0024` 的 `phone-display-color` 生成 `gc.lut`；在 Denial 合成器或 DRM 测试工具中把它设到主 CRTC 的 `GAMMA_LUT`，与 stock 同亮度、同测试图对比灰阶/色块，并用亮度计/色度计测量验证；确认 stock 默认 `DefaultSRGB` 路径是否与 `Common.PostBlendGC` 一致（§1.1）。如果白点或色域偏差明显，再按实测求 3×3 CTM 通过 `CTM` 加载。
2. **braun 本机校准**：
   - 先用 `Rear_camera_info.bin`/`af_code.json` 生成四颗摄像头的 `[focus] travel/start`，在真机验证 AF 扫频；
   - 完成 EEPROM 4×10-bit 17×13 LSC 解析（或在受控光源下实测 shading），转换为 braun `[[shading]]`（17×13，按色温）并先写入私有 `/etc/braun/<id>.toml` 验证；
   - 用灰卡/ColorChecker 在两个以上色温下测 locus 与 CCM，写入私有校准文件；不要把 ODM DNG ColorMatrix 直接当 CCM。
3. **demura / loading-effect**：目前仅有私有原始数据，主线无 DPU 消费接口；如需移植，先研究 `demura_config`（"MURA" v3、5 bin、636×2772×3 数据区与签名验证）和 ODF/loading-effect 状态机，只在本地加载面板对应 bin，不能提交或跨设备共用。`Loading_ON_*.odf` 与 `oplus_display` 的 loading-effect/APL 路径可结合 `0006` 的 DSI loading-effect 命令做后续实现。
4. **QDCM HDR/3D LUT/IGC**：`PostBlendGamut`（17³ 12-bit）与 `PostBlendIGC`（预定义 sRGB/Rec601）暂无主线 DSPP 子块，保留为后续 DPU/IRIS 或合成器 3D LUT 的数据来源；HDR 模式还有 `HdrBlob`/GameBlob，当前不适用。
5. **相机模型调参**：`config/infiniti*` 与 ODM 二进制（`awb_parameter_*`、`com.qti.tuned.*`）属于 QCOM/OPlus 算法格式，主线 braun 不解析；若要复用其中静态 AWB/CCM 趋势，需要先确定文件格式与许可证，且仍不能替代逐机 CCM/LSC 校准。

### 7. 剩余缺口与风险

- **QDCM 生效模式未实测**：JSON 中 `DefaultSRGB`（当前 SF 显示 303）关闭了 GC/Gamut/IGC，而 `qdcm_sRGB`/`qdcm_P3` 开启；需在真机确认 stock 实际生效的表，避免把 `Common` 表当作与 stock 完全一致的默认伽马。
- **DPU 能力限制**：主线 DPU 只支持 PCC+GC（`sm8750_dspp_sblk`），无 IGC/3D LUT/demura/LTM/APL；`GAMMA_LUT`/`CTM` 需由合成器或一个显式的 DRM 设置路径加载，当前仓库尚无自动加载服务（0024 只提供主机端解码/LUT 生成）。
- **面板内部 gamma 占位**：DTBO 的 `oplus,dsi-panel-gamma-compensation-command` 全零，0004 的 `gamma_compensation` sysfs 不要开启；真正面板 gamma 校准可能要通过 DPU GC/实测完成。
- **EEPROM 完整布局（部分已解码，其余仍未公开）**：LSC 的 `0xd0–0x524` 完整布局（13 行×17 列×4 通道 10-bit、MSB-first 打包、每 3 行 1 字节 `0xff` 页填充）、镜像映射、主摄 QSC 与次级 13×17 u16 网格已离线解码（见 Part 5，原 `notes/camera-lsc.md`）；4 通道 ↔ RGGB 对应、行列方向、u16 网格语义/光照分组，以及后续 AWB/CCM/PD/AF 等块仍未完全反解，需厂商 HAL 参考或逐项对照/实测，不能凭偏移直接产出 braun 文件。
- **DNG ColorMatrix 不是 braun CCM**：缺少 `AsShotNeutral`/`ForwardMatrix`，直接换算结果非物理；不能作为现成 CCM 提交。
- **未验证项**：本次只做静态/只读检查，未在 mainline 真机上加载 GC LUT 或写入 braun 校准；所有数值/格式需真机验证后再使用。

## Part 4：运行中 Android 厂商侧只读基线（原 notes/android-vendor-baseline.md）

最后更新：2026-12-25

范围：对当前运行中的 crDroid 13.1（OnePlus 15 / PLK110，root 可用）做一次纯只读采集，
作为 mainline 驱动、UCM、充电/快充和板级打包的对照基线。采集期间只执行读取命令（`su -c`
读取 root-only sysfs/proc），未修改任何 sysfs、设置或分区，未打开 `/dev/media*` ioctl，
未复制完整 dmesg，也未记录序列号、chipid、MAC、IMEI、指纹二维码或面板序列号。

原始输出（私有，**未提交**）：本地私有 `.summary/PLK110-denial/android-baseline/` 目录
（按 `general/ power/ audio/ camera/ sensors/ wireless/ display/ thermal/ usb/ storage/`
分目录，47 个文件、462,563 bytes（约 452 KiB））。本文件只保留脱敏摘要与对照结论。

采集时间：2026-12-25 10:28–10:32（Asia/Shanghai）。

### 1. 采集环境

| 项 | 值 |
| --- | --- |
| 设备 | `ro.product.model=PLK110`，`ro.product.device=OP60FFL1`，`ro.crdroid.device=infiniti` |
| 系统 | crDroid 13.1（`ro.crdroid.build.version=13.1`，`ro.crdroid.display.version=v13.1-20261126`，`ro.crdroid.version=17.0`），Android 17 |
| 厂商底包 | `CP2A.260605.016`，`OnePlus/CPH2745IN/OP611FL1:17/...:user/release-keys` |
| SoC | `SM8850` / `canoe`；`/sys/devices/soc0`: `Snapdragon`、`CANOE`、`soc_id=660`、`revision=2.0` |
| DT model | `Qualcomm Technologies, Inc. Canoe MTP,infiniti` |
| 内核 | `6.12.81-android16-6-gf4c1a270b7b0-4k`，`#2 SMP PREEMPT Tue Dec 15 11:30:58 CST 2026 aarch64`，clang 19.0.1（pgo/bolt/lto）；厂商 Android 内核，与 mainline `kernel_common-6.12.81` 同版本线 |
| 启动槽 / 校验 | `slot_suffix=_b`，`dtb_idx=6`，`dtbo_idx=5`，`flash.locked=1`，`vbmeta.device_state=locked`，`verifiedbootstate=green`（cmdline 里另有 `oplusboot.verifiedbootstate=orange`，两处不一致，原样记录） |
| 权限 | `su -c`（KSU，`u:r:ksu:s0`） |

#### 1.1 `/proc/cmdline`（脱敏摘录）

```text
console=ttynull ... bootconfig android_arch_task_struct_size=512 loglevel=6 log_buf_len=512K
cpufreq.default_governor=performance ... kvm-arm.mode=protected ... pcie_ports=compat
phx_rus_conf.main_on=1 phx_rus_conf.recovery_method=2 ... oplusboot.mode=reboot
oplusboot.prjname=24831 oplusboot.sku=23 oplus_region=151 oplusboot.rpmb_enabled=1
oplusboot.secure_type=3 device_info.ddr_info=1|10|0|6|16 escape_mode=0
oplusboot.verifiedbootstate=orange
msm_drm.dsi_display0=qcom,mdss_dsi_panel_AD296_P_3_A0020_dsc_cmd:PanelID-0x00670400:PanelSN-<redacted>:PcbVersion-0x28:
oplus_bsp_tp_custom.dsi_display0=mdss_dsi_panel_AD296_P_3_A0020_dsc_cmd:synaptics-s3910
touch_panel0=0:synaptics-s3910:boe rootwait ro init=/init silent_boot.mode=nonsilent
```

### 2. 充电与电源

#### 2.1 现场状态

采集时接有线充电器（`dumpsys battery` 报 `AC powered: true`）。`oplus_chg` 侧
`adapter_power=120000`、`cpa_power=120000`、`ui_power=120000`（按 OPLUS sysfs 约定为 mW 档，
本次只记录原值）、`protocol_type=6`、`fast_chg_type=6`、`ppschg_ing=4`、`ppschg_power=120`、
`voocchg_ing=0`、`charge_technology=14`；未做协议抓包，枚举值语义需对照 OSS 源码。

`/sys/class/power_supply` 摘要：

```text
battery:  capacity=45  status=Charging  charge_type=Fast  health=Good
          charge_full=6080000  charge_full_design=7300000  charge_now=8067  charge_counter=2582000
          voltage_now=4006000  voltage_max=4006000  voltage_ocv=4510000
          temp=363  current_now=-3304  cycle_count=456  technology=Li-ion  model_name=oplus battery
usb:      online=1  type=USB_DCP  usb_type=Unknown SDP DCP CDP ACA [C] PD PD_DRP PD_PPS BrickID
          voltage_now=8077000  voltage_max=10000000  current_max=2000000  input_current_limit=2000000  current_now=0
wireless: online=0  present=0  voltage_now=0  current_now=0  temp=363
ucsi-source-psy-soc:pmic-glink:ucsi-glink1: online=1  type=USB  usb_type=[C] PD PD_PPS
          voltage_now=5000000  voltage_max=5000000  current_max=1500000
```

`/sys/class/oplus_chg` 摘要（`battery` / `common` / `usb` / `wireless`）：

```text
battery:  battery_type=silicon_1  design_capacity=7300  battery_fcc=6630  battery_qmax=3688
          battery_rm=2584  battery_soh=100  battery_cc=456  chip_soc=43  fast_charge=1
          cool_down=7  recharge_soc=0,100  ship_mode=0  vbat_uv=2910
          get_three_level_term_volt=first_term_volt=2910,second_term_volt=2885,third_term_volt=2760
          ppschg_ing=4  ppschg_power=120  voocchg_ing=0
common:   adapter_power=120000  cpa_power=120000  device_power=120000  ui_power=120000
          protocol_type=6  plc=status=2  deep_dischg_counts=306  smartchg_soh_support=1
usb:      fast_chg_type=6  power_role=0  typec_cc_orientation=2  otg_online=1  otg_switch=0
          usb_status=0  usbtemp_volt_l=715  usbtemp_volt_r=716  vdm_info=
wireless: wireless_type=0  real_type=0  wireless_mode=0  rx_disable=callname=0:0
          wls_debug_info=tx_manu_id=0,vendor_id=0,...,rx_protocol_version=30,...
```

`/sys/class/typec/port0` 与 partner：

```text
data_role=host [device]  power_role=source [sink]  preferred_role=  vconn_source=no
power_operation_mode=1.5A  usb_typec_revision=1.3  usb_power_delivery_revision=3.0
supported_accessory_modes=none  waiting_for_supplier=0
partner: accessory_mode=none  supports_usb_power_delivery=no  usb_power_delivery_revision=0.0
suppliers: i2c:3-000e（wcd939x USBSS）、platform:a600000.ssusb
```

`dumpsys battery`（摘录）：

```text
AC powered: true  USB powered: false  Wireless powered: false
Max charging current: 3444  Max charging voltage: 4024000  Charge counter: 2600000
status: 2  health: 2  level: 46  voltage: 4024  temperature: 364
Charging state: 0  Charging policy: 0  Maximum capacity: 6080000  Design capacity: 7300000
```

相关属性与服务：`init.svc.oplus_charger_hal_service=running`、`init.svc.wlschgd=running`、
`init.svc.ufcsd=stopped`；`persist.sys.usb.config=adb`；`sys.usb.controller=a600000.dwc3`。
设备节点：`/dev/ufcs_dev`、`/dev/chg_test_kit`。DT 节点：`oplus,adsp-voocphy`、`oplus,vooc`、
`oplus,ufcs_charge`、`oplus,ufcs_impedance_check`、`oplus,ufcs_virtual_cp`、`oplus,virtual_platufcs`、
`oplus,chg_wls`、`oplus,chg_quirks`、`oplus_chg_core`、`oplus,battery_log`。
已加载模块：`oplus_chg_v2`、`ufcs_class`、`charger_ulog_glink`、`qti_pmic_glink`、`bcl_pmic5`、
`bcl_soc`、`qcom_hv_haptics`、`qcom-spmi-adc5`、`qcom-spmi-adc-tm5` 等。

固件/配置（名称）：`/odm/firmware/fastchg/24831/charging_hyper_mode_config.txt`、
`/odm/firmware/fastchg/24863/charging_hyper_mode_config.txt`、`batt_dchg_ctrl_config_table.txt`、
`batt_eis_config.txt`、`batt_si_loss_config_table.txt`、`battery_damage_config.json`、
`bms_heating_config.txt`、`charging_thermal_config_default.txt`、`smart_chg_config_table.txt`；
`/odm/firmware/secure_ta/alipay.*`。

#### 2.2 对 mainline 充电/快充的对照点

- `wls_debug_info` 的 key 集合与 `oplus_chg_v2` 的无线充电认证/FOD/CP 字段一致；
  `wireless` 当前 `present=0`，无法提供无线充电中的动态基线。
- 现场为有线快充，`ppschg_ing=4`、`usb_type` 含 `PD_PPS`，`usb voltage_now≈8.08 V`、
  `input_current_limit=2 A`，可作为 mainline PPS/9 V PD 对照的现场快照；注意
  `oplus_chg/usb/power_role=0`、`typec_cc_orientation=2`、`usb_status=0` 等原值尚未解释。
- `typec` sysfs 只暴露 `usb_power_delivery_revision=3.0`，**没有 PDO/APDO 列表**；
  partner 报 `supports_usb_power_delivery=no`，与 `usb_type` 的 `PD_PPS` 不一致，USB PD
  能力需另用 UCSI/PDO 接口或主机侧读取。
- `oplus_chg` 的曲线/温控/认证（`chg_olc_config`、`cool_down=7`、`smart_chg_config_table` 等）
  在 mainline 没有对应实现；`notes/fastcharge.md` 已列出 PD 9 V/2 A、NU1669、旁路、限充、
  口温限流等 mainline 能力，本基线补上了**原厂 120 W 档快充时的原始 sysfs 取值**。
- BCL：stock 热区明确为 3 级（`pmh0101-bcl-lvl0..2`、`pmih010x-bcl-lvl0..2`、
  `pmih010x-ibat-lvl0..1`），与 `notes/fastcharge.md` 所述 mainline 每路 2 级的差异一致。

### 3. 音频

#### 3.1 声卡与 PCM

`/proc/asound/cards`：

```text
 0 [canoemtpsndcard]: canoe-mtp-snd-c - canoe-mtp-snd-card
                      canoe-mtp-snd-card
```

`/proc/asound/pcm`（47 个 PCM 设备，`00-00..00-46`，摘录与分类）：

```text
00-00..00-04  CODEC_DMA-LPAIF_RXTX-RX-0..3,5        playback
00-05..00-06  PCM_RT_PROXY-TX-1/2                   capture
00-07,00-09   PCM_RT_PROXY-RX-1/2                   playback
00-08 / 00-10 USB_AUDIO-RX / USB_AUDIO-TX           playback / capture
00-11..00-13  PCM_DUMMY-TX-0, RX-0, TX-1            capture/playback/capture
00-14..00-15  MI2S-LPAIF-RX-PRIMARY / TX-PRIMARY    playback / capture
00-16..00-31  MI2S/TDM SECONDARY/PRIMARY/VA/WSA...  playback/capture
00-32..00-33  DISPLAY_PORT-RX-0/1                   playback
00-34..00-35  BTFM_PROXY-RX-0 / TX-0                playback / capture
00-36         CODEC_DMA-LPAIF_AUD-TX-3 (btaudio_fm_tx) capture
00-37         CODEC_DMA-LPAIF_RXTX-TX-3             capture
00-38         CODEC_DMA-LPAIF_VA-TX-0 (va_macro_tx1) capture
00-39         CODEC_DMA-LPAIF_RXTX-TX-4             capture
00-40..00-41  CODEC_DMA-LPAIF_VA-TX-1/2             capture
00-42..00-43  CODEC_DMA-LPAIF_WSA2-RX-0/1           playback
00-44..00-46  CODEC_DMA-LPAIF_WSA2-TX-0..2          capture
```

`/proc/asound/devices` 共 48 个设备条目（47 个 PCM + 1 个 control；另有一行 `timer`）；
`/dev/snd/controlC0` 与 `pcmC0D0p..pcmC0D46c` 齐全。`/proc/asound/modules` 为空
（built-in/vendor 声卡）。

#### 3.2 用户态文件（名称）

- 声卡/策略：`/vendor/etc/audio/sku_canoe/audio_policy_configuration.xml`、`mixer_paths_canoe_mtp.xml`、
  `audio_effects_config.xml`、`plugin_manager.xml`；`/vendor/etc/audio/audio_module_config_primary.xml`；
  `/vendor/etc/usb_audio_policy_configuration.xml`、`audio_policy_volumes.xml`。
- ACDB：`/vendor/etc/acdbdata/canoe_mtp/acdb_cal.acdb`（4.2 MB）；`/vendor/etc/acdbdata/haptics_data/`；
  `nn_vad_models/fai__3.0.0_0.0__eai_5.6.0_enpuv6.pmd`。
- 音频处理/录音：`/odm/etc/audio/OcaiConfig.xml`、`dcunet_nbf.onnx.mnn`、`oprec_nn_ve.mnn`、
  `oprec_audrec_params/`（ID1..ID99 录音参数与 calibration 文件）。
- **未发现** UCM2 目录，也**未发现** mainline 风格的 `tplg.bin`/`voice.bin`；stock 用 ACDB +
  `mixer_paths_*.xml` 驱动 AudioReach。无 `tinymix`/`tinypcminfo`/`amixer`/`alsa_ctl` 可执行文件，
  因此未采集运行中的 mixer 控件值。

#### 3.3 运行线程与 mixer 路径

`dumpsys media.audio_flinger` 中的输出线程（节选）：`AudioOut_D`（PRIMARY|FAST，24-bit packed，
48 kHz，speaker）、`AudioOut_15`（FAST|RAW，speaker）、`AudioOut_1D`（FAST，16-bit，speaker）、
`AudioOut_25`（DEEP_BUFFER，BT A2DP）、`AudioOut_45/55`（TELEPHONY_TX / INCALL_MUSIC）、
`AudioOut_4D`（VOIP_RX）。全部 `Standby: yes`。

`mixer_paths_canoe_mtp.xml` 中与 mainline 最相关的路径：

```xml
<path name="speaker">
    <ctl name="TFA_CHIP_SELECTOR" value="3" />
    <ctl name="TFA Profile" value="speaker" />
    <ctl name="TFA_CHECK_FEEDBACK" value="On" />
</path>
<path name="handset">
    <ctl name="TFA_CHIP_SELECTOR" value="1" />
    <ctl name="TFA Profile" value="receiver" />
</path>
<path name="headphones">
    <ctl name="RX_HPH_PWR_MODE" value="LOHIFI" />
    <ctl name="RX HPH Mode" value="CLS_H_HIFI" />
    <ctl name="RX_MACRO RX0 MUX" value="AIF1_PB" />
    <ctl name="RX_MACRO RX1 MUX" value="AIF1_PB" />
    <ctl name="RX INT0_1 MIX1 INP0" value="RX0" />
    <ctl name="RX INT1_1 MIX1 INP0" value="RX1" />
    <ctl name="RX INT0 DEM MUX" value="CLSH_DSM_OUT" />
    <ctl name="RX INT1 DEM MUX" value="CLSH_DSM_OUT" />
    <ctl name="HPHL Compander" value="1" />
    <ctl name="HPHR Compander" value="1" />
    <ctl name="HPHL XTALK" value="1" />
    <ctl name="HPHR XTALK" value="1" />
    <ctl name="HPHL_RDAC Switch" value="1" />
    <ctl name="HPHR_RDAC Switch" value="1" />
    <ctl name="RX_RX0 Digital Volume" value="82" />
    <ctl name="RX_RX1 Digital Volume" value="82" />
    <ctl name="HPHL Volume" value="16" />
    <ctl name="HPHR Volume" value="16" />
</path>
```

`TFA_CHIP_SELECTOR` 取值规律（`mmi-speaker-left=1`、`mmi-speaker-right=2`、`speaker=3`、
`handset=1`）；除了三个 `TFA_*` 控件没有其它功放控件。`display-port`/`display-port1`、
`usb-headphones`、`usb-headset` 路径存在。`VA` 路径使用 `SWR_MIC` 与 `VA DMIC MUX`；
`TX SMIC MUX*` 映射 `SWR_MIC4/5/8/9`，`ADC* ChMap` 映射 `SWRM_TX2/TX3_CH*`。

`/sys/bus/i2c/devices`：`0-0034=tfa98xx`、`0-0035=tfa98xx`（I2C0，两个功放）、
`3-000e=wcd939x-i2c`；tfa98xx sysfs 目录只有 `driver`/`modalias`，无运行参数。
已加载音频模块：`machine_dlkm`、`wcd939x_dlkm`、`wcd9378_dlkm`、`wcd937x_dlkm`、`wcd938x_dlkm`、
`wcd939x_slave_dlkm`、`mbhc_dlkm`、`wcd_core_dlkm`、`lpass_cdc_{rx,tx,va,wsa,wsa2}_macro_dlkm`、
`lpass_bt_swr_dlkm`、`swr_dlkm`、`swr_ctrl_dlkm`、`swr_dmic_dlkm`、`swr_haptics_dlkm`、
`wsa883x_dlkm`、`wsa884x_dlkm`、`wsa885x_i2c_dlkm`、`audio_prm_dlkm`、`audio_pkt_dlkm`、
`q6_dlkm`、`gpr_dlkm`、`spf_core_dlkm`、`audpkt_ion_dlkm`、`adsp_loader_dlkm`、
`oplus_audio_tfa98xx_v6`、`oplus_audio_tfa98xx`、`oplus_audio_aw882xx`、`oplus_audio_daemon`、
`oplus_audio_extend`、`oplus_audio_netlink`、`btfmcodec`、`bt_fm_swr`、`lpass_bt_swr_dlkm`、
`snd_usb_audio_qmi`。

固件/配置：`/odm/firmware/tfa98xx.cnt`（6118 字节，stock TFA 配置）；没有 mainline 的
`firmware/qcom/kaanapali/OnePlus-15-tplg.bin`。已加载 `tfa98xx` 驱动为 OPLUS 的
`oplus_audio_tfa98xx_v6`，不是 mainline `nxp,tfa9865`。

#### 3.4 对 mainline 音频/UCM 的对照点

- Stock 使用 ACDB（`acdb_cal.acdb`）+ mixer XML，mainline 使用 AudioReach topology + UCM2；
  本基线给出了 stock 的**全部 PCM 通道编号与命名**，可直接对照 `notes/audio.md` 的 hw,0/1/2/3/13
  规划（stock：MM1→CODEC_DMA-RX-0、MM2→DP RX、MM3 capture→CODEC_DMA-TX-3/VA、MM4/耳机→RX 宏）。
- 扬声器：stock `TFA_CHIP_SELECTOR=3` 同时选两颗 TFA98xx，`TFA Profile=speaker`、
  `TFA_CHECK_FEEDBACK=On`；`mmi-speaker-left=1`、`mmi-speaker-right=2`。mainline 对应
  `notes/audio.md` 中 Top/Bottom Amp Input Left/Right + 两个 `nxp,tfa9865` 节点的方案。
- 耳机：stock 提供了 WCD939x HPH 路由参考（`RX0/RX1 MUX=AIF1_PB`、`INT0/1_1 MIX1 INP0=RX0/RX1`、
  `DEM MUX=CLSH_DSM_OUT`、Compander/XTALK/RDAC 开关、`RX_RX0/1 Digital Volume=82`、
  `HPHL/HPHR Volume=16`、`RX_HPH_PWR_MODE=LOHIFI`、`RX HPH Mode=CLS_H_HIFI`）。这是 stock
  调音值，mainline 先对齐路由，音量/compander 参数需真机比对。
- 麦克风：`TX SMIC MUX* = SWR_MIC4/5/8/9`、`ADC* ChMap = SWRM_TX2_CH1/2, SWRM_TX3_CH1/2`、
  `MBHC ChMap = SWRM_TX1_CH3`；`VA DEC* MUX=SWR_MIC`、`VA DMIC MUX*` 可对照 `audio.md` 的
  DMIC/AMD 路由缺口。
- 立体声/DP/USB/BT PCM 全部存在；DP PCM 为 `00-32/33 DISPLAY_PORT-RX-0/1`，BT 为
  `00-34/35 BTFM_PROXY-RX/TX-0`，与 `notes/audio.md` Part 2、`notes/wireless.md` 可对齐。

#### 3.5 音频缺口

- 无 `tinymix`/`amixer`/`alsa_ctl`，无法读取运行中的 mixer 值；现有结论均来自静态 XML。
- `/sys/kernel/debug/asoc` 不存在；tfa98xx/WCD939x 没有额外 sysfs 属性。
- stock 没有 UCM/topology 文件，mainline 的 `OnePlus-15-tplg.bin`/`OnePlus-15-voice.bin` 只能
  由 mainline 侧自行构建（见 `notes/audio.md`）。

### 4. 摄像头

- HAL：`dumpsys media.camera` 报 `Camera Provider HAL
  android.hardware.camera.provider.ICameraProvider/vendor_qti/0-1 (v2.0)`，`Camera HAL device
  device@1.1/vendor_qti/0..4 (v1.3)` 共 5 个设备；公开给 API1 的逻辑相机 2 个（0、1）。
- 设备 → sensor：从各 HAL 设备 `com.oplus.mSensorName` 解码得到
  `0=infinitimain`、`1=infinitifront`、`2=infinitimain`、`3=infinitiultrawide`、`4=infinititele`。
  `/odm/etc/camera/CameraHWConfiguration.config`：
  `NumLogicalCameras = 5; SensorNameList = infinitimain; infinitifront; infinitiultrawide; infinititele;
  CameraTypeList = 0;1;2;6; torchMaxCurrent = 1500`。与 `notes/hardware.md` Part 2 的四摄
  （IMX906 / OV50D40 / S5KJN5 / IMX709）对应。
- `/sys/class/video4linux/*/name`（现场读取核对，raw 仅保留汇总、未保留逐项列表）：
  `cam-req-mgr`(video0)、`cam_sync`(video1)、`video32/33` 无名；33 个 v4l-subdev：
  `cam-cpas`、`cam-isp`、6 个 `cam-csiphy-driver0..5`、4 个 `cam-actuator-driver`、
  4 个 `cam-sensor-driver`、4 个 `cam-eeprom`、2 个 `cam-ois`、3 个 `cam-tpg-driver`、
  5 个 `cam-flash-dev`、`cam-icp0/1`、`cam-jpeg`。
- I2C：`9-0018=cam-i2c-actuator`、`9-0020=cam-i2c-sensor`、`9-0054=cam-i2c-eeprom`；
  DT 有 `qcom,cci0/1/2` 节点。未在 base `/proc/device-tree` 中找到 imx906/ov50d40/s5kjn5/imx709
  compatible 节点（sensor 节点来自 overlay，仅确认驱动已 probe）。
- `/dev/media*`：`media0 = 2000000.qcom,vidc`（视频编解码），`media1 = soc:qcom,cam-req-mgr`，
  `media2 = soc:qcom,cam-sync`。为保持只读没有对 `/dev/media*` 发 media-ctl ioctl 枚举完整拓扑。
- 固件：`/vendor/firmware/CAMERA_ICP.{mdt,b00..b20,elf,mbn}`、`CAMERA_ICP_1.*`、
  `CAMERA_ICP_170.elf`、`evass.*`、`dpAP_*.mbn` 等；未逐个读取内容。
- persist 文件（**仅名称**，未读值；现场 `find` 计 55 个文件 + 4 个目录，未保留在 raw）：
  `/mnt/vendor/persist/camera/` 下有
  `eeprom_infiniti{main,front,ultrawide,tele}_eeprom.bin`、`rear_camera_eeprom_data.bin`、
  `front_camera_eeprom_data.bin`、`*_camera_SN.bin`（未读）、`*_camera_info.bin`、
  `LEDCalibrationData_back.bin`、`laser_*.txt`、`tof8801_*`、`tof_result.json`、
  `mtStereoParams*.bin`、`mwStereoParams*.bin`、`stereoParams_aftersale.bin`、`DAC_code.bin`、
  `master*.bin`、`wide.bin`、`tele*.bin`、`mas_calibration*.txt`、`megvii/` 等。
- 服务/属性：`init.svc.vendor.camera-provider=running`（pid 1972）、`cameraserver`（pid 2421）；
  视频编解码：`2000000.qcom,vidc`、`msm_vidc_v4l2`、`msm_video`/`video` 模块、`msm_eva`。

#### 4.1 对 mainline 摄像头的对照点

- Stock 的 logical camera 顺序（main/front/ultrawide/tele）与 `CameraHWConfiguration.config`
  可作为 mainline `braun` 角色/标定文件命名的对照（见 `notes/hardware.md` Part 2）。
- Stock 的 persist 标定文件名与 `notes/hardware.md` Part 2 中列出的 `persist.img` 文件相互印证；
  `eeprom_infinitimain_eeprom.bin` 等可用于核对/生成 sensor profile，但本基线未读取数值。
- 未采集 `/dev/media*` 完整 entity/link 拓扑；如需 mainline CAMSS/CSI2 端口与 stock 逐项比对，
  需另在安全只读条件下用 `media-ctl -p`（或内核文档化的 read-only ioctl）并确认不会触发上电。

### 5. 传感器与输入

#### 5.1 sensorservice（ADSP 传感器 HAL）

`dumpsys sensorservice`：`Total 49 h/w sensors, 49 running`。主要硬件/合成传感器：

| 传感器 | 厂商/驱动 | 类型与关键属性 |
| --- | --- | --- |
| `lsm6dsv Accelerometer` / `Gyroscope` | STMicro | 3 轴手环/手机 IMU，max 479.85 Hz，FIFO 10000/3000，non-wakeup；另有 uncalibrated 版本 |
| `ak0991x Magnetometer` | akm | max 100 Hz，FIFO 10000/600；含 uncalibrated |
| `tcs3760 Proximity Sensor` | oplus | wakeup，on-change，FIFO 10000/300 |
| `tmf8806`（输入设备） | ST/TMF | ToF，i2c `22-0041`，input8 |
| `Rotation Vector`/`Game Rotation Vector`/`Gravity`/`Linear_acceleration` | QTI / oplus | 合成传感器，5–200 Hz |
| `pedometer`/`Step_detect` | oplus | step_counter / step_detector |
| `device_orient`、`pick_up_motion`、`stationary_detect`、`motion_detect`、`free_fall`、`amd_oplus`、`sensor_logger` | oplus / QTI | 场景检测/扩展传感器 |
| `sns_smd`、`sns_geomag_rv` 等 | QTI | 显著运动/地磁合成 |

- HAL/服务：`init.svc.vendor.sensors`、`vendor.sensors-hal-multihal`、`vendor.oplusSensor-aidl-1`
  全部 running。
- 配置（名称）：`/vendor/etc/sensors/config/` 下 `kaanapali_default_sensors.json`、
  `kaanapali_mtp_lsm6dsv_0.json`、`kaanapali_lsm6dsv_0/1.json`、`kaanapali_dynamic_sensors.json`、
  `kaanapali_irq.json`、`kaanapali_power_0.json`、`sns_*.json`、`qsh_camera_*.json`、`json.lst`。
  `kaanapali_mtp_lsm6dsv_0.json` 给出 `i3c_address=10`、`manufacturer_id=0x0208`、
  `provisional_id=0x0070120B`、轴向 `x=-x,y=-y,z=+z`。
- `/sys/bus/iio/devices/` 只有 PMIC/glink ADC（`c426000.spmi:pmk8850@0:vadc@9000`、
  `soc:pmic-glink-log:glink-adc`）；ADSP 传感器不通过 IIO 暴露，走 `hexagonrpcd`/fastrpc，
  与 `notes/hardware.md` Part 2 一致。

#### 5.2 输入设备（`/proc/bus/input/devices`）

`gpio-keys`（hall，event0）、`oplus,magnetic_cover`、`oplus_fp_input`、`gpio-keys`（Plus Key，
event3）、`pmic_pwrkey`、`pmic_resin`、`qcom-hv-haptics`、`touchpanel`（event7）、
`tmf8806`（event8）、`canoe-mtp-snd-card Headset Jack`（event9）、`Headset Button Jack`（event10）、
`uinput_nav`、以及一个蓝牙 HID（event12，名称/地址已脱敏）。
SPI 设备：`spi15.0=cetc,rsmc`、`spi16.0=oplus,kookong_ir_spi`（红外）、
`spi17.0=oplus,icc_mcu_dev`、`spi19.0=oplus,hbp_spi_bus`（触摸 HBP）。

#### 5.3 触摸

- 驱动：`synaptics-s3910`（`syna_tcm2` 平台驱动 + `synaptics-s3910` SPI 驱动），DT
  `/soc/synaptics@0`，`compatible=synaptics-tcm`，`device,chip_name=synaptics-s3910`；
  与 `notes/hardware.md` Part 1 的 SPI19 + `syna,s3910` 一致。
- 节点：`input7/name=touchpanel`，`event7`，`/sys/class/input/input7`；字符设备
  `/sys/class/synaptics_tcm_hbp/tcm0`（major 446:0），`/sys/bus/spi/drivers/synaptics-s3910`。
- 面板/固件：cmdline `touch_panel0=0:synaptics-s3910:boe`；`/odm/firmware/tp/infiniti/`
  （现场读取核对，未保留在 raw）有
  `vnd_tp_fw_main.bin`（198625 B）、`vnd_tp_fw_main_second.bin`（198611 B）、
  `libafe_s3910.so`、`libafepanel_s3910_boe.so`、`libafepanel_s3910_tianma.so`、
  `main_synaptics-s3910_{boe,tianma}_limit.csv`、`vnd_algo_config_main*.xml`、
  `vnd_touch_*_config_main.xml`、`GloveDetect.tflite`、`model.tflite` 等。
- 服务：`vendor.touch-aidl-2`、`vendor.touch-hal` running，`touchDaemon` stopped
  （`vendor.touchdaemon.pid=2050`）。

#### 5.4 指纹

- 类型：UFF 超声（`persist.vendor.fingerprint.sensor_type=ultrasonic`、
  `persist.vendor.fingerprint.fp_id=G_DOLPHIN_GUM_uff`、`persist.vendor.fingerprint.version=UFF V1.0.0.0`）；
  Goodix 包版本 `oplus.fingerprint.gf.package.version=V03.04.00.16_08081722_BOE`。
- 节点：`/dev/fingerprint_dev`（478:0），`/sys/class/oplus_fp/fingerprint_dev`；DT
  `/soc/fingerprint_dev`，`compatible=oplus,fp_spi`，含 `uff,gpio_irq`、`uff,gpio_reset`、
  `power-mode`、`ldo-config`、`notify_tpinfo_flag` 等属性；与 `notes/hardware.md` Part 2 的
  GPIO99/82、3.2 V LDO 记录一致。
- 固件：`/odm/firmware/uff_face.*`、`uff_gx.*`、`uff_spi.*`（各含 `.mdt` + `.b00..b08`）。
- 服务：`fps_hal`（pid 2539）、`fpay_hal`（pid 2545）running；`vendor.fingerprint.aidl.support=1`。

#### 5.5 传感器/输入缺口

- ADSP 传感器的 registry/标定文件在 persist 中，本基线未读值；stock 传感器配置的完整字段
  只保存了 `kaanapali_mtp_lsm6dsv_0.json` 与 `default_sensors.json` 前部。
- 触摸固件只列出文件名/大小，未读取二进制内容或版本号（sysfs 没有固件版本节点）。
- 指纹固件/TA 只列文件名与 system properties，未读取 TA 内容；`persist/fingerprint` 未展开。

### 6. 无线（Wi-Fi / 蓝牙 / NFC）

#### 6.1 Wi-Fi

- 总线/驱动：`0000:01:00.0`（`/sys/devices/platform/soc/1c00000.pcie/.../0000:01:00.0`），
  `DRIVER=cnss_pci`，`PCI_ID=17CB:110E`（WCN7860），`OF_FULLNAME=/soc/pcie@1c00000/pcie_rp/cnss_pci0`。
  接口 `wlan0`、`wlp1s0`、`p2p0` 都在同一 PCI 设备；`/sys/class/ieee80211/phy0` 存在。
- 驱动版本：`vendor.wlan.driver.version=5.2.1.152V`，`wlan.driver.status=ok`；
  加载的是 OPLUS/QC `qca_cld3_peach_v2`（13.8 MB）+ `cnss2` + `wlan_firmware_service` +
  `cnss_pri_ipc_qmi_svc` + `cfg80211`/`mac80211`，不是 mainline `ath12k`。
- 固件：`/vendor/firmware_mnt/image/peach/` 共 82 个文件（现场 `ls | wc -l`，raw 只保留
  截断列表），含 `bdwlan.e01..` 多个 board
  变体、`amss20.bin`、`bdwlan.elf`、`aux_ucode*.elf`、`phy_ucode*.elf`、`regdb.bin`、
  `qdss_trace_config_*.cfg`、`Data20.msc`；另有 `/odm/etc/wifi/peach/bdwlan.b0a/b0e/b0i/elf`。
  配置 `/vendor/firmware/wlan/WCNSS_qcom_cfg.ini -> /odm/vendor/etc/wifi/WCNSS_qcom_cfg.ini`。
- `iw`/`iwconfig`/`wpa_cli` 不在 PATH；`/sys/kernel/debug/ieee80211` 不存在。
  `/sys/class/rfkill` 有 `rfkill0=bt_power`（type=bluetooth，soft=1，hard=0）与
  `rfkill1=phy0`（type=wlan，soft=0，hard=0）：抓取时**蓝牙处于 soft-block**，Wi-Fi 未 block；
  `/dev/rfkill` 存在、`rfkill` 模块已加载。因此**未采集**支持的接口模式/频段，
  仅确认了设备 ID、驱动、固件和接口名。
- 对 mainline：`notes/wireless.md` 指出 mainline 用 `ath12k`，board-2.bin 缺失时回退
  `board.bin`；本基线确认 stock 的 firmware_mnt 里有大量按 board 区分的 `bdwlan.eXX`，
  可作为补齐 `board-2.bin`/选择正确 board 的对照来源（需确认具体 board id 映射）。

#### 6.2 蓝牙

- 固件版本属性：`bluetooth.fwversion=BTFW.BRAHMA.2.0.1-00204-PATCHZ-1.123656.27_DEF
  NVM_LABEL:BTFW.BRAHMA.2.0.1-00204-PATCHZ-1.`。
- HCI 映射：HAL 进程 `/vendor/bin/hw/android.hardware.bluetooth@aidl-service-qti`（pid 1976）
  的 fd 17 指向 `/dev/ttyHS0`；`/sys/class/tty/ttyHS0 -> 1994000.qcom,qup_uart`
  （`qupv3_3_geni_se`，即 SE18 / `uart18`）。`/dev/ttyHS3 -> 1a84000.qcom,qup_uart`
  （`qupv3_4_geni_se`，SE20 / `uart20`，root-only），`/dev/ttyHS5 -> a84000.qcom,qup_uart`
  （`qupv3_1_geni_se`）。**证实 stock 蓝牙走 SE18，与 `notes/wireless.md` 及上游
  `uart18` 结论一致**；`patches/0017b` 的 uart20 迁移不应应用。
- 固件/配置：`/vendor/bt_firmware/image/` 共 93 个文件（现场 `ls | wc -l`，raw 只保留
  截断列表），含 `brhbtfw20.{mbn,tlv,ver}`、
  `brhbtnv20.bin` 及区域/board 变体（`_eu/_in/_na.bin`、`.b2e/.b34/.b35/.b36/...`）、
  `brhperifw20.*`、`brhperinv20.*`、`brhbcscal20.bin`、`hmtbtfw20.*`。
- 模块：`bluetooth`、`hci_uart`、`btqca`、`btpower`、`btfmcodec`、`bt_fm_swr`、
  `lpass_bt_swr_dlkm`、`slim_qcom_ngd_ctrl`、`slimbus`；DT 有 `slim@6C40000`、
  `bt_swr_mclk_clk`/`bt_swr_mclk_clk_2x`。

#### 6.3 NFC

- 芯片：NXP SN220T；i2c `21-0028`（`i2c@1a88000` 下 `nq@28`），`compatible=qcom,sn-nci`，
  驱动 `qcom,sn-nci`；`/sys/bus/i2c/drivers/qcom,sn-nci`；`/dev/nq-nci`（474:0）。
  DT 另有 `/soc/nfc_chipset`，`compatible=oplus-nfc-chipset`、`chipset-24831`。
- 固件：`/vendor/firmware/sn220u.bin`；`nfc.fw.ver=N01.01.45.00`；配置
  `persist.vendor.nfc.config_file_name=libnfc-mtp-SN220.conf_24831`；`nfc.initialized=true`。
- 服务/模块：`vendor.nfc_hal_service` running；`nxp_nci`、`nfc`、`oplus_nfc`、
  `oplus_network_nfc_thn31`（THN31 驱动也在模块栈中）已加载，`rfkill` 被 nfc 引用。
- 对 mainline：`notes/wireless.md` 中 mainline 使用 `nxp,nxp-nci-i2c` + GPIO 34/35/75；
  stock 的 `qcom,sn-nci` 是 QC 封装，但 I2C 地址/引脚与 SN220T 硬件一致，可继续按
  wireless.md 的方案验证；stock 提供了 `sn220u.bin` 固件文件名。

### 7. 显示 / GPU / 视频

#### 7.1 显示

- DRM：`/dev/dri/card0`、`renderD128`；connector：
  - `card0-DSI-1`：`status=connected`，`enabled=enabled`，`dpms=On`，modes：
    `1272x2772x120cmd 1272x2772x60cmd 1272x2772x90cmd 1272x2772x144cmd 1272x2772x165cmd`。
  - `card0-DP-1`：`status=disconnected`，`enabled=disabled`，无 modes。
  - `card0-Virtual-1/2`：`connected`、`disabled`，带一组虚拟显示 modes。
- 面板：cmdline `qcom,mdss_dsi_panel_AD296_P_3_A0020_dsc_cmd`、`PanelID-0x00670400`、
  `PcbVersion-0x28`；`/sys/kernel/oplus_display/panel_id=67 04 00`；
  `/sys/class/backlight/panel0-backlight` max=4094、actual=0；`oplus_display` sysfs 目录存在，
  raw 保留 `panel_id`、`panel_dsc`、`panel_pwr`、`panel`、`panel_btb_sn`、`notify_panel_blank`、
  `panel_apl_value` 等；`hbm`、`max_brightness`、`esd_status` 等属性为现场列目录读到，
  未保留在 raw。
- 相关模块/驱动：`msm_drm`、`msm_dp_display`、`msm_dsi_display`、`drm_display_helper`、
  `sde_rotator`、`sde_cesta`、`sde_rsc`、`dispcc-canoe`、`qcom-amoled-regulator`、
  `panel_event_notifier`、`oplus_display` 相关驱动。

#### 7.2 GPU

- `gpu_model=Adreno840v2`（Adreno 840），`max_gpuclk=1200000000`，`gpuclk=160000000`
  （采集时空闲），`clock_mhz=222`；可用频率 `1200 1100 1050 1000 902 826 726 646 578 500 461 422 382 342 282 222 191 160 MHz`。
- 驱动/模块：`kgsl-3d0`（`/sys/class/kgsl/kgsl-3d0`）、`3d0000.qcom,kgsl-3d0`、
  `msm_kgsl`、`adreno-gen8-gmu`、`msm_drm`、`governor_msm_adreno_tz`。

#### 7.3 视频

- `/dev/media0` 对应 `2000000.qcom,vidc`；`/dev/video32`、`/dev/video33`（`/sys/class/video4linux`
  名称为空）；驱动 `msm_vidc_v4l2`；模块 `msm_video`、`video`、`msm_eva`；`/proc` 下可见
  `2000000.qcom,vidc`。`msm_video` 模块 925696 B。

#### 7.4 对 mainline 显示的对照点

- panel 型号/ID、120/144/165 Hz 模式与 `notes/display.md` Part 1、
  `notes/display.md` Part 3 的 AD296 基线一致；backlight `max_brightness=4094`
  可作为 mainline 背光范围参考。
- DP 输出当前未连接，无 DP modes/EDID 内容；DP PCM 和 mixer path 已存在。

### 8. 存储（UFS）

- 控制器：`/sys/bus/platform/devices/1d84000.ufshc`、phy `1d80000.ufsphy_mem`；
  `bootdevice -> /dev/block/platform/soc/1d84000.ufshc`；`/sys/class/scsi_host/host0`。
  另有 `8804000.sdhci`（未使用 SD）。
- SCSI LUN：`0:0:0:0..5` 以及 `49456/49476/49488` 共 9 个 LUN；vendor=`SAMSUNG`，
  model=`KLUGG8NHKB-F0H1`，rev=`0700`。未读取 serial/wwid/unique 字段。
- 块设备：大量 `dm-*`（`dm-49` size=1954351224 扇区，约 932 GiB，ro=0；其余多为只读分区映射）；
  `zram` 模块、`loop0..45`；`/proc/mounts` 显示 dynamic partitions（erofs/ext4/f2fs），
  `/vendor`、`/odm`、`/boot` 等只读挂载。
- 驱动/模块：`ufs_qcom`、`ufs-oplus-dbg`、`phy-qcom-ufs-qmp-v4-canoe`、`ufs-ufshcd-crypto-qti`、
  `qcom_ice`、`sdhci_msm`、`crypto-qti` 等已加载。未读取 UFS 描述符/健康值（避免 unique ID）。

### 9. USB / Type-C

- UDC：`/sys/class/udc/a600000.dwc3`，`maximum_speed=super-speed`，`state=not attached`
  （gadget 侧未连接），`current_speed=UNKNOWN`；`/config/usb_gadget/g1`（`UDC=a600000.dwc3`）与
  `g2` 存在；`/sys/usb.config=adb`、`persist.sys.usb.config=adb`，ADB 可用。
- 角色切换：`/sys/class/usb_role/a600000.dwc3-role-switch`（role 空）、
  `/sys/class/usb_role/a600000.ssusb-role-switch`（`none`）；`extcon0..3` 存在；
  `soc:pmic-glink`、`ucsi-glink`、`altmode-glink`、`battery-charger` 等 platform 设备存在。
- Type-C：见 §2.1（port0：`data_role=host [device]`、`power_role=source [sink]`、
  `power_operation_mode=1.5A`、PD revision 3.0、partner 不支持 PD）；`supplier:i2c:3-000e`
  指向 `wcd939x-i2c`（USBSS alt mode/audio）。
- 驱动/模块：`dwc3_msm`、`dwc3`、`phy_msm_snps_hs`、`phy-msm-snps-eusb2`、`repeater-qti-pmic-eusb2`、
  `redriver`、`wcd_usbss_i2c`、`oplus_typec_switch_i2c`、`altmode-glink`、`ucsi_qti_glink`、
  `pmic-glink`、`snd_usb_audio_qmi`；HAL `vendor.usb-hal`、`vendor.usbgadget-hal` running。
- 与 `notes/hardware.md` Part 2 的 mainline USB/Type-C/DP Alt Mode 一致（`wcd939x_i2c@e`、`a600000.dwc3`）。

### 10. 热管理

- 热区共 99 个（`thermal_zone0..98`），采集时示例：
  - CPU：`cpullc-0-0/0-1=64300/64700`、`qmx-0-0=61600`、`cpu-0-0-0=65900`、`cpu-0-3-1=63600`、
    `cpullc-1-0=61200`、`cpu-1-1-1=64000`（单位 m°C，原始值）。
  - GPU/DDR/Modem：`gpuss-0..10` 约 56–59 °C、`ddr=59800`、`mdmss-0..3` 约 55–57 °C。
  - 外设：`camera-0/1=57500/55600`、`video=58700`、`shell_front/frame/back=36500`、
    `wireless=36600`、`battery=36600`、`usb_therm=51274`、`svooc_mos_btb_usr=51287`、
    `flash_temp=43247`、`board_temp=46861`、`sys-therm-0=41538`、`sys-therm-2=52173`、
    `sys-therm-12=-40960`（未归一化）、`sdr0_pa=-273000`（未归一化）。
  - PMIC：`pmh0101_tz=50871`、`pmh0110_d_tz=50770`、`pmh0110_f_tz=49728`、`pmh0110_g_tz=55275`、
    `pmh0110_i_tz=52081`、`pmih010x_tz=51174`、`pmih010x_lite_tz=48667`、`pm8010m_tz=37000`、
    `pmr735d_tz=37000`；BCL：`pmh0101-bcl-lvl0..2=0`、`pmih010x-bcl-lvl0..2=0`、
    `pmih010x-ibat-lvl0..1=0`；`vbat=0`。
- cooling device（65 个）：`cpufreq-cpu0/6`、`cpu-hotplug0..7`、`cpu-cluster0/1`、`display-fps`、
  `thermal-pause-*`、`kgsl`/`gpu`、`cdsp*`、`panel0-backlight`、`wsa2`、`modem_*_dsc`、`pa_*_dsc`、
  `mmw*_dsc`、`modem_bcl*` 等。
- 服务：`thermal-engine`（pid 5850）、`vendor.thermal-hal`（pid 2008）running。
- 对照：`notes/hardware.md` Part 2 中 mainline 的 `board/skin/usb-conn-l/r/xo` 等热区是设备树
  子集；stock 的命名体系（`sys-therm-N`、`svooc_mos_btb_usr`、`sdr0/mmw`、3 级 BCL）可用于
  核对 mainline 温区与冷却设备覆盖。`usb_therm`/`battery` 与充电温控相关，可与 `fastcharge.md`
  的口温/电池温对照。

### 11. 对主线适配最有用的信息汇总

| 子系统 | 本基线证据 | 可直接对照/使用 | 缺口 |
| --- | --- | --- | --- |
| 快充/充电 | `adapter_power=120000`、`protocol_type=6`、`ppschg_ing=4`、`usb 8.077 V/2 A`、`oplus_chg` 全量属性、`dumpsys battery` | 现场 120 W 档快充快照；PD PPS 线索；BCL 3 级热区 | 无 PDO/APDO 列表；未抓协议；`fast_chg_type/protocol_type` 枚举待对照源码 |
| 音频 | 47 个 PCM 映射、`mixer_paths_canoe_mtp.xml` 的 TFA/HPH/DMIC 控件、`acdb_cal.acdb`、`tfa98xx.cnt` | mainline PCM 顺序、UCM 路由/音量参考；TFA 双功放 selector 规律；WCD939x HPH 参数 | 无 UCM/tplg；无 tinymix；live mixer 值未读 |
| 摄像头 | 5 个 HAL 设备、4 个 sensor 名称、v4l names、persist 文件名、`CameraHWConfiguration.config` | braun sensor 顺序/命名、标定文件来源、CAMSS 拓扑名称 | 未读 `/dev/media*` 拓扑与 persist 标定值 |
| 传感器 | 49 个 sensor 列表、lsm6dsv/ak0991x/tcs3760/tmf8806、`kaanapali_*` 配置文件名及轴向 | mainline ADSP sensor 配置/轴向核对 | 未读 persist registry/标定值 |
| 触摸/指纹 | synaptics-s3910 + tcm0、触摸固件文件名、UFF 指纹节点/固件文件名、HAL 服务 | 触摸/指纹固件与面板变体命名；确认 SP19/UFF 节点 | 未读固件二进制/TA；无 sysfs 固件版本 |
| Wi-Fi | `17CB:110E`、`cnss_pci`、`qca_cld3_peach_v2` 5.2.1.152V、peach 82 个固件文件（现场计数）、`WCNSS_qcom_cfg.ini` | stock 固件/board 文件列表；mainline `ath12k` 对照 | 无 `iw`/debugfs，接口模式/频段不可得；未读 MAC |
| 蓝牙 | HAL fd→`ttyHS0`→`1994000`（SE18/uart18）、BTFW.BRAHMA、bt_firmware 93 个文件（现场计数）、slim@6C40000 | 再次确认 mainline `uart18`；BT 固件/NVM 文件名 | 无 hci 抓包；仅确认端口映射 |
| NFC | SN220T、i2c `21-0028`、`qcom,sn-nci`、`sn220u.bin`、`N01.01.45.00`、`libnfc-mtp-SN220.conf_24831` | 主line `nxp-nci` GPIO/I2C 对照；固件/配置名 | 未验证 mainline NFC 上电 |
| 显示/GPU/视频 | panel AD296/`0x67 04 00`、DSI modes 至 165 Hz、Adreno840v2 频率表、vidc media0 | 面板/背光/GPU 频率/视频节点对照 | DP-1 未连接，无 DP EDID/modes |
| UFS | 1d84000.ufshc、SAMSUNG KLUGG8NHKB-F0H1、9 LUN、bootdevice | mainline UFS 控制器/模型对照 | 未读唯一 ID/健康描述符 |
| USB/Type-C | a600000.dwc3、wcd939x i2c 0x0e、UCSI/PMIC GLINK、PD 3.0/1.5 A | mainline USB/Type-C/DP Alt Mode 对照 | 无 PDO；DP altmode 未激活 |
| 热管理 | 99 热区、65 cooling、BCL 3 级、温度采样值 | mainline 热区/冷却设备覆盖核对、充电温控对照 | 部分热区未归一化（`sys-therm-12`、`sdr0_pa`） |

### 12. 未采集或不可用项

- `tinymix`/`tinypcminfo`/`amixer`/`alsa_ctl` 不存在：未获取运行中 mixer 控件值；Amp sysfs
  （tfa98xx）、WCD939x sysfs 无导出属性；`/sys/kernel/debug/asoc` 不存在。
- 无 UCM2 与 `tplg.bin`/`voice.bin`：stock 使用 ACDB + mixer XML。
- 无 `iw`/`iwconfig`/`wpa_cli`，无 `/sys/kernel/debug/ieee80211`：Wi-Fi 接口模式、频段、
  信道/速率能力未采集；`/sys/class/rfkill` 仅读到 `rfkill0=bt_power`（抓取时 soft=1）与
  `rfkill1=phy0`（soft=0），未做无线接口能力查询。
- 部分现场读取细节未保留在 raw（已在正文标注）：v4l subdev 逐项名称、persist/camera
  文件清单与计数、touch 固件列表、`oplus_display` 的 `hbm`/`max_brightness`/`esd_status`
  等属性、peach/bt_firmware 完整文件列表。
- `/sys/class/typec/port0/usb_power_delivery` 仅暴露 revision，无 PDO/APDO；partner
  `supports_usb_power_delivery=no` 与 USB psy 的 `PD_PPS` 不一致。
- 未对 `/dev/media*` 执行 ioctl（保持严格只读，避免相机/视频上电），未获取完整 media
  entity/link 拓扑；仅记录 `/sys/class/video4linux` 名称与 `/dev/media*` 归属。
- 未读取 `/mnt/vendor/persist/camera/*`、`/mnt/vendor/persist/fingerprint/*` 的内容
  （只列了文件名）；未读取触摸/指纹固件二进制；未读取任何序列号/chipid/MAC/IMEI/面板 SN。
- 未复制 dmesg；未读取 `/sys/firmware/devicetree` 下全部 overlay 节点（只核对关键节点/属性）。
- 采样是单时间点快照（电池 45–46%，有线 120 W 档充电中，无线未充、无 DP 外接、无 USB 外设）。

---

## Part 5：相机 EEPROM / LSC 离线解码（M41，原 notes/camera-lsc.md）

> 合并说明：以下为原 `notes/camera-lsc.md` 的完整只读调查内容（M41，2026-12-25）。原文件因只读纪律最初未直接提交，后作为独立笔记入库；本次整理并入 Part 5，保留全部偏移、格式、校验与未决问题。

### Scope, inputs, method
- Input: WSL $WORKSPACE/device-backup/backup/persist.img (128 MiB ext4), opened read-only with debugfs (no -w, no mount, no writes). Device not touched.
- Dumped only the 4 camera EEPROM files + their 4 rear_*_camera_eeprom_data.bin / front_camera_eeprom_data.bin mirrors + 4 *_camera_info.bin into WSL /tmp/m41; all analysis done there; temp dir and Termux scripts deleted afterwards.
- Privacy: no calibration values, QR strings, SNs, lens/VCM IDs, or raw dumps are reproduced in this report. Only offsets, sizes, counts, formats, structural ranges and qualitative statistics are recorded.
- Repo state: worktree wt-41 at snapshot b1259ba, zero commits, clean working tree. Because M41 is read-only, notes/camera-lsc.md was NOT written to the repo; this report is the sanitized content intended for that note.

### 0. File identity / mirrors
- Sizes: main 32 767 B, tele 32 767 B, ultrawide 16 383 B, front 8 447 B.
- Mirror mapping verified by SHA-256 equality (byte-identical): rear_camera_eeprom_data.bin = main, rear_second_camera_eeprom_data.bin = ultrawide, rear_third_camera_eeprom_data.bin = tele, front_camera_eeprom_data.bin = front.
- *_camera_info.bin keys match the existing hardware.md table (Lens/VCM IDs private; values intentionally omitted).

### 1. Common EEPROM layout (all four cameras)
- 0x00–0xcf: module header (version/IDs/lens-VCM fields; private QR/module string around 0xb0). Unchanged/unparsed.
- 0xd0–0x524: 10-bit LSC table, 13 rows × 17 columns × 4 channels (see §2).
- 0x525: 0xff page pad; 0x526–0x527: 2-byte block trailer 01 XX (XX varies per camera; meaning unverified, likely checksum/ID — not solved).
- 0x528–0x5ff: 0xff padding (except main, which has a metadata block at 0x530–0x541, see §3).
- Main only: QSC region at 0x2210–0x2e0f (0xc00 B) is present and non-zero, matching DTBO qsc_reg_addr=0x2210 / qsc_data_size=0xc00 (notes/hardware.md:569; DT §3.2).
- Remaining regions are further calibration blocks (see §4).

### 2. 10-bit LSC block — fully decoded format (all four cameras)
Offsets are identical for main/tele/ultrawide/front:
- 13 rows, 17 nodes/row, each node 5 bytes = 4× low-8-bit channel bytes + 1 packed high-2-bit byte. Row = 17×5 = 85 bytes.
- Row starts: 0xd0, 0x125, 0x17a, 0x1d0, 0x225, 0x27a, 0x2d0, 0x325, 0x37a, 0x3d0, 0x425, 0x47a, 0x4d0.
- One 0xff pad byte after every 3 rows at 0x1cf, 0x2cf, 0x3cf, 0x4cf (3 rows = 255 B, padded to 256 B). This explains the previously mysterious "separator/interleaved" bytes in notes/hardware.md:568 — the rows are NOT interleaved with other blocks.
- Corrected packing formula (MSB-first):
  value[c] = node[c] | (((node[4] >> (6 - 2*c)) & 3) << 8)   # c = 0..3
  Correction history: the formula originally in notes/hardware.md:560-566 used >> (2*c) (LSB-first); that only matched palindromic high bytes (0x00/0x55/0xaa/0xff) and misdecoded rows in main/tele when byte4 was e.g. 0x6a/0x14, causing asymmetry/jumps. This finding was filed as tower.finding by M41 and has since been applied: Part 2 §3.2 and Part 3 §3.2/§5 of this file now use MSB-first (>> (6 - 2*c)) and "0xff 256-byte page padding after every 3 rows". With MSB-first, all 221 nodes decode smoothly and symmetrically in all four cameras.
- Verified properties:
  - All values in 0–1023; row profiles are smooth and horizontally mirrored (mean mirror error ≈0.2–2% of full scale).
  - Vertical profile peaks at row 6 (vertical centre); rows 0 and 12 are darkest; main/tele/ultra/front reach 1023 at the optical centre.
  - The 4 channels are nearly grayscale: per-camera channel means differ by only ≈1–3% (front ≈2%, main ≈1%, tele ≈3%, ultrawide ≈1%). No data-only basis to assign channels to RGGB; row top/bottom and column left/right directions also indistinguishable (data symmetric).
  - Only one 10-bit LSC map exists per EEPROM (whole-file search found no second 10-bit LSC block).
- Sanitized parser sketch (synthetic bytes, not device data):
  def lsc_nodes(buf):
      off = 0xd0
      for r in range(13):
          row = []
          for c in range(17):
              n = buf[off + 5*c : off + 5*c + 5]
              row.append([n[ch] | (((n[4] >> (6 - 2*ch)) & 3) << 8) for ch in range(4)])
          yield row
          off += 85
          if r in (2, 5, 8, 11):
              off += 1   # 0xff page pad

### 3. Secondary 13×17 u16 grids — gain-like inverse shading tables
- Tele/ultrawide/front: block at 0x600 = 3×u16 header (10, 17, 13) (front uses 9, 17, 13) + two 13×17 u16 arrays (442 B each) + trailer 01 XX at 0x97a:
  - grid A at 0x606, grid B at 0x7c0; trailer bytes 01 ec (tele), 01 6e (ultrawide), 01 59 (front).
- Main:
  - metadata block 0x530–0x541: u16 fields (10, 2, 17, 13, 4, 8, 6, 2) + trailer 01 3e; 0xff pad to 0x550.
  - pair A at 0x550 / 0x70a (442 B each), trailer 01 39 at 0x8c4.
  - pair B at 0x940 / 0xafa, trailer 01 ?? at 0xcb4 (run ends 0xcb6).
  - pair C at 0x2fb6 / 0x3170 with header (10, 17, 13) at 0x2fb0, trailer 01 8e at 0x332a.
- Properties:
  - u16 values; minimum ≈256–258 at/near optical centre (row 6, col 8; tele minimum at row 5), max at corners/edges; edge/centre ratios range ≈1.4× (tele) to ≈6.4× (ultrawide).
  - Strongly anti-correlated with the 10-bit LSC per camera (Pearson r ≈ −0.78 … −0.92), i.e. high where raw shading is low. Minimum ≈256 = 1.0 strongly suggests Q8.8 fixed-point LSC gain, but normalisation/consumer semantics are unconfirmed.
  - Two arrays per block are near-identical for main/front (≈0.5–0.7% mean relative diff) but differ for tele (≈13%) and ultrawide (≈24%); possible meaning = two colour channels or two illuminants, not determinable offline.
  - Main pair A and pair B are nearly identical to each other (≈0.45%, likely duplicate/copy), while pair C differs ≈6% from A/B (possibly a second illuminant).
  - No colour-temperature tags or illuminant index found in these blocks/headers.
- Interpretation for braun: geometry matches braun's fixed 17 columns × 13 rows = 221 nodes row-major corner-to-corner (phonewave/services/camera/braun/src/camera.rs:169-171, profile.rs:74-80, isp.rs:132-195). The u16 grids are plausible ready-made gain tables (divide by 256), and the 10-bit block is raw shading. However channel order (RGGB), orientation, illuminant grouping and whether stock uses the 10-bit vs u16 tables remain open — do not generate a device braun/<id>.toml yet.

### 4. Other blocks observed (inventory, semantics not confirmed)
- Small 8×6 u16 grids, header 04 00 08 00 06 00 (48 u16, 6 rows×8 cols, smooth/symmetric): main 0x3330, tele 0xa00, ultrawide 0x97c, front 0xa00.
- Small 6×8 float32 grids, header 0a 00 08 00 06 00: main 0xd30, 0xe00, 0xed0, 0xfa0, 0x3990, 0x3a60 (little-endian); tele 0x6800 (little-endian); ultrawide 0x9e4 (big-endian — confirmed by 6×8 smoothness and trailer framing; module-vendor endianness difference). Front has no such header found.
- Main 98-byte blocks 0x8d0 / 0xcc0: 48 u16 + 01 XX trailer, no header; smooth, semantic unknown (NOT 7×7 calibration; earlier 7×7 guess was misalignment).
- Large unparsed blocks: main 0x1071+, 0x17d0, 0x1bb0, 0x2e20, 0x35a0, 0x3bc0, 0x4900, 0x5000; tele/ultra/front 0xb01+, 0x1300+, 0x1500+, 0x1960+ etc. Likely AWB/AF/PD/MTF/module data; consumer format not found in local vendor OSS (refs/op15-modules has only display drivers; no camera HAL parser).
- 42-byte private text blocks exist (module text/QR); not reproduced.

### 5. Corrections / follow-ups for existing notes
- notes/hardware.md:460 & 560-568: packing formula fixed to MSB-first; "rows interleaved with other blocks" replaced by "0xff 256-byte page padding after every 3 rows"; secondary 13×17 u16 grids noted. (M41 filed this as tower.finding; the correction has since been applied in Part 2 §3.2 and Part 3 §3.2/§5.)
- notes/hardware.md:533-543 file table and §3.4 shading note can reference this layout; no device values should be added there.

### 6. Open questions
1. 4-channel order vs RGGB, row/column orientation (symmetric data cannot resolve).
2. Exact semantics of the 13×17 u16 grids (Q8.8 gain hypothesis): two arrays = channels vs illuminants vs duplicate; main's duplicate pair vs distinct pair C; colour-temperature mapping for braun [[shading]] ct.
3. Whether stock HAL consumes the 10-bit LSC, the u16 grids, or both; which table/temperature is active in normal capture.
4. Trailer 01 XX checksum/ID algorithm; header type IDs 9/10 and field meanings.
5. Meaning of 8×6 u16 / float grids and ultrawide big-endian float anomaly; remaining large blocks (AWB/CCM/PD/AF/MTF).
6. Tele/ultrawide pair divergence (13–24%) and main duplicate pair; possible per-module/vendor differences.
7. Confirmation against stock HAL or controlled-light captures before any braun calibration file is generated.
