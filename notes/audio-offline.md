# OnePlus 15（infiniti）音频用户态离线打包验证

最后更新：2026-12-25

范围：按 `notes/audio.md`（§3–§4）的 headset / DMIC / Capture 草稿，把音频用户态改动
打包成 phonewave 补丁 `patches/0027-phonewave-infiniti-audio-userspace.patch`，并在不接触
设备、不 push 的前提下做离线验证。语音 profile（`OnePlus-15-voice.bin`）与原厂 ACDB 不在本次
交付内。

## 1. 输入与环境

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

## 2. 补丁 0027 内容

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

### 2.1 PCM / 设备映射

| PCM | 流 | 后端 | UCM 设备 |
| --- | --- | --- | --- |
| `hw,0` | MultiMedia1 playback | `PRIMARY_MI2S_RX`（2× TFA9865） | `Speaker` |
| `hw,1` | MultiMedia2 playback | `DISPLAY_PORT_RX_0`（`mdss_dp0`） | `HDMI`（`DP0 Jack` + DP mixer 双重 `ControlExists` 保护） |
| `hw,2` | MultiMedia3 capture | `MultiMedia3 Mixer` → `TX_CODEC_DMA_TX_3` 或 `VA_CODEC_DMA_TX_0` | `Headset`、`Mic1`、`Mic2`、`Mic3..Mic6` |
| `hw,3` | MultiMedia4 playback | `RX_CODEC_DMA_RX_0`（WCD9395 HPH，USB-C 模拟耳机） | `Headphones` |

- `Mic1`/`Mic2` 沿用草稿：AMIC3/AMIC4 → ADC3 → `SWR_MIC2`；`Headset`：AMIC2 → ADC2 → `SWR_MIC1`，带 `MBHC Switch` 与 `JackControl "Mic Jack"`。
- `Mic3..Mic6` 对应 DMIC0..3（VA macro `VA_DEC0/1`→`VA_DMIC`、`VA DMIC MUX0/1`、`VA_AIF1_CAP Mixer DEC0/1`），`CapturePriority` 依次 50/45/40/35；物理麦克风对应关系仍未确认，可按真机结果删减/调整。
- 未添加 `VoiceCall.conf`、`SectionUseCase."Voice Call"`、`voice.toml`、`voice.bin`、`audio-pd=adsp`，也没有在 HiFi verb 里加入依赖 voice profile 的 `Voice Call UCM Switch`。

## 3. 离线验证结果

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

## 4. 运行/打包提示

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

## 5. 阻塞与缺口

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

## 6. 后续动作

1. 在构建机应用本补丁并运行 `m4`/`alsatplg` 验证，重打 `alsa-ucm-phonewave` 与 boot tail。
2. 修复 `scripts/build-boot-local.sh` 的 topology 构建路径（或在 daily/debug 构建中直接使用
   phonewave `build-boot.sh`），确认 tail 内有 `firmware/qcom/kaanapali/OnePlus-15-tplg.bin`。
3. 真机按 `notes/audio.md` §6 验证 Speaker、AMIC、DMIC、USB-C 耳机播放/耳机麦与 DP；记录
   DMIC/AMIC 物理映射后再精简/调整 UCM 设备。
4. 只读提取 stock ACDB 到 `$PHONEWAVE_VAULT/infiniti/reference/stock-audio...`，运行
   `voicegen`/`voiceprofile.py` 生成 `OnePlus-15-voice.bin`，再单独补 `VoiceCall.conf`、
   `conf.d` 的 `Voice Call` 与 `phone.conf` 的 `audio-pd=adsp`。
