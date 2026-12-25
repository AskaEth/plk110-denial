# 外设适配审查：摄像头 / 传感器 / 充电 / 指纹 / USB-C

最后更新：2026-12-25

适用范围：OnePlus 15（PLK110 / infiniti，SM8850 / kaanapali），Denial Mobile + Linux Perpetua。覆盖触摸、无线、音频、显示之外的其余外设：摄像头（IMX906 / OV50D40 / S5KJN5 / IMX709、AK7375 / DW9719、AT24 EEPROM、闪光灯、CAMSS）、ADSP 传感器、充电/电池/电量计/BCL/无线充电、热管理、UFF 指纹电源、USB/Type-C/DP Alt Mode，以及模块加载与固件/板级配置。

审查基线：

- 内核/DTS：WSL `linux-perpetua`，`e82798fd6`（本地补丁 `0001`–`0015` 之上）。
- 配置：`devices/config infiniti` 在临时目录重新生成的 `.config`，以及 `releases/local-infiniti/daily/artifacts/kernel.config`、`modules-root/lib/modules/7.3.10/`。
- 厂商参考：`dtbo_a.img` 反编译的 `反编译的 entry0.dts`，以及 `device-backup/backup/persist.img`（只读检查）。
- Phonewave：WSL `phonewave`，`eb8a16e` + 未提交基线。

状态图例与 `HARDWARE_ADAPTATION.md` 一致：✅ 真机已验证、🟡 代码/配置已就绪待真机、⬜ 尚未完成或需真机/私有材料。

## 1. 结论摘要

- **内核、DTS、配置侧没有发现需要修改的缺口**。四摄、AF、EEPROM、闪光灯、CAMSS + 外置 CSI2 PHY、ADSP 传感器、PMIC GLINK/battmgr、BCL、NU1669、热区、UFF 指纹、USB-C/DP Alt Mode 的 DT 节点和驱动绑定一一对应；`devices/config infiniti` 生成的配置中对应驱动全部为 `=y`/`=m`，`modules.alias` 含全部 OF modalias，`modules.dep.bin` 随 tail 打包。
- **离线可补的用户态缺口在摄像头**：`services/camera/braun/sensors/` 缺 IMX906、IMX709、S5KJN5 的 sensor profile。IMX906/IMX709 的增益编码 `16384 - 16384/gain` 没有线性最小值，braun 会退回“gain unknown, left at 1x”，自动曝光无法调模拟增益；`devices/infiniti/boot/tail/` 也缺少三颗后摄的 role 标定文件。已提供 `patches/0019-phonewave-braun-infiniti-camera-profiles.patch`。
- **需真机或私有材料的项**：SuperVOOC/旁路充电协议、NU1669 芯片固件、ADSP 传感器的 stock `vendor`/`odm` 配置与 `persist` 标定、指纹用户态（可信应用、标定、屏下位置）、相机色彩/对焦/LSC 标定。
- **低优先级观察（未改）**：
  - `s5kjn5` 驱动请求 `vddm`、`vddio1p2` 两路稳压器，但 DT 只给出 `vddio`/`vddd`/`vdda`/`afvdd`。`devices/infiniti/kernel.config` 构建中 `CONFIG_REGULATOR=y` 且 DT 环境允许 dummy regulator，驱动 probe 不会失败，只会在 dmesg 留下 “supply vddm not found, using dummy regulator”；`vddio1p2` 是 1.2 V I/O 模式专用，本机用 1.8 V I/O，可忽略。若确认 VDDM 与 `vreg_l1m_1p0` 同轨可再补 alias。
  - 主线 `nu1669-charger.c` 不加载厂商 DT 的 `oplus,fw_data`（见 4.3）。
  - 热敏电阻 ADC（`QCOM_SPMI_ADC5_GEN3`/`GENERIC_ADC_THERMAL`/`THERMAL_WEIGHTED_SENSOR`）是模块，rootfs 挂载前只有 PMIC 温度告警与 `pmic_glink` 在内核里；救援模式停留或早启阶段 `skin`/`xo` 90 °C critical 与 USB-C 口温限流尚未注册（见 4.6）。

## 2. 状态总表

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
| PMIC GLINK 充电/电量计 | 🟡 | DTS `335-401`；`qcom_battmgr.c:449,1166,4628,5241-5248`；`kernel.config` 继承 `QCOM_PMIC_GLINK=y`、`UCSI_PMIC_GLINK=y`、`BATTERY_QCOM_BATTMGR=m` | SuperVOOC/旁路充电未实现；只有 PD 9 V/2 A、普通 2 A 与 4 档口温限流 | `/sys/class/power_supply/*` |
| BCL（PMIH0108 / PMH0101） | 🟡 | DTS `1076-1089,2152-2161`；`pmih0108.dtsi:52-59`；`kernel.config:33`；`qcom-bcl-hwmon.c:1455-1458` | 阈值沿用 bootloader；主线每路 2 级告警，厂商 DT 为 3 级 | `hwmon`/`thermal_zone` |
| 无线充电 NU1669 | 🟡 | DTS `1650-1668`；`kernel.config:63`；`nu1669-charger.c:1-21,767-830`；`panel-dtbo/entry0.dts:4641` `oplus,fw_data` | 主线驱动不加载 `oplus,fw_data`；磁吸对齐 `magcvr_mkh100a` 未适配 | `/sys/class/power_supply/wireless*` |
| 热管理（板/壳/皮/USB-C/XO） | 🟡 | DTS `276-332,536-730,1763-1800`；`kernel.config:22,53`；`persist.img` 温度通道数据 | 早启模块未内置（观察项） | `/sys/class/thermal/*` |
| UFF 指纹（电源/复位/中断） | 🟡 内核 / ⬜ 用户态 | DTS `78-89,2019-2036`；`kernel.config:30`；`oplus-uff-fp.c:370-375`；`persist.img` 有 `fingerprint/fingerprint_cali.bin`、`fp_cali_serial_number.txt` | tail 无 `fingerprint/sensor.conf`、签名 TA、`denial/fingerprint.json`、`gatekeeper`/`secure-storage`；传感器类型需确认 | `ls /dev/fingerprint_dev`、`fprintd-list` |
| USB/Type-C/DP Alt Mode | 🟡 | DTS `335-401,1122-1148,1579-1600`；`kaanapali.dtsi:3926-3960,4943-5035`；`kernel.config:8`；`wcd939x-usbss.c:1004-1008` | 无离线缺口；wcd_usbss 无 reset GPIO 与厂商 `wcd939x_i2c@e` 一致 | `/sys/class/typec/port0/*`、`modetest` |
| 模块自动加载/固件/tail | 🟡 | `devices/infiniti/kernel.config`；`modules-root` 有 `modules.dep.bin`/`modules.alias`；`build-boot.sh:41,53`；`stock-firmware.conf:5-11` | 无 | `lsmod`、`dmesg` 查看固件/驱动加载 |

## 3. 内核 / DTS / 配置证据

### 3.1 摄像头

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

### 3.2 ADSP 传感器

- `phone.conf:4` `sensors=adsp`，`tail-units` 启用 `hexagonrpcd@adsp.service`；`stock-sensors --dsp adsp` 从 `super` 的 `vendor`（`etc/sensors/config`、`etc/sensors/sns_reg_config`）、`odm`（`etc/sensors/config` 或 `etc/sensor/config`）和 `persist`（`sensors/registry/registry`、`factory_data`）复制到 `/run/hexagonrpcd`，等 `/dev/fastrpc-adsp*` 最多 30 s。
- 本机 `persist.img` 确有 `sensors/registry/registry`（36864 字节）、`sns_reg_version`、`parsed_file_list.csv`，以及 `sensors_list.txt`（含 `accel`、`gyro`、`mag`、`gyro_cal`、`mag_cal`、`proximity`、`wise_rgb`、`ambient_light_rear`、`rgb_rear`、`flicker_rear`、`spectral_rear` 等），说明默认“复制 persist registry”路径适用，不需要 `hexagonrpcd/registry.conf`（该文件只在 barbet 等自编译 registry 的机型存在，若误加会让 OnePlus ADSP 在 `SNS_REG_INIT` 断言）。`stock-sensors` 已含 OnePlus `odm/etc/sensor/config` 路径（hexagonrpcd 补丁 0002）。
- 内核侧：`CONFIG_QCOM_FASTRPC=m`、`CONFIG_QCOM_Q6V5_PAS=m`、`QCOM_Q6V5_ADSP=m`、`QCOM_RPROC_COMMON=m` 均启用；`&remoteproc_adsp` 的 `firmware-name` 与 `fastrpc` 节点（DTS 中 `adsp_rpc_remote_heap_mem` 8 MiB）在树内；`adsp.mdt`/`adsp_dtb.mdt` 在 `stock-firmware.conf` 的 `required` 中，`stock-firmware.sha256` 有基线哈希。
- `steinerd` 通过 D-Bus 按需启动（`services/sensors/steinerd/packaging/org.steinerd.service`）；`phone.conf` 无需 `steinerd=at-boot`，与其他 OnePlus/Kaanapali 机型一致。`phone.conf` README 说明传感器轴即屏幕轴，无需 `steinerd/top`。

### 3.3 充电 / 电池 / 电量计 / 无线充电

- **PMIC GLINK / qcom_battmgr**：DTS `pmic_glink: pmic-glink`（`335-401`）使用 `oneplus,kaanapali-pmic-glink` + `qcom,kaanapali-pmic-glink`；属性 `monitored-battery`、`oneplus,series-cells = <2>`、`oneplus,wireless-receiver = <&wls_rx>`、`regulator-wls-boost`、`oneplus,wall-input-limit-microamp = <2000000>`、`oneplus,pd-9v-input-limit-microamp = <2000000>`、`oneplus,input-current-limits-microamp = <1500000 900000 500000 0>` 与 `qcom,pmic-glink.yaml` 及 `qcom_battmgr.c` 对应：
  - `oneplus,kaanapali-pmic-glink` 选择 `pmic_glink_oneplus_kaanapali_data`（`pmic_glink.c:449-455`）。
  - OPLUS 电量计：`oneplus,series-cells`（`qcom_battmgr.c:5241`）把固件单节读数换算为 2 串；`oneplus,wireless-receiver`（`qcom_battmgr.c:1166,5248`）注册无线输入；`oneplus,input-current-limits-microamp`（`qcom_battmgr.c:4628`）注册 `qcom-battmgr-input` cooling device，DTS 热区的 `<&pmic_glink 0 3>`（三档限流）与 `<&pmic_glink 4 4>`（停充）与之匹配。
  - 厂商 DT `oplus,adsp-voocphy`、`oplus,mms_gauge`、`oplus,virtual_gauge`、`oplus,vooc` 是 OPlus 私有充电框架；主线以 `qcom_battmgr` 的 OPLUS 分支替代电量计/无线输入/口温限流，**不实现 SuperVOOC/SVOOC 私有快充协议与旁路充电**（`qcom_battmgr.c:4130` 注释仅把非 PD 源识别为 `SuperVOOC/DCP wall charger`，按普通墙充 2 A 处理）。厂商 DT 没有 SC8547 电荷泵节点（使用 `oplus,adsp-voocphy`），因此 `CONFIG_CHARGER_SC8547` 未启用是正确的。
  - `battery: simple-battery` 仅 `charge-full-design-microamp-hours = <3650000>`（2 串，对应标称 7300 mAh），满足 `monitored-battery` 容量需求。
- **BCL**：DTS `&pmih0108_e1 { sensor@4700 }`（`1076-1089`）与 `&spmi_bus0 { pmic@1 { sensor@4700 } }`（`2152-2161`）分别对应 PMIH0108/PMH0101，兼容 `qcom,pmih0108-bcl`/`qcom,pmh0101-bcl`，`qcom-bcl-hwmon.c:1455-1458` 匹配，中断名 `max-min`/`critical` 符合 `qcom,pm7250b-bcl.yaml`；`CONFIG_SENSORS_QCOM_SPMI_BCL=m`（`kernel.config:33`）。厂商 DT 的 PMH0101 BCL 有 3 级告警，本机沿用 bootloader 阈值且主线只建模 2 级。
- **NU1669**：DTS `i2c_hub_1` 下 `wireless-charger@36`（`1650-1668`）与 `nuvolta,nu1669.yaml` 完全对应（`pg-gpios`、`enable-gpios`、`force-pd-gpios`、`tx-supply = <&wls_boost>`、事件中断 GPIO 169）；`CONFIG_CHARGER_NU1669=m`（`kernel.config:63`），驱动 `nu1669-charger.c:767-830` 读取这些 GPIO/regulator 并注册 `POWER_SUPPLY_TYPE_WIRELESS`。厂商 DT `oplus,nu1669@36` 含大块 `oplus,fw_data`（芯片固件镜像），主线驱动只读 SRAM 窗口的 `FW_VER`/状态（`nu1669-charger.c:655-672`）而不下发固件；若芯片断电后不保留固件，无线充电将无法启动，需真机确认（属于需真机/固件项，见 4.3）。
- **厂商 `oplus,adsp-voocphy` / `oplus,mms_gauge` / `oplus,virtual_gauge` 的替代关系**：主线上位由 `qcom_battmgr` 固件接口完成，无需新增主线驱动；其寄存器/策略表（`oplus,virtual_gauge` 的 `batt_capacity_mah = 0x1c84 = 7300`、各种温区曲线）不在主线实现范围内，仅影响私有快充/显示精度。

### 3.4 热管理

- 热敏通道（DTS `276-332,1763-1800`）：`board_temp`/`skin_temp`/`usb_conn_l/r_temp`/`xo_temp` 走 `pmk8850_vadc` 的 `0x148/0x144/0x274a/0x275e/0x44`，`case_temp` 以 45:55 加权 `0x148` 与 `0x274d`（无线线圈）；通道号与厂商 DT `io-channels = <pmk8850_vadc 0x274a/0x275e>` 一致。驱动为 `qcom-spmi-adc5-gen3`、`generic-adc-thermal`、`thermal-weighted-sensor`，配置 `kernel.config:22,53` 与 base 配置均为 `=m`。
- 热区（DTS `536-730`）：`board-thermal` 4 档齿轮（CPU/GPU cooling maps）、`case-thermal`（仅报告）、`skin-thermal` 90 °C critical、`usb-conn-l/r-thermal` 50 °C 限流/60 °C 停充/70 °C 关机（cooling-device 与 `pmic_glink` 4 档一致）、`xo-thermal` 78 °C 降频/90 °C critical；另 `pmih0108-thermal`/`pmh0101-thermal`/`pm8010-n-thermal` 等 PMIC 热区来自 dtsi。
- 早启观察项：这些传感器/加权驱动均为模块，rootfs 挂载并启动 udev 前不会注册；救援模式或 rootfs 未挂载时只有 PMIC temp-alarm（`CONFIG_QCOM_SPMI_TEMP_ALARM=y`）与 `pmic_glink` 在内核。如果要求救援/充电早启阶段也启用 `skin`/`xo` critical 与口温限流，可在 `devices/infiniti/kernel.config` 将 `QCOM_SPMI_ADC5_GEN3`、`GENERIC_ADC_THERMAL`、`THERMAL_WEIGHTED_SENSOR` 改为 `=y`（本次未改，因不影响正常启动且其他 OnePlus 机型同样为 `=m`）。

### 3.5 UFF 指纹

- 内核：DTS `fingerprint` 节点（`78-89`）`compatible = "oneplus,infiniti-fingerprint"`，`reset-gpios = <&tlmm 82>`、`interrupt-gpios = <&tlmm 99>`、`vdd-supply = <&vreg_l9b_3p2>`，pinctrl `2019-2036`；`oplus-uff-fp.c:370-375` 匹配，绑定 `oneplus,aston-fingerprint.yaml` 允许 `oneplus,infiniti-fingerprint`；`CONFIG_OPLUS_UFF_FP=m`（`kernel.config:30`），模块与 OF alias 均在 tail。驱动只管理电源/复位/中断（SPI 由 QTEE 持有），misc 设备由 `oplus-uff-fp.c:314` 注册为 `/dev/fingerprint_dev`。
- 厂商参考：`dtbo_a` `fingerprint_dev`（`entry0.dts:3645-3710`）为 `oplus,fp_spi`，IRQ GPIO 99、reset GPIO 82、LDO 3.2 V，与主线一致。
- **用户态缺口（无法离线补齐）**：`phonewave/devices/infiniti/boot/tail/` 没有 `fingerprint/sensor.conf`、`firmware/<trusted-app>`、`denial/fingerprint.json`，`phone.conf` 也未设 `gatekeeper=...`/`secure-storage=...`；`services/fingerprint/README.md` 现有 worker 只有 `uff`（aston Goodix G7s 光学）、`goodix`（nx809j Goodix GUM5228 超声）、`jiiov`、`g6`、`fpc`。主线 binding 描述称 OnePlus 15（infiniti）为超声传感器，但本机 `persist.img` 有 `fingerprint/fingerprint_cali.bin` 与 `fp_cali_serial_number.txt`（与 aston 光学 UFF 标定文件同名，serial 内容含 “Get panel serial number”），且 `infiniti` 面板驱动 `panel-oneplus-infiniti-aa601.c` 不像 aston 那样提供 `/dev/fp_illumination`。因此传感器家族、TA 名称、`Project=`、屏下位置和是否需要 illumination 必须以真机 `vendor`/`odm` 与 `persist` 内容确认后，才能写 `sensor.conf` 与 `denial/fingerprint.json`。

### 3.6 USB / Type-C / DP Alt Mode

- DTS：`usb-c-connector`（`365-401`）port@0 HS 接 `usb_dwc3_hs`，port@1 SS 接 `usb_dp_qmpphy_out`，port@2 SBU 接 `wcd_usbss_sbu_mux`；`&usb`/`&usb_dp_qmpphy`/`&usb_hsphy` 在 `1122-1148` 启用，eUSB2 repeater 在 `1117-1120` 供电。`&i2c3` 下 `wcd_usbss: typec-mux@e`（`1579-1600`）`compatible = "qcom,wcd9395-usbss", "qcom,wcd9390-usbss"`，`mode-switch`/`orientation-switch`、port@0 接 connector port@2；`wcd939x-usbss.c:1004-1008` 匹配 fallback；绑定 `qcom,wcd939x-usbss.yaml` 允许该写法。厂商 `wcd939x_i2c@e` 只有 `vdd-usb-cp-supply`，无 reset GPIO，和本 DTS 一致。
- 驱动与配置：`kaanapali.dtsi:3926-3960` 的 `usb_hsphy`（`qcom,kaanapali-m31-eusb2-phy` + `sm8750`）、`usb_dp_qmpphy`（`qcom,kaanapali-qmp-usb3-dp-phy` + `sm8750`）分别由 `PHY_QCOM_EUSB2_REPEATER=y`、`PHY_QCOM_QMP_COMBO=y` 支持；`usb` 使用 `qcom,kaanapali-dwc3`（`CONFIG_USB_DWC3_QCOM=y`、`DWC3_DUAL_ROLE=y`、`USB_ROLE_SWITCH=y`）；`pmic_glink` 由 `CONFIG_QCOM_PMIC_GLINK=y`、`CONFIG_UCSI_PMIC_GLINK=y` 提供 UCSI Type-C 端口，`CONFIG_TYPEC_DP_ALTMODE=m` 随 tail 模块自动加载；`CONFIG_DRM_MSM_DP=y` 与 `&mdss_dp0`（DTS `okay`、link-frequencies）配合输出 DP；DP 音频 DAI link 见 `patches/0012` 与 `notes/dp-audio.md`。
- 与 iceland/nx809j 相比，infiniti DTS 没有在 `&usb` 里显式写 `dr_mode = "otg"` 与 `role-switch-default-mode = "peripheral"`；`kaanapali.dtsi:5003` 已有 `usb-role-switch`，dwc3 默认 `dr_mode=otg`，且真机串口/SSH 已通过 Type-C 枚举（启动日志 acm.usb0），不缺功能；如后续发现拔插角色切换延迟可再显式补默认 peripheral。

### 3.7 模块自动加载、固件与板级配置

- `devices/infiniti/kernel.config` 把设备自有驱动写为模块（摄像头、AF、EEPROM、NU1669、BCL、指纹、加权热传感器、ADC5、IR 等）；基础驱动（`DRM_MSM_DP=y`、`USB_DWC3_QCOM=y`、`QCOM_PMIC_GLINK=y`、`UCSI_PMIC_GLINK=y`、`PHY_QCOM_QMP_COMBO=y`、`QCOM_SPMI_ADC5=y`、`LEDS_QCOM_FLASH=m`、`BATTERY_QCOM_BATTMGR=m`、`QCOM_FASTRPC=m`、`I2C_QCOM_CCI=m`、`VIDEO_QCOM_CAMSS=m`、`PHY_QCOM_MIPI_CSI2=m`、`TYPEC_DP_ALTMODE=m` 等）来自 `arch/arm64/configs/defconfig`/`qcom.config`/`kaanapali.config`，在 `devices/config infiniti` 临时生成配置与 release 的 `artifacts/kernel.config` 中均确认存在。
- `modules-root/lib/modules/7.3.10/` 带完整 `modules.dep.bin`/`modules.alias`（由 `modules_install` 生成），`image/boot-tail` 整目录打入 tail，`modules.alias` 里摄像头、CSI PHY、CCI、闪光灯、BCL、ADC5、NVMe/传感器、NU1669、`oneplus,infiniti-fingerprint` 的 OF alias 齐全；因此 udev 可按 OF modalias 自动加载，无需 `modules.conf` 手工列表。`build-boot.sh:41,53` 把 GPU、Wi-Fi、蓝牙、VPU 固件与 `OnePlus-15-tplg.bin` 打进 tail。
- `stock-firmware.conf:5-11` 从 `modem` 分区 `image/` 只读提供 `adsp/adsp_dtb/cdsp/cdsp_dtb/modem/modem_dtb/ipa_fws` 到 `qcom/kaanapali/oneplus/infiniti`，`required` 包含 `adsp.mdt adsp_dtb.mdt modem.mdt modem_dtb.mdt ipa_fws.mdt`；`cdsp.mdt`/`cdsp_dtb.mdt` 在 `.sha256` 清单里但没有列为 `required`（缺 CDSP 不影响启动，可接受）。
- 外设驱动中只有 NU1669/相机标定/指纹 TA 涉及仓库外二进制：摄像头、传感器、AF、EEPROM、闪光灯、BCL、指纹电源、USB/DP 驱动都不请求 `request_firmware()`；传感器与相机标定走 `super`/`persist` 只读挂载与用户态服务。

## 4. 本次补丁与剩余项

### 4.1 已补：`patches/0019-phonewave-braun-infiniti-camera-profiles.patch`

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

### 4.2 相机仍缺（需真机/测量）

- 三颗后摄的 `zoom`（视场比）、`[focus]` travel/start、`[[locus]]`、`[[ccm]]`、`[[shading]]`；`persist/camera/*_camera_info.bin` 里有每颗摄像头的出厂 VCM 位置字段（Macro/Inf/Middle Position）和 EFL 字段，可作为真机对焦行程/视场标定的起点（具体数值属于设备专属校准数据，不在此公开），但字段含义与 braun 的 0–1023 行程需对照驱动范围换算。
- 前摄 IMX709 只补了 sensor profile，未加 `devices/infiniti/boot/tail/braun/imx709.toml`（无 role；face 由 DT `orientation = <0>` 判定；色彩标定待真机）。
- 相机 `libcamera` 不在主线使用路径：Denial 的相机栈是 `braun`（`services/camera/braun`，直接走 `qcom-camss` media graph），无需额外 libcamera 配置。

### 4.3 无线充电 NU1669（需真机确认）

- 厂商 DT `oplus,nu1669@36` 携带 `oplus,fw_data`；主线驱动不下载固件，只在 PG 上升沿读 `FW_VER`/`RPP_TYPE` 日志（`nu1669-charger.c:655-672`）。若真机 `/sys/class/power_supply/wireless*` 不出现或 `dmesg` 无 `on a BPP/EPP pad`，需确认芯片是否内置固件或从厂商分区提取并实现固件下发。
- 磁吸对齐（`oplus,magcvr_mkh100a`，厂商 `entry0.dts:4591`）未适配，仅影响磁吸配件识别，不影响 Qi 充电。

### 4.4 充电协议（需用户态/新驱动）

- 主线 `qcom_battmgr` 仅实现 PD 9 V/2 A、非 PD 墙充 2 A、4 档口温限流、无线 Boost、双串电量显示；SuperVOOC/SVOOC 的高压直充、旁路充电、充电 IC 策略需 OPlus 私有协议支持，不在本次外设审查范围，也未见上游驱动。若需要快充，属于新驱动/用户态工作量。

### 4.5 指纹用户态（需真机/私有材料）

- 需要从真机 `vendor`/`odm` 确认传感器家族（binding 文档写超声；persist 文件名与 aston 光学 UFF 相同；面板驱动无 `/dev/fp_illumination`），然后补：
  - `devices/infiniti/boot/tail/fingerprint/sensor.conf`；
  - 对应签名 TA（`firmware/goodix/goodixfp64.elf` 或 `firmware/uff/uff_gx.elf`）；
  - `devices/infiniti/boot/tail/denial/fingerprint.json`（屏下位置/尺寸，光学还需 illumination 配置）；
  - 如用 Goodix/JIIOV；`phone.conf` 增加 `secure-storage=goodix`、`gatekeeper=goodix`/`keymint=qcom` 等（参照 `devices/nx809j/boot/tail/phone.conf`）。
- `persist.img` 的 `fingerprint/` 标定文件保留在手机上，由 `fingerprint` 包的 `calibration` 只读导入，不进仓库。

### 4.6 早启热管理（可选）

- 如需在 rootfs 挂载前的救援/充电阶段也启用口温限流与 `skin`/`xo` critical，可在 `devices/infiniti/kernel.config` 将 `CONFIG_QCOM_SPMI_ADC5_GEN3`、`CONFIG_GENERIC_ADC_THERMAL`、`CONFIG_THERMAL_WEIGHTED_SENSOR` 由 `=m` 改 `=y`；需重编 Image/modules。当前未改，不影响正常启动。

## 5. 真机验证命令

### 5.1 摄像头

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

### 5.2 传感器 / 霍尔

```sh
systemctl status hexagonrpcd@adsp.service hexagonrpcd-stock-sensors@adsp.service steinerd.service
journalctl -b -u hexagonrpcd@adsp -u hexagonrpcd-stock-sensors@adsp -u steinerd
ls -l /run/hexagonrpcd/sensors/config /run/hexagonrpcd/sensors/registry
steinerctl list   # 或 busctl tree org.steinerd /org/steinerd
evtest            # 开合皮套应出现 SW_LID
```

### 5.3 充电 / 电池 / 无线 / BCL / 热管理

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

### 5.4 指纹

```sh
ls -l /dev/fingerprint_dev; dmesg | grep -iE 'uff|fingerprint'
systemctl status fprintd; fprintd-list "$USER"
```

### 5.5 USB/Type-C/DP Alt Mode 与模块加载

```sh
ls /sys/class/typec/; cat /sys/class/typec/port0/{data_role,power_role,orientation}
lsusb -t; dmesg | grep -iE 'dwc3|qmp|xhci|ucsi|wcd939x|typec|altmode'
cat /sys/class/drm/card*-*/status
ls /usr/lib/modules/$(uname -r)/modules.{dep,alias}.bin
modinfo -F alias /usr/lib/modules/$(uname -r)/kernel/drivers/media/i2c/imx906.ko.zst
```

## 6. 无法离线完成项汇总

- SuperVOOC/SVOOC、旁路充电、OPlus 私有充电策略/温区曲线。
- NU1669 芯片固件（`oplus,fw_data`）是否需主机下发；磁吸对齐 `magcvr_mkh100a`。
- ADSP 传感器 stock `vendor`/`odm` 配置与 `persist` 标定实际读取、传感器数据上报与唤醒。
- 指纹传感器家族确认、签名 TA、标定导入、屏下位置/光照与 Gatekeeper/安全存储配置。
- 相机色彩/对焦/LSC/视场标定（braun 的 `braun/<id>.toml` 与 sensor `max_gain` 实拍调整）。
- 实际射频/充电/外设功耗、s2idle 恢复与热区触发阈值需真机日志。
