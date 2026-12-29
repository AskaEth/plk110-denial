# extroot debug v5 多方向诊断镜像构建（M67）

最后更新：2026-12-29（补历史快照标注；原构建日期 2026-12-28）

> **历史快照 / 诊断变体（2026-12-29 标注）**：v5a–f 均为临时单变量诊断变体，已被 v6 真机 bringup 取代；v6 以 v5d（`f58332f47`，`qcom,dpu-disable-multirect`）为基线再禁用 `mdss_dp0`。当前真机事实以 [`extroot-v6-bringup.md`](extroot-v6-bringup.md) 与 [`extroot-v6-build.md`](extroot-v6-build.md) 为准。下文 6 个变体的定义、补丁、哈希、静态验证与刷写步骤保留作历史证据。

范围：纯离线构建与静态验证，未接触真机/SSD、未 push、未改写已有 normal v74 / v2 / v3 / v4
产物。在 WSL 中基于 `linux-perpetua-v74` `plk110` HEAD `96936b752` 的 v4 诊断基线
（`0030` + `0031-dpu` + `0037-01` + `0037-02`，worktree 提交 `f57b2704`）建立新的隔离
git worktree（`$WORKSPACE/tmp-m67/linux-perpetua-m67`）与新的共享增量构建树
（`$WORKSPACE/build-infiniti-v74-extroot-v5`），在其上为 6 个单变量方向各建一个分支/提交，
分别构建 6 个 extroot debug v5 启动镜像。所有构建导出
`KBUILD_BUILD_USER=AskaEth`、`KBUILD_BUILD_HOST=perpetua`，镜像内核版本横幅统一为
`Linux version 7.4.0 (AskaEth@perpetua)`。

> **重要：这 6 个都是临时诊断变体，不是最终修复方案。** 每个变体相对 v4 只改一个变量，并保留
> v4 的 `0037-02` 显示调试日志（`dpu-plane` / `dpu-sspp` / `dpu-vid` / `dpu-dsc` / `dsi-*`），
> 用于用户下午逐个刷机定位花屏方向；互相是并列 A/B，**不要叠加理解**，任一方向的补丁都应
> 单独基于 v4 基线应用。

## 0. 变体总览与产物名

| 变体 | 启动镜像（`releases/local-infiniti-v74-extroot-v5/`） | 相对 v4 的唯一变量 | 源码补丁（基于 v4 基线） | 主要预期日志特征 |
| --- | --- | --- | --- | --- |
| v5a | `boot-debug-extroot-v5a-reset.img` | PLK110 首次上电禁用 splash 旁路，强制走 `dsi_sw_reset()` 与 PHY reset（PR #341 风格） | `patches/0038-v5a-dsi-force-reset-on-first-poweron.patch` | 新增 `dsi-reset: splash=0 boot_stream=0 sw_reset=1` |
| v5b | `boot-debug-extroot-v5b-phytiming.img` | handover 停 PLL 前保存并加载 bootloader PHY lane timing（PR #341 风格，非 boot_stream 分支） | `patches/0038-v5b-dsi-phy-save-load-boot-timing.patch` | 新增 `dsi-phy: handover save+load boot timing t_lpx=...` |
| v5c | `boot-debug-extroot-v5c-8bit.img` | 扫描格式列表移除全部 10-bit RGB（XR30/AR30/AB30/XB30 及 10-10-10-2），只保留 8-bit RGB + YUV | `patches/0038-v5c-dpu-8bit-only-scanout-formats.patch` | `dpu-plane` 中 RGB 只应出现 `XR24`/`AR24` 等 8-bit，不出现 `XR30`/`AB30` |
| v5d | `boot-debug-extroot-v5d-nomultirect.img` | PLK110 DT `&mdss_mdp` 加 `qcom,dpu-disable-multirect;`（参考 erhai `66c44b42d123`） | `patches/0038-v5d-dts-disable-dpu-multirect.patch` | `dpu-sspp` 日志 `multirect=0/0`（或不再出现 multirect 配对） |
| v5e | `boot-debug-extroot-v5e-mdsspc.img` | `qcom,kaanapali-mdss` 加入 probe 时 MDSS 域 power-cycle quirk（参考 SM8475/SM8550 `a302f75ffa`） | `patches/0038-v5e-mdss-kaanapali-power-cycle-quirk.patch` | 新增 `mdss: post-splash power-cycle quirk` |
| v5f | `boot-debug-extroot-v5f-panelreset.img` | AD296 首次 warm-start 复位保持由 5 ms 延长到 250 ms（保留 0013 的 off/sleep 序列） | `patches/0038-v5f-ad296-panel-reset-250ms.patch` | 新增 `panel reset: 250 ms hold` |

共享 `init_boot-extroot.img` 复用 v4 同一镜像（SHA-256
`32e7574739fb1b2303fd8acd31a2d4ac9de1507f0de24c45400a7d2df4c43f9c`，未重建）。

## 1. 背景与实验设计

- v3（`0030` + `0031-dpu`）与 v4（`0037-01` 全部 RGB 强制 LINEAR + `0037-02` 显示调试日志）
  真机仍花屏但系统可正常启动。M66 调研（`notes/display-upstream-survey.md`）给出的高相关
  方向集中在：首次上电 DSI/PHY reset 与 bootloader PHY lane timing（PR #341）、10-bit 线性
  扫描路径、DPU multirect、MDSS 上电循环 quirk、AD296 warm-start/reset 时序。
- 本任务把上述候选拆成 6 个独立单变量变体，每个都在 v4 基础上只改一处，便于真机一次只看
  一个变量：
  1. **v5a（首次上电强制 reset）**：PLK110 DTS 无 `memory-region` → `boot_stream=false`，
     但 `msm_dsi_host_register()` 仍置 `splash=true`，导致首次 `msm_dsi_host_power_on()`
     跳过 `dsi_sw_reset()`、`msm_dsi_host_reset_phy()` 也因 `splash` 提前返回。v5a 对
     machine compatible `oneplus,infiniti` 不置 splash，使首次上电走完整 controller/PHY
     reset。
  2. **v5b（boot PHY timing 保存/加载）**：`pll->handover` 为真但 `clk_req->boot_stream`
     为假（PLK110 实际路径）时，原代码只停 bootloader PLL 而不保存/恢复其 PHY lane timing；
     `dsi_7nm_phy_enable()` 顶部的无条件 `load_boot_timing()` 又发生在保存之前。v5b 在
     `dsi_phy_hw_v4_0_is_pll_on()` 分支停 `dsi_pll_7nm_stop()` 前同时调用
     `dsi_7nm_phy_save_boot_timing()` 与 `dsi_7nm_phy_load_boot_timing()`，让本次 enable
     即使用 bootloader 的 lane timing。
  3. **v5c（8-bit only 扫描格式）**：v4 只禁了 RGB UBWC，仍允许 10-bit 线性
     `XR30/AR30/AB30/XB30`。v5c 从 `plane_formats[]` / `plane_formats_yuv[]` 删除
     `ARGB2101010`、`XRGB2101010`，并从 `mdp_formats[]` 删除全部 10-bit RGB 线性表项
     （`BGRA1010102`/`RGBA1010102`/`ABGR2101010`/`ARGB2101010`/`XRGB2101010`/
     `BGRX1010102`/`XBGR2101010`/`RGBX1010102`），保留 8-bit RGB 与 YUV。
  4. **v5d（禁用 DPU multirect）**：在 `kaanapali-oneplus-infiniti.dts` 的 `&mdss_mdp`
     下加 `qcom,dpu-disable-multirect;`，使 `dpu_kms->use_multirect=false`，排除 Denial
     underlay+overlay 多平面/两阶段拓扑触发 SSPP multirect 配对导致花屏的可能。
  5. **v5e（MDSS 域 power-cycle）**：把 `msm_mdss.c` probe 时对 eliza/sm8550/sm8475 的
     `dev_pm_genpd_release_boot_on()` + 一次 runtime get/put 扩展到
     `qcom,kaanapali-mdss`，首次使用时重新上电 MDSS 域，清除 bootloader/splash 残留状态。
  6. **v5f（AD296 复位保持 250 ms）**：`oneplus_aa601_reset()` 仍保留首次 prepare 的
     display-off 20 ms + sleep-in 120 ms（`0013` 序列），仅把 reset 脉冲保持从 5 ms 延长到
     250 ms（参考 vili nt37705 250 ms、iceland reset 保持经验），测试 DDIC 是否因短复位而
     未真正退出/重置状态。

## 2. 输入、补丁与隔离环境

环境：WSL（root，经 SSH + `wsl -d <distro> -u root` 调用），`$WORKSPACE` 为 WSL 工作区根目录，
工具链 `. $HOME/kernel-env.sh`，`TOOLS_PATH=$WORKSPACE/tools`。

| 项目 | 值 |
| --- | --- |
| 内核基线 | `$WORKSPACE/linux-perpetua-v74`，分支 `plk110`，HEAD `96936b752b5033e0c3977fd76b00c975b40eca60`，release `7.4.0` |
| v4 基线提交 | `f57b2704d45f6f0ba8d89777cbb6160579789ee4`（= `96936b752` + `0030` + `0031-dpu` + `0037-01` + `0037-02`） |
| 构建用隔离 worktree | `$WORKSPACE/tmp-m67/linux-perpetua-m67`（`git worktree add --detach ... f57b2704` 后为每变体建分支） |
| 变体分支 | `m67-v5a-reset` `00b49f67b`；`m67-v5b-phytiming` `51e62cc02`；`m67-v5c-8bit` `2ba47610d`；`m67-v5d-nomultirect` `f58332f47`；`m67-v5e-mdsspc` `893ae90f1`；`m67-v5f-panelreset` `eb7808dd5` |
| Phonewave | `$WORKSPACE/phonewave-main`，分支 `infiniti-main`，HEAD `8b505d8`，干净 |
| Tail 暂存 | `$WORKSPACE/tmp-m53/tail-stage`（复用 v74/v2/v3/v4 同一份，含 `OnePlus-15-tplg.bin`） |
| Stock boot 模板 | `$WORKSPACE/vault/infiniti/stock/boot.img` |
| Init_boot | `$WORKSPACE/releases/local-infiniti-v74-extroot-v4/init_boot-extroot.img`，SHA-256 `32e7574739fb1b2303fd8acd31a2d4ac9de1507f0de24c45400a7d2df4c43f9c`（与 v2/v3/v4 相同，复用不重建） |
| 补丁/脚本副本 | `$WORKSPACE/tmp-m67/patches` 与 `$WORKSPACE/tmp-m67/scripts` 复制自 `tmp-m65`（与项目提交一致） |
| 新共享构建树 | `$WORKSPACE/build-infiniti-v74-extroot-v5`（全新；首次 v5a 全量编译，v5b–v5f 增量编译） |
| 新输出目录 | `$WORKSPACE/releases/local-infiniti-v74-extroot-v5` |

隔离说明：6 个变体只以独立分支/提交存在于 `tmp-m67/linux-perpetua-m67`；共享
`linux-perpetua-v74` 未改动；未触碰 `tmp-m55`/`tmp-m64`/`tmp-m65` 的 worktree/脚本/日志，
未触碰 `phonewave-main`、已有 normal/debug/v2/v3/v4 输出与构建目录。`0031-panel` 未应用。

## 3. 构建命令

Wrapper `$WORKSPACE/tmp-m67/run-debug-extroot-v5.sh`（传入 variant label 与分支名）：

```sh
#!/bin/bash
set -euo pipefail
source $HOME/kernel-env.sh
export TOOLS_PATH=$WORKSPACE/tools
export WORKDIR=$WORKSPACE
export DEVICE=infiniti
export KERNEL_SRC=$WORKDIR/tmp-m67/linux-perpetua-m67
export BUILD_DIR=$WORKDIR/build-infiniti-v74-extroot-v5
export DEBUG_BUILD_DIR=$BUILD_DIR
export DEBUG_CONFIG=$WORKDIR/tmp-m67/scripts/infiniti-debug.config
export PHONEWAVE_DIR=$WORKDIR/phonewave-main
export TAIL_DIR=$WORKDIR/tmp-m53/tail-stage
export VAULT_DIR=$WORKDIR/vault/infiniti
export STOCK_BOOT=$WORKDIR/vault/infiniti/stock/boot.img
export OUTPUT_DIR=$WORKDIR/releases/local-infiniti-v74-extroot-v5
export JOBS=12
export KBUILD_BUILD_USER=AskaEth
export KBUILD_BUILD_HOST=perpetua

variant=$1
branch=$2
cd "$KERNEL_SRC"
git checkout -q "$branch"
[ -z "$(git status --porcelain)" ] || { echo "dirty worktree" >&2; exit 1; }

if [ ! -f "$BUILD_DIR/.config" ]; then
  cd "$WORKDIR/tmp-m67"
  ./scripts/build-boot-local.sh --build-kernel --variant debug \
    --extra-config "$WORKDIR/tmp-m67/scripts/infiniti-external-root.config" \
    --variant-suffix "-extroot-$variant"
else
  make -C "$KERNEL_SRC" -j"$JOBS" ARCH=arm64 LLVM=1 O="$BUILD_DIR" Image modules
  cd "$WORKDIR/tmp-m67"
  ./scripts/build-boot-local.sh --variant debug \
    --extra-config "$WORKDIR/tmp-m67/scripts/infiniti-external-root.config" \
    --variant-suffix "-extroot-$variant"
fi
```

实际执行（逐个变体串行，均在共享增量构建树；每次构建后立即运行
`$WORKSPACE/tmp-m67/verify-v5.sh <label>` 保存该变体的静态证据后再切下一个分支）：

```sh
cd $WORKSPACE/tmp-m67
./run-debug-extroot-v5.sh v5a-reset m67-v5a-reset > build-v5a.log 2>&1
# ... v5b-phytiming / v5c-8bit / v5d-nomultirect / v5e-mdsspc / v5f-panelreset
```

## 4. 产物与哈希

`$WORKSPACE/releases/local-infiniti-v74-extroot-v5/` 顶层包含 6 个启动镜像、共享
`init_boot-extroot.img`、`README.md` 与 `SHA256SUMS`，并保留 6 个变体目录
`debug-extroot-v5a-reset/`、`debug-extroot-v5b-phytiming/`、`debug-extroot-v5c-8bit/`、
`debug-extroot-v5d-nomultirect/`、`debug-extroot-v5e-mdsspc/`、
`debug-extroot-v5f-panelreset/`（各含 `artifacts/{Image,kernel.config,System.map,Module.symvers}`、
`tail.erofs`、`evidence/`、`modules-root/`、`manifest.json` 与变体自身 `SHA256SUMS`）。

| 变体 | 启动镜像（均 100,663,296 B） | boot img SHA-256 | Image（大小 / SHA-256） | System.map SHA-256 | tail.erofs SHA-256 |
| --- | --- | --- | --- | --- | --- |
| v5a | `boot-debug-extroot-v5a-reset.img` | `2387aed552024dde888f9c3cf918059909cf44f3b2aaf5fc257f0ccb66e201e8` | 53,565,952 / `fefc9e850b019460c19ffd14b48083410a9ba32f7039d10c7856f55708a8a721` | `c1ea91becd52abc3775f422ee11c3b804d8d1386a38f253ed56de59a2e407c31` | `916965cb61457fe50e00bffb7736a2b667408b89633665a009c1870117ae03f8` |
| v5b | `boot-debug-extroot-v5b-phytiming.img` | `a314e1f2483f1def748847ed12b103d3f2626224803577701c8c634ab095927f` | 53,565,952 / `a3fbdcfcb914ab757b9256a93763e52508df0d88958ff8b908285b1354163b11` | `786d1e37f4f21150d351fbfaa11854f6696db3e504c361c2244135c549bc9b9f` | `9beaec65eca3825c66fda335f7a90b9c2085297650dea3cafc879c87ebc1897f` |
| v5c | `boot-debug-extroot-v5c-8bit.img` | `a100b4f98e161cbb7622e19c1095a040449ce2ab3466d06785a9f38ff60bc075` | 53,500,416 / `7981af7a1fd1ac4c9254bf458751e95714e27bf4cb2e491a3bfdb18fa67860f4` | `a5f0d00aa42711fd21168e23a0e8291cfd9407ca77fd2929bc92ce09c0641e0b` | `5fe4dfc11d1fab13853a54c3eed6e64ba2bbb75acfb632a2f93fadb10c8fa3d8` |
| v5d | `boot-debug-extroot-v5d-nomultirect.img` | `f935736364d488101e4a679a1c55d77cfb49f22a616c9df39c91956890bfcbde` | 53,565,952 / `d631165d033cc5edd68c371af2ff177c1ebe0ab733d1234f3df79e78ee525cfe` | `583a0cece5e8a2da4f78ee9fe57b4c62725ae405944bfe224b82a9c0e1483454` | `7b1e4946fc0d205da7411a59a6bc4fca0e71ff29bd5c64c7872b1a724aaa8306` |
| v5e | `boot-debug-extroot-v5e-mdsspc.img` | `2b2f87569e311188d21cc73b2ff0818d95a6675899305f43b82ae66c50d77a61` | 53,565,952 / `a00e3c70d2cd1f836befaa654eafb518b277c7b98768818827c703e15a2743a5` | `769c3b73d5a96eff5b4c7674a75571eaa3becc6da1facba4a1d0bcc5ee30e6c2` | `0d6be475740da83d0ca5e00359e811c0654459c5d69fccd3a326aeac3101d23b` |
| v5f | `boot-debug-extroot-v5f-panelreset.img` | `3e37a39cb80e9d40d802d2545c17256aae61f40444667af03874487328b79a16` | 53,565,952 / `bedb5cb2d4f75210b2ebf418138006804402a5452b754d3ca0a253584df5979e` | `4e642715e99ca828f79cf05c959ec1e62cea77263ae78bc412ce3281edbd780d` | `ca5c2a3ec0595011f4380f9f63bbb910e348c24b5cde8b64fd658c3e519a7e74` |

- 所有变体的 `artifacts/kernel.config`（263,347 B）逐字节相同，SHA-256
  `1149949ea40337cd086fa448ff2ca8b0ad7e8cb05d4dafe943ead483bb7226f2`（与 v4 相同）。
- 顶层 `SHA256SUMS`（7 项：6 个 boot img + `init_boot-extroot.img`）与 6 个变体目录内的
  `SHA256SUMS`（4 项：Image、kernel.config、tail.erofs、boot img）全部 `sha256sum -c` 通过；
  顶层与变体目录内 boot img `cmp` 一致。
- 共享 `init_boot-extroot.img` 复用 v4 产物，SHA-256
  `32e7574739fb1b2303fd8acd31a2d4ac9de1507f0de24c45400a7d2df4c43f9c`（与 v2/v3/v4 逐字节相同，
  未重建）；`README.md` SHA-256 `617142db98d1e0cd9d3cff17b8a3d8b006f9b41da0e5e9639397e81bc35a6f87`。
- 6 个变体 `manifest.json` 依次为 v4 同结构（`release 7.4.0`、`device infiniti`、
  `variant debug-extroot-v5*`、`extra_config .../infiniti-external-root.config`），SHA-256：
  v5a `4c464f14...`、v5b `289b92cc...`、v5c `83f71504...`、v5d `3c2f83b7...`、v5e `b760538d...`、
  v5f `7df8b3bd...`。

对应源码补丁（均基于 v4 基线 `f57b2704`，可直接 `git am`）与哈希：

| 补丁 | 提交 | SHA-256 |
| --- | --- | --- |
| `patches/0038-v5a-dsi-force-reset-on-first-poweron.patch` | `00b49f67b` | `482c63a04b1f42d5ac531cca259061ccba4f7b8cf32d6313d71263e5900f0d5d` |
| `patches/0038-v5b-dsi-phy-save-load-boot-timing.patch` | `51e62cc02` | `8aaa386497b3b94725f79264002c59b0ad1616b9ee98f015344d19824738c34b` |
| `patches/0038-v5c-dpu-8bit-only-scanout-formats.patch` | `2ba47610d` | `dfc69de958ffc5371f6be937e677cfa911a183a2fdd7d58abac7554fc89ce8dd` |
| `patches/0038-v5d-dts-disable-dpu-multirect.patch` | `f58332f47` | `e5928684ffa2fcf5b27fd6aae8b13512c25b5e49f779cfaec2a2d929a60c3cee` |
| `patches/0038-v5e-mdss-kaanapali-power-cycle-quirk.patch` | `893ae90f1` | `ad484a06cca74a600fbe935f65cbabfcb29faf51fbc7e68fd237bbf8d675ddfb` |
| `patches/0038-v5f-ad296-panel-reset-250ms.patch` | `eb7808dd5` | `6200941ea44a98e292f7d9b34d692d26154dddea520152affe4efb89bb518031` |

WSL 临时产物保留在 `$WORKSPACE/tmp-m67/`：`linux-perpetua-m67` worktree（6 个分支）、`scripts/`、
`patches/`、`patches-v5/`、`run-debug-extroot-v5.sh`、`build-v5a.log`–`build-v5f.log`、
`verify-v5.sh`、`verify-v5*.out`、`disasm-v5b-*.txt`、`disasm-v5e-*.txt`、`disasm-v5f-*.txt`、
`README-v5.md`。Termux 侧仅修改本笔记与 `patches/0038-*.patch`。

## 5. 静态验证

每个变体构建后、切换到下一个分支前立即运行
`$WORKSPACE/tmp-m67/verify-v5.sh <label>`（结果分别保存为
`verify-v5a-reset.out`、`verify-v5b-phytiming.out`、`verify-v5c-8bit.out`、
`verify-v5d-nomultirect.out`、`verify-v5e-mdsspc.out`、`verify-v5f-panelreset.out`）。

### 5.1 全部变体共同项

- **构建源树**：构建时 `tmp-m67/linux-perpetua-m67` 处于对应分支提交且 `git status` 干净
  （v5a `00b49f67b`、v5b `51e62cc02`、v5c `2ba47610d`、v5d `f58332f47`、v5e `893ae90f1`、
  v5f `eb7808dd5`，共同基线 `f57b2704`）。
- **内核横幅**：6 个 `artifacts/Image` 均包含
  `Linux version 7.4.0 (AskaEth@perpetua)`（构建 wrapper 显式导出
  `KBUILD_BUILD_USER=AskaEth`、`KBUILD_BUILD_HOST=perpetua`）。
- **配置**：每个变体 `artifacts/kernel.config` 与 v4 `kernel.config` 逐字节相同
  （`1149949e...`）；相对正常 v74 debug 的 `diff -u` 恰为 9 项（18 行 `+/-`，与 v2/v3/v4 一致）：
  `CONFIG_BUILTIN_DTB_NAME`（`qcom/kaanapali-oneplus-infiniti` →
  `qcom/kaanapali-oneplus-infiniti-extroot`）、`CONFIG_BATTERY_QCOM_BATTMGR` `m→y`、
  `CONFIG_USB_UAS` `m→y`、`CONFIG_QCOM_PIL_INFO` `m→y`、`CONFIG_QCOM_RPROC_COMMON` `m→y`、
  `CONFIG_QCOM_Q6V5_COMMON` `m→y`、`CONFIG_QCOM_Q6V5_PAS` `m→y`、`CONFIG_QCOM_SYSMON` `m→y`、
  `CONFIG_QCOM_QMI_TMD` `m→y`。
- **模块/内建**：6 个变体 `modules.builtin` 均包含 `uas.ko`、`qcom_battmgr.ko`、
  `qcom_pil_info.ko`、`qcom_q6v5_pas.ko`、`qcom_sysmon.ko` 等内建项；`modules-root` 中对应
  `.ko*` 残留为 0。
- **Boot 镜像**：6 个 boot img 均为 100,663,296 B（与 stock 模板分区大小一致）；
  `avbtool verify_image` 通过（NONE vbmeta footer；sha256 hash 覆盖 v5a/v5b/v5d/v5e/v5f 的
  78,729,216 bytes、v5c 的 78,663,680 bytes）；`unpack_bootimg`
  header v4、`ramdisk 0`、`os version 17.0.0 / 2026-11`、cmdline 为空；解包 kernel 与
  `artifacts/Image` `cmp` 一致；`kernel_size` 在 v5a/v5b/v5d/v5e/v5f 为 53,565,952 B、v5c 为
  53,500,416 B；构建日志 `tail.erofs verified: 25157632 bytes at offset` 在 v5a/v5b/v5d/v5e/v5f 为
  53,571,584、v5c 为 53,506,048。
- **0037-02 调试日志保留**：6 个 `Image` 中均检出与 v4 相同的日志格式串：
  `dpu-plane: prepare_fb`、`dpu-plane: check`、`dpu-plane: commit` 各 1；
  `dpu-sspp: %s fmt=` 2；`dpu-dsc: intf`、`dpu-vid: intf`、`dsi-mode: set`、`dsi-timing: mode=`、
  `dsi-dsc: params`、`dsi-dsc: timing` 各 1；`QCOM_COMPRESSED` 1、`LINEAR` 2。
- **既有产物未改动**：`releases/local-infiniti-v74/boot-daily.img` `1d93e85d...`、`boot-debug.img`
  `c535ecca...`；`extroot/boot-debug-extroot.img` `60cfedbb...`；v2 `boot-debug-extroot-v2.img`
  `f1d84635...`、`init_boot-extroot.img` `32e75747...`；v3 `boot-debug-extroot-v3.img`
  `73a751b0...`、`init_boot-extroot.img` `32e75747...`；v4 `boot-debug-extroot-v4.img`
  `0a68856f...`、`init_boot-extroot.img` `32e75747...`；历史构建目录 `.config`
  （`build-infiniti-v74` `8ceb4aa0...`、`-debug` `553690d6...`、`-extroot-debug` `7a6006bf...`、
  `-extroot-v4-debug` `1149949e...`）均未变。共享 `linux-perpetua-v74` HEAD `96936b752` 干净；
  `tmp-m55`（`0069aa023`）、`tmp-m64`（`7f9aec3df`）、`tmp-m65`（`f57b2704`）、
  `phonewave-main`（`8b505d8`）均干净。

### 5.2 逐变体二进制证据

- **v5a**：`Image` 中 `dsi-reset: splash=%d boot_stream=%d sw_reset=%d` 出现 1 次（`oneplus,infiniti`
  字符串 8 次、`role-switch-default-mode` 2 次）；`vmlinux` 中 `msm_dsi_host_register` 由 v4 的
  `0x70` 增至 `0xb8`、`msm_dsi_host_power_on` 由 `0xdbc` 增至 `0xdf8`；反汇编
  `msm_dsi_host_register` 可见 `bl <of_machine_compatible_match>` → `mov w20,#1` →
  `bic w8,w20,w0` → `strb w8,[x19,#0x22a]`（splash 字段由 `!match` 决定），即 PLK110 下
  `splash=false`、首次上电走 reset 分支。
- **v5b**：`Image` 中 `dsi-phy: handover save+load boot timing t_lpx=%u hs_rqst=%u bitclk=%lu`
  出现 1 次；`dsi_7nm_phy_enable` 大小 `0xe30 → 0xd20`，且新增单独符号
  `dsi_7nm_phy_save_boot_timing`（`0x224`，v4 无该符号，因为 v5b 有两处 save 调用点）；
  `dsi_7nm_phy_enable` 反汇编已保存（848 行），确认 handover 停止分支内新增 save/load 与日志调用。
- **v5c**：`dpu_hw_catalog.o` 中 `plane_formats` `0x78 → 0x70`（30 → 28 项）、
  `plane_formats_yuv` `0xa4 → 0x9c`（41 → 39 项）；`mdp_format.o` 中 `mdp_formats` `0xbc0 → 0x9c0`
  （47 → 39 项，移除 8 个 10-bit RGB 表项），`mdp_formats_ubwc` 仍为 `0x80`（NV12/P010 两项）。
  解析 `.rodata` 得 `mdp_formats` fourcc 依次为
  `AR24 AB24 XB24 RA24 BA24 BX24 XR24 RX24 RG24 BG24 RG16 BG16 AR15 AB15 RA15 BA15 XR15 XB15 RX15 BX15
  AR12 AB12 RA12 BA12 XR12 XB12 RX12 BX12 NV12 NV21 NV16 NV61 P010 VYUY UYVY YUYV YVYU U12 YV12`，
  无 `BGRA/RGBA/ABGR/ARGB/XRGB/BGRX/XBGR/RGBX` 10-bit fourcc；`plane_formats`/`plane_formats_yuv`
  解析同样无 10-bit fourcc（仅 8-bit RGB + YUV）。
- **v5d**：构建树 `kaanapali-oneplus-infiniti-extroot.dtb`（169,403 B）用 `dtc -I dtb -O dts`
  反编译可见 `&mdss_mdp` 节点下存在 `qcom,dpu-disable-multirect;`；`Image` 中该属性字符串出现
  2 次（驱动代码字符串 + 内嵌 DTB），v4 `Image` 为 1 次。
- **v5e**：`Image` 中 `mdss: post-splash power-cycle quirk` 出现 1 次；`mdss_probe` 大小
  `0x5c8 → 0x5ec`；完整反汇编（`disasm-v5e-mdss_probe_full.txt`）可见 4 个
  `of_device_is_compatible` 调用（含 `qcom,kaanapali-mdss`）及随后的
  `bl dev_pm_genpd_release_boot_on`、`__pm_runtime_resume`、`__pm_runtime_idle` 调用。
- **v5f**：`Image` 中 `panel reset: 250 ms hold` 出现 1 次；`oneplus_aa601_prepare` 大小
  `0x4d4 → 0x4d8`；反汇编可见 reset 保持处 `mov w0, #0xfa`（250）后 `bl msleep`（v4 对应为
  `usleep_range(5000,6000)` 的常量），并保留 20 ms display-off / 120 ms sleep-in 序列。

## 6. 真机刷写与测试步骤（未执行）

前置与 `notes/external-usb-root.md` §10.5 相同：备份当前活动槽
`boot`/`init_boot`/`vendor_boot`/`dtbo`/`vbmeta` 与只读 `persist`；刷入匹配固件的 `flags=3`
vbmeta；外置 SSD 按该笔记 §6 准备（GPT `PARTNAME=denial` + 官方 `userdata.img` + 根标记），
Android 侧已卸载/弹出 `denial`，不接受格式化提示。一次只刷一个变体，仅刷当前活动槽
（`init_boot-extroot.img` 与 v2/v3/v4 逐字节相同，设备若已刷同哈希可只刷 `boot`）：

```sh
fastboot flash boot      boot-debug-extroot-v5a-reset.img   # 依次换成要测的变体
fastboot flash init_boot init_boot-extroot.img              # 同哈希可跳过
fastboot reboot
```

若某变体无法启动/黑屏/异常，回滚：刷回原 `boot` 备份，或刷回可启动的 v4
`boot-debug-extroot-v4.img`，或刷回 normal v74 debug `boot-debug.img`；不要把多个变体叠加到
同一镜像，不要刷另一槽、`persist`、`modemst1/2` 或分区表。

测试要点（每个变体都保留 0037-02 显示日志，即使花屏也请抓取日志）：

```sh
journalctl -k -b --no-pager | grep -E 'dpu-plane:|dpu-sspp|dpu-vid:|dpu-dsc:|dsi-mode:|dsi-timing:|dsi-dsc:|dsi-reset:|dsi-phy:|mdss:|panel reset:'
dmesg | grep -E 'dpu-plane:|dpu-sspp|dpu-vid:|dpu-dsc:|dsi-mode:|dsi-timing:|dsi-dsc:|dsi-reset:|dsi-phy:|mdss:|panel reset:'
cat /sys/fs/pstore/console-ramoops-0 2>/dev/null | grep -E 'dpu-plane:|dpu-sspp|dpu-dsc:|dsi-dsc:|dsi-reset:|dsi-phy:'
```

- v5a：确认日志出现 `dsi-reset: splash=0 boot_stream=0 sw_reset=1`；
- v5b：确认出现 `dsi-phy: handover save+load boot timing t_lpx=...`，记录 `t_lpx/hs_rqst/bitclk`；
- v5c：确认 `dpu-plane: commit`/`check` 的 RGB 扫描只有 `XR24`/`AR24` 等 8-bit（不再出现
  `XR30`/`AR30`/`AB30`/`XB30`），观察是否仍花屏；
- v5d：确认 `dpu-sspp` 日志中 `multirect` 不再出现配对（期望 `multirect=0/0` 或不触发配对）；
- v5e：确认出现 `mdss: post-splash power-cycle quirk`，记录首帧/花屏变化；
- v5f：确认出现 `panel reset: 250 ms hold`，以及 panel 初始化/显示是否恢复；
- 每个变体记录花屏是否消失/变化，并同时保留 v4 已有的 `dpu-plane` 实际格式/`mod=LINEAR`/`ubwc=0`
  与 `dsi-dsc`/`dpu-dsc` 参数，便于对照定位。

同步结果：6 个 boot img + 共享 `init_boot-extroot.img` + `README.md` + `SHA256SUMS` 已同步到
手机 `Download/PLK110-extroot-v5/` 与 Windows `PLK110-test/PLK110-extroot-v5/`，两端
`sha256sum -c SHA256SUMS` 均全部 OK（与本地 release 目录哈希一致）。本任务未接触设备/SSD、
未 push。

