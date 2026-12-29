# Phonewave 与 rootfs 离线验证（infiniti / PLK110；含补丁应用与 main 迁移）

最后更新：2026-12-29（补充 Part 1 历史基线说明；原合并日期 2026-12-27）

> **基线说明（2026-12-29）**：Part 1 的内核/发布产物快照为 v7.3 期（`linux-perpetua` HEAD `3b0553505`，release `7.3.10`，2026-12-25）；当前内核基线为 `perpetua/v7.4`（kernel `7.4.0`，见 [`v74.md`](v74.md) Part 1）。Part 1 中的 `7.3.10` 模块路径、969 模块计数与 `denial-mobile-2026.12.20` 模板哈希均为历史证据，保留不变。

范围：在不刷机、不改共享 WSL 树的前提下，验证 Phonewave 候选补丁（0019/0021）的应用性、
Phonewave 自带离线测试、infiniti boot tail 与当前内核配置/笔记的对齐情况、rootfs 打包配置，
以及现有备份/vault 中 stock 音频、相机、触摸、指纹等数据的离线可用性。

审计输入（只读）：

- WSL `phonewave` 共享工作树：本地 `main` HEAD `eb8a16e`（`infiniti: include VPU firmware in boot tail`）
  + 13 项未提交 WIP（audio topology/UCM、dmail/feature-map、stock-firmware、`image/boot-tail` 等）；
  另有 `pr/infiniti-dmail` 分支 `b1491d2` 与独立 worktree `pr-phonewave/`。
- Phonewave 上游 `origin/main`：`01f2aba`（`git ls-remote` + 临时浅克隆到 `tmp-pwcheck/upstream` 验证）。
- 内核：`linux-perpetua/` HEAD `3b0553505`（本记录快照时点；包含 `c9c2de066` 0018 audio、
  `e8b41e959` 0020 panel、`3b0553505` 0017a WCN7860 PDC）；构建产物
  `releases/local-infiniti/daily/`（release `7.3.10`，2026-12-25 09:50 构建）。
  后续 `0022` 已将分支 HEAD 推进至 `55c180ba5`，不改变本文 phonewave/rootfs 侧结论。
- 私有输入：`vault/infiniti/`、`device-backup/`、`inspect/`、`refs/op15-modules/`。
  （以上均为工作区根下的相对路径，工作区包含 `phonewave/`、`linux-perpetua/`、`vault/` 等。该工作区快照为 v7.3 期状态；当前 v7.4 工作区见 [`v74.md`](v74.md) 与 [`external-usb-root.md`](external-usb-root.md)。）

所有实验均在 `tmp-pwcheck/` 的临时副本中进行；未修改共享
`phonewave/`、`vault/`、`linux-perpetua/` 或 `releases/`，实验后临时副本已清理
（`tail.erofs` 通过只读 loop 挂载检查）。

## 1. 结论摘要

| 项 | 结果 | 关键证据 |
| --- | --- | --- |
| 0019 应用性 | ✅ 可干净应用到 local-wip / local-clean（`eb8a16e`）/ upstream（`01f2aba`） | `git apply --check` rc=0；组合 `--check` rc=0；`git am` 在 local-clean 与 upstream 均成功 |
| 0021 应用性 | ✅ 可干净应用到 local-wip / local-clean / upstream | 同上；`git am` 在 local-clean（`70d1691`）与 upstream（`aecae9c`）成功 |
| Phonewave 自带测试 | ✅ 全部通过（三个副本一致） | `phonewave-tail` all checks pass；`phonewave-system-programs` all checks pass；`stock-firmware-lp` all passed |
| `braun` 单元测试（应用 0019 后） | ✅ 15 passed, 0 failed | `cargo test --locked --offline`；含 `sensor_profiles_parse`、`device_calibrations_parse` |
| braun 配置/语法校验 | ✅ 通过 | `zsh -n build-boot.sh`；`sh -n tools/phone-charge`；`sh -n dmail/feature-map` |
| 当前 daily tail inventory | ⚠️ 基本模块/固件对齐，但缺 2 类 WIP 产物 | 969 个 `.ko.zst`；Wi-Fi/BT/GPU/VPU/stock-firmware 齐；**无 `braun/`、无 `OnePlus-15-tplg.bin`** |
| 应用 0019 + WIP tail 重新打包 | ✅ 可生成并包含全部角色文件 | 临时 `image/boot-tail` 生成 23 MiB erofs；`braun/{imx906,ov50d40,s5kjn5}.toml` 已入 tail |
| 音频 topology/UCM | ⚠️ m4 可生成；缺 alsatplg 产物、UCM/拓扑仍有已知缺口 | `m4` rc=0，1708 行；WSL 无 `alsatplg`；HiFi 仅 Speaker/HDMI/Mic1/Mic2；无 DMIC/Headset/VoiceCall |
| 相机 | ✅ 0019 的 3 个 sensor profile + 3 个 role 已足够离线落地；标定值仍需真机 | `braun` 单测通过；tail 重新打包后 role 文件入 `/usr/lib/modules/7.3.10/braun/`（历史 v7.3.10 发布产物路径） |
| 指纹 | ❌ 用户态 tail 配置/TA 缺失 | 无 `fingerprint/sensor.conf`、无 TA、无 `denial/fingerprint.json`、`phone.conf` 无 `gatekeeper`/`secure-storage`/`keymint` |
| stock 音频 ACDB / voice | ❌ 离线不可用 | vault / device-backup / inspect 均无 vendor/odm/super 或 `*.acdb`；`voice.bin` 不能生成 |
| stock 相机/指纹标定（persist） | ✅ 离线可读（只读） | `device-backup/backup/persist.img` ext4，`debugfs` 可列 `/camera`、`/fingerprint`、`/display`、`/sensors`；值不公开 |
| 触摸固件 | ❌ 离线不可用（且主线不需要） | vendor/odm 未备份；主线 `synaptics_tcm_spi` 不 `request_firmware`；vendor 固件名 `AA601` |
| `0023` 补丁 | 无新建补丁，记录缺口与候选修复 | 见 §5：现有缺口均依赖未提交 WIP、alsatplg 构建或真机/私有数据，不满足“清晰且安全” |

## 2. 临时副本与补丁验证

### 2.1 副本准备

在 WSL 临时目录执行（共享树只读，复制后才操作）：

在工作区根（含 `phonewave/`、`linux-perpetua/`、`vault/` 等）执行：

```sh
rm -rf tmp-pwcheck
mkdir -p tmp-pwcheck
cd tmp-pwcheck
cp -a ../phonewave local-wip
git clone -q --no-hardlinks --branch main ../phonewave local-clean
git clone -q --depth 1 --branch main https://gh-proxy.com/https://github.com/denialwm/phonewave.git upstream
```

基线：`local-wip` = `eb8a16e` + 未提交 WIP；`local-clean` = `eb8a16e`；`upstream` = `01f2aba`。
补丁从本工作树 `patches/0019-*.patch`、`patches/0021-*.patch` 传入临时目录。

### 2.2 apply / am 结果

对三个基线分别执行 `git apply --check`（单补丁及两补丁合并）：

| 副本 | HEAD | dirty | `apply --check 0019` | `apply --check 0021` | 合并 check | `git am 0019 0021` |
| --- | --- | --- | --- | --- | --- | --- |
| `local-wip` | `eb8a16e` | 13 | rc=0 | rc=0 | rc=0 | 未做（工作树脏）；`git apply` 两补丁成功 |
| `local-clean` | `eb8a16e` | 0 | rc=0 | rc=0 | rc=0 | 成功：`7694764`（0019）、`70d1691`（0021） |
| `upstream` | `01f2aba` | 0 | rc=0 | rc=0 | rc=0 | 成功：`fa96563`（0019）、`aecae9c`（0021） |

结论：0019、0021 对本地基线、本地 WIP 和 upstream `01f2aba` 均无冲突；两个补丁彼此独立，
可分别 `am`。

### 2.3 Phonewave 离线测试与校验

在应用补丁后的三个副本上分别执行：

```sh
sh image/tests/phonewave-system-programs   # phonewave-system programs: all checks pass
sh image/tests/phonewave-tail             # phonewave-tail: all checks pass
sh image/tests/stock-firmware-lp          # ok ... all passed
```

- `local-wip`：三项全部通过，rc=0。
- `local-clean`：三项全部通过，rc=0。
- `upstream`：三项全部通过，rc=0。

语法与配置：

```sh
zsh -n devices/infiniti/boot/build-boot.sh        # rc=0
sh -n tools/phone-charge                          # rc=0（应用 0021 后）
sh -n devices/infiniti/boot/tail/dmail/feature-map  # rc=0
```

`braun` 单元测试（`local-wip` 已应用 0019，`services/camera/braun`）：

```sh
PATH="$HOME/.cargo/bin:$PATH" cargo test --locked --offline
# test result: ok. 15 passed; 0 failed; 0 ignored
# 包含 profile::tests::sensor_profiles_parse ... ok
#      profile::tests::device_calibrations_parse ... ok
```

说明：WSL 默认 PATH 中 `cargo` 为 `1.82.0-dev`，不认识 `edition = "2024"`；改用 `~/.cargo/bin`
的 `1.99.1` 后通过。依赖已在 `~/.cargo` 缓存，最终使用 `--offline` 完成。

`tools/phone-charge`（0021）伪造 sysfs 根测试：

```sh
PHONE_CHARGE_ROOT=$PWD/fake sh tools/phone-charge --local
PHONE_CHARGE_ROOT=$PWD/fake sh tools/phone-charge --local 1
sh tools/phone-charge --help
```

- 快照输出包含 battery（status/capacity/voltage/current/temp）、usb（`[PPS]` 消解为 `PPS`）、
  `nu1669-wireless/tx_state`、`usb_conn` 热区、`qcom_battmgr` 模块等字段；与脚本设计一致。
- 逐秒模式输出表头 + 一行采样；`--help` 输出用法并返回 2（预期）。

Topology（m4 阶段可离线验证；`alsatplg` 当前 WSL 不存在）：

```sh
m4 -I services/audio/topology devices/infiniti/audio/topology/OnePlus-15.m4 > OnePlus-15.conf
# rc=0, 1708 行, m4 stderr 0 字节
```

生成的 conf 含 3 个 PCM（MultiMedia1/2/3）、3 个后端设备子图（PRIMARY_MI2S_RX、
TX_CODEC_DMA_TX_3、DISPLAY_PORT_RX_0）及对应 mixer graph；`build-boot.sh` 过滤的 3 个
kernel DAI widget 名（`Primary MI2S Playback`、`TX_CODEC_DMA_TX_3 Capture`、
`DISPLAY_PORT_RX_0 Playback`）在 conf 中都存在。因 WSL 无 `alsatplg`，未生成
`OnePlus-15-tplg.bin`，也未做 alsatplg 语法/字节级校验（见 §3.3、§6）。

### 2.4 应用 0019 后的 tail 重新打包模拟

在临时目录把 `local-wip`（含 0019 + WIP）的 `devices/infiniti/boot/tail` 与 vault 固件放到 staging，
再直接调用 `image/boot-tail`（daily release `7.3.10` 的 `modules-root`）：

```sh
local-wip/image/boot-tail ../../releases/local-infiniti/daily \
    tail-stage/device tail-test.erofs
# tail-test.erofs: 7.3.10, 23 MiB
mount -o loop,ro tail-test.erofs tail-test-mnt
```

挂载检查结果：

- `braun/imx906.toml`、`braun/ov50d40.toml`、`braun/s5kjn5.toml` 已进入 tail。
- `dmail/device.toml`、`dmail/feature-map`（可执行）、`systemd/system/dmail.service.d/10-feature-map.conf`、
  `systemd/system/oplus-feature-map.service` 均在 tail。
- `firmware/` 含 13 个文件：ath12k WCN7860 6 个、qca `brhbtfw20.tlv`/`brhbtnv20.bin`、qcom GPU 3 个、
  `qcom/kaanapali/OnePlus/Infiniti/gen80200_zap.mbn`、`qcom/kaanapali/oneplus/infiniti-vendor/vpu40_2v.mbn`。
- 无 `firmware/qcom/kaanapali/OnePlus-15-tplg.bin`（`image/boot-tail` 本身不运行 m4/alsatplg；
  topology 由 `devices/infiniti/boot/build-boot.sh` 添加）。
- 无 `OnePlus-15-voice.bin`（原厂 ACDB 不在 vault）。

## 3. Phonewave boot tail 与内核配置对齐审计

### 3.1 当前 `releases/local-infiniti/daily/tail.erofs` 实际内容

只读挂载 `daily/tail.erofs` 检查：

- 模块：969 个 `.ko.zst`。与本机相关的模块均在：`ath12k.ko.zst`、`ath12k_wifi7.ko.zst`、
  `hci_uart.ko.zst`、`btqca.ko.zst`、`bluetooth.ko.zst`、`nxp-nci.ko.zst`、`nxp-nci_i2c.ko.zst`、
  `snd-soc-sc8280xp.ko.zst`、`snd-soc-wcd939x.ko.zst`、`snd-soc-wcd939x-sdw.ko.zst`、
  `snd-soc-tfa9865.ko.zst`、`snd-soc-lpass-{rx,tx,va}-macro.ko.zst`、`snd-q6apm.ko.zst`、
  `q6apm-dai.ko.zst`、`q6apm-lpass-dais.ko.zst`、`q6prm*.ko.zst`、`qcom-camss.ko.zst`、
  `imx906/imx709/s5kjn5/ov50d40.ko.zst`、`ak7375/dw9719.ko.zst`、`at24.ko.zst`、
  `oplus-uff-fp.ko.zst`、`qcom-spmi-haptics.ko.zst`、`synaptics_tcm_spi.ko.zst`、`ir-spi.ko.zst`、
  `nu1669-charger.ko.zst`、`qcom_battmgr.ko.zst`、`fastrpc.ko.zst`、`oplus-project.ko.zst` 等。
- 固件：13 个文件（§2.4 列表），均与 DTS/驱动文件名一致：
  - Wi-Fi：`firmware/ath12k/WCN7860/hw2.0/{amss.bin,aux_ucode.bin,board.bin,m3.bin,qdss.cfg,regdb.bin}`；
  - BT：`firmware/qca/brhbtfw20.tlv`、`firmware/qca/brhbtnv20.bin`；
  - GPU/VPU：`firmware/qcom/gen80200_{sqe.fw,gmu.bin,aqe.fw}`、
    `firmware/qcom/kaanapali/OnePlus/Infiniti/gen80200_zap.mbn`、
    `firmware/qcom/kaanapali/oneplus/infiniti-vendor/vpu40_2v.mbn`。
- `phone.conf`：`modem=dmail`、`sensors=adsp`、`runtime-pm-auto=a600000.usb,88e8000.phy`。
- `stock-firmware.conf`：`partition=modem`、`folder=image`、
  `target=qcom/kaanapali/oneplus/infiniti`、
  `required="adsp.mdt adsp_dtb.mdt modem.mdt modem_dtb.mdt ipa_fws.mdt"`。
- 缺失（按当前 WIP + 内核应有但 daily tail 没有）：`braun/` 角色文件（0019 未应用/未重建）、
  `firmware/qcom/kaanapali/OnePlus-15-tplg.bin`（topology 未构建进 tail）、`OnePlus-15-voice.bin`；
  UCM 不在 tail（属于 rootfs 包 `alsa-ucm-phonewave`）。

### 3.2 子系统对照（tail / config / 服务 / udev）

| 子系统 | 内核配置与 DTS / 模块 | tail 固件与配置 | 用户态/包 | 结论 |
| --- | --- | --- | --- | --- |
| Wi-Fi（WCN7860 / ath12k） | `CONFIG_ATH12K=m`；`pci:v000017CBd0000110E -> ath12k_wifi7`；DT `wifi@0` 无 `firmware-name` | `ath12k/WCN7860/hw2.0/` 6 文件；vault `SHA256SUMS` 中 13 个 payload 哈希均一致（清单含自条目 caveat，见 §3.3）；无 `board-2.bin`（驱动回退 `board.bin`） | `image/packages/base` 含 wpa_supplicant/iw/wireless-regdb；`radio-addr` 给 Wi-Fi/BT MAC | 基本齐；`board-2.bin` 未打包，通用 BDF 是否适配 PLK110 待真机射频确认 |
| 蓝牙（hci_qca / Brahma） | `CONFIG_BT_HCIUART_QCA=y`、`BT_QCA=m`；DT `firmware-name = "brhbtnv20.bin", "brhbtfw20.tlv"`；alias `qcom,wcn7860-bt -> hci_uart` | `qca/brhbtfw20.tlv`、`qca/brhbtnv20.bin`；文件名与 DT 顺序一致（[0]=NVM，[1]=patch） | `bluetooth.service` 预设启用；`radio-addr-bluetooth` 写 BD 地址 | 齐；stock 另有 per-board NVM / Peri，未打包，通用 NVM 待真机灵敏度确认 |
| NFC（NXP SN220T） | `CONFIG_NFC_NXP_NCI_I2C=m`；alias `nxp,nxp-nci-i2c -> nxp_nci_i2c`；DT i2c21 0x28 GPIO34/35/75 | 无 NFC 固件需求（用户态触发） | `neard` 在 `image/packages/phonewave:53`，recipe 安装 udev 规则 | 齐（FEATURES 记录 devices-19 已工作） |
| 扬声器/DP 音频/麦克风（audio） | `CONFIG_SND_SOC_SC8280XP=m`、`WCD939X=m`、`TFA9865=m`、`LPASS_{RX,TX,VA}_MACRO=m`、`DRM_MSM_DP=y`；DT 已有 `speaker-playback`、`wcd-capture`、`va-dai-link`、`dp-dai-link`；alias `qcom,kaanapali-sndcard -> snd_soc_sc8280xp`、`nxp,tfa9865`、`wcd9395-codec` | **无 `OnePlus-15-tplg.bin`**（build-boot.sh 的 m4+alsatplg 步骤不在当前 daily 打包路径）；无 `OnePlus-15-voice.bin`；`phone.conf` 无 `audio-pd=adsp` | UCM `OnePlus-15/HiFi.conf` 已写 Speaker/HDMI/Mic1/Mic2（WIP 未提交）；`conf.d` 仅 HiFi，无 VoiceCall；`callaudio`、`alsa-ucm-phonewave` 在 package 列表；WirePlumber `51-phone-audio.conf:18,43,55` 匹配 `alsa_card.platform-sound` | ⚠️ 缺口较多：topology 未入 tail；UCM 无 TFA 槽位设置、无 DMIC/Headphones/Headset；topology 无 VA/RX 设备；无 voice profile/VoiceCall；无 audio-pd |
| 相机（braun） | `CONFIG_VIDEO_{IMX906,IMX709,S5KJN5,OV50D40,QCOM_CAMSS}=m`、`VIDEO_AK7375/DW9719=m`、`EEPROM_AT24=m`；alias 全部含 `sony,imx906`、`sony,imx709`、`samsung,s5kjn5`、`ovti,ov50d40`、`ak7375`、`dw9719` | 0019 的 3 个 sensor profile（`services/camera/braun/sensors/{imx906,imx709,s5kjn5}.toml`）与 3 个 role 文件（`devices/infiniti/boot/tail/braun/{imx906,ov50d40,s5kjn5}.toml`）**当前 daily tail 无 `braun/`**；应用 0019 重新打包后可入 tail | `braun` 在 `image/packages/phonewave:27`；`Makefile` 安装 `sensors/*.toml`；`profile.rs` 测试通过 | ⚠️ 0019 本身完整可落地；需应用/重建 tail；zoom/对焦/CCM/LSC 需真机标定 |
| 指纹（OPLUS UFF） | `CONFIG_OPLUS_UFF_FP=m`；DT `oneplus,infiniti-fingerprint`；alias 匹配；tail 有 `oplus-uff-fp.ko.zst` | **无** `fingerprint/sensor.conf`、无签名 TA（`firmware/<family>/...elf`）、无 `denial/fingerprint.json`；`phone.conf` 无 `gatekeeper`/`secure-storage`/`keymint` | `libfprint-phonewave`、`fingerprint-phonewave`、`phonewave-gatekeeper`、`qcom-keymint` 均在 package 列表 | ❌ 缺用户态配置与 TA；需从 vendor/odm 确认传感器 worker/TA/Project 与 mark 位置 |
| dmail / feature-map | `CONFIG_QCOM_OPLUS_PROJECT=m`；DT `oneplus,project-info`；alias `oneplus,project-info -> oplus_project`；tail 有 `oplus-project.ko.zst` | tail 已有 `dmail/device.toml`、`dmail/feature-map`、`systemd/system/oplus-feature-map.service`、`dmail.service.d/10-feature-map.conf`；`phone.conf modem=dmail`；`feature-map` 可执行 | `dmail` 在 package 列表；`phonewave-tail` 测试已验证 `modem=dmail` 规则与 unit 存在 | ✅ 打包/DT 对齐；`oplusreserve1` 的 XML 只能在手机上读取，离线无法验证实际内容 |
| 触摸 | `CONFIG_TOUCHSCREEN_SYNAPTICS_TCM_SPI=m`；alias `syna,s3910 -> synaptics_tcm_spi`；DT `syna,s3910` | tail 有 `synaptics_tcm_spi.ko.zst`；**无触摸固件**（驱动不 `request_firmware`） | `device.toml [touch]` 匹配 | ✅ 主线不需要固件；vendor 固件 `AA601` 未备份，仅影响离线刷写/恢复 |
| 充电/外设 | `CHARGER_NU1669=m`、`BATTERY_QCOM_BATTMGR=m`、`SENSORS_QCOM_SPMI_BCL=m`、`QCOM_SPMI_ADC5_GEN3=m`、`IR_SPI=m`、`OPLUS_UFF_FP=m`、`QCOM_OPLUS_PROJECT=m` | 对应模块均在 tail；alias 匹配 `nuvolta,nu1669`、`qcom,pmih0108-bcl`、`qcom,pmh0101-bcl`、`ir-spi-led`、`qcom,spmi-haptics` | `battery-stats`、`usb-sleep-inhibit`、`battery` hwdb 在 rootfs/package | ✅ 模块/固件无需额外变化 |
| stock-firmware（ADSP/CDSP/modem/IPA） | DT `adsp.mdt/adsp_dtb.mdt/cdsp.mdt/cdsp_dtb.mdt/modem.mdt/modem_dtb.mdt/ipa_fws.mdt`，路径 `qcom/kaanapali/oneplus/infiniti/` | `stock-firmware.conf` 与 `.sha256` 含 7 个 `.mdt`；**`.sha256` 7 个哈希与 `device-backup/firmware-check`（slot B）全部一致，与 `firmware-check-a` 不同**；`required` 只列 5 项（未列 cdsp，但不影响启动） | `image/boot-tail` 复制 `libexec/stock-firmware`；boot 时从 modem 分区只读绑定 | ✅ 哈希/路径正确；注意备份时 `device-info.txt` 为 `slot=_b`，而 README 安装步骤写刷 `boot_a`/`init_boot_a`（slot A），存在启动槽与 tail 固件跨槽混配风险 |
| GPU / VPU | DTS `gen80200_*`、`OnePlus/Infiniti/gen80200_zap.mbn`、`oneplus/infiniti-vendor/vpu40_2v.mbn` | tail 内 5 个文件齐全；`vault/infiniti/firmware/tail/SHA256SUMS` 中 13 个 payload 哈希可校验（自条目 caveat 见 §3.3） | 无额外服务 | ✅ 齐 |

### 3.3 rootfs 与配置缺口

- **tail 构建路径不一致**：`devices/infiniti/boot/build-boot.sh:42-51`（Phonewave WIP）会在 m4 + alsatplg 后
  把 `OnePlus-15-tplg.bin` 放进 tail；但本项目的 `scripts/build-boot-local.sh`（`Project/PLK110-denial/scripts/build-boot-local.sh`
  与 `repo/scripts/build-boot-local.sh`）只做
  `cp -a TAIL_DIR` + `cp -a FIRMWARE_TAIL_DIR` 后直接调用 `image/boot-tail`，没有 m4/alsatplg 步骤，
  也没有把 topology 放进 `FIRMWARE_TAIL_DIR`。因此当前 `daily`/`debug` tail 都没有
  `firmware/qcom/kaanapali/OnePlus-15-tplg.bin`。这是需要修复的构建缺口（另见 §6 与 finding）。
- **vault 固件 `SHA256SUMS` 自条目 caveat**：`vault/infiniti/firmware/tail/SHA256SUMS` 首行是
  `e3b0c442...  ./SHA256SUMS`（空文件哈希自条目），其余 13 个固件 payload 哈希均正确。直接在该目录执行
  `sha256sum -c SHA256SUMS` 会因自条目 exit 1；Phonewave WIP 的
  `devices/infiniti/boot/build-boot.sh:39` 使用未过滤的 `sha256sum -c --quiet SHA256SUMS`，复用时会中止。
  `repo/scripts/build-boot-local.sh:389` 用
  `awk '$2 != "SHA256SUMS" && $2 != "./SHA256SUMS"' SHA256SUMS | sha256sum -c --quiet -` 过滤自条目，
  13 个 payload 校验通过。修复 WIP `build-boot.sh` 时应采用同样过滤（或从清单移除自条目）。
- **UCM 在 rootfs 包而非 tail**：`image/recipes/alsa-ucm-phonewave/PKGBUILD` 把
  `services/audio/ucm/ucm2` 整体安装到 `/usr/share/alsa/ucm2`；`image/packages/phonewave:12` 含该包。
  目前 releases 只有 boot 镜像，没有 `userdata.img` 或 rootfs 镜像，离线只能验证配方与文件内容，
  无法验证 rootfs 构建产物中 `OnePlus-15.conf` 是否已安装（需重打 `alsa-ucm-phonewave` 并装到手机）。
  `services/audio/ucm/ucm2/conf.d/kaanapali/OnePlus-15.conf` 目前只有 HiFi；`HiFi.conf` 只有
  Speaker/HDMI/Mic1/Mic2（`:87`、`:120`、`:148`、`:189`），无 VoiceCall。
- **音频功能缺口（与 `notes/audio.md` 一致）**：
  - `HiFi.conf` Speaker 的 `EnableSequence`（`:87-97`）未设置 TFA9865 的 `Top Amp Input`=Left /
    `Bottom Amp Input`=Right（`:18-20` 注释明确说保持驱动默认；原厂通道映射需补）。
  - 无 DMIC（VA macro）设备；无 `Headphones`/`Headset` 设备；topology 也没有
    `VA_CODEC_DMA_TX_0`、`RX_CODEC_DMA_RX_0` 设备子图与 MultiMedia4。
  - 无 `devices/infiniti/audio/voice.toml`、无 `OnePlus-15-voice.bin`、无 `VoiceCall.conf`、
    无 `conf.d` 的 `SectionUseCase."Voice Call"`；`build-boot.sh` 未调用 `voiceprofile.py`。
  - `phone.conf` 无 `audio-pd=adsp`（nx809j 有；`services/dsp/fastrpc/tail-units` 规则存在；
    `fastrpc-dsp-partition` 只找 `/dev/disk/by-partlabel/dsp[_a/b]`。FEATURES.md 记录 infiniti 的
    cdsprpcd 从 `dsp_a` 取 stock shells，说明该分区存在，但 AudioPD listener 在 infiniti 上的
    实际启动/共存仍需真机验证）。
- **指纹缺口**：`devices/infiniti/boot/tail/` 无 `fingerprint/` 与 `denial/fingerprint.json`；
  `phone.conf` 无 `gatekeeper`/`secure-storage`/`keymint`。可参考 `devices/nx809j/boot/tail/`（Goodix 超声）
  与 `devices/rtwo/boot/tail/`，但必须先确认 stock 的 TA 文件名、`Project=`、worker（`uff` vs `goodix`）、
   标定目录与屏下位置；`FEATURES.md:671` 记录为 “Goodix ultrasonic behind OPLUS UFF in QTEE”，
   而 `notes/hardware.md` Part 2 指出 binding 与 persist 文件名的歧义尚未消除。stock vendor ramdisk 中可见
   `oplus_bsp_uff_fp_driver.ko`（确认 UFF 平台），但 TA 与 worker 仍需 vendor/odm。
- **设备事实小差异**：`devices/infiniti/device.toml:9` 的 `panel = "oneplus,infiniti-panel"` 与 DT 实际
  compatible（`oneplus,infiniti-ad296`, `...-ac180`, `...-aa601`）不一致；当前 Phonewave 代码不读取该
  字段（仅 `image/boot-list` 读取 `[boot]`），属文档/事实字段陈旧，无运行时影响。
- **package 列表**：`image/packages/phonewave` 已包含 `alsa-ucm-phonewave`、`callaudio`、`dmail`、
  `hexagonrpcd`、`fastrpc-audio`、`steinerd`、`braun`、`neard`、`libfprint-phonewave`、
  `fingerprint-phonewave`、`qcom-keymint`、`phonewave-gatekeeper`；base 包含 wpa_supplicant/iw/
  wireless-regdb/bluez；WirePlumber `51-phone-audio.conf` 已匹配 `alsa_card.platform-sound`。
- **未安装/未提交项**：Phonewave 共享树的 audio topology/UCM、dmail/feature-map/systemd、README、
  `image/boot-tail` 等仍是未提交 WIP；其中 `devices/infiniti/boot/tail/dmail/feature-map` 与
  `systemd/` 是 untracked，应用 0019/0021 不会替代它们。

## 4. Stock 数据离线可用性

### 4.1 离线可读（现有备份/vault 中）

| 数据 | 离线位置/格式 | 可提取内容（只列出路径，不记录任何序列号/标定值） | 状态 |
| --- | --- | --- | --- |
| 相机校准 | `device-backup/backup/persist.img`（ext4，只读 `debugfs` 可列） | `/camera/`：`eeprom_infinitimain_eeprom.bin`、`eeprom_infinitiultrawide_eeprom.bin`、`eeprom_infinititele_eeprom.bin`、`eeprom_infinitifront_eeprom.bin`、`rear_/front_*_camera_eeprom_data.bin`、`*_camera_info.bin`、`*_camera_af_code.json`、`*_camera_SN.bin`、`master.bin`、`wide.bin`、`tele.bin`、`LEDCalibrationData_back.bin`、`dual_calibration/`、`megvii/`、`mwStereoParams.bin`、`mtStereoParams*.bin`、`cam_tele_gyro_offset.txt`、`tof_result.json` 等；`/camera` 约 60 项 | ✅ 可用作后续 braun 标定/真机测量参考；主摄 QSC 由内核 AT24 直接从 nvmem 读取，braun 不解析这些厂商文件 |
| 指纹校准 | 同上 | `/fingerprint/fingerprint_cali.bin`（约 197 KB）、`fp_cali_serial_number.txt`（约 107 B）、`fphistory.txt`（约 258 KB）；只读挂载时由 `fingerprint` 包导入 | ✅ 离线可读；文件内容含设备私有信息，未导出/未在文档中记录 |
| 显示器 demura 校准 | 同上 | `/display/demura_config_*`、`demura_merged_config_*`、`demura_product_info.json`、`demura_publickey_*` | ✅ 可读（非本次主线必需） |
| 传感器注册 | 同上 | `/sensors/registry`、`/sensors/sns_reg_version`、`parsed_file_list.csv`、`cam_registry_dump.txt`、`sensors_list.txt` | ✅ 可读；`stock-sensors` 服务按需读取 |
| Wi-Fi/BT/GPU/VPU 固件 | `vault/infiniti/firmware/tail/`（13 个 payload 哈希与 `SHA256SUMS` 一致；自条目 caveat 见 §3.3）、`device-backup/vendor-fw/`、`device-backup/backup/{modem,bluetooth}_b.img` | ath12k WCN7860 6 文件、`qca/brhbtfw20.tlv`+`brhbtnv20.bin`、`qcom/gen80200_*`、`gen80200_zap.mbn`、`vpu40_2v.mbn` | ✅ 已打包入 tail |
| ADSP/CDSP/modem/IPA `.mdt` | `device-backup/backup/modem_{a,b}.img`（运行时由 `image/stock-firmware` 只读绑定）；`device-backup/firmware-check{,-a}` | 7 个 `.mdt`；`.sha256` 与 slot B (`firmware-check`) 一致，slot A 不同 | ✅ 运行时从当前启动槽读取；离线哈希可核对 |

### 4.2 离线不可用（需要真机只读提取或额外备份）

| 数据 | 现状与证据 | 影响/后续 |
| --- | --- | --- |
| 音频 ACDB / voice profile | vault 只有 `boot/`、`firmware/`、`stock/boot.img`；device-backup 仅 boot/init_boot/vendor_boot/dtbo/modem/bluetooth/persist/modemst；无 `vendor`/`odm`/`super` 镜像，工作区内未找到 `*.acdb`；`inspect/vendor_boot_b/vendor_ramdisk00`（LZ4）只有 stock 内核模块，无 ACDB | `OnePlus-15-voice.bin` 无法离线生成（`voicegen` 需要原厂 ACDB 文件）。需从手机 stock `/vendor/etc/acdbdata`、`/odm/etc/acdbdata`（或 OTA/super）只读提取到 vault 的 `infiniti/reference/stock-audio-b/...` 后再跑 `voicegen list` / `voiceprofile.py`，并补 `VoiceCall.conf`、`audio-pd=adsp` |
| 音频 stock 动态模块（可选） | `/run/dsp/adsp` 来自 `dsp` 分区；device-backup 未备份 `dsp` 分区；FEATURES 记录 CDSP 从 `dsp_a` 取 stock shells | 需要真机确认 `dsp_a` 内 `adsp/` 模块与 `adsprpcd_audiopd` 是否正常；不影响当前静态打包 |
| 触摸固件 | vendor/odm 未备份；stock vendor TP dtsi 声明 `firmware_name = "AA601"`；`inspect/vendor_boot_b/vendor_ramdisk00` 无触摸固件 | 主线 `synaptics_tcm_spi` 不请求固件，控制器自带 flash；仅当需要离线刷写/恢复控制器 bootloader 模式时才需从 vendor/odm 提取 |
| 指纹 TA / 传感器配置 | vendor/odm 未备份；tail 无 TA；vendor ramdisk 只有 `oplus_bsp_uff_fp_driver.ko`，无 TA/传感器配置 | 需从 stock `/vendor`/`/odm` 确认 Goodix/OPLUS UFF 的 TA 文件（如 `goodixfp64.elf`/`uff_gx.elf`）、`Project=`、`Worker=`、接触方式（optical/ultrasonic）与屏下位置，再写 `fingerprint/sensor.conf`、`denial/fingerprint.json` 并部署 TA |
| modem feature-map (`oplusreserve1`) | 备份列表无 `oplusreserve1` 分区镜像；`dmail/feature-map` 只能在运行时从 `/sys/class/block/sd*` 匹配 `PARTNAME=oplusreserve1` 读取 XML `<Feature>` 并写 `/sys/devices/platform/project-info/feature_map` | 离线无法验证 XML 内容；真机启动时按 unit 顺序写入，需检查 dmesg/IMEI 状态 |
| 真机 Android 只读提取 | 当前 Termux/WSL 均无 `adb`，未执行在线提取；设备当前运行 stock CP2A.260605.016（`device-info.txt` 记录 `slot=_b`） | 设备可连接时只读命令示例：`adb shell su -c 'ls -l /vendor/etc/acdbdata /odm/etc/acdbdata /vendor/firmware /odm/firmware /vendor/lib64/sensors'`；只拷贝所需文件到临时目录，不修改分区，不把序列号/IMEI/MAC/标定值写入公开仓库 |

## 5. 0023 补丁结论

本轮**不新增** `patches/0023-*.patch`。原因：审查候选项后没有同时满足“清晰、可离线验证、安全”的
Phonewave 修复，具体如下：

1. **UCM Speaker TFA 槽位设置**（`HiFi.conf:87-97` 补 `Top Amp Input`=Left / `Bottom Amp Input`=Right）：
   依据 `notes/audio.md` §3.1 是明确缺口，但目标文件 `services/audio/ucm/ucm2/Qualcomm/kaanapali/OnePlus-15/HiFi.conf`
   目前是共享树未提交 WIP，upstream `01f2aba` 中不存在；若在 0023 中整文件新建会与后续提交重复/冲突。
   建议在提交 audio UCM WIP 时一并补入（或单独基于 WIP 生成增量补丁）。
2. **DMIC / USB-C 耳机 / VoiceCall / topology VA、RX 子图**：需要 `alsatplg` 实际编译并检查
   topology 二进制；当前 WSL 无 `alsatplg`，且依赖原厂 ACDB 的 key/endpoint，不能作为安全离线补丁。
3. **`phone.conf` 增加 `audio-pd=adsp`**：`FEATURES.md` 记录 `dsp_a` 存在，但 `adsprpcd_audiopd` 与
   stock 动态语音模块在 infiniti 上的运行、以及与 q6apm 音频的共存未真机验证；且当前无 voice profile，
   暂不启用。
4. **指纹配置**：worker/TA/`Project=`/mark 位置依赖 vendor/odm 内容，无法离线猜测。
5. **相机标定**：0019 的 profile/role 已是完整补丁；zoom/对焦/CCM/LSC 需真机测量。

已验证的 0019/0021 本身无需修改；`braun` 单测与 Phonewave 测试均通过。真正需要改动的是构建脚本
（见 §3.3）与上述 WIP/真机数据依赖，已在 §6 列为后续动作，并按协议记录 finding。

## 6. 优先后续步骤

1. **落地 0019 + 0021**：在 Phonewave 树按序 `git am`（两者对 `eb8a16e`、WIP 与 `01f2aba` 均可干净应用）；
   重打 `braun` 包（`image/pack braun`）与 boot tail，确认 tail 内出现
   `/usr/lib/modules/7.3.10/braun/{imx906,ov50d40,s5kjn5}.toml` 与 `/usr/share/braun/sensors/*.toml`。
2. **修复 topology 构建链**：让 `scripts/build-boot-local.sh`（以及任何打包流程）在 tail staging 中执行
   `devices/infiniti/boot/build-boot.sh:47-51` 的 m4 + alsatplg 步骤，或直接复用 Phonewave 的
   `build-boot.sh`；在构建机安装 `alsa-utils`（提供 `alsatplg`），重建 daily/debug 镜像并验证
   `firmware/qcom/kaanapali/OnePlus-15-tplg.bin` 入 tail（预计仅 3 条 kernel DAI undefined 警告）。
3. **补全音频用户态**：提交 audio WIP 时修 Speaker 的 TFA9865 槽位；按 `notes/audio.md` §4 补
   DMIC/Headphones/Headset 设备与 topology 的 VA/RX 子图；从手机只读提取 stock ACDB 后生成
   `OnePlus-15-voice.bin` 与 `VoiceCall.conf`；确认 `dsp` 分区（`dsp_a` 已由 FEATURES 记录）后决定
   `audio-pd=adsp` 并真机验证通话/录音。
4. **指纹用户态**：从 stock vendor/odm 提取并确认 worker/TA/`Project=`/calibration 目录，补
   `devices/infiniti/boot/tail/fingerprint/sensor.conf`、TA 文件、`denial/fingerprint.json` 与
   `phone.conf` 的 `gatekeeper`/`secure-storage`/`keymint`；优先在真机验证 fprintd。
5. **相机**：应用 0019 后先跑 `braunctl list` 验证 4 个 sensor entity 与 role；以 persist `/camera` 的
   出厂信息（不公开具体值）作为真机测量起点，逐步补 `zoom`/`[focus]`/`[[ccm]]`/`[[shading]]`。
6. **dmail / modem**：提交 WIP 的 dmail 配置与 feature-map；真机启动后检查
   `oplus-feature-map.service`、`/sys/devices/platform/project-info/feature_map` 与 modem IMEI/网络状态；
   同时核对启动槽（slot A vs slot B）与 `stock-firmware.sha256`、Wi-Fi/BT/GPU 固件槽一致性。
7. **无线收尾**：若真机 Wi-Fi 射频/蓝牙灵敏度异常，再按 `notes/wireless.md` §3 生成 per-board
   `board-2.bin`/`brhbtnv20.bXX`；当前通用文件可启动，但未证实是 PLK110 校准值。
8. **rootfs 离线验证补全**：构建 `userdata.img` 或至少重新打 `alsa-ucm-phonewave` 包，验证
   `/usr/share/alsa/ucm2/conf.d/kaanapali/OnePlus-15.conf` 与 `HiFi.conf` 实际安装；检查
   `image/packages/phonewave` 的包在 rootfs 中已安装、WirePlumber 能识别卡名。


> **Part 1 历史快照说明（2026-12-25，基线 `eb8a16e`/`01f2aba`）**：本文件合并三份 phonewave 离线验证记录——Part 1 为 rootfs/tail/stock 数据离线检查，Part 2 为补丁 `0021`/`0024`/`0025` 的应用与工具测试（原 `notes/phonewave-offline-patches.md`），Part 3 为 2026-12-27 的 main 迁移（`0003`/`0019`/`0021`/`0024`–`0029`，基线 `a111eae5a`，原 `notes/phonewave-main-migration.md`）。Part 1 与后文冲突时以 Part 3 为准（例如音频 topology/UCM 草稿已由 `0027` 取代，原 HiFi 仅有 Speaker/HDMI/Mic1/Mic2；main 已迁移到 `a111eae5a`），历史表述保留作逐项证据。

---

## Part 2：Phonewave 离线补丁应用验证——0021 / 0024 / 0025（原 notes/phonewave-offline-patches.md）

日期：2026-12-25

范围：纯离线验证，不推送、不改共享 phonewave 树、不接触真机。在 WSL 的
`$WORKSPACE/phonewave`（本地 `main` 分支）做临时副本，测试将以下补丁单独及组合应用，
并运行语法检查、`--help`、`PHONE_CHARGE_ROOT` 伪造根测试与 `image/tests/*`：

- `patches/0021-phonewave-phone-charge.patch`
  （sha256 `2e7d51ff5f443f674ed95f66f7455f2a358ba1126236ffc26a38bf2d222cd409`）
- `patches/0024-phonewave-phone-display-color.patch`
  （sha256 `f189bc579b7e26a48ee619a97e059343ad9e474068eefee077efa6fd02f485ab`）
- `patches/0025-phonewave-usb-gadget-presets.patch`
  （sha256 `686b81fb21090fa853c9453066b4d171f2edee3351da0d74a9547691bce840f3`）

基线：WSL `$WORKSPACE/phonewave` 本地 `main` HEAD
`eb8a16e45bdb31b9ed2b04bc607d8cf63891a3ee`（`infiniti: include VPU firmware in boot tail`）。
该共享工作树有 13 项未提交 WIP；验证以其 `git clone --no-hardlinks --branch main` 的干净副本为主，
另复制一份含 WIP 的副本仅做 `git apply --check`。补丁从本工作树 `patches/` 复制到 WSL 临时目录。
工具环境：WSL `sh`、`zsh`、`git 2.34.1`、`python3`、`m4`；无 `alsatplg`（本组补丁不需要）。

### 1. 结论摘要

| 项 | 结果 | 关键证据 |
| --- | --- | --- |
| 单独 `git apply --check` | ✅ 三个补丁均 rc=0 | 干净 `main` `eb8a16e` 上 0021 / 0024 / 0025 分别通过 |
| 组合 `git apply --check` | ✅ rc=0（正序、逆序均通过） | `0021 0024 0025` 与 `0025 0024 0021` 都无冲突 |
| WIP 工作树兼容性 | ✅ rc=0 | 13 项未提交 WIP 副本上单独与组合 `--check` 均通过 |
| `git am`（组合顺序） | ✅ rc=0，三条提交依次生成 | `37003fa`、`4bed14b`、`33374d0` |
| 实际 `git apply` | ✅ 三个单补丁副本与组合副本均 rc=0 | `only0021` / `only0024` / `only0025` / `all` |
| `sh -n` / `zsh -n` | ✅ 全部 rc=0 | 4 个新增脚本，单补丁与组合副本均通过 |
| `--help` | ⚠️ 0021 / 0025 正常；**0024 多打印一行 `set -eu`** | 见 §4.1；0024 `usage()` 用了 `sed -n '2,10p'` |
| `PHONE_CHARGE_ROOT` 伪造根 | ✅ 快照与逐秒模式均正常，参数错误 rc=2 | 见 §4.2 |
| `phone-display-color` 合成 QDCM | ✅ `--local` / `--mode` / `--gamma-lut` / `--panel` 正常 | 见 §4.3；另观察到超 10-bit 表值会触发 Python `struct.error` |
| `image/tests/*` | ✅ 全部通过 | 基线 3 项；0025 后含 `phonewave-usb-gadget` 共 4 项，组合副本同 |
| 冲突 / 缺失文件 | 无冲突、无缺失依赖 | 0025 依赖的 `image/README.md`、`50-phonewave.preset` 均在 `eb8a16e`；`image/rootfs/etc/phonewave-system/` 由 0025 新建 |

### 2. 临时副本准备

在 WSL 执行（共享树保持只读，实验后 `tmp-m39/` 已删除）：

```sh
mkdir -p $WORKSPACE/tmp-m39/patches
cd $WORKSPACE/tmp-m39
git clone -q --no-hardlinks --branch main $WORKSPACE/phonewave base
cd base && git rev-parse HEAD
# eb8a16e45bdb31b9ed2b04bc607d8cf63891a3ee
# git status --short 行数：0
```

随后在临时目录建立四个副本（补丁文件在 `patches/`）：

```sh
cp -a base only0021; git -C only0021 apply $PWD/patches/0021-phonewave-phone-charge.patch
cp -a base only0024; git -C only0024 apply $PWD/patches/0024-phonewave-phone-display-color.patch
cp -a base only0025; git -C only0025 apply $PWD/patches/0025-phonewave-usb-gadget-presets.patch
cp -a base all
git -C all apply $PWD/patches/0021-phonewave-phone-charge.patch \
    $PWD/patches/0024-phonewave-phone-display-color.patch \
    $PWD/patches/0025-phonewave-usb-gadget-presets.patch
```

### 3. 应用性验证（`git apply --check` / `git apply` / `git am`）

#### 3.1 干净 `main`（`eb8a16e`）

```sh
git -C base apply --check ../patches/0021-phonewave-phone-charge.patch                 # rc=0
git -C base apply --check ../patches/0024-phonewave-phone-display-color.patch          # rc=0
git -C base apply --check ../patches/0025-phonewave-usb-gadget-presets.patch           # rc=0
git -C base apply --check ../patches/0021-...+../patches/0024-...+../patches/0025-...  # rc=0
git -C base apply --check ../patches/0025-...+../patches/0024-...+../patches/0021-...  # rc=0（逆序）
```

无任何 stderr 输出。

实际应用（各自独立副本）：

```text
apply 0021 rc=0
apply 0024 rc=0
apply 0025 rc=0
apply all rc=0
```

`git am` 组合副本 `all-am`：

```sh
git -C all-am am ../patches/0021-...patch ../patches/0024-...patch ../patches/0025-...patch
# rc=0
# 37003fa tools: add phone-charge
# 4bed14b tools: add phone-display-color
# 33374d0 usb-gadget: add gadget presets, off by default
```

#### 3.2 未提交 WIP 副本

```sh
cp -a $WORKSPACE/phonewave wip   # HEAD eb8a16e，13 项 dirty
git -C wip apply --check <0021>            # rc=0
git -C wip apply --check <0024>            # rc=0
git -C wip apply --check <0025>            # rc=0
git -C wip apply --check <0021> <0024> <0025>  # rc=0
```

### 4. 语法、`--help` 与功能测试

#### 4.1 `sh -n` / `zsh -n` 与 `--help`

对以下 4 个新增脚本（单补丁副本与 `all` 副本均测，全部无输出 rc=0）：

```sh
sh -n tools/phone-charge
sh -n tools/phone-display-color
sh -n image/rootfs/usr/lib/phonewave-system/usb-gadget
sh -n image/tests/phonewave-usb-gadget
zsh -n <同上 4 个文件>
```

`--help` 结果：

| 命令 | rc | 输出 |
| --- | --- | --- |
| `phone-charge --help` | 2 | 7 行用法（脚本头 `#` 注释摘录），无多余行 |
| `phone-charge`（无参数） | 2 | 同上用法 |
| `phone-charge --local abc` | 2 | 同上用法（非数字秒数被拒绝） |
| `phone-display-color --help` | 2 | 8 行用法后**多出一行 `set -eu`**（见下） |
| `phone-display-color`（无参数） | 2 | 9 行（含同一 `set -eu` 行） |
| `usb-gadget --help` | 2 | 4 行 usage（`list/status/start [PRESET]/stop`） |
| `usb-gadget list --help` | 2 | 同上 4 行 usage |

`phone-display-color --help` 实际输出末尾：

```text
  phone-display-color --local [--panel NAME] [--mode MODE] [--gamma-lut FILE]
      The same on this machine (DISPLAY_COLOR_ROOT overrides /).
set -eu
```

原因：`tools/phone-display-color:12` 的 `usage()` 使用 `sed -n '2,10p' "$0"`，但文件头注释只到第 8 行，
第 9 行是 `set -eu`、第 10 行空行。修复应为 `sed -n '2,8p'`（或调整范围）。已按协议记录 finding，
本任务范围仅限本笔记，不修改补丁。

#### 4.2 `PHONE_CHARGE_ROOT` 伪造 sysfs 根测试（0021）

在 `only0021/` 下建立伪造根 `fakeroot/`：`battery`（status=Charging、capacity=84、voltage_now=4200000、
current_now=1500000、temp=315、charge_type=Fast、health=Good）、`usb`（online=1、usb_type=`[PPS] PD`、
voltage_now=9000000、current_now=2000000、input_current_limit=3000000）、
`nu1669-wireless`（online=1、tx_enable=1、tx_state=0）、`thermal_zone0`（type=battery、temp=32000）、
`cooling_device0`（type=battmgr、cur_state=1、max_state=10）、`sys/module/qcom_battmgr/`。

```sh
PHONE_CHARGE_ROOT=$PWD/fakeroot sh only0021/tools/phone-charge --local
# rc=0
# == kernel
# 6.6.114.1-microsoft-standard-WSL2
# == power supplies
# -- battery
#    status: Charging
#    capacity: 84
#    charge_type: Fast
#    health: Good
#    voltage_now: 4200000
#    current_now: 1500000
#    temp: 315
# -- nu1669-wireless
#    online: 1
# -- usb
#    online: 1
#    usb_type: [PPS] PD
#    voltage_now: 9000000
#    current_now: 2000000
#    input_current_limit: 3000000
# == wireless transmitter
#    nu1669-wireless/tx_enable: 1
#    nu1669-wireless/tx_state: 0
# == charging thermals
#    zone thermal_zone0 battery 32000
#    cooling cooling_device0 battmgr 1/10
# == charger modules
#    qcom_battmgr
# == charger log
# [    0.294512] ACPI: bus type drm_connector registered

PHONE_CHARGE_ROOT=$PWD/fakeroot sh only0021/tools/phone-charge --local 1
# rc=0
# # time cap status I_uA V_uV T_dC usb usb_V_uV usb_I_uA limit_uA wls tx
# 21:03:14 84 Charging 1500000 4200000 315 PPS 9000000 2000000 3000000 1 0
```

说明：`[PPS] PD` 的 `usb_type` 在逐秒行中被消解为活动项 `PPS`；`charger log` 在 WSL 上只匹配到
一条 `drm_connector` 内核日志（`dmesg` 可用，非错误）。

#### 4.3 `phone-display-color` 合成 QDCM 测试（0024）

没有真实 ODM QDCM 文件，使用合成的测试夹具（不是真实面板校准数据）验证选择/解码路径：
`dcroot/sys/kernel/oplus_display/panel_id` 内容 `67 04 00`；`dcroot/odm/etc/display/` 下放
`qdcm_calib_data_AD296_mode_panel.json`，包含 `Common.PostBlendGC`（`lutR/G/B` 各 1024 项，
值为 10-bit 的 `0..1023`，以 JSON 的十六进制字符串编码）、`Common.PostBlendIGC`（12 项）、
`Common.PostBlendGamut`（30 个值）及两个模式 `AD296_qdcm_sRGB` / `AD296_qdcm_P3`。

```sh
DISPLAY_COLOR_ROOT=$PWD/dcroot sh all/tools/phone-display-color --local
# rc=0；panel: PLK110_TEST；modes: 2；自动选中 AD296_qdcm_sRGB；
# common tables: GC custom[0]: lutR=1024, lutG=1024, lutB=1024；
# IGC predefined[P0]: 12 entries；Gamut custom[0]: 30 values (10 12-bit RGB triples)

DISPLAY_COLOR_ROOT=$PWD/dcroot sh all/tools/phone-display-color --local --mode P3 --gamma-lut lut.bin
# rc=0；selected: AD296_qdcm_P3；
# wrote lut.bin: 1024 DRM colour LUT entries (8192 bytes, 10-bit values << 6)
# lut.bin 校验：8192 bytes / 1024 entries；首项 (0, 0, 0, 0)，末项 (65472, 65472, 65472, 0)

sh all/tools/phone-display-color --file dcroot/odm/etc/display/qdcm_calib_data_AD296_mode_panel.json --mode sRGB
# rc=0，输出面板/模式/公共表

# panel_id 未映射（99 99 99）且有两个候选（AA601、AD296、ZZ999）：
DISPLAY_COLOR_ROOT=$PWD/dcroot sh all/tools/phone-display-color --local
# rc=1
# phone-display-color: several QDCM files and panel ID '999999' is not mapped;
# pass --panel NAME (candidate panels: AA601 AD296 ZZ999 )

DISPLAY_COLOR_ROOT=$PWD/dcroot sh all/tools/phone-display-color --local --panel AD296
# rc=0，选中 AD296 文件

DISPLAY_COLOR_ROOT=$PWD/emptyroot sh all/tools/phone-display-color --local
# rc=1：phone-display-color: no QDCM calibration found

sh all/tools/phone-display-color --file <AD296.json> --mode nope
# rc=1：phone-display-color: mode not found; choose one of: qdcm_sRGB
```

额外观察：当合成表值超出 10-bit（例如我最初误用 `i * 64`，最大 65472）时，`--gamma-lut` 在
`python3` 的 `struct.pack("<4H", r << 6, ...)` 处抛出 `struct.error: ushort format requires ...`
traceback，rc=1，且已写入的 `lut.bin` 留下 128 B 半成品（未删除）。真实 QDCM 10-bit 表不会越界；
如需更稳健可在写文件前校验范围并移除失败输出，见 finding。

#### 4.4 `usb-gadget` 伪造根与 `image/tests/*`

`usb-gadget --root` 伪造根直接检查（无 gadget 状态）：

```sh
sh only0025/image/rootfs/usr/lib/phonewave-system/usb-gadget --root $PWD/utroot list
# default    ACM serial and ECM network
# rndis      ACM serial and RNDIS network (Windows hosts)
# serial     ACM serial only
# storage    ACM serial, ECM network and mass storage (needs STORAGE_FILE)
# rc=0

sh only0025/image/rootfs/usr/lib/phonewave-system/usb-gadget --root $PWD/utroot status
# gadget: none
# rc=0
```

各副本运行 `image/tests/*`（在副本根目录执行 `sh image/tests/<name>`）：

| 副本 | `phonewave-system-programs` | `phonewave-tail` | `phonewave-usb-gadget` | `stock-firmware-lp` |
| --- | --- | --- | --- | --- |
| `base` | rc=0 all checks pass | rc=0 all checks pass | （不存在） | rc=0 all passed |
| `only0021` | rc=0 | rc=0 | （不存在） | rc=0 |
| `only0024` | rc=0 | rc=0 | （不存在） | rc=0 |
| `only0025` | rc=0 | rc=0 | rc=0 `phonewave usb-gadget: all checks pass` | rc=0 |
| `all` | rc=0 | rc=0 | rc=0 `phonewave usb-gadget: all checks pass` | rc=0 |

`image/tests/phonewave-usb-gadget` 覆盖：`usb-gadget.service` 存在且预设被 `50-phonewave.preset` 显式
`disable`、`list/start/status/stop`、默认 ACM+ECM、重复 start 报 already active 并保留 UDC、storage
缺 `STORAGE_FILE` 失败但保留现有 gadget、storage 只读 LUN + `usb_f_ecm_auto_enable` 置 1、重建
storage 改文件/RO、stop 清 gadget 与状态、rndis/serial 组合、路径穿越与未知 preset 被拒绝。

### 5. 冲突与缺失文件检查

- **补丁间冲突**：无。三个补丁改动文件互不重叠（0021：`README.md` + `tools/phone-charge`；
  0024：`tools/phone-display-color`；0025：`image/README.md`、`image/rootfs/...` 新文件与
  `50-phonewave.preset` 追加行），正序/逆序组合应用均干净。
- **基线文件依赖**：0021 所需 `README.md` 上下文、0024 纯新增文件、0025 所需 `image/README.md`
  上下文、`image/rootfs/usr/lib/phonewave-system/` 目录与
  `image/rootfs/usr/lib/systemd/system-preset/50-phonewave.preset` 在 `eb8a16e` 均存在。
  `image/rootfs/etc/phonewave-system/` 在基线不存在，由 0025 新建（`image/rootfs/etc/phonewave-system/usb-gadget.conf`），
  属预期，不是缺失文件。
- **WIP 兼容**：对共享树 13 项未提交 WIP 副本无冲突；但注意这些补丁尚未应用到共享工作树。
- **打包路径**：`image/rootfs` 由 `image/recipes/phonewave-system/PKGBUILD` 打包安装；0025 的
  `usb-gadget` / preset / unit 需重打 `phonewave-system`（`image/pack phonewave-system`）后才进入 rootfs，
  当前 releases 镜像中尚无这些文件。属后续打包步骤，不是补丁缺文件。
- **脚本问题（不影响应用）**：0024 的 `--help` 多打印 `set -eu`（§4.1）；`--gamma-lut` 对非 10-bit
  表值无显式校验（§4.3）。其余 0021/0025 未发现问题。

### 6. 复现命令清单

```sh
# WSL 侧；补丁先复制到 $WORKSPACE/tmp-m39/patches/
mkdir -p $WORKSPACE/tmp-m39 && cd $WORKSPACE/tmp-m39
git clone -q --no-hardlinks --branch main $WORKSPACE/phonewave base
cp -a base all
git -C all apply patches/0021-phonewave-phone-charge.patch \
    patches/0024-phonewave-phone-display-color.patch \
    patches/0025-phonewave-usb-gadget-presets.patch
sh -n all/tools/phone-charge
sh -n all/tools/phone-display-color
sh -n all/image/rootfs/usr/lib/phonewave-system/usb-gadget
sh -n all/image/tests/phonewave-usb-gadget
(cd all && for t in image/tests/*; do sh "$t" || echo "FAIL $t"; done)
# 伪造 PHONE_CHARGE_ROOT 根见 §4.2；合成 QDCM 见 §4.3
# 结束后清理：rm -rf $WORKSPACE/tmp-m39
```

### 7. 后续动作

1. 修复 0024 `tools/phone-display-color:12` 的 `usage()` 行范围（`2,8p`），重新生成补丁并复跑
   `--help`；可选地在 `--gamma-lut` 写出前校验表值在 10-bit 内。
2. 在共享 phonewave 树按需 `git am`/应用 0021、0024、0025（三者可独立、可任意顺序组合）；
   随后重打 `phonewave-system` 包与相关镜像以进入 rootfs。
3. 真机阶段分别验证 `phone-charge`（只读）、`phone-display-color --local --gamma-lut` 与
   USB gadget 预设切换（注意切换会重新枚举 USB，SSH over usb0 会短暂断开）。
4. 共享树与真机均未在本轮修改；所有临时副本与测试产物已清理。

---

## Part 3：Phonewave mainline 迁移——infiniti WIP 与候选补丁 0003/0019/0021/0024–0029（原 notes/phonewave-main-migration.md）

日期：2026-12-27

范围：纯离线迁移与验证，不推送、不接触真机、不修改共享 `phonewave` 树。把共享树中的
infiniti 工作改动（13 项 WIP）和候选补丁合并到当前上游 `denialwm/phonewave` `main`，
逐项核对上游新增内容，重基受影响的补丁，并运行仓库自带测试、shell 语法与 Rust 单测。

### 1. 结论摘要

| 项 | 结果 | 关键证据 |
| --- | --- | --- |
| 上游基线 | `a111eae5a5411f570d7da410e5da78fb593b4150`（2026-12-27 00:08:56 +0100） | 比候选补丁旧基线 `01f2aba` 前进 70 个提交 |
| 共享树 | 未改动 | `$WORKSPACE/phonewave` 仍在 `eb8a16e`，`git status` 13 项 dirty（11 个已跟踪修改/新增 + feature-map/systemd 3 个未跟踪文件） |
| 新克隆与分支 | `$WORKSPACE/phonewave-main`，gh-proxy 克隆，分支 `infiniti-main` 提交 `8b505d8` | 基于 `origin/main` `a111eae5a`，工作树干净；合并 WIP + 全部 9 个候选补丁 |
| 可原样应用的补丁 | `0003`、`0019`、`0024`、`0025`、`0026`、`0027` | 在干净 `a111eae5a` 上单独及组合 `git apply --check` 均 rc=0 |
| 需重基的补丁 | `0021`、`0028`、`0029` | 已按新上游上下文重新生成，内容变更不变；新 sha 见 §4 |
| 组合应用 / `git am` | 9 个补丁依次 `git apply` 与 `git am` 全部成功 | `git am` 生成 9 个提交，rc=0 |
| 仓库测试 `image/tests/*` | 6 项全部通过（新 main + 补丁；合并分支） | 基线 3 项 + 0019/0025/0026/0028 相关测试；`phonewave-tail` 需 tomllib shim，见 §5.2 |
| Rust 单测 | dmail 213 passed / 0 failed；braun 15 passed / 0 failed | `cargo test --locked --offline`（WSL cargo 1.99.1） |
| 语法/拓扑 | shell 语法全部通过；m4 生成 2493 行、无 stderr | `alsatplg` 不在 WSL，未生成 `OnePlus-15-tplg.bin` |
| 真机 | ⏳ 未验证 | 见 §6 |

### 2. 上游变化与保留项

共享树基线 `eb8a16e` 的上游父提交是 `c06e7ea`；新上游 `a111eae5a` 在 `c06e7ea` 之后有 71 个
提交（相对 `01f2aba` 为 70 个）。合并分支从 `origin/main` 出发，只改自己需要的 44 个路径，
以下上游新增内容全部保留：

- `a510607`（tail: front camera for Denial's island）：新增的
  `devices/infiniti/boot/tail/denial/front-camera.json` 未被改动，仍为
  `{"panel_width":1272,"panel_height":2772,"center_x":636,"center_y":83}`；`phonewave-tail`
  测试验证该文件与面板配置一致。
- `485a1a0`（braun: Sony IMX663/IMX766 sensor profiles）与 `be0b33e`（ai2202 braun roles）：
  上游新增的 `services/camera/braun/sensors/imx663.toml`、`imx766.toml` 及 ai2202 角色文件
  保留；0019 只补齐缺失的 imx709/imx906/s5kjn5 profile 与 infiniti 角色，无内容重叠。
- `53274a1`（dmail: read and change the contacts on the SIM）、`e27b465`（nx809j SIM
  contacts）、`04e3e61`（denial-app-phone replaces denial-app-calls and
  denial-app-messages）：dmail 上游 SIM contacts/`phonebook` 改动与调用方保留；0029 的
  `daemon.rs` Life 初始化 hunk 已在 `phonebook: None` 两侧适配（详见 §4）。
- `9fd3e0c`（audio topology: legacy TDM log code for Audio IF playback）：只改
  `subgraph-device-audio-if-playback.m4`，不涉及 OnePlus-15 使用的模板；0027 干净应用。
- 其余上游改动（UEFI/通用 DenialOS 镜像、`README.md` 的 `image/` 说明、calls-manager、
  denial-sounds/tone-decoder、GNSS、keymint/qseecom/指纹/时钟等）保留在基线中，未改动。
- `git diff --name-only origin/main..infiniti-main` 共 44 个路径，全部属于预期范围：
  `devices/infiniti/**`、`services/{audio,modem/dmail,camera/braun}/**`、
  `image/{README.md,boot-tail,packages/base,rootfs/**,tests/**}`、`tools/phone-*`、`README.md`。
- `git diff --check origin/main..HEAD` 通过（无空白错误）。

### 3. 共享树 WIP 迁移明细

共享树 `$WORKSPACE/phonewave` 有 13 项 WIP：11 个已跟踪文件改动
（含 3 个新增文件）+ 3 个未跟踪文件（位于 `feature-map` 与 `systemd/` 路径）。迁移处理：

| 共享树 WIP 项 | 在 `infiniti-main` 的处理 |
| --- | --- |
| `devices/infiniti/audio/topology/OnePlus-15.m4` | 使用更新的候选补丁 0027 版本（135 行，4 个 FE PCM，含 MultiMedia4 耳机与 RX/VA 设备子图），取代共享树 103 行旧草稿 |
| `services/audio/ucm/ucm2/Qualcomm/kaanapali/OnePlus-15/HiFi.conf`、`.../conf.d/kaanapali/OnePlus-15.conf` | 使用 0027 版本（501 行 HiFi，含 Speaker/HDMI/Headphones/Headset/DMIC0..3），取代共享树 228 行旧草稿 |
| `services/audio/ucm/README.md` | 0027 已添加 `kaanapali/OnePlus-15` 行，未重复添加 |
| `devices/infiniti/boot/build-boot.sh` | 合并两半：0003 的 `qcom/kaanapali/oneplus/infiniti-vendor` find 行 + 0027 的 m4/alsatplg 拓扑构建段（过滤 5 个 kernel DAI widget 名）；两处各保留一份 |
| `devices/infiniti/README.md` | 合并 WIP 的 tail 表 dmail 行、phone.conf 描述及 `## Modem` 段与 0027 的 `## Audio` 段 |
| `devices/infiniti/boot/tail/dmail/device.toml` | 新增（IPA 数据路径 + PLK110 `[ims]` 身份） |
| `devices/infiniti/boot/tail/dmail/feature-map` | 新增，权限 0755 |
| `devices/infiniti/boot/tail/systemd/system/dmail.service.d/10-feature-map.conf`、`oplus-feature-map.service` | 新增 |
| `devices/infiniti/boot/tail/phone.conf` | 增加 `modem=dmail`；`sensors=adsp` 与 `runtime-pm-auto=` 保留 |
| `devices/infiniti/boot/tail/stock-firmware.conf` | 注释更新为 PLK110 基线；`required` 增加 `modem.mdt modem_dtb.mdt ipa_fws.mdt` |
| `devices/infiniti/boot/tail/stock-firmware.sha256` | 7 个固件哈希更新为 PLK110 基线值 |
| `image/boot-tail` | 采用 WIP 改动：`mkfs.erofs` 去掉 `-b4096`（`--quiet -zlz4hc --all-root -T0`）；用现有 daily release 实测打包见 §5.4 |

WIP 中的音频草稿被候选补丁 0027 取代，未直接采用旧版本；其余 WIP 项原样移植并在合并
分支提交中保留。

### 4. 候选补丁逐项评估与重基

| 编号 | 在干净 `a111eae5a` 上的应用 | 处理与说明 | 新 sha256 |
| --- | --- | --- | --- |
| 0003 | ✅ 单独/组合均通过 | **仍需要**：上游 `build-boot.sh` 还没有 `qcom/kaanapali/oneplus/infiniti-vendor`。共享树 `eb8a16e` 已提交该改动，因此在共享树/合并分支上属于重复；对新 main 不是已合并。内容未改 | `100e8525…`（不变） |
| 0019 | ✅ 通过 | **仍需要，未被上游取代**：上游只加了 imx663/imx766 profile 与 ai2202 角色，缺 imx709/imx906/s5kjn5 与 infiniti 角色。内容未改 | `25dfc051…`（不变） |
| 0021 | ⚠️ 旧补丁仅 `README.md:22` 上下文失败 | 上游更新了 `README.md` 的 `image/` 描述及布局上下文；按新上下文重生成，改动内容仍仅在 `tools/` 行加入 `phone-charge` 与新增 `tools/phone-charge` | `a040a7136b3a732aa6dbd7dc85ef952f1ec4637f93309827bb357fbb27b8b67d`（旧 `2e7d51ff…`） |
| 0024 | ✅ 通过 | 无上游冲突；内容未改 | `f189bc57…`（不变） |
| 0025 | ✅ 通过 | 无上游冲突；内容未改 | `686b81fb…`（不变） |
| 0026 | ✅ 通过 | 无上游冲突；内容未改 | `3b72d4da…`（不变） |
| 0027 | ✅ 通过 | 无上游冲突；内容未改；其音频版本取代共享树 WIP 草稿 | `eaf8b247…`（不变） |
| 0028 | ⚠️ 旧补丁仅 `README.md:26` 上下文失败 | 同样因上游 `README.md` 的 `image/` 行变化；重生成后仅更新 README 上下文，`tools/phone-hotspot`、`image/packages/base`、测试不变 | `9770a699591919cef4f9333acae22fc4f21c68c1c4091ac95d2f6c865c5a7232`（旧 `d3f342d5…`） |
| 0029 | ⚠️ 旧补丁仅 `daemon.rs:405` Life 初始化 hunk 失败 | 上游 SIM contacts 在 `Life` 初始化插入 `phonebook: None`；重生成时在 `gnss: None` 前保留 `voice_pref_sent: None`，并保留 `phonebook: None`。其余 6 个 hunk（含 DESIGN.md offset +36、daemon.rs 其余 hunk）按新基线自动重排；改动文件与统计仍为 6 files, 2219 insertions(+), 160 deletions(-) | `9d1007ebd9f41c44aa2ca072f01800ae858837e559606c5c74d246fffae0d25a`（旧 `22830408…`） |

重生成的 3 个补丁保留了原提交的 `From`/`Date`/`Subject`/正文与 `Signed-off-by`（由
`git format-patch` 生成，WSL git 2.34.1，补丁尾部版本行相应为 `2.34.1`）。0029 重基后
daemon.rs 中可见：

```text
            ims: Registration::Off,
            voice_pref_sent: None,
            gnss: None,
            events,
            phonebook: None,
            _tasks: tasks,
```

### 5. 应用性与测试证据

#### 5.1 补丁应用性

在 `$WORKSPACE/tmp-m52/verify2`（基于 `a111eae5a` 的干净克隆）验证：

```sh
# 新 0021 / 0028 / 0029 分别单独 --check
git apply --check 0021-phonewave-phone-charge.patch        # rc=0
git apply --check 0028-phonewave-wifi-hotspot.patch         # rc=0
git apply --check 0029-phonewave-dmail-ims-vonr.patch       # rc=0
# 9 个补丁按 0003 0019 0021 0024 0025 0026 0027 0028 0029 顺序 apply
# 全部 rc=0；随后 git am 同一顺序 rc=0，生成 9 个提交：
# e28f0d8 0003, 491ae6a 0019, ad73cd4 0021, 37240bd 0024, a539524 0025,
# 14c00bd 0026, 26367e7 0027, 2b95093 0028, 87c22d2 0029
```

合并分支 `infiniti-main`（`8b505d8`）已包含全部 9 个补丁的改动。对合并分支做反向检查：
`0003`、`0019`、`0021`、`0024`、`0025`、`0026`、`0028`、`0029` 均 `git apply -R --check`
通过；`0027` 的反向检查因合并分支在其 Audio 段前插入了 WIP 的 `## Modem` 段而上下文不匹配
（正向内容已在分支中，且对干净新 main 单独 `git apply --check` 通过）。

补丁-only 树与新 main 上的 9 补丁组合树（`verify2`）对比合并分支（`mergedtest`），差异只有
预期 WIP 附加项：`devices/infiniti/README.md`、`devices/infiniti/boot/tail/{dmail,systemd}`、
`phone.conf`、`stock-firmware.conf/.sha256`、`image/boot-tail`（以及 Rust 构建产生的 ignored
`target/`，未进入提交）。

#### 5.2 仓库离线测试 `image/tests/*`

WSL 默认 Python 3.10.12 没有标准库 `tomllib`，`phonewave-tail` 在基线和所有树上都会以
`ModuleNotFoundError: No module named 'tomllib'` 失败（这是环境限制，不是本次改动引入）。
临时安装 `tomli 2.5.0` 到 `tmp-m52/pydeps` 并提供 `tomllib.py`，仅通过 `PYTHONPATH` 注入后：

| 测试 | 基线 `a111eae5a` | 新 main + 9 补丁 (`verify2`) | 合并分支 (`infiniti-main`) |
| --- | --- | --- | --- |
| `phonewave-system-programs` | ✅ all checks pass | ✅ all checks pass | ✅ all checks pass |
| `phonewave-tail` | ✅ all checks pass（加 shim） | ✅ all checks pass | ✅ all checks pass |
| `stock-firmware-lp` | ✅ all passed | ✅ all passed | ✅ all passed |
| `phonewave-usb-gadget` | —（补丁 0025 新增） | ✅ all checks pass | ✅ all checks pass |
| `phonewave-wls` | —（补丁 0026 新增） | ✅ all checks pass | ✅ all checks pass |
| `phonewave-hotspot` | —（补丁 0028 新增） | ✅ all checks pass | ✅ all checks pass |

#### 5.3 语法、拓扑与工具

```text
zsh -n devices/infiniti/boot/build-boot.sh                 rc=0
sh -n devices/infiniti/boot/tail/dmail/feature-map         rc=0
sh -n tools/phone-charge                                   rc=0
sh -n tools/phone-display-color                            rc=0
sh -n tools/phone-wls                                      rc=0
sh -n tools/phone-hotspot                                  rc=0
m4 -I services/audio/topology devices/infiniti/audio/topology/OnePlus-15.m4 \
  > /tmp/m52-op15.conf                                      rc=0, 2493 行, stderr 0 字节
grep -c 'Primary MI2S Playback\|RX_CODEC_DMA_RX_0 Playback\|VA_CODEC_DMA_TX_0 Capture\|TX_CODEC_DMA_TX_3 Capture\|DISPLAY_PORT_RX_0 Playback' /tmp/m52-op15.conf
  # 9 处（5 个 build-boot.sh 过滤 widget 名均存在）
sh tools/phone-charge --help                               rc=2（预期用法）
sh tools/phone-display-color --help                        rc=2（预期用法）
sh tools/phone-wls --help                                  rc=2（预期用法）
sh tools/phone-hotspot --help                              rc=2（预期用法）
```

WSL 无 `alsatplg`，因此未生成 `OnePlus-15-tplg.bin`，未运行 `build-boot.sh` 完整构建；
UCM 文件未做额外语法工具校验（`image/tests` 与 m4 已验证相关配置路径）。

#### 5.4 Rust 单元测试与 boot tail 打包

```text
cd services/modem/dmail && cargo test --locked --offline
  running 213 tests ... test result: ok. 213 passed; 0 failed; 0 ignored
  （含 voice_preference_uses_voice_centric_only_when_registered、
    voice_preference_debounce_suppresses_identical_writes_within_two_seconds 等）
  cargo fmt --check rc=0
cd services/camera/braun && cargo test --locked --offline
  running 15 tests ... test result: ok. 15 passed; 0 failed; 0 ignored
  （含 sensor_profiles_parse、device_calibrations_parse）
  cargo fmt --check rc=0
```

`image/boot-tail` 的 WIP 改动（去掉 `mkfs.erofs -b4096`）用现有
`$WORKSPACE/releases/local-infiniti/daily` 与合并分支
`devices/infiniti/boot/tail` 实测打包：

```text
bash image/boot-tail $WORKSPACE/releases/local-infiniti/daily \
    devices/infiniti/boot/tail tmp-m52/test-tail.erofs
  tmp-m52/test-tail.erofs: 7.3.10, 17 MiB  (18,309,120 bytes, rc=0)
dump.erofs -s tmp-m52/test-tail.erofs
  Filesystem magic number: 0xE0F5E1E2; inode count: 1263; blocks: 4470
```

即去除 `-b4096` 后 `mkfs.erofs` 可正常生成有效 EROFS 镜像（真机启动仍需验证）。

### 6. 剩余真机与环境事项

- **音频**：`OnePlus-15.m4` 的 m4 成功但 `alsatplg` 缺失，仍需在带 `alsatplg` 的环境生成
  `OnePlus-15-tplg.bin` 并校验拓扑；真机确认扬声器 I2S 数据线 SD0/SD1、TFA9865 槽位、
  AMIC/DMIC 物理对应与增益、USB-C 耳机/MBHC、DP 音频；`OnePlus-15-voice.bin`、
  `VoiceCall.conf`、`audio-pd=adsp` 仍缺 stock ACDB。
- **相机（braun）**：0019 的 3 个 sensor profile 与 infiniti roles 可离线落地；每颗相机的
  zoom/focus/CCM/LSC 标定仍待真机测量；上游 485a1a0 的 imx663/imx766 与 ai2202 角色不受影响。
- **dmail / 基带**：0029 的 IMS/VoNR 逻辑通过 dmail 213 项单测；仍需真机验证 VoLTE/VoNR、
  与上游 SIM contacts（`phonebook`）共存、feature-map 从 `oplusreserve1` 读取及 IMEI 出现；
  `stock-firmware.sha256` 对应 PLK110 stock 版本需以真机 modem 分区的实际文件确认。
- **tail/镜像**：`image/boot-tail` 去掉 `-b4096` 后打包结果需确认真机 boot 分区可启动；
  `devices/infiniti/boot/tail/dmail/feature-map`、`systemd` 单元与 `phone.conf modem=dmail`
  需在真机 tail/early userspace 中验证；`build-boot.sh` 在缺少 `alsatplg` 的主机上会失败，
  需确认构建环境具备 alsatplg。
- **工具类补丁**：0021 phone-charge、0024 phone-display-color、0025 USB gadget preset、
  0026 phone-wls、0028 phone-hotspot 已通过仓库测试/静态检查，真机行为（充电协议、QDCM
  面板、gadget 组合、反向无线/热点 AP/DFS）仍需真机确认。
- **环境限制**：WSL 的 Python 3.10 无 `tomllib`（本次用临时 tomli shim 跑通
  `phonewave-tail`）；WSL 无 `alsatplg`；未推送、未改共享树、未接触真机。验证用的
  `tmp-m52/` 临时克隆与构建产物已清理，仅保留 `$WORKSPACE/phonewave-main`
  的 `infiniti-main` 分支。
