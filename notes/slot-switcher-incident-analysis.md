# PLK110 slot-switcher 真机故障只读分析（M70 recovery_b）

日期：2026-12-28（2026-12-29 补历史快照说明）

> **历史快照（2026-12-29 标注）**：本文是 M70 事故的只读分析，文中根因假设保留余量。M76 已把镜像重建为 100 MiB + `AVBf`/NONE vbmeta，但 M76 dry-run 真机仍黑屏且无 SSD 日志；M82 据此为 `/init` 增加极早期 console/kmsg/pmsg 与 SSD 日志并重建镜像。当前镜像、哈希、安全边界与测试步骤以 [`slot-switcher.md`](slot-switcher.md)（M82 状态）为准。

范围与边界：本文件只做**只读分析**（代码审阅、内核源码核对、真机只读检查），未写入任何块设备、
未刷写任何分区、未改动 `src/`、`tests/` 或其他笔记。分析对象为 M70 的 `slot-switcher` 恢复镜像
（`recovery-slot-switch.img`，SHA-256 前缀 `bf5fb7b6…`）以及并行 M71 分支的已有改动方向。

用户真机现象（原文）：**“从 b 槽位进 rec 之后黑一下之后开机卡第一屏。走 fastboot 切 a 槽位正常进安卓。”**
当前设备状态：活动槽 A，Android 可正常启动，UFS `boot_lun_enabled` 只读 sysfs 为 `0x00000001`。
M70 镜像在 Denial 内核下运行，日志仅到 console/tty/kmsg/最佳努力 fb0，**无任何持久日志**。

---

## 0. 结论摘要

### 0.1 已确认（代码/内核/真机只读证据）

1. **M70 的 UFS SG_IO 成功判定过弱，存在“写入未生效却被判成功”的确定路径**：
   PLK110 内核 `ufshcd_issue_devman_upiu_cmd()` 明确忽略 `ufshcd_issue_dev_cmd()` 返回值，且发送前把响应缓冲区
   清零；若查询命令超时/失败，上层 `ufs_bsg_request()` 仍可能返回 `result=0`，复制出的响应头是全零：
   `transaction_code=0`、`response=0`、`status=0`。M70 只检查 `rsp.result==0` 和响应头第 6 字节
   `response==0`，**没有校验 `transaction_code` 应为 `0x36`（QUERY_RSP），也没有校验 `status`（第 7 字节）
   和 `response_len`**，因此会把“全零超时缓冲”当成成功。更严重的是，M70 的 sysfs 回读被当作可选：
   当 `boot_lun_enabled` 读取/解析失败时它直接打印 “sysfs readback unavailable; SG_IO accepted” 并返回成功。
2. **M70 的 `fail:` 路径以及回滚验证成功的 `restore_fail:` 路径会调用 `do_reboot()` 重启“旧槽”**；
   而 `restore_fail:` 在 GPT 恢复失败或 UFS BLU 状态不确定（`lun_uncertain`）时会调用 `halt_forever()`
   不重启。如果当时旧槽是 B，这些自动重启路径会进入 B 槽正常启动流程；B 槽的 `boot_b` 是 Denial
   Linux 内核（`kernel_size=53,565,952`），`init_boot_b` 是 Denial 的 LZ4 initramfs
   （busybox/dropbear/newroot），**不是 Android 启动槽**，因此这些路径无法让设备回到 Android
   （黑屏/卡首屏的视觉结果属于假设，见 §3）。用户用 fastboot 切 A 后才恢复 Android。
3. **GPT 活动槽与 UFS `BOOT_LU_EN` 必须同时指向同一槽**：UFS 早期链 xbl/xbl_config 等位于独立 LUN
   （实测 sdb 为 A 链、sdc 为 B 链），由 `BOOT_LU_EN`（A=1、B=2）选择；`abl`/`boot`/`init_boot`/
   `vbmeta`/`recovery` 等位于 sde/sda 的 GPT，由 GPT 槽位元数据选择。M70 先写 GPT 并回读验证，最后才写
   UFS BLU；若 BLU 写入/回读被误判成功或写后掉电，就会留下“GPT=A、BLU=B”或反向的不一致状态。
   这种不一致发生在显示/内核初始化之前，单靠 M70 的日志（已丢失）无法观察，可能表现为卡首屏/开机 logo
   （视觉结果属假设，见 §3）；fastboot `set-active a` 会同时修正 GPT 与 UFS 启动 LUN，因此能把设备救回。
4. **M70 没有持久化日志，无法事后证明走了哪条分支**：日志只写 `/dev/console`、tty0/1、ttyMSM0、
   ttyS0、ttyGS0、`/dev/kmsg` 和最佳努力 `/dev/fb0`。Denial 内核关闭了 framebuffer console，面板驱动
   未初始化时 `/dev/fb0` 也可能不存在；`/dev/kmsg` 在 RAM 中，重启后丢失；M70 运行时备份
   `/slot-backup` 位于 initramfs 的 RAM rootfs，重启后同样丢失。真机当前 pstore 为空、无 `/proc/last_kmsg`。
5. **真机只读核查确认的当前事实**：
   - 活动槽 A：`/proc/bootconfig` 为 `androidboot.slot_suffix = "_a"`，`/proc/cmdline` 含
     `androidboot.slot_suffix=_a`，`getprop ro.boot.slot_suffix` 为 `_a`。
   - `/sys/devices/platform/soc/1d84000.ufshc/attributes/boot_lun_enabled` 权限 `0444`（只读），
     当前值 `0x00000001`。`/sys/class/bsg/ufs-bsg0/dev` 为 `241:3`，Android 下存在 `/dev/ufs-bsg0`
     （`/dev/bsg` 目录由 initramfs 的 devtmpfs 创建）。
   - `recovery_b` 仍保留 M70 镜像：其 boot 头与前 323,584 字节与仓库内已提交的
     `recovery-slot-switch.img` **逐字节一致**，剩余为 0；`kernel_size=0`、`ramdisk_size=315,981`。
     `recovery_a` 为 TWRP/stock（ramdisk 96,559,178）。
   - `boot_a` 为 Android v4 内核镜像（`kernel_size=43,117,056`，ramdisk=0）；`boot_b` 为 Denial v4
     内核镜像（`kernel_size=53,565,952`，ramdisk=0）；`init_boot_a` 为 Android init_boot，
     `init_boot_b` 为 Denial initramfs（LZ4 cpio，含 `init`、busybox、dropbear、newroot）。
   - 当前 GPT 槽位属性：`boot_a=0x7f`（pri3、active、tries7、successful），`boot_b=0x32`
     （pri2、inactive、tries6、未标成功）；`recovery_a=0x7f`、`recovery_b=0x3b`。
     sda/sde 主/备 GPT 条目数组逐字节一致，主/备头 CRC 与条目 CRC 均自校验通过。
   - `misc` 的 SHA-256 与既有只读基线相同（未被修改）；`pstore` 为空。
6. **真机当前 GPT 与仓库夹具元数据存在只读漂移**：逐项比对 `tests/plk110_gpt_metadata.json` 后，
   当前有 **8 对分区**的类型 GUID 互换：
   - `sda`：`vbmeta_system`、`vbmeta_vendor`；
   - `sdd`：`engineering_cdt`（fixture a=21a0c19c-…、b=b4184eda-…，设备当前相反；槽位字节仍 0x4/0x0）；
   - `sde`：`splash`、`oplus_sec`、`oplus_storagefw`、`pvmfw_signed`、`qtvm_dtbo`。
   其中 40 对 HAL 对中有 **2 对**（`vbmeta_system`、`splash`），14 对非 HAL 对中有 **6 对**
   （`vbmeta_vendor`、`engineering_cdt`、`oplus_sec`、`oplus_storagefw`、`pvmfw_signed`、`qtvm_dtbo`）；
   其余已命名分区的类型 GUID 和槽位字节均与夹具相同；
   另外 `boot_b` 槽位字节从 `0x2a` 变为 `0x32`（priority 仍为 2，tries 5→6）。
   这与“M70 完整执行一次 40 对 HAL 风格类型 GUID 互换 + 目标槽写 `0x3f`”的预期**不一致**：
   若 M70 完整写完 40 对，所有 A/B 类型 GUID 不同（或槽位字节不同）的 HAL 对都应变化。
   可能的解释（待验证，见 §3）：M70 实际上未执行到 GPT 写入/提前失败；或 fastboot/ABL 自身的槽位切换
   与 Android HAL 的 40 对类型 GUID 互换方式不同，后来又发生了部分重写；或此前已有未记录的槽位操作。
   **在重新测试前必须重新采集完整 GPT 基线并澄清此差异。**

### 0.2 未能确认（无日志，属于假设）

- 无法确认 M70 `/init` 是否真正执行到了 GPT 写入、BLU 写入的哪一步。
- 无法区分故障是“M70 成功切 GPT 但 BLU 未生效导致不一致”、“M70 拒绝/回滚后自动重启 B”、
  还是“GPT+BLU 一致但 bootloader 拒绝 M70 的槽位元数据格式”。三种路径都能被
  `fastboot set-active a` 恢复正常，且都会表现为黑屏/卡首屏。
- 需先用 dry-run 镜像和持久日志在真机验证 `/init` 启动、槽位/BLU 识别与零写入，再讨论写槽镜像。

---

## 1. M70 代码执行路径与关键缺陷（只读审阅）

以下路径均相对 `Project/PLK110-denial/slot-switcher/src/slot-switch.c`。

### 1.1 正常路径

1. `mount_pseudo_filesystems()`（约 1878 行）挂载 proc/sysfs/devtmpfs；`log_open_files()` 打开
   console/tty/kmsg；`/dev/fb0` 存在时尝试 framebuffer 文本渲染（约 288–350 行）。
   fb 不可用时静默跳过，屏幕无输出。
2. `scan_disks()`（约 879 行）枚举 `/dev/sd[a-z]`，以只读 fd 加载 GPT；要求保护性 MBR、`EFI PART`、
   主/备头 CRC、条目 CRC、主备条目逐字节一致；任何异常拒绝。
3. `gpt_active_slot()` 从 `boot_a/boot_b` 的槽位字节 bit2（`0x04`）推断活动槽；
   `detect_booted_slot()` 读取 `/proc/bootconfig` 与 `/proc/cmdline` 的 `androidboot.slot_suffix`，
   不一致或与 GPT 不一致则拒绝。
4. 目标槽默认取反（`toggle`），校验 `boot_<target>`（大小 100,663,296、`ANDROID!` v4、kernel_size>0）
   与 `init_boot_<target>`（大小 8,388,608、kernel_size=0、ramdisk_size>0），目标 `unbootable` 位默认拒绝。
5. `build_switch_plan()`（约 1178 行）遍历 HAL 的 84 个前缀（UFS 排除 8 个 xbl 早期链前缀），要求每个
   A/B 对同盘、恰好一个 active 且 active 槽 == 当前运行槽。修改规则：
   - 目标槽成员：类型 GUID = 当前活动成员的类型 GUID，槽位字节固定写 `0x3f`；
   - 另一成员：类型 GUID = 当前非活动成员的类型 GUID，槽位字节 `&= ~0x04`（仅清 active）；
   - 主/备条目数组都改，重算条目 CRC 与头 CRC。
   实际设备涉及 40 对（sda 1 对 + sde 39 对）。
6. `g_dry_run` 时在 M70 中直接退出（甚至早于 backup）；否则 `backup_slot_metadata()` 在
   initramfs RAM rootfs 创建 `/slot-backup/`（各盘 GPT head/tail、`misc.bin`、`manifest.txt`）。
7. 5 秒倒计时后，对需要修改的盘重新以 `O_RDWR` 打开；`disk_write_new()` 每盘顺序：
   备份条目数组 → 备份头 → `fsync` → 主条目数组 → 主头 → `fsync`；
   随后 `disk_verify_new()` 逐字节回读比对，再 `verify_active_slot_on_disk()` 确认活动槽变为目标。
8. 读取 `boot_lun_enabled` sysfs 仅用于打印 `before`（**没有与当前槽做一致性校验**）；
   `set_boot_lun(target_lun)` 通过 BSG `SG_IO` 发送 UFS Query WRITE_ATTR（IDN 0x00，值 A=1/B=2），
   成功后再读 sysfs 回读；最后打印 `RESULT: OK` 并 `sync()` + `reboot(RB_AUTOBOOT)`。

### 1.2 失败与回滚路径中的问题（已确认代码行为）

- **`fail:`（约 2184 行）**：任何校验/备份失败都会调用 `do_reboot()` 重启旧槽。
  若旧槽是 B，就会进入 B 槽正常启动（Denial 内核 + Denial initramfs，不是 Android），
  直接造成“无法回 Android、卡首屏/黑屏”，用户只能 fastboot 切 A。
- **`restore_fail:`（约 2168 行）**：写后回读/GPT 活动槽复核/BLU 写入失败时：
  1. 若 BLU 写入失败，先尝试 `set_boot_lun(current_lun)` 恢复旧值；
  2. 恢复失败置 `lun_uncertain=true`；
  3. `restore_all_disks()` 从内存快照恢复原始 GPT 并回读；
  4. 若 GPT 恢复失败或 `lun_uncertain` 为真则 `halt_forever()` 不重启；
  5. 否则**再次 `do_reboot()` 重启旧槽**（同样回到非 Android 的 B）。
- **BLU 写入成功判定存在两个独立漏洞**：
  - `ufs_query_write_attr()`（1714–1769 行）只检查 `io.info/driver_status/transport_status/device_status`、
    `rsp.result==0` 和响应头 `rh[6]==0`；见 §2 的内核行为分析，超时/失败全零响应可误判成功。
  - `set_boot_lun()`（1832–1874 行）在 `read_boot_lun_sysfs()` 失败（路径找不到、读失败、解析失败）时
    直接打印 “sysfs readback unavailable; SG_IO accepted” 并返回成功，没有 BSG READ_ATTR 独立回读。
- **写前没有 BLU 预检**：如果进入程序时 GPT 活动槽与 BLU 已不一致，M70 不会阻止写 GPT；
  它只在写完 GPT 后打印 BLU before，并不比较 `lun_before` 与 `current_lun`。
- **回读校验经过块设备页缓存**：`pwrite()` 写入块设备页缓存后 `fsync()`，随后 `pread()` 很可能直接命中
  同一页缓存；能证明内核接受了写入并刷盘成功，但不是严格意义上的介质回读（未 `O_DIRECT`/未丢弃缓存）。
- **磁盘扫描范围过宽**：`scan_disks()` 照单全收 `/dev/sd[a-z]`；在 Denial initramfs 中若外置
  USB SSD（`PARTNAME=denial`）比 UFS LUN 更早或另行枚举为 `sdX`，会被一起扫描/备份；
  若其分区表不是合法 GPT，可能导致整个流程在 `fail:` 拒绝并重启 B。未按 UFS host 路径过滤。
- **默认 toggle 对 B 槽尤其危险**：当前设备的 B 槽 `boot_b`/`init_boot_b` 是 Denial 而非 Android；
  若误在 A 槽启动 M70 recovery，它会按默认 toggle 计划切到 B，之后 Android 无法启动。
- **测试完全未覆盖真实 SG_IO/BSG 路径**：`tests/run_tests.py` 始终传 `--boot-lun-file <file>`，
  `ufs_query_write_attr()`、`try_open_bsg()`、真实 sysfs 回读与失败分支在离线测试中从未执行。

---

## 2. UFS `boot_lun_enabled` 与 SG_IO 语义核对（内核源码 + 设备只读）

### 2.1 sysfs 属性语义（已确认）

内核源码（同版本线 `drivers/ufs/core/ufs-sysfs.c`）：

- `boot_lun_enabled` 由 `UFS_ATTRIBUTE(boot_lun_enabled, _BOOT_LU_EN)` 生成，文件是 `DEVICE_ATTR_RO`，
  **只读**，真机权限也是 `0444`；不能用 `echo`/write 修改。
- `show` 实现每次调用 `ufshcd_query_attr(READ_ATTR, QUERY_ATTR_IDN_BOOT_LU_EN, index=0, ...)`，
  即向 UFS 设备发真实 Query READ_ATTR，然后以 `"0x%08X\n"` 输出。因此读它是**实时设备值**，
  是可用的回读来源；真机实测值 `0x00000001` 与活动槽 A（A=1）一致。
- 写必须经 UFS BSG Query WRITE_ATTR（`QUERY_ATTR_IDN_BOOT_LU_EN=0x00`，A=1、B=2）。
  M70 用 `strtoul(buf, &end, 0)` 解析 `"0x00000001\n"`，在这个输出格式下能得到 1，但未校验尾部杂字符、
  负值/溢出，也未区分“属性不存在”和“存在但读/解析失败”。

### 2.2 M70 请求构造（已确认正确、但响应校验不足）

UAPI 头 `include/uapi/scsi/scsi_bsg_ufs.h` 的 `utp_upiu_header` 字节布局：
byte0 = transaction_code，byte1 = flags，byte2 = LUN，byte3 = task_tag，
byte4 = iid/command_set_type，byte5 = query_function，byte6 = response，byte7 = status。

M70 构造（1714–1744 行）：
- `header.dword_0 = htobe32(0x16 << 24)`：在 LE 内存中 byte0=0x16（UPIU_TRANSACTION_QUERY_REQ）；
- `header.dword_1 = htobe32(0x81 << 16)`：byte5=0x81（STANDARD WRITE，正确）；
- `qr.opcode=0x04 (WRITE_ATTR)`、`qr.idn=0x00 (BOOT_LU_EN)`、`qr.value=htobe32(1/2)`；
- `sg_io_v4`: `guard='Q'`、`protocol=BSG_PROTOCOL_SCSI`、`subprotocol=BSG_SUB_PROTOCOL_SCSI_TRANSPORT`、
  request/response 指针与长度、timeout=10000ms。
这些字段与内核 `drivers/ufs/core/ufs_bsg.c` 的 `ufs_bsg_request()`、`block/bsg-lib.c` 的
`bsg_transport_sg_io_fn()` 要求一致。注意 `bsg_transport_sg_io_fn()` 要求 `capable(CAP_SYS_RAWIO)`，
作为 initramfs PID1 root 应当具备；真机 preflight 仍应实测 BSG 节点打开与 READ_ATTR。

**关键内核行为（已确认，来自同版本线源码）**：

1. `ufs_bsg_request()` 调用 `ufshcd_exec_raw_upiu_cmd()`，成功后设置
   `bsg_reply->result = ret`（ret 为 0）、`job->reply_len = sizeof(struct ufs_bsg_reply)`，
   再 `bsg_job_done(job, ret, ...)`。
2. `ufshcd_issue_devman_upiu_cmd()` 在发送前 `memset(lrbp->ucd_rsp_ptr, 0, sizeof(...))`，
   随后**注释明确说明忽略 `ufshcd_issue_dev_cmd()` 的返回值**，然后把可能仍为全零的响应缓冲区复制回来；
   函数自身的 `err` 仍为 0，除非读描述符长度错误。因此 UFS 查询超时/命令失败时：
   - `ioctl(SG_IO)` 可能返回 0；
   - `sg_io_v4` 各 status 字段可能全为 0；
   - `rsp.result` 为 0，`rsp.upiu_rsp.header` 全零（byte6 response=0）；
   - 只有正常的 Query Response 才应满足 `transaction_code=0x36 (UPIU_TRANSACTION_QUERY_RSP)`、
     `response=0`、`status=0`。
3. M70 检查了 `rsp.result` 和 `io.*` status，但**没有检查 `rh[0]==0x36`、`rh[7]`、`io.response_len`**，
   所以全零响应会漏过。M71 并行分支补了 `rh[7]!=0`，但仍建议补 `rh[0]==0x36` 与长度校验，
   否则仍不能区分“全零超时缓冲”和成功。
4. M70 没有实现 BSG READ_ATTR（opcode `0x3`，func `0x01`，读回 `be32toh(qr.value)`）；
   仅靠可选 sysfs 回读。BLU 回读统一规则（与 M71 `preflight_boot_lun`/`set_boot_lun` 一致）：
   - 真实设备路径下 BSG 节点必须可打开，BSG WRITE_ATTR/READ_ATTR 必须通过严格响应校验；
   - 预检时 BSG READ_ATTR 必须成功取得当前值；sysfs 属性路径存在时必须可读、值合法且等于运行槽对应值，
     两者都可用时必须一致；仅 sysfs 路径缺失不单独判失败；
   - 写后至少一个独立回读源（BSG READ_ATTR 或 sysfs）必须可用且所有可用源均等于目标值；
     sysfs 路径存在但不可读/非法/不匹配即失败；
   - 不能以 SG_IO 成功为由跳过回读，也不能像 M70 那样以 sysfs 不可用为由接受未验证的 SG_IO。

---

## 3. 故障模式与“黑一下后卡第一屏”的机理

### 3.1 为什么部分/不一致状态会卡第一屏

PLK110 的启动链由两部分槽位状态共同决定：

- **UFS 启动 LUN（`BOOT_LU_EN`）**：决定 Boot ROM/XBL 早期链从哪个 LUN 加载。只读 GPT 元数据显示
  sdb 上是 `xbl_a/xbl_config_a/multiimg*/tme*` 等 A 链分区，sdc 上是 `_b` 链分区；
  HAL 之所以把 xbl 早期链排除在 40 对 GPT 互换之外，并由 UFS Query 单独设置 A=1/B=2，正是因为这个选择。
- **GPT 槽位元数据（sde/sda）**：类型 GUID + 槽位属性字节（entry offset 54，属性位 48–55）决定
  `abl/boot/init_boot/vbmeta/recovery/...` 等 40 对分区哪一侧为 active，以及 priority/tries/successful/
  unbootable。M70 的 `build_switch_plan()` 也按此交换 40 对的类型 GUID 并写目标槽字节 `0x3f`。

两者在重启时必须指向同一槽。若出现以下中间/损坏状态：

- `BOOT_LU_EN=B`（xbl/FW chain 用 B）而 GPT active=A；
- 或 `BOOT_LU_EN=A` 而 GPT active=B；
- 或 GPT 主/备副本/CRC 不一致，或某对分区 active 位与 bootloader 预期不符；

则 bootloader 在加载 xbl→abl→AVB 校验/选择目标分区阶段就可能失败；此时显示子系统/内核尚未初始化，
没有控制台输出，用户看到的就是“黑一下/卡第一屏/开机 logo 不动”。fastboot 仍可能可用
（ABL 正常进入 fastboot），`fastboot set-active a` 会同时把 GPT 活动槽与 UFS 启动 LUN 修正到 A，
因此 Android 恢复。**这就是故障现象在机理上的合理解释。**

### 3.2 候选故障模式（区分已确认行为与假设）

| # | 模式 | 性质 | 说明与证据 |
| --- | --- | --- | --- |
| F1 | M70 写 GPT=A 后，BLU 写入未实际生效但被判成功 | **假设**（代码路径已确认存在） | 内核 raw UPIU 超时/失败返回全零响应，M70 只检查 `rh[6]` 会误判成功；若 Denial 内核下 sysfs `boot_lun_enabled` 又不可用，还会走“SG_IO accepted”直接返回成功。随后 M70 重启，留下 GPT=A、BLU=B 的不一致，卡首屏；fastboot 切 A 修正。 |
| F2 | M70 校验/备份/计划失败走 `fail:`，或 BLU 失败后回滚验证成功走 `restore_fail:`，自动重启旧槽 B | **行为确认，发生时点为假设** | B 槽正常启动是 Denial 内核 + Denial initramfs，不是 Android；重启 B 无法进 Android；视觉表现（黑屏/卡首屏）以及是否因显示/init 失败停在首屏属假设；fastboot 切 A 恢复。`restore_fail:` 在 GPT 恢复失败或 `lun_uncertain` 时 `halt_forever()` 不重启。 |
| F3 | M70 写后回滚到 GPT=B，但 BLU 状态不确定/仍为 A，`halt_forever()` 后用户长按重启 | **假设** | `restore_fail:` 先尝试把 BLU 写回旧值，失败才 `lun_uncertain`；若“恢复成功”但随后系统掉电/被用户断电，仍可能不一致。用户强制重启后 bootloader 卡首屏。 |
| F4 | M70 检测到 bootconfig/cmdline 槽位与 GPT 不一致（例如 B 槽启动时 bootconfig 仍为 `_a`），拒绝后自动重启 B | **行为确认，输入状态为假设** | 需要 dry-run 日志确认 Denial 环境下 `/proc/bootconfig`/`/proc/cmdline` 的 `slot_suffix`。 |
| F5 | M70 `/init` 未真正运行或提前崩溃/内核 panic | **假设** | 镜像头与 TWRP/stock 一样为 v4 `kernel_size=0`，依赖 bootloader 将 `boot_b` 内核与 `recovery_b` ramdisk 组合；build 产物合法，但 Denial 内核 initramfs/`/init` 执行、`CONFIG_RD_GZIP`/`CONFIG_BLK_DEV_INITRD`、panel/fb 均无现场日志。需 dry-run 持久日志确认。 |
| F6 | M70 写入的 40 对类型 GUID 元数据与 bootloader/fastboot 期望的槽位约定不一致，即使 GPT+BLU 都指向 A 仍被 bootloader 拒绝 | **假设** | 当前 GPT 相对夹具只有 8 对类型 GUID 互换（40 对 HAL 对中 2 对、14 对非 HAL 对中 6 对，含 sdd 的 `engineering_cdt`），其余已命名分区基本未按完整切换变化；说明设备上实际产生漂移的原语（fastboot/ABL/其他工具）与 M70 假设的“40 对 HAL 交换”可能不同。需要逐次只读快照 fastboot 切槽前后的 GPT 元数据来澄清。 |
| F7 | 当前设备 `boot_b` 槽位字节从 `0x2a` 变 `0x32` 说明 bootloader 启动尝试会改 GPT 元数据 | **已确认事实，含义待确认** | priority 不变（2），tries 5→6；可能是 bootloader/ABL 对 B 槽启动尝试的更新、或其他槽位工具遗留。需在 dry-run 测试前后对比 GPT 基线，避免把 bootloader 自身修改误判为工具写入。 |

结论：**日志缺失决定无法从现有证据唯一锁定 F1/F2/F5/F6**；但 F1、F2 都是已确认存在的严重缺陷，
且与现象及 fastboot 恢复方式高度吻合，必须在任何再次真机写入前修复。优先用 dry-run + 持久日志区分。

---

## 4. 安全顺序、原子性与重启前不变量

GPT（两个副本 + 两个 CRC）与 UFS `BOOT_LU_EN` 是两个独立存储对象，**不存在跨两者的真原子提交**；
我们只能做到：写前零写入预检、最小化中间窗口、失败时双向核对/回滚、任何不确定状态绝不重启。

### 4.1 推荐执行顺序

1. **零写入只读预检（Preflight，全部通过才继续）**
   - 判定运行槽：`bootconfig` 与 `cmdline`（若提供）必须一致；与 GPT 活动槽一致；
   - 唯一 `boot_a/boot_b` 且同盘；所有 HAL 对同盘且恰好一个 active == 运行槽；
   - 主/备 GPT 头与条目 CRC 正确且条目数组逐字节一致；
   - 目标槽关键分区校验：`boot`、`init_boot` 的大小/魔数/版本/边界；额外校验
     `vbmeta`、`vendor_boot`、`dtbo`、`recovery` 等目标槽存在且头部合理（至少警告）；
     **如果目标槽的 `boot` 是非 Android（如 B 槽 Denial 内核）且目标不是显式指定，必须拒绝**；
   - UFS BLU 预检：BSG 节点必须可打开且 READ_ATTR 成功取得当前 BLU（严格响应校验）；sysfs 属性路径
     存在时必须可读、值合法且等于运行槽对应值（A=1/B=2），两者都可用时必须一致；解析接受
     `0x%08X`/十进制、仅允许尾部空白；BSG READ_ATTR 失败、sysfs 存在但不可读/非法、或值不一致 → 拒绝；
     仅 sysfs 路径缺失不单独判失败（但 BSG READ_ATTR 必须成功）；
   - （仅写启用镜像）可选更强的写通道预检：用 WRITE_ATTR 写入**当前槽同值**（幂等）并回读验证
     仍为当前槽，证明 BSG 写通道和响应处理真实可用；失败则零写入退出；
   - 持久化备份：在写任何 GPT 前，将各 UFS LUN GPT head/tail、`misc`、当前元数据/manifest
     写入重启后仍可取回的位置（外置 SSD 的专用文件，或明确告知用户须做 host 备份）并逐字节校验；
     RAM 内 `/slot-backup` 不是重启后的恢复底稿。
2. **只读计划生成与 dry-run 门控**：构建 plan 后先打印全部 40 对的变化摘要；dry-run 镜像在
   完成预检/计划/备份/日志后停止，绝不写 GPT/BLU、绝不重启。
3. **提交 GPT**：仅对修改盘 `O_RDWR` 重开；每盘顺序写备份条目→备份头→`fsync`，再主条目→主头→
   `fsync`；头部 CRC 在清零字段后重算；写后最好用 `O_DIRECT`/丢弃页缓存后重新读取验证（或至少新 fd +
   缓存失效），确认主/备头 CRC、条目 CRC、主备条目一致、无未预期条目变化。
4. **提交 UFS BLU**：GPT 验证通过后**立即**（不在中间打印长日志/刷新 fb/倒计时）发送一次
   SG_IO WRITE_ATTR 设置目标 `BOOT_LU_EN`；严格校验响应（见 §5），随后尝试 BSG READ_ATTR 与 sysfs 回读。
   统一规则：BSG 节点必须可打开且 WRITE_ATTR 严格成功；sysfs 属性路径存在时必须可读、合法且等于目标值；
   写后至少一个独立回读源（BSG READ_ATTR 或 sysfs）必须可用且所有可用源均等于目标值；两者都无有效
   回读则失败（SG_IO 写入成功本身不算回读）。写 BLU 与重启之间只做最终不变量检查和日志落盘。
5. **重启前最终不变量（全部满足才允许 `sync()` + `reboot`）**
   - GPT active == target；所有 40 对恰好一个 active、active==target；主/备头/条目 CRC 正确且一致；
   - `boot_<target>`/`init_boot_<target>`（及检查过的关键分区）仍有效；目标未标 unbootable；
   - UFS `BOOT_LU_EN` == target_lun（A=1/B=2），至少一个独立回读源确认目标且所有可用源一致；
     sysfs 属性路径存在时必须可读且等于目标值；
   - 记录 `before/after`、槽位字节、类型 GUID 摘要、BLU、备份 manifest CRC；
   - 关闭/`sync()` 持久日志与文件系统，最后才调用 `reboot(RB_AUTOBOOT)`。
6. **任何失败/拒绝/不确定路径**
   - 写前失败：不做任何写入；**不自动重启**（尤其不能重启非 Android 的 B 槽）；
     输出明确日志/屏幕提示后 `halt_forever()`（PID1 暂停），让用户选择 fastboot/重新上电。
   - 写后失败：先读实际 BLU 状态；尝试恢复 BLU=current_lun 并回读验证，同时从内存原始快照恢复 GPT
     并验证 active==current_slot；**只有两侧都验证回旧槽一致状态才可输出 REFUSED；否则输出 CRITICAL
     并不重启**。在状态不确定时绝不能让设备自动重启到可能不一致的 GPT/BLU。
   - 注意：若 GPT 已写后掉电/崩溃，跨存储无法原子回滚；因此更要从根源减少窗口（写前 BLU 预检、
     最小化 GPT 写与 BLU 写间隔、及时 fsync）。恢复底稿必须是持久化的 host/SSD 备份而不是 RAM。

### 4.2 需要固化的不变量清单

- I1：运行槽 = bootconfig = cmdline = GPT active（若存在）；缺失时回退必须留日志。
- I2：`boot_a/boot_b` 及所有 40 对：同盘、唯一、恰好一个 active、active==运行槽。
- I3：所有 GPT 副本：签名/头 CRC/条目 CRC/主备条目逐字节一致；修改只限 40 对的偏移 0–15 与 54。
- I4：目标槽启动载荷（至少 boot/init_boot，扩展 vbmeta/vendor_boot/dtbo）合法；非 Android 目标需显式确认。
- I5：进入写阶段前，BSG 可打开且 READ_ATTR 成功，sysfs 路径存在则可读合法，当前 BLU 等于 current_lun；
  BLU 写/读通道已验证；备份已持久化并校验。
- I6：BLU 写入必须得到真实 QUERY_RSP（`transaction_code=0x36`，response/status=0，长度正确），
  写后至少一个独立回读源可用且所有可用源均等于目标值；sysfs 存在则必须可读匹配；全零响应/超时/无回读源一律失败。
- I7：重启前同时验证 GPT active==target 与 BLU==target；所有可用回读源一致，任一不一致则不得重启。
- I8：失败/回滚后若无法证明 GPT 与 BLU 都回到旧槽一致状态，则 CRITICAL 停机不重启。
- I9：日志可跨重启取回；dry-run 镜像编译期写锁定；运行时备份不依赖 RAM。

---

## 5. 给核心 worker 的修复优先级

### P0（必须，直接对应本次事故风险）

1. **修 SG_IO 成功判定与回读（`slot-switch.c` 约 1714–1874 行）**
   - 增加 `ufs_query_attr(fd, idn, write, value, &out)`：支持 READ_ATTR（opcode `0x3`，func `0x01`，
     `qr.value=0`）与 WRITE_ATTR；
   - 校验 request/response 结构偏移（可加 `_Static_assert` 对 `ufs_bsg_request/ufs_bsg_reply/
     utp_upiu_header/utp_upiu_query` 的 sizeof/offsetof）；
   - 响应必须校验：`rsp.result==0`、`io.*` 状态为 0、`io.response_len >= sizeof(ufs_bsg_reply)`
     （至少覆盖 header+qr）、`rsp.upiu_rsp.header.transaction_code == 0x36`、`response==0`、
     `status==0`；对全零响应必须有明确失败日志（“kernel returned zeroed response / timeout”）；
   - READ_ATTR 读取 `be32toh(rsp.upiu_rsp.qr.value)`；
   - sysfs 解析严格化：拒绝空串/负号/尾部杂字符/溢出，接受 `0x%08X` 与十进制；属性路径存在
     但不可读/非法/不匹配必须失败，不能降级为 “SG_IO accepted”；
   - 统一 BLU 回读来源规则（与 M71 `preflight_boot_lun`/`set_boot_lun` 一致）：真实设备路径下 BSG
     节点必须可打开且 WRITE/READ_ATTR 严格成功；预检和写后 sysfs 存在则必须可读合法且匹配；写后
     至少一个独立回读源可用且所有可用源均等于目标值（仅 sysfs 路径缺失不单独判失败）。
2. **加写前 BLU 预检与失败闭合**：在任何 GPT 写入前做 §4.1 第 1 步的 BLU 检查；GPT active 与 BLU
   不一致、BLU 节点不可用、READ_ATTR 失败时零写入拒绝。可在写启用镜像中再增加同值 WRITE_ATTR 预检。
3. **删除失败路径自动重启旧槽 B**：`fail:` 与 `restore_fail:`（含 BLU 恢复成功路径）改为记录日志后
   `halt_forever()`，不再 `do_reboot()`；成功切换仍按最终不变量后重启。若担心黑屏无提示，至少保证
   持久日志 + 屏幕倒计时/错误提示；不能把用户送回无法进 Android 的 B 槽。
4. **GPT+BLU 双向回滚与最终一致性**：`restore_fail:` 先读取实际 BLU 再决定恢复，恢复后必须回读验证；
   GPT 恢复后再次 `verify_active_slot_on_disk()==current_slot`；最终重启前再验证一次 GPT active 与 BLU
   都等于目标。任一侧无法验证 → CRITICAL 且不重启。
5. **持久日志与 dry-run 写锁定镜像**：在 SSD `PARTNAME=denial` 上追加 `/var/log/slot-switcher.log`
   （每行时间戳、写后 fsync + 回读校验；找不到 SSD 降级 console-only 并记录）；提供编译期强制 dry-run
   镜像（ignore cmdline `dryrun=0` 覆盖）与写启用镜像分离；dry-run 必须零 GPT/BLU 写入且不重启。
6. **持久化写前备份**：将 GPT head/tail + misc + manifest 同时落到 SSD（或明确要求 host 侧执行并记录
   路径/哈希）；确认 `/slot-backup` RAM 目录仅作内存回滚兜底。

### P1（重要，建议在再次真机写入前完成）

7. **限制磁盘枚举为 UFS LUN**：按 `/sys/block/sdX/device` 祖先路径包含 `ufshc`/`host0`（例如
   `1d84000.ufshc`）筛选 UFS 盘，不要把所有 `/dev/sd*` 当作槽位 GPT；外置 SSD 存在时避免其分区表
   导致扫描拒绝或备份目录膨胀；设备名不要硬编码 `sda..sdf`。
8. **目标槽安全校验扩展**：
   - 识别目标槽 `boot` 是否为 Android/Denial（例如根据 kernel 大小/os_version/`init_boot` 内容特征）：
     当前 B 槽是 Denial 双启动槽，不是 Android 槽；默认 toggle 到 B 很危险。恢复镜像用途应要求显式
     `--target a`（或仅 B→A 方向），非显式/非 Android 目标拒绝。
   - 至少校验目标 `vbmeta_<t>`、`vendor_boot_<t>`、`dtbo_<t>`、`recovery_<t>`（如存在）存在且头/大小合理；
     不能只凭 `ANDROID!` 魔数判断可启动。
9. **介质级回读与刷盘**：块设备写入后使用 `O_DIRECT`（对齐缓冲）或对 fd `posix_fadvise(DONTNEED)`/
   `BLKFLSBUF` 后重新 `pread`，并在最终重启前 `fsync`+`sync`；避免页缓存“自证成功”。可在写头前后
   打印/校验头 CRC 与条目 CRC 摘要。
10. **澄清 ABL/fastboot 的槽位元数据约定**：当前设备 vs 夹具只有 8 对类型 GUID 漂移
    （40 对 HAL 对中 2 对、14 对非 HAL 对中 6 对）+ `boot_b` tries 变化，疑似与 HAL 40 对交换模型不一致。
    请增加只读元数据快照/比对工具，记录一次
    `fastboot set-active` 前后全部 LUN 的 type GUID/attr/CRC 变化，确认：
    - fastboot/ABL 是否交换类型 GUID，交换哪些对；
    - M70 的 40 对计划是否符合当前 bootloader 预期，还是需要调整；
    - bootloader 启动尝试是否会改 `boot_b` tries/priority（影响 dry-run 前后对比基线）。
    在澄清前不要以“M70 验证通过自身 CRC/活动位”作为 bootloader 一定接受的依据。
11. **核对 Denial 内核配置**：确认 `CONFIG_BLK_DEV_INITRD=y`、`CONFIG_RD_GZIP=y`、`CONFIG_SCSI_UFS_BSG=y`、
    `CONFIG_DEVTMPFS=y`、UFS QCOM 驱动 built-in，以及 `/init` 能作为 PID1 执行；仓库未包含 Denial
    内核 `.config`，需在 dry-run 真机日志中实证。另检查 DRM/panel/fb 缺失时是否有可靠的屏幕输出替代。

### P2（测试与可观测性）

12. **补真实 BSG/响应路径测试**：当前离线测试 100% 使用 `--boot-lun-file`。建议增加：
    - 单元测试覆盖全零响应（模拟内核超时）、`transaction_code!=0x36`、`status!=0`、`response_len` 过短、
      `rsp.result!=0`、io status 非零等均判失败；
    - 结构偏移/大小/大端字节序静态断言；
    - 通过可注入的假 BSG 设备节点或模拟器覆盖 `try_open_bsg()` 路径与 sysfs 十六进制/十进制/
      空白/非法值解析；
    - M72 的故障注入用例（BLU mismatch、写失败、回读失败、回滚失败必停机、dry-run 零写入、持久日志）
      合并后作为回归门禁。
13. **日志与现场**：持久日志加阶段编号（start/preflight/plan/backup/gpt-write/gpt-verify/blu-write/
    blu-verify/final/reboot/halt）、时间戳与 PID；考虑 pstore/ramoops 作为无 SSD 时的补充（当前设备
    pstore 为空，不能假设存在）；所有 `CRITICAL/halt` 路径务必先落盘日志。
14. **文档/发布**：M70 镜像标记为故障对照版本并禁止再用于写槽测试；新 dry-run/write 镜像哈希在核心
    分支合并构建后回填；恢复流程保留 stock/TWRP `recovery_b` 备份与 fastboot 切 A 兜底步骤。

---

## 6. 真机 dry-run / 写槽验证计划（待修复合并后执行）

> 本计划目前**尚未执行**；本次分析未对真机写入任何字节。执行前必须确认用户知情并已备份；
> 任何阶段异常都应立刻停止并通过 `fastboot set-active a` 回到 A 槽。

### 阶段 0：离线构建与回归

- `./build.sh --output <outdir> --clean --test`（或仓库当前等价命令）确认：
  - dry-run 镜像与 write 镜像均构建成功、头 v4 `kernel_size=0`、ramdisk/cpio 校验通过；
  - 离线测试含真实 GPT 回放、dry-run 零写入、BLU 不一致预检、SG_IO 零/错误响应、BLU 写/回读失败、
    回滚失败停机不重启、持久日志读写校验全部通过；
  - 记录两镜像 SHA-256 及 `SHA256SUMS`，确认 dry-run 镜像编译期锁定写入禁用（cmdline 不能解禁）。

### 阶段 1：真机只读基线采集（当前 A 槽 Android 正常时）

- 用 `su` 只读备份**到重启后仍可取回的存储**并计算 SHA-256：
  - sda–sdf 各 LUN 的前 8/后 8 扇区（或完整 GPT 区域）及当前全部槽位元数据（分区名、类型 GUID、
    slot byte、first/last LBA、主备 CRC）；
  - `misc`、`uefivarstore`、当前 `recovery_b`（M70 镜像）与 stock/TWRP `recovery_b` 备份；
    `boot_a/b`、`init_boot_a/b` 头部摘要；
  - 当前 `/proc/bootconfig`、`/proc/cmdline` 的 slot/verify 字段、`getprop ro.boot.slot_suffix`、
    `boot_lun_enabled`、`/sys/class/bsg/ufs-bsg0/dev`、`/dev/block/by-name` 映射。
- 与仓库旧夹具对比差异（当前已知 8 对类型 GUID 漂移：40 对 HAL 对中 2 对、14 对非 HAL 对中 6 对，
  含 sdd 的 `engineering_cdt`；另有 `boot_b` tries 漂移），确认无其他异常后再继续。

### 阶段 2：dry-run 镜像真机验证（只刷 recovery_b）

1. 只刷 `recovery_b` 为 **dry-run 镜像**（不写 recovery_a/boot_a/init_boot_a）；核对镜像头/哈希。
2. 用既有方式将活动槽切到 B（会改 GPT/BLU；记录操作前后 GPT/BLU 快照以区分 bootloader 自身修改）。
3. 进入 recovery，预期：
   - 若屏幕可见则显示阶段与槽位信息；黑屏时不依赖屏幕；
   - 外置 SSD `PARTNAME=denial` 的 `/var/log/slot-switcher.log` 出现完整阶段日志；
   - 日志确认 `/init` 启动、内核版本、bootconfig/cmdline 槽位 `_b` 与 GPT active=b、BLU=2 一致；
   - 计划打印 40 对（sda 1、sde 39）变化摘要并验证目标 `boot_a/init_boot_a` 有效；
   - 输出 `RESULT: DRY-RUN OK ...; no writes` 后停机不重启；
   - 全流程**零 GPT/BLU 写入**（对比 dry-run 进入前后的 GPT/主备 CRC 与 BLU 值；仅允许 bootloader
     自身对槽位属性/tries 的可能更新，并在报告中区分说明）。
4. 若 dry-run 日志缺失/停在半路：保留现场，检查内核/设备树/initramfs/挂载/BSG 节点/日志路径；
   修复并重复阶段 2，**不得跳到写槽镜像**。
5. 验证完成后用 `fastboot set-active a` 回 A 槽，确认 Android 正常启动、`current-slot=a`、
   `boot_lun_enabled=0x00000001`；重新采集 A 槽 GPT 基线。

### 阶段 3：仅当阶段 2 全绿，才测试写启用镜像

1. 刷写入启用镜像到 `recovery_b`（核对哈希），设置活动槽 B，进入 recovery。
2. 预期日志依次包含：preflight OK（GPT active=b、BLU=2）、backup verified、GPT 写入并回读验证、
   `disk active slot verified: before=b after=a`、BLU 写为 1、BSG READ_ATTR 与 sysfs 均回读 1、
   `consistency final`、`RESULT: OK before=b after=a; active slot switched; rebooting`；
   随后自动重启。
3. 重启后验证：进入 Android（A 槽）正常；`/proc/bootconfig` 为 `_a`、`current-slot=a`、
   `boot_lun_enabled=0x00000001`；sda/sde 主备 GPT CRC 正确且一致、所有 40 对 active=A 且槽位字节符合
   HAL 语义、其它 14 对与无关分区逐字节未变；目标槽 `boot_a/init_boot_a` 数据未被修改。
4. 若卡首屏/任何阶段失败：
   - 立即走 `fastboot set-active a` 恢复 Android；
   - 从 SSD/主机备份读取完整日志定位在哪一阶段失败；
   - 若 GPT 元数据异常，使用阶段 1 备份按原偏移恢复并校验；
   - 若需要，恢复 `recovery_b` 原始（stock/TWRP）镜像；**不要在失败状态重复尝试写槽**。

### 阶段 4：收尾

- 测试结束后恢复 `recovery_b` 原始镜像（校验 SHA-256），保留故障/验证日志与新的 GPT 元数据快照；
- 更新 `notes/slot-switcher.md` 与发布记录中的镜像名称/哈希/验证结果；
- 在未明确支持 A→B 双启动前，保持默认目标为显式 A（或仅在 B→A 恢复场景使用），避免误切到 Denial B 槽。

---

## 7. 仍未确认/需后续取证的问题

1. 故障发生时设备是自动重启后卡首屏，还是 M70 停机后用户长按/断电重启？这能区分 F2（自动重启 B）
   与 F3/F5（halt/崩溃后重启不一致状态）；无法从现有日志确认。
2. 当前 GPT 的 8 对类型 GUID 漂移（40 对 HAL 对中 2 对、14 对非 HAL 对中 6 对）与 `boot_b` tries
   变化来自 M70、fastboot/ABL、还是更早操作？需要对照 8 对名称（`sda`：`vbmeta_system`、
   `vbmeta_vendor`；`sdd`：`engineering_cdt`；`sde`：`splash`、`oplus_sec`、`oplus_storagefw`、
   `pvmfw_signed`、`qtvm_dtbo`）在后续受控 `fastboot set-active` 前后的变化。
3. Denial 内核的 initramfs/UFS BSG/sysfs/显示配置与 `/init` 执行情况没有现场日志（仓库无其 `.config`），
   必须由 dry-run 镜像实证。
4. M70 的 40 对 HAL 类型 GUID 交换是否与当前 PLK110 bootloader（ABL）接受的槽位元数据完全一致；
   在澄清前，即使 M70 自身校验通过也不能保证 bootloader 接受。
