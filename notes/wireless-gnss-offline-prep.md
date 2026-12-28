# OnePlus 15（infiniti）无线 / 蓝牙 codec / Wi-Fi 7 / GNSS 离线准备报告

最后更新：2026-12-28

范围：纯离线调研，不接触设备、不刷机、不 push。输入为 WSL 只读资产：
`phonewave-main`（HEAD `8b505d8`，上游 `main` `a111eae5a` + 已移植的 0003/0019/0021/0024/0025/0026/0027/0028/0029 候选补丁）、
`linux-perpetua-v74`（HEAD `96936b752`）、`device-backup/backup/{modem,bluetooth}_{a,b}.img`、
`persist.img`、`dtbo_{a,b}.img`、Denial rootfs 镜像 `denial-mobile-2026.12.20` 的 `userdata.img`，
以及 `notes/wireless.md`、`notes/wifi-hotspot.md`、`notes/hardware.md`、`HARDWARE_ADAPTATION.md`。
`userdata.img`（sparse 文件 4,875,996,288 B）用 `simg2img` 转 raw ext4（约 7.3 GB，临时目录 `/tmp/wt62`），用 `debugfs` 只读检查；
`modem_b.img`（FAT16）和 `bluetooth_b.img`（FAT12）用 `7z` 只读解包；`dtbo_b.img` 的 8 个条目解出后用
`dtc` 反编译；临时文件在 WSL `/tmp/wt62` 与本机 `$TMPDIR/wt62`，结束后清理。

## 1. 结论摘要

| 项目 | 离线结论 | 是否可离线补齐 |
| --- | --- | --- |
| SBC / SBC-XQ | rootfs 已装 `pipewire-audio` + `sbc`；`/usr/lib/spa-0.2/bluez5/libspa-codec-bluez5-sbc.so` 存在 | 已具备，待耳机真机协商 |
| AAC | rootfs 已装 `libfdk-aac 3.0.0-1` + `libspa-codec-bluez5-aac.so`（含 AAC-ELD 路径） | 已具备，待耳机真机协商 |
| aptX / aptX HD / aptX LL | rootfs 已装 `libfreeaptx 0.2.2-1` + `libspa-codec-bluez5-aptx.so`，插件声明 `aptX`、`aptX HD`、`aptX-LL`/`aptX-LL mSBC` | 已具备，待耳机真机协商 |
| LDAC | rootfs 已装 `libldac 2.0.2.6-1` + `libspa-codec-bluez5-ldac.so` | 已具备，待耳机真机协商 |
| **aptX Adaptive** | **缺失**：PipeWire 1.6.12、BlueZ 5.88、`libfreeaptx 0.2.2` 均无 Adaptive codec 插件/实现，rootfs 也没有对应库 | ❌ 不能靠装包/内核配置补；需要第三方/厂商编解码实现与 PipeWire bluez5 插件（许可受限） |
| **LHDC** | **缺失**：没有任何 LHDC SPA codec 插件、库或 Arch/Denial 包；`libspa-bluez5.so` 的 codec 枚举里也没有可用 LHDC 插件 | ❌ 需要额外 LHDC 实现/插件与打包（当前仓库无来源） |
| mSBC / LC3 / HFP LC3-SWB/A127 / Opus / FastStream / G.722 | rootfs 插件齐全（`hfp-msbc`、`lc3`、`hfp-lc3-swb`、`hfp-lc3-a127`、`opus`、`opus-g`、`faststream`、`g722`） | 软件齐备；LE Audio 实际可用性取决于 WCN7860 固件与耳机，需真机 |
| Wi-Fi 7 / ath12k | 驱动与固件可按 `board.bin` 回退启动；stock 有 72 个按板型命名的 `bdwlan.eXX`，tail 使用通用 `bdwlan.elf`，缺少 `board-2.bin`；WCN7860 `bdf_search=BUS_AND_BOARD`，精确 `chip_id`/`board_id`/PCI subsystem ID 只能真机读 | 离线只能枚举/校验文件；选板型 BDF 与生成 `board-2.bin` 需先取得真机 `board_id`/`chip_id` |
| 蓝牙 NVM / Peri | tail 使用通用 `brhbtnv20.bin`；stock 同槽有 `brhbtnv20.b3e`（board 0x3e，与 pudding 相同 WCN7860 参考）、`b2e`、`b34..b47`，以及 `brhperifw20.*`（tail 未打包） | 可离线准备候选文件；正确板型 NVM 与是否需要 Peri 需真机 RSSI/初始化验证 |
| 热点（0028） | `phonewave-main` 已含 0028（`tools/phone-hotspot`、base 增加 `dnsmasq`+`iptables-nft`）；2026.12.20 rootfs 已有 `nftables`、`iptables`、`/usr/bin/nft`，但**没有 `dnsmasq`** | 旧镜像缺 `dnsmasq`；重建镜像/新 base 即可，AP/DFS/AP+STA 需真机 |
| GNSS / GPS | 定位引擎在 modem（QMI LOC service 16），无独立 GNSS 硬件/固件；内核 `QRTR/QCOM_Q6V5_PAS/REMOTEPROC` 与 DTS `remoteproc_mpss` 齐备，stock modem 自带 `modem.mdt`、`qdsp6m.qdb`、mcfg `AGNSS/LPP/RRLP_LocTech`；**rootfs 缺 `geoclue` 包、`geoclue` 组和 `geoclue.service`**，dmail 的 NMEA socket 与 weatherd 的 GeoClue2 调用都不会工作 | `geoclue` 可离线补（0036）；`Location1` 的 SM8850 `GeneralError` 需真机/QMI 协议排查 |
| 传感器 / 环境光 | persist 有 `sensors/sensors_list.txt`（含 `ambient_light_rear`、`wise_rgb`、`lux_aod`、`proximity` 等）与 `sensors/registry/registry`（`alsps_hw_tcs3760.*`、`alsps_platform.*`、`default_sensors.ambient_light`、`tcs3760` 校准）；steinerd 当前只查 `ambient_light`、`wise_rgb`、`color`，infiniti 上 `ambient_light` 不存在，回退到仅亮屏可用的 `wise_rgb` | 可准备 steinerd 增加 `lux_aod`/`ambient_light_rear` 候选补丁；payload 字段与亮度标定需真机 |
| HBM / 显示功耗模式 | AD296 驱动（0004/0006）已有手动 `hbm` sysfs、AOD/低功耗、`ambient_low_power`；stock DTBO 的 `ssc_interactive`（`sup-hbm-mode=<1>`、`sup-power-fb`、`report_blank_mode` 等）未建模，无自动 HBM/传感器反馈；PWM mode2/big-DC/真实 gamma 校准数据仍缺 | 手动 HBM 可离线代码审阅；自动 HBM、PWM/big-DC/gamma 校准需真机与厂商数据 |
| 0036 补丁 | `patches/0036-phonewave-geoclue-location.patch`：在 `image/packages/base` 增加 `geoclue` | 离线静态验证通过；需重建 rootfs 验证包与组 |

## 2. Denial rootfs 与蓝牙音频 codec 清单

### 2.1 镜像与包清单（`denial-mobile-2026.12.20/userdata.img`）

- 镜像：Android sparse image（4,875,996,288 B），`simg2img` 后为约 7.3 GB raw ext4（UUID `db018697-e2af-4f07-a6ea-5b626c0532c2`），
  `/var/lib/pacman/local` 共 1393 个包。
- 蓝牙/音频相关已装包：
  - `bluez-denial 5.88-1`（只装 `bluetoothd`、`/etc/bluetooth/{main,input,network}.conf`、service；PKGBUILD 配置 `--enable-experimental`，禁用 MIDI/mesh/OBEX/CUPS；`bluez-utils 5.88-1` 提供 `bluetoothctl`/`btmgmt`；`bluez-libs 5.88-1`）
  - `pipewire 1:1.6.12-1`、`libpipewire 1:1.6.12-1`、`pipewire-audio 1:1.6.12-1`、`pipewire-pulse 1:1.6.12-1`、`wireplumber 0.5.21-1`、`libwireplumber 0.5.21-1`
  - codec 库：`sbc 2.2-1`、`libfdk-aac 3.0.0-1`、`libfreeaptx 0.2.2-1`、`liblc3 1.1.3-2`、`libldac 2.0.2.6-1`、`opus`、`spandsp`、`webrtc-audio-processing-1`、`fftw`、`libmysofa` 等（`pipewire-audio` 的 `DEPENDS` 已直接依赖这些库）
  - 其他：`wireless-regdb 2026.09.03-1`、`iw 6.17-1`、`wpa_supplicant 2:2.12-2`、`networkmanager-denial 1.58.1-1`、`dnsmasq` **未安装**、`nftables 1:1.1.7-3`、`iptables 1:1.8.13-1`、`libnftnl 1.3.2-1`、`curl 8.24.0-1`、`ca-certificates-20240618-1`
  - 位置/传感器/相关：`dmail 2026.12.20.r54-1`、`steinerd 2026.12.20.r28-1`、`hexagonrpcd 0.5.0.r16-2`、`denial-app-sensors 2026.12.20.r204-1`、`denial 0.7.6-1`（含 `/usr/bin/denial-portal`）、`weatherd 2026.12.10.r1-1`、`xdg-desktop-portal 1.22.2-1`；**没有 `geoclue`、`gpsd`、`iio-sensor-proxy`、`ModemManager`、`libqmi` 包**。
- 镜像 `/usr/lib/spa-0.2/bluez5/` 实际文件：
  `libspa-bluez5.so`、
  `libspa-codec-bluez5-aac.so`、`-aptx.so`、`-faststream.so`、`-g722.so`、
  `-hfp-cvsd.so`、`-hfp-lc3-a127.so`、`-hfp-lc3-swb.so`、`-hfp-msbc.so`、
  `-lc3.so`、`-ldac.so`、`-opus-g.so`、`-opus.so`、`-sbc.so`。
  没有 `aptx-adaptive` 或 `lhdc` 插件。
- 插件依赖/字符串证据（只读 dump）：
  - `libspa-codec-bluez5-aptx.so`：`libfreeaptx.so.0`，字符串声明 `aptX`、`aptX HD`、`aptX-LL`、`aptX-LL mSBC`、`aptx_hd`、`aptx_ll`、`aptx_ll_duplex`；无 Adaptive。
  - `libspa-codec-bluez5-ldac.so`：`LDAC`、`libldacBT_enc/abr` 字符串；`libspa-codec-bluez5-aac.so`：`libfdk-aac.so.2`、AAC/AAC-ELD 字符串。
  - `libspa-bluez5.so` 声明 `Spa:Enum:BluetoothAudioCodec` 包含 `sbc`、`sbc_xq`、`aac`、`aac_eld`、`aptx`、`aptx_hd`、`aptx_ll`、`aptx_ll_duplex`、`ldac`、`msbc`、`faststream`、`faststream_duplex`、`g722`、`lc3`、`lc3_a127`、`lc3_swb`、`opus_*`、`cvsd` 等；其中 `mpeg`/`lc3plus_hr` 仅见枚举字符串，rootfs 没有对应插件文件，不能视为可用 codec。
- PipeWire/WirePlumber 配置：rootfs 的 `/usr/share/wireplumber/wireplumber.conf`、`wireplumber.conf.d/{51-phone-audio,52-phone-seat,53-call-sink-running,alsa-vm}.conf`、`/etc/pipewire`、`/etc/wireplumber` 中**没有 `bluez5.codecs` 或 codec 禁用项**（只有 `api.bluez5.*` 映射和手机音频/seat 配置）；`libspa-bluez5.so` 识别 `bluez5.codecs`、`bluez5.enable-msbc`、`bluez5.enable-sbc-xq`、`bluez5.enable-faststream`，默认加载 `bluez5/libspa-codec-bluez5-*` 插件。真机实际协商列表建议用 `pw-dump`/`wpctl inspect`、`pactl list cards` 和 `bluetoothctl` 复核，避免把“插件存在”当作“耳机协商成功”。
- 蓝牙协议栈路径：A2DP/HFP codec 在 PipeWire bluez5 SPA 插件中，BlueZ 5.88 `bluetoothd` 负责 A2DP 传输；内核 `hci_qca`/`btqca` 只提供 HCI/UART，与 codec 无关（`linux-perpetua-v74` 配置已有 `CONFIG_BT_QCA=m`、`BT_HCIUART_QCA=y` 等）。

### 2.2 缺口与所需包/补丁

| Codec | 当前实现/包 | 结论 / 需要的动作 |
| --- | --- | --- |
| SBC | PipeWire SBC 插件 + `sbc 2.2` | 已具备；`bluez5.enable-sbc-xq` 可控制 SBC-XQ，真机确认耳机支持 |
| AAC | AAC 插件 + `libfdk-aac 3.0.0` | 已具备；Bitrate mode 由 bluez5.a2dp.aac.bitratemode 控制，真机确认 |
| aptX / aptX HD / aptX LL | aptX 插件 + `libfreeaptx 0.2.2` | 已具备；aptX-LL mSBC/duplex 也在插件里；真机确认耳机端支持与延迟模式 |
| LDAC | LDAC 插件 + `libldac 2.0.2.6` | 已具备；LDAC quality 由 `LDAC quality` 参数/属性控制，真机确认 660/990 kbps 可用性 |
| mSBC / LC3（HFP/LE） | `hfp-msbc`、`hfp-lc3-swb`、`hfp-lc3-a127`、`lc3` 插件 + `liblc3 1.1.3` | 软件已含；WCN7860 固件/耳机是否接受 LE Audio 或 LC3-SWB 需真机 |
| aptX Adaptive | **无**：rootfs、PipeWire 1.6.12、BlueZ 5.88、`libfreeaptx 0.2.2` 均无 Adaptive；无 `libaptX_adaptive*` 或插件 | 需要引入支持 Adaptive 的编解码实现（通常为 Qualcomm 厂商库/反向实现）并新增 PipeWire bluez5 codec 插件/recipe；受许可和上游实现限制，**不能靠现有 Arch/Denial 包装配或内核配置补齐**。若只做离线候选，应先在 phonewave 新增独立 recipe/测试，不修改 `bluez-denial` 的协议栈。 |
| LHDC | **无**：没有 `liblhdc*`、没有 LHDC SPA 插件、没有 Arch/ALARM 已装包 | 需要外部 LHDC 实现（Savitech 厂商库或开源实现）+ PipeWire bluez5 插件 + 新 recipe；当前没有可用来源/许可依据，**不是装包能解决**。 |

- 结论：现有 `image/packages/base` 的 `pipewire-audio`/`libfreeaptx`/`libldac`/`libfdk-aac`/`liblc3`/`sbc` 已经覆盖 SBC/AAC/aptX/aptX HD/aptX LL/LDAC/mSBC/LC3/Opus/FastStream/G.722；不需要再为这些 codec 加包。
- 离线可准备的后续：若后续接入 LHDC/aptX Adaptive，建议做成独立 `image/recipes/` 包并新增 `libspa-codec-bluez5-*.so`，同时用 `image/tests` 静态检查包清单与插件文件；在没有合规来源前保持现状并在用户文档标注不支持。
- 真机验证命令（仅列出，本轮未执行）：
  ```sh
  pacman -Q pipewire pipewire-audio pipewire-pulse wireplumber bluez-denial bluez-utils \
    sbc libfdk-aac libfreeaptx liblc3 libldac
  ls /usr/lib/spa-0.2/bluez5/
  pw-dump | grep -iE 'bluez5\.codec|codec|a2dp' | head
  wpctl status; pactl list cards
  bluetoothctl show; bluetoothctl info
  ```
  连接 SBC/AAC/aptX/aptX HD/LDAC 耳机时，用 `pw-dump`/`journalctl --user -u pipewire -u wireplumber` 观察实际协商的 `api.bluez5.codec`；对 aptX Adaptive/LHDC 的期望应是“无可选 endpoint”，不要误判为耳机问题。

## 3. Wi-Fi 7 / ath12k：BDF、board-2、NVM 离线核对

### 3.1 备份分区与固件文件

- `device-backup/backup/modem_b.img`（FAT16，367,001,600 B）：
  - `image/peach/` 有 72 个按板型命名的 `bdwlan.e01..e4f`（含 `e01..e07`、`e09..e1f`、`e20..e27`、`e29..e3f`、`e40..e47`、`e49`、`e4b`、`e4f`，每份约 125,420 B，`bdwlan.e42` 为 125,288 B），加上通用 `bdwlan.elf`（125,420 B，sha256 `b51db683…37b74`，与 vault 的 `ath12k/WCN7860/hw2.0/board.bin` 相同）。
  - 抽样：`bdwlan.e3e` sha256 `f2628163…41d484`（125,420 B）、`bdwlan.e01` `ab9e43d9…572bbf`；都是 ELF32/ARM 静态对象（section `.data` 1e2d0 字节，符号 `_binary_tempDir_bdwlan_<name>_start/size/end`），不是纯 raw BDF；`ath12k` 的 `board.bin`/`board-2.bin` 使用这种 ELF 形式。
  - `image/kaanapali/qdsp6m.qdb` 7,001,557 B（modem DSP 数据库）；`image/modem_pr/mcfg/...` 包含运营商 mcfg，其中有 `generic/China/CMCC/Lab/{AGNSS,LPP,RRLP}_LocTech/mcfg_sw.mbn`；没有独立 `gnss`/`gps` 固件文件。
- `device-backup/backup/persist.img`（ext4）：
  - `/wlan/WCNSS_qcom_cfg.ini`（14,194 B，`#OplusVersion=2025122722`）为 stock WLAN 配置；关键项：`enable_sbs=0`、`gEnable2x2=1`、`gSetTxChainmask1x1=1`、`gEnableDFSMasterCap=1`、`gCountryCodePriority=1`、`gNumVdevs=5`、`gSoftApMaxPeers=10`、`gEnableVhtFor24GHzBand=1`、`gTDLSExternalControl=1`、`oem_6g_support_disable=0`、`AutoChannelSelectWeight=0x00fafafa`、`dp_direct_link_enable=1`、`mlo_support_link_num` 被注释（`#mlo_support_link_num=3`）。没有可直接读出的 WCN board id 字段。
  - `/wlan` 下还有 `cnss_diag.conf`、`cnss_diag_always_on.conf`；没有 `wlan_mac.bin`/BDF 副本（`use-nv-mac` 仅在 stock DT，mainline 由 `radio-addr` 生成 MAC）。
- `device-backup/backup/bluetooth_b.img`（FAT12，12,582,912 B，8 MiB FAT + tail）：
  - 主固件 `brhbtfw20.tlv` 288,980 B（sha256 `d18609dd…3af3e`），`brhbtfw20.ver` 为
    `BTFW.BRAHMA.2.0.1-00204-PATCHZ-1.123656.27_DEF`（与 NVM 头部字符串一致，`.27_DEF`；早先笔记里的 `.19_DEF` 应以本镜像为准）；
  - NVM：`brhbtnv20.b3e` 13,857 B（sha256 `0c9900bc…0947d3`）、`brhbtnv20.b2e` 13,857 B（`4c157f01…`）、通用 `brhbtnv20.bin` 13,857 B（`1feaeecc…`）；`b3e` 与 `b2e` 仅差 8 字节（offset 580–583、650–651、674–675），`b3e` 与通用 `.bin` 差 112 字节；`b34..b47` 为 13,965 B；另有 `brhbtnv20_eu/in/na.bin`（13,857 B）。slot A 的通用 `brhbtnv20.bin` 为 14,521 B（hash 不同）。
  - `brhperifw20.tlv` 25,244 B、`brhperifw20.mbn` 31,424 B、`brhperifw20.ver` `.27_DEF`、`brhperinv20.bin/.b43/.b45` 741 B、`brhbcscal20.bin` 744 B；此外有旧的 `hmt*`（Ganges）文件，不对应 WCN7860。
  - 结论：`brhbtnv20.b3e`/`b2e`/`b34..b47` 与 `bdwlan.e3e` 等共享 `eXX` 板型命名；`pudding` README 记载 WCN7860 报告 board 0 时需 `brhbtnv20.b3e`，通用 `brhbtnv20.bin` 会造成约 50 dB 接收灵敏度损失。infiniti 的 tail 目前只打包通用 `brhbtnv20.bin`，且没有 `brhperifw20.*` / `pad4_peri_*` 启用参数；上游 `FEATURES.md` 2026-12-13 devices-1 记录 Bluetooth 工作（probe），但未测灵敏度。
- `dtbo_b.img`（8 个 DTBO 条目，均 `model = "Qualcomm Technologies, Inc. Canoe MTP,infiniti"`、`qcom,board-id = <0x08 0x00>`）：
  - `wlan_peach`（`qcom,cnss-peach@b0000000`）有 `supported-ids=<0x110e>`、`use-nv-mac`、`wlan-dev-sol-gpio` GPIO205、`qcom,vreg_pdc_map`、`qcom,pdc_mode_vote_table`、`qcom,pmu_vreg_map`、`wcal-pbs-supply`、`caldb-rddm-reuse-supported`、`platform-name-required` 等；mainline `wifi@0` 只实现其中一部分（0017a 已补 AOSS PDC S2J1），其余为睡眠/功率/校准后续项。
  - `wcn786x`（蓝牙）有 `qcom,bt-fmd-clk-gpio`（PMH0104 GPIO6）、`mpm_wake_set_gpios` 等 stock 属性，mainline `uart18` 节点未建模全部属性；不影响当前 HCI 基本启动。
  - `qcom,board-id = <0x08 0x00>` 是高通主板/机型 ID（Canoe MTP），不能直接当作 WCN7860 的 QMI `qmi-board-id`；stock 也没有在 DT 中写出 WCN board id 的 `qcom,board-id`/variant 属性。

### 3.2 内核选择规则（`linux-perpetua-v74`）

- 驱动：`wifi7/pci.c:22,38,160-178`：`17cb:110e`（WCN7860）设置 `ab->id.bdf_search = ATH12K_BDF_SEARCH_BUS_AND_BOARD`，按 SoC HW version 选 `ATH12K_HW_WCN7860_HW20`；`wifi7/hw.c:727-754` 固件目录 `WCN7860/hw2.0`，`single_pdev_only=true`，声明 STATION/AP/P2P。
- `core.c:333-392`：`BUS_AND_BOARD` 的 board name 为
  `bus=pci,vendor=%04x,device=%04x,subsystem-vendor=%04x,subsystem-device=%04x,qmi-chip-id=%d,qmi-board-id=%d[,variant=%s]`；
  `ath12k_core_create_fallback_board_name()` 使用 `bus=pci,qmi-chip-id=%d,qmi-board-id=%d` 且 `with_default=true`（`ATH12K_BOARD_ID_DEFAULT=0xFF`，`qmi.h:36`）。
  `qmi.c:3041-3119` 从 `WLANFW QMI` target info 读取 `chip_id`/`board_id`，日志打印
  `ath12k: chip_id 0x%x chip_family 0x%x board_id 0x%x soc_id 0x%x`；无有效 `board_info` 时 `board_id` 默认 `0xFF`。
- 没有 `board-2.bin` 时 `ath12k` 走 API1 回退读 `board.bin`（当前 tail 只有 `board.bin`）；有 `board-2.bin` 时必须精确匹配上述 board name（或 `board-id=255` fallback），否则仍回退 `board.bin`。
- 现有 phonewave 参考：
  - `devices/roadstr/boot/build-boot.sh:46-47` 用 `tools/lib/ath11k-board2 NAME BOARD_BIN REGDB_BIN OUTPUT` 打包单板 `board-2.bin`；
  - `devices/rtwo/boot/build-boot.sh:43-75` 展示如何向已有 `board-2.bin` 追加/改 name（因为 WCN7850 board id 255 未编程）；
  - `devices/erhai` 和 `devices/nx809j` 的 WCN7860 也使用通用 `bdwlan.elf` / `board.bin`，未生成 WCN7860 `board-2.bin`；`devices/iceland`（Pad 4）用 `qcom,no-dbs` 让 WCN7860 单 MAC 运行。

### 3.3 离线可做与真机必须做

离线可做（已完成）：
1. 清点 stock `modem_b/image/peach/` 的 72 个 `bdwlan.eXX` 与通用 `bdwlan.elf`、`regdb.bin`、`amss20.bin`、`aux_ucode20.elf`、`phy_ucode20.elf`，并核对 vault tail 的 `board.bin` 就是 stock 通用 `bdwlan.elf`（sha256 相同）。
2. 确认内核 board-2 命名格式、fallback `board-id=255` 规则、API1 `board.bin` 回退路径；确认当前 tail 缺少 `board-2.bin` 且 DT 无 `qcom,no-dbs`。
3. 清点 BT NVM 候选（`b3e`/`b2e`/`b34..b47`/region 变体）和 Peri 文件；确认当前 DT `firmware-name = "brhbtnv20.bin", "brhbtfw20.tlv"` 使用精确文件名（`btqca.c:977-993` 对带扩展名的 `firmware_name` 直接 `qca/<name>`，不会按 board id 自动选择 `bXX`）。
4. 从 persist 提取 stock `WCNSS_qcom_cfg.ini`：`enable_sbs=0` 与 Pad 4 `qcom,no-dbs` 经验一起，支持真机优先测试 `qcom,no-dbs`；也记录 `gNumVdevs=5`/`gSoftApMaxPeers=10` 等热点约束（见 §4）。

真机必须先测（离线无法确定）：
- 首次以当前 tail 启动后读：
  ```sh
  lspci -nnvv -d 17cb:110e | grep -E 'Subsystem|Device|Driver|Kernel'
  dmesg | grep -iE 'ath12k|wcn7860|board-2|board.bin|chip_id|board_id|qmi|regdb'
  cat /sys/kernel/debug/ieee80211/phy*/ath12k/* 2>/dev/null | head
  iw dev; iw reg get; nmcli device status
  ```
  `dmesg` 中的 `chip_id`、`board_id` 与 `lspci` 的 `subsystem-vendor`/`subsystem-device` 是生成 `board-2.bin` 的唯一依据；`board-2.bin` 查找失败但 `board.bin` 加载成功属于当前预期（功能可用，校准/GHz 参数可能非本机最优）。
- 选板型 BDF 的候选流程（需要真机 board id 后执行，不在 0036 补丁里猜值）：
  - 若 `board_id` 在 `0x01..0x4f`，候选文件为 `modem_b.img` 中的 `image/peach/bdwlan.e%02x`（例如 0x3e -> `bdwlan.e3e`）；最简单的验证是把它作为 `board.bin` 放进 tail（保留 API1 回退），或用
    ```sh
    python3 tools/lib/ath11k-board2 \
      "bus=pci,vendor=17cb,device=110e,subsystem-vendor=<lspci>，subsystem-device=<lspci>,qmi-chip-id=<dmesg>,qmi-board-id=<dmesg>" \
      <bdwlan.eXX> <regdb.bin> <out>/board-2.bin
    ```
    生成 `board-2.bin`；若真机 firmware 不提供有效 board_id（默认 `0xFF`），可先试 `qmi-board-id=255` 的 fallback entry（需要核对 `core.c` 的 `ath12k_core_create_fallback_board_name` 实际匹配结果）。
  - 注意 `board-2.bin` 是二进制固件数据，本轮不把未知值/固件写入公开仓库；后续可在 `devices/infiniti/boot/build-boot.sh` 增加从 vault `firmware/tail` 选板型文件的 patch。
- BT NVM 验证：
  ```sh
  dmesg | grep -iE 'hci_uart|qca|brhbt|brhbtnv|QCA controller version'
  btmgmt info; bluetoothctl show
  # 连接耳机/手柄后记录 RSSI/连接距离；若弱/初始化异常：
  # 从 bluetooth_b.img 取 image/brhbtnv20.b3e 作为候选，先试动态替换 tail 的 brhbtnv20.bin；
  # 如果确认需要 Peri，再评估把 brhperifw20.tlv/mbn 加 tail 并启用 pad4_peri_*（参考 devices/iceland）
  ```
  优先顺序：通用 `brhbtnv20.bin`（当前）→ `brhbtnv20.b3e`（board 0x3e，pudding 同芯片参考）→ `b2e`/`b34..b47`；每次对比 `btmgmt info` 与接收灵敏度，切勿在未验证前改公开 DT 默认文件名。
- 若 `iw phy`/扫描缺少 5180–5320 MHz：按 `notes/wireless.md` 和 Pad 4 经验在 `wifi@0` 试 `qcom,no-dbs`；若 AP 功率/速率异常，优先换板型 BDF 并核对 `board-2.bin`/`board.bin`；这需要真机与 Wi-Fi 7 路由器，离线不做断言。

## 4. 热点（patch 0028）离线核对

- 2026.12.20 Denial rootfs 包清单：有 `nftables 1:1.1.7-3`（`/usr/bin/nft`、`libnftables.so`）、`iptables 1:1.8.13-1`（`/usr/bin/iptables`、`iptables-nft`、`xtables-nft-multi`、`iptables-legacy` 符号链接均存在）、`libnftnl 1.3.2-1`、`libnetfilter_conntrack 1.1.1-1`；**没有 `dnsmasq` 包**。
- `phonewave-main` 的 `image/packages/base` 已有 0028 的 `dnsmasq` + `iptables-nft`（commit `8b505d8` 相对上游 `a111eae5a` 增加 3 行），`tools/phone-hotspot` 和 `image/tests/phonewave-hotspot` 已存在。因此：
  - 旧 `denial-mobile-2026.12.20` 镜像无法直接 `phone-hotspot on`（缺 `dnsmasq`），需要按 0028 重打镜像或在运行 root 安装 `dnsmasq`；
  - 0028 备注里对 `nftables` 的担心在**当前 rootfs 镜像**中已由已安装的 `nftables`/`/usr/bin/nft` 覆盖；但 `nftables`/`iptables` 在 rootfs 中作为依赖安装（`REASON=1`），base 未显式列出；另注意 rootfs 实际包名是 `iptables`（提供 `iptables-nft` 符号链接），build 时需核对 Arch Linux ARM 的 `iptables-nft` 包名可用性（如包名变化，0028 的 base 行应按实际仓库调整）。这属离线可发现的小风险，未在 0036 改 0028。
- 热点能力约束（从 stock `WCNSS_qcom_cfg.ini` 与 `notes/wifi-hotspot.md` 汇总）：
  - stock 开启 `gNumVdevs=5`、`gSoftApMaxPeers=10`、`gEnableDFSMasterCap=1`、`gCountryCodePriority=1`、`oem_6g_support_disable=0`、`enable_sbs=0`；mainline `ath12k` 的 AP+STA 组合受 `single_pdev_only` 限制（同信道 AP+STA 支持雷达检测，不同信道不支持 DFS）；这些需 `iw phy`/真机验证。
  - 当前 rootfs 的 `wireless-regdb`/`iw`/`wpa_supplicant`/`NetworkManager` 均在；`/usr/bin/nft` 已在镜像中，真机需确认 NM shared 实际走 nft 还是 iptables-nft（按 `notes/wifi-hotspot.md §5`）。
- 真机验证仍以 `notes/wifi-hotspot.md §5` 为准；本轮未连接设备。

## 5. GNSS / GPS 离线核对

### 5.1 硬件/固件/内核链路

- 结论：OnePlus 15 的 GNSS 引擎在 modem DSP 内（QMI LOC service 16），没有独立 GNSS 设备节点/SPI 接收器或独立 `gnss` 分区固件。`linux-perpetua-v74`：
  - `build-infiniti-v74/.config`：`CONFIG_QRTR=y`、`CONFIG_QRTR_SMD=y`、`CONFIG_QRTR_TUN=m`、`CONFIG_QCOM_Q6V5_MSS=m`、`CONFIG_QCOM_Q6V5_PAS=m`、`CONFIG_QCOM_Q6V5_ADSP=m`、`CONFIG_QCOM_MDT_LOADER=y`、`CONFIG_QCOM_RPROC_COMMON=m`、`CONFIG_QCOM_SMEM=y`、`CONFIG_QCOM_SYSMON=m`、`CONFIG_QCOM_IPA=m`、`CONFIG_QMI_HELPERS=y`、`CONFIG_GNSS=m`；`CONFIG_GNSS_BCM47765_SPI` 等外部 GNSS 驱动均未开（本机不需要）。
  - `arch/arm64/boot/dts/qcom/kaanapali.dtsi:3358-3408` 定义 `remoteproc_mpss`（compatible `qcom,kaanapali-mpss-pas`/`qcom,sm8750-mpss-pas`、`qcom,qmp=<&aoss_qmp>`、glink-edge label `mpss`），`kaanapali-oneplus-infiniti.dts:2249-2255` 覆写 `firmware-name = "qcom/kaanapali/oneplus/infiniti/modem.mdt", ".../modem_dtb.mdt"`。
  - `devices/infiniti/boot/tail/phone.conf`：`modem=dmail`、`sensors=adsp`；`tail/dmail/device.toml` 配置 IPA 数据路径与 `[ims]` 的 PLK110 stock 身份；`tail/stock-firmware.conf` 将 booted slot 的 `modem` 分区 `image/` bind 到 `firmware/qcom/kaanapali/oneplus/infiniti/`（`adsp.mdt`/`cdsp.mdt`/`modem.mdt`/`modem_dtb.mdt`/`ipa_fws.mdt` 必需），因此 `image/peach/*`、`image/kaanapali/qdsp6m.qdb`、`image/modem_pr/mcfg/*` 也随该 bind 对内核/固件可见。
- Stock `modem_b.img`：没有 `gnss`/`gps` 独立文件；`image/modem_pr/mcfg/configs/mcfg_sw/generic/China/CMCC/Lab/{AGNSS,LPP,RRLP}_LocTech/mcfg_sw.mbn` 是运营商 A-GNSS/LPP 配置；`persist.img` 的 `/rfs/apq/gnss` 为空目录，`/rfs/msm/{mpss,adsp,slpi,cdsp}` 只有少量 rfs 配置；提示 stock 的 GNSS 能力依赖 modem 镜像 + mcfg/qdsp6m 数据库，而非独立 GNSS 固件。
- 跨槽风险仍在：`device-info.txt` 记录 `slot=_b`、`stock-firmware.sha256` 对 slot B；若干启动路径从 slot A 启动时 modem 分区为 `modem_a`（`notes/wireless.md §3.1`），若真机 GNSS/基带异常，先核对 `stock-firmware` 日志与槽位固件哈希是否一致。

### 5.2 用户态与 gap

- `dmail 2026.12.20.r54-1` 已装，文件包含 `etc/geoclue/conf.d/90-dmail.conf`、`91-dmail-wifi.conf`（指向 `/run/dmail/geoclue-wifi.conf` 的符号链接）、`usr/bin/dmail`/`dmailctl`、`dmail.service`、`tail-units/dmail`；`curl 8.24.0` 与 `ca-certificates` 已在 rootfs（dmail 下载 XTRA 所需）。
- `services/modem/dmail/DESIGN.md:443-594` 与 `src/location.rs:1-260`、`src/daemon.rs:2402-2467`：
  - dmail 通过 `/dev/qrtr` 上的 QMI LOC（service 16）注册 `REGISTER_EVENTS`（`CLIENT_TYPES` 顺序：framework type 1 + `"MHAL"` → privileged type 3 → framework type 1 无 id；只在 `InvalidArgument` 时换下一个），然后 `set_standalone`、注入时间、`start`；`start_gnss` 先 `set_engine_lock(LOCK_NONE)`，最后失败时 `lock_gnss`。
  - 上游 `location.rs` 注释记录：OnePlus 15（SM8850）可注册 privileged client，但 LOC session 被 modem 以 **GeneralError** 拒绝（2026-12-07 测试）；`HARDWARE_ADAPTATION.md:274,308` 据此标 GNSS ❌。
  - 但 `phonewave-main/FEATURES.md:665`（2026-12-13 devices-1）写 infiniti GNSS 为 partial：“Works through dmail on the board kernel; waits for linux-perpetua #144 and the phone's modem PR”。**两者存在状态差异**：可能在 board kernel 与 mainline 的 modem/固件启动路径、slot/固件版本或 dmail 版本不同；离线无法判定，需真机对比 board kernel vs 当前 mainline 的 dmail/modem 日志。不要仅凭 `FEATURES.md` 宣称 mainline 可用，也不要仅凭注释认定硬件不支持。
- **明确缺失的 rootfs 用户态：`geoclue` 包/组/服务**：
  - `pkgs.txt` 无 `geoclue`、`gpsd`、`ModemManager`、`libqmi`；`/etc/group` 无 `geoclue` 组（只有 audio/input/dmail 等）；`/usr/lib/systemd/system` 无 `geoclue.service`。
  - 但 rootfs 已有 `denial 0.7.6-1` 提供的 `/usr/bin/denial-portal` 与 `/etc/geoclue/conf.d/90-denial.conf`（whitelist `denial-portal`），dmail 的 `90-dmail.conf` 配置 `[network-nmea] enable=true; nmea-socket=/run/dmail/nmea.sock`，`weatherd` 的 `src/geoclue.rs` 通过 `org.freedesktop.GeoClue2` 取城市级位置。`services/modem/dmail/src/nmea.rs:25,60` 仅当 `geoclue` 组存在时才创建 NMEA socket，`src/geoclue.rs:71` 会 `restart geoclue.service`。
  - 因此当前镜像即使 modem LOC 可用：dmail `Location1` D-Bus 能用（若 session 成功），但 **GeoClue 不存在 → dmail NMEA socket 不创建、weatherd 定位失败、应用无法通过 GeoClue/denial-portal 获得定位**。
- 0036 补丁 `patches/0036-phonewave-geoclue-location.patch` 在 `image/packages/base` 加入 `geoclue`（同时让 GeoClue 包的 sysusers 创建 `geoclue` 组/用户）；已验证 `git apply --check` 可通过 phonewave-main HEAD `8b505d8` 与上游父提交 `a111eae5a` 的 `image/packages/base`。真机需确认 `pacman -Q geoclue`、`getent group geoclue`、`systemctl status geoclue`。

### 5.3 真机诊断计划（硬件项）

1. 先确认 modem/remoteproc 状态与 QRTR LOC 服务：
   ```sh
   cat /sys/class/remoteproc/remoteproc*/name /sys/class/remoteproc/remoteproc*/state
   dmesg | grep -iE 'remoteproc|mpss|qrtr|qmi|modem|GLINK|dmail|gnss'
   ls -l /dev/qrtr* /run/dmail /var/lib/dmail 2>/dev/null
   journalctl -u dmail -b --no-pager | tail -80
   dmailctl location raw        # 若 dmailctl 支持；观察 LOC session 错误码/客户端类型
   ```
2. 若 mainline 报 `GeneralError`：对比 board kernel（`FEATURES.md` 记录可用）与 mainline 的同一 `dmailctl location`、modem 版本/slot、`stock-firmware` 日志；采集 QMI LOC `REGISTER_EVENTS`/`SET_ENGINE_LOCK`/`SET_OPERATION_MODE`/`START` 的原始请求/响应 status/TLV（当前 `start` 用 `loc.call`，可加临时日志/抓包）。检查 `modem-setup` 的 `rmtfs`/`tqftpserv`/`modemst1/2/fsg/fsc` 状态，以及 modem `feature_map`/IMEI 是否写入。
3. 代码侧候选（**未写入 0036，需真机协议证据后再定**）：
   - 在 `location.rs` 增加按 `GeneralError` 的 START 回退矩阵：不同 client type（含类型 2/4 等，先用真实 modem 响应确认合法值）、最小 START TLV（去掉 `set_standalone`、`INTERMEDIATE_OFF`/不同 accuracy/interval）、以及显式校验 `SET_ENGINE_LOCK` 返回后再注册；保留原始状态码日志。
   - 若 board kernel 成功而 mainline 失败，优先对比 mainline 与 stock 的 modem 启动/DT 差异（PDC、regulator、slot 固件、QRTR/IPA），不要先改 dmail 的 QMI 编码。
4. XTRA/粗定位（成功后验证）：
   ```sh
   dmailctl xtra
   ls -l /var/lib/dmail/xtra.bin
   # GeoClue 安装后：
   systemctl status geoclue
   ls -l /run/dmail/nmea.sock   # 需要 geoclue 组
   ```
   Wi-Fi 定位默认关闭（`90-dmail.conf` `[wifi] enable=false`），需 `Location1.SetWifiLocation(true)` 且网络可用；无粗定位时冷启动可能数分钟。

## 6. 传感器 / 环境光 / HBM 与功耗模式

### 6.1 离线证据

- rootfs：`steinerd 2026.12.20.r28-1`、`hexagonrpcd 0.5.0.r16-2`、`denial-app-sensors 2026.12.20.r204-1`；`phone.conf` `sensors=adsp`；无 `iio-sensor-proxy`。`devices/infiniti/README.md:112-120` 记录：lsm6dsv 加速度/陀螺仪、ak09919 磁力计、tcs3760 距离/屏下颜色传感器在 ADSP；`stock-sensors` 从 `vendor`/`odm`（erofs）和 `persist` 取配置；core 没有 `ambient_light`，steinerd 从 `wise_rgb` 取照度，而 `wise_rgb` 只在屏幕点亮时报告。
- persist（只读检查）：
  - `/sensors/sensors_list.txt`：包含 `accel, gyro, mag, ... proximity, wise_rgb, lux_aod, ambient_light_rear, rgb_rear, flicker_rear, spectral_rear` 等。
  - `/sensors/registry/registry`（36,864 B）含 `alsps_hw_tcs3760.*`（`hw_cfg`、`algo_para_0/1`、`reg`）、`alsps_platform.{als,prox,cct}.fac_cal`、`default_sensors.ambient_light`（attr_0 id=16 val=1）、`devinfo.{als,ps,rgb}.cal_path`；`/hlos_rfs/shared/sensors/{config,sns_reg_config}` 存在；`/persist/data/...` 另有相机/指纹标定，不属于本任务。
  - `notes/hardware.md:269` 已确认 persist registry 适用，不需要 `hexagonrpcd/registry.conf`。
- steinerd 源码（`services/sensors/steinerd/src/daemon.rs`）：
  - `Source::Light` 的 `data_type = "ambient_light"`；`Kind::Light` 的回退顺序是 `[Source::Light, Source::WiseRgb, Source::Color]`；`WiseRgb` 从测量数组索引 9 取 lux（`WISE_RGB_LUX=9`）；`Color` 取第一个 float。没有 `lux_aod` / `ambient_light_rear` 的 Source/解析。
  - 上游 `REMINDERS.md:136-141` 对 12R 也记录：“sensor core offers no standard ambient_light: front tcs3720 reports `wise_rgb` (colour temp and channel counts), rear stk37600 `ambient_light_rear`; stock Android turns them into lux in closed code, compensating for panel light with kernel `oplus_ssc_interact` brightness”。infiniti 的情况与之一致：有 `ambient_light_rear` 和 `lux_aod` 候选，但 steinerd 目前不查询它们。
- HBM / 显示功耗模式：
  - stock `dtbo_0.dts`（`sensor_fb`/`ssc_interactive` 节点，约 3569–3616 行）：
    `oplus,sensor-feedback`（`master-id=3`、`smem-id=0x260`）；`ssc_interactive { sup-power-fb; sup-hbm-mode = <0x01>; need_lb_algo = <0x01>; receive_screenshot_info = <0x01>; report_blank_mode = <0x01>; primary_lb_brl_info {...}; }`；`oplus_sensor`/`cctsensor@0` 引用 `mdss_dsi_panel_AD296...`/`AA601...`。说明 stock 让 ADSP sensor core 参与 HBM/显示亮度/空白状态反馈（含传感器亮度补偿），stock 的 `hbm`/`max_brightness` 等 sysfs 可见（`notes/hardware.md:521` 等）。
  - mainline `linux-perpetua-v74` 的 AD296 驱动（`drivers/gpu/drm/panel/panel-oneplus-infiniti-aa601.c`）：有 `hbm` sysfs（`hbm_store`/`oneplus_ad296_set_hbm`，`51 10 ed`/`51 0f fe`，`max_brightness=4094`），HBM 时冻结背光更新，退出恢复当前亮度；有 `ambient_low_power`/AOD 低功耗状态机和 `hbm` 在进入 AOD 时清零；没有 `oplus_ssc_interact`/`sensor_fb` 节点/驱动，也没有自动 HBM 与 steinerd 亮度联动。`notes/display.md:78-90,291-310` 记录 PWM mode2、big-DC、loading-effect/UIR 部分、真实 gamma 校准数据缺失，AD296 `hbm`/AOD 未真机验证。

### 6.2 离线候选与缺口

1. **环境光（可做候选，payload 待真机确认）**：在 `steinerd` 增加 `lux_aod`（和/或 `ambient_light_rear`）Source，data_type 使用对应字符串，测量第一个 float 按 `Reading::Lux` 处理；把 `Kind::Light` 的回退顺序改为 `[Light, LuxAod, AmbientLightRear, WiseRgb, Color]`，并让 `has_light`/`stand-in` 逻辑把新 Source 纳入。候选代码未写入 0036：需要用 `steinerctl list`/`steinerctl raw` 确认 PLK110 上该 sensor 的实际 data type、payload 字段和亮度标定（stock 在闭源里用面板亮度补偿，mainline 直接取 lux 可能有偏差）。
2. **HBM/自动亮度联动（需真机/显示联调）**：若要实现 stock 式自动 HBM，需新增 userspace/内核桥接（从 steinerd lux → 面板驱动 `hbm` sysfs，或新增面板 `ambient_hbm` 属性），并处理 HBM（`0x51 10 ed`）高于 `max_brightness=4094` 与合成器背光更新的竞争；stock `ssc_interactive` 的 `sup-hbm-mode`/`report_blank_mode` 语义没有公开文档，离线不做猜测实现。
3. **HBM/PWM/DC/gamma 未完成项**：PWM mode2、big-DC、完整 gamma 校准数据（AD296 每面板/亮度）仍缺（`notes/display.md`），需从原厂面板 DDIC/校准数据或真机测量取得；`ambient_low_power`/AOD/HBM 的 sysfs 行为需参照 `notes/display.md` 真机清单验证。

## 7. 0036 补丁与后续候选

- **已交付**：`Project/PLK110-denial/patches/0036-phonewave-geoclue-location.patch`
  - 内容：`image/packages/base` 在 `polkit`/`upower` 后增加 `geoclue` 及注释（3 行新增）。
  - 目标基线：`phonewave-main` HEAD `8b505d8`（上游 `a111eae5a` + 候选补丁）；已用 `git apply --check` 验证对 HEAD 与父提交的 `image/packages/base` 均通过（离线静态验证；未编译镜像/未真机）。
  - 原因：dmail 已装 GeoClue 配置并依赖 `geoclue` 组创建 `/run/dmail/nmea.sock`，`denial` 包提供 `denial-portal` agent 配置，weatherd 调用 GeoClue2；2026.12.20 rootfs 缺少 `geoclue` 包/组/服务。补丁需要在 image 构建环境确认 Arch Linux ARM 的 `geoclue` 包名/版本可用后重建镜像。
- **后续候选（未提交为补丁文件，待真机证据）**：
  1. `steinerd`：增加 `lux_aod`/`ambient_light_rear` 环境光回退（§6.2），并补相应单元测试（当前 `daemon.rs` 已有 light/stand-in 测试可扩展）。
  2. `devices/infiniti/boot/build-boot.sh`：真机读到 `board_id`/`chip_id` 后，从 vault 选择 `bdwlan.eXX` 并从 `brhbtnv20.b3e`/`bXX` 选择 NVM；可改为生成 `board-2.bin`（`tools/lib/ath11k-board2`）或显式 `board.bin` 替换，并记录 hash；不要猜值。
  3. `linux-perpetua-v74` DTS：若真机扫描缺少 5180–5320 MHz，在 `wifi@0` 加 `qcom,no-dbs` 候选补丁；若 AP/休眠异常，再评估 stock `wcn7860` 的 PDC mode vote / `wcn786x` 属性迁移。
  4. `dmail`：只在取得 OnePlus 15 QMI LOC 原始响应后，增加 client type / START TLV 回退或对比 board kernel/modem 启动差异；不在没有证据时改协议常量。
  5. 热点：如需把 `nftables` 显式加入 base（当前镜像由依赖安装），以及核对 `iptables-nft` 包名/NetworkManager 实际后端，可在 0028 上单独小补丁。

## 8. 硬件专属未知项（离线无法关闭）

- WCN7860 真机 `qmi-chip-id` / `qmi-board-id` / PCI subsystem ID，以及 72 个 `bdwlan.eXX` 中对应 PLK110 的正确板型 BDF；`board-2.bin` 是否优于 `board.bin`；是否需要 `qcom,no-dbs`。
- WCN7860 BT 控制器的 board id / 正确 `brhbtnv20.bXX` 及是否需要 `brhperifw20.*` / `pad4_peri_*`；实际接收灵敏度与耳机/设备连接稳定性。
- 各蓝牙 codec（SBC-XQ/AAC/aptX/aptX HD/aptX LL/LDAC/mSBC/LC3）耳机端实际协商、延迟与稳定性；aptX Adaptive/LHDC 需要新的编解码来源（当前无）。
- 热点 AP/DFS/CAC/AP+STA、6 GHz/320 MHz/MLO 与 Wi-Fi 7 路由器实际互通（需要真机与路由器）。
- OnePlus 15 主线上 modem QMI LOC `GeneralError` 的根因、board kernel 与 mainline 差异、GeoClue 安装后的 NMEA socket/定位精度、XTRA/冷启动时间与 Wi-Fi 定位。
- `lux_aod`/`ambient_light_rear` 的 payload/亮度标定、自动 HBM 与 PWM mode2/big-DC/真实 gamma 校准数据。
- slot A/B 固件跨槽一致性（`stock-firmware.sha256` 当前与 slot B 对齐，启动槽需真机核对）。

## 9. 离线验证与清理记录

- 只读检查：`simg2img` + `debugfs`（rootfs 包清单、插件/配置/文件）；`7z`（modem/bluetooth 分区 FAT 文件与 hash）；Python 解析 DTBO 8 个条目并用 `dtc` 反编译；`strings`/`cmp`/`xxd` 检查 NVM/BDF；读取 WSL `phonewave-main`/`linux-perpetua-v74` 源码与配置。
- 0036 补丁：`git apply --check` 在临时目录对 `phonewave-main` HEAD 与父提交的 `image/packages/base` 均 rc=0。
- 未做：整内核/phonewave/镜像构建、`cargo test`（steinerd/dmail）、m4/alsatplg、真机命令与刷机；未 touch `device-backup`/`persist`/共享 WSL 源码树。
- 临时目录：WSL `/tmp/wt62`（含 `userdata.raw`、解包的 `modemx`/`btx`/`paclocal`/`wp`/`pw`、`pwpatch` 等）与本机 `$TMPDIR/wt62` 结束后删除；未在家目录根下创建输出文件。

## 10. 后续动作清单

1. 应用 0036 到 phonewave 并重建/更新 rootfs（确认 `geoclue` 包安装、`geoclue` 组创建、`systemctl status geoclue`）；确认 dmail `/run/dmail/nmea.sock` 出现。
2. 真机首次启动采集 §3.3 的 `lspci`/`dmesg`（`chip_id`/`board_id`/subsystem）、BT NVM 版本与 RSSI；据此决定 `bdwlan.eXX`/`brhbtnv20.bXX`/board-2.bin 候选 patch。
3. 真机验证热点（先安装/重打 `dnsmasq`，检查 `nft`/`iptables-nft` 后端）与 Wi-Fi 7/AP/DFS/AP+STA；缺 5 GHz 低段时再试 `qcom,no-dbs`。
4. 真机运行 dmail LOC 诊断与 board kernel 对比；先定位 `GeneralError` 根因，再决定 `dmail` 协议或 modem/DT 补丁；成功后测 GeoClue NMEA/XTRA/Wi-Fi 定位。
5. 真机用 `steinerctl list/raw` 验证 `lux_aod`/`ambient_light_rear`，再提交 steinerd 环境光回退候选补丁；按 `notes/display.md` 清单验证 HBM/AOD/低功耗并确认是否需要自动 HBM/PWM/gamma 工作。
