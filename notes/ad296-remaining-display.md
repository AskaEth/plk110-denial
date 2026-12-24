# AD296 剩余显示特性移植说明

日期：2026-12-24

对应补丁：`patches/0006-ad296-remaining-display.patch`（基于 `linux-perpetua` 分支 `plk110`，HEAD `b911d92f5`，即已包含 `0002` / `0004` / `0005`）。

## 1. 范围与输入

只读检查了原厂 `AD296_P_3_A0020.dts` 的全部 5 个 timing 节点（`timing@sdc_fhd_120`、`90`、`60`、`144`、`165`），重点覆盖：

- 各 timing 的 `qcom,mdss-dsi-timing-switch-command` 与 `qcom,mdss-dsi-timing-switch-compensation-command`
- `qcom,mdss-dsi-adfr-min-fps-0..5-command` 及 `hpwm-` / `bigdc-` 变体、各 timing 的 `oplus,adfr-min-fps-mapping-table`
- `qcom,mdss-dsi-loading-effect-1/2/3/4/off-command` 与 `qcom,mdss-dsi-uir-on/off-loading-effect-1/2/3-command`
- `oplus,pwm-switch-config`、`oplus,pwm-switch-mode1/2-states-info`、`oplus,pwm-mode2-cmd-switch-map` 及 `qcom,mdss-dsi-pwm-switch-*` / `timming-switch-pwm-mode2` / `aod-on/off-pwm-mode2-command`

补丁只修改 `drivers/gpu/drm/panel/panel-oneplus-infiniti-aa601.c`，不修改共享内核源码树，不包含固件、设备数据、token 或本地环境路径。所有新增写命令路径都以 `ctx->model == ONEPLUS_PANEL_AD296` 或 sysfs `-EOPNOTSUPP` 保护；AA601 的初始化与刷新率路径保持原样。

## 2. DTBO 映射

### 2.1 刷新率切换（timing-switch + adfr-min-fps-5）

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

### 2.2 timing-switch-compensation

- 为 60/90/120/144/165 五个 timing 各保存一份精确的 `qcom,mdss-dsi-timing-switch-compensation-command` 序列（分别 102/99/102/99/99 包）。
- 新增仅 AD296 的 sysfs `timing_switch_compensation`（`0`/`1`）：
  - 写 `1`：要求面板已 prepare 且不在 low-power，发送当前速率对应的 compensation 序列，并置位；之后 AD296 的 retained 速率切换改用 compensation 序列（后接 `adfr-min-fps-5`）。
  - 写 `0`：只清除驱动状态；DTBO 没有反向命令。
- 默认不自动启用（保持 0002/0004 的普通 timing-switch 行为）。原因是 90/144/165 的 compensation 序列只写页 00 的 `0x60`/`0x7d` 与页 24 表，不像 120/60 那样同时重写页 2d 的速率寄存器（`83`/`f2`），它与 `timing-switch-command` 在原厂驱动中是替代还是串联发送，需要真机确认；因此先作为显式控制开放，不自动代入。

### 2.3 adfr-min-fps / bigdc / hpwm

- 60/90/120 Hz 提供 `qcom,mdss-dsi-adfr-min-fps-0..5-command`；144/165 Hz 无这些属性。映射表分别为 120 Hz `<0x78 0x3c 0x1e 0x14 0x0a 0x01>`、90 Hz `<0x5a 0x2d 0x1e 0x0f 0x0a 0x01>`、60 Hz `<0x3c 0x28 0x1e 0x14 0x0a 0x01>`。
- `adfr-min-fps-0..4-command` 结构一致：页 2d 写 `(reg, val, 0x00)` 再回到页 00；其中 `reg/val` 为：
  - 120 Hz：`0x83` 配 `{0x00, 0x01, 0x03, 0x05, 0x0b}`
  - 60 Hz：`0x83` 配 `{0x01, 0x02, 0x03, 0x05, 0x0b}`
  - 90 Hz：`0x85` 配 `{0x00, 0x01, 0x02, 0x05, 0x08}`
  补丁用这两个寄存器/数值按原包长构造逐包命令（已核对 5 个索引的包流均与 DTBO 一致），`adfr-min-fps-5` 使用精确表。
- 新增仅 AD296 的 sysfs `adfr_min_fps`（`0..5`）：按当前 `ctx->rate_sent` 发送对应 timing 的 min-fps 命令；144/165 Hz 返回 `-EINVAL`。
- `hpwm-adfr-min-fps-*` 在 120/60/90 Hz 上经逐字节比对与 normal 变体完全相同（6 个索引全部相同），未单独提供控制。
- `bigdc-adfr-min-fps-0..4` 仅把页 2d 寄存器换成 `0x84`（120/60 Hz）或 `0x86`（90 Hz），索引 5 的附加写操作与 normal 相同；它属于 big-DC/PWM 状态，不能脱离厂商 DC/PWM 状态机安全切换，本补丁未接入。

### 2.4 loading-effect 与 UIR loading-effect

- `loading-effect-1-command` 与 `loading-effect-2-command` 在 DTBO 中完全相同（9 包 / 62 B）；`loading-effect-off-command` 仅页 1f `c3` 表不同；`loading-effect-3/4-command` 为空属性（无数据）。`loading-effect-*` 在各 timing 节点完全相同，均以页 00 复位结束。
- `uir-on-loading-effect-1/2/3-command` 三者在页 1f `c3` 表不同；`uir-off-loading-effect-1` 与 `2` 完全相同，`uir-off-loading-effect-3` 的 `c3` 表不同；`uir-loading-effect-1/2/3-command` 为空属性（无数据）。各 timing 节点相同。
- 新增仅 AD296 的 sysfs：
  - `loading_effect`：`none` / `off` / `1` / `2`；`off`/`1`/`2` 发送精确表，`none` 只清状态。初始值 `none`。
  - `uir_loading_effect`：`none` / `on-1` / `on-2` / `on-3` / `off-1` / `off-2` / `off-3`；初始值 `none`。
- 原厂 UIR 序列以页 1f 结尾，没有页复位；驱动发送完 UIR 序列后额外追加一包 `ff 5a a5 00` 回到页 00，避免后续亮度/页 00 命令错页（这是相对 DTBO 的有意补充，说明见风险）。

### 2.5 PWM mode1 / mode2（仅记录，未接入）

DTBO 中相关属性：

- `oplus,pwm-switch-config = <0x6000067>`；`oplus,pwm-switch-mode1-states-info = <0x02 0x48a 0x00>`；`oplus,pwm-switch-mode2-states-info = <0x00>`；`oplus,dsi-dc-backlight-threshold = <0x7a8>`。
- `oplus,pwm-mode2-cmd-switch-map` 把 `lp1-command` 映射到 `aod-on-pwm-mode2-command`、把 `nolp-command` 映射到 `aod-off-pwm-mode2-command`、把 `timing-switch-command` 映射到 `timming-switch-pwm-mode2-command`。
- `qcom,mdss-dsi-pwm-switch-mode1/2-command`、`qcom,mdss-dsi-pwm-switch-mode2-panel-on-command` 在 120/60 Hz 相同、90 Hz 不同；144/165 Hz 为空。`qcom,mdss-dsi-timming-switch-pwm-mode2-command` 120/60/90 Hz 各有不同（90 Hz 写页 2d `0x86`）。

这些命令与厂商亮度/DC 调光状态机、亮度阈值、AOD 与 timing-switch 联动强耦合，单独发送无法保证状态一致；本补丁不接入，也不自动进入 PWM mode2。

### 2.6 sysfs 控制汇总（仅 AD296）

| 属性 | 取值 | 行为 |
| --- | --- | --- |
| `loading_effect` | `none` / `off` / `1` / `2` | 发送精确 loading-effect-off/1/2 序列；`none` 仅清驱动状态 |
| `uir_loading_effect` | `none` / `on-1` / `on-2` / `on-3` / `off-1` / `off-2` / `off-3` | 发送精确 UIR 序列并在末尾回到页 00；`none` 仅清驱动状态 |
| `timing_switch_compensation` | `0` / `1` | `1` 发送当前速率 compensation 序列并启用后续 AD296 速率切换使用 compensation；`0` 仅清状态 |
| `adfr_min_fps` | `0..5` | 发送当前速率（60/90/120 Hz）对应 min-fps 命令；144/165 Hz 返回 `-EINVAL` |

- 所有属性在 AA601 上返回 `-EOPNOTSUPP`。
- 发送类写入要求 `panel.prepared && !low_power`，否则返回 `-EINVAL`；`none` / `0`（清除状态）在 AD296 上即使未 prepare / low-power 也允许。
- `oneplus_aa601_power_off()` 会将上述状态复位（loading/uir=`none`、compensation=`false`、adfr_min_fps=`5`）；`probe()` 初始化默认值。

## 3. 验证记录

- 使用与现有 `build-infiniti` 相同的 clang 参数（含 `-Wunused-const-variable`、`-Werror=...`）编译修改后的 `drivers/gpu/drm/panel/panel-oneplus-infiniti-aa601.c`（临时副本，`build-infiniti` 目录中的 `.cmd` 参数，输出到临时对象文件）：退出码 0，无警告。
- 20 张新增命令表 / 21 组映射逐包解码校验：从 DTBO（`[]` 与 `<>` 两种写法，按 7 字节 qcom 包头解析）提取 payload 流，与驱动数组的“长度字节 + payload”流逐字节比较，全部一致；`adfr-min-fps-0..4` 的 15 组寄存器/数值映射也逐组核对一致。
- 补丁在 `linux-perpetua` 分支 `plk110`（HEAD `b911d92f5`）上执行 `git apply --check` 通过。
- `scripts/checkpatch.pl --no-tree --terse`：0 errors / 0 warnings（`Signed-off-by` 已包含）。
- 以上均为静态验证；尚未在真机验证刷新率切换、compensation、loading-effect、UIR 或 ADFR 行为。

## 4. 剩余风险与未接入项

1. **compensation 语义未确认**：`timing-switch-compensation-command` 默认不启用；90/144/165 的 compensation 序列没有重写页 2d 速率寄存器（`0x85`/`0x87`/`0x89`），可能与 `timing-switch-command` 需要串联发送；启用后若显示异常应优先回退该项。另外 compensation 序列中部分包带 `0x40`/`0x20` wait 字节，驱动沿用现有 helper 连续发送、未插入延时，也与 0004 的既有风险一致。
2. **HS/LP 状态**：DTBO 中 timing-switch 的 state 为 `dsi_hs_mode`，compensation 为 `dsi_hs_sync2_mode`；当前 retained 速率切换沿用驱动原有做法在 `MIPI_DSI_MODE_LPM` 下发送，AD296 真机可能需要改为 HS 或调整时序。
3. **165 Hz timing-switch 缺失**：AD296 的 165 Hz timing 节点没有 `timing-switch-command`，现回退到 AA601 rate 命令（写 `89 00 00`）；该 timing 虽有 compensation 序列，但未验证，若出现无法切到 165 Hz 需真机排查。
4. **UIR 末尾页复位为驱动补充**：原厂 UIR 序列结束在页 1f 且无 `ff 5a a5 00`；驱动追加了页复位。若原厂驱动实际上在后续命令前另有切页状态机，需要回归等效性。
5. **loading/UIR 状态机未实现**：原厂 `loading-effect` / UIR 由亮度、颜色模式、加载状态与亮度/DC 状态机自动切换；本补丁只提供手动 sysfs 触发，不会自动跟随。`loading-effect-1/2` 在 DTBO 中数据相同，`loading-effect-3/4` 与 `uir-loading-effect-*` 为空属性，均不能凭空补序列。
6. **ADFR 动态切换与 bigdc/hpwm**：`adfr_min_fps` 仅手动设置，原厂会根据内容/亮度动态选择 min-fps；运行中改 min-fps 可能造成短暂帧率/画面反馈。`hpwm` 与 normal 数据相同，未单独暴露；`bigdc` 写不同页 2d 寄存器（`0x84`/`0x86`），需 big-DC/亮度状态机配合，未接入。
7. **PWM mode1/mode2 未接入**：如 2.5 所述，需要厂商亮度/DC 调光状态机与阈值策略（`oplus,pwm-switch-mode1-states-info`、DC 阈值等），不能仅靠 sysfs 切换。
8. **gamma 仍为占位**：`0004` 中的 gamma 序列为 DTBO 全零占位，本次未改动；在获得真实校准数据前不要启用。
9. **AA601 回归**：所有新增路径均以 `ctx->model == ONEPLUS_PANEL_AD296` 或 `-EOPNOTSUPP` 隔离；但 `power_off()`、`probe()`、`prepare()` 新增了 AD296 字段/分支处理，仍建议在 AA601 真机回归一次。
