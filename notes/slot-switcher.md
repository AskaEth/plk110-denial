# PLK110 最小 Linux 切槽恢复镜像（slot-switcher）

最后更新：2026-12-29

> 状态：**M70 镜像已在真机 `recovery_b` 实测一次并发生故障；当前活动槽 A 已由
> `fastboot set-active` 恢复，Android 可正常启动。M70 镜像只有 323,584 字节且末尾无 AVB
> footer，疑似未通过 bootloader/AVB 校验、`/init` 可能从未执行（修订说明见 §0.1），
> `notes/slot-switcher-incident-analysis.md` 的根因假设需据此保留余量。M71 核心修复已合并
> （tip `ac1d084`），包含 SSD 持久化日志、dry-run 优先测试流程（含只读 BLU 预检）与
> GPT+UFS 一致性加固；M76（合并 tip `818aa96`，分支提交 `3bc2268`）把两个 recovery 镜像
> 重建为完整 104,857,600 字节（100 MiB）、带 `AVBf` footer 与 NONE vbmeta
> （`partition_name=recovery`、固定 salt）的镜像，并在持久日志初始化时强制 USB role
> 为 host、默认等待 `PARTNAME=denial` 最多 10 秒；在新的 dry-run 镜像真机验证通过前，
> 禁止再次刷入/测试写槽镜像**。
> **M82（2026-12-29，分支 `feat/slot-switcher-recovery-early-logging-dia`）**：M76 dry-run
> 镜像已刷入真机 `recovery_b` 实测，仍然黑屏停在首屏且在 SSD 上**没有**产生
> `/var/log/slot-switcher.log`。M82 离线排查后（§0.4）为 `/init` 增加极早期诊断：mount 前即在
> fd1/2、`/dev/console`、`/dev/kmsg` 输出 `/init` 进入标记，initramfs 内置静态设备节点
> `dev/console`、`dev/kmsg`、`dev/null`，各阶段/挂载/fb/USB/SSD 步骤均有日志，日志行同时
> 最佳努力写入 `/dev/pmsg0`（pstore，可在重启后取回），SSD 日志打开前的所有早期日志带原始
> 时间戳缓存并在打开后按序落盘；切槽逻辑与 dry-run 写禁用保持不变。两镜像重建并更新
> `releases/SHA256SUMS`（dry-run `dbf52465…ec2c27`，write `2d63d1a4…0f5041`，见 §0.4）。
> **M100（2026-12-29，分支 `feat/fix-slot-switcher-recovery-ramdisk-to-lz`）**：M99 只读调查确认
> M70/M76/M82 黑屏且无日志的真正根因是 **ramdisk 压缩格式**：ABL 把 `vendor_boot` 的 vendor
> ramdisk（LZ4 legacy，first4 `02214c18`）放在前面、recovery ramdisk 紧随其后拼成一个 initrd；
> 内核按首个压缩流选择 `unlz4` 并期望后续流仍是 LZ4 legacy，而旧镜像 ramdisk 是 gzip
> （first4 `1f8b0800`），`unlz4` 把 gzip magic 当块长度解码失败（`Decoding failed`），rootfs
> 没有 `/init`，Denial `panic=0` 故黑屏停住。M100 把 `build.sh` 改为确定性 newc cpio + LZ4 legacy
> 压缩（`lz4 -q -l -12 --favor-decSpeed`，保留 header v4 `kernel_size=0`/`os_version=0xc75d263c`/
> `signature_size=0`、AVBf NONE `partition_name=recovery` 与 100 MiB 镜像），同步
> `verify_image`/测试并新增「vendor LZ4 legacy + 本 ramdisk」拼接与 gzip 第二段失败回归测试；
> 两镜像已重建并更新 `releases/SHA256SUMS`（dry-run `52efa563…99fad4`，write
> `6356f864…9b455c`，见 §0.5）。`/init` 二进制与 M82 完全一致。
> 真机测试须按本文第 4 节的顺序执行：先刷 **dry-run 镜像**验证初始化与日志，确认无写入且
> GPT/UFS 状态一致后，才允许刷写启用（write-enabled）镜像。
> 本工具只写槽位元数据（GPT 条目中的类型 GUID 与槽位属性字节，以及 UFS `BOOT_LU_EN` 属性），
> 不写 `boot_a/b`、`init_boot_a/b`、`recovery_a`、`persist`、`modemst`、`frp` 或任何文件系统数据
> （唯一写入的文件系统数据是 SSD 上 `denial` 分区的 `/var/log/slot-switcher.log` 追加日志）。
>
> **R1 评审修正（2026-12-28）**：(1) 修复 `load_disk_from_fd` 对真机 32 条目 LUN 备份条目
> 位于 `alt_lba - 4`（3 个填充扇区）的兼容性，加入 32/128 混合几何夹具与已提交真机回放脚本；
> (2) 启动 LUN 恢复失败改为 `CRITICAL`/不重启；(3) 更正 `misc` 非零字节记录（20 个非零字节，
> 仍无 AOSP bootloader_control，结论不变）；(4) 构建镜像与 `SHA256SUMS` 已提交到
> `slot-switcher/releases/` 并记录可复现构建环境。
>
> **M71 事故修复（2026-12-28，已合并 tip `ac1d084`）**：
> (1) 真机 B 槽 `recovery_b` 故障记录见 §0.1；
> (2) 新增 SSD `PARTNAME=denial` 上的 `/var/log/slot-switcher.log` 持久化日志（追加 + fsync +
> 回读校验，无 SSD 时降级为仅控制台）与读取方法；(3) 构建拆分为
> `recovery-slot-switch-dryrun.img`（写禁用、不重启）与 `recovery-slot-switch-write.img`
> （写启用），见 §2.5；(4) 新增 GPT 活动槽与 UFS `boot_lun_enabled` 的一致性前置校验
> （dry-run 镜像同样执行只读预检，失败输出 `RESULT: DRY-RUN VALIDATION FAILED` 且零写入停机）、
> BLU 回读/回滚验证与“状态不确定即停机不重启”规则。
>
> **M76 镜像与 USB host 等待（2026-12-29，已合并 tip `818aa96` / 分支提交 `3bc2268`）**：
> (1) 构建改为把 dry-run/write 两个 recovery 镜像填充到完整 `recovery` 分区大小
> **104,857,600 字节（100 MiB）**，并调用 `avbtool add_hash_footer` 写入 `AVBf` footer
> （version 1.0，`original_image_size=vbmeta_offset=327,680`，`vbmeta_size=512`）与
> `AVB0` vbmeta（algorithm **NONE**、无签名/公钥，单个 sha256 hash descriptor，
> `partition_name=recovery`、固定 salt `fc8367a4b16f408b23dd92ad145d63e003716add628c13b14148fe1093d51908`、
> flags=0），与 stock/TWRP/boot 的 AVBf 约定一致；`verify_image` 自解析并用
> `avbtool verify_image` 校验（依赖 `avbtool`，可用 `AVBTOOL`/`TOOLS_PATH` 指定）。
> (2) 持久日志初始化先对 `/sys/class/usb_role/*/role` 最佳努力强制写 `host`
> （已为 host 则记录不重写），再流式扫描 `PARTNAME=denial`；默认等待
> `slotswitcher.logwait` 由 5 秒提高到 **10 秒**（范围仍 0–30 秒，`--log-wait` 默认 10）。
> (3) M76 当时 `releases/SHA256SUMS` 为：
> `recovery-slot-switch-dryrun.img` = `2efa4f9add4b41312250d5936b716c55440ab5fada7b6bfa0dfc42f7f73c8b0a`，
> `recovery-slot-switch-write.img` = `7410cdf61a660d25b1be9316ecf8de2084874c35aa807d037c75220ac11252f0`
> （M71 旧哈希已过时；M82 已重建，当前哈希见 §0.4/§4.2/§4.3）。

## 0. 交付物与摘要

仓库内文件（`Project/PLK110-denial/slot-switcher/`）：

| 文件 | 说明 |
| --- | --- |
| `src/slot-switch.c` | 单文件静态 Linux `/init`：检测当前槽位、全量校验、备份、按厂商 HAL 语义切换、回读校验、设置 UFS 启动 LUN、重启；M82 起含极早期诊断（mount 前 console/kmsg 入口标记、分阶段/挂载/fb/USB 日志、`/dev/pmsg0` 最佳努力 pstore 日志、SSD 日志打开前内存缓存按序补写） |
| `src/font8x8.h` | 8×8 控制台字体（ASCII 0x20–0x7e，取自 Linux 内核 `lib/fonts/font_8x8.c`），用于 `/dev/fb0` 最佳努力显示 |
| `build.sh` | 可复现构建脚本：交叉编译静态 aarch64 init、确定性 newc+LZ4 legacy initramfs（`lz4 -q -l -12 --favor-decSpeed`，first4 `02214c18`；含静态 `/dev/console`、`/dev/kmsg`、`/dev/null` 节点）、kernel-less v4 recovery 镜像、填充到 100 MiB 并加 AVBf/NONE vbmeta footer、镜像校验（需 `lz4` 与 `avbtool`） |
| `tests/run_tests.py` | 离线测试：合成 PLK110 GPT 布局（含真机混合 32/128 条目几何与备份条目填充）、host/arm64/镜像内 init 全流程、故障/回滚/字节差异与 M82 早期诊断校验、LZ4 legacy ramdisk 首四字节/`lz4 -dc`/cpio 校验及 vendor LZ4 拼接与 gzip 负例回归 |
| `tests/plk110_gpt_metadata.json` | 从真机 GPT 只读转储提取并匿名化的 PLK110 分区表元数据（sda–sdf 各盘真实条目数 32/32/32/32/128/32、分区名、类型 GUID、槽位属性；唯一 GUID 由固定种子生成） |
| `tests/replay_real_gpt.py` | 使用真机只读 8 扇区 head/tail 转储与真实备份头 `partition_entry_lba` 的真实 GPT 回放脚本 |
| `releases/recovery-slot-switch.img` | **M70 旧镜像（已在真机 `recovery_b` 触发事故，禁止再用于写槽测试）**：323,584 字节，79 页 × 4096，**无 AVB footer/vbmeta**（疑似被 bootloader/AVB 拒绝而从未执行 `/init`，见 §0.1）；该文件已从当前仓库树移除（`e877193` 删除），仅保留在 git 历史中供事故对照/离线回放，当前 `releases/` 下不存在此文件 |
| `releases/SHA256SUMS` | 当前 M100 镜像校验和（两行）：`52efa56319f8cd1f3d5e282b46a54622029f19ab5ad4836b4c31abe94599fad4  recovery-slot-switch-dryrun.img` 与 `6356f8641da1097c7535a1307adc9eb3c847fc38c7646a3e23e8a63e859b455c  recovery-slot-switch-write.img`（亦见 §3.3；M82 旧哈希见 §0.4，M76 旧哈希见 §0.3） |
| `releases/recovery-slot-switch-dryrun.img`（M100） | dry-run 专用镜像：编译期写禁用（`SLOTSWITCHER_DRYRUN_IMAGE=1`），做检测/校验/计划/只读 BLU 预检/备份与日志，不写 GPT/UFS、不重启；完整 104,857,600 字节（100 MiB），带 `AVBf` footer + NONE vbmeta（`partition_name=recovery`）；ramdisk 66,656 字节（LZ4 legacy，first4 `02214c18`）、raw 73,728 字节（18 页）；静态 musl-pie `/init` 99,488 字节；含 `/init` 极早期 console/kmsg 标记与静态 `/dev` 设备节点；SHA-256 `52efa56319f8cd1f3d5e282b46a54622029f19ab5ad4836b4c31abe94599fad4` |
| `releases/recovery-slot-switch-write.img`（M100） | 写启用镜像（`SLOTSWITCHER_WRITE_IMAGE=1`）；仅在 dry-run 镜像真机验证通过后才允许刷入；完整 104,857,600 字节（100 MiB），带 `AVBf` footer + NONE vbmeta（`partition_name=recovery`）；ramdisk 71,308 字节（LZ4 legacy，first4 `02214c18`）、raw 77,824 字节（19 页）；静态 musl-pie `/init` 109,296 字节；SHA-256 `6356f8641da1097c7535a1307adc9eb3c847fc38c7646a3e23e8a63e859b455c` |

构建产物同时保留在构建工作区发布目录 `releases/local-slot-switcher/`；仓库内 `releases/` 已提交镜像与
`SHA256SUMS`（该文件被仓库根 `.gitignore` 的 `*.img` 匹配，使用 `git add -f` 显式纳入版本控制）。
M70 两次干净重复构建得到相同 SHA-256：`bf5fb7b6798661fa37c2812d2df8fb7b5c81f8a51edfaaeced827d539714d534`。
当前两个镜像（M100 重建，104,857,600 字节、带 AVBf footer、LZ4 legacy ramdisk 与极早期诊断，静态 musl-pie `/init`）
的哈希已与 `releases/SHA256SUMS` 一致（两次独立干净构建 SHA-256 相同）；M76/M82 旧哈希
（M76 `2efa4f9a…73c8b0a` / `7410cdf6…1252f0`、M82 `dbf52465…ec2c27` / `2d63d1a4…0f5041`）
仅用于历史对照（M76 为无日志版本，M82 为仍有 gzip ramdisk 黑屏根因的版本），不要用它们代替
当前 M100 镜像。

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

### 0.1 真机事故记录（M70 镜像，2026-12-28）

用户真机操作与原话（故障及恢复过程）：

- 起始状态：活动槽 **B**（`boot_b` 为 Denial Linux 7.4 内核），`recovery_b` 刷入 M70 镜像
  `recovery-slot-switch.img`（SHA-256 `bf5fb7b6…4d534`）。
- 进入 recovery 后现象原话：“从 b 槽位进 rec 之后黑一下之后开机卡第一屏。”
  即先短暂黑屏，随后设备卡在第一屏（开机 logo/首屏），无法进入系统或恢复环境。
- 用户改用 fastboot 切换活动槽到 A（`fastboot set-active=a`）后，Android 恢复正常启动。

故障恢复后的只读观测（仅供参考，不能据此推断故障发生时的状态）：

- `fastboot set-active=a` 恢复后：当前活动槽为 A，`UFS boot_lun_enabled` 只读 sysfs 为
  `0x00000001`（与槽 A 对应值 1 一致）。该值反映的是**恢复之后**的状态，
  **不能推断故障时的 BLU 状态**（故障时活动槽为 B，理论上应期待 2，但当时无日志可证明实际值）。
- **故障当时没有留下任何持久化日志**：M70 版本日志仅输出到 `/dev/console`、tty、`/dev/kmsg` 与最佳努力
  `/dev/fb0`；黑屏/未初始化显示时这些输出无法在重启后取回，因此无法确认 `/init` 执行到了哪一步、
  是否已写 GPT、是否已写 UFS BLU，以及 GPT 与 BLU 是否处于不一致状态。

**M76 修订说明（重要，2026-12-29）**：M70 镜像 `recovery-slot-switch.img` 只有 323,584 字节，
末尾**没有 `AVBf` footer/vbmeta**（见 §0/§2.2）；而真机 `recovery_b` 分区是完整的
104,857,600 字节，且 stock recovery/TWRP 均以 `AVBf` footer + 嵌入 vbmeta 结尾（§1.1）。
M76 已把 dry-run/write 镜像重建为完整 100 MiB、带 `AVBf` footer 与 NONE vbmeta
（`partition_name=recovery`）的镜像。据此，“M70 镜像在真机上已运行到 `/init`”的前提本身存疑：
M70 镜像**很可能因尺寸/无 AVB footer 被 bootloader/ABL 拒绝，`/init` 从未执行**——
这同样可以解释“黑一下（可能伴随自动重启）之后卡首屏”、没有任何持久/控制台日志以及后续现象，且无需假设
GPT/BLU 已被改写。因此下方及
[`notes/slot-switcher-incident-analysis.md`](slot-switcher-incident-analysis.md) 中关于
M70 写入顺序、SG_IO 误判成功、`fail:`/回滚自动重启 B 槽等根因分析都只能视为**候选假设，
而非已证实的事实**；M71/M76 的持久日志、预检、回滚停机不重启与 AVB footer 修复仍全部保留
并继续作为真机写槽前提。后续测试前建议重新采集 GPT 基线，确认 M70 未改动设备元数据。

事故后确认/落地的工程结论：

1. **禁止在写槽路径未验证前再次刷入旧 M70 镜像**；下一步必须先使用 dry-run 镜像证明
   `/init` 能在真机启动、识别并记录槽位与 BLU 读数、完成只读校验与备份，并留下持久日志
   （BLU 与当前槽的一致性由 dry-run 镜像的只读预检与写启用镜像的写前预检强制校验，
   不满足即零写入停机）。
2. **持久日志是排障前提**：所有阶段/决策/计划/错误必须追加到外置 SSD `denial` 分区的
   `/var/log/slot-switcher.log`（fsync + 回读校验），重启后可从 Denial 或 Android（`su` 只读挂载）读取。
3. **GPT 活动槽与 UFS `BOOT_LU_EN` 必须作为一个整体保持一致**：任何一侧写失败、回读失败、
   值解析失败或回滚后无法同时验证 GPT 与 BLU 回到一致的当前槽时，必须输出 `CRITICAL`
   并停机保持当前屏幕，**不得重启**（避免在未知/不匹配状态重启导致 bootloader 卡首屏）。
4. 故障的具体根因仍属**待验证假设**。M76 修订后首选候选是 **M70 镜像无 AVB footer/尺寸不足被
   bootloader/ABL 拒绝，`/init` 可能从未运行**（可解释黑屏/卡首屏/无日志）；其他候选（BLU
   写入/回读与 GPT 写入顺序，或失败回滚路径遗留 GPT/BLU 不一致；内核/面板初始化导致
   `/dev/fb0` 不可见使过程无法观察）仍保留但均为未证实假设。M70 已使用
   `strtoul(buf, &end, 0)` 解析 sysfs 数值，十六进制解析不是可能根因；M71 对解析失败/负值/尾随字符
   与“无验证源”的拒绝属于健壮性加固。独立只读分析见
   [`notes/slot-switcher-incident-analysis.md`](slot-switcher-incident-analysis.md)；其根因结论
   应按上述 M76 修订保留余量。

### 0.2 M71 核心修复摘要（已合并 tip `ac1d084`，以当前主分支代码为准）

- **持久化日志**：启动早期流式扫描全部 `/sys/class/block/*/uevent` 条目（`ac1d084` 修复：不再有 64
  条目上限，PLK110 有 166+ 块设备；若多个条目同名 `denial` 则按条目名典序最小确定选取）中
  `PARTNAME=denial` 的分区（M76 起默认等待 `slotswitcher.logwait` 最多 **10 秒**，可在 cmdline 调整 0–30 秒；
  等待前先对 `/sys/class/usb_role/*/role` 最佳努力强制写 `host`，见 §0.3），以 ext4 读写挂载到
  `/mnt/denial` 后创建/追加 `/mnt/denial/var/log/slot-switcher.log`（Denial 根文件系统中即
  `/var/log/slot-switcher.log`）。每行带 `[boottime秒.毫秒]` 时间戳，写入后 `fsync` 并回读比对；
  任一步失败则停止后续文件日志（标记 `WARNING: persistent log write/readback failed`），
  不影响切槽逻辑；未找到 SSD/分区时记录 `console-only` 并继续。每次退出（重启或停机）前
  `sync` 并卸载挂载点。
- **双镜像构建**：
  - `recovery-slot-switch-dryrun.img`：`SLOTSWITCHER_DRYRUN_IMAGE=1`，强制 dry-run 并锁定
    （cmdline 无法改为写启用），执行槽位检测、GPT 校验、目标分区校验、计划差异、**只读 BLU
    预检**（`preflight_boot_lun`，读取 sysfs 与/或 BSG `READ_ATTR` 但不写 BLU）、只读备份
    （`/slot-backup`）和全部日志，**不写任何 GPT/UFS 字节、不重启**：
    - BLU 读数存在且与当前活动槽一致（A=1、B=2）：输出
      `RESULT: DRY-RUN OK before=… target=…; planned … pairs on … disk(s); backup verified; no writes` 后停机；
    - BLU 非法/不可读/与当前槽不符，或 BSG 不可用/`READ_ATTR` 失败：输出
      `ERROR: UFS boot LUN preflight failed; dry-run validation failed (no GPT/UFS writes)` 与
      `RESULT: DRY-RUN VALIDATION FAILED before=… target=…; UFS boot LUN preflight failed; planned …; backup verified; no writes`，
      同样**零 GPT/UFS 写入、不改 BLU、不重启**并停机。
  - `recovery-slot-switch-write.img`：`SLOTSWITCHER_WRITE_IMAGE=1`，写启用；仍支持
    `--dry-run` 与 cmdline `slotswitcher.dryrun=1` 做一次性演练。
- **GPT+UFS BLU 一致性加固**：
  - 写前预检（`preflight_boot_lun`）：必须能从 sysfs 与/或 BSG `READ_ATTR`（或测试用
    `--boot-lun-file`）读到当前 BLU，且读到值必须等于当前活动槽对应值（A=1、B=2）；
    沿用 `strtoul(..., 0)` 兼容 `0x00000001` 形式的十六进制 sysfs 输出并加强非法值/负值/尾随字符校验；
    读不到、解析非法、无验证源或与当前槽不符时，**在任何 GPT/UFS 写入之前拒绝**。
    dry-run 与写启用镜像在执行 GPT/UFS 写入前都会运行该预检：dry-run 为只读检查，失败时标记
    `RESULT: DRY-RUN VALIDATION FAILED` 并零写入停机；写启用镜像失败时输出 `RESULT: REFUSED;
    active slot unchanged; NOT rebooting` 并零写入停机。
  - 写入顺序：GPT 主/备条目与头写入 → 回读逐字节校验 → 磁盘活动槽复核 →
    写 UFS BLU → BSG `READ_ATTR` 回读校验 → sysfs `boot_lun_enabled` 回读校验 →
    再次复核 GPT 活动槽与 BLU 一致 → 才允许 `reboot`。
  - 回滚：任何失败进入回滚路径，恢复所有已修改磁盘的原始 GPT 并逐字节回读验证活动槽回到当前槽；
    若 BLU 已被触碰则写回当前槽值并验证；**只有 GPT 与 BLU 都验证回到当前槽的一致状态时**才输出
    `RESULT: REFUSED ... old slot restored and verified (GPT+BLU); NOT rebooting` 并停机；
    任一验证失败输出 `CRITICAL: rollback incomplete or GPT/BLU state uncertain; NOT rebooting` 并停机。
  - 校验/备份阶段失败（尚未写入）：输出 `RESULT: REFUSED; active slot unchanged; NOT rebooting` 并停机，
    不再像 M70 那样自动重启旧槽（便于保留屏幕/PID1 现场并通过日志排查）。
- **测试**：后续任务 M72 增加 GPT/BLU 不一致、十六进制 sysfs 解析、BLU 写/回读失败、回滚失败停机、
  dry-run 零写入与持久日志相关回归测试。
- **镜像与分支状态**：M71 已合并到主分支，tip `ac1d084`（`slot-switcher: stream all block devices
  for denial log, validate BLU in dry-run`，含 `e877193` 持久化日志/dry-run 镜像/BLU 加固）；
  M71 合并时主分支 `Project/PLK110-denial/slot-switcher/releases/SHA256SUMS` 为 M71 镜像；
  M76 以 tip `818aa96`（分支提交 `3bc2268`）重建镜像并加入 USB host 等待（历史哈希
  `2efa4f9a…73c8b0a` / `7410cdf6…1252f0`）；M82 加入极早期诊断（历史哈希
  `dbf52465…ec2c27` / `2d63d1a4…0f5041`，ramdisk 仍为 gzip）；**当前 M100（LZ4 legacy ramdisk）
  重建后的哈希见 §0.5**：
  - `recovery-slot-switch-dryrun.img`：SHA-256 `52efa56319f8cd1f3d5e282b46a54622029f19ab5ad4836b4c31abe94599fad4`
  - `recovery-slot-switch-write.img`：SHA-256 `6356f8641da1097c7535a1307adc9eb3c847fc38c7646a3e23e8a63e859b455c`

### 0.3 M76 修改摘要（已合并 tip `818aa96` / `3bc2268`，2026-12-29）

- **100 MiB 完整分区镜像 + AVBf/NONE vbmeta**：`build.sh` 在生成原始 page 对齐镜像后调用
  `avbtool add_hash_footer --partition_size 104857600 --partition_name recovery
  --hash_algorithm sha256 --salt fc8367a4b16f408b23dd92ad145d63e003716add628c13b14148fe1093d51908
  --algorithm NONE`，把镜像填充到 `recovery` 分区完整大小 104,857,600 字节（100 MiB）。
  末尾 64 字节为 `AVBf` footer（version 1.0，`original_image_size = vbmeta_offset = 327,680`，
  `vbmeta_size = 512`；其 raw 镜像为 80 页 × 4096 = 327,680 字节）；偏移 327,680 处为 `AVB0` vbmeta
  （algorithm NONE、`auth_size=0`、无哈希/签名/公钥、flags=0），含一个 sha256 hash descriptor：
  `partition_name=recovery`、固定 salt、`digest=sha256(salt + raw_image)`、flags=0。
  该格式与 stock/TWRP/boot 的 AVBf 约定一致（仍无签名/公钥，真机仍须解锁 + vbmeta 校验关闭，
  `flags=3`）。dry-run/write 镜像 SHA-256 见 §0 与 §0.2（当前 `SHA256SUMS`）。
- **构建校验**：`verify_image` 自解析 footer/vbmeta/hash descriptor 并计算 digest；同时以
  `avbtool verify_image` 校验，要求输出包含 `Successfully verified footer and NONE vbmeta struct`
  与 `Successfully verified sha256 hash`。构建依赖 `avbtool`（`AVBTOOL` 或 `TOOLS_PATH` 指定）。
- **USB host 强制与 10 秒等待**：`persist_init()` 在查找持久日志分区前扫描
  `/sys/class/usb_role/*/role`：若当前不是 `host` 则最佳努力写入 `host`（失败仅记日志继续），
  已为 host 则记录 `already host`；再流式扫描 `PARTNAME=denial`，默认等待
  `logwait` 最多 **10 秒**（原 5 秒；cmdline `slotswitcher.logwait=0..30`、`--log-wait` 默认 10），
  以便外置 SSD 枚举后写入 `/var/log/slot-switcher.log`。离线测试 `incident_failure_tests.py`
  新增 usb_role host 强制与默认 10 秒用例。

### 0.4 M82 极早期诊断与 M76 黑屏/无 SSD 日志根因排查（2026-12-29，分支 `feat/slot-switcher-recovery-early-logging-dia`）

**现象（用户真机反馈）**：M76 dry-run 镜像（SHA-256 `2efa4f9a…73c8b0a`，完整 100 MiB、AVBf/NONE
footer）刷入 `recovery_b` 后启动仍黑屏停在首屏，外置 SSD 上**没有**出现
`/var/log/slot-switcher.log`。此前 M70 小镜像无 footer 被拒绝的假设（§0.1）因此不充分。

**离线证据与 M76 路径排查（未接触真机/SSD/分区）**：

1. **内核配置核对（只读 `backup/boot_a.img`、`backup/boot_b.img`，从内核嵌入式 IKCONFIG 解压）**：
   2026-12-24 备份的 PLK110 stock Android 17 内核（`boot_a`/`boot_b`）均启用
   `CONFIG_BLK_DEV_INITRD=y`、`CONFIG_RD_GZIP=y`、`CONFIG_RD_LZ4=y`、`CONFIG_RD_ZSTD=y`、
   `CONFIG_DEVTMPFS=y`、`CONFIG_EXT4_FS=y`、`CONFIG_USB_UAS=y`、`CONFIG_USB_STORAGE=y`、
   `CONFIG_USB_DWC3=y`/`DWC3_DUAL_ROLE=y`、`CONFIG_SCSI_UFS_BSG=y`、`CONFIG_PSTORE=y`、
   `CONFIG_PSTORE_CONSOLE=y`、`CONFIG_PSTORE_PMSG=y`。因此在 stock 内核上可以排除“gzip initramfs
   不被支持 / ext4、UAS、BSG 未编译进内核”这一旧疑点（§0.1 候选 F5 与 incident-analysis #11）。
   注意当前 B 槽 `boot_b` 是 Denial 7.4 内核（仓库内无其最终 `.config`），离线无法核对全部配置；
   M82 的 kmsg/pmsg/持久日志会在真机上直接实证它是否执行了 `/init`。
2. **M76 日志时序决定了“无 SSD 日志”无法区分故障点**：M76 在 `persist_init()` 成功挂载
   `PARTNAME=denial` 并打开 `/var/log/slot-switcher.log` **之前**，所有 `log_line` 只写
   console/tty/kmsg（黑屏时不可见，重启后 RAM 日志丢失）；`mount_pseudo_filesystems()` 静默吞掉
   mount 失败，`fb_init()` 静默失败，`persistent log: waiting...`、usb_role 结果与
   `no PARTNAME=denial partition found; console-only` 均未落盘；SSD 打开后第一行只有
   `persistent log: appending ...`。故无 SSD 文件至少对应三类互斥原因：
   - (a) bootloader/AVB 拒绝、实际未启动 `recovery_b` 镜像，或内核在 `/init` 前 panic →
     `/init` 从未执行；
   - (b) `/init` 执行了，但在 `persist_init()` 打开 SSD 日志前阻塞/失败（mount/sysfs usb_role/
     fb0 ioctl 等）；
   - (c) `/init` 执行到 `persist_init()`，但在默认 10 秒等待内未找到 `PARTNAME=denial`、
     ext4 挂载失败或块设备节点缺失（USB role/VBUS/OTG 供电/UAS/UCSI/DTB 与正常 Denial 根启动路径
     不同），于是降级 `console-only`，SSD 上自然没有文件。
   其中 (c) 在 M76 没有任何持久线索，(a)(b) 同样无痕。黑屏本身符合既有记录：Denial 内核关闭
   framebuffer console，极简 initramfs 未加载面板模块时 `/dev/fb0` 可能不存在（§4.5）。
3. **现有镜像格式证据**：M76 镜像的 boot header v4、100 MiB 分区尺寸、AVBf/NONE vbmeta 与
   自解析/avbtool 校验均通过（§3.3），但“bootloader 会把 `boot_b` 的 Denial 内核与 `recovery_b`
   的极简 ramdisk 组合并执行 `/init`”“algorithm NONE 无签名 vbmeta 在 flags=3/解锁下被接受”这两个
   前提仍只能由真机实证；只有先拿到“`/init` 是否执行/执行到哪一步”的证据，才能区分 (a)(b)(c)。

**M82 新增极早期诊断（切槽逻辑不变；dry-run 镜像仍编译期写禁用、不重启）**：

- **进入即证明**：`main()` 第一条动作（参数解析与任何 mount 之前）调用 `log_open_early()`，在真实
  init 形态（`argc<=1`）下打开 `/dev/console` 与 `/dev/kmsg`（失败时尝试 `mknod`），立即向
  fd1/2、console、kmsg 输出 `=== /init early entry: pid=... ppid=... uid=... argc=1 ===` 与
  `early: kernel <release>`（kmsg 带 `<6>slot-switch:` 前缀）。initramfs 现内置静态设备节点
  `/dev/console`(5:1)、`/dev/kmsg`(1:11)、`/dev/null`(1:3)，即使 `devtmpfs` 挂载失败也能在
  mount 前写内核日志；内核本身也会把 `/dev/console` 作为 PID1 的 fd1/2。
- **全阶段步骤日志**：逐项记录 `stage: mounting proc/sysfs/devtmpfs` 与每个 mount 的
  `ok`/`already mounted`/`ERROR ...`；`stage: opening console/tty/kmsg/pmsg outputs` 后记录
  `log outputs: N fd(s), kmsg=open|unavailable, pmsg=open|unavailable`；`fb0:` 记录
  open/ioctl/mmap 失败原因或分辨率/bpp；`tunables:` 记录 delay/target/logwait/dryrun/nobf/force；
  `stage: persistent log init (logwait=N s)`；usb_role 无目录/为空/强制结果；找不到 denial 时附带
  `(block_devices=... usb_devices=... usb_roles=...)` 计数；后续还有 `stage: scanning block devices`、
  `disks scanned`、`active slot detected from GPT`、`validating target slot`、`building switch plan`、
  `UFS boot LUN preflight`、`metadata backup` 等标记。
- **重启后可取的 pstore 通道**：若 `/dev/pmsg0` 存在，所有日志行同时写入 pmsg
  （`CONFIG_PSTORE_PMSG=y`）；若内核/DT 预留了 ramoops，可在 Android/Denial 中读取
  `/sys/fs/pstore/pmsg-ramoops-*` 或 `console-ramoops-*` 取回重启前输出（未预留时打开/写入失败
  为无害 no-op）。
- **SSD 日志不再只见于打开之后**：所有在 SSD 日志打开前产生的日志行（早期入口标记、mount/fb/
  tunables、usb_role、等待/找到 denial 等）带 `CLOCK_BOOTTIME` 时间戳缓存在内存（128 行环形缓冲，
  溢出写 `(earlier early-log lines dropped)`），日志文件一打开即按原顺序、原时间戳补写（每行仍
  追加 + fsync + 回读校验）。因此：只要 SSD 上出现 `/var/log/slot-switcher.log`，第一行即可证明
  `/init` 已执行，并完整保留打开日志前的每一步；若确认 SSD 可挂载而文件仍缺失，则只能是 `/init`
  未执行或 SSD 未枚举/挂载。
- **安全边界**：仅新增日志/缓存与只读探测；dry-run 镜像编译期写禁用、所有 GPT/BLU 预检、回滚与
  停机不重启规则保持不变；写入的唯一文件仍是 SSD `denial` 分区的 `/var/log/slot-switcher.log`
  （以及可能的 pstore pmsg）。
- **下次真机判断方法**：
  1. 若 pstore/kmsg 出现 `slot-switch: ... === /init early entry` → `/init` 确实执行；出现
     `mount ... failed` / `fb0:` / `waiting ...` / `no PARTNAME=denial ... console-only
     (block_devices=... usb_devices=...)` 可定位阻塞或 SSD 枚举问题；
  2. 若 SSD 日志文件存在：第一行即早期入口标记与各阶段，按最后一条 `stage:` 判断停点；
  3. 若 pstore/console/SSD 均无任何 `/init` 痕迹：优先怀疑镜像未被启动/bootloader 不接受/内核在
     用户态前 panic，应检查实际启动的分区与内核、vbmeta flags 及串口/ABL 日志，而不是槽位逻辑。

**M82 重建镜像（离线，历史）**：

| 镜像 | 总大小 | ramdisk | raw / vbmeta 偏移 | `/init` | SHA-256 |
| --- | --- | --- | --- | --- | --- |
| `recovery-slot-switch-dryrun.img` | 104,857,600 | 55,740 | 61,440（15 页） | 99,488 B | `dbf52465d6b018984ccc80b0d7e37f508a3bfd4078eb59d178b66970d7ec2c27` |
| `recovery-slot-switch-write.img` | 104,857,600 | 59,858 | 65,536（16 页） | 109,296 B | `2d63d1a476a06eb97597a0648c7210976f0e2519fb431f394897a623d04f5041` |

两镜像均为 boot header v4 `kernel_size=0`、`header_size=1584`、`os_version=0xc75d263c`、
`signature_size=0`，末尾 `AVBf` footer（version 1.0，`original_image_size=vbmeta_offset=raw`，
`vbmeta_size=512`）与 `AVB0` NONE vbmeta（`partition_name=recovery`、固定 salt、sha256 hash
descriptor）；`verify_image` 自解析与 `avbtool verify_image` 通过；cpio 含 `dev/console`、
`dev/kmsg`、`dev/null`、`dev`、`proc`、`sys`、`init`（0755，静态 musl-pie aarch64，无 `PT_INTERP`）。
M82 使用 Termux clang 21.1.8 + 从源码构建的 musl 1.2.5 静态 sysroot（`MUSL_SYSROOT`，
`--disable-shared`；内核 UAPI 头来自 `kernel_common-6.12.81` 的 `headers_install`）构建，`/init`
由 glibc 静态改为 musl 静态 PIE，体积明显减小（raw 327,680 → 61,440/65,536 字节），头部/AVB/静态
二进制校验全部通过；两次独立干净构建得到相同 SHA-256。离线测试：`tests/run_tests.py` 20 个用例在
host 与 arm64（本机 aarch64 直接运行）各全部通过，另有 dryrun 二进制与两个镜像测试通过；
`tests/incident_failure_tests.py` host/arm64 各 8 个用例 + 真实 GPT 回放全部通过、dryrun 镜像 2 项
通过；新增 `test_early_diagnostics` 校验早期入口行、各 `stage:`、mount/fb 日志、持久日志时间戳与
“SSD 打开前缓存按序补写”。**注意：M82 镜像的 ramdisk 仍是 gzip，已被 M99 确认为黑屏根因
（见 §0.5），不得再刷入真机。**

### 0.5 M100 LZ4 legacy ramdisk 修复（2026-12-29，分支 `feat/fix-slot-switcher-recovery-ramdisk-to-lz`）

**M99 根因结论（只读离线/真机只读检查）**：M70/M76/M82 的 `/init` 从未执行，既非 AVB footer
缺失（M76 已修复），也非 `/init` 日志能力不足（M82 已补齐），而是 **recovery ramdisk 压缩格式
与 vendor ramdisk 拼接不兼容**：

- 官方 boot 镜像规范（`Reference/mkbootimg/include/bootimg/bootimg.h`）规定 generic ramdisk 紧跟在
  vendor ramdisk 之后加载；ABL 把 `vendor_boot_b` 的 `vendor_ramdisk00`（LZ4 legacy，first4
  `02214c18`，17,598,864 字节，7 个块，末尾无 0 终止符）与本 recovery ramdisk 拼成一个 initrd。
- 内核 `lib/decompress.c` 仅登记 LZ4 legacy magic `0x02 0x21`（不认现代 LZ4 frame `04 22 4d 18`），
  `lib/decompress_unlz4.c` 按连续 LZ4 legacy 流读取下一个 4 字节块长度：解完 vendor ramdisk 后，
  下一 4 字节若是旧镜像 gzip 头的 `1f 8b 08 00`（LE u32 = 0x00088b1f），既不是 `0x184C2102`
  也不是 0，`LZ4_decompress_safe` 失败并输出 `Decoding failed`；`init/initramfs.c` 随即放弃解包，
  `rootfs` 中只有 vendor ramdisk 的模块/fstab、没有任何 `/init` → `No working init found` panic；
  Denial bootargs 有 `panic=0`，于是黑屏停住且无 pstore/SSD 日志。`CONFIG_RD_GZIP=y` 只在首个压缩
  流是 gzip 时才生效，因此不能避免该问题。
- 官方 stock、TWRP（A16/A17）、OrangeFox、CrDroid recovery 的 ramdisk 全部是 LZ4 legacy
  （first4 `02214c18`）；真机直接拼接实验证明 `vendor_ramdisk00 + M82 dryrun(gzip)` 使 `lz4 -dc`
  在解出 vendor cpio 后报错，而 `vendor_ramdisk00 + LZ4 legacy ramdisk` 可完整解出两份 cpio。
- 旧离线测试只分别解压 ramdisk，从未模拟「vendor ramdisk ++ recovery ramdisk」由内核 `unlz4`
  连续解包的路径，因此未发现该问题。

**M100 修改（切槽逻辑与 `/init` 源码不变）**：

- `build.sh`：`pack_initramfs` 保持确定性 newc cpio（固定 uid/gid/mtime/顺序与静态 `/dev` 节点），
  改为调用 `lz4 -q -l -12 --favor-decSpeed` 生成 **LZ4 legacy** ramdisk（first4 `02214c18`），
  并新增 `lz4` 可用性检查（`LZ4` 环境变量可覆盖）；保留 boot header v4 `kernel_size=0`、
  `os_version=0xc75d263c`、`signature_size=0`、`header_size=1584`、AVBf NONE vbmeta
  （`partition_name=recovery`、固定 salt）、104,857,600 字节分区镜像与确定性构建。
- `verify_image`：断言 ramdisk first4 为 `02214c18`，用 `lz4 -dc` 解压，并解析 newc cpio 校验
  `dev`/`proc`/`sys`、`dev/console`(5:1)、`dev/kmsg`(1:11)、`dev/null`(1:3) 与 `init`（0755、
  aarch64 ELF）；AVB footer/vbmeta/sha256 自解析与 `avbtool verify_image` 校验保持不变。
- 测试：`tests/run_tests.py` 与 `tests/incident_failure_tests.py` 改用 LZ4 legacy 断言与 `lz4 -dc`
  解压，并新增回归用例：用合成的 LZ4 legacy vendor ramdisk（含 `first_stage_ramdisk/fstab.qcom`、
  `lib/modules/vendor.ko`、无 `init`）与生成的 LZ4 legacy recovery ramdisk 拼接，要求 `lz4 -dc`
  解出 **两份** cpio 层且第二层包含 `init` 与静态设备节点；负例把旧式 gzip 作为第二段，要求
  `lz4 -dc` 失败且只解出 vendor 层、不出现 `init`，锁死回归。

**M100 重建镜像（离线）**：

| 镜像 | 总大小 | ramdisk（LZ4 legacy） | raw / vbmeta 偏移 | `/init` | SHA-256 |
| --- | --- | --- | --- | --- | --- |
| `recovery-slot-switch-dryrun.img` | 104,857,600 | 66,656 | 73,728（18 页） | 99,488 B | `52efa56319f8cd1f3d5e282b46a54622029f19ab5ad4836b4c31abe94599fad4` |
| `recovery-slot-switch-write.img` | 104,857,600 | 71,308 | 77,824（19 页） | 109,296 B | `6356f8641da1097c7535a1307adc9eb3c847fc38c7646a3e23e8a63e859b455c` |

两镜像 ramdisk first4 均为 `02214c18`（LZ4 legacy），`lz4 -dc` 解压后 cpio 条目与 M82 相同；
`/init` 二进制与 M82 逐字节一致（dry-run 99,488 字节、write 109,296 字节），仅 ramdisk 压缩与
raw/vbmeta 偏移随之变化（`raw=vbmeta_offset=original_image_size` 73,728/77,824，`vbmeta_size=512`）。
两次独立干净构建 dry-run 与 write 镜像均逐字节相同。离线测试：`build.sh --test`（host/arm64 各
20 用例 + dryrun 二进制 + 两镜像含新拼接回归）全部通过；`incident_failure_tests.py`
host/arm64 各 9 用例 + 真实 GPT 回放、dryrun 镜像 2 项全部通过。真机验证仍按第 4 节先刷 dry-run
镜像（新哈希 `52efa563…99fad4`），仅在 dry-run 日志与零写入验证全部通过后才刷 write 镜像。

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
./build.sh --output <输出目录>              # 构建 dryrun + write 两个镜像 + 静态校验
./build.sh --output <输出目录> --clean --test   # 同时运行完整离线测试（host + arm64 + 两镜像）
# M82 Termux 环境（无 aarch64-linux-gnu-gcc 时）：
#   MUSL_SYSROOT=<musl-aarch64 sysroot> CLANG=clang ./build.sh --output releases --clean --test
```

M71 起 `build.sh` 一次生成 `recovery-slot-switch-dryrun.img` 与 `recovery-slot-switch-write.img`
并写入同一 `SHA256SUMS`；M70 的单镜像 `recovery-slot-switch.img` 仅保留作事故对照。
M76 起构建还需要 `avbtool`（可用 `AVBTOOL` 指定可执行文件，或通过 `TOOLS_PATH` 加入 PATH）：
生成 page 对齐 raw 镜像后调用 `avbtool add_hash_footer` 填充到 104,857,600 字节并写入
`AVBf` footer/NONE vbmeta（`partition_name=recovery`、固定 salt，见 §0.3/§2.2）。

- 交叉编译器：`aarch64-linux-gnu-gcc`（可用 `CC_AARCH64` 覆盖）；host 测试用 `cc`（`CC_HOST`）。
  构建还需要 `lz4` 命令行（可用 `LZ4` 覆盖；用于 LZ4 legacy ramdisk 压缩与校验）与 `avbtool`。
- 编译选项：`-O2 -static -s -Wall -Wextra -Wno-format-truncation -Wl,--build-id=none`；
  生成的 `/init` 为静态 aarch64 ELF（无 `PT_INTERP`，M82/M100 的 musl 静态 PIE 为 dry-run
  99,488 字节 / write 109,296 字节）。
- initramfs：Python 生成确定性 newc cpio（固定 mtime=0、uid/gid=0、顺序固定），
  内容仅目录 `dev`、`proc`、`sys`、静态设备节点 `dev/console`、`dev/kmsg`、`dev/null` 与可执行
  文件 `init`（0755）；再用 **`lz4 -q -l -12 --favor-decSpeed`** 压缩为 LZ4 legacy（magic
  `02214c18`），与 vendor_boot 的 `vendor_ramdisk00` 格式一致，供内核 `unlz4` 连续解包。
- 镜像头：手工写入 boot header v4（与 stock recovery/TWRP 相同字段），页大小 4096；
  raw 镜像（头+ramdisk 页对齐）之后补零到 104,857,600 字节，再写入 AVB footer/vbmeta。

### 2.2 镜像布局

| 字段/区域 | 值 |
| --- | --- |
| 魔数 | `ANDROID!` |
| `kernel_size` @8 | `0`（kernel-less，bootloader 使用当前活动槽 `boot_<slot>` 的内核） |
| `ramdisk_size` @12 | dry-run `66,656`；write `71,308`（LZ4 legacy 压缩的 initramfs，first4 `02214c18`；M82 旧镜像为 gzip `55,740`/`59,858`，M76 为 `322,121`/`321,660`，M70 为 `315,981`） |
| `os_version` 编码 @16 | `0xc75d263c`（与 stock recovery/TWRP 相同；`unpack_bootimg` 原样显示为 99.87.36 / 2099-12） |
| `header_size` @20 | `1584` |
| 保留区 @24–39 | 0 |
| `header_version` @40 | `4` |
| `cmdline` @44–1579 | 空 |
| `signature_size` @1580 | `0` |
| 头部页填充 | 4096 字节页；ramdisk 从 `0x1000` 开始 |
| raw 镜像（头部+ramdisk 页对齐） | dry-run 73,728 字节 = 18×4096；write 77,824 字节 = 19×4096（M82 旧镜像为 61,440/65,536；M76 为 327,680 = 80×4096；M70 为 323,584 = 79×4096 且无 footer） |
| 镜像总大小 | **104,857,600 字节（100 MiB）** = `recovery` 分区完整大小；raw 镜像之后补零到该大小 |
| AVB footer @末尾 64 字节 | `AVBf`、version 1.0、`original_image_size=vbmeta_offset`（dry-run `73,728`；write `77,824`）、`vbmeta_size=512` |
| 嵌入 vbmeta @raw 末尾 | `AVB0`、algorithm **NONE**（`auth_size=0`、无哈希/签名/公钥、flags=0）；单个 sha256 hash descriptor：`partition_name=recovery`、固定 salt `fc8367a4b16f408b23dd92ad145d63e003716add628c13b14148fe1093d51908`、`digest=sha256(salt + raw_image)`、descriptor flags=0。与 stock/TWRP/boot 的 AVBf 约定一致；因无签名/公钥仍须解锁 + vbmeta 校验关闭（`flags=3`） |

`unpack_bootimg` 实测（M100 镜像）：`kernel_size=0`、`ramdisk size=66656`（dry-run）/`71308`（write）、
`boot image header version: 4`、`boot.img signature size: 0`；ramdisk first4 `02214c18`（LZ4 legacy），
`lz4 -dc` 解压后 cpio 条目：

```
d---------  dev                  (040755)
crw-------  dev/console          (020600, rdev 5:1)
crw-------  dev/kmsg             (020600, rdev 1:11)
crw-rw-rw-  dev/null             (020666, rdev 1:3)
dr-xr-xr-x  proc                 (040555)
dr-xr-xr-x  sys                  (040555)
-rwxr-xr-x  init                 (dry-run 99488 字节 / write 109296 字节，静态 musl-pie aarch64 ELF，无 PT_INTERP)
```

写入真机时 `fastboot flash recovery_b` 刷入的是完整 100 MiB 镜像（末尾 footer/vbmeta 必须随镜像
一起写入 `recovery_b` 分区）；刷入前确认 `partition-size:recovery_b` = 104857600 且 `sha256sum`
与 `releases/SHA256SUMS` 一致。

### 2.3 运行流程与安全设计

`/init` 是 PID1，直接运行（不依赖 Android init/ueventd/binder）。
以下 1–15 条为 M70 基线流程；M71 的增量变更（SSD 持久日志、写前 BLU 预检、
失败/回滚后一律停机不重启、dry-run 镜像写锁定、GPT+BLU 双验证）见 §2.5，冲突处以 §2.5 为准；
M76 的增量变更（强制 USB role host、持久日志等待默认 10 秒）见 §0.3；M82 的极早期诊断
（mount 前 `/init` 入口标记与静态 `/dev` 节点、阶段/挂载/fb/USB 日志、`/dev/pmsg0`、SSD 打开前
日志缓存补写）见 §0.4：

0. （M82）`main()` 开头在任何 mount/参数解析之前即打开 fd1/2、`/dev/console`、`/dev/kmsg`，
   输出 `=== /init early entry: pid=... ppid=... uid=... argc=1 ===` 与 `early: kernel <release>`；
   initramfs 内置 `/dev/console`、`/dev/kmsg`、`/dev/null` 静态节点；若 `/dev/pmsg0` 存在则
   每条日志同步写 pmsg；日志行在 SSD 日志打开前带 `CLOCK_BOOTTIME` 时间戳缓存，打开后按序补写。
1. 挂载 `devtmpfs`/`proc`/`sysfs`（已挂载则记录 `already mounted`，失败记录 `ERROR` 原因）；
   打开输出到 `/dev/console`、`/dev/tty0`、`/dev/tty1`、`/dev/ttyMSM0`、`/dev/ttyS0`、
   `/dev/ttyGS0`、`/dev/kmsg`、`/dev/pmsg0`（去重）并记录打开数量与可用性。
   若 `/dev/fb0` 存在且可 mmap，则以最佳努力方式把日志/倒计时绘制到屏幕（32/16/24bpp，自动缩放）；
   M82 起失败会记录 `fb0: ... failed` 原因，不影响切槽逻辑。M76 起在持久日志初始化时先对
   `/sys/class/usb_role/*/role` 强制写 `host`（失败仅记日志），并默认最多等待 10 秒让外置 SSD 的
   `PARTNAME=denial` 分区枚举；M82 找不到时日志附带 block/usb/usb_role 计数。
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
   - 每个备份文件写后 `fsync` 并重新读取逐字节校验；任一失败则拒绝切换、不写任何 GPT，
     M71 起停机（`RESULT: REFUSED ... NOT rebooting`），不再自动重启旧槽。
   另外内存中始终保留修改前的头/条目副本，用于写后异常自动恢复。
9. 倒计时（默认 5 秒，自动切换，无需按键；每次计时 1 秒刷新日志/屏幕）；倒计时前不做任何写入，
   所有块设备仍为只读 fd。可用内核 cmdline 调整：`slotswitcher.delay=0..30`、
   `slotswitcher.target=a|b`、`slotswitcher.dryrun=1`、`slotswitcher.nofb=1`、
   `slotswitcher.force=1`、`slotswitcher.logwait=0..30`（M76 起默认 10 秒，原 5 秒）。
   M71 起在写入前增加 `preflight_boot_lun` 只读校验（sysfs/BSG 读取并解析当前 BLU，必须与当前槽一致），
   不通过时写启用镜像零写入拒绝（`RESULT: REFUSED`），dry-run 镜像输出
   `RESULT: DRY-RUN VALIDATION FAILED ...; no writes` 并停机；dry-run 预检一致时在备份校验后输出
   `RESULT: DRY-RUN OK ...; no writes` 并停机，不进入写入与倒计时。
10. 倒计时结束后仅对需要修改的磁盘（实测为 `sda`、`sde`）以 `O_RDWR` 重新打开；其余磁盘保持只读。
    写入顺序：先备份条目数组与备份头并 `fsync`，再主条目数组与主头并 `fsync`。
11. 回读校验：逐字节比较主/备头与主/备条目数组，并从磁盘原始位置重新读取 `boot_a/boot_b`
    槽位字节确认活动槽确实已变为目标槽（日志打印 `before=… after=…` 与 `boot_a/boot_b` 槽位字节）。
12. 切换 UFS 启动 LUN：目标 A 写 1、B 写 2。优先 `/dev/bsg/ufs-bsg0`（Denial Linux BSG 节点，
    由 devtmpfs 创建），回退 `/dev/ufs-bsg0`、`/dev/bsg/ufs-bsg`、`/dev/ufs-bsg`，
    以及从 `/sys/class/bsg/ufs-bsg*` 读取 major:minor 后 `mknod`；发送 SG_IO
    `struct sg_io_v4` + `struct ufs_bsg_request`（UPIU Query WRITE_ATTR，func 0x81，opcode 0x4，
    idn 0x00，value 1/2）；成功后除 BSG `READ_ATTR` 外还读取 sysfs `boot_lun_enabled` 回读核对
    （十六进制如 `0x00000001` 按整数解析；两者任一可用且不匹配目标值即失败，均不可用即无法验证而失败）。
    失败则尝试把 UFS LUN 恢复为当前槽值并把 GPT 恢复为原始字节；
    M71 起即使恢复成功也不自动重启，而是停机保留屏幕/日志现场。
    若恢复 UFS LUN 也失败（包括写入已生效但回读不一致的情况），
    输出 `CRITICAL: ... rollback incomplete or GPT/BLU state uncertain`，恢复 GPT 后**不重启**（停机保留错误信息），
    避免在启动 LUN 与 GPT 活动槽可能不匹配的状态下重启。
13. 最终同时复核 GPT 活动槽与 UFS BLU 均为目标槽、输出 `consistency final: GPT active=…, UFS boot_lun_enabled=… OK`
    与 `RESULT: OK before=… after=…; active slot switched; rebooting`，`sync()` 后 `reboot(RB_AUTOBOOT)`。
14. 失败策略（M71 起所有失败路径均不自动重启）：
    - 校验/备份/预检阶段失败：未做任何写入，输出 `RESULT: REFUSED; active slot unchanged; NOT rebooting`
      并停机（`--no-reboot` 测试模式返回非 0）。
    - 写入后回读/活动槽复核/启动 LUN 失败：从内存快照恢复原始 GPT 并回读验证，必要时恢复 BLU；
      只有 GPT 与 BLU 都验证回到当前槽一致状态时，输出
      `RESULT: REFUSED … old slot restored and verified (GPT+BLU); NOT rebooting` 并停机；
      GPT 恢复验证失败或 UFS 启动 LUN 恢复/验证失败（状态不确定）则输出 `CRITICAL` 并停在当前屏幕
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
    只写 GPT 元数据条目（40 对）及其 CRC，以及 UFS `BOOT_LU_EN` 属性；M71 额外向 SSD
    `PARTNAME=denial` 分区内的 `/var/log/slot-switcher.log` 追加日志（唯一写入的文件系统数据）。

### 2.4 调试/测试选项

`slot-switch [--sysroot DIR] [--delay N] [--target a|b|toggle] [--dry-run] [--no-reboot]
[--no-fb] [--no-boot-lun] [--boot-lun-file FILE] [--log-wait SECONDS]
[--persist-log-file FILE] [--simulate-readback-fail] [--simulate-boot-lun-fail N]
[--simulate-boot-lun-readback-fail] [--force]`

这些选项仅用于离线测试/调试；正常 initramfs 启动不传参数，默认行为为 5 秒倒计时后自动切换并重启。
`--log-wait SECONDS` 默认 10（M76 起，原 5），并在等待前强制 `/sys/class/usb_role/*/role` 为 host。
M71 cmdline 可调项：`slotswitcher.delay=0..30`、`slotswitcher.target=a|b`、
`slotswitcher.dryrun=1`（写启用镜像可用；dry-run 镜像编译期锁定）、`slotswitcher.nofb=1`、
`slotswitcher.force=1`、`slotswitcher.logwait=0..30`（等待 `PARTNAME=denial` 秒数，M76 起默认 10）。

### 2.5 持久化日志、dry-run 镜像与 GPT+UFS 一致性规则（M71）

**持久化日志路径与格式**

- 运行位置：外置 SSD 上 GPT `PARTNAME=denial` 的 ext4 分区（Denial 根文件系统）内的
  `/var/log/slot-switcher.log`；init 内挂载点为 `/mnt/denial`。
- 每行格式：`[<boottime 秒>.<毫秒>] <日志行>`，覆盖 `=== slot-switch run start ===`、
  镜像模式（`DRY-RUN (write-disabled)` / `WRITE-ENABLED`）、cmdline、磁盘扫描、当前/目标槽、
  校验结果、每对分区计划（旧/新槽位字节与 GUID 交换）、每盘 CRC 变化、BLU 前后值、
  备份 manifest、倒计时、写入/回读/回滚/最终 `RESULT:` 行。
- M76 起 `persist_init()` 在查找/挂载 SSD 前先扫描 `/sys/class/usb_role/*/role`：
  非 `host` 则最佳努力写 `host`（日志 `persistent log: forced usb_role <name> <old> -> host`，
  失败只记录继续），已为 `host` 记录 `already host`；然后默认最多等待 **10 秒**
  （原 5 秒；cmdline `slotswitcher.logwait=0..30`、`--log-wait` 默认 10）让外置 SSD 枚举。
  这些早期 usb_role/等待行在持久日志挂载前输出到控制台/kmsg。
- 无 SSD 或分区不可用时日志降级为仅控制台，并记录
  `persistent log: no PARTNAME=denial partition found; console-only`（不影响切槽）。

**如何读取持久日志**

1. 在 Denial 系统内（SSD 根挂载后）：
   ```sh
   cat /var/log/slot-switcher.log
   tail -n 200 /var/log/slot-switcher.log
   ```
2. 在 Android（已 root，`su`）中，先只读定位 `PARTNAME=denial` 分区（通常为外置 SSD 的
   `/dev/block/sdX4`，不同插入顺序的 `sdX` 会变化，必须按 sysfs 查找，不要硬编码）：
   ```sh
   su -c 'for b in /sys/class/block/sd*; do
            grep -qx "PARTNAME=denial" "$b/uevent" 2>/dev/null && echo "$b $(cat $b/dev)"
          done'
   # 例：/sys/class/block/sdg4 5:4 -> 设备节点 /dev/block/sdg4（以实际查找结果为准）
   ```
   然后**只读**挂载到 `/data/local/tmp` 下临时目录读取（读完立即卸载；不要从 Android 以读写方式挂载）：
   ```sh
   su -c 'mkdir -p /data/local/tmp/denial_ro && \
          mount -t ext4 -o ro,noload /dev/block/sdg4 /data/local/tmp/denial_ro && \
          cat /data/local/tmp/denial_ro/var/log/slot-switcher.log; \
          umount /data/local/tmp/denial_ro'
   ```
   若 Android 的 vold 已挂载外置存储导致挂载失败，先确认挂载点（`su -c 'mount | grep sdg4'`）并从
   对应挂载路径读取，或先通过系统设置“弹出”该外置存储后再按上面命令只读挂载；始终只读。
3. 若 SSD 未插入或是写槽前的黑屏现场：屏幕/串口/`/dev/kmsg` 可能没有输出，这正是必须依赖持久日志的
   原因；若日志文件完全不存在，说明 init 未运行到 `persist_init()` 或 SSD 未枚举，需先排查刷入/启动路径。
4. M70 事故当时没有持久日志，旧 `/slot-backup/` 也只在内存盘、重启后丢失；后续测试前保留主机侧
   只读备份（见 §4.1）。

**dry-run 优先流程（强制）**

1. 先刷 dry-run 镜像到 `recovery_b`，从活动槽 B 进入该 recovery，确认日志出现、槽位识别/目标校验/
   计划/只读 BLU 预检/备份都通过，且日志明确显示 `UFS boot_lun_enabled before (sysfs): 2`、
   `UFS BSG READ_ATTR boot_lun_enabled before: 2`、
   `UFS boot LUN preflight OK: current=2 (slot b), target mapping known`、
   `plan: UFS boot_lun_enabled 2 (slot b) -> 1 (slot a)`，没有任何 BLU `WARNING`/`unavailable` 行，
   并明确显示 `dry-run: no GPT/UFS writes performed; no reboot` 与
   `RESULT: DRY-RUN OK before=b target=a; planned 40 pairs on 2 disk(s); backup verified; no writes`；
   设备停机（不重启），fastboot/Android 检查 `current-slot` 仍为 `b`、`UFS boot_lun_enabled`
   仍为槽 B 对应值 2（或至少与进入前一致）。
   dry-run 镜像同样执行只读 BLU 预检（`preflight_boot_lun`，不写 BLU）：若 BLU 非法/不可读/与当前槽
   不符，或 BSG 不可用/`READ_ATTR` 失败，则输出 `RESULT: DRY-RUN VALIDATION FAILED ...; no writes`
   且同样零 GPT/UFS 写入、不重启并停机；出现 `VALIDATION FAILED` 或缺上述 BLU 预期行即判定
   dry-run **未通过**。
2. 读取 `/var/log/slot-switcher.log` 确认上述内容后，才允许刷写 write-enabled 镜像做真实切换测试。
3. dry-run 镜像编译期锁定写禁用，cmdline 不能解锁；写启用镜像也可用 `--dry-run` 或
   `slotswitcher.dryrun=1` 临时演练。

**安全不变量（违反即拒绝或停机，不重启）**

| 不变量 | 行为 |
| --- | --- |
| 写入前 GPT 与 UFS `boot_lun_enabled` 必须都表示当前活动槽（A=1，B=2），且两者可读、可解析 | 预检失败：输出 `RESULT: REFUSED; active slot unchanged; NOT rebooting`，零写入停机 |
| sysfs `boot_lun_enabled` 文本必须按整数解析（接受 `0x00000001` 等十六进制形式、拒绝非法/负值） | 解析失败或与当前槽不符：拒绝，零写入停机 |
| 写 GPT 后逐字节回读主/备条目与头，且磁盘 `boot_a/boot_b` active 位确认切到目标槽 | 任一失败：恢复原始 GPT 并回读验证，按回滚路径处理 |
| 写 UFS BLU 后必须通过 BSG `READ_ATTR` 与/或 sysfs 回读确认等于目标值，并再次复核 GPT 活动槽 | 任一失败：回滚 GPT 与 BLU 到当前槽并双向验证 |
| 回滚后必须同时验证 GPT 活动槽与 BLU 都回到当前槽 | 任一验证失败/无验证源：`CRITICAL`，停机保持屏幕，**禁止重启** |
| 未完成全部验证前不得 `reboot` | 所有失败路径均停机或仅在整个切换被完整验证后重启 |
| dry-run 模式（含只读 BLU 预检）不得写 GPT/UFS、不得改 BLU | 预检一致：只读校验与备份后停机，日志记录 `RESULT: DRY-RUN OK ...; no writes`；BLU 非法/不可读/不匹配或 BSG 不可用/`READ_ATTR` 失败：日志记录 `RESULT: DRY-RUN VALIDATION FAILED ...; no writes` 并停机；两种情形均零写入、不重启 |

## 3. 离线测试与证据

### 3.1 合成 PLK110 布局全流程测试

（M100 最新结果：在 Termux aarch64 主机上 `tests/run_tests.py` 20 个用例在 host 与 arm64 各全部
通过、dryrun 二进制与 dryrun/write 两镜像测试（含新增 LZ4 legacy 校验与 vendor 拼接/gzip 负例
回归）通过；`tests/incident_failure_tests.py` host/arm64 各 9 个用例 + 真实 GPT 回放通过、
dryrun 镜像 2 项通过。arm64 二进制直接在本机 aarch64 内核上运行，host 二进制为 Termux cc 编译的
aarch64 Android 动态二进制。）

测试数据 `tests/plk110_gpt_metadata.json` 来自真机 GPT 只读转储的分区名/类型 GUID/属性字节
（唯一 GUID 与 LBA 在夹具中规范化/匿名化；`boot_a/b` 跨度 100,663,296 字节，
`init_boot_a/b` 跨度 8,388,608 字节，`misc` 跨度 1,048,576 字节，带保护性 MBR、主/备 GPT、
合法 `ANDROID!` v4 头部）。

运行：`./build.sh --output <dir> --clean --test`
结果：**20 个用例在 host 与 arm64 上全部通过（各 20 项），镜像内解包出的 `/init`
再跑 A→B 切换通过**（M82；原 18 项 + `test_early_diagnostics`）。夹具包含真机混合几何：
sda/sdb/sdc/sdd/sdf 32 条目（备份条目位于 `alt_lba - 4`，后接 3 个全零填充扇区），
sde 128 条目（`alt_lba - 4`）。覆盖项：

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
  （`RESULT: REFUSED` 不出现）；M71 起启动 LUN 恢复成功且 GPT/BLU 均验证回到当前槽一致状态 →
  `RESULT: REFUSED ... old slot restored and verified (GPT+BLU); NOT rebooting` 并停机；
- 模拟回读失败 → GPT 字节级恢复并返回失败；
- 镜像校验：v4 头、`kernel_size=0`、`header_size=1584`、`os_version=0xc75d263c`、
  `signature_size=0`、页对齐、**104,857,600 字节完整分区大小**、`AVBf` footer + NONE vbmeta
  （`partition_name=recovery`、固定 salt、sha256 hash digest 自校验，必要时 `avbtool verify_image`）、
  ramdisk first4 `02214c18`（LZ4 legacy）并用 `lz4 -dc` 解压、cpio 中 `init` 0755 且为静态 aarch64
  ELF（含 `=== /init early entry` 字符串）、静态设备节点 `dev/console`(5:1)、`dev/kmsg`(1:11)、
  `dev/null`(1:3)；镜像内 `init` 完成一次 A→B 切换；
  M100 新增 LZ4 拼接回归：合成 LZ4 legacy vendor ramdisk（无 `init`）+ 镜像内 LZ4 legacy ramdisk
  拼接后 `lz4 -dc` 解出两份 cpio 层且第二层含 `init`/静态设备节点；负例把旧 gzip 作为第二段，
  `lz4 -dc` 必须失败且不出现 `init`（`run_tests.py` 两镜像测试与 `incident_failure_tests.py`
  host/arm64 用例均覆盖）；
  M82 新增 `test_early_diagnostics`：验证 mount 前入口标记、`stage:` 步骤日志、mount/fb 状态、
  持久日志每行时间戳与 SSD 打开前缓存按序补写；M76 新增的 `usb_role` 强制 host 与默认 10 秒
  `logwait` 用例仍在 `incident_failure_tests.py`，M82 补充早期日志行与顺序断言。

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

- M100 镜像 `unpack_bootimg`：`kernel_size: 0`、`ramdisk size: 66656`（dry-run）/`71308`（write）、
  `boot image header version: 4`、`boot.img signature size: 0`；解包出 0 字节 `kernel` 与对应大小
  `ramdisk`；ramdisk first4 `02214c18`（LZ4 legacy），`lz4 -dc` 解压后 cpio 列表：`dev`、
  `dev/console`(char 5:1)、`dev/kmsg`(char 1:11)、`dev/null`(char 1:3)、`proc`、`sys`、`init`
  （dry-run 99,488 字节 / write 109,296 字节，0755，静态 musl-pie aarch64，无 `PT_INTERP`）。
  虚拟 vendor 拼接回归：合成 LZ4 legacy vendor 层 + 本 ramdisk 经 `lz4 -dc` 解出两层 cpio；
  gzip 第二段负例解码失败且不含 `init`。
- 镜像总大小 **104,857,600 字节**（100 MiB，dry-run 18 页 raw 73,728 + 零填充 + footer/vbmeta；
  write 19 页 raw 77,824 + 零填充 + footer/vbmeta）；末尾 64 字节为 `AVBf` footer（version 1.0，
  `original_image_size=vbmeta_offset=73,728/77,824`、`vbmeta_size=512`）；raw 末尾处 `AVB0` vbmeta
  algorithm NONE（无签名/公钥），单个 sha256 hash descriptor `partition_name=recovery`、
  salt `fc8367a4b16f408b23dd92ad145d63e003716add628c13b14148fe1093d51908`，
  `sha256(salt + raw_image)` 与 digest 一致。`build.sh verify_image` 自解析校验（含 LZ4 legacy
  first4、`lz4 -dc` 与 cpio/init/设备节点解析）并执行 `avbtool verify_image`，要求出现
  `Successfully verified footer and NONE vbmeta struct` 与 `Successfully verified sha256 hash`。
  M82 旧镜像（ramdisk 55,740/59,858、raw 61,440/65,536、SHA `dbf52465…ec2c27`/`2d63d1a4…0f5041`）
  仍为 gzip ramdisk（黑屏根因，见 §0.5）；M76 旧镜像（ramdisk 322,121/321,660、raw 327,680、SHA
  `2efa4f9a…73c8b0a`/`7410cdf6…1252f0`）为实测无日志的对照版本；M70 旧镜像为 323,584 字节、
  末尾 64 字节全零（无 `AVBf` footer），仅作事故对照保留（见 §0.1）。
- 当前 `slot-switcher/releases/SHA256SUMS`（M100）：
  `recovery-slot-switch-dryrun.img` = `52efa56319f8cd1f3d5e282b46a54622029f19ab5ad4836b4c31abe94599fad4`；
  `recovery-slot-switch-write.img` = `6356f8641da1097c7535a1307adc9eb3c847fc38c7646a3e23e8a63e859b455c`。
  M70 旧镜像历史哈希 `bf5fb7b6…4d534` 仅对旧 `recovery-slot-switch.img` 有效；M76 历史哈希
  `2efa4f9a…73c8b0a` / `7410cdf6…1252f0` 对应无早期日志版本；M82 历史哈希
  `dbf52465…ec2c27` / `2d63d1a4…0f5041` 对应 gzip ramdisk 版本（不得再使用）。
- 镜像带 AVBf/NONE vbmeta 只是与 stock/TWRP/boot 的 footer 约定对齐；由于 algorithm NONE 无签名/公钥，
  仍须 bootloader 解锁且目标槽 vbmeta `flags=3`（关闭校验）；刷入前确认 `recovery_b` 分区大小
  104857600 并核对 SHA-256。
- 可复现构建环境（M82，Termux Android aarch64 主机）：Linux
  `6.12.81-android16-6-g04fc93f4380d-4k` aarch64；Termux `clang 21.1.8`（`--target=aarch64-linux-musl`）、
  `llvm-ar`/`llvm-ranlib`、`lld`；musl 1.2.5 源码以 `--disable-shared --enable-static` 构建到临时
  `MUSL_SYSROOT`（`$TMPDIR/m82-toolchain/musl-aarch64`），内核 UAPI 头由
  `kernel_common-6.12.81-android16-6` `make ARCH=arm64 headers_install` 生成；host 测试二进制由
  Termux `cc`（clang 21.1.8，aarch64-linux-android24 动态 bionic）编译并在本机直接运行；arm64
  静态 Linux `/init` 在本机 aarch64 内核直接运行（无 qemu）。Python 3.x 标准库（newc cpio 确定性
  生成与测试解析）、`lz4` CLI（`lz4 -q -l -12 --favor-decSpeed` 压缩、`lz4 -dc` 校验；本机
  lz4 v1.11.1）、`avbtool`、`file`/`readelf`/`unpack_bootimg`。构建命令：
  `cd Project/PLK110-denial/slot-switcher && MUSL_SYSROOT=<musl-aarch64> CLANG=clang ./build.sh --output releases --clean --test`
  （或 `--output <dir>`；仅 `build.sh` + Python 标准库 + `lz4` + `avbtool` + clang/musl）。两次独立
  干净构建的 dry-run 与 write 镜像 SHA-256 完全相同（M100：`52efa563…99fad4` /
  `6356f864…9b455c`），且新 `/init` 与 M82 逐字节一致。

### 3.4 强制安全要求对照

| 要求 | 实现/测试 |
| --- | --- |
| 优先 TWRP 已验证机制，不猜偏移 | 采用 TWRP 调用的 QTI boot HAL 同一套算法；反汇编/源码/镜像证据见 §1.2–1.3；真实 GPT 转储回放见 §3.2 |
| 写前备份完整原始槽位元数据到备份文件并校验；只改必要字段；重算 CRC；写后回读；异常拒绝并回旧槽 | 写前生成 `/slot-backup/`（各 LUN GPT head/tail 原始字节 + 完整 `misc.bin` + manifest，逐文件回读校验）；内存双份原始快照；只改 40 对的类型 GUID/偏移 54；主备条目与头 CRC 重算；写后逐字节回读并复核活动槽；失败恢复/拒绝（M71 起所有失败路径均停机不重启）；测试覆盖备份内容/回滚精确恢复 |
| M71 事故修复：dry-run 优先、SSD 持久日志、GPT+UFS 一致性停机 | 已合并 tip `ac1d084`；双镜像（dry-run 编译期写禁用、write-enabled）；流式扫描 `/sys/class/block` 找 `PARTNAME=denial` 并在其 `/var/log/slot-switcher.log` 追加+fsync+回读；写前 BLU 预检（dry-run 同样执行只读预检，失败输出 `RESULT: DRY-RUN VALIDATION FAILED` 且零写入停机）+十六进制 sysfs 解析；写后 GPT/BLU 双向回读+最终一致性检查；任一状态不确定输出 `CRITICAL` 并停机不重启；详见 §0.2/§2.5 |
| 切换前验证目标 `boot_<slot>`/`init_boot_<slot>` 存在、大小 100663296/8388608、合法 ANDROID! 头 | `validate_target_partition()` 严格检查大小、魔数、v4/header_size、kernel/ramdisk 边界、init_boot kernel_size=0；测试覆盖错误魔数/头部版本/init_boot/大小 |
| 单次/循环保护；幂等；前后槽位与结果日志 | 单次尝试+磁盘复核活动槽；目标 unbootable 默认拒绝；启动槽/GPT 不一致拒绝；显式目标已活动为 no-op；日志 `before/after/RESULT`；不写无关分区持久标记（说明见 §2.3/§5） |
| 不额外改 priority/tries/successful；保留其他分区；A 槽严格只读 | 目标槽字节严格 `0x3F`，旧成员仅 `&~0x04`（HAL 同款）；只改 HAL 列表内 40 对；其他 14 对和非对条目逐字节断言未变；全程只读打开，倒计时后仅对修改盘重开 `O_RDWR`；不写任何分区数据（`misc` 只读备份） |
| 离线测试覆盖损坏 CRC/错误魔数/截断/主备不一致/目标无效/已切换/字节差异 | 20 用例（host + arm64，含 M82 早期诊断；M82 环境为 Termux aarch64 本机运行）+ 镜像内 init 测试 + 已提交 `replay_real_gpt.py` 真实 GPT 转储回放，见 §3.1–3.2 |

## 4. 真机 B 槽刷入与回滚步骤（dry-run 优先；仅在评审/用户确认后）

> M70 的 `recovery-slot-switch.img` 已在真机 `recovery_b` 触发事故（§0.1），**不得再用于写槽测试**。
> 新流程必须严格按 **dry-run 镜像 → 读取持久日志确认 → write-enabled 镜像** 的顺序执行。
> 全程不要写 `recovery_a`（保持 TWRP/stock 不动）、`boot_a`、`init_boot_a`、`persist`、
> `modemst1/2`、`frp`、用户数据或分区表/GPT 以外的数据。牢记 `persist` 红线（只读，绝不写入/擦除/备份回写）。

### 4.1 前置检查与只读备份（在 host/已有 root 环境执行）

```sh
# 1) 记录当前槽、解锁状态、recovery_b 分区大小（应 104857600）
fastboot getvar current-slot
fastboot getvar unlocked
fastboot getvar partition-size:recovery_b

# 2) 确认 B 槽 vbmeta 为 flags=3（关闭校验）且 bootloader 已解锁；
#    M82 镜像带 AVBf/NONE vbmeta（partition_name=recovery）但 algorithm NONE 无签名/公钥，
#    未关闭 vbmeta 校验时不要刷入。

# 3) 只读记录当前 UFS boot_lun_enabled（槽 A 应为 0x00000001，槽 B 应为 0x00000002）
su -c 'cat /sys/devices/platform/soc/1d84000.ufshc/attributes/boot_lun_enabled'

# 4) 只读备份当前 recovery_b 镜像（100MiB）与槽位元数据原始区域（su，只读）
#    <outdir> 放在外部存储或在主机/临时目录；完成后记录 sha256sum。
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

（本工具的运行时备份在 `/slot-backup/`（rootfs 内存盘），重启后不保留；上述主机侧文件才是重启后的恢复底稿。）

### 4.2 第一步：刷入并运行 dry-run 镜像（必须先通过）

镜像：`recovery-slot-switch-dryrun.img`，完整 **104,857,600 字节（100 MiB）**，带 `AVBf` footer 与
NONE vbmeta（`partition_name=recovery`、固定 salt）。SHA-256：`52efa56319f8cd1f3d5e282b46a54622029f19ab5ad4836b4c31abe94599fad4`
（来自 M100 LZ4 legacy ramdisk 重建，与 `releases/SHA256SUMS` 一致；不要用 M70 的
`bf5fb7b6…4d534`、M71、M76 无日志旧镜像 `2efa4f9a…73c8b0a` 或 M82 gzip ramdisk 旧镜像
`dbf52465…ec2c27`/`2d63d1a4…0f5041` 代替）。
确认 SSD（`PARTNAME=denial`）已接好，以便写入持久日志；M100 镜像（`/init` 与 M82 相同）启动时会在 mount 前先输出
`/init` 早期入口标记（console/kmsg/pmsg），再强制 USB role 为 host 并默认等待最多 10 秒让 SSD 枚举；
即使黑屏/无 SSD 日志，也可先检查 pstore（`/sys/fs/pstore/pmsg-ramoops-*` / `console-ramoops-*`）。

```sh
stat -c %s recovery-slot-switch-dryrun.img  # 应为 104857600
sha256sum recovery-slot-switch-dryrun.img   # 应为 52efa563…99fad4，并与 releases/SHA256SUMS 一致
fastboot flash recovery_b recovery-slot-switch-dryrun.img   # 刷入完整 100MiB 镜像（含末尾 AVB footer/vbmeta）
fastboot getvar partition-size:recovery_b   # 应为 104857600
fastboot getvar current-slot      # 刷入前应为 b（若当前是 a，先用 TWRP/fastboot 切到 b 做 B→A dry-run）
```

1. 确认设备处于 **活动槽 B**（`fastboot getvar current-slot` 为 `b`），进入 recovery
   （按键组合；bootloader 将 `recovery_b` ramdisk 与 `boot_b` 的 Denial 内核组合）。
2. dry-run 镜像**不会写 GPT/UFS，也不会重启**；屏幕可能短暂黑屏或卡住，这是预期，设备会停在该 recovery。
   不要立即强制重启，先完成日志读取。
3. 读取持久日志（见 §2.5 的读取方法），**通过标准**要求日志包含：
   - 第一行 `=== /init early entry: pid=... ppid=... uid=... argc=1 ===`、`early: kernel ...`、
     `mount proc: ok` / `mount sysfs: ok` / `mount devtmpfs: ok`（失败会写 `ERROR: mount ... failed`）、
     `log outputs: ... kmsg=open, pmsg=...`、`fb0: <res> ... active` 或 `fb0: ... failed`、`tunables: ...`
     （这些均来自 SSD 日志打开前缓存补写）
   - `=== slot-switch run start ... ===`、`image mode: DRY-RUN (write-disabled)`
   - `persistent log: found PARTNAME=denial ...` 与 `persistent log: appending .../var/log/slot-switcher.log`
     （若启动时 USB role 非 host，早期控制台/kmsg 可见 `persistent log: forced usb_role ... -> host`；
     未见 SSD 时应在 10 秒等待期后出现 `no PARTNAME=denial partition found; console-only`，视为未通过）
   - `PLK110 slot-switch recovery (kernel ...)`、`current slot: b (...; GPT active boot_b)`、`target slot: a (toggle)`
   - `target boot_a: size=100663296 ANDROID! v4 ...`、`target init_boot_a: size=8388608 ANDROID! v4 ...`
   - `plan:` 每对分区槽位字节与 GUID 交换、`sda: 1 pairs updated ...`、`sde: 39 pairs updated ...`
   - **必须出现** `UFS boot_lun_enabled before (sysfs): 2`、
     `UFS BSG READ_ATTR boot_lun_enabled before: 2`、
     `UFS boot LUN preflight OK: current=2 (slot b), target mapping known` 与
     `plan: UFS boot_lun_enabled 2 (slot b) -> 1 (slot a)`，且**没有任何** BLU 相关的
     `WARNING: UFS boot_lun_enabled` 或 `unavailable or invalid` 行
   - `backup: /slot-backup (... files, manifest crc32=0x...)`
   - `dry-run: no GPT/UFS writes performed; no reboot`
   - `RESULT: DRY-RUN OK before=b target=a; planned 40 pairs on 2 disk(s); backup verified; no writes`
   - `Stopped without switching; power-button reboot returns the current slot.`
   注意：dry-run 镜像同样运行只读 `preflight_boot_lun`（不写 BLU）；若 BLU 非法/不可读/与当前槽
   不符或 BSG 不可用/`READ_ATTR` 失败，则输出 `ERROR: UFS boot LUN preflight failed; dry-run
   validation failed (no GPT/UFS writes)` 与 `RESULT: DRY-RUN VALIDATION FAILED before=b target=a;
   UFS boot LUN preflight failed; planned 40 pairs on 2 disk(s); backup verified; no writes` 后停机，
   仍为零 GPT/UFS 写入且不重启。上述 BLU 预期行缺失、出现 BLU 警告或 `RESULT: DRY-RUN
   VALIDATION FAILED` 均判定 dry-run **未通过**。
4. 退出 recovery（长按电源键重启或 fastboot reboot），确认状态**完全未变**：
   ```sh
   fastboot getvar current-slot          # 仍为 b
   su -c 'cat /sys/devices/platform/soc/1d84000.ufshc/attributes/boot_lun_enabled'   # 仍为 0x00000002
   ```
   若日志缺失、缺少上述 BLU 预期行、出现 `RESULT: DRY-RUN VALIDATION FAILED`、出现 BLU
   `WARNING`/`unavailable or invalid`、出现 `ERROR:`/`REFUSED`/`CRITICAL`、或
   `current-slot`/`boot_lun_enabled` 有变化，**停止测试**，保留日志与 `<outdir>` 备份，报告问题后
   再决定下一步；仅在全部通过后才进入 §4.3。

### 4.3 第二步：写启用镜像测试（仅在 dry-run 全部通过后）

镜像：`recovery-slot-switch-write.img`，完整 **104,857,600 字节（100 MiB）**，带 `AVBf` footer 与
NONE vbmeta（`partition_name=recovery`、固定 salt）。SHA-256：`6356f8641da1097c7535a1307adc9eb3c847fc38c7646a3e23e8a63e859b455c`
（来自 M100 LZ4 legacy ramdisk 重建，与 `releases/SHA256SUMS` 一致）。
仅在 §4.2 的日志（含 BLU 预期行与无 BLU 警告）及零变更验证全部通过后才允许刷入：

```sh
stat -c %s recovery-slot-switch-write.img   # 应为 104857600
sha256sum recovery-slot-switch-write.img    # 应为 6356f864…9b455c，并与 releases/SHA256SUMS 一致
fastboot flash recovery_b recovery-slot-switch-write.img   # 刷入完整 100MiB 镜像
fastboot getvar current-slot                # 应为 b
```

1. 从活动槽 B 进入 recovery；预期持久日志（与屏幕/kmsg 同步）：
   - `image mode: WRITE-ENABLED`
   - 当前槽/目标槽、目标分区校验、`plan:` 与 CRC 变化、`backup: /slot-backup ...`
   - `UFS boot_lun_enabled before (sysfs): 2`、`UFS boot LUN preflight OK: current=2 (slot b), target mapping known`
   - 倒计时 5 秒（`Switching active slot b -> a in 5 s (auto)` …，可用 `slotswitcher.delay=` 调整）
   - `GPT write verified on 2 disk(s)`、`disk active slot verified: before=b after=a ...`
   - `UFS boot LUN set to 1 (slot a)`、`UFS boot_lun_enabled readback: 1`（或 sysfs/BSG 回读）
   - `consistency final: GPT active=a, UFS boot_lun_enabled=1 (slot a) OK`
   - `slot switch verified: b -> a`、`RESULT: OK before=b after=a; active slot switched; rebooting`
2. 设备自动重启进入活动槽 A（Android/CrDroid，使用 `boot_a` 内核），确认正常开机；
   进入系统/fastboot 后核对 `current-slot=a`、`boot_lun_enabled=0x00000001`。
3. 若未按预期重启或黑屏：先读取持久日志判断停在哪个阶段；不要反复强制重启或重复刷写。
   若日志出现 `CRITICAL` 表示 GPT/BLU 状态不确定，应保持停机状态并按 §4.4 用已知备份恢复。
4. 若需要从 A 再切回 B：`recovery_a` 未被修改（保持 TWRP/stock），用现有 TWRP 的 Set Boot Slot
   或 fastboot `--set-active=b` 即可；本镜像只在 `recovery_b` 作为 B→A 恢复入口使用。

### 4.4 回滚

1. **恢复 recovery_b 原始镜像**（首选，验证 SHA-256 与完整 100MiB 大小后）：
   ```sh
   stat -c %s <outdir>/recovery_b-stock.img   # 应为 104857600（完整 recovery 分区）
   sha256sum <outdir>/recovery_b-stock.img
   fastboot flash recovery_b <outdir>/recovery_b-stock.img
   ```
   `recovery_a` 全程未改动（仍为 TWRP/stock），不需要也不应该重刷。
2. **活动槽回滚**：若切槽后停在错误槽且需要立刻回到原槽：
   - 已真机验证有效的方式：`fastboot set-active=a`（M70 事故后即用此命令回到槽 A 并正常启动 Android）；
     或现有 TWRP 的 Set Boot Slot。切换后 `fastboot getvar current-slot` 复核。
   - 同时检查 `boot_lun_enabled` 与活动槽对应关系（A=1/B=2）；若不一致，先读取 `/var/log/slot-switcher.log`
     确认工具是否已进入 `CRITICAL` 停机路径，再决定使用 bootloader/TWRP 重新设置活动槽或 EDL 恢复。
   - 若需要恢复原始 GPT 元数据：用 §4.1 备份的 `<outdir>/<dev>-head.bin` /
     `<dev>-tail.bin` 通过已有 EDL/`phone-edl`/9008 流程按原偏移写回（head 写磁盘偏移 0，
     tail 写偏移 `(total/8 - 8) * 4096` 字节；具体偏移/CRC 已记录在 `<outdir>/SHA256SUMS` 与
     GPT 头中；不要在无备份/无验证情况下操作）。也可在 EDL 中读取/比对原始 `misc.img`。
   - 本工具运行时备份 `/slot-backup/` 仅在当前 recovery 生命周期内有效，不能作为重启后的唯一底稿；
     持久日志 `/var/log/slot-switcher.log` 保留在 SSD 上可供事后分析。
3. 分区数据（`boot_a/b`、`init_boot_a/b`、`recovery_a`、`userdata`、`persist`）未被本工具修改，
   无需恢复；若曾用其他工具改动过，按原有备份恢复。

### 4.5 风险与注意事项

- **dry-run 优先是硬性门槛**：未通过 §4.2 的 dry-run 真机验证前，不得刷入/运行 write-enabled 镜像，
  也不得再使用 M70 的 `recovery-slot-switch.img`。
- **100 MiB AVBf/NONE vbmeta（无签名）+ LZ4 legacy ramdisk**：M100 镜像 header 为 v4 `kernel_size=0`，
  完整 104,857,600 字节，ramdisk 为 LZ4 legacy（first4 `02214c18`，与 vendor_boot 的
  `vendor_ramdisk00` 拼接后可由内核 `unlz4` 连续解包），末尾带 `AVBf` footer 与 NONE vbmeta
  （`partition_name=recovery`、固定 salt），与 stock/TWRP/boot 的 footer 约定一致；但 algorithm
  NONE 无签名/公钥，仍必须保持 bootloader 解锁且 B 槽 vbmeta `flags=3`（关闭校验），与
  TWRP/Denial 流程一致。M70 旧镜像（323,584 字节、无 AVB footer）疑似因此被 bootloader 拒绝，
  且 M70/M76/M82 的 gzip ramdisk 已确认为黑屏根因（§0.5），均不得再使用。
- **持久日志依赖外置 SSD `denial` 分区**：测试前确认 SSD 已插入且 `PARTNAME=denial` 可被内核枚举；
  M100（`/init` 与 M82 相同）启动时先强制 USB role 为 host 并默认等待最多 10 秒
  （`slotswitcher.logwait` 可调）；SSD 缺失或未枚举时日志降级 console-only，但早期日志同时写
  `/dev/kmsg` 与最佳努力 `/dev/pmsg0`，且 SSD 打开前的日志缓存会在打开后补写；仍无任何痕迹时
  按 §0.4/§0.5 判断 `/init` 是否执行及 ramdisk 解包是否成功。
- **GPT+UFS 一致性**：任何 GPT/BLU 写入、回读或回滚验证失败都会停机不重启（`CRITICAL`），
  不会再在状态不确定时自动重启；遇到该状态请保留现场并读取日志。
- **屏幕可能黑屏**：Denial 内核配置 `# CONFIG_FRAMEBUFFER_CONSOLE is not set`，且面板驱动未初始化时
  `/dev/fb0` 可能不可用；本工具已做最佳努力 fbdev 文本渲染，但切槽正确性不依赖显示/触控，
  排障以持久日志为准。
- **循环保护限制**：未向 `misc` 或无关分区写持久标记；若反复按键进入同一 recovery 且目标槽有效，
  每次进入会切一次。目标槽被标 unbootable、启动槽与 GPT 不一致、BLU 与当前槽不一致、
  或目标镜像/大小/头非法时均拒绝且停机。
- 真机测试前请不要同时刷 `recovery_a`，不要在未确认 vbmeta 状态时测试；完成后记录
  `current-slot`、`boot_lun_enabled`、持久日志内容与回滚结果。

## 5. 后续

- [x] M71 核心修复已合并到主分支（tip `ac1d084`）；dry-run/write 镜像与文档持续同步。
- [x] M76 已合并到主分支（tip `818aa96` / 分支提交 `3bc2268`）：两个镜像重建为完整 100 MiB、
      带 `AVBf` footer + NONE vbmeta（`partition_name=recovery`、固定 salt）；`persist_init()` 强制
      USB role host 并默认等待 `PARTNAME=denial` 最多 10 秒。
- [x] M82（分支 `feat/slot-switcher-recovery-early-logging-dia`）：排查 M76 真机仍黑屏且无 SSD 日志
      的原因（§0.4，离线内核 IKCONFIG 证据 + 启动日志时序分析）；加入 mount 前 `/init` 早期入口
      标记、静态 `/dev/console`/`/dev/kmsg`/`/dev/null`、阶段/挂载/fb/USB 日志、`/dev/pmsg0` pstore
      日志与 SSD 打开前日志缓存补写；重建两个镜像（musl 静态 PIE `/init`）并更新 `releases/SHA256SUMS`
      为 `dbf52465…ec2c27`（dry-run）/`2d63d1a4…0f5041`（write）；离线测试（20 用例 host+arm64、
      incident 套件、真实 GPT 回放、两镜像 AVB/头/静态校验及确定性）全部通过。
- [x] M99（分支 `feat/survey-custom-recovery-slot-switcher-boo`）只读调查确认 M70/M76/M82 黑屏且无日志
      的根因：vendor_boot 的 LZ4 legacy vendor ramdisk 在前，旧镜像 gzip ramdisk 在后，内核按首流
      选择 `unlz4` 后在 gzip magic 处 `Decoding failed`，没有 `/init`。
- [x] M100（分支 `feat/fix-slot-switcher-recovery-ramdisk-to-lz`）：`build.sh` 改为确定性 newc cpio +
      `lz4 -q -l -12 --favor-decSpeed` LZ4 legacy（first4 `02214c18`）并加入 `lz4` 依赖检查；
      `verify_image`、`run_tests.py`、`incident_failure_tests.py` 改用 LZ4 legacy 校验/`lz4 -dc`，
      新增 vendor LZ4 legacy 拼接与 gzip 第二段失败回归测试；重建两镜像并更新 `releases/SHA256SUMS`
      为 `52efa563…99fad4`（dry-run，ramdisk 66,656 B / raw 73,728 B）/ `6356f864…9b455c`（write，
      ramdisk 71,308 B / raw 77,824 B）；两次独立干净构建逐字节一致，`/init` 与 M82 逐字节相同；
      `build.sh --test` 与 `incident_failure_tests.py` 全部通过（详见 §0.5）。
- [ ] 评审/合并 M100 后，按 §4.2 用新 dry-run 镜像（`52efa563…99fad4`）在真机 `recovery_b` 测试：
      先读 pstore（`/sys/fs/pstore/pmsg-ramoops-*`/`console-ramoops-*`）确认是否出现
      `=== /init early entry` 与最后 `stage:`；再读 SSD `/var/log/slot-switcher.log`（应含早期缓存行）并确认
      `current-slot`/`boot_lun_enabled` 未变化。
- [ ] 若 M100 真机仍无任何 `/init` 痕迹：按 §0.4/§0.5 检查实际启动分区/内核、vbmeta flags、串口/ABL
      与 ramdisk 拼接（vendor_ramdisk00 + recovery ramdisk），确认 `recovery_b` ramdisk 与 `boot_b`
      Denial 内核组合及无签名 AVBf/NONE vbmeta 是否被接受。
- [ ] 仅当 dry-run 通过后，按 §4.3 执行 write-enabled 镜像测试，记录 GPT/UFS 回读、启动结果与回滚情况。
- [ ] 真机若显示可用，可检查 fbdev 文本渲染效果；不可用也可接受（不影响切槽）。
- [ ] 若后续需要跨重启防重复切换的持久闭锁，可在评审后选择专门的持久存储方案（当前有意不写无关分区）。
- [ ] 若真机发现 bootloader 对 recovery 的 AVB 校验策略与 TWRP 不同，再评估是否需要关闭 vbmeta 或使用
  匹配密钥签名（M100 镜像当前为 AVBf/NONE vbmeta、无签名版本）。
