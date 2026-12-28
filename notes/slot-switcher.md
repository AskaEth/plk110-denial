# PLK110 最小 Linux 切槽恢复镜像（slot-switcher）

最后更新：2026-12-28

> 状态：**离线研究与离线测试完成，尚未在真机写入或刷入任何分区**。
> 真机测试需等待评审确认后由用户执行；本文第 4 节给出精确的 `recovery_b` 刷入与回滚步骤。
> 本工具只写槽位元数据（GPT 条目中的类型 GUID 与槽位属性字节，以及 UFS `BOOT_LU_EN` 属性），
> 不写 `boot_a/b`、`init_boot_a/b`、`recovery_a`、`persist`、`modemst`、`frp` 或任何文件系统数据。
>
> **R1 评审修正（2026-12-28）**：(1) 修复 `load_disk_from_fd` 对真机 32 条目 LUN 备份条目
> 位于 `alt_lba - 4`（3 个填充扇区）的兼容性，加入 32/128 混合几何夹具与已提交真机回放脚本；
> (2) 启动 LUN 恢复失败改为 `CRITICAL`/不重启；(3) 更正 `misc` 非零字节记录（20 个非零字节，
> 仍无 AOSP bootloader_control，结论不变）；(4) 构建镜像与 `SHA256SUMS` 已提交到
> `slot-switcher/releases/` 并记录可复现构建环境。

## 0. 交付物与摘要

仓库内文件（`Project/PLK110-denial/slot-switcher/`）：

| 文件 | 说明 |
| --- | --- |
| `src/slot-switch.c` | 单文件静态 Linux `/init`：检测当前槽位、全量校验、备份、按厂商 HAL 语义切换、回读校验、设置 UFS 启动 LUN、重启 |
| `src/font8x8.h` | 8×8 控制台字体（ASCII 0x20–0x7e，取自 Linux 内核 `lib/fonts/font_8x8.c`），用于 `/dev/fb0` 最佳努力显示 |
| `build.sh` | 可复现构建脚本：交叉编译静态 aarch64 init、确定性 newc+gzip initramfs、kernel-less v4 recovery 镜像、镜像校验 |
| `tests/run_tests.py` | 离线测试：合成 PLK110 GPT 布局（含真机混合 32/128 条目几何与备份条目填充）、host/qemu-aarch64/镜像内 init 全流程、故障/回滚/字节差异校验 |
| `tests/plk110_gpt_metadata.json` | 从真机 GPT 只读转储提取并匿名化的 PLK110 分区表元数据（sda–sdf 各盘真实条目数 32/32/32/32/128/32、分区名、类型 GUID、槽位属性；唯一 GUID 由固定种子生成） |
| `tests/replay_real_gpt.py` | 使用真机只读 8 扇区 head/tail 转储与真实备份头 `partition_entry_lba` 的真实 GPT 回放脚本 |
| `releases/recovery-slot-switch.img` | **已提交**的构建镜像（323,584 字节，79 页 × 4096；远小于 100 MiB `recovery` 分区） |
| `releases/SHA256SUMS` | 镜像校验和：`bf5fb7b6798661fa37c2812d2df8fb7b5c81f8a51edfaaeced827d539714d534  recovery-slot-switch.img` |

构建产物同时保留在构建工作区发布目录 `releases/local-slot-switcher/`；仓库内 `releases/` 已提交镜像与
`SHA256SUMS`（该文件被仓库根 `.gitignore` 的 `*.img` 匹配，使用 `git add -f` 显式纳入版本控制）。
两次干净重复构建得到相同 SHA-256：`bf5fb7b6798661fa37c2812d2df8fb7b5c81f8a51edfaaeced827d539714d534`。

核心结论：

1. PLK110 的活动槽位**不在 `misc`**（实测 `misc` 1 MiB 仅 0x8000–0x80C4 有 20 个非零字节、
   无 AOSP `bootloader_control` 魔数/槽位结构，`uefivarstore` 512 KiB 全零），
   而在 **UFS 各 LUN 的 GPT 分区条目**：类型 GUID（条目偏移 0–15）与属性字节（条目偏移 54，
   即属性位 48–55）。另外还需通过 UFS Query WRITE_ATTR（`QUERY_ATTR_IDN_BOOT_LU_EN=0x00`）
   把 UFS 启动 LUN 切到目标槽对应的 xbl（A=1，B=2）。
2. 该机制与 PLK110 自带厂商 boot HAL（`/vendor/bin/hw/android.hardware.boot-service.qti` +
   `/vendor/lib64/libgpt.so`）以及 **TWRP A17 镜像**一致：TWRP 的“Set Boot Slot/setbootslot”
   通过 `libboot_control_client.so` 调起的正是同一个 QTI boot HAL 服务
   （`vendor.boot-qti`，`libboot_control_qti.so` + `librecovery_updater.so`），
   并未使用 `misc` 或自定义偏移。
3. 本工具严格复刻 HAL 的切换算法：84 个分区前缀列表（UFS 排除 8 个 xbl 早期链分区）中
   当前设备存在的 40 对 A/B 分区，交换当前活动/非活动成员的 16 字节类型 GUID，
   目标成员槽位字节写 `0x3F`（优先级 3、active、重试 7、未标成功、可启动），
   旧成员槽位字节仅清 active 位（`& ~0x04`，保留其余位）；其他 14 对（如
   `vbmeta_vendor`、`engineering_cdt`、`oplus_sec`、`qtvm_dtbo`、`xbl` 等）保持不动，
   与 HAL 完全一致。主/备 GPT 条目数组与头部 CRC 均重算并回读校验。

## 1. 机制研究结论与证据

### 1.1 真机只读观测（未写入设备）

设备运行时只读检查（`su` 下 `dd`/`cat`/`strings`/`getprop`，未使用任何写操作）：

- `/proc/bootconfig`：`androidboot.slot_suffix = "_a"`；`getprop ro.boot.slot_suffix` = `_a`。
  当前活动槽为 A。
- `misc`（`/dev/block/sda3`，1,048,576 字节）只读转储哈希：
  `815c1267198948b5f11e5a97a70d565aefc1c021343508f20d5952c9736b8f9a`。
  **并非全零**：偏移 `0x8000`、`0x8040`、`0x8080`、`0x80C0` 起有 4 条各 5 字节记录
  （`02b00a7456`、`015afefe5a`、`010c11b56a`、`01726f6d73`，共 20 个非零字节，位于
  `0x8000–0x80C4`）；偏移 `0x800`（2048）及 1 MiB 的其余区域为 0。
  未发现 AOSP `bootloader_control` 魔数或槽位记录，结论“活动槽位不在 misc、仅备份不修改”不变。
- `uefivarstore`（`/dev/block/sde93`，524,288 字节）全零。
- UFS LUN（逻辑块 4096；`/sys/block/sdX/size` 为 512 字节扇区数）：
  `sda` 1,994,366,976、`sdb` 16,384、`sdc` 16,384、`sdd` 24,576、`sde` 4,046,848、`sdf` 933,888；
  `sda`–`sdf` 首个 512 字节末尾均为 `0x55AA`（保护性 MBR），LBA1 均为 `EFI PART` GPT 头。
- GPT 几何（真机实测，各 LUN 主/备条目逐字节相同）：
  `sda/sdb/sdc/sdd/sdf` 均为 32 条目（条目数组 1 个 4096 扇区），备份头
  `partition_entry_lba = alt_lba - 4`（备份条目数组与备份头之间有 3 个全零填充扇区）；
  `sde` 为 128 条目（条目数组 4 个扇区，`partition_entry_lba = alt_lba - 4`，无填充）。
  实测 `alt_lba`/`bak_ent_lba`：sda 249295871/249295867、sdb 2047/2043、sdc 2047/2043、
  sdd 3071/3067、sde 505855/505851、sdf 116735/116731。加载器允许
  `bak_ent_lba >= 2 && bak_ent_lba + entries_sectors <= alt_lba` 且不与主条目重叠，
  写入时只写备份条目数组与备份头，3 个填充扇区保持原样。
- 分区布局要点：
  - `boot_a`：LBA 120102–144677，大小 **100,663,296**；`boot_b`：LBA 379830–404405，同大小。
  - `init_boot_a`：LBA 247982–250029，大小 **8,388,608**；`init_boot_b`：LBA 474942–476989，同大小。
  - `boot_a` 头部为 Android 内核镜像（当前实测 `kernel_size=43,117,056`，v4）；
    `boot_b` 为 Denial Linux 7.4 内核镜像（`kernel_size=53,565,952`，v4）。
  - `recovery_a` 与 `recovery_b` 当前均与 stock recovery 相同：
    `magic=ANDROID!`、`kernel_size=0`、`ramdisk_size=96,559,178`、
    `os_version=0xc75d263c`、`header_size=1584`、`header_version=4`、`page=4096`。
  - `recovery_a/b` 末尾 64 字节有 AVB footer：`AVBf`、version 1.0、
    `original_image_size=0x5c18000`、`vbmeta_offset=0x5c18000`、`vbmeta_size=1664`；
    偏移 `0x5c18000` 处嵌入的 vbmeta（`AVB0`）与 TWRP A17 镜像中的嵌入 vbmeta
    完全相同（SHA-256 `5880e083cf4610439d17779c4338f61fd0abac5774b62d9db1ee6b4f8f7c4c5e`）。
    这说明 TWRP 同样保留了 stock AVB footer/vbmeta，依赖解锁与 vbmeta 校验关闭路径。
- 当前槽 A 的槽位字节实测：`boot_a=0x7f`（pri3、active、retry7、successful、可启动），
  `boot_b=0x2a`（pri2、inactive、retry5、未标成功）；`sda` 的 `boot_a/b` 同盘，
  `boot_a` 类型 GUID `20117f86-e985-4357-b9ee-374bc1d8487d`，
  `boot_b` 类型 GUID `77036cd4-03d5-42bb-8ed1-37e5a88baa34`（通用“非活动”类型）。

### 1.2 GPT 槽位元数据格式（具体路径/偏移/CRC）

UFS 逻辑扇区 = 4096 字节（`BLKSSZGET=4096`），主 GPT：

| 位置 | 内容 |
| --- | --- |
| LBA0 | 保护性 MBR（末尾 `0x55AA`） |
| LBA1 | 主 GPT 头（`EFI PART`）：`header_size`@12（92）、`header_crc32`@16、`my_lba`@24（=1）、`alternate_lba`@32（=磁盘最后 LBA）、`disk_guid`@56、`partition_entry_lba`@72（=2）、条目数@80（128）、条目大小@84（128）、条目数组 CRC32@88 |
| LBA2 起 | 主分区条目数组（128×128 = 16,384 字节 = 4 个 4096 扇区） |
| `alt_lba - 4` | 备份分区条目数组（与主数组逐字节相同） |
| `alt_lba` | 备份 GPT 头（`my_lba=alt_lba`、`alternate_lba=1`、`partition_entry_lba=alt_lba-4`） |

分区条目（128 字节）：

| 偏移 | 字段 |
| --- | --- |
| 0–15 | 分区类型 GUID（LE 字节序，`uuid.bytes_le` 形式） |
| 16–31 | 唯一 GUID |
| 32–39 | `first_lba`（LE） |
| 40–47 | `last_lba`（LE） |
| 48–55 | 属性（LE 64 位） |
| 56–127 | 分区名（UTF-16LE，以 `\0\0` 结束） |

A/B 槽位属性字节位于**条目偏移 54**（属性位 48–55，`AB_FLAG_OFFSET = 48 + 6 = 54`）：

| 位（属性位） | 字节掩码 | 含义 |
| --- | --- | --- |
| 48–49 | `0x03` | priority（0–3） |
| 50 | `0x04` | active |
| 51–53 | `0x38` | tries_remaining（0–7） |
| 54 | `0x40` | successful_boot |
| 55 | `0x80` | unbootable |

HAL 切换时目标成员槽位字节写 `0x3F`（`0b00111111`：pri3、active、retry7、success=0、unbootable=0）；
非目标成员仅 `&= ~0x04`（清 active，保留其余位）。

CRC：

- 条目数组 CRC32（IEEE 802.3，与 zlib `crc32(0, buf, len)` 相同）写入主/备 GPT 头偏移 88。
- 头 CRC32 覆盖 `header_size` 字节，计算前把头偏移 16–19 清零，结果写回偏移 16。
- 校验：主/备头签名 `EFI PART`、头 CRC、条目 CRC 全部通过，并且主/备条目数组逐字节相同；
  否则拒绝切换（已离线测试覆盖损坏 CRC、错误魔数、截断磁盘、主备条目不一致）。
- 类型 GUID 同样要随 active 成员交换：目标成员取“当前活动成员”的类型 GUID，
  旧活动成员取“当前非活动成员”的类型 GUID（HAL 的 `active_guid`/`inactive_guid` 语义）。
  例如 `boot` 对在 A→B 时 `boot_b` 得到 `20117f86-…`，`boot_a` 得到 `77036cd4-…`；
  `uefi`、`modem` 等 A/B 各自拥有不同专用 GUID 的对也按同一规则交换。

### 1.3 厂商 HAL 与 TWRP 证据

反汇编/符号（厂商 boot HAL，`/vendor/bin/hw/android.hardware.boot-service.qti` 含 `.gnu_debugdata` 迷你符号）：

- 函数：`update_slot_attribute`（0xd0c0）、`set_active_boot_slot`（0xd51c）、
  `boot_ctl_set_active_slot_for_partitions`（0xde64）、`get_active_boot_slot`（0xed3c）、
  `gpt_utils_set_xbl_boot_partition`（0x1cd10）、`gpt_disk_update_crc`/`gpt_disk_commit`。
- 常量与流程与源码一致（字符串含 `hardware/qcom-caf/bootctrl/aidl/BootControl.cpp`、
  `hardware/interfaces/boot/1.1/default/boot_control/libboot_control.cpp`、`gpt-utils`）：
  - `AB_PTN_LIST` 共 84 个分区前缀；UFS 设备上排除
    `xbl`、`xbl_config`、`xbl_ac_config`、`tme_cfg`、`tme_fw`、`tme_seq_patch`、
    `multiimgoem`、`multiimgqti` 共 8 个（由 `gpt_utils_set_xbl_boot_partition` 单独处理）。
  - 对列表中每组同时存在 `_a` 和 `_b` 的分区：读取当前活动位，必须恰好一个 active；
    目标成员：类型 GUID = active_guid，槽位字节 = `0x3F`；另一成员：类型 GUID = inactive_guid，
    槽位字节 `&= ~0x04`；主/备 GPT 条目都改，重算条目 CRC 与头 CRC，同盘整批提交。
  - `gpt_utils_set_xbl_boot_partition(NORMAL_BOOT/BACKUP_BOOT)`：
    `/dev/block/bootdevice/by-name/xbl_a`（A=1）或 `xbl_b`（B=2）→ 找到对应 `/sys/block/sdX/device/scsi_generic/sgN`
    → 经 `/dev/ufs-bsg0`（Android 节点）发送 UFS BSG Query WRITE_ATTR
    `idn=0x00 (QUERY_ATTR_IDN_BOOT_LU_EN)`，A 写 1、B 写 2。
  - 只读 sysfs 核对：`/sys/devices/platform/soc/1d84000.ufshc/attributes/boot_lun_enabled`
    在当前槽 A 下为 `0x00000001`（Linux 内核 `drivers/ufs/core/ufs-sysfs.c` 同名只读属性，
    `boot_lun_enabled`；`CONFIG_SCSI_UFS_BSG=y`、`CONFIG_DEVTMPFS=y` 在该设备 Linux 内核配置中已启用，
    对应的 BSG 节点为 `/dev/bsg/ufs-bsg0`）。

TWRP A17 镜像（`TWRP-3.7.1-16-infiniti-2026-10-25-c302552.img`，只读复制到临时目录解包分析）：

- 头部：v4、`kernel_size=0`、`ramdisk_size=96,559,178`、`os_version=0xc75d263c`、
  `header_size=1584`；ramdisk 为 LZ4 legacy 压缩 cpio（约 217 MiB 解压）。
- 关键文件：
  - `system/bin/recovery` 链接 `libboot_control_client.so`，字符串含 `Set Boot Slot`、
    `I:Setting active slot %s`、`setbootslot`、`Current slot:`、`Marked slot as booted successfully.`
    （TWRP UI 的 Set Boot Slot 动作）。
  - `vendor/bin/hw/android.hardware.boot-service.qti`（SHA-256 `59538b27…`）
    + `vendor/lib64/libboot_control_qti.so`（`b75da1ba…`）
    + `vendor/lib64/librecovery_updater.so`（导出 `gpt_utils_set_xbl_boot_partition`、`set_boot_lun`、
    `gpt_disk_alloc/get_disk_info/get_pentry/update_crc/commit` 等）。
  - `vendor/etc/init/android.hardware.boot-service.qti.rc`：服务 `vendor.boot-qti`，`class early_hal`；
    `init.recovery.qcom.rc` 中 `on init` 执行 `start vendor.boot-qti`；`system/bin/bootctl`
    是 Android boot HAL 命令行包装（走 binder 到同一 HAL）。
- 结论：TWRP 能切槽是因为它在 recovery 中启动了厂商 QTI boot HAL，经同一套
  GPT 属性/类型 GUID + UFS `BOOT_LU_EN` 逻辑写入，而非写 `misc`。本工具在无 Android
  binder/HAL 的最小 Linux initramfs 中实现了同一套逻辑。
- 注意 TWRP 镜像与 stock recovery 共享相同的嵌入 vbmeta/AVB footer（见 §1.1），
  即 TWRP 本身也依赖解锁 bootloader 与关闭 vbmeta 校验（`flags=3`）才能启动。

当前 PLK110 GPT 中实际存在的 54 对 A/B 分区里，HAL 更新列表覆盖 **40 对**
（`sda` 1 对：`vbmeta_system`；`sde` 39 对：`tz`、`abl`、`hyp`、`modem`、`boot`、`recovery`、
`init_boot`、`vendor_boot`、`dtbo`、`vbmeta`、`splash`、`bluetooth`、`uefi`、`xbl_ramdump` 等）。
未在 HAL 列表中的 14 对（`vbmeta_vendor`、`engineering_cdt`、`oplus_sec`、`oplus_storagefw`、
`pvmfw_signed`、`qtvm_dtbo`、`tme_config`、`tme_fw`、`tme_seq_patch`、`multiimgoem`、`multiimgqti`、
`xbl`、`xbl_config`、`xbl_ac_config`）保持原样；其中 `xbl` 早期链由 UFS 启动 LUN 切换处理。
HAL 列表中写的是 `tme_cfg` 而设备 GPT 名为 `tme_config`，因此 `tme_config` 不匹配、不被触碰，
本实现按 HAL 原文保留此行为。`last_parti` 在多个 LUN 上同名，扫描时允许重名，仅对槽位对要求唯一。

### 1.4 边界与不确定性

- 以上是离线只读观测 + 厂商 HAL 反汇编 + TWRP 镜像 + 内核源码/配置核对结果；尚未在真机执行写入。
  UFS BSG `SG_IO` 写 `BOOT_LU_EN` 的 Linux 路径按上游 qbootctl/内核源码实现，Linux 下的实际执行结果需真机验证。
- 优先级/重试/成功位的 bootloader 回退细节（何时置 unbootable、何时扣重试）来自 AOSP/HAL 语义与
  当前分区表实测值推断；本工具严格按 HAL 的 `0x3F`/清 active 写入，不额外改其他位。
- 未写任何持久化的跨重启“闭锁”标记到无关分区（遵循不改无关分区/只改必要字段的要求）；
  循环保护说明见 §2.3。

## 2. 恢复镜像与实现

### 2.1 构建

```sh
cd Project/PLK110-denial/slot-switcher
./build.sh --output <输出目录>              # 构建镜像 + 静态校验
./build.sh --output <输出目录> --clean --test   # 同时运行完整离线测试（host + qemu-aarch64 + 镜像内 init）
```

- 交叉编译器：`aarch64-linux-gnu-gcc`（可用 `CC_AARCH64` 覆盖）；host 测试用 `cc`（`CC_HOST`）。
- 编译选项：`-O2 -static -s -Wall -Wextra -Wno-format-truncation -Wl,--build-id=none`；
  生成的 `/init` 为静态 aarch64 ELF（无 `PT_INTERP`，约 641 KiB）。
- initramfs：Python 生成确定性 newc cpio（固定 mtime=0、uid/gid=0、顺序固定），
  内容仅目录 `dev`、`proc`、`sys` 与可执行文件 `init`（0755）；gzip `mtime=0 -9` 压缩。
- 镜像头：手工写入 boot header v4（与 stock recovery/TWRP 相同字段），页大小 4096。

### 2.2 镜像布局

| 字段/区域 | 值 |
| --- | --- |
| 魔数 | `ANDROID!` |
| `kernel_size` @8 | `0`（kernel-less，bootloader 使用当前活动槽 `boot_<slot>` 的内核） |
| `ramdisk_size` @12 | `315,981`（gzip 压缩的 initramfs） |
| `os_version` 编码 @16 | `0xc75d263c`（与 stock recovery/TWRP 相同；`unpack_bootimg` 原样显示为 99.87.36 / 2099-12） |
| `header_size` @20 | `1584` |
| 保留区 @24–39 | 0 |
| `header_version` @40 | `4` |
| `cmdline` @44–1579 | 空 |
| `signature_size` @1580 | `0` |
| 头部页填充 | 4096 字节页；ramdisk 从 `0x1000` 开始 |
| ramdisk 页对齐填充 | 总计 323,584 字节 = 79×4096 |
| AVB | **无 AVB footer/签名**（stock/TWRP 的 AVBf 指向嵌入 vbmeta；本镜像未签名，需解锁 + vbmeta 校验关闭） |

`unpack_bootimg` 实测：`kernel_size=0`、`ramdisk size=315981`、`boot image header version: 4`、
`boot.img signature size: 0`；解压 ramdisk 后 `cpio -itv`：

```
drwxr-xr-x  dev
dr-xr-xr-x  proc
dr-xr-xr-x  sys
-rwxr-xr-x  init   (641000 字节，静态 aarch64 ELF，无 PT_INTERP)
```

### 2.3 运行流程与安全设计

`/init` 是 PID1，直接运行（不依赖 Android init/ueventd/binder）：

1. 挂载 `devtmpfs`/`proc`/`sysfs`（已挂载则忽略）；打开输出到 `/dev/console`、`/dev/tty0`、
   `/dev/tty1`、`/dev/ttyMSM0`、`/dev/ttyS0`、`/dev/ttyGS0`、`/dev/kmsg`（去重）。
   若 `/dev/fb0` 存在且可 mmap，则以最佳努力方式把日志/倒计时绘制到屏幕（32/16/24bpp，自动缩放）；
   失败则静默跳过，不影响切槽逻辑。
2. 扫描 `/dev/sd[a-z]`（只读打开）：解析主/备 GPT，校验保护性 MBR+`EFI PART`、头 CRC、
   条目 CRC、备份头链接、主/备条目数组逐字节一致；任何异常（含保护性 MBR 在但 GPT 魔数丢失）
   直接拒绝并回退。
3. 读取 `/proc/bootconfig` 与 `/proc/cmdline` 的 `androidboot.slot_suffix`，并与 GPT 中
   `boot_a/boot_b` active 位交叉核对；两者不一致、同时 active 或都不 active 时拒绝；
   缺少 proc 槽位信息时回退用 GPT active 位并记录日志。
4. 目标槽 = 另一槽（可用内核参数/CLI 指定）。
5. 目标槽校验（全部通过才继续）：
   - `boot_<slot>` 存在且 GPT 跨度 * 扇区数 == **100,663,296**；读头部 1584 字节：
     `ANDROID!`、`header_size=1584`、`header_version=4`、`kernel_size>0` 且 kernel/ramdisk 不超出分区；
     若 `boot_<slot>` 槽位字节带 unbootable 位则默认拒绝（`--force`/`slotswitcher.force=1` 可覆盖，循环保护）。
   - `init_boot_<slot>` 存在且大小 == **8,388,608**；`ANDROID!`、v4、`kernel_size=0`、
     `ramdisk_size>0` 且不超出分区。
6. 按 HAL 的 84 前缀列表（排除 8 个 UFS 早启分区）校验 40 对分区：每对必须同盘、恰好一个 active、
   且 active 成员与当前运行槽一致；任一不符即拒绝。
7. 在内存中生成修改：40 对的目标成员类型 GUID 取当前活动成员 GUID、槽位字节 `0x3F`；
   另一成员类型 GUID 取当前非活动成员 GUID、槽位字节 `& ~0x04`；只改这两处字段；
   其他 14 对与非槽位分区条目逐字节不变。重算主/备条目 CRC 与头 CRC。
8. 备份（在任何写入之前）：在 initramfs 可写的 rootfs（也可视为内存盘）创建 **`/slot-backup/`**：
   - 对每个扫描到的 LUN（`sda`…`sdf`）保存原始 GPT 元数据原始字节：
     `<dev>-head.bin`（0 起到主条目数组末尾，含保护性 MBR、主 GPT 头、主条目）与
     `<dev>-tail.bin`（备份条目数组起到磁盘末尾，含备份条目与备份头）；
   - 按 GPT 找到 `misc` 分区，保存完整原始 `misc.bin`（PLK110 为 1 MiB；只读，不修改 misc）；
   - `manifest.txt` 记录当前/目标槽、各盘总扇区/扇区大小/头 CRC/head/tail 偏移、长度与 CRC32、
     misc 偏移/大小/CRC32；
   - 每个备份文件写后 `fsync` 并重新读取逐字节校验；任一失败则拒绝切换、不写任何 GPT、回退旧槽重启。
   另外内存中始终保留修改前的头/条目副本，用于写后异常自动恢复。
9. 倒计时（默认 5 秒，自动切换，无需按键；每次计时 1 秒刷新日志/屏幕）；倒计时前不做任何写入，
   所有块设备仍为只读 fd。可用内核 cmdline 调整：`slotswitcher.delay=0..30`、
   `slotswitcher.target=a|b`、`slotswitcher.dryrun=1`、`slotswitcher.nofb=1`、
   `slotswitcher.force=1`。
10. 倒计时结束后仅对需要修改的磁盘（实测为 `sda`、`sde`）以 `O_RDWR` 重新打开；其余磁盘保持只读。
    写入顺序：先备份条目数组与备份头并 `fsync`，再主条目数组与主头并 `fsync`。
11. 回读校验：逐字节比较主/备头与主/备条目数组，并从磁盘原始位置重新读取 `boot_a/boot_b`
    槽位字节确认活动槽确实已变为目标槽（日志打印 `before=… after=…` 与 `boot_a/boot_b` 槽位字节）。
12. 切换 UFS 启动 LUN：目标 A 写 1、B 写 2。优先 `/dev/bsg/ufs-bsg0`（Denial Linux BSG 节点，
    由 devtmpfs 创建），回退 `/dev/ufs-bsg0`、`/dev/bsg/ufs-bsg`、`/dev/ufs-bsg`，
    以及从 `/sys/class/bsg/ufs-bsg*` 读取 major:minor 后 `mknod`；发送 SG_IO
    `struct sg_io_v4` + `struct ufs_bsg_request`（UPIU Query WRITE_ATTR，func 0x81，opcode 0x4，
    idn 0x00，value 1/2）；成功后读取 sysfs `boot_lun_enabled` 回读核对（属性不存在时接受 SG_IO 成功状态并记录）。
    失败则尝试把 UFS LUN 恢复为当前槽值并把 GPT 恢复为原始字节：若恢复 UFS LUN 成功，
    按失败策略回滚 GPT 后重启旧槽；若恢复 UFS LUN 也失败（包括写入已生效但回读不一致的情况），
    输出 `CRITICAL: ... boot LUN state is uncertain`，恢复 GPT 后**不重启**（停机保留错误信息），
    避免在启动 LUN 与 GPT 活动槽可能不匹配的状态下重启。
13. 最终 `sync()` 后 `reboot(RB_AUTOBOOT)`；日志输出 `RESULT: OK before=… after=…`。
14. 失败策略：
    - 校验/备份阶段失败：未做任何写入，输出 `RESULT: REFUSED; active slot unchanged; rebooting old slot`
      并重启旧槽（`--no-reboot` 测试模式仅返回非 0）。
    - 写入后回读/活动槽复核/启动 LUN 失败：从内存快照恢复原始 GPT 并回读验证；
      若 UFS 启动 LUN 恢复成功且 GPT 恢复验证成功，则
      `RESULT: REFUSED … old slot restored; rebooting unchanged` 并重启旧槽；
      GPT 恢复验证失败或 UFS 启动 LUN 恢复失败（状态不确定）则输出 `CRITICAL` 并停在当前屏幕
      （不重启，避免在未知状态重启）。
15. 循环/重复切换保护：
    - 每次启动只执行一次切换尝试，写后强制从磁盘复核活动槽确实变为目标槽，否则回滚；
    - 目标 `boot_<slot>` 被 bootloader 标记 `unbootable` 时默认拒绝（`--force` 例外）；
    - 启动槽（bootconfig/cmdline）与 GPT 活动槽不一致（例如切换后未更新/重复进入）时拒绝；
    - 显式目标 `--target a|b` 在目标已活动时幂等返回“nothing to do”；
    - 不向 `misc` 或其他无关分区写入跨重启标记（保持“只改必要字段/只动 TWRP 同款机制”），
      因此若 bootloader 因按键/异常反复进入同一个 recovery 且目标槽仍有效，每次进入会切换一次；
      可用 `slotswitcher.target=` 指定或人工退出。控制台/屏幕输出清晰的 before/after/result。
16. A 槽只读：全程不写 `boot_a/boot_b/init_boot_a/b/init_boot_b/recovery_a/recovery_b/system/userdata/persist/...`
    的分区数据；对 `boot_<slot>`/`init_boot_<slot>` 只做只读头部检查；`misc.bin` 仅只读备份；
    只写 GPT 元数据条目（40 对）及其 CRC，以及 UFS `BOOT_LU_EN` 属性。

### 2.4 调试/测试选项

`slot-switch [--sysroot DIR] [--delay N] [--target a|b|toggle] [--dry-run] [--no-reboot]
[--no-fb] [--no-boot-lun] [--boot-lun-file FILE] [--simulate-readback-fail] [--force]`

这些选项仅用于离线测试/调试；正常 initramfs 启动不传参数，默认行为为 5 秒倒计时后自动切换并重启。

## 3. 离线测试与证据

### 3.1 合成 PLK110 布局全流程测试

测试数据 `tests/plk110_gpt_metadata.json` 来自真机 GPT 只读转储的分区名/类型 GUID/属性字节
（唯一 GUID 与 LBA 在夹具中规范化/匿名化；`boot_a/b` 跨度 100,663,296 字节，
`init_boot_a/b` 跨度 8,388,608 字节，`misc` 跨度 1,048,576 字节，带保护性 MBR、主/备 GPT、
合法 `ANDROID!` v4 头部）。

运行：`./build.sh --output <dir> --clean --test`
结果：**18 个用例在 host 与 qemu-aarch64 上全部通过（各 18 项），镜像内解包出的 `/init`
在 qemu-aarch64 上再跑 A→B 切换通过**。夹具包含真机混合几何：sda/sdb/sdc/sdd/sdf 32 条目
（备份条目位于 `alt_lba - 4`，后接 3 个全零填充扇区），sde 128 条目（`alt_lba - 4`）。
覆盖项：

- A→B→A 往返切换（40 对更新、14 对保持；字节级差异断言仅 40 对条目的偏移 0–15 与 54 变化，
  其他条目逐字节不变，头仅偏移 16–19 与 88–91 CRC 变化；32 条目盘的 3 个备份填充扇区保持全零）；
- 混合 32/128 条目真机几何加载与 dry-run（sda 1 对 + sde 39 对 = 40 对，`bak_ent_lba == alt_lba - 4`）；
- 切换前生成 `/slot-backup/`：各盘 head/tail 原始字节、`misc.bin` 与原始数据逐字节相等，
  manifest 含当前/目标槽与 CRC；
- `--dry-run` 不创建备份、不改任何磁盘、不改 boot LUN；
- 损坏条目 CRC、错误 GPT 魔数、截断磁盘、主备 GPT 条目 CRC 合法但内容不一致；
- 同一对 A/B 同时 inactive（both/neither active）；
- 目标 `boot_b` 魔数缺失、`header_version=2`、`init_boot_b` 魔数错误、`boot_b` 大小不符；
- 目标 `boot_b` 被标记 unbootable（默认拒绝，循环保护）；
- 启动槽与 GPT 活动槽不一致、切换后 bootconfig 仍为旧槽（拒绝而非盲目回切）、
  显式目标等于当前槽（幂等 no-op）；
- 写后启动 LUN 设置失败且恢复失败 → `CRITICAL` 标记启动 LUN 状态不确定、GPT 字节级恢复且不重启
  （`RESULT: REFUSED` 不出现）；启动 LUN 恢复成功路径按回滚后旧槽重启处理；
- 模拟回读失败 → GPT 字节级恢复并返回失败；
- 镜像校验：v4 头、`kernel_size=0`、`header_size=1584`、`os_version=0xc75d263c`、
  `signature_size=0`、页对齐、≤100 MiB、cpio 中 `init` 0755 且为静态 aarch64 ELF、
  镜像内 `init` 经 qemu 完成一次 A→B 切换。

### 3.2 真机只读 GPT 转储回放（已提交脚本）

先把真机只读的每 LUN 前 8 扇区与末 8 扇区导出到临时目录（只读 `dd`）：

```sh
for d in sda sdb sdc sdd sde sdf; do
  total=$(su -c "cat /sys/block/$d/size"); sec4096=$((total / 8))
  su -c "dd if=/dev/block/$d of=<dumps>/$d-head.bin bs=4096 count=8"
  su -c "dd if=/dev/block/$d of=<dumps>/$d-tail.bin bs=4096 skip=$((sec4096 - 8)) count=8"
done
python3 tests/replay_real_gpt.py --dumps <dumps> --binary <slot-switch 可执行文件> [--qemu <qemu-aarch64>]
```

`tests/replay_real_gpt.py` 直接使用真机 main/backup GPT 头与条目（包括真实备份头
`partition_entry_lba`：32 条目盘 `alt_lba - 4` 带 3 个填充扇区、sde 128 条目 `alt_lba - 4`），
按真实 `alt_lba + 1` 扇区恢复稀疏磁盘大小，仅在 `boot/init_boot` 起始 LBA 注入用于校验的
合成 `ANDROID!` v4 头，然后运行 host/qemu init。实测结果：

- 解析到的真实几何：sda(32,alt=249295871,bak_ent=249295867)、sdb(32,2047/2043)、
  sdc(32,2047/2043)、sdd(32,3071/3067)、sde(128,505855/505851)、sdf(32,116735/116731)；
- 当前槽 A 检测正确；目标 `boot_b` 大小 100,663,296、`init_boot_b` 大小 8,388,608 校验通过；
- 更新 40 对（`sda` 1 对、`sde` 39 对）；`sda` 条目 CRC `0x04adeb92 -> 0xd873fe63`、
  头 CRC `0x26708499 -> 0x9299e2ae`；`sde` 条目 CRC `0x54f2bada -> 0x38d3faaf`、
  头 CRC `0xc91fffb0 -> 0x2dff1a4e`；
- 14 对未触碰分区/其他非对分区逐项校验未变；32 条目盘的 3 个备份填充扇区切换前后逐字节相同；
  `/slot-backup` 中 6 个 LUN 的 head/tail、`misc.bin`、`manifest.txt` 全部存在且与原始区域一致；
- 切换为槽 B 后再次运行 B→A：条目 CRC `0xd873fe63 -> 0x489046eb`、
  `0x38d3faaf -> 0x468f53c8`，头 CRC 相应更新；类型 GUID 往返恢复原值；
  A 槽最终槽位字节为 `0x3f`（HAL 语义：切换时清 successful，成功标志由目标系统启动后标记）。
- 结果：`REAL_GPT_REPLAY_PASS`。未对真机做任何写入。

### 3.3 镜像/AVB 校验结果

- `unpack_bootimg`：`kernel_size: 0`、`ramdisk size: 315981`、
  `boot image header version: 4`、`boot.img signature size: 0`；
  解包出 0 字节 `kernel` 与 315,981 字节 `ramdisk`；
  gzip 解压 cpio 列表：`dev`、`proc`、`sys`、`init`（641,000 字节，0755，静态 aarch64，无 `PT_INTERP`）。
- 镜像末尾 64 字节全零（无 `AVBf` footer），`avbtool info_image` 不识别为 vbmeta 镜像——这是预期：
  本镜像未做 AVB 签名；stock recovery/TWRP 虽带 `AVBf` footer，但 TWRP 内嵌 vbmeta 与 stock
  完全相同（哈希见 §1.1），说明其同样依赖解锁 + vbmeta 校验关闭。刷入前必须确认目标槽 vbmeta
  `flags=3` 且 bootloader 解锁；否则 bootloader 的 AVB 校验不会接受本镜像。
- 两次干净构建 SHA-256 相同：
  `bf5fb7b6798661fa37c2812d2df8fb7b5c81f8a51edfaaeced827d539714d534`；
  仓库内已提交 `slot-switcher/releases/recovery-slot-switch.img` 与 `SHA256SUMS`。
- 可复现构建环境（WSL）：`cyrene-wsl`，Ubuntu 22.04.5 LTS，Linux
  6.6.114.1-microsoft-standard-WSL2 x86_64；`aarch64-linux-gnu-gcc (Ubuntu
  11.4.0-1ubuntu1~22.04.4) 11.4.0`（包 `gcc-aarch64-linux-gnu
  4:11.2.0-1ubuntu1`、`libc6-dev-arm64-cross 2.35-0ubuntu1cross3`、
  `linux-libc-dev-arm64-cross 5.15.0-22.22cross3`）；host `gcc 11.4.0`；
  Python 3.10.12 + zlib 1.2.11（initramfs gzip 由 Python `gzip.GzipFile` 生成）；
  `gzip 1.10`、`file 5.41`、`cpio 2.13`。
  构建命令：`cd Project/PLK110-denial/slot-switcher && ./build.sh --output releases --clean --test`
  （或 `--output <dir>`；`build.sh` 仅依赖 `aarch64-linux-gnu-gcc`、Python3 标准库与可选 `file`/`readelf` 校验）。
  镜像内 `init` 为 641,000 字节静态 aarch64 ELF（无 `PT_INTERP`，已 strip）。

### 3.4 强制安全要求对照

| 要求 | 实现/测试 |
| --- | --- |
| 优先 TWRP 已验证机制，不猜偏移 | 采用 TWRP 调用的 QTI boot HAL 同一套算法；反汇编/源码/镜像证据见 §1.2–1.3；真实 GPT 转储回放见 §3.2 |
| 写前备份完整原始槽位元数据到备份文件并校验；只改必要字段；重算 CRC；写后回读；异常拒绝并回旧槽 | 写前生成 `/slot-backup/`（各 LUN GPT head/tail 原始字节 + 完整 `misc.bin` + manifest，逐文件回读校验）；内存双份原始快照；只改 40 对的类型 GUID/偏移 54；主备条目与头 CRC 重算；写后逐字节回读并复核活动槽；失败恢复/拒绝并重启旧槽（恢复失败则停住不重启）；测试覆盖备份内容/回滚精确恢复 |
| 切换前验证目标 `boot_<slot>`/`init_boot_<slot>` 存在、大小 100663296/8388608、合法 ANDROID! 头 | `validate_target_partition()` 严格检查大小、魔数、v4/header_size、kernel/ramdisk 边界、init_boot kernel_size=0；测试覆盖错误魔数/头部版本/init_boot/大小 |
| 单次/循环保护；幂等；前后槽位与结果日志 | 单次尝试+磁盘复核活动槽；目标 unbootable 默认拒绝；启动槽/GPT 不一致拒绝；显式目标已活动为 no-op；日志 `before/after/RESULT`；不写无关分区持久标记（说明见 §2.3/§5） |
| 不额外改 priority/tries/successful；保留其他分区；A 槽严格只读 | 目标槽字节严格 `0x3F`，旧成员仅 `&~0x04`（HAL 同款）；只改 HAL 列表内 40 对；其他 14 对和非对条目逐字节断言未变；全程只读打开，倒计时后仅对修改盘重开 `O_RDWR`；不写任何分区数据（`misc` 只读备份） |
| 离线测试覆盖损坏 CRC/错误魔数/截断/主备不一致/目标无效/已切换/字节差异 | 18 用例（host+qemu）+ 镜像内 init 测试 + 已提交 `replay_real_gpt.py` 真实 GPT 转储回放，见 §3.1–3.2 |

## 4. 真机 B 槽刷入与回滚步骤（待评审后执行）

> 以下步骤**尚未执行**；仅在评审通过、用户确认后进行。全程不要写 `recovery_a`、
> `boot_a`、`init_boot_a`、`persist`、`modemst1/2`、`frp`、用户数据或分区表/GPT 以外的数据。
> 牢记 `persist` 红线（只读，绝不写入/擦除/备份回写）。

### 4.1 前置检查与只读备份（在 host/已有 root 环境执行）

```sh
# 1) 记录当前槽、解锁状态、recovery_b 分区大小（应 104857600）
fastboot getvar current-slot
fastboot getvar unlocked
fastboot getvar partition-size:recovery_b

# 2) 确认 B 槽 vbmeta 为 flags=3（关闭校验）且 bootloader 已解锁；
#    未关闭 vbmeta 校验时不要刷入本未签名镜像。

# 3) 只读备份当前 recovery_b 镜像（100MiB）与槽位元数据原始区域（su，只读）
#    <outdir> 放在外部存储/WSL 临时目录；完成后记录 sha256sum。
su -c 'dd if=/dev/block/by-name/recovery_b of=<outdir>/recovery_b-stock.img bs=1M'
su -c 'dd if=/dev/block/by-name/misc of=<outdir>/misc.img bs=1M'
for d in sda sdb sdc sdd sde sdf; do
  total=$(su -c "cat /sys/block/$d/size")           # 512-byte 扇区数
  sec4096=$((total / 8))
  su -c "dd if=/dev/block/$d of=<outdir>/$d-head.bin bs=4096 count=8"
  su -c "dd if=/dev/block/$d of=<outdir>/$d-tail.bin bs=4096 skip=$((sec4096 - 8)) count=8"
done
sha256sum <outdir>/* > <outdir>/SHA256SUMS
```

（本工具的运行时备份在 `/slot-backup/`（rootfs 内存盘），重启后不保留；上述 host 侧文件才是重启后的恢复底稿。）

### 4.2 刷入 recovery_b

```sh
sha256sum recovery-slot-switch.img
# 应为 bf5fb7b6798661fa37c2812d2df8fb7b5c81f8a51edfaaeced827d539714d534
fastboot flash recovery_b recovery-slot-switch.img
fastboot getvar current-slot      # 仍应为刷入前的槽位，刷 recovery 不改活动槽
```

只刷 `recovery_b`（本工具在 B 槽 Denial 内核下启动；`recovery_a` 保持 TWRP/stock 不动）。
不要写 `recovery_a`/`boot_a`/`init_boot_a`。

### 4.3 真机测试流程与预期结果

1. 让设备处于 **活动槽 B**（使用现有可用方式：TWRP 的 Set Boot Slot 或 fastboot
   `--set-active=b`；切换后 `fastboot getvar current-slot` 应为 `b`）。
2. 进入 recovery（按键组合；此时 bootloader 将 `recovery_b` ramdisk 与 `boot_b` 的 Denial 内核组合）。
3. 预期控制台/屏幕/kmsg 日志（串口可能默认关闭；屏幕可能因面板驱动未初始化而黑屏，均不影响逻辑）：
   - `PLK110 slot-switch recovery (kernel …)`
   - `current slot: b (...; GPT active boot_b)`，`target slot: a (toggle)`
   - `target boot_a: size=100663296 ANDROID! v4 ...`、`target init_boot_a: size=8388608 ANDROID! v4 ...`
   - `sda: 1 pairs updated; ...`、`sde: 39 pairs updated; ...`
   - `backup: /slot-backup (… files, manifest crc32=0x…)`
   - 倒计时 5 秒（`Switching active slot b -> a in 5 s (auto)` …）
   - `GPT write verified on 2 disk(s)`、`disk active slot verified: before=b after=a ...`
   - `UFS boot_lun_enabled before: 2`、`UFS boot LUN set to 1 (slot a)`
   - `RESULT: OK before=b after=a; active slot switched; rebooting`
4. 设备自动重启，应进入活动槽 A（Android/CrDroid，使用 `boot_a` 内核），确认能正常开机/进系统；
   进入系统或 fastboot 后核对 `current-slot=a`（或 `/proc/bootconfig` 中 `_a`）。
   若屏幕黑屏：等 10 秒左右应自动重启；若未自动重启，长按电源键强制重启（不会产生额外写入，因为
   校验/备份/写入/回读任一失败都会停在错误或已回滚状态）。
5. 若需要从 A 再切回 B：`recovery_a` 未被修改（保持 TWRP/stock），用现有 TWRP 的 Set Boot Slot
   或 fastboot `--set-active=b` 即可；本镜像只在 `recovery_b` 作为 B→A 恢复入口使用。

### 4.4 回滚

1. **恢复 recovery_b 原始镜像**（首选，验证 SHA-256 后）：
   ```sh
   sha256sum <outdir>/recovery_b-stock.img
   fastboot flash recovery_b <outdir>/recovery_b-stock.img
   ```
2. **活动槽回滚**：若切槽后停在错误槽且需要立刻回到原槽：
   - 首选现有已验证方式：TWRP 的 Set Boot Slot 或 `fastboot --set-active=a`（若 fastboot 支持）；
     切换后 `fastboot getvar current-slot` 复核。
   - 若需要恢复原始 GPT 元数据：用 §4.1 备份的 `<outdir>/<dev>-head.bin` /
     `<dev>-tail.bin` 通过已有 EDL/`phone-edl`/9008 流程按原偏移写回（head 写磁盘偏移 0，
     tail 写偏移 `(total/8 - 8) * 4096` 字节；具体偏移/CRC 已记录在 `<outdir>/SHA256SUMS` 与
     GPT 头中；不要在无备份/无验证情况下操作）。也可在 EDl 中读取/比对原始 `misc.img`。
   - 本工具运行时备份 `/slot-backup/` 仅在当前 recovery 生命周期内有效，不能作为重启后的唯一底稿。
3. 分区数据（`boot_a/b`、`init_boot_a/b`、`recovery_a`、`userdata`、`persist`）未被本工具修改，
   无需恢复；若曾用其他工具改动过，按原有备份恢复。

### 4.5 风险与注意事项

- **未签名/无 AVB**：本镜像 header 为 v4 `kernel_size=0`，无 AVB footer/vbmeta；
  必须保持 bootloader 解锁且 B 槽 vbmeta `flags=3`（关闭校验），与 TWRP/Denial 流程一致。
- **首次真机验证重点**：`UFS boot_lun_enabled` 在 Denial 内核下经 `/dev/bsg/ufs-bsg0` 的
  `SG_IO` 写入是否成功（日志会显示 before/after 与 sysfs 回读）；若失败会自动回滚 GPT 并重启旧槽。
- **屏幕可能黑屏**：Denial 内核配置 `# CONFIG_FRAMEBUFFER_CONSOLE is not set`，且面板驱动未初始化时
  `/dev/fb0` 可能不可用；本工具已做最佳努力 fbdev 文本渲染，但切槽正确性不依赖显示/触控。
- **循环保护限制**：未向 `misc` 或无关分区写持久标记；若反复按键进入同一 recovery 且目标槽有效，
  每次进入会切一次。目标槽被标 unbootable、启动槽与 GPT 不一致、或目标镜像/大小/头非法时均拒绝并回旧槽。
- 真机测试前请不要同时刷 `recovery_a`，不要在未确认 vbmeta 状态时测试；完成后记录
  `current-slot`、实际日志/现象与回滚结果。

## 5. 后续

- [ ] 评审确认后，按 §4 在真机执行 `recovery_b` 首次测试并记录 `UFS boot_lun_enabled`/槽位变化/启动结果。
- [ ] 真机若显示可用，可检查 fbdev 文本渲染效果；不可用也可接受（不影响切槽）。
- [ ] 若后续需要跨重启防重复切换的持久闭锁，可在评审后选择专门的持久存储方案（当前有意不写无关分区）。
- [ ] 若真机发现 bootloader 对 recovery 的 AVB 校验策略与 TWRP 不同，再评估是否需要关闭 vbmeta 或使用
  匹配密钥签名（本镜像当前为未签名版本）。
