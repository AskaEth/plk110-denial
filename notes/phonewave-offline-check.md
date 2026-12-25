# Phonewave 与 rootfs 离线验证（infiniti / PLK110）

最后更新：2026-12-25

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
  （以上均为工作区根下的相对路径，工作区包含 `phonewave/`、`linux-perpetua/`、`vault/` 等。）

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
| 相机 | ✅ 0019 的 3 个 sensor profile + 3 个 role 已足够离线落地；标定值仍需真机 | `braun` 单测通过；tail 重新打包后 role 文件入 `/usr/lib/modules/7.3.10/braun/` |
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
