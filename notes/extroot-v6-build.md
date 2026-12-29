# extroot debug v6（M85）：禁用 mdss_dp0 解除 DRM component master 阻塞

最后更新：2026-12-29

范围：纯离线构建与静态验证，未接触真机/SSD、未刷写、未 push。基于 v5d（`f58332f47`，
v4 显示调试基线 + `qcom,dpu-disable-multirect`）建立新的隔离 git worktree
（`$WORKSPACE/tmp-m85/linux-perpetua-m85`）与新的构建树
（`$WORKSPACE/build-infiniti-v74-extroot-v6`），在 PLK110 板级 DTS 中把 `&mdss_dp0` 改为
`status = "disabled"`，构建 extroot debug v6 启动镜像 `boot-debug-extroot-v6-nodp.img`。
补丁保存为 `patches/0039-disable-mdss-dp0-drm-bind.patch`。

> **这是临时诊断变体。** 仅关闭 mdss_dp0 以验证 msm_drm component master 是否能不再等待
> deferred 的 DisplayPort 组件并绑定 DSI+DPU、暴露 `/dev/dri`；未改 DSI/面板/DPU/GPU 或
> sound 节点，DP audio 诊断期间随之不可用；验证完成后应回退或转为正式修复。

## 1. 背景与设计

M91/M92 真机启动（自定义 udev probe 跳过 audio-codec）可进入 systemd `graphical.target`，
Denial 能启动但无 `/dev/dri`，`msm_drm` component master 始终不绑定。`devices_deferred` 中
`9ad2000.displayport-controller` deferred，`aux_bridge` deferred（failed to acquire
drm_bridge），`wcd939x-usbss`/`pmic_glink.altmode` 也 deferred；其余显示组件（msm-mdss、
msm_dpu、msm_dsi、msm_dsi_phy、dispcc、adreno、adreno_gmu、qcom-qmp-combo-phy）均已绑定。

`mdss_dp0`（`displayport-controller@9ad2000`，compatible `qcom,kaanapali-dp`/`qcom,sm8650-dp`）
在板级 DTS 中被设为 `status = "okay"`；其 controller 与 aux bridge 依赖未就绪导致组件无法
绑定，从而阻塞 `msm_drm` master。v6 只在 `arch/arm64/boot/dts/qcom/kaanapali-oneplus-infiniti.dts`
把该节点覆盖为 `status = "disabled"`，保留 DSI0/面板/DPU/GPU、`qcom,dpu-disable-multirect`
以及 0037-02 显示调试日志不变，使 msm_drm 只等待 DSI+DPU 组件并绑定。

## 2. 输入、补丁与隔离环境

环境：WSL（root，经 SSH + `wsl -d cyrene-wsl` 调用），`$WORKSPACE=/root/PLK110-denial`。
工具链 `. $HOME/kernel-env.sh`，`TOOLS_PATH=$WORKSPACE/tools`；脚本副本
`$WORKSPACE/tmp-m85/scripts` 复制自 `tmp-m67/scripts`（与项目提交一致，SHA-256 同 v5 笔记）。

| 项目 | 值 |
| --- | --- |
| 内核基线 | `$WORKSPACE/linux-perpetua-v74`，分支 `plk110`，HEAD `96936b752b5033e0c3977fd76b00c975b40eca60`，release `7.4.0` |
| v5d 基线提交 | `f58332f476d07f717dab39458fa9011a953591f0`（v4 基线 `f57b2704` + `qcom,dpu-disable-multirect`） |
| 新隔离 worktree | `$WORKSPACE/tmp-m85/linux-perpetua-m85`，分支 `m85-v6-nodp` |
| v6 提交 | `24acf19e0644c9e0d1dae5b83b81aa8f637e4260`（`f58332f47` + `&mdss_dp0 status="disabled"`） |
| 新构建树 | `$WORKSPACE/build-infiniti-v74-extroot-v6`（全新） |
| 新输出目录 | `$WORKSPACE/releases/local-infiniti-v74-extroot-v6` |
| Phonewave | `$WORKSPACE/phonewave-main`，分支 `infiniti-main`，HEAD `8b505d8`，干净 |
| Tail 暂存 | `$WORKSPACE/tmp-m53/tail-stage` |
| Stock boot 模板 | `$WORKSPACE/vault/infiniti/stock/boot.img` |
| Init_boot | 复用 v5/v4 同一镜像，SHA-256 `32e7574739fb1b2303fd8acd31a2d4ac9de1507f0de24c45400a7d2df4c43f9c` |

隔离说明：v6 只以独立分支/提交存在于 `tmp-m85/linux-perpetua-m85`；共享
`linux-perpetua-v74` 仍为 `96936b752` 且干净；`tmp-m55`（`0069aa023`）、`tmp-m64`
（`7f9aec3df`）、`tmp-m67`（当前 `m67-v5f-panelreset` `eb7808dd5`）、`phonewave-main`
（`8b505d8`）均干净；已有 normal/v2/v3/v4/v5 输出、历史构建目录与 v5 构建树未改动。

补丁：`patches/0039-disable-mdss-dp0-drm-bind.patch`
（commit `24acf19e0`，SHA-256 `3ed330c2f48e17aabef348a66e8578d7784c53e8b84cb19a0bf4edef1dd9001c`），
单文件 1 行改动（`&mdss_dp0` 的 `okay` → `disabled`），基于 v5d 提交生成，可直接 `git am`
到 v5d 之上。

## 3. 构建命令与可复现性环境

Wrapper `$WORKSPACE/tmp-m85/run-debug-extroot-v6.sh`（SHA-256
`575affb855c7cb3eae957624234c67a1fc3c6227f476a55b144d6fc11167d9af`）与 v5 wrapper 同结构，
使用 v6 的 worktree/构建树/输出目录，并设置：

```sh
export PATH="$WORKDIR/tmp-m85/bin:$PATH"     # 仅本构建的确定性工具 wrapper，见下
export KBUILD_BUILD_USER=AskaEth
export KBUILD_BUILD_HOST=perpetua
export KBUILD_BUILD_TIMESTAMP="Tue Dec 29 07:53:29 UTC 2026"  # 固定为 v6 提交时间（UTC）
export KBUILD_BUILD_VERSION=1
```

首次构建：`./run-debug-extroot-v6.sh v6-nodp m85-v6-nodp`（基于新构建树全量编译
`Image modules`，`--variant debug` + `scripts/infiniti-debug.config` +
`--extra-config scripts/infiniti-external-root.config` + `--variant-suffix -extroot-v6-nodp`，
`JOBS=12`）。

可复现性发现与处理（v5 未固定这些变量）：

- 内核默认 `build-timestamp-auto=$(date)` 与 `.version` 自增使每次链接的 UTS_VERSION 变化；
  固定 `KBUILD_BUILD_TIMESTAMP` 与 `KBUILD_BUILD_VERSION=1` 后版本横幅稳定为 `#1 ... Tue
  Dec 29 07:53:29 UTC 2026`（与 v5d 的自动 `#4 ...` 格式不同，仅构建字符串不同）。
- 当前 `pahole` 为 v1.25，`scripts/Makefile.btf` 从 make jobserver 传入 `-j`（无数字），
  pahole 并行生成 BTF 结果逐次不同（实测同输入连续两次 `pahole -j12` 的 detached BTF
  SHA-256 不同），导致 vmlinux `.BTF`/System.map/Image 不可复现。`tmp-m85/bin/pahole`
  wrapper 仅去掉 `-j*` 参数再 exec 原 `pahole`（编译仍 `-j12`），日志见
  `tmp-m85/tool-wrappers.log`。
- `image/boot-tail` 调用 `mkfs.erofs -zlz4hc --all-root -T0`，erofs 1.4 默认随机 UUID，
  使 `tail.erofs` superblock UUID/校验和每次不同。`tmp-m85/bin/mkfs.erofs` wrapper 追加固定
  `-U 12345678-1234-1234-1234-123456789abc`（其余参数不变），日志见同一文件。
- 这些 wrapper 仅存在于 `tmp-m85/bin`，未修改项目脚本或 phonewave-main。

配置核对：v6 `artifacts/kernel.config` 与 v5d 逐字节仅差 `+CONFIG_CC_CAN_LINK=y`
（263,347 → 263,368 B）。把 v5d 的 `kernel.config` 用当前环境 `make olddefconfig` 也会新增该
行，属工具链能力探测（arm64 代码不使用，仅在 s390/arm/mips 的 Kconfig 被 select）；其余
debug/external-root 片段、DTB 名称与 9 项差异与 v5/v4 完全一致；相对 normal v74 debug 的
`diff -u` 为 19 行（9 项片段差异 + `CONFIG_CC_CAN_LINK=y`）。

## 4. 产物与哈希

`$WORKSPACE/releases/local-infiniti-v74-extroot-v6/`（顶层 + `debug-extroot-v6-nodp/`）：

| 文件 | 大小 (B) | SHA-256 |
| --- | --- | --- |
| 顶层 `boot-debug-extroot-v6-nodp.img` | 100,663,296 | `6a002fc3bd2c93b7d82f535bce685e98f076571a037d8d648e300a14f91fa211` |
| 变体 `debug-extroot-v6-nodp/boot-debug-extroot-v6-nodp.img` | 100,663,296 | 同上（与顶层 `cmp` 一致） |
| 顶层 `init_boot-extroot.img` | 8,388,608 | `32e7574739fb1b2303fd8acd31a2d4ac9de1507f0de24c45400a7d2df4c43f9c`（复用 v5） |
| `debug-extroot-v6-nodp/artifacts/Image` | 53,565,952 | `646632836d06537234f9e72b16318cf4607ca5a45e42fd1de1c7644a2200a4d6` |
| `debug-extroot-v6-nodp/artifacts/kernel.config` | 263,368 | `71838f052064ed9dabdc97cb9a07a1ac511d68cc6fc6498a2313b1eeaf576152` |
| `debug-extroot-v6-nodp/artifacts/System.map` | 9,704,440 | `7f938a1addea9a9b20fbc1045ebd44153de3bd1d20d486c6246c98e1e1761705` |
| `debug-extroot-v6-nodp/tail.erofs` | 25,157,632 | `ab6164c91e38d71605823c33f7cbbe709939a2147fcc89d5507cb6a072119f26` |
| `debug-extroot-v6-nodp/manifest.json` | 163 | `73b2f6d9450be984f57ec46ffbaa53a84eae1dd68540a657fd1b718885e25f49` |
| 构建树 DTB `kaanapali-oneplus-infiniti-extroot.dtb` | 169,407 | `7549f9b33ce30830db8f2025036a83d50a336c0ad5f38af1bbf1696020ebfbcd` |

- 顶层 `SHA256SUMS`（boot img + init_boot）与 `debug-extroot-v6-nodp/SHA256SUMS`（Image、
  kernel.config、tail.erofs、boot img）`sha256sum -c` 全部 OK。
- `manifest.json`：`{"release": "7.4.0", "device": "infiniti", "variant":
  "debug-extroot-v6-nodp", "extra_config":
  "/root/PLK110-denial/tmp-m85/scripts/infiniti-external-root.config"}`。
- 目录 `debug-extroot-v6-nodp/` 保留 `artifacts/`、`evidence/`、`modules-root/`、`tail.erofs`。

### 4.1 可复现性验证

在固定上述环境后执行两轮强制重链/DTB 重建/重打包（删除 `vmlinux.unstripped`、`vmlinux`、
`System.map`、`arch/arm64/boot/Image`、`.tmp_vmlinux*`、`include/generated/utsversion.h`、
`init/version-timestamp.o` 与目标 DTB 后运行 wrapper；脚本
`tmp-m85/determinism-2pass.sh`，证据 `tmp-m85/det1/`、`det2/` 与 `build-det-v6-1.log`、
`build-det-v6-2.log`）。两轮结果逐字节一致（`cmp` 全部 IDENTICAL）：

| 文件 | 两轮一致 SHA-256 |
| --- | --- |
| Image | `646632836d06537234f9e72b16318cf4607ca5a45e42fd1de1c7644a2200a4d6` |
| boot-debug-extroot-v6-nodp.img | `6a002fc3bd2c93b7d82f535bce685e98f076571a037d8d648e300a14f91fa211` |
| System.map | `7f938a1addea9a9b20fbc1045ebd44153de3bd1d20d486c6246c98e1e1761705` |
| tail.erofs | `ab6164c91e38d71605823c33f7cbbe709939a2147fcc89d5507cb6a072119f26` |
| kernel.config | `71838f052064ed9dabdc97cb9a07a1ac511d68cc6fc6498a2313b1eeaf576152` |
| DTB | `7549f9b33ce30830db8f2025036a83d50a336c0ad5f38af1bbf1696020ebfbcd` |

`tool-wrappers.log` 记录 pahole 调用参数已无 `-j`，mkfs.erofs 使用固定 UUID。首次未加固定
参数的构建差异仅来自上述 BTF 并行与 erofs UUID（以及自动 build version），最终镜像为固定
环境重建后的结果；若需重新构建到同一 SHA-256，必须沿用 wrapper 的固定参数/固定 UUID/固定
timestamp/version 与单线程 pahole。

## 5. 静态验证

运行 `$WORKSPACE/tmp-m85/verify-v6.sh v6-nodp`，输出保存为
`$WORKSPACE/tmp-m85/verify-v6-nodp.out`（SHA-256
`bd41e81cd78cfd2a63129398804e7482046798aae4b25feee5d2f5b472f57e3c`）。

- **构建源**：`tmp-m85/linux-perpetua-m85` 分支 `m85-v6-nodp`，HEAD `24acf19e0`，
  `git status --porcelain` 为空。
- **配置/内建模块**：与 v5d 仅差 `CONFIG_CC_CAN_LINK=y`（见 §3）；`CONFIG_BUILTIN_DTB_NAME=
  "qcom/kaanapali-oneplus-infiniti-extroot"`，extroot 片段 `USB_UAS`、`BATTERY_QCOM_BATTMGR`、
  `QCOM_PIL_INFO`、`QCOM_RPROC_COMMON`、`QCOM_Q6V5_COMMON`、`QCOM_Q6V5_PAS`、`QCOM_SYSMON`、
  `QCOM_QMI_TMD` 均为 `y`；`modules.builtin` 含 `uas.ko`、`qcom_battmgr.ko`、
  `qcom_pil_info.ko`、`qcom_q6v5_pas.ko`、`qcom_sysmon.ko`，`modules-root` 残留 `.ko*` 为 0。
- **内核横幅**：`Linux version 7.4.0 (AskaEth@perpetua) ... #1 SMP PREEMPT_DYNAMIC Tue Dec 29
  07:53:29 UTC 2026`（`KBUILD_BUILD_USER=AskaEth`/`KBUILD_BUILD_HOST=perpetua`）。
- **boot 镜像**：100,663,296 B；`avbtool verify_image` 通过（NONE vbmeta footer；sha256 hash
  覆盖 78,729,216 bytes）；`unpack_bootimg` header v4、ramdisk 0、os 17.0.0 / 2026-11、
  cmdline 空；解包 kernel 与 `artifacts/Image` `cmp` 一致；`kernel_size` 53,565,952 B；
  `tail.erofs verified: 25157632 bytes at offset 53571584`。
- **0037-02 日志保留**：Image 中 `dpu-plane: prepare_fb`、`dpu-plane: check`、
  `dpu-plane: commit` 各 1；`dpu-sspp: %s fmt=` 2；`dpu-dsc: intf`、`dpu-vid: intf`、
  `dsi-mode: set`、`dsi-timing: mode=`、`dsi-dsc: params`、`dsi-dsc: timing` 各 1；
  `QCOM_COMPRESSED` 1、`LINEAR` 2。
- **DTB（`dtc -I dtb -O dts`）**：
  - `display-subsystem@9800000` status `okay`，`display-controller@9801000`（DPU）存在且含
    `qcom,dpu-disable-multirect`（DTB 中属性计数 1）；
  - `dsi@9ac0000`（DSI0）status `okay`，`dsi@9ac3000`（DSI1）status `disabled`（未改动）；
  - `displayport-controller@9ad2000` status `disabled`（`DP0_STATUS_DISABLED=True`，
    全 DTB 无 dp0 `status="okay"`）；
  - `usb@a600000` status `okay` 且 `role-switch-default-mode = "host"`（extroot 0030 保留）；
  - Image 字符串计数：`qcom,dpu-disable-multirect` = 2（驱动字符串 + 内置 DTB，v4=1、v5d=2），
    `role-switch-default-mode` = 2。
- **既有产物未改动**：`boot-daily.img` `1d93e85d...`、`boot-debug.img` `c535ecca...`、
  extroot v1 `60cfedbb...`、v2 `f1d84635...`、v3 `73a751b0...`、v4 `0a68856f...`、
  v5d `f9357363...`，各 `init_boot-extroot.img` 仍为 `32e75747...`；历史构建目录 `.config`
  （`8ceb4aa0...`、`553690d6...`、`7a6006bf...`、`1149949e...`）均未变。

## 6. 真机刷写与测试步骤（未执行）

前置同 `notes/external-usb-root.md` §10.5：备份当前活动槽 `boot`/`init_boot`/`vendor_boot`/
`dtbo`/`vbmeta` 与只读 `persist`；刷入匹配固件的 `flags=3` vbmeta；外置 SSD 按该笔记 §6
准备；Android 侧已卸载/弹出 `denial`。仅刷当前活动槽（`init_boot-extroot.img` 与 v4/v5 同哈希，
设备已刷过同哈希可只刷 `boot`）：

```sh
fastboot flash boot      boot-debug-extroot-v6-nodp.img
fastboot flash init_boot init_boot-extroot.img   # 同哈希可跳过
fastboot reboot
```

回滚：刷回原 `boot` 备份，或刷回可启动的 v4 `boot-debug-extroot-v4.img` / v5d
`boot-debug-extroot-v5d-nomultirect.img`；不要刷另一槽、`persist`、`modemst1/2` 或分区表。
本镜像未同步到手机/Windows、未刷机。

预期验证点（设备侧，未执行）：

- `ls /dev/dri` 出现 `card0`/`renderD128`；`dmesg | grep -i msm_drm` / `component` 显示
  msm_drm master 绑定；`cat /sys/kernel/debug/devices_deferred` 不再出现
  `9ad2000.displayport-controller`（aux_bridge/api 等 DP 相关项应随之消失或不再阻塞；
  `wcd939x-usbss`/`pmic_glink.altmode` 是否仍 deferred 记录对照）；
- `journalctl -k -b --no-pager | grep -E 'dpu-plane:|dpu-sspp|dpu-vid:|dpu-dsc:|dsi-mode:|dsi-timing:|dsi-dsc:'`
  保留 v4 显示调试日志；确认 Denial 是否获得可用的 DRM/GBM 输出；
- 因 `&mdss_dp0` 被禁用，DisplayPort/DP audio 不可用（板级 `dp-dai-link` 仍引用该 sound-dai），
  若声卡 probe 出现相关错误，记录并与纯显示绑定结果区分；
- 记录是否仍花屏及变化；若 `/dev/dri` 出现但 Denial 仍失败，保留完整 dmesg/journalctl 与
  `/sys/fs/pstore/` 内容继续定位。

## 7. WSL 临时产物

保留在 `$WORKSPACE/tmp-m85/`：`linux-perpetua-m85` worktree（分支 `m85-v6-nodp`）、`scripts/`、
`bin/`（确定性 pahole/mkfs.erofs wrapper）、`run-debug-extroot-v6.sh`、`build-v6.log`、
`build-det-v6-1.log`、`build-det-v6-2.log`、`determinism-2pass.sh`、`det1/`、`det2/`、
`verify-v6.sh`、`verify-v6-nodp.out`、`dtb-v6.dts`、`0039-disable-mdss-dp0-drm-bind.patch` 及
诊断脚本/日志。输出在 `$WORKSPACE/releases/local-infiniti-v74-extroot-v6/`，构建树在
`$WORKSPACE/build-infiniti-v74-extroot-v6/`。Termux 侧仅修改本笔记与 `patches/0039-*.patch`。
