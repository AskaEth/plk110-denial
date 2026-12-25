# M40 调研结论：AD296 刷新率 0022 离线核对

## 范围与纪律
- 全程只读：未修改、增加或删除仓库内任何文件；worktree wt-40 保持零提交、工作区干净。
- 已读：本地 `.summary/PLK110-denial/android-refresh-capture/*`、`notes/display.md` Part 2–4、`patches/0022-ad296-refresh-rate-rules.patch`；WSL `$WORKSPACE/linux-perpetua`（分支 `plk110`，HEAD `55c180ba5`）；OnePlus OSS 参考树 `$WORKSPACE/refs/op15-modules`（HEAD `4c03af1`，含 `display-devicetree/oplus/panel/dsi-panel-AD296-P-3-A0020-*.dtsi` 与 `display-drivers/msm/dsi/*`）。
- 未运行真机、未 push、未拉取网络对象。
- 注意：任务上下文提到的 `notes/ad296-refresh-rate-capture.md` 与补丁信息中的 `notes/ad296-refresh-rate-impl.md` 均不存在，内容已合并进 `notes/display.md` Part 3/4。

## 1. compensation 数组末尾 `04 FF 5A A5 00`：不是多余包，不能删除
证据：
- 厂商 DT `dsi-panel-AD296-P-3-A0020-dsc-cmd.dtsi` 每个 compensation 块末尾都有两包 `FF 5A A5 00`：倒数第二包 flags=0x00（如 120 Hz 第 186 行），最后一包 flags=0x20（第 188 行），中间注释为 `/* wait for te and blocking one frame */`。120/90/60/144/165 五个块一致（第 186/188、784/786、1388/1390、1986/1988、2408/2410 行）。
- DT flags 含义来自厂商解析器 `vendor/qcom/opensource/display-drivers/msm/dsi/dsi_panel.c:2679,2682`：`data[3]` -> `msg.flags`，`data[4]` -> `post_wait_ms`；`dsi_panel.h:44-45`：`0x20 = MIPI_DSI_MSG_CMD_DMA_SCHED`，`0x40 = MIPI_DSI_MSG_BATCH_COMMAND`。
- 主线数组（`panel-oneplus-infiniti-aa601.c:397-620`）与 DT 逐字节完全一致：compensation 60/90/120/144/165 = 102/99/102/99/99 包、385/377/385/377/377 B；按 `[len][payload]` 计算的 sha256[:16] 分别为 `6023a89c904cfd89` / `280ac541f469b0e2` / `e4c5c75bbc0812df` / `430346a75a7a4c52` / `a99ef7bd1558a4aa`。
- 厂商运行时 compensation 实际是两个 kickoff（以 `trans-165-to-120-dmesg.txt:120-122` 为例）：先 101 包 `ctrl_flags=0x60, msg_flags=0x00`（60/120 为 101 包、90/165 为 98 包），再单发 1 包 4 B 的 `39 00 00 20 00 00 04 FF 5A A5 00`（`ctrl_flags=0x160, msg_flags=0x20`）。把第二 kickoff 计入后，运行时完整序列与主线数组完全一致：`trans-165-to-120` 102/385 sha `e4c5c75bbc0812df`、`rate-60-from165` 102/385 sha `6023a89c904cfd89`、`trans-165-to-90` 99/377 sha `280ac541f469b0e2`、`rate-165`（即 144→165）99/377 sha `a99ef7bd1558a4aa`；90/120/60/165 进入方向同样匹配。
- 原抓取摘要和 `decoded-switch-commands.txt` 只统计了第一个 kickoff（101/98 包），漏掉第二个单包 kickoff，因而误判主线“多一包”。这是解码口径问题，不是数组多包。
结论：**保留全部末尾包；不要执行 Part 3 §5 第 2 条或 Part 4 §3.1 的删除建议。** 真正差异是厂商把最后这包按 `CMD_DMA_SCHED` 单独 kickoff（DT 顶层 `qcom,mdss-dsi-dma-schedule-line=<1>`、`qcom,mdss-dsi-dma-schedule-window=<10>`，DT 第 22-23 行；厂商 `dsi_display.c:899-904` 映射为 `DSI_CTRL_CMD_CUSTOM_DMA_SCHED`），用于“wait for te and blocking one frame”。主线 `oneplus_ad296_seq_multi()`（`aa601.c:709-724`）逐包普通发送，无法表达 batch 和末包 DMA 调度；这属于发送方式缺口，需要真机/驱动能力评估，不能靠删包“对齐”。

## 2. 每次切换后追加 `adfr-min-fps-5`
证据：
- 主线 `adfr_min_fps_5_60_120_cmds` / `_90_cmds`（`aa601.c:384-396`）与 DT 60/90/120 timing 的 `adfr-min-fps-5` 逐字节一致（6/18、7/21、6/18 B）；60/90/120 的 `adfr-min-fps-0..4` 寄存器值也与 DT 一致。
- 主线 `oneplus_ad296_rate_multi()` 在 60/90/120 目标及所有 compensation 后追加 min-fps-5 并置 `ctx->adfr_min_fps=5`（`aa601.c:1233-1236`）。源码注释（`aa601.c:89-92`）明确这是有意设计：静态画面降到 1 Hz，144/165 无 floor。
- 抓取中所有正常切换（settings 同时设 `min_refresh_rate=peak_refresh_rate=目标`，并写 `/sys/kernel/oplus_display/min_fps=目标`）均未出现 `adfr-min-fps-*` 命令；timing-switch 本身已写页 2d min-fps 寄存器（60: `83 01 00`、90: `85 00 00`、120: `83 00 00`、144: `87 00 00`，对应各 mapping table 的 index 0）。首次 60 抓取 `rate-60-dmesg.txt:36` 仅在手动写 min_fps 时出现 `adfr-min-fps-0-command`（3 包）。
- 因此可确认：在这组“min_fps=目标刷新率”的抓取条件下，厂商由 timing-switch 写 min-fps 寄存器，ADFR 框架只在 min_fps 变化时发送 `adfr-min-fps-N`；未见 min-fps-5。但抓取**没有覆盖** `min_fps < 目标`、ADFR 动态降频、长时间静止画面等场景；且 `oplus_adfr.c`/`oplus_display_parse.c` 等 oplus 源码对象在本地 partial clone 中缺失（offline 禁止 lazy fetch），无法从源码确认厂商是否在其它状态发送 min-fps-5。
结论：**移除 min-fps-5 无法离线证明安全，保持现状。** 可在 Part 4 记录：主线追加行为相对抓取到的切换序列存在差异（抓取条件固定的 min_fps=目标）；需要真机对比（开启/关闭追加序列、以及 min_fps 设低值）或取得厂商 oplus_adfr 源码后再决定。另注意 DT 还存在第六个节点 `timing@oplus_fhd_120`（h-sync-skew=2，min-fps-5 只有 3 包 `83 77 00`+页复位）；主线采用 `timing@sdc_fhd_120`（6 包），抓取日志无法区分运行时用了哪个 120 节点，但两者 timing-switch-command 相同。

## 3. HS/LP 发送模式与 wait 字节
证据：
- qcom 描述头字节语义已由厂商源码确认：`dsi_panel.c:2679` `data[3]` 是 `msg.flags`，`:2682` `data[4]` 是 `post_wait_ms`。DT 中所有 compensation/timing-switch 包的 `post_wait_ms` 均为 0。**旧笔记把 `0x40` 当 wait 字节是误读：`0x40` 是 `MIPI_DSI_MSG_BATCH_COMMAND`，`0x20`（最后一包）是 `MIPI_DSI_MSG_CMD_DMA_SCHED`；不存在逐包延时。**
- DT 状态声明（`dsi-panel-AD296-P-3-A0020-common.dtsi:280,294`）：`timing-switch-command-state = "dsi_hs_mode"`，`timing-switch-compensation-command-state = "dsi_hs_sync2_mode"`；ADFR min-fps 命令均为 `dsi_hs_mode`（`dsc-cmd.dtsi:3323-3328` 等）。
- 厂商 `dsi_panel_tx_cmd_set()`（`dsi_panel.c:682-683,698-699`）只有 state == LP 才加 `MIPI_DSI_MSG_USE_LPM`；通用解析 `dsi_panel.c:2797-2799` 将 `dsi_hs_mode` 映射为 HS；`dsi_hs_sync2_mode` 由 `oplus_display_ops.panel_parse_cmd_sets_sub`（`dsi_panel.c:2806-2807`）处理，但该 oplus 源码不在本地 partial clone 中，精确 sync2 语义无法源码核实；不过其命名明确不是 LP。
- 主线 retained 切换在 `oneplus_aa601_prepare()` 中强制 `MIPI_DSI_MODE_LPM`（`aa601.c:2091`）；`drm_mipi_dsi.c:456-457` 将其转为 `MIPI_DSI_MSG_USE_LPM`；msm host `dsi_host.c:2455-2456` 对非 LPM 才会 `dsi_set_tx_power_mode(0)`（HS），因此当前 retained 切换实际走 LP，且每个包独立传输，未做 FIFO batch；末包也没有 `CMD_DMA_SCHED`/DMA schedule line 语义。
结论：**发送方式确有差异（厂商 HS + batch + 两次 kickoff；主线 LP 逐包），但离线无法证明改成 HS/批处理安全**（主线无 BATCH/CMD_DMA_SCHED 标志；改 mode 还牵涉 prepare 阶段 DSI host 状态）。保留为真机待验证项，不在 0022 改代码。

## 4. 抓取覆盖补充
- 原始抓取顺序 60→90→120→144→165 为顺序切换：`rate-165-dmesg.txt` 实际覆盖 **144→165**（已匹配 comp_165）。因此缺失的只是 **165→144** 方向；`compensation_144` 已与 DT 逐字节匹配（99/377 B），不再只是“推测去尾包”，但缺少运行时直接证据。
- 缺失：165→144、各档冷启动首次进入、各档手动 min_fps 写入序列、min_fps 低于目标/ADFR 动态降频、运行时实际选择的 120 timing 节点。
- `rate-60-dmesg.txt` 首次 60 抓取只有手动 min-fps-0 命令、无 timing-switch；60 Hz 切换证据用 `rate-60-from120`/`rate-60-from165`。

## 5. 对 patch 0022 的建议
- **代码逻辑无需改动，也没有“明确安全”的代码改动**：切换规则（源/目标涉及 165 即发目标 compensation，否则发目标 timing-switch；冷启动 prev=NULL；sysfs 调试覆盖；AA601/AC180 路径不变）与 DT/抓取证据一致。
- 唯一明显过时的是提交信息段落（`patches/0022-ad296-refresh-rate-rules.patch:29-31`）：它说数组带“extra trailing page-reset packet”且记录在 `notes/ad296-refresh-rate-impl.md`（文件不存在）。建议后续 rebase/重发时仅改文字为：
  `The compensation arrays match the vendor DT byte for byte, including the final page-reset packet that the vendor sends as a separate DMA-scheduled kickoff. The switch still appends adfr-min-fps-5 as before; both are left unchanged and recorded in notes/display.md Part 4 for a separate change.`
- 不要删除任何 compensation 数组尾部包；不要 offline 改 HS/LP 或移除 min-fps-5。

## 6. 建议的 notes/display.md 文本修订（本次因只读未落地）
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

## 7. 明确未能离线核实的项
- `dsi_hs_sync2_mode` 的 oplus 解析/发送精确语义（oplus 源码对象缺失）；
- 厂商 ADFR 状态机何时发送 min-fps-5（oplus_adfr 源码缺失；抓取只覆盖 min_fps=目标）；
- 165→144 运行时行为、各档冷启动、min_fps 低值/ADFR 动态降频；
- 主线改 HS/批处理/末包 DMA 调度后的面板实际行为；
- 运行时实际使用的 120 timing 节点（`sdc_fhd_120` vs `oplus_fhd_120`）。

## 8. 交付状态
只读调研完成；未产生仓库文件/提交，未运行设备，未 push。以上修订文本可直接由后续写手落到 `notes/display.md`（及可选提交信息修正）。
