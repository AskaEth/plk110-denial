# extroot debug v7 开机动画修复单变量变体（M103）：v7a reset / v7b phytiming / v7f reset250

最后更新：2026-12-29

范围：纯离线构建与静态验证，未接触真机/SSD、未刷写、未 push。基于 v6-nodp 基线提交
`24acf19e0`（v5d + `0039` 禁用 `mdss_dp0` + `qcom,dpu-disable-multirect`），把 M67 在旧
基线上做的三个单变量诊断补丁（`0038-v5a`/`0038-v5b`/`0038-v5f`）原样适配到 v6 基线，
重新建立隔离 git worktree 与单一增量构建树，构建三个 extroot debug v7 启动镜像：
`boot-debug-extroot-v7a-reset.img`、`boot-debug-extroot-v7b-phytiming.img`、
`boot-debug-extroot-v7f-reset250.img`（均 AskaEth@perpetua）。

> **三个变体均为临时诊断单变量。** 每个变体相对 v6-nodp 只改一处，互相并列 A/B，
> **不要叠加理解**；任一补丁都单独基于 v6 基线 `24acf19e0` 应用。保留 v6 的
> `0037-01`（RGB 强制 LINEAR）、`0037-02`（显示调试日志）、`0038-v5d`（禁 multirect）与
> `0039`（`&mdss_dp0 disabled`）不变。

## 0. 变体总览与产物名

| 变体 | 启动镜像（`releases/local-infiniti-v74-extroot-v7/`） | 相对 v6-nodp 的唯一变量 | 源码补丁（基于 v6 基线 `24acf19e0`） | 主要预期日志特征 |
| --- | --- | --- | --- | --- |
| v7a | `boot-debug-extroot-v7a-reset.img` | PLK110 首次上电禁用 splash 旁路，强制走 `dsi_sw_reset()` 与 PHY reset（PR #341 风格；等价 v5a） | `patches/0041-v7-bootanim-reset.patch` | `dsi-reset: splash=0 boot_stream=0 sw_reset=1` |
| v7b | `boot-debug-extroot-v7b-phytiming.img` | handover 停 PLL 前保存并加载 bootloader PHY lane timing（非 boot_stream 分支；等价 v5b） | `patches/0042-v7-bootanim-phytiming.patch` | `dsi-phy: handover save+load boot timing t_lpx=... hs_rqst=... bitclk=...` |
| v7f | `boot-debug-extroot-v7f-reset250.img` | AD296 首次 warm-start 复位保持由 5 ms 延长到 250 ms（等价 v5f） | `patches/0043-v7-bootanim-reset250.patch` | `panel reset: 250 ms hold` |

共享 `init_boot-extroot.img` 复用 v4/v5/v6 同一镜像（SHA-256 `32e75747...`，未重建）；真机若已
刷同哈希镜像只需刷 `boot`。

## 1. 背景与实验设计

- M90 真机 bringup（`notes/extroot-v6-bringup.md` §4.2）在 v6-nodp 上已可进 Denial OOBE，
  但仍有“开机动画起始画面花屏、播放结束停在末帧，单按电源键灭屏再亮屏后正常绘制”。M90
  根因排序（结合 `notes/boot-animation-transition.md`、`notes/display-community-survey-2.md`）：
  1. **首次 DSI 上电走 splash 旁路**：PLK110 DTS 无 `memory-region` → `boot_stream=false`，
     但 `msm_dsi_host_register()` 仍置 `splash=true`，首次 `msm_dsi_host_power_on()` 跳过
     `dsi_sw_reset()`、`msm_dsi_host_reset_phy()` 也提前返回，controller/PHY 继承 bootloader
     状态；对应 PR #341/PR #397 方向 → **v7a**。
  2. **bootloader DSI PHY lane timing 未保存/加载**：`pll->handover` 为真但 `clk_req->boot_stream`
     为假时只停 bootloader PLL；`dsi_7nm_phy_enable()` 顶部无条件 `load_boot_timing()` 早于
     保存，且 handover 停止前不重新 save+load → **v7b**。
  3. **AD296 复位保持过短（5 ms）**：DDIC 可能未真正退出/重置状态，warm-start 初始化时序
     受影响 → **v7f**。
- 本次把三个候选做成基于 v6-nodp 的独立单变量，便于在外部 SSD rootfs 上逐个 A/B（一次只刷
  一个镜像），同时保留 v6 的 `0039`（msm_drm 绑定成功的前提）与 `0037-02` 显示调试日志。
- 三个补丁相对 M67 的 `0038-v5a/v5b/v5f` **diff 主体逐字节一致**，只重新建立 commit（更新
  基线说明与提交信息为 v7/M103、基于 `24acf19e0`）。

## 2. 输入、补丁与隔离环境

环境：WSL（root，经 SSH + `wsl -d cyrene-wsl` 调用），`$WORKSPACE=/root/PLK110-denial`。

| 项目 | 值 |
| --- | --- |
| 内核基线 | `$WORKSPACE/linux-perpetua-v74`，分支 `plk110`，HEAD `96936b752b5033e0c3977fd76b00c975b40eca60`，release `7.4.0` |
| v6 基线提交 | `24acf19e0644c9e0d1dae5b83b81aa8f637e4260`（`f58332f47` + `0039` 禁用 `mdss_dp0`） |
| 隔离 worktree | `$WORKSPACE/tmp-m103/linux-perpetua-m103`（`git worktree add --detach ... 24acf19e0`，build 后已删除） |
| 变体分支/提交 | `m103-v7a-reset` `f41fa9e2ce7b907b66a828df29a139eec11e1f7e`；`m103-v7b-phytiming` `d064c5d45eb4a9f886542b8221d9a679a857791d`；`m103-v7f-reset250` `3ad70bb9776a79943a10316a32aebc00b82baea5`（构建后删除临时分支） |
| 单一构建树 | `$WORKSPACE/build-infiniti-v74-extroot-v7`（v7a 全量编译；v7b/v7f 依次切换分支增量编译；验证后删除） |
| 输出目录 | `$WORKSPACE/releases/local-infiniti-v74-extroot-v7` |
| Phonewave | `$WORKSPACE/phonewave-main`，分支 `infiniti-main`，HEAD `8b505d8` |
| Tail 暂存 | `$WORKSPACE/tmp-m93/tail-stage`（`tmp-m53` 已随 12-29 晚清理删除，复制到 `tmp-m103/tail-stage`，112 KB） |
| Stock boot 模板 | `$WORKSPACE/vault/infiniti/stock/boot.img` |
| Init_boot | 复用 v4/v5/v6 同一镜像 `32e7574739fb1b2303fd8acd31a2d4ac9de1507f0de24c45400a7d2df4c43f9c`（复制自 v6 release；真机 earlylog 版本另为 `fb1f9af7...`，未重建） |
| 补丁/脚本副本 | `$WORKSPACE/tmp-m103/scripts` 复制自 `repo/scripts`，与项目提交一致：`build-boot-local.sh` `cf3b0330...`、`infiniti-debug.config` `57fbb51a...`、`infiniti-external-root.config` `31167fe0...` |
| 确定性工具 wrapper | `$WORKSPACE/tmp-m103/bin/{pahole,mkfs.erofs}`（同 M85/M93：去掉 `pahole -j`、`mkfs.erofs` 固定 `-U 12345678-1234-1234-1234-123456789abc`） |

隔离说明：三个变体只以独立分支/提交存在于 `tmp-m103/linux-perpetua-m103`；共享
`linux-perpetua-v74` 保持主线 `96936b752` 干净；`phonewave-main`、`vault` 未改动；已有
`releases/local-infiniti-v74-extroot-v6/`、`local-infiniti-v74-extroot-v7-refresh/`、
`local-infiniti-v6-nonextroot/` 输出未改动（§5 末核对）。

清理后恢复说明：12-29 晚宿主机清理曾删除 `tmp-m103` 与所有 `build-infiniti*`，并把
`m103-*` 分支对象 prune 成悬空 ref；恢复后从项目补丁 `0041/0042/0043` 以相同
author/committer 时间与提交信息重新 `git am`，重建出**完全相同的 commit SHA**
（`f41fa9e2c`/`d064c5d45`/`3ad70bb97`）后完成构建。

补丁与哈希（均基于 v6 基线 `24acf19e0`，可直接 `git am` 到 v6-nodp）：

| 补丁 | 提交 | SHA-256 |
| --- | --- | --- |
| `patches/0041-v7-bootanim-reset.patch` | `f41fa9e2ce7b907b66a828df29a139eec11e1f7e` | `a601c106f972f746547788cb85734a15f5e053b0f95c32b2372b5ecd41b6bb4a` |
| `patches/0042-v7-bootanim-phytiming.patch` | `d064c5d45eb4a9f886542b8221d9a679a857791d` | `d524ff1d12a4fc7e445fe4b90cabf03fe346d29cf59f68e023dada812e72cd85` |
| `patches/0043-v7-bootanim-reset250.patch` | `3ad70bb9776a79943a10316a32aebc00b82baea5` | `879f4500b07987d0508229b9eda8b48957858a15b23ab7a6ca84db4680d6121e` |

## 3. 构建命令与可复现性环境

Wrapper `$WORKSPACE/tmp-m103/run-debug-extroot-v7.sh <variant> <branch>` 与 v6 wrapper 同结构，
使用 v7 的 worktree/构建树/输出目录，并设置：

```sh
export PATH="$WORKDIR/tmp-m103/bin:$PATH"
export KBUILD_BUILD_USER=AskaEth
export KBUILD_BUILD_HOST=perpetua
export KBUILD_BUILD_TIMESTAMP="Tue Dec 29 10:00:00 UTC 2026"
export KBUILD_BUILD_VERSION=1
```

首个变体（v7a）在新构建树全量编译 `Image modules`（`--variant debug` +
`scripts/infiniti-debug.config` + `--extra-config scripts/infiniti-external-root.config` +
`--variant-suffix -extroot-v7a-reset`，`JOBS=12`）；此后在**同一个**增量构建树依次切到 v7b、v7f，
`make Image modules` 后由 `build-boot-local.sh --variant debug` 打包。三个变体共享相同
`KBUILD_BUILD_TIMESTAMP`/`KBUILD_BUILD_VERSION=1`，内核横幅均为
`Linux version 7.4.0 (AskaEth@perpetua) (Android ... clang 19.0.1, LLD 19.0.1) #1 SMP PREEMPT_DYNAMIC Tue Dec 29 10:00:00 UTC 2026`。

前置检查：`tmp-m93/build.rc` 为 `0` 且无 `make` 运行后开始；仅使用
`build-infiniti-v74-extroot-v7` 一个构建树，按 v7a → v7b → v7f 顺序复用，
`df` 前/后记录见 §5 与 `releases/local-infiniti-v74-extroot-v7/evidence/disk-guard-*.txt`。

实际执行（WSL 内，attach 长会话避免 WSL idle 关闭）：

```sh
./run-debug-extroot-v7.sh v7a-reset m103-v7a-reset > build-v7a-reset.log 2>&1
./verify-v7.sh v7a-reset > verify-v7a-reset.out 2>&1
./run-debug-extroot-v7.sh v7b-phytiming m103-v7b-phytiming > build-v7b-phytiming.log 2>&1
./verify-v7.sh v7b-phytiming > verify-v7b-phytiming.out 2>&1
./run-debug-extroot-v7.sh v7f-reset250 m103-v7f-reset250 > build-v7f-reset250.log 2>&1
./verify-v7.sh v7f-reset250 > verify-v7f-reset250.out 2>&1
```

二次确定性验证（`pass2.sh`）：在切换分支后删除 `vmlinux`、`vmlinux.unstripped`、`System.map`、
`arch/arm64/boot/Image`、`.tmp_vmlinux*`、`include/generated/utsversion.h`、
`init/version-timestamp.o`，重新执行相同 wrapper 构建并在同一构建树重新打包；pass1/pass2 的
boot img、`Image`、`System.map`、`tail.erofs` 哈希逐项一致（`evidence/pass1-sha.txt`、
`pass2-sha.txt`、`determinism.txt`）。

## 4. 产物与哈希

`$WORKSPACE/releases/local-infiniti-v74-extroot-v7/`（顶层 + 三个变体目录）：

| 变体 | 启动镜像（均 100,663,296 B） | boot img SHA-256 | Image（53,565,952 B）SHA-256 | System.map SHA-256 | tail.erofs（25,157,632 B）SHA-256 | manifest.json SHA-256 |
| --- | --- | --- | --- | --- | --- | --- |
| v7a | `boot-debug-extroot-v7a-reset.img` | `b744132d22a3beec035e6bbf4569b5d20751105cf0fad8ae5e255eb7bd7b3bca` | `1d53c83c5570142b590b20b14d728e2cff5f367a48e944f249d1181c7d6e6f41` | `bee4c0567b1c1620004acb4ddf8ff522066640d87760594f6a619e8e76d770e3` | `b5361685cc18ee99f4829f43f4de61df6d143fe0bdc9e2666cce6ece547f65c7` | `1ca40303d3823797b7f6457e8071cd1286c470a72fab5d657a7eb10ba938f6e6` |
| v7b | `boot-debug-extroot-v7b-phytiming.img` | `d04ca8e6ef65b58e7349373e6038d7d46f8685da2f307422e654880e43a1a814` | `156b8c961416d0290ee0306ec8e36edd5e4aabb548c2b2fc4729042a809e2d92` | `9ac8f7620d5a0739a2987e96d311141e74853301769e49a154ff35622616a7f4` | `85c3040069d8e5b61a94df9473863ae0b39464d9b6d39ec34c4ce84d458aa556` | `28b91cdb8370afb535248c88c7f0a2173cc6689e01e21f684c8916f38b4a7536` |
| v7f | `boot-debug-extroot-v7f-reset250.img` | `19b57483674d585584e2566cf0e452ac8d5a11db383416bb8102a6f1649fc315` | `78b5761a93f870d1b161100030704792ebf1db6c3f6f928224c83f8c1fb2a6dc` | `7833dc8eae33501e7ec15a68014602a3f90299745f45915fd4c2d495020769bc` | `2065f443dc76c2c27e1aca9d68d10b322ac41443a4b9cb6c385d6e885f477012` | `56e3b095c92d0baa6919d14fe6ae0a058aa9341df47ba5376b8df5b68d262f7e` |

- 顶层 `init_boot-extroot.img`（8,388,608 B）复用 v6，SHA-256
  `32e7574739fb1b2303fd8acd31a2d4ac9de1507f0de24c45400a7d2df4c43f9c`。
- 三个变体 `artifacts/kernel.config`（263,368 B）与 v6-nodp 逐字节相同，SHA-256
  `71838f052064ed9dabdc97cb9a07a1ac511d68cc6fc6498a2313b1eeaf576152`。
- 顶层 `SHA256SUMS`（4 项：三个 boot img + `init_boot-extroot.img`）与三个变体目录内
  `SHA256SUMS`（4 项：Image、kernel.config、tail.erofs、boot img）`sha256sum -c` 全部 OK；
  顶层与变体目录内 boot img `cmp` 一致（`TOP_AND_VARIANT_BOOT_IDENTICAL`）。
- 各变体目录保留 `artifacts/{Image,kernel.config,System.map,Module.symvers}`、`tail.erofs`、
  `manifest.json`、`modules-root/`、`evidence/`、自身 `SHA256SUMS`；顶层另建 `evidence/`
  保存 verify 输出、构建/pass2 日志、pass1/pass2 哈希、determinism 记录、tool-wrappers、
  disk-guard、wrapper/verify/pass2 脚本与 v7f 反汇编片段。
- 三个 `manifest.json` 内容为 `{"release": "7.4.0", "device": "infiniti", "variant":
  "debug-extroot-v7{a-reset,b-phytiming,f-reset250}", "extra_config":
  "/root/PLK110-denial/tmp-m103/scripts/infiniti-external-root.config"}`。

## 5. 静态验证

每个变体构建后立即运行 `$WORKSPACE/tmp-m103/verify-v7.sh <label>`（输出保存到产物
`evidence/verify-v7*.out`）。

### 5.1 全部变体共同项

- **构建源**：构建时 `tmp-m103/linux-perpetua-m103` 处于对应分支提交且 `git status` 干净
  （v7a `f41fa9e2c`、v7b `d064c5d45`、v7f `3ad70bb97`，共同基线 `24acf19e0`）；
  每变体相对基线仅 diff 单文件（v7a `dsi_host.c` +8/-1；v7b `dsi_phy_7nm.c` +10；
  v7f `panel-oneplus-infiniti-aa601.c` +2/-1）。
- **内核横幅**：三个 `artifacts/Image` 均含 `Linux version 7.4.0 (AskaEth@perpetua)`
  （`BANNER_ASKETH_PERP=1`），版本 `#1 SMP PREEMPT_DYNAMIC Tue Dec 29 10:00:00 UTC 2026`。
- **配置/内建模块**：`CONFIG_SAME_AS_V6=yes`（与 v6 `71838f05...` 逐字节一致，
  `CONFIG_BUILTIN_DTB_NAME="qcom/kaanapali-oneplus-infiniti-extroot"`）；`modules.builtin`
  含 `uas.ko`、`qcom_battmgr.ko`、`qcom_pil_info.ko`、`qcom_q6v5_pas.ko`、`qcom_sysmon.ko`，
  `modules-root` 中对应 `.ko*` 残留为 0。
- **boot 镜像**：均 100,663,296 B；`avbtool verify_image` 通过（NONE vbmeta footer；
  sha256 hash 覆盖 78,729,216 bytes）；`unpack_bootimg` header v4、ramdisk 0、
  os version 17.0.0 / 2026-11、cmdline 空；解包 kernel 与 `artifacts/Image` `cmp` 一致；
  `kernel_size=53,565,952`、`tail_size=25,157,632`、`tail_offset=53,571,584 match=True`。
- **0037-02 调试日志保留**：三个 `Image` 中 `dpu-plane: prepare_fb`/`check`/`commit` 各 1，
  `dpu-sspp: %s fmt=` 2，`dpu-dsc: intf`/`dpu-vid: intf`/`dsi-mode: set`/`dsi-timing: mode=`/
  `dsi-dsc: params`/`dsi-dsc: timing` 各 1，`QCOM_COMPRESSED` 1、`LINEAR` 2。
- **DTB（v6 基线，未改）**：`kaanapali-oneplus-infiniti-extroot.dtb` SHA-256
  `7549f9b33ce30830db8f2025036a83d50a336c0ad5f38af1bbf1696020ebfbcd`（与 v6 相同）；
  `display-subsystem@9800000` okay 且 `qcom,dpu-disable-multirect` 存在，
  `display-controller@9801000` 存在且 multirect，`dsi@9ac0000` okay，`dsi@9ac3000` disabled，
  `displayport-controller@9ad2000` status disabled（`DP0_STATUS_DISABLED=True`），
  `usb@a600000` okay 且 `role-switch-default-mode = "host"`；Image 字符串
  `qcom,dpu-disable-multirect` = 2（v6=2）、`role-switch-default-mode` = 2。
- **确定性**：pass1 与 pass2（强制删除 vmlinux/System.map/Image/utsversion 后重链重打包）
  三个变体的 boot img、`Image`、`System.map`、`tail.erofs` 哈希全部一致
  （`evidence/determinism.txt`：`pass1 == pass2`）。
- **既有产物未改动**：v6-nodp boot `6a002fc3...`、v6 init_boot `32e75747...`、
  v7-refresh boot `5880fa4d...` 哈希不变。

### 5.2 逐变体二进制证据

- **v7a**：Image 中 `dsi-reset: splash=%d boot_stream=%d sw_reset=%d` 出现 1 次
  （`dsi-reset=1`、`dsi-phy-handover=0`、`panel-reset-250=0`；`oneplus,infiniti` = 8）；
  `vmlinux` 符号：`msm_dsi_host_register` `0xb8`（基线 `0x70`）、`msm_dsi_host_power_on`
  `0xdf8`（基线 `0xdbc`）、`dsi_7nm_phy_enable` `0xe30`、`oneplus_aa601_prepare` `0x4d4`，
  与 v5a 证据一致（`!of_machine_is_compatible("oneplus,infiniti")` 使 splash=false）。
- **v7b**：Image 中 `dsi-phy: handover save+load boot timing` 出现 1 次
  （`dsi-reset=0`、`dsi-phy-handover=1`、`panel-reset-250=0`；`oneplus,infiniti` = 7）；
  `dsi_7nm_phy_enable` 大小 `0xe30 → 0xd20`，新增符号 `dsi_7nm_phy_save_boot_timing`
  （`0x224`），其余符号与 v6 基线一致；与 v5b 证据一致。
- **v7f**：Image 中 `panel reset: 250 ms hold` 出现 1 次（`dsi-reset=0`、
  `dsi-phy-handover=0`、`panel-reset-250=1`；`oneplus,infiniti` = 7）；
  `oneplus_aa601_prepare` 大小 `0x4d4 → 0x4d8`；`llvm-objdump` 反汇编
  （`evidence/v7f-disasm-msleep250.txt`）确认 reset 保持处为 `mov w0, #0xfa`（250）后
  `bl msleep`，并保留 20 ms display-off / 120 ms sleep-in 与 25 ms 序列，与 v5f 证据一致。

### 5.3 磁盘与清理（disk guard）

- 构建前 `df -h / /mnt/c`（`evidence/disk-guard-before.txt`）：`/mnt/c` 79G 可用（used 399G，
  84%）、`/` 880G 可用（used 77G）。
- 构建后/清理后（`evidence/disk-guard-after.txt`）：`/mnt/c` 78G 可用（used 400G，84%）、
  `/` 879G 可用（used 78G）；已删除唯一构建树 `build-infiniti-v74-extroot-v7`、临时
  `tmp-m103`（含 worktree/脚本/wrapper/日志；日志与验证输出已复制到产物 `evidence/`）、
  `git worktree remove --force`、临时分支 `m103-*`，`sync` + `fstrim -v /`（trim 925.9 GiB）。
  `git worktree list` 仅剩 `linux-perpetua-v74` 主线 `plk110` 工作区，无 `build-infiniti*`/
  `tmp-m103*` 残留。

## 6. 真机刷写与测试步骤（未执行）

前置与 `notes/external-usb-root.md` §10.5 相同：备份当前活动槽
`boot`/`init_boot`/`vendor_boot`/`dtbo`/`vbmeta` 与只读 `persist`；刷入匹配固件的 `flags=3`
vbmeta；外置 SSD 按该笔记 §6 准备；Android 侧已卸载/弹出 `denial`。一次只刷一个变体，仅刷当前
活动槽（若设备已刷过同哈希 `init_boot`，例如 `init_boot-extroot-earlylog.img`，可只刷 `boot`）：

```sh
fastboot flash boot      boot-debug-extroot-v7a-reset.img     # 依次换成要测的变体
fastboot flash init_boot init_boot-extroot.img                # 同哈希可跳过
fastboot reboot
```

回滚：刷回原 `boot` 备份，或刷回可启动的 v6-nodp
`boot-debug-extroot-v6-nodp.img`（SHA-256 `6a002fc3...`）；不要把多个变体叠加到同一镜像，
不要刷另一槽、`persist`、`modemst1/2` 或分区表。

测试要点（每个变体都保留 0037-02 显示日志，即使花屏也请抓取日志）：

```sh
journalctl -k -b --no-pager | grep -E 'dpu-plane:|dpu-sspp|dpu-vid:|dpu-dsc:|dsi-mode:|dsi-timing:|dsi-dsc:|dsi-reset:|dsi-phy:|panel reset:'
dmesg | grep -E 'dpu-plane:|dpu-sspp|dpu-vid:|dpu-dsc:|dsi-mode:|dsi-timing:|dsi-dsc:|dsi-reset:|dsi-phy:|panel reset:'
cat /sys/fs/pstore/console-ramoops-0 2>/dev/null | grep -E 'dpu-plane:|dpu-sspp|dpu-dsc:|dsi-dsc:|dsi-reset:|dsi-phy:|panel reset:'
```

- v7a：确认出现 `dsi-reset: splash=0 boot_stream=0 sw_reset=1`；观察开机动画起始是否仍花屏、
  是否不再停在末帧。
- v7b：确认出现 `dsi-phy: handover save+load boot timing t_lpx=...`，记录
  `t_lpx/hs_rqst/bitclk` 与 v5b 对照。
- v7f：确认出现 `panel reset: 250 ms hold`，观察开机动画/面板初始化变化。
- 每个变体记录开机动画起始花屏是否消失/变化、是否停在末帧，电源键灭屏再亮后是否仍能恢复
  正常绘制，并保留 `dpu-plane` 实际格式/`mod=LINEAR`/`ubwc=0` 与 `dsi-dsc`/`dpu-dsc` 参数
  便于与 v6-nodp 对照。

## 7. WSL 临时产物与清理

- 保留：`$WORKSPACE/releases/local-infiniti-v74-extroot-v7/`（顶层三个 boot img、
  `init_boot-extroot.img`、`SHA256SUMS`、`evidence/`；三个变体目录含 `artifacts/`、
  `evidence/`、`modules-root/`、`tail.erofs`、`manifest.json`、`SHA256SUMS`）。未同步到
  手机/Windows，未刷写。
- 已删除：`$WORKSPACE/build-infiniti-v74-extroot-v7`（唯一构建树）、
  `$WORKSPACE/tmp-m103`（含源 worktree、脚本、wrapper 与日志副本，关键日志已复制到产物
  `evidence/`）；临时分支 `m103-v7a-reset`/`m103-v7b-phytiming`/`m103-v7f-reset250` 已删除，
  `git worktree list` 仅剩主线 `linux-perpetua-v74`（`plk110` `96936b752`）。最终
  `df -h / /mnt/c`：`/mnt/c` 78G 可用、`/` 879G 可用（`fstrim` 释放 925.9 GiB）。
- Termux 侧仅修改本笔记与 `patches/0041-v7-bootanim-reset.patch`、
  `patches/0042-v7-bootanim-phytiming.patch`、`patches/0043-v7-bootanim-reset250.patch`。
