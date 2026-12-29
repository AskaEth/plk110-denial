# PLK110 指纹离线准备（fingerprint-offline-prep）

最后更新：2026-12-29（修正基线引用：`phonewave-main-migration.md` 为 3 行重定向，内容在 `phonewave-offline-check.md` Part 3）

范围：纯离线只读调查与草稿准备；不连接真机、不刷写、不写 persist、不 `git push`。核对
`denialwm/phonewave` 上游 `main`（gh-proxy 克隆到 `$TMPDIR` 的临时副本，HEAD
`b9f1cb97106c1e85574c4fb02c92334f7c575656`，2026-12-28），并在
`a111eae5a5411f570d7da410e5da78fb593b4150`（`notes/phonewave-offline-check.md` Part 3
记录的 phonewave-main 基线；`notes/phonewave-main-migration.md` 现为指向该 Part 的 3 行重定向）
+ 已有补丁 `0003/0019/0021/0024..0029` 的临时克隆上做应用性与
`image/tests/phonewave-tail` 验证。WSL 的 `phonewave-main`/device-vault 未挂载到本
Termux 工作区，本次使用 gh-proxy 拉取的只读源码副本；本地只读备份可访问
`$HOME/storage/downloads/PLK110-denial/{backup,vendor-fw}`。
临时克隆、合成 fixture 和检查脚本全部在 `$TMPDIR/fp58`，任务结束删除。

## 1. 结论摘要

- **内核 ABI 只匹配 `uff` worker。** 主线 `devices/infiniti` DTS 的
  `oneplus,infiniti-fingerprint` 由 `oplus-uff-fp.c` 匹配，提供
  `/sys/bus/platform/drivers/oplus-uff-fp` 和 `/dev/fingerprint_dev`
  （`notes/hardware.md` §3.5、§5.4；`patches/0018-audio.patch:52` 仅上下文）。
  Upstream `uff` worker（`services/fingerprint/uff/uff-probe.c`）检查
  `/sys/bus/platform/drivers/oplus-uff-fp` 并操作 `/dev/fingerprint_dev`；
  `goodix` worker（`services/fingerprint/goodix/goodix-probe.c`）检查
  `/sys/bus/platform/drivers/tee-fp` 并操作 `/dev/tee_fp`，本机当前没有 `tee-fp`
  驱动/DT 节点，因此 `Worker=goodix` 与 `goodixfp64.elf` 路径当前不能绑定 PLK110
  （除非后续加 `tee-fp` 内核驱动，等价于放弃现有 UFF 平台路径）。
- **PLK110 是 Goodix GUM 超声指纹，但走 OPLUS UFF TA（`uff_gx`/`uff_spi`）。**
  Stock 基线：`sensor_type=ultrasonic`、`fp_id=G_DOLPHIN_GUM_uff`、
  `version=UFF V1.0.0.0`、`oplus.fingerprint.gf.package.version=...`，`/odm/firmware/`
  有 `uff_face.*`、`uff_gx.*`、`uff_spi.*`（`notes/hardware.md` §5.4，
  `notes/fingerprint-offline.md`）。当前 `uff-worker` 只加载 `uff_gx`
  （`prepare/verify/enroll`，`uff_probe.c:uff_run_device` 中
  `load_app(..., inspect?"uff_gx":"uff_spi", firmware)`；`identify` 才用 `uff_spi`），
  `uff_face` 未被 worker 使用。
- **Upstream `uff` 用户态有 4 个对 PLK110 的明确缺口**（均已在 `patches/0032-phonewave-infiniti-uff-fingerprint-prep.patch` 中处理或部分处理）：
  1. `services/fingerprint/uff/libfprint/uff.c` 的 `id_table` 只有
     `oplus-uff-fp` + `oneplus,aston-fingerprint`，没有
     `oneplus,infiniti-fingerprint`；fprintd 的 uff 驱动不会发现 PLK110 设备。
     0032 已加入该 compatible。
  2. `uff-service-worker.c` / `uff-probe.c` 的 `FingerprintTaConfig::init`
     （命令 2100）硬编码 aston 元数据：project `23861`、panel `BOE`、
     sensor `G_OPTICAL_G7s_uff`、state `unlocked`（`uff-probe.c:inspect_config`）。
     0032 将 project/panel/sensor 改为可由 tail `sensor.conf` 的
     `Project=`/`Panel=`/`Sensor=` 传入（helper 通过 `--project=`/`--panel=`/
     `--sensor=` 传给 worker），默认值仍为 aston 原值，保持向后兼容；
     `unlocked` 保持不变。
  3. `uff-service-worker.c` 要求 `uff_gx.elf` 文件大小**精确等于 14,426,200 字节**
     （当前代码 `st.st_size!=14426200` 即拒绝；基于 aston 的 factory 组装结果）。PLK110
     的 stock `uff_gx` 若组装后大小不同，必须先确认并在 worker 中调整校验（属于需
     stock blob 验证项）。
  4. `uff-worker` 自己的存储 listener 只允许固定的合成路径（见 §4）；
     `uff-probe.c` 的 factory command 包长度来自 aston factory CA
     （`uff-wire.h` 注释）；PLK110 的 UFF V1.0.0.0 TA 是否使用相同包长度/路径需真机
     日志和 stock 反推确认。
- **Goodix worker / secure-storage 不是 UFF 指纹的必需项。** Upstream
  `goodix-worker` 需要 `tee-fp`/`/dev/tee_fp`，其 GPFS 0x7000 还要靠
  `goodix-secure-storage`；`goodix-secure-storage` 会只读打开
  `/run/persist/data`，并以 O_RDWR 打开 `/dev/bsg/0:0:0:49476`。而 `uff-worker`
  在没有 `goodix-secure-storage` 时会自己注册 QTEE **FS 0x0a + GPFS 0x7000**
  两个 listener，目录固定为 `/var/lib/phonewave-fingerprint/secure-cache`，
  完全不访问 persist/RPMB。双系统零 persist/RPMB 场景下推荐路径 A（不启用
  `secure-storage=goodix`/`gatekeeper=goodix`/`keymint=qcom`，使用软件
  `phonewave-gatekeeper` 的 PIN，再叠加 persist 只读挂载 override）；详见 §4。
- **已准备草稿：** `devices/infiniti/boot/tail/fingerprint/sensor.conf`、
  `phone.conf` 注释、`systemd/system/run-persist.mount.d/10-readonly.conf`
  已放入 `0032`；`denial/fingerprint.json` 的 x/y/width/height 不能从现有备份/
  OTA 离线推断，草稿给在 §3.4，**未写入补丁**，避免把猜测坐标带入 tail。
- **未完成/真机未知：** stock signed `uff_gx` 二进制、TA 期望的
  project/panel/sensor 字符串、mark 几何、TA storage 路径清单、实际 `/dev/bsg`
  名称、Persist ro 对 Denial/Android 的影响、真机 UFF probe/enroll/unlock；
  详见 §6。

## 2. Phonewave 指纹用户态地图（upstream 当前）

### 2.1 驱动与 worker 选择

- `services/fingerprint/README.md` 列出 worker：`uff`（`uff_gx`，aston）、
  `goodix`（`goodixfp64`，nx809j/rtwo）、`goodix-sz`、`jiiov`、`g6`、`g3s`、
  `fpc`/`fpc-qtee`、`chipone`、`gf3626`。
- fprintd 的 libfprint `uff` 驱动（`services/fingerprint/uff/libfprint/uff.c`）用
  平台驱动 + DT compatible 匹配设备：
  - `oplus-uff-fp` + `oneplus,aston-fingerprint`（当前无 `infiniti`；0032 增补）；
  - `tee-fp` + `goodix,gum5228` / `jiiov,jv0307` / `goodix,g6` / `goodix,g3s` /
    `fpc,fpc1542` / `goodix,gf3626` / `egistec,et528` / `chipone,fpsensor`。
- `uff-worker` 的 `device_identity()` 要求
  `/sys/bus/platform/drivers/oplus-uff-fp` 目录存在，`uff_run_device()` 打开
  `/dev/fingerprint_dev` 并发送 `UFF_FP_IOC_ENABLE_POWER` /
  `UFF_FP_IOC_SET_STANDBY` / `UFF_FP_IOC_GET_STATE`（`include/linux/uff_fp.h`）。
  `CONFIG_OPLUS_UFF_FP=m` 与 `/dev/fingerprint_dev`（478:0）已在 `notes/hardware.md`
  §5.4 记录；PLK110 匹配 `uff` 路径。
- `goodix-worker` 的 `identity()` 要求
  `/sys/bus/platform/drivers/tee-fp`，打开 `/dev/tee_fp` 并发送
  `TEE_FP_IOC_*`（`include/linux/tee_fp.h`）；`goodix-probe.c:load()` 以
  `goodixfp64` 名称加载 ELF，worker 校验 `GOODIX_FIRMWARE_SIZE` 默认 `14180440`
  （`goodix-sz-worker` 为 `11280424`）。`goodix-worker-ops.c` 的完整 init 在
  偏移 `0xc8` 写入 `sensor.conf` 的 `Project=`（最长 31 字节，缺失直接 `-EINVAL`）。
- `uff-service-worker.c` 校验 `uff_gx.elf` 大小为 `14426200` 后加载；worker
  运行时以 `UFF_PROBE_LIBRARY` 复用 `uff-probe.c`，选项解析已在 0032 中补上
  `--project=`/`--panel=`/`--sensor=`。

### 2.2 sensor.conf 字段（helper + libfprint + worker 实际读取）

`services/fingerprint/uff/helper/src/main.rs` 解析 tail 的
`fingerprint/sensor.conf`（root-only，路径 `/run/phonewave-fingerprint/tail/...`）：

| 字段/组 | 读取者 | 说明 |
| --- | --- | --- |
| `[Sensor] Id` | libfprint `uff.c:load_sensor()` | fprintd 存指纹的 device ID（helper 不读） |
| `[Sensor] Name` | libfprint `uff.c` | 人类可读传感器名 |
| `[Sensor] Templates` | helper / libfprint | 1..20；`uff-worker` 实际只允许最多 5 个模板（`uff-service-worker.c` 检查 `count>5`/`old_count>=5`） |
| `[Sensor] Worker` | helper | 可执行名 `<Worker>-worker`（`/usr/lib/phonewave-fingerprint/...`） |
| `[Sensor] Firmware` | helper/libfprint | tail 内相对路径（禁止 `..`），必须是 root、无组/其他写、非空普通文件；UFF 为 `firmware/uff/uff_gx.elf` |
| `[Sensor] Project` | helper → worker `--project=` | 0032 起 UFF worker 用于 TA init project；Goodix worker 原有行为 |
| `[Sensor] Panel` | helper → worker `--panel=` | 0032 新增；UFF TA init 的 panel 字段（旧 worker 硬编码 `BOE`） |
| `[Sensor] Sensor` | helper → worker `--sensor=` | 0032 新增；UFF TA init 的 sensor 字段（旧 worker 硬编码 `G_OPTICAL_G7s_uff`） |
| `[Sensor] Contact` | helper | `presentation`（光学，需要 `Presentation` + `Illumination`）或 `touch`（超声，触摸屏报告 mark 内按压）或 `sensor`（电容自 IRQ）；PLK110 用 `touch` |
| `[Sensor] Presentation`/`Illumination` | helper | 仅 `Contact=presentation` 需要；超声不需要 `/dev/fp_illumination`（主线面板驱动无此节点，`notes/hardware.md:294`） |
| `[Sensor] Warm` | helper | 仅 goodix worker 支持 warm rest；UFF worker 没有 `UFW1 resting` 记录，建议 UFF 不设 |
| `[Calibration] Partition`/`Files` | `services/fingerprint/uff/calibration` | `Partition` 须 `[a-z0-9_]+`；`Files` 以 `;` 分隔，普通文件安装为 0400，目录（末尾 `/`）递归复制；只在 `/var/lib/phonewave-fingerprint/calibration` 不存在时运行一次 |

`phonewave-fingerprint-calibration.service` 以 `unshare --mount --propagation private`
运行；如果分区已由 `run-persist.mount` 挂载则直接读该挂载点，否则在私有 mount
namespace 里 `mount -o ro,noload /dev/disk/by-partlabel/<Partition>`；UFF worker
在 `uff-probe.c:load_factory_calibration()` 读取
`/var/lib/phonewave-fingerprint/calibration/fingerprint_cali.bin`（要求 root、无组/
其他权限、<=4 MiB）并分块 1 MiB 发给 TA 命令 0x15。`fp_cali_serial_number.txt` 只
被 calibration 服务复制，当前 worker 代码不读它。

### 2.3 phone.conf 与 tail-units（与指纹相关）

- `services/fingerprint/tail-units`：
  - `fingerprint/sensor.conf:Worker=<...>` → 对 `g3s`/`g6`/`gf3626`/`fpc`/
    `fpc-qtee`/`chipone` 启动 resident 服务；**`Worker=uff` 与 `Worker=goodix`
    没有 resident 单元**（按需由 helper 启动一次性 worker；goodix 可自行 warm socket）。
  - `secure-storage=goodix` → `goodix-secure-storage.service`（并加入
    `fprintd.service.requires`）。
  - `gatekeeper=goodix` → `goodix-gatekeeper.socket`（`/run/gatekeeper/worker.sock`）。
- KEYMINT：`services/keymint/disk-keymint/README.md` 与 `system/tail-units`：
  - `keymint=qcom` = Qualcomm OneKeyMint（SM8850/Kaanapali 的 kmr-wire，经
    `/dev/tee0`，`qcom-onekm-keymint-setup.service` + `qcom-onekm-keymint-disk.socket`，
    另 `phonewave-keymint` 的 `qcom-keymint` 包提供 `/run/keymint/worker.sock` 代理）；
    OneKeyMint 不发送 SetBootInfo，不需要 `keymint.conf`。
  - `keymint=qcom-qti` = 旧 SM8550 的 numbered-CBOR QTI，需要
    `qcom-qti-keymint-setup.service`（`Requires=goodix-secure-storage.service`）和
    `keymint.conf`（Android 版本/补丁/设备身份，来自 stock `build.prop`/vbmeta）。
  - `keymint=qcom-qseecom` = SM8350/SM6225 的 QSEECOM 变体。
  - PLK110 是 SM8850，若将来启用 KeyMint，候选是 `keymint=qcom`（OneKeyMint）；
    它会要求 `goodix-secure-storage.service` 已存在并运行（见 §4 的 persist/RPMB 代价）。
- `phonewave-gatekeeper` 软件 PIN 提供者（`services/pin/phonewave-gatekeeper`）由
  `50-phonewave.preset` 默认启用，监听 `/run/gatekeeper/software.sock`；硬件 provider
  （`/run/gatekeeper/worker.sock`）存在时优先，否则 Denial 使用软件 provider。
  因此不启用 `gatekeeper=goodix` 并不会让手机失去 PIN/指纹设置入口（仍需 Denial
  版本支持；真机验证）。

### 2.4 `run-persist.mount` 与 tail 的 systemd 路径

- `image/rootfs/usr/lib/systemd/system/run-persist.mount`：
  `What=/dev/disk/by-partlabel/persist`、`Where=/run/persist`、`Type=ext4`、
  `Options=rw,nosuid,nodev,noexec`；注释明确可在
  `/etc/systemd/system/run-persist.mount.d/` 覆盖 `Options=` 为 `ro...`。
- `image/initramfs/init`（约 234-235 行）在 switch_root 前把
  `/newroot/usr/lib/modules/$release/systemd/system` 复制到 `/run/systemd/system`。
  因此 tail 里的
  `devices/infiniti/boot/tail/systemd/system/run-persist.mount.d/10-readonly.conf`
  会变成 `/run/systemd/system/run-persist.mount.d/10-readonly.conf`，被 systemd
  作为 `run-persist.mount` 的 drop-in；0032 提供该文件：
  ```ini
  [Mount]
  Options=ro,noload,nosuid,nodev,noexec
  ```
  （`noload` 防止 ext4 日志回放；需要 device-mapper/内核接受该组合。）
- `image/tests/phonewave-tail` 会检查每个 `phone.conf` 行在
  `tail-units` 中有规则、规则引用的单元存在、tail 不自己链接包内单元；我们的注释行
  不参与匹配，新增 drop-in 是普通文件不触发链接检查。

## 3. Stock 资产、TA/固件文件名与提取命令

### 3.1 现有离线备份可提供什么

- `/data/.../PLK110-denial/backup/`：`boot_a/b`、`init_boot_a/b`、`dtbo_a/b`、
  `vendor_boot_a/b`、`modem_a/b`、`bluetooth_a/b`、`persist.img`、`modemst1/2.img`、
  `device-info.txt`、`SHA256SUMS`；**没有** `vendor`/`odm`/`super`/OTA 镜像，也没有
  TA/固件/`sensor.conf`。
- `persist.img`（只读）：`/fingerprint/fingerprint_cali.bin`（197118 B，4 字节头
  `fa 01 03 00`）、`/fingerprint/fp_cali_serial_number.txt`（107 B，含面板序列号，
  私有，不记录/不提交）、`/fingerprint/fphistory.txt`（258304 B）；`/data/gf_otp.so`、
  `gf_otp.so.normal`、`cali_data_0.so`、`.bak`、`.normal`、`cali_data_extra_0.so.bak`；
  `/data/<base64>/` 15 个 Goodix 模板目录（内容不公开）等（见 `fingerprint-offline.md`）。
- `dtbo_a.img` `fragment@25`：`fingerprint_dev` compatible `oplus,fp_spi`、IRQ GPIO99、
  reset GPIO82、3.2 V LDO；与主线 `oneplus,infiniti-fingerprint` 对应。
- `vendor_boot_a.img` vendor ramdisk（LZ4）：`lib/modules/oplus_bsp_uff_fp_driver.ko`
  （109,664 B，匹配 `oplus,fp_spi`，含 `GF_IOC_*`/`optical_irq_disable_flag` 等），
  不含 TA/`sensor.conf`/标定。

### 3.2 需要的 stock 文件（名称与目标位置）

| 目标 | 来源/名称 | 备注 |
| --- | --- | --- |
| signed UFF TA | stock `/odm/firmware/uff_gx.b00..b0N`（连同 `.mdt`；基线记录 `.mdt` + `.b00..b08`） | 当前 `uff-worker` 需组装成 `uff_gx.elf`，大小校验 `14426200`；只有 `uff_gx` 被 `prepare/verify/enroll` 加载 |
| （可选）`uff_spi` | `/odm/firmware/uff_spi.*` | 只有 `uff-probe --identify` 走 `uff_spi`；当前 helper/fprintd 常规路径不调用 `identify`；assembler 会一并组装 |
| （未使用）`uff_face` | `/odm/firmware/uff_face.*` | 当前 phonewave worker 不引用，不打包 |
| 标定 | persist `/fingerprint/fingerprint_cali.bin`、`fp_cali_serial_number.txt` | 由 `[Calibration] Partition=persist Files=...` 只读导入，不进仓库；UFF worker 只读 `fingerprint_cali.bin` |
| 设备属性/元数据 | stock props：`oplusboot.prjname`（基线记录 `24831`）、`persist.vendor.fingerprint.fp_id=G_DOLPHIN_GUM_uff`、`persist.vendor.fingerprint.sensor_type=ultrasonic`、`persist.vendor.fingerprint.version=UFF V1.0.0.0`、panel/DDIC | 用来确认 `Project=`/`Panel=`/`Sensor=`；`devices/infiniti/README.md`/`device.toml` 写 project 24863，存在 24831/24863 两个平台变体，需以实机 prop/TA 为准 |
| `denial/fingerprint.json` | stock overlay/framework/Denial 测量 | x/y/width/height 不在现有备份中；见 §3.4 |
| （若要 PIN/加密）`keymint.conf` | stock `/vendor/build.prop`/vbmeta 的 os_version/os_patchlevel/device 身份 | 仅 `keymint=qcom-qti`/`beanpod`/`qcom-qseecom` 需要；`keymint=qcom`（OneKeyMint/SM8850）不需要 |

### 3.3 Stock 只读提取与组装命令（后续在有真机/OTA 时执行，均不写设备）

从已 root 的 stock Android 只读拉取（不要 remount `/odm`，不要 `dd` 回写）：

```sh
# 只读列出/哈希/属性；输出留在 host $TMPDIR
adb shell su -c 'ls -l /odm/firmware/uff_* /vendor/firmware/*uff* 2>/dev/null'
adb shell su -c 'sha256sum /odm/firmware/uff_* 2>/dev/null'
adb shell su -c 'getprop | grep -iE "fingerprint|oplusboot\.prjname|ro\.product\.(model|device)|ro\.build\.version|ro\.vendor\.build|ro\.boot\.vbmeta"'

# 只拉取 UFF 分片（用 tar 流或逐文件 cat 到 $TMPDIR，不落仓库）
mkdir -p "$TMPDIR/fp-stock"
adb exec-out su -c 'tar -cf - -C /odm/firmware $(ls /odm/firmware | grep -E "^uff_(gx|spi|face)\.")' \
  > "$TMPDIR/fp-stock/uff.tar"
tar -tf "$TMPDIR/fp-stock/uff.tar"
tar -xf "$TMPDIR/fp-stock/uff.tar" -C "$TMPDIR/fp-stock"
```

若只有 OTA/`super.img`（WSL 或离线主机，全部只读/解到 `$TMPDIR`）：

```sh
# OTA payload.bin -> odm.img/vendor.img（工具只解包，不改 OTA）
payload-dumper-go -o "$TMPDIR/ota" payload.bin
ls "$TMPDIR/ota"
# 或 super.img（sparse 先 simg2img）：
# simg2img super.img "$TMPDIR/super.raw" && lpunpack "$TMPDIR/super.raw" "$TMPDIR/lp"
debugfs -R 'ls -l /firmware' "$TMPDIR/ota/odm.img"   # 只读列目录
debugfs -R 'dump /firmware/uff_gx.b00' "$TMPDIR/ota/odm.img"   # 其余 b01.. 同法
debugfs -R 'dump /firmware/uff_gx.mdt' "$TMPDIR/ota/odm.img"
```

组装（0032 已让脚本支持 `--source/--output`，不再依赖 aston vault 路径）：

```sh
python3 services/fingerprint/uff/build/assemble_firmware.py \
  --source "$TMPDIR/fp-stock" --output "$TMPDIR/fp-build"
stat -c '%s %n' "$TMPDIR/fp-build/uff_gx.elf" "$TMPDIR/fp-build/uff_spi.elf"
sha256sum "$TMPDIR/fp-build/uff_gx.elf"
strings -a "$TMPDIR/fp-build/uff_gx.elf" | grep -E 'G_DOLPHIN|GUM|UFF V1|24831|24863|BOE' | head
```

- 当前 `uff-worker` 只接受 `uff_gx.elf` **精确 14,426,200 B**；若 PLK110 组装大小不同，
  需据实调整 `uff-service-worker.c` 的大小校验并确认 TA 的 transport/命令表
  （`uff-wire.h` 注释称包长度来自 aston factory CA，PLK110 UFF V1.0.0.0 可能不同）。
- 组装后应把 `uff_gx.elf` 放到 vault 的
  `${PHONEWAVE_VAULT:-...}/infiniti/firmware/tail/uff/uff_gx.elf` 并把其 sha256 加入
  `vault/infiniti/firmware/tail/SHA256SUMS`；同时把 `devices/infiniti/boot/build-boot.sh`
  的 tail 固件 `find` 列表加入 `uff`（例如在现有 `ath12k qca` 后加 `uff`；注意与
  `0003` 的 `qcom/kaanapali/oneplus/infiniti-vendor` 行合并）。**签名 TA/固件不进仓库**
  （aston/nx809j 同样只放 vault）。
- `assemble_firmware.py` 只合并已签名的 ELF 段（b00 同时含 ELF header 与首段，b01.. 对应
  program header 的 `p_offset`/`p_filesz`），不修改段内容；如 stock `/odm` 中只有 `.mdt`
  POC 需要确认分片布局，脚本对缺失/冲突段会报错。

## 4. 私有 QTEE FS/GPFS listener 与 persist 只读配置方案

### 4.1 listener 拓扑（upstream 当前代码）

| 程序/单元 | 注册的 QTEE listener | 存储位置/约束 |
| --- | --- | --- |
| `uff-worker`（`uff-storage.h`） | `FILE_SERVICE_ID`（0x0a，minkipc `fs_msg.h`）与 `GPFILE_SERVICE_ID`（0x7000，`gpfs_msg.h`）；如 `/run/goodix-secure-storage/gpfs` 的 flock 标记有效，则跳过 GPFS，仅由 `goodix-secure-storage` 提供 0x7000 | 目录 `/var/lib/phonewave-fingerprint/secure-cache`（0700 root）；虚拟路径白名单：`/denial-fingerprint/uff/global_finger.db[.bak][.bak.bak]`、`/denial-fingerprint/uff/<数字>[.bak][.bak.bak]`（模板最多 15 个），以及 `/mnt/vendor/persist/data/finger_941002_{0..4}.so`、`_bak`、`finger_extra_info_*`、`auth_token_941002.so`、`gf_dynamic_persist.so.normal`、`gf_cali_persist.so.normal` 等精确名字 → 映射为 `secure-cache/uff-*`；单文件 <=4 MiB、8 个句柄、uid 0、nlink 1、无组/其他权限；只记录路径元数据 |
| `uff-worker` 标定 | 无 listener | 只读打开 `/var/lib/phonewave-fingerprint/calibration/fingerprint_cali.bin`（由 `calibration` 从 persist 只读复制）；不经 FS/GPFS |
| `goodix-worker`（`goodix-storage.h`） | 0x0a 必开；0x7000 只有 `--own-gpfs` 才注册（helper 不传该选项，因此实际由 secure-storage 代管 0x7000） | 标定 `/mnt/vendor/persist/goodix/*` 或 `/persist/goodix/*` 白名单只读映射到 `/var/lib/phonewave-fingerprint/calibration`；模板 `/data/vendor/goodix/<basename>` → `/var/lib/phonewave-fingerprint/templates`；4 MiB/64 文件上限 |
| `goodix-secure-storage.service`（`goodix/secure-storage-service.c`） | 0x7000 GPFS、0x2000 RPMB、0x0b TIME | `StateDirectory=goodix-secure-storage phonewave-fingerprint/templates phonewave-fingerprint/secure-cache`；`RequiresMountsFor=/run/persist`；`ReadWritePaths=-/run/persist/data`；固定打开 `/run/persist/data`（只读目录 fd）与 `/dev/bsg/0:0:0:49476`（`O_RDWR|O_CLOEXEC|O_NOFOLLOW`）；用 `statvfs(/run/persist/data)` 的 `ST_RDONLY` 判断模式 |
| `qseecom-secure-storage.service` | 0x7000、0x2000、0x0b（`/dev/qseecom_app`） | 老 QSEECOM Keymaster 4（SM8350/SM6225）路径，PLK110 QTEE 不选 |

`goodix-secure-storage` 两种模式（`secure-storage-service.c`）：

- persist 可写（`authenticated=true`）：`canonical=1`，把 TA 的 GPFS 文件写回
  `/run/persist/data`（保持原 owner/mode/SELinux label），`secure_rpmb_authenticated()`
  只转发 TA 提供的带 MAC RPMB 帧（拒绝 key programming）；这是 nx809j/aston 的默认，
  会修改 persist/RPMB。
- persist 只读（`authenticated=false`）：`persist`/`data` 私有目录为
  `/var/lib/goodix-secure-storage/persist` 与 `/var/lib/goodix-secure-storage/data`；
  日志打印 `private Linux file overlay; stock persist and RPMB read-only`；README 明确
  “the phone can set no PIN”。**注意：当前代码仍会打开 `/dev/bsg/0:0:0:49476`（失败则
  服务启动失败），并且 `secure_rpmb()` 在非 authenticated 路径下对 TA 发来的 cmd 0x102
  frame（type 4/type 2）仍调用 `io(..., 0xb5, ...)`；这不是严格的“零 RPMB 访问”。**严格
  零 persist/RPMB 需要后续修改 `secure-storage-service.c`（见 §4.3），或只用 §4.2 方案 A。

### 4.2 方案 A（推荐，双系统零 persist/RPMB 写入）

- `devices/infiniti/boot/tail/fingerprint/sensor.conf` 使用 `Worker=uff`、
  `Contact=touch`、`[Calibration] Partition=persist Files=...`。
- `phone.conf` **不启用** `secure-storage=goodix`、`gatekeeper=goodix`、`keymint=qcom`。
  UFF worker 自身同时注册 0x0a + 0x7000（因为没有 `secure-cache` 外部
  `goodix-secure-storage` 持有 marker），模板/全局 DB 都在
  `/var/lib/phonewave-fingerprint/secure-cache`（Denial rootfs），标定复制到
  `/var/lib/phonewave-fingerprint/calibration`；没有进程打开 persist 或
  `/dev/bsg`。PIN 使用 `phonewave-gatekeeper` 软件 provider（`/run/gatekeeper/software.sock`，
  默认 preset；需真机确认 Denial 设置页可走通）。
- 保留 `systemd/system/run-persist.mount.d/10-readonly.conf` 作为休眠的保护措施：
  只有 `goodix-secure-storage.service`、`qseecom-secure-storage.service` 和
  `trusty-storage.service` 设置 `RequiresMountsFor=/run/persist`；
  `hexagonrpcd-stock-sensors@.service` 只有 `After=run-persist.mount`，`stock-sensors`
  在自身私有 mount namespace 内以只读方式挂载 persist（不依赖全局 `/run/persist`）。
  因此方案 A 的 infiniti tail 没有任何启用的单元会拉起 `run-persist.mount`，该 drop-in
  此时处于休眠状态；一旦有单元要求该挂载（例如方案 B 的 `goodix-secure-storage`），
  它会以只读生效，使 `/run/persist` 始终为 `ro,noload,nosuid,nodev,noexec`，校准服务
  只读复制。
- 取舍：没有硬件 Gatekeeper/KeyMint、无 `phonewave-encryption` 的 TEE 密钥，模板/标定在
  Denial 分区（不是 Android persist）；重置/重刷 Denial rootfs 会丢模板（标定可从
  persist 重新只读导入），这正符合双系统隔离目标。真机需验证 Denial 设置页在不启用
  hardware gatekeeper 时能否使用软件 PIN 完成指纹录入/解锁。

### 4.3 方案 B（启用硬件 Gatekeeper/secure storage 时的配置与修改计划）

仅在需要硬件 PIN/KeyMint 时采用，且必须接受它不是严格零访问：

- `phone.conf` 增加：
  ```ini
  secure-storage=goodix
  gatekeeper=goodix
  keymint=qcom
  ```
  （`keymint=qcom` 是 SM8850 OneKeyMint；不需要 `keymint.conf`；`qcom-qti` 会要求
  `keymint.conf` 且是 SM8550 方言。三者都会触发 `goodix-secure-storage.service`。）
- persist 仍可叠加 `10-readonly.conf`：`goodix-secure-storage` 会识别 `ST_RDONLY`
  并仅写 `/var/lib/goodix-secure-storage`，但（1）打不开 `/dev/bsg/0:0:0:49476` 就启动
  失败（需真机确认 UFS bsg 名，通常为 `0:0:0:49476`）；（2）仍向芯片发非 authenticated
  RPMB frame（`secure_rpmb`）；（3）per README 无法设置硬件 PIN。若坚持“绝不访问 RPMB/
  persist”，需要补丁后续工作（不在 0032 内实现，避免无硬件验证的大改）：
  1. `secure-storage-service.c` 在 persist 只读模式跳过 `open("/dev/bsg/...")` 或将
     `s.rpmb` 置 -1，使服务可在无 RPMB/只读设备上启动；
  2. 只读模式对 0x2000 RPMB listener 直接返回 `-EPERM`/空答复，不调用 `secure_rpmb`；
  3. 只读模式不要求 `RequiresMountsFor=/run/persist`（或只用 calibration/私有目录），
     避免依赖 persist 挂载；systemd 层可加 drop-in 覆盖 `Requires=`/`ReadWritePaths=`，
     但当前 service 代码把 `/run/persist/data` 当固定 base，建议在代码内加“私有模式”；
  4. 或者采用社区 fork 的隔离 listener 思路（`notes/fingerprint-offline.md` §6：
     `b840db94` 等将全部 host 文件操作限定在 `/var/lib/phonewave-fingerprint/templates`，
     不打开 persist/RPMB block device）；上游当前已有 `goodix-storage.h`/UFF private
     listener，可直接沿 upstream 扩展而不是 cherry-pick 旧 fork。
- 若只读 persist 导致无硬件 PIN，则锁屏/设置可能只能走软件 PIN；不要把硬件
  `gatekeeper=goodix` 与软件 `phonewave-gatekeeper` 同时依赖；按真机结果二选一。

### 4.4 离线可验证的检查（在临时克隆中）

- 在 `a111eae5a` + `0003/0019/0021/0024..0029` 和 upstream HEAD `b9f1cb9` 上：
  `git apply --check` 0032 通过；应用 0032 后 `sh image/tests/phonewave-tail` 输出
  `phonewave-tail: all checks pass`；`phonewave-tail --tail devices/infiniti/boot/tail
  --rules /dev/null --print` 返回 0。
- `python3 -m py_compile services/fingerprint/uff/build/assemble_firmware.py` 通过；
  用合成 ELF64 分片（临时 `$TMPDIR/fp58/asmtest`，已删）执行 `--source/--output`
  成功生成 `uff_gx.elf`/`uff_spi.elf` 和 `firmware-manifest.json`。
- `sh -n image/rootfs/usr/lib/systemd/system-generators/phonewave-tail`、`zsh -n
  devices/infiniti/boot/build-boot.sh` 通过。
- Termux 的 clang/Android sysroot 缺少 glibc 的 `pthread_setcanceltype`/
  `explicit_bzero` 声明，无法对本机做 C syntax-only 无噪声编译（基线同样失败）；无
  `cargo`，helper Rust 测试未在 Termux 运行，建议在 WSL（cargo 1.99）跑
  `cargo test --locked --offline` 与 `image/pack fingerprint-phonewave` 的 host tests。

## 5. 草稿配置（与 0032 对应）

### 5.1 `devices/infiniti/boot/tail/fingerprint/sensor.conf`（已在 0032）

```ini
[Sensor]
Id=infiniti-goodix-gum-uff
Name=Goodix GUM ultrasonic behind OPLUS UFF (native, experimental)
Templates=5
Worker=uff
Firmware=firmware/uff/uff_gx.elf
Project=24831
Panel=BOE
Sensor=G_DOLPHIN_GUM_uff
Contact=touch

[Calibration]
Partition=persist
Files=fingerprint/fingerprint_cali.bin;fingerprint/fp_cali_serial_number.txt
```

- `Project=24831`：来自 stock `oplusboot.prjname=24831`（`notes/hardware.md` 记录）与
  `CameraHWConfiguration.config` 的 `Project=24831`；上游 `devices/infiniti` README
  写 `project 24863`（另一平台变体），**必须从实机 prop/TA 验证后二选一**，本补丁已
  参数化，更改只需改该行。
- `Panel=BOE`：AD296 是 BOE 面板；PLK110 还可能有 AC180/AA601 等面板变体（
  `notes/phonewave-offline-check.md`），若 TA config 按面板变体取值，需按实际面板调整。
- `Sensor=G_DOLPHIN_GUM_uff`：来自 `persist.vendor.fingerprint.fp_id`；与 `notes/hardware.md`
  §5.4 一致。注意当前 `uff-service-worker` 的 `G_OPTICAL_G7s_uff` 是 aston 光学值，
  0032 不再把它写死为默认之外的值；PLK110 必须通过 `sensor.conf` 覆盖。
- `Templates=5`：UFF worker 代码上限 5；`Name` 仅显示用。
- 未设置 `Warm`：UFF worker 没有 goodix 的 warm rest 记录，设置 `Warm=true` 无法被
  worker 实现支持。

### 5.2 `denial/fingerprint.json` 草稿（未写入 0032；坐标待测量）

对 `Contact=touch`，helper 的 `contact_area()` 只读取 `panel_width`、`panel_height`、
`x`、`y`、`width`、`height`，要求 `width==height` 且矩形在面板内；Denial 侧对超声
只需 mark 区域，不需要 optical 的 `illumination_backend`/`panel_name`。面板尺寸已知
（`devices/infiniti/boot/tail/denial/outputs.conf`：1272x2772），但 x/y/size 不在
persist/dtbo/vendor_boot 中，必须从 stock overlay/framework 或真机触摸测量得到：

```json
{
  "panel_width": 1272,
  "panel_height": 2772,
  "x": 0,
  "y": 0,
  "width": 0,
  "height": 0
}
```

以上 0 值为占位（运行时 helper 会拒绝无效区域，避免误用）；确认后替换为例如
`width == height`（常见 190–240 px）与实测中心坐标，再放入
`devices/infiniti/boot/tail/denial/fingerprint.json`。`outputs.conf`/`front-camera.json`
同目录已有，不修改。若后续发现 Denial 读取 `sensor`/`output` 字段，可按其他超声设备
（nx809j 仅上述 6 字段）补充。

### 5.3 `phone.conf` 草稿（已在 0032 仅加注释）

保持现有 `sensors=adsp`、`runtime-pm-auto=a600000.usb,88e8000.phy`；不加入
`secure-storage/gatekeeper/keymint`（方案 A），注释提醒启用前阅读本文件 §4.3。
若走方案 B，追加：

```ini
secure-storage=goodix
gatekeeper=goodix
keymint=qcom
```

并同时提供 §4.3 的 secure-storage 私有模式代码改动或接受 persist 可写（与双系统目标
冲突）。

### 5.4 persist 只读 override（已在 0032）

`devices/infiniti/boot/tail/systemd/system/run-persist.mount.d/10-readonly.conf`：

```ini
[Mount]
Options=ro,noload,nosuid,nodev,noexec
```

## 6. 未解决的未知项与后续

1. **stock signed `uff_gx` 二进制**：现有备份无 `/odm`、无 OTA；必须从真机
   `/odm/firmware/uff_gx.*`（或 OTA/super 的 `odm.img`）只读提取并组装。当前 worker 的
   `14,426,200` B 大小校验可能不适用于 PLK110；还要比对 `uff_spi`/`uff_face` 内容与
   `uff-wire.h` 中的命令包长度（factory CA 差异）。
2. **TA init 元数据**：`Project=24831` vs `24863`、`Panel=BOE`（以及 AD296/AC180/AA601
   面板变体）、`Sensor=G_DOLPHIN_GUM_uff`、`unlocked` 状态需要在 stock HAL/TA 或真机
   probe 中确认；`uff_gx` 是否能接受非 aston project/sensor 结构未知。
3. **mark 几何**：`denial/fingerprint.json` 的 x/y/width/height 未离线可得；不能用猜测
   值提交。需 stock framework/overlay 或真机触摸测量。
4. **UFF storage 白名单**：首次真机启动时必须看 `journalctl -u fprintd` 中
   `Storage listener=... path=...` 与 `Private GP` 日志（`uff-gp-storage.h` 的
   `Private GP operation=...` / `Private GP command=...`），确认 PLK110 TA 只用
   `/denial-fingerprint/uff/...`、`/mnt/vendor/persist/data/finger_941002_*` 等已允许
   路径；若出现其它路径，需要扩展 `uff-storage.h`/`uff-template-names.h` 白名单（只加
   精确名字，维持 4 MiB/8 句柄/15 模板上限）。
5. **PIN/加密策略**：方案 A 依赖 `phonewave-gatekeeper` 软件 PIN；需要在 Denial 设置
   中验证无 hardware gatekeeper 时能否完成指纹录入/解锁，以及是否需要
   `phonewave-encryption`。若必须硬件 PIN/KeyMint，执行 §4.3 的 secure-storage 私有
   模式改造并解决 `/dev/bsg/0:0:0:49476` 在 infini UFS 上的名称/可用性。
6. **真机内核/时序**：`oneplus,infiniti-fingerprint` → `oplus-uff-fp` probe、
   `/dev/fingerprint_dev`（478:0）、`vreg_l9b_3p2` 3.2 V、GPIO82 reset/GPIO99 IRQ、
   IR 与指纹共用 L9B 的并发/上电时序、面板触摸 event 设备与 mark 区域识别；均需真机。
7. **构建集成**：0032 未改 `devices/infiniti/boot/build-boot.sh`（避免与 0003/0027
   的上下文冲突）；提取出 `uff_gx.elf` 放入 vault 后，需要在
   `devices/infiniti/boot/build-boot.sh` 的 `$V/firmware/tail` find 列表加入 `uff`
   并把 hash 写入 vault `SHA256SUMS`；同时运行 WSL cargo 测试/`image/pack
   fingerprint-phonewave` 验证 helper Rust 改动。
8. **离线清理与隐私**：未记录/未导出任何序列号、OTP/标定内容、模板 ID、base64 目录名
   或 TA 私有字节；临时 `$TMPDIR/fp58`（含克隆、合成 fixture、applytest）在交付前删除；
   未修改设备、未写 persist、未 `git push`。
