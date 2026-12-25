# 快充协议审计：有线 / 无线 / 反向充电（OnePlus 15 / PLK110）

最后更新：2026-12-25

适用范围：OnePlus 15（PLK110 / infiniti，SM8850 / kaanapali），mainline linux-perpetua + phonewave boot tail。

审计输入（只读）：

- `denialwm/linux-perpetua` `perpetua/v7.3`，HEAD `18f06e51`（2026-12-24，公共仓库临时浅克隆；本机没有 WSL 共享树）。
- `denialwm/phonewave` `main`，HEAD `01f2aba`（公共仓库临时克隆）。
- `OnePlusOSS/android_kernel_modules_and_devicetree_oneplus_sm8850`，分支 `oneplus/sm8850_b_16.0.0_oneplus_15`，用于核对 stock 充电 DT 与 `oplus_chg_v2` 驱动接口（公共 OSS 源码）。
- 真机只读取证：PLK110 / OP611FL1，Android 17（`CP2A.260605.016`），stock 内核 `6.12.81-android16-6`，KSU `su` 下读取 `/sys/class/power_supply`、`/sys/class/oplus_chg`、`/sys/class/oplus_mms`、`/sys/firmware/devicetree/base`、`/sys/bus/i2c/devices` 与 `dmesg`；未插快充头（仅 USB SDP 5 V/0.5 A），未修改充电状态。
- 本地 `notes/hardware.md` Part 2 基于更早的树写成；其中“SuperVOOC/旁路未实现、NU1669 固件可能需主机下发”的结论已部分过时：当前 `perpetua/v7.3` 已合入 `qcom_battmgr` 的 Kaanapali 电池/口温/OTG/限充（PR #102）与 NU1669 收发（PR #163），`FEATURES.md` 的 infiniti 段已记录 2026-12-14 与 2026-12-21 的真机结果。`HARDWARE_ADAPTATION.md` 已按当前状态更新；本文充电结论以 `notes/fastcharge.md` 与本条为准。

## 1. 结论摘要

> 离线设计草图（PD 12 V / 电池温度降流 / 无线诊断扩展）见 [`charging-design.md`](charging-design.md)。

| 能力 | 当前状态 | 说明 |
| --- | --- | --- |
| USB PD 固定档（9 V） | ✅ mainline 已支持 | `qcom_battmgr`（`oneplus,kaanapali-pmic-glink`）通过 `OPLUS_SET_PDO` 向 SoCCP 充电固件申请 9 V，OnePlus 15 mainline DT 限 9 V/2 A（18 W PD 预算）；`FEATURES.md` 记录 devices-4 真机可用。stock DT 另有 PD/QC 12 V 36 W 预算（见下一行） |
| USB PD / QC 12 V（36 W） | ❌ mainline 未实现 | stock `oplus,wired` 声明 `oplus,pdqc12v-support`、`oplus_spec,pd-iclmax-ma = <3000>`、`qc-iclmax-ma = <3000>`，`input-power-mw` 中 PD=18000、PD12V=36000、QC12V=36000；mainline 只有 9 V PD 与 5 V DCP |
| USB PD PPS | ❌ mainline 未实现 | 硬件/stock 固件支持（`oplus,adsp_pps`、`oplus,virtual_pps`、`oplus,pps_charge`，目标 11 V / 5 A）；mainline 只申请固定 9 V，不发送 `USB_SET_PPS_VOLT/CURR` |
| UFCS | ❌ mainline 未实现 | stock 用 `oplus,adsp_ufcs` + `oplus,ufcs_charge`（目标 11 V，Oplus 10.9 A / 第三方 5.4 A）；mainline 无 ADSP UFCS 驱动、无 `ufcs_class`/`ufcsd` |
| SuperVOOC / SVOOC（120 W） | ❌ mainline 未实现 | stock 用 `oplus,adsp-voocphy`（VOOC 5.0，`oplus,vooc_project = 14`，`oplus,vooc_power_max_w = 120`）；mainline 只按普通墙充 2 A 处理，且没有 `oplus_chg_v2` 的曲线/温控/认证控制 |
| QC / HVDCP | 🟡 仅按 DCP 5 V/2 A | 固件上报 `0x80..0x82`（HVDCP / HVDCP 3 / 3.5），mainline 映射为 `DCP`，没有 `OPLUS_SET_QC`/QC 9 V/12 V 请求 |
| Qi 无线接收（BPP / EPP） | ✅ mainline 已支持 | `nu1669-charger.c` 驱动 NU1669（I2C `24-0036`、`oplus,nu1669@36` 兼容）；`FEATURES.md` 记录 devices-19 在 EPP 板上充电并唤醒 |
| Qi 无线快充（AirVOOC / AirSVOOC / EPP+ 50 W） | ❌ mainline 未实现 | stock `oplus,chg_wls`（`oplus,wls_power_mw = 50000`，`oplus,support_fastchg`，`oplus,fastchg_curr_max_ma = 5000`，`match-q`/FOD/CP）与 NU1669 内部 CP；mainline 驱动只读状态并报告输入，不发送认证/FOD/CP 配置 |
| 反向无线充电（10 W） | ✅ mainline 已支持（无 UI） | `qcom_battmgr` 提供 `wls-boost`（5–7 V / 0.5–1.5 A），NU1669 驱动提供 `tx_enable` 等 sysfs；`FEATURES.md` 记录 devices-19 实测 5–6 W |
| 旁路充电（battery hold） | ✅ mainline 已支持 | `qcom_battmgr-bat` 的 `charge_behaviour = inhibit-charge`，由主机保持并在重插后重发；PR #102 在 OnePlus 15 上验证，`FEATURES.md` 的 infiniti 段记录 Charging 使用电池管理器（devices-4） |
| 充电上限（75 / 80 %） | ✅ mainline 已支持 | 主机侧 `charge_control_start/end_threshold`（不写 SDAM）；UPower hwdb `61-phonewave-battery.hwdb` 提供 75–80 % 选项 |
| USB OTG 反向 5 V 升压 | ✅ mainline 已支持 | Kaanapali Oplus 固件的 OTG boost 由 `qcom_battmgr` 管理（仅无源 sink 时开启，3 A/3.4 V 保护） |
| BCL 电池限流保护 | 🟡 可用但有差距 | `qcom,pmih0108-bcl` / `qcom,pmh0101-bcl` 与 `CONFIG_SENSORS_QCOM_SPMI_BCL=m` 已配置；阈值沿用 bootloader，mainline 每路 2 级而 stock 为 3 级，且模块在 rootfs 挂载后才加载 |
| 连接器过温限流 | ✅ mainline 已支持 | USB-C 两侧 NTC 热区驱动 `qcom-battmgr-input`（2000 / 1500 / 900 / 500 mA，末级 0 暂停输入） |
| 电池温度充电降流 | ❌ mainline 未实现 | stock 的 VOOC/UFCS/PPS/无线温区策略（`cgcl`、`temperature_strategy_data`）不在 mainline；mainline 仅有连接器温度限流，没有电池温度到充电电流的链路 |
| 无线 FOD / 磁吸对齐 | ❌ mainline 未实现 | stock `oplus,chg_wls` 的 FOD 参数、`magcvr_mkh100a` 与 `match-q` 未接入 mainline；不影响普通 Qi 充电 |

本轮改动：

- `patches/0021-phonewave-phone-charge.patch`：phonewave `tools/phone-charge` 只读诊断脚本（主机经 SSH 调用，或 `--local`；打印所有 power_supply 的协议/电压/电流/限值、`charge_behaviour`/阈值、NU1669 TX 状态、充电热区与 cooling device、模块和 charger 日志；`SECONDS` 参数每秒输出一行紧凑采样），并在根 README 的 `tools/` 列表登记。
- 未提交内核 `0021` 补丁：当前 `perpetua/v7.3` 的 OnePlus 15 DTS、`devices/infiniti/kernel.config` 与 defconfig 对已实现的 PD / NU1669 / 旁路 / 限充 / 口温限流已完整，未发现可离线验证且安全的 DTS/config 缺口；其余协议的驱动实现需要真实充电器、固件握手与温控闭环，详见 §4–§7。

校验：`phone-charge` 通过 `sh -n`；在临时伪造 sysfs 根（`PHONE_CHARGE_ROOT`）上验证了快照与逐秒模式，输出与真机字段一致；补丁在干净的 phonewave `main`（`01f2aba`）上 `git apply --check` 通过，脚本在应用后 `sh -n` 通过。未做内核整编，未在真机 mainline 镜像上复测充电协议（当前手机运行 stock Android，且只接了 USB SDP）。

## 2. 硬件/固件支持的快充协议与证据

### 2.1 stock DT 与运行时平台设备

真机 `/sys/firmware/devicetree/base/soc` 与 `/sys/bus/platform/devices` 中存在完整的 Oplus 私有充电栈，绑定到的驱动与平台设备如下：

- `soc:oplus,adsp-voocphy`（驱动 `oplus_adsp_voocphy`）：SuperVOOC / SVOOC 的 ADSP VOOC PHY。
- `soc:oplus,ufcs_charge`（`oplus_ufcs_charge`）、`soc:oplus,virtual_platufcs`、`soc:oplus,ufcs_virtual_cp`、`soc:oplus,ufcs_impedance_check`：UFCS。
- `soc:oplus,virtual_pps`（`oplus_virtual_pps`）、`soc:oplus,pps_charge`（`oplus_pps_charge`）：PD PPS。
- `soc:oplus,vooc`（`oplus-vooc`）、`soc:oplus,vooc:oplus,virtual_vphy`、`soc:oplus,wired`、`soc:oplus,mms_wired`、`soc:oplus,mms_gauge`、`oplus,mms_wired:oplus,virtual_buck`：VOOC 与有线/电量计框架。
- `soc:oplus,chg_wls`（`oplus-chg_wls`）：无线充电。
- `soc:oplus,adsp_gauge`（`sn28z729` TI / 电量计 buffer）、`soc:oplus,adsp_ufcs`、`soc:oplus,adsp_pps`、`soc:oplus,pm8550_charger`、`soc:oplus,adsp_mos`、`soc:oplus,adsp_dpdm_switch`：`pmic-glink/battery-charger` 下的 Oplus IC 节点（`oplus,chg_ops = "plat-pmic"`）。
- I2C `24-0036` 名称 `rx-nu1669`（`oplus,rx-nu1669`），对应 `oplus,nu1669@36`；另有 `nu1669_rx_groups` 与 `nu1669_cp_groups`（NU1669 同时作为 RX 与无线快充 CP）。
- stock 内核模块：`oplus_chg_v2.ko`（4.8 MB 主框架）、`oplus_charger_present.ko`、`ufcs_class.ko`、`oplus_typec_switch_i2c.ko`、`qti_pmic_glink.ko`、`ucsi_qti_glink.ko`；用户态 `wlschgd` 在运行，`ufcsd` 在无 UFCS 充电器时 stopped。
- stock dmesg 启动时读取 NU1669：`chip_id=0x1669`、`fw_version=0x7d`、`customer_id=0x4`，随后 `oplus_adsp_voocphy_enable` 在 SDP 下关闭 voocphy；`oplus_charge_info` 周期日志包含 `BATTERY/CHARGE/WIRED/WIRELESS/VOOC/UFCS/COMMON` 各组状态。

### 2.2 协议证据表（stock DT / OSS / 真机）

| 协议 | 硬件/固件入口（stock DT） | 关键参数（stock 值） | 证据 |
| --- | --- | --- | --- |
| SuperVOOC / SVOOC | `oplus,adsp-voocphy`（`oplus,vooc-version = <VOOC_VERSION_5_0>`）；`oplus,vooc`（`oplus,vooc_ic = <&oplus_virtual_vphy>`）；`battery_charger` 的 `oplus,vphy_ic = <&oplus_adsp_voocphy>`、`oplus,voocphy_support`、`oplus,vooc_project = <14>` | `oplus,vooc_power_max_w = <120>`；`oplus,vooc_curr_max = <CURR_LIMIT_7BIT_11_0A>`（真机 DT 数值 22）；`general_strategy_data`：38 °C 以下 11 A，37–40 °C 7 A，39–42 °C 5 A，41–43 °C 4 A，42–44 °C 3 A；`fastchg` 最大温度 44 °C | `oplus-chg-24831.dtsi:17-21,728-758,965-1011`；真机 DT `/sys/firmware/devicetree/base/soc/oplus,adsp-voocphy`、`oplus,vooc` |
| UFCS | `oplus,ufcs_charge`（`oplus,ufcs_ic = <&oplus_virtual_platufcs>`）；`oplus,virtual_platufcs` → `oplus_adsp_ufcs`；`oplus,ufcs_virtual_cp`（`oplus,input_curr_max_ma = <13700>`） | `oplus,target_vbus_mv = <11000>`；`oplus,ufcs_strategy_normal_current = <10900>`；`oplus,ufcs_ibat_over_third = <5400>`，`oplus,ufcs_ibat_over_oplus = <12300>`；`ufcs_full_normal_hw_vbat = <4580>`；温区策略 50 到 44 °C（`cgcl`） | `oplus-chg-24831.dtsi:1238-1310`；真机 `/sys/.../soc/oplus,ufcs_charge` 属性即上述值；`ufcs_class.ko`、`oplus_chg_v2.ko` 字符串含 `[ADSP]` UFCS/voocphy 流程 |
| USB PD PPS | `oplus,pps_charge`（`oplus,pps_ic = <&oplus_virtual_pps>`）；`oplus,virtual_pps` → `oplus_adsp_pps`；复用 `oplus,ufcs_virtual_cp` | `oplus,target_vbus_mv = <11000>`；`oplus,pps_strategy_normal_current = <5000>`；`oplus,pps_ibat_over_* = <6400>`；`pps_strategy_batt_high_temp` 41/42/43/40/41/42 °C，高档电流 5000/4000/3000/5000/5000/4000 mA；`pps_current_change_timeout = <100>` ms | `oplus-chg-24831.dtsi:1983-2022`；真机 `ucsi-source-psy-.../usb_type` 为 `C [PD] PD_PPS` |
| QC / HVDCP | SoCCP/pmic-glink 固件上报的 USB type；`battery_charger` 有 `oplus,usb_aicl_enhance`、`vbatt_pdqc_to_5v_thr = <5100>`、`vbatt_pdqc_to_9v_thr = <5000>`；`oplus_pmic_glink_id.h` 有 `OPLUS_SET_QC` | 固件 type `0x80` HVDCP、`0x81` HVDCP 3、`0x82` HVDCP 3.5（mainline `qcom_battmgr_oplus_usb_type()` 映射为 DCP） | `oplus-chg-24831.dtsi:776-777`；`qcom_battmgr.c:2387-2399` |
| USB PD / QC 12 V（36 W） | `oplus,wired`（`compatible = "oplus,wired"`）的 `oplus,pdqc12v-support`、`oplus,vooc-support`；`oplus_spec,pd-iclmax-ma = <3000>`、`qc-iclmax-ma = <3000>` | `oplus_spec,input-power-mw`：PD = 18000 mW、PD12V = 36000 mW、QC12V = 36000 mW（QC = 18000）；`vbatt_pdqc_to_5v_thr = <5100>`、`vbatt_pdqc_to_9v_thr = <5000>` | `oplus-chg-24831.dtsi:770-791`；mainline 未实现 12 V PD/QC 请求或 3 A ICL 策略 |
| Qi BPP / EPP / EPP+ | `oplus,chg_wls`（`compatible = "oplus,chg_wls"`）；`oplus_nu1669: oplus,nu1669@36`（`compatible = "oplus,rx-nu1669"`，`oplus,support_epp_11w`，`oplus,rx_event-gpio = <&tlmm 169>`、`rx_con = <&tlmm 57>`、`rx_en = <&pmih010x_gpios 2>`、`insert_dis = <&pmih010x_gpios 8>`） | `oplus,iclmax-ma`：BPP 750 mA、EPP 1500 mA、EPP+ 1700 mA、AirVOOC 1800 mA、AirSVOOC 5000 mA；`oplus,rx_protocol_version = <30>`、`oplus,rx_coil = <48>` | `oplus-chg-24831.dtsi:2473-2560,3632-3663`；真机 `24-0036` 为 `rx-nu1669`；`dmesg` 中 NU1669 固件 `0x7d` |
| AirVOOC / AirSVOOC（50 W 无线快充） | `oplus,chg_wls` 的 `wls_airvooc_strategy` / `wls_airsvooc_strategy`、`wireless_fastchg_strategy`；`oplus,fast_ic = <&oplus_virtual_cp>`（NU1669 CP） | `oplus,wls_power_mw = <50000>`；`oplus,fastchg_curr_max_ma = <5000>`；`oplus,verity_curr_max_ma = <5000>`；`wls-fast-chg-led-off-strategy-data` 0–41 °C 5000 mA / 39–45 °C 2400 mA；`quick_charger` 相关 `fastchg-match-q`、`fastchg-fod-parm`、`fastchg-max-vbat`、`fastchg-max-soc = 95`、`fastchg-max-temp = 44 °C` | `oplus-chg-24831.dtsi:2473-2736,2864-2934`；真机 DT `oplus,chg_wls` 同名属性 |
| 反向无线（10 W） | `oplus,wls_boost_vol_start_mv = <7000>`、`oplus,wls_boost_vol_max_mv = <7000>`、`oplus,wls_boost_src = <1>`、`oplus,wls_boost_curr_limit_ma = <1500>`；`battery_charger` 提供 `OPLUS_DC_BOOST_EN/VOLTAGE/CURRENT` 固件属性 | 7 V × 1.5 A = 10.5 W 上限；mainline DT `wls_boost` 5–7 V / 0.5–1.5 A | `oplus-chg-24831.dtsi:2466-2470,2497`；mainline `kaanapali-oneplus-infiniti.dts:356-361`；`FEATURES.md` 记录实测 5–6 W |
| 旁路 / 限充 | stock `oplus_chg_quirks`/`WIRED_CHARGE_SUSPEND`、`oplus,chg_ops` 与 `OPLUS_CHG_EN`（property 70）；SDAM 中由固件保存限充配置 | 主机可写 `charge_behaviour` 与 `charge_control_*_threshold`；OnePlus 15 固件不保留宿主阈值，由 `qcom_battmgr` 在主机侧保持 | mainline `qcom_battmgr.c:2290-2300`、`3499-3570`、`3683-3760`；PR #102；`FEATURES.md` Charging 行 |
| 电池/连接器保护 | `pmih0108-bcl` / `pmh0101-bcl`（`compatible = "qcom,pmih0108-bcl"` / `"qcom,pmh0101-bcl"`）；USB-C 两侧 NTC；`oplus,chg_wls` 温区与 FOD；`oplus,batt_temp` 策略 | mainline DT：`usb-conn-l/r` 50 °C 起 2000/1500/900/500 mA，60 °C 暂停，70 °C critical；BCL 阈值沿用 bootloader | mainline `kaanapali-oneplus-infiniti.dts:583-660,1037-1050,2112-2122`；stock `oplus-chg-24831.dtsi` 与 `oplus_hal_adsp.c` |

说明：stock DT 的 `oplus,general_strategy_data`、`oplus,ufcs_temperature_strategy_data` 与 `oplus,pps_*` 是 2 串电池的高功率曲线；这些数值仅作为 stock 行为证据，主线和任何离线补丁都不应直接照抄为未经温控闭环验证的写值。

### 2.3 协议栈在 stock 中的分层

stock 快充不是单个内核驱动完成的，而是 **AP 主机策略 + SoCCP/ADSP 固件协议引擎**：

- SoCCP 侧 `pmic-glink`（`qcom,qti-pmic-glink`，通道 `PMIC_RTR_SOCCP_APPS`）提供标准 battery/USB/WLS 属性与 Oplus 私有属性（owner 0x0300 `OPLUS_OPCODE_SET_REQ` / 0x0301 `GET_REQ`，`oplus_pmic_glink_id.h:4-148`）。
- AP 侧 `oplus_chg_v2`（`oplus_hal_adsp.c`、`oplus_chg_vooc.c`、`oplus_chg_ufcs.c`、`oplus_chg_pps.c`、`oplus_chg_wls.c`、`oplus_adsp_voocphy.c` 等）负责选曲线、温控、认证、CP/MOS 开关、看门狗与用户态 MMS/sysfs。
- 关键私有属性（property ID）：
  - VOOC/SuperVOOC：`OPLUS_USB_VOOCPHY_ENABLE`（11）、`OPLUS_USB_VOOC_STATUS`（10）、`OPLUS_USB_VOOC_FAST_CHG_TYPE`（21）、`OPLUS_USB_VOOCPHY_RESET_AGAIN`（23）、`OPLUS_SET_COOL_DOWN`（74）、`OPLUS_SET_MATCH_TEMP`（75）、`OPLUS_AP_FASTCHG_ALLOW`（92）、`OPLUS_SET_VOOC_CURVE_NUM`（93）、`OPLUS_USB_SUBTYPE`（8）、`OPLUS_GET_PD_SVOOC`（121）。
  - PPS：`OPLUS_USB_GET_PPS_TYPE`（27）、`GET_PPS_STATUS`（28）、`SET_PPS_VOLT`（29）、`SET_PPS_CURR`（30）、`GET_PPS_MAX_CURR`（31）、`PPS_MOS_CTRL`（34）、`PPS_CP_MODE_INIT`（35）、`PPS_CHECK_AUTHENTICATE`（36）、`PPS_GET_AUTHENTICATE`（37）、`PPS_GET_DISCONNECT_STATUS`（43）、`USB_PPS_VOOCPHY_ENABLE`（44）等。
  - UFCS：`OPLUS_USB_SET_UFCS`（49）、`SET_UFCS_VOLT`（50）、`SET_UFCS_CURRENT`（51）、`GET_UFCS_STATUS`（52）、`GET_UFCS_DEV_INFO_L/H`（53/54）、`SET_UFCS_WD_TIME`（55）、`SET_UFCS_EXIT`（56）、`GET_UFCS_SRC_INFO_L/H`（57/58）、`SET_UFCS_SM_PERIOD`（61）。
  - 无线：`OPLUS_DC_BOOST_EN`（114）、`OPLUS_DC_BOOST_VOLTAGE`（117）、`OPLUS_DC_BOOST_CURRENT`（120）；NU1669 使用独立 I2C 寄存器窗口与内部 CP。
- stock 中断/通知：`NOTIF_OPLUS_OTG_ENABLE/DISABLE`（0x50/0x51）、`CID_DETECT`（0x53）、`TYPEC_STATE_CHANGE`（0x55）、`PLUGIN_IRQ`（0x57）、`APSD_DONE`（0x58）、`UFCS_DISABLE_MOS`（0x73）、`PD_SOURCECAP_DONE`（0x79）、`POWER_ROLE_STATUS`（0x7d）；UFCS 握手/PDO/认证/POWER_READY 通知 `0x70..0x77`；PPS 检查完成 `0x91`；VOOC 状态 `0x48/0x49`、PD SVOOC `0x56`、PPS OPLUS `0x65`。mainline `qcom_battmgr` 只处理 0x50/0x51/0x53/0x55/0x57/0x58/0x73/0x79/0x7d：OTG 状态与工作队列、插件/APSD/PD 源能力触发充电工作、0x53/0x55 的 SM8750 CID 工作、0x73 的空操作；它不处理 VOOC/UFCS/PPS 通知，也不读取 `OPLUS_GET_PD_SVOOC`（121）。

## 3. mainline + phonewave 覆盖情况

### 3.1 内核（linux-perpetua `perpetua/v7.3`）

- **DT**（`arch/arm64/boot/dts/qcom/kaanapali-oneplus-infiniti.dts`）：
  - `pmic_glink` 节点 335–401：`compatible = "oneplus,kaanapali-pmic-glink", "qcom,kaanapali-pmic-glink", "qcom,pmic-glink"`；`monitored-battery = <&battery>`、`oneplus,series-cells = <2>`、`oneplus,wireless-receiver = <&wls_rx>`、`oneplus,wall-input-limit-microamp = <2000000>`、`oneplus,pd-9v-input-limit-microamp = <2000000>`、`oneplus,input-current-limits-microamp = <1500000 900000 500000 0>`、`wls_boost` 5–7 V / 0.5–1.5 A，USB-C connector graph。
  - `wls_rx: wireless-charger@36` 1615–1629：`compatible = "nuvolta,nu1669"`、`pg-gpios = GPIO57`、`enable-gpios = PMIH0108 GPIO2`、`force-pd-gpios = PMIH0108 GPIO8`、`interrupts-extended = TLMM 169`、`tx-supply = <&wls_boost>`。
  - `usb-conn-l/r-thermal` 583–660：50 °C 限流、60 °C 暂停（cooling device `&pmic_glink` state 4）、70 °C critical。
  - `pmih0108_e1 sensor@4700`（1037–1050）与 `spmi_bus0 pmic@1 sensor@4700`（2112–2122）：BCL `qcom,pmih0108-bcl` / `qcom,pmh0101-bcl`。
- **配置**：
  - `devices/infiniti/kernel.config`：`CONFIG_TYPEC_MUX_WCD939X_USBSS=y`（8）、`CONFIG_RPMSG_QCOM_GLINK_SMEM=y`/`CONFIG_QRTR=y`/`CONFIG_QRTR_SMD=y`（13–15）、`CONFIG_QCOM_SPMI_ADC5_GEN3=m`（22）、`CONFIG_SENSORS_QCOM_SPMI_BCL=m`（33）、`CONFIG_CHARGER_NU1669=m`（63）。
  - `arch/arm64/configs/defconfig`：`CONFIG_BATTERY_QCOM_BATTMGR=m`（753）、`CONFIG_UCSI_PMIC_GLINK=m`（1265）、`CONFIG_TYPEC_MUX_WCD939X_USBSS=m`（1274）、`CONFIG_TYPEC_DP_ALTMODE=m`（1275）、`CONFIG_QCOM_PMIC_GLINK=m`（1658）。`kaanapali.config` 无充电相关额外项。
- **`qcom_battmgr.c`（Kaanapali Oplus 分支）**：
  - `qcom_battmgr_oplus_usb_type()`（2387–2399）：固件 type `<=8` 原样映射，`9`→`APPLE_BRICK_ID`，`17`→`PD`，`0x80..0x82`→`DCP`，其余 `UNKNOWN`。
  - `qcom_battmgr_oplus_host_charging()`（2425）：Kaanapali/SM8750 由主机使能充电并设输入限流。
  - `qcom_battmgr_oplus_pd_9v()`（4466–4529）：PD/PD_PPS/PD_DRP 源先降到 500 mA，再 `OPLUS_SET_PDO = 9000`，等待 VBUS ≥ 7.5 V；失败回到 5 V。**这是唯一的有线提压路径，没有 PPS APDO、UFCS、VOOC/QC 逻辑。**
  - `qcom_battmgr_oplus_pd_9v_limit_ma()`（4396–4436）：用 `BATTMGR_OPLUS_READ_BUFFER` 读取 7 个 source PDO，只解析固定 9 V PDO 的电流；不解析 PPS APDO。
  - `qcom_battmgr_oplus_input_limit_ma()`（4349）与 `qcom_battmgr_oplus_ramp_input()`（4679–4788）：按 charger type 给出输入上限（OnePlus 15 墙充 2 A / 9 V PD 2 A），逐级 500 mA→目标，VBUS 塌陷时回退一级。
  - `qcom_battmgr_set_charge_behaviour()`（1693）、`qcom_battmgr_apply_charge_limit()`（3499）、`oplus_kaanapali_bat_psy_desc`（2290–2300，`charge_behaviours = AUTO | INHIBIT_CHARGE | FORCE_DISCHARGE`）：限充/旁路在主机侧保持，不写 SDAM；`qcom_battmgr_charge_control_thresholds_init()`（1623）读取 nvmem `charge_limit_*`（OnePlus 15 DT 未定义，故默认 100%）。
  - `qcom_battmgr_charge_limit_init()`（3683）注册 `qcom-battmgr-charge`（DT 未给 `qcom,charge-current-limits-microamp`，未注册）；`qcom_battmgr_input_limit_init()`（4626）注册 `qcom-battmgr-input`（DT 4 档）；`qcom_battmgr_oplus_cool_input()`（4532）在连接器过温时降输入/暂停。
  - `qcom_battmgr_wls_boost_init()`（5014）、`qcom_battmgr_wls_boost_allowed()`（3749）：`wls-boost` regulator，拒绝在 OTG、USB 源、单节 <3.5 V 或电池 ≥45 °C 时开启；由固件属性 114/117/120 驱动。
  - 无线接收通过 `oneplus,wireless-receiver` 引用 NU1669 的 `nu1669-wireless` supply，计入 source/轮询，不注册空的 `qcom-battmgr-wls`（5248–5260）。
- **`nu1669-charger.c`**：RX 保持 enable/force-pd GPIO、PG 中断、只读 SRAM 窗口（`NU1669_RPP_BPP = 0x04`、`NU1669_RPP_EPP = 0x31`，100–101），注册 `nu1669-wireless`（`POWER_SUPPLY_TYPE_WIRELESS`，633–645）；TX 通过命令 mailbox 写 `TX_ENABLE`/`TX_PING`，sysfs `tx_enable`/`tx_state`/`tx_stop_reason`/`tx_idle_timeout`/`tx_power_now`（480–568），transmitter 事件位（75–90）与 75 °C 停止、90 s 空闲停止（96–98）。
- **已有但未用于 OnePlus 15 的驱动**：`oplus_svooc.c`（SuperVOOC 适配器帧协议库）与 `sc8547_svooc.c`（SC8547/SVOOC PHY 驱动，`Kconfig:241-260`、`Makefile:130-133`）。OnePlus 15 stock DT 没有 SC8547 节点，使用 `oplus,adsp-voocphy`，因此启用 `CONFIG_CHARGER_SC8547_SVOOC` 没有意义；`oplus_svooc.c` 只覆盖 SC8547 的 AP VOOC PHY 帧层，不能替代 ADSP voocphy。
- **未实现**：ADSP voocphy 驱动/协议、UFCS 主机协议、PPS 调压调流、QC、无线 fastchg/FOD/match-q、电池温度电流策略、ADSP 生态的 `ufcs_class` 等。

### 3.2 phonewave 覆盖

- `devices/infiniti/boot/tail/phone.conf` 只有 `sensors=adsp` 与 `runtime-pm-auto=...`，没有充电服务；`build-boot.sh` 只打包 GPU/Wi-Fi/BT 固件，不需要额外充电固件（NU1669 固件在芯片内，stock 固件版本 `0x7d`）。
- `image/rootfs/usr/lib/udev/hwdb.d/61-phonewave-battery.hwdb` 以 `battery:*:*:` 匹配所有手机电池，给 UPower 提供 `CHARGE_LIMIT=75,80`；与 `qcom_battmgr-bat` 的阈值属性配合。PR #102 在 OnePlus 15 上验证了 `charge_control_*_threshold` 与旁路 / `charge_behaviour`；`FEATURES.md` 的 infiniti 段记录 Charging、Wireless charging、Reverse wireless、Battery 四行（devices-4、devices-19）。同平台 nx809j 的 Charging 行还记录了主机保持阈值/旁路在重插后的行为细节，可作参考。
- `image/packages/phonewave` 含 `battery-stats`、`usb-sleep-inhibit`，没有协议层服务；Denial 的 Settings 提供旁路与限充开关（PR #102；nx809j 的 `FEATURES.md` 行记录了交互细节）。
- 本轮新增草稿 `tools/phone-charge`（`patches/0021-phonewave-phone-charge.patch`）：只读诊断/测试工具，不改变任何充电状态。

### 3.3 覆盖矩阵（硬件 → mainline → 差距）

| 协议/能力 | 硬件/固件 | mainline 内核 | phonewave / 用户态 | 差距 |
| --- | --- | --- | --- | --- |
| USB PD 固定 9 V | 支持（pmic-glink/UCSI） | ✅ 9 V / 2 A（18 W PD 预算），`qcom_battmgr_oplus_pd_9v` | ✅ UPower/Denial 显示与限充 | mainline 只实现 9 V/2 A；stock 另有 PD/QC 12 V 36 W 预算（见下行） |
| USB PD / QC 12 V（36 W） | 支持（`oplus,wired`：`oplus,pdqc12v-support`、`pd-iclmax-ma = <3000>`、`qc-iclmax-ma = <3000>`、`input-power-mw` PD12V/QC12V = 36000） | ❌ 仅 9 V PD / 5 V DCP | ❌ | 缺 12 V PD/QC PDO 请求与 3 A ICL 策略 |
| USB PD PPS | 支持（`adsp_pps`，目标 11 V / 5 A） | ❌ 只读 PDO 用于 9 V 与日志 | ❌ | 缺主机 PPS 调压/调流/看门狗/认证/CP 逻辑 |
| UFCS | 支持（`adsp_ufcs`，11 V，Oplus 10.9 A / 三方 5.4 A） | ❌ | ❌ | 缺 UFCS 握手、PDO、认证、阻抗/温控；无 `ufcs_class` 节点 |
| SuperVOOC / SVOOC 120 W | 支持（`adsp_voocphy`，VOOC 5.0，project 14） | ❌（普通墙充 2 A） | ❌ | 缺 voocphy 使能/AP allow/曲线/温控/认证；SC8547 驱动不适用 |
| QC / HVDCP | 固件可识别 `0x80..0x82` | 🟡 当 DCP 5 V/2 A | ❌ | 无 QC 9 V/12 V 请求；12 V PD/QC 见上行 |
| Qi BPP/EPP | 支持（NU1669 RX） | ✅ `nu1669-charger` + `qcom_battmgr` 接收计数 | ✅ UPower 显示 | 无 EPP+ / 50 W 快充 |
| AirVOOC / AirSVOOC 50 W | 支持（NU1669 + CP，`oplus,chg_wls`，`match-q`/FOD） | ❌ | ❌ | 缺厂商无线快充握手、FOD/CP/温控策略 |
| 反向无线 10 W | 支持（`wls-boost` + NU1669 TX） | ✅ `tx_enable` sysfs，75 °C/90 s 保护 | 🟡 无 UI 开关 | 仅需 UI/脚本；协议已通 |
| 旁路（inhibit） | 支持 | ✅ `charge_behaviour` | ✅ Denial 开关 | 无（主机侧保持） |
| 限充（75/80 %） | SDAM 固件保存 | ✅ 主机侧阈值 | ✅ UPower hwdb | 固件 SDAM 旧限充会告警；需在 stock 清除或后续处理 |
| 连接器过温 | 双 NTC | ✅ `qcom-battmgr-input` 4 档 + 暂停 | ✅ thermal 自动 | 无 |
| 电池温度充电降流 | stock `cgcl`/温区表 | ❌ | ❌ | 缺电池温度源到充电电流的 thermal 链；mainline 目前只有连接器限流 |
| BCL 限流 | PMIH0108 + PMH0101 | 🟡 `=m`，2 级，bootloader 阈值 | ✅ 模块自动加载 | 早启阶段未加载；3 级→2 级；阈值不可配 |
| OTG 反向 5 V | 支持 | ✅ `qcom_battmgr` Kaanapali OTG | — | 无 |
| 无线 FOD / 磁吸 | `chg_wls` FOD / `magcvr_mkh100a` | ❌ | ❌ | 仅影响无线快充/磁吸，不影响普通 Qi |

## 4. 缺口分类：可离线 vs 必须真机/固件

### 4.1 已由上游覆盖，不需要改

- mainline 已实现的 PD 固定 9 V/2 A（18 W 预算）、充电使能/输入限流、连接器热限流、旁路与限充、OTG boost、无线接收计数、NU1669 RX/TX、`wls-boost`、BCL 和充电基础配置均已在 `perpetua/v7.3` 与 `devices/infiniti/kernel.config` 中；stock 的 PD/QC 12 V（36 W、3 A ICL）尚未实现。OnePlus 15 DT 的 `oneplus,*` 属性与 `Documentation/devicetree/bindings/soc/qcom/qcom,pmic-glink.yaml` 一致（`qcom,pmic-glink.yaml:103-135,147-190,243-262`），未发现可离线修正的 DTS/配置错误。
- `devices/infiniti/kernel.config` 的 `CONFIG_CHARGER_NU1669=m`、`SENSORS_QCOM_SPMI_BCL=m`、`QCOM_SPMI_ADC5_GEN3=m` 与 defconfig 的 `BATTERY_QCOM_BATTMGR=m`、`QCOM_PMIC_GLINK=m`、`UCSI_PMIC_GLINK=m` 已在最终配置中；`FEATURES.md` 的 infiniti 行为 `devices-4`、`devices-19` 提供了真机证据。
- 可选的“安全加固”改动（例如把 BCL 从 `=m` 改为 `=y` 以在救援/早启阶段生效，或为 `qcom-battmgr-charge` 填一组电池温度降流表）目前没有安全的本地验证路径：BCL 阈值沿用 bootloader，改动可能在 rootfs 前改变热管理行为；电池温度源只在固件 gauge 内，主线的 `case_temp`/`skin_temp` 不是电池本身温度，直接映射会误触发或漏触发。本轮不改。

### 4.2 可离线交付（已完成）

- 只读诊断工具 `phonewave/tools/phone-charge`（`patches/0021-phonewave-phone-charge.patch`）：补齐了“在真机上看到当前协议/功率/温控状态”的空白，作为 §6 测试矩阵的统一入口；支持 `--local` 与 `PHONE_CHARGE_ROOT`，可在没有手机的构建机上做静态/伪造 sysfs 测试。
- 本说明 `notes/fastcharge.md`：记录协议清单、证据行号、覆盖矩阵、缺口分类与真机测试步骤。

### 4.3 必须真机 + 固件/充电器配合的改动（当前不做盲改）

1. **PPS 主机控制（最接近可实施）**
   - stock 路径：`oplus_chg_pps.c` 用 `virtual_pps`/`adsp_pps` 的 `OPLUS_IC_FUNC_PPS_PDO_SET`（`oplus_hal_adsp.c:13852-13876` 写 `OPLUS_USB_SET_PPS_VOLT`=29、`SET_PPS_CURR`=30），并读 `GET_PPS_STATUS`（28）、`PPS_CHECK_AUTHENTICATE`（36）、`PPS_GET_CP_VBUS`/`CP_*_IBUS`（38/39/40）、`PPS_MOS_CTRL`（34）等；有 3 s 看门狗、100 ms 变更间隔、11 V 目标、5 A 上限、CP 2:1 与温区曲线。
   - mainline 缺口：`qcom_battmgr` 只发 `OPLUS_SET_PDO 9000`；`qcom_battmgr_oplus_pd_9v_limit_ma()` 只解析固定 9 V PDO，不解析 PPS APDO。
   - 为什么不能离线完成：需要 PPS 充电器验证 APDO 选择、电压/电流连续调节、VBUS collapse 回退、看门狗、认证/CP 逻辑与完整温控；缺少这些就写 11 V/5 A 属于不安全硬编码。
2. **UFCS**
   - stock 路径：`oplus_chg_ufcs.c`（约 267 KB） + `ufcs/` 协议栈 + `ufcs_class.ko` + `opl_us_hal_adsp.c` 的 UFCS 属性（49–58）与通知（0x70–0x77）；目标 11 V，Oplus 10.9 A / 三方 5.4 A，带阻抗检查、CP、看门狗与认证。
   - 为什么不能离线完成：协议握手与 PDO/认证由 ADSP 固件执行，主机需按曲线与保护条件发送命令；还需要 UFCS 充电器实测与 firmware/ADSP 依赖；mainline 无 `oplus_adsp_ufcs` 对应驱动，盲移植风险极高。
3. **SuperVOOC / SVOOC 120 W**
   - stock 路径：`oplus_adsp_voocphy.c` + `oplus_hal_adsp.c`（`OPLUS_USB_VOOCPHY_ENABLE` 11、`OPLUS_AP_FASTCHG_ALLOW` 92、`OPLUS_SET_MATCH_TEMP` 75、`OPLUS_SET_COOL_DOWN` 74、`OPLUS_SET_VOOC_CURVE_NUM` 93、`OPLUS_USB_VOOC_STATUS` 10、`OPLUS_USB_VOOC_FAST_CHG_TYPE` 21），以及 `oplus_chg_vooc.c` 的 `cgcl` 曲线与温度/电量控制。
   - 为什么不能离线完成：stock 用 ADSP VOOCPHY 固件完成适配器握手，AP 侧 `oplus_chg_v2`（4.8 MB 模块，含 `oplus_chg_common` 等大量依赖）持续控制电流曲线、温区、BTB/主板温度、假适配器检测和复位。OnePlus 15 没有 SC8547，不能直接复用 `sc8547_svooc.c`；120 W 属于高功率直充，任何脱离温控闭环的数值都是危险的。
4. **AirVOOC / AirSVOOC 50 W**
   - stock 路径：`oplus_chg_wls.c`（约 539 KB） + `oplus_hal_nu1669.c`（约 86 KB） + NU1669 CP + `oplus,chg_wls` 的 `match-q`、FOD、CP/电流策略；`oplus,wls_power_mw = 50000`、`fastchg_curr_max_ma = 5000`、`fastchg-max-voc/soc/temp`。
   - 为什么不能离线完成：需要原厂磁吸/AirVOOC 充电板，NU1669 的 `match-q` 认证/FOD 参数与内部 CP 控制，且 stock 固件与 NU1669 的交互未文档化；mainline 目前只做 Qi EPP 收发，贸然写 CP 配置会带来 FOD/过热风险。
5. **QC / HVDCP 与 USB PD/QC 12 V**
   - 固件 type 0x80–0x82 已识别，stock `oplus,wired` 声明 `oplus,pdqc12v-support`、`pd-iclmax-ma = <3000>`、`qc-iclmax-ma = <3000>`，`input-power-mw` 中 PD=18000、PD12V=36000、QC12V=36000（`oplus-chg-24831.dtsi:770-791`）；mainline 只当 DCP/9 V PD，不请求 12 V 或设置 3 A ICL。需要 QC/PD 12 V 充电器验证电压请求、3 A 预算与回退。
6. **电池温度电流降流与无线 FOD/温度策略**
   - stock 在 `oplus,vooc`/`oplus,ufcs_charge`/`oplus,pps_charge`/`oplus,chg_wls` 中有完整温区表，并用 `OPLUS_STRATEGY_USE_SHELL_TEMP`/电池温度（gauge）驱动；mainline `qcom_battmgr` 只注册了连接器温度限流（以及 DT 未启用的 `qcom-battmgr-charge`），没有电池温度到充电电流的桥接，也没有无线 FOD/快充温控。应在实现任一快充前先设计、在真机上验证这条安全链。

### 4.4 安全注意事项（实现/测试快充时必须遵守）

- **不要向 `input_current_limit` 写入超过 stock 的值**：OnePlus 15 的 `oneplus,wall-input-limit-microamp` 与 `pd-9v-input-limit-microamp` 均为 2 A；PD 9 V 预算约 18 W，任意提高会绕过 stock 的 AICL/连接器预算。
- **不要向 ADSP/pmic-glink 任意写 10.9 A / 5 A / 11 V 等值**：这些必须是完整温控、VBUS collapse、看门狗、认证与 CP/MOS 状态闭环的结果；离线补丁只应记录 stock 参考值，不应直接执行。
- **高功率测试必须使用原装/认证充电器与线缆**，并保留以下保护生效：PMIH0108/PMH0101 BCL、电池/连接器 NTC、`qcom-battmgr-input` 冷却、`charge_behaviour`/限充、固件自身 OCP/OVP/OTP/FOD。不要屏蔽或覆盖 `qcom_battmgr` 的告警与 critical trip。
- **反向无线**：`tx_enable=1` 只应在无 USB 源、无 OTG、电池 ≥3.5 V 且温度正常时打开（`qcom_battmgr` 与 NU1669 驱动会拒绝；仍应人工确认），观察 `tx_state`/`tx_stop_reason`/`tx_power_now` 与温度；当前驱动限制 75 °C、无接收器 90 s 停止。不要把手机与金属/FOD 敏感物体放在线圈上。
- **固件 SDAM 限充残留**：PR #102 说明 OnePlus 15 的 SoCCP 固件会把 `BATTMGR_CHG_CTRL_LIMIT_EN` 存入 SDAM 并跨系统保留；若之前在 stock Android 设过限充，mainline 启动会打印警告。清除应在 stock Android 里关掉限充，或按 PR #102 描述在确认后发一次 0x48（enable=0）；不要直接写 SDAM/PMIC。
- 真机上若出现电池鼓包、异常发热、连接器烫手或 FOD 告警，立即停止充电并拔线；不要通过修改属性强制继续。

## 5. 本轮 Phonewave 补丁说明

`patches/0021-phonewave-phone-charge.patch` 基于 phonewave `main` `01f2aba`，新增 `tools/phone-charge` 并更新 `README.md` 的 `tools/` 列表：

- `phone-charge HOST`：经 SSH 只读输出。
  - `== kernel`；
  - `== power supplies`：遍历 `/sys/class/power_supply/*`，输出 `online/present/status/capacity/charge_type/health/usb_type/voltage_now/voltage_min/voltage_max/current_now/current_max/input_current_limit/voltage_ocv/power_now/temp/cycle_count/charge_behaviour/charge_control_start_threshold/charge_control_end_threshold` 中存在的项；这样同时覆盖 mainline `qcom-battmgr-bat`/`qcom-battmgr-usb`/`nu1669-wireless` 与 stock `battery`/`usb`/`wireless`/`ucsi-source-psy`。
  - `== wireless transmitter`：`nu1669-wireless`（或 `wireless`）的 `tx_enable/tx_state/tx_stop_reason/tx_idle_timeout/tx_power_now`。
  - `== charging thermals`：类型的 `usb/charg/batt/conn/skin/board/case` 热区与 `battmgr/charg/bcl` cooling device 当前/最大状态。
  - `== charger modules`：`qcom_battmgr`、`nu1669_charger`、`qcom_pmic_glink`、`ucsi_pmic_glink` 是否在 `/sys/module`。
  - `== charger log`：`dmesg` 中 `battmgr|pmic_glink|nu1669|ucsi|charger|PD source|connector` 最近 30 行。
- `phone-charge HOST SECONDS`：每秒一行紧凑采样，含时间、电量、状态、电池电流/电压/温度、当前 USB 类型（取 `usb_type` 方括号中的活动项）、USB 电压/电流/限流、无线 online、NU1669 `tx_state`；用于观察插入充电器后的协议切换。
- `phone-charge --local [SECONDS]`：本机执行，`PHONE_CHARGE_ROOT=/path` 可指向伪造的 sysfs 根测试（仅 `--local` 生效，SSH 模式不转发）。快照、逐秒模式与参数错误路径已在伪造 sysfs 上验证。

补丁静态验证：在干净 phonewave 临时副本上 `git apply --check` 通过；应用后 `sh -n tools/phone-charge` 通过；`--help` 输出 7 行用法并返回 2；伪造根下快照输出完整字段、逐秒模式输出两行采样。

## 6. 真机测试计划与命令

> 以下命令只在 mainline linux-perpetua（或允许只读的 stock Android）上执行；写属性的命令只在 mainline 上做，并先确认当前温度、线缆和充电器正常。不要把手机插在未知大功率充电器上做盲测。

### 6.1 基础探测（任何充电器）

```sh
# 主机侧，仓库 tools/ 加入 PATH 后
phone-charge HOST
phone-charge HOST 30          # 插入/拔出充电器时每秒一行
```

或手机本地：

```sh
# 1) 电源与协议
for p in /sys/class/power_supply/*; do
    echo "== ${p##*/}"; cat "$p/uevent" 2>/dev/null
done
# 2) 充电热区与冷却设备
for z in /sys/class/thermal/thermal_zone*; do
    t=$(cat "$z/type" 2>/dev/null)
    case "$t" in *usb*|*charg*|*batt*|*conn*) echo "$z $t $(cat "$z/temp")";; esac
done
for c in /sys/class/thermal/cooling_device*; do
    t=$(cat "$c/type" 2>/dev/null)
    case "$t" in *battmgr*|*bcl*) echo "$c $t $(cat "$c/cur_state")/$(cat "$c/max_state")";; esac
done
# 3) 内核日志
dmesg | grep -iE 'battmgr|pmic.?glink|nu1669|ucsi|PD source|connector|charger'
```

通过标准：`qcom-battmgr-bat`、`qcom-battmgr-usb`、`nu1669-wireless` 存在；`charge_behaviour` 可见；USB-C 热区驱动 `qcom-battmgr-input` 状态；`dmesg` 无 `failed to`、`fault`、`timeout`、`over-temperature` 等错误。

### 6.2 USB PD 固定 9 V / 12 V（9 V 应已通过，12 V 未实现）

1. 接入支持 9 V 固定 PDO 的 PD 充电器（非 PPS 专用；若同时提供 12 V，预期 mainline 仍只用 9 V）。
2. 运行 `phone-charge HOST 30`。
3. 期望：`usb_type` 出现 `PD`/`PD_PPS` 或活动项 `PD`/`PD_PPS`；VBUS 由 5 V 升到约 9 V（`usb/voltage_now` ≈ 9000000 µV）；`input_current_limit` 不超过 2000000 µA；`dmesg` 出现 `PD source at 9 V, input up to ... mA`；电池 `status=Charging`，`current_now` 为正。
4. 反向验证：拔线后在连接器冷却状态 2 或 `charge_behaviour=inhibit-charge` 时插 PD 源，期望 VBUS 回 5 V（PR #102 已测）。
5. 记录 `phone-charge HOST` 快照到日志；不要在关闭连接器热区/BCL 的情况下测试。
6. 12 V 未实现：stock DT `oplus,wired`（770-791）的 `oplus,pdqc12v-support`、`pd-iclmax-ma = <3000>`、`qc-iclmax-ma = <3000>`、`input-power-mw` PD12V/QC12V = 36000 是未实现的 stock 能力。接 12 V PD/QC 充电器时记录 `dmesg` 的 `PD source PDOs`、VBUS 与 `input_current_limit`，预期仍停在 9 V PD（2 A）或 5 V DCP；不要手工写 12 V/3 A。

### 6.3 PPS 充电器（当前预期：固定 9 V 回退，无 PPS 提压）

1. 接 PPS 充电器，运行 `phone-charge HOST 60`。
2. 当前 mainline 预期：若充电器同时提供固定 9 V PDO，则走 `qcom_battmgr_oplus_pd_9v()` 的 9 V / 2 A 回退，VBUS 停在约 9 V，**不会**按 PPS 到 11 V / 5 A；若只提供 PPS APDO，则停在 5 V。`dmesg` 会打印 `PD source PDOs ...`，不会出现 PPS 电压变化。
3. 记录 `usb/voltage_now`、`usb/current_now`、`battery/current_now`、`usb_type`、`dmesg` 的 PDO 日志，作为以后 PPS 驱动的基线。
4. stock Android 基线（只读，用于确认充电器/线缆正常）：接同一 PPS 充电器，观察 `/sys/class/oplus_chg/battery/ppschg_ing` 变为 1、`/sys/class/oplus_chg/common/protocol_type` 变化、`dmesg` 的 `OPLUS_CHG[PPS]` 日志与 `thermal_zone*` 电流；记录 `adapter_power`。随后切回 mainline 对照。

### 6.4 UFCS / SuperVOOC 120 W（当前预期：无法进入私有快充）

1. 接 OnePlus 原装 120 W SuperVOOC 充电器与原装线（或 UFCS 充电器）。
2. `phone-charge HOST 60`；观察：
   - 当前 mainline 预期：`usb_type` 可能为 `DCP`/`Unknown`/`BrickID`（`qcom_battmgr_oplus_usb_type()` 只映射 9→BrickID、0x80..0x82→DCP，其余 UNKNOWN）；VBUS 保持 5 V，输入 ≤ 2000 mA；`battery/current_now` 远低于快充；`dmesg` 无 voocphy/ufcs 日志；无 `vooc`/`ufcs` 相关电源。
   - 如果测试后仍看到 5 V/2 A，说明主机的 `OPLUS_USB_VOOCPHY_ENABLE`/`AP_FASTCHG_ALLOW`/UFCS 握手缺失，与代码分析一致。
3. 不要在 mainline 上直接 `echo` 任何未文档化的 Oplus 属性；`/sys/class/oplus_mms` 在 mainline 上不存在，也不应通过 debugfs/regmap 绕过。
4. stock 基线（只读）：同一充电器，`cat /sys/class/oplus_chg/battery/voocchg_ing`（期望 1）、`/sys/class/oplus_chg/usb/fast_chg_type`（非 0）、`/sys/class/oplus_chg/common/adapter_power`（期望接近 120000）、`/sys/class/oplus_chg/common/protocol_type`；UFCS 时观察 `/sys/class/oplus_chg/battery/ppschg_ing`、`ufcs` 相关 MMS 与 dmesg `OPLUS_CHG[UFCS]`；记录后才能把“stock 正常 + mainline 停在 5 V/2 A”归因为缺少协议驱动。
5. 安全：120 W 测试前确认电池温度、连接器温度正常、线缆无破损；测试中持续看 `phone-charge HOST 30`，若温度快速上升或出现异常气味/烫手立即断电。不要用非原装线做 120 W 测试。

### 6.5 无线充电（Qi 与 AirVOOC）

1. 普通 Qi 板（BPP/EPP）：放上手机，运行 `phone-charge HOST 60`。
   - 期望：`nu1669-wireless online=1`；`battery/status=Charging`，`battery/current_now` 为正；`dmesg` 有 NU1669 `on a BPP pad` / `on a EPP pad`（驱动日志）与 `qcom_battmgr` 把接收端计为 source。
   - 与 stock 对比：stock 下 `/sys/class/oplus_chg/wireless/wireless_type`、`wls_debug_info` 显示 `rx_protocol_version=30`，`wireless_mode` 非 0。
2. AirVOOC/AirSVOOC 50 W 板：当前 mainline 预期按普通 Qi EPP 回落（不进入 50 W）；`phone-charge HOST 30` 记录输入电压/电流、`nu1669-wireless` 状态与电池功率；stock 下观察 `/sys/class/oplus_chg/wireless/wireless_mode`、`wls_debug_info` 的 `epp_hw_id/epp_dock_type/fastchg_ing/adapter_type` 与 `dmesg` 的 `CHG_WLS` 策略日志，作为后续实现 FOD/match-q/CP 的基线。
3. 不要手写 NU1669 的 I2C 寄存器（0x2100 SRAM 窗口、0x0000 mailbox 等）来强制快充；mainline 驱动只允许写 TX 命令/事件清除/standby 控制。

### 6.6 反向无线充电

```sh
# 仅 mainline；先拔掉 USB 与 OTG，确认电池 > 30% 且温度正常
cat /sys/class/power_supply/nu1669-wireless/tx_state
echo 1 > /sys/class/power_supply/nu1669-wireless/tx_enable
phone-charge HOST 30
# 另一台设备放在手机背面；观察 tx_state 从 off -> ping -> transfer，tx_power_now 变化
echo 0 > /sys/class/power_supply/nu1669-wireless/tx_enable
```

- 期望：`tx_enable=1` 在 USB 源/OTG/低电量/高温时返回 `EBUSY`/`ERANGE`；成功后 `tx_state` 进入 `ping` 再到 `transfer`；`tx_stop_reason` 在手动关闭时为 `user`；传输时 `echo mem > /sys/power/state` 返回 `EBUSY`；`tx_power_now` 约 5–6 W（`FEATURES.md` 实测）。
- 安全：不要超过 `tx_idle_timeout` 默认 90 s 无负载；观察到 `fault`（FOD/OCP/OTP）立即停止；不要把金属异物放在充电区域。

### 6.7 旁路、限充与热保护

```sh
# mainline；接上充电器
cat /sys/class/power_supply/qcom-battmgr-bat/charge_behaviour
echo inhibit-charge > /sys/class/power_supply/qcom-battmgr-bat/charge_behaviour
# 期望：battery/status = Not charging，current_now 接近 0；充电器继续供电
echo auto > /sys/class/power_supply/qcom-battmgr-bat/charge_behaviour
# 限充（优先由 UPower/Denial 设置；手工测试只在 mainline）
cat /sys/class/power_supply/qcom-battmgr-bat/charge_control_end_threshold
echo 80 > /sys/class/power_supply/qcom-battmgr-bat/charge_control_end_threshold
# 到 80% 应停充并在重插/重连后继续保持；拔掉充电器后释放
```

- 连接器热保护：读取 `qcom-battmgr-input` 的 `cur_state/max_state`（当前 0/4）；不要在真机上用 `emul_temp` 强制加热连接器做破坏性测试；依赖 NTC 真实触发或 stock 已有的标定数据。
- 若 `dmesg` 出现 `the firmware keeps a charge limit in SDAM` 警告，先不要继续阈值测试，按 §4.4 在 stock Android 里清除限充后再回 mainline 验证。

## 7. 后续实现路线（需要真机与固件配合）

按风险/工作量从低到高：

1. **PPS 主机支持（首选）**
   - 位置：`drivers/power/supply/qcom_battmgr.c`（Kaanapali Oplus 分支）。
   - 复用已读取的 `BATTMGR_OPLUS_READ_BUFFER` 7 个 source PDO，解析 PPS APDO（type 3）最大/最小电压与电流；新增 `qcom_battmgr_oplus_set_pps()` 写 `OPLUS_USB_SET_PPS_VOLT`（29）/`SET_PPS_CURR`（30）；实现 100 ms 变更间隔与 3 s 看门狗；按电池电压/温度/输入电流逐级逼近 11 V / 最高 5 A，不超出 OnePlus 15 现有 2 A 输入预算前先做小电流验证；遇到 VBUS collapse/过温/拔出立即回退 5 V。
   - 先只做无认证的第三方 PPS 充电器（stock 的 `PPS_START_DEF_*` 也先 5 V/1 A 起步），再评估是否需要 `PPS_CHECK_AUTHENTICATE`/CP（`oplus,ufcs_virtual_cp`）与 2:1 CP 控制。
   - 验证：PPS 充电器 5 V→11 V 渐进、`phone-charge HOST 60` 记录；温度与连接器冷却状态；断电/重启/重插；与 stock 同充电器比较。
2. **UFCS 主机支持**
   - 需要新增 `oplus_adsp_ufcs` 主机逻辑（属性 49–58 与 0x70–0x77 通知）或用户态 `ufcs_class` 对应接口；先实现只读状态/握手，确认固件可用，再实现 PDO/电流闭环；参考 `oplus_chg_ufcs.c` 的 `UFCS_START_DEF_VOL/CURR` 起步（5 V/0.8–1 A）与 `ufcs_full_*` 温区表，不直接跳 11 V/10.9 A。
   - 需要支持 UFCS 的充电器与固件版本，确认 `oplus,adsp_ufcs_project` 与 `oplus,ufcs_need_reset_adapter` 行为。
3. **SuperVOOC / SVOOC**
   - 先确认 ADSP voocphy 固件是否可被主线通过 `VOOCPHY_ENABLE`/`AP_FASTCHG_ALLOW` 启动，以及 `OPLUS_USB_VOOC_STATUS`/`FAST_CHG_TYPE` 通知；实现最小状态机和 `cool_down`/`match_temp` 温控；必须复用 stock `cgcl` 策略与 `oplus_chg_vooc.c` 的断连/错误/复位路径。
   - 不移植整个 `oplus_chg_v2`；用独立最小驱动并在真机逐步限流验证，直到能安全收敛到短时高功率。120 W 直充的失败模式（BTB/电池过温、假适配器、VBUS 塌陷）必须逐个覆盖。
4. **AirVOOC / AirSVOOC**
   - 在 NU1669 驱动中增加 `match-q`/FOD/CP 控制前，先在普通 Qi 与 EPP+ 板上确认 NU1669 固件版本（当前 `0x7d`）、`oplus,chg_wls` 策略与 CP 能力；实现只读诊断，再实现 CP 使能与温控停止。
5. **无线/有线温控闭环**
   - 先把电池温度（`qcom-battmgr-bat`/gauge）接入一个 thermal zone 或冷却设备，利用 `qcom,charge-current-limits-microamp` 与 `qcom-battmgr-charge`；在有真实快充前，用保守的 500 mA 级限流验证链路，再逐步放开。
6. **可选清理**
   - PR #102 提到固件 SDAM 残留限充的告警与清除方式；可在 `qcom_battmgr` 提供一个受限的“清除固件限充”操作（需明确确认），但当前仅记录警告。

## 8. 开放问题与已知不一致

1. **本地文档/树基线**：`notes/hardware.md` Part 2 基于更早基线，称 NU1669 固件需主机下发、SuperVOOC/旁路未实现（已加注指向本文）；当前公共 `perpetua/v7.3` 已合入 NU1669 与 Kaanapali battery manager 支持（`FEATURES.md` 有真机记录），`HARDWARE_ADAPTATION.md` 已同步当前状态。本地 `plk110` 分支当前 HEAD 为 `55c180ba5`（含 `0017a`/`0018`/`0020`/`0022`，基于 `e82798fd6`）；快充协议缺口（PD/QC 12 V、PPS、UFCS、SuperVOOC、AirVOOC、电池温度降流）与本文结论一致，仍待驱动/固件与真机。
2. **本机不是快充现场**：真机当前是 stock Android 17（`CP2A.260605.016`）且仅接 USB SDP（5 V/0.5 A，`battery/current_now` 约 200–500 mA），没有 PD/PPS/UFCS/120 W/AirVOOC 充电器。协议动态行为、温升与功率上限均未在 mainline 上复测。
3. **`cps4061.bin` / `qcom,wireless-fw-name`**：stock `battery_charger` 有 `qcom,wireless-fw-name = "cps4061.bin"`，`pmic-glink-debug` I2C 上有 `cps4061@30`（`qcom,i2c-pmic`），但 OSS 树与主线都没有对应 Nuvolta 之外的驱动；当前主线用 NU1669，未加载该固件。若后续 AirVOOC 或无线充电异常，需确认 CPS4061 是否是充电固件侧的另一颗控制器（本机 NU1669 固件 `0x7d` 正常识别）。
4. **固件 SDAM 限充**：PR #102 记录 OnePlus 15 的 SoCCP 固件把 `0x48` 限充写入 SDAM，`qcom_battmgr` 仅在启动时告警；若用户之前在 stock 设置过限充，mainline 可能停在低电量。需要在 stock 清除或在主线做受控清理。
5. **LIRC/BCL 等旧审计项**：BCL `=m` 且 2 级 vs stock 3 级、无线 FOD/磁吸对齐未适配，仍待真机验证是否造成实际保护/体验差异。
6. **`oplus,adsp-voocphy` 固件接口未公开**：OSS 源码提供 AP 驱动和 pmic-glink 属性 ID，但 ADSP VOOCPHY/UFCS 固件内部协议、认证与曲线不由内核源码定义；在没有原厂充电器和大量台架测试前，不应把“能发出握手”当成“可安全快充”。

## 9. 参考索引

- mainline DT：`arch/arm64/boot/dts/qcom/kaanapali-oneplus-infiniti.dts`（pmic-glink 335–401、wls_rx 1615–1629、USB-C 热区 583–660、BCL 1037–1050/2112–2122）。
- mainline 配置：`devices/infiniti/kernel.config`（8、13–15、22、33、63）、`arch/arm64/configs/defconfig`（753、1265、1274–1275、1658）。
- mainline 驱动：`drivers/power/supply/qcom_battmgr.c`（2387–2399、2425、2898–2960、3196–3207、3499、3683、3749、4349、4396–4436、4466–4529、4532、4626、4679–4788、5014、5240–5260、5416–5436）、`drivers/power/supply/nu1669-charger.c`（100–101、480–568、633–645、744–840）、`drivers/power/supply/oplus_svooc.c`、`drivers/power/supply/sc8547_svooc.c`、`Documentation/devicetree/bindings/soc/qcom/qcom,pmic-glink.yaml`。
- phonewave：`devices/infiniti/boot/tail/phone.conf`、`image/rootfs/usr/lib/udev/hwdb.d/61-phonewave-battery.hwdb`、`FEATURES.md` 的 infiniti 段（Charging / Wireless charging / Reverse wireless / Battery）、`tools/phone-charge`（本轮补丁）、`image/packages/phonewave`。
- stock OSS：`OnePlusOSS/android_kernel_modules_and_devicetree_oneplus_sm8850` 分支 `oneplus/sm8850_b_16.0.0_oneplus_15`：
  - DT：`kernel_platform/qcom/opensource/devicetree/oplus/oplus_chg/oplus-chg-24831.dtsi`（17–21、728–758、965–1011、1238–1310、1983–2022、2466–2736、2864–2934、3632–3663）。
  - 驱动：`vendor/oplus/kernel/charger/v2/charger_ic/oplus_pmic_glink_id.h:4-148`；`oplus_hal_adsp.c`（2377–2398、3864–3885、13852–13876、14050–14140）；`voocphy/oplus_adsp_voocphy.c`；`oplus_chg_ufcs.c`；`oplus_chg_pps.c`；`oplus_chg_wls.c`；`wireless_ic/oplus_hal_nu1669.c`。
- 真机只读：`/sys/class/power_supply/{battery,usb,wireless,ucsi-source-psy-*}/uevent`、`/sys/firmware/devicetree/base/soc/oplus,*`、`/sys/bus/platform/devices/soc:oplus,*`、`/sys/bus/i2c/devices/24-0036/name`、`/sys/class/oplus_chg/*`、`/sys/class/oplus_mms/*`、`dmesg`（未记录任何序列号/IMEI/私有路径）。
