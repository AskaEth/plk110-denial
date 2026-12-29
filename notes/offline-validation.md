# 离线验证记录（历史快照）：HEAD 3b0553505 与本地 boot 镜像

日期：2026-12-25

> **历史说明**：本记录是 v7.3 期 `plk110` 分支在 HEAD `3b0553505`、内核 `7.3.10`、镜像 `#18`/`#12`（SHA-256 `c3715a73…`/`4d050850…`）时的快照；当前内核基线为 `perpetua/v7.4`（kernel `7.4.0`，迁移见 [`v74.md`](v74.md) Part 1）。随后 `0020` 的 binding 正则与 `devices/check` `-string` 支持已在 HEAD `082c5e5fb` 修正，`0022` 已合入 HEAD `55c180ba5` 并构建新镜像 `1562eb59…`/`25844528…`；当前状态见 [`HARDWARE_ADAPTATION.md`](../HARDWARE_ADAPTATION.md) 第 1 节与 [`notes/display.md`](display.md) Part 4。下文“失败/当前 HEAD”等表述仅指本文快照时点，保留作历史记录。

本记录汇总不刷机情况下对当时 PLK110 内核与本地 boot 镜像的静态/结构验证。所有检查均在临时副本或只读方式下进行，未修改共享内核树、phonewave 或发布产物；不包含任何真机序列号或个人路径。

## 0. 验证对象

- 内核树 `linux-perpetua`：分支 `plk110`，`HEAD = 3b0553505`，工作树干净。本轮新增提交基于 `e82798fd6`：
  - `c9c2de066` — 0018 audio（headset/DMIC 音频路径）
  - `e8b41e959` — 0020 panel universal（运行时面板识别、AC180、fdt-handoff `-string`）
  - `3b0553505` — 0017a wcn7860 PMU PDC（S2J1）
- 构建目录：`build-infiniti`（daily）、`build-infiniti-debug`（debug）。`kaanapali-oneplus-infiniti.dtb` 时间 09:49:56，`Image` 时间 09:50:43 / 09:52:07，均晚于 HEAD 提交时间 09:49:44。
- 发布目录：`releases/local-infiniti/`：
  - `boot-daily.img`、`boot-debug.img`、`SHA256SUMS`
  - `daily/`、`debug/` 下的 `artifacts/`（Image、System.map、kernel.config、Module.symvers）、`tail.erofs`、`modules-root/`、`manifest.json`、`evidence/`
- 补丁：项目 `patches/` 目录中的 `0017a-wcn7860-pmu-pdc.patch`、`0018-audio.patch`、`0020-panel-universal.patch`（与工作树内副本逐字节一致）。
- 工具：`dtschema 2026.12`（`dt-validate`/`dt-mk-schema`）、内核树 `devices/check`、`scripts/checkpatch.pl --no-tree`、`dtc`、`avbtool`、`unpack_bootimg`、`fsck.erofs`/`dump.erofs`。

## 1. devices/check 与 dt-schema

### 1.1 直接对当时 HEAD（`3b0553505`）运行

命令（在 `linux-perpetua` 根目录、使用隔离的 `dtschema 2026.12` 环境）：

```
devices/check infiniti ../build-infiniti a3529d729
```

结果：前 17 项检查全部 `ok`（device 注册、config 片段、内置 DTB、根 compatible 文档化等），随后在重建 dt-schema 缓存时失败：

```
dt-schema: processing the bindings, once per change to them
re.error: nothing to repeat at position 0
```

`dt-mk-schema` 以退出码 1 结束，`devices/check` 抛出 `CalledProcessError`，后续 dt-schema、fdt-handoff、identity、Image 内置 DTB 与 hygiene 检查均未执行。

根因：`e8b41e959`（`patches/0020-panel-universal.patch`）在 `Documentation/devicetree/bindings/arm/fdt-handoff.yaml` 中新增：

```yaml
patternProperties:
  "*-string$":
```

`*-string$` 不是合法正则（以量词 `*` 开头），`dtschema` 在 `_extract_prop_type()` 中执行 `re.compile(propname)` 时抛出 `nothing to repeat at position 0`。在 `e82798fd6` 及更早版本中该 binding 只有合法的 `"-address$"` 模式，缓存一直可正常生成。

### 1.2 修正正则后的等价验证（临时副本）

为完成其余检查，仅在一份临时复制的 binding 目录中把 `"*-string$"` 改为 `".*-string$"`（语义等价的“以 `-string` 结尾”模式），其余文件、构建产物、HEAD 与参数保持不变，再运行同一 `devices/check infiniti ... a3529d729`：

- dt-schema 处理成功，结果：`ok    dt-schema: no findings beyond devices/infiniti/dt-schema.known`。
  - `devices/infiniti/dt-schema.known` 中的 3 条已知项全部仍存在且未被新增项突破：
    - `chosen: 'fdt-handoff' does not match any of the regexes: ...`（handoff 节点名本身，所有设备共有）
    - `framebuffer@fc800000 (simple-framebuffer): 'required-opps' ...`
    - `sram@14680000 (qcom,kaanapali-imem): 'modem-tables@3000' ...`
- 出现 **新的 FAIL**：

```
FAIL  fdt-handoff: panel-name-string: bad name or target
```

  原因：`devices/check` 遍历 `/chosen/fdt-handoff` 子节点时要求节点名必须以 `-address` 结尾（`name.endswith('-address')`）；0020 新增的 `panel-name-string` 以 `-string` 结尾，因此被判为 bad name。人工核对：该节点 `target = <0x96>`，对应 `panel@0` 的 `phandle = <0x96>`，目标 phandle 本身有效；这是新 `-string` handoff 子节点与现有 `devices/check` 校验规则不匹配。
- 其余检查全部通过：
  - 设备注册、config 片段值、`OBJDIR/.config` 覆盖、DTB 存在、根 compatible 已文档化
  - `/chosen/bootargs`、`/chosen/fdt-handoff`、`stock-compatible`/`stock-model` 存在
  - 与对象树中其余设备 DTB 的 identity 互斥检查（18 个有 DTB 的设备全部 `ok`，6 个对象树无 DTB 的设备按工具逻辑 `skip`）
  - `Image carries this device tree`
  - `hygiene`（基准 `a3529d729`，覆盖本轮 17 个提交）：无新增 board check、无文本化 include、无硬件 module_param、无新增 `.inc` 文件

### 1.3 已有问题 vs 新增问题

| 项目 | 状态 | 说明 |
| --- | --- | --- |
| `devices/infiniti/dt-schema.known` 的 3 条 finding | 既有、已接受 | 与 `docs/archive/STATIC_CHECKS.md` 记录一致；修正正则后无新增 dt-schema finding |
| dt-schema 缓存重建崩溃（`nothing to repeat`） | **当时新增失败；已在 `082c5e5fb` 修复** | `0020`/`e8b41e959` 引入的 `"*-string$"` 非法正则；`0020` 已改为 `".*-string$"` 并在 `082c5e5fb` 重跑通过 |
| `fdt-handoff: panel-name-string: bad name or target` | **当时新增失败；已在 `082c5e5fb` 修复** | `0020`/`e8b41e959` 新增 `-string` 子节点；`devices/check` 已扩展支持 `-string`，重跑全部 ok |
| 其余 registry/config/DTB/identity/Image/hygiene | 通过 | 见 §1.2 |

### 1.4 缓存副作用与恢复

`devices/check` 的 `processed_schema()` 在调用 `dt-mk-schema` 之前就打开了 `build-infiniti/devices-check/processed-schema.json`（`'w'` 模式）；本次 `dt-mk-schema` 失败时该文件被清空为 0 字节。已用 `e82798fd6` 的 binding 集合重新生成同版本处理后的 schema（`$filename` 映射回原树路径），恢复 `build-infiniti/devices-check/processed-schema.json`，`processed-schema.stamp` 保持原值未改，内核树本身未改动。后续修复 `"*-string$"` 后重新运行 `devices/check` 会按 stamp 自动重建缓存。

## 2. 内置 DTB 解包核对

DTB 来源：`build-infiniti/arch/arm64/boot/dts/qcom/kaanapali-oneplus-infiniti.dtb`（168995 字节；`artifacts/` 中不含单独 dtb，只有 Image/System.map/kernel.config）。使用 `dtc -I dtb -O dts` 反编译核对：

- 根节点：`model = "OnePlus 15 (infiniti)"`；`compatible = "oneplus,infiniti", "qcom,kaanapali"`。
- 面板节点 `panel@0`：`compatible = "oneplus,infiniti-ad296", "oneplus,infiniti-ac180", "oneplus,infiniti-aa601"`（三者齐全，顺序与 0020 一致）；`phandle = <0x96>`；未静态写入 `oneplus,panel-name`（按设计由 handoff 在运行时写入）。
- `/chosen/fdt-handoff`：
  - `stock-compatible = "qcom,canoe"`
  - `stock-model = "Qualcomm Technologies, Inc. Canoe MTP,infiniti"`
  - `stock-bootargs = "oplusboot.prjname=24831", "oplusboot.prjname=24863"`
  - `keep-initrd;`
  - 子节点 `panel-name-string`：`stock-path = "/chosen"`、`stock-property = "bootargs"`、`stock-key = "msm_drm.dsi_display0="`、`stock-delimiter = ":"`、`target = <0x96>`（即 `panel@0`）、`target-property = "oneplus,panel-name"`。
- `wcn7860-pmu`（0017a）：
  - `compatible = "qcom,wcn7860-pmu"`；`qcom,qmp = <0xc4>`（指向 `aoss_qmp`）。
  - `qcom,aoss-pdc-config` 四条 entry 全部在 DTB 中：
    - `{class: wlan_pdc, ss: rf, res: S2J1.m, enable: 1}`
    - `{class: wlan_pdc, ss: rf, res: S2J1.v, enable: 1}`
    - `{class: wlan_pdc, ss: rf, res: S2J1.v, upval: 876}`
    - `{class: wlan_pdc, ss: rf, res: S2J1.v, dwnval: 876}`
- 0018 音频节点：
  - `sound`：`compatible = "qcom,kaanapali-sndcard", "qcom,sm8450-sndcard"`，`model = "OnePlus-15"`。
  - `audio-routing` 含 `IN1_HPHL/HPHL_OUT`、`IN2_HPHR/HPHR_OUT`、`AMIC1`–`AMIC5` 到各 `MIC BIAS`、`TX SWR_INPUT0`–`3` 到 `ADC1`–`4_OUTPUT`，以及 `VA DMIC0`–`3` 到 `VA MIC BIAS1`/`MIC BIAS3`。
  - `audio-codec`（`qcom,wcd9395-codec`, `qcom,wcd9390-codec`）：MBHC 阈值 `qcom,mbhc-buttons-vthreshold-microvolt`（130000/131000/253000/425000/426000…）、`qcom,mbhc-headset-vthreshold-microvolt = 2600000`、`qcom,mbhc-headphone-vthreshold-microvolt = 112000`、`qcom,hphl-jack-type-normally-closed`、`qcom,ground-jack-type-normally-closed`。
  - `wcd-playback-dai-link`（link-name `WCD Playback`）：codec `wcd939x 0` + `swr1 0` + `lpass_rxmacro 0`；cpu `q6apmbedai RX_CODEC_DMA_RX_0`；platform `q6apm`。
  - `va-dai-link`（link-name `VA Capture`）：codec `lpass_vamacro 0`；cpu `q6apmbedai VA_CODEC_DMA_TX_0`；platform `q6apm`。
  - `lpass_vamacro`：`pinctrl-0` 引用 `dmic01_default`、`dmic23_default`，`qcom,dmic-sample-rate = <4800000>`（反编译显示为 `"\0I>"`，即 0x493e00）。
  - `lpass_wsa2macro` 与 `lpass_wsamacro` 均为 `status = "disabled"`。
  - USBSS 图：`typec-mux@e`（`qcom,wcd9395-usbss`）`port@1` endpoint（`phandle = <0x1ef>`）与 `audio-codec` endpoint（`phandle = <0x65>`）通过 `remote-endpoint` 互相指向；`port@0` 仍连 pmic glink。
  - 另外 `System.map` 中存在 `fdt_handoff_string` / `fdt_handoff_match`，确认 0020 的 `-string` handoff 代码已编入 Image。
- 敏感数据检查：
  - 反编译文本中 `serial` 仅出现于 `serial@a9c000`、`serial@1990000`、`serial@1994000` 节点名、`serial1` alias 以及 USB `snps,*` 属性；没有 `PanelSN`、`serialno`、`serial-number`、`androidboot.serial*` 等属性。
  - `/chosen/bootargs` 为通用启动参数；`stock-bootargs` 仅含 `oplusboot.prjname=24831/24863`，无面板序列号或个人路径。
  - 二进制 DTB 的可打印字符串中未发现 PanelSN/序列号样式内容。

## 3. boot 镜像、tail 与 SHA256

### 3.1 镜像与头部

| 项目 | daily | debug |
| --- | --- | --- |
| 文件 | `releases/local-infiniti/boot-daily.img` | `releases/local-infiniti/boot-debug.img` |
| 大小 | 100663296（96 MiB） | 100663296（96 MiB） |
| SHA-256 | `c3715a73817c0520bfc52e0e04b3fb3709c43ec51c73c50b43db2ed53e111a99` | `4d0508508128f9627826fe5aed6911384b126a3884863bc200c347951aff6f8e` |
| `avbtool verify_image` | 通过；NONE footer，boot sha256 校验 75673600 字节 | 通过；NONE footer，boot sha256 校验 77053952 字节 |
| `unpack_bootimg` | ANDROID!，header v4，kernel 50846208，ramdisk 0，signature 0 | ANDROID!，header v4，kernel 52226560，ramdisk 0，signature 0 |
| 通用头信息 | os version 17.0.0，patch level 2026-11，cmdline 空 | 相同 |
| 内核版本 | `Linux 7.3.10`，`#18 SMP PREEMPT Fri Dec 25 09:50:10 CST 2026` | `Linux 7.3.10`，`#12 SMP PREEMPT Fri Dec 25 09:51:34 CST 2026` |

- `SHA256SUMS` 校验：`releases/local-infiniti/` 顶层与 `daily/`、`debug/` 子目录的 `sha256sum -c` 全部 `OK`（覆盖 boot 镜像、`tail.erofs`、`artifacts/Image`、`artifacts/kernel.config`）。
- 解包出的 `kernel` 与 `build-infiniti/arch/arm64/boot/Image`（daily）、`build-infiniti-debug/arch/arm64/boot/Image`（debug）以及对应 `artifacts/Image` 逐字节一致。
- 四个 Image（两个构建目录 + 两个 artifacts）均包含当前 168995 字节的内置 DTB 字节流。
- `artifacts/kernel.config` 与对应构建目录 `.config` 逐字节一致（daily/debug 各一致）。
- daily 与 debug 的配置差异仅 5 项：`CONFIG_LOG_BUF_SHIFT` 17→19、`CONFIG_USB_F_ACM_CONSOLE` n→y、`CONFIG_PSTORE_DEFAULT_KMSG_BYTES` 10240→1048576、`CONFIG_PSTORE_FTRACE` n→y、`CONFIG_PRINTK_CALLER` n→y。

### 3.2 tail.erofs 内容

`tail.erofs` 以只读 loop 挂载检查（erofs-utils 1.4 的 `fsck.erofs` 无文件列表选项）：

- 大小均为 24821760 字节；SHA-256：daily `bc1fae6c20f78e2786939436c5482831612afdf517b3926cf0808d4e0c701f67`，debug `175b2bcbd86a66a68560c4f799daf7ad843858117d289d7d8b769952a46a7db3`。
- 每个 tail 共 1006 个文件：969 个 `.ko.zst` 模块、13 个固件文件，加 `config`、`System.map`、`modules.*`、`denial/`、`dmail/`、`systemd/`、`phone.conf`、`stock-firmware.conf`/`.sha256`、`libexec/stock-firmware` 等。
- 模块文件集合与对应 `modules-root/lib/modules/7.3.10/` 一致（module 数均为 969）；daily 与 debug 的 tail 文件列表相同，但因内核配置/构建不同，模块、`config`、`System.map` 哈希不同（符合预期）。
- key 模块存在：
  - Wi-Fi/蓝牙：`kernel/drivers/net/wireless/ath/ath12k/ath12k.ko.zst`、`wifi7/ath12k_wifi7.ko.zst`、`kernel/drivers/bluetooth/hci_uart.ko.zst`、`btqca.ko.zst`
  - NFC：`kernel/net/nfc/nfc.ko.zst`、`nci/nci.ko.zst`、`kernel/drivers/nfc/nxp-nci/nxp-nci.ko.zst` 与 `nxp-nci_i2c.ko.zst`（DT 中 `nfc@28` 为 `nxp,nxp-nci-i2c`）
  - 音频：`snd-soc-wcd939x.ko.zst`、`snd-soc-wcd-mbhc.ko.zst`、`snd-soc-wcd-common.ko.zst`、`snd-soc-lpass-va-macro.ko.zst`、`snd-soc-lpass-rx-macro.ko.zst`、`snd-soc-tfa9865.ko.zst`、`q6apm-dai.ko.zst`、`q6apm-lpass-dais.ko.zst`、`q6prm.ko.zst`、`snd-q6apm.ko.zst`、`snd-soc-qcom-sdw.ko.zst`
  - 相机：`kernel/drivers/media/i2c/{ov50d40,s5kjn5,imx906,imx709,ak7375,dw9719}.ko.zst`、`kernel/drivers/media/platform/qcom/camss/qcom-camss.ko.zst`
  - 其他：`ir-spi.ko.zst`、`oplus-uff-fp.ko.zst`、`qcom-spmi-haptics.ko.zst`、`nu1669-charger.ko.zst`、`qcom-spmi-adc5-gen3.ko.zst` 等
- 相关内置项（kernel.config）：`CONFIG_DRM_PANEL_ONEPLUS_INFINITI_AA601=y`、`CONFIG_ARM64_FDT_HANDOFF=y`、`CONFIG_RPMSG_QCOM_GLINK_SMEM=y`、`CONFIG_QRTR=y`、`CONFIG_POWER_SEQUENCING_QCOM_WCN=y`、`CONFIG_PCI_PWRCTRL_PWRSEQ=y`、`CONFIG_LIRC=y`；`CONFIG_BT_HCIUART=m` 且 `CONFIG_BT_HCIUART_QCA=y`（QCA HCI 支持编入 `hci_uart.ko`，因此没有独立的 `hci_qca.ko`）。
- 固件（13 个，哈希均与 `vault/infiniti/firmware/tail/SHA256SUMS` 一致）：
  - `ath12k/WCN7860/hw2.0/{amss.bin,aux_ucode.bin,board.bin,m3.bin,qdss.cfg,regdb.bin}`（6）
  - `qca/{brhbtfw20.tlv,brhbtnv20.bin}`（2）
  - `qcom/{gen80200_aqe.fw,gen80200_gmu.bin,gen80200_sqe.fw}`（3）
  - `qcom/kaanapali/OnePlus/Infiniti/gen80200_zap.mbn`、`qcom/kaanapali/oneplus/infiniti-vendor/vpu40_2v.mbn`（2）
- tail 中不含 ADSP/CDSP/modem/IPA 固件；按 `stock-firmware.conf`，这些在启动时从手机 modem 分区绑定到 `qcom/kaanapali/oneplus/infiniti`（`release=Kaanapali.LA.1.0.r1-00850-STD.PROD-1`，要求 `adsp.mdt adsp_dtb.mdt modem.mdt modem_dtb.mdt ipa_fws.mdt`）。这部分内容无法仅凭 tail 离线核验，只验证了配置与哈希清单存在。

## 4. checkpatch

在 `linux-perpetua` 中对项目 `patches/` 的三个补丁执行：

```
scripts/checkpatch.pl --no-tree --color=never <patch>
```

| 补丁 | 结果 | 备注 |
| --- | --- | --- |
| `0017a-wcn7860-pmu-pdc.patch` | **0 errors, 0 warnings**，16 行 | 纯 DTS |
| `0018-audio.patch` | **0 errors, 0 warnings**，129 行 | 纯 DTS |
| `0020-panel-universal.patch` | **0 errors, 1 warning**，592 行 | `WARNING: DT binding docs and includes should be a separate patch`（位于 binding 与 DTS 交界处，第 157 行）；该补丁同时修改 binding、DTS、`fdt-handoff.c` 和面板驱动 |

- 0020 的 warning 属于补丁拆分/提交结构风格提示，不是代码错误；但 0020 同时引入了 §1 的 `"*-string$"` 非法正则（checkpatch 不检查 YAML 正则有效性）。

## 5. 结论汇总

### 通过

- 构建产物与发布产物一致：两个解包 kernel 与构建树 Image、`artifacts/Image` 逐字节一致；内核版本 7.3.10（daily #18 / debug #12）；四个 Image 均携带当前 168995 字节 DTB。
- 两个 boot 镜像的 AVB 校验（NONE footer + boot sha256）通过，镜像大小 96 MiB；所有 `SHA256SUMS` 校验通过。
- DTB 结构核对通过：根 model/compatible、面板三 compatible、`fdt-handoff/panel-name-string` 节点及 `target = <0x96>`、`wcn7860-pmu` 的 `qcom,qmp` 与四条 S2J1 `aoss-pdc-config`、0018 的 `wcd-playback-dai-link`/`va-dai-link`/DMIC/MBHC/USBSS 图、WSA macro disabled 均存在且值符合预期。
- DTB 中未发现 PanelSN/序列号等敏感数据；`oneplus,panel-name` 不在静态 DTB 中，仅通过 handoff 运行时写入。
- tail 内容完整：969 个模块 + 13 个固件；ath12k/hci_uart(QCA)/NFC/音频/相机/IR/UFF 等关键模块与 WCN7860/QCA BT/gen80200/VPU 固件均在；固件哈希与 vault 清单一致。
- `devices/check` 的其余检查与 17 个提交的 hygiene 检查在修正临时 binding 正则后全部通过；dt-schema 没有超出 3 条既有 `dt-schema.known` 的新 finding。
- `0017a`、`0018` checkpatch 均为 0 errors / 0 warnings。

### 失败 / 警告（当时遗留项；前两项已在后续提交处理）

1. **当时新增失败（0020 / `e8b41e959`），已修复**：`fdt-handoff.yaml` 的 `"*-string$"` 不是合法正则，`dt-mk-schema` 报 `re.error: nothing to repeat at position 0`，导致当时 HEAD 上带 dt-schema 的 `devices/check` 无法完成；`0020` 已改为 `".*-string$"`，并在 `082c5e5fb` 重跑 `devices/check infiniti` 全部 ok。
2. **当时新增失败（0020 / `e8b41e959`），已修复**：修正上述正则后，`devices/check` 报 `FAIL  fdt-handoff: panel-name-string: bad name or target`，因为脚本当时仅接受以 `-address` 结尾的 handoff 子节点；`panel-name-string` 的 `target = <0x96>` 本身有效。`devices/check` 已更新支持 `-string` 子节点（同时校验其必需字段与 target phandle），在 `082c5e5fb` 重跑通过。
3. **警告（0020）**：checkpatch 提示 DT binding 文档应拆分为单独补丁（仍为独立提交时的待处理项）。
4. **工具健壮性（devices/check）**：`processed_schema()` 在 `dt-mk-schema` 成功前就清空/打开 `processed-schema.json`，失败时会留下 0 字节缓存；建议先生成临时文件、成功后再替换。

### 无法离线验证

- 真机启动与硬件 probe：面板初始化/DSI/DSC/刷新率（AA601/AD296/AC180 实际识别）、触控、显示、音频播放/录音（WCD9395、DMIC、MBHC、USBSS 切换）、WCN7860 Wi-Fi/BT 以及 PMU PDC S2J1 时序、摄像头传感器、IR、UFF 指纹、充电/电量计、振动等。
- `/chosen/fdt-handoff` 运行时替换 bootloader 树、从 `msm_drm.dsi_display0=` 截取面板名、`stock-bootargs`/`keep-initrd` 行为，以及 bootloader 对本 boot 镜像/AVB footer 的实际接受情况。
- 模块在目标内核上的实际加载/签名/依赖（vermagic、模块签名、firmware 查找路径），以及启动时从 modem 分区挂载的 stock 固件内容（ADSP/CDSP/modem/IPA）。
- userspace（phonewave tail 中的 systemd 单元、dmail/denial 配置、stock-firmware 绑定）实际运行效果。
- 上述静态检查通过只能说明构建产物、DT 结构、AVB 与清单在离线层面自洽。当时快照（HEAD `3b0553505`）的两个 `devices/check` 新增失败已在 `082c5e5fb` 修复；当前 HEAD `55c180ba5`（含 `0022`）的 `devices/check` 全部 ok，新镜像 SHA-256 为 `1562eb59…`/`25844528…`（见 [`HARDWARE_ADAPTATION.md`](../HARDWARE_ADAPTATION.md) 第 1 节）。
