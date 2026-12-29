# extroot debug v4 构建（M65）：RGB 全部强制 linear 扫描 + 显示调试日志

最后更新：2026-12-29（补历史快照标注；原构建日期 2026-12-28）

> **历史快照 / 诊断变体（2026-12-29 标注）**：v4 是 v5a–f 与 v6 的诊断基线（v5d/v6 保留其 `0037-01`/`0037-02`），本身已被 v6 真机 bringup 取代；v4 真机仍花屏。当前真机事实以 [`extroot-v6-bringup.md`](extroot-v6-bringup.md) 为准（`msm_drm` 绑定阻塞来自 deferred `mdss_dp0`，见 [`extroot-v6-build.md`](extroot-v6-build.md)）。下文构建环境、补丁说明、哈希与验证证据保留。

范围：纯离线构建与静态验证，未接触真机、未 push。在 WSL 中基于 `linux-perpetua-v74`
`plk110` HEAD `96936b752` 建立隔离 git worktree（`$WORKSPACE/tmp-m65/linux-perpetua-m65`），
应用 `patches/0030-arm64-dts-qcom-kaanapali-oneplus-infiniti-extroot-default-usb-host.patch`
（extroot 默认 USB host DTB）、
`patches/0031-dpu-restrict-10bit-ubwc-to-vendor-formats.patch`（10-bit UBWC 对齐 vendor 格式），
以及两个**临时诊断补丁**（前缀 `0037-*`）：

- `patches/0037-01-dpu-force-rgb-linear-debug.patch`：把 DPU 压缩格式广告里的所有 RGB 格式移除，
  只保留 YUV（NV12/P010），使所有 RGB 扫描格式（8/10-bit，含 XR30/XR24）在 DRM 中只暴露 LINEAR。
- `patches/0037-02-display-debug-logging.patch`：按用户要求（“这方面能多加日志吗”）在 DPU/DSI
  扫描与 DSC 路径加入 `pr_info_ratelimited` 诊断日志。

在独立构建树/输出目录构建 extroot debug v4 变体 `boot-debug-extroot-v4.img` 与
`init_boot-extroot.img`。基线为 v7.4 `plk110` HEAD `96936b752`（release `7.4.0`）。
未包含 `0031-panel-ad296-modeset-free-refresh-switch.patch`（不改变刷新率行为）。
未修改共享 `linux-perpetua-v74`、`tmp-m55`/`tmp-m64` worktree、`phonewave-main`，
未触碰正常 v74、M54 v74-extroot、extroot-v2、extroot-v3 的构建树/输出目录。

> **重要：这是临时诊断变体，不是修复方案。** v4 强制所有 RGB 扫描走 LINEAR、禁止 RGB UBWC，
> 仅用于确认花屏是否来自任何压缩 RGB 扫描路径，并同时收集显示日志；验证完成后应回退到正常
> 修复或继续下一层排查。

## 1. 背景、根因实验 rationale 与日志

- 用户真机 v3 结果（原话）：`刷过了。进系统之后还是花屏。能看到屏幕正中间的某个组件在动。`
  v3 已通过 `0031-dpu` 把 `qcom_compressed_supported_formats[]` 的 10-bit 项改为 ABGR/XBGR2101010，
  并从 `mdp_formats_ubwc[]` 删除 XRGB2101010/ARGB2101010，使 XR30 的 modifier 查询回退 LINEAR；
  但真机仍花屏，说明要么 Denial 仍走了某个压缩路径（例如 XR24+UBWC、8-bit UBWC），
  要么花屏并非 10-bit XR30 UBWC 导致。
- v4 实验设计：在 v3 基础上新增 `0037-01`，把 `dpu_plane.c` 的
  `qcom_compressed_supported_formats[]` 与 `mdp_format.c` 的 `mdp_formats_ubwc[]` 中**所有 RGB
  表项**（ABGR/ARGB/XBGR/XRGB 8-bit、ABGR/XBGR 10-bit、BGR565）全部删掉，仅保留 `NV12`、`P010`
  两个 YUV 格式。`dpu_plane_format_mod_supported()` 通过该表生成 plane 的 `IN_FORMATS` blob，
  因此所有 RGB scanout 格式只剩 `DRM_FORMAT_MOD_LINEAR`；同时 `mdp_get_format()` 在
  `DRM_FORMAT_MOD_QCOM_COMPRESSED` 下也会拒绝任何 RGB FB。除该格式表与调试日志外，
  UAS/battmgr/PAS/extroot 配置、DTB、`init_boot-extroot` 与 v2/v3 完全一致，变量只有：
  (a) 全部 RGB 强制 linear，(b) 新增显示调试日志。
- 若 v4 花屏消失：说明问题确实来自任意压缩 RGB 扫描（8-bit/10-bit UBWC），下一步应缩小到具体
  被 Denial 使用的压缩格式；若仍花屏：说明花屏与 DPU RGB UBWC 无关，应转向 DSC/DSI 参数、
  面板时序、GPU/Vulkan 合成或其它显示链路（见 §6 的 A/B 与日志判断）。

### 1.1 显示调试日志（0037-02）

全部使用 `pr_info_ratelimited`（默认 5 秒 10 条），避免 Denial 每帧原子提交刷满日志；
消息进入内核日志，即 journald（`journalctl -k`）/ `dmesg` 以及本设备 DTS 已有的 `ramoops`
（`CONFIG_PSTORE_RAM=y`、`CONFIG_PSTORE_CONSOLE=y`，可通过 `/sys/fs/pstore/` 读取崩溃/重启
前后的 `console-ramoops*`、`dmesg-ramoops-*`、`pmsg-ramoops-*`）。日志点：

| 前缀 | 位置 | 内容 |
| --- | --- | --- |
| `dpu-plane: prepare_fb` | `dpu_plane_prepare_fb()` | plane id/name、fb id、fb 尺寸、fourcc 与原始 format、modifier 原始值与名称（`LINEAR`/`QCOM_COMPRESSED`/`unknown`）、`ubwc=` |
| `dpu-plane: check` | `dpu_plane_atomic_check()` | 同上 + src/dst 矩形、crtc id（含 TEST_ONLY 请求） |
| `dpu-plane: commit` | `dpu_plane_sspp_atomic_update()` | 同上 + `yuv=`、crtc mode 名称/分辨率/`vrefresh` |
| `dpu-sspp`（`dpu_plane_sspp_update_pipe()`、`dpu_hw_setup_format_impl()`） | DPU SSPP 管线与寄存器设置 | SSPP 名、fourcc、`ubwc=`、`fetch_mode=`、`flags=`、multirect、layout pitch/total；以及实际写入的 `src_format`/`opmode`/`ubwc_ctrl` 寄存器值 |
| `dpu-vid` / `dpu-dsc` | `drm_mode_to_intf_timing_params()` | 接口时序 mode/宽高/刷新率、`wide_bus`、`compression_en`、`dce_bytes_per_line`；DSC 版本/bpp/bpc/slice/chunk/compression ratio |
| `dsi-mode` / `dsi-timing` / `dsi-dsc` | `msm_dsi_host_set_display_mode()`、`dsi_timing_setup()`、`dsi_update_dsc_timing()`、`dsi_populate_dsc_params()` | DRM 设定的 mode、DSI 时序与 mode flags/format、最终 DSC 参数（slice/bpp/bpc/native_420/422/convert_rgb/block_pred/line_buf）与写入的 DSC ctrl 寄存器 |

读取方式（设备侧）：

```sh
# 当前启动的所有内核日志（journald）
journalctl -k -b --no-pager | grep -E 'dpu-plane:|dpu-sspp|dpu-vid:|dpu-dsc:|dsi-mode:|dsi-timing:|dsi-dsc:'
# 或直接 dmesg
dmesg | grep -E 'dpu-plane:|dpu-sspp|dpu-vid:|dpu-dsc:|dsi-mode:|dsi-timing:|dsi-dsc:'
# 重启/崩溃后 ramoops（若已生成）
ls -l /sys/fs/pstore/
cat /sys/fs/pstore/console-ramoops-0 2>/dev/null | grep -E 'dpu-plane:|dpu-sspp|dpu-dsc:|dsi-dsc:'
```

如何从日志确认实际扫描路径：

- **仍走压缩 RGB**：`dpu-plane: commit ... fmt=XR24 ... mod=0x... QCOM_COMPRESSED ... ubwc=1`
  （或 `XR30`、`AB30`/`XB30` 等），以及 `dpu-sspp ... ubwc=1 ... ubwc_ctrl=非0`——
  v4 正常情况下不应出现 RGB 的 `QCOM_COMPRESSED`/`ubwc=1`，若出现说明有别的路径绕过了格式表。
- **RGB linear（v4 预期）**：`fmt=XR30`（或 `XR24`/`AB30` 等）且 `mod=0x0(LINEAR)`、`ubwc=0`，
  `dpu-sspp ... fetch_mode=0x... ubwc=0 ... ubwc_ctrl=0`；同时 `dsi-dsc: params ...` /
  `dpu-dsc` 会给出实际 DSC bpp/bpc/slice/native_422 与 `compression_en`。
- 需要更详细 DRM core 日志时，可在已启动系统运行中开启（不需要重刷）：
  `echo 0x1ff > /sys/module/drm/parameters/debug`。本镜像没有使用启动 cmdline 的 `drm.debug=0x1ff`：
  官方模板 boot header cmdline 为空且内核 `CONFIG_CMDLINE=""`（未启用 extend），因此改用
  内核侧定向 `pr_info_ratelimited` 日志，避免 60fps 提交时全量 DRM state dump 刷爆日志。
  也可以临时用 `dmesg -w` 观察换入 v4 后首帧日志。

### 1.2 用户侧 A/B（仅记录，本任务未接触设备）

按 tower/用户侧进度，SSD 上的 Denial `/etc/denial/session.conf` 已暂存
`DENIAL_NO_VULKAN=1`（临时 A/B，用于排除 Vulkan/GPU 合成路径），并计划加入
`DENIAL_RUST_LOG=debug` 与 journald `SyncIntervalSec` 调整以保留更多日志。这些修改在 SSD 的
Denial root 中，本离线构建未读写 SSD/设备；测试 v4 时可与上述 A/B 分别记录组合结果。

## 2. 输入、补丁与隔离环境

环境：WSL（root，经 SSH + `wsl -d <distro> -u root` 调用），`$WORKSPACE` 为 WSL 工作区根目录，
工具链 `. $HOME/kernel-env.sh`，`TOOLS_PATH=$WORKSPACE/tools`。

| 项目 | 值 |
| --- | --- |
| 内核基线 | `$WORKSPACE/linux-perpetua-v74`，分支 `plk110`，HEAD `96936b752b5033e0c3977fd76b00c975b40eca60`，release `7.4.0` |
| 构建用隔离 worktree | `$WORKSPACE/tmp-m65/linux-perpetua-m65`（`git worktree add --detach ... 96936b752`），干净，HEAD `f57b2704d45f6f0ba8d89777cbb6160579789ee4` = `96936b752` + `743056f9cb2ddaf692d35e638817069635cf0db4`（0030）+ `cd7a5b1ca54c6cd83f1f213daccf022123f8ec97`（0031-dpu）+ `aedbc018301eefc17b739598eb28541492df4a44`（0037-01）+ `f57b2704d45f6f0ba8d89777cbb6160579789ee4`（0037-02） |
| Phonewave | `$WORKSPACE/phonewave-main`，分支 `infiniti-main`，HEAD `8b505d8`，干净 |
| Tail 暂存 | `$WORKSPACE/tmp-m53/tail-stage`（复用 v74/v2/v3 已含 `firmware/qcom/kaanapali/OnePlus-15-tplg.bin`，24,396 B，SHA-256 `6183a3b6bec3b2ba8dcf78a9b2921232b1268f7e5a0c5196658ea6daed71fa60`） |
| Stock boot 模板 | `$WORKSPACE/vault/infiniti/stock/boot.img` |
| Init_boot 模板 | `$WORKSPACE/images/denial-mobile-2026.12.20/denial-mobile-2026.12.20/init_boot.img`，SHA-256 `0ddacba4928ccb7b0d6cfd12dd2b625e1975f86a3e2758effd6ec0572068df70` |
| 补丁（项目/WSL `tmp-m65/patches` 副本一致） | `0030-*.patch` `c2fc20ac8524ceb0eabded0cd05478e46beaf56e7778fe7e4c65fb5514e775f9`；`0031-dpu-*.patch` `99048d1bc75183f1cccdee4ada31ddedb5903a41d987ec34a08fd0f9d2cb1223`；`0037-01-dpu-force-rgb-linear-debug.patch` `4b645183a6edae36b8337fffc7a20d60313903f81809d336a96c3c1b75bebbbe`；`0037-02-display-debug-logging.patch` `cb86b47700ac63a7c7f393a81d1e698ad6b73a24ed3e43c0761b1a5c321624ce` |
| 脚本副本（项目/WSL `tmp-m65/scripts` 一致，同 M64） | `build-boot-local.sh` `cf3b03308738847ee9878992e8c11e0c5138562d0c25cef95e9ed58326d2615c`；`build-init-boot-extroot.sh` `f46cfb3fa6882e005f7b32fdcc69ee2a252f565614e708d527d54e483cad08f0`；`infiniti-debug.config` `57fbb51aea7183d664e205b0edc528dc35927bc6fbae46a2aa11d4f6c9e37b13`；`infiniti-external-root.config` `31167fe08c6b279180da3b5c5510e89cf8c4b6d3ef2c60a201065edef2f72a0f`；`initramfs-init-extroot` `9ba6cce7bd03a6fa4c790ef63d34f5cdf261ad303af22030f64684c0639822d4` |
| 新构建树 | `$WORKSPACE/build-infiniti-v74-extroot-v4-debug`（全新） |
| 新输出目录 | `$WORKSPACE/releases/local-infiniti-v74-extroot-v4`（全新） |

隔离说明：0030、0031-dpu、0037-01、0037-02 只通过 `git am`/提交存在于
`tmp-m65/linux-perpetua-m65` worktree；共享 `linux-perpetua-v74` HEAD 仍为 `96936b752` 且干净；
`tmp-m55/linux-perpetua-m55` 仍为 `0069aa023` 且干净；`tmp-m64/linux-perpetua-m64` 仍为
`7f9aec3df` 且干净；`phonewave-main` 仍为 `8b505d8` 且干净。
`0031-panel-ad296-modeset-free-refresh-switch.patch` 未应用。

## 3. 构建命令

Wrapper `$WORKSPACE/tmp-m65/run-debug-extroot-v4.sh`：

```sh
#!/bin/bash
set -euo pipefail
source $HOME/kernel-env.sh
export TOOLS_PATH=$WORKSPACE/tools
export WORKDIR=$WORKSPACE
export DEVICE=infiniti
export KERNEL_SRC=$WORKDIR/tmp-m65/linux-perpetua-m65
export BUILD_DIR=$WORKDIR/build-infiniti-v74-extroot-v4-debug
export DEBUG_BUILD_DIR=$BUILD_DIR
export DEBUG_CONFIG=$WORKDIR/tmp-m65/scripts/infiniti-debug.config
export PHONEWAVE_DIR=$WORKDIR/phonewave-main
export TAIL_DIR=$WORKDIR/tmp-m53/tail-stage
export VAULT_DIR=$WORKDIR/vault/infiniti
export STOCK_BOOT=$WORKDIR/vault/infiniti/stock/boot.img
export OUTPUT_DIR=$WORKDIR/releases/local-infiniti-v74-extroot-v4
export JOBS=12
cd $WORKDIR/tmp-m65
./scripts/build-boot-local.sh --build-kernel --variant debug \
  --extra-config $WORKDIR/tmp-m65/scripts/infiniti-external-root.config \
  --variant-suffix -extroot-v4
```

实际执行：`cd $WORKSPACE/tmp-m65 && ./run-debug-extroot-v4.sh > build-v4.log 2>&1`
（完整编译 debug 内核 `Image modules` 并打包；`TAIL_DIR` 复用 `tmp-m53/tail-stage`）。

`init_boot-extroot.img` 同样**从官方 `init_boot.img` 模板重新构建**（复用 `tmp-m65/scripts`，
与 v2/v3 相同哈希的 `initramfs-init-extroot`）：

```sh
cd $WORKSPACE/tmp-m65
TOOLS_PATH=$WORKSPACE/tools KERNEL_SRC=$WORKSPACE/tmp-m65/linux-perpetua-m65 \
  ./scripts/build-init-boot-extroot.sh \
  --template $WORKSPACE/images/denial-mobile-2026.12.20/denial-mobile-2026.12.20/init_boot.img \
  --evidence $OUTPUT_DIR/init-boot-extroot \
  --template-sha256 0ddacba4928ccb7b0d6cfd12dd2b625e1975f86a3e2758effd6ec0572068df70 \
  --output $OUTPUT_DIR/init_boot-extroot.img
```

另外独立再构建一次到 `$WORKSPACE/tmp-m65/rebuild-init/r1.img` 并与输出 `cmp` 验证可复现。

## 4. 产物与哈希

`$WORKSPACE/releases/local-infiniti-v74-extroot-v4/`（顶层 + `debug-extroot-v4/` + `init-boot-extroot/` 证据目录）：

| 文件（`$WORKSPACE/releases/local-infiniti-v74-extroot-v4/`） | 大小 | SHA-256 |
| --- | --- | --- |
| `boot-debug-extroot-v4.img` | 100,663,296 | `0a68856fc494a8db96ad046834aaebf8feca84feebbbdecad6e1a86e5ce5d942` |
| `init_boot-extroot.img` | 8,388,608 | `32e7574739fb1b2303fd8acd31a2d4ac9de1507f0de24c45400a7d2df4c43f9c` |
| `debug-extroot-v4/artifacts/Image` | 53,565,952 | `d430565cf35fe278746788829c90806c65330c4d083270795f60447db8b1f951` |
| `debug-extroot-v4/artifacts/kernel.config` | 263,347 | `1149949ea40337cd086fa448ff2ca8b0ad7e8cb05d4dafe943ead483bb7226f2` |
| `debug-extroot-v4/tail.erofs` | 25,157,632 | `f991651f0cc9f6c8bb1a55e0e6eac1ddf70cfa96bcc0f27a0fb34b202f5eb8e4` |
| `debug-extroot-v4/artifacts/System.map` | 9,704,440 | `3ddbe88a07f681e08739e18bbb80e8dc38738d84a3223a48e3ba77d32696820a` |

- 顶层 `boot-debug-extroot-v4.img` 与 `debug-extroot-v4/boot-debug-extroot-v4.img` `cmp` 一致。
- `debug-extroot-v4/SHA256SUMS`（4 项：Image、kernel.config、tail.erofs、boot-debug-extroot-v4.img）与
  `init-boot-extroot/SHA256SUMS`（`../init_boot-extroot.img`）全部 `OK`；输出目录顶层 `SHA256SUMS`
  含 `boot-debug-extroot-v4.img` 与 `init_boot-extroot.img` 两项，`sha256sum -c` 全部 `OK`。
- `debug-extroot-v4/manifest.json`：`{"release": "7.4.0", "device": "infiniti", "variant": "debug-extroot-v4", "extra_config": "$WORKSPACE/tmp-m65/scripts/infiniti-external-root.config"}`。
- `kernel.config` 哈希与 v2/v3 相同（`1149949...`），即 extroot/诊断配置与 v2/v3 完全一致。
- `init_boot-extroot.img` 从官方模板重新构建：模板 SHA-256 校验通过（`0ddacba4...`），
  `init-boot-extroot/init-boot-extroot.txt` 记录 `init_sha256 9ba6cce7...`、`changed_ramdisk_files: ./init`；
  输出哈希 `32e75747...` 与 v2/v3 的 `init_boot-extroot.img` 逐字节相同；另外独立再构建一次到
  `$WORKSPACE/tmp-m65/rebuild-init/r1.img` 与输出 `cmp` 一致（可复现）。
- `boot-debug-extroot-v4.img` AVB/解包：`avbtool verify_image` 通过（`NONE vbmeta` footer、sha256 hash
  78,729,216 bytes）；`unpack_bootimg` header v4、`kernel_size 53,565,952`、`ramdisk 0`、
  os version/level 17.0.0 / 2026-11、cmdline 为空；解包 kernel 与 `artifacts/Image` `cmp` 一致；
  构建日志 `tail.erofs verified: 25157632 bytes at offset 53571584`。
- `tail.erofs` 由本次构建重新打包：挂载核验 1,030 个文件 / 988 个 `*.ko*`；含 `OnePlus-15-tplg.bin`
  （24,396 B，SHA-256 `6183a3b6...`）且 `7.4.0/config` 哈希与 v2/v3 相同（`1149949...`）；7 个内置模块
  （`uas`、`qcom_battmgr`、`qcom_pil_info`、`qcom_common`、`qcom_q6v5`、`qcom_q6v5_pas`、`qcom_sysmon`）
  在 `modules-root` 与 tail 中均无 `.ko`。与 v3 的 tail 哈希不同（`f991651f...` vs `a709b8c6...`），
  因为尾包内嵌本次重建的 `System.map`（含新增调试日志与改动后的内置 msm 驱动符号）；
  模块文件、内核配置与 tplg 内容与 v3 相同。

WSL 临时产物保留在 `$WORKSPACE/tmp-m65/`：`linux-perpetua-m65` worktree、`scripts/`、`patches/`、
`run-debug-extroot-v4.sh`、`build-v4.log`、`verify-v4.sh`、`verify-v4.out`、`dump_ubwc.py`、
`rebuild-init/r1.img`；Termux 侧仅修改 wt-65 中的本笔记与 `patches/0037-*.patch`。

## 5. 静态验证

完整输出见 `$WORKSPACE/tmp-m65/verify-v4.out`。

- **配置差异**（`debug-extroot-v4/artifacts/kernel.config` vs 正常 v74 `debug/artifacts/kernel.config`）：
  `diff -u` 恰为 9 处配置项（18 行 `+/-`，与 v2/v3 完全相同）：
  `CONFIG_BUILTIN_DTB_NAME`（`qcom/kaanapali-oneplus-infiniti` → `qcom/kaanapali-oneplus-infiniti-extroot`）、
  `CONFIG_BATTERY_QCOM_BATTMGR` `m→y`、`CONFIG_USB_UAS` `m→y`、`CONFIG_QCOM_PIL_INFO` `m→y`、
  `CONFIG_QCOM_RPROC_COMMON` `m→y`、`CONFIG_QCOM_Q6V5_COMMON` `m→y`、`CONFIG_QCOM_Q6V5_PAS` `m→y`、
  `CONFIG_QCOM_SYSMON` `m→y`、`CONFIG_QCOM_QMI_TMD` `m→y`；其余完全相同，且与 v3 的 `kernel.config`
  逐字节相同。`build-infiniti-v74-extroot-v4-debug/extra-config.log` 仅有 `QCOM_QMI_TMD` 一条 warning。
- **模块/内建**：`modules.builtin` 含 `uas.ko`、`qcom_battmgr.ko`、`qcom_pil_info.ko`、`qcom_common.ko`、
  `qcom_q6v5.ko`、`qcom_q6v5_pas.ko`、`qcom_sysmon.ko`；`modules-root` 与 `tail.erofs` 中这些名称的
  `.ko*` 均为 0 个。
- **构建源树（0030 + 0031-dpu + 0037-01 + 0037-02）**：`tmp-m65/linux-perpetua-m65` `git status` 干净，
  `git log 96936b752..HEAD` 为
  `743056f9cb2ddaf692d35e638817069635cf0db4`（0030 DTB host）、
  `cd7a5b1ca54c6cd83f1f213daccf022123f8ec97`（0031-dpu）、
  `aedbc018301eefc17b739598eb28541492df4a44`（0037-01 强制 RGB linear）、
  `f57b2704d45f6f0ba8d89777cbb6160579789ee4`（0037-02 显示调试日志）。
  共享 `linux-perpetua-v74` HEAD `96936b752` 干净；`tmp-m55/linux-perpetua-m55` HEAD `0069aa023` 干净；
  `tmp-m64/linux-perpetua-m64` HEAD `7f9aec3df` 干净；`phonewave-main` HEAD `8b505d8` 干净。
- **压缩格式表（0037-01 效果）**：
  - `qcom_compressed_supported_formats[]` 仅 `DRM_FORMAT_NV12`、`DRM_FORMAT_P010`（无任何 RGB）；
  - `mdp_formats_ubwc[]` 仅 `NV12`、`P010` 两项；`vmlinux` 的 `mdp_formats_ubwc` 符号大小
    v4 `0x80`（128 B，2 项）vs v3 `0x240`（9 项）vs v2 `0x2c0`（11 项）；解析 `.rodata` 得 v4 表项
    fourcc 依次仅 `NV12`（`0x3231564e`）、`P010`（`0x30313050`）；v3 另有
    `BG16/AB24/AR24/XB24/XR24/AB30/XB30`；
  - `llvm-objdump` 反汇编 `dpu_plane.o` 的 `dpu_plane_format_mod_supported`：内联比较常量仅
    NV12（`#0x564e` + `movk #0x3231, lsl #16` = `0x3231564e`）与 P010（`#0x3050` + `#0x3031` = `0x30313050`），
    没有任何 `AR30`/`XR30`/`AB30`/`XB30`/`AB24`/`AR24`/`XB24`/`XR24`/`BG16` 常量。
    因此所有 RGB 扫描格式在 DRM `IN_FORMATS` blob 中只暴露 `DRM_FORMAT_MOD_LINEAR`。
- **调试日志（0037-02 效果）**：`Image` 中均检出日志格式串（除 `dpu-sspp` 2 处外各 1 处）：
  `dpu-plane: prepare_fb`、`dpu-plane: check`、`dpu-plane: commit`、`dpu-sspp: %s fmt=%p4cc bpp=`、
  `dpu-sspp: %s fmt=`、`dpu-dsc: intf`、`dpu-vid: intf`、`dsi-mode: set`、`dsi-timing: mode=`、
  `dsi-dsc: params`、`dsi-dsc: timing`；同时含 `LINEAR`/`QCOM_COMPRESSED` 名称字符串。
- **编译产物二进制校验**：`System.map` 含 `uas_probe`、`qcom_battmgr_probe`、`qcom_pas_probe`、
  `mdp_formats_ubwc`、`__dtb_kaanapali_oneplus_infiniti_extroot_begin`；`Image` 中
  `role-switch-default-mode` 出现 2 次（驱动属性名 1 + 内嵌 DTB 1；正常 v74 debug Image 为 1 次）。
- **Boot 镜像校验**：`avbtool verify_image` 通过（`NONE vbmeta` footer、sha256 hash 78,729,216 bytes）；
  `unpack_bootimg` header v4、`kernel_size 53,565,952`、`ramdisk 0`、os 17.0.0 / 2026-11；
  解包 kernel 与 `artifacts/Image` `cmp` 一致；构建日志 `tail.erofs verified: 25157632 bytes at offset 53571584`。
- **Init_boot 校验**：模板 SHA-256 校验通过（`0ddacba4...`）；`changed_ramdisk_files: ./init`；
  输出哈希 `32e75747...` 与 v2/v3 相同；独立重建 `tmp-m65/rebuild-init/r1.img` `cmp` 一致；
  AVB `Algorithm: NONE`、salt `1a1c2709...` 与模板一致、Digest `0453131f...`、image size 3,469,312 B；
  header v4、`kernel_size 0`、`ramdisk size 3,462,884`；`/init` 含 `extroot waiting up to`。
- **正常/历史产物未改动**：`releases/local-infiniti-v74/boot-daily.img` `1d93e85d...`、`boot-debug.img`
  `c535ecca...`；`releases/local-infiniti-v74-extroot/boot-debug-extroot.img` `60cfedbb...`；
  `releases/local-infiniti-v74-extroot-v2/boot-debug-extroot-v2.img` `f1d84635...`、`init_boot-extroot.img`
  `32e75747...`；`extroot-v3/boot-debug-extroot-v3.img` `73a751b0...`、`init_boot-extroot.img` `32e75747...`；
  `build-infiniti-v74/.config` `8ceb4aa0...`、`build-infiniti-v74-debug/.config` `553690d6...`、
  `build-infiniti-v74-extroot-debug/.config` `7a6006bf...` 与其 `Image` `2d3d3df2...`（以及 v74/v74-debug
  的 Image `105c1afc...` / `fc851e2e...`）均未变。`tmp-m65/scripts/` 与 `tmp-m65/patches/` 文件哈希与项目提交一致。

## 6. 真机刷写与测试步骤（未执行）

前置与 `notes/external-usb-root.md` §10.5 相同：备份当前活动槽 `boot`/`init_boot`/`vendor_boot`/`dtbo`/`vbmeta`
与只读 `persist`；刷入匹配固件的 `flags=3` vbmeta；外置 SSD 按该笔记 §6 准备（GPT `PARTNAME=denial` +
官方 `userdata.img` + 根标记），Android 侧已卸载/弹出 `denial`，不接受格式化提示。v4 只刷当前活动槽：

```sh
fastboot flash boot      boot-debug-extroot-v4.img
fastboot flash init_boot init_boot-extroot.img
fastboot reboot
```

（`init_boot-extroot.img` 哈希与 v2/v3 相同 `32e75747...`，若设备当前已刷同一 `init_boot-extroot.img`
且哈希一致，可只重刷 `boot`；v4 输出目录仍提供独立 `init_boot-extroot.img` 及证据。）

测试要点：

1. 启动后先看是否花屏；即使花屏也务必抓取 `journalctl -k -b` / `dmesg` 中
   `dpu-plane:`、`dpu-sspp`、`dpu-vid:`、`dpu-dsc:`、`dsi-mode:`、`dsi-timing:`、`dsi-dsc:`
   行，以及 `/sys/fs/pstore/`（若存在）中的 console/dmesg 记录。
2. 重点记录 `dpu-plane: commit ... fmt=... mod=...`：v4 下 RGB 必须显示 `mod=0x0(LINEAR)`、
   `ubwc=0`；若显示 `QCOM_COMPRESSED`/`ubwc=1` 说明另有压缩路径。结合
   `dpu-dsc`/`dsi-dsc` 判断 DSC 配置是否异常。
3. 结合用户侧 A/B（SSD `session.conf` 已暂存 `DENIAL_NO_VULKAN=1`，以及待加的
   `DENIAL_RUST_LOG=debug`、journald `SyncIntervalSec`）分别测试并记录花屏/日志变化；本任务
   不修改 SSD 与设备。
4. 测试结束后恢复：`fastboot flash init_boot init_boot.img` 并刷回原 `boot` 备份。
   不要写 `persist`、`modemst1/2`、分区表或另一槽。
