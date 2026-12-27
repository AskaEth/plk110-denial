# 外置 USB SSD `denial` 分区根文件系统：可行性、配置与 v7.4 extroot 构建

最后更新：2026-12-27

范围：评估把 Denial 根文件系统放到外置 UAS-only USB SSD 的可行性，新增可选内核配置片段 `scripts/infiniti-external-root.config`、`scripts/build-boot-local.sh` 的额外配置合并（`EXTRA_CONFIG` / `--extra-config`）与变体后缀命名（`VARIANT_SUFFIX` / `--variant-suffix`），并用迁移后的 `linux-perpetua-v74` + `phonewave-main` 构建 v7.4 external-root 变体到独立输出目录。按用户决定，extroot 线是**单独的 debug-only 变体 `boot-debug-extroot.img`**（不提供 daily-extroot），正常发布线保持 `boot-daily.img` / `boot-debug.img` 不变。无真机接触、不推送，未覆盖 `$WORKSPACE/releases/local-infiniti-v74`（v7.4 正常构建）及旧构建树。

**结论摘要**

- `init_boot` 早期用户态在挂载根之前**不加载任何内核模块**（`/usr/lib/modules` 的 EROFS tail 只有在找到并挂载根之后才挂载）。正常 v7.4 配置里 `CONFIG_USB_UAS=m`（`uas.ko` 在 tail 中），外置 UAS-only 硬盘盒在早期 init 阶段不会被识别；extroot 片段把 `CONFIG_USB_UAS=y` 编进内核 Image。
- 其余早期路径依赖项（`USB_STORAGE`、`SCSI`、`BLK_DEV_SD`、`EXT4_FS`、`USB_XHCI_HCD`、`USB_XHCI_PLATFORM`、`USB_DWC3_DUAL_ROLE`、`USB_DWC3_QCOM`、`USB_ROLE_SWITCH`、`UCSI_PMIC_GLINK`、`TYPEC_MUX_WCD939X_USBSS`、`QCOM_PMIC_GLINK`、`PHY_QCOM_QMP_USB`）在 v7.4 正常配置中已经是 `=y`；片段显式固定它们。
- `CONFIG_BATTERY_QCOM_BATTMGR=y`（正常为 `=m`）配置合并与构建均干净通过，用于让 Oplus OTG VBUS 升压（PMIC GLINK 属性）在内核早期可用。**但可行性上有重要前提**：`qcom_battmgr` 与 `UCSI_PMIC_GLINK` 都是 PMIC GLINK 的 rpmsg/auxiliary 客户端，PMIC GLINK 需要运行在 ADSP 上的固件；而 `init_boot` 早期用户态注释明确“没有固件”，ADSP 固件（`qcom/kaanapali/oneplus/infiniti/adsp.mdt` 等）在找到并挂载根之后才由 `libexec/stock-firmware` 绑定，固件搜索路径也是那时才设置。因此**根挂载前的 UCSI 角色切换与 OTG VBUS 升压很可能尚未就绪**（见 §7.1、§8），不能仅靠 `=y` 保证 host 模式与供电；实际测试应使用带外接供电的 USB-C hub 或自供电硬盘盒，并预期可能需要后续 `init_boot` 调整（提前加载 ADSP 固件/强制 host 角色）。
- 已构建 v7.4 `debug-extroot` 变体 `boot-debug-extroot.img`（以及 `debug-extroot/` 目录）到 `$WORKSPACE/releases/local-infiniti-v74-extroot`，静态 AVB/解包/配置/模块校验全部通过（详见 §4–§5）；正常 v7.4 的 `boot-daily.img`/`boot-debug.img` 与构建树未改动。
- **Android 侧要求**：在 Android 里插入外置 SSD 后，vold 会自动 rw 挂载，必须先卸载/eject 该 `denial` 分区（如 `sm unmount public:8,100` 或设置里弹出存储），再重启进入 Denial；否则可能弄脏/损坏 ext4 根文件系统，且绝不接受 Android 的格式化提示（详见 §6.1、§8）。
- **未在真机验证**；早期 init 的等待逻辑存在时序隐患（§6、§8），外置 SSD 根可能需要后续 `init_boot` 改动才能真正可靠启动。

## 1. 可行性与需求

### 1.1 早期 init 如何选根

`phonewave-main/image/initramfs/init`（`init_boot` 通用早期用户态）：

1. 挂载 `proc`/`sysfs`/`devtmpfs`/`configfs`，创建 `phone` USB gadget 的 configfs 函数（此时**尚未写 UDC 绑定**）。
2. `part()` 遍历 `/sys/class/block/sd*`，在 `uevent` 中精确匹配 `PARTNAME=<名字>`；UFS 内部盘和 USB 盘都是 `sd*`，因此外置 USB SSD 的 GPT 分区只要名称精确为 `denial` 也会被找到。
3. 最多 30 次、每次 `sleep 1` 等待 `denial` 或 `userdata` 分区出现；**任一出现即退出等待循环**。
4. 按 `denial`、`userdata` 的顺序 `mount -t ext4 -o ro`，检查根内 `/usr/lib/phonewave-system/root` 标记；都没有则进入 rescue 安装屏。
5. 找到根之后才挂载 boot 分区 EROFS tail 到 `/usr/lib/modules`，随后 `exec switch_root` 启动 systemd。

因此要让外部 SSD 作为根：

- 分区表里必须有名称精确为 `denial`（全小写、无槽位后缀）的 Linux 分区，内含官方 `userdata.img` 根文件系统（含 `/usr/lib/phonewave-system/root` 标记）。
- 内核在早期 init 运行前就必须完成：Type-C 角色切换到 host → DWC3 host/xHCI → USB 枚举 → UAS/SCSI 探测 → `sdX1` 出现 → ext4 可挂载。**所需驱动全部必须 `=y` 内置**，不能依赖 `uas.ko` 等模块。
- 内部 `userdata`（Android）通常同时在 `sd*` 中可见；由于等待循环一见到 `userdata` 就退出，外置 `denial` 必须在内部 `userdata` 出现之前完成枚举，或之后修改 `init_boot`（见 §8 已知限制）。首次真机测试应使用 extroot **debug** 镜像配合 pstore 看早期枚举日志（§7）。

### 1.2 内核配置项

| 配置 | 正常 v7.4 daily/debug | extroot 片段 | 作用 |
| --- | --- | --- | --- |
| `CONFIG_USB_UAS` | `m`（`uas.ko` 在 tail） | `y` | UAS-only 硬盘盒必须内置；这是本次唯一需要从 `m` 改为 `y` 的存储驱动 |
| `CONFIG_USB_STORAGE` | `y` | `y`（固定） | USB 大容量存储（BOT） |
| `CONFIG_SCSI` / `CONFIG_BLK_DEV_SD` | `y` / `y` | `y`（固定） | SCSI 层与 sd 块设备 |
| `CONFIG_EXT4_FS` | `y` | `y`（固定） | init 用 `mount -t ext4` 挂根 |
| `CONFIG_USB_XHCI_HCD` / `CONFIG_USB_XHCI_PLATFORM` | `y` / `y` | `y`（固定） | DWC3 host 模式的 xHCI 主控 |
| `CONFIG_USB_DWC3` / `CONFIG_USB_DWC3_QCOM` / `CONFIG_USB_DWC3_DUAL_ROLE` | `y` / `y` / `y` | `y`（固定） | `a600000.usb` UDC/DRD 控制器 |
| `CONFIG_USB_ROLE_SWITCH` | `y` | `y`（固定） | Type-C 角色切换框架 |
| `CONFIG_UCSI_PMIC_GLINK` / `CONFIG_QCOM_PMIC_GLINK` | `y` / `y` | `y`（固定） | Type-C/UCSI 与 PMIC GLINK 通信 |
| `CONFIG_TYPEC_MUX_WCD939X_USBSS` | `y` | `y`（固定） | Type-C SuperSpeed mux |
| `CONFIG_PHY_QCOM_QMP_USB` | `y` | `y`（固定） | USB3 QMP PHY |
| `CONFIG_BATTERY_QCOM_BATTMGR` | `m` | `y` | Oplus OTG VBUS 升压控制（`NOTIF_OPLUS_OTG_*` / 属性 12、19）；`=y` 构建安全，但早期 VBUS 取决于固件/ADSP 就绪情况 |

`qcom_battmgr` 的 Kconfig 依赖 `QCOM_PMIC_GLINK`（`=y`）和 `I2C || !I2C`，`=y` 合并无警告；`debug-extroot` 的 `kernel.config` 与正常 v74 `debug` 的差异只有 `USB_UAS`、`BATTERY_QCOM_BATTMGR` 两项（均 `m`→`y`）。

### 1.3 片段文件

`Project/PLK110-denial/scripts/infiniti-external-root.config`（SHA-256 `b180409f5448a9bbd2fde22f54ee1ea4cf147411982f7ef5134494d49eaef722`），仅通过
`--extra-config` / `EXTRA_CONFIG` 显式启用；正常 daily/debug 构建默认不受影响。

## 2. 构建支持（`scripts/build-boot-local.sh`）

新增可选第二片段：

- `--extra-config FILE` 或环境变量 `EXTRA_CONFIG=FILE`（命令行优先）；文件必须存在可读，否则在构建前失败。相对路径按调用者当前工作目录解析并在进入 `KERNEL_SRC` 合并前规范化为绝对路径（`DEBUG_CONFIG` 同样处理）。
- `--build-kernel` 时在 `devices/config` 之后合并：debug 变体先合并 `DEBUG_CONFIG`，再合并 `EXTRA_CONFIG`（各自 `merge_config.sh -Q` + `olddefconfig`）；日志写到 `$build_dir/debug-config.log`、`$build_dir/extra-config.log`。
- 新增可选 `--variant-suffix SUFFIX` 或 `VARIANT_SUFFIX=SUFFIX`（命令行优先，允许字母/数字/`.`/`_`/`-`）：把 `<variant><suffix>` 用于顶层 boot 镜像名、per-variant 输出目录、per-variant `SHA256SUMS` 与 `manifest.json` 的 `variant` 字段；例如 `--variant debug --variant-suffix -extroot` 写出 `boot-debug-extroot.img` 与 `debug-extroot/`，而内核配置仍按基础 `debug` 变体合并 `DEBUG_CONFIG` 后再合并 `EXTRA_CONFIG`。
- 内核构建去重键包含 `EXTRA_CONFIG`，`manifest.json` 在启用时记录 `extra_config` 字段；未设置 `EXTRA_CONFIG`/`VARIANT_SUFFIX` 时正常构建输出格式不变。
- 硬件 profile 无法覆盖 `EXTRA_CONFIG` / `VARIANT_SUFFIX`（与其它受保护状态一致）。

最终脚本 SHA-256：`cf3b03308738847ee9878992e8c11e0c5138562d0c25cef95e9ed58326d2615c`（项目内 `Project/PLK110-denial/scripts/build-boot-local.sh`）。

## 3. 本次 v7.4 extroot 构建命令

环境：WSL（root），经 SSH + `wsl -d <distro> -u root` 调用；内核源码 `$WORKSPACE/linux-perpetua-v74`（分支 `plk110`，HEAD `96936b752`，release `7.4.0`），phonewave `$WORKSPACE/phonewave-main`（分支 `infiniti-main`，HEAD `8b505d8`），工具链 `. $HOME/kernel-env.sh`，`TOOLS_PATH=$WORKSPACE/tools`。

独立构建目录（不触碰正常 v74 的 `build-infiniti-v74*`）与独立输出目录：

- `DEBUG_BUILD_DIR=$WORKSPACE/build-infiniti-v74-extroot-debug`
- `OUTPUT_DIR=$WORKSPACE/releases/local-infiniti-v74-extroot`
- `TAIL_DIR=$WORKSPACE/tmp-m53/tail-stage`（复用 v74 v2 已含 `OnePlus-15-tplg.bin` 的暂存 tail，避免丢失音频拓扑）

按用户决定，extroot 线只构建 debug-only 变体 `boot-debug-extroot.img`（无 daily-extroot）；初版 daily+debug 双构建及其 `$WORKSPACE/build-infiniti-v74-extroot` daily 构建树已被清理，输出目录只保留最终 `debug-extroot` 产物。最终 debug 内核先在该 debug 构建树中完整编译（`build2.log`：22:38–22:52），随后在加入 `--variant-suffix` 支持后增量重新打包为 `debug-extroot`（`build-extroot.log`：22:55–22:56，复用已编译的 debug Image/modules）。

脚本与片段从提交内容复制到 `$WORKSPACE/tmp-m54/scripts/`（`build-boot-local.sh`、`infiniti-debug.config`、`infiniti-external-root.config`，SHA-256 与项目一致）；WSL 的 `$WORKSPACE/repo` 未使用/未修改（当前 HEAD `8ef9bcfcf`，工作树干净，见 §5.4）。

最终构建 wrapper `$WORKSPACE/tmp-m54/run-debug-extroot.sh`：

```sh
#!/bin/bash
set -euo pipefail
source $HOME/kernel-env.sh
export TOOLCHAIN_PATH="$TOOLCHAIN_ROOT/bin:$ANDROID_KERNEL_RUST/bin:$ANDROID_KERNEL_CLANG/bin"
export TOOLS_PATH=$WORKSPACE/tools
export WORKDIR=$WORKSPACE
export DEVICE=infiniti
export KERNEL_SRC=$WORKSPACE/linux-perpetua-v74
export BUILD_DIR=$WORKSPACE/build-infiniti-v74-extroot-debug
export DEBUG_BUILD_DIR=$WORKSPACE/build-infiniti-v74-extroot-debug
export DEBUG_CONFIG=$WORKSPACE/tmp-m54/scripts/infiniti-debug.config
export PHONEWAVE_DIR=$WORKSPACE/phonewave-main
export TAIL_DIR=$WORKSPACE/tmp-m53/tail-stage
export VAULT_DIR=$WORKSPACE/vault/infiniti
export STOCK_BOOT=$WORKSPACE/vault/infiniti/stock/boot.img
export OUTPUT_DIR=$WORKSPACE/releases/local-infiniti-v74-extroot
export JOBS=12
cd $WORKSPACE/tmp-m54
./scripts/build-boot-local.sh --build-kernel --variant debug \
  --extra-config $WORKSPACE/tmp-m54/scripts/infiniti-external-root.config \
  --variant-suffix -extroot
```

等价的命令行形式（不带 wrapper 时所有路径变量均需显式导出；直接构建 debug-extroot）：

```sh
./scripts/build-boot-local.sh --build-kernel --variant debug \
  --extra-config scripts/infiniti-external-root.config \
  --variant-suffix -extroot \
  --output "$OUTPUT_DIR"
```

`--variant-suffix -extroot` 使顶层镜像为 `boot-debug-extroot.img`、per-variant 目录为 `debug-extroot/`、`manifest.json` 的 `variant` 为 `debug-extroot`；`--extra-config` 在 `DEBUG_CONFIG` 之后合并。注意 `--variant` 只接收一个参数列表：多个 variant 必须加引号（如 `"daily debug"`）或写成 `daily,debug`；不加引号时后续词会被当作位置参数 `OUTPUT_DIR`（本次初版双构建曾因此把 `OUTPUT_DIR` 误设为相对路径 `debug`，已修正，未影响内核编译）。

（`TAIL_DIR`、`DEBUG_CONFIG` 以及所有 `KERNEL_SRC`/`PHONEWAVE_DIR`/`VAULT_DIR` 等仍通过环境变量传入；见 `docs/BUILDING.md`。）

配置合并预检（独立临时目录 `$WORKSPACE/tmp-m54/cfgtest`）：`devices/config infiniti` + 合并 `infiniti-external-root.config` + `olddefconfig` 后 `extra-config.log` 无 warning/override，`CONFIG_USB_UAS=y`、`CONFIG_BATTERY_QCOM_BATTMGR=y` 及上述固定项均为 `=y`。

### 3.1 精确产物名与用法

- `boot-debug-extroot.img`：外置根用 debug 镜像（唯一 extroot 变体）。
- 正常线仍为 `boot-daily.img`、`boot-debug.img`（位于正常输出目录 `releases/local-infiniti-v74`，本次未改动）。
- 构建 debug-extroot：`--variant debug --extra-config scripts/infiniti-external-root.config --variant-suffix -extroot --output <独立输出目录>`（并给 `--build-kernel` 配独立的 `DEBUG_BUILD_DIR`）；详见 §3 与 `docs/BUILDING.md` §4。

## 4. 产物与 SHA-256

最终输出目录 `$WORKSPACE/releases/local-infiniti-v74-extroot`（只含 debug-extroot 变体；无 daily-extroot）：

| 文件 | 大小 | SHA-256 |
| --- | --- | --- |
| `boot-debug-extroot.img` | 100,663,296（96 MiB） | `60cfedbb2aa4820bea00c861f22a5bedc9d8982649d454113cc4c1a33c02bad2` |
| `debug-extroot/boot-debug-extroot.img` | 100,663,296 | `60cfedbb2aa4820bea00c861f22a5bedc9d8982649d454113cc4c1a33c02bad2` |
| `debug-extroot/tail.erofs` | 25,198,592 | `66d1e2a91e6a01f1a9bd298bc484ddf94856d7883bbb5f440762f1565e61f79a` |
| `debug-extroot/artifacts/Image` | 53,434,880 | `2d3d3df2829b4d5a8ec4723fb2172387d76a5b2ac36d5aa3b8c1193edf7d82b4` |
| `debug-extroot/artifacts/kernel.config` | 263,339 | `7a6006bfeb701c0d3d2baf45f5fcea3380292bcaa32ae6b416bfeced76f582de` |

- 输出根 `SHA256SUMS`（89 字节）：`60cfedbb...  boot-debug-extroot.img`。
- `debug-extroot/SHA256SUMS`（338 字节）列出 `artifacts/Image`、`artifacts/kernel.config`、`tail.erofs`、`boot-debug-extroot.img`；根与 `debug-extroot/` 下 `sha256sum -c SHA256SUMS` 全部 `OK`。
- `debug-extroot/manifest.json`（155 字节）：`{"release": "7.4.0", "device": "infiniti", "variant": "debug-extroot", "extra_config": "$WORKSPACE/tmp-m54/scripts/infiniti-external-root.config"}`。
- 顶层 `boot-debug-extroot.img` 与 `debug-extroot/boot-debug-extroot.img` `cmp` 一致（`top copy identical`）。
- `debug-extroot/` 另含 `artifacts/System.map`、`Module.symvers`、`modules-root/`、`evidence/`。
- 镜像内 `Linux version 7.4.0 ... clang version 19.0.1 ... LLD 19.0.1) #1 SMP PREEMPT_DYNAMIC Sun Dec 27 22:51:00 CST 2026`（debug 内核完整编译时间；最终 `debug-extroot` 打包于 22:56 复用同一 Image/modules/kernel.config，Image 与 config 哈希和初版 debug 一致）。
- 正常 v74 产物未改动：`releases/local-infiniti-v74/boot-daily.img` 仍为 `1d93e85d...`、`boot-debug.img` 仍为 `c535ecca...`；`build-infiniti-v74/.config` `8ceb4aa0...`、`build-infiniti-v74-debug/.config` `553690d6...`；两个正常 `Image` 大小/mtime（51923456 @ 21:04、53299712 @ 21:58）不变。

## 5. 静态验证证据

### 5.1 脚本静态检查（debug-extroot）

- `avbtool verify_image`（NONE vbmeta footer）：`vbmeta: Successfully verified footer and NONE vbmeta struct in .../debug-extroot/boot.img`；`boot: Successfully verified sha256 hash ... for image of 78639104 bytes`。
- `unpack_bootimg`（`debug-extroot/evidence/verify-header.txt`）：`ANDROID!`，header v4，`kernel_size: 53434880`，ramdisk 0，signature 0，os 17.0.0 / 2026-11，command line 空；`evidence/verify-unpacked/kernel` 的 SHA-256 与 `artifacts/Image` 完全一致（`2d3d3df2...`）。
- 镜像大小等于 stock 模板（100,663,296 字节）；`tail.erofs verified: 25198592 bytes at offset 53440512`。
- `artifacts/kernel.config` 与 `$WORKSPACE/build-infiniti-v74-extroot-debug/.config` `cmp` 一致。

### 5.2 配置验证

- `debug-extroot/artifacts/kernel.config` 中：
  - `CONFIG_USB_UAS=y`（line 6270）
  - `CONFIG_BATTERY_QCOM_BATTMGR=y`（line 3789）
  - `CONFIG_USB_STORAGE=y`、`CONFIG_SCSI=y`、`CONFIG_BLK_DEV_SD=y`、`CONFIG_EXT4_FS=y`、`CONFIG_USB_XHCI_HCD=y`、`CONFIG_USB_XHCI_PLATFORM=y`、`CONFIG_USB_DWC3=y`、`CONFIG_USB_DWC3_QCOM=y`、`CONFIG_USB_DWC3_DUAL_ROLE=y`、`CONFIG_USB_ROLE_SWITCH=y`、`CONFIG_UCSI_PMIC_GLINK=y`、`CONFIG_TYPEC_MUX_WCD939X_USBSS=y`、`CONFIG_QCOM_PMIC_GLINK=y`、`CONFIG_PHY_QCOM_QMP_USB=y`（全部 `=y`）。
- 与正常 v74 `debug/artifacts/kernel.config` 的 `diff -u` 恰好只有 2 行差异：`CONFIG_BATTERY_QCOM_BATTMGR` `m`→`y`（line 3789）、`CONFIG_USB_UAS` `m`→`y`（line 6270）；其余选项（含正常 debug 的 5 项日志/ACM console 配置）完全相同。
- `build-infiniti-v74-extroot-debug/extra-config.log` 只有 base/Merging/configuration written 输出，无 `warning`/`error`/`override`（`no warnings/overrides`）。

### 5.3 模块 / 内建与 init 路径（无 `uas.ko` 依赖问题）

- `debug-extroot/modules-root/lib/modules/7.4.0/modules.builtin` 记录 `473:kernel/drivers/usb/storage/uas.ko` 与 `525:kernel/drivers/power/supply/qcom_battmgr.ko`（表示已编入内核；`modules.builtin` 只是元数据清单，不是模块文件）。
- `debug-extroot` 的 `modules-root` 与 `tail.erofs` 中**没有** `uas.ko*`、`qcom_battmgr.ko*` 或 `usb-storage.ko*` 文件；`modules.dep` 中无 `uas.ko`/`qcom_battmgr.ko` 引用（`none in modules.dep`）。
- 与正常 v74 debug 的模块列表对比，`debug-extroot` 只少了两个模块：`kernel/drivers/usb/storage/uas.ko.zst` 和 `kernel/drivers/power/supply/qcom_battmgr.ko.zst`（正常 v74 debug 的 `modules-root` 中两者存在）；`debug-extroot` tail 为 1,036 个文件 / 994 个 `*.ko`，tail 内 `uas`/`battmgr` 文件数 0。
- `System.map` 有 34 个 `uas_*` 符号与 94 个 `qcom_battmgr` 符号，含 `uas_probe`、`uas_queuecommand`、`usb_stor_probe1`、`qcom_battmgr_probe`、`qcom_battmgr_driver` —— 驱动已链接进内核 Image，根挂载前无需加载模块。
- `tail.erofs` 中仍包含提前音频拓扑 `7.4.0/firmware/qcom/kaanapali/OnePlus-15-tplg.bin`（24,396 字节，SHA-256 `6183a3b6bec3b2ba8dcf78a9b2921232b1268f7e5a0c5196658ea6daed71fa60`，与 v74 v2 暂存 tail 一致）；其余 firmware/系统文件沿用 `tail-stage` 与 vault。

### 5.4 源树与未改动项

- `$WORKSPACE/linux-perpetua-v74`：HEAD `96936b752b5033e0c3977fd76b00c975b40eca60`，`git status --short` 空。
- `$WORKSPACE/phonewave-main`：HEAD `8b505d8c16207cbf4d3c4f554db2910ccbbc164f`，`git status --short` 空。
- `$WORKSPACE/repo`：HEAD `8ef9bcfcf12764eef5f1b75a50367e5589a39660`，`git status --short` 空（本次未使用/未修改该 checkout，构建脚本与片段副本在 `tmp-m54/scripts/`）。
- WSL `tmp-m54/scripts/` 文件 SHA-256 与项目提交一致：`build-boot-local.sh` `cf3b0330...`、`infiniti-debug.config` `57fbb51a...`、`infiniti-external-root.config` `b180409f...`。
- 相对路径修复验证（`tmp-m54/mock-test.sh` + `rework-test/`）：在调用者 cwd 使用相对 `--extra-config Project/PLK110-denial/scripts/infiniti-external-root.config` 与相对 `DEBUG_CONFIG=Project/.../infiniti-debug.config`（测试 1），以及相对 `EXTRA_CONFIG=Project/...` 环境变量（测试 2），mock `devices/config`/`merge_config.sh`/`make` 均收到规范化的绝对路径并打印 `FRAGMENT_OK`；`manifest.json` 的 `extra_config` 也记录绝对路径；脚本仅在 mock 的后续 `modules_install` 检查处停止（非 merge 失败）。
- 正常 `releases/local-infiniti-v74`、`build-infiniti-v74*`、旧 v7.3 树与 `releases/local-infiniti` 均未修改（正常 v74 哈希见 §4）。

## 6. 外置 USB SSD 准备（GPT `denial` 分区 + `userdata.img`）

> **`persist` 硬性规则**：全程绝不修改、擦除、覆写或读写方式挂载 `persist`（也不要写入 `modemst1/2`、`frp`）。外置根方案不需要对手机内部任何分区做写入（除 `fastboot flash boot` 当前槽）；GPT 只在**外置 SSD**上创建，不动手机内部 GPT。详细社区双系统 GPT 风险见 [`../docs/DUALBOOT.md`](../docs/DUALBOOT.md)。

在 x86_64 Linux 主机（或 WSL）上准备外置 SSD（`/<dev>/sdX` 需按实际替换，操作前用 `lsblk -o NAME,SIZE,MODEL,TRAN` 确认是 USB 盘而非系统盘）：

```sh
# 1. 确认设备与大小（必须为 usb 传输、容量足够）
lsblk -o NAME,SIZE,MODEL,TRAN,PARTLABEL /dev/sdX

# 2. 在外置盘上创建 GPT，单个分区名称精确为 denial（类型 Linux filesystem 0x8300）
sudo sgdisk --zap-all /dev/sdX
sudo sgdisk -n 1:0:0 -t 1:8300 -c 1:denial /dev/sdX
sudo partprobe /dev/sdX
lsblk -o NAME,SIZE,PARTLABEL /dev/sdX          # 期望 PARTLABEL=denial
grep -x 'PARTNAME=denial' /sys/class/block/sdX1/uevent   # init 的 part() 实际匹配该字段

# 3. 写入官方 userdata.img（约 4.88 GB；分区必须 >= 镜像大小）
sudo dd if=userdata.img of=/dev/sdX bs=4M conv=fsync status=progress
# 若分区比镜像大，可选扩展到分区大小：
sudo e2fsck -f /dev/sdX1
sudo resize2fs /dev/sdX1
sudo e2fsck -fn /dev/sdX1

# 4. 只读验证根标记（不要读写挂载）
sudo mkdir -p /mnt/extroot
sudo mount -o ro /dev/sdX1 /mnt/extroot
ls -l /mnt/extroot/usr/lib/phonewave-system/root
sudo umount /mnt/extroot
```

要点：

- 分区名必须精确为 `denial`；写成 `denial_a`/`denial_b` 或其它名称时 `part()` 找不到，会退回内部 `userdata` 或进入 rescue。
- 不要用官方 `flash.sh`/安装屏写外置盘（它只认内部 `denial`/`userdata`）；外置盘用主机 `dd` 写入。
- 若手机内部 GPT 里已经存在名为 `denial` 的分区，内部与外部同名分区会同时被 `part()` 扫描到，取决于 `sd*` 枚举顺序；做外置根测试时内部不应有 `denial` 分区，且内部 `userdata` 不应带 Phonewave 根标记（否则可能挂到内部根）。
- `userdata.img` 的官方 SHA-256 与来源校验沿用 [`../docs/FLASHING.md`](../docs/FLASHING.md) §2；`/var/lib/phonewave-boot/trial` 等首次启动写入发生在外部根自身（只读挂载 → 首次启动 rw 重挂时），不涉及 `persist`。

### 6.1 Android 侧要求（插入外置 SSD 后、启动 Denial 之前）

Android 的 vold 会在插入外置存储时自动以 **rw** 挂载分区。在 Android 运行时插入带 `denial` 分区的 SSD 后，必须先弹出/卸载该分区，再重启进入 Denial；否则 vold 自动 rw 挂载并写入会弄脏甚至损坏 ext4 根文件系统：

1. 查看当前卷：在 Android root shell / 终端执行 `sm list-volumes all`（或 `adb shell sm list-volumes all`），找到外置 SSD 对应的 public 卷 ID（例如 `public:8,100`）。
2. 弹出/卸载：在 Android 设置 → 存储中弹出该 USB 存储设备，或执行 `sm unmount public:8,100`（按上一步实际卷 ID 替换；如有多个 public 卷可逐一卸载）。
3. 确认已卸载（`sm list-volumes all` 中该卷不再 mounted，`mount`/`findmnt` 中没有外置 `sdX` 分区），再重启进入 Denial；启动 Denial 前不要重新挂载。
4. **绝不接受 Android 的格式化/修复提示**：插入无法识别或“损坏”的 ext4 分区时，Android 可能弹出格式化提示，必须取消；格式化会清空 `denial` 根文件系统，也不要让 Android 对该分区执行修复写入。
5. 从 Denial 重启回 Android 后同理，避免 Android 自动挂载该 `denial` 分区；若会自动挂载，每次切换前先按上述步骤弹出。

## 7. USB host / VBUS 注意事项与真机测试清单

### 7.1 USB host / VBUS 注意

- 手机 Type-C 口是 DRP；接入 SSD 硬盘盒后需切换到 **host** 模式并由手机提供 VBUS 5 V。正常 boot 时 `init_boot` 建的是 peripheral gadget（ACM+ECM）；host 模式下该 gadget 不会绑定，**USB SSH（10.77.71.2）和 ACM 串口控制台（`ttyGS0`）在 SSD 接着时不可用**。需要网络或 shell 时用 Wi-Fi SSH，或拔掉 SSD 再启动进入正常/救援环境。
- VBUS 供电与角色切换：`BATTERY_QCOM_BATTMGR=y` 让 OTG boost 驱动内置，但 `qcom_battmgr`/`UCSI_PMIC_GLINK` 走 PMIC GLINK（rpmsg，依赖 ADSP 固件），而 ADSP 固件在找到根之后才由 `stock-firmware` 绑定、firmware 搜索路径也才设置。因此根挂载前 Type-C host 角色切换和 OTG VBUS 升压大概率尚未工作；UAS-only 硬盘盒启动电流较大。**必须准备带外部供电的 USB-C hub 或自供电硬盘盒**，无源硬盘盒大概率因无 VBUS/枚举时序失败。若即使供电也始终无法切换 host，则 stock `init_boot` 需要更早加载 ADSP 固件或由 DTS/init 强制 host 角色（见 §8）。
- 早期枚举时序：`init` 的等待循环一旦看到 `denial` 或 `userdata` 任一分区就结束。内部 `userdata` 通常远早于 USB SSD 出现，可能导致循环在 SSD 枚举前退出并进入 rescue（"No system installed"）。这是当前通用 `init_boot` 的已知限制，见 §8。
- host 模式下不能同时使用 fastboot/安装屏的 USB 连接（同一 Type-C 口被 SSD 占用）；救砖/恢复时拔掉 SSD。

### 7.2 真机测试清单（未执行）

前置：备份两个槽的 `boot`/`init_boot`/`vendor_boot`/`dtbo`/`vbmeta` 与 `persist`（只读 `dd` 导出并校验 SHA-256）；已刷匹配固件的 `flags=3` vbmeta（[`../docs/FLASHING.md`](../docs/FLASHING.md) §2.5）；原厂/当前 `init_boot` 不变；外置 SSD 按 §6 准备并接带供电 hub；在 Android 中已按 §6.1 弹出/卸载外置 SSD 的 `denial` 分区（`sm list-volumes all` → `sm unmount public:8,100` 或设置弹出），且未接受任何格式化提示。

1. **刷入 extroot 镜像**（仅当前活动槽）：`fastboot flash boot boot-debug-extroot.img`（extroot 为 debug-only 变体）；`fastboot reboot`。
2. **观察启动与枚举**：
   - 成功：手机从外置 SSD 启动 Denial；进入系统后 `lsblk -o NAME,PARTLABEL,MOUNTPOINT,SIZE` 中 `/` 挂载在 USB SSD 的 `denial` 分区（如 `/dev/sdb1`）；`cat /sys/class/typec/port*/data_role` 为 `host`；`dmesg | grep -iE 'uas|xhci|dwc3|usb 1-|sd [0-9]|typec|ucsi|otg|vbus'` 可见 UAS 探测和 `sdX` 分区；`findmnt /` 指向外置分区；`journalctl -b -k` 同样可查。
   - Rescue：bootloader framebuffer 显示 `phone-init: rescue: ...`（如 `No system installed` / `No denial or userdata partition`），说明 init 未找到带标记的外置根（UAS/枚举/时序/VBUS 失败或分区名/rootfs 不对）。拔掉 SSD 重启可恢复原内部系统；如需 shell，拔掉 SSD 后在启动时按住音量键进入 rescue（USB ACM/SSH 恢复）。
   - 极早期失败（无 framebuffer/rescue）：回到 bootloader fastboot，检查 `boot` 镜像/vbmeta；此时无可用内核日志。
3. **查看 SSD 附着那次启动的早期 USB 枚举日志**（host 模式下 USB 串口不可用）：extroot **debug** 变体开启了 `CONFIG_PSTORE_CONSOLE=y`、`CONFIG_PSTORE_RAM=y`（v7.4 基线与 debug 均启用），ramoops 会把 console 保存到保留内存。SSD 启动失败后拔掉 SSD，启动到内部常规系统或 rescue：
   ```sh
   sudo mount -t pstore pstore /sys/fs/pstore 2>/dev/null
   ls /sys/fs/pstore
   # 读取 console-ramoops-0 / dmesg-ramoops-* 中的 uas、usb、dwc3、typec、sd 行
   grep -iE 'uas|xhci|dwc3|typec|ucsi|otg|vbus|sd [0-9]|PARTNAME' /sys/fs/pstore/console-ramoops* 2>/dev/null | tail -100
   ```
   注意下一次正常启动的 console 日志可能逐步覆盖 ramoops 环形区，应尽快读取；也可在 rescue shell 中读取（`init` 在 rescue 里挂载 `/sys/fs/pstore`）。
4. **内部根回归测试**：拔掉 SSD 用同一 extroot 镜像启动内部已安装系统，确认正常启动且 USB gadget（ACM/ECM、USB SSH）行为不变（extroot 只把 `USB_UAS`、`BATTERY_QCOM_BATTMGR` 改为内置，gadget 驱动仍为模块/原配置）。
5. **无模块缺失验证**：外部根启动后 `lsmod | grep -E 'uas|usb_storage'` 应为空（已内置）；`/lib/modules/$(uname -r)/kernel/drivers/usb/storage/` 中不应有 `uas.ko`；`dmesg | grep -i uas` 可见内置 UAS 驱动绑定。
6. 记录成功/失败现象、SSD 型号/硬盘盒芯片、供电方式（hub/自供电）、`lsblk`/`dmesg` 片段，供后续判断是否需要改 `init_boot` 等待逻辑或设备 quirk。

## 8. 已知限制

- **未真机验证**：静态（AVB/解包/配置/模块）验证通过，但早期 USB 枚举、host 角色切换、VBUS 供电、外置根实际挂载均需真机测试。
- **init_boot 等待时序**：`part()` 循环在见到 `denial` 或 `userdata` 任一后立即停止，内部 `userdata` 通常先出现；SSD 枚举较慢时会在找到外置 `denial` 之前进入 rescue。要可靠支持外置根，需要修改 `init_boot` 早期 init（例如等待完整超时或优先等待 `denial`/USB 设备），这不在本次仓库范围内（已作为 finding 上报）。
- **根挂载前的固件/PMIC GLINK 依赖**：`UCSI_PMIC_GLINK` 与 `BATTERY_QCOM_BATTMGR` 都是 PMIC GLINK 客户端（rpmsg/auxiliary），依赖 ADSP 固件与 GLINK 服务；`init_boot` 无内置固件，ADSP 固件在找到根后由 `stock-firmware` 绑定，因此根挂载前 host 角色切换与 OTG VBUS 很可能无法完成。`=y` 只保证驱动已编译进内核且不需要模块；真正外置根可能需要 `init_boot` 提前放入/加载 `adsp.mdt` 或硬件强制 host+VBUS。请使用外部供电 hub/自供电硬盘盒，并先在真机确认 host 角色与 VBUS。
- **UAS-only 硬件**：若硬盘盒仅支持 UAS，`USB_STORAGE=y` 的 BOT 回退无效，必须依赖内置 UAS；若个别盒需 quirk（`uus`/`uas` 黑名单），需另行评估。
- **不能与 USB gadget 同时使用**：同一 Type-C 口作为 host 接 SSD 时，ACM 串口/USB SSH/fastboot 均不可用；调试依赖 pstore + Wi-Fi 或拔盘后救援环境。
- **Android vold 自动挂载风险**：Android 插入外置 SSD 会自动 rw 挂载并可能写脏/损坏 ext4 根文件系统；每次从 Android 重启进 Denial 前必须按 §6.1 弹出/卸载 `denial` 分区（`sm list-volumes all` 后 `sm unmount public:8,100` 或设置中弹出），且绝不接受 Android 的任何格式化/修复提示。
- **官方流程/更新**：安装屏与 `flash.sh` 只写内部 `denial`/`userdata`；外置根需主机手动 `dd` 更新根文件系统，`phonewave-boot` 的保留/回滚逻辑针对内部分区；外置 SSD 掉电/断开时运行中系统会立即 I/O 失败。
- **正常构建不变**：extroot 变体使用独立构建目录和输出目录；正常 daily/debug 配置与产物未修改（见 §5 哈希对照）。

## 9. 临时文件路径

- WSL `$WORKSPACE/tmp-m54/`：`scripts/`（最终脚本与片段副本，3 个文件）、`cfgtest/` 与 `cfgtest.sh`（配置合并预检）、`mock-test.sh` 与 `rework-test/`（相对 `EXTRA_CONFIG`/`--extra-config` 路径修复的 mock 验证记录，含 `merge.log`、`test1.out`/`test2.out`）、`run-debug-extroot.sh`（最终 debug-extroot wrapper）、`precheck.sh`、`verify-extroot.sh` 与 `verify-extroot.out`（最终验证记录）、`build-extroot.log`（最终 `debug-extroot` 增量打包日志 22:55–22:56）、`build2.log`（debug 内核完整编译 22:38–22:52，含已取代的初版 daily 构建日志）、`run-build.sh`/`build-first-attempt.log`（初版 daily+debug wrapper 与首次失败尝试日志，已取代）、`verify.sh`/`verify2.sh`/`verify3.sh` 与旧 `verify2.out`/`verify3.out`、`dailycheck.sh`、`finalinfo.sh`/`verstr*.py`（初版双构建的旧记录）。
- Termux 本地临时目录 `$TMPDIR/m54rework/`（相对路径测试脚本暂存）在提交前已清理。
- 复用 `$WORKSPACE/tmp-m53/tail-stage/`（含 `OnePlus-15-tplg.bin` 的暂存 tail，仅只读打包）。
- Termux 临时目录 `$TMPDIR/m54/`（`$TMPDIR/m54/`）仅用于上传前暂存脚本/日志，任务结束后已清理。
- 新构建树：`$WORKSPACE/build-infiniti-v74-extroot-debug`（仅此 debug 树；初版 daily extroot 树 `build-infiniti-v74-extroot` 已清理）；新输出：`$WORKSPACE/releases/local-infiniti-v74-extroot`（仅 `boot-debug-extroot.img` 与 `debug-extroot/`）。
- 未修改：正常 v7.4 构建树/输出、`$WORKSPACE/linux-perpetua-v74`、`$WORKSPACE/phonewave-main`、`$WORKSPACE/repo`、旧 v7.3 树与 `releases/local-infiniti`。
