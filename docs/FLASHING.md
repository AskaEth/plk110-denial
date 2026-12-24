# OnePlus 15 (PLK110) Denial Mobile 刷机教程（daily / debug 双版本）

最后更新：2026-12-24

适用范围：OnePlus 15（PLK110，SM8850 / *kaanapali*，codename *infiniti*），使用 Denial 官方手册 [Install on a phone](https://manual.denialwm.org/docs/install-on-a-phone/) 的 **官方 `init_boot` 安装器路线**。

> **官方发布状态**：OnePlus 15 目前尚未出现在官方手册的已发布设备表中；本项目的 `boot-*.img` 是自行构建的镜像。上游设备配置以 **CPH2747 / 项目号 `24863` / 槽位 A / 独立 `denial` 分区** 为基线；不同区域型号、槽位与分区布局可能不同，请以目标设备的实际型号、`current-slot` 与分区表为准，不要直接照抄上游的槽位后缀或 `denial` 命令。
>
> **数据风险**：刷机会替换当前活动槽上的 Android，并把 Denial 根文件系统写入 `denial` 或 `userdata`；没有 `denial` 分区时会清空 Android 用户数据。Denial 使用 TrustZone 保存锁定 PIN/密钥后，另一槽的 Android 加密数据也可能无法解锁。刷机前必须备份。

## 0. 刷机前快速检查

| 项目 | 通用要求 |
| --- | --- |
| 活动槽位 | OnePlus 15 使用 A/B 双槽，可能是 `a` 或 `b`。始终用 `fastboot getvar current-slot` 确认，只写**当前活动槽**；`fastboot flash boot` 不带后缀即写当前槽，也可显式写当前槽对应的 `boot_<slot>` / `init_boot_<slot>`。不要写另一槽或切换活动槽 |
| Boot 模板 | `boot-*.img` 必须使用与目标设备/目标槽匹配的原厂 `boot` 分区模板（分区大小、header 与 AVB 属性一致）；不要跨型号或跨槽套用模板 |
| `denial` 分区 | 以实际分区表为准。存在 `denial` 时根文件系统写入 `denial`；不存在时写入 `userdata`，会清空 Android 数据。不要自行创建或重分分区 |
| Bootloader | 必须保持解锁。本项目镜像使用无签名 AVB hash footer（算法 NONE）；不要重新上锁（可能拒绝启动并清数据） |
| 原厂固件 | 保留原厂固件分区；内核从启动槽的 `modem` 分区只读加载 ADSP/CDSP/modem/IPA 固件。tail 中的 `stock-firmware.conf` / `stock-firmware.sha256` 定义预期 release 与哈希：哈希不匹配只告警继续，缺少 required 文件会停在安装屏。不要写入或替换 `modem`、`super`、`persist` 等分区 |
| 备份 | 刷机前备份两个槽的 `boot`、`init_boot`、`vendor_boot`、`dtbo`，以及 `modem`、`bluetooth`、`persist`、`modemst1/2` 等分区，并另行备份 Android 用户数据；分区级备份不包含用户数据 |
| 更新渠道 | 系统与应用通过 `sudo pacman -Syu` 更新；本项目自定义 `boot-*.img` 不在 Denial 官方 Packages 签名源中，需要手动 fastboot 更新。请保留一份已知可用的 `boot-*.img` 以便恢复 |

## 1. 两个启动镜像版本

每次构建会生成两个 `boot.img`：

| 文件 | 版本 | 特点 | 用途 |
| --- | --- | --- | --- |
| `boot-daily.img` | 日用版 | 正常 Perpetua 内核配置；不自动打开 Type-C ACM 内核 console；自动启用 ECM USB 网卡 | 日常使用 |
| `boot-debug.img` | 调试版 | 日用配置 + `scripts/infiniti-debug.config`：pstore/ftrace、`PRINTK_CALLER`、较大内核日志缓冲区，Type-C USB ACM 串口 console；保留全部模块，仅 ECM 默认不自动启用 | 首次启动/排障/收集日志 |

两个版本使用相同的原厂 `boot` 分区模板特性，AVB hash footer、内核模块清单（各 969 个模块）和分区大小校验一致，只是内核配置和启动时的启用状态不同。切换版本只需要重新刷入对应的 `boot-*.img`，无需重刷 `init_boot` 或 `userdata`。

### 1.1 关于 USB 网卡（ECM）的说明

Denial 的通用 `init_boot` 每次启动都会尝试创建 USB gadget 组合：

- `acm.usb0`（USB CDC ACM 串口）
- `ecm.usb0`（USB 网卡 / ECM）

ECM 网卡由通用 `init_boot` 的早期用户态脚本创建。两个版本的驱动模块完整一致，区别只在启动时是否自动启用：

- **daily**：保留 `init_boot` 的 ECM 网卡，系统/救援模式通过它提供 `10.77.71.2` USB SSH 网络。
- **debug**：ECM 驱动仍完整编译在内核中（未移除任何模块），但启用了延迟分配（`CONFIG_USB_F_ECM_DEFER=y`）：在 root 通过 debugfs 写入 `1`（`echo 1 > /sys/kernel/debug/usb_f_ecm_auto_enable`，必要时先挂载 debugfs）之前，创建 `ecm.usb0` 会失败并被 `init_boot` 忽略，因此 **开机不会自动出现 USB 网卡**，只绑定 ACM 串口。需要时可在 Denial 系统中挂载 debugfs 并执行 `echo 1 > /sys/kernel/debug/usb_f_ecm_auto_enable`，再手动通过 configfs 创建 ECM 功能。debug 版的 USB SSH 网络默认不可用，排障请走 Type-C 串口（rescue 仍提供 `ttyGS0` shell）和 fastboot。
- debug 内核额外启用 `CONFIG_USB_F_ACM_CONSOLE=y`，ACM gadget 创建后自动把 `ttyGS0` 注册为内核 console；bootargs 中包含 `console=ttyGS0`。

接上电脑后，daily 会同时看到一个 USB 串口（`/dev/ttyACM*` / COM 口）和一个 USB 网卡接口；debug 开机只会看到 USB 串口。

## 2. 刷机前准备

### 2.1 解锁与备份

1. 确认 bootloader 已解锁。若未解锁，需要先用厂商方式解锁（会清空数据）。
2. 记录当前活动槽位并保存分区镜像（至少两个槽的 `boot`、`init_boot`、`vendor_boot`、`dtbo`，以及 `modem`、`bluetooth`、`persist`、`modemst1/2`），逐项校验 SHA-256。
3. 备份 Android 用户数据（照片、聊天、应用数据等）。没有 `denial` 分区时，Denial 根文件系统会写入 `userdata`，会清空其中的 Android 数据。
4. 保持 bootloader 解锁状态；刷入自定义 `boot-*.img` 后不要重新上锁。

### 2.2 需要的主机文件

- 设备专属 boot 镜像二选一：
  - `boot-daily.img`（日用）
  - `boot-debug.img`（调试/排障）
- Denial 官方通用安装介质（例如 `denial-mobile-2026.12.20.zip` 解压后）：
  - `init_boot.img`
  - `userdata.img`
  - `flash.sh`
  - `SHA256SUMS`
- 一台带 `fastboot` 的电脑（Linux/Windows/macOS 均可）

按官方流程校验所有文件（官方每个下载文件旁都有 `.sha256`）：

```sh
sha256sum -c denial-mobile-2026.12.20.zip.sha256
unzip denial-mobile-2026.12.20.zip
cd denial-mobile-2026.12.20 && sha256sum -c SHA256SUMS
# 对 boot-daily.img / boot-debug.img 使用构建输出的 SHA256SUMS 校验
```

### 2.3 固件要求

官方安装流程要求手机保留原厂固件分区（`modem`、`super` 等）。OnePlus 15 内核从**启动槽的 `modem` 分区**只读加载 ADSP、CDSP、modem、IPA 固件，从 tail 加载 GPU/Wi-Fi/蓝牙需要的一部分固件：

- tail 中的 `stock-firmware.conf` 使用上游基线 `release=Kaanapali.LA.1.0.r1-00850-STD.PROD-1`（CPH2747 基线）与 `required="adsp.mdt adsp_dtb.mdt"`；
- 不同区域型号或固件版本应使用与目标设备启动槽匹配的 `stock-firmware.sha256`；切换活动槽或升级固件后需重新核对/生成；
- 如果固件哈希不匹配，启动只打印警告并继续；如果缺少 required 文件，手机会停在安装屏并提示刷入对应 stock firmware；
- 不要写入或擦除 `modem`、`super`、`persist` 等分区，也不要从其他机型固件随意替换。

### 2.4 安全边界

- 只操作**当前活动 slot**（以 `fastboot getvar current-slot` 为准）的 `boot`、`init_boot`，以及 `denial` 或 `userdata`。另一槽保留原来的 Android 引导链，但由于 `userdata` 可能被覆盖且 TrustZone 密钥可能变化，不能把它当作完整的 Android 数据退路。
- 绝不刷写 `abl`、`xbl`、`aop`、`tz`、`hyp`、`keymaster`、`vbmeta`、`modem`、`bluetooth`、`persist`、`modemst` 或分区表。
- 不要手动切换 slot，不要擦除整个 UFS 或重新分区。

## 3. 首次安装流程（官方 `init_boot` 安装器）

### 3.1 写入 `boot` 和 `init_boot`（bootloader fastboot）

关机后按住电源键 + 音量下进入 bootloader fastboot（或 Android 中执行 `adb reboot bootloader`）。确认设备与槽位：

```sh
fastboot devices
fastboot getvar current-slot
# 输出示例：current-slot: a 或 b；以实际结果为准，不要写死槽位后缀
```

选择版本把自定义 boot 镜像和官方 `init_boot.img` 写入当前活动槽：

```sh
# 日用版
fastboot flash boot boot-daily.img
# 或调试版
fastboot flash boot boot-debug.img

fastboot flash init_boot init_boot.img
fastboot reboot
```

说明：

- 不带槽位后缀时，fastboot 写入当前活动槽；也可以显式写成当前槽对应的 `boot_a`/`boot_b`、`init_boot_a`/`init_boot_b`（按 `current-slot` 的结果）。**不要写另一槽，也不要切换活动槽**。
- OnePlus 15 的 bootloader fastboot 通常可写 `boot`/`init_boot`；如果 fastboot 拒绝写入，按官方说明需要用厂商自己的刷写方式完成这一次写入（此后内核更新可走安装屏 fastboot）。
- 写入的 `boot-*.img` 大小与目标槽原厂 boot 分区模板一致，AVB hash footer 与模板一致，只是内核配置不同。

### 3.2 安装屏 fastboot 写入根文件系统

1. 手机重启后因为尚无已安装系统，会进入 Denial **安装屏**（若手机没有停住，可在启动时从 bootloader 标志到安装屏出现期间按住音量键）。
2. 在电脑上确认当前是安装屏 fastboot，而不是 bootloader fastboot：

   ```sh
   fastboot getvar denial-install
   # 预期输出：denial-install: yes
   ```

3. 安装屏只接受这些命令：`flash userdata`（有 `denial` 分区时写 `denial`）、`flash package`、`flash ssh-key`、`flash boot`、`flash init_boot`、`oem restore boot` / `oem restore init_boot`、`reboot`。它不会写分区表，也不会写另一槽。

4. 写入根文件系统（没有 `denial` 分区时写入 `userdata`；会清空 Android 数据）：

   ```sh
   fastboot flash userdata userdata.img
   ```

   也可以使用官方 `flash.sh`（会等待安装屏出现、检测是否存在 `denial` 分区并自动选择 `userdata`/`denial`，还可安装额外 pacman 包后重启）：

   ```sh
   sh flash.sh
   ```

5. 如果设备没有 `denial` 分区，不要执行 `fastboot flash denial`。

### 3.3 SSH 公钥与重启

官方镜像默认只接受 SSH 公钥，不含任何 key；在离开安装屏前写入公钥（建议）：

```sh
fastboot flash ssh-key ~/.ssh/id_ed25519.pub
fastboot reboot
```

- 公钥会写入安装后系统中设置阶段创建的用户；之后可用 `ssh <用户名>@10.77.71.2`（USB）或手机 Wi-Fi 地址登录。
- 如果此时没写，之后也可以在启动时按住音量键进入安装屏再 `fastboot flash ssh-key`。
- 安装屏 SSH 账号为 `root@10.77.71.2`（rescue/安装环境）。

Google apps（Play Store / Play services）随镜像提供，Droidloom 在首次启动 Android 时自动启用；官方流程中不需要额外刷写（如需更新的 `droidloom-gapps-...pkg.tar.zst`，可在安装屏用 `fastboot flash package FILE.pkg.tar.zst`，或 `sh flash.sh PACKAGE...`）。

## 4. 首次启动与加密

1. 首次启动进入 Denial 设置：语言、Wi-Fi、时区、姓名、密码、锁屏 PIN、手机名称、可选恢复密钥、有指纹的机型还会录入指纹；Android 在设置完成后随当前会话启动。
2. 你的账号可以用密码执行 `sudo`。
3. 首次启动起，家目录与 Android 数据会用锁屏 PIN 加密：重启后只显示时间和 PIN 键盘，输入 PIN 后才解锁；Wi-Fi、蓝牙配对、指纹、短信、通话记录、系统日志也受同一密钥保护。没有设置 PIN 时会自动解锁。
4. 如果设备的 TrustZone Denial 暂不支持，设置会先警告并询问是否仅用 PIN 保管密钥；加密失败时会明确提示，可先不启用并在之后按官方 “Encrypt an existing install” 处理。
5. 可选的恢复密钥（48 位数字）可以绕过 TrustZone 打开数据；请离线保存，不要只存在手机上。设置时创建；之后也可在已安装系统中执行 `sudo phonewave-encryption recovery-key` 生成并打印，丢失 PIN 时可通过 SSH 用 `sudo phonewave-encryption recover` 恢复。
6. 另一槽 Android 的加密数据可能因 TrustZone 数据变化而无法解锁；如需保留 Android，请在刷机前完成数据备份。

## 5. 调试版：Type-C 串口控制台

`boot-debug.img` 会让通用 `init_boot` 创建的 `acm.usb0` 自动注册为内核串口控制台（`ttyGS0`）。使用步骤：

1. 用支持数据传输的 USB-C 线连接手机和电脑（不要用仅充电线）。
2. 在电脑上找串口设备：
   - Linux：`/dev/ttyACM0`（或 `dmesg | tail` 查看新出现的 `cdc_acm` 设备）
   - Windows：设备管理器中的 COM 口
3. 打开串口（CDC ACM 的波特率参数通常不影响数据，但一起设为 115200）：

   ```sh
   sudo picocom -b 115200 /dev/ttyACM0
   # 或
   screen /dev/ttyACM0 115200
   ```

4. 你会看到内核启动/运行时日志。debug 内核保留 ECM 驱动但默认延迟分配，主机上不会自动出现 USB 网卡接口，只出现 USB 串口。
5. 如果启动进入 rescue（例如没有系统/要求救援），`init_boot` 会在 `ttyGS0` 上提供交互 shell，可以通过同一个串口设备操作。debug 下 rescue 的 `10.77.71.2` USB SSH 网络不可用，请使用串口 shell 或 fastboot。
6. 日志输出从 `init_boot` 成功创建 ACM gadget 后开始；CPU 第一条指令之前的日志保存在内核 ring buffer / pstore 中，之后可通过 `dmesg` 或持久化 pstore 读取（ramoops 保留内存节点已通过补丁加入，持久化效果仍需真机验证）。

## 6. 开机失败时的日志获取与导出

刷机后如果无法正常启动，按失败发生阶段选择日志通道。建议上电前就接好 USB-C 数据线，并在主机端持续保存串口输出（例如 `picocom -b 115200 -g /tmp/ttyACM0.log /dev/ttyACM0` 或 `screen -L /dev/ttyACM0 115200`）。

### 6.1 内核已启动并进入 `init_boot` / rescue

适用现象：能看到安装屏/rescue 画面、`fastboot getvar denial-install` 返回 `yes`，或系统服务启动失败但内核未 panic。

- `init_boot` 创建的 `acm.usb0` 会注册 `ttyGS0` 内核 console；`boot-debug.img` 的日志可直接在主机串口看到。
- rescue 屏会在 `ttyGS0` 上提供交互 shell，并自动挂载 pstore。可在 rescue shell 中执行：

  ```sh
  ls -l /sys/fs/pstore
  cat /sys/fs/pstore/console-ramoops-0
  cat /sys/fs/pstore/dmesg-ramoops-0
  cat /sys/fs/pstore/pmsg-ramoops-0
  ```

- 导出方式：主机端保存的串口日志文件；或在系统可启动后执行 `sudo cp -a /sys/fs/pstore /var/tmp/pstore-$(date +%Y%m%d-%H%M)`，再通过 SSH/scp 或串口导出。
- daily 版 rescue 默认启用 ECM 网卡，可通过 `10.77.71.2` SSH；debug 版默认不启用 ECM，使用 Type-C 串口 shell。若安装屏阶段已写入 SSH 公钥，可在 rescue 中使用。

### 6.2 内核 oops / panic（ramoops 后端已注册）

适用现象：串口出现 Oops/BUG/panic、设备黑屏/无响应，无法进入系统。

- 项目已启用 pstore/ramoops，并在设备树中加入动态保留内存节点：2×512 KiB crash dump（`dmesg-ramoops-0/1`）、256 KiB console（`console-ramoops-0`）、1 MiB pmsg（`pmsg-ramoops-0`）。
- 当前 bootargs 含 `panic=0`，panic 时不会自动重启，串口可以继续看到 panic 输出；记录现场后手动强制重启（按键组合/重新上电）。
- 下次启动后读取并保存：

  ```sh
  cat /sys/module/ramoops/parameters/mem_size   # > 0 表示 ramoops 后端已注册
  ls -l /sys/fs/pstore
  sudo cp -a /sys/fs/pstore /var/tmp/pstore-$(date +%Y%m%d-%H%M)
  ```

  若系统无法进入但 rescue shell 可用，可直接在 rescue 中 `cat` `/sys/fs/pstore/*` 通过串口获取。
- ramoops 只能跨热重启/短复位保留；完全断电时间过长可能丢失。当前动态分配与持久化效果仍需真机验证；若 `mem_size` 不存在或为 0，说明 ramoops 未注册，早期日志无法恢复。

### 6.3 极早期失败（内核未到 ramoops probe，或 `init_boot` 未运行）

适用现象：刷机后完全黑屏/无串口输出，且 `fastboot getvar denial-install` 不可用，只能进入 bootloader 的 fastboot。

- 可能原因：FDT handoff 失败、极早期 panic、boot 镜像损坏等发生在 `init_boot` 与 ramoops probe 之前；设备内没有可用的日志通道。
- 处置：
  1. 用 bootloader fastboot 重新刷入已验证可用的 `boot-daily.img` 或 `boot-debug.img` 到当前活动槽恢复启动；不要写其他分区或切换槽位。
  2. 再次尝试时优先使用 `boot-debug.img`，上电前接好 Type-C 串口并让主机持续记录串口日志，配合调试配置的更大 log buffer 与 pstore 尽量覆盖早期阶段。
  3. 若需要定位极早期问题，只能调整内核配置/调试选项重新构建后复现；这类失败无法从设备存储中导出日志。

### 6.4 日志导出注意事项

- 不要反复盲目重启：先保存串口输出与 pstore 内容。
- pstore 文件正常读取不会删除记录；`rm` 会触发后端擦除，导出前不要删除 pstore 文件。
- 提交日志前删除序列号、MAC、IMEI/IMSI/ICCID、运营商账号等私有信息。

## 7. 更新、切换版本与回滚

### 7.1 系统更新

Denial 已安装系统的系统更新走 Arch 方式：

```sh
sudo pacman -Syu
```

它更新 Denial、应用、Droidloom 和设备服务；**不会更新内核和 `init_boot`**。内核和安装器的更新需要单独处理。

### 7.2 官方 Packages 内核更新与自动回滚

官方安装的系统通过 Packages 的 “Updates” 更新内核/启动镜像：

- Packages 会对照 Denial 签名列表校验更新，并在写入前保留当前镜像；
- 新镜像启动后需要 Denial 运行满一分钟才算通过；连续三次启动失败会自动写回保留镜像并在 Packages 中提示；
- Packages 中 “Go back” 也可以手动切回保留镜像；
- 这套机制只适用于通过 Packages 写入的官方版本。**本项目自定义的 `boot-daily.img` / `boot-debug.img` 不经过 Packages 签名仓库**，切换/更新需手动刷入（见 §7.3）。

### 7.3 手动切换/更新自定义 `boot` 镜像

官方推荐在已有系统时从**安装屏 fastboot** 更新内核（比 bootloader fastboot 更安全，且总是只写启动槽）：

1. 启动手机时从 bootloader 标志直到安装屏出现期间按住音量键，进入安装屏。
2. 在电脑上确认 `fastboot getvar denial-install` 返回 `yes`。
3. 刷入目标版本并重启：

   ```sh
   fastboot flash boot boot-daily.img    # 或 boot-debug.img
   fastboot reboot
   ```

   安装屏 fastboot 只写手机启动的这个槽（手机当前活动槽），并拒绝写另一槽；`init_boot.img` 和 `userdata` 不需要重新刷。如果安装屏无法进入，可从 bootloader fastboot 写入当前槽的 `boot`（`fastboot flash boot boot-*.img`）。

### 7.4 启动失败/恢复

- 如果 `phonewave-boot` 在更新时保留过镜像（安装屏会显示相应提示），启动时按住音量键进入安装屏后，可在 **5 秒内连按两次音量上键**恢复保留的内核（`boot`），**连按两次音量下键**恢复保留的 `init_boot`，随后自动重启。
- 也可在安装屏通过 USB 执行：

  ```sh
  fastboot oem restore boot
  fastboot oem restore init_boot
  ```

  这些命令只在保留了对应 previous 镜像时可用，并会通过 `boot-restore` 校验哈希、回读分区。手动 `fastboot flash boot` 不会自动生成保留副本。
- 如果内核完全无法启动、连安装屏也进不去，从 bootloader 自己的 fastboot 写回已知可用的 `boot` 镜像：

  ```sh
  fastboot flash boot boot-daily.img
  fastboot reboot
  ```

- 如果 bootloader fastboot 也不可用，需要厂商/EDL 恢复方式。

### 7.5 恢复 Android 或重装

- **切回日用版/调试版**：按 §7.3 只刷另一个 `boot-*.img` 即可；`init_boot` 与 `userdata` 不变。
- **恢复原来的 Android 引导链**：用刷机前备份的当前槽 `boot_<slot>.img` 与 `init_boot_<slot>.img` 写回当前槽。如果 `userdata` 已被 Denial 根文件系统覆盖，Android 数据需要此前的完整用户数据备份或重新刷机；另一槽的 Android 引导链虽仍在，但其加密数据可能因 TrustZone 密钥变化无法解锁。
- **重新安装/Starting over**：启动时按住音量键进入安装屏，再按 §3.2 安装；这会擦除已安装的 Denial 系统及其数据，重新执行 `fastboot flash userdata userdata.img` 即可清空并重装。

## 8. 刷后验证清单

- [ ] 启动进入 Denial，无重启循环/黑屏（如需日志使用 `boot-debug.img` + Type-C 串口）
- [ ] `uname -a`：Perpetua 7.3.x，aarch64
- [ ] `dmesg`：无 Oops/BUG/panic、无关键固件加载失败、无 probe 失败；检查 `stock-firmware` 是否告警
- [ ] 确认 `fastboot getvar current-slot` 与刷机前一致，未误写另一槽
- [ ] DRM/面板/背光/触摸正常（AD296 面板验证）
- [ ] Wi-Fi、蓝牙、音频、基带/通话/数据、传感器、摄像头、充电、USB/DP
- [ ] 运行诊断脚本并保存结果（不要提交含序列号/MAC/IMEI 的原始日志）：

  ```sh
  sudo bash bringup-check.sh 2>&1 | tee /var/tmp/bringup-check-$(date +%Y%m%d-%H%M).log
  ```

- [ ] 重启一次确认可再次进入系统；确认安装屏/恢复路径可用；设置锁屏 PIN 后验证重启解锁
- [ ] 确认已保存恢复密钥（如创建）且不在手机上单独存放

完整检查项见 [`FIRST_BOOT_CHECKLIST.md`](FIRST_BOOT_CHECKLIST.md)，硬件状态记录见 [`../HARDWARE_ADAPTATION.md`](../HARDWARE_ADAPTATION.md)。

## 9. 已知限制

- OnePlus 15 尚未进入 Denial 官方已发布设备表；本项目为本地适配构建，`boot-*.img` 为无签名 AVB hash footer，必须保持 bootloader 解锁。
- 没有 `denial` 分区时，`userdata` 会被写入 Denial 根文件系统，Android 数据会被清空；另一槽 Android 加密数据也可能受 TrustZone 变化影响。
- AD296 面板的部分序列（PWM mode2、big-DC、真实 gamma 校准数据）尚未移植；gamma 当前为占位，不建议开启。
- pstore/ramoops 已通过补丁 `0009`–`0011` 加入动态保留内存节点（区域布局与 stock 区域一致）；持久日志功能仍需真机验证。
- Type-C 串口控制台在内核启动早期（`init_boot` 建立 ACM gadget 后）开始输出，不是 CPU 第一条指令；最早日志需 pstore/earlycon。
- 上游 `stock-firmware.conf` 的 release 名称仍是 CPH2747 基线；不同区域/固件版本需使用匹配的 `stock-firmware.sha256`。固件哈希不匹配只警告继续，缺少 required 文件会停在安装屏并提示刷入 stock firmware；升级 Android/固件前需重新确认兼容性。
- 自定义 `boot-*.img` 不在 Packages 签名更新源中；自动 trial 回滚只适用于 Packages 写入的内核/`init_boot` 更新。
