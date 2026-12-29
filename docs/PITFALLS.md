# 项目踩坑记录（PITFALLS）

本文件记录 PLK110（OnePlus 15，SM8850）移植 Linux Perpetua 内核过程中踩过的坑。
每条按日期记录当时的真机现象、走错的方向、定位到的关键原因与最终结论；
只写已经发生过的事，未验证的结论会明确标注。

---

## 2026-12-25 AD296 面板白雪花屏

### 现象

2026-12-24 首次在真机上刷入 `boot-debug.img` + 官方 `init_boot.img`
（PLK110，AD296 面板，PanelID `0x00670400`）：

- 能进入 init_boot rescue shell，设备本身跑起来了；
- bootloader 第一屏正常；
- Linux 接管显示后，屏幕变成彩色条纹 / 黑白雪花噪点，隐约能看见 UI 轮廓。

背景：原厂 AD296 DTBO `timing@sdc_fhd_60` 的 on-command 共 282 包，驱动初版原样照搬，
其中 page07 `0x81` 的 100 字节长写是 DSC PPS。

### 误判与修正

**错误方向 A：以为是 RGB 4:4:4 与厂商 4:2:2 PPS 冲突。**

主线路径走 RGB 4:4:4，初版怀疑 AD296 初始化里的厂商 4:2:2 PPS 与之冲突。
补丁 0013 尝试把 AD296 初始化裁剪成 AA601 上游驱动的 RGB 方案：

- 删 `8b 21 e0` / `91 03` / page14 `80 00 82 01`；
- 把 `0x81` 的 4:2:2 PPS 换成 AA601 的 `0x80` RGB PPS。

重编后真机仍然花屏。后来确认：AA601 上游驱动的 RGB 方案是服务 AA601 的；
AD296 和 AA601 原厂 PPS 其实都是 DSC 1.2 native 4:2:2
（bpp 字段 `16<<4`，`convert_rgb=0`，PPS4=`0x21`、PPS5=`0x00`、PPS88=`1`）。
问题不在“4:4:4 vs 4:2:2 冲突”，而在主线和面板的 DSC 色度格式根本不一致。

### 关键线索

GitHub 搜索（通过 mb 容器 CDP Chrome + 代理）找到 Freak21227/kernel：

- commit `dffa565b48ba202eadbbd09f2d5b8316ee78833d`（`panel-oneplus-ac180.c`）
  写明 OnePlus 15 A0020 系列：AC180 是 DSC 1.2 4:4:4；AD296 和 AA601 是
  DSC 1.2 NATIVE 4:2:2。
- 配套 commit `6e774c5be57d65a376ab4941841cafe19b474077` 修改
  `drivers/gpu/drm/msm/dsi/dsi_host.c`：`convert_rgb = !(native_422 | native_420)`，
  DSC 1.2 时按 `native_422` 选择 `DRM_DSC_1_2_422` RC 参数表。

### 关键坑

**坑 1：native 4:2:2 的 PPS `bits_per_pixel` 与 RC 查表索引不一致。**

linux-perpetua 的 `rc_parameters_1_2_422` 表按 effective bpp `8<<4`（`DSC_BPP(8)`）索引，
但 native 4:2:2 的 PPS `bits_per_pixel` 字段必须是 `16<<4`（`0x100`）。
调 `drm_dsc_setup_rc_params()` 查表时要临时把 `bits_per_pixel` 减半，查完恢复，
再调 `drm_dsc_compute_rc_parameters()`。

用这套参数离线计算的 94 字节 PPS 与原厂 `0x81` PPS 逐字节完全一致
（已验证：`first_line_bpg_offset=13`、`initial_xmit_delay=341`、`initial_offset=2048`、
`initial_scale_value=10`、`mux_word_size=48`、`rc_model_size=8192`）。
DPU 的 `dpu_hw_dsc_1_2.c` 已支持 `native_422`（设置 native bits 并对硬件 bpp 加倍）。

**坑 2：bootloader 暖屏 DDIC 的首次上电时序（独立于 PPS）。**

Freak21227 实测备注（2026-07-21）：bootloader 留屏后 DDIC 处于暖屏 ON 状态，
直接发初始化序列会确定性地得到白雪花屏。需要先把 display off `0x28`（20ms）+
sleep in `0x10`（120ms）在 HS 模式发送，再做 RESX 复位，可恢复。
冷屏时这两条命令落在 sleeping chip 上也无害，返回错误可忽略继续。
本次修复在首次 prepare、复位前对 AD296 发送这组 DCS 下电命令。

**其它参考：**

- Sunshineix/pma120-uefi-build 的 `RawFiles/Panel_AD296_P_3_A0020_dsc_cmd.xml`
  和 `Panel_AA601_P_7_A0020_dsc_cmd.xml` 确认了初始化/PPS；两份 sprconfig XML
  只有 `FilterType` 不同（AD296=`2DAvgPhase1`，AA601=`2DAvgPhase0`）。
  XML 在 display on 前多出 page2d `ed 55 00`，但原厂 dtbo 与 Freak21227 驱动均无此包，
  暂未采用。
- 本地交叉验证选项：`/vendor/lib/modules/msm_drm.ko` 是原厂显示驱动，
  可用 `strings` / `objdump` 对照 DPU DSC native 4:2:2 寄存器；
  WSL 的 kernel 源码树没有 OPlus 显示驱动源码。

### 参考链接

- Freak21227/kernel commit `dffa565b48ba202eadbbd09f2d5b8316ee78833d`
  （`panel-oneplus-ac180.c`，OnePlus 15 A0020 DSC 色度格式说明）
- Freak21227/kernel commit `6e774c5be57d65a376ab4941841cafe19b474077`
  （`drivers/gpu/drm/msm/dsi/dsi_host.c`，`convert_rgb` / `DRM_DSC_1_2_422`）
- Sunshineix/pma120-uefi-build：
  `RawFiles/Panel_AD296_P_3_A0020_dsc_cmd.xml`、`RawFiles/Panel_AA601_P_7_A0020_dsc_cmd.xml`
- 本地原厂驱动：`/vendor/lib/modules/msm_drm.ko`

### 教训

1. 不要只看 vendor DTBO 序列，也不要只换 PPS 试错；先确认 panel 的 DSC 色度格式
   （native 4:2:2 还是 4:4:4），再核对主线的 `convert_rgb` 与 RC 参数表是否匹配。
2. 白雪花屏不一定是 DSC 参数本身的问题，还要考虑 bootloader 暖屏后 DDIC 仍处于 ON 状态，
   首次上电时序（display off + sleep in + RESX）同样关键。
3. 查表用的 effective bpp（`DSC_BPP(8)`）与 PPS 里要求的 `bits_per_pixel`（`16<<4`）
   是两回事，在线计算 PPS 时容易在这里出错。

### 状态

patch 0013 的 native 4:2:2 + 暖屏下电修复当时待真机复测；后续 0014/0015 补齐 DPU/DSI 修复后已于同日真机验证显示正常（见下文 2026-12-25 最终验证）。

---

## 2026-12-25 第二轮真机：DPU/DSI 仍按下游 8 bpp 语义导致 PP done 超时

**现象**：`0013` 镜像（kernel `#6`）仍花屏，且比上一版更严重（完全看不到 UI 轮廓，中上部偏紫）。
串口日志出现 `[dpu error]enc35 frame done timeout` / `failed wait_for_idle: id:35 ret:-110`；
`dpu devcoredump` 的 `dsi0_ctrl` 显示 `STATUS0=0x5`（CMD engine + MDP busy）、FIFO 全空、
命令流参数（WC=1273、212×2772、slice 636、COMP_MODE_CTRL=0x3901）与厂商一致。

**根因（对照一加 OSS `sm8850_b_16.0.0_oneplus_15` 的 vendor 显示驱动）**：
下游 `sde_dsc_helper` 在 `drm_dsc_config.bits_per_pixel` 里存有效 8 bpp，在 PPS 和 `DSC_MAIN_CONF`
里才乘 2；主线 DRM 的 `bits_per_pixel` 必须直接存 16<<4。但主线 DPU/DSI 仍保留下游的两处假设：

1. `dpu_hw_dsc_1_2.c` 对 `native_422` 再乘 2 → 硬件 bpp 写成 32.0（厂商 16.0）。
2. `dpu_encoder.c` 的 merge 公式同样再乘 2，且 `dpu_encoder_prep_dsc()` 只在 `num_phys_encs > 1`
   时走 merge 公式；AD296 的 2:2:1 拓扑（2 DSC + 1 INTF）因此算成 `initial_lines=2`（厂商 4）。
3. `dsi_host.c` 的 `dsi_adjust_pclk_for_compression()` / `dsi_cmd_pixel_rate()` 用 16 bpp 而非
   有效 8 bpp，算出 2.587 Gbps/lane 的链路速率（厂商 1112.6 Mbps）。

**修复**：见补丁 `0014-ad296-native422-dpu-dsi-fix.patch` 与 `notes/display.md` Part 1 第 7 节。

**教训**：把 vendor 驱动移植到主线时，同一个 `bits_per_pixel` 字段在两条代码路径里语义可能不同
（主线 DRM 已把 422 的 2 倍编码进字段，下游在 PPS/寄存器再乘）；移植时要逐处检查所有读取
`bits_per_pixel` 的地方（DPU 寄存器、initial_lines、DSI pclk、perf），并用 vendor 寄存器预期值
（如 AD296 的 `DSC_MAIN_CONF=0x205402CA`、链路速率 1112.6/1363.2 Mbps）做对账。

---

## 2026-12-25 第三轮：帧超时消除后仍花屏（0015）

0014 后 DPU 取帧超时消失、DSI 空闲，但画面仍错乱。逐寄存器对比官方
`OnePlusOSS/android_kernel_modules_and_devicetree_oneplus_sm8850` 的
`vendor/qcom/opensource/display-drivers/msm/sde/sde_hw_dsc_1_2.c` 后，剩下两处差异：

1. 厂商在 DSC 支持 full ICH precision 且 `bits_per_component > 8` 时置
   `ENC_DF_CTRL` **BIT(12)**；主线未实现，10bpc 下应补上（`0015` 新增
   `DPU_DSC_FULL_ICH_PREC` feature 并只在 kaanapali 目录启用）。
2. 主线在命令模式置 `DSC_CFG` **BIT(17)**，厂商命令模式不置（该位属于 4HS merge 配置）。

**教训**：把 vendor 显示驱动移植到主线时，除了 PPS/时序，还要把 vendor 的所有
DSC 控制位逐位对账；`dpu_hw_dsc_1_2.c` 在主线里比 vendor 少了 feature-gated 的位，
多了自行添加的位。

---

## 2026-12-25 最终验证：AD296 正常点亮

最终 0015 构建（`enc_df=0x12bc1004` 含 BIT(12)，`cfg=0x23501` 含 BIT(17)，
`main_conf=0x205402ca`，`lines=4`，`bpp=0x100`）真机显示正常。完整有效组合：

- DSIC 1.2 native 4:2:2：`bits_per_pixel=16<<4`、`native_422=1`、`convert_rgb=0`，
  PPS 与厂商 0x81 逐字节一致；
- DPU：`native_420` 才翻倍 bpp；2 DSC→1 INTF 走 merge `initial_lines=4`；
  10bpc 置 `ENC_DF_CTRL BIT(12)` `FULL_ICH_PREC`；**命令模式 `DSC_CFG BIT(17)` 必须保留**；
- DSI：422 用有效 8bpp 算链路速率；5 档 vtotal 对齐厂商 1112.6/1363.2 Mbps/lane；
- 首次 prepare 前 HS 发 `0x28`+20ms、`0x10`+120ms 处理暖屏 DDIC。

三个递进状态很有参考价值：0014（bit12=0, bit17=1）→ 帧通但花屏；0015 初版
（bit12=1, bit17=0）→ 全黑；最终（bit12=1, bit17=1）→ 正常。


---

## 2026-12-29 v6-nodp extroot bringup：首次进入 Denial OOBE 与剩余问题

背景：v6-nodp 内核（`boot-debug-extroot-v6-nodp.img`，`0039` 禁用 `mdss_dp0`）+ `init_boot-extroot-earlylog.img`（`fb1f9af7…`）+ 自定义 udev probe rootfs（外置 USB SSD 根）首次进入 Denial OOBE/桌面。完整记录见 `notes/extroot-v6-bringup.md` §4；用户态改动见 `rootfs/extroot-udev/README.md`。

### 坑 1：`mdss_dp0` / `aux_bridge` deferred 阻塞 `msm_drm` 绑定

- 现象：M91/M92 真机（自定义 udev probe 跳过 `audio-codec`）可进 `graphical.target`、Denial 启动，但**没有 `/dev/dri`**；`msm_drm` component master 始终不绑定。
- 线索：`/sys/kernel/debug/devices_deferred` 中 `9ad2000.displayport-controller` deferred、`aux_bridge` deferred（`failed to acquire drm_bridge`），其余显示组件（msm-mdss、msm_dpu、msm_dsi、msm_dsi_phy、dispcc、adreno、gmu、qcom-qmp-combo-phy）均已绑定。`mdss_dp0` 在板级 DTS 为 `status = "okay"`，其 controller 与 aux bridge 依赖没就绪，阻塞整个 component master。
- 临时 workaround：补丁 `0039-disable-mdss-dp0-drm-bind.patch` 只把 `&mdss_dp0` 覆盖为 `status = "disabled"`（v6 = v5d `f58332f47` + `0039`，提交 `24acf19e0`）。之后 `msm_drm` 只等 DSI+DPU 组件，`[drm] Initialized msm 1.13.0`、`msmdrmfb`、`/dev/dri/card0`、`renderD128` 出现，Denial 接管 DSI-1。
- 副作用与后续：DisplayPort 与 DP 音频当前不可用（板级 `dp-dai-link` 仍引用该 sound-dai）。这是临时诊断变体，后续需查清 `aux_bridge`/DP deferred 依赖并恢复 `mdss_dp0`（或正式延迟/隔离 DP）；不要把它当作最终修复。
- 参考：`notes/extroot-v6-build.md`、`notes/extroot-v6-bringup.md` §4.6。

### 坑 2：`audio-codec` udev trigger → `wcd939x-usbss` 重置 USB-C 开关 → 断开 USB-C SSD 根

- 现象：标准 `systemd-udev-trigger` coldplug 触发 `platform` 设备 `audio-codec` 时系统日志随之中断/挂起，疑似内核死锁。
- 根因（M86 只读调查）：触发 `audio-codec`（`qcom,wcd9395-codec`）会使 `snd_soc_wcd939x` 探测 WCD9395 codec、注册 typec mux/switch 并操作 reset GPIO，完成 component master 注册；此前 deferred 的 `wcd939x-usbss`（`3-000e`）因此重新 probe，其 `wcd939x_usbss_set` 先清空 USB-C 开关（`SWITCH_SETTINGS_ENABLE=0x80` 关闭含 DNL/DPR D+/D- 的开关）再重建。外置 SSD 根（RTL9210B，`usb1-1`/`/dev/sdg4`）走 USB-C 高速数据线，SSD 被断开导致所有落盘日志停止——不是内核死锁或 panic。
- 当前 workaround：rootfs mask `systemd-udev-trigger.service`，由 `/usr/local/sbin/extroot-udev-probe.sh` 逐项触发平台设备并记录 `SKIP_P audio-codec (known hang)`，随后按子系统触发其余设备（约 120 s）。代价：音频未启用（`wcd939x-usbss` 保持 deferred）；仅 mask trigger（不跑 probe）时系统不冻结但 DRM/Denial 不加载。
- 教训：外置 USB-C SSD 根场景下，常规 udev coldplug 的任意 codec/USB-C switch 重配置都可能断根；长期需在保持 USB-C SSD 根在线的前提下安全 probe/隔离 WCD9395 USBSS（M86 建议跳过 audio-codec uevent 或黑名单 `snd-soc-wcd939x`），恢复后再验证音频拓扑/UCM。不要用普通写盘日志判断是否“挂死”。
- 参考：`notes/extroot-v6-bringup.md` §4.4–§4.5、`rootfs/extroot-udev/README.md`。

### 坑 3：v6 显示剩余问题（颜色映射、开机动画、165 Hz）

- **颜色映射**：进入 Denial 后 UI 可辨认但颜色只剩紫/黑/绿，灰度图正常；不是 v3/v4 的彩色条纹/花屏。日志：Denial 扫描输出 `XR30` Linear（overlay `AR24` Linear），DSI DSC `native_422=1 bpc=10`（`convert_rgb=0`），无 DPU/DSI 错误或 frame timeout。v3（`0031-dpu` 禁 10-bit UBWC）与 v4（`0037-01` 全 RGB 强制 LINEAR + `0037-02`）真机仍花屏，v6 只多禁 `mdss_dp0`。灰度正常提示 RGB 通道位序/10-bit 打包、DSC 4:2:2 色度转换或 DPU 扫描格式配置方向；根因未定位，需做 8-bit `XR24`/DSC 4:2:2 vs RGB 4:4:4/DPU CSC A/B 并采 `/sys/kernel/debug/dri/0/{state,kms}`。
- **开机动画**：`simplefb` 注册 `a8r8g8b8 1272x2772x32`（0.27 s）→ AD296 probe（0.38 s）→ `msmdrmfb`（0.45 s）；`boot-animation` 经 fbdev 绘制。真机现象：起始花屏、播放结束停在末帧不再推进，单按电源键灭屏再亮后正常重绘进入 OOBE。疑与首次 compositor modeset/交接相关，需补 boot-animation/fbdev 到首次 atomic commit 的日志（参考 `notes/boot-animation-transition.md`、`notes/display-community-survey-2.md`）。
- **165 Hz 缺失**：Denial 显示设置只读到 60–144 Hz；`0022` 已实现 165 Hz compensation 切换规则，但当前模式表/panel 时序未暴露 165 Hz。需真机 `modetest`/导出 `/sys/class/drm/card0-DSI-1/modes`，核对 AD296 165 Hz timing 与 panel `num_timings`。
- 参考：`notes/extroot-v6-bringup.md` §4.1–§4.3、§5 下一步优先级。

---

## 附录：rescue shell DSC 调试命令（0015 调试构建，历史）

> 以下参数与 `dpu-dscN` 打印只存在于 0015 开发调试构建（kernel `#10`/`#16`）；最终整理后的镜像已移除这些临时 `module_param` 和日志，显示配置固定为验证通过的组合。保留作为当时 rescue 调试手段的记录。

在 rescue shell（官方 `init_boot` + debug boot）里可以直接切换 DSC 关键配置，无需重新编译或刷机；参数写入后触发一次新的显示提交（写 `tty0` 或 flash 一次 fbcon）即在当前帧生效。

| 参数（`/sys/module/msm/parameters/`） | 默认 | 含义 |
| --- | --- | --- |
| `dsc_full_ich_prec` | `1` | 1=对支持且 bpc>8 的 DSC 置 `ENC_DF_CTRL` BIT(12)（FULL_ICH_PREC，厂商行为）；0=不置 |
| `dsc_cmd_bit17` | `1` | 1=命令模式置 `DSC_CFG` BIT(17)（0014 能出图时的值）；0=不置（0015 黑屏时的值） |
| `dsc_422_bpp_double` | `0` | 1=DPU 对 native 42x 的 `bits_per_pixel` 再乘 2（即旧的 32.0 bpp 行为） |
| `dsc_bpp_override` | `0` | 非 0 时直接覆盖 DPU 写入 `DSC_MAIN_CONF` 的 bpp 字段（可用 `128`=8.0、`256`=16.0、`512`=32.0） |
| `dsc_initial_lines` | `-1` | >=0 时覆盖 DSC `initial_lines`；`-1` 自动计算 |

查看当前参数与寄存器：

```sh
ls /sys/module/msm/parameters/ 2>/dev/null
for p in dsc_full_ich_prec dsc_cmd_bit17 dsc_422_bpp_double dsc_bpp_override dsc_initial_lines; do
  echo -n "$p="; cat /sys/module/msm/parameters/$p 2>/dev/null; echo
done
# 若没有 /sys/module/msm/parameters，检查 ls /sys/module | grep -E 'msm|drm'
dmesg | grep 'dpu-dsc' | tail -10
# 例：dpu-dsc0: mode=0x3 bpp=0x100 lines=4 main_conf=0x205402ca enc_df=0x12bc1004 cfg=0x23501
```

修改参数并触发一帧（改了哪个值，观察屏幕变化后改回默认 `1/1/0/0/-1` 并再触发恢复）：

```sh
echo 0 > /sys/module/msm/parameters/dsc_full_ich_prec
echo 0 > /sys/module/msm/parameters/dsc_cmd_bit17
echo 512 > /sys/module/msm/parameters/dsc_bpp_override
echo 4 > /sys/module/msm/parameters/dsc_initial_lines
# 触发 fbcon 重绘（三选一，优先前两个）
printf '\033[2J\033[H' > /dev/tty0
cat /proc/version > /dev/tty0
echo 1 > /sys/class/graphics/fb0/blank; echo 0 > /sys/class/graphics/fb0/blank
```

典型排查顺序：

1. 先确认日志里有 `dpu-dsc0/1` 打印，核对 `main_conf/enc_df/cfg` 是否符合预期。
2. 先单独切换 `dsc_cmd_bit17=0` 与 `1`（其他保持默认），确认它是否是黑屏/花屏的关键位。
3. 再单独切换 `dsc_full_ich_prec=0/1`（其他保持默认），确认 FULL_ICH_PREC 对画面的影响。
4. 若画面仍错乱：`dsc_initial_lines` 依次试 `4/2/3/5`；`dsc_bpp_override` 依次试 `256/512`（16.0/32.0），每次改完触发重绘并截一次串口日志。
5. 确认帧缓冲本身是否正常（只写逻辑屏幕缓冲，不碰分区/数据）：

   ```sh
   dd if=/dev/zero of=/dev/fb0 bs=5120 count=2772
   ```

抓完整现场：

```sh
dmesg | tail -200 > /dev/ttyGS0 2>/dev/null
cat /sys/kernel/debug/dri/0/kms | head -n 220
cat /sys/kernel/debug/dri/0/state | head -n 120
cat /sys/kernel/debug/dri/0/fb
```

Tera Term 记得用 `File → Log` 落盘，方便把完整日志带回来。
