# 运行中 Android 厂商侧只读基线（OnePlus 15 / PLK110）

最后更新：2026-12-25

范围：对当前运行中的 crDroid 13.1（OnePlus 15 / PLK110，root 可用）做一次纯只读采集，
作为 mainline 驱动、UCM、充电/快充和板级打包的对照基线。采集期间只执行读取命令（`su -c`
读取 root-only sysfs/proc），未修改任何 sysfs、设置或分区，未打开 `/dev/media*` ioctl，
未复制完整 dmesg，也未记录序列号、chipid、MAC、IMEI、指纹二维码或面板序列号。

原始输出（私有，**未提交**）：`~/Project/.summary/PLK110-denial/android-baseline/`
（按 `general/ power/ audio/ camera/ sensors/ wireless/ display/ thermal/ usb/ storage/`
分目录，47 个文件、462,563 bytes（约 452 KiB））。本文件只保留脱敏摘要与对照结论。

采集时间：2026-12-25 10:28–10:32（Asia/Shanghai）。

## 1. 采集环境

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

### 1.1 `/proc/cmdline`（脱敏摘录）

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

## 2. 充电与电源

### 2.1 现场状态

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

### 2.2 对 mainline 充电/快充的对照点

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

## 3. 音频

### 3.1 声卡与 PCM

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

### 3.2 用户态文件（名称）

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

### 3.3 运行线程与 mixer 路径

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

### 3.4 对 mainline 音频/UCM 的对照点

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
  `00-34/35 BTFM_PROXY-RX/TX-0`，与 `notes/dp-audio.md`、`notes/wireless.md` 可对齐。

### 3.5 音频缺口

- 无 `tinymix`/`amixer`/`alsa_ctl`，无法读取运行中的 mixer 值；现有结论均来自静态 XML。
- `/sys/kernel/debug/asoc` 不存在；tfa98xx/WCD939x 没有额外 sysfs 属性。
- stock 没有 UCM/topology 文件，mainline 的 `OnePlus-15-tplg.bin`/`OnePlus-15-voice.bin` 只能
  由 mainline 侧自行构建（见 `notes/audio.md`）。

## 4. 摄像头

- HAL：`dumpsys media.camera` 报 `Camera Provider HAL
  android.hardware.camera.provider.ICameraProvider/vendor_qti/0-1 (v2.0)`，`Camera HAL device
  device@1.1/vendor_qti/0..4 (v1.3)` 共 5 个设备；公开给 API1 的逻辑相机 2 个（0、1）。
- 设备 → sensor：从各 HAL 设备 `com.oplus.mSensorName` 解码得到
  `0=infinitimain`、`1=infinitifront`、`2=infinitimain`、`3=infinitiultrawide`、`4=infinititele`。
  `/odm/etc/camera/CameraHWConfiguration.config`：
  `NumLogicalCameras = 5; SensorNameList = infinitimain; infinitifront; infinitiultrawide; infinititele;
  CameraTypeList = 0;1;2;6; torchMaxCurrent = 1500`。与 `notes/peripherals.md` 的四摄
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

### 4.1 对 mainline 摄像头的对照点

- Stock 的 logical camera 顺序（main/front/ultrawide/tele）与 `CameraHWConfiguration.config`
  可作为 mainline `braun` 角色/标定文件命名的对照（见 `notes/peripherals.md`）。
- Stock 的 persist 标定文件名与 `peripherals.md` 中列出的 `persist.img` 文件相互印证；
  `eeprom_infinitimain_eeprom.bin` 等可用于核对/生成 sensor profile，但本基线未读取数值。
- 未采集 `/dev/media*` 完整 entity/link 拓扑；如需 mainline CAMSS/CSI2 端口与 stock 逐项比对，
  需另在安全只读条件下用 `media-ctl -p`（或内核文档化的 read-only ioctl）并确认不会触发上电。

## 5. 传感器与输入

### 5.1 sensorservice（ADSP 传感器 HAL）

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
  与 `notes/peripherals.md` 一致。

### 5.2 输入设备（`/proc/bus/input/devices`）

`gpio-keys`（hall，event0）、`oplus,magnetic_cover`、`oplus_fp_input`、`gpio-keys`（Plus Key，
event3）、`pmic_pwrkey`、`pmic_resin`、`qcom-hv-haptics`、`touchpanel`（event7）、
`tmf8806`（event8）、`canoe-mtp-snd-card Headset Jack`（event9）、`Headset Button Jack`（event10）、
`uinput_nav`、以及一个蓝牙 HID（event12，名称/地址已脱敏）。
SPI 设备：`spi15.0=cetc,rsmc`、`spi16.0=oplus,kookong_ir_spi`（红外）、
`spi17.0=oplus,icc_mcu_dev`、`spi19.0=oplus,hbp_spi_bus`（触摸 HBP）。

### 5.3 触摸

- 驱动：`synaptics-s3910`（`syna_tcm2` 平台驱动 + `synaptics-s3910` SPI 驱动），DT
  `/soc/synaptics@0`，`compatible=synaptics-tcm`，`device,chip_name=synaptics-s3910`；
  与 `notes/touch-input.md` 的 SPI19 + `syna,s3910` 一致。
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

### 5.4 指纹

- 类型：UFF 超声（`persist.vendor.fingerprint.sensor_type=ultrasonic`、
  `persist.vendor.fingerprint.fp_id=G_DOLPHIN_GUM_uff`、`persist.vendor.fingerprint.version=UFF V1.0.0.0`）；
  Goodix 包版本 `oplus.fingerprint.gf.package.version=V03.04.00.16_08081722_BOE`。
- 节点：`/dev/fingerprint_dev`（478:0），`/sys/class/oplus_fp/fingerprint_dev`；DT
  `/soc/fingerprint_dev`，`compatible=oplus,fp_spi`，含 `uff,gpio_irq`、`uff,gpio_reset`、
  `power-mode`、`ldo-config`、`notify_tpinfo_flag` 等属性；与 `notes/peripherals.md` 的
  GPIO99/82、3.2 V LDO 记录一致。
- 固件：`/odm/firmware/uff_face.*`、`uff_gx.*`、`uff_spi.*`（各含 `.mdt` + `.b00..b08`）。
- 服务：`fps_hal`（pid 2539）、`fpay_hal`（pid 2545）running；`vendor.fingerprint.aidl.support=1`。

### 5.5 传感器/输入缺口

- ADSP 传感器的 registry/标定文件在 persist 中，本基线未读值；stock 传感器配置的完整字段
  只保存了 `kaanapali_mtp_lsm6dsv_0.json` 与 `default_sensors.json` 前部。
- 触摸固件只列出文件名/大小，未读取二进制内容或版本号（sysfs 没有固件版本节点）。
- 指纹固件/TA 只列文件名与 system properties，未读取 TA 内容；`persist/fingerprint` 未展开。

## 6. 无线（Wi-Fi / 蓝牙 / NFC）

### 6.1 Wi-Fi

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

### 6.2 蓝牙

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

### 6.3 NFC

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

## 7. 显示 / GPU / 视频

### 7.1 显示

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

### 7.2 GPU

- `gpu_model=Adreno840v2`（Adreno 840），`max_gpuclk=1200000000`，`gpuclk=160000000`
  （采集时空闲），`clock_mhz=222`；可用频率 `1200 1100 1050 1000 902 826 726 646 578 500 461 422 382 342 282 222 191 160 MHz`。
- 驱动/模块：`kgsl-3d0`（`/sys/class/kgsl/kgsl-3d0`）、`3d0000.qcom,kgsl-3d0`、
  `msm_kgsl`、`adreno-gen8-gmu`、`msm_drm`、`governor_msm_adreno_tz`。

### 7.3 视频

- `/dev/media0` 对应 `2000000.qcom,vidc`；`/dev/video32`、`/dev/video33`（`/sys/class/video4linux`
  名称为空）；驱动 `msm_vidc_v4l2`；模块 `msm_video`、`video`、`msm_eva`；`/proc` 下可见
  `2000000.qcom,vidc`。`msm_video` 模块 925696 B。

### 7.4 对 mainline 显示的对照点

- panel 型号/ID、120/144/165 Hz 模式与 `notes/ad296-display-features.md`、
  `notes/ad296-refresh-rate-capture.md` 的 AD296 基线一致；backlight `max_brightness=4094`
  可作为 mainline 背光范围参考。
- DP 输出当前未连接，无 DP modes/EDID 内容；DP PCM 和 mixer path 已存在。

## 8. 存储（UFS）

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

## 9. USB / Type-C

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
- 与 `notes/peripherals.md` 的 mainline USB/Type-C/DP Alt Mode 一致（`wcd939x_i2c@e`、`a600000.dwc3`）。

## 10. 热管理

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
- 对照：`notes/peripherals.md` 中 mainline 的 `board/skin/usb-conn-l/r/xo` 等热区是设备树
  子集；stock 的命名体系（`sys-therm-N`、`svooc_mos_btb_usr`、`sdr0/mmw`、3 级 BCL）可用于
  核对 mainline 温区与冷却设备覆盖。`usb_therm`/`battery` 与充电温控相关，可与 `fastcharge.md`
  的口温/电池温对照。

## 11. 对主线适配最有用的信息汇总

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

## 12. 未采集或不可用项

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
