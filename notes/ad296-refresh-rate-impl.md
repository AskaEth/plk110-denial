# AD296 刷新率切换规则实现（0022）

日期：2026-12-25

依据：`notes/ad296-refresh-rate-capture.md` 的 Android 原厂抓取结论。补丁 `patches/0022-ad296-refresh-rate-rules.patch` 基于 `linux-perpetua` 分支 `plk110` 提交 `3b0553505`，只改 `drivers/gpu/drm/panel/panel-oneplus-infiniti-aa601.c`，未改命令表数据。

## 1. 改动内容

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

## 2. 切换选择对照

| 切换 | 改动前（默认标志 0） | 改动后（默认标志 0） |
| --- | --- | --- |
| 60/90/120/144 之间 | 目标 timing-switch | 目标 timing-switch（相同） |
| 60/90/120/144 → 165 | AA601 rate 命令回退 | `compensation_165` |
| 165 → 60/90/120 | 目标 timing-switch | 目标 compensation（60/90/120） |
| 165 → 144 | 目标 timing-switch | `compensation_144`（未抓取，按规则推导） |
| 冷启动 120 | `timing_switch_120` | `timing_switch_120`（相同） |
| 冷启动 165 | AA601 rate 命令回退 | `compensation_165` |

165↔144 两个方向在抓取中缺失；按“任一侧为 165 Hz 用目标 compensation”规则实现，需真机确认。

## 3. 未改动项评估与建议

### 3.1 compensation 数组末尾多余的 `04 FF 5A A5 00`

- 厂商运行时下发的 compensation 序列末尾本身已有一包 `FF 5A A5 00` 页复位；当前驱动 `compensation_60/90/120/144/165_cmds` 都多出最后一包 `04 FF 5A A5 00`（4 字节，包数 +1、payload 字节 +4）。
- 本次**未改动**：任务要求仅在“明确安全/正确”时改动，且 `compensation_144` 缺少 165→144 厂商抓取；另外改动后需要重新核对数组长度与逐包流。
- 建议：作为独立补丁删除五个 compensation 数组末尾的额外包，并同步更新数组字节。风险较低（重复页复位通常幂等），但应先跑真机切换回归，尤其是进入/离开 165 Hz 的各方向，并在补抓 165→144 后确认 `compensation_144`。

### 3.2 每次切换后无条件追加 `adfr-min-fps-5`

- 厂商抓取中正常速率切换均未出现 `adfr-min-fps-*` 命令；驱动当前在 60/90/120 Hz 目标切换后都会发送对应 `adfr-min-fps-5` 序列并把 `ctx->adfr_min_fps` 重置为 `5`（144/165 目标无此序列）。
- 本次**未改动**：该序列会写入页 2d 的 `0x97`/`0xb1`/`0xa1`/`0xb2`/`0xbb` 等 ADFR 寄存器，移除可能改变 60/90/120 Hz 下的 ADFR 最低帧率行为；抓取未覆盖长时间 ADFR 动态降频，无法离线判定移除后显示是否等效。
- 建议：保持现状（避免引入未验证的 ADFR 行为变化），后续在真机上通过 `adfr_min_fps` sysfs 与 `dsi_log_switch` 对比开启/关闭该追加序列的实际面板状态，再决定是否移除。

## 4. 验证记录

- 在 WSL 中的临时内核源码与构建目录副本（未修改共享树）上：
  - 单对象编译 `make -C <tmp-src> ARCH=arm64 LLVM=1 O=<tmp-build> drivers/gpu/drm/panel/panel-oneplus-infiniti-aa601.o`：退出码 0，无警告；确认对象文件时间晚于修改后的源文件。
  - `scripts/checkpatch.pl --no-tree` 检查生成的 0022 补丁：`total: 0 errors, 0 warnings, 67 lines checked`。
  - 在共享 `linux-perpetua` 树（当前 HEAD `3b0553505`）上执行 `git apply --check` 通过（只读检查，未修改共享树）。
- 补丁由临时副本中的完整提交经 `git format-patch` 生成，含 `Signed-off-by: AskaEth <i@yeij.top>`。

## 5. 剩余风险与后续

1. **真机未验证**：所有结论基于原厂 Android 抓取与离线编译；AD296 在主线内核上的实际切换、进入 165 Hz 与离开 165 Hz 的显示效果需真机回归。
2. **发送模式/等待字节**：retained 切换仍在 `MIPI_DSI_MODE_LPM` 下逐包连续发送，未按原厂 kickoff 的 wait 字节插入延时；该问题与本次规则改动无关，沿用既有实现，仍需结合厂商源码或真机确认 HS/LP 与延时语义。
3. **缺失抓取**：165↔144 两个方向、各档冷启动首次进入、手动 `min_fps` 写入在各档的 ADFR 命令序列仍缺失。
4. **sysfs 语义**：`timing_switch_compensation` 由“开关 compensation 的唯一入口”变为“强制所有切换走 compensation 的调试覆盖”；默认值下行为改由厂商规则主导。文档 `notes/ad296-remaining-display.md` 中关于该属性的旧描述已被本改动取代，但不在本任务修改范围内，后续应同步更新。
