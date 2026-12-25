# AD296 刷新率切换抓取参考（Android 原厂内核）

日期：2026-12-25

本文档整理自 Android 侧原厂 vendor 内核的只读抓取结果，作为主线 AD296 驱动（`patches/0006-ad296-remaining-display.patch`）的对照参考。抓取过程只观察、不改内核；本任务只落地参考文档，未修改任何驱动代码。

逐包解码结果见同目录 `ad296-refresh-rate-commands.txt`（仅命令字节与抓取标签文件名）。原始 dmesg、ftrace、`readonly-sysfs.txt` 等未纳入仓库：其中含面板序列号 / BTB SN 等设备标识及本机路径。

## 1. 环境与抓取方法

- 设备/系统：PLK110，crDroid 13.1（Android 13），运行原厂 vendor 内核（非主线内核）。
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

## 2. 实测刷新率

取自 `sde_evtlog` 中 `sde_encoder_vblank_callback` 相邻事件间隔中位数：

| 目标模式 | 帧间隔中位数 | 实测刷新率 |
| --- | --- | --- |
| 60 Hz | 16.626 ms | 60.15 Hz |
| 90 Hz | 11.089 ms | 90.18 Hz |
| 120 Hz | 8.317 ms | 120.24 Hz |
| 144 Hz | 6.916 ms | 144.59 Hz |
| 165 Hz | 6.041 ms | 165.54 Hz |

5 档均可通过上述 settings 成功切换，`mActiveModeId` 与 `mActiveSfDisplayMode` 同步变化。165 Hz 下 `min_fps` 写入后 ADFR 日志显示 `sa_min_fps:165`。

## 3. 厂商切换命令规律

观察到的切换（标签文件名见 `ad296-refresh-rate-commands.txt`）覆盖：120→60、60→90、90→120、120→144、144→165、120→90、90→60、144→120、144→60、60/90/120→165、165→90、165→120、165→60。未抓取 165↔144。

规则：

1. **源和目标都不涉及 165 Hz**：发送**目标 timing** 的 `qcom,mdss-dsi-timing-switch-command`，与来源无关。
2. **进入 165 Hz（60/90/120/144 → 165）**：发送 **165 timing** 的 `qcom,mdss-dsi-timing-switch-compensation-command`，与来源无关。
3. **离开 165 Hz（165 → 60/90/120）**：发送**目标 timing** 的 `qcom,mdss-dsi-timing-switch-compensation-command`。
4. 归纳：**只要源或目标任一侧是 165 Hz，就使用目标 timing 的 compensation 序列；其余情况使用目标 timing 的普通 timing-switch 序列。** 165 Hz timing 没有普通 `timing-switch-command`。

### 解码命令表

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

- 上述序列均为一次 `kickoff`：`ctrl_flags=0x60, msg_flags=0x00`；各包 qcom 描述头中的 wait 字节为 `0x40`，最后一包 wait 为 `0x00`（timing-switch 与 compensation 一致）。
- compensation 序列末尾本身已带一包 `FF 5A A5 00`（回到页 00）。
- 普通刷新率切换日志中**没有**额外发送 `qcom,mdss-dsi-adfr-min-fps-*` 命令；本次只在手动写 `/sys/kernel/oplus_display/min_fps`（首次 60 Hz 抓取）时看到 `qcom,mdss-dsi-adfr-min-fps-0-command`（3 包：页 2d `83 01 00` 后回页 00）。

## 4. 与主线 AD296 驱动对照

对照对象：`patches/0006-ad296-remaining-display.patch` 中 `oneplus_ad296_timing_switch_*` / `oneplus_ad296_compensation_*` 数组、`oneplus_ad296_rate_multi()` 及 `timing_switch_compensation` sysfs。

### 4.1 命令序列

- `timing_switch_60/90/120/144_cmds`：包数（7/6/7/6）、payload 字节（21/19/21/19）与 sha 均与厂商运行时**完全一致**。
- `compensation_60/90/120/165_cmds`：去掉驱动程序数组末尾追加的那一包 `04 FF 5A A5 00` 后，包数、payload 字节与 sha 与厂商运行时**逐字节一致**；也就是说主线数组比厂商实际发送多一个尾部 `FF 5A A5 00` 页复位包（厂商序列自身末尾已经有一包 `FF 5A A5 00`）。

| 驱动数组 | 驱动包数/字节 | 厂商实测包数/字节 | 差异 |
| --- | --- | --- | --- |
| `compensation_60_cmds` | 102 / 385 | 101 / 381 | 多 1 包 `04 FF 5A A5 00`（4 B） |
| `compensation_90_cmds` | 99 / 377 | 98 / 373 | 同上 |
| `compensation_120_cmds` | 102 / 385 | 101 / 381 | 同上 |
| `compensation_144_cmds` | 99 / 377 | 未抓取 | 无厂商运行时对照（未抓 165→144） |
| `compensation_165_cmds` | 99 / 377 | 98 / 373 | 多 1 包 `04 FF 5A A5 00`（4 B） |

- 主线 `compensation_144_cmds` 同样以额外 `FF 5A A5 00` 结尾，推测应与其他 compensation 数组一致地去掉最后一包，但缺少厂商 165→144 抓取直接佐证。

### 4.2 切换规则选择

- 主线现状：`oneplus_ad296_rate_multi()` 在 `ctx->timing_switch_compensation` 为真且存在 compensation 时发送 compensation，否则有 `timing_switch` 就发 timing-switch，165（无 timing-switch）回退到 `oneplus_aa601_rate_multi()`。
  - sysfs `timing_switch_compensation` 默认关闭，`prepare()` 保留速率切换只有置位后才走 compensation；置位后所有档位都走 compensation。
  - 这与抓取到的厂商行为不一致：厂商按“源/目标是否涉及 165 Hz”在普通 timing-switch 与目标 compensation 之间动态选择，且进入 165 Hz 发送的是 165 compensation，不会回退到 AA601 写 `89 00 00` 的速率命令。
- 主线现状：每次速率切换后，只要该档有 `min_fps5`（60/90/120），`oneplus_ad296_rate_multi()` 都会追加 `adfr-min-fps-5` 命令并置 `ctx->adfr_min_fps = 5`。
  - 抓取中所有正常速率切换均未出现该 ADFR min-fps DSI 命令（仅手动写 `min_fps` 时出现 `adfr-min-fps-0-command`）。

### 4.3 发送方式

- 厂商把整段序列作为单次 kickoff 发送（`ctrl_flags=0x60, msg_flags=0x00`），描述头 wait 多为 `0x40`、末包 `0x00`。
- 主线 `oneplus_ad296_seq_multi()` 按 `[长度][payload]` 逐包调用 `mipi_dsi_dcs_write_buffer_multi()`；保留速率切换在 `oneplus_aa601_prepare()` 中临时置 `MIPI_DSI_MODE_LPM`（LP 模式）发送，且未按 wait 字节插入延时。抓取日志不能确认 wait 字节与 HS/LP 的对应语义，也不能确认原厂是否真的逐包延时；但原厂在单次 kickoff 中携带 `0x40` wait，与主线在 LP 下连续发送存在差异，需要结合厂商驱动源码或真机确认。

## 5. 建议的后续修改（均未实施）

以下只是基于本次抓取的改进建议，本次任务**没有**修改任何内核/补丁代码；实施前需在真机验证。

1. 将 AD296 的速率切换选择改为厂商规则：记录切换前速率，若源或目标为 165 Hz 发送目标 timing 的 compensation，否则发送目标 timing 的 timing-switch；进入 165 Hz 统一走 `compensation_165_cmds`，去掉对 AA601 rate 命令的回退。可保留 `timing_switch_compensation` 作为调试绕过项或改为内部状态。
2. 删除 `compensation_60/90/120/144/165_cmds` 末尾多余的 `04 FF 5A A5 00` 包（vendor 序列最后已有一包 `FF 5A A5 00`）。`compensation_144` 待补抓 165→144 后确认。
3. 评估移除 `oneplus_ad296_rate_multi()` 中每次切换后无条件追加的 `adfr-min-fps-5`，仅在显式 `adfr_min_fps` 控制或厂商等价状态机触发时发送；需真机验证移除后 60/90/120 Hz 的 ADFR 低帧率行为。
4. 确认 timing-switch/compensation 的发送模式：核实 wait `0x40` 的含义及原厂 kickoff 的 HS/LP 状态；如需要，匹配原厂的 HS 发送或按包插入等待。抓取日志显示常规 timing-switch 与 compensation 的 wait 字节和 kickoff `ctrl_flags` 相同（`0x40` / `0x60`，`msg_flags=0x00`）；两者 DTBO 描述符中 `dsi_hs_mode` 与 `dsi_hs_sync2_mode` 的状态差异无法从本次日志直接观察，需结合厂商驱动源码确认。
5. 同步更新 `notes/ad296-remaining-display.md` 第 2.2、3、4 节里已被本次抓取取代的疑问（compensation 与 timing-switch 是替代而非串联、165 Hz 走 compensation、`adfr-min-fps-5` 行为、发送模式）。（该文件不在本任务修改范围内。）
6. 补充缺失抓取：165↔144 两个方向（含 `compensation_144`）、手动 `min_fps` 写入在各档位实际发出的 ADFR 命令序列、以及冷启动/亮屏首次进入各档的选择。

## 6. 验证与局限

- 所有命令统计（包数、payload 字节、sha）均由抓取 dmesg 重新解码并独立复算；sha 定义见第 3 节，与抓取脚本输出一致。
- `rate-60-dmesg.txt` 首个 60 Hz 抓取未包含 timing-switch 事件（仅记录到 `adfr-min-fps-0-command`），60 Hz 切换证据采用 `rate-60-from120-dmesg.txt`；`rate-90/120/144/165` 与 `trans-*` 均包含完整 timing-switch/compensation 命令块。
- 抓取仅在单台设备、原厂 Android 13 vendor 内核上完成，每个切换仅抓 1 s dmesg/ftrace；帧间隔中位数来自 `sde_evtlog` 的 vblank 回调采样，未做长时间稳定性、温升、ADFR 动态降频或不同亮度/DC 状态下的测试。
- 未验证主线内核在真机上的实际显示行为；compensation 内部页 24 表参数与 wait 语义、HS/LP 状态均以抓取日志为准，未经厂商源码核对。
- 原始 dmesg/trace 含设备运行日志与标识，未入库；`readonly-sysfs.txt` 含面板序列号/BTB SN，明确未复制到本文档。
