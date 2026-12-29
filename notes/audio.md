# OnePlus 15（infiniti / PLK110）音频适配审计

> 本文件合并原 `notes/audio.md`、`notes/dp-audio.md` 与 `notes/audio-offline.md`：Part 1 为整体音频审计，Part 2 为 USB-C DisplayPort 音频补丁与用户态说明，Part 3 为补丁 `0027` 的音频用户态离线打包验证（原 `audio-offline.md`，保留全部内容）。

最后更新：2026-12-29（补时效说明与 0033/prep/v6 指针；原审计日期 2026-12-25）

> **时效说明（2026-12-29）**：本文为 2026-12-25 审计与 `0027` 离线打包验证；Denial rootfs 镜像 `denial-mobile-2026.12.20` 早于 `0027`。2026-12-28 M59 的 ACDB/voice 结论与 `0033a`/`0033b` 补丁见 [`audio-voice-offline-prep.md`](audio-voice-offline-prep.md)，本文 §3.5/§4.4/§4.5 的 `VoiceCall.conf`/`voice.toml` 草稿应以该文与 `0033b` 为准（历史模板）。v6 真机 bringup 目前跳过 `audio-codec`：触发 WCD9395 codec 会使 deferred `wcd939x-usbss` 重探并清空 USB-C 开关，导致 USB-C 外置 SSD 根断开，因此音频尚未在 extroot 真机启用，见 [`extroot-v6-bringup.md`](extroot-v6-bringup.md) §4.4 与 [`../rootfs/extroot-udev/README.md`](../rootfs/extroot-udev/README.md)。

范围：WCD939x（SoundWire，swr1/swr2 + RX/TX macro）、两颗 TFA9865 扬声器功放、
`qcom,kaanapali-sndcard`（`sound/soc/qcom/sc8280xp.c`）、AudioReach topology、
UCM、通话语音 profile、USB-C 模拟耳机、DMIC/AMIC、DP 音频以及 boot tail / rootfs 打包。
DP 音频的内核补丁与用户态说明见本文 Part 2；§3.6 为其当前状态摘要。

## 1. 声卡与用户态路径

| 项 | 值 |
| --- | --- |
| 机器驱动 | `qcom,kaanapali-sndcard` → `sc8280xp.c`，`driver_name = "kaanapali"` |
| 声卡名 | DTS `sound/model = "OnePlus-15"` |
| Topology | `/lib/firmware/qcom/kaanapali/OnePlus-15-tplg.bin`（boot tail `firmware/qcom/kaanapali/`） |
| Voice profile | `/lib/firmware/qcom/kaanapali/OnePlus-15-voice.bin`（同目录，声卡 probe 时读取） |
| UCM | `/usr/share/alsa/ucm2/conf.d/kaanapali/OnePlus-15.conf`、`.../Qualcomm/kaanapali/OnePlus-15/HiFi.conf`、`VoiceCall.conf` |
| 卡设备名 | `alsa_card.platform-sound`（DTS 节点名 `sound`），现有 WirePlumber 规则已匹配，无需改 `51-phone-audio.conf` |

PCM 编号（前端流顺序 = topology 中 `STREAM_SG_PCM_ADD` 顺序）：

| PCM | 流 | 用途 | 拓扑 |
| --- | --- | --- | --- |
| `hw,0` | MultiMedia1 playback | 扬声器（2× TFA9865，S32_LE 48 kHz 立体声） | 现有草稿 |
| `hw,1` | MultiMedia2 playback | USB-C DisplayPort（S16_LE 48 kHz 立体声） | 现有草稿 |
| `hw,2` | MultiMedia3 capture | 麦克风（AMIC 走 `TX_CODEC_DMA_TX_3`；DMIC 走 `VA_CODEC_DMA_TX_0`，S16_LE 48 kHz 1–2ch） | 现有草稿 + 需补 VA 设备/混音器 |
| `hw,3` | MultiMedia4 playback | USB-C 模拟耳机（`RX_CODEC_DMA_RX_0`，S16_LE 48 kHz 立体声） | 需新增 |
| `hw,13` | Voice Policy（playback+capture，仅安装 voice profile 后出现） | 通话策略 PCM；真正的语音由 DSP 图搬运 | 内核 q6apm-voice 固定，UCM `Voice Call` 使用 |

`sc8280xp_add_voice_links()` 还会创建内核私有 `Voice Playback`/`Voice Capture`（id 14/15，分别复制
`PRIMARY_MI2S_RX` 和 `TX_CODEC_DMA_TX_3` 后端），不暴露给 UCM。

## 2. 当前状态

### 内核（linux-perpetua `e82798fd6`，v7.3 期审计基线；当时 `plk110` HEAD `55c180ba5` 已合入 `0018`/`0020`/`0022`；当前 v7.4 基线 HEAD `96936b752`，见 [`v74.md`](v74.md) Part 1）

> 以下 §2/§3 中“当前 mainline DTS 缺失/没有”等表述均指 `e82798fd6` 审计基线；对应内核改动已由 `patches/0018-audio.patch` 补上并合入 v7.3 期本地 `plk110` 分支（`c9c2de066`），并随补丁移植到当前 v7.4 基线（见 [`v74.md`](v74.md) Part 1）；尚未真机验证。

- `kaanapali-oneplus-infiniti.dts` 的 `sound` 节点已有：
  - `speaker-playback-dai-link`：`PRIMARY_MI2S_RX` ↔ `speaker_top`/`speaker_bottom`（I2C0 0x34/0x35，复位 GPIO 2/160，`nxp,sense-slot` 0/1）；
  - `wcd-capture-dai-link`：`TX_CODEC_DMA_TX_3` ↔ `<&wcd939x 1>, <&swr2 0>, <&lpass_txmacro 0>`；
  - `dp-dai-link`：`DISPLAY_PORT_RX_0` ↔ `mdss_dp0`（补丁 0012）；
  - `audio-routing`：AMIC1→MIC BIAS1、AMIC2→MIC BIAS2、AMIC3→MIC BIAS4、AMIC4→MIC BIAS3、AMIC5→MIC BIAS1，及 ADC1..4→TX SWR_INPUT0..3。
- `wcd939x`、`swr1`/`swr2`、`lpass_txmacro`、TFA9865 节点已存在；`wcd939x` 四个 micbias 均 2.7 V。
- 构建配置（`build-infiniti/.config`）已含：`SND_SOC_SC8280XP=m`、`SND_SOC_WCD939X(_SDW)=m`、
  `SND_SOC_TFA9865=m`、`SND_SOC_LPASS_{RX,TX,VA,WSA}_MACRO=m`、`SND_SOC_QDSP6_{APM,APM_DAI,PRM}=m`、
  `SND_SOC_QCOM_SDW=m`、`SOUNDWIRE_QCOM=m`、`SND_SOC_TOPOLOGY=y`、`QCOM_APR=y`、`QCOM_Q6V5_PAS=m`、
  `QCOM_FASTRPC=m`、`TYPEC_MUX_WCD939X_USBSS=y`。无需改 kernel.config。
- **缺口**：无 WCD Playback/耳机链路、无 HPH routing、无 MBHC 参数、无 codec↔USBSS graph；
  无 DMIC pinctrl/routing/VA Capture 链路；未禁用未使用的 WSA macro。已由 `patches/0018-audio.patch` 补齐。

### 原厂设备树证据（`原厂 dtbo_b.img`，只读解析）

- 功放：`tfa98xx@34`（reset gpio 2，`tfa_channel=0`）与 `tfa98xx@35`（reset gpio 160，`tfa_channel=1`），`oplus,speaker-i2s-id = <0>`（primary MI2S）。
- 麦克风偏置：`AMIC1→MIC BIAS1`、`AMIC2→MIC BIAS2`、`AMIC3→MIC BIAS4`、`AMIC4→MIC BIAS3`、`AMIC5→MIC BIAS1`（与当前 mainline DTS 一致）。
- 数字麦克风：`TX DMIC0..3` / `VA DMIC0..3`，LPI 引脚四组：`gpio6/7`、`gpio8/9`、`gpio12/13`、`gpio17/18`；mainline `kaanapali.dtsi` 的 `dmic01_default`（gpio6/7）与 `dmic23_default`（gpio8/9）正好覆盖前两组（DMIC0..3）。原厂 `VA DMIC0/1 → VA MIC BIAS1`、`VA DMIC2/3 → VA MIC BIAS3`。
- 耳机：`IN1_HPHL→HPHL_OUT`、`IN2_HPHR→HPHR_OUT`、`IN3_EAR→AUX_OUT`；`qcom,msm-mbhc-usbc-audio-supported=1`；
  `qcom,msm-mbhc-hs-mic-max/min-threshold-mv = 2600/112`；`hphl-swh=0`、`gnd-swh=0`；
  `oplus,mbhc-headset-micbias-alwayon=1`。
- WCD939x：四个 micbias 2.7 V；USBSS I2C 0x0e；无 3.5 mm 插孔，耳机只能走 USB-C 模拟（WCD939x HPH + USBSS）。

### Phonewave 工作副本（共享树，未提交，仅作起点）

已在共享树起草（未提交、未进镜像）：
- `devices/infiniti/audio/topology/OnePlus-15.m4`（MM1/2/3 + Speaker/TX/DP 设备子图）；
- `devices/infiniti/boot/build-boot.sh`（m4 + alsatplg 生成并放入 tail `firmware/qcom/kaanapali/`）；
- `services/audio/ucm/ucm2/Qualcomm/kaanapali/OnePlus-15/HiFi.conf` 与 `conf.d/kaanapali/OnePlus-15.conf`；
- 同批未提交改动还包括 dmail/基带配置（不属本任务）。

## 3. 缺口清单（按子系统）

### 3.1 扬声器（TFA9865，`hw,0`）

- 内核驱动使用 `nxp,tfa9865` 无 board config：DAI 仅声明 `S32_LE`、要求 32-bit slot；MN1 初始化（`devrev 0x30`）已包含 OnePlus 15 的序列。
- **UCM 缺口**：两颗功放的 DAPM mux `Amp Input` 默认都是 Left（寄存器复位值 0）；原厂是 top=Left、bottom=Right（`tfa_channel 0/1`）。`Speaker` 设备 EnableSequence 必须设置：
  - `cset "name='Top Amp Input' Left"`
  - `cset "name='Bottom Amp Input' Right"`
  - 可补 `Top Mode Speaker` / `Bottom Mode Speaker` 复位通话遗留状态。
  当前草稿只写了 `stream0.vol_ctrl0 MultiMedia1 Playback Volu` 8192，未设置槽位。
- **未确认**：I2S 数据线。草稿 topology 用 `SD_LINE_IDX_I2S_SD1`；原厂 `pri_mi2s_pinctrl` 把 `i2s0_data0`（gpio123）配成 drive-strength 4/bias-disable、`i2s0_data1`（gpio124）配成 drive-strength 4/**bias-pull-down**（更像功放 sense 回传输入）。若真机无声，把 topology 的 `SD_LINE_IDX_I2S_SD1` 改为 `SD_LINE_IDX_I2S_SD0` 重新编译验证；两者都已支持，`nx809j` 用的是 SD1，不能直接照搬。
- 增益/保护：驱动 `Playback Volume` 默认 5（共 31 档，越大越衰减），无扬声器保护；原厂 ACF/保护在 Android 侧，mainline 无对应。先保持默认，真机对比音量/破音。
- `wcd939x` 当前无 `wcd-playback` 时扬声器链路不受影响；补丁 0018 此外还补齐了耳机/HPH/MBHC/USBSS graph、DMIC/VA Capture 链路并禁用未用的 WSA macro（完整清单见 §4.1），不是只改扬声器。

### 3.2 麦克风：AMIC（WCD939x，`hw,2`）

- DTS AMIC routing 已与原厂一致；草稿 UCM 提供 `Mic1`=AMIC3、`Mic2`=AMIC4，均走 ADC3→`SWR_MIC2`、`TX2 MODE ADC_HIFI`、`ADC3 Volume 20`、`TX_DEC0/1 Volume 84`。
- 控制名来自 WCD939x 驱动：`TX0..3 MODE`（`ADC_NORMAL/ADC_LP/ADC_HIFI/...`）、`ADCn MUX/Switch/_MIXER Switch`、`TX DEC0/1 MUX`、`TX SMIC MUX0/1`、`TX_AIF1_CAP Mixer DEC0/1`。
- **未确认**：AMIC3/4/5 对应机身哪颗物理麦克风、原厂增益（需原厂 ACDB/mixer_paths.xml 或真机逐个录音确认）；AMIC5 暂未提供设备。

### 3.3 数字麦克风：DMIC0..3（需 VA macro，`hw,2` 同一采集流）

- 当前 mainline DTS **完全没有** DMIC：没有 pinctrl、没有 `VA DMIC` routing、没有 `va-dai-link`。
  `kaanapali-mtp` / `sm8750-mtp` / `roadstr` 均在 `lpass_vamacro` 上挂 `dmic01_default`/`dmic23_default`、加 `VA Capture` 链路（`VA_CODEC_DMA_TX_0`）并做 `VA DMIC0..3 → MIC BIAS/VA MIC BIAS` routing。补丁 0018 已按此补 DTS（`VA DMIC0/1 → VA MIC BIAS1`、`VA DMIC2/3 → VA MIC BIAS3`，与原厂一致）。
- 仍需在 phonewave 补：
  1. topology 增加 `VA_CODEC_DMA_TX_0` 设备子图（0x4008/0x6080）并把它接入 `MultiMedia3 Mixer`（见 §4.1）；
  2. UCM 增加 DMIC 设备（控制名参考 roadstr：`VA DEC0 MUX`=`VA_DMIC`、`VA DMIC MUX0/1`=`DMIC0..3`、`VA_AIF1_CAP Mixer DEC0/1`=1），并在进入 DMIC 设备时把采集混音器从 `TX_CODEC_DMA_TX_3` 切到 `VA_CODEC_DMA_TX_0`（反向切换回 AMIC）。
- **未确认**：DMIC0..3 与物理麦克风的对应关系、哪几颗实际贴装；`lpass_vamacro` 的 `vdd-micb` 供电未接（DTS routing 走 WCD939x `VA MIC BIAS`；若 probe 出现 dummy regulator，可按原厂确认 1.8 V 轨后加 `vdd-micb-supply`）。

### 3.4 USB-C 模拟耳机（播放 + 耳机麦 + 检测）

- 当前 DTS **完全缺失**：
  - `wcd-playback-dai-link`（`RX_CODEC_DMA_RX_0` ↔ `<&wcd939x 0>, <&swr1 0>, <&lpass_rxmacro 0>`）；
  - `IN1_HPHL`/`IN2_HPHR` routing；
  - MBHC 阈值/按键/常闭开关参数；
  - codec `port` ↔ USBSS `port@1` 的 graph（**关键**：`wcd939x.c` 只有在 codec 节点存在 `port` 且能解析到远端 endpoint 时才置 `typec_analog_mux=true`，否则 Type-C mux 永远不会上报 `TYPEC_MODE_AUDIO` 的插拔）。
  以上补丁 0018 已全部补上（参数取 OnePlus 原厂/erhai 值：headset 2.6 V、headphone 112 mV、按键 130/253/425 mV、常闭开关、`mode-switch`/`orientation-switch`）。
- 仍需 phonewave 补：
  1. topology 增加 headset 播放流（建议新增 MultiMedia4 → `hw,3`，保持现有 0/1/2 编号不变）和 `RX_CODEC_DMA_RX_0` 设备子图 0x4007；
  2. UCM `Headphones` 设备（`hw,3`，WCD939x HPH 序列见 §4.2；`JackControl "Headphone Jack"`、`JackHWMute "Speaker"`）；
  3. UCM `Headset` 麦克风设备（`hw,2`，AMIC2/ADC2/`MBHC Switch`/`TX1 MODE ADC_LP`/`SWR_MIC1`；`JackControl "Mic Jack"`）。
- 耳机检测成功时声卡控制：`Headphone Jack`、`Mic Jack`（`qcom_snd_wcd_jack_setup` 注册）以及 `sdw` 侧 MBHC 中断；`wcd_usbss` 无需复位 GPIO（现有节点无 reset-gpios，绑定可选）。
- 未确认：`Headset` 麦克风与 AMIC2 是否就是 USB-C 耳机麦（WCD939x 驱动默认 `mbhc_micbias = MIC_BIAS_2`，erhai 同款做法，概率高）；耳机 PA 增益沿用 erhai 值（`RX_RX0/1 Digital Volume 82`、HPHL/HPHR Volume 留驱动默认）。

### 3.5 通话（voice profile + VoiceCall UCM + callaudio + audio-pd）

- 内核侧已具备（`q6apm-voice`、`q6apm-voice-pcm`、`sc8280xp_add_voice_links`），只要：
  1. DTS 同时存在 `PRIMARY_MI2S_RX` 与 `TX_CODEC_DMA_TX_3` 后端链路（已有）；
  2. boot tail 安装 `qcom/kaanapali/OnePlus-15-voice.bin`。
  安装后声卡 probe 会创建 policy PCM `hw,13` 以及控制 `Voice Call Switch`、`Voice Call UCM Switch`、`Voice Call Volume`；
  `Voice Call UCM Switch` 置 1 时内核拒绝 HiFi PCM（由 UCM VoiceCall 的 Mic 设备拉起）。
- **当前缺失**：
  - `devices/infiniti/audio/voice.toml` 与 `OnePlus-15-voice.bin`（依赖原厂 ACDB；**当前 vault 里没有原厂 vendor/odm/ACDB 数据**，见 §4.5）；
  - `VoiceCall.conf` 与 `conf.d` 的 `SectionUseCase."Voice Call"`；
  - `boot/build-boot.sh` 调用 `voiceprofile.py`；
  - `boot/tail/phone.conf` 的 `audio-pd=adsp`（启用 `adsprpcd_audiopd.service`，让 ADSP audio PD 从 `/run/dsp/adsp` 读取 stock 音频模块；nx809j 通话需要。OnePlus 15 的 `dsp` 分区若是 `super` 内逻辑分区，`fastrpc-dsp-partition` 目前只找 `/dev/disk/by-partlabel/dsp[_a/b]`，需要先确认分区布局）。
  - stock-firmware 目前只绑定 `modem` 分区，已含 adsp/adsp_dtb/modem/ipa；满足 ADSP 启动。
- **建议**：OnePlus 15 的 TFA9865 没有 `Profile` 控制，通话先按 aston 模式做 `Speaker` 设备（双功放、`hw,13`），听筒（顶部 TFA 的 `Receiver` 模式或 WCD939x EAR）留待真机确认；`callaudio` 已在每个镜像中启用，会自动切换到 `Voice Call` verb。
- **原厂 ACDB 不在 vault**：声音 profile 不能离线生成 `OnePlus-15-voice.bin`。需要先从手机提取 stock ACDB（vendor/odm 或 OTA/super），放到
  `$PHONEWAVE_VAULT/infiniti/reference/stock-audio-b/...`，再用 `services/audio/voicegen` 选择 key 并生成；见 §4.5。

### 3.6 DP 音频（`hw,1`）

- 内核链路（补丁 0012）已具备，topology/UCM 草稿已包含 `DISPLAY_PORT_RX_0` 设备子图 0x400a 与 UCM 两层 `ControlExists` 保护（`DP0 Jack` + `DISPLAY_PORT_RX_0 Audio Mixer MultiMedia2`）；`sc8280xp_snd_init()` 为 `DISPLAY_PORT_RX_0` 建立 `DP0 Jack`。
- 剩余只是打包与真机验证；注意不要改动 `hw,1` 编号。

### 3.7 打包

- Topology 与 voice profile 放 boot tail：`build-boot.sh` 写到 `$T/device/firmware/qcom/kaanapali/OnePlus-15-tplg.bin`（草稿已做）与 `OnePlus-15-voice.bin`（待补）。早期用户态把 `firmware_class.path` 指向 tail 的 `firmware/`，内核按 `qcom/kaanapali/...` 读取。
- UCM 属于 `alsa-ucm-phonewave` 包（`image/recipes/alsa-ucm-phonewave` 把 `services/audio/ucm/ucm2` 拷到 `/usr/share/alsa/ucm2`），每次镜像都安装；改 `services/audio/ucm` 后需要重新打包/重装该包（`image/pack alsa-ucm-phonewave`；跑中的手机可用 `tools/phone-install HOST alsa-ucm-phonewave`），再确认 `/proc/asound/cards` 后 PipeWire 能匹配到 `conf.d/kaanapali/OnePlus-15.conf`。
- `image/rootfs/usr/share/wireplumber/wireplumber.conf.d/51-phone-audio.conf` 的 `alsa_card.platform-sound` 规则已覆盖 OnePlus 15（软件音量），无需修改；若真机卡名不是 `platform-sound`，再补匹配。

## 4. 具体文件内容 / diff

### 4.1 内核：`patches/0018-audio.patch`

已生成，基线 `e82798fd6`，`Signed-off-by: AskaEth <i@yeij.top>`，`checkpatch --strict --terse` 0 errors/warnings，`gcc -E` + `dtc` 编译通过，`git apply --check` 通过。内容：
1. `wcd939x`：`qcom,hphl-jack-type-normally-closed`、`qcom,ground-jack-type-normally-closed`、MBHC buttons/headset/headphone 阈值、`mode-switch`/`orientation-switch`、`port → wcd_usbss_headset_out`；
2. `sound`：`IN1_HPHL/IN2_HPHR` 与 `VA DMIC0..3 → VA MIC BIAS1/3` routing；新增 `wcd-playback-dai-link`、`va-dai-link`；
3. `wcd_usbss`：`port@1 → wcd_codec_headset_in`；`wcd939x.c` 通过 codec 节点的 `port` 远端 endpoint 置 `typec_analog_mux` 并走 typec mux，节点上不再加无效的 `#mux-state-cells`（`qcom,wcd939x-usbss.yaml` 为 `additionalProperties: false`，驱动不读取）；
4. 禁用 `lpass_wsa2macro`/`lpass_wsamacro`；`lpass_vamacro` 挂 `dmic01_default`/`dmic23_default`、`qcom,dmic-sample-rate = <4800000>`。

### 4.2 Topology：`devices/infiniti/audio/topology/OnePlus-15.m4` 增补

在现有草稿上增加 MM4（耳机）、headset/VA 设备子图、采集混音器和耳机/采集路由（子图/模块 ID 与 nx809j 对应，未与现有 0x4001..0x4003/0x4006/0x4009/0x400a 冲突）。已用 m4 展开验证：控制名 `RX_CODEC_DMA_RX_0 Audio Mixer MultiMedia4`、`MultiMedia4 Playback Volume`、`MultiMedia3 Mixer {VA_CODEC_DMA_TX_0,TX_CODEC_DMA_TX_3}` 均生成。

```diff
@@ 在 MultiMedia3 capture 的 STREAM_SG_PCM_ADD 之后、devices 分隔注释之前 @@
+dnl MultiMedia4 playback (hw,3): the USB-C headset. 16-bit stereo at 48 kHz.
+STREAM_SG_PCM_ADD(audioreach/subgraph-stream-vol-playback-capped.m4, FRONTEND_DAI_MULTIMEDIA4,
+	`S16_LE', 48000, 48000, 2, 2,
+	0x00004004, 0x00004004, 0x00006030, `110000')

@@ 在 Microphones (TX_CODEC_DMA_TX_3) 的 DEVICE_SG_ADD 之前 @@
+dnl Headset (RX_CODEC_DMA_RX_0): logger, MFC, codec DMA sink (WCD9395 HPH)
+DEVICE_SG_ADD(audioreach/subgraph-device-codec-dma-playback.m4, `RX_CODEC_DMA_RX_0', RX_CODEC_DMA_RX_0,
+	`S16_LE', 48000, 48000, 2, 2,
+	LPAIF_INTF_TYPE_RXTX, CODEC_INTF_IDX_RX0, 0, DATA_FORMAT_FIXED_POINT,
+	0x00004007, 0x00004007, 0x00006070)
+dnl Digital microphones (VA_CODEC_DMA_TX_0) on the VA macro
+DEVICE_SG_ADD(audioreach/subgraph-device-codec-dma-capture.m4, `VA_CODEC_DMA_TX_0', VA_CODEC_DMA_TX_0,
+	`S16_LE', 48000, 48000, 1, 2,
+	LPAIF_INTF_TYPE_VA, CODEC_INTF_IDX_TX0, 0, DATA_FORMAT_FIXED_POINT,
+	0x00004008, 0x00004008, 0x00006080)

@@ 采集混音器替换原两行 @@
-STREAM_DEVICE_CAPTURE_MIXER(FRONTEND_DAI_MULTIMEDIA3, ``TX_CODEC_DMA_TX_3'')
-STREAM_DEVICE_CAPTURE_ROUTE(FRONTEND_DAI_MULTIMEDIA3, ``MultiMedia3 Mixer'', ``TX_CODEC_DMA_TX_3, device120.logger1'')
+STREAM_DEVICE_CAPTURE_MIXER(FRONTEND_DAI_MULTIMEDIA3, ``VA_CODEC_DMA_TX_0'', ``TX_CODEC_DMA_TX_3'')
+STREAM_DEVICE_CAPTURE_ROUTE(FRONTEND_DAI_MULTIMEDIA3, ``MultiMedia3 Mixer'', ``VA_CODEC_DMA_TX_0, device110.logger1'', ``TX_CODEC_DMA_TX_3, device120.logger1'')

@@ 末尾（DP mixer/route 之后）追加 @@
+dnl Headset: RX_CODEC_DMA_RX_0 Audio Mixer MultiMedia4 (hw,3)
+STREAM_DEVICE_PLAYBACK_MIXER(RX_CODEC_DMA_RX_0, ``RX_CODEC_DMA_RX_0'', ``MultiMedia4'')
+STREAM_DEVICE_PLAYBACK_ROUTE(RX_CODEC_DMA_RX_0, ``RX_CODEC_DMA_RX_0 Audio Mixer'', ``MultiMedia4, stream3.logger1'')
```

注意：确认 I2S 线后若改 `SD_LINE_IDX_I2S_SD1`→`SD_LINE_IDX_I2S_SD0`，同步 `voice.toml` 的 i2s 配置（见 §4.5）。

### 4.3 UCM `HiFi.conf` 增补

(a) `Speaker` 设备 EnableSequence 增加功放槽位（或替换成类似）：

```text
cset "name='Top Amp Input' Left"
cset "name='Bottom Amp Input' Right"
cset "name='Top Mode' Speaker"
cset "name='Bottom Mode' Speaker"
```

(b) 在 `Speaker` 之后新增耳机设备（需 §4.1 的 MM4 / 0x4007 与 §4.1 内核链路）：

```text
SectionDevice."Headphones" {
    Comment "USB-C headset (WCD9395 HPH)"
    EnableSequence [
        cset "name='stream3.vol_ctrl3 MultiMedia4 Playback Volu' 8192"
        cset "name='RX_HPH PWR Mode' LOHIFI"
        cset "name='RX HPH Mode' CLS_H_HIFI"
        cset "name='RX_MACRO RX0 MUX' AIF1_PB"
        cset "name='RX_MACRO RX1 MUX' AIF1_PB"
        cset "name='RX INT0_1 MIX1 INP0' RX0"
        cset "name='RX INT1_1 MIX1 INP0' RX1"
        cset "name='RX INT0 DEM MUX' CLSH_DSM_OUT"
        cset "name='RX INT1 DEM MUX' CLSH_DSM_OUT"
        cset "name='RX_RX0 Digital Volume' 82"
        cset "name='RX_RX1 Digital Volume' 82"
        cset "name='HPHL_COMP Switch' 1"
        cset "name='HPHR_COMP Switch' 1"
        cset "name='HPHL Switch' 1"
        cset "name='HPHR Switch' 1"
        cset "name='CLSH Switch' 1"
        cset "name='HPHL_RDAC Switch' 1"
        cset "name='HPHR_RDAC Switch' 1"
    ]
    DisableSequence [
        cset "name='HPHL_RDAC Switch' 0"
        cset "name='HPHR_RDAC Switch' 0"
        cset "name='HPHL Switch' 0"
        cset "name='HPHR Switch' 0"
        cset "name='CLSH Switch' 0"
        cset "name='HPHL_COMP Switch' 0"
        cset "name='HPHR_COMP Switch' 0"
        cset "name='RX INT0_1 MIX1 INP0' ZERO"
        cset "name='RX INT1_1 MIX1 INP0' ZERO"
        cset "name='RX_MACRO RX0 MUX' ZERO"
        cset "name='RX_MACRO RX1 MUX' ZERO"
    ]
    Value {
        PlaybackPriority 200
        PlaybackPCM "hw:${CardId},3"
        PlaybackChannels 2
        JackControl "Headphone Jack"
        JackHWMute "Speaker"
    }
}
```

(c) 新增耳机麦克风（与 Mic1/Mic2 互斥；采集混音器从 VA 切回 TX）：

```text
SectionDevice."Headset" {
    Comment "USB-C headset microphone (AMIC2)"
    ConflictingDevice [
        "Mic1"
        "Mic2"
    ]
    EnableSequence [
        cset "name='MultiMedia3 Mixer VA_CODEC_DMA_TX_0' 0"
        cset "name='MultiMedia3 Mixer TX_CODEC_DMA_TX_3' 1"
        cset "name='ADC1 Switch' 0"
        cset "name='ADC1_MIXER Switch' 0"
        cset "name='ADC3 Switch' 0"
        cset "name='ADC3_MIXER Switch' 0"
        cset "name='ADC4 Switch' 0"
        cset "name='ADC4_MIXER Switch' 0"
        cset "name='ADC2 MUX' CH2_AMIC2"
        cset "name='ADC2_MIXER Switch' 1"
        cset "name='ADC2 Switch' 1"
        cset "name='MBHC Switch' 1"
        cset "name='TX1 MODE' ADC_LP"
        cset "name='ADC2 Volume' 10"
        cset "name='TX DEC0 MUX' SWR_MIC"
        cset "name='TX DEC1 MUX' SWR_MIC"
        cset "name='TX SMIC MUX0' SWR_MIC1"
        cset "name='TX SMIC MUX1' SWR_MIC1"
        cset "name='TX_DEC0 Volume' 84"
        cset "name='TX_DEC1 Volume' 84"
        cset "name='TX_AIF1_CAP Mixer DEC0' 1"
        cset "name='TX_AIF1_CAP Mixer DEC1' 1"
    ]
    DisableSequence [
        cset "name='TX_AIF1_CAP Mixer DEC0' 0"
        cset "name='TX_AIF1_CAP Mixer DEC1' 0"
        cset "name='TX SMIC MUX0' ZERO"
        cset "name='TX SMIC MUX1' ZERO"
        cset "name='MBHC Switch' 0"
        cset "name='ADC2 Switch' 0"
        cset "name='ADC2_MIXER Switch' 0"
    ]
    Value {
        CapturePriority 300
        CapturePCM "hw:${CardId},2"
        CaptureChannels 2
        JackControl "Mic Jack"
        JackHWMute "Mic1 Mic2"
    }
}
```

(d) DMIC 设备（以 DMIC0 为例，按需复制到 DMIC1..3；物理麦对应关系见 §7）。进入 DMIC 时把采集混音器从 TX 切到 VA，回到 AMIC 设备时需重新切回 TX（在 Mic1/Mic2/Headset 的 EnableSequence 各加前两行反向 cset）：

```text
SectionDevice."Mic3" {
    Comment "Digital microphone (DMIC0)"
    ConflictingDevice [
        "Mic1"
        "Mic2"
        "Headset"
    ]
    EnableSequence [
        cset "name='MultiMedia3 Mixer TX_CODEC_DMA_TX_3' 0"
        cset "name='MultiMedia3 Mixer VA_CODEC_DMA_TX_0' 1"
        cset "name='VA DEC0 MUX' VA_DMIC"
        cset "name='VA DEC1 MUX' VA_DMIC"
        cset "name='VA DMIC MUX0' DMIC0"
        cset "name='VA DMIC MUX1' DMIC0"
        cset "name='VA_AIF1_CAP Mixer DEC0' 1"
        cset "name='VA_AIF1_CAP Mixer DEC1' 1"
    ]
    DisableSequence [
        cset "name='VA_AIF1_CAP Mixer DEC0' 0"
        cset "name='VA_AIF1_CAP Mixer DEC1' 0"
        cset "name='VA DMIC MUX0' ZERO"
        cset "name='VA DMIC MUX1' ZERO"
    ]
    Value {
        CapturePriority 50
        CapturePCM "hw:${CardId},2"
        CaptureChannels 2
    }
}
```

(e) 安装 voice profile 后，在 HiFi 三个 `SectionVerb` 的 EnableSequence 开头都加
`cset "name='Voice Call UCM Switch' 0"`（避免开机恢复的开关导致 HiFi PCM 被拒，同 NX809J）。
在 voice profile 尚未安装前不要加（此时控制不存在）。

### 4.4 `conf.d/kaanapali/OnePlus-15.conf` 与 `VoiceCall.conf`

`conf.d/kaanapali/OnePlus-15.conf` 追加：

```text
SectionUseCase."Voice Call" {
    File "/Qualcomm/kaanapali/OnePlus-15/VoiceCall.conf"
    Comment "Modem calls"
}
```

`VoiceCall.conf`（以 NX809J 为模板，适配 TFA9865 无 `Profile` 控制的现状；先提供 Speaker 设备，
听筒路由待真机确认）：

```text
# Modem calls. Policy PCM 13 only exists when qcom/kaanapali/OnePlus-15-voice.bin
# is installed; the DSP carries the speech between modem and hardware.

SectionVerb {
    EnableSequence [
        cset "name='Voice Call UCM Switch' 0"
    ]
    DisableSequence [
        cset "name='Voice Call UCM Switch' 0"
    ]
    Value {
        TQ "Voice"
        Priority 1000
    }
}

SectionDevice."Speaker" {
    Comment "Speakers (2x TFA9865)"
    EnableSequence [
        cset "name='Top Mode' Speaker"
        cset "name='Bottom Mode' Speaker"
        cset "name='Top Amp Input' Left"
        cset "name='Bottom Amp Input' Right"
    ]
    Value {
        PlaybackPriority 100
        PlaybackPCM "hw:${CardId},13"
        PlaybackChannels 2
        PlaybackRate 48000
        PlaybackVolume "name='Voice Call Volume'"
    }
}

SectionDevice."Mic" {
    Comment "Handset microphone (AMIC1, verify against stock ACDB)"
    EnableSequence [
        cset "name='ADC2 Switch' 0"
        cset "name='ADC2_MIXER Switch' 0"
        cset "name='ADC3 Switch' 0"
        cset "name='ADC3_MIXER Switch' 0"
        cset "name='ADC4 Switch' 0"
        cset "name='ADC4_MIXER Switch' 0"
        cset "name='ADC1_MIXER Switch' 1"
        cset "name='ADC1 Switch' 1"
        cset "name='TX0 MODE' ADC_NORMAL"
        cset "name='ADC1 Volume' 12"
        cset "name='TX DEC0 MUX' SWR_MIC"
        cset "name='TX DEC1 MUX' SWR_MIC"
        cset "name='TX SMIC MUX0' SWR_MIC0"
        cset "name='TX SMIC MUX1' SWR_MIC0"
        cset "name='TX_DEC0 Volume' 84"
        cset "name='TX_DEC1 Volume' 84"
        cset "name='TX_AIF1_CAP Mixer DEC0' 1"
        cset "name='TX_AIF1_CAP Mixer DEC1' 1"
        cset "name='TX_AIF1 Capture Switch' 1"
        cset "name='Voice Call UCM Switch' 1"
    ]
    DisableSequence [
        cset "name='Voice Call UCM Switch' 0"
        cset "name='TX_AIF1_CAP Mixer DEC0' 0"
        cset "name='TX_AIF1_CAP Mixer DEC1' 0"
        cset "name='TX SMIC MUX0' ZERO"
        cset "name='TX SMIC MUX1' ZERO"
        cset "name='ADC1 Switch' 0"
        cset "name='ADC1_MIXER Switch' 0"
    ]
    Value {
        CapturePriority 100
        CapturePCM "hw:${CardId},13"
        CaptureChannels 2
        CaptureRate 48000
        CaptureSwitch "name='TX_AIF1 Capture Switch'"
    }
}
```

说明（已对照 `linux-perpetua` e82798fd6 核验）：`TX_AIF1 Capture Switch` 是 tx-macro 真实提供的
kcontrol，定义在 `sound/soc/codecs/lpass-tx-macro.c:2146` 的 `tx_macro_snd_controls[]`（由
`tx_macro_component_drv.controls` 注册，`tx_macro_capture_switch_get/put`）；`NX809J`、`astonsnd`、
`Xiaomi-11T-Pro` 的 `VoiceCall.conf` 同样用它作 `CaptureSwitch`，故保留该控制与 `CaptureSwitch`。
若目标内核确实没有该控制，才删除这两行（并说明 callaudio 的 Muted 不可用），不要改成不存在的名字。
`Voice Call Volume` 是 q6apm-voice 按 ACDB level 数创建的控制。听筒若最终确认为顶部 TFA9865 的
Receiver 模式或 WCD939x EAR，
再在 `VoiceCall.conf` 增加 `Earpiece` 设备（`Top Mode Receiver` 或 WCD EAR 路由），不影响 callaudio 的
`Speaker` 属性切换。

### 4.5 `devices/infiniti/audio/voice.toml`（模板，待原厂 ACDB）

原厂 ACDB 不在 vault 中（`vault/infiniti/` 只有 boot 与 modem 固件）。先从手机
stock vendor/odm（或 OTA/super）提取 ACDB 到
`$PHONEWAVE_VAULT/infiniti/reference/stock-audio-b/...`，再按实际文件名填入 `acdb`。初始 key 与 endpoint
可沿用同平台 nx809j（同一 Kaanapali ADSP 基线），但必须用 `voicegen list` 对 OnePlus 15 ACDB 校验。

```toml
# The OnePlus 15's voice call profile, qcom/kaanapali/OnePlus-15-voice.bin.
# In the vault: the stock ACDB extracted from vendor/odm (fill the real path).
acdb = "infiniti/reference/stock-audio-b/vendor/etc/acdbdata/<ACDB_FILE>.acdb"
firmware = "qcom/kaanapali/OnePlus-15-voice.bin"
vsid = 0x11C05000  # VOICEMMODE1

[rx]
port = "PRIMARY_MI2S_RX"
keys = [
  [0xA1000000, 0xA1000010],  # STREAMRX: VOICE_CALL_RX
  [0xA2000000, 0xA2000004],  # DEVICERX: HANDSET / SPEAKER (verify in stock ACDB)
  [0xAC000000, 0xAC000005],  # DEVICEPP_RX: VOICE_DEFAULT
  [0xAF000000, 0xAF000001],  # STREAMPP_RX: DEFAULT
  [0xB3000000, 0xB3000001],  # VSID: DEFAULT
]
converters = [0x465b, 0x41dd]  # verify with voicegen list
# Primary MI2S, 48 kHz 32-bit stereo (TFA9865 32-bit slots); SD line must match topology.
endpoint = 0x4615
format = [48000, 32, 2]
i2s = [0, 0, 2, 1]

[tx]
port = "TX_CODEC_DMA_TX_3"
keys = [
  [0xB1000000, 0xB1000007],  # STREAMTX: VOICE_CALL_TX
  [0xA3000000, 0xA3000004],  # DEVICETX: HANDSETMIC (verify against stock mic path)
  [0xAD000000, 0xAD00000F],  # DEVICEPP_TX: VOICE_FLUENCE_SMECNS (or ENDFIRE, verify)
  [0xB3000000, 0xB3000001],  # VSID: DEFAULT
]
endpoint = 0x43af
format = [48000, 16]
codec_dma = [1, 4]
```

生成命令（需要先构建 voicegen：`make -C services/audio/voicegen`；其 Makefile 直接 clone GitHub，
可按仓库规则改用镜像）：

```sh
build/voicegen <acdb> list <RX_KEYS> <TX_KEYS>   # 确认 key / endpoint / converter
python3 services/audio/voicegen/voiceprofile.py devices/infiniti/audio/voice.toml OnePlus-15-voice.bin
```

### 4.6 `build-boot.sh` 与 `phone.conf`（phonewave）

`devices/infiniti/boot/build-boot.sh` 在 topology 之后追加（voice.toml/ACDB 就绪后）：

```sh
python3 ${HERE:h:h:h}/services/audio/voicegen/voiceprofile.py $HERE/../audio/voice.toml \
	$T/device/firmware/qcom/kaanapali/OnePlus-15-voice.bin
```

`devices/infiniti/boot/tail/phone.conf` 追加（先确认设备有 `/dev/disk/by-partlabel/dsp*`；若 dsp 在 super
逻辑分区里，需同时补 `fastrpc-dsp-partition` 对逻辑分区的支持）：

```text
audio-pd=adsp
```

另外可把 UCM / 音频说明补到 `devices/infiniti/README.md`（aston 的 Audio/Calls 段落格式）。

## 5. 离线可执行步骤

1. 应用内核补丁并重编内核/镜像：
   ```sh
   git -C linux-perpetua apply /path/to/patches/0018-audio.patch
   # 按现有流程构建 kernel release 与 boot 镜像（devices/infiniti/boot/build-boot.sh）
   ```
2. 在 phonewave 工作树应用 §4.2–§4.6 改动；拓扑离线编译：
   ```sh
   m4 -I services/audio/topology devices/infiniti/audio/topology/OnePlus-15.m4 > /tmp/OnePlus-15.conf
   alsatplg -c /tmp/OnePlus-15.conf -o /tmp/OnePlus-15-tplg.bin
   # 预期只有 3 条 DAI widget undefined 提示（build-boot.sh 已过滤）
   ```
   （本 WSL 当前 PATH 中未找到 `alsatplg`，需在已打包 `alsa-utils`/`alsa-topology` 的环境执行。）
3. 重新打包 UCM 与镜像（UCM 在 rootfs 的 `alsa-ucm-phonewave` 包内）：
   ```sh
   image/pack alsa-ucm-phonewave
   # 重建 boot 镜像（topology，voice 就绪后 voice.bin）与 userdata，或对运行中的手机：
   # tools/phone-install HOST alsa-ucm-phonewave
   ```
4. 真机首次启动后，先确认声卡与拓扑已加载；按 §6 逐项验证。
5. 提取原厂 ACDB 后生成 voice profile，再重编一次 boot 镜像并安装 `VoiceCall.conf`。

## 6. 真机验证命令

通用：

```sh
cat /proc/asound/cards
cat /proc/asound/pcm
aplay -l; arecord -l
lsmod | grep -E 'snd_soc|wcd939|tfa9865|sc8280xp|q6apm|q6prm|lpass_(tx|rx|va)_macro|swr|soundwire'
dmesg | grep -iE 'tplg|kaanapali|OnePlus-15|wcd939|tfa9865|lpass|swr|soundwire|voice|q6apm|asoc|defer|MBHC'
amixer -c 0 scontrols
```

预期：声卡 `OnePlus-15`；PCM 0–3（`hw,0`/`hw,1`/`hw,2`/`hw,3`）；安装 voice profile 后出现 `hw,13` 与
`Voice Call Switch`/`Voice Call UCM Switch`/`Voice Call Volume`；`DP0 Jack` 存在；`Headphone Jack`/`Mic Jack` 存在。

扬声器（`hw,0`）：

```sh
amixer -c 0 cget name='Top Amp Input'; amixer -c 0 cget name='Bottom Amp Input'
amixer -c 0 cset name='Top Amp Input' Left; amixer -c 0 cset name='Bottom Amp Input' Right
amixer -c 0 cget name='Top Playback Volume'; amixer -c 0 cget name='Bottom Playback Volume'
speaker-test -D hw:0 -t sine -f 440 -c 2 -r 48000
# 若无声：把 topology 的 SD_LINE_IDX_I2S_SD1 改成 SD0 重编后复测，并确认 dmesg 中 tfa9865 probe / TDM 锁定日志
```

AMIC 录音（`hw,2`）：

```sh
amixer -c 0 cset name='MultiMedia3 Mixer VA_CODEC_DMA_TX_0' 0
amixer -c 0 cset name='MultiMedia3 Mixer TX_CODEC_DMA_TX_3' 1
arecord -D hw:2 -f S16_LE -r 48000 -c 2 -d 3 /tmp/mic.wav
# 逐一切换 Mic1/Mic2，确认 AMIC3/4 物理位置与电平
```

DMIC（`hw,2`，需补丁 0018 + §4.2/§4.3）：

```sh
amixer -c 0 cset name='MultiMedia3 Mixer TX_CODEC_DMA_TX_3' 0
amixer -c 0 cset name='MultiMedia3 Mixer VA_CODEC_DMA_TX_0' 1
amixer -c 0 cset name='VA DEC0 MUX' VA_DMIC
amixer -c 0 cset name='VA DEC1 MUX' VA_DMIC
amixer -c 0 cset name='VA DMIC MUX0' DMIC0
amixer -c 0 cset name='VA DMIC MUX1' DMIC0
amixer -c 0 cset name='VA_AIF1_CAP Mixer DEC0' 1
amixer -c 0 cset name='VA_AIF1_CAP Mixer DEC1' 1
arecord -D hw:2 -f S16_LE -r 48000 -c 2 -d 3 /tmp/dmic.wav
```

USB-C 模拟耳机（需补丁 0018 + §4.2/§4.3）：

```sh
amixer -c 0 contents | grep -iE "Headphone Jack|Mic Jack|MBHC|HPH|RX_"
cat /sys/class/typec/port0-partner/status 2>/dev/null
# 插入 USB-C 模拟耳机：Headphone Jack/Mic Jack 应变为 plugged/on
speaker-test -D hw:3 -t sine -f 440 -c 2 -r 48000
arecord -D hw:2 -f S16_LE -r 48000 -c 2 -d 3 /tmp/headset.wav   # 启用 Headset 设备后
dmesg | grep -iE 'wcd939|mbhc|typec|usbss|headset|audio accessory'
```

DP 音频（`hw,1`）：

```sh
cat /sys/class/drm/card*-DP-*/status
amixer -c 0 contents | grep -iE "DP0 Jack|DISPLAY_PORT_RX_0|Audio Mixer"
amixer -c 0 cset name='DISPLAY_PORT_RX_0 Audio Mixer MultiMedia2' 1
speaker-test -D hw:1 -t sine -f 440 -c 2 -r 48000
cat /proc/asound/card0/eld#* 2>/dev/null
```

通话（安装 voice.bin + VoiceCall.conf 后）：

```sh
ls -l /usr/lib/modules/*/firmware/qcom/kaanapali/OnePlus-15-voice.bin
systemctl --user status pipewire wireplumber callaudio
wpctl status | sed -n '/OnePlus-15/,/^$/p'
# 呼叫/被叫时 callaudio 应把声卡切到 Voice Call；检查：
busctl --user get-property org.callaudio /org/callaudio org.callaudio.CallAudio1 Active
amixer -c 0 cget name='Voice Call Volume'
amixer -c 0 cset name='Voice Call UCM Switch' 1   # 手工测试时打开；关闭后 HiFi PCM 恢复
dmesg | grep -iE 'q6apm|voice|tplg|adsprpcd|fastrpc'
journalctl --user -u callaudio -b --no-pager | tail -30
```

## 7. 未确认项 / 风险（需真机或原厂数据确认）

1. **I2S SD 线**：草稿用 SD1；原厂 pinctrl 对 data1 配了 pull-down，data0 配成输出，建议真机优先验证 SD0 变体。
2. **功放电平/保护**：TFA9865 无原厂 ACF/保护；`Top/Bottom Playback Volume` 默认 5/31，需对比原厂响度与破音。
3. **麦克风映射**：AMIC3/AMIC4/AMIC5 与机身物理麦、DMIC0..3 的位置及实际贴装、原厂增益未知；需逐个录音确认。
4. **听筒**：OnePlus 15 通话听筒是顶部 TFA9865（Receiver 模式）还是 WCD939x EAR（原厂有 `IN3_EAR`），需原厂 mixer_paths.xml/ACDB 或真机确认；当前 `VoiceCall.conf` 先走双扬声器。
5. **Voice profile 数据**：原厂 ACDB 不在 vault；`voice.toml` 的 key、endpoint、converter、DEVICERX/TX 选择需用 `voicegen list` 在真实 ACDB 上核对；SD0/SD1 或 16/32-bit 调整会影响 `format`/`i2s`。
6. **audio-pd 与 dsp 分区**：OnePlus 15 是否有独立 `/dev/disk/by-partlabel/dsp[_a/b]` 未确认（若在 `super` 逻辑分区内，需补 `fastrpc-dsp-partition` 逻辑分区挂载）；没有该 listener 时某些 stock 动态语音模块（Fluence NN 等）可能加载失败。
7. **q6apm/q6prm protection-domain**：当前沿用 `kaanapali.dtsi` 默认（`reg=1/2` + `msm/adsp/audio_pd`）；若真机 dmesg 显示 APM/PRM 服务失败，再参考 nx809j 改为 `reg=3/7` 并删除 `qcom,protection-domain`。
8. **VA macro 供电**：`lpass_vamacro` 未加 `vdd-micb-supply`（routing 走 WCD939x VA MIC BIAS）；若 probe 报缺 regulator 或 DMIC 无偏置，按实机确认后补 1.8 V 轨。
9. **UCM 条件控制**：`Voice Call UCM Switch` 仅在安装 voice profile 后存在；`HiFi.conf` 里必须等 voice.bin 一起加，避免出现无效 cset；`Headphones`/`Headset`/DMIC 设备需与补丁 0018 同步上线。

## Part 2：USB-C DisplayPort 音频（原 notes/dp-audio.md）

最后更新：2026-12-24

目标：在 OnePlus 15（PLK110 / infiniti）上通过 USB-C DP Alt Mode 输出 DisplayPort 音频。

### 1. 内核侧（已提交）

补丁：

- `patches/0012-arm64-dts-qcom-kaanapali-oneplus-infiniti-add-displayport-audio-link.patch`

在 `arch/arm64/boot/dts/qcom/kaanapali-oneplus-infiniti.dts` 的 `sound` 节点新增：

```dts
dp-dai-link {
    link-name = "DisplayPort Playback";
    codec { sound-dai = <&mdss_dp0>; };
    cpu { sound-dai = <&q6apmbedai DISPLAY_PORT_RX_0>; };
    platform { sound-dai = <&q6apm>; };
};
```

确认结果：

- `qcom,kaanapali-sndcard` 实际由 `sound/soc/qcom/sc8280xp.c` 驱动，内含 `DISPLAY_PORT_RX` 分支并创建 `DP0 Jack`。
- `mdss_dp0` 有 `#sound-dai-cells = <0>`，已配置为 `okay`；`msm_dp_audio.c` 已编译进 `CONFIG_DRM_MSM_DP=y`，DRM bridge 提供 `DRM_BRIDGE_OP_DP_AUDIO`。
- `q6apmbedai DISPLAY_PORT_RX_0`、`q6hdmi_ops`、`sc8280xp`、`snd-soc-hdmi-codec` 等模块均已包含在构建配置和 boot tail 模块中。
- `dp-dai-link` 无需额外 `no-pcm` / `nonatomic` / `playback-only`，机器驱动对含 `codec` + `platform` 的 link 自动处理。
- checkpatch：0 errors / 0 warnings；`devices/check`（含 dt-schema/hygiene）通过；两版镜像构建及 AVB/解包校验通过。

### 2. 用户态（尚未接入正式构建）

内核请求的拓扑路径为：

```text
/lib/firmware/qcom/kaanapali/OnePlus-15-tplg.bin
```

（`driver_name = "kaanapali"`，`card->name = "OnePlus-15"`；init 会将 `firmware_class.path` 指向 boot tail 的固件目录。）

对应 UCM 路径：

```text
/usr/share/alsa/ucm2/conf.d/kaanapali/OnePlus-15.conf
/usr/share/alsa/ucm2/Qualcomm/kaanapali/OnePlus-15/HiFi.conf
```

审计快照 `denial-mobile-2026.12.20` 的 `userdata.img` 中没有 OnePlus 15/`infiniti` 的 topology 或 UCM；`phonewave/devices/infiniti` 也还没有音频配置（当前发布与 phonewave 状态以官方渠道/最新仓库为准）。需要补：

1. `devices/infiniti/audio/topology/OnePlus-15.m4`：固定前端流顺序（例如 `hw,0` Speaker / `hw,1` DisplayPort / `hw,2` Capture），加入 `DISPLAY_PORT_RX_0` 设备子图与 mixer/route；
2. `devices/infiniti/boot/build-boot.sh`：用 `m4` + `alsatplg` 生成 `OnePlus-15-tplg.bin` 并放入 boot tail 的 `firmware/qcom/kaanapali/`；
3. UCM：`HiFi.conf` 中给 DP 加两层 `ControlExists` 保护（`DP0 Jack` 与 `DISPLAY_PORT_RX_0 Audio Mixer MultiMediaN`），`SectionDevice."HDMI"` 指到对应 PCM 编号；
4. 通过 `alsa-ucm-phonewave` 包或更新根文件系统安装 UCM。

参考实现：

- `phonewave/devices/nx809j/audio/topology/Nubia-NX809J.m4`（同 Kaanapali 平台，完整 DP 拓扑）
- `phonewave/devices/erhai/audio/topology/OnePlus-Pad3-tdm.m4`（m4 + alsatplg 打包参考）
- `phonewave/services/audio/ucm/ucm2/Qualcomm/kaanapali/Nubia-NX809J/HiFi.conf`（DP UCM 模板）
- `phonewave/services/audio/ucm/ucm2/Qualcomm/kaanapali/OnePlus-Pad4/HiFi.conf`（同 Kaanapali 基础 UCM）
- `phonewave/services/audio/topology/audioreach/subgraph-device-display-port-playback.m4`

#### 草稿状态

已在私有工作副本起草 OnePlus-15 topology + UCM 草稿：

- `m4` 展开成功；使用 `alsatplg` 1.2.6 实际编译通过，仅出现预期的 3 条 DAI widget undefined 提示（由 build 脚本过滤）；
- 生成 PCM 索引与 UCM 编号对齐：0=Speaker、1=DisplayPort、2=Capture；
- 尚未接入正式 boot 镜像/根文件系统，未真机验证；
- 仍需确认：Speaker I2S 使用 SD0 还是 SD1、TFA9865 左右槽位与增益/保护、AMIC3/4/5 麦克风映射、WirePlumber 卡名匹配（`alsa_card.platform-sound` vs `alsa_card.OnePlus-15`）。

### 3. 真机验证命令

```sh
cat /proc/asound/cards
cat /proc/asound/pcm
aplay -l
lsmod | grep -E 'snd_soc|hdmi_codec|sc8280xp|q6apm|qcom_common'
dmesg | grep -iE 'tplg|kaanapali|OnePlus-15|dp_audio|asoc|defer'

amixer -c 0 scontrols | grep -iE 'DP0|HDMI|DISPLAY_PORT'
amixer -c 0 contents | grep -iE "DP0 Jack|DISPLAY_PORT_RX_0|Audio Mixer"
cat /sys/class/drm/card*-DP-*/status
cat /proc/asound/card*/eld#* 2>/dev/null

amixer -c 0 cset "name='DISPLAY_PORT_RX_0 Audio Mixer MultiMedia2'" 1
speaker-test -D hw:0,1 -t sine -f 440 -c 2 -r 48000
```

判定要点：

- `cat /proc/asound/cards` 出现 `OnePlus-15` / `kaanapali` 声卡；
- 出现 `DP0 Jack` 且随显示器插拔变化（需要 DP sink 在 DPCD 报告支持音频）；
- 拓扑中具备 `DISPLAY_PORT_RX_0 Audio Mixer MultiMediaN`；
- 若 `dmesg` 报 `tplg firmware loading qcom/kaanapali/OnePlus-15-tplg.bin failed -2`，说明 tail/rootfs 未包含 topology。

---

## Part 3：OnePlus 15（infiniti）音频用户态离线打包验证（原 notes/audio-offline.md）

最后更新：2026-12-25

范围：按 `notes/audio.md`（§3–§4）的 headset / DMIC / Capture 草稿，把音频用户态改动
打包成 phonewave 补丁 `patches/0027-phonewave-infiniti-audio-userspace.patch`，并在不接触
设备、不 push 的前提下做离线验证。语音 profile（`OnePlus-15-voice.bin`）与原厂 ACDB 不在本次
交付内。

### 1. 输入与环境

- 项目记录：`notes/audio.md`（topology/UCM/voice 草稿与缺口）、`notes/phonewave-offline-check.md`
  （phonewave WIP、tail/rootfs 对齐与已知缺口）。
- phonewave 基线：`origin/main` 快照 `01f2aba`（本地临时克隆，仅离线操作）。参考实现：
  `devices/nx809j/audio/topology/Nubia-NX809J.m4`、`devices/erhai/audio/topology/OnePlus-Pad3-tdm.m4`、
  `services/audio/ucm/ucm2/Qualcomm/kaanapali/Nubia-NX809J/HiFi.conf`、
  `services/audio/ucm/ucm2/Qualcomm/sm8750/OnePlus-Pad3/HiFi.conf`、
  `services/audio/topology/audioreach/`。
- 本 Termux 环境中没有 `$WORKSPACE/phonewave` 共享 WIP 树，也没有 `m4`、`alsatplg`、
  `alsa-ucm-conf` 解析工具；因此补丁按 `notes/audio.md` 记录的草稿内容重建，验证限制见 §3、§5。
- 未运行真机命令、未连接 adb、未 push、未生成/伪造 `voice.bin`。

### 2. 补丁 0027 内容

文件：`patches/0027-phonewave-infiniti-audio-userspace.patch`（基于 phonewave `01f2aba`，
6 个文件，680 行新增）。

| phonewave 文件 | 内容 |
| --- | --- |
| `devices/infiniti/audio/topology/OnePlus-15.m4`（新） | MM1 Speaker（`S32_LE`，SD1）、MM2 DP、MM3 Capture 基础草稿；新增 MM4 headset playback（`S16_LE`，`hw,3`，子图 `0x4004`/模块 `0x6030`）、`RX_CODEC_DMA_RX_0` 设备子图（`0x4007`/`0x6070`）、`VA_CODEC_DMA_TX_0` 设备子图（`0x4008`/`0x6080`）；`MultiMedia3 Mixer` 同时接 `VA_CODEC_DMA_TX_0` 与 `TX_CODEC_DMA_TX_3`；新增 `RX_CODEC_DMA_RX_0 Audio Mixer MultiMedia4` 与对应 route |
| `services/audio/ucm/ucm2/Qualcomm/kaanapali/OnePlus-15/HiFi.conf`（新） | Speaker 设置 TFA9865 槽位（`Top Amp Input`=Left、`Bottom Amp Input`=Right）与 `Top/Bottom Mode`=Speaker；HiFi verb 打开/关闭 `RX_CODEC_DMA_RX_0 Audio Mixer MultiMedia4`；新增 `Headphones`（`hw,3`，WCD9395 HPH）、`Headset`（`hw,2`，AMIC2/MBHC，`Mic Jack`）和 `Mic3..Mic6`（`DMIC0..3`，VA macro）；`Headset`/`Mic1`/`Mic2` 与 DMIC 设备在 EnableSequence 中切换 `MultiMedia3 Mixer` 的 TX/VA 两个开关；各 capture 设备用互斥列表 |
| `services/audio/ucm/ucm2/conf.d/kaanapali/OnePlus-15.conf`（新） | `Syntax 4`，`SectionUseCase."HiFi"` 指向上面的 `HiFi.conf`（不含 Voice Call） |
| `devices/infiniti/boot/build-boot.sh`（改） | tail 打包前用 `m4 -I services/audio/topology` + `alsatplg` 生成 `firmware/qcom/kaanapali/OnePlus-15-tplg.bin`；只过滤 5 条预期的 kernel DAI widget undefined 提示（`Primary MI2S Playback`、`RX_CODEC_DMA_RX_0 Playback`、`VA_CODEC_DMA_TX_0 Capture`、`TX_CODEC_DMA_TX_3 Capture`、`DISPLAY_PORT_RX_0 Playback`），其余 alsatplg 错误仍输出并失败 |
| `devices/infiniti/README.md`（改） | 新增 `## Audio`：topology/UCM/四路 PCM 说明、未包含通话 profile 的说明与待真机确认项 |
| `services/audio/ucm/README.md`（改） | UCM 列表加入 `kaanapali/OnePlus-15` |

#### 2.1 PCM / 设备映射

| PCM | 流 | 后端 | UCM 设备 |
| --- | --- | --- | --- |
| `hw,0` | MultiMedia1 playback | `PRIMARY_MI2S_RX`（2× TFA9865） | `Speaker` |
| `hw,1` | MultiMedia2 playback | `DISPLAY_PORT_RX_0`（`mdss_dp0`） | `HDMI`（`DP0 Jack` + DP mixer 双重 `ControlExists` 保护） |
| `hw,2` | MultiMedia3 capture | `MultiMedia3 Mixer` → `TX_CODEC_DMA_TX_3` 或 `VA_CODEC_DMA_TX_0` | `Headset`、`Mic1`、`Mic2`、`Mic3..Mic6` |
| `hw,3` | MultiMedia4 playback | `RX_CODEC_DMA_RX_0`（WCD9395 HPH，USB-C 模拟耳机） | `Headphones` |

- `Mic1`/`Mic2` 沿用草稿：AMIC3/AMIC4 → ADC3 → `SWR_MIC2`；`Headset`：AMIC2 → ADC2 → `SWR_MIC1`，带 `MBHC Switch` 与 `JackControl "Mic Jack"`。
- `Mic3..Mic6` 对应 DMIC0..3（VA macro `VA_DEC0/1`→`VA_DMIC`、`VA DMIC MUX0/1`、`VA_AIF1_CAP Mixer DEC0/1`），`CapturePriority` 依次 50/45/40/35；物理麦克风对应关系仍未确认，可按真机结果删减/调整。
- 未添加 `VoiceCall.conf`、`SectionUseCase."Voice Call"`、`voice.toml`、`voice.bin`、`audio-pd=adsp`，也没有在 HiFi verb 里加入依赖 voice profile 的 `Voice Call UCM Switch`。

### 3. 离线验证结果

| 检查 | 结果 | 证据 |
| --- | --- | --- |
| 补丁应用到 phonewave `01f2aba` | ✅ 通过 | 临时克隆上 `git apply --check` 与 `git am` 均成功（提交主题 `infiniti: add audio topology and HiFi UCM profile`） |
| 与现有 phonewave 补丁系列组合 | ✅ 通过 | 在 `01f2aba` 上依次应用 `0003`、`0019`、`0021`、`0024`、`0025` 后再 `git apply --check 0027`、`git apply 0027` 成功；`build-boot.sh` 的插入位置选在 `cp -a $HERE/tail/. $T/device/` 后，不依赖 `0003` 对 cpio 行的改动 |
| `build-boot.sh` 语法 | ✅ 通过 | `zsh -n devices/infiniti/boot/build-boot.sh` |
| 补丁格式 | ✅ 通过 | `git diff --check HEAD^ HEAD` 无空白警告 |
| Topology 静态检查 | ✅ 通过 | 6 个 `include` 文件均存在于 `services/audio/topology`；子图/容器 ID 唯一（`0x4001/02/03/04/06/07/08/09/0a`）；模块起始 ID 唯一（`0x6001/10/20/30/60/70/80/90/a0`）；`STREAM_DEVICE_CAPTURE_MIXER` 含 `VA_CODEC_DMA_TX_0`+`TX_CODEC_DMA_TX_3`，`RX_CODEC_DMA_RX_0 Audio Mixer` 路由到 `MultiMedia4, stream3.logger1` |
| UCM 静态检查 | ✅ 通过 | 10 个 `SectionDevice` 名称唯一；花括号/方括号/引号平衡；`ConflictingDevice` 列表双向一致；PCM 映射为 Speaker=0、HDMI=1、Headphones=3、Headset/Mic1–6=2；所有 `cset` 带完整引号；verb/device 使用的 5 个 mixer 控制名与 topology 生成名一致 |
| `m4` 展开 topology `.conf` | ⚠️ 未执行 | 当前 Termux 环境无 `m4`（`pkg` 未安装，离线不拉取） |
| `alsatplg` 生成 `OnePlus-15-tplg.bin` | ⚠️ 未执行 | 当前环境无 `alsatplg`；预期仅出现 §2 列出的 5 条 kernel DAI undefined widget 提示 |
| UCM 由 `alsa-ucm-conf` 实际解析 | ⚠️ 未执行 | 环境无 UCM 解析器/`alsaucm`；仅做上述静态结构检查 |
| 真机/镜像验证 | ⚠️ 未执行 | 按任务要求不使用设备、不 push；`Project/PLK110-denial/scripts/build-boot-local.sh` 目前仍未调用 m4/alsatplg（见 §5） |

### 4. 运行/打包提示

有 `m4` 和 `alsa-utils`（含 `alsatplg`）的构建机上应执行：

```sh
# 在 phonewave 仓库根
git apply /path/to/patches/0027-phonewave-infiniti-audio-userspace.patch
m4 -I services/audio/topology devices/infiniti/audio/topology/OnePlus-15.m4 > OnePlus-15.conf
alsatplg -c OnePlus-15.conf -o OnePlus-15-tplg.bin
# 预期只提示 5 条 kernel DAI widget undefined（build-boot.sh 已过滤）
zsh -n devices/infiniti/boot/build-boot.sh
```

UCM 属于 rootfs 的 `alsa-ucm-phonewave` 包（`image/recipes/alsa-ucm-phonewave`），修改后需
重打该包；topology 由 `devices/infiniti/boot/build-boot.sh` 写入 boot tail 的
`firmware/qcom/kaanapali/OnePlus-15-tplg.bin`。真机验证项见 `notes/audio.md` §6
（重点：`Headphone Jack`/`Mic Jack`、`hw,3` 耳机播放、DMIC 录音与采集混音器切换）。

### 5. 阻塞与缺口

1. **原厂 ACDB / voice profile（阻塞通话）**：vault 与 device-backup 中仍无 vendor/odm/super
   或 `*.acdb`，不能离线生成 `OnePlus-15-voice.bin`。因此本补丁不含 `voice.toml`、
   `VoiceCall.conf`、`SectionUseCase."Voice Call"`、`audio-pd=adsp`，也没有 `hw,13`/`Voice Call *`
   控制。需从手机只读提取 stock ACDB 到 vault 后按 `notes/audio.md` §4.5–§4.6 生成并补 UCM；
   在此之前不要给 HiFi 加 `Voice Call UCM Switch`（控制不存在）。
2. **缺少 `m4`/`alsatplg`**：无法在本环境把 `.m4` 展开为 `.conf` 或用 `alsatplg` 编译校验
   topology；需在有 `m4` 与 `alsa-utils` 的构建环境完成，并确认只有预期的 5 条 undefined
   widget 提示。
3. **共享 WIP 树未在本环境出现**：补丁基于 `notes/audio.md` 记录的草稿和 phonewave `01f2aba`
   参考实现重建；若原 `$WORKSPACE/phonewave` WIP 后续又改了拓扑/UCM，需要按实际差异
   核对后再应用。
4. **项目构建链未同步**：本次只更新 phonewave 的 `devices/infiniti/boot/build-boot.sh`；
   `Project/PLK110-denial/scripts/build-boot-local.sh`（以及镜像打包脚本）仍未执行 m4/alsatplg
   或把 topology 放入 tail（见 `notes/phonewave-offline-check.md` §3.3），否则用该脚本构建的
   daily/debug tail 仍没有 `OnePlus-15-tplg.bin`。
5. **依赖内核补丁 0018**：`RX_CODEC_DMA_RX_0`/`VA_CODEC_DMA_TX_0` 链路、`IN1_HPHL`/`IN2_HPHR`、
   MBHC/USBSS graph 与 `Headphone Jack`/`Mic Jack` 控制都在 `patches/0018-audio.patch`；
   用户态补丁需与 0018 内核一起部署，否则 Headphones/Headset/DMIC 不可用。
6. **真机未确认项**（与 `notes/audio.md` §7 一致）：
   - Speaker 数据线 SD1 vs SD0（当前草稿 SD1）；若无声需改 `SD_LINE_IDX_I2S_SD0` 并同步
     `voice.toml`；
   - TFA9865 增益/保护、`Top Mode`/`Bottom Mode` 控制名与槽位映射需 `amixer` 实机确认；
   - AMIC3/4/5 与 DMIC0..3 对应机身的哪颗物理麦克风、是否贴装、原厂增益；
   - USB-C 耳机麦克风的 AMIC2/MBHC 与 HPH 增益（沿用 erhai/Pad3 值）；
   - `lpass_vamacro` 供电（`vdd-micb-supply`）、`dsp` 分区与 `audio-pd=adsp`、通话听筒路由。

### 6. 后续动作

1. 在构建机应用本补丁并运行 `m4`/`alsatplg` 验证，重打 `alsa-ucm-phonewave` 与 boot tail。
2. 修复 `scripts/build-boot-local.sh` 的 topology 构建路径（或在 daily/debug 构建中直接使用
   phonewave `build-boot.sh`），确认 tail 内有 `firmware/qcom/kaanapali/OnePlus-15-tplg.bin`。
3. 真机按 `notes/audio.md` §6 验证 Speaker、AMIC、DMIC、USB-C 耳机播放/耳机麦与 DP；记录
   DMIC/AMIC 物理映射后再精简/调整 UCM 设备。
4. 只读提取 stock ACDB 到 `$PHONEWAVE_VAULT/infiniti/reference/stock-audio...`，运行
   `voicegen`/`voiceprofile.py` 生成 `OnePlus-15-voice.bin`，再单独补 `VoiceCall.conf`、
   `conf.d` 的 `Voice Call` 与 `phone.conf` 的 `audio-pd=adsp`。
