# AD296 面板显示特性移植说明

日期：2026-12-24（2026-12-25 追加 `0013` 原生 4:2:2 DSC 与热启动修正）

对应补丁：`patches/0004-ad296-display-features.patch`（基于 `linux-perpetua` 分支 `plk110`，HEAD `d77f54d5d`，即已包含 `0002` AD296 面板核心初始化补丁）；`patches/0013-ad296-native-422-dsc.patch`（基于 `plk110` HEAD `2a5c8f35c`，已包含 `0004`/`0006`）。

## 1. 范围与输入

只读检查了原厂 `dtbo` 反编译得到的两个面板节点：

- `qcom,mdss_dsi_panel_AD296_P_3_A0020_dsc_cmd`（PLK110 面板，BOE）
- `qcom,mdss_dsi_panel_AA601_P_7_A0020_dsc_cmd`（上游兼容面板）

从 `timing@sdc_fhd_120` 节点提取了 AD296 专属的 AOD / low-power / 动态浮帧 / HBM / gamma 命令序列，以及对应的面板能力属性。补丁只修改 `drivers/gpu/drm/panel/panel-oneplus-infiniti-aa601.c`，不修改共享内核源码树，也不包含固件、设备数据或本地环境路径。

## 2. 驱动映射

驱动按 `ctx->model` 区分面板型号（`0002` 已引入 `oneplus,infiniti-ad296` compatible），所有新增分支都只在 `ONEPLUS_PANEL_AD296` 下生效；AA601 的原有命令与路径保持不变。

### 2.1 命令表

AD296 命令以“长度字节 + DCS 命令/payload”的紧凑表形式保存，由 `oneplus_ad296_seq_multi()` 逐包调用 `mipi_dsi_dcs_write_buffer_multi()` 发送。2 字节表项会以 DCS short write with parameter 发送，3 字节及以上以 DCS long write 发送，和驱动原有 `mipi_dsi_dcs_write_seq_multi()` 的行为一致。

| 驱动函数 / 表 | 原厂 DTBO 属性 | 原始长度/包数 | 说明 |
| --- | --- | --- | --- |
| `oneplus_ad296_low_power_update()` | `qcom,mdss-dsi-aod-high-mode-command`、`qcom,mdss-dsi-aod-low-mode-command`、`qcom,mdss-dsi-ultra-low-power-aod-on/off-command` | aod 23 B/2 包 ×2；ulp 31 B/3 包 ×2 | 高低 AOD 亮度命令与 AA601 相同；AD296 的 ulp 命令末尾多了 `ff 5a a5 00` 页复位 |
| `oneplus_ad296_low_power_on()` | `qcom,mdss-dsi-lp1-command` | 377 B/38 包 | 以高 AOD 亮度 `51 00 00 03 dd` 结束，随后由 update 应用 dim/ulp |
| `oneplus_ad296_low_power_off()` | `qcom,mdss-dsi-ultra-low-power-aod-off-command` + `qcom,mdss-dsi-nolp-command` | 31 B/3 包 + 285 B/29 包 | 先 ulp off，再 nolp，最后恢复当前背光亮度 |
| `oneplus_ad296_set_dynamic_float()` | `oplus,mdss-dsi-dynamic-float-default-te-command`、`oplus,mdss-dsi-dynamic-float-te-command`、`oplus,mdss-dsi-dynamic-float-dc-te-command` | 155 B/11 包、145 B/10 包、145 B/10 包 | 对应 `oplus,dynamic-float-te-support = <1>` |
| `oneplus_ad296_set_hbm()` | `qcom,mdss-dsi-hbm-max-command`、`qcom,mdss-dsi-hbm-exit-max-command` | 10 B/1 包 ×2 | `51 10 ed` / `51 0f fe`；与 AA601 相同，但只在 AD296 上开放 |
| `oneplus_ad296_set_gamma()` | `oplus,dsi-panel-gamma-compensation-command` | 198 B/16 包 | 对应 `oplus,gamma-compensation-support`；payload 在原厂 DTBO 中为全零占位，见风险说明 |

### 2.2 低功耗状态机

- 原有 `oneplus_aa601_low_power_update/on/off()` 增加 `ctx->model == ONEPLUS_PANEL_AD296` 分支，改为调用上面的 AD296 实现。
- AD296 低功耗进入：发送精确 `lp1-command`，重置 `dim_sent` / `ulp_sent`，再复用共享状态机按 `ambient_brightness` / `ambient_low_power` 发送 AOD 高低亮度与 ulp on/off。
- AD296 低功耗退出：发送精确 ulp off + `nolp-command`，随后发送当前背光亮度；`hbm` 状态在进入 AOD 时清零。
- `oneplus_aa601_power_off()` 会把 `hbm`、`gamma`、`dynamic_float_sent` 重置为掉电后的默认值；`dynamic_float` 请求值会保留并在下次 `enable()` 时补发。
- 背光更新在 `ctx->low_power`、`ctx->hbm` 或 ambient blank 期间跳过，避免覆盖 AOD / HBM 亮度。

### 2.3 新增 sysfs 控制（仅 AD296）

这些属性挂在原有 `oneplus_aa601_groups` 下，AA601 设备上访问时返回 `-EOPNOTSUPP`；AA601 默认初始化与亮灭行为不受影响。

| 属性 | 取值 | 行为 |
| --- | --- | --- |
| `dynamic_float` | `default` / `te` / `dc` | 在面板已 prepare 且不处于 low-power 时发送对应精确序列；写入时即发送所选模式（包括显式选择 `default`，以补齐 `on-command` 未包含的 page `0x1f` 默认块）。 |
| `hbm` | `0` / `1` | 面板已 prepare 且不处于 low-power 时发送 HBM max 或 exit max；开启时抑制背光更新，关闭时恢复当前背光亮度。 |
| `gamma_compensation` | `0` / `1` | 仅在 AD296 可用；`1` 发送精确 gamma-compensation 序列，`0` 只清除驱动状态（DTBO 未提供反向命令）。 |

## 3. 验证记录

- 在临时副本中用与现有构建目录相同的 clang 参数编译修改后的 `panel-oneplus-infiniti-aa601.c`：退出码 0，无警告。
- 12 组 AD296 命令表逐包重建后与原厂 DTBO 序列做 SHA-256 比对，全部一致。
- 补丁在 `linux-perpetua` 分支 `plk110`（HEAD `d77f54d5d`）上执行 `git apply --check` 通过。
- `scripts/checkpatch.pl --no-tree --terse`：0 errors / 0 warnings（已补 `Signed-off-by`）。

以上均为静态验证；尚未在真机验证显示、AOD、HBM、gamma 或动态浮帧。

## 4. 剩余缺口

- **PWM mode1 / mode2**：AD296 的 `oplus,pwm-switch-config = <0x6000067>` 比 AA601 多了 mode2 支持，并提供了 `pwm-switch-mode1/2-command`、`pwm-switch-mode2-panel-on-command`、`timming-switch-pwm-mode2-command`、`aod-on/off-pwm-mode2-command` 及 `oplus,pwm-mode2-cmd-switch-map`。这些命令必须与厂商亮度 / DC 调光状态机以及 lp1/nolp/timing-switch 联动；当前驱动不进入 PWM mode2，本补丁未接入，需要在确认亮度阈值（`oplus,pwm-switch-mode1-states-info = <0x02 0x48a 0x00>`）与 DC 调光策略后再实现。
- **gamma 校准数据**：`oplus,dsi-panel-gamma-compensation-command` 在 DTBO 中寄存器 `0x84..0x80` 的 6 字节 payload 全为 0，`oplus,dsi-panel-gamma-compensation-page0/1-command` 也仅切换 page `0x2f`。原厂很可能在运行时由面板 EEPROM / 厂商用户态填充真实 gamma 表；当前属性只发送 DTBO 精确占位序列，**在拿到真实校准数据前不建议启用**。
- **timing-switch-compensation / loading-effect / uir**：AD296 的 `qcom,mdss-dsi-timing-switch-compensation-command`、loading-effect 相关命令尚未移植。
- **ADFR min-fps / rate 切换**：`0002` 中的 `oneplus_aa601_rate_multi()` 仍沿用 AA601 参数表；AD296 的 `adfr-min-fps-5-command` 比 AA601 多出 `97 03`、`b1 03`、`a1 01 02` 等写操作，且 90/144 Hz 的 `timing-switch-command` 与 120/60 Hz 形态不同。需要真机确认各刷新率切换与 ADFR 静态显示行为。
- **面板 ID 校验**：驱动仍未读取/校验 `PanelID 0x00670400`，仅通过 DT compatible 区分 AD296 / AA601。

## 5. 静态风险

1. **未上真机**：所有序列只做了字节级比对与编译验证，DDIC 是否接受由 `mipi_dsi_dcs_write_buffer_multi()` 改写后的 DCS 数据类型（尤其 2 字节 packet 的 short/long write 形态差异）需要真机确认。
2. **DTBO 2 字节长写**：原厂 `ultra-low-power-aod-on/off-command` 标记为 `39`（long write）但长度为 2；驱动沿用现有 helper，2 字节缓冲会被内核编码为 DCS short write with parameter。这与补丁 `0002` 对 AA601 的处理一致，但 AD296 上需验证 ulp 是否生效。
3. **lp1/nolp 结束页**：AD296 的 `lp1-command` / `nolp-command` 都以 page `0x4f` 结束，未像 AA601 路径那样显式写回 page `0x00`；随后直接发 `0x51` 背光。若真机上出现后续命令页错位，需要在序列末尾补页复位并重新比对。
4. **gamma 全零 payload**：这是 DTBO 原样数据，不代表面板实际 gamma 校准值；开启 `gamma_compensation` 可能改变显示色彩，甚至让面板进入非预期校准状态。
5. **HBM 与亮度范围**：HBM max 使用 `0x51 10 ed`（4333），超出驱动 `backlight` 的 `max_brightness = 4094`；当前通过 sysfs 独立控制并冻结背光更新，合成器侧需要保证 HBM 期间不依赖背光属性重写亮度，退出后再恢复。
6. **AA601 兼容性**：新增代码路径均以 `ctx->model == ONEPLUS_PANEL_AD296` 或 `-EOPNOTSUPP` 保护；但 `oneplus_aa601_power_off()` 新增了对新状态字段的复位、`enable()` 新增了 AD296 条件分支，仍需在 AA601 真机上回归一次。


## 6. AD296 原生 4:2:2 DSC 与热启动 DDIC 复位（0013）

### 6.1 真机现象与两个根因

真机首次刷入 `boot-debug.img`（kernel 7.3.10 #4，2026-12-24 21:46 CST）后可以进入 initramfs/rescue shell，但面板输出花屏（用户报告，日志见 `串口日志`；PLK110、AD296、PanelID `0x00670400`）。

**根因一：AD296 是 DSC 1.2 原生 4:2:2 面板。** 上游 Freak21227/kernel 提交 `dffa565`（`panel-oneplus-ac180.c`）记录了 OnePlus 15 A0020 系列面板的差异：AC180 使用 DSC 1.2 4:4:4，而 AD296 与 AA601 使用 DSC 1.2 原生 4:2:2（厂商 `0x81` PPS）。其配套提交 `6e774c5be5` 在 `dsi_populate_dsc_params()` 中按 `native_422`/`native_420` 关闭 `convert_rgb`，并在 DSC 1.2 原生 4:2:2 时选用 `DRM_DSC_1_2_422` RC 参数表。`oneplus_ad296_on()` 原样照搬了原厂 DTBO `timing@sdc_fhd_60`（282 包），包含 page-07 `8b 21 e0`（SPR control）、100 字节 `0x81` 原生 4:2:2 PPS、page-07 `91 03`（YCbCr 输入选择）以及 page-14 `80 00` / `82 01`，这些命令本就对应原生 4:2:2 输入；但驱动 probe 中 DSC 仍配置为 `bits_per_pixel = 8 << 4`、`native_422 = 0`，`dsi_populate_dsc_params()` 又固定 `convert_rgb = 1`，主机侧 DSC 配置与面板实际解码模式不一致。

**根因二：bootloader 留下的热启动 DDIC 状态。** Freak21227 的 `panel-oneplus-ac180.c` 实机笔记（2026-07-21）指出：若 bootloader 仍在扫描且首次初始化前没有掉电，DDIC 会确定性地输出白色静态噪点；完整 unprepare/prepare 重跑后恢复，实际起效的差异是在首次 prepare 的 reset GPIO 翻转之前发送 DCS 关显示 `0x28`（等待 20 ms）和进入睡眠 `0x10`（等待 120 ms，HS 模式）。

### 6.2 失败的 RGB 尝试

`0013-ad296-rgb-dsc-init.patch`（M17）曾把 AD296 当作 RGB 4:4:4 面板处理：删除 SPR/YCbCr 命令和 `0x81` 4:2:2 PPS，替换为 AA601 的 `0x80` RGB PPS。该方案没有消除花屏（用户反馈“补充 还是花屏”），已在共享 `linux-perpetua` `plk110` 分支回退。AD296 是原生 4:2:2 解码器，应保留原厂 4:2:2 初始化序列，改为正确配置主机侧 DSC，并补上热启动掉电步骤。

### 6.3 `0013` 修改内容

基于 `linux-perpetua` `plk110` HEAD `2a5c8f35c`，修改两个文件：

`drivers/gpu/drm/msm/dsi/dsi_host.c`（`dsi_populate_dsc_params()`）：

- `convert_rgb = !(dsc->native_422 || dsc->native_420)`，原生 4:2:2/4:2:0 不再启用 RGB 转换。
- DSC 1.2 且 `native_422` 时，临时将 `bits_per_pixel` 减半（`16 << 4` → `8 << 4`）以查询按有效 bpp 8<<4 索引的 `DRM_DSC_1_2_422` RC 参数表，随后恢复 `bits_per_pixel = 16 << 4` 供 `drm_dsc_compute_rc_parameters()` 及 PPS 打包使用。
- 保留 `dsi_dsc_1_2_first_line_bpg_offset()`（slice_height 22、bpp 0x100 时得 13）、`initial_scale_value`、`line_buf_depth` 处理；非 422 面板继续走原有 4:4:4 路径。

`drivers/gpu/drm/panel/panel-oneplus-infiniti-aa601.c`：

- probe 中 AD296 设置 `ctx->dsc.bits_per_pixel = 16 << 4`、`ctx->dsc.native_422 = true`；AA601 保持 `8 << 4` RGB。
- `struct oneplus_aa601` 新增 `first_prepare_done`。`oneplus_aa601_prepare()` 在 `oneplus_aa601_power_on()` 之后、`oneplus_aa601_reset()` 之前，仅对 AD296 且首次 prepare 时：置位标志、清除 `MIPI_DSI_MODE_LPM`、用局部 `mipi_dsi_multi_context` 发送 `mipi_dsi_dcs_set_display_off_multi()` + 20 ms、`mipi_dsi_dcs_enter_sleep_mode_multi()` + 120 ms；出错只 `dev_warn` 并继续执行后续初始化。
- 不改动 `oneplus_ad296_on()` 中的原厂序列（保留 `0x81` 4:2:2 PPS、`8b 21 e0`、`91 03`、page-14 `80 00`/`82 01`）。
- 更新文件头注释，说明 AD296 使用原生 4:2:2 PPS、AA601 仍为 RGB DSC。

### 6.4 验证记录

- **PPS 字节比对**：在临时目录用 `linux-perpetua` 树内 `drm_dsc_helper.c` 以 `build-infiniti` 同款 clang/arm64 参数重编，经 `qemu-aarch64-static` 调用 `drm_dsc_setup_rc_params(DRM_DSC_1_2_422)`、`drm_dsc_compute_rc_parameters()` 与 `drm_dsc_pps_payload_pack()`。输入配置为 `bits_per_pixel=16<<4`、`native_422=1`、`convert_rgb=0`、`simple_422=0`、`block_pred=true`、`bits_per_component=10`、`slice_width=636`、`slice_height=22`、`slice_count=2`、`pic_width=1272`、`pic_height=2772`。生成的 PPS 前 94 字节与面板源文件中厂商 `0x81` 命令 payload（共 99 字节，前 5 字节为 `00 00 00 00 00`）完全一致：`sha256(pps[0:94]) = b4f4f423b1258b29670815159fc54af2a840e8ffc6cbcf43b1d4de4759f9c3ec`，等于 `sha256(vendor_payload[5:])`。
- **编译**：在 `临时构建目录` 临时副本中用 `build-infiniti` 现有 clang 参数分别编译修改后的 `dsi_host.c` 和 `panel-oneplus-infiniti-aa601.c`：均退出码 0，无警告；临时目录已删除，共享 WSL 内核树未改动。
- **checkpatch**：`scripts/checkpatch.pl --no-tree` 对 `0013-ad296-native-422-dsc.patch` 输出 `total: 0 errors, 0 warnings, 84 lines checked`。
- **补丁应用**：`0013-ad296-native-422-dsc.patch` 在共享 `linux-perpetua` `plk110` HEAD `2a5c8f35c` 上 `git apply --check` 通过。
- **尚未真机验证**：需要重新构建并刷入 boot 镜像，确认 AD296 花屏是否消除、首次热启动是否正常，以及 AA601 回归。

## 7. 第二轮真机与 0014：DPU/DSI 的 native 4:2:2 语义修正

### 7.1 真机现象

刷入 `0013` 镜像（kernel `7.3.10 #6`，2026-12-25 00:53 CST）后，屏幕仍为彩色花屏，但比上一版更彻底：连隐约的 UI 轮廓也看不到，屏幕中上部偏紫。串口日志 `串口日志`：

- 面板 probe、PPS 发送、DSI 4 lane、fb0 1272x2772、背光 1638 均正常。
- 新增硬错误：`[drm:dpu_encoder_frame_done_timeout] [dpu error]enc35 frame done timeout` 与 `failed wait_for_idle: id:35 ret:-110` 反复出现；上一版 RGB 无此类错误。
- `dpu devcoredump` 中 `dsi0_ctrl` 快照：`STATUS0=0x5`（CMD_MODE_ENGINE_BUSY | CMD_MODE_MDP_BUSY），`FIFO_STATUS=0x11111010`（所有 HS/LP FIFO 为空），`STREAM0_CTRL=0x04f90039`（WC=1273、DCS long write），`STREAM0_TOTAL=0x0ad400d4`（212×2772），`COMP_MODE_CTRL=0x39003901`、`COMP_MODE_CTRL2=0x27c`（slice 636），`CTRL=0x1f5`，`TRIG_CTRL=0x80001004`。

DSI 流几何与 PPS 均正确，但 DSI 命令引擎已起帧却等不到 DPU 的压缩数据，ping-pong done 中断不产生。

### 7.2 厂商源码对照（OnePlus OSS，sm8850 / OnePlus 15）

从 `OnePlusOSS/android_kernel_modules_and_devicetree_oneplus_sm8850` 分支 `oneplus/sm8850_b_16.0.0_oneplus_15` 取到官方 vendor 显示驱动与 AD296 panel dtsi：

- `dsi-panel-AD296-P-3-A0020-common.dtsi`：`qcom,mdss-dsc-bit-per-pixel = <8>`、`qcom,mdss-dsc-bit-per-component = <10>`、`qcom,mdss-dsc-slice-width = <636>`、`qcom,mdss-dsc-slice-height = <22>`、`qcom,src-chroma-format = <1>`（MSM_CHROMA_422）。
- `dsi-panel-AD296-P-3-A0020-dsc-cmd.dtsi`：1272×2772、4 lane、RGB101010（bpp=30）、`qcom,display-topology = <1 1 1>,<2 2 1>`（2 LM + 2 DSC + 1 INTF）、`qcom,mdss-dsi-panel-clockrate = <1112600000>`（60/90/120 Hz）/`<1363200000>`（144/165 Hz）。
- 厂商 `sde_hw_dsc_1_2.c`：`dsc->config.bits_per_pixel` 存 **8<<4**；写 PPS 和 `DSC_MAIN_CONF` 时才 `bpp = 2 * bpp`（16.0）；`DSC_CFG` 不设置 `BIT(17)`；`ENC_DF_CTRL` 对 bpc>8 另设 `FULL_ICH_PREC`（bit12，主线上游未实现）。
- 厂商 `sde_encoder_dce.c`：2 DSC → 1 INTF 时 `dsc_merge` 置 `DSC_MODE_SPLIT_PANEL | DSC_MODE_MULTIPLEX`，`num_active_ss_per_enc = slice_count >> 1 = 1`，`initial_lines = ceil((341+307+76+318)/318) = 4`。

主线 DRM 的 `drm_dsc_compute_rc_parameters()` / `drm_dsc_pps_payload_pack()` 语义与下游不同：native 4:2:2 必须在 `drm_dsc_config.bits_per_pixel` 里直接存 `16<<4` 才能生成正确的 636 B chunk 和原厂 PPS。由此产生三处错位：

| 项 | 厂商 | 主线（0013 构建） |
| --- | --- | --- |
| `DSC_MAIN_CONF` bpp 字段 | `0x100`（16.0） | `0x200`（32.0，被 DPU 再乘 2） |
| `initial_lines`（2 DSC → 1 INTF） | 4 | 2（未走 merge 公式） |
| DSI 链路速率 | 1112.6 / 1363.2 Mbps/lane | 2587 Mbps/lane（有效 bpp 未折回 8） |

### 7.3 `0014` 修改内容

基于 `plk110` 分支 `8500b18ff`（提交 `3183069e3`），修改 4 个文件：

- `drivers/gpu/drm/msm/disp/dpu1/dpu_hw_dsc_1_2.c`：仅对 `native_420` 做 `bpp *= 2`；`native_422` 直接使用 DRM 已包含的 16.0 bpp，写入 `DSC_MAIN_CONF` 与厂商 `0x205402CA` 一致。
- `drivers/gpu/drm/msm/disp/dpu1/dpu_encoder.c`：`dpu_encoder_dsc_merge_initial_line_calc()` 去掉 422 的二次 `bpp *= 2`；`dpu_encoder_prep_dsc()` 在 `DSC_MODE_MULTIPLEX` 成立时即使用 merge 公式（2 DSC → 1 INTF），`num_phys_encs > 1` 时才按接口拆 `pic_width`；AD296 得 `initial_lines=4`。
- `drivers/gpu/drm/msm/dsi/dsi_host.c`：`dsi_adjust_pclk_for_compression()` 与 `dsi_cmd_pixel_rate()` 对 native 4:2:2 使用有效 8 bpp。
- `drivers/gpu/drm/panel/panel-oneplus-infiniti-aa601.c`：5 个刷新率 vtotal 调整为 `6275/4183/3138/3204/2796`，在有效 8 bpp 下得到厂商链路速率（1112.6 / 1363.2 Mbps/lane）。

未改动 `DSC_CFG BIT(17)`（主线上游在非 video 模式设置、厂商 AD296 不设）和厂商 `FULL_ICH_PREC`（`ENC_DF_CTRL` bit12），留待后续按真机结果核对。

### 7.4 验证记录

- `scripts/checkpatch.pl --no-tree`：0 errors / 0 warnings（115 lines）。
- 补丁 `patches/0014-ad296-native422-dpu-dsi-fix.patch` 已生成并同步。
- **构建**：daily（`7.3.10 #13 AskaEth@perpetua`）与 debug（`7.3.10 #7 AskaEth@perpetua`）镜像构建成功，静态校验通过；`boot-daily.img` SHA256 `76089a43ea31396e081ea007fe2ae45e52a2f7f1108eecb0e34aee9a265019b8`、`boot-debug.img` SHA256 `cdab2f514bc49ecf002d17d756af9f6bbfc349b9260a21953f1c82b808a32beb`；已放到 Windows `Windows 测试目录`。真机复测结果见 `HARDWARE_ADAPTATION.md` 2026-12-25 记录。

## 8. 第三轮真机（0014）与 0015：帧传输已通，画面仍错乱

### 8.1 0014 真机结果

刷入 0014 镜像（kernel `#7`，2026-12-25 01:32 CST）后抓取 `串口日志`：

- **`dpu_encoder_frame_done_timeout` / `wait_for_idle -110` 全部消失**；DSI 快照 `STATUS0=0x0`（CMD engine 空闲）、FIFO 状态正常、帧持续发送。
- 屏幕仍花屏，但形态变为屏幕上部的横向花纹（疑似 fbcon 文本行被错误解析）。
- DSI 快照：`STREAM0_CTRL=0x04f90039`、`STREAM0_TOTAL=0x0ad400d4`、`COMP_MODE_CTRL=0x39003901`、`COMP_MODE_CTRL2=0x27c`、`CTRL=0x1f5`、`CMD_MODE_MDP_CTRL2=0x00110006`，与厂商配置一致。

说明 0014 的 DPU bpp / initial_lines / DSI 链路速率修正已把取帧链路修通，剩余问题在 DSC 输出数据本身。

### 8.2 与厂商 DPU DSC 1.2 逐寄存器对比

拉取官方 `OnePlusOSS/android_kernel_modules_and_devicetree_oneplus_sm8850` 的完整 `display-drivers/msm` 目录，对比 `sde_hw_dsc_1_2.c` 与主线 `dpu_hw_dsc_1_2.c`，在 0014 基础上只剩两处差异：

- `ENC_DF_CTRL`：厂商在 DSC 支持 `SDE_DSC_FULL_ICH_PREC` 且 `bits_per_component > 8` 时置 **BIT(12)**（full ICH error precision）；主线未实现该 feature/位。
- `DSC_CFG`：主线在 `!(mode & DSC_MODE_VIDEO)` 时置 **BIT(17)**；厂商命令模式不置该位（该位只在 4HS merge 配置中作为 video 选择位使用）。

其余 `DSC_MAIN_CONF`、`DSC_SLICE_SIZE`、`DSC_MISC_SIZE`、RC/FLATNESS、PP/INTF 配置在 0014 后与厂商一致。

### 8.3 `0015` 修改内容

首次 0015（提交 `d22c98bfa`）同时补了 `FULL_ICH_PREC` 并去掉了命令模式的 `DSC_CFG BIT(17)`；真机刷入后变成**全黑屏**（无 frame done 超时，DSI 引擎空闲，帧仍在发送，日志 `串口日志`）。据此恢复 `DSC_CFG BIT(17)`，保留 `FULL_ICH_PREC`，并加入 rescue shell 可写的临时 module_param。

真机验证期间使用过带临时 module_param 的调试提交 `045d6de2e`（daily `#16` / debug `#10`，默认参数下验证通过）；随后整理为最终提交 `e82798fd6`，移除全部临时 `module_param` 与 `dpu-dscN` 日志，保留固定逻辑：

- `dpu_hw_catalog.h` 新增 `DPU_DSC_FULL_ICH_PREC` feature；`catalog/dpu_13_0_kaanapali.h` 8 个 DSC 块启用；
- `dpu_hw_dsc_1_2.c` 在支持该 feature 且 `bits_per_component > 8` 时置 `ENC_DF_CTRL BIT(12)`；保留命令模式 `DSC_CFG BIT(17)`。

checkpatch 0 errors / 0 warnings。最终干净镜像：

- `boot-daily.img`：`7.3.10 #17 (AskaEth@perpetua)`，SHA256 `b653fdbbdae18bd0e51825d2a848cebb9353a09c125cd645dca7e04fde7ae0db`
- `boot-debug.img`：`7.3.10 #11 (AskaEth@perpetua)`，SHA256 `4ed15b5f86d981c5dd124b4ba22c6459bda4852b7bed97cfb61e942ff55e9a64`
- 调试构建的临时命令记录在 `docs/RESCUE_DSC_DEBUG.md`（最终镜像已不含这些参数）。

## 9. 第四轮真机（0015 最终构建）：显示正常

刷入最终 0015 调试构建（debug `7.3.10 #10`，2026-12-25 08:26 CST；daily `#16`），不做任何参数切换，屏幕正常点亮、显示正常。串口日志 `串口日志`：

```text
[    1.139132] dpu-dsc0: mode=0x3 bpp=0x100 lines=4 main_conf=0x205402ca enc_df=0x12bc1004 cfg=0x00023501
[    1.139188] dpu-dsc1: mode=0x3 bpp=0x100 lines=4 main_conf=0x205402ca enc_df=0x12bc1004 cfg=0x00023501
```

- `DSC_MAIN_CONF=0x205402ca`：native 4:2:2 + block_pred + bpp 16.0 + line_buf_depth 11 + bpc 10，与厂商值一致；
- `ENC_DF_CTRL=0x12bc1004`：`initial_lines=4`、`FULL_ICH_PREC` bit12 已置（厂商对 bpc>8 的行为）；
- `DSC_CFG=0x23501`：命令模式 BIT(17) 保留，`DSC_MODE_SPLIT_PANEL|MULTIPLEX`、native 422、`!convert_rgb` 等与厂商一致；
- dmesg 无 `frame done timeout` / `wait_for_idle` / `dpu error`；DSI `STATUS0=0x0`。

关键结论：`FULL_ICH_PREC`（ENC_DF_CTRL bit12）和命令模式 `DSC_CFG BIT(17)` **两者都必须置位**：

- 0014（bit12=0、bit17=1）：帧正常但画面花屏/横纹；
- 0015 首次（bit12=1、bit17=0）：全黑屏；
- 0015 最终（bit12=1、bit17=1）：显示正常。

验证使用调试构建 `7.3.10 #10`（`ee0b5b6b…`）；随后已整理为无临时参数的最终镜像（`#17`/`#11`，见 8.3 节），显示配置固定为同一组合。
