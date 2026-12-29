# 上游 PR 准备度评估（OnePlus 15 / infiniti）

日期：2026-12-25（2026-12-29 补充当前基线说明）

> **基线说明（2026-12-29）**：本文是 2026-12-25 的上游准备度评估快照，上游基线为 `perpetua/v7.3` @ `18f06e51e` 与 phonewave `main` @ `01f2aba`。项目内核已于 2026-12-27 迁移到 `perpetua/v7.4`（kernel `7.4.0`，补丁已重基于 `2d4313f7f`，见 [`v74.md`](v74.md) Part 1 与 [`../patches/README.md`](../patches/README.md)），phonewave `main` 也已推进到 `a111eae5a`（见 [`phonewave-offline-check.md`](phonewave-offline-check.md) Part 3）。下文 v7.3 的重复 PR 判定、应用性结果与检查清单保留为当时证据；提交前需在 `perpetua/v7.4` 与当前 phonewave `main` 上重跑。

范围：将本仓库 `patches/` 中 OnePlus 15（PLK110 / infiniti）相关候选补丁与 `denialwm/linux-perpetua`、`denialwm/phonewave` 最新上游对比，给出重复项、依赖、拆分/变基需求、PR 分组与提交前检查清单。本轮只读克隆与临时副本验证，未修改共享内核/phonewave 树或发布镜像，未推送、未开 PR。

## 1. 上游基线与结论摘要

只读临时克隆（经 `https://gh-proxy.com/`）于 2026-12-25：

| 仓库 | 分支 | HEAD |
| --- | --- | --- |
| `denialwm/linux-perpetua` | `perpetua/v7.3`（历史基线；当前为 `perpetua/v7.4`） | `18f06e51ea76794046fc8ad9c080e6f0d93037ef` |
| `denialwm/phonewave` | `main` | `01f2aba85e9a7b5390eb015a11fbf39e64bb8406` |

结论：

- 本地内核补丁系列（`0001`–`0015`、`0017a`、`0018`、`0020`）按顺序仍能**完整、无冲突**应用到上游 `18f06e51e`；phonewave 的 `0003`/`0019`/`0021` 也能直接应用到 `01f2aba`。
- **已有重复 PR，不能重复提交**：`0001` 与 linux-perpetua **PR #302** 完全一致；`0012` 与 **PR #303** 完全一致；`0003` 与 `0019` 被 phonewave **PR #52** 覆盖/取代；`notes/baseband.md` 中的 dmail/tail 改动对应 phonewave **PR #127**（并与 **#55** 重叠）；`notes/audio.md` 中的 phonewave 音频草稿与 **PR #58** 部分重叠；面板输出/AOD 的 phonewave 改动在 **PR #61**。
- **新增可提交项**：内核 `0013`–`0015`、`0017a`、`0018`、`0020`；phonewave `0021`。
- **关键依赖**：`0013`–`0015` 与 `0020` 依赖本地 AD296 基础补丁 `0002`/`0004`/`0005`/`0006`（它们同样尚未进入上游）；`0020` 还依赖 PR #302 和整套 AD296 系列；`0018` 的 DTS 上下文依赖 `0012`（即 PR #303）。`0017a`、`0021` 相互独立。
- `0020` 需要拆分为 fdt-handoff 通用 `*-string`、panel binding、driver 与 DTS 等部分，并把 binding 单独成补丁以消除 checkpatch warning。
- `0017b`（蓝牙 UART 迁移）维持**不提交/不应用**结论（`notes/wireless.md` 已由 stock Android 只读核实 HCI 走 `uart18`/SE18）。
- **后续补充（2026-12-25）**：内核 `0022`（AD296 刷新率切换规则）已合入本地 `plk110` HEAD `55c180ba5`，基于本表的 AD296 前置系列；`0024`（`phone-display-color`）与 `0025`（USB gadget 预设）为 phonewave 待应用补丁，本表未逐项评估。补丁状态以 [`../patches/README.md`](../patches/README.md) 为准。

## 2. 上游近期相关变更与开放 PR

上游 `perpetua/v7.3` 近期与 OnePlus 15 相关的内容（2026-12-25 快照；v7.4 差异见 [`v74.md`](v74.md) Part 1）：

- `a9ed30581`（refresh a static picture at 1 Hz）、`0e905004c`（brightness up to 4094）、`a1e08c21c`（AA601 always-on display）：即 PR #172，已在当前 AA601 驱动中（上游面板文件基线 `484db542f` 与本地 `0002` 基线一致）。
- `18f06e51e`（`drm/msm/dsi: keep the display controller up for the bootloader's stream`）修改了 `dsi_host.c`，但未触及 `0013`/`0014` 的 hunk；`0013` 基于更早的 `dsi_host.c` blob，应用时有行偏移，提交前需在当前 HEAD 重新生成。
- `79403d910`（`devices: infiniti: Accept three dt-schema findings for now`）、`2cb160903`（fingerprint pins）：infiniti 的设备检查与上游 DTS 现状。
- 上游当前面板驱动、DTS、fdt-handoff 均**没有** AD296 / AC180 / native 4:2:2 DSC / FULL_ICH / `*-string` / headset+DMIC / WCN7860 PDC 改动；设备树 `chosen/fdt-handoff` 仍只有 `oplusboot.prjname=24863`，sound 节点只有 speaker 与 WCD capture 链路。

开放 PR 对照：

| 仓库 | PR | 状态 | 与本地候选的关系 |
| --- | --- | --- | --- |
| linux-perpetua | #302 | open | `0001`（prjname 24831）完全重复（diff 相同，仅 1 个文件 +2/-1） |
| linux-perpetua | #303 | open | `0012`（DP audio link）完全重复（diff 相同，+20） |
| linux-perpetua | #250 / #251 | open | suspend-to-idle / Wi-Fi s2idle；修改同一 DTS 的 bootargs 与 pcie0 区域，不影响 `0017a`/`0018` 的节点，合并后仅可能产生行号偏移 |
| phonewave | #52 | open | 含 `0003`（`build-boot.sh` 加入 `infiniti-vendor`）与 `0019` 的完整版本（四个 camera tail profile + sensor profile + role/校准），并有相机/视频编解码代码 |
| phonewave | #58 | open | speakers/microphones/calls 用户态（topology/UCM/voice），部分覆盖 `notes/audio.md` 草稿；未包含 headset/DMIC/DP 设备 |
| phonewave | #127、#55 | open | 基带 dmail/feature-map 与 modem 配置，覆盖 `notes/baseband.md` 中已起草的 tail 改动（#127 与 #55 也相互重叠） |
| phonewave | #61 | open | AA601 120 Hz 与 AOD 的 `outputs.conf`/`ambient-display.json`/udev 规则 |
| phonewave | #93 | open | s2idle 唤醒规则，配合 #250/#251，与本次候选无直接重叠 |

## 3. 候选补丁逐项评估

### 3.1 内核（linux-perpetua）

“单独应用”指直接 `git apply --check` 到上游 `18f06e51e`；“顺序应用”指按本地系列顺序应用到临时克隆。

| 补丁 | 上游是否已有 / 重复 | 上游 HEAD 应用情况 | 前置依赖 | checkpatch（上游 `scripts/checkpatch.pl --no-tree`） | 结论 |
| --- | --- | --- | --- | --- | --- |
| `0001` prjname 24831 | 否；与 PR #302 重复 | 单独通过 | 无 | 0 errors / 0 warnings | 撤销/不提交；等待 #302 合并。`0020` 的 DTS 上下文依赖它 |
| `0002` AD296 panel support | 否 | 单独通过 | 无 | 0 errors / 0 warnings | AD296 系列基础，必须与 `0004`/`0005`/`0006` 一同上游 |
| `0004` AD296 AOD/HBM/gamma/dynamic-float | 否 | 依赖 `0002` 上下文 | `0002` | 0 errors / 0 warnings | 随 AD296 系列提交 |
| `0005` binding allow AD296 | 否 | 单独通过 | `0002`（compatible 说明） | 0 errors / 0 warnings | 随 AD296 系列提交；binding 已独立成补丁 |
| `0006` AD296 remaining display | 否 | 依赖 `0004` 上下文 | `0002`、`0004` | 0 errors / 0 warnings | 随 AD296 系列提交 |
| `0012` DP audio link | 否；与 PR #303 重复 | 单独通过 | 无 | **1 error**（缺少 `Signed-off-by`） | 撤销/不提交；等待 #303。`0018` 依赖其上下文 |
| `0013` native 4:2:2 DSC | 否（上游 `dsi_populate_dsc_params()` 仍 `convert_rgb = 1`，无 `native_422` 分支） | 顺序通过；基线 `dsi_host.c` 旧于 `18f06e51e`，有偏移 | `0002`、`0004`、`0006` | 0 errors / 0 warnings | 保留；在当前 HEAD 重新生成并拆分 panel/dsi_host 部分 |
| `0014` native422 DPU/DSI fix | 否（上游 DPU 仍对 native_422 双倍 bpp / 只在多接口时启用 merge） | 顺序通过（`0013` 之后） | `0013` | 0 errors / 0 warnings | 保留；拆分共享 DPU/DSI 修复与 panel 速率表 |
| `0015` DSC FULL_ICH_PREC | 否（上游 catalog 仅 `DPU_DSC_NATIVE_42x_EN`） | 顺序通过（`0014` 之后，blob 基线匹配 `0014` 结果） | `0013`、`0014` | 0 errors / **1 warning**（commit description 超 75 列） | 保留；折行描述，保持在 `0014` 之后 |
| `0017a` WCN7860 PMU PDC | 否；`wcn7860-pmu` 无 `qcom,qmp`/`qcom,aoss-pdc-config` | 单独通过 | 无 | 0 errors / 0 warnings | **独立可提交**；与 #250/#251 无 hunk 冲突 |
| `0018` audio headset/DMIC | 否；上游 sound 节点只有 speaker/WCD capture，无 WCD Playback/VA Capture/MBHC/USBSS graph | 顺序通过；**单独应用失败**（缺少 `0012` 的 DP 注释上下文） | `0012` 或 PR #303 合并后的上下文 | 0 errors / 0 warnings | 保留；基于 #303 重基或移除对 DP 注释的上下文依赖；与 phonewave #58 协调 |
| `0020` panel universal | 否（上游无 `*-string`、AC180，compatible 仅 aa601） | 单行检查失败；整套顺序通过 | #302（`0001`）、`0002`、`0004`、`0005`、`0006`、`0013`、`0014` | 0 errors / **1 warning**（DT binding 应与驱动/DTS 分开） | 保留但必须拆分；按依赖顺序在其前置合并后提交 |
| `0017b` 蓝牙 UART | — | 不提交 | — | 0 errors / 0 warnings | **拒绝/不应用**（stock Android 只读核实 HCI 在 `uart18`） |

补充：非候选补丁 `0007`（1 warning，行宽 115）与 `0010`（1 warning，commit description 折行）有既有 checkpatch warning；本轮候选清单不包含它们。

### 3.2 Phonewave

| 补丁 / 笔记中的改动 | 上游 main 状态 | 应用/检查结果 | 处理建议 |
| --- | --- | --- | --- |
| `0003` boot tail 引入 VPU firmware | 未合并；但 PR #52 的 `build-boot.sh` 已包含 `qcom/kaanapali/oneplus/infiniti-vendor` | 单独 `git apply --check` 通过；应用后 `zsh -n devices/infiniti/boot/build-boot.sh` 通过 | 不单开 PR；随/等待 #52，若 #52 拆分需保留该 hunk |
| `0019` braun 相机 profile/role | 未合并；PR #52 已添加完整版本（含 `imx709` tail profile、focus/colour 校准、zoom/full-res/HDR） | 单独 `git apply --check` 通过 | 不提交；`0019` 是 #52 的子集/早期草稿，避免重复文件冲突。若需补充只能作为 #52 的增量 |
| `0021` phonewave `tools/phone-charge` | 未合并，无重复 PR | `git apply --check` 通过；应用后 `sh -n tools/phone-charge` 通过；`--help` 返回 2；`image/tests/{phonewave-tail,phonewave-system-programs,stock-firmware-lp}` 全部通过 | **独立可提交 PR** |
| `notes/audio.md` 中的 phonewave 草稿（`OnePlus-15.m4`、`build-boot.sh`、UCM、`voice.toml`） | 共享树未提交；PR #58 已起草 speaker + AMIC + Voice Call 部分 | 本地无对应 `patches/` 文件，无法单独应用检查 | 不新开重复 PR；与 #58 协调，headset/DMIC/DP 作为 0018 + #303 合并后的后续增量 |
| `notes/baseband.md` 中的 dmail/feature-map/tail 改动 | PR #127 已开；PR #55 范围更大，与 #127 重叠 | 本地无对应 `patches/` 文件 | 不新开 PR；由 #127/#55 处理 |
| 面板 phonewave 配置（`outputs.conf`/AOD） | PR #61 已开（AA601 120 Hz + AOD） | 无本地补丁 | 与 `0020` 协调：PR #61 的 `mode=DSI-1,1272,2772,120000` 只覆盖 AD296/AA601，不适用于 AC180（1264x2780@120 Hz） |

## 4. 依赖关系与拆分/变基要求

内核补丁依赖链：

```text
PR #302 (0001 prjname) ─┐
0002 (AD296 panel) ─┬─ 0004 ─ 0006 ─ 0013 ─ 0014 ─ 0015
0005 (AD296 binding)┘                     │
                                          └─ 0020 (还需 #302、0002/0004/0005/0006、0013/0014)
PR #303 (0012 DP link) ── 0018 (audio；否则需重基去掉 DP 注释上下文)
0017a (WCN7860 PDC) ── 独立
```

具体要求：

1. **`0013`/`0014` 拆分与重新生成**：两者都同时改共享 `drm/msm` 代码与 panel 驱动。
   - `0013`：拆出 `drivers/gpu/drm/msm/dsi/dsi_host.c` 的 native 4:2:2 支持；panel 侧 `native_422` 配置随 AD296 驱动。基于当时 `perpetua/v7.3` 重新 `format-patch`（当时 blob 基线早于 `18f06e51e`；v7.4 重基后见 [`v74.md`](v74.md) Part 1）。
   - `0014`：拆出共享 `dpu_encoder.c`/`dpu_hw_dsc_1_2.c`/`dsi_host.c` 的修复；panel `oneplus_aa601_rates` 的 vtotal 调整并入 panel 侧。保持 `0014` 在 `0013` 之后。
   - `0015`：依赖 `0014` 的 `dpu_hw_dsc_1_2.c` 基线；只折行 commit description，不改代码。
2. **`0018`**：当前依赖 `0012` 引入的 DP 注释作为 hunk 上下文。若 #303 先合并则可直接生效；否则重基并去掉该上下文依赖，保持 DTS 改动独立。
3. **`0020` 拆分**（建议至少 4 个提交）：
   - `fdt-handoff`：`arch/arm64/kernel/fdt-handoff.c` + `Documentation/devicetree/bindings/arm/fdt-handoff.yaml` 的 `*-string` 通用支持（该改动对其它设备也有用）。
   - panel binding：`oneplus,infiniti-aa601.yaml` 增加 AC180/三 compatible 与 `oneplus,panel-name`。
   - panel driver：`panel-oneplus-infiniti-aa601.c` 的检测逻辑与 AC180 支持。
   - DTS：`panel-name-string` 节点、compatible 列表、`model`。
   必须在 #302 与 AD296 系列（`0002`/`0004`/`0005`/`0006`/`0013`/`0014`）合并后提交，或作为显式 stacked PR。
4. **`0017a`**：无需拆分；若 #250/#251 先合并，重新生成以免行号偏移。
5. **phonewave `0021`**：无依赖，直接针对 `main`；README 的 `tools/` 行上下文匹配当前 main。

## 5. 建议的 PR 分组、标题与描述要点

以下标题/描述均不含个人路径、设备序列号或本地环境信息；实际提交时以 `git format-patch` 的提交信息为准。

### 内核 PR 组

1. **`fdt-handoff: carry a bootloader string into a device tree property`**
   - 内容：`0020` 的 fdt-handoff `*-string` 驱动与 binding 部分。
   - 描述：bootloader 命令行中的面板名只取 `stock-delimiter` 之前的部分写入 `oneplus,panel-name`，不复制 `PanelID`/序列号；说明 `stock-delimiter` 对含敏感尾随字段的必要性。
   - 验证：`devices/handoff/test`（含新 `*-string` 用例）、`devices/check`。

2. **`drm/panel: oneplus-infiniti: add AD296 panel support`**（可 stacked 包含共享 DSC 修复）
   - 内容：`0002`、`0004`、`0005`、`0006`，以及 `0013`/`0014` 的 panel 部分；若维护者接受，可先拆出共享 DSC 修复 PR：
     - `drm/msm: support native 4:2:2 DSC and full ICH precision`（`0013`/`0014` 的共享 dsi/dpu 部分 + `0015`）。
   - 描述要点：AD296 使用 vendor native 4:2:2 PPS（`bits_per_pixel = 16 << 4`、`native_422`），修正 DPU/DSI 的 bpp 与链路速率计算；FULL_ICH_PREC 通过 `DPU_DSC_FULL_ICH_PREC` 门控并仅对 >8 bpc 生效；AA601 路径保持 RGB DSC 不变。说明共享 DPU/DSI 改动影响其它 Kaanapali/SM8750 设备，建议在另一台设备或至少编译/显示回归后提交。
   - 验证：checkpatch、dtbs、AD296 真机启动/刷新率/AOD 回归；若共享改动单独成 PR，需额外说明其它面板/设备的影响面。

3. **`drm/panel: oneplus-infiniti: runtime panel detection and AC180 support`**
   - 内容：`0020` 的 panel binding、driver 检测/AC180、DTS（不含 fdt-handoff 通用部分）。
   - 描述要点：通过 bootloader 面板名优先识别 AA601/AD296/AC180，缺失时回退 compatible 并给出明确告警；AC180 仅 120 Hz（1264x2780，slice 632x20）；AC180 未提供 AOD/低功耗/AD296 专属 sysfs，返回 `-EOPNOTSUPP`。明确标注 AC180 尚未真机验证、AA601/AD296 需回归。
   - 依赖：在 #302、AD296 PR、fdt-handoff `*-string` PR 之后。

4. **`arm64: dts: qcom: kaanapali-oneplus-infiniti: add WCN7860 PMU PDC config`**
   - 内容：`0017a`。
   - 描述要点：按 stock `qcom,pdc_init_table` 增加 S2J1 的 `qcom,qmp`/`qcom,aoss-pdc-config`，与 nx809j/erhai 同平台做法一致；独立电源修复，不包含蓝牙 UART 改动。
   - 验证：dtbs/`devices/check`；可选真机 Wi-Fi 回归。

5. **`arm64: dts: qcom: kaanapali-oneplus-infiniti: add headset and DMIC audio paths`**
   - 内容：`0018`；基于 PR #303 或重基后提交。
   - 描述要点：补 WCD939x HPH/MBHC、codec↔USBSS graph、WCD Playback 与 VA Capture 链路、dmic pinctrl/routing、禁用未用 WSA macro；说明与 phonewave PR #58 的用户态拓扑/UCM 关系（headset/DMIC 用户态是后续增量）。
   - 验证：dtbs/`devices/check`、checkpatch、真机声卡/UCM 验证。

### Phonewave PR 组

6. **`tools: add phone-charge`**
   - 内容：`0021`（`tools/phone-charge` + `README.md` 注册）。
   - 描述要点：只读诊断工具，支持 host SSH 与 `--local`/`PHONE_CHARGE_ROOT`，不写入充电状态；说明其作为快充/协议测试矩阵的统一入口。
   - 验证：`sh -n`、`--help`、伪造 sysfs 快照/逐秒模式、`image/tests/` 全部通过。

### 不单独提交，等待现有 PR

- `0001` → 等 PR #302。
- `0012` → 等 PR #303。
- `0003`、`0019` → 等/并入 phonewave PR #52。
- `notes/baseband.md` 的 dmail/feature-map → PR #127/#55。
- `notes/audio.md` 的 phonewave 音频草稿 → 与 PR #58 协调；headset/DMIC/DP 用户态在 `0018`/#303 落地后作为增量。
- phonewave 面板输出/AOD → 与 PR #61 协调；注意 AC180 分辨率/刷新率与现有 `outputs.conf` 的差异。
- `0017b` → 不提交。

## 6. PR 前检查清单

以下为提交前应执行的检查；本轮已完成项在第 7 节列出，未完成项需在构建机/真机上补齐。

### 内核（linux-perpetua）

- [ ] 在干净 `perpetua/v7.4` 上按依赖顺序 `git apply --check`（2026-12-25 已在 v7.3 @ `18f06e51e` 验证整套与单补丁；v7.4 重基后的验证见 [`v74.md`](v74.md) Part 1）。
- [ ] `scripts/checkpatch.pl --no-tree`（或 `--strict`）检查最终 patch：目标 0 errors / 0 warnings（已确认 `0013`/`0014`/`0017a`/`0018` 0/0；`0015` 需折行描述；`0020` 拆 binding 后消除 warning）。
- [ ] 构建：`ARCH=arm64 LLVM=1 devices/config infiniti <OBJDIR>` + `make ARCH=arm64 LLVM=1 O=<OBJDIR> dtbs`（确认 DTS 编译）。
- [ ] `devices/check infiniti <OBJDIR> [BASE]`（dt-schema 与设备注册检查；如新增 `dt-schema.known` 条目需说明原因）。
- [ ] fdt-handoff `*-string` 变更额外运行 `devices/handoff/test`。
- [ ] 完整构建 `Image`、`modules` 与 infiniti boot 镜像；启动验证 AD296（显示、5 档刷新率、AOD/亮度）、AA601 回归；AC180 需真机或标注未验证。
- [ ] 共享 DPU/DSI 改动（`0013`/`0014`/`0015`）做其它 Kaanapali/SM8750 设备或至少编译回归，确认 `DPU_DSC_FULL_ICH_PREC` 只对声明该 feature 的 DSC 块生效。
- [ ] 检查提交信息与 DTS：无本地路径、设备序列号、`PanelID`/`PanelSN`；`oneplus,panel-name` 仅保留第一个 `:` 之前的内容。
- [ ] 检查是否与已合并的 PR #250/#251/#302/#303 产生行号/上下文偏移，必要时 rebase 重新生成。

### Phonewave

- [ ] `git apply --check`（已对 `01f2aba` 验证 `0003`/`0019`/`0021` 通过）。
- [ ] `sh -n tools/phone-charge`；`zsh -n devices/infiniti/boot/build-boot.sh`。
- [ ] `sh image/tests/phonewave-tail`、`sh image/tests/phonewave-system-programs`、`sh image/tests/stock-firmware-lp`（本轮在临时副本应用补丁后均通过）。
- [ ] `tools/phone-charge --help` 返回 2；`PHONE_CHARGE_ROOT` 伪造根下快照与 `SECONDS` 逐秒模式输出正常（已有静态记录，提交前可复核）。
- [ ] 检查 shell 脚本无个人路径/序列号；README 的 `tools/` 列表与补丁一致。
- [ ] 对 #52/#58/#61/#127 的当前 head 复核是否已合并本补丁内容，避免重复或冲突。

## 7. 本轮验证记录

在临时目录完成，未修改共享源码树/发布目录：

- **内核整套顺序应用（历史 v7.3 验证，2026-12-25）**：在 `perpetua/v7.3` @ `18f06e51e` 的临时克隆中按 `0001 → 0002 → 0004 → 0005 → 0006 → 0007 → 0008 → 0009 → 0010 → 0011 → 0012 → 0013 → 0014 → 0015 → 0017a → 0018 → 0020` 应用，全部成功，共修改 15 个文件（+2293/-76）。
- **单补丁 `git apply --check`**：`0001`、`0002`、`0005`、`0012`、`0013`、`0017a` 可直接通过；`0004`/`0006`/`0014`/`0018`/`0020` 依赖前置上下文，需按顺序应用（已在整套顺序中验证）。
- **checkpatch（上游脚本 `--no-tree --terse`）**：`0001`/`0002`/`0004`/`0005`/`0006`/`0008`/`0009`/`0011`/`0013`/`0014`/`0017a`/`0017b`/`0018` 无输出（0/0）；`0007` 1 warning（行宽）；`0010` 1 warning（描述折行）；`0012` 1 error（缺少 Signed-off-by）；`0015` 1 warning（描述折行）；`0020` 1 warning（binding 应单独成补丁）。
- **Phonewave**：在 `main` @ `01f2aba` 临时克隆中应用 `0019`、`0021`、`0003` 均成功；`sh -n tools/phone-charge`、`zsh -n devices/infiniti/boot/build-boot.sh` 通过；`tools/phone-charge --help` 返回 2；`image/tests/phonewave-tail`（all checks pass）、`phonewave-system-programs`（all checks pass）、`stock-firmware-lp`（all passed）通过。
- **未执行**：本轮终端环境没有 dtc、dt-schema 与已配置的内核构建目录，未运行完整 `dtbs`/`devices/check` 与内核编译；需要在具备构建环境的机器上按第 6 节补齐。未做真机验证。
