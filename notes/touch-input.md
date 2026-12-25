# 触摸与输入设备适配说明

最后更新：2026-12-25

适用范围：OnePlus 15（PLK110 / infiniti，SM8850 / kaanapali），Denial Mobile + Linux Perpetua。

本轮按主线 Perpetua 内核与 phonewave boot tail 离线核对触摸、侧键、振动、红外、指纹等输入相关节点，并对照 OP15 vendor 设备树（`refs/op15-modules` 的 `infiniti-oplus-tp-24831.dtsi`、`oplus-misc-24831/24863.dtsi`、`canoe-mtp.dtsi`，以及 `device-backup/backup/dtbo_a.img` 反编译结果）与 vendor 驱动源码。

结论：触摸屏、侧键、振动马达、指纹平台节点在主线代码中均已完整接线，且 `phonewave/FEATURES.md` 的 infiniti 表已有真机记录（Touch / Keys / Haptics / 亮屏唤醒 / 双击唤醒均 works）。**红外发射节点与配置已存在但尚未在 infiniti 真机验证**（FEATURES 无红外行）。本轮不需要改内核 DTS/config，也没有生成 `patches/0016-*`；离线待确认项集中在红外发射、17×38 触摸变体（panel_type 10）与触摸固件维护策略（AC180 面板支持归属 M25），已在第 7、8 节列出。

## 1. 状态速览

| 设备/子系统 | 主线实现 | 真机状态 | 说明 |
| --- | --- | --- | --- |
| Synaptics S3910 触摸屏（SPI） | ✅ DTS + 驱动 + 模块 + 固件跟随均齐 | ✅ works（2026-12-13, devices-1） | `syna,s3910`，SPI19，240 Hz，亮屏/双击唤醒正常 |
| 侧键：电源 / 音量+ / 音量- / Plus Key | ✅ 完整 | ✅ works（2026-12-13, devices-1） | 电源=PMK8850 pwrkey，音量+=pon_resin，音量-=PMH0101 GPIO6，Plus=TLMM97 `KEY_PROG1` |
| 提示滑钮（alert slider） | — | — | vendor DT（24831/24863）中无滑钮节点；该机为 Plus Key 方案 |
| PMIH0108 LRA 振动 | ✅ DTS + `qcom-spmi-haptics` + 模块 | ✅ works（2026-12-14, devices-4） | vmax 1600 mV，LRA 7690 us（binding 要求 5 us 倍数） |
| 红外发射（IR LED，SPI16） | 🟡 DTS + `ir-spi` + 模块已齐 | 🟡 未在 infiniti 验证 | 与 vendor 的 `oplus,kookong_ir_spi` 同总线/同频率；stock DT 明确声明 3.2 V L9B 供电（vdd-type=2，vendor 驱动不切换）；默认占空比/极性待验证 |
| 指纹（OPLUS UFF） | ✅ DT + `oplus-uff-fp` 模块 | 🟡 partial | Goodix 超声（未确认，现有记录如此），QTEE 内完成；`FEATURES.md` 记录等待内核 #143 与 phonewave PR |
| 霍尔/磁吸保护套（GPIO98） | 🟡 简单 `SW_LID` | 🟡 未单独验证 | vendor 用 `oplus,magcvr_mkh100a` 阈值检测；主线仅上报开关 |
| 触摸固件 | — 不加载/不刷写 | ✅ 控制器自带 flash 固件 | 主线驱动不 request_firmware；stock 的 `AA601` 升级路径不在 tail |
| 区域/面板变体 | 🟡 24831/24863 均接受 | 仅 AD296（BOE，18×39）面板实测 | 触摸按固件上报几何自适应；17×38（panel_type 10）未验证；AC180 面板支持归属 M25 显示/面板任务（M25 已实现运行时识别与 AC180 支持） |

## 2. 触摸屏（Synaptics S3910，SPI19）

### 2.1 DTS 与硬件对照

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

### 2.2 驱动绑定检查

- 绑定 `Documentation/devicetree/bindings/input/touchscreen/syna,s3910.yaml` 的 required 为：`compatible`、`reg`、`interrupts`、`reset-gpios`、`vdd-supply`、`avdd-supply`。主线 DTS 使用 `interrupts-extended`（标准等价属性）且其余齐备；dt-schema 已知例外文件 `devices/infiniti/dt-schema.known` 不含触摸节点，说明 `devices/check` 无触摸告警。
- 可选属性 `panel`、`wakeup-source`、`syna,report-rate` 均被驱动读取：`synaptics_tcm_spi.c:1911`（`syna,report-rate`）、`:1907`/`:2043`（`drm_is_panel_follower` + `devm_drm_panel_add_follower`）、`:2028-2035`（`devm_device_init_wakeup` + `dev_pm_set_wake_irq`）。
- 驱动**不解析** `firmware-name`、`syna,tcm-*` 等 vendor 属性，也不请求固件；只要求全双工 SPI 和中断（`:1897-1901`）。vendor 常用的 `syna,*` 属性主线无需补齐。
- 报告率：驱动通过动态配置 `0xe6` 写入 `syna,report-rate`（`:90`、`:1675-1686`）。vendor `Syna_tcm_S3910.c:4947` 明确打印 `0x01:120HZ,0x02:180HZ,0x03:240HZ`，因此 DTS `<3>` = 240 Hz 正确。DTS 注释“firmware starts at 125 Hz”与 vendor 日志（120 Hz）不一致，仅是注释笔误，无功能影响。
- 报告布局：驱动上报前安装固定布局（普通 `syna_tcm_touch_config`，跟随面板时 `syna_tcm_gesture_config`，`:303-323`），并读取控制器返回的布局校验；几何尺寸（`max_x/max_y/max_objects`）从固件 app info 动态读取（`:1596-1601`），因此 18×39 与 17×38 两种 TP 都能自适应。
- 面板跟随：`display_panel` 节点在主线 `kaanapali-oneplus-infiniti.dts:1705`，compatible 为 `oneplus,infiniti-ad296`, `oneplus,infiniti-aa601`；驱动 `panel-oneplus-infiniti-aa601.c:2832` 匹配两者，`drm_is_panel_follower()` 只要存在 `panel` 属性即为真（`drm_panel.c:632`），触摸与面板上下电顺序已联动。

### 2.3 配置、模块与 tail

- `devices/infiniti/kernel.config:7`：`CONFIG_TOUCHSCREEN_SYNAPTICS_TCM_SPI=m`。
- 本地发布产物 `releases/local-infiniti/daily/artifacts/kernel.config` 同样为 `=m`；`modules-root/lib/modules/7.3.10/` 含 `synaptics_tcm_spi.ko.zst`，`modules.alias` 有 `of:N*T*Csyna,s3910C* -> synaptics_tcm_spi`。
- `phonewave/devices/infiniti/device.toml`：`[touch] controller = "syna,s3910"`，与驱动/DT 一致。
- `phonewave/devices/infiniti/boot/tail/stock-firmware.conf` 只从 modem 分区提取 ADSP/CDSP/modem/IPA 固件；触摸固件不在 tail，也不被主线驱动请求（见第 7 节）。

## 3. 侧键与按键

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

## 4. 振动马达（PMIH0108 Haptics）

- 主线 DTS `&pmih0108_e1_haptics`（`:1109-1116`）：`qcom,vmax-microvolt = <1600000>`、`qcom,lra-period-us = <7690>`、`status = "okay"`。
- 节点定义在 `pmih0108-kaanapali.dtsi:62-69`：`compatible = "qcom,pmih0108-haptics", "qcom,spmi-haptics"`，`reg = <0xf000>, <0xf100>`，`reg-names = "cfg", "ptn"`，中断 `fifo-empty`，挂在 `spmi_bus1` 的 `pmic@7`。
- 绑定 `Documentation/devicetree/bindings/input/qcom,spmi-haptics.yaml`：`qcom,vmax-microvolt` 须为 50000 的倍数（1600000 合法），`qcom,lra-period-us` 须为 5 的倍数且在 5..20475（7690 合法）。
- vendor `oplus-misc-24831.dtsi:1-15`：`qcom,vmax-mv = <1600>`、`qcom,lra-period-us = <7692>`、`qcom,fifo-vmax-mv = <8300>`、`qcom,vibrator-type = <816>`、`oplus,livetap_support` 等。vendor 7692 不是 5 的倍数，主线取最接近的 7690；其它 vendor 私有调参属性主线驱动不支持，但 `FEATURES.md` 记录基础 FF/触感在 devices-4 已工作。
- 配置：`devices/infiniti/kernel.config:36` `CONFIG_INPUT_QCOM_SPMI_HAPTICS=m`；发布产物另有 `CONFIG_INPUT_FF_MEMLESS=m`；模块 `qcom-spmi-haptics.ko` 已在 tail。驱动输入名 `"qcom-spmi-haptics"`（`qcom-spmi-haptics.c:1276`），与 `phonewave/devices/infiniti/device.toml` 的 `[haptics] input_name` 一致。

## 5. 红外发射（IR LED，SPI16）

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

## 6. 指纹与其它输入节点

- 指纹：主线 DTS `fingerprint`（`:78-88`）`compatible = "oneplus,infiniti-fingerprint"`、`reset-gpios = <&tlmm 82 GPIO_ACTIVE_LOW>`、`interrupt-gpios = <&tlmm 99 GPIO_ACTIVE_HIGH>`、`vdd-supply = <&vreg_l9b_3p2>`、pinctrl `fingerprint_default`（`:2019-2033`）。
  - vendor `oplus-uff-24831.dtsi`：IRQ GPIO99、reset GPIO82，ldo 3.2 V，与主线一致；Goodix 超声传感器判断未确认（现有记录如此），传感器总线在 QTEE 内，Linux 只负责供电/复位/中断。
  - 主线驱动 `drivers/misc/oplus-uff-fp.c:267-330`，匹配表 `:371-372`；绑定 `Documentation/devicetree/bindings/misc/oneplus,aston-fingerprint.yaml` 与 DTS 完全一致；`devices/infiniti/kernel.config:30` `CONFIG_OPLUS_UFF_FP=m`，`oplus-uff-fp.ko` 在 tail。
  - 它不注册 Linux input 设备，不是触摸输入的一部分；`FEATURES.md` 记录 functional 仍为 partial（等内核 #143 与 phonewave 指纹 PR）。本轮无需改 DT。
- 磁吸/霍尔：主线 `event-hall-sensor` 用 `gpio-keys` 上报 `SW_LID`，vendor 的 `oplus,magcvr_mkh100a` 是带阈值/校准的磁吸检测驱动。主线是简化实现，未在 FEATURES 中单列验证；可能灵敏度/防抖与 stock 不同，属低优先级风险。
- 其它输入相关节点：`/proc/bus/input/devices` 预期出现 `gpio-keys`（音量-/Plus/霍尔）、`synaptics_tcm_spi`、`synaptics_tcm_gesture`、`qcom-spmi-haptics`；电源/音量+ 由 `pmk8350-pwrkey`/`pmk8350-resin` 提供。DTS 中无其它未接线的输入设备（NFC 等非输入子系统）。

## 7. 触摸固件、区域与面板变体

- **固件加载方式**：主线 `synaptics_tcm_spi` 不调用 `request_firmware`，控制器运行自身 flash 中的应用固件；若控制器停在 bootloader 模式，驱动只报 `failed to run application firmware` / `controller is in firmware mode` / `waits for a firmware download, which is not supported`（`synaptics_tcm_spi.c:1240-1265`）。所以 boot tail 不需要触摸固件，`stock-firmware.conf` 也未包含触摸固件。
- **stock 固件名**：vendor TP dtsi 声明 `firmware_name = "AA601"`（`:209`、`:292`）；AD296（BOE，18×39）实际是否使用该固件名尚未验证（与 `DT_DIFF_CHECKLIST.md:52` 的触摸行一致）。vendor 触摸通用驱动 `touchpanel_common_driver.c:1505-1640` 通过 `request_firmware()` 更新（`kernelFwUpdate` 发 uevent 供选择），即 Android 侧固件位于 vendor/odm 分区（常见 `/vendor/firmware` 或 `/odm/firmware`）。当前 `device-backup` 只备份了 boot/dtbo/vendor_boot/modem/bluetooth/persist，没有 vendor/odm 镜像，**离线无法确认/提取该固件文件（vendor 声明名 `AA601`）**；主线不需要它。若后续要支持离线刷触摸固件或修复控制器 bootloader 模式，需要从 stock 的 vendor/odm 重新提取，届时再补 `stock-firmware.conf` 或工具。
- **区域**：vendor 同一份 TP 配置支持 `platform_support_project = <24831 24863>`、`platform_support_project_dir = <24831 24831>`；`dtbo_a.img` 8 个 entry 中 `0x60ff`=24831（entry 0/3/5/7）、`0x611f`=24863（entry 1/2/4/6），触摸节点内容相同。主线 `0001` 补丁已让 `chosen/fdt-handoff` 接受两种 `oplusboot.prjname`。
- **面板/触摸型号变体**：vendor TP dtsi `panel_type = <3 10>`，子节点 `S3910_PANEL10 { touchpanel,tx-rx-num = <17 38>; }`，默认 `<18 39>`；`platform_support_project_commandline` 为 `mdss_dsi_panel_AD296_P_3_A0020_dsc_cmd` 与 `mdss_dsi_panel_AC180_P_3_A0020_dsc_cmd`。`dtbo_a.img` 中 stock 面板 DTB 覆盖 `AA601_P_7_A0020`、`AD296_P_3_A0020`、`AD296_P_3_A0020_evt`、`AC180_P_3_A0020` 四种。
  - 主线触摸驱动从固件 app info 读取 `max_x/max_y/max_objects`（`:1596-1601`），两套 TX/RX（18×39 / 17×38）共用同一报告布局，理论上都支持；实测机为 AD296（BOE，18×39），17×38 的 `panel_type 10` 仍未验证。
  - 主线显示面板驱动当前匹配 `oneplus,infiniti-ad296` 与 `oneplus,infiniti-aa601`（`panel-oneplus-infiniti-aa601.c:2832-2835`）；**AC180 面板已记录，归属 M25 显示/面板任务（M25 已实现运行时识别与 AC180 支持）**。触摸侧对 17×38（panel_type 10）仍需在对应模组真机确认。
  - vendor dtsi 的 `platform_support_project_commandline` 列 AD296/AC180，实测机为 AD296（BOE，18×39）；主线 panel 驱动另有 AA601 兼容项（AA601_P_7）；这些是不同批次的显示/触摸模组，非 region 差异。vendor 声明的 `firmware_name = "AA601"` 对 AD296 实际是否生效未验证（与 `DT_DIFF_CHECKLIST.md:52` 一致）。

## 8. 已就绪 vs 缺失/风险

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

## 9. 真机验证命令（Denial 启动后）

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

## 10. 证据索引

- 主线：`linux-perpetua/arch/arm64/boot/dts/qcom/kaanapali-oneplus-infiniti.dts:78-137, 1705-1725, 1951-1966, 1978-2056, 2091, 2131-2143, 2165-2189, 2237-2248`；`devices/infiniti/kernel.config:7,25,26,30,36`；`devices/infiniti/dt-schema.known`。
- 主线驱动/绑定：`drivers/input/touchscreen/synaptics_tcm_spi.c:90,137-146,303-323,1346,1533,1590,1675,1887-2050`；`Documentation/devicetree/bindings/input/touchscreen/syna,s3910.yaml`；`drivers/gpu/drm/panel/panel-oneplus-infiniti-aa601.c:2832-2835`；`drivers/media/rc/ir-spi.c:22,37-167`；`Documentation/devicetree/bindings/leds/irled/ir-spi-led.yaml`；`drivers/input/misc/qcom-spmi-haptics.c`；`Documentation/devicetree/bindings/input/qcom,spmi-haptics.yaml`；`drivers/misc/oplus-uff-fp.c:267-372`；`Documentation/devicetree/bindings/misc/oneplus,aston-fingerprint.yaml`。
- vendor 源码（`refs/op15-modules`，git 树）：`kernel_platform/qcom/opensource/devicetree/oplus/tp/infiniti-oplus-tp-24831.dtsi:28-341, 355-380, 423-470, 516-523`；`oplus/oplus_misc/oplus-misc-24831.dtsi:1-15`（24863 同）；`qcom/canoe-mtp.dtsi:16-45`；`vendor/oplus/kernel/touchpanel/oplus_touchscreen/Synaptics/Syna_tcm_S3910/synaptics_tcm_S3910.c:4947`；`vendor/oplus/kernel/touchpanel/oplus_touchscreen_v2/touchpanel_common_driver.c:1505-1640, 2836`；`vendor/oplus/sensor/kernel/oplus_consumer_ir/oplus_ir_spi.c:35`（1/3 占空比注释）与 `oplus_ir_core.h:20`（`IR_DEFAULT_DUTY_CYCLE = 3`）、`oplus_ir_core.c`（仅 `vdd_type == 0` 时取 regulator）。
- vendor stock DTBO：`device-backup/backup/dtbo_a.img` 反编译（临时目录，已清理）：fragment@23 `consumer_ir_core`（`vdd-type = <0x02>`、`vdd-supply = <&pmh0101_l9>`、`vdd-min/max-vol = <0x30d400>`）、fragment@24 `consumerIr@0`、fragment@42 TP 节点、fragment@43 Plus Key、fragment@45 synaptics-tcm；24831=`0x60ff` / 24863=`0x611f`。
- 本地构建/产物：`releases/local-infiniti/daily/artifacts/kernel.config`（IR_SPI=m、LIRC=y、RC_CORE=m、TOUCHSCREEN_SYNAPTICS_TCM_SPI=m、INPUT_QCOM_SPMI_HAPTICS=m、INPUT_FF_MEMLESS=m、OPLUS_UFF_FP=m）；`releases/local-infiniti/daily/modules-root/lib/modules/7.3.10/modules.alias`（syna,s3910 / ir-spi-led / infiniti-fingerprint）。
- 真机状态：`phonewave/FEATURES.md` “infiniti: OnePlus 15 (SM8850)” 表（Touch、Keys、Haptics、Wake from screen off、Fingerprint partial）；`vili` IR 行（`FEATURES.md:632`）。
