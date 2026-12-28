# 上游/其他机型显示花屏修复调研（M66）

最后更新：2026-12-28

范围与方法：纯离线只读调研，未接触设备、未修改内核/镜像、未 push。调研对象为
`denialwm/linux-perpetua` 的 `perpetua/v7.4`（核对到分支 tip `acd0287e746`；
本项目基线 `2d4313f7f` + `0002`–`0022`）、`perpetua/v7.3`（显示相关文件对比）、
相关 PR（#341、#342、#354、#332、#172 等）、`denialwm/phonewave` `main`
（`FEATURES.md`、`REMINDERS.md`、各设备 README）以及
`Freak21227/kernel` 的 OnePlus 15 A0020 面板驱动提交。
标记约定：**【确认】**= 源码/提交/公开文档直接记载；**【推断】**= 由代码与现象推导；
**【假设】**= 需真机验证。

PLK110 当前背景（来自本项目既有记录）：SM8850 / kaanapali、AD296 1272x2772
native 4:2:2 DSC command-mode 面板；`0013`–`0015` 已使面板在 60 Hz 线性 8-bit
fbdev 路径正常显示；`0031-dpu`（10-bit UBWC 对齐 vendor ABGR/XBGR）与
`0037-01`（全部 RGB 压缩格式强制 LINEAR）刷入后仍花屏，v4 系统可启动。
既有诊断见 `notes/v74.md` Part 3 与 `notes/display-color-hdr-offline.md`。

## 1. 结论摘要

1. **同平台最相关的修复集中在启动交接与首次上电/reset，而不是 UBWC 格式表。**
   - kaanapali（SM8850）OnePlus Pad 4（iceland）`1b7d34b704`：bootloader 视频流期间
     display controller 被挂起/掉压，SMMU fault，20 次启动中 5 次花屏直到重启；
     修法是在 bind 到首次 power-on 期间持有 controller。该修复已在 v7.4 基线中。
   - SM8750 OnePlus Pad 3（erhai）仍为 open 的 PR #341：接管 bootloader 实时流后
     **右半屏花屏/撕裂**；修法是 erhai 关闭 boot-stream 接管、首次上电走
     `dsi_sw_reset()`，并在停止 handover PLL 前保存/恢复 bootloader 的 PHY lane timing。
   - **【确认】PLK110 DTS 的 `&mdss` 没有 `memory-region`**（iceland/erhai 有，
     同为 command-mode 的 nx809j 也没有），因此 `msm_mdss_boot_display()` 为 false，
     `boot_stream` 不会置位；但 `msm_dsi_host_register()` 仍会置 `splash=true`，
     首次 `msm_dsi_host_power_on()` 会跳过 `dsi_sw_reset()`，
     `msm_dsi_host_reset_phy()` 也因 `splash` 提前返回；`dsi_7nm_phy_enable()` 只在
     `boot_stream` 分支保存/加载 boot timing（`pll->handover` 非 boot-stream
     分支不保存）。【假设】PLK110 花屏可能与这条“首次上电未做 DSI/PHY 复位”路径有关，
     是当前最值得做的代码级 A/B 之一。
2. **其他机型的“花屏/横纹/黑屏”大量来自面板 reset/初始化时序和 DSC decoder 配置**：
   - nt37705（vili）首次 reset 需 >=250 ms，短复位会让面板“吃命令但不退出 sleep”；
     iceland 在 stream 结束后必须先保持 reset 再发脉冲，单脉冲会留下损坏画面；
     pong 的 NT37705 依赖 bootloader 留下的状态，Linux 自己 reset 会黑屏。
   - DSC 1.2 vs DSC 1.1/pre-SCR 参数、`range_max_qp`（Table E-5 vs pre-SCR 8）、
     面板内部 decoder 配置页（rm692h5 page 0xd2）与 host PPS 不一致都会导致横纹/
     局部条带。AD296 的 host PPS 已与厂商 `0x81` 逐字节一致（既有 `0013` 验证），
     但仍应核对初始化中的 decoder 页不被后续 PPS/命令覆盖。
3. **DPU 拓扑/多平面**：erhai 在 4-mixer/quad-pipe 144 Hz 下因 SSPP multi-rect
   配对（一个 SSPP 服务一对 mixer）花屏，DT 加 `qcom,dpu-disable-multirect;`
   规避（`66c44b42d123`）。PLK110 是 2:2:1（2 LM + 2 DSC + 1 INTF），v7.4 中
   `dpu_kms->use_multirect` 默认开启；【推断】1272 宽单平面可能不触发并行拆分，
   但 Denial 的 underlay + overlay 共享 stage / 两阶段拓扑仍可能触发 multirect，
   是一条只需改 DTB 的低成本排查项。
4. **已排除/已试无效的通用方向**：`0031-dpu` 与 `0037-01` 真机仍花屏，说明问题
   不是“任意 RGB 压缩（UBWC）扫描路径”本身。注意 `0037-01` 只删除了压缩格式表，
   仍允许 10-bit **线性** `XR30`；因此尚未排除 10-bit 线性 fetch→DSC 4:2:2 输入
   路径或 AD296 面板/首次上电问题。
5. **同平台对照组**：同机 `infiniti` 的 AA601 面板（RGB DSC 1.2 command mode）在
   Denial 下 60–165 Hz 显示正常且无 bootloader logo 到首帧的 garbage
   （phonewave `FEATURES.md`）；同 SoC 的 nx809j（RM692H5，command mode 2-slice
   DSC 1.1）显示正常（但 `FEATURES.md` 另记过 2 次原因不明 corrupted screen）。
   这说明 kaanapali 的 DPU 13.0 / DSI / 2-LM+2-DSC 基础路径可用，问题更偏向
   AD296 专属的 10-bit/native 4:2:2、首次上电/reset 或 Denial 平面格式路径。

## 2. 逐项发现

### 2.1 启动交接、首次上电、PHY 与面板 reset

| 设备 / 平台 | 引用 | 问题与修复 | 对 PLK110 的适用性 |
| --- | --- | --- | --- |
| OnePlus Pad 4 `iceland`（kaanapali / SM8850） | [`1b7d34b704`](https://github.com/denialwm/linux-perpetua/commit/1b7d34b70440d6b5aa421869c94bf246248cd322) | bootloader 视频流扫出期间 DSI controller 被挂起、MCX 掉压，SMMU fault，20 次启动 5 次花屏直到重启；改为 bind→首次 power-on 持有 controller | 已含于 v7.4 基线；但 PLK110 不走 `boot_stream` 持有路径（见下），不能据此认为已覆盖 |
| OnePlus Pad 3 `erhai`（SM8750） | [PR #341](https://github.com/denialwm/linux-perpetua/pull/341)（open，2026-12-28 查询） | 接管 ABL 双 DSI 实时流后右半屏花屏/撕裂；修法：对 erhai 让 `dsi_boot_stream_fits()` 返回 false，首次上电走 `dsi_sw_reset()`（不再走 splash 旁路），并在停 handover PLL 前保存/加载 bootloader PHY lane timing（ABL T_LPX 70 ns，重算为 53 ns） | **最高相关**：PLK110 同样会在未接管 boot-stream 的情况下经历 `splash=true` 旁路；需验证/适配到单 DSI command-mode |
| OnePlus Pad 3 `erhai`（SM8750） | [`30d792f359`](https://github.com/denialwm/linux-perpetua/commit/30d792f359786473b687fef74279d6eab36873f5) | 从未复位接管 bootloader 流时，未使用的 bootloader DSC 块（4-DSC→2-DSC）仍使能并绑定 PP_2/3，导致后续/外接屏 100% underrun；接管时读 `CTL_DSC_ACTIVE`、禁用并解绑被丢弃的 DSC、加入 `CTL_DSC_FLUSH` | 已在 v7.4 基线；PLK110 若不启用 `memory-region` 接管则不走此路径，但可作为“bootloader DSC 块残留”参考 |
| `sm8475`（ai2202/pong）、`sm8550`、`eliza` | [`a302f75ffa`](https://github.com/denialwm/linux-perpetua/commit/a302f75ffaba32c13e27a9cf82210b7fedc641f4)；`msm_mdss.c` `mdss_probe` quirk | core reset 残留状态使 post-splash 首帧/首个 DSI enable 异常（SM8550 首个响应 garbled；SM8475 首帧 garbled 直到 screen-off 循环）；probe 时对 MDSS 域做一次上电循环 | kaanapali 不在该 quirk 列表（走 late_reset + takeover reset）；可作为 P2 实验（给 kaanapali 加同样 power-cycle 或 takeover 后循环一次） |
| OnePlus Pad 4 `iceland` | [`483a02c95b`](https://github.com/denialwm/linux-perpetua/commit/483a02c95b1cf8de2b35fb7a30a05baf1376df48) | probe 不再拉 reset；bootloader 留亮的面板直接接管；若 stream 已在运行中结束，需先把 reset 拉低保持一段时间再发脉冲，单脉冲会留下 corrupted picture | 已在基线；PLK110 面板驱动 probe 用 `GPIOD_ASIS`、首次 prepare 先 DCS off/sleep 再 2/5/25 ms reset，具体复位极性/保持时长需与 AD296 厂商序列核对 |
| OnePlus Pad 4 `iceland` | [`0f58f28a9e`](https://github.com/denialwm/linux-perpetua/commit/0f58f28a9e8dbbdcfcfaaec8356a5b9e64d7f1c0) | 首选 mode 必须与 bootloader 运行模式一致（120 Hz）；否则 handoff 回退、panel init 超时、bootloader 流停止 | 已在基线；提示交接路径与首选 mode/刷新率选择耦合，PLK110 无 handoff 但需确认 60 Hz 与 bootloader 模式关系 |
| `vili`（Xiaomi 11T Pro / SM8350，nt37705） | [`40fbc179b4`](https://github.com/denialwm/linux-perpetua/commit/40fbc179b46408a641dc7392c8b9a828f4b75370) | bootloader 留亮面板时 probe 短 reset 不够：面板接受命令但不退出 sleep，屏幕黑到下次重启；首次 reset 保持 >=250 ms 才可靠 | 已在基线（`boot_reset_ms = 250`）；对 AD296 的启示：暖屏首次 reset/off/sleep 时序需实测确认，不可只凭命令返回成功判断 |
| `pong`（Nothing Phone 2 / SM8475） | phonewave [`FEATURES.md`](https://github.com/denialwm/phonewave/blob/main/FEATURES.md) | NT37705 “driver keeps what the bootloader set up: Linux's own panel reset leaves it black” | 其他机型明确存在“面板复位反而破坏”的案例，支持对 AD296 reset/warm-start 做 A/B |
| `aston`（OnePlus 12R / SM8550） | [`6987ce8423`](https://github.com/denialwm/linux-perpetua/commit/6987ce842300d734bf631bc0b93b1f4962dd9126) / revert [`b5992389d1`](https://github.com/denialwm/linux-perpetua/commit/b5992389d128c619199d9873eb963b13818e6084) | 曾尝试在 bootloader splash 后 power-cycle 一次，随后回退；说明该做法并非通用安全修复 | 仅作参考，避免盲目照搬 |
| `erhai`（SM8750） | [PR #342](https://github.com/denialwm/linux-perpetua/pull/342)（open） | dual-DSI 两 encoder 共享同一 CTL 时 slave 重复 flush，多出无 vblank 匹配的 kickoff；用 bool 区分是否真正 flush 过 master CTL | PLK110 单 DSI，基本不适用 |
| Glymur eDP（glymur 平台） | [`109f161280`](https://github.com/denialwm/linux-perpetua/commit/109f1612801eb3da36ec15cfae3429fb8d590650)；[`0e1b14ade0`](https://github.com/denialwm/linux-perpetua/commit/0e1b14ade07c41ea6df7bb17ee6bf3d57598deb0) | eDP boot handoff 需在正确时机 quiesce/reset MDSS，否则 DP AUX 被清、退回 1024x768；说明交接/reset 顺序对首帧影响大 | 仅作 eDP handoff 参考，不是手机 DSI 直接证据 |

**【确认】PLK110 相关代码事实**（对照 v7.4 基线）：

- `drivers/gpu/drm/msm/msm_mdss.c`：`msm_mdss_boot_display()` 仅检查 mdss 父节点是否有
  `memory-region`；`kaanapali-oneplus-infiniti.dts` 的 `&mdss` 只有 `status = "okay";`，
  `cont_splash_mem` 无 `iommu-addresses`。iceland/erhai 的 mdss 有
  `memory-region = <&cont_splash_mem>` 和 `iommu-addresses`，且同时挂两个 GDSC。
  nx809j 同 PLK110（无 `memory-region`），但其 framebuffer 节点只有 CORE GDSC。
- `drivers/gpu/drm/msm/dsi/dsi_host.c`：`msm_dsi_host_register()` 在 host 注册前置
  `splash = true`；`msm_dsi_host_power_on()` 中，若 `host->boot_stream` 为 false 且
  `splash` 为 true，只把 `splash=false` 并写 `DSI_CLK_CTRL_ENABLE_CLKS`，跳过
  `dsi_sw_reset()`；`msm_dsi_host_reset_phy()` 在 `splash` 为 true 时直接返回。
- `drivers/gpu/drm/msm/dsi/phy/dsi_phy_7nm.c`（kaanapali 使用 `qcom,kaanapali-dsi-phy-3nm`，
  也走 `dsi_7nm_*`）：`dsi_7nm_phy_enable()` 只在 `pll->handover && clk_req->boot_stream`
  分支调用 `dsi_7nm_phy_save_boot_timing()`；`pll->handover` 为真但无 boot_stream 时
  仅停止正在运行的 bootloader PLL 并重配 PHY，不保存/恢复 boot timing。
- AD296 是 command mode（`dsi->mode_flags = MIPI_DSI_MODE_DSC_ALL_SLICES_IN_PKT`，
  无 `MIPI_DSI_MODE_VIDEO`），`dsi_boot_stream_fits()` 要求 `VIDEO` 位，因此
  【确认】即便 DTS 加 `memory-region`，AD296 也不会满足现有 boot-stream 接管条件；
  但**【推断】** `splash` 旁路跳过 `dsi_sw_reset()`/PHY reset 与 boot-stream 判定无关，
  PLK110 首次上电仍会命中。

### 2.2 DSC、面板 decoder 配置与格式

| 设备 / 来源 | 引用 | 问题与修复 | 对 PLK110 的适用性 |
| --- | --- | --- | --- |
| OnePlus 15 A0020 系列（AD296/AA601/AC180） | Freak21227/kernel [`dffa565`](https://github.com/Freak21227/kernel/commit/dffa565b48ba202eadbbd09f2d5b8316ee78833d)、[`6e774c5be5`](https://github.com/Freak21227/kernel/commit/6e774c5be57d65a376ab4941841cafe19b474077) | 记录 A0020 系列需运行时区分面板；DSC 1.2 native 4:2:2；bootloader 留下的暖 DDIC 首次 init 前需通过 DCS power-down；配套 DPU DSC 1.2 color scheme 支持 | `0013` 已采用其 native 4:2:2 与暖屏 `0x28`+`0x10` 思路；仍未覆盖的差异是首次上电 DSI reset/PHY timing 与 AD296 具体 init 细节 |
| `iceland`（SM8850） | [`458580a18c`](https://github.com/denialwm/linux-perpetua/commit/458580a18cc74225810fda4ab7252d693ca65126) | 面板按 bootloader 运行方式使用 DSC 1.2；DSC 1.1 曾是为绕开 msm pre-SCR rate control 引发的 slice errors 的权宜方案 | 已在基线；AD296 已是 DSC 1.2 + `DRM_DSC_1_2_422`，PPS 已逐字节对齐厂商，但提示要确认 DSC RC/decoder 状态完全按 1.2 路径 |
| `spacewar`/`rm692e5`（Nothing Phone 1）；`ai2202`/`pong`（SM8475） | [`31ec6fc683`](https://github.com/denialwm/linux-perpetua/commit/31ec6fc683d7a770723160870015240f4549c123)、[`830c0fdca1`](https://github.com/denialwm/linux-perpetua/commit/830c0fdca11aadcd6be6b9cf56d51a46f6b70ca3) | 10 bpc/8 bpp 时 DSI host 默认把 DSC 1.1 的 `range_max_qp[0]` 设为 pre-SCR 的 8；遵循 VESA Table E-5 的 decoder 需要 4，否则每条 540 px slice 右侧出现横向条纹；改由面板 `MIPI_DSI_MODE_DSC_TABLE_E5` 选择 | 已在基线；【确认】`dsi_host.c` 的 `range_max_qp=8` 覆盖仅针对 `dsc_version_minor != 2` 的 1.1 分支，AD296 是 DSC 1.2，不适用；但同类“decoder 内部配置与 host PPS 不一致”的风险仍适用（见下） |
| `nx809j`（RM692H5）面板注释 | `panel-raydium-rm692h5.c`；[`FEATURES.md`](https://github.com/denialwm/phonewave/blob/main/FEATURES.md) | 面板 page 0xd2 保存 DSC decoder 配置，RC range 0 必须为 `min_qp 0/max_qp 8/offset 2`（0x0202），其它值会 corrupt 画面；说明部分面板不完全按 host PPS 解码，vendored init 页必须与 host 一致 | 【推断】AD296 厂商 init 中有 page 0x24/0x53/0x63/0x07/0x14 等大量 decoder/补偿表；虽然 PPS `0x81` 与 host 一致，仍应核对初始化后这些页未被 host PPS/后续命令覆盖，或未因 reset 顺序丢失 |
| Lenovo Legion Y700 gen5（SM8850） | [`e2007c80ce`](https://github.com/denialwm/linux-perpetua/commit/e2007c80ce13b88815d39b650369c92c45d7c909)（upstream） | DSI DSC 时 INTF active width 向下取整，比 DSI host 的 `DIV_ROUND_UP` 少 1 pclk，导致 DSI FIFO overflow；改为向上取整后画面恢复、无错误 | 已在 v7.4 基线；同为 SM8850 家族，说明压缩宽度/时序取整错误可直接导致花屏；PLK110 若后续仍见 FIFO/underflow，可核对该公式 |
| `vili`（SM8350，单 slice DSC command mode） | [`5127e2bce0`](https://github.com/denialwm/linux-perpetua/commit/5127e2bce02444ce3b9a706380b60b4b635e40cc) | 1:1:1 单 slice 拓扑需按 `dsc->slice_count` 分配 mixer/DSC；command mode 下 MDP 时钟需下限到 DSI burst drain rate，否则 `CMD_MDP_FIFO_UNDERFLOW`/frame-done timeout | 已在基线（PLK110 2-slice，也使用 burst clock floor）；0014 已消除 PLK110 frame-done timeout，但若出现新 underflow 可回看该逻辑 |
| `sm8750`/kaanapali DPU（glymur/knp 等） | [`16dcd7a78a`](https://github.com/denialwm/linux-perpetua/commit/16dcd7a78acea11e4203c527ff4c383914eb0627) | `sm8750_dspp_sblk` 缺 GC block 导致 GAMMA LUT 异常（色彩问题，非花屏） | 已在基线，kaanapali 也使用 `sm8750_dspp_sblk`；与本次花屏无关，保留色准排查参考 |
| `roadstr`（Motorola Edge 70，nt37706） | [`00662f23`](https://github.com/denialwm/linux-perpetua/commit/00662f23440cbe83ebddf856b3bc143b53c94821) / revert [`a39b1556`](https://github.com/denialwm/linux-perpetua/commit/a39b155686c4b3517c5e61a30d4dd73f09bcb3dc) | 切 command mode 后面板在正常亮度下保持黑暗、仅 idle/blank 时显示，回退为 video mode | 说明 command/video mode 与面板状态机不匹配会造成黑屏/异常，但对 PLK110（原厂本为 command mode）不直接适用 |

### 2.3 DPU 拓扑、多平面、QoS 与带宽

| 设备 / 来源 | 引用 | 问题与修复 | 对 PLK110 的适用性 |
| --- | --- | --- | --- |
| OnePlus Pad 3 `erhai`（SM8750） | [`66c44b42d123`](https://github.com/denialwm/linux-perpetua/commit/66c44b42d1238589ab8b3355a5985d8ef783d72c)；`sm8750-oneplus-erhai.dts` `&mdss_mdp { qcom,dpu-disable-multirect; }` | 144 Hz 需要 quad-pipe/4 mixer；DPU multi-rect 把一对 mixer 的两个 plane pipe 合并到同一 SSPP，拓扑下 144 Hz 花屏；DT 退出 multi-rect 后正常 | 已在基线（DPU 支持 `qcom,dpu-disable-multirect`）；PLK110 默认启用多 rect。**【推断】** 单全屏平面 1272 宽可能不拆分，但 Denial underlay+overlay 的多平面/共享 stage 仍可能走 multirect；加一行 DTB 属性即可低成本实测 |
| OnePlus Pad 3 `erhai`（SM8750） | [`7330fb76f9`](https://github.com/denialwm/linux-perpetua/commit/7330fb76f99b2da2102501949c8eb921ed9ee794) | 保留 bootloader lane timing（T_LPX 70 ns 而非重算 53 ns）；DPU 使用 stock QoS LUT；bonded slave PHY 取 master timing | 已在基线；kaanapali catalog 已与 stock QoS LUT 对齐（`dpu_12_0_sm8750.h` 注释称与 kaanapali 相同）；但“首次停止 handover PLL 前保存 boot timing”在本基线仍只发生于 boot_stream 分支（见 2.1 与第 3 节） |
| OnePlus Pad 4 `iceland`（SM8850） | `183c4eb728a1`（phonewave `devices/iceland/README.md` 引用） | 传感器核心运行/SoC 内存降到最低频时，显示驱动 peak bandwidth vote 低于 average 投票，导致掉帧/画面部分丢失；改为 peak >= average 后解决 | 【推断】属于负载相关/偶发掉帧类问题，与本例“持续整屏花屏”不同；若花屏与负载/频率相关可纳入 P3 |
| OnePlus Pad 4 `iceland` | phonewave [`REMINDERS.md`](https://github.com/denialwm/phonewave/blob/main/REMINDERS.md) | 重度游戏时出现 `dpu_encoder_phys_vid_wait_for_commit_done` / vblank timeout，likely display bandwidth vote while GPU busy | 属于负载相关/偶发 commit 超时，而非持续整屏花屏；若花屏与 GPU/负载相关再纳入 P3 |
| Nubia RedMagic 11 Pro `nx809j`（RM692H5） | phonewave [`REMINDERS.md`](https://github.com/denialwm/phonewave/blob/main/REMINDERS.md) | “A modeset on the lit RedMagic panel can leave it black”（2026-12-10，devices-541）：在已点亮的 CRTC 上加 CTM 触发完整 modeset 以分配 DSPP，日志 `Turning OFF PHY while PLL is on`，随后 DSI command timeout（-110）、`frame done timeout`/`wait_for_idle` 约 12 次/秒直到 Denial 重启；后续通过不在加 grade 时触发 modeset 规避（`65f10c58d158` 等），但未解释为何点亮状态下 modeset rm692h5 会失败 | 同为 kaanapali command-mode 面板；PLK110 从 bootloader 点亮状态进入 Denial 首次 modeset 时至少应避免额外/重复 modeset 与颜色管理触发的 re-mode；与 log 无同类错误，但作为 P3 风险项记录 |
| `nx809j`（SM8850） | phonewave [`FEATURES.md`](https://github.com/denialwm/phonewave/blob/main/FEATURES.md) | RM692H5 60–144 Hz 显示正常；但记录过两次启动 corrupted screen（devices-130，2026-10-28，原因未知） | 同 SoC 同 DPU 13.0、command-mode 2-slice DSC 的对照；说明硬件基础路径可用，同时同平台确实出现过原因不明的 startup corruption |
| `infiniti` 同机 AA601 | phonewave [`FEATURES.md`](https://github.com/denialwm/phonewave/blob/main/FEATURES.md) | AA601，DSI command mode + DSC 1.2，60/90/120/144/165 Hz；Denial 下工作正常，bootloader logo 到首帧无 garbage | **关键对照**：同主板/同 DPU/同 Denial 下 AA601 正常；AD296 与 AA601 的差异集中在 10-bit/native 4:2:2 DSC、面板 init 序列与 warm-start 分支 |
| `sm7250` barbet / `pong` 等 | phonewave `FEATURES.md` | barbet 的 Droidloom/Turnip 曾在 UBWC 图像上渲染错误并使用 `droidloom-noubwc.service`；pong build 49 正常工作时使用 1 个 DSC encoder，而 Perpetua `9cac3ade` 改为使用与 layer mixer 数相同的 DSC encoder，该版本尚未在手机上运行（显示未验证） | 不同平台/用户态线索；PLK110 已用 `0031`/`0037-01` 在 DRM 侧排除通用 RGB UBWC，Turnip/Denial 用户态渲染仍可用 `DENIAL_NO_VULKAN=1` 做零内核 A/B（见 `notes/v74.md` Part 3） |
| `liuqin`（Xiaomi Pad 6 Pro，SM8475） | [PR #354](https://github.com/denialwm/linux-perpetua/pull/354)（open） | 90 Hz 黑屏由垂直 porch/时钟/面板寄存器配错引起，修正 timing 与 B2/B3 后恢复 | 时序/porch 配错典型表现为黑屏而非花屏；提醒核对 AD296 5 档 vtotal/clock 与厂商值 |

## 3. 对 PLK110 的适用性、优先级与候选方向

### 3.1 已确认的基线状态（避免重复移植）

以下公开提交/修复已在项目 v7.4 基线 `2d4313f7f` 代码中（离线核对文件内容）：

- `1b7d34b704`（boot-stream 持有 controller）、`30d792f359`（接管时清理 dropped DSC）、
  `5127e2bce0`（single-slice DSC + command-mode burst MDP clock）、
  `e2007c80ce`（compressed INTF width 向上取整）、`16dcd7a78a`（GC gamma block）、
  `7330fb76f9`（PHY boot timing 函数、QoS LUT、panel 改进）、
  `a302f75ffa`（SM8475 MDSS 上电循环）、`483a02c95b`/`458580a18c`/`0f58f28a9e`
  （iceland 面板接管/DSC 1.2/首选 mode）、`40fbc179b4`（vili 250 ms reset）、
  `31ec6fc683`/`830c0fdca1`（Table E-5 / `range_max_qp`）、`66c44b42d123`（erhai
  `qcom,dpu-disable-multirect`）。

仍**未合入**且可能直接相关的是 [PR #341](https://github.com/denialwm/linux-perpetua/pull/341)
（首次上电 `dsi_sw_reset()` + 非 boot-stream handover 分支保存 boot PHY timing）。

### 3.2 候选方向（按推荐顺序）

**P1-A：验证并适配“首次上电 DSI/PHY reset + 保存 boot lane timing”（对应 PR #341）**

- 依据【确认】：PLK110 无 `memory-region` → `boot_stream=false`；但 `splash=true`
  会让首次 `msm_dsi_host_power_on()` 跳过 `dsi_sw_reset()`；
  `msm_dsi_host_reset_phy()` 也跳过；`pll->handover` 非 boot_stream 分支停止
  bootloader PLL 前不保存 timing。
- 候选改法（先做最小、可回退的实验）：
  1. 在 `dsi_host.c` 为 `oneplus,infiniti`（或 `!msm_mdss_boot_display()` 的 board）
     在首次上电前清掉 `splash`，使 `msm_dsi_host_reset_phy()` 真正执行，并在
     `msm_dsi_host_power_on()` 首次走 `dsi_sw_reset()`（参考 PR #341 对 erhai 的
     `of_machine_is_compatible` 做法；注意 `reset_phy()` 发生在 `power_on()` 之前，
     若只在 `power_on()` 里清 `splash` 太晚，需要在 bind/初始化阶段或 reset_phy
     判定中处理）。
  2. 在 `dsi_phy_7nm.c` 的 `pll->handover` 停止分支，按 PR #341 在
     `dsi_pll_7nm_stop()` 前**同时**调用 `dsi_7nm_phy_save_boot_timing()` 和
     `dsi_7nm_phy_load_boot_timing()`；注意 `dsi_7nm_phy_enable()` 顶部无条件调用的
     `dsi_7nm_phy_load_boot_timing()` 发生在该分支保存之前，若此处只 save 不 load，
     本次 enable 会拿不到刚保存的 ABL/AD296 lane timing，要到下一次 enable 才生效。
  3. 加临时日志：`msm_host->splash`、`boot_stream`、`pll->handover`、
     `DSI_CTRL`/`VID_MODE_EN`、PLL on 状态、`boot_timing[8]`（T_LPX）、
     `byte_clk_rate`/`pixel_clk_rate`、是否执行 `dsi_sw_reset`；确认 bootloader
     实际是 command mode 还是 video mode。
- 判定：若花屏消失/变化，则验证了首次上电 reset 假设；若无变化，也排除该分支并保留日志。

**P1-B：把 10-bit 线性路径与 DSC/面板初始化分离（用户态/内核 A/B）**

- 已知 `0037-01` 已把所有 RGB 从压缩表移除，Denial 仍花屏；但 `0037-01` 并未禁止
  `DRM_FORMAT_XRGB2101010`（XR30）线性格式。下一步可临时在 DPU plane 格式检查/
  `IN_FORMATS` 中拒绝 10-bit `XRGB/ARGB2101010`（或加临时 module_param），迫使
  Denial 用 8-bit `XRGB8888` 线性；配合 v4 的 `0037-02` 日志确认实际 `fmt/mod`。
- 判定：8-bit 线性正常而 10-bit 线性花屏 → 指向 DPU 10-bit fetch/打包→DSC 4:2:2
  输入路径；8-bit 仍花屏 → 指向面板/DSC/首次上电/多平面拓扑。零/低成本：
  先做 `DENIAL_NO_VULKAN=1` 与关闭 render-ahead/redraw 的用户态 A/B（`notes/v74.md` Part 3）。

**P2-A：加 `qcom,dpu-disable-multirect;` 做 DTB A/B（照 erhai `66c44b42d123`）**

- 在 `kaanapali-oneplus-infiniti.dts` 的 `&mdss_mdp` 下加一行，不改代码即可验证
  DPU SSPP multi-rect 配对是否为花屏触发条件（尤其是 Denial underlay+overlay
  多平面/2:2:1 DSC 拓扑）。若有效，定位到具体 plane 拓扑再决定是否保留。

**P2-B：AD296 面板 warm-start/reset 时序加固（【假设】）**

- 对照本调研中其他机型的失败模式：检查首次 prepare 的 `display_off 20 ms` +
  `sleep_in 120 ms` + reset（当前 2 ms/5 ms/25 ms）是否被 DDIC 真正接受；试更长
  reset 保持/高低脉冲（参考 nt37705 250 ms、iceland 先保持 reset 再脉冲）或
  完整 power-cycle；记录 DCS off/sleep/PPS 返回码与 panel 初始化后的状态。
- 注意：`0015` 曾验证过默认 60 Hz 显示正常，说明当前初始化在特定启动/console
  路径可达；需与 Denial 首帧前的调用顺序/模式/panel 状态差异对照。

**P2-C：MDSS 电源循环/复位顺序（低置信度、低成本）**

- 参考 `a302f75ffa` 与 `msm_mdss.c` 中 `eliza/sm8550/sm8475` 的 probe 时
  `dev_pm_genpd_release_boot_on()` + runtime get/put；可临时对 kaanapali 做一次
  等价的 MDSS power-cycle 或 takeover 后再循环，确认是否属于“post-splash 首帧
  残留状态”一类。注意 kaanapali 已有 late_reset/takeover reset，修改前先加寄存器/
  电源状态日志。

**P3：其余参考项**

- 带宽/QoS：若花屏与 DDR/GPU 负载相关，再对照 iceland 的 peak>=average 修复
  （`183c4eb728a1`）和 erhai 的 stock QoS LUT（PLK110 catalog 已同源）。
- 颜色/LUT/CTM：`16dcd7a78a` 的 GC block 已包含；DPU 颜色管线提交与本次花屏形态
  不符，仅作色准排查。
- `PR #341/#342` 合并后应 rebase 到 PLK110；`PR #342` 是双 DSI flush，不适用于
  单 DSI 的 PLK110。

**不建议/需谨慎**：

- 不要仅因为 erhai/iceland 使用 handoff 就给 PLK110 加 `memory-region` +
  `iommu-addresses`：AD296 是 command mode，`dsi_boot_stream_fits()` 要求
  `MIPI_DSI_MODE_VIDEO`，加属性会使 `msm_mdss_boot_display()` 为 true，从而
  跳过 `msm_kms_restart_display()`/`msm_mdss_takeover()` reset，行为变化很大；
  若真要在 command mode 上做 handoff，需要先确认 bootloader 的 MDP/DSI 实际
  状态与 DPU takeover 对 command-mode INTF 的支持。
- 不要重复投入纯 UBWC 格式表方向：`0031`/`0037-01` 真机仍花屏；仅保留“10-bit
  线性”与“用户态 Turnip/Vulkan”两个尚未隔离的变量。

## 4. 开放问题

1. **bootloader 实际 DSI 模式与寄存器状态**：PLK110 首次 `msm_dsi_host_power_on()`
   前 `DSI_CTRL` 的 `ENABLE/VID_MODE_EN` 真值是什么？`pll->handover` 与 PLL 是否
   仍为 on？这决定 `splash` 跳过 `dsi_sw_reset()` 的实际影响，以及是否需要
   PR #341 式改动。
2. **AA601 与 AD296 在同机同 Denial 下的对照**：AA601 在 `FEATURES.md` 记录为
   Denial 正常；确认该记录的 kernel/Denial 版本是否能代表当前 v7.4 环境，并在
   同版本下用 AD296 复测。差异除 4:2:2/10-bit 外，还包括 AA601 驱动路径不执行
   首次 `first_prepare_done` warm off/sleep（该分支仅 AD296/AC180）。
3. **v4 日志中的实际扫描格式**：`0037-01` 全 RGB 去压缩后，Denial 实际是否落到
   `XR30 + LINEAR`？若是，10-bit 线性仍花屏；若仍出现某个压缩路径，说明有其它
   modifier/格式绕过格式表（用 `0037-02` 的 `dpu-plane`/`dpu-sspp` 日志确认）。
4. **multirect 是否实际参与 PLK110 拓扑**：`dpu_kms->use_multirect=true` 下，
   1272 宽单平面通常不满足并行拆分条件，但 Denial 的 underlay/overlay 或共享
    stage 是否被 `dpu_plane_try_multirect_shared()` 配对？用 `qcom,dpu-disable-multirect`
   或 debugfs 的 multirect 状态确认。
5. **面板 reset/warm-start 与 DDIC 内部配置页**：AD296 的 `0x81` PPS 已与 host
   一致，但 page 0x24/0x53/0x07/0x14 等初始化页在 reset/off/sleep/PPS 后的最终值
   是否与厂商一致？是否需要在首次 reset 前延长 off/sleep 或 reset 保持时间？
6. **PR #341 的两个改动各自贡献**：在 SM8750 上它同时做了“首次上电 sw_reset”和
   “保存/加载 boot PHY timing”，PLK110 上应分开 A/B，避免把两者绑定。
7. **带宽/负载相关性**：当前花屏是静态桌面也花屏还是负载相关？若与 GPU/DDR 频率
   相关，再评估 iceland 的 bandwidth vote 修复方向。
8. **既有未决项**：`adfr-min-fps-5` 追加、HS/LP 批处理与 compensation 末包
   `CMD_DMA_SCHED`（见 `notes/display.md` Part 4/5），以及 `0031-panel` 的
   无 modeset 刷新率切换；它们与本次花屏修复应分开验证，不应混为一项。
