# AD296 显示与刷新率适配

最后更新：2026-12-29（修正当前镜像指针；原审计日期 2026-12-25）

本文件合并原 `notes/ad296-display-features.md`、`notes/ad296-remaining-display.md`、`notes/ad296-refresh-rate-capture.md`、`notes/ad296-refresh-rate-impl.md`、`notes/ad296-refresh-rate-commands.txt` 与 `notes/display-refresh-rate-audit.md`（Part 5），保留全部技术细节与命令数据。

- **Part 1**：AD296 面板显示特性移植（`0004`）与 4:2:2 DSC/0013–0015 真机调试记录
- **Part 2**：AD296 剩余显示特性（`0006`：loading-effect/UIR、ADFR、timing-switch-compensation）
- **Part 3**：原厂 Android 内核刷新率切换抓取参考
- **Part 4**：刷新率切换规则实现（`0022`）
- **Part 5**：`0022` 离线复核（M40，原 `display-refresh-rate-audit.md`）——修订与完整证据
- **附录**：刷新率命令逐包解码表

> **2026-12-25 离线复核修正（已落到 Part 3/4，完整证据见 Part 5）**：Part 2/3/4 中关于 compensation 末尾 `04 FF 5A A5 00` 为“多余包”、`0x40` 为 wait 字节、`adfr-min-fps-5` 追加及 HS/LP 的旧描述已按 M40 复核修正：末尾包是厂商 DT 的 `CMD_DMA_SCHED` 包，compensation 数组与 DT 及完整运行时序列逐字节一致（**不是多余包，不要删除**）；`0x40=BATCH_COMMAND`、`0x20=CMD_DMA_SCHED`（均为 `msg.flags` 位，不是 wait 字节），`post_wait_ms` 全 0；`0022` 代码逻辑无需改动。

## Part 1：AD296 面板显示特性移植（0004 / 0013–0015）

> 历史说明：本部分 §4、§5 的“剩余缺口/静态风险”为 `0004` 完成时状态；`0006` 已接入 loading-effect/UIR/ADFR/timing-switch-compensation，`0022` 已实现刷新率切换规则，见 Part 2 与 Part 4。
>
> **基线说明（2026-12-29）**：Part 1 的 `kernel 7.3.10` 构建与真机记录（含日期、哈希、补丁基线提交）均为 v7.3 历史基线证据；当前内核基线为 `perpetua/v7.4`（kernel `7.4.0`，迁移与构建见 [`v74.md`](v74.md) Part 1/Part 2）。

日期：2026-12-24（2026-12-25 追加 `0013` 原生 4:2:2 DSC 与热启动修正）

对应补丁：`patches/0004-ad296-display-features.patch`（基于 `linux-perpetua` 分支 `plk110`，HEAD `d77f54d5d`，即已包含 `0002` AD296 面板核心初始化补丁）；`patches/0013-ad296-native-422-dsc.patch`（基于 `plk110` HEAD `2a5c8f35c`，已包含 `0004`/`0006`）。

### 1. 范围与输入

只读检查了原厂 `dtbo` 反编译得到的两个面板节点：

- `qcom,mdss_dsi_panel_AD296_P_3_A0020_dsc_cmd`（PLK110 面板，BOE）
- `qcom,mdss_dsi_panel_AA601_P_7_A0020_dsc_cmd`（上游兼容面板）

从 `timing@sdc_fhd_120` 节点提取了 AD296 专属的 AOD / low-power / 动态浮帧 / HBM / gamma 命令序列，以及对应的面板能力属性。补丁只修改 `drivers/gpu/drm/panel/panel-oneplus-infiniti-aa601.c`，不修改共享内核源码树，也不包含固件、设备数据或本地环境路径。

### 2. 驱动映射

驱动按 `ctx->model` 区分面板型号（`0002` 已引入 `oneplus,infiniti-ad296` compatible），所有新增分支都只在 `ONEPLUS_PANEL_AD296` 下生效；AA601 的原有命令与路径保持不变。

#### 2.1 命令表

AD296 命令以“长度字节 + DCS 命令/payload”的紧凑表形式保存，由 `oneplus_ad296_seq_multi()` 逐包调用 `mipi_dsi_dcs_write_buffer_multi()` 发送。2 字节表项会以 DCS short write with parameter 发送，3 字节及以上以 DCS long write 发送，和驱动原有 `mipi_dsi_dcs_write_seq_multi()` 的行为一致。

| 驱动函数 / 表 | 原厂 DTBO 属性 | 原始长度/包数 | 说明 |
| --- | --- | --- | --- |
| `oneplus_ad296_low_power_update()` | `qcom,mdss-dsi-aod-high-mode-command`、`qcom,mdss-dsi-aod-low-mode-command`、`qcom,mdss-dsi-ultra-low-power-aod-on/off-command` | aod 23 B/2 包 ×2；ulp 31 B/3 包 ×2 | 高低 AOD 亮度命令与 AA601 相同；AD296 的 ulp 命令末尾多了 `ff 5a a5 00` 页复位 |
| `oneplus_ad296_low_power_on()` | `qcom,mdss-dsi-lp1-command` | 377 B/38 包 | 以高 AOD 亮度 `51 00 00 03 dd` 结束，随后由 update 应用 dim/ulp |
| `oneplus_ad296_low_power_off()` | `qcom,mdss-dsi-ultra-low-power-aod-off-command` + `qcom,mdss-dsi-nolp-command` | 31 B/3 包 + 285 B/29 包 | 先 ulp off，再 nolp，最后恢复当前背光亮度 |
| `oneplus_ad296_set_dynamic_float()` | `oplus,mdss-dsi-dynamic-float-default-te-command`、`oplus,mdss-dsi-dynamic-float-te-command`、`oplus,mdss-dsi-dynamic-float-dc-te-command` | 155 B/11 包、145 B/10 包、145 B/10 包 | 对应 `oplus,dynamic-float-te-support = <1>` |
| `oneplus_ad296_set_hbm()` | `qcom,mdss-dsi-hbm-max-command`、`qcom,mdss-dsi-hbm-exit-max-command` | 10 B/1 包 ×2 | `51 10 ed` / `51 0f fe`；与 AA601 相同，但只在 AD296 上开放 |
| `oneplus_ad296_set_gamma()` | `oplus,dsi-panel-gamma-compensation-command` | 198 B/16 包 | 对应 `oplus,gamma-compensation-support`；payload 在原厂 DTBO 中为全零占位，见风险说明 |

#### 2.2 低功耗状态机

- 原有 `oneplus_aa601_low_power_update/on/off()` 增加 `ctx->model == ONEPLUS_PANEL_AD296` 分支，改为调用上面的 AD296 实现。
- AD296 低功耗进入：发送精确 `lp1-command`，重置 `dim_sent` / `ulp_sent`，再复用共享状态机按 `ambient_brightness` / `ambient_low_power` 发送 AOD 高低亮度与 ulp on/off。
- AD296 低功耗退出：发送精确 ulp off + `nolp-command`，随后发送当前背光亮度；`hbm` 状态在进入 AOD 时清零。
- `oneplus_aa601_power_off()` 会把 `hbm`、`gamma`、`dynamic_float_sent` 重置为掉电后的默认值；`dynamic_float` 请求值会保留并在下次 `enable()` 时补发。
- 背光更新在 `ctx->low_power`、`ctx->hbm` 或 ambient blank 期间跳过，避免覆盖 AOD / HBM 亮度。

#### 2.3 新增 sysfs 控制（仅 AD296）

这些属性挂在原有 `oneplus_aa601_groups` 下，AA601 设备上访问时返回 `-EOPNOTSUPP`；AA601 默认初始化与亮灭行为不受影响。

| 属性 | 取值 | 行为 |
| --- | --- | --- |
| `dynamic_float` | `default` / `te` / `dc` | 在面板已 prepare 且不处于 low-power 时发送对应精确序列；写入时即发送所选模式（包括显式选择 `default`，以补齐 `on-command` 未包含的 page `0x1f` 默认块）。 |
| `hbm` | `0` / `1` | 面板已 prepare 且不处于 low-power 时发送 HBM max 或 exit max；开启时抑制背光更新，关闭时恢复当前背光亮度。 |
| `gamma_compensation` | `0` / `1` | 仅在 AD296 可用；`1` 发送精确 gamma-compensation 序列，`0` 只清除驱动状态（DTBO 未提供反向命令）。 |

### 3. 验证记录

- 在临时副本中用与现有构建目录相同的 clang 参数编译修改后的 `panel-oneplus-infiniti-aa601.c`：退出码 0，无警告。
- 12 组 AD296 命令表逐包重建后与原厂 DTBO 序列做 SHA-256 比对，全部一致。
- 补丁在 `linux-perpetua` 分支 `plk110`（HEAD `d77f54d5d`）上执行 `git apply --check` 通过。
- `scripts/checkpatch.pl --no-tree --terse`：0 errors / 0 warnings（已补 `Signed-off-by`）。

以上均为静态验证；尚未在真机验证显示、AOD、HBM、gamma 或动态浮帧。

### 4. 剩余缺口

- **PWM mode1 / mode2**：AD296 的 `oplus,pwm-switch-config = <0x6000067>` 比 AA601 多了 mode2 支持，并提供了 `pwm-switch-mode1/2-command`、`pwm-switch-mode2-panel-on-command`、`timming-switch-pwm-mode2-command`、`aod-on/off-pwm-mode2-command` 及 `oplus,pwm-mode2-cmd-switch-map`。这些命令必须与厂商亮度 / DC 调光状态机以及 lp1/nolp/timing-switch 联动；当前驱动不进入 PWM mode2，本补丁未接入，需要在确认亮度阈值（`oplus,pwm-switch-mode1-states-info = <0x02 0x48a 0x00>`）与 DC 调光策略后再实现。
- **gamma 校准数据**：`oplus,dsi-panel-gamma-compensation-command` 在 DTBO 中寄存器 `0x84..0x80` 的 6 字节 payload 全为 0，`oplus,dsi-panel-gamma-compensation-page0/1-command` 也仅切换 page `0x2f`。原厂很可能在运行时由面板 EEPROM / 厂商用户态填充真实 gamma 表；当前属性只发送 DTBO 精确占位序列，**在拿到真实校准数据前不建议启用**。
- **timing-switch-compensation / loading-effect / uir**：截至本段记录（`0004` 阶段）AD296 的 `qcom,mdss-dsi-timing-switch-compensation-command`、loading-effect 相关命令尚未移植；后续已由 `0006` 接入（见 Part 2），刷新率切换规则由 `0022` 实现（见 Part 4），仍未真机验证。
- **ADFR min-fps / rate 切换**：`0002` 中的 `oneplus_aa601_rate_multi()` 仍沿用 AA601 参数表；AD296 的 `adfr-min-fps-5-command` 比 AA601 多出 `97 03`、`b1 03`、`a1 01 02` 等写操作，且 90/144 Hz 的 `timing-switch-command` 与 120/60 Hz 形态不同。需要真机确认各刷新率切换与 ADFR 静态显示行为。
- **面板 ID 校验**：驱动仍未读取/校验 `PanelID 0x00670400`；本段记录（`0004` 阶段）仅通过 DT compatible 区分 AD296 / AA601，后续 `0020` 改为优先读取 `oneplus,panel-name` 并支持 AC180（见 [`notes/panel-universal.md`](panel-universal.md)）。

### 5. 静态风险

1. **未上真机**：所有序列只做了字节级比对与编译验证，DDIC 是否接受由 `mipi_dsi_dcs_write_buffer_multi()` 改写后的 DCS 数据类型（尤其 2 字节 packet 的 short/long write 形态差异）需要真机确认。
2. **DTBO 2 字节长写**：原厂 `ultra-low-power-aod-on/off-command` 标记为 `39`（long write）但长度为 2；驱动沿用现有 helper，2 字节缓冲会被内核编码为 DCS short write with parameter。这与补丁 `0002` 对 AA601 的处理一致，但 AD296 上需验证 ulp 是否生效。
3. **lp1/nolp 结束页**：AD296 的 `lp1-command` / `nolp-command` 都以 page `0x4f` 结束，未像 AA601 路径那样显式写回 page `0x00`；随后直接发 `0x51` 背光。若真机上出现后续命令页错位，需要在序列末尾补页复位并重新比对。
4. **gamma 全零 payload**：这是 DTBO 原样数据，不代表面板实际 gamma 校准值；开启 `gamma_compensation` 可能改变显示色彩，甚至让面板进入非预期校准状态。
5. **HBM 与亮度范围**：HBM max 使用 `0x51 10 ed`（4333），超出驱动 `backlight` 的 `max_brightness = 4094`；当前通过 sysfs 独立控制并冻结背光更新，合成器侧需要保证 HBM 期间不依赖背光属性重写亮度，退出后再恢复。
6. **AA601 兼容性**：新增代码路径均以 `ctx->model == ONEPLUS_PANEL_AD296` 或 `-EOPNOTSUPP` 保护；但 `oneplus_aa601_power_off()` 新增了对新状态字段的复位、`enable()` 新增了 AD296 条件分支，仍需在 AA601 真机上回归一次。

### 6. AD296 原生 4:2:2 DSC 与热启动 DDIC 复位（0013）

#### 6.1 真机现象与两个根因

真机首次刷入 `boot-debug.img`（kernel 7.3.10 #4，2026-12-24 21:46 CST）后可以进入 initramfs/rescue shell，但面板输出花屏（用户报告，日志见 `串口日志`；PLK110、AD296、PanelID `0x00670400`）。

**根因一：AD296 是 DSC 1.2 原生 4:2:2 面板。** 上游 Freak21227/kernel 提交 `dffa565`（`panel-oneplus-ac180.c`）记录了 OnePlus 15 A0020 系列面板的差异：AC180 使用 DSC 1.2 4:4:4，而 AD296 与 AA601 使用 DSC 1.2 原生 4:2:2（厂商 `0x81` PPS）。其配套提交 `6e774c5be5` 在 `dsi_populate_dsc_params()` 中按 `native_422`/`native_420` 关闭 `convert_rgb`，并在 DSC 1.2 原生 4:2:2 时选用 `DRM_DSC_1_2_422` RC 参数表。`oneplus_ad296_on()` 原样照搬了原厂 DTBO `timing@sdc_fhd_60`（282 包），包含 page-07 `8b 21 e0`（SPR control）、100 字节 `0x81` 原生 4:2:2 PPS、page-07 `91 03`（YCbCr 输入选择）以及 page-14 `80 00` / `82 01`，这些命令本就对应原生 4:2:2 输入；但驱动 probe 中 DSC 仍配置为 `bits_per_pixel = 8 << 4`、`native_422 = 0`，`dsi_populate_dsc_params()` 又固定 `convert_rgb = 1`，主机侧 DSC 配置与面板实际解码模式不一致。

**根因二：bootloader 留下的热启动 DDIC 状态。** Freak21227 的 `panel-oneplus-ac180.c` 实机笔记（2026-07-21）指出：若 bootloader 仍在扫描且首次初始化前没有掉电，DDIC 会确定性地输出白色静态噪点；完整 unprepare/prepare 重跑后恢复，实际起效的差异是在首次 prepare 的 reset GPIO 翻转之前发送 DCS 关显示 `0x28`（等待 20 ms）和进入睡眠 `0x10`（等待 120 ms，HS 模式）。

#### 6.2 失败的 RGB 尝试

`0013-ad296-rgb-dsc-init.patch`（M17）曾把 AD296 当作 RGB 4:4:4 面板处理：删除 SPR/YCbCr 命令和 `0x81` 4:2:2 PPS，替换为 AA601 的 `0x80` RGB PPS。该方案没有消除花屏（用户反馈“补充 还是花屏”），已在共享 `linux-perpetua` `plk110` 分支回退。AD296 是原生 4:2:2 解码器，应保留原厂 4:2:2 初始化序列，改为正确配置主机侧 DSC，并补上热启动掉电步骤。

#### 6.3 `0013` 修改内容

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

#### 6.4 验证记录

- **PPS 字节比对**：在临时目录用 `linux-perpetua` 树内 `drm_dsc_helper.c` 以 `build-infiniti` 同款 clang/arm64 参数重编，经 `qemu-aarch64-static` 调用 `drm_dsc_setup_rc_params(DRM_DSC_1_2_422)`、`drm_dsc_compute_rc_parameters()` 与 `drm_dsc_pps_payload_pack()`。输入配置为 `bits_per_pixel=16<<4`、`native_422=1`、`convert_rgb=0`、`simple_422=0`、`block_pred=true`、`bits_per_component=10`、`slice_width=636`、`slice_height=22`、`slice_count=2`、`pic_width=1272`、`pic_height=2772`。生成的 PPS 前 94 字节与面板源文件中厂商 `0x81` 命令 payload（共 99 字节，前 5 字节为 `00 00 00 00 00`）完全一致：`sha256(pps[0:94]) = b4f4f423b1258b29670815159fc54af2a840e8ffc6cbcf43b1d4de4759f9c3ec`，等于 `sha256(vendor_payload[5:])`。
- **编译**：在 `临时构建目录` 临时副本中用 `build-infiniti` 现有 clang 参数分别编译修改后的 `dsi_host.c` 和 `panel-oneplus-infiniti-aa601.c`：均退出码 0，无警告；临时目录已删除，共享 WSL 内核树未改动。
- **checkpatch**：`scripts/checkpatch.pl --no-tree` 对 `0013-ad296-native-422-dsc.patch` 输出 `total: 0 errors, 0 warnings, 84 lines checked`。
- **补丁应用**：`0013-ad296-native-422-dsc.patch` 在共享 `linux-perpetua` `plk110` HEAD `2a5c8f35c` 上 `git apply --check` 通过。
- **尚未真机验证**：需要重新构建并刷入 boot 镜像，确认 AD296 花屏是否消除、首次热启动是否正常，以及 AA601 回归。

### 7. 第二轮真机与 0014：DPU/DSI 的 native 4:2:2 语义修正

#### 7.1 真机现象

刷入 `0013` 镜像（kernel `7.3.10 #6`，2026-12-25 00:53 CST）后，屏幕仍为彩色花屏，但比上一版更彻底：连隐约的 UI 轮廓也看不到，屏幕中上部偏紫。串口日志 `串口日志`：

- 面板 probe、PPS 发送、DSI 4 lane、fb0 1272x2772、背光 1638 均正常。
- 新增硬错误：`[drm:dpu_encoder_frame_done_timeout] [dpu error]enc35 frame done timeout` 与 `failed wait_for_idle: id:35 ret:-110` 反复出现；上一版 RGB 无此类错误。
- `dpu devcoredump` 中 `dsi0_ctrl` 快照：`STATUS0=0x5`（CMD_MODE_ENGINE_BUSY | CMD_MODE_MDP_BUSY），`FIFO_STATUS=0x11111010`（所有 HS/LP FIFO 为空），`STREAM0_CTRL=0x04f90039`（WC=1273、DCS long write），`STREAM0_TOTAL=0x0ad400d4`（212×2772），`COMP_MODE_CTRL=0x39003901`、`COMP_MODE_CTRL2=0x27c`（slice 636），`CTRL=0x1f5`，`TRIG_CTRL=0x80001004`。

DSI 流几何与 PPS 均正确，但 DSI 命令引擎已起帧却等不到 DPU 的压缩数据，ping-pong done 中断不产生。

#### 7.2 厂商源码对照（OnePlus OSS，sm8850 / OnePlus 15）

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

#### 7.3 `0014` 修改内容

基于 `plk110` 分支 `8500b18ff`（提交 `3183069e3`），修改 4 个文件：

- `drivers/gpu/drm/msm/disp/dpu1/dpu_hw_dsc_1_2.c`：仅对 `native_420` 做 `bpp *= 2`；`native_422` 直接使用 DRM 已包含的 16.0 bpp，写入 `DSC_MAIN_CONF` 与厂商 `0x205402CA` 一致。
- `drivers/gpu/drm/msm/disp/dpu1/dpu_encoder.c`：`dpu_encoder_dsc_merge_initial_line_calc()` 去掉 422 的二次 `bpp *= 2`；`dpu_encoder_prep_dsc()` 在 `DSC_MODE_MULTIPLEX` 成立时即使用 merge 公式（2 DSC → 1 INTF），`num_phys_encs > 1` 时才按接口拆 `pic_width`；AD296 得 `initial_lines=4`。
- `drivers/gpu/drm/msm/dsi/dsi_host.c`：`dsi_adjust_pclk_for_compression()` 与 `dsi_cmd_pixel_rate()` 对 native 4:2:2 使用有效 8 bpp。
- `drivers/gpu/drm/panel/panel-oneplus-infiniti-aa601.c`：5 个刷新率 vtotal 调整为 `6275/4183/3138/3204/2796`，在有效 8 bpp 下得到厂商链路速率（1112.6 / 1363.2 Mbps/lane）。

未改动 `DSC_CFG BIT(17)`（主线上游在非 video 模式设置、厂商 AD296 不设）和厂商 `FULL_ICH_PREC`（`ENC_DF_CTRL` bit12），留待后续按真机结果核对。

#### 7.4 验证记录

- `scripts/checkpatch.pl --no-tree`：0 errors / 0 warnings（115 lines）。
- 补丁 `patches/0014-ad296-native422-dpu-dsi-fix.patch` 已生成并同步。
- **构建**：daily（`7.3.10 #13 AskaEth@perpetua`）与 debug（`7.3.10 #7 AskaEth@perpetua`）镜像构建成功，静态校验通过；`boot-daily.img` SHA256 `76089a43ea31396e081ea007fe2ae45e52a2f7f1108eecb0e34aee9a265019b8`、`boot-debug.img` SHA256 `cdab2f514bc49ecf002d17d756af9f6bbfc349b9260a21953f1c82b808a32beb`；已放到 Windows `Windows 测试目录`。真机复测结果见 `HARDWARE_ADAPTATION.md` 2026-12-25 记录。

### 8. 第三轮真机（0014）与 0015：帧传输已通，画面仍错乱

#### 8.1 0014 真机结果

刷入 0014 镜像（kernel `#7`，2026-12-25 01:32 CST）后抓取 `串口日志`：

- **`dpu_encoder_frame_done_timeout` / `wait_for_idle -110` 全部消失**；DSI 快照 `STATUS0=0x0`（CMD engine 空闲）、FIFO 状态正常、帧持续发送。
- 屏幕仍花屏，但形态变为屏幕上部的横向花纹（疑似 fbcon 文本行被错误解析）。
- DSI 快照：`STREAM0_CTRL=0x04f90039`、`STREAM0_TOTAL=0x0ad400d4`、`COMP_MODE_CTRL=0x39003901`、`COMP_MODE_CTRL2=0x27c`、`CTRL=0x1f5`、`CMD_MODE_MDP_CTRL2=0x00110006`，与厂商配置一致。

说明 0014 的 DPU bpp / initial_lines / DSI 链路速率修正已把取帧链路修通，剩余问题在 DSC 输出数据本身。

#### 8.2 与厂商 DPU DSC 1.2 逐寄存器对比

拉取官方 `OnePlusOSS/android_kernel_modules_and_devicetree_oneplus_sm8850` 的完整 `display-drivers/msm` 目录，对比 `sde_hw_dsc_1_2.c` 与主线 `dpu_hw_dsc_1_2.c`，在 0014 基础上只剩两处差异：

- `ENC_DF_CTRL`：厂商在 DSC 支持 `SDE_DSC_FULL_ICH_PREC` 且 `bits_per_component > 8` 时置 **BIT(12)**（full ICH error precision）；主线未实现该 feature/位。
- `DSC_CFG`：主线在 `!(mode & DSC_MODE_VIDEO)` 时置 **BIT(17)**；厂商命令模式不置该位（该位只在 4HS merge 配置中作为 video 选择位使用）。

其余 `DSC_MAIN_CONF`、`DSC_SLICE_SIZE`、`DSC_MISC_SIZE`、RC/FLATNESS、PP/INTF 配置在 0014 后与厂商一致。

#### 8.3 `0015` 修改内容

首次 0015（提交 `d22c98bfa`）同时补了 `FULL_ICH_PREC` 并去掉了命令模式的 `DSC_CFG BIT(17)`；真机刷入后变成**全黑屏**（无 frame done 超时，DSI 引擎空闲，帧仍在发送，日志 `串口日志`）。据此恢复 `DSC_CFG BIT(17)`，保留 `FULL_ICH_PREC`，并加入 rescue shell 可写的临时 module_param。

真机验证期间使用过带临时 module_param 的调试提交 `045d6de2e`（daily `#16` / debug `#10`，默认参数下验证通过）；随后整理为最终提交 `e82798fd6`，移除全部临时 `module_param` 与 `dpu-dscN` 日志，保留固定逻辑：

- `dpu_hw_catalog.h` 新增 `DPU_DSC_FULL_ICH_PREC` feature；`catalog/dpu_13_0_kaanapali.h` 8 个 DSC 块启用；
- `dpu_hw_dsc_1_2.c` 在支持该 feature 且 `bits_per_component > 8` 时置 `ENC_DF_CTRL BIT(12)`；保留命令模式 `DSC_CFG BIT(17)`。

checkpatch 0 errors / 0 warnings。当时（0015 阶段）的最终干净镜像（历史记录，已被后续 0020/0022 构建取代）：

- `boot-daily.img`：`7.3.10 #17 (AskaEth@perpetua)`，SHA256 `b653fdbbdae18bd0e51825d2a848cebb9353a09c125cd645dca7e04fde7ae0db`
- `boot-debug.img`：`7.3.10 #11 (AskaEth@perpetua)`，SHA256 `4ed15b5f86d981c5dd124b4ba22c6459bda4852b7bed97cfb61e942ff55e9a64`
- 调试构建的临时命令记录在 `docs/PITFALLS.md` 附录（最终镜像已不含这些参数）。[`notes/offline-validation.md`](offline-validation.md) 是 HEAD `3b0553505`（早于 `0022`）的**历史快照**，不代表当前镜像；当前构建与真机状态见 [`HARDWARE_ADAPTATION.md`](../HARDWARE_ADAPTATION.md) 第 1 节与 [`extroot-v6-bringup.md`](extroot-v6-bringup.md)（2026-12-29 v6 真机：`msm_drm`/`msmdrmfb` 绑定成功，剩余颜色映射、开机动画、165 Hz 被 DRM mode validation 剪掉等问题）。

### 9. 第四轮真机（0015 最终构建）：显示正常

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

## Part 2：AD296 剩余显示特性（0006）

> 说明：以下为 `0006` 时的记录；`0022` 已按原厂规则更新 AD296 刷新率切换（见 Part 4），§2.2 的 sysfs 语义与 §4 第 1、3 条以 Part 4 为准，其余内容仍适用。

日期：2026-12-24

对应补丁：`patches/0006-ad296-remaining-display.patch`（基于 `linux-perpetua` 分支 `plk110`，HEAD `b911d92f5`，即已包含 `0002` / `0004` / `0005`）。

### 1. 范围与输入

只读检查了原厂 `AD296_P_3_A0020.dts` 的全部 5 个 timing 节点（`timing@sdc_fhd_120`、`90`、`60`、`144`、`165`），重点覆盖：

- 各 timing 的 `qcom,mdss-dsi-timing-switch-command` 与 `qcom,mdss-dsi-timing-switch-compensation-command`
- `qcom,mdss-dsi-adfr-min-fps-0..5-command` 及 `hpwm-` / `bigdc-` 变体、各 timing 的 `oplus,adfr-min-fps-mapping-table`
- `qcom,mdss-dsi-loading-effect-1/2/3/4/off-command` 与 `qcom,mdss-dsi-uir-on/off-loading-effect-1/2/3-command`
- `oplus,pwm-switch-config`、`oplus,pwm-switch-mode1/2-states-info`、`oplus,pwm-mode2-cmd-switch-map` 及 `qcom,mdss-dsi-pwm-switch-*` / `timming-switch-pwm-mode2` / `aod-on/off-pwm-mode2-command`

补丁只修改 `drivers/gpu/drm/panel/panel-oneplus-infiniti-aa601.c`，不修改共享内核源码树，不包含固件、设备数据、token 或本地环境路径。所有新增写命令路径都以 `ctx->model == ONEPLUS_PANEL_AD296` 或 sysfs `-EOPNOTSUPP` 保护；AA601 的初始化与刷新率路径保持原样。

### 2. DTBO 映射

#### 2.1 刷新率切换（timing-switch + adfr-min-fps-5）

AD296 各 timing 的 `qcom,mdss-dsi-timing-switch-command` 与 AA601 合并式 rate 命令不同，且 60/90/120 Hz 的 `adfr-min-fps-5-command` 额外写入了 `0x97`、`0xb1`、`0xa1`/`0xb2`/`0xbb` 等寄存器。补丁新增 AD296 专属表：

| timing | timing-switch-command | adfr-min-fps-5-command | 说明 |
| --- | --- | --- | --- |
| 120 Hz | 7 包 / 28 B | 与 60 Hz 共用 6 包 / 24 B | 页 2d 写 `83 00 00` + `f2 00`，min-fps-5 再写 `83 77 00`、`97 03`、`b1 03`、`a1 01 02` |
| 90 Hz | 6 包 / 25 B | 7 包 / 28 B | 页 2d 写 `85 00 00`；min-fps-5 写 `85 59 00`、`97 03`、`b1 03`、`b2 02 00`、`bb 02 00` |
| 60 Hz | 7 包 / 28 B | 与 120 Hz 共用 | 页 2d 写 `83 01 00` + `f2 01`，min-fps-5 与 120 Hz 相同 |
| 144 Hz | 6 包 / 25 B | 无 | 页 2d 写 `87 00 00`，无 ADFR 最低帧率命令 |
| 165 Hz | 无 `timing-switch-command` | 无 | 回退到原有 AA601 rate 命令（写页 2d `89 00 00`），与 `0002` 行为一致 |

- 新增 `struct oneplus_ad296_rate` 与按 `oneplus_aa601_rates[]` 同序排列的 AD296 数据表，通过 `oneplus_ad296_rate_data()` 将当前 `rate` 映射到对应 AD296 表；不改变 AA601 速率表结构。
- `oneplus_ad296_rate_multi()` 依次发送精确 timing-switch（或 compensation，见 2.2）与 `adfr-min-fps-5` 序列，并重置 `ctx->adfr_min_fps = 5`；仅由 `oneplus_ad296_on()`（初始化）和 `oneplus_aa601_prepare()` 的 retained 速率切换分支在 AD296 上调用。
- 原 AA601 `oneplus_aa601_rate_multi()` 保持不变；AA601 的调用路径不变。

#### 2.2 timing-switch-compensation

- 为 60/90/120/144/165 五个 timing 各保存一份精确的 `qcom,mdss-dsi-timing-switch-compensation-command` 序列（分别 102/99/102/99/99 包）。
- 新增仅 AD296 的 sysfs `timing_switch_compensation`（`0`/`1`）：
  - 写 `1`：要求面板已 prepare 且不在 low-power，发送当前速率对应的 compensation 序列，并置位；之后 AD296 的 retained 速率切换改用 compensation 序列（后接 `adfr-min-fps-5`）。
  - 写 `0`：只清除驱动状态；DTBO 没有反向命令。
- 默认不自动启用（保持 0002/0004 的普通 timing-switch 行为）。原因是 90/144/165 的 compensation 序列只写页 00 的 `0x60`/`0x7d` 与页 24 表，不像 120/60 那样同时重写页 2d 的速率寄存器（`83`/`f2`），它与 `timing-switch-command` 在原厂驱动中是替代还是串联发送，需要真机确认；因此先作为显式控制开放，不自动代入。

#### 2.3 adfr-min-fps / bigdc / hpwm

- 60/90/120 Hz 提供 `qcom,mdss-dsi-adfr-min-fps-0..5-command`；144/165 Hz 无这些属性。映射表分别为 120 Hz `<0x78 0x3c 0x1e 0x14 0x0a 0x01>`、90 Hz `<0x5a 0x2d 0x1e 0x0f 0x0a 0x01>`、60 Hz `<0x3c 0x28 0x1e 0x14 0x0a 0x01>`。
- `adfr-min-fps-0..4-command` 结构一致：页 2d 写 `(reg, val, 0x00)` 再回到页 00；其中 `reg/val` 为：
  - 120 Hz：`0x83` 配 `{0x00, 0x01, 0x03, 0x05, 0x0b}`
  - 60 Hz：`0x83` 配 `{0x01, 0x02, 0x03, 0x05, 0x0b}`
  - 90 Hz：`0x85` 配 `{0x00, 0x01, 0x02, 0x05, 0x08}`
  补丁用这两个寄存器/数值按原包长构造逐包命令（已核对 5 个索引的包流均与 DTBO 一致），`adfr-min-fps-5` 使用精确表。
- 新增仅 AD296 的 sysfs `adfr_min_fps`（`0..5`）：按当前 `ctx->rate_sent` 发送对应 timing 的 min-fps 命令；144/165 Hz 返回 `-EINVAL`。
- `hpwm-adfr-min-fps-*` 在 120/60/90 Hz 上经逐字节比对与 normal 变体完全相同（6 个索引全部相同），未单独提供控制。
- `bigdc-adfr-min-fps-0..4` 仅把页 2d 寄存器换成 `0x84`（120/60 Hz）或 `0x86`（90 Hz），索引 5 的附加写操作与 normal 相同；它属于 big-DC/PWM 状态，不能脱离厂商 DC/PWM 状态机安全切换，本补丁未接入。

#### 2.4 loading-effect 与 UIR loading-effect

- `loading-effect-1-command` 与 `loading-effect-2-command` 在 DTBO 中完全相同（9 包 / 62 B）；`loading-effect-off-command` 仅页 1f `c3` 表不同；`loading-effect-3/4-command` 为空属性（无数据）。`loading-effect-*` 在各 timing 节点完全相同，均以页 00 复位结束。
- `uir-on-loading-effect-1/2/3-command` 三者在页 1f `c3` 表不同；`uir-off-loading-effect-1` 与 `2` 完全相同，`uir-off-loading-effect-3` 的 `c3` 表不同；`uir-loading-effect-1/2/3-command` 为空属性（无数据）。各 timing 节点相同。
- 新增仅 AD296 的 sysfs：
  - `loading_effect`：`none` / `off` / `1` / `2`；`off`/`1`/`2` 发送精确表，`none` 只清状态。初始值 `none`。
  - `uir_loading_effect`：`none` / `on-1` / `on-2` / `on-3` / `off-1` / `off-2` / `off-3`；初始值 `none`。
- 原厂 UIR 序列以页 1f 结尾，没有页复位；驱动发送完 UIR 序列后额外追加一包 `ff 5a a5 00` 回到页 00，避免后续亮度/页 00 命令错页（这是相对 DTBO 的有意补充，说明见风险）。

#### 2.5 PWM mode1 / mode2（仅记录，未接入）

DTBO 中相关属性：

- `oplus,pwm-switch-config = <0x6000067>`；`oplus,pwm-switch-mode1-states-info = <0x02 0x48a 0x00>`；`oplus,pwm-switch-mode2-states-info = <0x00>`；`oplus,dsi-dc-backlight-threshold = <0x7a8>`。
- `oplus,pwm-mode2-cmd-switch-map` 把 `lp1-command` 映射到 `aod-on-pwm-mode2-command`、把 `nolp-command` 映射到 `aod-off-pwm-mode2-command`、把 `timing-switch-command` 映射到 `timming-switch-pwm-mode2-command`。
- `qcom,mdss-dsi-pwm-switch-mode1/2-command`、`qcom,mdss-dsi-pwm-switch-mode2-panel-on-command` 在 120/60 Hz 相同、90 Hz 不同；144/165 Hz 为空。`qcom,mdss-dsi-timming-switch-pwm-mode2-command` 120/60/90 Hz 各有不同（90 Hz 写页 2d `0x86`）。

这些命令与厂商亮度/DC 调光状态机、亮度阈值、AOD 与 timing-switch 联动强耦合，单独发送无法保证状态一致；本补丁不接入，也不自动进入 PWM mode2。

#### 2.6 sysfs 控制汇总（仅 AD296）

| 属性 | 取值 | 行为 |
| --- | --- | --- |
| `loading_effect` | `none` / `off` / `1` / `2` | 发送精确 loading-effect-off/1/2 序列；`none` 仅清驱动状态 |
| `uir_loading_effect` | `none` / `on-1` / `on-2` / `on-3` / `off-1` / `off-2` / `off-3` | 发送精确 UIR 序列并在末尾回到页 00；`none` 仅清驱动状态 |
| `timing_switch_compensation` | `0` / `1` | `1` 发送当前速率 compensation 序列并启用后续 AD296 速率切换使用 compensation；`0` 仅清状态 |
| `adfr_min_fps` | `0..5` | 发送当前速率（60/90/120 Hz）对应 min-fps 命令；144/165 Hz 返回 `-EINVAL` |

- 所有属性在 AA601 上返回 `-EOPNOTSUPP`。
- 发送类写入要求 `panel.prepared && !low_power`，否则返回 `-EINVAL`；`none` / `0`（清除状态）在 AD296 上即使未 prepare / low-power 也允许。
- `oneplus_aa601_power_off()` 会将上述状态复位（loading/uir=`none`、compensation=`false`、adfr_min_fps=`5`）；`probe()` 初始化默认值。

### 3. 验证记录

- 使用与现有 `build-infiniti` 相同的 clang 参数（含 `-Wunused-const-variable`、`-Werror=...`）编译修改后的 `drivers/gpu/drm/panel/panel-oneplus-infiniti-aa601.c`（临时副本，`build-infiniti` 目录中的 `.cmd` 参数，输出到临时对象文件）：退出码 0，无警告。
- 20 张新增命令表 / 21 组映射逐包解码校验：从 DTBO（`[]` 与 `<>` 两种写法，按 7 字节 qcom 包头解析）提取 payload 流，与驱动数组的“长度字节 + payload”流逐字节比较，全部一致；`adfr-min-fps-0..4` 的 15 组寄存器/数值映射也逐组核对一致。
- 补丁在 `linux-perpetua` 分支 `plk110`（HEAD `b911d92f5`）上执行 `git apply --check` 通过。
- `scripts/checkpatch.pl --no-tree --terse`：0 errors / 0 warnings（`Signed-off-by` 已包含）。
- 以上均为静态验证；尚未在真机验证刷新率切换、compensation、loading-effect、UIR 或 ADFR 行为。

### 4. 剩余风险与未接入项

1. **compensation 语义（已由 Part 4 / Part 5 更新）**：`timing-switch-compensation-command` 在 `0006` 阶段默认不启用；后续抓取与 `0022` 证实厂商按“源/目标是否涉及 165 Hz”动态选择目标 compensation 或目标 timing-switch（见 Part 4）。原“90/144/165 的 compensation 未重写页 2d 速率寄存器、可能需串联”的疑问已由抓取与 0022 规则取代。关于包标志：qcom 头第 4 字节 `data[3]` 是 `msg.flags` 不是 wait 字节——`0x40=BATCH_COMMAND`，`0x20`（末包）=`CMD_DMA_SCHED`，`post_wait_ms`（`data[4]`）全为 0，不存在逐包延时；厂商为 FIFO 批处理 + 末包 DMA 调度 kickoff，主线逐包发送，详见 Part 4 §3.1/§5.2 与 Part 5。
2. **HS/LP 状态**：DTBO 中 timing-switch 的 state 为 `dsi_hs_mode`，compensation 为 `dsi_hs_sync2_mode`（sync2 的 oplus 解析源码本地缺失）；主线 retained 速率切换沿用原有做法在 `MIPI_DSI_MODE_LPM` 下发送（`MIPI_DSI_MSG_USE_LPM`，msm host 走 LP）；AD296 真机可能需要改为 HS 或调整时序，差异见 Part 4 §5.2 与 Part 5。
3. **165 Hz timing-switch 缺失**：AD296 的 165 Hz timing 节点没有 `timing-switch-command`，现回退到 AA601 rate 命令（写 `89 00 00`）；该 timing 虽有 compensation 序列，但未验证，若出现无法切到 165 Hz 需真机排查。
4. **UIR 末尾页复位为驱动补充**：原厂 UIR 序列结束在页 1f 且无 `ff 5a a5 00`；驱动追加了页复位。若原厂驱动实际上在后续命令前另有切页状态机，需要回归等效性。
5. **loading/UIR 状态机未实现**：原厂 `loading-effect` / UIR 由亮度、颜色模式、加载状态与亮度/DC 状态机自动切换；本补丁只提供手动 sysfs 触发，不会自动跟随。`loading-effect-1/2` 在 DTBO 中数据相同，`loading-effect-3/4` 与 `uir-loading-effect-*` 为空属性，均不能凭空补序列。
6. **ADFR 动态切换与 bigdc/hpwm**：`adfr_min_fps` 仅手动设置，原厂会根据内容/亮度动态选择 min-fps；运行中改 min-fps 可能造成短暂帧率/画面反馈。`hpwm` 与 normal 数据相同，未单独暴露；`bigdc` 写不同页 2d 寄存器（`0x84`/`0x86`），需 big-DC/亮度状态机配合，未接入。
7. **PWM mode1/mode2 未接入**：如 2.5 所述，需要厂商亮度/DC 调光状态机与阈值策略（`oplus,pwm-switch-mode1-states-info`、DC 阈值等），不能仅靠 sysfs 切换。
8. **gamma 仍为占位**：`0004` 中的 gamma 序列为 DTBO 全零占位，本次未改动；在获得真实校准数据前不要启用。
9. **AA601 回归**：所有新增路径均以 `ctx->model == ONEPLUS_PANEL_AD296` 或 `-EOPNOTSUPP` 隔离；但 `power_off()`、`probe()`、`prepare()` 新增了 AD296 字段/分支处理，仍建议在 AA601 真机回归一次。

## Part 3：AD296 刷新率切换抓取参考（Android 原厂内核）

> 状态说明：本部分为原厂抓取参考。第 1 条建议已由 `0022` 实现（见 Part 4），第 5 条已随文档合并完成；第 2 条经 M40 复核**不成立/撤销**（DT 与完整运行时的 compensation 序列均含末尾包，不存在多余包，见 Part 5），第 3、4 条未实施且 M40 判断“离线无法证明安全/不明确安全”，第 6 条部分仍缺失（165→144、各档冷启动、手动 min_fps、`min_fps<目标`/ADFR、运行时 120 节点选择，见 Part 5）。原文保留作为抓取依据。

日期：2026-12-25

本文档整理自 Android 侧原厂 vendor 内核的只读抓取结果，作为主线 AD296 驱动（`patches/0006-ad296-remaining-display.patch`）的对照参考。抓取过程只观察、不改内核；本任务只落地参考文档，未修改任何驱动代码。

逐包解码结果见本文附录（仅命令字节与抓取标签文件名）。原始 dmesg、ftrace、`readonly-sysfs.txt` 等未纳入仓库：其中含面板序列号 / BTB SN 等设备标识及本机路径。

### 1. 环境与抓取方法

- 设备/系统：PLK110，crDroid 13.1（Android 17），运行原厂 vendor 内核（`6.12.81-android16-6`，非主线内核）。
- 面板：AD296（A0020），5 个 DRM 模式 `1272x2772x{60,90,120,144,165}cmd`，默认 165 Hz；`dumpsys display` 另报告 82.5 / 72 / 55 / 48 / 45 / 41.25 Hz 等 ADFR 派生刷新率以及 1080x2354 分辨率组。
- 切档方式：
  - `settings put system min_refresh_rate <rate>` 与 `peak_refresh_rate <rate>`；
  - 同时写 `/sys/kernel/oplus_display/min_fps=<rate>`；
  - 用 `dumpsys display` 的 `mActiveModeId` / `mActiveSfDisplayMode` 确认当前模式已切换。
- 日志开关（仅抓取期间打开，结束后恢复）：
  - `/sys/kernel/oplus_display/dsi_log_switch=11`（DCS + DSI 命令打印 + ADFR）；
  - `/sys/kernel/oplus_display/trace_enable=5`；
  - ftrace：`sde/sde_evtlog`（`buffer_size_kb=4096`，每档切换前清空 dmesg/trace，切换后抓 1 s）。
  - 抓取完成后恢复：`min_refresh_rate` / `peak_refresh_rate` = `165.0`，`/sys/kernel/oplus_display/min_fps=165`，`dsi_log_switch=0`，`trace_enable=0`，`sde_evtlog` 与 `tracing_on=0`。
- 抓取流程：依次切到 60/90/120/144/165，清 dmesg/trace 后切档、等待 1 s、抓 `dmesg` 与 `trace` 及状态；另补充跨档切换（如 120→90、165→60 等）各抓 1 s。

### 2. 实测刷新率

取自 `sde_evtlog` 中 `sde_encoder_vblank_callback` 相邻事件间隔中位数：

| 目标模式 | 帧间隔中位数 | 实测刷新率 |
| --- | --- | --- |
| 60 Hz | 16.626 ms | 60.15 Hz |
| 90 Hz | 11.089 ms | 90.18 Hz |
| 120 Hz | 8.317 ms | 120.24 Hz |
| 144 Hz | 6.916 ms | 144.59 Hz |
| 165 Hz | 6.041 ms | 165.54 Hz |

5 档均可通过上述 settings 成功切换，`mActiveModeId` 与 `mActiveSfDisplayMode` 同步变化。165 Hz 下 `min_fps` 写入后 ADFR 日志显示 `sa_min_fps:165`。

### 3. 厂商切换命令规律

观察到的切换（标签文件名见本文附录）覆盖：120→60、60→90、90→120、120→144、144→165、120→90、90→60、144→120、144→60、60/90/120→165、165→90、165→120、165→60。未抓取 165↔144。

规则：

1. **源和目标都不涉及 165 Hz**：发送**目标 timing** 的 `qcom,mdss-dsi-timing-switch-command`，与来源无关。
2. **进入 165 Hz（60/90/120/144 → 165）**：发送 **165 timing** 的 `qcom,mdss-dsi-timing-switch-compensation-command`，与来源无关。
3. **离开 165 Hz（165 → 60/90/120）**：发送**目标 timing** 的 `qcom,mdss-dsi-timing-switch-compensation-command`。
4. 归纳：**只要源或目标任一侧是 165 Hz，就使用目标 timing 的 compensation 序列；其余情况使用目标 timing 的普通 timing-switch 序列。** 165 Hz timing 没有普通 `timing-switch-command`。

#### 解码命令表

SHA 为逐包 `[1 字节长度][payload]` 拼接后 sha256 的前 16 位十六进制；`bytes` 为各包 payload 字节数之和（不含长度字节与 qcom 包头）。

| 目标 timing | 命令属性 | 包数 | payload 字节 | sha256[:16] | 适用切换 |
| --- | --- | --- | --- | --- | --- |
| 60 Hz | `timing-switch-command` | 7 | 21 | `996c4c62ca03fd4c` | 非 165 源 → 60（120→60、144→60、90→60） |
| 90 Hz | `timing-switch-command` | 6 | 19 | `6c19db716fea09db` | 非 165 源 → 90（60→90、120→90） |
| 120 Hz | `timing-switch-command` | 7 | 21 | `416192de537c664e` | 非 165 源 → 120（90→120、144→120） |
| 144 Hz | `timing-switch-command` | 6 | 19 | `b9ad02d089276dcf` | 非 165 源 → 144（120→144） |
| 165 Hz | `timing-switch-compensation-command` | 98 | 373 | `689d9d9a9e2155bc` | 60/90/120/144 → 165 |
| 90 Hz | `timing-switch-compensation-command` | 98 | 373 | `bb7b2e31029890b9` | 165 → 90 |
| 120 Hz | `timing-switch-compensation-command` | 101 | 381 | `13e4913d860d5050` | 165 → 120 |
| 60 Hz | `timing-switch-compensation-command` | 101 | 381 | `f65175ba8c3589dd` | 165 → 60 |

其他观察：

- timing-switch 为一次 `kickoff`（`ctrl_flags=0x60, msg_flags=0x00`，各包 flags `0x40` 为 `BATCH_COMMAND`、末包 `0x00`）；compensation 为两次 kickoff：先 101/98 包（同上），再单包 4 B 的 `04 FF 5A A5 00`（flags `0x20`=`CMD_DMA_SCHED`，`ctrl_flags=0x160`），对应 DT 注释 `wait for te and blocking one frame` 与 `dma-schedule-line=1`/`window=10`。compensation 完整序列为 102/99/102/99/99 包、385/377/385/377/377 B（sha256[:16] 依次 `6023a89c904cfd89`/`280ac541f469b0e2`/`e4c5c75bbc0812df`/`430346a75a7a4c52`/`a99ef7bd1558a4aa`）；本页表格与原解码只统计了首个 kickoff（98/101 包），因此曾误报“多一包”，详见 Part 5 §1。
- 所有包的 `post_wait_ms` 均为 0：qcom 描述头中 `data[3]` 是 `msg.flags`（`0x40=BATCH_COMMAND`、`0x20=CMD_DMA_SCHED`），`data[4]` 是 `post_wait_ms`，不是 wait 字节，不存在逐包延时。
- 普通刷新率切换日志中**没有**额外发送 `qcom,mdss-dsi-adfr-min-fps-*` 命令；本次只在手动写 `/sys/kernel/oplus_display/min_fps`（首次 60 Hz 抓取）时看到 `qcom,mdss-dsi-adfr-min-fps-0-command`（3 包：页 2d `83 01 00` 后回页 00）。抓取条件固定为 `min_fps=目标`（timing-switch 自身写页 2d min-fps 寄存器），未覆盖 `min_fps<目标`、ADFR 动态降频或长时间静止画面。

### 4. 与主线 AD296 驱动对照

对照对象：`patches/0006-ad296-remaining-display.patch` 中 `oneplus_ad296_timing_switch_*` / `oneplus_ad296_compensation_*` 数组、`oneplus_ad296_rate_multi()` 及 `timing_switch_compensation` sysfs。

#### 4.1 命令序列

- `timing_switch_60/90/120/144_cmds`：包数（7/6/7/6）、payload 字节（21/19/21/19）与 sha 均与厂商运行时**完全一致**。
- `compensation_60/90/120/144/165_cmds`：主线五个 compensation 数组与厂商 DT 逐字节完全一致（含最后 `flags=0x20` 的 `04 FF 5A A5 00` 包），也与厂商完整运行时序列（两个 kickoff 合计）逐字节一致；**不存在多余包，不要删除**（M40 复核，详见 Part 5 §1/§6）。原表把解码只统计到的第一个 kickoff（101/98 包）当成完整序列，故误报“多一包”。

| 驱动数组 | 驱动 / DT / 完整运行时包数·字节 | 说明 |
| --- | --- | --- |
| `compensation_60_cmds` | 102 / 385（DT 与完整运行时一致） | 第 2 个 kickoff 为单包 `04 FF 5A A5 00`（flags=0x20 CMD_DMA_SCHED） |
| `compensation_90_cmds` | 99 / 377（一致） | 同上 |
| `compensation_120_cmds` | 102 / 385（一致） | 同上 |
| `compensation_144_cmds` | 99 / 377（DT 一致） | 165→144 无运行时抓取（144→165 由 `rate-165` 覆盖）；按规则与 DT 推导为 compensation |
| `compensation_165_cmds` | 99 / 377（一致） | 同上 |

#### 4.2 切换规则选择

- 主线现状：`oneplus_ad296_rate_multi()` 在 `ctx->timing_switch_compensation` 为真且存在 compensation 时发送 compensation，否则有 `timing_switch` 就发 timing-switch，165（无 timing-switch）回退到 `oneplus_aa601_rate_multi()`。
  - sysfs `timing_switch_compensation` 默认关闭，`prepare()` 保留速率切换只有置位后才走 compensation；置位后所有档位都走 compensation。
  - 这与抓取到的厂商行为不一致：厂商按“源/目标是否涉及 165 Hz”在普通 timing-switch 与目标 compensation 之间动态选择，且进入 165 Hz 发送的是 165 compensation，不会回退到 AA601 写 `89 00 00` 的速率命令。
- 主线现状：每次速率切换后，只要该档有 `min_fps5`（60/90/120），`oneplus_ad296_rate_multi()` 都会追加 `adfr-min-fps-5` 命令并置 `ctx->adfr_min_fps = 5`（源码注释 `aa601.c:89-92` 明确这是有意设计：静态画面降到 1 Hz，144/165 无 floor）。
  - 抓取中所有正常速率切换均未出现该 ADFR min-fps DSI 命令（仅手动写 `min_fps` 时出现 `adfr-min-fps-0-command`）。抓取固定 `min_fps=目标`，timing-switch 自身写页 2d min-fps 寄存器（60: `83 01 00`、90: `85 00 00`、120: `83 00 00`、144: `87 00 00`，对应各 mapping table index 0）；抓取未覆盖 `min_fps<目标`、ADFR 动态降频、长时间静止画面，且 oplus_adfr 源码本地缺失，因此移除 min-fps-5 不具可验证安全性（Part 5 §2）。

#### 4.3 发送方式

- 厂商把整段序列作为 FIFO 批处理 kickoff 发送（`ctrl_flags=0x60, msg_flags=0x00`，各包 flags `0x40`=`BATCH_COMMAND`、末包 `0x00`）；compensation 末包 `04 FF 5A A5 00` 再以 `0x20`=`CMD_DMA_SCHED` 单独 kickoff（DT `qcom,mdss-dsi-dma-schedule-line=<1>`、`window=<10>`，对应注释 `wait for te and blocking one frame`）。`post_wait_ms` 全为 0，不存在逐包延时；旧记录把 `0x40` 当 wait 字节是误读。
- DT 状态声明：timing-switch 为 `dsi_hs_mode`，compensation 为 `dsi_hs_sync2_mode`，ADFR min-fps 为 `dsi_hs_mode`；`dsi_hs_sync2_mode` 的 oplus 解析源码本地缺失，精确语义无法源码核实，但命名明确不是 LP。
- 主线 `oneplus_ad296_seq_multi()` 按 `[长度][payload]` 逐包调用 `mipi_dsi_dcs_write_buffer_multi()`；保留速率切换在 `oneplus_aa601_prepare()` 中临时置 `MIPI_DSI_MODE_LPM`（LP 模式）发送（`MIPI_DSI_MSG_USE_LPM`，msm host 对非 LPM 才切 HS），逐包发送、无 FIFO batch、末包无 DMA 调度语义。发送方式差异确凿，但离线无法证明改为 HS/批处理安全，需真机/驱动能力评估（Part 5 §3）。

### 5. 后续修改与 0022 实现情况

以下为基于本次抓取的改进建议；其中第 1 项已由 `0022` 实现（见 Part 4），其余未改动；实施前需在真机验证。

1. **【0022 已实现，见 Part 4】** 将 AD296 的速率切换选择改为厂商规则：记录切换前速率，若源或目标为 165 Hz 发送目标 timing 的 compensation，否则发送目标 timing 的 timing-switch；进入 165 Hz 统一走 `compensation_165_cmds`，去掉对 AA601 rate 命令的回退。可保留 `timing_switch_compensation` 作为调试绕过项或改为内部状态。
2. **【不成立/撤销，M40 复核】** 原建议“删除 `compensation_60/90/120/144/165_cmds` 末尾多余的 `04 FF 5A A5 00` 包”——DT 每个 compensation 块末尾均有该包（flags=0x20 CMD_DMA_SCHED，单独 kickoff 做 wait for te/blocking one frame），主线数组与 DT 和完整运行时逐字节一致，**不要删除**（Part 5 §1）。
3. **【不明确安全，保持现状】** 评估移除 `oneplus_ad296_rate_multi()` 中每次切换后无条件追加的 `adfr-min-fps-5`，仅在显式 `adfr_min_fps` 控制或厂商等价状态机触发时发送；主线追加行为有源码注释明确为有意设计（1 Hz floor），抓取固定 `min_fps=目标`、未覆盖 `min_fps<目标`/ADFR，且 oplus_adfr 源码本地缺失，移除不具可验证安全性；需真机或厂商源码后再决定（Part 5 §2）。
4. **【已修正标志语义】** 核实 `0x40` 不是 wait 字节而是 `MIPI_DSI_MSG_BATCH_COMMAND`、`0x20` 是 `MIPI_DSI_MSG_CMD_DMA_SCHED`，`post_wait_ms` 全 0；DT 声明 timing-switch=`dsi_hs_mode`、compensation=`dsi_hs_sync2_mode`（sync2 的 oplus 源码本地缺失）。主线 retained 走 LP 逐包、无 batch/DMA 调度；离线不证明改为 HS/批处理安全，保留为真机/驱动能力待验证项。
5. **【已随文档合并完成】** 同步更新原 `notes/ad296-remaining-display.md`（现为 Part 2）第 2.2、3、4 节里已被本次抓取取代的疑问（compensation 与 timing-switch 是替代而非串联、165 Hz 走 compensation、`adfr-min-fps-5` 行为、发送模式）；Part 2 已加注指向 Part 4。
6. 补充缺失抓取：165→144（`compensation_144` 与 DT 一致但无运行时抓取；144→165 已由 `rate-165` 覆盖）、各档冷启动首次进入、手动 `min_fps` 写入在各档位实际发出的 ADFR 命令序列、`min_fps<目标`/ADFR 动态降频，以及运行时实际使用的 120 timing 节点（`sdc_fhd_120` vs `oplus_fhd_120`）。

### 6. 验证与局限

- 所有命令统计（包数、payload 字节、sha）均由抓取 dmesg 重新解码并独立复算；sha 定义见第 3 节，与抓取脚本输出一致。
- `rate-60-dmesg.txt` 首个 60 Hz 抓取未包含 timing-switch 事件（仅记录到 `adfr-min-fps-0-command`），60 Hz 切换证据采用 `rate-60-from120-dmesg.txt`；`rate-90/120/144/165` 与 `trans-*` 均包含完整 timing-switch/compensation 命令块。
- 抓取仅在单台设备、原厂 Android 17 vendor 内核（`6.12.81-android16-6`）上完成，每个切换仅抓 1 s dmesg/ftrace；帧间隔中位数来自 `sde_evtlog` 的 vblank 回调采样，未做长时间稳定性、温升、ADFR 动态降频或不同亮度/DC 状态下的测试。
- 未验证主线内核在真机上的实际显示行为；compensation 内部页 24 表参数与 wait 语义、HS/LP 状态均以抓取日志为准，未经厂商源码核对。
- 原始 dmesg/trace 含设备运行日志与标识，未入库；`readonly-sysfs.txt` 含面板序列号/BTB SN，明确未复制到本文档。

## Part 4：AD296 刷新率切换规则实现（0022）

日期：2026-12-25

依据：本文 Part 3 的 Android 原厂抓取结论。补丁 `patches/0022-ad296-refresh-rate-rules.patch` 基于 `linux-perpetua` 分支 `plk110` 提交 `082c5e5fb`（开发时 HEAD `3b0553505`），只改 `drivers/gpu/drm/panel/panel-oneplus-infiniti-aa601.c`，未改命令表数据。

### 1. 改动内容

1. `oneplus_ad296_rate_multi()` 增加切换前速率参数 `prev`，按厂商规则选择命令：
   - 源速率或目标速率任一侧是 165 Hz（165 Hz 是唯一没有 `timing-switch-command` 的 timing），发送**目标 timing** 的 `timing-switch-compensation-command`；
   - 其余情况发送**目标 timing** 的 `timing-switch-command`；
   - 165 Hz 目标有 compensation 序列，不再回退到 `oneplus_aa601_rate_multi()` 的 AA601 速率命令。
2. 新增 `oneplus_ad296_timing_uses_compensation()`，按 AD296 数据表中是否存在 `timing_switch` 判定该 timing 是否属于 165 Hz 侧；不硬编码数组下标。
3. 调用点：
   - `oneplus_aa601_prepare()` 的 retained 速率切换传 `ctx->rate_sent` 作为源速率；
   - `oneplus_ad296_on()` 冷启动/重新上电路径传 `NULL`。没有源速率时，目标 60/90/120/144 Hz 发送 target `timing-switch`，目标 165 Hz 发送 target `compensation_165`。因此默认 120 Hz 冷启动路径与改动前完全一致（`timing_switch_120` + 原有 `adfr-min-fps-5`），而 165 Hz 冷启动不再走 AA601 回退。
4. sysfs `timing_switch_compensation` 保留原有接口与默认值 `0`：
   - 默认 `0`：使用上面的厂商动态规则（不再依赖该标志选择 compensation）；
   - 写 `1`：仍发送当前速率的 compensation 序列并置位，之后所有 AD296 速率切换都强制走 compensation（调试绕过项）；
   - 写 `0`：仅清除驱动状态；
   - `power_off()` 复位为 `false`。
   注意：写 `1` 时当前速率若本来有 timing-switch 也会发送该速率 compensation，这是原有调试语义，与默认厂商规则不同。
5. AA601 与 AC180 路径未改：`oneplus_aa601_rate_multi()`、`oneplus_ac180_on()` 以及 `model` 判断保持原样；AD296 专属分支只在 `model == ONEPLUS_PANEL_AD296` 时进入。

### 2. 切换选择对照

| 切换 | 改动前（默认标志 0） | 改动后（默认标志 0） |
| --- | --- | --- |
| 60/90/120/144 之间 | 目标 timing-switch | 目标 timing-switch（相同） |
| 60/90/120/144 → 165 | AA601 rate 命令回退 | `compensation_165` |
| 165 → 60/90/120 | 目标 timing-switch | 目标 compensation（60/90/120） |
| 165 → 144 | 目标 timing-switch | `compensation_144`（未抓取，按规则推导；与 DT 一致 99/377 B） |
| 冷启动 120 | `timing_switch_120` | `timing_switch_120`（相同） |
| 冷启动 165 | AA601 rate 命令回退 | `compensation_165` |

144→165 已由 `rate-165` 抓取覆盖；仅 165→144 缺失；各档冷启动首次进入也未抓取。按“任一侧为 165 Hz 用目标 compensation”规则实现，需真机确认。

### 3. 未改动项评估与建议

#### 3.1 compensation 数组末尾包与 DT/厂商一致（不是多余包，不得删除）

- M40 离线复核（Part 5 §1）：厂商 DT `dsi-panel-AD296-P-3-A0020-dsc-cmd.dtsi` 每个 compensation 块末尾均有两包 `FF 5A A5 00`：倒数第二包 flags=`0x00`，最后一包 flags=`0x20`（注释 `wait for te and blocking one frame`）。`0x20`=`MIPI_DSI_MSG_CMD_DMA_SCHED`；厂商运行时把最后一个 4 B 包作为单独 kickoff 发送（`ctrl_flags=0x160, msg_flags=0x20`）。
- 主线 `compensation_60/90/120/144/165_cmds` 与 DT 逐字节完全一致（102/99/102/99/99 包、385/377/385/377/377 B，sha256[:16] 分别为 `6023a89c904cfd89`/`280ac541f469b0e2`/`e4c5c75bbc0812df`/`430346a75a7a4c52`/`a99ef7bd1558a4aa`）；与完整运行时序列（两个 kickoff 合计）逐字节一致。原抓取摘要与解码只统计了第一个 kickoff（101/98 包），漏掉第二个单包 kickoff，因而误判“多一包”。
- 本次（0022 与 M40）**均未改动命令表**：不存在多余包，**不要执行删除**。真正差异是厂商把末包按 `CMD_DMA_SCHED` 单独 kickoff（DT `qcom,mdss-dsi-dma-schedule-line=<1>`、`window=<10>`），主线逐包普通发送、无 batch/DMA 调度；属于发送方式缺口，需真机/驱动能力评估。

#### 3.2 每次切换后无条件追加 `adfr-min-fps-5`

- 厂商抓取中正常速率切换均未出现 `adfr-min-fps-*` 命令；驱动当前在 60/90/120 Hz 目标切换后都会发送对应 `adfr-min-fps-5` 序列并把 `ctx->adfr_min_fps` 重置为 `5`（144/165 目标无此序列）。
- 本次**未改动**：该序列会写入页 2d 的 `0x97`/`0xb1`/`0xa1`/`0xb2`/`0xbb` 等 ADFR 寄存器，移除可能改变 60/90/120 Hz 下的 ADFR 最低帧率行为；抓取未覆盖长时间 ADFR 动态降频，无法离线判定移除后显示是否等效。
- M40 复核补充（Part 5 §2）：主线 `aa601.c:89-92` 注释明确 min-fps-5 追加是有意设计（静态画面降到 1 Hz，144/165 无 floor）；抓取固定 `min_fps=目标`、timing-switch 自身写页 2d min-fps index 0，手动写 `min_fps` 才触发 `adfr-min-fps-0`；抓取未覆盖 `min_fps<目标`/ADFR 动态降频/长时间静止画面，且 oplus_adfr 源码本地缺失，移除不具可验证安全性。
- 建议：保持现状（避免引入未验证的 ADFR 行为变化），后续在真机上通过 `adfr_min_fps` sysfs 与 `dsi_log_switch` 对比开启/关闭该追加序列的实际面板状态，再决定是否移除。

### 4. 验证记录

- 在 WSL 中的临时内核源码与构建目录副本（未修改共享树）上：
  - 单对象编译 `make -C <tmp-src> ARCH=arm64 LLVM=1 O=<tmp-build> drivers/gpu/drm/panel/panel-oneplus-infiniti-aa601.o`：退出码 0，无警告；确认对象文件时间晚于修改后的源文件。
  - `scripts/checkpatch.pl --no-tree` 检查生成的 0022 补丁：`total: 0 errors, 0 warnings, 67 lines checked`。
  - 在共享 `linux-perpetua` 树（当时 HEAD `3b0553505`；`0022` 已提交为当前 HEAD `55c180ba5`）上执行 `git apply --check` 通过（只读检查，未修改共享树）。
- 补丁由临时副本中的完整提交经 `git format-patch` 生成，含 `Signed-off-by: AskaEth <i@yeij.top>`。
- M40 离线复核（2026-12-25，只读，未改文件故未重跑编译/checkpatch）：以厂商 DT 与主线 `aa601.c` 数组逐包/字节/sha256 对账、并用抓取 dmesg 完整 kickoff 组合复算；结论为数组与 DT/完整运行时逐字节一致、`0022` 代码逻辑无需改动。完整证据见 Part 5。

### 5. 剩余风险与后续

1. **真机未验证**：所有结论基于原厂 Android 抓取与离线编译；AD296 在主线内核上的实际切换、进入 165 Hz 与离开 165 Hz 的显示效果需真机回归。
2. **发送模式/等待字节**：`post_wait_ms` 全为 0，不存在 wait 延时差异（`0x40=BATCH_COMMAND`、`0x20=CMD_DMA_SCHED`）；真实差异是主线在 `MIPI_DSI_MODE_LPM` 下逐包发送，厂商为 HS FIFO 批处理 + 末包 `CMD_DMA_SCHED` 单独 kickoff（DT timing-switch=`dsi_hs_mode`、compensation=`dsi_hs_sync2_mode`）。未 offline 改动，需真机/驱动能力验证。
3. **缺失抓取**：165→144（144→165 已由 `rate-165` 覆盖）、各档冷启动首次进入、手动 `min_fps` 写入在各档的 ADFR 命令序列、`min_fps<目标`/ADFR 动态降频、运行时实际选择的 120 timing 节点（`sdc_fhd_120` vs `oplus_fhd_120`）。
4. **sysfs 语义**：`timing_switch_compensation` 由“开关 compensation 的唯一入口”变为“强制所有切换走 compensation 的调试覆盖”；默认值下行为改由厂商规则主导。本文 Part 2 §2.2 中关于该属性的旧描述已被本改动取代（Part 2 已加注说明）。

## Part 5：`0022` 离线复核（M40，原 notes/display-refresh-rate-audit.md）

> 合并说明：以下为 2026-12-25 M40 只读调研的完整记录，保留全部证据、源码行号、sha256 与未决项。其中 §6 列出的修订已落入上文 Part 3/4；本部分保留原始表述作为审计记录。

### 范围与纪律
- 全程只读：未修改、增加或删除仓库内任何文件；worktree wt-40 保持零提交、工作区干净。
- 已读：本地 `.summary/PLK110-denial/android-refresh-capture/*`、`notes/display.md` Part 2–4、`patches/0022-ad296-refresh-rate-rules.patch`；WSL `$WORKSPACE/linux-perpetua`（分支 `plk110`，HEAD `55c180ba5`）；OnePlus OSS 参考树 `$WORKSPACE/refs/op15-modules`（HEAD `4c03af1`，含 `display-devicetree/oplus/panel/dsi-panel-AD296-P-3-A0020-*.dtsi` 与 `display-drivers/msm/dsi/*`）。
- 未运行真机、未 push、未拉取网络对象。
- 注意：任务上下文提到的 `notes/ad296-refresh-rate-capture.md` 与补丁信息中的 `notes/ad296-refresh-rate-impl.md` 均不存在，内容已合并进 `notes/display.md` Part 3/4。

### 1. compensation 数组末尾 `04 FF 5A A5 00`：不是多余包，不能删除
证据：
- 厂商 DT `dsi-panel-AD296-P-3-A0020-dsc-cmd.dtsi` 每个 compensation 块末尾都有两包 `FF 5A A5 00`：倒数第二包 flags=0x00（如 120 Hz 第 186 行），最后一包 flags=0x20（第 188 行），中间注释为 `/* wait for te and blocking one frame */`。120/90/60/144/165 五个块一致（第 186/188、784/786、1388/1390、1986/1988、2408/2410 行）。
- DT flags 含义来自厂商解析器 `vendor/qcom/opensource/display-drivers/msm/dsi/dsi_panel.c:2679,2682`：`data[3]` -> `msg.flags`，`data[4]` -> `post_wait_ms`；`dsi_panel.h:44-45`：`0x20 = MIPI_DSI_MSG_CMD_DMA_SCHED`，`0x40 = MIPI_DSI_MSG_BATCH_COMMAND`。
- 主线数组（`panel-oneplus-infiniti-aa601.c:397-620`）与 DT 逐字节完全一致：compensation 60/90/120/144/165 = 102/99/102/99/99 包、385/377/385/377/377 B；按 `[len][payload]` 计算的 sha256[:16] 分别为 `6023a89c904cfd89` / `280ac541f469b0e2` / `e4c5c75bbc0812df` / `430346a75a7a4c52` / `a99ef7bd1558a4aa`。
- 厂商运行时 compensation 实际是两个 kickoff（以 `trans-165-to-120-dmesg.txt:120-122` 为例）：先 101 包 `ctrl_flags=0x60, msg_flags=0x00`（60/120 为 101 包、90/165 为 98 包），再单发 1 包 4 B 的 `39 00 00 20 00 00 04 FF 5A A5 00`（`ctrl_flags=0x160, msg_flags=0x20`）。把第二 kickoff 计入后，运行时完整序列与主线数组完全一致：`trans-165-to-120` 102/385 sha `e4c5c75bbc0812df`、`rate-60-from165` 102/385 sha `6023a89c904cfd89`、`trans-165-to-90` 99/377 sha `280ac541f469b0e2`、`rate-165`（即 144→165）99/377 sha `a99ef7bd1558a4aa`；90/120/60/165 进入方向同样匹配。
- 原抓取摘要和 `decoded-switch-commands.txt` 只统计了第一个 kickoff（101/98 包），漏掉第二个单包 kickoff，因而误判主线“多一包”。这是解码口径问题，不是数组多包。
结论：**保留全部末尾包；不要执行 Part 3 §5 第 2 条或 Part 4 §3.1 的删除建议。** 真正差异是厂商把最后这包按 `CMD_DMA_SCHED` 单独 kickoff（DT 顶层 `qcom,mdss-dsi-dma-schedule-line=<1>`、`qcom,mdss-dsi-dma-schedule-window=<10>`，DT 第 22-23 行；厂商 `dsi_display.c:899-904` 映射为 `DSI_CTRL_CMD_CUSTOM_DMA_SCHED`），用于“wait for te and blocking one frame”。主线 `oneplus_ad296_seq_multi()`（`aa601.c:709-724`）逐包普通发送，无法表达 batch 和末包 DMA 调度；这属于发送方式缺口，需要真机/驱动能力评估，不能靠删包“对齐”。

### 2. 每次切换后追加 `adfr-min-fps-5`
证据：
- 主线 `adfr_min_fps_5_60_120_cmds` / `_90_cmds`（`aa601.c:384-396`）与 DT 60/90/120 timing 的 `adfr-min-fps-5` 逐字节一致（6/18、7/21、6/18 B）；60/90/120 的 `adfr-min-fps-0..4` 寄存器值也与 DT 一致。
- 主线 `oneplus_ad296_rate_multi()` 在 60/90/120 目标及所有 compensation 后追加 min-fps-5 并置 `ctx->adfr_min_fps=5`（`aa601.c:1233-1236`）。源码注释（`aa601.c:89-92`）明确这是有意设计：静态画面降到 1 Hz，144/165 无 floor。
- 抓取中所有正常切换（settings 同时设 `min_refresh_rate=peak_refresh_rate=目标`，并写 `/sys/kernel/oplus_display/min_fps=目标`）均未出现 `adfr-min-fps-*` 命令；timing-switch 本身已写页 2d min-fps 寄存器（60: `83 01 00`、90: `85 00 00`、120: `83 00 00`、144: `87 00 00`，对应各 mapping table 的 index 0）。首次 60 抓取 `rate-60-dmesg.txt:36` 仅在手动写 min_fps 时出现 `adfr-min-fps-0-command`（3 包）。
- 因此可确认：在这组“min_fps=目标刷新率”的抓取条件下，厂商由 timing-switch 写 min-fps 寄存器，ADFR 框架只在 min_fps 变化时发送 `adfr-min-fps-N`；未见 min-fps-5。但抓取**没有覆盖** `min_fps < 目标`、ADFR 动态降频、长时间静止画面等场景；且 `oplus_adfr.c`/`oplus_display_parse.c` 等 oplus 源码对象在本地 partial clone 中缺失（offline 禁止 lazy fetch），无法从源码确认厂商是否在其它状态发送 min-fps-5。
结论：**移除 min-fps-5 无法离线证明安全，保持现状。** 可在 Part 4 记录：主线追加行为相对抓取到的切换序列存在差异（抓取条件固定的 min_fps=目标）；需要真机对比（开启/关闭追加序列、以及 min_fps 设低值）或取得厂商 oplus_adfr 源码后再决定。另注意 DT 还存在第六个节点 `timing@oplus_fhd_120`（h-sync-skew=2，min-fps-5 只有 3 包 `83 77 00`+页复位）；主线采用 `timing@sdc_fhd_120`（6 包），抓取日志无法区分运行时用了哪个 120 节点，但两者 timing-switch-command 相同。

### 3. HS/LP 发送模式与 wait 字节
证据：
- qcom 描述头字节语义已由厂商源码确认：`dsi_panel.c:2679` `data[3]` 是 `msg.flags`，`:2682` `data[4]` 是 `post_wait_ms`。DT 中所有 compensation/timing-switch 包的 `post_wait_ms` 均为 0。**旧笔记把 `0x40` 当 wait 字节是误读：`0x40` 是 `MIPI_DSI_MSG_BATCH_COMMAND`，`0x20`（最后一包）是 `MIPI_DSI_MSG_CMD_DMA_SCHED`；不存在逐包延时。**
- DT 状态声明（`dsi-panel-AD296-P-3-A0020-common.dtsi:280,294`）：`timing-switch-command-state = "dsi_hs_mode"`，`timing-switch-compensation-command-state = "dsi_hs_sync2_mode"`；ADFR min-fps 命令均为 `dsi_hs_mode`（`dsc-cmd.dtsi:3323-3328` 等）。
- 厂商 `dsi_panel_tx_cmd_set()`（`dsi_panel.c:682-683,698-699`）只有 state == LP 才加 `MIPI_DSI_MSG_USE_LPM`；通用解析 `dsi_panel.c:2797-2799` 将 `dsi_hs_mode` 映射为 HS；`dsi_hs_sync2_mode` 由 `oplus_display_ops.panel_parse_cmd_sets_sub`（`dsi_panel.c:2806-2807`）处理，但该 oplus 源码不在本地 partial clone 中，精确 sync2 语义无法源码核实；不过其命名明确不是 LP。
- 主线 retained 切换在 `oneplus_aa601_prepare()` 中强制 `MIPI_DSI_MODE_LPM`（`aa601.c:2091`）；`drm_mipi_dsi.c:456-457` 将其转为 `MIPI_DSI_MSG_USE_LPM`；msm host `dsi_host.c:2455-2456` 对非 LPM 才会 `dsi_set_tx_power_mode(0)`（HS），因此当前 retained 切换实际走 LP，且每个包独立传输，未做 FIFO batch；末包也没有 `CMD_DMA_SCHED`/DMA schedule line 语义。
结论：**发送方式确有差异（厂商 HS + batch + 两次 kickoff；主线 LP 逐包），但离线无法证明改成 HS/批处理安全**（主线无 BATCH/CMD_DMA_SCHED 标志；改 mode 还牵涉 prepare 阶段 DSI host 状态）。保留为真机待验证项，不在 0022 改代码。

### 4. 抓取覆盖补充
- 原始抓取顺序 60→90→120→144→165 为顺序切换：`rate-165-dmesg.txt` 实际覆盖 **144→165**（已匹配 comp_165）。因此缺失的只是 **165→144** 方向；`compensation_144` 已与 DT 逐字节匹配（99/377 B），不再只是“推测去尾包”，但缺少运行时直接证据。
- 缺失：165→144、各档冷启动首次进入、各档手动 min_fps 写入序列、min_fps 低于目标/ADFR 动态降频、运行时实际选择的 120 timing 节点。
- `rate-60-dmesg.txt` 首次 60 抓取只有手动 min-fps-0 命令、无 timing-switch；60 Hz 切换证据用 `rate-60-from120`/`rate-60-from165`。

### 5. 对 patch 0022 的建议
- **代码逻辑无需改动，也没有“明确安全”的代码改动**：切换规则（源/目标涉及 165 即发目标 compensation，否则发目标 timing-switch；冷启动 prev=NULL；sysfs 调试覆盖；AA601/AC180 路径不变）与 DT/抓取证据一致。
- 唯一明显过时的是提交信息段落（`patches/0022-ad296-refresh-rate-rules.patch:29-31`）：它说数组带“extra trailing page-reset packet”且记录在 `notes/ad296-refresh-rate-impl.md`（文件不存在）。建议后续 rebase/重发时仅改文字为：
  `The compensation arrays match the vendor DT byte for byte, including the final page-reset packet that the vendor sends as a separate DMA-scheduled kickoff. The switch still appends adfr-min-fps-5 as before; both are left unchanged and recorded in notes/display.md Part 4 for a separate change.`
- 不要删除任何 compensation 数组尾部包；不要 offline 改 HS/LP 或移除 min-fps-5。

### 6. 建议的 notes/display.md 文本修订（本次因只读未落地）
1) Part 2 §4 风险 1：把“部分包带 0x40/0x20 wait 字节、未插入延时”改为“qcom 头第 4 字节是 msg.flags 不是 wait：0x40=BATCH_COMMAND，0x20=CMD_DMA_SCHED；所有包 post_wait_ms=0；厂商为 FIFO 批处理+末包 DMA 调度 kickoff，主线逐包发送，详见 Part 4”。
2) Part 2 §4 风险 2：补充“DT 明确 timing-switch=dsi_hs_mode、compensation=dsi_hs_sync2_mode（sync2 的 oplus 解析源码本地缺失）；主线 retained 仍为 LPM，差异见 Part 4”。
3) Part 3 §3“其他观察”：改为“timing-switch 为一次 kickoff（ctrl_flags=0x60, msg_flags=0x00，各包 flags=0x40 为 BATCH_COMMAND，末包 flags=0x00）；compensation 为两次 kickoff：先 101/98 包（同上），再单包 4 B FF 5A A5 00（flags=0x20 CMD_DMA_SCHED，ctrl_flags=0x160），对应 DT 注释 wait for te and blocking one frame 与 dma-schedule-line=1/window=10。compensation 完整序列为 102/99/102/99/99 包、385/377/385/377/377 B（sha 6023.../280a.../e4c5.../4303.../a99e...）；原解码只计首个 kickoff，故曾误报多一包。所有包 post_wait_ms=0，无 wait 字节。”
4) Part 3 §4.1：整段替换为“主线五个 compensation 数组与 DT 完全一致（含最后 flags=0x20 包），与完整运行时序列逐字节一致；不存在多余包、不要删除。compensation_144 与 DT 一致，但 165→144 无运行时抓取（144→165 由 rate-165 覆盖）。”
5) Part 3 §4.2 第 2 条：补充“抓取固定 min_fps=目标，timing-switch 自身写 index 0；手动 min_fps 写入触发 adfr-min-fps-0。主线追加 min-fps-5（1 Hz floor）有源码注释明确为有意设计；抓取未覆盖 min_fps<目标/ADFR，移除不具可验证安全性。”
6) Part 3 §4.3：改为“厂商 HS 批处理（0x40 BATCH_COMMAND，一次 FIFO kickoff）+ compensation 末包 0x20 CMD_DMA_SCHED 单独 kickoff（line 1/window 10）；DT 声明 timing-switch=dsi_hs_mode、compensation=dsi_hs_sync2_mode、adfr-min-fps=dsi_hs_mode；post_wait_ms 全 0。主线 retained 置 MIPI_DSI_MODE_LPM→USE_LPM→msm host 走 LP，逐包发送，无 BATCH/DMA 调度。旧笔记的‘wait 0x40/按 wait 延时’为误读；HS 改动需真机验证。”
7) Part 3 §5 建议 2：标为“不成立/撤销（DT 与完整运行时均含末包）”；建议 3 标为“不明确安全，保持现状，待真机/厂商 oplus_adfr 源码”；建议 4 更新为上述 flags/HS 结论；建议 6 更新为“165→144、冷启动、手动 min_fps、min_fps<目标/ADFR；以及运行时 120 节点选择”。
8) Part 4 §2：165→144 行改为“未抓取（按规则+DT 推导为 compensation_144，99/377 B 与 DT 一致）”；表下说明改为“144→165 已由 rate-165 抓取；仅 165→144 缺失；冷启动未抓取”。
9) Part 4 §3.1：标题与正文改为“compensation 末尾包是 DT 最后一包（flags=0x20 CMD_DMA_SCHED，单独 kickoff 做 wait for te/blocking one frame）；主线数组与 DT/完整运行时逐字节一致，无多余包；不要删除。差异在于主线缺少 batch/DMA scheduling，需真机评估。”
10) Part 4 §3.2：补充源码注释与抓取 min_fps=目标的限制；结论保持“未改动，需真机/源码确认”。
11) Part 4 §5.2：改为“post_wait_ms 全为 0，无 wait 延时差异；真实差异是 LP 逐包 vs 厂商 HS FIFO 批处理+末包 CMD_DMA_SCHED；未 offline 改动，需真机验证。”
12) Part 4 §5.3：改为“165→144、各档冷启动、各档手动 min_fps、min_fps<目标/ADFR；144→165 已抓取。”
13) Part 4 §4 验证记录：补充本次离线复核（DT vs 主线逐字节/包数/字节/sha；dmesg 完整 kickoff 组合 vs 主线 sha；未改文件故未重跑编译/checkpatch）。

### 7. 明确未能离线核实的项
- `dsi_hs_sync2_mode` 的 oplus 解析/发送精确语义（oplus 源码对象缺失）；
- 厂商 ADFR 状态机何时发送 min-fps-5（oplus_adfr 源码缺失；抓取只覆盖 min_fps=目标）；
- 165→144 运行时行为、各档冷启动、min_fps 低值/ADFR 动态降频；
- 主线改 HS/批处理/末包 DMA 调度后的面板实际行为；
- 运行时实际使用的 120 timing 节点（`sdc_fhd_120` vs `oplus_fhd_120`）。

### 8. 交付状态
只读调研完成；未产生仓库文件/提交，未运行设备，未 push。以上修订文本可直接由后续写手落到 `notes/display.md`（及可选提交信息修正）。

---

## 附录：刷新率命令逐包解码

> 以下为原 `notes/ad296-refresh-rate-commands.txt` 的逐包解码输出（仅命令字节与抓取标签文件名）。
> 注意：本附录只统计第一个 kickoff（compensation 为 98/101 包）；厂商完整 compensation 还包含紧随其后的第二个单包 4 B `04 FF 5A A5 00` kickoff（flags=0x20 CMD_DMA_SCHED），完整序列为 102/99/102/99/99 包（见 Part 3 §3、Part 4 §3.1 与 Part 5 §1）。原始抓取数据保留如下，未改写。

```text
rate-60-from120-dmesg.txt: qcom,mdss-dsi-timing-switch-command, packets=7, bytes=21, sha=996c4c62ca03fd4c
  FF 5A A5 00 | 60 00 | 7D 00 | FF 5A A5 2D | 83 01 00 | F2 01 | FF 5A A5 00
rate-90-dmesg.txt: qcom,mdss-dsi-timing-switch-command, packets=6, bytes=19, sha=6c19db716fea09db
  FF 5A A5 00 | 60 02 | 7D 00 | FF 5A A5 2D | 85 00 00 | FF 5A A5 00
rate-120-dmesg.txt: qcom,mdss-dsi-timing-switch-command, packets=7, bytes=21, sha=416192de537c664e
  FF 5A A5 00 | 60 00 | 7D 00 | FF 5A A5 2D | 83 00 00 | F2 00 | FF 5A A5 00
rate-144-dmesg.txt: qcom,mdss-dsi-timing-switch-command, packets=6, bytes=19, sha=b9ad02d089276dcf
  FF 5A A5 00 | 60 04 | 7D 01 | FF 5A A5 2D | 87 00 00 | FF 5A A5 00
rate-165-dmesg.txt: qcom,mdss-dsi-timing-switch-compensation-command, packets=98, bytes=373, sha=689d9d9a9e2155bc
  FF 5A A5 08 | 98 02 | FF 5A A5 4F | 80 01 | 81 06 | 88 78 | FF 5A A5 24 | C9 00 00 00 10 00 | FE 30 00 50 | CA 00 80 00 AC 00 | FE C7 01 1B | CB 01 4C 01 AC 02 | FE 00 02 B0 | CC 03 80 04 70 05 | FE 70 06 30 | CD 07 10 08 10 09 | FE 80 0A F0 | CE 0B A0 0C D0 0E | FE 10 0F F0 | FF 5A A5 4F | 8A 78 | FF 5A A5 00 | 60 06 | 7D 01 | FF 5A A5 24 | C9 00 00 00 10 00 | FE 30 00 50 | CA 00 80 00 B0 00 | FE D0 01 10 | CB 01 50 01 B0 02 | FE 10 02 B0 | CC 03 70 04 70 05 | FE 70 06 30 | CD 07 10 08 10 09 | FE 80 0A F0 | CE 0B A0 0C D0 0E | FE 10 0F F0 | FF 5A A5 53 | F0 01 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | FF 5A A5 63 | F1 20 20 20 20 20 | FE 00 00 00 00 00 | FE 00 00 00 00 00 | FE 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | F2 00 00 00 00 00 | FE 20 20 20 20 20 | FE 00 00 00 00 00 | FE 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | F3 00 00 00 00 00 | FE 00 00 00 00 00 | FE 00 00 00 00 00 | FE 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | F4 00 00 00 00 00 | FE F0 F0 F0 F0 F0 | FE 00 00 00 00 00 | FE 00 | FF 5A A5 53 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | F0 00 | FF 5A A5 08 | 98 A6 | FF 5A A5 00 | 00 00 | FF 5A A5 4F | 8B 78 | FF 5A A5 53 | A2 10 10 10 20 28 28 28 28 60 60 10 10 10 20 28 28 28 28 60 60 10 10 10 20 28 28 28 28 60 60 | FF 5A A5 00
rate-60-from165-dmesg.txt: qcom,mdss-dsi-timing-switch-compensation-command, packets=101, bytes=381, sha=f65175ba8c3589dd
  FF 5A A5 08 | 98 02 | FF 5A A5 4F | 80 01 | 81 06 | 88 78 | FF 5A A5 24 | C9 00 00 00 10 00 | FE 30 00 50 | CA 00 80 00 BA 00 | FE DE 01 18 | CB 01 52 01 D2 02 | FE 50 02 B0 | CC 03 70 04 70 05 | FE 70 06 30 | CD 07 10 08 10 09 | FE 80 0A F0 | CE 0B A0 0C D0 0E | FE 10 0F F0 | FF 5A A5 4F | 8A 78 | FF 5A A5 00 | 60 00 | 7D 00 | FF 5A A5 2D | 83 01 | F2 01 | FF 5A A5 24 | C9 00 00 00 10 00 | FE 30 00 50 | CA 00 80 00 B0 00 | FE D0 01 10 | CB 01 50 01 B0 02 | FE 10 02 B0 | CC 03 70 04 70 05 | FE 70 06 30 | CD 07 10 08 10 09 | FE 80 0A F0 | CE 0B A0 0C D0 0E | FE 10 0F F0 | FF 5A A5 53 | F0 01 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | FF 5A A5 63 | F1 20 20 20 20 20 | FE 00 00 00 00 00 | FE 00 00 00 00 00 | FE 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | F2 00 00 00 00 00 | FE 00 00 00 00 00 | FE 00 00 00 00 00 | FE 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | F3 00 00 00 00 00 | FE 20 20 20 20 20 | FE 00 00 00 00 00 | FE 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | F4 00 00 00 00 00 | FE F0 F0 F0 F0 F0 | FE 00 00 00 00 00 | FE 00 | FF 5A A5 53 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | F0 00 | FF 5A A5 08 | 98 A6 | FF 5A A5 00 | 00 00 | FF 5A A5 4F | 8B 78 | FF 5A A5 53 | A2 10 10 10 20 28 28 28 28 60 60 10 10 10 20 28 28 28 28 60 60 10 10 10 20 28 28 28 28 60 60 | FF 5A A5 00
trans-165-to-120-dmesg.txt: qcom,mdss-dsi-timing-switch-compensation-command, packets=101, bytes=381, sha=13e4913d860d5050
  FF 5A A5 08 | 98 02 | FF 5A A5 4F | 80 01 | 81 06 | 88 78 | FF 5A A5 24 | C9 00 00 00 10 00 | FE 30 00 50 | CA 00 80 00 BA 00 | FE DE 01 18 | CB 01 52 01 D2 02 | FE 50 02 B0 | CC 03 70 04 70 05 | FE 70 06 30 | CD 07 10 08 10 09 | FE 80 0A F0 | CE 0B A0 0C D0 0E | FE 10 0F F0 | FF 5A A5 4F | 8A 78 | FF 5A A5 00 | 60 00 | 7D 00 | FF 5A A5 2D | 83 00 | F2 00 | FF 5A A5 24 | C9 00 00 00 10 00 | FE 30 00 50 | CA 00 80 00 B0 00 | FE D0 01 10 | CB 01 50 01 B0 02 | FE 10 02 B0 | CC 03 70 04 70 05 | FE 70 06 30 | CD 07 10 08 10 09 | FE 80 0A F0 | CE 0B A0 0C D0 0E | FE 10 0F F0 | FF 5A A5 53 | F0 01 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | FF 5A A5 63 | F1 20 20 20 20 20 | FE 00 00 00 00 00 | FE 00 00 00 00 00 | FE 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | F2 00 00 00 00 00 | FE 00 00 00 00 00 | FE 00 00 00 00 00 | FE 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | F3 00 00 00 00 00 | FE 20 20 20 20 20 | FE 00 00 00 00 00 | FE 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | F4 00 00 00 00 00 | FE F0 F0 F0 F0 F0 | FE 00 00 00 00 00 | FE 00 | FF 5A A5 53 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | F0 00 | FF 5A A5 08 | 98 A6 | FF 5A A5 00 | 00 00 | FF 5A A5 4F | 8B 78 | FF 5A A5 53 | A2 10 10 10 20 28 28 28 28 60 60 10 10 10 20 28 28 28 28 60 60 10 10 10 20 28 28 28 28 60 60 | FF 5A A5 00
trans-165-to-90-dmesg.txt: qcom,mdss-dsi-timing-switch-compensation-command, packets=98, bytes=373, sha=bb7b2e31029890b9
  FF 5A A5 08 | 98 02 | FF 5A A5 4F | 80 01 | 81 06 | 88 78 | FF 5A A5 24 | C9 00 00 00 10 00 | FE 30 00 50 | CA 00 80 00 BA 00 | FE DE 01 18 | CB 01 52 01 D2 02 | FE 50 02 B0 | CC 03 70 04 70 05 | FE 70 06 30 | CD 07 10 08 10 09 | FE 80 0A F0 | CE 0B A0 0C D0 0E | FE 10 0F F0 | FF 5A A5 4F | 8A 78 | FF 5A A5 00 | 60 02 | 7D 00 | FF 5A A5 24 | C9 00 00 00 10 00 | FE 30 00 50 | CA 00 80 00 B0 00 | FE D0 01 10 | CB 01 50 01 B0 02 | FE 10 02 B0 | CC 03 70 04 70 05 | FE 70 06 30 | CD 07 10 08 10 09 | FE 80 0A F0 | CE 0B A0 0C D0 0E | FE 10 0F F0 | FF 5A A5 53 | F0 01 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | FF 5A A5 63 | F1 20 20 20 20 20 | FE 00 00 00 00 00 | FE 00 00 00 00 00 | FE 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | F2 00 00 00 00 00 | FE 00 00 00 00 00 | FE 00 00 00 00 00 | FE 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | F3 00 00 00 00 00 | FE 20 20 20 20 20 | FE 00 00 00 00 00 | FE 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | F4 00 00 00 00 00 | FE F0 F0 F0 F0 F0 | FE 00 00 00 00 00 | FE 00 | FF 5A A5 53 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | F0 00 | FF 5A A5 08 | 98 A6 | FF 5A A5 00 | 00 00 | FF 5A A5 4F | 8B 78 | FF 5A A5 53 | A2 10 10 10 20 28 28 28 28 60 60 10 10 10 20 28 28 28 28 60 60 10 10 10 20 28 28 28 28 60 60 | FF 5A A5 00
trans-144-to-120-dmesg.txt: qcom,mdss-dsi-timing-switch-command, packets=7, bytes=21, sha=416192de537c664e
  FF 5A A5 00 | 60 00 | 7D 00 | FF 5A A5 2D | 83 00 00 | F2 00 | FF 5A A5 00
trans-144-to-60-dmesg.txt: qcom,mdss-dsi-timing-switch-command, packets=7, bytes=21, sha=996c4c62ca03fd4c
  FF 5A A5 00 | 60 00 | 7D 00 | FF 5A A5 2D | 83 01 00 | F2 01 | FF 5A A5 00
trans-120-to-165-dmesg.txt: qcom,mdss-dsi-timing-switch-compensation-command, packets=98, bytes=373, sha=689d9d9a9e2155bc
  FF 5A A5 08 | 98 02 | FF 5A A5 4F | 80 01 | 81 06 | 88 78 | FF 5A A5 24 | C9 00 00 00 10 00 | FE 30 00 50 | CA 00 80 00 AC 00 | FE C7 01 1B | CB 01 4C 01 AC 02 | FE 00 02 B0 | CC 03 80 04 70 05 | FE 70 06 30 | CD 07 10 08 10 09 | FE 80 0A F0 | CE 0B A0 0C D0 0E | FE 10 0F F0 | FF 5A A5 4F | 8A 78 | FF 5A A5 00 | 60 06 | 7D 01 | FF 5A A5 24 | C9 00 00 00 10 00 | FE 30 00 50 | CA 00 80 00 B0 00 | FE D0 01 10 | CB 01 50 01 B0 02 | FE 10 02 B0 | CC 03 70 04 70 05 | FE 70 06 30 | CD 07 10 08 10 09 | FE 80 0A F0 | CE 0B A0 0C D0 0E | FE 10 0F F0 | FF 5A A5 53 | F0 01 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | FF 5A A5 63 | F1 20 20 20 20 20 | FE 00 00 00 00 00 | FE 00 00 00 00 00 | FE 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | F2 00 00 00 00 00 | FE 20 20 20 20 20 | FE 00 00 00 00 00 | FE 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | F3 00 00 00 00 00 | FE 00 00 00 00 00 | FE 00 00 00 00 00 | FE 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | F4 00 00 00 00 00 | FE F0 F0 F0 F0 F0 | FE 00 00 00 00 00 | FE 00 | FF 5A A5 53 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | F0 00 | FF 5A A5 08 | 98 A6 | FF 5A A5 00 | 00 00 | FF 5A A5 4F | 8B 78 | FF 5A A5 53 | A2 10 10 10 20 28 28 28 28 60 60 10 10 10 20 28 28 28 28 60 60 10 10 10 20 28 28 28 28 60 60 | FF 5A A5 00
trans-120-to-144-dmesg.txt: qcom,mdss-dsi-timing-switch-command, packets=6, bytes=19, sha=b9ad02d089276dcf
  FF 5A A5 00 | 60 04 | 7D 01 | FF 5A A5 2D | 87 00 00 | FF 5A A5 00
trans-90-to-165-dmesg.txt: qcom,mdss-dsi-timing-switch-compensation-command, packets=98, bytes=373, sha=689d9d9a9e2155bc
  FF 5A A5 08 | 98 02 | FF 5A A5 4F | 80 01 | 81 06 | 88 78 | FF 5A A5 24 | C9 00 00 00 10 00 | FE 30 00 50 | CA 00 80 00 AC 00 | FE C7 01 1B | CB 01 4C 01 AC 02 | FE 00 02 B0 | CC 03 80 04 70 05 | FE 70 06 30 | CD 07 10 08 10 09 | FE 80 0A F0 | CE 0B A0 0C D0 0E | FE 10 0F F0 | FF 5A A5 4F | 8A 78 | FF 5A A5 00 | 60 06 | 7D 01 | FF 5A A5 24 | C9 00 00 00 10 00 | FE 30 00 50 | CA 00 80 00 B0 00 | FE D0 01 10 | CB 01 50 01 B0 02 | FE 10 02 B0 | CC 03 70 04 70 05 | FE 70 06 30 | CD 07 10 08 10 09 | FE 80 0A F0 | CE 0B A0 0C D0 0E | FE 10 0F F0 | FF 5A A5 53 | F0 01 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | FF 5A A5 63 | F1 20 20 20 20 20 | FE 00 00 00 00 00 | FE 00 00 00 00 00 | FE 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | F2 00 00 00 00 00 | FE 20 20 20 20 20 | FE 00 00 00 00 00 | FE 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | F3 00 00 00 00 00 | FE 00 00 00 00 00 | FE 00 00 00 00 00 | FE 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | F4 00 00 00 00 00 | FE F0 F0 F0 F0 F0 | FE 00 00 00 00 00 | FE 00 | FF 5A A5 53 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | F0 00 | FF 5A A5 08 | 98 A6 | FF 5A A5 00 | 00 00 | FF 5A A5 4F | 8B 78 | FF 5A A5 53 | A2 10 10 10 20 28 28 28 28 60 60 10 10 10 20 28 28 28 28 60 60 10 10 10 20 28 28 28 28 60 60 | FF 5A A5 00
trans-60-to-165-dmesg.txt: qcom,mdss-dsi-timing-switch-compensation-command, packets=98, bytes=373, sha=689d9d9a9e2155bc
  FF 5A A5 08 | 98 02 | FF 5A A5 4F | 80 01 | 81 06 | 88 78 | FF 5A A5 24 | C9 00 00 00 10 00 | FE 30 00 50 | CA 00 80 00 AC 00 | FE C7 01 1B | CB 01 4C 01 AC 02 | FE 00 02 B0 | CC 03 80 04 70 05 | FE 70 06 30 | CD 07 10 08 10 09 | FE 80 0A F0 | CE 0B A0 0C D0 0E | FE 10 0F F0 | FF 5A A5 4F | 8A 78 | FF 5A A5 00 | 60 06 | 7D 01 | FF 5A A5 24 | C9 00 00 00 10 00 | FE 30 00 50 | CA 00 80 00 B0 00 | FE D0 01 10 | CB 01 50 01 B0 02 | FE 10 02 B0 | CC 03 70 04 70 05 | FE 70 06 30 | CD 07 10 08 10 09 | FE 80 0A F0 | CE 0B A0 0C D0 0E | FE 10 0F F0 | FF 5A A5 53 | F0 01 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | FF 5A A5 63 | F1 20 20 20 20 20 | FE 00 00 00 00 00 | FE 00 00 00 00 00 | FE 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | F2 00 00 00 00 00 | FE 20 20 20 20 20 | FE 00 00 00 00 00 | FE 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | F3 00 00 00 00 00 | FE 00 00 00 00 00 | FE 00 00 00 00 00 | FE 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | F4 00 00 00 00 00 | FE F0 F0 F0 F0 F0 | FE 00 00 00 00 00 | FE 00 | FF 5A A5 53 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | 00 00 | F0 00 | FF 5A A5 08 | 98 A6 | FF 5A A5 00 | 00 00 | FF 5A A5 4F | 8B 78 | FF 5A A5 53 | A2 10 10 10 20 28 28 28 28 60 60 10 10 10 20 28 28 28 28 60 60 10 10 10 20 28 28 28 28 60 60 | FF 5A A5 00
trans-120-to-90-dmesg.txt: qcom,mdss-dsi-timing-switch-command, packets=6, bytes=19, sha=6c19db716fea09db
  FF 5A A5 00 | 60 02 | 7D 00 | FF 5A A5 2D | 85 00 00 | FF 5A A5 00
trans-90-to-60-dmesg.txt: qcom,mdss-dsi-timing-switch-command, packets=7, bytes=21, sha=996c4c62ca03fd4c
  FF 5A A5 00 | 60 00 | 7D 00 | FF 5A A5 2D | 83 01 00 | F2 01 | FF 5A A5 00
```

---
