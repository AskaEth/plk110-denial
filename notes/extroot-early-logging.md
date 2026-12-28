# extroot 早期内核日志持久化（init_boot early-kmsg -> SSD）

最后更新：2026-12-29

范围：修改 `scripts/initramfs-init-extroot`（extroot 变体），在 WSL 用官方 `init_boot.img` 模板与 `scripts/build-init-boot-extroot.sh` 重建 `init_boot-extroot-earlylog.img`。仅离线构建、静态检查与挂载命名空间模拟；未接触真机、未写设备或 SSD、未刷写，未改动 `init_boot_a` 或当前槽位。

**摘要**

- 根因背景：现有 Denial 侧 systemd capture service 要在 initramfs 之后约 18 s 才启动；即使 append+fsync 写入 page cache，系统挂起/重启时仍可能丢失，`live.log` 曾为 0 字节。需要 init_boot 自身在 `switch_root` 前就把内核日志写到 SSD 根上，不依赖 systemd。
- 新行为：`initramfs-init-extroot` 在根挂载、rescue/trial 检查通过之后，将根 remount rw 并**保持 rw**，创建 `/newroot/var/log/extroot-debug/`，打开日志 append fd（9）与 `/dev/kmsg` 读 fd（8），写入起始标记、初始 `dmesg`、follow 标记并 `sync`，再启动后台 busybox `dd` 读取器（已 exec，不依赖旧/新根二进制），父 shell 关闭 fd8/fd9 后继续原流程与 `switch_root`。
- 关键实现修正：6.12 内核 `devkmsg_read()` 要求一次 `read(2)` 的缓冲区不小于整条记录，否则返回 `-EINVAL`；模板 busybox v1.37.0 ash 的 `read` 内建每次只读 1 字节，无法读 `/dev/kmsg`。因此后台读取器使用 busybox `dd bs=65536 status=none conv=noerror`（在 `switch_root` 前 exec，映像已在运行内存中，之后不依赖任何路径/二进制）；日志接口与落盘行为不变。详见 §2.2。
- 产物：`init_boot-extroot-earlylog.img`，8,388,608 字节，SHA-256 `c966862ac5b4649c656e59ee89e80e63925bcc8930858bb50553c5031b360613`；两次独立构建字节一致；AVB `verify_image` 通过、header v4、与模板相比 ramdisk 仅 `./init` 变化。
- 未真机验证；根保持 rw 与早期读取器的风险/权衡见 §6。

## 1. 背景与目标

- 目标：在 Denial 启动的任意阶段（包括早期 initramfs、`switch_root` 前后、systemd 启动早期直到系统挂死/重启）都把内核日志持续追加到外置 SSD 的 Denial 根文件系统，重启后仍可读取。
- 日志路径（Denial 根内）：`/var/log/extroot-debug/early-kmsg.log`（initramfs 视角 `/newroot/var/log/extroot-debug/early-kmsg.log`）。
- 保留所有原有 `/dev/kmsg` 标记、`rescue` 行为、trial/回滚逻辑、模块/firmware 处理与 `switch_root` 流程。

## 2. 行为与实现

### 2.1 执行顺序

新增代码位于 trial 处理块之后、`modules()`（挂载 boot tail / EROFS 模块 / `stock-firmware` / 重启 ADSP/CDSP）之前，因此日志可覆盖：

1. trial 结束后的模块 tail 挂载、`stock-firmware`、ADSP/CDSP 启动；
2. gadget UDC 绑定、`starting systemd` 标记；
3. `mount --move /dev /proc /sys /run` 与 `switch_root`，以及 systemd 启动早期的内核消息（直到读取进程退出/关机）。

流程：

1. `mount -o remount,rw /newroot`（沿用原脚本的 busybox mount 写法）；随后 `mkdir -p /newroot/var/log/extroot-debug`；用子 shell `( : >> log )` 预检 append 打开、`( : < /dev/kmsg )` 预检 kmsg 可读。
2. 在父 shell 打开 `exec 9>>"$early_log" 8</dev/kmsg`（fd9 = 日志 O_APPEND，fd8 = `/dev/kmsg` 读）。
3. 通过 fd9 写入：
   - `=== phone-init: early-kmsg start on <uname -r>, root <root 分区> ===`
   - `dmesg` 完整快照
   - `=== phone-init: early-kmsg follow ===`
   然后 `sync`，确保初始快照与标记（含 dmesg 中先前的 USB/SOCCP 等枚举日志）尽快落盘。
4. 后台启动读取器：`dd bs=65536 status=none conv=noerror <&8 >&9 2>/dev/null &`，`klog_pid=$!`。
5. 等待子进程 exec 完成（轮询 `/proc/$klog_pid/cmdline` 以 `dd ` 开头，最多 100×0.1 s，通常瞬间），保证 `switch_root` 释放 ramdisk 前 busybox 已 exec 并加载。
6. 父 shell 执行 `exec 8<&- 9>&-`，只关闭父进程副本；后台子进程保留 fd8/fd9。父进程继续原逻辑，`systemd` 继承的仍只有原有 stdin/stdout/stderr（stdout/stderr 仍为 `/dev/kmsg`）。
7. 通过 `mark` 向 `/dev/kmsg` 输出 `phone-init: extroot early kmsg log -> /newroot/var/log/extroot-debug/early-kmsg.log (pid N)`（该行也会被 dd 采集进日志）。

失败降级：以下任一情况只写 `/dev/kmsg` 标记并继续原启动流程，不中断启动；若已经 remount rw，则先 `sync` 并 `mount -o remount,ro /newroot`，保持原有 ro handoff：

- 无法 remount rw：`phone-init: extroot early kmsg log: could not remount /newroot rw`（根未进入 rw）
- 目录创建/日志打开/`/dev/kmsg` 不可用：`phone-init: extroot early kmsg log unavailable on /newroot; root back ro`（已 remount 回 ro）
- 读取进程未存活：`phone-init: extroot early kmsg reader exited; root back ro (/newroot/var/log/extroot-debug/early-kmsg.log)`（已 remount 回 ro）

### 2.2 为什么不是纯 shell 内建 `read`

实测（6.12 内核 + 模板 busybox v1.37.0）：

- `devkmsg_read()` 对 `count < 记录长度` 返回 `-EINVAL`；实测对 `/dev/kmsg` 执行 `read(fd, buf, 1)` 或 `100` 字节均失败，`4096`/`65536` 字节成功，每条记录一次返回。
- busybox ash `read` 内建调用 `read(fd, buf, 1)`（strace 确认），因此对 `/dev/kmsg` 直接 `read -r line <&8` 失败（rc=1）；`read -n 4096` 仍是 1 字节读，同样失败；模板 busybox 未启用 standalone applet shell，删除 `/bin/busybox` 后 shell 无法再调用 applet。
- `/proc/kmsg` 是全局单消费者接口，且会推进全局 syslog 读取指针，不适合作为后台日志源，未采用。

因此读取器改为在 `switch_root` 之前直接启动 busybox `dd` 进程：它在本机是静态 busybox multicall 的 applet，exec 后代码/数据已加载，`switch_root` 删除旧 ramdisk 后不依赖 `/bin/busybox` 或新根任何二进制；子进程只持有已打开的 fd8/fd9 和 `/dev/null`。模拟验证中删除 busybox 文件后仍能持续写入新 `/dev/kmsg` 记录。busybox `dd` 对每次 `read(2)` 得到的一条记录立即 `write(2)` 到 O_APPEND 的 fd9，不额外缓冲（实测写入延迟 <0.05 s）。

`conv=noerror` 用于在内核环形缓冲溢出导致 `devkmsg_read()` 返回 `-EPIPE` 时继续读取后续记录（busybox 1.37 `dd` 支持该选项）。`bs=65536` 远大于单条记录最大长度。

### 2.3 与 systemd / rescue 的关系

- 不依赖 systemd，也不需要在 Denial  root 中放置任何 helper（ramdisk 仍只替换 `/init`）。
- `rescue()` 路径在 logger 启动前（如等待 denial、无 system、rescue flag、按键）保持原有只读根与行为；若在 logger 启动后触发 rescue（例如 `Required stock firmware missing`），根保持 rw，后台 dd 仍写入日志，rescue 的 SSH/fastboot 流程不变。
- 原 `/dev/kmsg` 标记（`mark()`）、pstore/console 日志与 boot-animation 均未改动。

## 3. 预期日志内容与判读

日志文件内容依次为：

1. 起始标记行（含内核 release 与所选根分区）；
2. 初始 `dmesg` 快照（每行带 `[ 时间戳]`，包含此前 USB 枚举、SOCCP/PMIC GLINK/UCSI、分区等待、挂载根等消息）；
3. `=== phone-init: early-kmsg follow ===`；
4. `/dev/kmsg` 原始记录格式行（`prio,seq,timestamp,flags;message`，续行以空格开头），包括所有后续内核消息与 `phone-init: ...` 标记，直到关机/读取进程退出。

注意：`dd` 打开 `/dev/kmsg` 时按内核语义从当前环形缓冲第一条有效记录开始回放再跟随新消息，因此初始 dmesg 的内容会在 follow 段重复出现一次，属预期现象。

预期可在日志或 `/dev/kmsg`/pstore console 中看到的标记/关键行：

- `phone-init: extroot early kmsg log -> /newroot/var/log/extroot-debug/early-kmsg.log (pid N)`
- `=== phone-init: early-kmsg start on 7.4.0, root /dev/sdX ===`
- `=== phone-init: early-kmsg follow ===`
- 原有 `phone-init: extroot found denial ...`、`extroot usb role:...`、`extroot starting adsp/cdsp ...`、`phone-init: root ..., gadget on ...; starting systemd`
- 后续 systemd/内核日志（包括 `Linux version`、驱动 probe、panic/oops/call trace 等）。

## 4. 构建产物、哈希与静态检查

构建环境：WSL root；模板为官方 Denial `images/denial-mobile-2026.12.20/denial-mobile-2026.12.20/init_boot.img`；脚本 `$WORKSPACE/tmp-m79/scripts/` 为项目 `scripts/` 同名副本；使用 `devices/boot/android-gki`、`$WORKSPACE/tools` 的 `unpack_bootimg`/`avbtool`、`lz4`、`cpio`、`python3`。

| 项目 | 值 |
| --- | --- |
| 模板 `init_boot.img` SHA-256 | `0ddacba4928ccb7b0d6cfd12dd2b625e1975f86a3e2758effd6ec0572068df70`（8,388,608 字节；模板 `/init` `3fc4c6aeb7bddb3b746f60edf68f7b0a018c1934c32c9f256dfcd279b7e8ae8d`） |
| 新 `initramfs-init-extroot` SHA-256 | `d5e7137793033654773df81fb605bf05155c18de7905fa58a5b72b1e6a7619a4` |
| 更新前 `init_boot-extroot.img`（v2/v3/v4 共用，回滚目标） | `32e7574739fb1b2303fd8acd31a2d4ac9de1507f0de24c45400a7d2df4c43f9c`（未改动） |
| 新镜像 `init_boot-extroot-earlylog.img` | 8,388,608 字节，SHA-256 `c966862ac5b4649c656e59ee89e80e63925bcc8930858bb50553c5031b360613` |

输出位置（内容相同）：

- `$WORKSPACE/releases/local-initboot-earlylog/`
  - `init_boot-extroot-earlylog.img`
  - `SHA256SUMS`（`c966862a...  init_boot-extroot-earlylog.img`）
  - `init-boot-extroot-earlylog/`：evidence（`init_boot-verify.txt`、`init_boot-header.txt`、`template-header.txt`、`init-boot-ramdisk.lz4`、`init-boot-extroot.txt`、`offline-validation.txt`、`SHA256SUMS`）
- `$WORKSPACE/releases/local-infiniti-v74-extroot-earlylog/`：上述同内容镜像副本（顶层 `SHA256SUMS` + `init-boot-extroot-earlylog/` evidence）。

静态检查结果：

- `avbtool verify_image`：`vbmeta: Successfully verified footer and NONE vbmeta struct`；`init_boot: Successfully verified sha256 hash of ... for image of 3469312 bytes`。
- AVB 信息与模板一致：`Algorithm: NONE`、`Rollback Index: 0`、`Partition Name: init_boot`、`Salt: 1a1c270997284b1646b4cf03e571cfac6921a4062dfc978b1bfa35b0c49a2d71`、`Image Size: 3469312`；仅 `Digest` 随镜像内容更新（新 `9c01e9e8...`，模板 `831bbdc7...`）。
- `unpack_bootimg`：header v4，`kernel_size: 0`，`ramdisk size: 3464019`，无 cmdline/signature。
- 解包 ramdisk 与模板对比：仅 `./init` 变化（`init-boot-extroot.txt: changed_ramdisk_files: ./init`），其余文件逐字节相同（`diff -rq` 只报 `init` 不同）；解包出的 `/init` 与源脚本 `cmp` 字节一致，含 `early-kmsg`（5 处）、`dd bs=65536`、`remount,rw /newroot`、`systemd-fsck-root` 说明与 root back ro 回退。
- 两次独立构建（输出与 `rebuild/r1.img`）`cmp` 字节一致（可复现）；`SHA256SUMS` 在各目录 `sha256sum -c` 均 `OK`。
- 模板与已有 `releases/local-infiniti-v74-extroot-v4/init_boot-extroot.img`（`32e75747...`）哈希未变；未触碰其他 v74/extroot 产物。

## 5. 离线验证（模板 busybox）

- 语法：模板 busybox v1.37.0 `sh -n` 与宿主 `sh -n`/`bash -n` 均通过。
- 挂载命名空间 + ext4 loop 镜像模拟（root 先 ro，运行插件代码后 remount rw）：
  - 根由 `ro` 变 `rw`；创建 `/newroot/var/log/extroot-debug/early-kmsg.log`；
  - 日志包含 `early-kmsg start`、`early-kmsg follow`、初始 dmesg 行、`phone-init: extroot early kmsg log -> ... (pid N)` 及通过 `/dev/kmsg` 写入的实时测试记录；
  - 模拟 `switch_root`：删除读取器所用的 busybox 文件后，再向 `/dev/kmsg` 写入的新记录仍被追加到日志；
  - 读取进程 cmdline 检查可等到 `dd bs=65536 ...`；父 shell 关闭 fd8/fd9 后仍只由 dd 持有；
  - 写入延迟 <0.05 s（每条记录一次 write，O_APPEND）。
- 失败降级模拟：`/newroot` 非挂载点导致 remount 失败时，只输出 `could not remount /newroot rw` 标记，脚本返回 0 并继续（不中断启动）；`/newroot` 可 remount rw 但 `mkdir -p /newroot/var/log/extroot-debug` 失败（`/newroot/var` 为普通文件）时，先 remount 回 ro 并输出 `unavailable on /newroot; root back ro`，实测 `findmnt` 选项回到 `ro,relatime`。正常路径连续两次模拟均得到根 `rw`、起始/dmesg/follow 标记、删除 busybox 后继续追加实时 `/dev/kmsg` 记录。
- `/dev/kmsg` 读语义实测：1/100 字节读取返回 `EINVAL`，4096 成功；busybox ash `read`/`read -n` 失败（1 字节读）；`dd bs=65536` 逐记录读取成功。
- 说明：WSL 以 qemu-user 运行模板 aarch64 busybox（真机为原生 aarch64），内核 `/dev/kmsg` 接口与脚本逻辑相同；未做真机验证。

## 6. 风险与权衡

- **根保持 rw 与 systemd-fsck-root 被跳过（重要行为变化，debug-only 权衡）**：
  - 后台读取器在整个启动期需要向已打开的 append fd 写入，因此不能在 logger 启动后 remount ro（ro 下写入会失败）。正常路径在 rescue/trial/根有效性检查全部通过后 remount rw 并保持 rw 交给 systemd；rescue 在 logger 启动前保持原有 ro 行为；若 logger 启动后触发 rescue（如缺少 stock firmware），根保持 rw。
  - 之前脚本把根以 ro 交给 systemd，`systemd-fsck-root.service` 的 `ConditionPathIsReadWrite=!/` 在根只读时成立，因此会运行根文件系统检查；现在根以 rw 交给 systemd，该条件不成立，**systemd-fsck-root 被确定地跳过，不再执行根 fsck**（systemd 也不会再做 ro→rw remount）。这是为在挂死/异常重启场景保住早期日志而接受的 **debug-only extroot 变体** 权衡：目标机器本来就会异常重启，没有早期日志就无法排障；代价是异常重启后不会自动 fsck 根，长期使用有 ext4 不一致风险。因此该变体只用于调试/取证，日常或正式系统不要使用；若后续需要长期使用，可改为写入 SSD 上独立分区/独立文件系统或保留 ro handoff 由用户态服务在 systemd 内持久化。
  - 回退路径（remount 失败、目录/日志打开/`/dev/kmsg` 不可用、读取器未存活）会先 `sync` 再 `mount -o remount,ro /newroot`，恢复原有 ro handoff；此时 `ConditionPathIsReadWrite=!/` 成立，systemd-fsck-root 照常运行。
  - 需真机回归确认 systemd 启动无异常，并知悉异常重启后根 fsck 被跳过。
- **持久性边界**：起始标记 + 初始 dmesg 后执行了 `sync`；后续 dd 追加只进入页缓存，依赖 ext4 默认 5 s journal commit 落盘。系统在 5 s 内瞬间断电或硬死时，最近 ≤5 s 的新记录可能丢失。busybox `dd conv=fsync` 只在退出时 fsync，不提供逐条持久化；若需更强保证需额外 helper（O_SYNC/周期 sync），超出本次范围。
- **日志重复与增长**：`dd` 从环形缓冲起点回放，初始 dmesg 与 follow 段重复一次；日志无轮转/大小上限，debug 内核日志量大时文件会持续增长，建议复现后及时拷贝/清理。若 systemd 后续在 `/var` 上挂载其他文件系统，已打开 fd 仍写入根文件系统原 inode，路径可能被新挂载遮盖。
- **读取器进程**：dd 不是 systemd 管理的服务，常驻到关机；关机时 systemd 重挂 ro 或终止进程会导致写入失败/退出，不影响关机。若 dd 因异常信号退出，日志停止更新但系统正常运行；`conv=noerror` 可跨 EPIPE 继续（但若设备持续不可写/读错误，仍可能退出）。
- **权限/可用性**：依赖 PID 1 root 可读 `/dev/kmsg` 与 `/newroot` 可写；不可用时按 §2.1 降级并输出 kmsg 标记。
- **未改动 systemd capture service**：两套日志可并存，可能重复写入；后续可评估停用原服务或将其指向新日志。
- **未真机验证**：早期 USB 枚举、SOCCP/PMIC GLINK、外置根挂载、`switch_root`/systemd 交互与 rw 根行为均需真机测试。

## 7. 真机闪写步骤（仅文档，未执行）

> 前提：先按 `docs/FLASHING.md` / `notes/external-usb-root.md` 备份当前 boot chain 并校验 SHA-256；**只在 Android root shell 写 `init_boot_b`，不写 `init_boot_a`、不写当前 Android 槽、不写 `persist`/`modemst`/分区表、不接受格式化提示**。外置 SSD 插入 Android 后先按 `external-usb-root.md` §6.1 卸载/eject `denial`（`sm list-volumes all` → `sm unmount public:...` 或设置中弹出），再重启进入 Denial。

1. 将新镜像推到设备（例如 `/data/local/tmp/`，路径自定），在 Android root shell 确认目标分区与哈希：

```sh
su -
ls -l /dev/block/by-name/init_boot_a /dev/block/by-name/init_boot_b
sha256sum /data/local/tmp/init_boot-extroot-earlylog.img
# 期望：c966862ac5b4649c656e59ee89e80e63925bcc8930858bb50553c5031b360613
```

2. 仅写 B 槽（A 槽完全不动）：

```sh
dd if=/data/local/tmp/init_boot-extroot-earlylog.img of=/dev/block/by-name/init_boot_b bs=4096 conv=fsync
sync
sha256sum /dev/block/by-name/init_boot_b
# 期望：c966862ac5b4649c656e59ee89e80e63925bcc8930858bb50553c5031b360613
```

不要用 `fastboot flash init_boot`（默认写当前活动槽）；不要对 `init_boot_a` 执行任何写入。切槽/进入 Denial B 槽按现有 DUALBOOT/slot 流程（本任务不包含切槽操作）。

3. 回滚到原有 extroot init_boot（仍只写 `init_boot_b`，A 槽不动）：使用 `releases/local-infiniti-v74-extroot-v4/init_boot-extroot.img`（SHA-256 `32e7574739fb1b2303fd8acd31a2d4ac9de1507f0de24c45400a7d2df4c43f9c`）：

```sh
sha256sum /data/local/tmp/init_boot-extroot.img   # 期望 32e75747...
dd if=/data/local/tmp/init_boot-extroot.img of=/dev/block/by-name/init_boot_b bs=4096 conv=fsync
sync
sha256sum /dev/block/by-name/init_boot_b          # 期望 32e75747...
```

回到官方原始 init_boot 时用 `images/denial-mobile-2026.12.20/denial-mobile-2026.12.20/init_boot.img`（SHA-256 `0ddacba4...`），同样只写 `init_boot_b`。

## 8. 读取日志步骤

### 8.1 在 Denial（外置 SSD 根）内

```sh
ls -l /var/log/extroot-debug/early-kmsg.log
cat /var/log/extroot-debug/early-kmsg.log
tail -n 200 /var/log/extroot-debug/early-kmsg.log
grep -aE 'early-kmsg start|early-kmsg follow|phone-init: extroot early kmsg log|extroot found denial|starting systemd|Kernel panic|Call trace' \
  /var/log/extroot-debug/early-kmsg.log
dmesg | grep 'phone-init'
```

### 8.2 在 Android 中只读读取 SSD `denial` 分区

Android 无 root 时无法读；用 `su` 并**只读挂载**，先确认卷未被 vold 自动 rw 挂载/弹出。块设备名以实际枚举为准（不要猜错设备）：

```sh
su -
# 查找 PARTNAME=denial 对应块设备
for u in /sys/class/block/sd*/uevent; do
  grep -qx 'PARTNAME=denial' "$u" && echo "${u%/uevent}"
done
# 例：得到 /sys/class/block/sdg1 -> 块设备 /dev/block/sdg1
mkdir -p /data/local/tmp/denial-ro
mount -t ext4 -o ro /dev/block/sdg1 /data/local/tmp/denial-ro
cat /data/local/tmp/denial-ro/var/log/extroot-debug/early-kmsg.log
tail -n 200 /data/local/tmp/denial-ro/var/log/extroot-debug/early-kmsg.log
umount /data/local/tmp/denial-ro
```

注意只读挂载，不要写该分区；不要接受 Android 的格式化/修复提示。若无法进入 Denial 且无法挂载，可在 rescue/内部系统读取 `/sys/fs/pstore/console-ramoops*` 作为对照（`grep -E 'phone-init:|early-kmsg' /sys/fs/pstore/console-ramoops*`）。

## 9. 未验证与后续

- 未真机验证；未对设备/SSD 做任何写入或刷写；未接触 `init_boot_a`/当前槽。
- 未改动 systemd capture service；验证 early-kmsg.log 可靠后可再评估停用/调整原服务。
- WSL 临时产物保留在 `$WORKSPACE/tmp-m79/`（脚本副本、模板解包 `inspect-root/`、`sim/` 模拟、`rebuild/r1.img`）；输出在 `$WORKSPACE/releases/local-initboot-earlylog/` 及镜像目录 `$WORKSPACE/releases/local-infiniti-v74-extroot-earlylog/`。
