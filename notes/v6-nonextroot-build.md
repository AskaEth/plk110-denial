# v6 non-extroot daily/debug 启动镜像构建（M93）

最后更新：2026-12-29

范围：纯离线构建与静态验证，未接触真机/SSD、未刷写、未 push。基于 v6-nodp 内核提交
`24acf19e0`（`f58332f47` + 0039 禁用 `mdss_dp0`），以标准非 extroot 配置构建
`boot-daily.img` 与 `boot-debug.img` 到新目录
`$WORKSPACE/releases/local-infiniti-v6-nonextroot/`。构建环境为 WSL（root，经 SSH +
`wsl -d cyrene-wsl` 调用），`$WORKSPACE=/root/PLK110-denial`。内核基线、脚本、phonewave
tail 与现有 v6 extroot 产物均未修改。

> 这两个镜像面向内部存储（非外置 SSD）的常规 daily/debug 启动路径：不合并
> `scripts/infiniti-external-root.config`，不改变 `CONFIG_BUILTIN_DTB_NAME`，不强制 USB 默认
> host，也不使用或生成 `init_boot-extroot*.img`（沿用 stock/extroot-free init_boot 流程）。
> 由于基于 v6-nodp 基线，板级 DTS 中 `&mdss_dp0` 仍为 `disabled`（0039），msm_drm 只等待
> DSI+DPU 组件绑定；DP/DP audio 在 0039 回退前不可用。

## 1. 基线、补丁与隔离环境

| 项目 | 值 |
| --- | --- |
| 内核基线 | 提交 `24acf19e0644c9e0d1dae5b83b81aa8f637e4260`，tree `f35166dd08ebbce30cfff495b443970f3151b475`，分支 `m85-v6-nodp`（位于 `$WORKSPACE/linux-perpetua-v74` 对象库），release `7.4.0` |
| v7.4 移植基线 | `96936b752b5033e0c3977fd76b00c975b40eca60`（`perpetua/v7.4` + 0002–0022，含 0018 音频路径 `e83cce470`） |
| v6 之上的提交链 | `96936b752` → `743056f9c`（0030 extroot 专用 DTB，不影响非 extroot 默认 DTB）→ `cd7a5b1ca`（0031 10-bit UBWC 限制）→ `aedbc0183`（0037-01 强制线性扫描）→ `f57b2704d`（0037-02 显示调试日志）→ `f58332f47`（0038-v5d `qcom,dpu-disable-multirect`）→ `24acf19e0`（0039 `&mdss_dp0` disabled） |
| 补丁文件 | `patches/0039-disable-mdss-dp0-drm-bind.patch`（仅 `&mdss_dp0` 的 `okay` → `disabled`） |
| 构建脚本 | `$WORKSPACE/repo/scripts/build-boot-local.sh`（SHA-256 `cf3b03308738847ee9878992e8c11e0c5138562d0c25cef95e9ed58326d2615c`，与项目 `scripts/build-boot-local.sh` 一致；副本在 `$WORKSPACE/tmp-m93/scripts/`） |
| debug 配置片段 | `$WORKSPACE/repo/scripts/infiniti-debug.config`（SHA-256 `57fbb51aea7183d664e205b0edc528dc35927bc6fbae46a2aa11d4f6c9e37b13`，与项目 `scripts/infiniti-debug.config` 一致） |
| 源码临时 worktree | `$WORKSPACE/tmp-m93/linux-perpetua-m93`（detached `24acf19e0`，由 `linux-perpetua-v74` 重建；验证后已删除） |
| 构建树 | 仅使用 `$WORKSPACE/build-infiniti-v74-v6-nonextroot-debug`（调试重建；验证后已删除）；daily 在首次双变体构建中用 `build-infiniti-v74-v6-nonextroot` |
| 输出目录 | `$WORKSPACE/releases/local-infiniti-v6-nonextroot` |
| Phonewave | `$WORKSPACE/phonewave-main`，分支 `infiniti-main`，HEAD `8b505d8` |
| Tail 暂存 | `$WORKSPACE/tmp-m93/tail-stage`：`phonewave-main/devices/infiniti/boot/tail` + `firmware/qcom/kaanapali/OnePlus-15-tplg.bin`（tplg 从保留的 daily `tail.erofs` 提取，SHA-256 `6183a3b6bec3b2ba8dcf78a9b2921232b1268f7e5a0c5196658ea6daed71fa60`） |
| Stock boot 模板 | `$WORKSPACE/vault/infiniti/stock/boot.img`，SHA-256 `a98d097dd7b490427d9ed8f240a580165e3d6335284d2b5eb24c6b212aa4c967`，100,663,296 B |
| 临时目录 | `$WORKSPACE/tmp-m93`（wrapper、日志、验证脚本与输出；约 960 KB 保留） |

非 extroot 配置与 extroot 变体的区别（本次均未合并 extroot 片段）：
`CONFIG_USB_UAS=m`、`CONFIG_BATTERY_QCOM_BATTMGR=m`、`CONFIG_QCOM_Q6V5_PAS` 等保持 v7.4
默认（`=m`），`CONFIG_BUILTIN_DTB_NAME="qcom/kaanapali-oneplus-infiniti"`（非 `-extroot`），
普通 DTB 中 `usb@a600000` 保持默认角色，不含 0030 的 extroot 默认 host 覆盖。`init_boot` 流程
不涉及 `init_boot-extroot.img`，使用 stock/extroot-free init_boot。

构建过程说明：首次双变体构建完成 daily 后，WSL 主机在 debug 编译期间发生 I/O 错误并掉线，
daily 产物保留在 releases；主机恢复后，使用同一内核提交（tree `f35166dd…`）、同一构建脚本
与 debug 配置片段、同一定时/工具 wrapper 新建单一 debug 构建树，仅重建 debug 镜像并完成验证，
随后删除构建树与临时 worktree。daily 的 `SHA256SUMS` 与产物校验仍通过；debug 证据见
`debug/evidence/`。

## 2. 配置与音频

`build-boot-local.sh --build-kernel --variant "daily debug"` 对 daily 调用
`devices/config infiniti` 生成基础配置；对 debug 在同一基础上合并
`scripts/infiniti-debug.config`（先 `merge_config.sh -Q` 再 `olddefconfig`）。默认不合并
`EXTRA_CONFIG`，因此没有 extroot 片段。debug 重建使用
`build-boot-local.sh --build-kernel --variant debug`。

- **Daily**：`CONFIG_USB_F_ACM_CONSOLE` 未设置，`CONFIG_USB_F_ECM_DEFER` 未设置（无 ECM
  自动启用），`CONFIG_PSTORE_FTRACE` 未设置、`CONFIG_PRINTK_CALLER` 未设置、
  `CONFIG_LOG_BUF_SHIFT=17`、`CONFIG_PSTORE_DEFAULT_KMSG_BYTES=10240`，与 v74 daily 一致
  （相对 v74 daily 配置仅多 `CONFIG_CC_CAN_LINK=y` 的工具链能力探测行）。
- **Debug**：合并 `scripts/infiniti-debug.config` 后 `CONFIG_USB_F_ACM_CONSOLE=y`、
  `CONFIG_U_SERIAL_CONSOLE=y`、`CONFIG_LOG_BUF_SHIFT=19`、
  `CONFIG_PSTORE_DEFAULT_KMSG_BYTES=1048576`、`CONFIG_PSTORE_FTRACE=y`、
  `CONFIG_PRINTK_CALLER=y`，`CONFIG_USB_F_ECM_DEFER` 仍未设置，与 v74 debug 一致。
  daily 与 debug 的 `kernel.config` 差异恰好为 5 个选项（10 行 diff）：`LOG_BUF_SHIFT`
  17→19、`USB_F_ACM_CONSOLE` 未设置→`y`、`PSTORE_DEFAULT_KMSG_BYTES` 10240→1048576、
  `PSTORE_FTRACE` 未设置→`y`、`PRINTK_CALLER` 未设置→`y`。
- **音频（tower 补充要求在 0.2.0 镜像中包含音频）**：基线 `24acf19e0` 包含 0018
  `e83cce470`（WCD939x 耳机/HPH/MBHC/USBSS graph、DMIC/VA Capture 路由与禁用未用 WSA
  macro）。daily/debug 配置均未改动音频选项：`CONFIG_SND_SOC_WCD939X=m`、
  `CONFIG_SND_SOC_WCD939X_SDW=m`、`CONFIG_SND_SOC_TFA9865=m`、
  `CONFIG_SOUNDWIRE=m`/`CONFIG_SOUNDWIRE_QCOM=m`、`CONFIG_SND_SOC_QCOM_SDW=m`、
  `CONFIG_SND_SOC_LPASS_{VA,RX,TX,WSA}_MACRO=m`、`CONFIG_SND_SOC_LPASS_MACRO_COMMON=m`、
  `CONFIG_SND_SOC_QDSP6_APM=m`、`CONFIG_TYPEC_MUX_WCD939X_USBSS=y`（`wcd939x-usbss.ko`
  内建）。两个 `tail.erofs` 均包含对应音频模块（`snd-soc-wcd939x(-sdw)`、
  `snd-soc-tfa9865`、`snd-soc-lpass-*`、`snd-soc-qcom-sdw`、`soundwire-bus/qcom`、
  `q6apm-dai`/`q6apm-lpass-dais`/`snd-q6apm`/`q6prm`/`q6prm-clocks`，共 44 个音频相关
  文件）与 OnePlus-15 音频 topology。这些非 extroot 镜像未加入任何音频黑名单或 udev 跳过
  逻辑（内核配置无音频模块禁用；rootfs 侧不在本次镜像范围）。音频 codec 路径已启用，仍待
  内部 rootfs 真机验证。

## 3. 构建命令与确定性设置

Wrapper `$WORKSPACE/tmp-m93/run-build-debug.sh`（核心环境，`JOBS=12`）：

```sh
source /root/kernel-env.sh
export TOOLS_PATH=$WORKSPACE/tools
export WORKDIR=$WORKSPACE
export PATH="$WORKSPACE/tmp-m93/bin:$PATH"
export DEVICE=infiniti
export KERNEL_SRC=$WORKSPACE/tmp-m93/linux-perpetua-m93
export BUILD_DIR=$WORKSPACE/build-infiniti-v74-v6-nonextroot-debug
export DEBUG_BUILD_DIR=$BUILD_DIR
export DEBUG_CONFIG=$WORKSPACE/tmp-m93/scripts/infiniti-debug.config
export PHONEWAVE_DIR=$WORKSPACE/phonewave-main
export TAIL_DIR=$WORKSPACE/tmp-m93/tail-stage
export VAULT_DIR=$WORKSPACE/vault/infiniti
export STOCK_BOOT=$WORKSPACE/vault/infiniti/stock/boot.img
export OUTPUT_DIR=$WORKSPACE/releases/local-infiniti-v6-nonextroot
export JOBS=12
export KBUILD_BUILD_USER=AskaEth
export KBUILD_BUILD_HOST=perpetua
export KBUILD_BUILD_TIMESTAMP="Tue Dec 29 07:53:29 UTC 2026"
export KBUILD_BUILD_VERSION=1
cd "$WORKSPACE/tmp-m93"
./scripts/build-boot-local.sh --build-kernel --variant debug
```

首次构建使用同样环境对 daily/debug 同时运行 `--variant "daily debug"`（各用独立
`BUILD_DIR`/`DEBUG_BUILD_DIR`，后续 debug 仅重建自身构建树）。确定性设置与 v6 extroot 构建
一致：固定 `KBUILD_BUILD_USER=AskaEth`、`KBUILD_BUILD_HOST=perpetua`、
`KBUILD_BUILD_TIMESTAMP`（v6 提交时间 UTC）、`KBUILD_BUILD_VERSION=1`；
`tmp-m93/bin/pahole` 去掉 `-j*` 串行生成 BTF，`tmp-m93/bin/mkfs.erofs` 追加固定
`-U 12345678-1234-1234-1234-123456789abc`；调用记录在 `tmp-m93/tool-wrappers.log`（已复制
到 `debug/evidence/`）。两次从空构建树运行 `devices/config` 均成功；首次调用曾遇 WSL clang
瞬时错误，清理构建树后重跑成功。最终 `build.log` 退出 0，`build.rc` 为 0。

## 4. 产物与哈希

最终输出目录 `$WORKSPACE/releases/local-infiniti-v6-nonextroot/`：

顶层 `SHA256SUMS`（162 B，`sha256sum -c` 通过）：

```text
be275131c2be14a956be6679200d84969e1af7c3e8ad77a8434c61a4b3ec84e3  boot-daily.img
d36af4876e336709226cc0cb55c6f3be7dc7b4905674f3c6c3421662845b7447  boot-debug.img
```

| 文件 | 大小 (B) | SHA-256 |
| --- | --- | --- |
| 顶层 `boot-daily.img` | 100,663,296 | `be275131c2be14a956be6679200d84969e1af7c3e8ad77a8434c61a4b3ec84e3` |
| `daily/boot-daily.img` | 100,663,296 | 同上（与顶层 `cmp` 一致） |
| 顶层 `boot-debug.img` | 100,663,296 | `d36af4876e336709226cc0cb55c6f3be7dc7b4905674f3c6c3421662845b7447` |
| `debug/boot-debug.img` | 100,663,296 | 同上（与顶层 `cmp` 一致） |
| `daily/artifacts/Image` | 51,923,456 | `0b9001b751b1cd33661ac4f7b4e90c57db06615ab80ed885b0374c74516a7751` |
| `debug/artifacts/Image` | 53,299,712 | `9ab1a67ef4b422ac2fa7c329d6d9869bcbb3c14dba733c813b9267c865b225ad` |
| `daily/artifacts/kernel.config` | 263,391 | `5448acd96e8a662939bbb8c3156edb25b6e6aa210e6ee0140e15c9e9f22bb01e` |
| `debug/artifacts/kernel.config` | 263,360 | `f35b053975ce4627c86a348ce197c9eb8373079a53147cb314ed51a59eb499fe` |
| `daily/artifacts/System.map` | 9,683,829 | `5c69460f356cecdd822ae59d5c97ff414d7af34d68236b7a1bcee37ea58f8203` |
| `debug/artifacts/System.map` | 9,684,732 | `af9d994d2da2d95a71eeabbdd35cc12420488270b3d7314494c09c0dda686cca` |
| `daily/tail.erofs` | 25,239,552 | `c8200bee0cc35024c8a08afd131c826f2aaaebbccb1437ef926ac3d971ca75a1` |
| `debug/tail.erofs` | 25,239,552 | `bd97ba831990c0b2f56519cda3eef903ba8c25e7d1b302ffa82e2c54d0aa816c` |
| `daily/manifest.json` | 62 | `c14093355da6a0e3e722bd6f6b05bd21c4502bd9730f61974e68f6ccc45509f1` |
| `debug/manifest.json` | 62 | `539029ba499113b7ddee5b43b2a305835402bbcd4b5b0eb39b36fe290f9a308e` |
| 主 DTB `kaanapali-oneplus-infiniti.dtb`（daily/debug 相同） | 169,362 | `9ffa0ad28c912e687e6293c2928f14d81b882d7aec75f943b4f96a90195fd3c3` |

- `daily/` 与 `debug/` 各自 `SHA256SUMS` 均通过 `sha256sum -c`（列出 `artifacts/Image`、
  `artifacts/kernel.config`、`tail.erofs`、`boot-<variant>.img`）。
- `manifest.json` 分别为 `{"release": "7.4.0", "device": "infiniti", "variant":
  "daily"}` 与 `... "variant": "debug"}`。
- `debug/artifacts/` 额外保存 `kaanapali-oneplus-infiniti.dtb`；`debug/evidence/` 保存
  DTB/DTS、`build.log`、`tool-wrappers.log`、`devices-check.txt`、header/verification
  解包证据与 dts 反编译结果。`daily/evidence/` 保留原构建证据。
- 顶部/变体 boot 镜像大小与 stock 模板一致（100,663,296 B = 96 MiB），`cmp` 一致。
- 既有 v6 extroot 产物未改动：`releases/local-infiniti-v74-extroot-v6/boot-debug-extroot-v6-nodp.img`
  `6a002fc3bd2c93b7d82f535bce685e98f076571a037d8d648e300a14f91fa211`、
  同目录 `init_boot-extroot.img` `32e7574739fb1b2303fd8acd31a2d4ac9de1507f0de24c45400a7d2df4c43f9c`。

## 5. 静态验证

- **构建源**：`tmp-m93/linux-perpetua-m93` detached `24acf19e0`，tree
  `f35166dd08ebbce30cfff495b443970f3151b475`，`git status --porcelain` 为空；链上提交与
  v6-nodp 基线一致；音频提交 `e83cce470` 在基线内。
- **内核横幅**：daily 与 debug 均为 `Linux version 7.4.0 (AskaEth@perpetua) ... #1 SMP
  PREEMPT_DYNAMIC Tue Dec 29 07:53:29 UTC 2026`；`kernel.release` 为 `7.4.0`。
- **AVB/header（`avbtool verify_image` 与 `unpack_bootimg`）**：
  - daily：NONE vbmeta footer / sha256 hash 覆盖 77,168,640 bytes；header v4、`kernel_size`
    51,923,456、ramdisk 0、signature 0、os 17.0.0 / 2026-11、cmdline 空；解包 kernel 与
    `daily/artifacts/Image` `cmp` 一致；`tail.erofs` 25,239,552 B 位于偏移 51,929,088。
  - debug：NONE vbmeta footer / sha256 hash 覆盖 78,544,896 bytes；header v4、`kernel_size`
    53,299,712、ramdisk 0、signature 0、os 17.0.0 / 2026-11、cmdline 空；解包 kernel 与
    `debug/artifacts/Image` `cmp` 一致；`tail.erofs` verified：
    `kernel_size=53299712 ramdisk_size=0 tail_size=25239552 tail_offset=53305344 match=True`。
- **配置**：daily 与 debug 差异恰为上述 5 项 debug 选项；daily 无 `CONFIG_USB_F_ACM_CONSOLE`
  且无 `CONFIG_USB_F_ECM_DEFER`；两者 `CONFIG_USB_F_ECM_DEFER` 均 not set；
  `CONFIG_BUILTIN_DTB_NAME="qcom/kaanapali-oneplus-infiniti"`；`CONFIG_USB_UAS=m`、
  `CONFIG_BATTERY_QCOM_BATTMGR=m`（无 extroot 片段）。
- **tail.erofs**：daily/debug 均 1,038 个文件、996 个 `*.ko.zst`，两者文件列表完全一致
  （`diff` 为空）；`OnePlus-15-tplg.bin` 均为
  `6183a3b6bec3b2ba8dcf78a9b2921232b1268f7e5a0c5196658ea6daed71fa60`；音频相关 44 项，
  包含 `snd-soc-wcd939x.ko.zst`、`snd-soc-wcd939x-sdw.ko.zst`、`snd-soc-tfa9865.ko.zst`、
  `snd-soc-lpass-{va,rx,tx,wsa}-macro.ko.zst`、`snd-soc-qcom-sdw.ko.zst`、
  `soundwire-bus.ko.zst`、`soundwire-qcom.ko.zst`、`q6apm-dai.ko.zst`、
  `q6apm-lpass-dais.ko.zst`、`snd-q6apm.ko.zst`、`q6prm.ko.zst`、`q6prm-clocks.ko.zst`；
  `modules.builtin` 含 `kernel/drivers/usb/typec/mux/wcd939x-usbss.ko`。
- **DTB（`dtc -I dtb -O dts`，daily/debug 相同，SHA-256 `9ffa0ad…`）**：
  `display-subsystem@9800000` `okay`；`display-controller@9801000` 存在且含
  `qcom,dpu-disable-multirect`；`dsi@9ac0000` `okay`、`dsi@9ac3000` `disabled`；
  `displayport-controller@9ad2000` `status="disabled"`（`DP0_STATUS_DISABLED=True`）；
  `usb@a600000` 无默认 host 覆盖（`USB_ROLE_HOST=False`，非 extroot DTB）；
  Image 中 `qcom,dpu-disable-multirect` 出现 2 次（驱动字符串 + 内建 DTB）；
  DTS 音频节点/路由确认 0018 已生效（`VA DMIC0..3 → VA MIC BIAS1/3`、
  `IN1_HPHL/IN2_HPHR ↔ HPHL/HPHR_OUT`、`mode-switch;`、`orientation-switch;`）。
- **`devices/check`**：对 debug 构建树（`infiniti ... 2d4313f7f`）退出 0、无 FAIL，含
  `identity differs from ...`、`Image carries this device tree` 及新增代码卫生检查；记录保存在
  `debug/evidence/devices-check.txt`。daily 首次构建同样通过该检查并携带同一 DTB
  （`9ffa0ad…`）。
- **清理与磁盘**：验证后删除 debug 构建树（6.1 GB）与临时 worktree（1.9 GB）并 `sync`。
  清理前 `df -h`：`/` 1007G/已用 85G/可用 872G，`/mnt/c` 477G/已用 398G/可用 79G；清理后：
  `/` 1007G/已用 77G/可用 880G，`/mnt/c` 可用 79G（恢复主机时 `/mnt/c` 约 87G 可用，构建
  期间其他环境占用下降；本次 debug 构建与清理后 `/` 回收 8G）。

## 6. 真机刷写与验证状态（未执行）

本次未接触真机、SSD 或分区，未执行任何刷写。镜像用于非 extroot（内部存储）路径时应配合
stock/extroot-free init_boot；不要使用 `init_boot-extroot*.img` 或外置 SSD 根。预期验证点
（设备侧，未执行）：

- 确认 msm_drm 绑定并出现 `/dev/dri/card0`、`renderD128`（依赖 0039 禁用 `mdss_dp0`）；
- 确认 daily/debug 配置符合预期（daily 无 Type-C ACM console；debug 有 ACM serial
  console；`USB_F_ECM_DEFER` 在两者均未设置）；
- 确认音频 codec 模块加载与声卡/拓扑 probe：`dmesg | grep -iE
  'wcd939|tfa9865|lpass|swr|soundwire|q6apm|q6prm|asoc|MBHC'`，并检查
  `/usr/lib/modules/7.4.0/firmware/qcom/kaanapali/OnePlus-15-tplg.bin`；当前尚未在内部
  rootfs 真机验证音频；
- 因 0039 禁用 `mdss_dp0`，DisplayPort/DP audio 在 0039 回退或转为正式修复前不可用。
