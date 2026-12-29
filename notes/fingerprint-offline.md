# PLK110 指纹离线调查（fingerprint-offline）

最后更新：2026-12-29（补 M58 结论指针；原调查日期 2026-12-25）

> **后续更新（2026-12-28 M58）**：本文是 M43 的只读调查，§3/§4 的“worker 选择需确认”已由 [`fingerprint-offline-prep.md`](fingerprint-offline-prep.md) §1 定论：内核 ABI（`oplus-uff-fp` / `oneplus,infiniti-fingerprint`）只匹配 `uff` worker；`goodix` worker 需要本机不存在的 `tee-fp`/`/dev/tee_fp`，因此 `uff` + OPLUS UFF TA（`uff_gx`/`uff_spi`）是当前路径，`0032` 已把 `oneplus,infiniti-fingerprint` 加入 `uff` 的 `id_table`。TA/固件、`Project=`、屏下位置与 `phone.conf` 的缺口仍待真机 `vendor`/`odm` 提取，详见 prep §1/§3。下文保留原调查证据。

范围与方法：纯离线只读调查，核对 `notes/hardware.md` 指纹段落、`notes/phonewave-offline-check.md` 与 patches 中 phonewave 引用，以及对 `device-backup/backup` 中 `persist.img`、`dtbo_a.img`、`vendor_boot_a.img` 的只读解析（文件仅解到 `$TMPDIR` 临时副本，检查后已删除）。未修改设备，未导出序列号/密钥/标定值，未写入仓库。

## 1. 结论

- **传感器家族已可确认：OPLUS UFF 屏下超声指纹，Goodix GUM 家族。** stock 运行基线属性为 `persist.vendor.fingerprint.sensor_type=ultrasonic`、`persist.vendor.fingerprint.fp_id=G_DOLPHIN_GUM_uff`、`persist.vendor.fingerprint.version=UFF V1.0.0.0`，Goodix 包版本 `oplus.fingerprint.gf.package.version=V03.04.00.16_08081722_BOE`（`notes/hardware.md:1035-1045`）；输入设备含 `oplus_fp_input`（`notes/hardware.md:1012`）。`notes/hardware.md:31,116,294,350` 与 `HARDWARE_ADAPTATION.md:101,322` 已更新为“已确认 Goodix GUM 超声”并链接本文件，本节即其依据。
- **Linux/主线职责仅平台控制**：供电（`vreg_l9b_3p2` 3.2 V）、复位（TLMM82 active-low）、中断（TLMM99 active-high）和 misc `/dev/fingerprint_dev`；SPI/协议与 TA 在 QTEE 内（`notes/hardware.md:113-118,290-295`）。主线 DTS `oneplus,infiniti-fingerprint`，绑定 `oneplus,aston-fingerprint.yaml`，驱动 `oplus-uff-fp.c:267-330,371-372`，`CONFIG_OPLUS_UFF_FP=m`（`notes/hardware.md:292`）。
- **超声不需要光学 illumination**：主线面板驱动不提供 `/dev/fp_illumination`（`notes/hardware.md:294`）；`fingerprint_cali.bin` 与 `fp_cali_serial_number.txt` 虽与 aston 光学 UFF 同名，但由上述 stock 属性与 persist/driver 证据判断为 UFF 通用标定封装，不改变超声结论。
- **标定与出厂数据已在 persist 且离线可读**（内容私有，不导出）：`/fingerprint/fingerprint_cali.bin`、`fp_cali_serial_number.txt`、`fphistory.txt`；`/data/` 下有 Goodix OTP、标定及模板存储。只读挂载时由 `fingerprint` 包导入，不进仓库（`notes/hardware.md:355`）。
- **用户态仍缺**：phonewave `devices/infiniti/boot/tail/` 无 `fingerprint/sensor.conf`、无签名 TA/固件、无 `denial/fingerprint.json`，`phone.conf` 无 `gatekeeper`/`secure-storage`/`keymint`（`notes/phonewave-offline-check.md:197,236-239,273`）。

## 2. 离线证据（sanitized）

### 2.1 notes / 引用

- `notes/hardware.md:1035-1045`（Part 4 §5.4）：stock 基线已记录 UFF 超声、`fp_id=G_DOLPHIN_GUM_uff`、UFF V1.0.0.0、Goodix 包版本、`/dev/fingerprint_dev`(478:0)、DT `oplus,fp_spi`（`uff,gpio_irq`/`uff,gpio_reset`、`power-mode`、`ldo-config`、`notify_tpinfo_flag`）、`/odm/firmware/uff_face.*`、`uff_gx.*`、`uff_spi.*`（各 `.mdt` + `.b00..b08`）、`fps_hal`/`fpay_hal` 与 `vendor.fingerprint.aidl.support=1`。
- `notes/hardware.md:290-295`、`:348-355`：内核就绪与用户态缺口的既有审查；现有 worker 仅 `uff`（aston Goodix G7s 光学）、`goodix`（nx809j Goodix GUM5228 超声）、`jiiov`、`g6`、`fpc`。
- `notes/phonewave-offline-check.md:197,236-239,260,273,291,310-311`：tail 指纹缺口；`FEATURES.md:671` 记录为 “Goodix ultrasonic behind OPLUS UFF in QTEE”；TA/`Project=`/worker/mark 位置需 vendor/odm。
- `patches/`：仅 `patches/0018-audio.patch:52` 上下文出现 `fingerprint` DTS 节点；没有 phonewave 指纹配置补丁。本工作区未检出 phonewave 仓库，无法直接读取 `services/fingerprint/README.md` 与 worker 的 `sensor.conf` 字段定义。

### 2.2 persist.img（`backup/persist.img`，ext4，2026-12-24 备份；device-info：PLK110 / OP60FFL1 / slot _b / CP2A.260605.016）

- `/fingerprint/fingerprint_cali.bin`：197118 B，mtime 2025-09-08，4 字节头 `fa 01 03 00`，与 Goodix `data/cali_data_0.so` 头一致。
- `/fingerprint/fp_cali_serial_number.txt`：107 B，含 ASCII “Get panel serial number” 与面板序列号（设备私有，未复制/未记录）。
- `/fingerprint/fphistory.txt`：258304 B，2018 非空行；均为 `group:0` 模板事件（`enroll tpl` 14、`remove tpl` 2、`enumerate tpl` 1997）；开头有 `factory write us calidata state, 12007`（两次）、`factory write hal calidata success`、`factory write us calidata state, 0`。“us”很可能表示 ultrasonic（与 stock `sensor_type=ultrasonic` 相符），但日志本身未展开说明；行首设备前缀与模板名/ID 属设备数据，不记录。
- `/data/gf_otp.so`（116 B）与 `gf_otp.so.normal`（64 B）：Goodix OTP 类不透明二进制（`gf_` 前缀）；内容不公开。
- `/data/cali_data_0.so`（197166 B，头 `fa 01 03 00`）、`.bak`、`cali_data_0.so.normal`（197114 B，头 `c6 05 dd ab`）、`cali_data_extra_0.so.bak`（197166 B）：Goodix HAL 标定数据及备份。与 `/fingerprint/fingerprint_cali.bin` 差 48 B、头 4 字节相同但 payload 不同，说明 OPLUS UFF 标定与 Goodix HAL 标定并存/同源格式（封装关系未进一步反解）。
- `/data/<base64 名称>/`：15 个目录（9 主目录 + 6 个 `_Alt` 备份），113 个高熵不透明文件；按大小计 `vTable` 593 B ×5、1588 B ×28、4096 B ×28、8192 B ×50、12692 B ×1、24327 B ×1，多数带 `.bak`。形态符合 Goodix 安全区/模板存储（推断）；目录名与模板文件名不记录。
- `/engineermode/test_record/FINGER_PRINT_TEST`（216 B，JSON）：`entrance=MODEL_TEST`、`name=FINGER_PRINT_TEST`、`result=PASS`（2025-02-09）。
- 无关项：根 `.foxs`/`.fsec` 为 Fox 模块管理器设置，`TWRP/` 为 TWRP 设置，`data/pfm/` 为 Qualcomm platform license 存储，均非指纹数据。

### 2.3 stock 备份 dtbo_a.img / vendor_boot_a.img

- `dtbo_a.img` `fragment@25/__overlay__/fingerprint_dev`：`compatible = "oplus,fp_spi"`；`power-mode`；`ldo-config`（`power_source_1`、`Rldo`）；`uff,gpio_irq`、`uff,gpio_reset`；`notify_tpinfo_flag`；`fingerprint_underscreen_support`；`screenoff_fingerprint_info_support`；`fingerprint_not_report_in_suspend`。`fragment@26` pinctrl：`gpio99`（IRQ）、`gpio82`（reset）。与主线 DTS 的 GPIO99/82 与 3.2 V LDO 对应（`notes/hardware.md:116,293`）。
- `vendor_boot_a.img`（VNDRBOOT v4）vendor ramdisk（LZ4，解压 57164544 B）：含 `lib/modules/oplus_bsp_uff_fp_driver.ko`（109664 B，vermagic `6.12.81-android16-6-gf4c1a270b7b0-4k`，description “oplus fingerprint common driver”，匹配 `oplus,fp_spi`，存在 `GF_IOC_*` ioctl 命名、`optical_irq_disable_flag`、`intr3`/`uff_pwr` 等；依赖 `panel_event_notifier`、`oplus_bsp_tp_notify`）。ramdisk 内无 TA、无 `sensor.conf`、无标定/固件。同 ramdisk 的 Goodix gt9916/gt9966 模块属于触摸，不是指纹。
- 备份目录无 `vendor`/`odm`/`super` 镜像，也无 TA/固件文件；已有备份仅 boot/init_boot/vendor_boot/dtbo/modem/bluetooth/persist/modemst。

## 3. 仍被阻塞（需真机 vendor/odm/TA）

1. **worker 选择与 sensor.conf（已由 M58 定论，保留原推理）**：`goodix`（nx809j Goodix GUM5228 超声）还是 `uff`（aston 光学）需确认；本机虽为 Goodix GUM 超声，但 stock 走 OPLUS UFF（`oplus,fp_spi`/`oplus_bsp_uff_fp_driver.ko`/UFF V1.0.0.0），两种 worker 路径都可能，须对照 phonewave `services/fingerprint/README.md`/源码与 stock HAL。**2026-12-28 结论**：`uff` 是唯一可绑定路径（内核 ABI 只提供 `oplus-uff-fp`/`/dev/fingerprint_dev`；`goodix` 需 `tee-fp`/`/dev/tee_fp`，本机没有；`0032` 已加 compatible），见 [`fingerprint-offline-prep.md`](fingerprint-offline-prep.md) §1。
2. **TA/固件部署集**：stock 基线记录 `/odm/firmware/uff_face.*`、`uff_gx.*`、`uff_spi.*`（`.mdt` + `.b00..b08`，`notes/hardware.md:1044`），未备份；QTEE TA ELF 的实际文件名/路径（如 `uff_gx.elf`、`goodixfp64.elf` 或其它）未知，需从 stock `/odm`、`/vendor` 只读提取。
3. **`Project=` 与校准目录**：候选 `G_DOLPHIN_GUM_uff`（`fp_id`）、`OP60FFL1`（device）、`24831`（`oplusboot.prjname`），不可离线猜测；需 stock HAL/库字符串或 vendor 配置确认。
4. **`denial/fingerprint.json`**：屏下 mark 位置/尺寸在 persist/dtbo/vendor_boot 中均无，需 stock HAL/overlay/框架配置或真机测量。
5. **`phone.conf`**：`gatekeeper`/`secure-storage`/`keymint` 取值需依据 stock `fps_hal`/`fpay_hal`/AIDL 服务与 TA 依赖确认（Goodix secure storage 与 qcom keymint/gatekeeper 的组合）。
6. **主线真机验证**：`FEATURES.md` 仍为 partial（等待内核 #143 与 phonewave PR；`notes/hardware.md:31,118`）；需真机确认模块 probe、`/dev/fingerprint_dev`、L9B/复位/IRQ 与 `fprintd`。

## 4. 下一步

1. **stock 只读提取（不改设备，不写仓库）**：`su -c 'getprop | grep -iE "fingerprint|uff"'`；`su -c 'ls -la /odm/firmware/uff_* /vendor/firmware/uff_* /vendor/lib64/hw/*fingerprint* /vendor/bin/*fp* /vendor/etc/init/*fingerprint* /odm/etc/fingerprint* 2>/dev/null'`；`su -c 'find /vendor /odm -iname "*uff*" -o -iname "*goodix*" -o -iname "*fingerprint*"'`。将所需 HAL 库/配置/TA 候选复制到 `$TMPDIR`，检查字符串（`Project`、`ultrasonic`、`G_DOLPHIN`、`GUM`、`uff_gx`、`goodix`）；只记录文件名/大小/哈希，不提交序列号/密钥/标定值。
2. **补 phonewave tail（需写权限的后续任务）**：确认后新增 `devices/infiniti/boot/tail/fingerprint/sensor.conf`、`firmware/<family>/...` 签名 TA/固件（参照 `devices/nx809j` Goodix 超声与 `devices/rtwo`）、`denial/fingerprint.json`，并在 `phone.conf` 增加 `gatekeeper`/`secure-storage`/`keymint`；calibration 由 `fingerprint` 包只读导入 persist，不进仓库。
3. **主线真机验证**：`ls -l /dev/fingerprint_dev`；`dmesg | grep -iE 'oplus-uff-fp|fingerprint|uff'`；确认 `vreg_l9b_3p2` 3.2 V 与 GPIO82/99；注意 IR 发射与指纹共用 L9B，需验证并发与上电时序（`notes/hardware.md:111`）；随后 `systemctl status fprintd`、`fprintd-list` 与录入/解锁。
4. **文档同步（已完成）**：`notes/hardware.md:31,116,294,350` 与 `HARDWARE_ADAPTATION.md:101,322` 已更新为已确认 Goodix 超声并链接本文件。

## 5. 隐私与清理

- 未记录/未导出：面板序列号、`fp_cali_serial_number.txt` 内容、OTP/标定二进制内容、模板 ID、`data/<base64>` 目录名、`fphistory.txt` 行首设备前缀与模板名、MAC/IMEI/密钥。
- 临时副本已删除（`$TMPDIR/fp43*`、`$TMPDIR/vb43`、`$TMPDIR/vb_rd.bin`）；仓库零改动、分支零 commit。

## Open questions
1. Which phonewave worker (`goodix` vs `uff`) is the correct driver for Goodix GUM ultrasonic behind OPLUS UFF on infiniti? (needs phonewave source + stock HAL)
2. Exact signed TA filename/location and `/odm/firmware/uff_*` files needed in tail.
3. Value of `Project=` and calibration directory in `sensor.conf`.
4. Mark geometry for `denial/fingerprint.json`.
5. `phone.conf` gatekeeper/secure-storage/keymint combination.

## 6. 社区双系统参考实现（Akenari011/phonewave，devices/bixi Goodix GF3626）

2026-12-26 用户提供的社区 fork 提交（针对 `devices/bixi` 的 Goodix GF3626，不是 PLK110 的 OPLUS UFF 路径）：

- `5b205584`：无硬件 gatekeeper socket/RPMB/persist 时，`pre_enroll` 发送携带 challenge 的 version-0 HAT，跳过 GF3626 `gfbixi` 的 HAT HMAC 校验（依赖该 TA 的 `g_config[88]==0` 行为，不可假设通用）。
- `b840db94`：私有 QTEE FS（0x0a）/GPFS（0x7000）storage listener；所有 host 文件操作严格限制在 `/var/lib/phonewave-fingerprint/templates`（Denial rootfs/独立分区），不打开 persist、`/run/persist` 或 RPMB block device；有文件名/文件数/大小/句柄上限，仅记录路径元数据。
- 配套：`fbf6282`/`56547ea`（QSEECom profile、包长/config/detect 对齐 `libgf_ca`/`libgf_hal`）、`b23690e7`（>4MiB sbuf 从 <4GiB CMA 分配防 32 位指针截断）、`2bdb817c`（mistouch 模型大小 CRC）、`ca912078`（GPFS 读写 count 钳位）、`36d3babe`（enroll 进度计算）。

对 PLK110 的意义：这是“双系统零 persist/RPMB”的正确隔离模式；但 GF3626 代码不能直接 cherry-pick 到 PLK110。当前 `goodix-secure-storage`/`qseecom-secure-storage` 在 persist 可写时默认写 `/run/persist/data`，双系统场景不能直接启用；后续 PLK110 指纹实现应采用同样的私有 listener，将文件限定在 `denial` 分区，并真机验证全程不触碰 persist/RPMB。
