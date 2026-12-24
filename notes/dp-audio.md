# USB-C DisplayPort 音频适配说明

最后更新：2026-12-24

目标：在 OnePlus 15（PLK110 / infiniti）上通过 USB-C DP Alt Mode 输出 DisplayPort 音频。

## 1. 内核侧（已提交）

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

## 2. 用户态（尚未接入正式构建）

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

当前官方 `userdata.img` 中没有 OnePlus 15/`infiniti` 的 topology 或 UCM；`phonewave/devices/infiniti` 也还没有音频配置。需要补：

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

### 草稿状态

已在私有工作副本起草 OnePlus-15 topology + UCM 草稿：

- `m4` 展开成功；使用 `alsatplg` 1.2.6 实际编译通过，仅出现预期的 3 条 DAI widget undefined 提示（由 build 脚本过滤）；
- 生成 PCM 索引与 UCM 编号对齐：0=Speaker、1=DisplayPort、2=Capture；
- 尚未接入正式 boot 镜像/根文件系统，未真机验证；
- 仍需确认：Speaker I2S 使用 SD0 还是 SD1、TFA9865 左右槽位与增益/保护、AMIC3/4/5 麦克风映射、WirePlumber 卡名匹配（`alsa_card.platform-sound` vs `alsa_card.OnePlus-15`）。

## 3. 真机验证命令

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
