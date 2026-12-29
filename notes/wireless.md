# 无线适配审计：Wi-Fi / 蓝牙 / NFC（WCN7860 + SN220T）

最后更新：2026-12-29（补充 v7.4 基线说明；原审计日期 2026-12-25）

> **基线说明（2026-12-29）**：本文原始审计基于 v7.3 期 `linux-perpetua`（HEAD `e82798fd6`）与本地 `7.3.10` 发布产物；当前内核基线为 `perpetua/v7.4`（kernel `7.4.0`，见 [`v74.md`](v74.md) Part 1，其中还包含 WCN7860/hci_qca 上游修复）。文中 `releases/local-infiniti/.../7.3.10/` 等路径为历史发布产物证据。

> 本文件合并原 `notes/wireless.md`（Wi-Fi/蓝牙/NFC 审计）与 `notes/wifi-hotspot.md`（Wi-Fi 热点补丁 `0028` 离线验证，见 Part 2；原文件内容完整保留）。

适用范围：OnePlus 15（PLK110 / infiniti，SM8850 / kaanapali），mainline linux-perpetua + phonewave boot tail。

审计输入（只读）：`linux-perpetua`（HEAD `e82798fd6`）、`phonewave`（HEAD `eb8a16e`）、`vault/infiniti`、`device-backup/backup/{modem,bluetooth}_{a,b}.img`、`device-backup/backup/dtbo_{a,b}.img`、`inspect/vendor_boot_b/dtb`（stock Canoe 基础 DT）。stock DTBO 用 `dtc -I dtb -O dts` 在临时目录反编译检查，未改动任何共享目录。

## 1. 结论摘要

| 能力 | 当前状态 | 说明 |
| --- | --- | --- |
| Wi-Fi（WCN7860 / ath12k） | 🟡 配置基本齐全（PDC 已合入，待真机） | PCIe0、PMU 供电、固件/board/regdb、模块与 udev 别名齐备；`wcn7860-pmu` 的 stock `qcom,pdc_init_table`（S2J1）已由 `patches/0017a-wcn7860-pmu-pdc.patch` 补上并合入本地内核分支（HEAD `55c180ba5`）；`board-2.bin` 缺失但会回退 `board.bin` |
| 蓝牙（WCN7860 / hci_qca） | 🟡 已核实 mainline `&uart18` 正确；`0017b` 不应应用 | 2026-12-25 在运行中的 stock Android 只读核实：Bluetooth HAL（`android.hardware.bluetooth@aidl-service-qti`）打开 fd → `/dev/ttyHS0` → `1994000.qcom,qup_uart`（SE18 / `uart18`）；`/dev/ttyHS3`（`1a84000`）为 root-only 且未被蓝牙进程持有。因此 stock Android 实际 HCI 端口是 SE18，与上游 `c147fba272` 及 FEATURES.md 的真机工作记录一致；`patches/0017b` 的 UART 迁移不应应用（PDC 修复 `0017a` 已独立合入） |
| NFC（NXP SN220T） | 🟡 内核/用户态就绪，未在当前 mainline 镜像真机复核 | stock 为 SN220T（`qcom,sn-nci`，i2c21 `0x28`）；mainline 用 `nxp,nxp-nci-i2c`，GPIO 34/35/75 与 i2c21 400 kHz 对齐；`NFC_NXP_NCI_I2C=m`、neard 包与 udev 规则都在镜像里 |
| 固件打包 | 🟡 可用但有来源/校准风险 | tail 的 Wi-Fi/BT 文件来自 slot B；`board.bin` 为通用 `bdwlan.elf`，非按 board id 的 `bdwlan.eXX`；BT NVM 用通用 `brhbtnv20.bin`，非 `brhbtnv20.b<id>` |

本轮改动（原合并补丁 `patches/0017-wireless.patch` 已拆分为两个独立补丁并删除）：

- `patches/0017a-wcn7860-pmu-pdc.patch`（仅 PDC 修复，已合入本地内核分支；格式对齐 `e82798fd6`，Signed-off-by: AskaEth <i@yeij.top>）：
  1. `arch/arm64/boot/dts/qcom/kaanapali-oneplus-infiniti.dts`：`wcn7860-pmu` 增加 `qcom,qmp = <&aoss_qmp>` 与 4 条 `qcom,aoss-pdc-config`（S2J1）。
- `patches/rejected/0017b-wireless-bt-uart.patch`（**已否决，不应用**：2026-12-25 Android 运行时核实蓝牙走 SE18/`uart18`，见 §7；仅蓝牙 UART 迁移；格式对齐 `e82798fd6`，Signed-off-by: AskaEth <i@yeij.top>）：
  1. `arch/arm64/boot/dts/qcom/kaanapali.dtsi`：新增 `uart20: serial@1a84000`（SE20，`qcom,geni-uart`）与 `qup_uart20_default` pinctrl（GPIO 30/31，`qup4_se1`）；
  2. `arch/arm64/boot/dts/qcom/kaanapali-oneplus-infiniti.dts`：`serial1` 别名与蓝牙节点从 `uart18` 改到 `uart20`。
- 未改 `devices/infiniti/kernel.config`：所需配置项均已在最终 `.config` 中（见 §2.4）。

校验：两个补丁各自 `git apply --check` 到 `e82798fd6` 通过，并验证了 `0017a`+`0017b`、`0017b`+`0017a` 两种顺序均可应用；`checkpatch.pl --no-tree` 两者均 0 errors / 0 warnings；用 `cpp` + `dtc` 在临时目录编译打完补丁（等价于两者合并内容）的 `kaanapali-oneplus-infiniti.dts` 成功（`rc=0`，仅有仓库原有的 dtc warnings）；未做整内核构建。

## 2. 证据

### 2.1 Wi-Fi（WCN7860 / ath12k，PCIe）

- 驱动匹配与固件路径：
  - `drivers/net/wireless/ath/ath12k/wifi7/pci.c:22,38,160-172`：`WCN7860_DEVICE_ID 0x110e` → `ATH12K_HW_WCN7860_HW20`。
  - `drivers/net/wireless/ath/ath12k/wifi7/hw.c:717-725`：`"wcn7860 hw2.0"`，`.fw.dir = "WCN7860/hw2.0"`，`download_aux_ucode = true`。
  - `drivers/net/wireless/ath/ath12k/hw.h:91,94-101`：`ATH12K_FW_DIR="ath12k"`，`board-2.bin`、`amss.bin`、`m3.bin`、`qdss.cfg`、`aux_ucode.bin`、`regdb.bin`。
  - `drivers/net/wireless/ath/ath12k/core.h:1357-1370`：路径默认 `ath12k/WCN7860/hw2.0/<file>`；**注意**若 wifi 节点写了 `firmware-name`，非 board 文件会多拼一层目录，当前 `wifi@0` 无此属性（正确）。
  - 请求点：`mhi.c:238`（amss）、`qmi.c:3213`（regdb）、`qmi.c:3317`（m3）、`qmi.c:3447`（aux）、`qmi.c:3553`（qdss）。
  - board 选择：`core.c:621-690` 先按 board 名找 `board-2.bin`，失败再回退 `board.bin`（`core.c:674`）。tail 只有 `board.bin`，所以走 API1 回退，**能启动**；debug 日志会看到 `board-2.bin` 查找失败。
- 设备树现状（`kaanapali-oneplus-infiniti.dts`）：
  - `wcn7860-pmu`：206-283（`compatible="qcom,wcn7860-pmu"`，`bt-enable-gpios` PMH0104 GPIO5、`wlan-enable-gpios` TLMM GPIO16，6 路 PMU 输入 `vddio/vddio1p2/vddaon/vdddig/vddrfa1p2/vddrfa1p8`，`clocks = RPMH_RF_CLK1`，10 路 LDO（`ldo0`..`ldo9`：Wi-Fi 用 9 路，BT 用 `ldo4` `vreg_pmu_btcmx_0p85`））；
  - `&pcie0` 1881-1887、`&pcie0_phy` 1889-1893、`&pcie_port0` 1895-1919（`wake-gpios` GPIO104、`reset-gpios` GPIO102；`wifi@0` `compatible = "pci17cb,110e"` + 9 路 PMU LDO supply）；
  - pinctrl：`pcie0_default_state`（1928 起：PERST GPIO102、CLKREQ GPIO103 `pcie0_clk_req_n`、WAKE GPIO104）、`sw_ctrl_default`（GPIO18 `wcn_sw_ctrl`）、`sw_ctrl_wl_cx_default`（GPIO19 `wcn_sw`）、`wlan_en`（GPIO16）、`wlan_host_sol_default`（GPIO204）。
- 与 stock 对比：
  - `device-backup/backup/dtbo_b.img` 反编译的 overlay 中含 `wcn786x`/`cnss-peach`；stock `wcn786x` 有 `qcom,pdc_init_table = "S2J1.m enable/1; S2J1.v enable/1; S2J1.v upval/876; S2J1.v dwnval/876"`，`cnss-peach` 有 `qcom,vreg_pdc_map = "S1J1 bb, S2J1 rf, S7F0 rf, S8F0 rf"`。mainline `wcn7860-pmu` 完全缺少 `qcom,qmp`/`qcom,aoss-pdc-config`。
  - 驱动侧：`drivers/power/sequencing/pwrseq-qcom-wcn.c:490-520` 在 PMU probe 时按 `qcom,aoss-pdc-config` 每项发一条 QMP（需要 `qcom,qmp`），`pwrseq_wcn7860_vregs` 在 418-434 行，`compatible = "qcom,wcn7860-pmu"` 在 644 行；无该属性时不发任何 PDC 消息。`kaanapali-nubia-nx809j.dts:490-498` 与 `sm8750-oneplus-erhai.dts:510-517` 已按 stock 写了同类配置；`&aoss_qmp` 标签在 `kaanapali.dtsi:5147`。
  - stock PCIe 基础 DT（`inspect/vendor_boot_b/dtb.dts` 中 pcie@1c00000）：`perst-gpio = GPIO102`、`wake-gpio = GPIO104`，与 mainline `pcie_port0` 一致；pinctrl 中 PERST stock 为 `bias-pull-down`，mainline 为 `bias-disable`（输出脚，无功能影响，仅记录）。
  - stock pcie 节点带 `qcom,drv-name = "cesta"`（见 `inspect/vendor_boot_b/dtb.dts:20950`，CESTA/PCIe DRV 链路保持）；mainline 驱动以 `qcom,drv-supported` 开关（`pcie-qcom.c:2347`），infiniti 未设置，故 `ath12k/pci.c:1560` 得到 `suspend_drops_link = true`，`wow.c:1035` 关闭 wiphy WoWLAN；这种“无 DRV 的 DT 主机”按设计走 D3cold，`/usr/lib/NetworkManager/conf.d/70-phone-wowlan.conf` 的 `wake-on-wlan=4` 对 infiniti 不生效（不报错）。
  - stock 有 `qcom,pdc_mode_vote_table`（L3K1 低功耗模式投票）与 `wlan-dev-sol-gpio`(GPIO205)、`qcom,bt-fmd-clk-gpio` 等；mainline 无对应实现，本轮只补可对齐的 S2J1 初始化表。
- 固件（vault `firmware/tail/ath12k/WCN7860/hw2.0/`，均与 slot B 的 `modem_b` `image/peach/` 对应）：

| 文件 | 大小 | sha256 | stock 来源（slot B） |
| --- | --- | --- | --- |
| `amss.bin` | 7475264 | `7060066b...c117` | `image/peach/amss20.bin` |
| `aux_ucode.bin` | 61440 | `5193d4ac...c913d` | `image/peach/aux_ucode20.elf` |
| `m3.bin` | 290816 | `8198f008...8878` | `image/peach/phy_ucode20.elf` |
| `board.bin` | 125420 | `b51db683...37b74` | `image/peach/bdwlan.elf`（两槽相同） |
| `qdss.cfg` | 6245 | `4683d868...cbb` | `image/peach/qdss_trace_config_v2.cfg` |
| `regdb.bin` | 24278 | `5d115d78...fe14` | `image/peach/regdb.bin`（两槽相同） |

  - 与 slot A 的 `modem_a` 对比：amss/aux/m3 哈希不同（slot A `amss20.bin` `da656a1a...`、`aux_ucode.elf` `8f658451...`、`phy_ucode20.elf` `871a9918...`），说明 tail 的 Wi-Fi 固件取自 slot B。
  - stock `image/peach/` 还有按板型命名的 `bdwlan.e01..e49`（多数 125420 字节，内容各不相同）与 `bdwlan.elf`；tail 只用通用 `bdwlan.elf`。`board-2.bin` 未打包，驱动回退 API1 后使用该通用 BDF，射频参数是否为 PLK110 本机校准值未知（见 §6）。
- 配置/自动加载（历史发布产物 `build-infiniti/.config` 与 `releases/local-infiniti/daily/modules-root/lib/modules/7.3.10/`）：
  - `CONFIG_ATH12K=m`、`CONFIG_ATH_REG_DYNAMIC_USER_REG_HINTS=y`、`CONFIG_CFG80211=m`、`CONFIG_MAC80211=m`、`CONFIG_ATH12K_DEBUG/DEBUGFS=y`；
  - `CONFIG_POWER_SEQUENCING_QCOM_WCN=y`、`CONFIG_PCI_PWRCTRL_PWRSEQ=y`、`CONFIG_QCOM_AOSS_QMP=y`、`CONFIG_MHI_BUS=m`、`CONFIG_MHI_BUS_PCI_GENERIC=m`、`CONFIG_QRTR=y`、`CONFIG_QRTR_MHI=m`、`CONFIG_PCIEPORTBUS=y`、`CONFIG_HOTPLUG_PCI_PCIE=y`、`CONFIG_QCOM_QMI_HELPERS=y`；
  - `drivers/pci/pwrctrl/pci-pwrctrl-pwrseq.c:50,127`：匹配 `pci17cb,110e`，以 `target="wlan"` 取 pwrseq，并通过 `vddaon-supply` 与 PMU 节点配对（`pwrseq-qcom-wcn.c` 的 match）；`wifi@0` 有 `vddaon-supply`，可配对；
  - 模块别名存在：`pci:v000017CBd0000110E... ath12k_wifi7`（`modules.alias`），tail 内已有 `ath12k.ko.zst`、`ath12k_wifi7.ko.zst`；
  - `devices/infiniti/kernel.config` 已显式打开 `POWER_SEQUENCING_QCOM_WCN=y`、`PCI_PWRCTRL_PWRSEQ=y`（第 18-19 行），其余无线选项继承公共配置；无需再改 config。
  - `CONFIG_CFG80211_REQUIRE_SIGNED_REGDB=y` + `wireless-regdb` 包在 base 包列表（`image/packages/base:8`）；ath12k 自己的 `regdb.bin` 通过 QMI 下发，不经过 cfg80211 签名校验。
- 用户态：NetworkManager（`networkmanager-denial`）、`wpa_supplicant`、`iw`、`wireless-regdb` 在 base/phonewave 包中；Wi-Fi MAC 由 `radio-addr` udev 规则在接口出现时从 SoC serial 派生（`image/rootfs/usr/lib/udev/rules.d/85-phone-radio-addr.rules:4`；`services/radio/radio-addr/README.md`），DT `wifi@0` 无 `local-mac-address`，规则会生效。stock `cnss-peach` 的 `use-nv-mac`/persist `wlan_mac.bin` 不采用。

### 2.2 蓝牙（WCN7860 / hci_qca，UART）

- **DTS 与 stock 的差异（`0017b-wireless-bt-uart.patch` 包含 UART 迁移；已由 §7 的 Android 运行时核实否决，不应用）**：
  - 当前树 `kaanapali-oneplus-infiniti.dts:42` 为 `serial1 = &uart18;`，1842-1861 行为 `&uart18 { status="okay"; bluetooth { compatible="qcom,wcn7860-bt"; ... } }`；`uart18` 在 `kaanapali.dtsi:2150` 为 `serial@1994000`（QUPv3 SE18，GPIO 26/27，`qup3_se5`）。
  - stock 证据（`device-backup/backup/dtbo_b.img`，8 个条目中的蓝牙 UART 定义一致）：`fragment@78` 启用 `qcom,qup_uart@1a84000`（`qcom,msm-geni-serial-hs`，pins GPIO30 `qup4_se1_l2`/GPIO31 `qup4_se1_l3`，`qcom,wakeup-byte = 0xfd`，status ok），`fragment@80` 加 `hsuart3 = /soc/.../qcom,qup_uart@1a84000`；`fragment@75` 定义 `qupv3_se20_2uart` 的 TX/RX pinctrl；`wcn786x` 节点（fragment@82）没有 UART 引用，说明 stock 通过 hsuart3 使用 SE20。基础 DT（`inspect/vendor_boot_b/dtb.dts`）：`hsuart0` = `qup_uart@1994000`（line 25，`status = "disabled"`，line 19685），overlay 未启用 SE18；overlay 只启用 SE20。
  - 因此 mainline 把 Bluetooth 挂在 SE18 与 stock 相反。补丁 `0017b` 在 `kaanapali.dtsi` 增加 `uart20: serial@1a84000`（中断 GIC_SPI 857，时钟 `GCC_QUPV3_WRAP4_S1_CLK`，interconnect 同 i2c20，`qup_uart20_default` pinctrl GPIO30/31 `qup4_se1`，`bias-pull-up`），infiniti 改为 `&uart20` 并同步 `serial1 = &uart20`。
  - 注：上游 commit `c147fba272`（PR #100，2026-12-12，早于 2026-12-13 的 `devices-1` 运行）正是把 Bluetooth 放在 `&uart18`；其提交信息说明在 OnePlus 15 真机测试时控制器可启动并扫描到周边设备，`FEATURES.md:655` 也记录 2026-12-13 `devices-1`（probe）蓝牙工作。因此，`0017b` 按 stock `dtbo_b` 切换 UART 与已有真机工作记录直接冲突，不能仅凭 stock DT 断言当前 DT 的 UART 是错的。`0017b` 内容结构本身正确（见 §4.2），但 §7 的 Android 运行时证据已确认实际 HCI 端口为 SE18/`uart18`，所以该补丁已否决、不应用。PDC 修复已拆分为 `0017a`（与 UART 无关，已合入本地内核分支）。
- 驱动与固件命名：
  - `hci_qca.c:3269` 匹配 `qcom,wcn7860-bt`；`qca_soc_data_wcn7860` 2597-2609；serdev probe 读取 `firmware-name` 字符串数组到 `firmware_name[2]`（2861-2862），`qca_get_firmware_name` 取 `[0]`（322-329）、`qca_get_rampatch_name` 取 `[1]`（333-338）。
  - `btqca.c:906-912`：NVM 名为 `qca/<firmware-name[0]>`，带扩展名时直接使用；rampatch 为 `qca/<firmware-name[1]>`（`btqca.c:814-817`），且因给了 rampatch_name，`config.type` 保持 `TLV_TYPE_PATCH`（若不给会走 WCN7860 默认 `qca/gngbtfw%02x.mbn` ELF，`btqca.c:860-866`；NVM 默认 `gngbtnv`，963 行）。
  - DT `firmware-name = "brhbtnv20.bin", "brhbtfw20.tlv"`（infiniti 1850 行）顺序正确：[0]=NVM，[1]=Brahma TLV patch。
  - 电源：`wcn7860-pmu` 的 LDO supply 挂在蓝牙节点（1853-1859 行），`hci_qca.c:2923-2938` 无 `enable-gpios` 时走 `devm_pwrseq_get(..., "bluetooth")`，由 `pwrseq-qcom-wcn` 按 `vddaon-supply` 匹配 PMU 节点并上电（`bt-enable` GPIO5 由 PMU 驱动控制）；`max-speed = 3200000`。
  - 地址：DT 无 `local-bd-address`，一加 bootloader 不传地址；`radio-addr` 服务（`radio-addr-bluetooth.service`，`image/rootfs/usr/lib/systemd/system-preset/50-phonewave.preset:27`）在 `bluetooth.target` 中通过 mgmt socket 给未配置控制器写入由 SoC serial 派生的地址，符合镜像设计。
- 固件（vault `firmware/tail/qca/`，来自 slot B `bluetooth_b.img`）：

| 文件 | 大小 | sha256 | stock（slot B） |
| --- | --- | --- | --- |
| `brhbtfw20.tlv` | 288980 | `d18609dd...3af3e` | `image/brhbtfw20.tlv`（`BTFW.BRAHMA.2.0.1-00204-PATCHZ-1.123656.19_DEF`） |
| `brhbtnv20.bin` | 13857 | `1feaeecc...5721ac` | `image/brhbtnv20.bin`（通用 NVM） |

  - stock `bluetooth` 分区还有 `brhperifw20.tlv/mbn`、`brhperinv20.bin`、`brhbcscal20.bin`、以及按板型命名的 `brhbtnv20.b2e/b3e/b34..b47`（slot B：`brhbtnv20.b2e`/`b3e` 与通用 `brhbtnv20.bin` 均为 13857 字节，`b34`..`b47` 为 13965 字节，另有 `brhbtnv20_eu/in/na.bin` 13857 字节）。通用 `brhbtnv20.bin` 在 slot A 是 14521 字节、slot B 是 13857 字节，内容不同。
  - 参考：`phonewave/devices/pudding/README.md:143-145` 记载同 WCN7860 的 Xiaomi 设备若用通用 `brhbtnv20.bin` 接收灵敏度差约 50 dB，必须用 `brhbtnv20.b3e`；`iceland/README.md:126` 也说明 Pad 4 的 Peri 补丁/NVM 来自 `qca/pad4/` 并用内核参数开启。本机的 board id 未确认；见 §6。
  - Peri：`linux-perpetua/drivers/bluetooth/hci_qca.c:47-53,1440-1502,1647-1693,2393-2408` 有 `pad4_peri_probe` / `pad4_peri_load_fw` 模块参数，`btqca.c:17-19` 有 `pad4_factory_nvm`；infiniti 的 bootargs 未开启这些参数，tail 也没有 `brhperifw20.*`，对 OnePlus 15 是否需要未验证。
- 配置：`CONFIG_BT=m`、`CONFIG_BT_HCIUART=m`、`CONFIG_BT_HCIUART_SERDEV=y`、`CONFIG_BT_HCIUART_QCA=y`（编入 `hci_uart.ko`）、`CONFIG_BT_QCA=m`（`btqca.ko`）、`CONFIG_BT_HCIUART_H4=y`、`CONFIG_RFKILL=m`、`CONFIG_SERIAL_DEV_BUS=y`、`CONFIG_SERIAL_DEV_CTRL_TTYPORT=y`；tail 中 `hci_uart.ko.zst`/`btqca.ko.zst`/`bluetooth.ko.zst` 均在；`modules.alias` 有 `of:N*T*Cqcom,wcn7860-bt hci_uart`，udev 可自动加载。

### 2.3 NFC（NXP SN220T）

- stock 证据（`device-backup/backup/dtbo_b.img`）：`nfc_chipset { compatible="oplus-nfc-chipset"; chipset-24831 = "SN220T"; }`；`fragment@38`（目标 i2c21）`nq@28 { compatible="qcom,sn-nci"; reg=<0x28>; qcom,sn-irq=GPIO75; qcom,sn-ven=GPIO34; qcom,sn-clkreq=GPIO35; nxp,sn-vbat=GPIO174; nvmem-cells=<&nfc_bob1_cell>; pinctrl nfc_active/suspend }`，`qcom,clk-freq-out = 0x61a80`（400 kHz）。
- mainline：`kaanapali-oneplus-infiniti.dts:1555` `&i2c21`（clock-frequency 400000）、1560-1572 `nfc@28 { compatible = "nxp,nxp-nci-i2c"; reg = <0x28>; interrupts-extended = <&tlmm 75 IRQ_TYPE_LEVEL_HIGH>, <&tlmm 35 IRQ_TYPE_EDGE_BOTH>; interrupt-names = "irq","clkreq"; enable-gpios = <&tlmm 34 GPIO_ACTIVE_HIGH>; pinctrl-0 = <&nfc_default>; }`，`nfc_default` 在 2214 行（GPIO75 pull-down、GPIO34/35 bias-disable）。
- 绑定与驱动匹配：`Documentation/devicetree/bindings/net/nfc/nxp,nci.yaml` 要求 `compatible/enable-gpios/interrupts/reg` 且允许 `firmware-gpios`、`clkreq` 二中断；`drivers/nfc/nxp-nci/i2c.c:310-331` 取 `enable`/`firmware` GPIO并按名取 `clkreq` IRQ，`i2c.c:408` of_match 有 `nxp,nxp-nci-i2c`。当前节点无 `firmware-gpios`（可选）。
- 配置/模块：`CONFIG_NFC=m`、`CONFIG_NFC_NCI=m`、`CONFIG_NFC_NXP_NCI=m`、`CONFIG_NFC_NXP_NCI_I2C=m`、`CONFIG_I2C_QCOM_GENI=y`；tail 有 `nxp-nci.ko.zst`、`nxp-nci_i2c.ko.zst`；`modules.alias` 有 `of:N*T*Cnxp,nxp-nci-i2c nxp_nci_i2c`，自动加载可用。
- 用户态：`neard` 在每台机器的 phonewave 包列表（`image/packages/phonewave:53`）；其 recipe 安装 udev 规则 `SUBSYSTEM=="nfc", TAG+="systemd", ENV{SYSTEMD_WANTS}+="neard.service"`（`image/recipes/neard/PKGBUILD`）；`nfctool`/`nciattach` 同时安装；无需额外 systemd 服务。
- 与 stock 差异/风险：mainline 未建模 `nxp,sn-vbat`（GPIO174）与 `nfc_bob1_cell` nvmem 配置；`nxp-nci` 驱动不使用这两个属性，不需要 `qcom,sn-nci` 专有驱动。`FEATURES.md:665` 记录 2026-12-21 `devices-19` 上 SN220T 在 `nxp-nci` 正常探测、neard 自启动并读出 NFC-A 标签（linux-perpetua #153），这是目前唯一的 NFC 工作证据；当前 mainline 镜像仍需真机复核（见 §5）。tail 不带 NFC 固件；`nxp-nci` 的固件下载需用户态经 NFC netlink 触发，现有记录表明 SN220T 无需额外固件即可工作。

### 2.4 配置项核对（`build-infiniti/.config`）

- Wi-Fi：`ATH12K=m`、`ATH_REG_DYNAMIC_USER_REG_HINTS=y`、`MAC80211=m`、`CFG80211=m`、`POWER_SEQUENCING_QCOM_WCN=y`、`PCI_PWRCTRL_PWRSEQ=y`、`QCOM_AOSS_QMP=y`、`MHI_BUS=m`、`MHI_BUS_PCI_GENERIC=m`、`QRTR=y`、`QRTR_MHI=m`（均已设置）。
- 蓝牙：`BT=m`、`BT_HCIUART=m`、`BT_HCIUART_SERDEV=y`、`BT_HCIUART_QCA=y`、`BT_QCA=m`（均已设置）。
- NFC：`NFC=m`、`NFC_NCI=m`、`NFC_NXP_NCI=m`、`NFC_NXP_NCI_I2C=m`、`I2C_QCOM_GENI=y`（均已设置）。
- 结论：无需 config 改动；`0017a`/`0017b` 均仅包含 DTS，且各自可独立 `git apply --check` 到 `e82798fd6`（后续 `0017a` 已合入本地内核分支，`0017b` 已否决）。

## 3. Boot tail / phonewave 现状与建议

- `phonewave/devices/infiniti/boot/build-boot.sh:41` 打包固件：`find qcom/gen80200_* qcom/kaanapali/OnePlus/Infiniti qcom/kaanapali/oneplus/infiniti-vendor ath12k qca`，包含本审计全部 Wi-Fi/BT 文件；
- 内核 early userspace 将 `firmware_class.path` 指向 `/usr/lib/modules/$release/firmware`（`image/initramfs/init:233`），tail 内 `firmware/ath12k/...` 与 `firmware/qca/...` 路径正好被驱动找到；
- 镜像包：`image/packages/base:6-9` 含 `wpa_supplicant/iw/wireless-regdb/bluez-utils`，`image/packages/phonewave:9,53,72,75` 含 `radio-addr/neard/bluez-denial/networkmanager-denial`；
- 建议（未改 phonewave，仅记录）：
  1. **slot 一致性**：`stock-firmware.sha256` 的 7 个 `.mdt` 哈希与 `device-backup/firmware-check/`（slot B）一致；slot A 的 `firmware-check-a/` 哈希不同。`device-info.txt` 记录备份时 `slot=_b`、`build=CP2A.260605.016`；而 `devices/infiniti/README.md` 的安装步骤写的是刷 `boot_a`/`init_boot_a` 并让 slot A 保持活动。Denial 从 slot A 启动时 `stock-firmware` 挂 `modem_a`（较旧），脚本只在哈希不符时打印 `holds stock firmware other than ...; continuing`（`image/stock-firmware:189-192`），但此时 tail 的 Wi-Fi/BT 固件仍来自 slot B。建议把 tail 固件与 `stock-firmware.sha256` 对齐到实际启动槽（或记录两槽哈希/说明），避免 modem/ADSP 与 WLAN 固件跨槽混配。
  2. **Per-board Wi-Fi BDF**：若真机出现扫描/信号/速率异常，按 §2.1 从 stock `modem_b/image/peach/bdwlan.eXX` 选 PLK110 对应 board id 的 BDF 作为 `board.bin`，或用 `phonewave/tools/lib/ath11k-board2` 生成 `board-2.bin` 放进 `ath12k/WCN7860/hw2.0/`。
  3. **BT NVM 变体 & Peri**：若蓝牙接收差或初始化失败，对照 `bluetooth_b/image/brhbtnv20.bXX` 与 `brhperifw20.*` 评估替换通用 NVM / 增加 Peri 文件；参考 `devices/pudding` 与 `devices/iceland`。
- `phonewave/devices/infiniti/README.md` 的固件来源表未写明取自 slot B，建议后续在 README/notes 注明。

## 4. 已提交补丁内容（`patches/0017a-*`、`patches/rejected/0017b-*`）

两个补丁均为 format-patch 风格、针对 `e82798fd6`、Signed-off-by: AskaEth <i@yeij.top>，各自可独立 `git apply --check`；原合并补丁 `patches/0017-wireless.patch` 已删除。`0017a` 已合入本地内核分支；`0017b` 已否决、不应用（见 §7）。

### 4.1 `patches/0017a-wcn7860-pmu-pdc.patch`（已合入本地内核，仅 PDC）

- `arch/arm64/boot/dts/qcom/kaanapali-oneplus-infiniti.dts`
  - `wcn7860-pmu`：新增 `qcom,qmp = <&aoss_qmp>;` 与 4 条 `qcom,aoss-pdc-config`（S2J1.m enable/1、S2J1.v enable/1、upval/876、dwnval/876），与 stock `wcn786x.qcom,pdc_init_table` 一致（先例 `kaanapali-nubia-nx809j`、`sm8750-oneplus-erhai`）。
- 不包含 Bluetooth UART 改动。

### 4.2 `patches/rejected/0017b-wireless-bt-uart.patch`（已否决，不含 PDC）

- `arch/arm64/boot/dts/qcom/kaanapali.dtsi`
  - 新增 `uart20: serial@1a84000`（`qcom,geni-uart`，IRQ GIC_SPI 857，`GCC_QUPV3_WRAP4_S1_CLK`，interconnect `qup-core`/`qup-config`/`qup-memory`，`qup_uart20_default`，默认 disabled）；
  - 新增 `qup_uart20_default: qup-uart20-default-state`：`pins = "gpio30", "gpio31"`，`function = "qup4_se1"`，`drive-strength = <2>`，`bias-pull-up`。
- `arch/arm64/boot/dts/qcom/kaanapali-oneplus-infiniti.dts`
  - `aliases { serial1 = &uart20; }`（原 `&uart18`）；
  - `&uart18` 蓝牙节点迁移为 `&uart20`（注释改为 stock high-speed UART / SE20），其他属性（`compatible`、`firmware-name`、PMU LDO supply、`max-speed`）不变。
- 说明：与上游 commit `c147fba272`（PR #100）及 `FEATURES.md:655` 的真机工作记录冲突；§7 的 Android 运行时证据已确认实际 HCI 端口为 SE18/`uart18`，该补丁已否决、不应用。

## 5. 真机验证命令

Wi-Fi：

```sh
lspci -nn | grep -i 17cb
dmesg | grep -iE 'ath12k|wcn7860|qcom-pcie|pwrseq|aoss|board-2|board.bin|regdb'
ls /sys/bus/pci/devices/*/driver 2>/dev/null | grep -i ath12k
ip link; iw dev; iw reg get
nmcli device status
# 扫 2.4/5/6 GHz 与 ISM 信道（重点 5180-5320：iceland 同芯片曾因 DBS 扫不到）
for f in 2412 5180 5200 5240 5260 5280 5320 5500 5745 5955; do printf '%s: ' $f; iw dev wlan0 scan freq $f 2>/dev/null | grep -c 'SSID'; done
cat /sys/kernel/debug/regulator/regulator_summary | grep -iE 'rpmh|wcn|pmu|l[0-9]' | head
```

判定：`dmesg` 出现 `ath12k` 探测、`board.bin` 使用（API 1）而非 `failed to fetch board data`；出现 `wlan0` 且能扫描、关联；`iw reg get` 反映 `/etc/conf.d/wireless-regdom`（`ATH_REG_DYNAMIC_USER_REG_HINTS` 生效）。若见到 `qmi failed to load regdb/board`，检查 tail 文件与权限。

蓝牙：

```sh
dmesg | grep -iE 'hci_uart|qca|wcn7860|Bluetooth|brhbt|firmware'
ls -l /sys/class/tty/ttyHS* /sys/class/bluetooth/ 2>/dev/null
cat /proc/device-tree/soc@0/geniqup@19c0000/serial@1994000/status 2>/dev/null
cat /proc/device-tree/soc@0/geniqup@1ac0000/serial@1a84000/status 2>/dev/null
ls /sys/bus/serial/devices/
systemctl status bluetooth; bluetoothctl show; btmgmt info
radio-addr print
```

判定：`dmesg` 出现 `QCA controller version`，并成功加载 `qca/brhbtfw20.tlv`、`qca/brhbtnv20.bin`；出现 `hci0` 且 `bluetoothctl show` 有地址（来自 radio-addr）；`hciconfig hci0 up` 正常。同时对比 `serial@1994000`/`serial@1a84000` 的 `status` 与 `/sys/class/tty/ttyHS*` 实际归属，确认 HCI 端口是 SE18 还是 SE20。若 `uart18`/`uart20` 无设备，检查 `/proc/device-tree` 中对应 `serial@...` 是否为 `okay` 且 GPIO 未被其他 pinctrl 占用。若出现 `failed to request file qca/brhbtfw20.tlv`，检查 tail 的 `firmware/qca/`。若蓝牙 RF 差/连不上，按 §6 尝试 `brhbtnv20.b2e`/`b3e` 等变体。

NFC：

```sh
dmesg | grep -iE 'nxp|nci|nfc|sn220'
ls -l /sys/class/nfc/ /dev/nfc* 2>/dev/null
systemctl status neard; journalctl -u neard -b --no-pager | tail -30
nfctool -l   # 或 nfctool -p 开始轮询后贴卡
```

判定：出现 `nfc0`（`nxp-nci_i2c`），`neard` 由 udev 启动，`nfctool` 能激活 NFC-A 标签；若无 `nfc0`，检查 i2c21 是否 400 kHz、GPIO34/35/75 状态，以及 `nxp_nci_i2c` 模块是否加载（`lsmod`）。

## 6. 风险与未决问题

1. **蓝牙 UART：`0017b` 已否决、不应用**：当前树 `&uart18`（SE18，`0x1994000`，GPIO26/27）来自上游 commit `c147fba272`（PR #100，2026-12-12，早于 2026-12-13 的 `devices-1` 运行）；该提交信息说明在 OnePlus 15 真机测试时控制器可启动并扫描到周边设备，`FEATURES.md:655` 也记录 2026-12-13 `devices-1`（probe）蓝牙工作。`0017b` 依据 stock `dtbo_b`（8 个条目均为 SE20 `0x1a84000`，hsuart3，GPIO30/31 `qup4_se1`，SE18 保持 disabled）把 UART 迁到 `uart20`，与该真机工作记录冲突。§7 的 Android 运行时只读核实确认 Bluetooth HAL 实际打开 `/dev/ttyHS0` → `1994000`（SE18/`uart18`），因此 `0017b` **不应应用**，仅保留在 `patches/rejected/` 作为记录。`0017a`（PDC）已拆为独立补丁并合入本地内核分支，与本冲突无关。
2. **AOSS PDC 仅补了 S2J1 初始化**：stock 还有 `qcom,pdc_mode_vote_table`（L3K1 模式投票）与 cnss 的 `vreg_pdc_map`；mainline `pwrseq-qcom-wcn.c` 只支持 `qcom,aoss-pdc-config`（一次性 QMP 消息），没有运行时 L3K1 投票。对 Wi-Fi/BT 基本工作和睡眠待机的影响需真机测。
3. **board-2.bin 缺失 / board.bin 为通用 BDF**：`board.bin` = stock `bdwlan.elf`（两槽一致），并非按 PLK110 board id 的 `bdwlan.eXX`；ath12k 会打印 `board-2.bin` 查找失败并回退 API1，功能可用但射频校准/法规参数可能非本机最优。真机若出现信号弱/速率低，按 §3.2 处理。
4. **BT NVM 为通用 `brhbtnv20.bin`**：stock 有 `brhbtnv20.b2e/b3e/...`，且 pudding 记录通用 NVM 会导致约 50 dB 灵敏度损失；本机应确认控制器上报的 board id（`dmesg`/`btmgmt`/stock 行为），必要时在 DTS 改 `firmware-name` 指向对应 `brhbtnv20.bXX`（并补入 tail）。另外 `brhperifw20.*`（Peri）当前未打包，也未打开 `hci_uart.pad4_peri_*` / `btqca.pad4_factory_nvm` 参数。
5. **`qcom,no-dbs` 未设置**：iceland（Pad 4，同 WCN7860）为避免 DBS 下 2.4 GHz MAC 扫不到 5180–5320 MHz，在 `wifi@0` 加了 `qcom,no-dbs`（`drivers/net/wireless/ath/ath12k/core.c:1060`）；stock PLK110 未提供关闭 DBS 的等价配置，mainline 也未加该属性。若真机扫描 5 GHz 低段缺失，照 iceland 加 `qcom,no-dbs` 并重测。
6. **NFC**：stock 的 `nxp,sn-vbat`(GPIO174) 与 `nfc_bob1_cell` 未引入；当前依据 `FEATURES.md:665` 认为 SN220T + `nxp-nci` 可工作，但需当前镜像复核；若 `nfc0` probe 但 tag 无响应，检查 VBAT（BOB1）与 GPIO174 电源使能。`neard` 未做 NDEF/MIFARE 完整验证（见 FEATURES 行 665）。
7. **slot A/B 固件跨槽**：见 §3.1；`stock-firmware` 目前只告警不阻断，但会造成 modem/ADSP（slot A）与 WLAN/BT（slot B）版本混配；建议对齐。
8. **PCIe DRV / Suspend**：stock 的 pcie 节点有 `qcom,drv-name = "cesta"`（PCIe DRV 链路保持）；mainline 需要 `qcom,drv-supported` 才启用 DRV（infiniti 未设置），`suspend_drops_link=true` 导致 ath12k WoWLAN 被关闭、Wi-Fi 休眠走 D3cold。`FEATURES.md:672` 记录当前 `s2idle` 挂起/CX/DDR 不收敛（独立问题）；无线侧需在 D3cold 下验证恢复。


## 7. 2026-12-25 安卓运行时蓝牙 UART 核实（只读）

在运行中的 stock Android（crDroid 13.1）上用 su 只读检查：

- `/sys/firmware/devicetree/base/aliases`：`hsuart0` → `qup3_3_geni_se@19c0000/qup_uart@1994000`；`hsuart3` → `qup4_geni_se@1ac0000/qup_uart@1a84000`。
- `/sys/class/tty/ttyHS0` → `1994000.qcom,qup_uart`（SE18）；`ttyHS3` → `1a84000.qcom,qup_uart`（SE20）；`/dev/ttyHS3` 权限 root-only。
- 蓝牙 HAL 进程 `android.hardware.bluetooth@aidl-service-qti`（uid bluetooth）的 `/proc/<pid>/fd/17` → `/dev/ttyHS0`；BluetoothManager 状态 `ON` 且已连接设备。
- 结论：本机实际蓝牙 HCI 端口是 SE18（`uart18`），不是 stock dtbo_b 中启用的 SE20。mainline 现有的 `&uart18` 正确，**`0017b-wireless-bt-uart.patch` 不应应用**；`0017a-wcn7860-pmu-pdc.patch` 与 UART 无关，已应用。

---

## Part 2：Wi-Fi 热点（Phonewave 0028）离线验证与真机清单（原 notes/wifi-hotspot.md）

日期：2026-12-25

范围：纯离线，不推送、不接触真机；只在「WSL 的临时副本 + 本工作树」
内修改 `phonewave` 的 0028 补丁。基线 `phonewave`：`eb8a16e45bdb31b9ed2b04bc607d8cf63891a3ee`
（`infiniti: include VPU firmware in boot tail`）。内核树未改动；`qcom,no-dbs` 仅作为
真机后续项记录。

### 1. 结论摘要

| 项 | 结果 | 说明 |
| --- | --- | --- |
| `image/packages/base` | ✅ 增加 `dnsmasq`、`iptables-nft` | 附注释：NetworkManager shared（热点）模式的 DHCP/DNS 与 NAT；此前 base 只有 `wpa_supplicant`/`iw`/`wireless-regdb` |
| `tools/phone-hotspot` | ✅ 新增 POSIX sh 工具 | `status`/`on`/`off`；生成 `phone-hotspot.nmconnection`（AP、WPA2-PSK、`ipv4.method=shared`、`autoconnect=false`、0600）；`nmcli reload/up/down`；密码不回显、不进 argv；信号中断恢复到旧 profile |
| `image/tests/phonewave-hotspot` | ✅ 新增静态 + 假 root/fake nmcli 测试 | 参数/SSID/密码校验、band/channel、全部 fail-closed 分支、回滚、信号恢复、status、off、SSH argv 不含密码 |
| `README.md` | ✅ 注册工具 | 在 Layout 表末尾新增 `tools/phone-hotspot` 行，不碰 0021 的 `tools/` 行和 0026 的 `phone-wls` 段落 |
| 补丁应用 | ✅ 单独 / 组合均 rc=0 | 单独应用于 `eb8a16e`；在 `0019+0021+0024+0025+0026+0027` 之后也通过；见 §3 关于 0003 的说明 |
| 已有测试 | ✅ 全部通过 | 单独：4 项 `image/tests/*`；组合：6 项均通过 |
| 真机 | ⏳ 未验证 | 需重建镜像安装新 base 包后按 §4 验证 AP/DFS/AP+STA 等 |

### 2. ath12k AP 支持与配置事实

基线：`linux-perpetua` HEAD `e82798fd6`（与 `notes/wireless.md` 同一份源码），WCN7860
为 `ath12k` + `ath12k_wifi7`。

- **驱动声明 AP 模式**：`drivers/net/wireless/ath/ath12k/wifi7/hw.c:717` 的
  `wcn7860 hw2.0` 配置在 `:750-754` 声明
  `interface_modes = BIT(STATION) | BIT(AP) | BIT(P2P_DEVICE) | BIT(P2P_CLIENT) | BIT(P2P_GO)`，
  `supports_monitor = true`；同时 `single_pdev_only = true`（`:729`）。
  因此 `iw phy` 应能看到 `AP`；工具也是以
  `nmcli -t -f WIFI-PROPERTIES.AP device show IFACE` 作为 fail-closed 检查。
- **接口组合（AP + STA / DFS）**：`drivers/net/wireless/ath/ath12k/mac.c:14604-14663`
  为有 AP 的硬件生成 limits：STATION 最多 1 个，AP/P2P 最多 16 个；第一组组合
  `num_different_channels = 1`，`radar_detect_widths` 覆盖 20_NOHT/20/40/80/160
  （`:14658-14663`）。`single_pdev_only` 时复制出第二组组合，把
  `num_different_channels = 2` 且 `radar_detect_widths = 0`（`:14753-14771`）。
  即：
  - 同信道 AP+STA 可以，且该组合支持雷达检测（DFS 信道需 CAC）；
  - 不同信道 AP+STA 可以，但该组合不支持雷达检测，不能放在 DFS 信道；
  - AP 自身启动时驱动把 `chan_radar` 和 `radar_enabled` 下发固件并处理 CAC
    （`:11577-11581`、`:11627-11633`）。
- **`qcom,no-dbs` 风险**：`drivers/net/wireless/ath/ath12k/core.c:1055-1064` 先把硬件置为
  DBS（`WMI_HOST_HW_MODE_DBS`），仅当 DT 有 `qcom,no-dbs` 才调用
  `ath12k_wmi_disable_dbs()`。`notes/wireless.md` 记录同芯片的 `iceland`（Pad 4）
  为让 2.4 GHz MAC 扫到 5180–5320 MHz 加了该属性；当前 `infiniti` 的 `wifi@0`
  没有该属性，stock PLK110 也没有等价配置。若真机 AP/扫描在 5 GHz 低段缺信道，
  后续可在内核 DT 加 `qcom,no-dbs` 重测（本任务不改内核树）。
- **法规 / 固件**：`image/packages/base` 已有 `wireless-regdb`，且内核
  `CONFIG_CFG80211_REQUIRE_SIGNED_REGDB=y`；ath12k 自己的 `regdb.bin` 通过 QMI 下发，
  不经过 cfg80211 签名校验。国家由 `wifi-country` / `/etc/conf.d/wireless-regdom`
  设置（`iw reg get` 可验证）。DFS/CAC 行为跟着 regdb 走；5 GHz 的 UNII-1/3 与 DFS
  信道是否可用要以 `iw list` 和实际 `iw reg get` 为准。`board.bin` 为通用 BDF、
  `board-2.bin` 缺失的既有风险见 `notes/wireless.md`；若 AP 射频功率/校准异常，先在
  真机核对 BDF。
- **AP 用户态**：镜像已含 `wpa_supplicant`、`networkmanager-denial`、`iw`、
  `wireless-regdb`；`networkmanager-denial/PKGBUILD:98,100,101` 配置了
  `-Diptables=/usr/bin/iptables`、`-Dnft=/usr/bin/nft`、`-Ddnsmasq=/usr/bin/dnsmasq`。
  `hostapd` 不在基础镜像中，NetworkManager 的 AP 走 wpa_supplicant 的 AP 模式。

### 3. 用户态改动与缺口

#### 3.1 `image/packages/base`

在 `wireless-regdb` 后新增：

```
# DHCP/DNS and NAT for NetworkManager's shared (hotspot) connections.
dnsmasq
iptables-nft
```

- 此前 base 没有 `dnsmasq` 和 `iptables-nft`，NetworkManager 的
  `ipv4.method=shared` 无法完成 DHCP/DNS 与 NAT，热点只能写出 profile 但客户端拿不到
  地址或无法上网。
- `iptables-nft` 提供 `/usr/bin/iptables`（或 `iptables-nft`）；工具在真实 root 下检查
  `$root/usr/bin/dnsmasq` 与 `$root/usr/bin/iptables`/`iptables-nft` 至少一个可执行。
- **尚未覆盖的缺口（真机核对）**：PKGBUILD 同时传了 `-Dnft=/usr/bin/nft`，但 base 未列
  `nftables`，工具也未要求 `/usr/bin/nft`。真机需确认 NetworkManager 的 shared 模式在
  当前构建里走 iptables（`iptables-save`/`iptables -t nat -L`）还是 nft（`nft list ruleset`）；
  若日志/行为显示需要 nft，应另行把 `nftables` 加入 base 或调整 recipe。
- 这些包只影响**新构建的镜像**；已在手机上的旧 root 需 `pacman -S dnsmasq iptables-nft`
  或重刷/重打镜像。`tools/phone-hotspot` 是仓库里的宿主机工具（经 SSH 在手机上执行），
  不安装进手机 rootfs。

#### 3.2 `tools/phone-hotspot`

用法（`--help`/无参数/用法错误均退出 2）：

```
phone-hotspot HOST [status]
phone-hotspot HOST on --ssid SSID --password PASS [--band bg|a] [--channel N]
phone-hotspot HOST off
phone-hotspot --local [ACTION_OR_OPTIONS...]
```

- `--local` 在本机执行；`PHONE_HOTSPOT_ROOT` 覆盖 `/`，`PHONE_HOTSPOT_NMCLI` 覆盖
  `nmcli`（供离线测试）。远程模式经 `ssh HOST sh -s`，动作/参数/密码写在 stdin
  脚本里，**不进入 SSH 命令行参数**。
- `on` 生成 `<root>/etc/NetworkManager/system-connections/phone-hotspot.nmconnection`：
  - `[connection] id=phone-hotspot uuid=... type=wifi autoconnect=false`
  - `[wifi] mode=ap ssid=...`，可选 `band=bg|a`、`channel=N`
  - `[wifi-security] key-mgmt=wpa-psk psk=...`（WPA2-PSK；反斜杠转义）
  - `[ipv4] method=shared`
  - 目录 `mkdir -p` + `chmod 700`；临时文件 `umask 077`、写后 `chmod 600`，再 `mv`
    原子替换；`stat -c %a` 应为 600。
- 校验（退出 2）：SSID 1..32 字节、不含控制字符、首尾不能是空格；密码 8..63 个可打印
  ASCII（`0x20..0x7e`）、不含控制字符、首尾不能是空格；`--band` 只能是 `bg`/`a`；
  `--channel` 必须同时给 `--band`，`bg` 为 1..14，`a` 为常用 5 GHz 信道
  （36..177 列表）；`status`/`off` 不接受这些参数。
- fail-closed 检查（`on`）：
  1. root（真实 root 为空或 `/` 时要求 `id -u`=0；假 root 用于离线测试）；
  2. `nmcli` 存在且 `nmcli -t -f RUNNING general` 为 `running`；
  3. 有 `wifi` 设备（取 `nmcli -t -f DEVICE,TYPE device` 的第一个 wifi），且
     `WIFI-PROPERTIES.AP` 为 `yes`；
  4. `$root/usr/bin/dnsmasq` 可执行，且 `$root/usr/bin/iptables` 或
     `$root/usr/bin/iptables-nft` 可执行；
  5. 当前没有已激活的 `phone-hotspot`（有则要求先 `off`，避免覆盖正在使用的 profile）；
  6. profile 路径若是符号链接或非普通文件则拒绝。
- 流程：备份旧 profile（如有）→ 写新文件（0600）→ `installed=1` → `nmcli connection reload`
  → `nmcli connection up phone-hotspot`。若 reload/up 失败，恢复旧 profile（原来没有则删除）
  并再次 reload，不留下 `.tmp`/`.bak`；成功后清除 `installed` 并删除备份。
- 信号与清理：`cleanup` 只在 `installed=1` 时把备份 `mv` 回 profile（无旧 profile 则删除新
  profile），不会先删备份；`HUP`/`INT`/`TERM` 处理为恢复/清理后以 `128+n`
  （129/130/143）退出，不会继续落到后续 `rollback`。若恢复用的 `mv` 失败，保留 `backup`
  变量和备份文件，让退出清理再重试，避免旧 keyfile 变成无人管理的 `.bak`。
- `off`：若 `phone-hotspot` 活跃则 `nmcli connection down phone-hotspot`；删除 keyfile；
  有变化时 `nmcli connection reload`；重复执行成功且不重复 down。
- `status`：只显示 profile 路径/权限、SSID、band、channel、IPv4 方法、autoconnect，以及
  NetworkManager 状态、wifi 设备、AP 支持、是否 active；**从不打印 `psk=` 或密码**。
- 其他安全细节：密码不写到 stdout/stderr/argv；错误信息不带密码；keyfile 内容需要
  明文 psk 是 NetworkManager 的要求，因此依赖目录 0700 + 文件 0600。

#### 3.3 `image/tests/phonewave-hotspot`

静态检查（base 包、README、可执行、`sh -n`）+ 假 root/fake nmcli 测试：
- `--help`/无参数/未知动作/缺参数/各类非法 SSID、密码、band、channel 的退出码 2；
- 成功写 keyfile 并检查 0600、目录 0700、关键行、reload 在 up 之前、无残留文件；
- 无 band/channel、带单引号/反斜杠的密码（转义与不回显）、5 GHz `a`/36；
- fail-closed：NM 未运行、无 AP 支持、无 Wi-Fi 设备、缺 `dnsmasq`、缺 `iptables-nft`、
  profile 已活跃、profile 为符号链接；
- reload/up 失败：无旧 profile 时不留文件；有旧 profile 时恢复旧 SSID/密码且无残留；
- 信号中断：旧 profile 存在时 fake nmcli 在 `connection reload` 里 `kill -INT 0`（用
  `setsid` 隔离进程组），断言工具退出 130、旧 SSID/密码被恢复且无 `.bak`/`.tmp`；
- `status` 显示摘要且不出现密码；`off` 调 down+reload、删文件、第二次 off 不重复 down；
  down 失败保留 profile；
- 假 `ssh` 检查 SSH argv 只有 `HOST sh -s`，密码不在 argv。

### 4. 离线验证记录（2026-12-25）

环境：WSL，`sh`（dash）、`git 2.34.1`、核心工具。测试全部在临时副本进行，
未修改共享 `$WORKSPACE/phonewave` 工作树（其 13 项 WIP 保持原样），未 push。

补丁：`Project/PLK110-denial/patches/0028-phonewave-wifi-hotspot.patch`
sha256 `d3f342d5710e4f140eed11798a45bcead21cce0785ad0625e13f898fa3c5a559`

#### 4.1 应用性

```sh
# 干净副本：git clone --no-hardlinks --branch main $WORKSPACE/phonewave base
git -C only0028 apply --check 0028-phonewave-wifi-hotspot.patch   # rc=0
git -C only0028 apply       0028-phonewave-wifi-hotspot.patch   # rc=0

# 组合：先应用 0019 0021 0024 0025 0026 0027（均 rc=0）
# 再：
git -C stack apply --check 0028-phonewave-wifi-hotspot.patch      # rc=0
git -C stack apply       0028-phonewave-wifi-hotspot.patch      # rc=0
```

关于任务里列出的 **0003**：仓库中的 `0003-phonewave-infiniti-include-vpu-firmware-in-boot-tail.patch`
是旧格式 diff（仍是改前单行 `find ... ath12k qca` 的上下文，改成多行），对 `eb8a16e`
执行 `git apply --check` 会失败：

```
error: patch failed: devices/infiniti/boot/build-boot.sh:38
error: devices/infiniti/boot/build-boot.sh: patch does not apply
```

原因是 `eb8a16e` 本身就是该 VPU 固件提交，且当前内容为**单行**版本
（`find qcom/gen80200_* qcom/kaanapali/OnePlus/Infiniti qcom/kaanapali/oneplus/infiniti-vendor ath12k qca ...`），
与 0003 的旧上下文不同。因此不能把 0003 叠到 `eb8a16e` 上；实际有效组合是
`0019+0021+0024+0025+0026+0027`（0027 的 `build-boot.sh` hunk 已能直接应用到当前内容），
0028 在该组合前后均通过；反向顺序（先 0028，再 0019+0021+0024+0025+0026+0027）
`git apply --check`/`apply` 也均 rc=0，且 `phonewave-hotspot`/`phonewave-wls`/
`phonewave-usb-gadget` 三项测试通过。`0028` 的 README hunk 以 `services/...` 行和下面的
`Programs go under` 段落为上下文，组合后仍能看到 0021 的 `phone-charge` 行与 0026 的
`phone-wls` 段落，互不冲突。

#### 4.2 语法、帮助和测试

```sh
sh -n tools/phone-hotspot          # rc=0
sh -n image/tests/phonewave-hotspot # rc=0
sh tools/phone-hotspot --help      # rc=2，9 行注释用法，无 set -eu 泄漏
```

| 副本 | `phonewave-hotspot` | `phonewave-system-programs` | `phonewave-tail` | `phonewave-usb-gadget` | `phonewave-wls` | `stock-firmware-lp` |
| --- | --- | --- | --- | --- | --- | --- |
| `only0028` | rc=0 `all checks pass` | rc=0 | rc=0 | — | — | rc=0 `all passed` |
| `stack` | rc=0 `all checks pass` | rc=0 | rc=0 | rc=0 `all checks pass` | rc=0 `all checks pass` | rc=0 `all passed` |

工具级假 root/fake nmcli 测试的详细覆盖见 §3.3；测试脚本自身用 `mktemp -d` 并在退出时
`rm -rf` 清理，不向家目录或仓库写临时文件。

#### 4.3 清理

临时副本（`$WORKSPACE/tmp-m46`）在验证结束后删除；共享 phonewave 树、
`linux-perpetua` 树和真机均未改动。

### 5. 真机验证清单（未执行）

前置：重新构建/安装带新 base 包的镜像（或手机 root 上手动安装 `dnsmasq`、`iptables-nft`）。

```sh
# 包、服务、驱动
pacman -Q dnsmasq iptables-nft networkmanager-denial wpa_supplicant
command -v dnsmasq iptables iptables-nft nmcli wpa_supplicant
systemctl status NetworkManager --no-pager
nmcli -t -f RUNNING general
nmcli -t -f DEVICE,TYPE device
iw dev
iw phy | sed -n '/Supported interface modes/,/Band /p'   # 期望看到 AP
nmcli -f WIFI-PROPERTIES device show wlan0 | grep -E 'AP|WPA|RSN'
iw reg get
iw list | grep -E 'DFS|radar|5180|5200|5240|5260|5280|5320'
rfkill list
```

启动/观察：

```sh
phone-hotspot HOST on --ssid TestNet --password 'secret1234' --band bg --channel 6
stat -c '%a %n' /etc/NetworkManager/system-connections/phone-hotspot.nmconnection
sed '/^psk=/d' /etc/NetworkManager/system-connections/phone-hotspot.nmconnection
nmcli -f NAME,TYPE,DEVICE connection show --active
nmcli connection show phone-hotspot
ip addr show wlan0            # shared 模式默认 10.42.0.1/24 附近
ip route
pgrep -a dnsmasq              # NM 启动的 shared dnsmasq
iptables -t nat -L -n -v      # 或 nft list ruleset（见 §3.1 nft 缺口）
journalctl -u NetworkManager -b --no-pager | tail -50
dmesg | grep -iE 'ath12k|wcn7860|AP|radar|regdb|board'
```

客户端检查：手机热点 SSID 可见，WPA2 密码可连，DHCP 获得地址、网关与 DNS，
能访问热点手机及外网；`phone-hotspot HOST status` 应显示 `active: yes`、`ap: yes`，
且任何输出都不含密码。

DFS / regdb / 风险项：

- 设置正确国家（`wifi-country`/`iw reg set`）后，用 `--band a --channel 36`
  与一个 DFS 信道（如 52）测试；DFS 信道需等待 CAC，观察
  `journalctl -u NetworkManager` / `iw dev wlan0 info` 和 `iw reg get`。
- AP+STA：先让 `wlan0` 连接上游 Wi-Fi，再在同一信道启动热点，确认两者同时 active
  （驱动组合允许同信道 AP+STA 带雷达检测；不同信道组合不允许雷达检测，DFS 信道不要
  用于不同信道 AP+STA）。
- 若 2.4 GHz 能扫描但 5180–5320 MHz 缺信道，记录为 `qcom,no-dbs` 风险，按
  `notes/wireless.md` 在 `wifi@0` 后续加 `qcom,no-dbs` 再测（本轮不改内核）。
- 若 AP 射频功率/速率异常，核对 `board-2.bin`/通用 `board.bin` BDF（`notes/wireless.md`）。

关闭/清理：

```sh
phone-hotspot HOST off
[ ! -e /etc/NetworkManager/system-connections/phone-hotspot.nmconnection ] && echo gone
nmcli connection show | grep phone-hotspot || echo no-profile
ip addr show wlan0
pgrep -a dnsmasq || true
iptables -t nat -L -n -v      # shared NAT 规则应已移除
```

异常路径也应验证：无 AP 支持/`NetworkManager` 未运行/缺 `dnsmasq`/`iptables-nft` 时
`on` 拒绝且不写 profile；`nmcli connection up` 失败时旧 profile 被保留（无旧 profile
则不留文件）。

### 6. 后续

1. 重建镜像或给现有 root 安装 `dnsmasq`、`iptables-nft`，再按 §5 真机验证；
   同时确认 `/usr/bin/nft`/`nftables` 是否为 NM shared 所必需。
2. 真机确认 `iw phy` 的 AP、DFS/CAC、AP+STA 同/不同信道；需要时再按
   `notes/wireless.md` 处理 `qcom,no-dbs` 与 BDF（仅内核/固件后续项）。
3. 仓库中的 0003 补丁与当前 `eb8a16e` 内容不一致（本节 §4.1），如后续还要使用 0003，
   应单独更新该补丁；本轮只交付 0028 与本笔记。
