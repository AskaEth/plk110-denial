# OnePlus 15 (PLK110) Denial Mobile 双系统指南（社区布局，实验性）

最后更新：2026-12-29

> **状态：本文所述社区布局未在 PLK110 验证。** 本文描述的是社区自行修改**手机内部 GPT** 的实验性双系统布局（Android 与 Denial 分别位于不同槽位，缩小 `userdata` 并新建内部 `denial` 分区），不属于官方安装流程。官方 Denial 安装器与 `flash.sh` **不会创建、调整或修复分区表**，也不会写另一槽。在 PLK110 上执行可能导致变砖、无法启动、Android/Denial 数据全部丢失或无法恢复。仅在完成完整备份、确认恢复路径并接受数据清空风险时考虑。
>
> **已验证的双槽共存（2026-12-29）不是本文的内部 GPT 布局**：PLK110 上已真机验证外置 USB SSD 根（extroot）下的双槽共存——槽 A 保留 Android（crDroid 13.2 / Android 17），槽 B 为 Denial extroot 启动链（`boot_b` v6-nodp 内核 + `init_boot_b` `init_boot-extroot-earlylog.img` + 匹配的 `dtbo_b`/`vendor_boot_b` + `vbmeta_b` `flags=3`，根在外置 SSD 的 `PARTNAME=denial` 分区），两槽均可启动；切换活动槽用 `fastboot --set-active a`/`fastboot --set-active b` 或 TWRP `recovery_a` 已真机验证，自定义 `recovery_b` 切槽镜像尚不可用（M100 LZ4 修复进行中）。该布局**不修改手机内部 GPT**、不写 Android 内部 `userdata`；Android vold 弹出见 [`../notes/external-usb-root.md`](../notes/external-usb-root.md) §6/§6.1，用户态改动见 [`../rootfs/extroot-udev/README.md`](../rootfs/extroot-udev/README.md)，真机结果见 [`../notes/extroot-v6-bringup.md`](../notes/extroot-v6-bringup.md)。权威布局描述与 vbmeta 步骤见 [`FLASHING.md`](FLASHING.md) §1.2/§2.5。
>
> 本文只讲社区内部 GPT 双系统部署。官方单系统安装流程、`denial`/`userdata` 目标分区规则与安装屏边界（§3.2）、vbmeta 校验关闭（§2.5）、首次启动验证清单（附录 A）等见 [`FLASHING.md`](FLASHING.md)。除上述已验证的 extroot 双槽共存布局外，在 PLK110 上写非活动槽仍未验证、存在风险。
>
> **`persist` 硬性规则（必须遵守）**：**绝不修改、擦除或覆写 `persist` 分区**（也不要写入 `modemst1/2`、`frp` 等底层分区）。`persist` 只允许**只读**访问和备份（例如用 `dd` 导出到其他存储并校验 SHA-256）；**绝不要把任何备份文件/镜像写回或复制进 `persist`，也不要以读写方式挂载 `persist`**。修改 `persist`（包括写入备份）可能使设备无法恢复——即使通过 9008/EDL 也无法救回（社区双系统作者已明确确认）。改 GPT 时也不要移动、缩放、删除或重排 `persist`/`modemst`/`frp` 等分区。

## 1. 布局概念

- **分区表**：保留原厂分区结构，缩小共享的 `userdata` 分区，并在同一 GPT 中新建一个分区，名称必须精确为 `denial`（全小写、无槽位后缀，不是 `denial_a`/`denial_b`）。大小至少不小于实际 `userdata.img`（当前官方示例约 4.88 GB；按实际镜像大小计算并建议留出余量，例如再多留 10–20% 空间，同时满足 GPT 对齐要求）。
- **Android 槽位**（例如 slot A）：保留原 Android 的 `boot_a`、`init_boot_a`、`vendor_boot_a`、`dtbo_a`、缩小后的 `userdata`（A/B 共用）以及匹配 Android 的 vbmeta/固件。
- **Denial 槽位**（例如 slot B）：`boot_b` 刷入本项目 `boot-*.img`，`init_boot_b` 刷入官方 `init_boot.img`，根文件系统写入独立 `denial` 分区；按 [`FLASHING.md`](FLASHING.md) §2.5 使用匹配该槽固件的 `flags=3` vbmeta 关闭校验。
- **切换系统**：通过 TWRP 或 bootloader fastboot 切换活动槽（例如 `fastboot --set-active=a` / `fastboot --set-active=b`，重启前用 `fastboot getvar current-slot` 复核）。在已验证的 extroot 双槽共存布局中，`fastboot --set-active a`/`b` 与 TWRP `recovery_a` 已真机验证（见 [`FLASHING.md`](FLASHING.md) §1.2）；但本内部 GPT 布局的槽位切换仍未验证，且不能假定 PLK110 一定有可用的 TWRP；自定义 `recovery_b` 切槽镜像尚不可用。

## 2. `part()` / init / `flash.sh` 机制与安装器交互

`denial`/`userdata` 目标分区选择与安装屏命令边界的权威说明在 [`FLASHING.md`](FLASHING.md) §3.2；本文只补充与本布局相关的要点：

- 镜像的 `init`/initramfs 使用 `part()` 按分区名精确匹配 `PARTNAME=denial`；早期 init 先尝试 `denial`，找不到再尝试 `userdata`。
- 官方 `flash.sh` 先检查 `partition-size:denial`：存在则把根文件系统写入 `denial`，保留 Android `userdata`；不存在则写入 `userdata`，会清空 Android 数据。
- 安装屏命令边界不变：只接受 `flash userdata`（存在 `denial` 时实际写入 `denial`）、`flash package`、`flash ssh-key`、`flash boot`、`flash init_boot`、`oem restore boot` / `oem restore init_boot`、`reboot`；不会创建/调整分区表，也不会写另一槽；命令边界中没有 `flash denial`。
- 上游 `devices/infiniti/README` 按“Android `userdata` 旁存在独立 `denial` 分区”的布局描述；原厂 PLK110 没有该分区，需要自行创建。官方安装器不创建、不调整、不校验此布局；分区名写错、大小不足或 GPT 损坏时，`flash.sh` 可能退回到 `userdata` 并清空 Android 数据。
- 外置 SSD extroot 布局不使用手机内部 `denial` 分区：SSD 由主机准备（[`../notes/external-usb-root.md`](../notes/external-usb-root.md) §6），与内部已经存在 `denial` 分区的情况互斥（避免 `part()` 枚举顺序歧义）。2026-12-29 已验证的双槽共存就是该外置根布局（槽 A Android + 槽 B extroot），与本文内部 GPT 布局不同（见 [`FLASHING.md`](FLASHING.md) §1.2/§2.5）。

## 3. `persist` 硬性规则与私有 QTEE 存储监听器

- **`persist` 只读规则**：`persist` 只能只读备份（例如 `dd` 导出到其他存储并校验 SHA-256），只读取其中的传感器/摄像头校准等数据。**严禁修改、擦除或覆写 `persist`，严禁把任何备份文件/镜像写回或复制进 `persist`，严禁读写方式挂载 `persist`**；同样不要写入 `modemst1/2`、`frp` 等底层分区。一旦写入 `persist`，设备可能永久变砖，且无法通过 9008/EDL 恢复。改 GPT 时也不要移动、缩放、删除或重排 `persist`/`modemst`/`frp` 等分区。
- **TEE / 加密风险（默认风险与社区缓解）**：默认情况下，Denial 使用 TrustZone 保存锁定 PIN/密钥，Android 依赖 TEE/KeyMint 与 FBE；同一设备的 TEE 状态与物理 RPMB 由两套系统共享，切换系统可能使另一系统的加密数据无法解锁（反之亦然）。
- **私有 QTEE FS/GPFS 存储监听器（社区缓解）**：社区缓解方案是在新的 `denial`/私有根文件系统上运行私有 QTEE FS/GPFS 存储监听器：参考 `phonewave` 的 `goodix-secure-storage` / `qseecom-secure-storage` 行为，受保护文件通常位于 `/run/persist/data`（当 `persist` 可写时）或私有根文件系统下的 `/var/lib/...`；监听器应把 Denial 自身的受保护文件重定向到它自己的私有分区，而不是使用 Android 的 `persist`。`phonewave-encryption` 的 KeyMint 实现拒绝 `DeleteAllKeys`/RPMB 密钥编程类请求，避免改动共享 TEE/RPMB 状态。
- **采用该方案时必须注意**：
  1. 监听器必须**绝不写入 `/run/persist/data` 或以任何方式修改 `persist`**（见上方 `persist` 硬性规则）；受保护文件必须放在独立的 `denial` 分区。
  2. 物理 RPMB 与 TEE 仍然共享。
  3. Android ↔ Denial 的交叉解锁需要真机测试验证。
  4. 该社区方案**未在 PLK110 验证**。
- 未采用或未验证该缓解时，不要指望双系统布局能保证两边的加密数据都保留，务必离线保存恢复密钥并备份数据。

## 4. 社区参考：Akenari011 / phonewave GF3626

- Akenari011 的 phonewave GF3626 社区双系统实现提供了私有 TEE 存储的参考思路：使用私有存储监听器后，Denial 侧对 `persist`/RPMB 的写入为零（受保护数据只落在私有分区），并包含 `pre_enroll` 绕过（pre_enroll bypass）处理。
- 该实现针对 GF3626 的 TEE/固件与设备布局，属于设备特定改动，**不能直接 cherry-pick 到 PLK110**；只能作为设计参考，在 PLK110 上需要重新实现并做真机交叉解锁与 `persist` 只读验证。
- 无论采用何种实现，监听器都不能写入 `/run/persist/data` 或修改 `persist`；物理 RPMB/TEE 仍然共享。

## 5. A/B 按槽位固件

- Denial 内核从启动槽的 `modem` 分区只读加载固件，`bluetooth`、`vendor_boot`、`dtbo`、`vbmeta` 等也与槽位/固件版本相关。
- Android 与 Denial 位于不同槽时，两个槽的 modem/bluetooth/vendor_boot/dtbo/vbmeta 固件可能来自不同版本；切换槽位等于切换整套槽位固件与 `stock-firmware.sha256` 基线，混合或过期的固件可能导致固件告警、安装屏停住或功能异常。保留两个槽各自匹配的原厂备份。

## 6. Android OTA 覆盖非活动槽

- Android 系统 OTA 通常写入非活动槽（很可能正是 Denial 所在槽）的 `boot`/`init_boot`/`vendor_boot`/`dtbo`/`vbmeta`/固件，并可能切换活动槽。
- OTA 后 Denial 可能无法启动，或 Android 固件与 Denial 槽位不再匹配；应关闭/阻止自动 OTA，并在每次 Android 更新后重新检查并恢复 Denial 槽的 boot 链。

## 7. Bootloader、vbmeta 与高风险点

- **Bootloader 解锁与 vbmeta**：必须保持 bootloader 解锁；两个槽的 `boot`/`init_boot`/`vbmeta` 需分别配置（Denial 槽使用匹配固件的 `flags=3` vbmeta，Android 槽恢复原厂/匹配校验链）。不要重新上锁；重新上锁前必须恢复完整原厂分区表与所有分区。
- **GPT/分区表备份与恢复**：修改前必须备份完整 GPT（主/备份分区表）及每个受影响分区的镜像与 SHA-256，并事先验证恢复方法（包括 EDL/厂商恢复等兜底）。分区表写错、断电或恢复不完整可能导致设备无法进入 fastboot，甚至变砖。不要在没有备份和恢复验证的情况下改 GPT。
- **FBE 用户数据缩小/修复困难，很可能需要清空**：Android `userdata` 通常使用 FBE 加密，文件系统与加密元数据和分区布局相关；在线缩小、离线 shrink 或 repair 都可能失败或损坏数据。预期做法是备份 Android 数据后重建/格式化 `userdata`，再由 Android 重新加密；无法保证保留原数据或修复可启动。
- **精确分区名**：分区名必须是 `denial`。写成其他名称或 `denial_a`/`denial_b` 时，`part()` 与 `flash.sh` 都找不到该分区，结果会退回 `userdata` 并清空 Android 数据。
- **TWRP 可用性**：PLK110 上已验证槽 A 的 TWRP `recovery_a` 可用于 extroot 双槽布局的切槽（见 [`FLASHING.md`](FLASHING.md) §1.2），但本内部 GPT 布局下的 TWRP/`--set-active` 组合仍未验证，且 `recovery_b` 切槽镜像尚不可用；recovery 也可能无法正确识别/修改新 GPT。不要在未确认工具支持前修改分区表。

## 8. 回滚与检查清单

### 8.1 回滚

- 回滚需按备份恢复原 GPT/分区表、两个槽的 boot 链分区、`userdata`/`denial`（若需要保留数据）与活动槽位；Android 数据通常只能从完整备份恢复或重新初始化。
- 删除 `denial` 分区并恢复原 `userdata` 大小同样属于高风险 GPT 操作，必须事先验证备份可恢复。
- Android 槽的 vbmeta/校验链需恢复为原厂/匹配版本；bootloader 保持解锁直到完整恢复。

### 8.2 检查清单

- [ ] 已备份完整 GPT（主/备份）与每个受影响分区镜像并校验 SHA-256，已实际验证恢复方法。
- [ ] 已完整备份 Android 用户数据，并接受 `userdata` 可能需要重建/格式化（数据清空）。
- [ ] 目标 GPT 分区名精确为 `denial`（非 `denial_a`/`denial_b`），大小不小于实际 `userdata.img`（约 4.88 GB）并留有 10–20% 余量。
- [ ] 已记录当前活动槽位；已确认本布局下的切换槽位方式（TWRP 或 `fastboot --set-active=<slot>`）可用，并能用 `fastboot getvar current-slot` 复核（extroot 双槽共存布局的已验证切换方式见 [`FLASHING.md`](FLASHING.md) §1.2，不适用于本内部 GPT 布局）。
- [ ] Android 槽与 Denial 槽的 `boot`/`init_boot`/`vendor_boot`/`dtbo`/`vbmeta` 与各自固件匹配，两个槽都有原厂备份。
- [ ] Denial 槽已按 [`FLASHING.md`](FLASHING.md) §2.5 配置匹配固件的 `flags=3` vbmeta；bootloader 保持解锁。
- [ ] 已关闭/阻止 Android 自动 OTA，并知道 OTA 后需重新检查/恢复 Denial 槽 boot 链。
- [ ] `persist` 全程只读：仅 `dd` 只读导出并校验；从未写入、擦除、写回备份或读写挂载 `persist`/`modemst`/`frp`。
- [ ] 若采用私有 QTEE 存储监听器：已确认绝不写入 `/run/persist/data` 或修改 `persist`，理解物理 RPMB/TEE 仍共享，并安排了 Android ↔ Denial 交叉解锁真机测试。
- [ ] 已离线保存恢复密钥与 Android 解锁凭据；已准备回滚到原厂单系统布局的步骤。
- [ ] 已阅读并接受：本布局为社区方案，**未在 PLK110 验证**；官方安装器不创建也不调整分区表。
