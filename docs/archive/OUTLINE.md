# OnePlus 15 (PLK110) Denial Mobile 主线适配大纲

> **归档说明（2026-12-25；2026-12-29 补充基线说明）**：本文件是 2026-12-24 的调研/实施大纲，保留作历史记录；其中面板状态、补丁列表、vbmeta 与刷机步骤已被后续工作取代。文中 `denialwm/linux-perpetua` 的 `perpetua/v7.3` 基线（kernel `7.3.10`）及 `denial-mobile-2026.12.20.zip` 等官方镜像示例均为 2026-12-24 时点信息，属历史记录；当前内核基线为 `perpetua/v7.4`（kernel `7.4.0`，2026-12-27 迁移，见 [`notes/v74.md`](../../notes/v74.md) Part 1），官方安装/下载示例以 [`manual.denialwm.org`](https://manual.denialwm.org/docs/install-on-a-phone/) 当前发布为准。当前状态以 [`HARDWARE_ADAPTATION.md`](../../HARDWARE_ADAPTATION.md)、[`README.md`](../../README.md) 与 [`docs/FLASHING.md`](../FLASHING.md) 为准。

目标：在 OnePlus 15 / PLK110（Qualcomm SM8850，代号 `kaanapali` / `infiniti`）上运行 **Denial Mobile**，走官方 **init_boot 安装器** 路线：使用 Linux Perpetua 主线内核 + 设备专属 `boot.img` + 通用 `init_boot.img` / `userdata.img`。

最后调研日期：2026-12-24

全硬件/全模块适配流程与进度见 [`HARDWARE_ADAPTATION.md`](../../HARDWARE_ADAPTATION.md)；原厂设备树/固件差异见 [`DT_DIFF_CHECKLIST.md`](DT_DIFF_CHECKLIST.md)。

---

## 1. 关键调研结论

### 1.1 上游已经有 OnePlus 15 设备支持

不是从零开始适配，以下上游仓库已经包含 `infiniti`（OnePlus 15，CPH2747）支持：

- **`denialwm/linux-perpetua`**（分支 `perpetua/v7.3`）
  - `devices/infiniti/device`：`name='OnePlus 15'`、`vendor=qcom`、`soc=kaanapali`、`boot=android-gki`
  - `devices/infiniti/kernel.config`：面板 AA601、Synaptics S3910 触摸、WCN7860、USB Type-C、指纹供电、蜂鸣/马达、摄像头 OV50D40 / S5KJN5 / IMX906 / IMX709、充电 NU1669、扬声器 TFA9865 等
  - 设备树：`arch/arm64/boot/dts/qcom/kaanapali-oneplus-infiniti.dts`
  - 构建模型：共享主线内核，按 `defconfig → mobile.config → qcom.config → kaanapali.config → devices/infiniti/kernel.config` 合并
- **`denialwm/phonewave`**（分支 `main`）
  - `devices/infiniti/README.md`：OnePlus 15 硬件与构建说明
  - `devices/infiniti/device.toml`：面板、触摸、马达合同
  - `devices/infiniti/boot/build-boot.sh`：构建 Perpetua 内核并封装 `boot.img`
  - `devices/infiniti/boot/tail/`：`phone.conf`、`denial/outputs.conf`、`stock-firmware.conf`、`stock-firmware.sha256`
  - `devices/infiniti/boot/tail/stock-firmware.conf` 使用手机自身 `modem` 分区的 ADSP/CDSP/modem/IPA 固件（不做公开分发）
- **`denialwm/denial`**：Flutter 原生 Wayland 合成器 / Denial Mobile 外壳
- **`denialwm/phonewave` 的 `image/`**：统一的 `userdata.img` 与通用的 `init_boot.img` 构建器

注意：Denial 官网的支持设备列表目前仍没有列出 OnePlus 15，但仓库里的 `devices/infiniti` 与 Phonewave 设备目录已经存在，属于“代码已到位、公开 boot image/安装表尚未发布”的状态。

### 1.2 官方 `init_boot` 安装器路线

官方文档：`https://manual.denialwm.org/docs/install-on-a-phone/`

- `boot.img`：设备专属，包含 Perpetua 内核（以及 tail 里的模块、部分固件）
- `init_boot.img`：所有手机共用的早期用户态/安装器
- `userdata.img`：统一 Arch Linux ARM + Denial + Phonewave 服务（2.4 GB 级别，当前示例为 `denial-mobile-2026.12.20.zip`）
- 安装器行为：
  - 建议只写当前 active slot 的 `boot`、`init_boot`（其他槽位未验证），以及 `denial` 或 `userdata`
  - 不写分区表、不写 `_a`/`_b` 中另一个槽位、不做 slot 切换
  - 安装屏自带 fastboot，可用 `fastboot getvar denial-install` 识别；支持 `fastboot oem restore boot` / `restore init_boot`
  - 内核更新或 init_boot 更新有 trial/自动回滚机制
- 如果设备没有 `denial` 分区：使用 `userdata` 作为根文件系统，**会清空 Android 数据**；OnePlus 15 原厂通常没有 `denial` 分区，需要确认。

### 1.3 安全原则（必须遵守）

- 保留原厂 ABL / bootloader / 分区表，**绝不刷写** `abl`、`xbl`、`aop`、`tz`、`hyp`、`keymaster`、`modem`、`bluetooth` 等底层分区；`vbmeta` 需先备份原厂镜像，再按当前刷机教程用与固件匹配的 `flags=3` 镜像关闭校验（见 [`docs/FLASHING.md`](../FLASHING.md) §2.5）
- 建议只操作当前 slot 的 `boot` / `init_boot`（其他槽位未验证，存在风险、不建议写入）；另一槽保留原 Android 引导链（`userdata` 可能被清空，且 TrustZone 变化可能影响其加密数据）
- 每次写分区前：记录分区名、镜像路径、slot、原因、恢复方法
- 操作前先做好 `boot_a/b`、`init_boot_a/b`、`vendor_boot_a/b`、`dtbo_a/b`、`vbmeta`/`vbmeta_system`/`vbmeta_vendor` 的完整备份并校验 SHA-256
- 首次测试尽量先用 RAM 启动（`fastboot boot`）验证内核，再考虑写入分区
- `modem` / `super` / `persist` 中的固件只做只读提取或挂载，不写入
- 固件、stock `boot.img`、设备备份属于私有材料，不提交到公开 git 仓库

### 1.4 已知差异与适配要点

- 已确认：OnePlus 15 各版本机型（CPH2745 / CPH2747 / CPH2749 / PLK110 等）**硬件相同，仅型号代号/区域版本不同**；上游 `devices/infiniti` 的 DT、面板、触摸、摄像头、传感器、充电等硬件配置可直接复用
- 上游 `devices/infiniti` 与 Phonewave 的默认目标是 `CPH2747`，测试基线固件为 `CPH2747_16.0.3.503(EX01)`
- 需要核对/适配的非硬件差异：
  - **项目号**：PLK110 的 bootloader 传入 `oplusboot.prjname=24831`，上游 DT 的 `fdt-handoff` 只接受 `24863`；不补充会导致内置 DT 不生效。补丁见 `patches/`
  - **面板**：PLK110 原厂面板字符串为 `AD296_P_3_A0020`（BOE，PanelID `0x00670400`），上游面板驱动只匹配 `oneplus,infiniti-aa601`（`AA601 P-7-A0020`）且不校验面板 ID；需要真机验证显示，可能需补 AD296 支持
  - **stock boot 模板**：`phonewave` 脚本校验 CPH2747 模板 SHA-256；PLK110 应使用对应区域型号的原厂 `boot.img` 作为模板并重新验证 AVB/header
  - **固件版本**：`stock-firmware.conf` 对应 `Kaanapali.LA.1.0.r1-00850-STD.PROD-1`；实测设备 `modem` 分区固件哈希与上游 CPH2747 基线不同，建议生成 PLK110 自己的 `stock-firmware.sha256`。`image/stock-firmware` 对哈希不匹配只打印警告并继续，但 `required` 文件必须存在
  - 区域相关的 modem/运营商配置（双卡、频段、eSIM）属于软件/固件层，按实际固件与原厂配置验证

---

## 2. 参考项目清单

| 项目 | 用途 |
| --- | --- |
| `denialwm/linux-perpetua` | Denial Mobile 官方共享主线内核，含 `devices/infiniti`、FDT handoff、boot 构造器 |
| `denialwm/phonewave` | 设备服务、boot tail、镜像构建、Modem/传感器/音频等服务 |
| `denialwm/denial` | Denial / Denial Mobile 合成器与桌面外壳 |
| `https://manual.denialwm.org/docs/install-on-a-phone/` | 官方安装流程、镜像清单、恢复步骤 |
| `infiniti-mainline/linux`、`infiniti-mainline/u-boot`、`infiniti-mainline/firmware-oneplus-infiniti` | OnePlus 15 主线内核与固件参考（备用/对照） |
| `mzakamin-hub/iceland-mainline` + `iceland-linux` + `iceland-u-boot` + `iceland-firmware` | 同 SM8850 一加平板 4 的完整功能参考与启动链 |
| `map220v/sm8850-mainline` | SM8850 共享主线内核参考 |
| `LineageOS/android_kernel_oneplus_sm8850-devicetrees` | 原厂/LineageOS 设备树对照（DTS 差异排查） |
| `postmarketOS / Nura` OnePlus 15 设备页 | 真机功能状态清单与已知缺失项 |

---

## 3. 构建平台建议

推荐使用 **x86_64 Linux 主机**（或 Windows 上的 WSL2）作为主构建环境：

- 主线内核构建需要 clang/LLVM（>=17）、Rust >=1.85、bindgen，以及足够存放内核源码、构建输出、模块、boot tail 和约 2.4 GB `userdata.img` 的磁盘空间
- 打包 `boot.img` 额外需要 `avbtool`、`unpack_bootimg`、`erofs-utils`/`mkfs.erofs`；要自行构建 `userdata.img` 时还需要 `qemu-user-static` 等工具
- 不建议在手机端直接编译内核或 2.4 GB 镜像；手机端只用于真机测试和刷机
- GitHub Actions 可作为可重复 CI 和产物发布渠道；但 stock boot 模板、固件等私有材料需与公开仓库隔离，本地 Linux 环境迭代更方便

### 结论

主构建环境使用 x86_64 Linux（或 WSL2），GitHub Actions 作为后续 CI/发布补充。第一阶段只构建 Perpetua 内核和 `boot.img`，直接使用 Denial 官方通用 `init_boot.img` / `userdata.img`。

---

## 4. 实施顺序

### 阶段 0：只读调研与恢复准备

- [ ] 确认设备型号、当前 slot、bootloader 解锁状态
- [ ] 完整备份 boot chain 分区（`boot_a/b`、`init_boot_a/b`、`vendor_boot_a/b`、`dtbo_a/b`）并校验 SHA-256
- [ ] 备份/导出 `modem`、`bluetooth` 分区固件及 `super` 内 `vendor/odm` 相关固件（只读）
- [ ] 记录当前 Android/固件版本、内核版本、基带版本
- [ ] 检查是否存在 `denial` 分区；确认用 `userdata` 的后果并备份 Android 数据
- [ ] 确认 fastboot 可用与恢复方式（`fastboot oem restore boot`、另一 slot 是否可启动 Android）

### 阶段 1：对照上游 `devices/infiniti`

- [ ] 在 WSL 拉取 `linux-perpetua`（`perpetua/v7.3`）、`phonewave`（`main`）、`denial`（参考）
- [ ] 确认各版本机型硬件一致，直接复用 `devices/infiniti` 的 DT 与 `kernel.config`（面板、触摸、摄像头、传感器、充电等）
- [ ] 对照 `infiniti-mainline/linux` 的 `kaanapali-oneplus-infiniti.dts` 与 Perpetua DT，确认没有额外设备相关变更
- [ ] 检查 `devices/infiniti/device`、`phonewave/devices/infiniti/*` 中的型号/区域字符串（如 `CPH2747`、project 24863），仅做显示/配置层面的适配
- [ ] 确认 `devices/infiniti/boot/build-boot.sh` 中 stock `boot.img` 模板 SHA 校验和 `stock-firmware.conf` 的版本要求

### 阶段 2：搭建 WSL 构建环境并编内核

- [ ] 升级 Rust 到 >= 1.85，安装 `bindgen` 与缺失依赖
- [ ] 安装 `avbtool`、`unpack_bootimg`、`erofs-utils`、`zsh` 等
- [ ] 运行配置与编译（在 `linux-perpetua` 源码根目录）：
  ```sh
  ARCH=arm64 LLVM=1 devices/config infiniti ../build-infiniti
  make ARCH=arm64 LLVM=1 O=../build-infiniti Image modules
  ```
- [ ] 检查 `artifacts/Image`、`artifacts/kaanapali-oneplus-infiniti.dtb`、`kernel.config`
- [ ] 记录编译耗时与错误，不接触真机

### 阶段 3：准备私有 Vault 与设备 `boot.img`

- [ ] 从目标设备获取 stock `boot.img` 模板（硬件相同，但模板必须匹配目标设备/槽位的 stock 版本；不直接套用 CPH2747 模板校验）
- [ ] 从 `modem` 分区提取 ADSP/CDSP/modem/IPA 固件，从 `bluetooth` 分区提取蓝牙固件，准备 GPU/zap/WCN7860 固件
- [ ] 生成 `SHA256SUMS`，按 `phonewave/devices/infiniti/boot/` 的布局放入 vault
- [ ] 修改/适配 `build-boot.sh`、`stock-firmware.conf`、`stock-firmware.sha256` 中的 stock 模板哈希、固件版本与设备标识（仅区域/固件层适配）
- [ ] 用 `devices/boot/android-gki boot TEMPLATE Image boot.img --tail tail.erofs` 生成 `boot.img`
- [ ] 校验 `boot.img` header/AVB（`unpack_bootimg`、`avbtool info_image`）

### 阶段 4：准备安装文件

- [ ] 下载 Denial 官方最新通用镜像（`userdata.img`、`init_boot.img`、`flash.sh`、`SHA256SUMS`）
- [ ] 校验所有 SHA-256
- [ ] 如需自己构建镜像，再按 `phonewave/image/README.md` 搭建 Arch+QEMU 环境；首轮先用官方镜像
- [ ] 准备 SSH 公钥，便于安装后通过 USB/Wi-Fi SSH 登录

### 阶段 5：备份后刷入与首次启动

- [ ] 用 `fastboot getvar current-slot` 确认当前 active slot，建议只操作 active slot（其他槽位未验证），另一个 slot 保留原 Android 引导链
- [ ] 先用 `fastboot boot` 尝试 RAM 启动内核（若 bootloader 支持）验证基础启动
- [ ] 正式刷入（把 `<slot>` 替换为确认后的 active slot，例如 `boot_<slot>` / `init_boot_<slot>`，或直接不带后缀让 fastboot 写入 active slot）：
  ```sh
  fastboot flash boot boot.img
  fastboot flash init_boot init_boot.img
  fastboot reboot
  ```
- [ ] 首次进入安装屏后执行 `fastboot flash userdata userdata.img`（或按官方 `flash.sh`），必要时先 `fastboot flash ssh-key ...`
- [ ] 记录首次启动现象、救援屏信息、日志（USB SSH `10.77.71.2` / ttyGS0）

### 阶段 6：功能验证清单

按 Phonewave `devices/infiniti/README.md` 与 Nura 设备页逐项验证：

- [ ] 内核启动、rescue/install 屏、重启与回滚
- [ ] 显示：1272×2772 60Hz（后续再评估高刷/亮度）
- [ ] 触摸（Synaptics S3910）、按键
- [ ] GPU / Mesa / turnip
- [ ] Wi-Fi（WCN7860/ath12k）、Bluetooth（hci_qca + radio-addr）
- [ ] 传感器（ADSP / hexagonrpcd / steinerd：加速度计、陀螺仪、磁力计、距离、色温）
- [ ] 振动马达（hapticd / PMIH0108 LRA）
- [ ] 音频（TFA9865 扬声器、麦克风、通话路由）
- [ ] 充电与电池（含旁路充电、温度）
- [ ] 基带：通话、短信、移动数据、SIM PIN（dmail / ModemManager / callaudio）
- [ ] 摄像头（IMX906 / OV50D40 / S5KJN5 / IMX709）
- [ ] 指纹（UFF）
- [ ] USB/OTG/DisplayPort、s2idle 休眠
- [ ] Droidloom / Android 应用与通知集成
- [ ] 区域相关项：双卡、运营商配置、频段、eSIM（按 PLK110 实际固件与原厂配置验证）

### 阶段 7：修复、上游化与文档

- [ ] 将区域/模板/固件层面的适配整理成 Perpetua / Phonewave 的补丁或说明（硬件配置直接复用 `devices/infiniti`）
- [ ] 向 Denial 上游提交 issue/PR 或设备请求，附带测试日志与硬件状态
- [ ] 将可公开的构建脚本、配置、说明整理进本仓库；私有固件继续放在 vault
- [ ] 维护本项目的构建/验证笔记与恢复手册

---

## 5. 主要风险与待确认项

- **stock 模板不匹配**：上游脚本硬编码 CPH2747 的 stock `boot.img` SHA；PLK110 硬件虽相同，但仍需使用目标设备/槽位对应的 stock 模板并重新验证 AVB/header。
- **固件版本不匹配**：`stock-firmware.conf` 对应 `Kaanapali.LA.1.0.r1-00850-STD.PROD-1`，实际设备固件基线可能不同，需要确认或准备匹配固件。
- **数据丢失**：没有 `denial` 分区时写入 `userdata` 会清空 Android 数据；即使保留另一 slot，Android 加密数据也可能受 TrustZone 密钥影响。
- **上游状态**：OnePlus 15 尚未出现在官网“可安装”设备表，可能存在尚未发布的 boot image 或进行中的适配；先使用代码自己构建，失败时保留完整恢复路径。
- **构建依赖**：需要 Rust >= 1.85、`avbtool`、`unpack_bootimg`、`erofs-utils` 等工具。
- **私有材料**：原厂 `boot.img`、固件、设备备份不得进入公开仓库。

---

## 6. 前期调研记录（2026-12-24）

### 6.1 设备与分区检查（只读）

- 设备系列：OnePlus 15 `PLK110`
- 分区：A/B 双槽均有完整 boot chain 分区，当前活动槽以 `fastboot getvar current-slot` 为准
- 没有 `denial` 分区 → 官方安装器将根文件系统写入 `userdata`（会清空 Android 数据）
- stock 设备树根节点：
  - model：`Qualcomm Technologies, Inc. Canoe MTP,infiniti`
  - compatible：`qcom,canoe-mtp qcom,canoe qcom,canoep-mtp qcom,canoep qcom,mtp`
- bootloader bootargs 中的项目号：`oplusboot.prjname=24831`
- stock bootargs 面板：`msm_drm.dsi_display0=qcom,mdss_dsi_panel_AD296_P_3_A0020_dsc_cmd:PanelID-0x00670400:...`、`touch_panel0=0:synaptics-s3910:boe`
- 原厂 boot 镜像：AVB `SHA256_RSA4096`，header v4，kernel-only，无 ramdisk；`vendor_boot` 含约 6.3 MB DTB；`dtbo` 为原厂签名
- `modem` 分区每槽 350 MB、`bluetooth` 分区每槽 12 MB；`modem` 内含 ADSP/CDSP/modem/IPA 固件，`bluetooth` 内含蓝牙 patch/NVM
- 刷机前应完整备份 boot chain（boot/init_boot/vendor_boot/dtbo）、modem/bluetooth、persist、modemst 等分区并校验；备份属于私有材料，不公开

### 6.2 已知差异与验证结论

- PLK110 的 `modem` 固件哈希与上游 CPH2747 `stock-firmware.sha256` 不同；`stock-firmware` 对哈希不匹配只警告，只要 `required` 文件存在即可继续
- 面板驱动没有读取/校验面板 ID，只按 `oneplus,infiniti-aa601` 匹配；`AD296_P_3_A0020` 是否与 `AA601_P-7-A0020` 共用 DDIC/初始化序列需要真机验证
- `fdt-handoff` 要求 bootloader bootargs 命中 `stock-bootargs` 之一；已将 `oplusboot.prjname=24831` 加入 `patches/` 中的补丁，并在 DTB 中验证包含 `24831` 与 `24863`
- 已用 `devices/boot/android-gki` 对 PLK110 stock boot 模板生成新 boot 镜像，保留 header/AVB 属性并生成 `Algorithm: NONE` hash footer；`avbtool verify_image` 与 `unpack_bootimg` 静态验证通过

### 6.3 构建记录与环境注意事项

- 已完成 `linux-perpetua` `devices/infiniti` 配置生成与 `Image + modules` 构建（约 13 分钟），内核版本 `7.3.10+`
- 构建注意事项：
  - 某些发行版的 `erofs-utils 1.4` 不支持 `mkfs.erofs -b4096`，可去掉该参数（默认 4K block）
  - 不 strip 模块会导致 tail 超出 boot 分区，需要 `INSTALL_MOD_STRIP=1`；strip 后模块约 19 MB、`tail.erofs` 约 22 MiB
  - `phonewave` 的私有 `linux-perpetua-build` 工具不可公开获得，本地可用 `devices/config` + `make` 构建 `Image modules`，再用 `image/boot-tail` 和 `devices/boot/android-gki` 打包
- Denial 官方通用镜像 `denial-mobile-2026.12.20.zip`（SHA-256 `5c6fee7189dc1f8c2fb385076c4c1c7839cdae2698aeaa251054efd169bcba18`）已校验；其中 `userdata.img` 约 4.88 GB（解压后）、`init_boot.img` 8 MB（header v4、无 kernel、ramdisk 约 3.46 MB）、`flash.sh`
- `flash.sh` 在没有 `denial` 分区的设备上会把根文件写入 `userdata`，会清空 Android 数据，刷写前需要先备份用户数据并明确确认

所有原厂 `boot.img`、固件、分区备份、设备序列号和令牌均属于私有材料，不进入本仓库。
