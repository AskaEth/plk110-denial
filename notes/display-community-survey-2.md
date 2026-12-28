# 社区/上游显示交接调研 · 第二轮（M80）

最后更新：2026-12-29

范围与方法：只读离线调研，未接触设备、未刷写、未修改内核或镜像。通过 GitHub 公开 API 与
公开镜像查询 `denialwm` 组织仓库、相关个人仓库的 issue/PR/commit、以及 `torvalds/linux`
主线近期提交；查询窗口重点为 **2026-12-28 之后**，并补查了 2026-12-26 至 12-28 的新 PR。
对照基线：本项目 `linux-perpetua` v7.4 工作树（基线 `2d4313f7f` + `0002`–`0022`，以及
`0037`/`0038-v5*` 诊断补丁）；上游 `denialwm/linux-perpetua` `perpetua/v7.4` 查询时 tip
`2fb078407f`（2026-12-28 推送）。与 [`display-upstream-survey.md`](display-upstream-survey.md)
（M66）及 [`boot-animation-transition.md`](boot-animation-transition.md)（M77）重叠的结论只写
**增量/复核**，不重复旧清单。

标记约定：**【确认】**=源码/提交/公开 issue 直接记载；**【推断】**=由代码与现象推导；
**【假设】**=需真机验证。

## 1. 结论摘要（相对 M66/M77 的新增）

1. **【确认】两个新的未合并上游 PR 独立汇聚到同一条路径：命令模式面板在没有 boot stream
   时仍保留 `splash` 旁路，会跳过 PHY/controller 复位，导致首次 DCS 写入命令 DMA 卡住/超时
   `-110`。** 这与 M66/M77 的 v5a 方向完全一致，但给出了更完整的语义与恢复细节：
   - `linux-perpetua` PR [#397](https://github.com/denialwm/linux-perpetua/pull/397)（OnePlus 13
     `dodge`，SM8750，AA569 10 bpc DSC command mode）提交
     [`e075e2dfda`](https://github.com/denialwm/linux-perpetua/commit/e075e2dfda6f757ede4fdaf9a989845bf767bece)
     `drm/msm/dsi: reset DSI controller and PHY on first power-on without boot stream`：
     `msm_dsi_host_reset_phy()` 的跳过条件由 `if (msm_host->splash)` 改为
     `if (msm_host->boot_stream)`；`msm_dsi_host_power_on()` 的非 boot-stream 分支删除
     `splash` 捷径，首次上电总是 `dsi_sw_reset()`。提交说明直接写明 command-mode 面板无
     live stream 时会在首次 DCS 传输超时（-110）。
   - `linux-perpetua` PR [#393](https://github.com/denialwm/linux-perpetua/pull/393)（bixi /
     Xiaomi MIX Flip 2，SM8750）核心提交
     [`b5b4bb7224`](https://github.com/denialwm/linux-perpetua/commit/b5b4bb7224e543a8507a6bcc38f672ad130ee0b7)
     `drm/msm: support cold-boot MDSS reset, link recovery, and shared PHY cycling`：新增
     `qcom,no-boot-splash`（命令模式面板不让 splash guard 跳过 PHY/controller 复位）、
     `qcom,cold-boot-reset`（MDSS 冷启动复位/上电循环 + boot takeover 必须有 DSI stream）、
     `qcom,cold-cycle-shared-vdds`（共享 DSI PHY VDDS 冷循环 + 无条件停 bootloader PLL）；
     以及 `dsi_host.c` 的大段命令模式 DMA/中断恢复逻辑（详见 §2.1）。
   - **PR #393 注释原文**：*“When the bootloader splash uses command mode rather than a takeover
     video stream (`qcom,no-boot-splash`), keeping the splash guard skips PHY and controller
     resets on some boots and leaves command DMA busy (-110) at the first panel DCS write.”*
     这与 PLK110 AD296 的 command-mode + `splash=true`/`boot_stream=false` 场景逐字对应。
2. **【确认/新】`dpu_hw_intf_program_intf_cmd_cfg()` 在当前 v7.4 基线仍是 `INTF_CONFIG2` 读-改-写**；
   社区 SM8350 OnePlus 9 Pro（lemonadep）实机已验证该 RMW 会保留 ABL 残留位，使
   `0x00001001` 变成 `0x00001111`，表现为命令模式启动交接时**横向噪声带、右半屏错位/发黑**。
   这是 M66/M77 未覆盖的 DPU INTF 级原因，PLK110 未打相关补丁，值得今晚先加日志验证。
3. **【确认/新】`disp_cc_mdss_mdp_clk` 在 `dispcc-kaanapali.c` 中同样使用
   `clk_branch2_aon_ops`（缺少 `.disable` 回调）**；SM8750 OPD2413 的 2026-12-28 PR
   [`yzddmr6/linux-sm8750#33`](https://github.com/yzddmr6/linux-sm8750/pull/33) 实测该 clock
   `enable_count=0` 后硬件分支仍不关闭，拖住显示时钟域和 `mdss_gdsc` 无法掉电。PLK110 若
   要测试 v5e 的 MDSS power-cycle（或 PR #393 的冷启动上电循环），应先核对/修正这一行，
   否则“power-cycle”可能根本没有真正下电，产生假阴性。
4. **【确认】其他社区/上游动态**：
   - `phonewave` 新 PR [#176](https://github.com/denialwm/phonewave/pull/176)（open，
     2026-12-28）：`rescue` 等待 boot-animation 不再无限期，最多 2 秒后杀死继续；并修正
     `xoffset` 下的 `line_length` 检查。PR 说明明确提到*“a process stuck in the display driver
     held fastboot back”*，是本项目“阶段 2 卡死/挂起”风险类别的旁证。
   - `phonewave` `FEATURES.md` 最新 `infiniti: OnePlus 15 (SM8850)`：AA601 在 60/90/120/144/165 Hz
     均验证，Denial 运行在 120 Hz，低功耗 AOD 可用，且明确记录**bootloader logo 到首帧无
     garbage**（对照 AD296 仍然成立）。`FEATURES.md` 同平台 `iceland` 记录刷新率在
     144/120/60/30 Hz 间无 modeset 切换且无 DSI 错误。
   - 主线 `torvalds/linux`：`drivers/gpu/drm/msm` 最新提交停在 `361e242db2`（2026-12-22 合并
     `drm-next-2026-12-21`）；`drivers/gpu/drm/panel` 最新 `43e52d5ab5`（2026-12-13）；
     `drivers/gpu/drm/clients/drm_fbdev_helper.c` 最新 `5b0764a532`（2026-10-24）。**本次窗口内
     主线没有新的 msm/panel/fbdev 交接修复。**
   - GitHub 全站 issue/PR 搜索 `AD296` 为 **0** 条；`OnePlus 15 display` 搜索没有 Linux
     启动交接花屏报告（多为 Android/桌面软件问题）。**未发现 AD296/PLK110 的公开社区同现象
     报告**；本调研的新证据主要来自同 SoC/同命令模式机制的其他机型。
5. **今晚可直接落地的新方向（详见 §3）**：
   - **P0/P1**：v5a 现有方向 + PR #397 式最小化改法（`reset_phy` 用 `boot_stream` 判断）；
     首次 power-on 前清理 bootloader 遗留的 DSI 中断状态（PR #393 的 stale `CMD_DMA_DONE`
     语义），并在 init/DCS 超时日志出现 `-110` 时再引入 PR #393 的最小 link recovery。
   - **P0/P1**：`INTF_CONFIG2` 清理/打印实验（omnipha #19 cause 1）。单函数改法，独立于
     splice/Denial 用户态，最值得今晚加一个 v5 变体或日志。
   - **P1**：若测试 v5e 或 MDSS 冷循环，先同步修 `dispcc-kaanapali.c` 的
     `disp_cc_mdss_mdp_clk` ops（`clk_branch2_aon_ops` → `clk_branch2_ops`），再观察
     `mdss_gdsc` 是否真正 off；PR #393 的 `qcom,cold-boot-reset` 对 `qcom,kaanapali-mdss`
     不能直接照搬（其 `late_reset` 条件只放宽了 `qcom,sm8750-mdss`）。
   - **P2**：若 MDSS/DSI reset 方向无变化，试 PR #393 的 PHY 共享 VDDS 单次冷循环 +
     不信任 bootloader PLL 状态位；与 v5b 分开 A/B。
   - **P2 诊断**：`msm_fbdev` 的 32 像素 pitch 对齐（1272→1280）与 omnipha #19 cause 4
     对应，做一次 SSPP stride/pitch 打印或临时 5088 pitch A/B（仅诊断）。

## 2. 逐项发现

### 2.1 `denialwm/linux-perpetua`（2026-12-28 之后的增量）

查询到的分支/PR 状态（2026-12-29）：`perpetua/v7.4` tip `2fb078407f`；`perpetua/v7.3`
`18f06e51ea`；相关 PR [#341](https://github.com/denialwm/linux-perpetua/pull/341) 仍为
**open**（2026-12-28 更新），[#393](https://github.com/denialwm/linux-perpetua/pull/393)
**open**（2026-12-28 新建），[#397](https://github.com/denialwm/linux-perpetua/pull/397)
**open**（2026-12-28 新建），均未合并到 `perpetua/v7.4`。

`perpetua/v7.4` 在 `2d4313f7f` 之后新增的显示相关提交（已到达 tip `2fb078407f`，均未涉及
simplefb→msmdrmfb 交接）：
- `276b54bb17` `drm/panel: pudding-p3: add always-on display self-refresh support`
- `624bd2d661` `drm/panel: pudding-p3: add VRR EDID and seamless 120/60/48/30 Hz modes`
- `1074eed924` `drm/panel: pudding-p3: defer backlight writes until prepared and finish pudding DT`
- `d3bf186bba` `drm/panel: novatek-nt36532: Use the M81 horizontal porch at 90 Hz`
- `21796669ee` `iommu/arm-smmu-qcom: use identity mapping for the SM7250 MDSS`（与显示相关，
  非 SM8850）

#### PR #393（bixi / SM8750，open）——5 个提交

提交列表：
- `5234113b55` `dt-bindings: clock: qcom,sm8550-dispcc: add qcom,allow-mdss-gdsc-collapse`
- `f77c505df7` `clk: qcom: dispcc-sm8750: honor qcom,allow-mdss-gdsc-collapse`
- `073ec4dae9` `iommu/arm-smmu-qcom: use identity mapping for the SM8750 MDSS`
- `bece57a784` `dt-bindings: display: msm: add cold-boot reset, link recovery, and shared PHY rail properties`
- `b5b4bb7224` `drm/msm: support cold-boot MDSS reset, link recovery, and shared PHY cycling`

PR 描述与 diff 中的关键点（**【确认】来自补丁文本**）：

1. **`qcom,no-boot-splash`（`dsi-controller-main.yaml` / `dsi_host.c`）**
   - 新增 `msm_host->no_boot_splash`，`msm_dsi_host_register()`：
     `msm_host->splash = !msm_host->no_boot_splash;`（PLK110 目前恒为 true）。
   - `msm_dsi_host_end_boot_stream()` 在 `no_boot_splash` 时清 `splash=false`，让下一次
     power-on 重新完整复位。
   - `dpu_encoder.c`：命令模式在 `no_boot_splash` 时提前选择 TE/vsync source（enable/
     runtime_resume 的 tearcheck 使能之前），对应补丁说明“Command-mode vsync source
     selection”。
   - `dpu_kms_take_over()`：对 opt-in 命令模式板，只有 DSI host 真正持有 boot stream 才
     允许 takeover；否则早前 splash 留下的 control path/INTF 会造成首次命令模式 DCS
     写超时 `-110`。
   - `dsi_host.c` 中注释明确：command-mode splash 保留 splash guard 会让某些启动跳过
     PHY 和 controller reset，使 command DMA 在第一次 panel DCS 写时保持 busy（-110）。
2. **命令 DMA/中断健壮性（`qcom,cmd-dma-link-reset` 与默认路径的公共部分）**
   - `dsi_intr_ctrl()` 写寄存器时**不再把 status 位写回**（原来可能误清未处理的
     `VIDEO_DONE`/`ERROR`）；新增 `dsi_intr_ack_locked()` / `dsi_intr_ack_all_locked()`，
     在 `power_on()` 前/上电时清理 bootloader 遗留 status。
   - `dsi_cmd_dma_tx()` 在 trigger 前加 `dma_wmb()`，避免 write-combined 缓冲的 descriptor
     对 DMA 不可见导致 `CMD_DMA_DONE` 永远不置位（commit 描述：“engine can read a stale
     descriptor and stay busy forever with CMD_DMA_DONE never set”）。
   - `xfer_prepare()` 对 stale `CMD_DMA_DONE` 先被 ack 再开中断；`power_on()` 开头
     `pm_runtime_resume_and_get()`，并在 `power_on` 置位后再 arm `DSI_IRQ_MASK_ERROR`。
   - `dsi_host_transfer()` 在 `!power_on` 或 command DMA 超时后，**每个 power-on 周期允许一次
     完整 link reset**（host power-off → PHY disable → 20ms → PHY reset → PHY enable →
     host power_on，保留命令模式 `CMD_MODE_EN`），并在 `cmd_dma_link_reset` 下做有界轮询。
   - 这些代码量很大（`dsi_host.c` +591 行），不适合整包盲移；应优先只摘取
     `INTF/IRQ/DMA stale state` 诊断相关的最小片段。
3. **`qcom,cold-boot-reset`（`msm_mdss.c` / `dpu_kms.c`）**
   - 在 `msm_mdss_init()` 中提前读出 DT 属性；当 `cold_boot_reset` 为真时：
     `msm_mdss_reset(dev, true)` 用 `fwnode_reset_control_array_get()` 取 **reset 数组**，
     assert 20ms / deassert 20ms + 再等 20ms；
   - `mdss_probe()` 中 `release_boot_on()` + 10–12ms 延时 + `pm_runtime_resume_and_get()`
     再做一次 `msm_mdss_reset(dev, true)` 和 `msm_mdss_setup_ubwc()`，避免 bootloader
     `RETAIN_FF_ENABLE` 状态进入第一次 DSI 命令传输；
   - **重要适配点（【确认】读 diff）**：`msm_mdss_init()` 的 `late_reset` 条件中，
     PR #393 只把 `qcom,sm8750-mdss` 改为 `&& !cold_boot_reset`，
     `qcom,kaanapali-mdss` 仍是无条件 `late_reset=true`。PLK110 的 mdss 是
     `qcom,kaanapali-mdss`，直接照搬 `qcom,cold-boot-reset` 属性不会进入 `msm_mdss_init()`
     的 early reset 分支；若要复用需显式把 `kaanapali-mdss` 也加进 `&& !cold_boot_reset`
     条件，并核对 DTS `resets` 是否包含 CORE + CORE_INT2 两项。
4. **`qcom,cold-cycle-shared-vdds`（`dsi_phy.c` / `dsi_phy_7nm.c`）**
   - 首次独立 DSI PHY enable 且**没有**接管 bootloader streaming（`clk_req->boot_stream`
     为假）时，对共享 `vdds` 做一次平衡的 `regulator_disable`/`enable`（30ms）冷循环；
   - `dsi_7nm_phy_enable()` 的 handover 分支在 `cold_cycle_shared_vdds` 下**不信任**
     `dsi_phy_hw_v4_0_is_pll_on()` 的状态位，无条件 `dsi_pll_7nm_stop()` 并丢弃 probe
     timing cache；每次 enable 重写 `PLL_SYSTEM_MUXES = 0xc0`；
   - 该属性在 PLK110 单 DSI 上也具备可测试性（共享 VDDS 在 `symmetry` 下仍可能残留状态），
     但属于独立变量，应与 v5b/PR #341 的 boot PHY timing 保存/加载分开 A/B。
5. **`dispcc-sm8750` 的 `qcom,allow-mdss-gdsc-collapse`**
   - 把 `mdss_gdsc` / `mdss_int2_gdsc` 从 `HW_CTRL_SKIP_DIS` 等改为
     `HW_CTRL_TRIGGER`，清 ABL 设置的 `HW_CONTROL_MASK`。注释称*“Match
     dispcc-kaanapali.c”*；当前基线 `dispcc-kaanapali.c` 已经使用 `HW_CTRL_TRIGGER`
     （见 §2.3），所以这部分对 PLK110 很可能本来已有，不需要移植。

#### PR #397（OnePlus 13 dodge / SM8750，open）

PR 描述：OnePlus 13（AA569 DSC 面板）display **works**，并注明 DPU ICH precision fix for
`>8 bpc DSC`；包含 27 个提交，与显示直接相关的两个：

- [`e075e2dfda6f757ede4fdaf9a989845bf767bece`](https://github.com/denialwm/linux-perpetua/commit/e075e2dfda6f757ede4fdaf9a989845bf767bece)
  `drm/msm/dsi: reset DSI controller and PHY on first power-on without boot stream`
  - `msm_dsi_host_reset_phy()`：`if (msm_host->splash)` → `if (msm_host->boot_stream)`；
  - `msm_dsi_host_power_on()`：`else` 分支删除 `splash` 捷径，改为
    `msm_host->splash = false; dsi_sw_reset(msm_host); dsi_ctrl_enable(...)`。
  - 与 PLK110 现有 v5a 的关系：v5a 通过 `of_machine_is_compatible("oneplus,infiniti")`
    让 `splash=false`，达到同一效果（PLK110 `boot_stream` 本就为 false，`reset_phy` 也因
    `splash=false` 执行）；PR #397 的写法更通用、可上游化，建议若 v5a 真机有效，下一版
    改用 PR #397 语义（不要把机器 compatible 硬编码长期保留）。
- [`d33af881221f79b904c64a7938e7a60974e91d13`](https://github.com/denialwm/linux-perpetua/commit/d33af881221f79b904c64a7938e7a60974e91d13)
  `drm/msm/dpu: use full ICH precision for >8 bpc DSC`
  - `dpu_hw_dsc_1_2.c`：`if (dsc->bits_per_component > 8) data |= BIT(12);`
  - 与项目 `0015-dpu-dsc-full-ich-prec.patch` 的功能相同（项目通过
    `DPU_DSC_FULL_ICH_PREC` feature 门控，PR #397 直接按 bpc 判断）。**【确认】PLK110
    已有该修复，不需要重复移植**；该 PR 是“10 bpc 多 slice command-mode 面板需要
    FULL_ICH_PREC”的独立同平台验证。

#### PR #341（erhai，open）状态复核

仍是 open（2026-12-28 更新）。内容与 M66 记录一致：首次上电对 erhai 走
`dsi_sw_reset()`、`dsi_boot_stream_fits()` 返回 false、保存/加载 ABL PHY lane timing。
PR #393 的 `qcom,no-boot-splash` + `qcom,cold-cycle-shared-vdds` 是同一问题族在 SM8750
bixi 上的另一套实现，说明“command/video handoff 的 splash reset 旁路”正成为上游活跃修复点。

### 2.2 社区 / 其他机型报告

| 来源 | 引用 | 现象与根因 | 对 PLK110 适用性 |
| --- | --- | --- | --- |
| `omnipha/linux-qualcomm-sm8350` issue [#19](https://github.com/omnipha/linux-qualcomm-sm8350/issues/19)（OnePlus 9 Pro，SM8350，2026-12-11，sprintberlin 实测） | 见 issue 评论，修复提交 `9220c25c9`（分支/构建 `7.3.8-g9220c25c9d8b`） | `simpledrm` → `msm` DPU 7.0 的 `msmdrmfb` 在约 1.5s 接管，`card1-DSI-1` 1080x2412@120 command mode，2×`540x36` DSC 1.1 slices；控制台出现全宽横向噪声带、右半屏相对左半屏错位/发黑、底部 ~15% 黑且虚线残留。**四条实机验证原因**：① bootloader `INTF_1` `INTF_CONFIG2` 残留位 `0x0110`（含 `DATA_HCTL_EN`），RMW 得到 `0x00001111` 而非 `0x00001001`（`DATABUS_WIDEN \| DCE_DATA_COMPRESS`）；② `first_line_bpg_offset` 被 `dsi_populate_dsc_params()` 从 14 覆盖为 12；③ 6 个 DSC RC range 表用了 `DRM_DSC_1_1_PRE_SCR` 而非面板需要的 SCR1/1.2 444；④ fbdev/dumb BO pitch 32 像素对齐（1080→1088，4352 vs 4320）。修复后 `INTF_CONFIG2=0x00001001`、DSC 寄存器与面板 `0x9e` PPS 89/89 字节一致、DSI_STATUS=0、MISR 5/5 帧一致 | ① 与 ④ 是通用 DPU/command-mode 交接候选，PLK110 v7.4 基线代码均有对应（见 §2.3），**尚未验证/修复**；②③ PLK110 的 AD296 是 DSC 1.2 native 4:2:2，`0013`/`0015` 已使 `0x81` PPS 与厂商逐字节一致，且 `dsc_1_2_first_line_bpg_offset()` 对 slice_height 22 得 13，**不适用**。注意该案例是 DSC 1.1、command mode；作为“INTF_CONFIG2 RMW + 首次交接”最直接的同机制证据 |
| `yzddmr6/linux-sm8750` PR [#33](https://github.com/yzddmr6/linux-sm8750/pull/33)（2026-12-28 新建，OnePlus Pad 2 Pro OPD2413，SM8750） | 中文 PR 描述与 root cause，实测 RAM-boot 单提交 | `disp_cc_mdss_mdp_clk` 使用 `clk_branch2_aon_ops`（无 `.disable`），DPMS 熄屏后 CCF `enable_count=0` 但硬件分支位 `0x8010 BIT(0)` 永不清，`mdss_gdsc` 无法掉电，显示子系统不 suspend；改为 `clk_branch2_ops` 后 `enable_count=0/prepare_count=0`，`mdss_gdsc off-0`，DPMS 亮屏与 s2idle 恢复 0 异常 | **【确认】PLK110 的 `dispcc-kaanapali.c:1570` 也是同一 `clk_branch2_aon_ops`**（`dispcc-sm8750.c:1586` 同）。这会影响 v5e/冷上电循环是否真掉电、以及熄屏功耗。若今晚继续试 v5e/PR #393 冷启动，建议同步在 kaanapali dispcc 做单行 A/B 并打印 `mdss_gdsc` 状态 |
| `yzddmr6/xiaomipad-8pro-mainline` issue [#14](https://github.com/yzddmr6/xiaomipad-8pro-mainline/issues/14)（BOE p81 35-02-0b，25091RP04C） | issue 及评论，v0.9.2 解决 | 左半屏正常、右半屏花屏、底部缺画；v0.9.2 “completes the second display link's PHY initialization” 后 2 台受影响机型确认恢复；与双 DSI slave PHY `SYSTEM_MUXES` 初始化有关 | PLK110 单 DSI，不直接适用；作为“半边/分屏花屏常常来自第二 link 或 PHY 初始化”的参考，与 PR #341/erhai 同类 |
| `yzddmr6/xiaomipad-6pro-mainline` issue [#48](https://github.com/yzddmr6/xiaomipad-6pro-mainline/issues/48)（中文，liuqin，SM8475） | issue 与作者更新 | DP controller 延迟探测导致 msm-mdss 组件不齐、无 `card0`，面板黑但背光微亮；禁用 DP 后出现**启动阶段斜向大色带**，作者后来更正这是模式设置/交接期间瞬态伪影，进入首次设置界面后画面正常 | 说明“交接/首 modeset 瞬态色带”是跨平台现象；PLK110 已有正常 Denial 启动路径，DP 组件 defer 不是当前现象主因，但若后续启用 USB-C DP（`0012`）应注意组件链不要阻塞 card0 |
| `denialwm/denial` issues 近况 | [#553](https://github.com/denialwm/denial/issues/553)（iceland 全屏应用中间细线）、[#564](https://github.com/denialwm/denial/issues/564)（Pad 2 Pro XWayland 150% 直接扫屏竖向 seam）等 | 均为合成器/缩放/用户态层问题，不是 boot-animation handoff | 与阶段 2 花屏无关，避免误归类；Denial 关键词搜索没有新的 simplefb/msmdrmfb 交接报告 |
| `phonewave` 文档与其他设备 | [FEATURES.md](https://github.com/denialwm/phonewave/blob/main/FEATURES.md) 的 `nx809j`、`iceland`、`infiniti`、`pong`、`pudding` 等 | `infiniti`（AA601）记录“bootloader logo 到首帧无 garbage”，Denial 120 Hz；`iceland`（NT36536）记录 bootloader 144? 实际 120Hz 连续接管无丢帧，首选 mode 不一致时会 clean restart links；`nx809j` 记录过两次原因不明启动 corrupted screen；`pong` 保留 NT37705 “Linux 自己 reset 反而黑屏” | 继续支持“同机同 Denial 的 AA601 正常、AD296 异常”的对照；也提醒“首选 mode/刷新率与 bootloader 运行 mode 不一致”是可测试变量（见 §3 P3） |

### 2.3 基线代码事实核对（`perpetua/v7.4` 文件，与项目补丁关系）

以下为本次用公开 `perpetua/v7.4` 文件直接核对的结果（**不是从旧 note 复述**）：

1. **`drivers/gpu/drm/msm/disp/dpu1/dpu_hw_intf.c:602-614`**：
   `dpu_hw_intf_program_intf_cmd_cfg()` 仍为：
   ```c
   u32 intf_cfg2 = DPU_REG_READ(&intf->hw, INTF_CONFIG2);
   if (cmd_mode_cfg->data_compress) intf_cfg2 |= INTF_CFG2_DCE_DATA_COMPRESS;
   if (cmd_mode_cfg->wide_bus_en)    intf_cfg2 |= INTF_CFG2_DATABUS_WIDEN;
   DPU_REG_WRITE(&intf->hw, INTF_CONFIG2, intf_cfg2);
   ```
   位定义（同文件 `:98-100`）：`DATABUS_WIDEN BIT(0)`、`DATA_HCTL_EN BIT(4)`、
   `DCE_DATA_COMPRESS BIT(12)`。`dpu_hw_intf_setup_timing_engine()` 本身会写一次完整的
   `INTF_CONFIG2`（`:269`），但 command mode 后续 `program_intf_cmd_cfg()` 的 RMW 语义与
   omnipha 案例相同；**PLK110 项目补丁 0002–0038 中没有任何补丁改到此函数/寄存器**。
2. **`drivers/gpu/drm/msm/dsi/dsi_host.c`**：
   - `dsi_populate_dsc_params()`（约 `:2028-2058`）：`dsc->convert_rgb = 1;`；DSC1.2 走
     `DRM_DSC_1_2_444` 后再由项目 `0013` 改为 native 4:2:2 分支；`first_line_bpg_offset`
     在 DSC1.2 由 `dsi_dsc_1_2_first_line_bpg_offset()` 计算（slice_height 22 → 13），
     DSC1.1 才走 pre-SCR/`range_max_qp=8` 分支。**因此 omnipha #19 的原因②③不适用于 AD296。**
   - `msm_dsi_host_register()` 仍置 `splash = true`；`msm_dsi_host_reset_phy()` 仍
     `if (msm_host->splash) return;`；`msm_dsi_host_power_on()` 仍在 `splash` 时只写
     `DSI_CLK_CTRL_ENABLE_CLKS` 跳过 `dsi_sw_reset()`。与 PR #397/#341 所述完全一致。
   - `dsi_cmd_dma_tx()` 基线没有 `dma_wmb()`，`dsi_intr_ctrl()` 没有屏蔽 status 位，
     `power_on()` 没有清 bootloader 中断状态，也没有 link recovery。对应 PR #393 的新增。
3. **`drivers/gpu/drm/msm/disp/dpu1/dpu_hw_dsc_1_2.c`**：
   基线没有 `FULL_ICH_PREC`，且 native 4:2:2 仍会 `bpp = 2 * bpp`；项目 `0014`/`0015`
   已补齐 native 4:2:2 bpp/链路速率与 `FULL_ICH_PREC`，**基线问题已被项目补丁覆盖**。
4. **`drivers/gpu/drm/msm/msm_mdss.c:463-486`**：
   `late_reset = of_device_is_compatible(..., "qcom,kaanapali-mdss") || ... "qcom,sm8750-mdss" || ...`；
   PR #393 只修改了 `qcom,sm8750-mdss` 分支，未放宽 `qcom,kaanapali-mdss`（见 §2.1）。
   PLK110 DTS `mdss` 无 `memory-region`，仍走 `msm_kms_restart_display()` +
   `msm_mdss_takeover()`（assert 20ms/deassert 20ms）；PR #393 的 `qcom,cold-boot-reset` 在
   `mdss_probe()` 的 `release_boot_on` 条件里对 `cold_boot_reset` 生效，但 `msm_mdss_init()`
   的 early reset 对 kaanapali 不会触发（需适配）。
5. **`drivers/gpu/drm/msm/msm_fbdev.c:110-112`**：
   `pitch = drm_format_info_min_pitch(format, 0, ALIGN(sizes->surface_width, 32))`；
   1272→1280 像素，pitch 5120 B（simplefb 为 5088 B）。当前无 project 补丁改动此函数。
6. **`drivers/clk/qcom/dispcc-kaanapali.c:1557-1570`**：
   `disp_cc_mdss_mdp_clk.ops = &clk_branch2_aon_ops`（与 `dispcc-sm8750.c:1586` 相同）；
   `dispcc-kaanapali.c:1764/1776` 的 `mdss_gdsc`/`mdss_int2_gdsc` 已带 `HW_CTRL_TRIGGER`。
   即：yzddmr6 #33 的 mdp_clk 单行问题 **在 kaanapali 同样存在**；PR #393 的 dispcc GDSC
   `collapse` 改动 **kaanapali 已有等价设置**。

## 3. 对 PLK110 的新候选方向与今晚优先级

> 约定：以下方向应按“单变量 A/B”分开，不要叠加到同一镜像；沿用 v5 的 0037-02 日志，
> 每次记录阶段 1/阶段 2（boot-animation）、系统阶段与完整 kernel log。

### P0/P1-A：DSI 首次上电 reset 的 PR #397 最小化 + 清理 bootloader 中断状态

- **依据（确认）**：v7.4 基线 `splash` 旁路与 PR #397 `e075e2dfda`、PR #393 `qcom,no-boot-splash`
  注释；PLK110 无 `memory-region` → `boot_stream=false`，`splash=true`，首次 power_on 跳过
  `dsi_sw_reset()`/`reset_phy`。
- **若 v5a 还没测**：按 `extroot-v5-build.md` 先刷 v5a，确认出现
  `dsi-reset: splash=0 boot_stream=0 sw_reset=1`。
- **新变体 v5a2（建议今晚准备）**：用 PR #397 语义替代 machine compatible hack：
  1. `msm_dsi_host_reset_phy()`：`if (host->boot_stream) return;`（或仅在 `boot_stream`
     且接管真实 stream 时跳过）；
  2. `msm_dsi_host_power_on()` 非 boot_stream 分支无条件 `dsi_sw_reset()`；
  3. 在首次 `power_on` 前/后打印并清理 `REG_DSI_INTR_CTRL` 的残留 status（参考 PR #393
     的 `dsi_intr_ack_all_locked` 语义；注意 `dsi_intr_ctrl()` 写回时勿把 status 写回），
     并打印 `DSI_STATUS`/`DSI_FIFO_STATUS`；
  4. 额外日志：`msm_host->splash`、`boot_stream`、`REG_DSI_INTR_CTRL` 前/后值、
     `dsi_sw_reset` 是否执行、首个 DCS/PPS 返回码/耗时。
- **判定**：若 v5a2 与 v5a 结果不同（尤其 -110/command timeout 消失），则 IRQ/DMA 残留
  是二级因素；若仍花屏，按下面 P1-B 和既有 v5b–v5f 看画面形态。

### P0/P1-B：`INTF_CONFIG2` RMW 清理实验（对应 omnipha #19 原因①）

- **依据（确认）**：基线 `dpu_hw_intf_program_intf_cmd_cfg()`（`dpu_hw_intf.c:602-614`）
  读-改-写 `INTF_CONFIG2`；omnipha #19 在同一类命令模式 DPU 启动交接中实测残留 ABL 位
  `0x0110` 导致 `0x1111` 而非 `0x1001`，画面表现为横向噪声带 + 右半屏错位/发黑。
- **【假设】**：PLK110 首次 modeset（boot-animation 的 `FBIOBLANK`）时，bootloader 留下
  `INTF_CONFIG2` 位未清零，可能与 `wide_bus_en`/`data_compress` 组合形成分屏/花屏。
- **最小实验（单个函数，独立于 Denial）**：
  1. 先只加 `pr_info_ratelimited`（或 0037-02 扩展）：在 `setup_timing_engine()` 写
     `INTF_CONFIG2` 前打印旧值、`intf_cfg2` 计算值；在 `program_intf_cmd_cfg()` 读前/写后
     打印 `intf_cfg2`、`data_compress`、`wide_bus_en`；
  2. 若看到残留位（如 `0x0010`/`0x0100` 等非预期位），改为**组合干净值**：
     `intf_cfg2 = (data_compress ? DCE_DATA_COMPRESS : 0) |
                   (wide_bus_en ? DATABUS_WIDEN : 0) |
                   (按需保留 DATA_HCTL_EN 规则)`，不再从寄存器读回；
  3. 与 0037-02 已有的 `dpu-vid`（`wide_bus=... compression_en=1 dce_bytes_per_line=...`）
     对齐，记录期望值与实际值。
- **判定**：若 `INTF_CONFIG2` 前后值有残留脏位且清理后阶段 2 花屏改变/消失，就是直接
  根因之一；若值本来就是干净 `0x1001/0x1000` 类，则排除该项并保留日志。

### P1-C：先修 `disp_cc_mdss_mdp_clk` 的 `clk_branch2_aon_ops`，再评估 v5e/冷启动

- **依据（确认）**：`dispcc-kaanapali.c:1570` 与 `dispcc-sm8750.c:1586` 都是
  `clk_branch2_aon_ops`；`yzddmr6/linux-sm8750#33` 已实测该 ops 无 `.disable` 导致
  `mdss_gdsc` 不 collapse。v5e 只做 `dev_pm_genpd_release_boot_on` + runtime get/put，
  如果 MDSS 域因 clock 残留无法掉电，则“post-splash power-cycle”实验可能无效。
- **建议**：在 `dispcc-kaanapali.c` 对 `DISP_CC_MDSS_MDP_CLK` 做同样单行
  `clk_branch2_aon_ops` → `clk_branch2_ops`（先离线 checkpatch/编译），或至少在 v5e
  日志中增加 `mdss_gdsc` 状态/`disp_cc_mdss_mdp_clk` 的 `enable_count`/`prepare_count`
  打印；如果 v5e 真机无变化，不要立即判定“MDSS 残留状态不是根因”，先排除该 clock 假掉电。
- **注意**：PR #393 的 `qcom,allow-mdss-gdsc-collapse` 对 kaanapali 不需要（已有
  `HW_CTRL_TRIGGER`）；但 `qcom,cold-boot-reset` 若要在 PLK110 使用，需按 §2.1 把
  `qcom,kaanapali-mdss` 加入 early reset 的 `&& !cold_boot_reset` 条件，并确保 DTS resets
  是 CORE + CORE_INT2 数组。

### P1-D：PR #393 子集移植优先级（不要整包照搬）

PR #393 的 `dsi_host.c` +591 行改动混合了多个独立功能；对 PLK110 建议按以下顺序择取：
1. **只读状态诊断**（最低风险）：打印 `no_boot_splash`/`splash`/`boot_stream`、
   `REG_DSI_INTR_CTRL`（含 `CMD_DMA_DONE`/`CMD_MDP_DONE`/`VIDEO_DONE`/`ERROR` 状态与 mask）、
   `DSI_STATUS`/`FIFO_STATUS`、`power_on` 状态；在 `xfer_prepare`/`cmd_dma_tx` 打印首包
   结果。若日志出现 command timeout/-110，再进入下两项。
2. **安全小修**（若确认 -110/CMD_DMA 超时）：
   - `dsi_intr_ctrl()` 不把 status 位写回，并提供 `dsi_intr_ack_locked` 清单个 status；
   - `dsi_cmd_dma_tx()` trigger 前 `dma_wmb()`；
   - `power_on` 后/transfer 前清理 bootloader 遗留 `CMD_DMA_DONE`。
3. **较重恢复**（仅在前两项仍不够时）：每 power-on 周期一次的 `dsi_host_reset_link()`
   完整 host/PHY/PLL reset；这需要 `phy`/`shared_timings` 缓存和 IRQ 禁用/恢复，移植成本高，
   建议等真机日志证明确有必要再做。
4. `dpu_encoder.c` 的 early vsync source：仅当阶段 2 出现 TE/vsync 相关卡顿/黑屏或命令
   模式首次 enable 异常时再查；不是当前花屏首要嫌疑。

### P2-A：DSI PHY 共享 VDDS 单次冷循环 + 无条件停 bootloader PLL（PR #393 子集）

- **依据（确认）**：PR #393 `qcom,cold-cycle-shared-vdds` 对首次独立 PHY enable（未接管
  boot stream）做一次 30ms `vdds` disable/enable，并在 handover 停止时不信任 bootloader
  PLL status 位，强制 `dsi_pll_7nm_stop()`、重写 `PLL_SYSTEM_MUXES=0xc0`。
- **适用性（推断）**：PLK110 单 DSI，但 AD296 的 bootloader 常留在点亮状态，PHY/PLL 状态
  可能残留在共享 VDDS；与 v5b 的“保存 boot lane timing”不同，这是清除 PHY/PLL 残留状态
  的独立变量。若 v5a/v5b/v5e 都无变化，做 v5i：只加 shared rail cycle + unconditional
  PLL stop（不引入整套 cmd_dma_link_reset）。
- **注意**：PR #393 把 unconditional stop 与 `cold_cycle_shared_vdds` 属性绑定；PLK110 DTS
  只给该 DSI PHY 加属性即可，但需要确认 kaanapali 两个 DSI PHY 是否共享同一 vdds，以及
  `regulator_disable/enable` 的引用计数（未用的 DSI1 PHY 是否已占用该 rail）。

### P2-B：fbdev pitch / SSPP stride 诊断（omnipha #19 原因④）

- **依据（确认）**：`msm_fbdev.c:110-112` 用 `ALIGN(width, 32)` 对齐 pitch，PLK110 1272
  → 1280（5120 B vs simplefb 5088 B）；omnipha 案例中 1080→1088（4352 vs 4320）是四个
  实机已验证原因之一。
- **【假设】**：PLK110 阶段 2 的 `XR24 LINEAR` 单平面虽然不是 UBWC，但 DPU SSPP stride 与
  行数据/内存布局若在 5120 下处理异常，可能出现横向错位/噪声；需要真机确认。
- **诊断**：在 0037-02 中打印 `dpu-plane` 的 `fb->pitches[0]` / 源宽高、SSPP 配置的
  stride；或做一次仅 debug 的 `msm_fbdev` pitch 5088（1272×4）A/B（注意 Adreno 需要
  32px 对齐，最终方案不能简单去掉对齐；若 GPU 尚未 bound 的早期模式才可能安全）。若
  pitch 变化不改变画面，则排除，不再投入。

### P2-C：`msm_mdss` 冷启动序列的 kaanapali 适配（若走 PR #393 路线）

- 若最终要验证 PR #393 的 `qcom,cold-boot-reset` 完整序列，需在 PLK110 上做两项显式适配：
  1. `msm_mdss_init()` 的 `late_reset` 把 `qcom,kaanapali-mdss` 也改为
     `&& !cold_boot_reset`（否则 early reset/`fwnode_reset_control_array_get()` 不执行）；
  2. PLK110 DTS `mdss` 提供 `resets = <MDSS_CORE>, <MDSS_CORE_INT2>`（对照 bixi 的方式）
     并确认 `power-domains` 数量/`dev_pm_genpd_release_boot_on` 对两个 GDSC 的处理。
- 风险：这会改变“rescue 不启动 msm 时保留最后一帧”的既有行为（`late_reset` 的原始目的），
  仅作为临时诊断，不应直接合入正常路径；需与 v5e 的 power-cycle 结果对照。

### P3：刷新率/首选 mode、背光与对照实验

1. **AA601 120Hz 对照**：`phonewave` 已将 OnePlus 15 的 Denial 输出设为 120 Hz，且
   `FEATURES.md` 记录 AA601 从 bootloader logo 到首帧无 garbage；PLK110 首次 modeset
   仍以 60 Hz preferred（M77 记录），而 bootloader 很可能运行在 120 Hz。可测试：
   - 在输出配置/首选 mode 强制 120 Hz 后观察阶段 2 颜色/花屏是否变化；
   - 对比阶段 1/阶段 2 的 `dpu-dsc` timing/PPS 与 `dpu-vid` wide_bus；
   - 这是**独立变量**：若 120 Hz 下花屏消失，说明与刷新率/DSC 时序/面板模式切换有关；
     若不变，则更偏向 INTF_CONFIG2 / DSI reset / 面板 init 本身。
2. **背光恢复隔离**：`perpetua/v7.4` 新提交 `1074eed924`（pudding-p3 “defer backlight
   writes until prepared”）与 `REMINDERS.md` 的 RedMagic 背光问题说明背光时序可造成
   “背光未就绪/亮度跳变”；PLK110 已有 `panel.prepared` 检查，仍可在 rootfs 临时 mask
   `systemd-backlight@backlight:9ac0000.dsi.0`，对比阶段 2 颜色变化是否与亮度恢复同刻
   （延续 M77 §6.4，未变）。
3. **boot-animation 卡死诊断**：PR #176 的 `rescue` 2 秒超时说明显示驱动卡住会拖住
   initramfs 流程；PLK110 阶段 2 若“花屏后挂起”，应同时抓：
   - boot-animation 进程是否卡在 `FBIOBLANK`/`pwrite`（`/proc/<pid>/stack`、`wchan`）；
   - 内核日志是否有 DSI command timeout `-110`、`dpu_encoder_frame_done_timeout`、
     `wait_for_idle`；
   - 新 init_boot 打包时注意 `932acc9`/PR #176 的 `xoffset` 与 logo 尺寸修复（与阶段 2
     花屏无关，但可减少重绘窗口）。
4. **无需重复的方向**：M66 已列出的 `PR #341`、`iceland`/`erhai` handoff、`qcom,dpu-disable-multirect`、
   UBWC 格式表、`PR #342`、`qcom,kaanapali` 之外平台等不再重复投入；`0013`/`0014`/`0015`
   已验证的 DSC/PPS/FULL_ICH 不再重做；本次新增重点集中在 **INTF_CONFIG2 RMW、命令模式
   首次 reset/中断/DMA、mdp clock 门控与 MDSS 冷循环有效性、PHY 残留状态**。

## 4. 开放问题（需真机/后续确认）

1. PLK110 首次模式设置时 `INTF_CONFIG2` 的读回值是多少？是否带有 bootloader 残留位
   （例如 bit4/bit8），与预期的 `DATABUS_WIDEN`/`DCE_DATA_COMPRESS` 组合差多少？
2. v5a/v5b/v5c/v5d/v5e/v5f 真机结果是否已有可复现的“阶段 2 画面/日志”数据？若 v5e 无变化，
   `mdss_gdsc` 是否真的掉过电（受 `disp_cc_mdss_mdp_clk` `clk_branch2_aon_ops` 影响）？
3. 首次 DCS/PPS/命令表发送是否出现 `-110`/CMD_DMA 超时或 `DSI_INTR_CTRL` 残留 status？
   如果没有超时，PR #393 的 link recovery 子集优先级可降低；如果有，采样最小修复。
4. PLK110 的两个 DSI PHY 是否共享同一 vdds rail，`qcom,cold-cycle-shared-vdds` 在单 DSI
   使用时是否会与未用 PHY/regulator 引用计数冲突？
5. 首选 60 Hz 与 bootloader/AA601 120 Hz 的差异是否影响阶段 2 颜色/花屏？需对照试验。
6. 主线 `torvalds/linux` 在 2026-12-22 之后没有新的 msm/panel 交接修复；若后续
   PR #393/#397/#341 合并，应重新检查是否有可直接 rebase 到 PLK110 的公共部分，尤其是
   PR #397 的最小 `reset_phy`/`dsi_sw_reset` 改动。
