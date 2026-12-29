# 外置 USB SSD `denial` 分区根文件系统：可行性、配置与 v7.4 extroot 构建

最后更新：2026-12-29（标注 M55 v2 为历史节点，指向 v3–v6 与当前 v6 bringup）

> **历史定位说明（2026-12-29）**：本文记录 M54/M55 的 extroot 可行性、内核配置片段与 v1/v2 构建；§10 的 M55 `boot-debug-extroot-v2.img` + `init_boot-extroot.img` 是当时的测试节点，**已被后续变体取代**，不是当前版本。后续 v3（`0031-dpu`）、v4（RGB 全 LINEAR）、v5a–f（单变量诊断）、v6-nodp（`0039` 禁用 `mdss_dp0`）分别见 [`extroot-v3-build.md`](extroot-v3-build.md)、[`extroot-v4-build.md`](extroot-v4-build.md)、[`extroot-v5-build.md`](extroot-v5-build.md)、[`extroot-v6-build.md`](extroot-v6-build.md)；2026-12-29 真机 bringup（v6 + 自定义 udev probe rootfs 进入 Denial OOBE）与当前剩余问题见 [`extroot-v6-bringup.md`](extroot-v6-bringup.md)；extroot rootfs 用户态改动见 [`../rootfs/extroot-udev/README.md`](../rootfs/extroot-udev/README.md)。下文配置、脚本、命令与哈希证据全部保留。

范围：评估把 Denial 根文件系统放到外置 UAS-only USB SSD 的可行性，新增可选内核配置片段 `scripts/infiniti-external-root.config`、`scripts/build-boot-local.sh` 的额外配置合并（`EXTRA_CONFIG` / `--extra-config`）与变体后缀命名（`VARIANT_SUFFIX` / `--variant-suffix`），并用迁移后的 `linux-perpetua-v74` + `phonewave-main` 构建 v7.4 external-root 变体到独立输出目录。按用户决定，extroot 线是**单独的 debug-only 变体**（M54 为 `boot-debug-extroot.img`，M55 当时的测试候选为 `boot-debug-extroot-v2.img` + `init_boot-extroot.img`，不提供 daily-extroot；后续被 v3–v6 取代），正常发布线保持 `boot-daily.img` / `boot-debug.img` 不变。无真机接触、不推送，未覆盖 `$WORKSPACE/releases/local-infiniti-v74`（v7.4 正常构建）、`releases/local-infiniti-v74-extroot`（M54 产物）及旧构建树。

**结论摘要**

- `init_boot` 早期用户态在挂载根之前**不加载任何内核模块**（`/usr/lib/modules` 的 EROFS tail 只有在找到并挂载根之后才挂载）。正常 v7.4 配置里 `CONFIG_USB_UAS=m`（`uas.ko` 在 tail 中），外置 UAS-only 硬盘盒在早期 init 阶段不会被识别；extroot 片段把 `CONFIG_USB_UAS=y` 编进内核 Image。
- 其余早期路径依赖项（`USB_STORAGE`、`SCSI`、`BLK_DEV_SD`、`EXT4_FS`、`USB_XHCI_HCD`、`USB_XHCI_PLATFORM`、`USB_DWC3_DUAL_ROLE`、`USB_DWC3_QCOM`、`USB_ROLE_SWITCH`、`UCSI_PMIC_GLINK`、`TYPEC_MUX_WCD939X_USBSS`、`QCOM_PMIC_GLINK`、`PHY_QCOM_QMP_USB`）在 v7.4 正常配置中已经是 `=y`；片段显式固定它们。
- `CONFIG_BATTERY_QCOM_BATTMGR=y`（正常为 `=m`）配置合并与构建均干净通过，用于让 Oplus OTG VBUS 升压（PMIC GLINK 属性）在内核早期可用。**但可行性上有重要前提**：`qcom_battmgr` 与 `UCSI_PMIC_GLINK` 都是 PMIC GLINK 的 rpmsg/auxiliary 客户端，PMIC GLINK 需要 PMIC/SOCCP 侧固件；而 `init_boot` 早期用户态注释明确“没有固件”，相关固件在找到并挂载根之后才由 `libexec/stock-firmware` 绑定，固件搜索路径也是那时才设置。因此**根挂载前的 UCSI 角色切换与 OTG VBUS 升压很可能尚未就绪**（见 §7.1、§8），不能仅靠 `=y` 保证 host 模式与供电；实际测试应使用带外接供电的 USB-C hub 或自供电硬盘盒，并预期可能需要后续 `init_boot` 调整（强制 host 角色/提前启动 SOC 子系统）。**M55 修正与实现见 §10**：Kaanapali 上 PMIC GLINK 的宿主是 SOCCP（XBL early_boot，无需固件，只差 `QCOM_Q6V5_PAS=y` 在根前 attach，而不是 ADSP），并新增专用 host 默认 DTB 与改过的 `init_boot-extroot.img`。
- 已构建 v7.4 `debug-extroot` 变体 `boot-debug-extroot.img`（以及 `debug-extroot/` 目录）到 `$WORKSPACE/releases/local-infiniti-v74-extroot`，静态 AVB/解包/配置/模块校验全部通过（详见 §4–§5）；正常 v7.4 的 `boot-daily.img`/`boot-debug.img` 与构建树未改动。
- **Android 侧要求**：在 Android 里插入外置 SSD 后，vold 会自动 rw 挂载，必须先卸载/eject 该 `denial` 分区（如 `sm unmount public:8,100` 或设置里弹出存储），再重启进入 Denial；否则可能弄脏/损坏 ext4 根文件系统，且绝不接受 Android 的格式化提示（详见 §6.1、§8）。
- **未在真机验证**；早期 init 的等待逻辑存在时序隐患（§6、§8），外置 SSD 根可能需要后续 `init_boot` 改动才能真正可靠启动。

> **2026-12-28 M55 更新（M55 时点测试候选，历史；后续被 v3–v6 取代，详见 §10 与文首历史定位说明）**：M54 的 `boot-debug-extroot.img` + 官方 `init_boot.img` 真机实测失败（用户原话“试过了，硬盘开机不上电。读不到 Denial 分区”；并补充“用供电 hub 和直接插手机我都试过了。”）。根因修正：Kaanapali 的 PMIC GLINK/UCSI/Oplus OTG boost 跑在 **SOCCP** 上（不是 ADSP），`CONFIG_QCOM_Q6V5_PAS=m` 导致根挂载前 SOCCP 未 attach，且 `usb@a600000` 无 `role-switch-default-mode` 默认停在 peripheral；官方 `init` 又在看到内部 `userdata` 时提前退出等待。M55 新增 `patches/0030`（extroot 专用 DTB，`role-switch-default-mode = "host"`，正常 DTS 未改）、extroot 片段加入 `CONFIG_QCOM_Q6V5_PAS=y` 等与 `CONFIG_BUILTIN_DTB_NAME`、改过的 `init_boot-extroot.img`（只替换 `/init`：等待 `PARTNAME=denial` 最长 45s 并打印 USB/SOCCP 状态，根挂载后重启 offline 的 adsp/cdsp）。新产物在独立目录 `releases/local-infiniti-v74-extroot-v2`（`boot-debug-extroot-v2.img` + `init_boot-extroot.img`），未覆盖 `releases/local-infiniti-v74` 与 `releases/local-infiniti-v74-extroot`；正常 daily/debug 构建不受影响。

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
| `CONFIG_BATTERY_QCOM_BATTMGR` | `m` | `y` | Oplus OTG VBUS 升压控制（`NOTIF_OPLUS_OTG_*` / 属性 12、19）；`=y` 构建安全，早期 VBUS 取决于 SOCCP/PMIC GLINK 是否 attach（§10） |
| `CONFIG_QCOM_Q6V5_PAS`（及 `QCOM_Q6V5_COMMON`/`QCOM_RPROC_COMMON`/`QCOM_SYSMON`/`QCOM_PIL_INFO`/`QCOM_MDT_LOADER`） | `m` | `y` | M55 新增：根挂载前 attach 已由 XBL 启动的 SOCCP（`early_boot`，无需固件），使 PMIC GLINK/UCSI/altmode/battmgr 早期 probe（§10）；`QCOM_QMI_TMD` 随之由 `m` 自动升为 `y` |
| `CONFIG_BUILTIN_DTB_NAME` | `qcom/kaanapali-oneplus-infiniti` | `qcom/kaanapali-oneplus-infiniti-extroot` | M55 新增：patch `0030` 的专用 DTB（仅 `&usb { role-switch-default-mode = "host"; }`，原 DTS 未改，§10） |

`qcom_battmgr` 的 Kconfig 依赖 `QCOM_PMIC_GLINK`（`=y`）和 `I2C || !I2C`，`=y` 合并无警告；**M55 更新**：当前 extroot-v2 的 `kernel.config` 与正常 v74 `debug` 的差异为 9 行（详见 §10.4）：`BUILTIN_DTB_NAME`、`BATTERY_QCOM_BATTMGR`、`USB_UAS`、`QCOM_PIL_INFO`、`QCOM_RPROC_COMMON`、`QCOM_Q6V5_COMMON`、`QCOM_Q6V5_PAS`、`QCOM_SYSMON`、`QCOM_QMI_TMD`（后 8 项均 `m`→`y`）；M54 旧 `debug-extroot` 产物当时只差 `USB_UAS`、`BATTERY_QCOM_BATTMGR` 两项（历史记录见 §5.2）。

### 1.3 片段文件

`Project/PLK110-denial/scripts/infiniti-external-root.config`（SHA-256 `31167fe08c6b279180da3b5c5510e89cf8c4b6d3ef2c60a201065edef2f72a0f`；M54 旧版为 `b180409f...`，历史记录见 §5.4/§9），仅通过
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
- VBUS 供电与角色切换：`BATTERY_QCOM_BATTMGR=y` 让 OTG boost 驱动内置；`qcom_battmgr`/`UCSI_PMIC_GLINK` 走 PMIC GLINK（rpmsg）。**2026-12-28 M55 修正**：Kaanapali 上 PMIC GLINK 的宿主是 SOCCP（`PMIC_RTR_SOCCP_APPS`，`qcom,kaanapali-soccp-pas`，XBL early_boot），不是 ADSP；原 v7.4 中 `QCOM_Q6V5_PAS=m` 导致根挂载前 SOCCP 未 attach。M55 把 PAS 内置并在 DTB 默认 host 角色（见 §10）。若直连时 firmware/PMIC GLINK 仍未打开 Oplus OTG boost，则**使用带外部供电的 USB-C hub 或自供电硬盘盒**验证 host/枚举；无源直连可能因无 VBUS 失败。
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
- **init_boot 等待时序**：`part()` 循环在见到 `denial` 或 `userdata` 任一后立即停止，内部 `userdata` 通常先出现；SSD 枚举较慢时会在找到外置 `denial` 之前进入 rescue。**M55 已用 `init_boot-extroot.img` 修复等待逻辑（§10）；正常官方 `init_boot.img` 仍有此限制。**
- **根挂载前的固件/PMIC GLINK 依赖（M55 修正）**：`UCSI_PMIC_GLINK`、altmode 与 `BATTERY_QCOM_BATTMGR` 都是 PMIC GLINK 客户端（rpmsg/auxiliary）。在 Kaanapali（PLK110）上 PMIC GLINK rpmsg 通道是 `PMIC_RTR_SOCCP_APPS`，宿主是 **SOCCP**（`remoteproc@d00000`，`qcom,kaanapali-soccp-pas`，`early_boot`：XBL 已启动，Linux 只需 attach，无需固件），**不是 ADSP**（ADSP 本体在根后才加载，承载音频/传感器等）。普通 v7.4 配置中 `QCOM_Q6V5_PAS=m` 在根挂载后才加载，所以根挂载前 SOCCP 未 attach、UCSI/充电器不 probe、host 角色与 OTG VBUS boost 均不可用。M55 在 extroot 片段把 PAS/GLINK 依赖内置（`=y`）并在 DTB 默认 host 角色（§10）；直连 VBUS 是否由 `qcom_battmgr` 打开 Oplus OTG boost 仍待真机验证。若直连不可用，请使用外部供电 hub/自供电硬盘盒。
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
- M55（2026-12-28）：WSL `$WORKSPACE/tmp-m55/`（`scripts/` 含新版 `infiniti-external-root.config`、`initramfs-init-extroot`、`build-init-boot-extroot.sh`；`0030-*.patch`；`run-debug-extroot-v2.sh`、`build-v2.log`、`verify-v2.sh`、`verify-v2.out`、`cfgtest/`、`dtsbuild/`、`inspect/`、`dbg-init/`、`r1/`、`r2/`、`rebuild-init/`、`taillist/`、`linux-perpetua-m55` git worktree）；新构建树 `$WORKSPACE/build-infiniti-v74-extroot-v2-debug`；新输出 `$WORKSPACE/releases/local-infiniti-v74-extroot-v2`（`boot-debug-extroot-v2.img`、`debug-extroot-v2/`、`init_boot-extroot.img`、`init-boot-extroot/`）。共享 `$WORKSPACE/linux-perpetua-v74` 未修改（patch 0030 的 commit `0069aa023` 只在临时 git worktree 中；已导出到项目 `patches/0030-*.patch`）。Termux 侧未创建临时文件（工作均在 wt-55 与 WSL）。

## 10. M55：早期 USB host/VBUS 与 init 等待修复（2026-12-28，历史 M55 节点；后续被 v3–v6 取代）

### 10.1 用户真机证据

- M54 产物 `boot-debug-extroot.img`（官方 `init_boot.img` 未改）+ GPT `PARTNAME=denial` 外置 Realtek RTL9210B-CG UAS-only SSD 真机失败（用户原话）：“试过了，硬盘开机不上电。读不到 Denial 分区”；补充：“用供电 hub 和直接插手机我都试过了。”供电 hub 与直连均失败：硬盘盒未上电/未枚举，init 读不到 `denial`。

### 10.2 根因（修正 M54 的 ADSP 推断）

1. **USB 角色默认 peripheral**：`kaanapali.dtsi` 的 `usb@a600000` 只有 `usb-role-switch`，没有 `role-switch-default-mode`（其他板如 iceland/nubia 写 `role-switch-default-mode = "peripheral"`）。`dr_mode` 缺省为 OTG，`dwc3_setup_role_switch()` 对缺省属性回落到 peripheral；host 角色依赖 PMIC GLINK 的 UCSI 驱动调用 `usb_role_switch_set_role(USB_ROLE_HOST)`。根挂载前 UCSI 未工作，DWC3 一直停在 peripheral：即使供电 hub 给硬盘盒供电，手机也不以 host 身份枚举；直连还缺手机 VBUS boost。
2. **PMIC GLINK 在 SOCCP 上，不是 ADSP**：`infiniti.dts` 的 `pmic-glink` 使用 `oneplus,kaanapali-pmic-glink`（client mask BATT/ALTMODE/UCSI/PEN_BOOST），`pmic_glink` 驱动的 rpmsg ID 表匹配 `PMIC_RTR_SOCCP_APPS`（`driver_data=false`，`pdr_available=false`，不走 ADSP 的 `tms/servreg msm/adsp/charger_pd` PDR）。设备树 `remoteproc@d00000`（`compatible = "qcom,kaanapali-soccp-pas"`）在 `qcom_q6v5_pas.c` 中为 `early_boot = true` + `auto_boot = true`：XBL 已启动 SOCCP，Linux 侧只需 `rproc_boot()` 对 `RPROC_DETACHED` 走 `rproc_attach()`（不请求固件）；attach 后 `qcom_add_glink_subdev` 注册 `glink-edge`（`label = "soccp"`，`qcom,remote-pid = 19`），SOCCP 固件打开 `PMIC_RTR_SOCCP_APPS` 通道后 `qcom_pmic_glink` rpmsg 驱动绑定，再创建 UCSI/altmode/power-supply/pen-boost auxiliary 设备。普通 v7.4 配置 `CONFIG_QCOM_Q6V5_PAS=m`、`QCOM_Q6V5_COMMON=m`、`QCOM_RPROC_COMMON=m`、`QCOM_SYSMON=m`、`QCOM_PIL_INFO=m`、`QCOM_MDT_LOADER=m`，模块在根挂载后才加载，所以根挂载前 SOCCP 从未 attach，PMIC GLINK/UCSI/altmode/`qcom_battmgr` 均不 probe。于是既没有 UCSI 角色切换，也没有 Oplus OTG VBUS boost（`qcom_battmgr` 通过 PMIC GLINK Oplus 属性 `OPLUS_USB_OTG_AP_ENABLE`(12)、`OPLUS_USB_OTG_VBUS_REGULATOR_ENABLE`(19)、`OPLUS_USB_OTG_BOOST_CURRENT`(59) 控制）。M54 把 PMIC GLINK 依赖归因于 ADSP；对 ADSP 本体（`adsp.mdt` 根后由 `remoteproc_adsp` + `stock-firmware` 启动）成立，但 UCSI/充电器宿主是 SOCCP。
3. **init 等待被内部 userdata 提前结束**：官方 `init_boot.img`（denial-mobile-2026.12.20，SHA-256 `0ddacba4928ccb7b0d6cfd12dd2b625e1975f86a3e2758effd6ec0572068df70`）的 `/init`（SHA-256 `3fc4c6aeb7bddb3b746f60edf68f7b0a018c1934c32c9f256dfcd279b7e8ae8d`）用 `for i in $(seq 30)` 等待，`[ -n "$denial$userdata" ] && break` —— 内部 `userdata` 出现就退出，不等待 USB `denial`。
4. **供电 hub 也失败的解释**：host 角色/数据角色未切到 host，hub 上行口不视为 host 连接；加上 VBUS 未由手机 boost，供电 hub 也无法让手机枚举外置盘。直连则同时缺 host 角色与 VBUS boost。

### 10.3 修复内容（仅 extroot debug 线；正常 daily/debug 不变）

- **`patches/0030-arm64-dts-qcom-kaanapali-oneplus-infiniti-extroot-default-usb-host.patch`**（SHA-256 `c2fc20ac8524ceb0eabded0cd05478e46beaf56e7778fe7e4c65fb5514e775f9`）：新增 `arch/arm64/boot/dts/qcom/kaanapali-oneplus-infiniti-extroot.dts`（`#include "kaanapali-oneplus-infiniti.dts"`，仅追加 `&usb { role-switch-default-mode = "host"; }`）并在 `arch/arm64/boot/dts/qcom/Makefile` 加入该 dtb；原 `kaanapali-oneplus-infiniti.dts` 与正常 DTB 未改动。extroot 片段用 `CONFIG_BUILTIN_DTB_NAME="qcom/kaanapali-oneplus-infiniti-extroot"` 选用；DWC3 启动即 host（`dwc3_qcom` `current_role=HOST`，`dwc3_setup_role_switch` 设 `PRTCAP_HOST`），同时保留 dual-role 供之后 UCSI 切换；UCSI 报 `USB_ROLE_NONE` 时 `dwc3_usb_role_switch_set` 仍按 `role_switch_default_mode=HOST` 保持 host，不会拆掉 xHCI。
- **`scripts/infiniti-external-root.config`**（SHA-256 `31167fe08c6b279180da3b5c5510e89cf8c4b6d3ef2c60a201065edef2f72a0f`）：保留 M54 的 `CONFIG_USB_UAS=y`、`CONFIG_BATTERY_QCOM_BATTMGR=y` 及内置项，新增
  - `CONFIG_QCOM_Q6V5_PAS=y`、`CONFIG_QCOM_Q6V5_COMMON=y`、`CONFIG_QCOM_RPROC_COMMON=y`、`CONFIG_QCOM_SYSMON=y`、`CONFIG_QCOM_PIL_INFO=y`、`CONFIG_QCOM_MDT_LOADER=y`（让 SOCCP 在根挂载前 attach，PMIC GLINK/UCSI/battmgr 早期 probe）；
  - `CONFIG_BUILTIN_DTB_NAME="qcom/kaanapali-oneplus-infiniti-extroot"`。
  - `olddefconfig` 因 `QCOM_Q6V5_PAS` select（NET 开启）把 `CONFIG_QCOM_QMI_TMD` 自动由 `m` 升为 `y`，`extra-config.log` 仅有一条 `WARNING: CONFIG_QCOM_QMI_TMD differs: Requested m / Actual y`，无其它 warning/error。
  - 副作用：PAS 内置后 `adsp`/`cdsp`（`auto_boot=true`）在根挂载前的 kernel init probe，此时 tail/modem 固件尚未挂载，rproc boot_work 请求固件失败并留在 offline；`initramfs-init-extroot` 在挂载 boot tail 并运行 `stock-firmware` 后重启它们（见下）。`modem`（`auto_boot=false`）保持 offline 由用户态 dmail 启动，与正常启动一致。
- **`scripts/initramfs-init-extroot`**（SHA-256 `9ba6cce7bd03a6fa4c790ef63d34f5cdf261ad303af22030f64684c0639822d4`）：以官方 init_boot 2026-12-20 的 `/init` 为基准（只替换 `/init`），改动：
  1. 等待 `PARTNAME=denial` 最多 `WAIT_TIMEOUT` 秒（默认 45），期间每 5s 记录 `extroot t=<i>s denial=... userdata=... sd:...` 与 `extroot usb role:... typec:... rproc:... usbdev:... aux:...` 到 `/dev/kmsg`（进入 console/ramoops）；找到 `denial` 立即继续；超时后才回退内部 `userdata`（无 `denial`/`userdata` 才 rescue）。
  2. 启动时向 `/sys/class/usb_role/*/role` 写 `host` 作为旧内核/无 extroot DTB 时的兜底并记录状态。
  3. 在 `modules()` + `stock-firmware` 之后，临时把 `/sys/module/firmware_class/parameters/path` 设为 `/newroot/usr/lib/modules/$release/firmware`，对仍 `offline` 的 `adsp`/`cdsp` 写 `state=start` 并记录，然后恢复原 `/usr/lib/modules/$release/firmware` 路径。
- **`scripts/build-init-boot-extroot.sh`**（SHA-256 `f46cfb3fa6882e005f7b32fdcc69ee2a252f565614e708d527d54e483cad08f0`）：以现有 `init_boot.img` 为模板，解包 ramdisk 后只替换 `init`（保留其它文件/权限、header v4、AVB salt/properties、`--algorithm NONE`），用 `devices/boot/android-gki init_boot` 重打包；校验 AVB、解包 `ramdisk`/`init` byte-identical、变化文件仅 `./init`；归一化 ramdisk 时间戳（`touch -h -d @0`）使重复构建字节一致。需要 `unpack_bootimg`/`avbtool`（`TOOLS_PATH`）、`lz4`、`cpio`、`python3` 与 `ANDROID_GKI`/`--android-gki`。

### 10.4 v2 产物与哈希

独立构建树与输出目录（未覆盖正常 v7.4 和 M54 v74-extroot）：

- 构建环境：WSL，`KERNEL_SRC=$WORKSPACE/tmp-m55/linux-perpetua-m55`（`linux-perpetua-v74` HEAD `96936b752` 的 git worktree + patch 0030 commit `0069aa0238835778415da457c0b119a5a832a050`），`DEBUG_BUILD_DIR=$WORKSPACE/build-infiniti-v74-extroot-v2-debug`，`OUTPUT_DIR=$WORKSPACE/releases/local-infiniti-v74-extroot-v2`，`TAIL_DIR=$WORKSPACE/tmp-m53/tail-stage`，`JOBS=12`，命令：`./scripts/build-boot-local.sh --build-kernel --variant debug --extra-config .../infiniti-external-root.config --variant-suffix -extroot-v2`（wrapper `tmp-m55/run-debug-extroot-v2.sh`）。
- `init_boot-extroot.img` 构建命令：`TOOLS_PATH=$WORKSPACE/tools KERNEL_SRC=$WORKSPACE/tmp-m55/linux-perpetua-m55 ./scripts/build-init-boot-extroot.sh --template $WORKSPACE/images/denial-mobile-2026.12.20/denial-mobile-2026.12.20/init_boot.img --evidence $OUTPUT_DIR/init-boot-extroot --template-sha256 0ddacba4... --output $OUTPUT_DIR/init_boot-extroot.img`。

| 文件（`$WORKSPACE/releases/local-infiniti-v74-extroot-v2/`） | 大小 | SHA-256 |
| --- | --- | --- |
| `boot-debug-extroot-v2.img` | 100,663,296 | `f1d846351efc861590a48931acc410c2989918096b8d9c2b97aac746198baa83` |
| `init_boot-extroot.img` | 8,388,608 | `32e7574739fb1b2303fd8acd31a2d4ac9de1507f0de24c45400a7d2df4c43f9c` |
| `debug-extroot-v2/artifacts/Image` | 53,500,416 | `689872222a01bb6f73d91734c1d2553679a8943768fe3d9659d970bb1c1fb794` |
| `debug-extroot-v2/artifacts/kernel.config` | 263,347 | `1149949ea40337cd086fa448ff2ca8b0ad7e8cb05d4dafe943ead483bb7226f2` |
| `debug-extroot-v2/tail.erofs` | 25,157,632 | `edea9cd52e3852f429327c7d3dac7b2a17a1aa01851061316f01778474a64b23` |

- 顶层 `boot-debug-extroot-v2.img` 与 `debug-extroot-v2/boot-debug-extroot-v2.img` `cmp` 一致。`debug-extroot-v2/SHA256SUMS`（4 项：Image、kernel.config、tail.erofs、boot-debug-extroot-v2.img）全部 `OK`；输出目录顶层 `SHA256SUMS` 含 `boot-debug-extroot-v2.img` 与 `init_boot-extroot.img` 两项并全部 `OK`（`init_boot-extroot.img` 行在构建后追加）；`init-boot-extroot/SHA256SUMS` 为 `../init_boot-extroot.img`，在其目录内 `sha256sum -c` 通过。`debug-extroot-v2/manifest.json` 为 `{"release": "7.4.0", "device": "infiniti", "variant": "debug-extroot-v2", "extra_config": ".../tmp-m55/scripts/infiniti-external-root.config"}`。
- `init_boot-extroot.img`：模板为官方 `images/denial-mobile-2026.12.20/denial-mobile-2026.12.20/init_boot.img`（SHA-256 `0ddacba4928ccb7b0d6cfd12dd2b625e1975f86a3e2758effd6ec0572068df70`），输出 8,388,608 字节；AVB footer `Algorithm: NONE`、salt `1a1c27097...` 与模板一致、Digest `0453131f...`；`avbtool verify_image` 通过；解包 header v4、`kernel_size 0`、`ramdisk size 3,462,884`，解包 ramdisk 与 pack 输入 `cmp` 一致；`init-boot-extroot/init-boot-extroot.txt` 记录仅 `./init` 变化；`init-boot-extroot/init-boot-ramdisk.lz4` 中 `/init` 含 `extroot waiting up to`；两次独立构建 `cmp` 字节一致（可复现）。
- 配置差异（`debug-extroot-v2/artifacts/kernel.config` vs 正常 v74 `debug/artifacts/kernel.config`）`diff -u` 恰好 9 行：`CONFIG_BUILTIN_DTB_NAME`（`qcom/kaanapali-oneplus-infiniti` → `qcom/kaanapali-oneplus-infiniti-extroot`）、`CONFIG_BATTERY_QCOM_BATTMGR` `m→y`、`CONFIG_USB_UAS` `m→y`、`CONFIG_QCOM_PIL_INFO` `m→y`、`CONFIG_QCOM_RPROC_COMMON` `m→y`、`CONFIG_QCOM_Q6V5_COMMON` `m→y`、`CONFIG_QCOM_Q6V5_PAS` `m→y`、`CONFIG_QCOM_SYSMON` `m→y`、`CONFIG_QCOM_QMI_TMD` `m→y`；其余完全相同。`build-infiniti-v74-extroot-v2-debug/extra-config.log` 只有上述 `QCOM_QMI_TMD` 一条 warning。
- 模块/内建：`debug-extroot-v2/modules-root/lib/modules/7.4.0/modules.builtin` 含 `uas.ko`、`qcom_battmgr.ko`、`qcom_pil_info.ko`、`qcom_common.ko`、`qcom_q6v5.ko`、`qcom_q6v5_pas.ko`、`qcom_sysmon.ko`；`modules-root` 中这些名称对应的 `.ko*` 文件为 0 个，`modules.dep` 无引用。挂载 `tail.erofs` 核验：1,030 个文件 / 988 个 `*.ko`，其中没有上述 7 个模块的 `.ko`（仍有 `qcom_q6v5_adsp.ko.zst`、`qcom_q6v5_mss.ko.zst` 等其它平台模块）；`OnePlus-15-tplg.bin`（24,396 字节）仍在。`System.map` 含 `qcom_mdt_load`、`qcom_add_glink_subdev`、`qcom_q6v5_init`、`qcom_pas_probe`、`qcom_pas_attach`、`qcom_sysmon_shutdown_irq_state`、`uas_probe`、`qcom_battmgr_probe` 及 `__dtb_kaanapali_oneplus_infiniti_extroot_begin/end`。构建树 `.builtin-dtbs-list` 只有 `arch/arm64/boot/dts/qcom/kaanapali-oneplus-infiniti-extroot.dtb`（SHA-256 `75df1509d4ae2f18c5b34ad6e1a28d6f9081009eb102e7258273ce566cef548b`，含 `role-switch-default-mode = "host"`）；extroot Image 中 `role-switch-default-mode` 字符串出现 2 次（驱动属性名 1 + 内嵌 DTB 1），正常 v74 debug Image 出现 1 次（仅驱动属性名），正常 Image 的 `System.map` 为 `__dtb_kaanapali_oneplus_infiniti_begin/end`。
- 正常构建未改动：`releases/local-infiniti-v74/boot-daily.img` `1d93e85dbcb81aabbfd0cf43131f68fe40f9afe63f73aaea3b6f21ca6c9b8de5`、`boot-debug.img` `c535ecca0e4d0fa950d740a374a17f48b1ad4925d561fd370733b482cc6131c1`、`releases/local-infiniti-v74-extroot/boot-debug-extroot.img` `60cfedbb2aa4820bea00c861f22a5bedc9d8982649d454113cc4c1a33c02bad2`；`build-infiniti-v74/.config` `8ceb4aa0...`、`build-infiniti-v74-debug/.config` `553690d6...`、`build-infiniti-v74-extroot-debug/.config` `7a6006bf...` 与其 `Image` `2d3d3df2...` 均未变；共享 `linux-perpetua-v74` HEAD `96936b752` 且 `git status` 干净（patch 0030 只提交在 `tmp-m55/linux-perpetua-m55` worktree，commit `0069aa023`）；`phonewave-main` HEAD `8b505d8` 干净。
- 静态验证汇总在 `tmp-m55/verify-v2.out`：`avbtool verify_image`（boot：`NONE vbmeta`、`sha256 hash ... 78,663,680 bytes`）、`unpack_bootimg`（header v4，`kernel_size 53500416`，`ramdisk 0`，os 17.0.0/2026-11）、`KERNEL_MATCHES_IMAGE`、`tail.erofs verified: 25157632 bytes at offset 53506048`；`init_boot-extroot.img` 的 AVB/header/解包校验通过；WSL `tmp-m55/scripts/` 文件哈希与项目提交一致（`build-boot-local.sh` `cf3b0330...`、`infiniti-debug.config` `57fbb51a...`、`infiniti-external-root.config` `31167fe0...`、`initramfs-init-extroot` `9ba6cce7...`、`build-init-boot-extroot.sh` `f46cfb3f...`）。

### 10.5 真机闪写与测试步骤（未执行）

前置：按 §7.2 / `FLASHING.md` 备份当前活动槽的 `boot`/`init_boot`/`vendor_boot`/`dtbo`/`vbmeta` 与只读备份 `persist`；已刷匹配固件的 `flags=3` vbmeta；外置 SSD 按 §6 准备（GPT `PARTNAME=denial` + 官方 `userdata.img` + 根标记），Android 侧已按 §6.1 弹出/卸载 `denial`（`sm list-volumes all` → `sm unmount public:8,100` 或设置弹出），不接受任何格式化提示。本次同时刷入 v2 内核与改过的 init_boot（只写当前活动槽）：

```sh
fastboot flash boot      boot-debug-extroot-v2.img
fastboot flash init_boot init_boot-extroot.img
fastboot reboot
```

（`init_boot-extroot.img` 仅替换 `/init`，其余 ramdisk 二进制与 AVB 与官方 `init_boot.img` 相同；测试结束恢复正常流程时刷回官方 `init_boot.img`：`fastboot flash init_boot init_boot.img`。不要写 `persist`、`modemst1/2`、分区表或另一槽。）

观察与判定：

- **成功**：手机从外置 SSD 启动 Denial。进入后 `findmnt /` 指向 USB SSD 的 `denial` 分区（如 `/dev/sdg4`）；`lsblk -o NAME,PARTLABEL,MOUNTPOINT,SIZE` 显示 `PARTLABEL=denial` 为 `/`；`cat /sys/class/typec/port*/data_role` 为 `[host]`；`dmesg | grep -iE 'soccp|q6v5|pmic|glink|ucsi|battmgr|uas|xhci|dwc3|sd '` 可见 SOCCP attach、PMIC GLINK/UCSI、Oplus OTG boost/VBUS、UAS 与 `sdX` 分区。
- **启动日志（phone-init）**：`initramfs-init-extroot` 的 `mark()` 输出 `phone-init: extroot ...` 到 `/dev/kmsg`，由 debug 内核的 pstore console 保存到 ramoops。SSD 启动失败后（拔 SSD 或进 bootloader 后启动内部系统/rescue）读取：
  ```sh
  sudo mount -t pstore pstore /sys/fs/pstore 2>/dev/null
  grep -E 'phone-init:|soccp|q6v5|pmic|glink|ucsi|battmgr|uas|xhci|dwc3|usb ' /sys/fs/pstore/console-ramoops* 2>/dev/null | tail -200
  ```
  关键行：`phone-init: extroot forcing usb_role ... -> host`、`phone-init: extroot t=<n>s denial=... userdata=... sd:...`、`phone-init: extroot usb role:... typec:... rproc:... usbdev:... aux:...`、`phone-init: extroot found denial /dev/sdX after Ns` 或 `extroot no denial after 45s ...`、`phone-init: extroot starting adsp/cdsp ...`。`rproc:` 应能看到 `soccp:attached/running`（根前 attach），以及 adsp/cdsp 在根挂载后的启动。
- **失败 / rescue**：bootloader 屏幕/`phone-init: rescue: ...` 说明 init 未找到带根标记的 `denial`（看 pstore 诊断）。本变体 DTB 默认 host；若 PMIC GLINK/UCSI 未工作则没有 UDC，rescue 的 USB fastboot/ACM/SSH gadget 无法绑定——用硬件键（电源+音量）进 bootloader fastboot 恢复/重刷；若接电脑后 UCSI 起来并把角色切回 device，则 rescue USB 可用（视 SOCCP attach 是否成功）。恢复：`fastboot flash init_boot init_boot.img`（官方）并恢复 `boot` 备份；拔掉 SSD 可回到内部系统（内部 `denial`/`userdata` 根仍按原逻辑挂载）。
- **直连与供电 hub 均测**：供电 hub 主要验证默认 host + UCSI 数据角色/枚举；直连验证 SOCCP 早 attach 后 `qcom_battmgr` 能否通过 PMIC GLINK 打开 Oplus OTG boost/VBUS（`OPLUS_USB_OTG_VBUS_REGULATOR_ENABLE`/`OPLUS_USB_OTG_BOOST_CURRENT`）。若直连仍不上电，看 pstore 中 `qcom_battmgr`（`failed to enable OTG control` / `OTG boost enabled`）、`pmic_glink`、`soccp`/`qcom_q6v5_pas`（`attaching to soccp`、`remote processor soccp is now attached`）日志。
- **内部根回归**：拔掉 SSD 用同一组 v2 镜像启动内部已安装系统（若没有内部 `denial`，会先等满 45s 再回退 `userdata`）。启动后确认 `cat /sys/class/remoteproc/remoteproc*/state`（adsp/cdsp running；modem 由 dmail 启动）、音频/传感器/modem 正常；早期 pstore 中出现一次 adsp/cdsp `request_firmware failed` 属预期（PAS 内置、init 随后 `start`）。USB gadget（ACM/ECM、USB SSH）在无外置盘且接主机时应由 UCSI 切回 device。

### 10.6 未验证 / 风险

- 以上均为静态验证（配置合并、DTB 内容、AVB/解包、哈希、可复现性）；SOCCP 是否根前 attach、UCSI 是否切换 host、`qcom_battmgr` 是否打开 VBUS boost、SSD 枚举与外置根挂载均**未真机验证**。
- `CONFIG_QCOM_Q6V5_PAS=y` 使 ADSP/CDSP 的 `auto_boot` 在根前请求固件失败；若 `initramfs-init-extroot` 的 `state=start` 也失败（pstore `extroot start adsp/cdsp failed`），音频/传感器可能不可用（不影响根挂载与 UFS/USB）。若后续需要更低风险，可考虑保留 PAS 模块并在 init 早期加载，或单独只内置 SOCCP 支持。
- 根前 `pmic_glink` 仍会 `qmi_add_lookup(SERVREG_LOC)`（QRTR/pd-mapper 可能未就绪）；对 SOCCP 数据 `pdr_available=false`，预期不阻塞 probe，但需真机日志确认。
- 强制 host 角色时 rescue 的 USB fastboot/SSH/ACM 可能不可用（无 UDC），恢复依赖 bootloader hardware fastboot；正常根挂载后若 UCSI 将角色切回 device，gadget 可恢复。
- M54 旧产物 `releases/local-infiniti-v74-extroot` 保持原样；测试请使用 v2 目录（`boot-debug-extroot-v2.img` + `init_boot-extroot.img`）。
