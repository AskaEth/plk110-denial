# extroot debug v3 构建（M64）：DPU 10-bit UBWC 对齐 vendor 格式

最后更新：2026-12-29（补历史快照标注；原构建日期 2026-12-28）

> **历史快照 / 诊断变体（2026-12-29 标注）**：v3 已被后续 v4/v5/v6 与 2026-12-29 v6 真机 bringup 取代。v3 的 `0031-dpu` 补丁已在真机验证：应用后仍花屏。当前真机事实以 [`extroot-v6-bringup.md`](extroot-v6-bringup.md) 为准（DRM 绑定真正阻塞是 deferred `mdss_dp0`，`0039` 禁用后 `msm_drm`/`msmdrmfb` 绑定成功；当前剩余为颜色映射、开机动画、165 Hz 与 audio-codec/USBSS 问题），构建见 [`extroot-v6-build.md`](extroot-v6-build.md)。下文构建环境、补丁内容、哈希与验证证据保留。

范围：纯离线构建与静态验证，未接触真机、未 push。在 WSL 中基于 `linux-perpetua-v74`
`plk110` HEAD `96936b752` 建立隔离 git worktree（`$WORKSPACE/tmp-m64/linux-perpetua-m64`），
应用 `patches/0030-arm64-dts-qcom-kaanapali-oneplus-infiniti-extroot-default-usb-host.patch`
（M55 的 extroot 默认 USB host DTB）与
`patches/0031-dpu-restrict-10bit-ubwc-to-vendor-formats.patch`（仅 UBWC 格式表修复），
在独立构建树/输出目录构建 extroot debug v3 变体 `boot-debug-extroot-v3.img` 与
`init_boot-extroot.img`。基线为 v7.4 `plk110` HEAD `96936b752`（release `7.4.0`）。
未包含 `0031-panel-ad296-modeset-free-refresh-switch.patch`（隔离 UBWC 修复，不改变刷新率行为）。
未修改共享 `linux-perpetua-v74`、`tmp-m55` worktree、`phonewave-main`，未触碰正常 v74、
M54 v74-extroot 与 extroot-v2 的构建树/输出目录。

## 1. 背景与根因（来自 M57 离线调查）

- Denial journal（`notes/display-color-hdr-offline.md` §2.1）显示 Denial 在 DSI-1 上选择
  `DRM_FORMAT_XRGB2101010`（XR30）+ `DRM_FORMAT_MOD_QCOM_COMPRESSED`（UBWC）直扫/underlay：
  `scene imported output-local scanout directly ... format=DrmFourcc(XR30), modifier: Qcom_compressed`，
  同时 `TEST_ONLY` 接受了该组合；boot animation（simplefb 线性 `a8r8g8b8`）正常，deniald 接管后花屏。
- Stock vendor DPU 的 `sde_format_map_ubwc[]` 10-bit RGB 压缩格式只有 **ABGR2101010 / XBGR2101010**，
  XRGB2101010 仅为 linear（`refs/op15-modules/.../sde_formats.c`）。Mainline 则相反：原来的
  `qcom_compressed_supported_formats[]` 宣告 `ARGB2101010` / `XRGB2101010`（没有 ABGR/XBGR），
  且 `mdp_formats_ubwc[]` 除 ABGR/XBGR2101010 外还额外收录了按相同元素序映射的
  XRGB2101010 / ARGB2101010 表项。因此 Denial 的 XR30 modifier 查询得到 `Qcom_compressed` 并被接受，
  走上 stock 不支持的压缩路径。
- 补丁 `0031-dpu-restrict-10bit-ubwc-to-vendor-formats.patch`：
  - `dpu_plane.c` 的 `qcom_compressed_supported_formats[]` 把 10-bit 项由
    `DRM_FORMAT_ARGB2101010`/`DRM_FORMAT_XRGB2101010` 换成 vendor 支持的
    `DRM_FORMAT_ABGR2101010`/`DRM_FORMAT_XBGR2101010`；
  - `mdp_format.c` 的 `mdp_formats_ubwc[]` 删除 XRGB2101010 / ARGB2101010 两个 UBWC 表项，
    保留 ABGR/XBGR2101010 与 8-bit 格式/NV12/P010。
  - 结果：XR30 的 modifier 查询回退到 LINEAR；8-bit 与 ABGR/XBGR 10-bit UBWC 保持可用。
- v3 相对 v2（`notes/external-usb-root.md` §10）只增加该 DPU 补丁：保留 0030 extroot host DTB、
  `CONFIG_BUILTIN_DTB_NAME="qcom/kaanapali-oneplus-infiniti-extroot"`、extroot 配置片段与
  `initramfs-init-extroot`，因此外置 SSD 启动逻辑与 v2 相同，变量只有 10-bit UBWC 格式表。
  预期启动后 journal 中输出池不再是 `XR30 + Qcom_compressed`（应为 `XR30 + Linear` 或 `XR24`），
  若花屏消失即可确认根因；若仍花屏，按 §6 的下一层 A/B 继续排查。

## 2. 输入、补丁与隔离环境

环境：WSL（root，经 SSH + `wsl -d <distro>` 调用），`$WORKSPACE` 为 WSL 工作区根目录，
工具链 `. $HOME/kernel-env.sh`，`TOOLS_PATH=$WORKSPACE/tools`。

| 项目 | 值 |
| --- | --- |
| 内核基线 | `$WORKSPACE/linux-perpetua-v74`，分支 `plk110`，HEAD `96936b752b5033e0c3977fd76b00c975b40eca60`，release `7.4.0` |
| 构建用隔离 worktree | `$WORKSPACE/tmp-m64/linux-perpetua-m64`（`git worktree add --detach ... 96936b752`），干净，HEAD `7f9aec3df` = `96936b752` + `13e42d9db`（0030）+ `7f9aec3df`（0031-dpu，commit `7f9aec3dfe0511d4711a2030e4e9c7dd0d6fede3`） |
| Phonewave | `$WORKSPACE/phonewave-main`，分支 `infiniti-main`，HEAD `8b505d8`，干净 |
| Tail 暂存 | `$WORKSPACE/tmp-m53/tail-stage`（复用 v74/v2 已含 `firmware/qcom/kaanapali/OnePlus-15-tplg.bin`，24,396 B，SHA-256 `6183a3b6bec3b2ba8dcf78a9b2921232b1268f7e5a0c5196658ea6daed71fa60`） |
| Stock boot 模板 | `$WORKSPACE/vault/infiniti/stock/boot.img` |
| Init_boot 模板 | `$WORKSPACE/images/denial-mobile-2026.12.20/denial-mobile-2026.12.20/init_boot.img`，SHA-256 `0ddacba4928ccb7b0d6cfd12dd2b625e1975f86a3e2758effd6ec0572068df70` |
| 补丁（项目/WSL `repo` 副本一致） | `0030-*.patch` `c2fc20ac8524ceb0eabded0cd05478e46beaf56e7778fe7e4c65fb5514e775f9`；`0031-dpu-*.patch` `99048d1bc75183f1cccdee4ada31ddedb5903a41d987ec34a08fd0f9d2cb1223` |
| 脚本副本（项目/WSL `repo` 一致，位于 `tmp-m64/scripts/`） | `build-boot-local.sh` `cf3b03308738847ee9878992e8c11e0c5138562d0c25cef95e9ed58326d2615c`；`build-init-boot-extroot.sh` `f46cfb3fa6882e005f7b32fdcc69ee2a252f565614e708d527d54e483cad08f0`；`infiniti-debug.config` `57fbb51aea7183d664e205b0edc528dc35927bc6fbae46a2aa11d4f6c9e37b13`；`infiniti-external-root.config` `31167fe08c6b279180da3b5c5510e89cf8c4b6d3ef2c60a201065edef2f72a0f`；`initramfs-init-extroot` `9ba6cce7bd03a6fa4c790ef63d34f5cdf261ad303af22030f64684c0639822d4` |
| 新构建树 | `$WORKSPACE/build-infiniti-v74-extroot-v3-debug`（全新） |
| 新输出目录 | `$WORKSPACE/releases/local-infiniti-v74-extroot-v3`（全新） |

隔离说明：0030 与 0031-dpu 只通过 `git am` 提交在 `tmp-m64/linux-perpetua-m64` worktree 中
（`13e42d9db`、`7f9aec3df`）；共享 `linux-perpetua-v74` HEAD 仍为 `96936b752` 且 `git status` 干净；
`tmp-m55/linux-perpetua-m55` 仍为 `0069aa023` 且干净；`phonewave-main` 干净。
`0031-panel-ad296-modeset-free-refresh-switch.patch` 未应用。

## 3. 构建命令

Wrapper `$WORKSPACE/tmp-m64/run-debug-extroot-v3.sh`：

```sh
#!/bin/bash
set -euo pipefail
source $HOME/kernel-env.sh
export TOOLS_PATH=$WORKSPACE/tools
export WORKDIR=$WORKSPACE
export DEVICE=infiniti
export KERNEL_SRC=$WORKDIR/tmp-m64/linux-perpetua-m64
export BUILD_DIR=$WORKDIR/build-infiniti-v74-extroot-v3-debug
export DEBUG_BUILD_DIR=$BUILD_DIR
export DEBUG_CONFIG=$WORKDIR/tmp-m64/scripts/infiniti-debug.config
export PHONEWAVE_DIR=$WORKDIR/phonewave-main
export TAIL_DIR=$WORKDIR/tmp-m53/tail-stage
export VAULT_DIR=$WORKDIR/vault/infiniti
export STOCK_BOOT=$WORKDIR/vault/infiniti/stock/boot.img
export OUTPUT_DIR=$WORKDIR/releases/local-infiniti-v74-extroot-v3
export JOBS=12
cd $WORKDIR/tmp-m64
./scripts/build-boot-local.sh --build-kernel --variant debug \
  --extra-config $WORKDIR/tmp-m64/scripts/infiniti-external-root.config \
  --variant-suffix -extroot-v3
```

实际执行：`cd $WORKSPACE/tmp-m64 && ./run-debug-extroot-v3.sh > build-v3.log 2>&1`
（完整编译 debug 内核 `Image modules` 并打包）。

`init_boot-extroot.img` 采用**从官方 `init_boot.img` 模板重新构建**（非直接复制 v2，随后与 v2 哈希比对）：

```sh
cd $WORKSPACE/tmp-m64
TOOLS_PATH=$WORKSPACE/tools KERNEL_SRC=$WORKSPACE/tmp-m64/linux-perpetua-m64 \
  ./scripts/build-init-boot-extroot.sh \
  --template $WORKSPACE/images/denial-mobile-2026.12.20/denial-mobile-2026.12.20/init_boot.img \
  --evidence $OUTPUT_DIR/init-boot-extroot \
  --template-sha256 0ddacba4928ccb7b0d6cfd12dd2b625e1975f86a3e2758effd6ec0572068df70 \
  --output $OUTPUT_DIR/init_boot-extroot.img
```

为验证可复现性，另再独立构建一次到 `$WORKSPACE/tmp-m64/rebuild-init/r1.img` 并与输出 `cmp`。

## 4. 产物与哈希

`$WORKSPACE/releases/local-infiniti-v74-extroot-v3/`（顶层 + `debug-extroot-v3/` + `init-boot-extroot/` 证据目录）：

| 文件（`$WORKSPACE/releases/local-infiniti-v74-extroot-v3/`） | 大小 | SHA-256 |
| --- | --- | --- |
| `boot-debug-extroot-v3.img` | 100,663,296 | `73a751b0e0855440bceae2d100b9032d607cf6d798b9aeaccbf74c94492bf178` |
| `init_boot-extroot.img` | 8,388,608 | `32e7574739fb1b2303fd8acd31a2d4ac9de1507f0de24c45400a7d2df4c43f9c` |
| `debug-extroot-v3/artifacts/Image` | 53,500,416 | `e3d113887593eb588b55d64905c4d48c98ddc43226e36948f048ca480995c59b` |
| `debug-extroot-v3/artifacts/kernel.config` | 263,347 | `1149949ea40337cd086fa448ff2ca8b0ad7e8cb05d4dafe943ead483bb7226f2` |
| `debug-extroot-v3/tail.erofs` | 25,157,632 | `a709b8c69691dbfdbc4c01cf8fbf5bc5607ac9dfc298d4e381a5e47f05e1bbac` |
| `debug-extroot-v3/artifacts/System.map` | 9,703,866 | `f951c65d58959fd9ce55bae1b8f85aadfe33807f5162df4433574e18286802b1` |

- 顶层 `boot-debug-extroot-v3.img` 与 `debug-extroot-v3/boot-debug-extroot-v3.img` `cmp` 一致。
- `debug-extroot-v3/SHA256SUMS`（4 项：Image、kernel.config、tail.erofs、boot-debug-extroot-v3.img）与
  `init-boot-extroot/SHA256SUMS`（`../init_boot-extroot.img`）全部 `OK`；输出目录顶层 `SHA256SUMS`
  含 `boot-debug-extroot-v3.img` 与 `init_boot-extroot.img` 两项（init_boot 行在构建后追加），`sha256sum -c` 全部 `OK`。
- `debug-extroot-v3/manifest.json`：`{"release": "7.4.0", "device": "infiniti", "variant": "debug-extroot-v3", "extra_config": "$WORKSPACE/tmp-m64/scripts/infiniti-external-root.config"}`。
- `kernel.config` 哈希与 v2 相同（`1149949...`），即 extroot 配置与 v2 完全一致。
- `init_boot-extroot.img` 选择**从官方模板重新构建**而非复制 v2：模板 SHA-256 校验通过
  （`0ddacba4...`），`init-boot-extroot/init-boot-extroot.txt` 记录 `init_sha256 9ba6cce7...`、
  `changed_ramdisk_files: ./init`；输出哈希 `32e75747...` 与 v2 的 `init_boot-extroot.img` 逐字节相同；
  另外独立再构建一次到 `$WORKSPACE/tmp-m64/rebuild-init/r1.img`，与输出 `cmp` 一致（可复现）。
  AVB/解包：`Algorithm: NONE`、salt `1a1c2709...` 与模板一致、Digest `0453131f...`、image size 3,469,312 B；
  header v4、`kernel_size 0`、`ramdisk size 3,462,884`、os version/level None；`/init` 含 `extroot waiting up to`。
- `tail.erofs` 由本次构建重新打包：挂载核验 1,030 个文件 / 988 个 `*.ko*`；含 `OnePlus-15-tplg.bin`
  （24,396 B，SHA-256 `6183a3b6...`）且 `7.4.0/config` 哈希与 v2 相同（`1149949...`）；7 个内置模块
  （`uas`、`qcom_battmgr`、`qcom_pil_info`、`qcom_common`、`qcom_q6v5`、`qcom_q6v5_pas`、`qcom_sysmon`）
  在 `modules-root` 与 tail 中均无 `.ko`（tail 仅剩其它平台 `qcom_q6v5_adsp.ko.zst`、`qcom_q6v5_mss.ko.zst`、`qcom_wcnss_pil.ko.zst`）。
  与 v2 的 tail 哈希不同（`a709b8c6...` vs `edea9cd5...`），因为尾包内嵌本次重建的模块与新的 `System.map`
  （抽查模块差异位于 `.note.gnu.build-id`，内核 config 与 tplg 相同）。

WSL 临时产物保留在 `$WORKSPACE/tmp-m64/`：`linux-perpetua-m64` worktree、`scripts/`、`patches/`、
`run-debug-extroot-v3.sh`、`build-v3.log`、`verify-v3.sh`、`verify-v3.out`、`dump_ubwc.py`、`rebuild-init/r1.img`；
Termux 侧未创建临时文件（仅 wt-64 中本笔记）。

## 5. 静态验证

完整输出见 `$WORKSPACE/tmp-m64/verify-v3.out`。

- **配置差异**（`debug-extroot-v3/artifacts/kernel.config` vs 正常 v74 `debug/artifacts/kernel.config`）：
  `diff -u` 恰为 9 处配置项（9 对 `+/-` 行，与 v2 完全相同）：
  `CONFIG_BUILTIN_DTB_NAME`（`qcom/kaanapali-oneplus-infiniti` → `qcom/kaanapali-oneplus-infiniti-extroot`）、
  `CONFIG_BATTERY_QCOM_BATTMGR` `m→y`、`CONFIG_USB_UAS` `m→y`、`CONFIG_QCOM_PIL_INFO` `m→y`、
  `CONFIG_QCOM_RPROC_COMMON` `m→y`、`CONFIG_QCOM_Q6V5_COMMON` `m→y`、`CONFIG_QCOM_Q6V5_PAS` `m→y`、
  `CONFIG_QCOM_SYSMON` `m→y`、`CONFIG_QCOM_QMI_TMD` `m→y`；其余完全相同。
  `build-infiniti-v74-extroot-v3-debug/extra-config.log` 仅有 `QCOM_QMI_TMD` 一条 warning。
- **模块/内建**：`modules.builtin` 含 `uas.ko`、`qcom_battmgr.ko`、`qcom_pil_info.ko`、`qcom_common.ko`、
  `qcom_q6v5.ko`、`qcom_q6v5_pas.ko`、`qcom_sysmon.ko`；`modules-root` 与 `tail.erofs` 中这些名称的
  `.ko*` 均为 0 个（tail 中仅其它平台模块见 §4）。
- **构建源树（0030 + 0031-dpu）**：`tmp-m64/linux-perpetua-m64` `git log 96936b752..HEAD` 为
  `13e42d9db`（0030 DTB host）与 `7f9aec3df`（0031-dpu），工作树干净。`qcom_compressed_supported_formats[]`
  为 `ABGR8888`、`ARGB8888`、`XBGR8888`、`XRGB8888`、`ABGR2101010`、`XBGR2101010`、`BGR565`、`NV12`、`P010`
  （无 `XRGB2101010`/`ARGB2101010`）；`mdp_formats_ubwc[]` 中 10-bit 仅 `ABGR2101010`/`XBGR2101010`
  （XRGB2101010/ARGB2101010 表项已删）。
- **编译产物二进制校验**：
  - `System.map` 含 `uas_probe`、`qcom_battmgr_probe`、`qcom_pas_probe`、`mdp_formats_ubwc`、
    `__dtb_kaanapali_oneplus_infiniti_extroot_begin`；`Image` 中 `role-switch-default-mode` 出现 2 次
    （驱动属性名 1 + 内嵌 DTB 1；正常 v74 debug Image 为 1 次）。
  - `vmlinux` 的 `mdp_formats_ubwc` 符号大小：v3 `0x240`（576 B，9 项）vs v2 `0x2c0`（704 B，11 项）；
    解析符号所在 `.rodata` 得 v3 表项 fourcc 依次为 `BG16`、`AB24`、`AR24`、`XB24`、`XR24`、`AB30`、`XB30`、
    `NV12`、`P010`（v2 另有 `XR30`、`AR30`；v3 无 XR30/AR30）。
  - 反汇编 `dpu_plane.o` 的 `dpu_plane_format_mod_supported`：v3 内联比较常量为
    AB30 `0x30334241`、XB30 `0x30334258` 与 8-bit/NV12/P010，**没有** AR30 `0x30335241` / XR30 `0x30335258`；
    v2 恰为 AR30/XR30 且无 AB30/XB30。
- **Boot 镜像校验**：`avbtool verify_image` 通过（`NONE vbmeta` footer、sha256 hash 78,663,680 bytes）；
  `unpack_bootimg` header v4、`kernel_size 53,500,416`、`ramdisk 0`、os 17.0.0 / 2026-11；
  解包 kernel 与 `artifacts/Image` `cmp` 一致；构建日志 `tail.erofs verified: 25157632 bytes at offset 53506048`。
- **正常/历史产物未改动**：`releases/local-infiniti-v74/boot-daily.img` `1d93e85d...`、`boot-debug.img`
  `c535ecca...`；`releases/local-infiniti-v74-extroot/boot-debug-extroot.img` `60cfedbb...`；
  `releases/local-infiniti-v74-extroot-v2/boot-debug-extroot-v2.img` `f1d84635...`、`init_boot-extroot.img`
  `32e75747...`；`build-infiniti-v74/.config` `8ceb4aa0...`、`build-infiniti-v74-debug/.config` `553690d6...`、
  `build-infiniti-v74-extroot-debug/.config` `7a6006bf...` 与其 `Image` `2d3d3df2...` 均未变。
  共享 `linux-perpetua-v74` HEAD `96936b752` 干净；`tmp-m55/linux-perpetua-m55` HEAD `0069aa023` 干净；
  `tmp-m64/linux-perpetua-m64` HEAD `7f9aec3df` 干净；`phonewave-main` HEAD `8b505d8` 干净。
  `tmp-m64/scripts/` 与 `tmp-m64/patches/` 文件哈希与项目提交一致（见 §2；`build-init-boot-extroot.sh` 为
  `f46cfb3f...`，旧 `verify-v2.out` 中残留的 `ac77ee48...` 是当时较早副本，v2 实际构建记录与项目当前版本一致）。

## 6. 真机刷写与测试步骤（未执行）

前置与 `notes/external-usb-root.md` §10.5 相同：备份当前活动槽 `boot`/`init_boot`/`vendor_boot`/`dtbo`/`vbmeta`
与只读 `persist`；刷入匹配固件的 `flags=3` vbmeta；外置 SSD 按该笔记 §6 准备（GPT `PARTNAME=denial` +
官方 `userdata.img` + 根标记），Android 侧已卸载/弹出 `denial`，不接受格式化提示。v3 只刷当前活动槽：

```sh
fastboot flash boot      boot-debug-extroot-v3.img
fastboot flash init_boot init_boot-extroot.img
fastboot reboot
```

（若已刷 v2 的同一 `init_boot-extroot.img` 且哈希一致，可只重刷 `boot`；v3 输出目录仍提供独立
`init_boot-extroot.img` 及证据。测试结束后恢复：`fastboot flash init_boot init_boot.img` 并刷回原 `boot` 备份。
不要写 `persist`、`modemst1/2`、分区表或另一槽。）

观察与判定：

- **显示修复（本版本主要目标）**：Denial 桌面不再花屏。进入系统后检查 journal：
  ```sh
  journalctl -b -u denial.service --no-pager | grep -E "output pool|scanout|XR30|Qcom_compressed|Linear|modifier"
  ```
  预期 `allocated output pool ... format=DrmFourcc(XR30) ... scanout=... Linear`（或回退 `XR24`），
  不再出现 `format=DrmFourcc(XR30), modifier: Qcom_compressed`；`TEST_ONLY` 仍接受新组合。
  同时确认 boot animation、面板 60 Hz 模式、亮度/触摸等正常。
- **外置根启动（沿用 v2 逻辑）**：`findmnt /` 指向 USB SSD `denial` 分区；`lsblk -o NAME,PARTLABEL,MOUNTPOINT,SIZE`
  显示 `PARTLABEL=denial` 为 `/`；`cat /sys/class/typec/port*/data_role` 为 `[host]`；
  `dmesg | grep -iE 'soccp|q6v5|pmic|glink|ucsi|battmgr|uas|xhci|dwc3|sd '` 可见 SOCCP attach/PMIC GLINK/UAS。
- **启动日志（phone-init）**：`initramfs-init-extroot` 的 `mark()` 输出 `phone-init: extroot ...` 到 `/dev/kmsg`；
  失败后（拔 SSD 进内部系统或 bootloader）读取 pstore：
  ```sh
  sudo mount -t pstore pstore /sys/fs/pstore 2>/dev/null
  grep -E 'phone-init:|soccp|q6v5|pmic|glink|ucsi|battmgr|uas|xhci|dwc3|usb ' /sys/fs/pstore/console-ramoops* 2>/dev/null | tail -200
  ```
- **失败 / rescue**：同 v2 —— bootloader 屏/`phone-init: rescue:` 表示未找到带根标记的 `denial`；强制 host DTB 下
  rescue USB gadget 可能无 UDC，用硬件键进 bootloader fastboot 重刷恢复；拔 SSD 可回到内部系统。
- **内部根回归**：拔 SSD 用同组镜像启动内部系统，确认 adsp/cdsp 最终 running（modem 由 dmail 启动）、
  音频/传感器/modem 正常；早期 pstore 出现一次 adsp/cdsp `request_firmware failed` 属预期。

## 7. 未验证与风险

- 以上均为离线静态验证；XR30+UBWC 是否为花屏根因、修改后 Denial 是否回退 LINEAR、画面是否恢复，
  均**未真机验证**。
- 若改 LINEAR 后仍花屏：按 `notes/display-color-hdr-offline.md` §2.3/§5.1 做下一层 A/B
  （临时移除 8-bit `XRGB8888`/`ARGB8888` 的压缩宣告强制 XR24 linear；或用户态 `DENIAL_NO_VULKAN=1`、
  `DENIAL_RENDER_AHEAD=0`、`DENIAL_COMPOSER_CATCH_UP=redraw`），并抓 journal 与画面证据。
- `0031-dpu` 改变了所有客户端可见的压缩格式宣告：XRGB/ARGB2101010 的 compressed modifier 查询将回退
  LINEAR，ABGR/XBGR2101010 变为宣告支持 compressed（vendor 表支持）；8-bit 与 NV12/P010 UBWC 不变。
  其他合成器若显式依赖 XRGB/ARGB2101010 UBWC 会走 linear，功能正常但带宽/功耗可能上升。
- v3 **未包含**刷新率无 modeset 切换补丁 `0031-panel-ad296-modeset-free-refresh-switch.patch`，
  因此 60/90/120/144/165 切换行为与 v2 相同（仍会拒绝无 modeset 切换），这是有意隔离 UBWC 变量。
- v3 的 extroot 配置、DTB、init_boot、tail 与 v2 相同，v2 的既有风险（强制 host 导致 rescue USB 不可用、
  根前 PAS 请求 adsp/cdsp 固件失败后由 init 重启等，见 `notes/external-usb-root.md` §10.6）同样适用。
