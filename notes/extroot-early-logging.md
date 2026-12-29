# extroot 早期内核日志持久化（init_boot early-kmsg -> SSD）

最后更新：2026-12-29

> **真机状态（2026-12-29 v6 bringup）**：`init_boot-extroot-earlylog.img`（SHA-256 `fb1f9af7921ccf6030f81fe6f80d437e97930eb28b6635afe63c320c14d991e4`）已在 v6 真机启动中使用，`logs-b-v6/early-kmsg.log` 为其早期日志输出，见 [`extroot-v6-bringup.md`](extroot-v6-bringup.md) §1 与 §6。

范围：修改 `scripts/initramfs-init-extroot`（extroot 变体）、`scripts/build-init-boot-extroot.sh`（打包静态 `/early-kmsg-reader`），在 WSL 用官方 `init_boot.img` 模板与 `scripts/build-init-boot-extroot.sh` 重建 `init_boot-extroot-earlylog.img`。仅离线构建、静态检查与命名空间/伪造接口模拟；未接触真机、未写设备或 SSD、未刷写，未改动 `init_boot_a` 或当前槽位。

**摘要**

- 根因背景：现有 Denial 侧 systemd capture service 要在 initramfs 之后约 18 s 才启动；即使 append+fsync 写入 page cache，系统挂起/重启时仍可能丢失，`live.log` 曾为 0 字节。需要 init_boot 自身在 `switch_root` 前就把内核日志写到 SSD 根上，不依赖 systemd。
- M79 真机实测问题：`early-kmsg.log` 只有起始标记 + 初始 `dmesg`（到 3.19 s）+ `=== phone-init: early-kmsg follow ===`，之后无任何记录；`/dev/kmsg` 的 `phone-init: extroot early kmsg log -> ... (pid 820)` 标记称读取器在跑。跟随段从未写入说明后台 busybox `dd bs=65536 status=none conv=noerror` 很可能在 exec 后立即退出（busybox `dd` 不支持 `status=none` 或 `conv=noerror` 等选项，或 `/dev/kmsg` 读取失败）成为僵尸；父 shell 只用 `[ -d /proc/$klog_pid ]` 判活，僵尸进程的 `/proc/<pid>` 目录仍存在，因此误报“运行中”并保持根 rw。日志本身无法证明具体是哪个原因，但可以确定 dd 未成功读取/写入任何记录。
- 新行为：不再使用 busybox `dd`，改由 ramdisk 新增的静态 `/early-kmsg-reader`（无 libc、裸系统调用、静态 PIE aarch64，约 2.8 KB）负责跟随 `/dev/kmsg`。父 shell 在 `switch_root` 前打开日志 append fd 9，写入起始标记、初始 `dmesg`、follow 标记并 `sync`，然后启动 helper；helper 只继承 fd 9，自己打开 `/dev/kmsg`，用 16 KiB 缓冲区逐条读取并立即写入 fd 9（无 `fsync`，依赖 ext4 5 s commit），不依赖旧根/新根任何二进制，可跨 `switch_root` 存活；处理 `EINTR`/`EPIPE`/`EINVAL`/`EAGAIN`。
- 父 shell 判活与回退：等待 helper 的 `/proc/<pid>/cmdline` 变为 `/early-kmsg-reader` 且日志出现**本次启动的新** ready 标记（按追加日志中标记计数判断，避免匹配旧启动的标记）；通过 `/proc/<pid>/stat` 的进程状态排除 `Z`/`X` 僵尸；父 shell 关闭 fd 9（并确保 systemd 不继承任何读取器 fd）。失败时 `kill` 残留 helper、`sync` 并 `mount -o remount,ro /newroot`，恢复原有 ro handoff。
- 构建：`build-init-boot-extroot.sh` 内嵌 helper C 源码并用 aarch64 交叉 clang 编译（也支持 `--helper FILE` 预编译或 `--helper-cc CMD`），校验 ELF 为 aarch64 且无 `PT_INTERP`，打包到 ramdisk `/early-kmsg-reader`；校验变化文件仅 `./init`、新增文件仅 `./early-kmsg-reader`。
- 产物：`init_boot-extroot-earlylog.img`，8,388,608 字节，SHA-256 `fb1f9af7921ccf6030f81fe6f80d437e97930eb28b6635afe63c320c14d991e4`；两次独立构建字节一致；AVB `verify_image` 通过、header v4、ramdisk 仅 `./init` 变化并新增 `./early-kmsg-reader`。
- 未真机验证；根保持 rw、helper 与读取器的风险/权衡见 §6。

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

1. `mount -o remount,rw /newroot`（沿用原脚本的 busybox mount 写法）；随后 `mkdir -p /newroot/var/log/extroot-debug`；预检日志可 append 打开、`/dev/kmsg` 可读、`/early-kmsg-reader` 可执行。
2. 在父 shell 打开 `exec 9>>"$early_log"`（fd9 = 日志 O_APPEND）。
3. 通过 fd9 写入：
   - `=== phone-init: early-kmsg start on <uname -r>, root <root 分区> ===`
   - `dmesg` 完整快照
   - `=== phone-init: early-kmsg follow ===`
   然后 `sync`，确保初始快照与标记（含 dmesg 中先前的 USB/SOCCP 等枚举日志）尽快落盘。
4. 记录当前日志中 `^=== phone-init: early-kmsg reader following` 标记计数（`ready_before`，日志跨启动追加，只认本次新增标记）。
5. 后台启动 `/early-kmsg-reader &`，`klog_pid=$!`。helper 继承 fd9 作为日志输出，自己打开 `/dev/kmsg`；打开成功后先向 fd9 写一行 ready 标记 `=== phone-init: early-kmsg reader following (pid N) ===`，随后进入读取循环。
6. 等待 helper exec 且打开 `/dev/kmsg`：轮询 `/proc/$klog_pid/cmdline` 包含 `/early-kmsg-reader`（最多 100×0.1 s），再轮询日志 ready 标记计数大于 `ready_before`（最多 100×0.1 s），每次先检查 helper 是否已退出/僵尸。
7. 父 shell 执行 `exec 9>&-`，只关闭父进程副本；helper 保留 fd9。父进程继续原逻辑，`systemd` 继承的仍只有原有 stdin/stdout/stderr（stdout/stderr 仍为 `/dev/kmsg`）。
8. 判活（`klog_alive`）：`/proc/$klog_pid/stat` 存在且进程状态不是 `Z`/`X`/`x`（排除僵尸），并且本次 ready 标记已出现。存活时 `mark "extroot early kmsg log -> $early_log (pid N)"`；否则 `kill $klog_pid`、`sync`、`mount -o remount,ro /newroot`，再 `mark "extroot early kmsg reader exited; root back ro ($early_log)"`。

失败降级：以下任一情况只写 `/dev/kmsg` 标记并继续原启动流程，不中断启动；若已经 remount rw，则先 `sync` 并 `mount -o remount,ro /newroot`，保持原有 ro handoff：

- 无法 remount rw：`phone-init: extroot early kmsg log: could not remount /newroot rw`（根未进入 rw）
- 目录创建/日志打开/`/dev/kmsg` 不可用/helper 缺失：`phone-init: extroot early kmsg log unavailable on /newroot; root back ro`（已 remount 回 ro）
- helper 未存活或未写出本次 ready 标记：`phone-init: extroot early kmsg reader exited; root back ro (/newroot/var/log/extroot-debug/early-kmsg.log)`（已 remount 回 ro）

### 2.2 为什么是静态 C helper（M79 根因）

M79 使用 busybox `dd bs=65536 status=none conv=noerror <&8 >&9` 作为读取器，真机结果见摘要：follow 标记后无任何记录，父 shell 却记录了 pid。分析：

- busybox `dd` 的 `status=none`、`conv=noerror` 是否被模板 busybox（v1.37.0）接受依赖编译配置；若解析失败，`dd` 会在读取前立刻退出。
- 即使参数被接受，busybox `dd` 对 `/dev/kmsg` 的读取/错误处理也不保证符合 6.12 `devkmsg_read()` 语义（一次 `read(2)` 必须提供不小于整条记录的缓冲区，否则 `-EINVAL`）；M79 日志显示跟随段从未写入，说明 dd 未成功读取/写出任何记录。
- 一旦 dd 退出，它成为父 shell（PID 1）的僵尸子进程。父 shell 的 `[ -d /proc/$klog_pid ]` 对僵尸仍为真，于是误判读取器存活，保持根 rw 并打印“pid 820”标记；日志实际停止。

因此改为专用的静态 `early-kmsg-reader`：

- 自由式 C（`-nostdlib -ffreestanding`，aarch64/x86_64 裸 `svc`/`syscall` 封装，无 libc、无解释器），静态 PIE（`ET_DYN`，无 `PT_INTERP`、无重定位），`clang --target=aarch64-linux-gnu ... -Os -s` 编译后 2,808 字节；加载后不依赖 ramdisk 或新根任何文件，`switch_root` 删除旧根后仍运行（已通过删除运行中二进制验证）。
- 只继承 fd 9（O_APPEND 日志）；若 fd 9 未打开（`write(9, "", 0)` 返回 `-EBADF`）立即退出 1。自己 `openat("/dev/kmsg", O_RDONLY)`，失败时每 0.1 s 重试 50 次后退出 1。
- 16,384 字节静态缓冲区（远大于单条 printk 最大记录），阻塞式循环 `read`；`EINTR` 继续；`EPIPE`（环形缓冲覆写）继续；`EINVAL` 退避 100 ms 重试；`EAGAIN`/0 退避 20 ms；其他错误累计 600 次后退出。每条记录用完整写循环立即 `write` 到 fd 9（处理短写、`EINTR`、`EAGAIN`、`ENOSPC`/`EROFS` 退避重试），不做 `fsync`（依赖 ext4 默认 5 s commit，避免疑似 fsync 挂起）。
- 打开成功后写 ready 标记，父 shell 据此确认 helper 已完成 exec 和打开 `/dev/kmsg`，而不是只看到进程目录存在。
- `argv[1]`（取最后一个参数）可覆盖 `/dev/kmsg` 路径，仅用于离线测试伪造接口；init 中无参数调用。

### 2.3 与 systemd / rescue 的关系

- 不依赖 systemd，也不需要在 Denial root 中放置任何 helper；ramdisk 为模板原文件 + 替换 `/init` + 新增 `/early-kmsg-reader`。
- 父 shell 在 `switch_root` 前关闭 fd 9，systemd 不继承日志或 `/dev/kmsg` 的额外 fd（helper 自身常驻到关机，仅持有 fd 9 与自己的 `/dev/kmsg` fd）。
- `rescue()` 路径在 logger 启动前（如等待 denial、无 system、rescue flag、按键）保持原有只读根与行为；若在 logger 启动后触发 rescue（例如 `Required stock firmware missing`），根保持 rw，后台 helper 仍写入日志，rescue 的 SSH/fastboot 流程不变。
- 原 `/dev/kmsg` 标记（`mark()`）、pstore/console 日志与 boot-animation 均未改动。

## 3. 预期日志内容与判读

日志文件内容依次为：

1. 起始标记行（含内核 release 与所选根分区）；
2. 初始 `dmesg` 快照（每行带 `[ 时间戳]`，包含此前 USB 枚举、SOCCP/PMIC GLINK/UCSI、分区等待、挂载根等消息）；
3. `=== phone-init: early-kmsg follow ===`；
4. `=== phone-init: early-kmsg reader following (pid N) ===`（helper 打开 `/dev/kmsg` 后写入）；
5. `/dev/kmsg` 原始记录格式行（`prio,seq,timestamp,flags;message`，续行以空格开头），包括所有后续内核消息与 `phone-init: ...` 标记，直到关机/读取进程退出。

注意：helper 打开 `/dev/kmsg` 时按内核语义从当前环形缓冲第一条有效记录开始回放再跟随新消息，因此初始 dmesg 的内容会在 follow 段重复出现一次，属预期现象。

预期可在日志或 `/dev/kmsg`/pstore console 中看到的标记/关键行：

- `=== phone-init: early-kmsg reader following (pid N) ===`
- `phone-init: extroot early kmsg log -> /newroot/var/log/extroot-debug/early-kmsg.log (pid N)`
- `=== phone-init: early-kmsg start on 7.4.0, root /dev/sdX ===`
- `=== phone-init: early-kmsg follow ===`
- 原有 `phone-init: extroot found denial ...`、`extroot usb role:...`、`extroot starting adsp/cdsp ...`、`phone-init: root ..., gadget on ...; starting systemd`
- 后续 systemd/内核日志（包括 `Linux version`、驱动 probe、panic/oops/call trace 等）。

若日志只有 follow 标记而没有 `reader following` 行或没有后续 `/dev/kmsg` 记录，同时出现 `reader exited; root back ro` 标记，则 helper 未能启动/打开接口；若连 `reader exited` 都没有，检查 `/dev/kmsg` 自身标记是否显示 `early kmsg log ->`。

## 4. 构建产物、哈希与静态检查

构建环境：WSL root；模板为官方 Denial `images/denial-mobile-2026.12.20/denial-mobile-2026.12.20/init_boot.img`；脚本 `$WORKSPACE/tmp-m81/scripts/` 为项目 `scripts/` 同名副本（与分支一致）；使用 `devices/boot/android-gki`、`$WORKSPACE/tools` 的 `unpack_bootimg`/`avbtool`、`clang`（Android clang r536225，`--target=aarch64-linux-gnu`）、`lz4`、`cpio`、`python3`。

| 项目 | 值 |
| --- | --- |
| 模板 `init_boot.img` SHA-256 | `0ddacba4928ccb7b0d6cfd12dd2b625e1975f86a3e2758effd6ec0572068df70`（8,388,608 字节；模板 `/init` `3fc4c6aeb7bddb3b746f60edf68f7b0a018c1934c32c9f256dfcd279b7e8ae8d`） |
| 新 `initramfs-init-extroot` SHA-256 | `4f88cdf29c811b2b4fbc71b7bf8ef275712b3d49d8dc51bdf9735c981c462d35` |
| 新 `build-init-boot-extroot.sh` SHA-256 | `563b4ca3abfb0d7a47cb9d23fb99addfc5c9b00fa4423c05401cbda4a6ea8b65` |
| 新 `/early-kmsg-reader`（ELF） | 2,808 字节，SHA-256 `ec70c34acea95ce151e26ef3f2fe5c06c311456e3c89d7ba28d4756bb4eff550`，static-pie aarch64 stripped，无 `PT_INTERP`、无重定位 |
| M79 旧镜像 `init_boot-extroot-earlylog.img`（已替换，保留 `tmp-m79/rebuild/r1.img`） | 8,388,608 字节，SHA-256 `c966862ac5b4649c656e59ee89e80e63925bcc8930858bb50553c5031b360613` |
| 更新前 `init_boot-extroot.img`（v2/v3/v4 共用，回滚目标） | `32e7574739fb1b2303fd8acd31a2d4ac9de1507f0de24c45400a7d2df4c43f9c`（未改动） |
| 新镜像 `init_boot-extroot-earlylog.img` | 8,388,608 字节，SHA-256 `fb1f9af7921ccf6030f81fe6f80d437e97930eb28b6635afe63c320c14d991e4` |

输出位置（内容相同）：

- `$WORKSPACE/releases/local-initboot-earlylog/`
  - `init_boot-extroot-earlylog.img`
  - `SHA256SUMS`（`fb1f9af7...  init_boot-extroot-earlylog.img`）
  - `init-boot-extroot-earlylog/`：evidence（`init_boot-verify.txt`、`init_boot-header.txt`、`template-header.txt`、`init-boot-ramdisk.lz4`、`init-boot-extroot.txt`、`init_boot-unpacked/`、`init_boot-verification.txt`、`offline-validation.txt`、`SHA256SUMS`）
- `$WORKSPACE/releases/local-infiniti-v74-extroot-earlylog/`：上述同内容镜像副本（顶层 `SHA256SUMS` + `init-boot-extroot-earlylog/` evidence，两个目录 `diff -r` 一致）。

静态检查结果：

- `avbtool verify_image`：`vbmeta: Successfully verified footer and NONE vbmeta struct`；`init_boot: Successfully verified sha256 hash of ... for image of 3473408 bytes`。
- AVB 信息与模板一致：`Algorithm: NONE`、`Rollback Index: 0`、`Partition Name: init_boot`、`Salt: 1a1c270997284b1646b4cf03e571cfac6921a4062dfc978b1bfa35b0c49a2d71`、`Image Size: 3469312`→新 `3473408`；仅 `Digest` 随镜像内容更新（新 `7c4e273677410f06a7d5630b88507d4e5b78d0f9dce08c87d6da170e74ee7737`，模板 `831bbdc7...`）。
- `unpack_bootimg`：header v4，`kernel_size: 0`，`ramdisk size: 3465957`，无 cmdline/signature。
- 解包 ramdisk 与模板对比：`diff -rq` 仅报 `Only in ...: early-kmsg-reader` 与 `init` 不同；evidence `changed_ramdisk_files: ./init`、`added_ramdisk_files: ./early-kmsg-reader`；解包出的 `/init` 与源脚本 `cmp` 字节一致（含 12 处 `early-kmsg`），`/early-kmsg-reader` 与内嵌源码用同一命令重建的 ELF `cmp` 字节一致。
- 两次独立构建（输出与 `out/r2.img`）`cmp` 字节一致（可复现）；`SHA256SUMS` 在各目录 `sha256sum -c` 均 `OK`。
- 模板与已有 `releases/local-infiniti-v74-extroot-v4/init_boot-extroot.img`（`32e75747...`）哈希未变；未触碰其他 v74/extroot 产物。

## 5. 离线验证（WSL + qemu-user/宿主）

完整输出保存在 evidence 目录的 `offline-validation.txt`（2242 字节）：

- 语法：`bash -n`、宿主 `sh -n`、模板 busybox v1.37.0（`qemu-aarch64-static busybox sh -n`）均通过。
- 内嵌源码与打包 helper：从 `build-init-boot-extroot.sh` 提取内嵌 C 源码，用相同 clang 命令重建，`cmp` 与解包出的 `/early-kmsg-reader` 字节一致（SHA-256 `ec70c34a...`）。
- helper 读取行为（aarch64 打包二进制经 `qemu-aarch64-static`，以及同源码编译的 x86_64 宿主 static-pie 二进制）：
  - 伪造 `/dev/kmsg` FIFO + 继承 fd 9：先写 ready 标记，再逐条立即写入记录；删除正在运行的 helper 二进制后，继续写入的记录仍被追加（模拟 `switch_root` 丢弃 ramdisk）；
  - 未提供 fd 9 时 helper 返回 1；
  - 源码同时支持 aarch64/x86_64 裸系统调用，两种构建均可运行。
- 父 shell 逻辑（从打包 `/init` 提取日志块，替换 `/newroot`、`/early-kmsg-reader`、`/dev/kmsg` 路径并用 stub `mount`/`mark`/`dmesg` 在本地目录模拟）：
  - 正常路径：根 ro→rw，日志含 start、初始 dmesg、follow、`early-kmsg reader following (pid N)` 及伪造记录；`extroot early kmsg log -> ... (pid N)` 标记写出；父 shell 结束后 fd 9 已关闭；
  - 追加日志中已有旧启动的 `reader following` 标记时，仍能等到本次新标记（不会误判）；
  - helper 立即退出（僵尸）：`/proc/<pid>/stat` 状态 `Z` 被判死，输出 `reader exited; root back ro`，先 `sync` 再 `remount,ro`；
  - helper 缺失：`unavailable on /newroot; root back ro`，根回到 ro；
  - remount rw 失败：`could not remount /newroot rw`，根保持 ro，脚本返回 0 继续；
  - 五种用例全部通过（`ALL-OFFLINE-TESTS-PASSED`）。
- 说明：真机为原生 aarch64；WSL 以 qemu-user 运行 aarch64 helper，内核接口语义相同；未做真机验证。

## 6. 风险与权衡

- **根保持 rw 与 systemd-fsck-root 被跳过（重要行为变化，debug-only 权衡）**：
  - 后台 helper 在整个启动期需要向已打开的 append fd 写入，因此不能在 logger 启动后 remount ro（ro 下写入会失败）。正常路径在 rescue/trial/根有效性检查全部通过后 remount rw 并保持 rw 交给 systemd；rescue 在 logger 启动前保持原有 ro 行为；若 logger 启动后触发 rescue（如缺少 stock firmware），根保持 rw。
  - 之前脚本把根以 ro 交给 systemd，`systemd-fsck-root.service` 的 `ConditionPathIsReadWrite=!/` 在根只读时成立，因此会运行根文件系统检查；现在根以 rw 交给 systemd，该条件不成立，**systemd-fsck-root 被确定地跳过，不再执行根 fsck**（systemd 也不会再做 ro→rw remount）。这是为在挂死/异常重启场景保住早期日志而接受的 **debug-only extroot 变体** 权衡：目标机器本来就会异常重启，没有早期日志就无法排障；代价是异常重启后不会自动 fsck 根，长期使用有 ext4 不一致风险。因此该变体只用于调试/取证，日常或正式系统不要使用；若后续需要长期使用，可改为写入 SSD 上独立分区/独立文件系统或保留 ro handoff 由用户态服务在 systemd 内持久化。
  - 回退路径（remount 失败、目录/日志打开/`/dev/kmsg`/helper 不可用、helper 未存活或未 ready）会关闭 fd 9、必要时 `kill` 残留 helper、先 `sync` 再 `mount -o remount,ro /newroot`，恢复原有 ro handoff；此时 `ConditionPathIsReadWrite=!/` 成立，systemd-fsck-root 照常运行。
  - 需真机回归确认 systemd 启动无异常，并知悉异常重启后根 fsck 被跳过。
- **持久性边界**：起始标记 + 初始 dmesg 后执行了 `sync`；后续 helper 追加只进入页缓存，依赖 ext4 默认 5 s journal commit 落盘。系统在 5 s 内瞬间断电或硬死时，最近 ≤5 s 的新记录可能丢失。helper 刻意不做 `fsync`（此前疑似 fsync 导致挂起）；若需更强保证需 O_SYNC/周期 sync，超出本次范围。
- **日志重复与增长**：helper 从环形缓冲起点回放，初始 dmesg 与 follow 段重复一次；日志无轮转/大小上限，debug 内核日志量大时文件会持续增长，建议复现后及时拷贝/清理。若 systemd 后续在 `/var` 上挂载其他文件系统，已打开 fd 仍写入根文件系统原 inode，路径可能被新挂载遮盖。
- **读取器进程**：helper 不是 systemd 管理的服务，常驻到关机；关机时 systemd 重挂 ro 或终止进程会导致写入失败/退避，不影响关机。若 helper 因异常信号退出，日志停止更新但系统正常运行；helper 自身对 `EPIPE`/`EINTR`/`EAGAIN` 有退避重试，但设备持续不可写/读错误超过重试上限仍可能退出。
- **跨启动 marker 判断**：parent 用追加日志中 `reader following` 行计数确认本次 ready；若日志文件被外部轮转/截断，计数判断仍会看到新写入行，正常；若 helper 打开 `/dev/kmsg` 后立即被杀死且未写 marker，会按失败回退 ro。
- **权限/可用性**：依赖 PID 1 root 可读 `/dev/kmsg` 与 `/newroot` 可写；不可用时按 §2.1 降级并输出 kmsg 标记。
- **未改动 systemd capture service**：两套日志可并存，可能重复写入；后续可评估停用原服务或将其指向新日志。
- **未真机验证**：早期 USB 枚举、SOCCP/PMIC GLINK、外置根挂载、`switch_root`/systemd 交互、helper 在真机早期 initramfs 的加载（static PIE）与 rw 根行为均需真机测试。

## 7. 真机闪写步骤（仅文档，未执行）

> 前提：先按 `docs/FLASHING.md` / `notes/external-usb-root.md` 备份当前 boot chain 并校验 SHA-256；**只在 Android root shell 写 `init_boot_b`，不写 `init_boot_a`、不写当前 Android 槽、不写 `persist`/`modemst`/分区表、不接受格式化提示**。外置 SSD 插入 Android 后先按 `external-usb-root.md` §6.1 卸载/eject `denial`（`sm list-volumes all` → `sm unmount public:...` 或设置中弹出），再重启进入 Denial。

1. 将新镜像推到设备（例如 `/data/local/tmp/`，路径自定），在 Android root shell 确认目标分区与哈希：

```sh
su -
ls -l /dev/block/by-name/init_boot_a /dev/block/by-name/init_boot_b
sha256sum /data/local/tmp/init_boot-extroot-earlylog.img
# 期望：fb1f9af7921ccf6030f81fe6f80d437e97930eb28b6635afe63c320c14d991e4
```

2. 仅写 B 槽（A 槽完全不动）：

```sh
dd if=/data/local/tmp/init_boot-extroot-earlylog.img of=/dev/block/by-name/init_boot_b bs=4096 conv=fsync
sync
sha256sum /dev/block/by-name/init_boot_b
# 期望：fb1f9af7921ccf6030f81fe6f80d437e97930eb28b6635afe63c320c14d991e4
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
grep -aE 'early-kmsg start|early-kmsg follow|early-kmsg reader following|phone-init: extroot early kmsg log|extroot found denial|starting systemd|Kernel panic|Call trace' \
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
- WSL 临时产物保留在 `$WORKSPACE/tmp-m81/`（脚本副本、`out/` 构建/验证/离线测试输出、`offline/` 测试目录）；旧 M79 临时产物保留在 `$WORKSPACE/tmp-m79/`；输出在 `$WORKSPACE/releases/local-initboot-earlylog/` 及镜像目录 `$WORKSPACE/releases/local-infiniti-v74-extroot-earlylog/`。
- helper 内嵌源码位于 `build-init-boot-extroot.sh`（scope 仅允许三个文件）；若后续需要单独源文件测试/维护，可再拆出但需更新 scope 与构建脚本。
