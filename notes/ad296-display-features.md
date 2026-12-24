# AD296 面板显示特性移植说明

日期：2026-12-24

对应补丁：`patches/0004-ad296-display-features.patch`（基于 `linux-perpetua` 分支 `plk110`，HEAD `d77f54d5d`，即已包含 `0002` AD296 面板核心初始化补丁）。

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
