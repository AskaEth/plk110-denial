# OnePlus 15 (PLK110) Denial Mobile 刷机教程（daily / debug 双版本）

最后更新：2026-12-24

适用范围：OnePlus 15（PLK110，SM8850 / *kaanapali*，codename *infiniti*），使用 **Denial Mobile 官方 `init_boot` 安装器路线**。

> 刷机会清空 Android 数据（原厂没有 `denial` 分区，系统会写入 `userdata`）。刷机前请先完整备份并确认恢复路径。

## 1. 两个启动镜像版本

每次构建会生成两个 `boot.img`：

| 文件 | 版本 | 特点 | 用途 |
| --- | --- | --- | --- |
| `boot-daily.img` | 日用版 | 正常 Perpetua 内核配置；不自动打开 Type-C ACM 内核 console | 日常使用 |
| `boot-debug.img` | 调试版 | 日用配置 + `scripts/infiniti-debug.config`：pstore/ftrace、`PRINTK_CALLER`、较大内核日志缓冲区，以及 Type-C USB ACM 串口 console；保留全部模块，仅 ECM 默认不自动启用 | 首次启动/排障/收集日志 |

两个版本使用同一个 PLK110 原厂 `boot` 分区模板，AVB hash footer 和分区大小校验一致，只是内核配置不同。切换版本只需要重新刷入对应的 `boot-*.img`，无需重刷 `init_boot` 或 `userdata`。

### 1.1 关于 USB 网卡（ECM）的说明

Denial 的通用 `init_boot` 每次启动都会创建 USB gadget 组合：

- `acm.usb0`（USB CDC ACM 串口）
- `ecm.usb0`（USB 网卡 / ECM）

ECM 网卡由通用 `init_boot` 的早期用户态脚本创建。两个版本的驱动模块完整一致，区别只在启动时是否自动启用：

- **daily**：保留 `init_boot` 的 ECM 网卡，系统/救援模式通过它提供 `10.77.71.2` USB SSH 网络。
- **debug**：ECM 驱动仍完整编译在内核中（未移除任何模块），但启用了延迟分配（`CONFIG_USB_F_ECM_DEFER=y`）：在 root 写入 `1` 到 `/sys/module/usb_f_ecm/parameters/auto_enable` 之前，创建 `ecm.usb0` 会失败并被 `init_boot` 忽略，因此 **开机不会自动出现 USB 网卡**，只绑定 ACM 串口。需要时可在 Denial 系统中执行 `echo 1 > /sys/module/usb_f_ecm/parameters/auto_enable` 后手动通过 configfs 创建 ECM 功能。debug 版的 USB SSH 网络默认不可用，排障请走 Type-C 串口（rescue 仍提供 `ttyGS0` shell）和 fastboot。
- debug 内核额外启用 `CONFIG_USB_F_ACM_CONSOLE=y`，ACM gadget 创建后自动把 `ttyGS0` 注册为内核 console；bootargs 中包含 `console=ttyGS0`。

接上电脑后，daily 会同时看到一个 USB 串口（`/dev/ttyACM*` / COM 口）和一个 USB 网卡接口；debug 开机只会看到 USB 串口。

## 2. 刷机前准备

### 2.1 必须备份

- 当前槽位及 `fastboot getvar current-slot`（OnePlus 15 为 A/B 双槽）
- 两个槽位的 `boot`、`init_boot`、`vendor_boot`、`dtbo` 分区（校验 SHA-256）
- Android 用户数据（刷入 `userdata.img` 会清空数据）
- 只读提取 `modem`、`bluetooth` 等原厂固件；不要写入这些分区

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

先校验所有文件：

```sh
sha256sum -c SHA256SUMS
# 对 boot-daily.img / boot-debug.img 使用构建输出的 SHA256SUMS 校验
```

### 2.3 安全边界

- 只操作**当前活动 slot** 的 `boot` 和 `init_boot`，另一个 slot 保持 Android 作为退路。
- 绝不刷写 `abl`、`xbl`、`aop`、`tz`、`hyp`、`keymaster`、`vbmeta`、`modem`、`bluetooth`、`persist`、`modemst` 或分区表。
- 不要手动切换 slot，不要擦除整个 UFS 或重分分区。

## 3. 刷入 boot 与 init_boot

在电脑上进入 fastboot（关机后按住电源键 + 音量下，或 `adb reboot bootloader`）。确认设备与槽位：

```sh
fastboot devices
fastboot getvar current-slot
```

选择版本刷入当前活动 slot（命令省略槽位后缀时，fastboot 自动写当前活动槽；也可以显式写成 `boot_a` / `boot_b`）：

```sh
# 日用版
fastboot flash boot boot-daily.img
# 或调试版
fastboot flash boot boot-debug.img

fastboot flash init_boot init_boot.img
fastboot reboot
```

说明：

- 只刷 `boot`（内核/tail）和 `init_boot`（Denial 早期用户态/安装器）。
- 当前手机如果运行的是 Android，刷入后原 Android 的 boot 链会被 Denial 替换；另一个 slot 仍保留 Android 可作退路（但加密数据可能受 TrustZone 密钥影响，刷前务必确认备份）。
- 如果 fastboot 拒绝直接写 `boot`/`init_boot`，按官方流程使用安装屏自带的 fastboot（见下一节）。

## 4. 首次启动与安装系统

1. 保持 USB 连接，手机重启后会进入 Denial 安装屏（此时设备从 `init_boot.img` 的早期用户态启动）。
2. 在电脑上确认安装屏 fastboot：

   ```sh
   fastboot getvar denial-install
   # 预期输出：denial-install: yes
   ```

3. 写入根文件系统到 `userdata`（本机没有 `denial` 分区）：

   ```sh
   fastboot flash userdata userdata.img
   ```

   也可以使用官方 `flash.sh`：

   ```sh
   sh flash.sh
   ```

4. （推荐）写入 SSH 公钥，之后可通过 USB/网络 SSH 登录：

   ```sh
   fastboot flash ssh-key ~/.ssh/id_ed25519.pub
   ```

5. 重启：

   ```sh
   fastboot reboot
   ```

6. 首次启动进入 Denial 设置界面：配置语言、Wi-Fi、时区、用户名、密码、锁屏 PIN 等；之后的验证按 [`FIRST_BOOT_CHECKLIST.md`](FIRST_BOOT_CHECKLIST.md) 和 [`../scripts/bringup-check.sh`](../scripts/bringup-check.sh) 执行。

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
6. 日志输出从 `init_boot` 成功创建 ACM gadget 后开始；CPU 第一条指令之前的日志保存在内核 ring buffer / pstore 中，之后可通过 `dmesg` 或持久化 pstore 读取（pstore 的 ramoops 专用内存区域仍需设备树节点支持）。

## 6. 恢复、回滚与重刷

### 6.1 进入救援/恢复路径

- 开启时按住音量键（从 bootloader 标志到安装屏出现）可进入 `init_boot` 的 rescue 模式；进入后可通过 `fastboot getvar denial-install` 确认。
- 安装屏/救援屏支持：

  ```sh
  fastboot oem restore boot
  fastboot oem restore init_boot
  ```

  用于恢复更新前保留的镜像（具体行为见 Denial 官方安装文档）。

### 6.2 恢复 Android 或切回日用版

- **从 debug 切回 daily**：只需刷回另一个 boot 镜像：

  ```sh
  fastboot flash boot boot-daily.img
  fastboot reboot
  ```

  `init_boot.img` 与 `userdata` 不需要改变。
- **恢复 Android boot**：用刷机前备份的原厂/Android `boot_<slot>.img` 与 `init_boot_<slot>.img` 写回当前 slot，或切换到另一个保留 Android 的 slot；注意 Android 的加密数据可能因 TrustZone 密钥变化无法解锁，需使用刷机前完整备份。
- **安装新版本/更新失败**：`init_boot` 的 trial/回滚机制会在连续启动失败后写回保留的内核；也可通过 rescue 的 `fastboot oem restore boot` 恢复。

## 7. 刷后验证清单

- [ ] 启动进入 Denial，无重启循环/黑屏（如需日志使用 `boot-debug.img` + Type-C 串口）
- [ ] `uname -a`：Perpetua 7.3.x，aarch64
- [ ] `dmesg`：无 Oops/BUG/panic、无关键固件加载失败、无 probe 失败
- [ ] DRM/面板/背光/触摸正常（AD296 面板验证）
- [ ] Wi-Fi、蓝牙、音频、基带/通话/数据、传感器、摄像头、充电、USB/DP
- [ ] 运行诊断脚本并保存结果（不要提交含序列号/MAC/IMEI 的原始日志）：

  ```sh
  sudo bash bringup-check.sh 2>&1 | tee /var/tmp/bringup-check-$(date +%Y%m%d-%H%M).log
  ```

- [ ] 重启一次确认可再次进入系统；确认救援屏/恢复路径可用

完整检查项见 [`FIRST_BOOT_CHECKLIST.md`](FIRST_BOOT_CHECKLIST.md)，硬件状态记录见 [`../HARDWARE_ADAPTATION.md`](../HARDWARE_ADAPTATION.md)。

## 8. 已知限制

- AD296 面板的部分序列（PWM mode2、big-DC、真实 gamma 校准数据）尚未移植；gamma 当前为占位，不建议开启。
- pstore/ramoops 需要设备树中增加 `ramoops` 保留内存节点后才能跨重启保存日志；当前未加入。
- Type-C 串口控制台在内核启动早期（`init_boot` 建立 ACM gadget 后）开始输出，不是 CPU 第一条指令；最早日志需 pstore/earlycon。
- 原厂固件哈希与上游 CPH2747 基线不同；`stock-firmware` 会给出警告但继续启动。
