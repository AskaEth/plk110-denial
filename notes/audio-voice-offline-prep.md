# OnePlus 15（infiniti）通话语音 / UCM 离线准备（audioprep）

最后更新：2026-12-28

范围：纯离线只读调查 + 草稿补丁。未连接/操作真机、未刷写、未 push；只读检查
WSL 的 `phonewave-main`（HEAD `8b505d8`）、`linux-perpetua-v74`、`device-backup/`、
`vault/` 与 Denial rootfs 镜像；临时提取物全部放在 `tmp-m59/` 并在完成后清理。
产出：`patches/0033a-phonewave-infiniti-tfa9865-amp-switch-and-sd-line.patch`、
`patches/0033b-phonewave-infiniti-voice-call-profile-and-ucm.patch`，以及本报告。

## 1. 结论摘要

| 项 | 结果 | 关键证据 |
| --- | --- | --- |
| 原厂 ACDB / 音频标定 | ❌ 离线备份中不存在 | `device-backup/backup` 只有 boot/init_boot/vendor_boot/dtbo/modem/bluetooth/persist/modemst；无 `vendor`/`odm`/`super`/`dsp` 镜像，全盘未找到 `*.acdb`；`persist.img` 的 `/media` 只有两个 20 B 的文本 `tfa_cali*.bin`（设备私有，见 §2.2） |
| Denial rootfs 现状 | ⚠️ 镜像早于 0027 | `userdata.img`（2026.12.20）含 `callaudio`、`calls-manager`、`fastrpc-audio`、`alsa-ucm-phonewave`；`conf.d/kaanapali` 只有 `Nubia-NX809J/OnePlus-Pad4/Xiaomi-17/Kaanapali-MTP`，无 `OnePlus-15*`；无 `voice.bin`/`tplg`/ACDB |
| `voice.toml` | ✅ 已起草（草稿值） | `0033b` 新增 `devices/infiniti/audio/voice.toml`；key/endpoint/converter 暂沿用同平台 NX809J，ACDB 路径为占位，需 `voicegen list` 在真 ACDB 上核对 |
| Voice Call UCM | ✅ 已起草 | `0033b` 新增 `VoiceCall.conf`（Earpiece/Speaker + Mic，`hw,13`）和 `conf.d` 的 `Voice Call`；HiFi verb 开机清 `Voice Call UCM Switch` |
| 语音拓扑改动 | ✅ 无需新增图 | `q6apm_voice_create()` 只在有效 `voice.bin` 时创建 policy PCM 13/控制；`sc8280xp_add_voice_links()` 复制现有 `PRIMARY_MI2S_RX`/`TX_CODEC_DMA_TX_3` 后端链路；拓扑 m4/alsatplg 仍可离线编译 |
| TFA9865 映射 | ⚠️ 关键缺陷已补 | 驱动 DAPM `Amp` 虚拟开关默认断开（`connect=invert=0`），0027 的 Speaker 未设 `Top/Bottom Amp Switch` → 真机会无声；`0033a` 补上并参数化 `SPEAKER_SD_LINE` |
| DMIC / USB-C 耳机 UCM | ✅ 已核对控制名 | 0027 的设备控制名逐一对照 `tfa9865.c`/`wcd939x.c`/`lpass-tx-macro.c`/`lpass-rx-macro.c`/`lpass-va-macro.c` 存在；物理麦克风映射/增益仍待真机 |
| 需真机确认 | 仍多 | ACDB key/endpoint/converter、VoiceCall 听筒（顶部 TFA Receiver）/底部静音、手麦 AMIC 选择、SD0/SD1、增益/保护、`audio-pd` 与 dsp 分区、耳机通话路由 |

## 2. 离线资产检查结果

### 2.1 环境与工具

- WSL：`phonewave-main` HEAD `8b505d8`（`infiniti: port WIP and candidate patches onto phonewave main`，
  已含 `0027` topology/UCM 草稿）；`linux-perpetua-v74`（perpetua/v7.4 基线）；
  `device-backup/backup/`；`images/denial-mobile-2026.12.20/.../userdata.img`。
- WSL 有 `m4`、`alsatplg`（1.2.6）、`zsh`、`debugfs`、`dtc`；**Python 3.10.12 没有
  `tomllib`**（也没有 `tomli`）。`services/audio/voicegen/voiceprofile.py` 与
  `image/tests/phonewave-tail` 的 front-camera 检查都需要 Python 3.11+，这是构建机前置条件，
  不是本次补丁引入的问题。`voicegen` 的 Makefile 会 clone ARGS（`ARGS_URL` 默认 GitHub；
  按仓库规则可覆盖为 `https://gh-proxy.com/https://github.com/Audioreach/audioreach-graphservices.git`）。

### 2.2 备份 / 持久分区 / Denial rootfs

- `device-backup/backup/`：`boot_a/b`、`init_boot_a/b`、`vendor_boot_a/b`、`dtbo_a/b`、`modem_a/b`、
  `bluetooth_a/b`、`persist.img`、`modemst1/2.img`。**没有 `vendor`、`odm`、`super`、`dsp` 分区镜像**。
  对所有镜像做字符串扫描未发现 `acdb`、`mixer_paths`、`audio_platform_info` 等数据。
- `persist.img`（ext4）：
  - `/media/tfa_cali.bin`、`/media/tfa_cali_f0.bin`：各 20 B，ASCII 数字文本（工厂 TFA 扬声器
    标定，内容为设备私有，**本文不记录具体数值**）。主线 `tfa9865.c` 不读取这些文件，也没有
    对应的 f0/R0 校准路径；它们不是 ACDB，不能生成 `voice.bin`。
  - `/engineermode/test_record/` 无音频相关条目；`/data` 下只有指纹标定/OTP 文件。
  - 其它顶层（`/holos_rfs`、`/vcc`、`/qcc`、`/secnvm` 等）未发现音频标定数据。
- Denial rootfs（`userdata.img`，sparse ext4，只读 `debugfs` 检查，借用了同批调查的只读
  `tmp-m57/userdata.raw` 副本）：
  - 已安装：`alsa-ucm-phonewave-2026.12.19.r35`、`alsa-ucm-conf`、`alsa-utils`、`callaudio`、
    `calls-manager`、`fastrpc-audio`、`cs35l41-protection`、`pipewire`/`wireplumber`。
  - `/usr/share/alsa/ucm2/conf.d/kaanapali/` 只有 `Kaanapali-MTP.conf`、`Nubia-NX809J.conf`、
    `OnePlus-Pad4.conf`、`Xiaomi-17.conf`；`Qualcomm/kaanapali/` 下没有 `OnePlus-15/`。
  - `/usr/lib/systemd/system/adsprpcd_audiopd.service` 与
    `adsprpcd_audiopd.service.d/audio-libraries.conf`（`ADSP_LIBRARY_PATH=/run/dsp/adsp`，
    `Requires=fastrpc-dsp-partition.service`）已在镜像内；`/usr/share/wireplumber/wireplumber.conf.d/51-phone-audio.conf`
    已匹配 `alsa_card.platform-sound`（另匹配 `alsa_card.OnePlus-Pad3`）；`53-call-sink-running.conf`
    只匹配 Pixel 6。
  - rootfs 内无 topology/`voice.bin`/ACDB/`lpi-gate` 配置。**0027 和 0033 的 UCM 都需重打
    `alsa-ucm-phonewave` 包/rootfs 才会出现**。

### 2.3 原厂 DTBO 中的音频事实（只读解析 `dtbo_b.img`）

- `fragment@178` 是 OnePlus 15 实际 sound 节点：`qcom,model = "canoe-mtp-snd-card"`，
  `qcom,mi2s-audio-intf = <1>`、`qcom,tdm-audio-intf = <0>`、`qcom,pri-mi2s-gpios = <&pri_mi2s_pinctrl>`；
  `qcom,audio-routing` 与主线 0018 一致：`AMIC1→MIC BIAS1`、`AMIC2→MIC BIAS2`、
  `AMIC3→MIC BIAS4`、`AMIC4→MIC BIAS3`、`AMIC5→MIC BIAS1`，`IN1_HPHL→HPHL_OUT`、
  `IN2_HPHR→HPHR_OUT`、`IN3_EAR→AUX_OUT`（参考树通用路由；见 §3.3 对听筒的判断）。
- MBHC：`qcom,msm-mbhc-usbc-audio-supported = <1>`、`qcom,msm-mbhc-hs-mic-max/min-threshold-mv =
  <0xa28>/<0x70>`（2600/112 mV）、`hphl-swh=0`、`gnd-swh=0`、`oplus,mbhc-headset-micbias-alwayon=1`。
- 功放：`fragment@179` 两个 `nxp,tfa98xx`：`@34`（reset gpio2、`tfa_channel=<0>`）与 `@35`
  （reset gpio160、`tfa_channel=<1>`）；`fragment@180` `oplus_audio_drv` 声明
  `oplus,speaker-i2s-id = <0>`（primary MI2S）及 codec 名 `tfa98xx.0-0034`/`tfa98xx.0-0035`。
- `pri_mi2s_pinctrl` 同时配置了 `i2s0_sck`、`i2s0_ws`、`i2s0_data0`、`i2s0_data1`；DTBO
  `fragment@181..184` 把四者 drive-strength 设为 4，其中 data1（SD1 对应的第 4 项）额外设
  `bias-pull-down`；active 配置里 data0/data1 都是 `func2` + `output-high`（sleep 为 input+pull-down）。
  **DT 只能说明两条数据线都被配置，无法判断功放实际接 SD0 还是 SD1**。
- DTBO 字符串中没有 ACDB 文件名/路径，也没有 `persist/media/tfa_cali` 之外的音频标定线索。

## 3. Phonewave / 内核结构分析

### 3.1 voice profile 加载与拓扑要求

- `sound/soc/qcom/qdsp6/q6apm-voice-backend.h`：
  `Q6APM_VOICE_PROFILE = "qcom/%s/%s-voice.bin"`，`card->driver_name = "kaanapali"`、
  `card->name = "OnePlus-15"`（DTS `model`），因此固定路径是
  `qcom/kaanapali/OnePlus-15-voice.bin`，与 `build-boot.sh` 写入 tail 的位置一致。
- 读取头部 `MVSA` v2（40 字节）：RX port（`PRIMARY_MI2S_RX`=16）、TX port（`TX_CODEC_DMA_TX_3`=120）、
  RX 采样率/位宽（32→`S32_LE`）、TX decimator mask、音量级数；字段缺失或非法会返回 `-EINVAL`。
- `q6apm-dai-driver.c:1207-1226`：`q6apm_dai_component_probe()` 调 `q6apm_voice_create()`；
  无 profile 时返回 NULL（`-ENOENT`），函数提前返回，**不会创建 PCM 13 和 `Voice Call *` 控制**；
  有有效 profile 时才 `q6apm_voice_pcm_create()` 创建 `Voice Policy` PCM（id 13）及三个控制
  （`Voice Call Switch`、`Voice Call UCM Switch`、`Voice Call Volume`）。
- `sc8280xp_add_voice_links()`（`sound/soc/qcom/sc8280xp.c:641-691`）：按 profile 的 `rx_port`/`tx_port`
  查找现有物理 BE DAI link，复制成私有 `Voice Playback`/`Voice Capture`（id 14/15）；voice 驱动打开它们，
  RX 强制 `board->rx_format`/48 kHz/2ch，TX 强制 `S16_LE`/48 kHz/2ch 并校验 codec decimator mask。
  **因此拓扑不需要新增 Voice 前端流或设备子图**；现有 4 个 FE（`hw,0..3`）与 DT 的
  `speaker-playback-dai-link`/`wcd-capture-dai-link` 已足够。
- 推论：`voiceprofile.py` 里 `[tx]` 的 `codec_dma = [1, 4]` 与 UCM 把 `TX_AIF1_CAP Mixer DEC0/1`、
  `TX SMIC MUX0/1` 都接到 `SWR_MIC0` 的做法（同 NX809J）匹配；若 ACDB 给 TX endpoint 2 通道，
  `tx_decimators` mask 为 `0x3`，需要两路 decimator 都在 channel map 中。

### 3.2 callaudio 与 UCM verb

- `services/audio/callaudio`（rootfs 中已安装并启用）：跟随 system bus 的
  `org.dmail.Voice1.Calls`，在 dialing/alerting/active/held 时把 PipeWire 声卡 profile 切到
  UCM verb `"Voice Call"`，结束后切回原 profile（不写入 WirePlumber 保存的选择）。
  - `set_profile()` 选择名称 `"Voice Call"` 或 `"Voice Call (…)"` 中优先级最高的 profile；
    `Speaker` 属性（`set_profile_with(VERB,"Speaker")`）选择名字里含 `Speaker` 的 `Voice Call` profile；
  - 每个 UCM 设备的 `PlaybackVolume`/`CaptureSwitch` 分别供 call volume / mute；
  - 没有 `CallPCM`（策略 PCM 13 由 q6apm voice 直接提供）也不需要。
- UCM 设备组合规则：没有 `ConflictingDevice` 的设备会在同一 profile 里同时启用，互相冲突的
  输出设备产生多个组合 profile（参考 aston HiFi：Mic1/Mic2 冲突 → `HiFi (Mic1, Speaker)` 等；
  Moto G42 VoiceCall：Earpiece/Speaker/Headphones 互相冲突 → 每路一个组合 profile）。
  因此 `0033b` 的 `VoiceCall.conf`：
  - `Earpiece` 与 `Speaker` 互相 `ConflictingDevice`，`Mic` 不冲突 → 形成
    `Voice Call (Earpiece, Mic)` 与 `Voice Call (Speaker, Mic)`；
  - `Earpiece` `PlaybackPriority 200` > `Speaker 100`，默认选听筒；`Speaker` 属性可选扬声器；
  - `Mic` 的 `EnableSequence` 最后写 `Voice Call UCM Switch 1`（触发内核在 HiFi PCM 关闭后启动
    voice 图），`DisableSequence` 先写 0；`CaptureSwitch` 用 `TX_AIF1 Capture Switch`；
  - `SectionVerb` 的 Enable/Disable 都把 `Voice Call UCM Switch` 清 0（避免上次异常的保存状态）。
- HiFi verb 也必须在 EnableSequence 开头写 `Voice Call UCM Switch 0`（同 NX809J/astonsnd 注释：
  ALSA 会在开机恢复保存的控制值，若为 1 会拒绝 HiFi PCM，PipeWire 只剩 Voice Call profile）。
  `0033b` 已在 HiFi 的 3 个 DP 分支 verb 中补上第一行。

### 3.3 TFA9865 Top/Bottom 映射与关键 DAPM 发现

- 原厂：`@34`（top，I2C 0x34，reset gpio2）`tfa_channel=0`，`@35`（bottom，0x35，reset gpio160）
  `tfa_channel=1`。主线 DTS 用 `sound-name-prefix = "Top"/"Bottom"`、`nxp,sense-slot = 0/1`；
  驱动控制：
  - `Playback Volume`（`TDM_GAIN_TDMSPKG` 0..31，无文档标度，越大越衰减；无 board config 时 probe
    写入默认 5）；
  - `Mode`：`Speaker`/`Receiver`（Receiver 关 boost、输入 -6 dB、低噪声常开，注释明确是给
    驱动听筒的功放用的）；
  - `Amp Input`（DAPM mux `Left`/`Right`）；
  - **`Amp` 虚拟 DAPM 开关（kcontrol 名 "Switch"）**：`SOC_DAPM_SINGLE_VIRT("Switch", 1)`，
    `reg = SND_SOC_NOPM`、`invert = 0`。`sound/soc/soc-dapm.c:dapm_set_mixer_path_status()` 对
    虚拟 mixer 设 `p->connect = invert` → 初始为 0（断开）；`dapm_cnew_widget()` 给 widget 名加
    `Top `/`Bottom ` 前缀，`snd_soc_cnew()` 生成控制名 **`Top Amp Switch` / `Bottom Amp Switch`**。
    非 board 路由 `{"Amp","Switch","Amp Input"}` 在开关为 0 时 AMPE/BOOST/POWER 路径不通。
  - 结论：0027 的 `HiFi.conf` Speaker 只设了 `Amp Input`/`Mode`，**漏了 `Top/Bottom Amp Switch 1`**，
    按源码推断真机扬声器会无声。`0033a` 在 Speaker 的 EnableSequence 增加
    `Top Amp Switch 1` / `Bottom Amp Switch 1`，DisableSequence 清 0。
- 通道映射：top=Left、bottom=Right（与原厂 `tfa_channel` 0/1 对应）保留；`SPEAKER_SD_LINE`
  默认 `SD_LINE_IDX_I2S_SD1`（与 NX809J 相同），`0033a` 让 `.m4` 可用
  `-D SPEAKER_SD_LINE=SD_LINE_IDX_I2S_SD0` 构建另一条线（对应 `voice.toml` `[rx] i2s` 行号 2→1）。
  两条线的选择仍需真机听音确认。
- 听筒（Earpiece）判断：q6apm voice profile 的 RX port 只有一个（`PRIMARY_MI2S_RX`），
  `Voice Playback` 私有链路复制的是 `speaker-playback-dai-link`（两颗 TFA9865），当前不能把通话
  RX 改走 WCD939x 的 `RX_CODEC_DMA_RX_0`（原厂 sound 节点的 `IN3_EAR→AUX_OUT` 是参考树通用
  路由残留）。结合 TFA9865 驱动专门实现 `Mode Receiver`，`0033b` 把 `Earpiece` 草拟为：
  `Top Amp Switch 1`、`Bottom Amp Switch 0`、`Top Amp Input Left`、`Top Mode Receiver`；
  `Speaker` 为两颗功放 `Speaker` 模式并开两个 Amp Switch。听筒实际路径（顶部 TFA Receiver
  还是其它）与底部静音效果仍需真机确认。
- 增益/保护：原厂保护在 Android 侧，主线无 ACF/保护；`persist/media/tfa_cali*.bin` 不被主线驱动
  使用；`Playback Volume` 保持驱动默认 5，待真机对比响度/破音。

### 3.4 DMIC / USB-C 耳机 UCM（0027）核对

已在 `linux-perpetua-v74` 源码中逐项确认控制名/枚举值存在：

- TFA9865：`Top/Bottom Amp Switch`（本次补）、`Amp Input`（Left/Right）、`Mode`
  （Speaker/Receiver）、`Playback Volume`；前缀 `Top/Bottom` 来自 `sound-name-prefix`
  （`soc-component.c:1394`、`soc-dapm.c:dapm_prefix`）。
- WCD9395 HPH（`HiFi.conf` Headphones）：`RX_HPH PWR Mode`（`lpass-rx-macro.c`，`"ULP"`/`"LOHIFI"`）、
  `RX HPH Mode`（`wcd939x.c` wcd9395，`CLS_H_HIFI` 等）、`RX_MACRO RX0/1 MUX`（`AIF1_PB`）、
  `RX INT0_1/INT1_1 MIX1 INP0`（`RX0`/`RX1`）、`RX INT0/1 DEM MUX`（`CLSH_DSM_OUT`）、
  `RX_RX0/1 Digital Volume`、`HPHL/HPHR_COMP Switch`、`HPHL/HPHR/CLSH Switch`（wcd939x）、
  `HPHL_RDAC/HPHR_RDAC Switch`（wcd939x DAPM mixer `HPHL_RDAC`/`HPHR_RDAC` 的 `"Switch"` 控制）。
- 耳机麦（`Headset`）：`ADC2 MUX = CH2_AMIC2`、`ADC1..4 Switch`/`_MIXER Switch`、`MBHC Switch`、
  `TX0..3 MODE`（wcd939x，`ADC_LP`/`ADC_HIFI`/`ADC_NORMAL`）、`ADC1..4 Volume`（0..20）、
  `TX DEC0/1 MUX = SWR_MIC`、`TX SMIC MUX0/1`、`TX_DEC0/1 Volume`、`TX_AIF1_CAP Mixer DEC0/1`、
  `TX_AIF1 Capture Switch`（`lpass-tx-macro.c:2177`）。
- DMIC0..3（`Mic3..Mic6`）：`VA DEC0/1 MUX = VA_DMIC`（`lpass-va-macro.c` `adc_mux_text`）、
  `VA DMIC MUX0/1 = DMIC0..3`（`dmic_mux_text`）、`VA_AIF1_CAP Mixer DEC0/1`，以及
  `MultiMedia3 Mixer VA_CODEC_DMA_TX_0` / `TX_CODEC_DMA_TX_3`（topology 生成）。
- 仍需真机：AMIC1..5 与机身物理麦克风/增益的对应、DMIC0..3 实际贴装与映射、USB-C 耳机麦
  （AMIC2/MBHC）与 HPH 增益（沿用 Pad3 值 82/默认）、`lpass_vamacro` 供电（`vdd-micb-supply`）。

### 3.5 `voice.toml` 草稿与生成链

`0033b` 新增 `devices/infiniti/audio/voice.toml`：

- `acdb = "infiniti/reference/stock-audio-b/vendor/etc/acdbdata/<ACDB_FILE>.acdb"`（占位，提取后
  填真实文件名/目录；vault 根下相对路径）；
- `firmware = "qcom/kaanapali/OnePlus-15-voice.bin"`；
- `[rx] port = "PRIMARY_MI2S_RX"`、`format = [48000, 32, 2]`（TFA9865 只声明 `S32_LE` 且要求
  32-bit slot）、`i2s = [0, 0, 2, 1]`（LPAIF、primary interface、SD1=2、DSP word select）；
- `[tx] port = "TX_CODEC_DMA_TX_3"`、`format = [48000, 16]`、`codec_dma = [1, 4]`；
- `keys` / `converters`（`0x465b, 0x41dd`）/ endpoints（RX `0x4615`、TX `0x43af`）暂与同平台
  NX809J 一致；`DEVICEPP_TX` 先用 `0xAD00000F`（Fluence SMECNS，需要 `audio-pd=adsp` 加载
  stock Fluence 模块），并在注释给出失败时尝试 `0xAD000009`（ENDFIRE）的备选；必须用
  `build/voicegen <ACDB> list <RX_KEYS> <TX_KEYS>` 在真实 ACDB 上核对后再生成。
- `build-boot.sh`（0033b）：在 topology 之后用 `sed` 从 `voice.toml` 取 `acdb` 路径，缺文件时
  打印缺失路径并 `exit 1`；存在时调用 `voiceprofile.py` 生成
  `$T/device/firmware/qcom/kaanapali/OnePlus-15-voice.bin`。`voiceprofile.py` 需要 Python 3.11+
  与已构建的 `services/audio/voicegen/build/voicegen`。

### 3.6 audio-pd / fastrpc

- `phone.conf`（0033b）新增 `audio-pd=adsp`；`services/dsp/fastrpc/tail-units` 已有规则
  `audio-pd=adsp → multi-user.target.wants/adsprpcd_audiopd.service`，rootfs 中
  `adsprpcd_audiopd.service`/`audio-libraries.conf` 已存在（`Requires=fastrpc-dsp-partition.service`，
  `ADSP_LIBRARY_PATH=/run/dsp/adsp`）。
- `FEATURES.md:678` 记录 infiniti 的 `cdsprpcd` 从 `dsp_a` 取 stock shells，说明 dsp 分区存在；
  但 `dsp_a` 内的 `adsp/` 音频模块（如 `fluence_nn_module_fvxiv.so.1` 等）未离线备份，
  `adsprpcd_audiopd` 与 q6apm 在 infiniti 上的实际启动/加载仍需真机确认。

## 4. 草稿补丁 0033a / 0033b

均基于 `phonewave-main` `8b505d8`（已在其中含 0027），按顺序应用：

| 补丁 | 文件 | 内容 |
| --- | --- | --- |
| `0033a-phonewave-infiniti-tfa9865-amp-switch-and-sd-line.patch` | `devices/infiniti/audio/topology/OnePlus-15.m4`、`services/audio/ucm/ucm2/Qualcomm/kaanapali/OnePlus-15/HiFi.conf` | ① Speaker Enable 加 `Top Amp Switch 1`、`Bottom Amp Switch 1`，Disable 清 0；② m4 增加 `SPEAKER_SD_LINE` 默认 `SD_LINE_IDX_I2S_SD1`，可用 `-D SPEAKER_SD_LINE=SD_LINE_IDX_I2S_SD0` 生成 SD0 变体 |
| `0033b-phonewave-infiniti-voice-call-profile-and-ucm.patch` | 新增 `devices/infiniti/audio/voice.toml`、`services/audio/ucm/ucm2/Qualcomm/kaanapali/OnePlus-15/VoiceCall.conf`；改 `conf.d/kaanapali/OnePlus-15.conf`、`HiFi.conf`（三个 verb 首行清 `Voice Call UCM Switch 0`）、`devices/infiniti/boot/build-boot.sh`（ACDB 检查 + voiceprofile.py）、`devices/infiniti/boot/tail/phone.conf`（`audio-pd=adsp`）、`devices/infiniti/README.md` | Voice Call UCM（Earpiece/Speaker/Mic，`hw,13`）、`SectionUseCase."Voice Call"`、voice profile 打包、audio-domain listener 与文档；所有 voice 参数为草稿，需原厂 ACDB |

- `0033a` 可独立应用到 `8b505d8`；`0033b` 按顺序依赖 `0033a`（同文件 HiFi.conf 的上下文）。
  `0033b` 未修改 `patches/README.md`/`HARDWARE_ADAPTATION.md`（不在 M59 允许范围内），
  后续合并时需同步索引与状态。

## 5. 离线验证结果

| 检查 | 结果 | 证据 |
| --- | --- | --- |
| 临时 clone `8b505d8` 上 `git am` 0033a+0033b | ✅ 通过 | 两个 commit 成功生成（`0033a` 可单独 `git apply --check`；`0033b` 单独 apply 需 0033a 的上下文） |
| `zsh -n devices/infiniti/boot/build-boot.sh` | ✅ 通过 | 修改后语法检查 rc=0 |
| m4 + alsatplg（默认 SD1） | ✅ 通过 | m4 rc=0，2494 行；alsatplg rc=0，24,396 B，SHA-256 `6183a3b6bec3b2ba8dcf78a9b2921232b1268f7e5a0c5196658ea6daed71fa60`（与之前 v7.4 构建的 tplg 完全相同，说明 0033a 未改变默认 topology 产物）；stderr 仅 5 条预期 kernel DAI widget undefined（`Primary MI2S Playback`、`RX_CODEC_DMA_RX_0 Playback`、`VA_CODEC_DMA_TX_0 Capture`、`TX_CODEC_DMA_TX_3 Capture`、`DISPLAY_PORT_RX_0 Playback`） |
| m4 + alsatplg（`-D SPEAKER_SD_LINE=SD_LINE_IDX_I2S_SD0`） | ✅ 通过 | 与默认 conf 仅差 `AR_TKN_U32_MODULE_SD_LINE_IDX "2"→"1"`；tplg 24,396 B，SHA-256 `5fc8dbaa4f62e62ffe150025e34be621b04f6485b85f09aa0d7e6a87cf71fc80`；stderr 同样只有 5 条预期提示 |
| UCM 静态检查 | ✅ 通过 | 花括号/方括号/引号平衡；HiFi 10 个、VoiceCall 3 个 `SectionDevice` 名称唯一；`ConflictingDevice` 双向对称；65 个唯一 cset 控制名；topology 生成的 mixer/volume 控制名在生成的 conf 中存在 |
| `voice.toml` 键/括号检查 | ✅ 基本通过 | 键名/格式/括号/引号检查通过；WSL Python 3.10 无 `tomllib`，未用 `voiceprofile.py` 实际解析（需 Python 3.11+） |
| `build-boot.sh` 缺 ACDB 检查 | ✅ 通过 | 在假 vault 上运行片段：打印 `OnePlus-15-voice.bin needs the stock ACDB at …/<ACDB_FILE>.acdb` 并退出 1，不产生 traceback |
| `image/tests/phonewave-system-programs` | ✅ 通过 | `phonewave-system programs: all checks pass` |
| `image/tests/phonewave-tail` | ⚠️ 部分（环境限制） | `phone.conf` 的 `audio-pd=adsp` 规则通过检查；infiniti tail 生成器实际输出 `multi-user.target.wants/adsprpcd_audiopd.service -> /usr/lib/systemd/system/adsprpcd_audiopd.service`；整脚本在 `denial/front-camera.json` 检查处因 Python 3.10 无 `tomllib` 提前失败（与本次改动无关） |
| `git diff --check` | ✅ 通过 | 两 commit 无空白错误 |
| `alsaucm` 实际解析 UCM | ⚠️ 未执行 | WSL 无声卡、无 `snd-dummy`/`snd-aloop` 模块，`alsaucm -n` 要求打开声卡，无法离线解析；只做了静态结构与控制名核对 |
| 真机/镜像验证 | ⚠️ 未执行 | 按任务要求无设备、无刷写、无 push；rootfs 仍是 2026.12.20 旧包 |

## 6. 需要真机 / 后续动作

### 6.1 提取原厂 ACDB 与音频配置（真机只读）

```sh
# 只读列出候选目录，不修改分区
adb shell su -c 'ls -l /vendor/etc/acdbdata /odm/etc/acdbdata /vendor/etc/acdbdata/* /odm/etc/acdbdata/* 2>/dev/null'
adb shell su -c 'ls -l /vendor/etc/mixer_paths*.xml /odm/etc/mixer_paths*.xml \
  /vendor/etc/audio_platform_info*.xml /odm/etc/audio_platform_info*.xml 2>/dev/null'
# 将所需 ACDB（及 mixer_paths/audio_platform_info）只读拷到 vault：
#   $PHONEWAVE_VAULT/infiniti/reference/stock-audio-b/vendor/etc/acdbdata/...
# 记录文件名/大小/SHA256；不把 ACDB/序列号/标定值放入 git 仓库。
```

1. 填 `devices/infiniti/audio/voice.toml` 的 `acdb` 路径；构建 `voicegen`
   （`make -C services/audio/voicegen`，需要 gcc/autotools/Python 3.11+；若 GitHub 直连受限，按
   仓库规则用 `ARGS_URL=https://gh-proxy.com/https://github.com/Audioreach/audioreach-graphservices.git`）。
2. `build/voicegen <ACDB> list <RX_KEYS> <TX_KEYS>` 确认 STREAMRX/DEVICERX/STREAMTX/DEVICETX 的
   key、endpoint、converter 与 ACDB 是否对应；核对 `DEVICERX`（手听/扬声器）、`DEVICETX`
   （手麦）和 `DEVICEPP_TX`（Fluence SMECNS / ENDFIRE）；用 `voiceprofile.py` 生成
   `OnePlus-15-voice.bin`，检查 MVSA v2 头（ports 16/120、48 kHz/32 bit 等）与文件大小。
3. 从 `mixer_paths.xml`/`audio_platform_info.xml` 核对：手麦是哪个 AMIC、TFA 通道/增益、USB-C
   耳机 HPH 路径、听筒是否顶部 TFA Receiver、是否有独立听筒驱动/路由。
4. 应用 0033a + 0033b（顺序），运行 `devices/infiniti/boot/build-boot.sh` 生成 tail
   （含 `OnePlus-15-tplg.bin`、`OnePlus-15-voice.bin`），重打 `alsa-ucm-phonewave` 并安装到 rootfs
   （或 `image/pack alsa-ucm-phonewave` / `tools/phone-install` 对应包）。

### 6.2 真机验证清单

- 声卡/控制：`cat /proc/asound/pcm` 应出现 `hw,13`（Voice Policy）及 `Voice Call Switch`/
  `Voice Call UCM Switch`/`Voice Call Volume`；`wpctl status` 应出现
  `Voice Call (Earpiece, Mic)`、`Voice Call (Speaker, Mic)` 等 profile。
- 扬声器：`amixer -c 0 scontrols | grep -E "Amp Switch|Amp Input|Mode|Playback Volume"` 确认
  `Top/Bottom Amp Switch` 存在且 cset 生效；`speaker-test -D hw:0 ...`；若无声把 topology 换成
  `-D SPEAKER_SD_LINE=SD_LINE_IDX_I2S_SD0` 重编并同步 `voice.toml` `i2s = [0,0,1,1]`；核对
  `Top/Bottom Playback Volume` 默认 5 的响度/破音。
- 通话：用 dmail 拨号/来电验证 callaudio 自动切 verb；`busctl --user set-property org.callaudio
  /org/callaudio org.callaudio.CallAudio1 Speaker b true/false` 切换扬声器/听筒；分别听顶部
  TFA9865 Receiver、底部是否真的静音（`Bottom Amp Switch 0`）、麦克风是否收发（AMIC1；若无声
  尝试 AMIC3/4/5 对应的 ADC3/ADC4/ADC2 与 `SWR_MIC2/3/1`）；调 `Voice Call Volume`、麦静音
  `TX_AIF1 Capture Switch`；看 `dmesg | grep -iE 'q6apm|voice|tfa9865|wcd939|swr'`、
  `journalctl --user -u callaudio -b`、`systemctl status adsprpcd_audiopd fastrpc-dsp-partition`、
  `ls /run/dsp/adsp`。若 `GRAPH_OPEN`/voice START 失败，先查 ACDB key/endpoint/converter，
  再试 `DEVICEPP_TX = 0xAD000009`（ENDFIRE）。
- USB-C 耳机/DMIC：按 `notes/audio.md` §6 验证 `Headphone Jack`/`Mic Jack`、`hw,3` 播放、
  `Headset` 采集、`Mic3..Mic6`（DMIC0..3）采集与 `MultiMedia3 Mixer` 切换；记录物理麦位置与增益。
- 保存状态：通话中重启/异常掉电后重启，确认 HiFi verb 清 `Voice Call UCM Switch 0` 后 HiFi PCM
  可正常打开。

### 6.3 已知限制 / 仍需真机或后续任务

1. **ACDB 缺失**：无法生成/验证 `OnePlus-15-voice.bin`；`voice.toml` 的 key、endpoint、converter、
   `DEVICERX/TX`、Fluence 模块选择均为同平台草稿值。
2. **SD0/SD1 未定**：default topology 仍 SD1；需真机听音切换；`SPEAKER_SD_LINE` 已可一键切换。
3. **TFA9865 增益/保护/映射**：无 ACF/保护，`persist/media/tfa_cali*.bin` 主线未用；top/bottom
   slot 与 `Playback Volume` 待真机；`Top/Bottom Amp Switch` 控制名按 DAPM 源码推导，需
   `amixer` 实机确认。
4. **听筒路径**：`Earpiece` 草拟为顶部 TFA9865 `Mode Receiver` + 底部 Amp Switch 0；若原厂
   实际用 WCD939x EAR 或其它路由，需要额外内核/voice profile 支持（当前 voice RX 只支持一个
   后端 `PRIMARY_MI2S_RX`），真机确认后再调整。
5. **USB-C 耳机通话**：当前 Voice Call UCM 只覆盖 PRIMARY_MI2S RX + TX_CODEC_DMA_TX_3 单 voice
   profile；通话切到 USB-C 耳机（WCD939x HPH/RX_CODEC_DMA_RX_0）需要另一份 voice profile/
   内核多后端支持，未在本次范围。
6. **audio-pd / dsp 分区**：`FEATURES.md` 记录 `dsp_a` 被 CDSP 使用，但 `dsp_a/adsp` 内 stock
   Fluence 模块与 `adsprpcd_audiopd` 实际启动未离线验证。
7. **构建机 Python**：voiceprofile.py 与 phonewave-tail 测试需要 Python 3.11+；当前 WSL 3.10
   只能通过本报告的 m4/alsatplg/静态检查，需升级 Python 或换用 3.11+ 环境。
8. **rootfs 未重打**：即使应用补丁，现有 Denial rootfs 镜像（2026.12.20）仍无 OnePlus-15 UCM；
   需重打 `alsa-ucm-phonewave`（及包含 tail 的新 boot 镜像）并真机安装。
9. **UCM 解析未离线执行**：`alsaucm` 需要真实声卡；建议在构建机/真机上首次开声卡后用
   `alsaucm -c ... list verbs/devices` 或 PipeWire 日志确认 `Voice Call (Earpiece, Mic)` 等 profile 名称。

## 7. 隐私与清理

- 未记录/导出：`persist/media/tfa_cali*.bin` 的内容、序列号、IMEI/MAC、指纹数据等。
- 本次 WSL 临时目录 `tmp-m59/`（clone、提取的 `dtbo_b.dts`、生成的 conf/tplg、测试副本等）和
  Termux `$TMPDIR/m59/` 已在完成后删除；未修改共享 `phonewave-main`、`vault/`、`device-backup/`
  或 `userdata.img`；未操作设备、未 push。
