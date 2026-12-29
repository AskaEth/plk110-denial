# extroot debug v7 refresh（M102）：修复 165Hz 无效 timing 与免 modeset 刷新率切换

最后更新：2026-12-29

范围：纯离线构建与静态验证，未接触真机/SSD、未刷写、未 push。基于 v6-nodp（`24acf19e0`）
应用刷新率切换与 165Hz timing 修复补丁 `patches/0040-ad296-fix-165hz-mode-and-refresh-switch.patch`，
构建 extroot debug v7 启动镜像 `boot-debug-extroot-v7-refresh.img`。

## 1. 背景与设计

M89 只读调查确认：Denial 能看到 60/90/120/144Hz，但 `/modes` 缺少 165Hz。原因有两层：

1. **165Hz 模式被 DRM 合法性校验剪掉**：`panel-oneplus-infiniti-aa601.c` 的
   `AA601_MODE(165, 2796)` 由通用宏计算 `vsync_start = vtotal - 42 - 2 = 2752`、
   `vsync_end = vtotal - 42 = 2754`，小于 `vdisplay = 2772`。
   `drm_mode_validate_basic()`（`drivers/gpu/drm/drm_modes.c`）要求
   `vsync_start >= vdisplay && vsync_end >= vsync_start && vtotal >= vsync_end`，
   否则返回 `MODE_V_ILLEGAL`；`drm_helper_probe_single_connector_modes()` 随即剪掉该模式。
2. **无法免 modeset 切换刷新率**：v6 的 panel 驱动没有 `set_refresh`/`can_set_refresh`，
   Denial 尝试不发 modeset 切换时被拒绝（日志 `refused=[144, 120, 90]`）；同时五个模式的
   pixel clock 由 `vtotal * fps` 取整得到，彼此不等（499239/499199/499318/611784/611736 kHz），
   不满足 DPU 命令模式 refresh-only 切换要求两端时钟相等。

仓库已有 `patches/0031-panel-ad296-modeset-free-refresh-switch.patch`（提交 `43730adec`）：
按厂商链路 profile 把时钟统一为 499258 kHz（60/90/120Hz）与 611710 kHz（144/165Hz），实现
`set_refresh()`/`can_set_refresh()` 与 AD296 rate 切换序列，但未应用到 v6，且**没有修复
165Hz 的 vsync 几何**。本次工作把 0031 与 165Hz 修复合并为 `0040`
（直接基于 v6 提交 `24acf19e0` 应用，替代/包含 0031），并构建验证镜像。

## 2. 165Hz timing 数学与修复

`AA601_MODE` 的关键参数：`hdisplay = 1272`，`hsync_start = 1298`，`hsync_end = 1300`，
`htotal = 1326`，`vdisplay = 2772`。厂商 DTBO `timing@sdc_fhd_165` 的
`v-back-porch = 42`、`v-front-porch = 58`、`v-pulse-width = 2`；但主线为保持厂商 DSI 链路速率，
五个模式的 `vtotal` 分别取 6275/4183/3138/3204/2796，165Hz 的 `vtotal = 2796` 只剩
`2796 - 2772 = 24` 行 vblank，无法容纳原宏的 42 行 back porch。

修复：保留所有 `vtotal` 不动，新增 `AA601_VSYNC_START(_vtotal)`：
`max(_vtotal - 42 - 2, 2772 + 2)`，并把 `vsync_end` 设为 `start + 2`。因此仅 165Hz 被钳制到

- `vsync_start = 2774`（vdisplay + 2 行 front porch）
- `vsync_end = 2776`（2 行 sync pulse）
- 剩余 back porch = `2796 - 2776 = 20` 行，全部落在 24 行 vblank 内。

60/90/120/144Hz 的 `vtotal - 44 > 2774`，原有 vsync 偏移与行为保持不变。

| 刷新率 | clock (kHz) | vtotal | vsync_start/end | vblank | vrefresh | 旧 vsync | 校验结果 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 60Hz | 499258 | 6275 | 6231/6233 | 3503 | 60.00 | 6231/6233 | MODE_OK |
| 90Hz | 499258 | 4183 | 4139/4141 | 1411 | 90.01 | 4139/4141 | MODE_OK |
| 120Hz | 499258 | 3138 | 3094/3096 | 366 | 119.99 | 3094/3096 | MODE_OK |
| 144Hz | 611710 | 3204 | 3160/3162 | 432 | 143.98 | 3160/3162 | MODE_OK |
| 165Hz | 611710 | 2796 | 2774/2776 | 24 | 164.99 | 2752/2754（MODE_V_ILLEGAL） | MODE_OK |

链路速率：499258 kHz / 611710 kHz 在 RGB101010 + 8bpp DSC 下对应厂商
1112.6 / 1363.2 Mbps/lane；144Hz 与 165Hz 时钟相同，满足 DPU `can_set_refresh` 的等时钟条件。

## 3. 补丁

- 文件：`patches/0040-ad296-fix-165hz-mode-and-refresh-switch.patch`（8,077 B，215 行，
  SHA-256 `62303dc4555b07bbaf8047b9de927eb7500324a1dd88d00babbe4d5759481708`）。
- 内核提交：`48dd1d24a1cffc30d07b8d673c465fc519380dca`
  （`drm/panel: oneplus-infiniti: Fix 165 Hz mode and switch rates without modeset`），
  基于 `24acf19e0`，只修改 `drivers/gpu/drm/panel/panel-oneplus-infiniti-aa601.c`
  （+104/-17）。补丁是**独立合并补丁**：包含 0031 的 `AA601_LINK_CLOCK_LOW/HIGH`、
  `set_refresh`/`can_set_refresh`、`oneplus_aa601_lookup_rate` 改动以及 165Hz vsync 钳制，
  直接 `git apply` 到 v6 基线即可，无需再单独应用 0031。
- 原 `0031-panel-ad296-modeset-free-refresh-switch.patch` 保留未改
  （SHA-256 `1a4bd4f0374b2bf7e29e44d858874e952147b8a0625809c867d30a7dae03d748`）。
- 补丁在新建隔离 worktree 的 `24acf19e0` 上 `git apply --check` 通过，反向检查通过。
- `scripts/checkpatch.pl --no-tree`：`total: 0 errors, 0 warnings, 168 lines checked`。

## 4. 离线验证

- **单文件编译**：复用 v6 构建树的
  `savedcmd_drivers/gpu/drm/panel/panel-oneplus-infiniti-aa601.o` 参数，将源文件替换为
  `tmp-m102/linux-perpetua-m102` 的修改文件、输出到 `tmp-m102/panel-test.o`，clang 返回
  rc=0，无 warning/error。
- **五档 DRM 校验回归**（Termux 侧 C 程序与 WSL 侧 Python 双重执行）：按 `AA601_MODE`
  宏和 `drm_mode_validate_basic()` 的完全相同的条件检查五个模式，全部返回 `MODE_OK`；
  60/90/120/144Hz 的 `vsync_start/end` 与修改前逐一相同，165Hz 由 2752/2754 修正为
  2774/2776；五档 vrefresh 均与目标一致（见 §2 表）。C 检查输出：

  ```text
  60Hz clock=499258 vsync=6231/6233 vtotal=6275 vrefresh=60.00 status=MODE_OK
  90Hz clock=499258 vsync=4139/4141 vtotal=4183 vrefresh=90.01 status=MODE_OK
  120Hz clock=499258 vsync=3094/3096 vtotal=3138 vrefresh=119.99 status=MODE_OK
  144Hz clock=611710 vsync=3160/3162 vtotal=3204 vrefresh=143.98 status=MODE_OK
  165Hz clock=611710 vsync=2774/2776 vtotal=2796 vrefresh=164.99 status=MODE_OK
  ALL_FIVE_VALID; 60/90/120/144 UNCHANGED; 165 vsync 2774/2776 in 24-line vblank
  ```

## 5. 构建与产物

### 5.1 环境与构建

WSL（root，经 SSH + `wsl -d cyrene-wsl` 调用），`$WORKSPACE=/root/PLK110-denial`。主机恢复后
按最小环境重建（此前清理删除了所有 `tmp-m*`/`build-infiniti*`）：

| 项目 | 值 |
| --- | --- |
| 内核基线 | `$WORKSPACE/linux-perpetua-v74`（分支 `plk110`，HEAD `96936b752`，干净） |
| v6 基线提交 | `24acf19e0`（`f58332f47` + `0039` 禁用 `mdss_dp0`） |
| 重建源 worktree | `$WORKSPACE/tmp-m102/linux-perpetua-m102`，分支 `m102-v7-refresh`，HEAD `48dd1d24a1cffc30d07b8d673c465fc519380dca`（`24acf19e0` + `0040`） |
| 构建脚本 | `$WORKSPACE/repo/scripts` 复制到 `tmp-m102/scripts`：`build-boot-local.sh` SHA-256 `cf3b0330...`，`infiniti-debug.config` `57fbb51a...`，`infiniti-external-root.config` `31167fe0...` |
| 构建树（唯一） | `$WORKSPACE/build-infiniti-v74-extroot-v7` |
| 输出目录 | `$WORKSPACE/releases/local-infiniti-v74-extroot-v7-refresh` |
| wrapper | `tmp-m102/run-debug-extroot-v7.sh`，SHA-256 `d7db219d699ab4a2521bb76a83bcde4f85e2ccd19939654592c25db6e3424c29` |
| 固定版本横幅 | `KBUILD_BUILD_USER=AskaEth`、`KBUILD_BUILD_HOST=perpetua`、`KBUILD_BUILD_TIMESTAMP="Tue Dec 29 07:53:29 UTC 2026"`、`KBUILD_BUILD_VERSION=1`、`JOBS=12` |
| 工具 wrapper | `tmp-m102/bin/pahole`（去掉 `-j*`，串行 BTF）与 `tmp-m102/bin/mkfs.erofs`（固定 UUID `12345678-1234-1234-1234-123456789abc`） |
| Phonewave / tail | `phonewave-main` HEAD `8b505d8`；`vault/infiniti/firmware/tail` 固件 + `OnePlus-15-tplg.bin`（24,396 B，SHA-256 `6183a3b6bec3b2ba8dcf78a9b2921232b1268f7e5a0c5196658ea6daed71fa60`，复用 M93 保留的 v6/v74 同源文件） |

磁盘保护：构建前 `/mnt/c` 可用 80G；wrapper 在可用空间 <30GB 或已存在任何
`build-infiniti*` 目录时直接中止，保证全程只有一个构建树，日志保存在
`evidence/disk-guard.log`。首次完整构建命令等价于：

```sh
./scripts/build-boot-local.sh --build-kernel --variant debug \
  --extra-config .../infiniti-external-root.config \
  --variant-suffix "-extroot-v7-refresh"
```

完整编译/打包退出码 0。首次打包时 `TAIL_DIR` 使用 `phonewave-main/devices/infiniti/boot/tail`
（默认 tail），在后续核对中发现其缺少 v6 extroot tail 已有的 `OnePlus-15-tplg.bin`
（v6 tail 1,030 个普通文件，首次 tail 1,029 个）；随即用
`phonewave-main` tail + `OnePlus-15-tplg.bin` + `vault/infiniti/firmware/tail` 重新执行
`phonewave-main/image/boot-tail` 与 `android-gki boot`（内核 `Image`/`config`/`System.map`/DTB
不重新编译），得到最终 tail 与启动镜像；最终 tail 恢复为 1,030 个普通文件、25,157,632 B，
并包含 `OnePlus-15-tplg.bin`。`evidence/disk-guard.log` 记录构建前、构建后、清理后
`/mnt/c` 与 `/` 的 `df`。

清理：删除 `build-infiniti-v74-extroot-v7` 与 `tmp-m102`，`git worktree remove --force`
并删除临时分支 `m102-v7-refresh`，`sync` + `fstrim -v /`（trim 929.7 GiB）；清理后
`/mnt/c` 可用 79G，`/root/PLK110-denial` 下无 `build-infiniti*`/`tmp-m102*` 目录，
`git worktree list` 仅剩 `linux-perpetua-v74` 主线工作区。构建日志、
`verify-v7.out`、`determinism.txt`、`tool-wrappers.log`、`disk-guard.log` 已复制到产物的
`evidence/` 后随构建树一起删除。

### 5.2 最终产物与哈希

输出目录：`$WORKSPACE/releases/local-infiniti-v74-extroot-v7-refresh/`
（顶层 + `debug-extroot-v7-refresh/`；顶层与变体目录 boot 镜像 `cmp` 一致）：

| 文件 | 大小 (B) | SHA-256 |
| --- | --- | --- |
| 顶层 `boot-debug-extroot-v7-refresh.img` | 100,663,296 | `5880fa4d34d4372eda3637d07a987e74ad72edcd3abfb9da3dc2f42508dd2dc3` |
| `debug-extroot-v7-refresh/boot-debug-extroot-v7-refresh.img` | 100,663,296 | 同上 |
| `debug-extroot-v7-refresh/artifacts/Image` | 53,565,952 | `df12997c1da91987831f3827d27a32ba570fa91a5ee1b97dabeb62f2ec4ec540` |
| `debug-extroot-v7-refresh/artifacts/kernel.config` | 263,368 | `71838f052064ed9dabdc97cb9a07a1ac511d68cc6fc6498a2313b1eeaf576152` |
| `debug-extroot-v7-refresh/artifacts/System.map` | 9,704,480 | `eab6b5a8d4e4a8940c077736cd1bdb00fc1c85abffb8936ea3065422654ed20c` |
| `debug-extroot-v7-refresh/artifacts/Module.symvers` | 1,182,703 | `aa2bf225e96828b2bac9622492fc2921aecbebb7f53565ca33381b40b704c7f5` |
| `debug-extroot-v7-refresh/artifacts/kaanapali-oneplus-infiniti-extroot.dtb` | 169,407 | `7549f9b33ce30830db8f2025036a83d50a336c0ad5f38af1bbf1696020ebfbcd` |
| `debug-extroot-v7-refresh/tail.erofs` | 25,157,632 | `89a5f34b5f08dccd4fa91c3541fe0980a3fde5daa519c8af67993fac4f59ccd8` |
| `debug-extroot-v7-refresh/manifest.json` | 167 | `4fcc3367cf30c74de30c2ecdee7ca83b827ed083f8b4b5f75b803c2fe3e5450e` |
| 顶层 `SHA256SUMS` | 100 | `652bf1473e00bc4765f8d75ac93e9cff51781579c877f9dc7f359fad89c48d36` |
| `debug-extroot-v7-refresh/SHA256SUMS` | 349 | `feff54fb89d0e93051075c32fc6b8e8a9ff343cd3c93531243055e3b3c969e5a` |

顶层与变体 `SHA256SUMS` 的 `sha256sum -c` 全部 OK。
`manifest.json`：`{"release": "7.4.0", "device": "infiniti", "variant":
"debug-extroot-v7-refresh", "extra_config":
"/root/PLK110-denial/tmp-m102/scripts/infiniti-external-root.config"}`。
`debug-extroot-v7-refresh/` 保留 `artifacts/`（另存 DTB）、`evidence/`、`modules-root/`、
`tail.erofs`；`evidence/` 包含 `verify-v7.out`、`determinism.txt`、`build.log`、
`tool-wrappers.log`、`disk-guard.log`、`verify-header.txt`、`boot.img-verify.txt` 与解包证据。

### 5.3 静态与确定性验证

- **内核横幅**：`Linux version 7.4.0 (AskaEth@perpetua) ... #1 SMP PREEMPT_DYNAMIC Tue Dec 29
  07:53:29 UTC 2026`（`BANNER_ASKETH_PERP=1`，`BANNER_TIMESTAMP=1`）。
- **boot 镜像**：`avbtool verify_image` 通过（NONE vbmeta footer，sha256 覆盖
  78,729,216 bytes）；`unpack_bootimg` header v4、ramdisk 0、os 17.0.0 / 2026-11、
  cmdline 空；解包 kernel 与 `artifacts/Image` `cmp` 一致；`kernel_size = 53,565,952`；
  `tail.erofs verified: 25,157,632 bytes at offset 53,571,584`。
- **配置**：与 v6 `kernel.config` 逐字节一致；`CONFIG_BUILTIN_DTB_NAME=
  "qcom/kaanapali-oneplus-infiniti-extroot"`，extroot 片段各 `=y`，`modules.builtin` 含
  `uas.ko`、`qcom_battmgr.ko`、`qcom_pil_info.ko`、`qcom_q6v5_pas.ko`、`qcom_sysmon.ko`，
  `modules-root` 残留 `.ko*` 为 0，`modules-root` 共 1001 个文件。
- **tail**：1,300 总条目 / 1,030 普通文件 / 270 目录，大小 25,157,632 B（与 v6 相同），
  包含 `OnePlus-15-tplg.bin`。
- **DTB**：SHA-256 与 v6 完全相同（`7549f9b3...`）；`dtc -I dtb -O dts` 检查：
  `display-subsystem@9800000` `okay`；DPU `display-controller@9801000` 存在且
  `qcom,dpu-disable-multirect` 属性计数 1；`dsi@9ac0000` `okay`、`dsi@9ac3000` `disabled`；
  `displayport-controller@9ad2000` `disabled`（`DP0_STATUS_DISABLED=True`）；
  `usb@a600000` `okay` 且 `role-switch-default-mode = "host"`（extroot 0030 保留）。
  Image 字符串计数：`qcom,dpu-disable-multirect`=2、`role-switch-default-mode`=2。
- **0037-02 调试日志保留**：`dpu-plane: prepare_fb`、`dpu-plane: check`、
  `dpu-plane: commit` 各 1；`dpu-sspp: %s fmt=` 2；`dpu-dsc: intf`、`dpu-vid: intf`、
  `dsi-mode: set`、`dsi-timing: mode=`、`dsi-dsc: params`、`dsi-dsc: timing` 各 1；
  `QCOM_COMPRESSED` 1、`LINEAR` 2。
- **0040 已编入**：`Image` 中 `failed to set the refresh rate` 出现 2 次（0031 set_refresh
  错误路径）；`System.map` 含 `oneplus_aa601_set_refresh` 与
  `oneplus_aa601_can_set_refresh`（`lookup_rate` 被内联）；Image SHA 与 v6 不同
  （`df12997c...` vs `64663283...`），config/DTB 不变；§2/§4 的五档 timing 校验全部
  `MODE_OK`，165Hz 为 `vsync 2774/2776`。
- **确定性**：
  - 强制重链/DTB 重建 pass：删除 `vmlinux*`、`System.map`、`arch/arm64/boot/Image`、
    `.tmp_vmlinux*`、`utsversion.h`、`init/version-timestamp.o` 与目标 DTB 后重跑
    `make Image modules` + 打包，与首次构建逐字节一致：`Image`、`System.map`、
    `kernel.config`、DTB、`verify-header.txt` 的 SHA-256 完全相同。
  - 最终 tail/boot 重打包 pass：连续两次 `boot-tail` + `android-gki boot` 得到逐字节一致的
    `tail.erofs`（`89a5f34b...`）与 boot 镜像（`5880fa4d...`）。
  - 证据：`evidence/determinism.txt`。

## 6. 真机刷写与验证（未执行）

本次未接触真机、SSD 或分区，未执行任何刷写。后续真机验证预期：

- `ls /dev/dri` 出现 `card0`/`renderD128`，`msm_drm` component master 绑定，显示与 v6-nodp
  一致；
- `cat /sys/class/drm/card0-DSI-1/modes` 应包含 `1272x2772@165`，即 60/90/120/144/165 五档
  全部出现（M89 之前只有 60/90/120/144）；
- Denial 选择 165Hz 后应成功（不再被 `drm_mode_validate_basic` 剪掉）；60↔90↔120 之间以
  及 144↔165 之间应通过 `set_refresh()` 免 modeset 切换（相等链路时钟），跨 120↔144/165
  仍为完整 modeset；
- 若 165Hz 仍不可用，记录完整 `dmesg`/`journalctl -k` 与 `/sys/class/drm/card0-DSI-1/modes`
  以及 Denial 日志继续定位（注意区分模式校验、DPU 等时钟、面板命令切换三类原因）。

回滚：刷回原 `boot` 备份或可启动的 v6/v5d 镜像；不要刷另一槽、`persist`、`modemst1/2` 或
分区表。本镜像未同步到手机/Windows。

## 7. WSL 临时产物与清理

- 保留：`$WORKSPACE/releases/local-infiniti-v74-extroot-v7-refresh/`
  （顶层 `boot-debug-extroot-v7-refresh.img`、`SHA256SUMS`；变体目录
  `debug-extroot-v7-refresh/` 含 `artifacts/`、`evidence/`、`modules-root/`、`tail.erofs`、
  `manifest.json`、`SHA256SUMS`）。未同步到手机/Windows，未刷写。
- 已删除：`$WORKSPACE/build-infiniti-v74-extroot-v7`（唯一构建树）、
  `$WORKSPACE/tmp-m102`（含源 worktree、脚本、wrapper、工具 wrapper 与日志副本，日志已复制
  到产物 `evidence/`）、重建期间临时目录 `tmp-m102-repack`；临时分支
  `m102-v7-refresh` 已删除，`linux-perpetua-v74` 的 worktree 列表仅剩主线 `plk110` 工作区。
  最终 `df -h /mnt/c /`：`/mnt/c` 79G 可用，`/` 880G 可用（`fstrim` 释放 929.7 GiB）。
- 恢复过程中发现并清理了共享 `linux-perpetua-v74/.git` 中 12 个 0 字节损坏 loose object
  （主机掉电/清理残留）；`24acf19e0` 与主线 `96936b752` 完好。M103 的三个
  `m103-*` 分支 ref 仍指向已不存在的对象（非本任务创建/修改，未处理）。
