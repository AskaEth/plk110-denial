# 无线适配审计：Wi-Fi / 蓝牙 / NFC（WCN7860 + SN220T）

最后更新：2026-12-25

适用范围：OnePlus 15（PLK110 / infiniti，SM8850 / kaanapali），mainline linux-perpetua + phonewave boot tail。

审计输入（只读）：`linux-perpetua`（HEAD `e82798fd6`）、`phonewave`（HEAD `eb8a16e`）、`vault/infiniti`、`device-backup/backup/{modem,bluetooth}_{a,b}.img`、`device-backup/backup/dtbo_{a,b}.img`、`inspect/vendor_boot_b/dtb`（stock Canoe 基础 DT）。stock DTBO 用 `dtc -I dtb -O dts` 在临时目录反编译检查，未改动任何共享目录。

## 1. 结论摘要

| 能力 | 当前状态 | 说明 |
| --- | --- | --- |
| Wi-Fi（WCN7860 / ath12k） | 🟡 配置基本齐全，缺 1 项 DTS 电源配置 | PCIe0、PMU 供电、固件/board/regdb、模块与 udev 别名齐备；`wcn7860-pmu` 缺 stock 的 `qcom,pdc_init_table`（S2J1），已在 `patches/0017a-wcn7860-pmu-pdc.patch` 补上（可先应用）；`board-2.bin` 缺失但会回退 `board.bin` |
| 蓝牙（WCN7860 / hci_qca） | 🟡 已核实 mainline `&uart18` 正确；`0017b` 不应应用 | 2026-12-25 在运行中的 stock Android 只读核实：Bluetooth HAL（`android.hardware.bluetooth@aidl-service-qti`）打开 fd → `/dev/ttyHS0` → `1994000.qcom,qup_uart`（SE18 / `uart18`）；`/dev/ttyHS3`（`1a84000`）为 root-only 且未被蓝牙进程持有。因此 stock Android 实际 HCI 端口是 SE18，与上游 `c147fba272` 及 FEATURES.md 的真机工作记录一致；`patches/0017b` 的 UART 迁移不应应用（PDC 修复 `0017a` 可独立应用） |
| NFC（NXP SN220T） | 🟡 内核/用户态就绪，未在当前 mainline 镜像真机复核 | stock 为 SN220T（`qcom,sn-nci`，i2c21 `0x28`）；mainline 用 `nxp,nxp-nci-i2c`，GPIO 34/35/75 与 i2c21 400 kHz 对齐；`NFC_NXP_NCI_I2C=m`、neard 包与 udev 规则都在镜像里 |
| 固件打包 | 🟡 可用但有来源/校准风险 | tail 的 Wi-Fi/BT 文件来自 slot B；`board.bin` 为通用 `bdwlan.elf`，非按 board id 的 `bdwlan.eXX`；BT NVM 用通用 `brhbtnv20.bin`，非 `brhbtnv20.b<id>` |

本轮改动（原合并补丁 `patches/0017-wireless.patch` 已拆分为两个独立补丁并删除）：

- `patches/0017a-wcn7860-pmu-pdc.patch`（可先应用，仅 PDC 修复；格式对齐 `e82798fd6`，Signed-off-by: AskaEth <i@yeij.top>）：
  1. `arch/arm64/boot/dts/qcom/kaanapali-oneplus-infiniti.dts`：`wcn7860-pmu` 增加 `qcom,qmp = <&aoss_qmp>` 与 4 条 `qcom,aoss-pdc-config`（S2J1）。
- `patches/rejected/0017b-wireless-bt-uart.patch`（待真机验证，仅蓝牙 UART 迁移；格式对齐 `e82798fd6`，Signed-off-by: AskaEth <i@yeij.top>）：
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
- 配置/自动加载（`build-infiniti/.config` 与 `releases/local-infiniti/daily/modules-root/lib/modules/7.3.10/`）：
  - `CONFIG_ATH12K=m`、`CONFIG_ATH_REG_DYNAMIC_USER_REG_HINTS=y`、`CONFIG_CFG80211=m`、`CONFIG_MAC80211=m`、`CONFIG_ATH12K_DEBUG/DEBUGFS=y`；
  - `CONFIG_POWER_SEQUENCING_QCOM_WCN=y`、`CONFIG_PCI_PWRCTRL_PWRSEQ=y`、`CONFIG_QCOM_AOSS_QMP=y`、`CONFIG_MHI_BUS=m`、`CONFIG_MHI_BUS_PCI_GENERIC=m`、`CONFIG_QRTR=y`、`CONFIG_QRTR_MHI=m`、`CONFIG_PCIEPORTBUS=y`、`CONFIG_HOTPLUG_PCI_PCIE=y`、`CONFIG_QCOM_QMI_HELPERS=y`；
  - `drivers/pci/pwrctrl/pci-pwrctrl-pwrseq.c:50,127`：匹配 `pci17cb,110e`，以 `target="wlan"` 取 pwrseq，并通过 `vddaon-supply` 与 PMU 节点配对（`pwrseq-qcom-wcn.c` 的 match）；`wifi@0` 有 `vddaon-supply`，可配对；
  - 模块别名存在：`pci:v000017CBd0000110E... ath12k_wifi7`（`modules.alias`），tail 内已有 `ath12k.ko.zst`、`ath12k_wifi7.ko.zst`；
  - `devices/infiniti/kernel.config` 已显式打开 `POWER_SEQUENCING_QCOM_WCN=y`、`PCI_PWRCTRL_PWRSEQ=y`（第 18-19 行），其余无线选项继承公共配置；无需再改 config。
  - `CONFIG_CFG80211_REQUIRE_SIGNED_REGDB=y` + `wireless-regdb` 包在 base 包列表（`image/packages/base:8`）；ath12k 自己的 `regdb.bin` 通过 QMI 下发，不经过 cfg80211 签名校验。
- 用户态：NetworkManager（`networkmanager-denial`）、`wpa_supplicant`、`iw`、`wireless-regdb` 在 base/phonewave 包中；Wi-Fi MAC 由 `radio-addr` udev 规则在接口出现时从 SoC serial 派生（`image/rootfs/usr/lib/udev/rules.d/85-phone-radio-addr.rules:4`；`services/radio/radio-addr/README.md`），DT `wifi@0` 无 `local-mac-address`，规则会生效。stock `cnss-peach` 的 `use-nv-mac`/persist `wlan_mac.bin` 不采用。

### 2.2 蓝牙（WCN7860 / hci_qca，UART）

- **DTS 与 stock 的差异（`0017b-wireless-bt-uart.patch` 包含 UART 迁移，但与上游真机记录冲突，应用前须核实）**：
  - 当前树 `kaanapali-oneplus-infiniti.dts:42` 为 `serial1 = &uart18;`，1842-1861 行为 `&uart18 { status="okay"; bluetooth { compatible="qcom,wcn7860-bt"; ... } }`；`uart18` 在 `kaanapali.dtsi:2150` 为 `serial@1994000`（QUPv3 SE18，GPIO 26/27，`qup3_se5`）。
  - stock 证据（`device-backup/backup/dtbo_b.img`，8 个条目中的蓝牙 UART 定义一致）：`fragment@78` 启用 `qcom,qup_uart@1a84000`（`qcom,msm-geni-serial-hs`，pins GPIO30 `qup4_se1_l2`/GPIO31 `qup4_se1_l3`，`qcom,wakeup-byte = 0xfd`，status ok），`fragment@80` 加 `hsuart3 = /soc/.../qcom,qup_uart@1a84000`；`fragment@75` 定义 `qupv3_se20_2uart` 的 TX/RX pinctrl；`wcn786x` 节点（fragment@82）没有 UART 引用，说明 stock 通过 hsuart3 使用 SE20。基础 DT（`inspect/vendor_boot_b/dtb.dts`）：`hsuart0` = `qup_uart@1994000`（line 25，`status = "disabled"`，line 19685），overlay 未启用 SE18；overlay 只启用 SE20。
  - 因此 mainline 把 Bluetooth 挂在 SE18 与 stock 相反。补丁 `0017b` 在 `kaanapali.dtsi` 增加 `uart20: serial@1a84000`（中断 GIC_SPI 857，时钟 `GCC_QUPV3_WRAP4_S1_CLK`，interconnect 同 i2c20，`qup_uart20_default` pinctrl GPIO30/31 `qup4_se1`，`bias-pull-up`），infiniti 改为 `&uart20` 并同步 `serial1 = &uart20`。
  - 注：上游 commit `c147fba272`（PR #100，2026-12-12，早于 2026-12-13 的 `devices-1` 运行）正是把 Bluetooth 放在 `&uart18`；其提交信息说明在 OnePlus 15 真机测试时控制器可启动并扫描到周边设备，`FEATURES.md:655` 也记录 2026-12-13 `devices-1`（probe）蓝牙工作。因此，`0017b` 按 stock `dtbo_b` 切换 UART 与已有真机工作记录直接冲突，不能仅凭 stock DT 断言当前 DT 的 UART 是错的。`0017b` 内容结构本身正确（见 §4.2），但是否应用须先在真机用 `dmesg`、`/sys/class/tty`、`/proc/device-tree` 核实实际 HCI 端口：若 `uart18`（SE18）下 `hci0` 正常且 `serial@1a84000` 未启用/无控制器响应，则不应应用 `0017b`；确认 SE20 才是实际端口后再应用。PDC 修复已拆分为 `0017a`，与本冲突无关，可先行独立应用。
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
- 结论：无需 config 改动；`0017a`/`0017b` 均仅包含 DTS，且各自可独立 `git apply --check` 到 `e82798fd6`。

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

两个补丁均为 format-patch 风格、针对 `e82798fd6`、Signed-off-by: AskaEth <i@yeij.top>，各自可独立 `git apply --check`；原合并补丁 `patches/0017-wireless.patch` 已删除。`0017a` 可先应用；`0017b` 为待真机验证改动（见 §6.1）。

### 4.1 `patches/0017a-wcn7860-pmu-pdc.patch`（可应用，仅 PDC）

- `arch/arm64/boot/dts/qcom/kaanapali-oneplus-infiniti.dts`
  - `wcn7860-pmu`：新增 `qcom,qmp = <&aoss_qmp>;` 与 4 条 `qcom,aoss-pdc-config`（S2J1.m enable/1、S2J1.v enable/1、upval/876、dwnval/876），与 stock `wcn786x.qcom,pdc_init_table` 一致（先例 `kaanapali-nubia-nx809j`、`sm8750-oneplus-erhai`）。
- 不包含 Bluetooth UART 改动。

### 4.2 `patches/rejected/0017b-wireless-bt-uart.patch`（待真机验证，不含 PDC）

- `arch/arm64/boot/dts/qcom/kaanapali.dtsi`
  - 新增 `uart20: serial@1a84000`（`qcom,geni-uart`，IRQ GIC_SPI 857，`GCC_QUPV3_WRAP4_S1_CLK`，interconnect `qup-core`/`qup-config`/`qup-memory`，`qup_uart20_default`，默认 disabled）；
  - 新增 `qup_uart20_default: qup-uart20-default-state`：`pins = "gpio30", "gpio31"`，`function = "qup4_se1"`，`drive-strength = <2>`，`bias-pull-up`。
- `arch/arm64/boot/dts/qcom/kaanapali-oneplus-infiniti.dts`
  - `aliases { serial1 = &uart20; }`（原 `&uart18`）；
  - `&uart18` 蓝牙节点迁移为 `&uart20`（注释改为 stock high-speed UART / SE20），其他属性（`compatible`、`firmware-name`、PMU LDO supply、`max-speed`）不变。
- 说明：与上游 commit `c147fba272`（PR #100）及 `FEATURES.md:655` 的真机工作记录冲突；应用前必须按 §5/§6.1 用真机 `dmesg`、`/sys/class/tty`、`/proc/device-tree` 核实实际 HCI 端口。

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

1. **蓝牙 UART 与上游真机记录冲突（应用前必须核实）**：当前树 `&uart18`（SE18，`0x1994000`，GPIO26/27）来自上游 commit `c147fba272`（PR #100，2026-12-12，早于 2026-12-13 的 `devices-1` 运行）；该提交信息说明在 OnePlus 15 真机测试时控制器可启动并扫描到周边设备，`FEATURES.md:655` 也记录 2026-12-13 `devices-1`（probe）蓝牙工作。`0017b` 依据 stock `dtbo_b`（8 个条目均为 SE20 `0x1a84000`，hsuart3，GPIO30/31 `qup4_se1`，SE18 保持 disabled）把 UART 迁到 `uart20`，与该真机工作记录冲突，不能仅凭 stock DT 判定必须切换。`0017b` 结构经 dtc/checkpatch 校验正确，但在真机用 `dmesg`、`/sys/class/tty`、`/proc/device-tree` 确认实际 HCI 端口（`uart18` 是否有 `hci0`、`serial@1a84000` 是否启用/有响应）之前，不应应用 `0017b`；确认后再决定是否保留 UART 迁移。`0017a`（PDC）已拆为独立补丁，可先行应用，与本冲突无关。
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
