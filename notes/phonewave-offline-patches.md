# Phonewave 离线补丁应用验证：0021 / 0024 / 0025

日期：2026-12-25

范围：纯离线验证，不推送、不改共享 phonewave 树、不接触真机。在 WSL `cyrene-wsl` 的
`$WORKSPACE/phonewave`（本地 `main` 分支）做临时副本，测试将以下补丁单独及组合应用，
并运行语法检查、`--help`、`PHONE_CHARGE_ROOT` 伪造根测试与 `image/tests/*`：

- `patches/0021-phonewave-phone-charge.patch`
  （sha256 `2e7d51ff5f443f674ed95f66f7455f2a358ba1126236ffc26a38bf2d222cd409`）
- `patches/0024-phonewave-phone-display-color.patch`
  （sha256 `f189bc579b7e26a48ee619a97e059343ad9e474068eefee077efa6fd02f485ab`）
- `patches/0025-phonewave-usb-gadget-presets.patch`
  （sha256 `686b81fb21090fa853c9453066b4d171f2edee3351da0d74a9547691bce840f3`）

基线：WSL `$WORKSPACE/phonewave` 本地 `main` HEAD
`eb8a16e45bdb31b9ed2b04bc607d8cf63891a3ee`（`infiniti: include VPU firmware in boot tail`）。
该共享工作树有 13 项未提交 WIP；验证以其 `git clone --no-hardlinks --branch main` 的干净副本为主，
另复制一份含 WIP 的副本仅做 `git apply --check`。补丁从本工作树 `patches/` 复制到 WSL 临时目录。
工具环境：WSL `sh`、`zsh`、`git 2.34.1`、`python3`、`m4`；无 `alsatplg`（本组补丁不需要）。

## 1. 结论摘要

| 项 | 结果 | 关键证据 |
| --- | --- | --- |
| 单独 `git apply --check` | ✅ 三个补丁均 rc=0 | 干净 `main` `eb8a16e` 上 0021 / 0024 / 0025 分别通过 |
| 组合 `git apply --check` | ✅ rc=0（正序、逆序均通过） | `0021 0024 0025` 与 `0025 0024 0021` 都无冲突 |
| WIP 工作树兼容性 | ✅ rc=0 | 13 项未提交 WIP 副本上单独与组合 `--check` 均通过 |
| `git am`（组合顺序） | ✅ rc=0，三条提交依次生成 | `37003fa`、`4bed14b`、`33374d0` |
| 实际 `git apply` | ✅ 三个单补丁副本与组合副本均 rc=0 | `only0021` / `only0024` / `only0025` / `all` |
| `sh -n` / `zsh -n` | ✅ 全部 rc=0 | 4 个新增脚本，单补丁与组合副本均通过 |
| `--help` | ⚠️ 0021 / 0025 正常；**0024 多打印一行 `set -eu`** | 见 §4.1；0024 `usage()` 用了 `sed -n '2,10p'` |
| `PHONE_CHARGE_ROOT` 伪造根 | ✅ 快照与逐秒模式均正常，参数错误 rc=2 | 见 §4.2 |
| `phone-display-color` 合成 QDCM | ✅ `--local` / `--mode` / `--gamma-lut` / `--panel` 正常 | 见 §4.3；另观察到超 10-bit 表值会触发 Python `struct.error` |
| `image/tests/*` | ✅ 全部通过 | 基线 3 项；0025 后含 `phonewave-usb-gadget` 共 4 项，组合副本同 |
| 冲突 / 缺失文件 | 无冲突、无缺失依赖 | 0025 依赖的 `image/README.md`、`50-phonewave.preset` 均在 `eb8a16e`；`image/rootfs/etc/phonewave-system/` 由 0025 新建 |

## 2. 临时副本准备

在 WSL 执行（共享树保持只读，实验后 `tmp-m39/` 已删除）：

```sh
mkdir -p $WORKSPACE/tmp-m39/patches
cd $WORKSPACE/tmp-m39
git clone -q --no-hardlinks --branch main $WORKSPACE/phonewave base
cd base && git rev-parse HEAD
# eb8a16e45bdb31b9ed2b04bc607d8cf63891a3ee
# git status --short 行数：0
```

随后在临时目录建立四个副本（补丁文件在 `patches/`）：

```sh
cp -a base only0021; git -C only0021 apply $PWD/patches/0021-phonewave-phone-charge.patch
cp -a base only0024; git -C only0024 apply $PWD/patches/0024-phonewave-phone-display-color.patch
cp -a base only0025; git -C only0025 apply $PWD/patches/0025-phonewave-usb-gadget-presets.patch
cp -a base all
git -C all apply $PWD/patches/0021-phonewave-phone-charge.patch \
    $PWD/patches/0024-phonewave-phone-display-color.patch \
    $PWD/patches/0025-phonewave-usb-gadget-presets.patch
```

## 3. 应用性验证（`git apply --check` / `git apply` / `git am`）

### 3.1 干净 `main`（`eb8a16e`）

```sh
git -C base apply --check ../patches/0021-phonewave-phone-charge.patch                 # rc=0
git -C base apply --check ../patches/0024-phonewave-phone-display-color.patch          # rc=0
git -C base apply --check ../patches/0025-phonewave-usb-gadget-presets.patch           # rc=0
git -C base apply --check ../patches/0021-...+../patches/0024-...+../patches/0025-...  # rc=0
git -C base apply --check ../patches/0025-...+../patches/0024-...+../patches/0021-...  # rc=0（逆序）
```

无任何 stderr 输出。

实际应用（各自独立副本）：

```text
apply 0021 rc=0
apply 0024 rc=0
apply 0025 rc=0
apply all rc=0
```

`git am` 组合副本 `all-am`：

```sh
git -C all-am am ../patches/0021-...patch ../patches/0024-...patch ../patches/0025-...patch
# rc=0
# 37003fa tools: add phone-charge
# 4bed14b tools: add phone-display-color
# 33374d0 usb-gadget: add gadget presets, off by default
```

### 3.2 未提交 WIP 副本

```sh
cp -a $WORKSPACE/phonewave wip   # HEAD eb8a16e，13 项 dirty
git -C wip apply --check <0021>            # rc=0
git -C wip apply --check <0024>            # rc=0
git -C wip apply --check <0025>            # rc=0
git -C wip apply --check <0021> <0024> <0025>  # rc=0
```

## 4. 语法、`--help` 与功能测试

### 4.1 `sh -n` / `zsh -n` 与 `--help`

对以下 4 个新增脚本（单补丁副本与 `all` 副本均测，全部无输出 rc=0）：

```sh
sh -n tools/phone-charge
sh -n tools/phone-display-color
sh -n image/rootfs/usr/lib/phonewave-system/usb-gadget
sh -n image/tests/phonewave-usb-gadget
zsh -n <同上 4 个文件>
```

`--help` 结果：

| 命令 | rc | 输出 |
| --- | --- | --- |
| `phone-charge --help` | 2 | 7 行用法（脚本头 `#` 注释摘录），无多余行 |
| `phone-charge`（无参数） | 2 | 同上用法 |
| `phone-charge --local abc` | 2 | 同上用法（非数字秒数被拒绝） |
| `phone-display-color --help` | 2 | 8 行用法后**多出一行 `set -eu`**（见下） |
| `phone-display-color`（无参数） | 2 | 9 行（含同一 `set -eu` 行） |
| `usb-gadget --help` | 2 | 4 行 usage（`list/status/start [PRESET]/stop`） |
| `usb-gadget list --help` | 2 | 同上 4 行 usage |

`phone-display-color --help` 实际输出末尾：

```text
  phone-display-color --local [--panel NAME] [--mode MODE] [--gamma-lut FILE]
      The same on this machine (DISPLAY_COLOR_ROOT overrides /).
set -eu
```

原因：`tools/phone-display-color:12` 的 `usage()` 使用 `sed -n '2,10p' "$0"`，但文件头注释只到第 8 行，
第 9 行是 `set -eu`、第 10 行空行。修复应为 `sed -n '2,8p'`（或调整范围）。已按协议记录 finding，
本任务范围仅限本笔记，不修改补丁。

### 4.2 `PHONE_CHARGE_ROOT` 伪造 sysfs 根测试（0021）

在 `only0021/` 下建立伪造根 `fakeroot/`：`battery`（status=Charging、capacity=84、voltage_now=4200000、
current_now=1500000、temp=315、charge_type=Fast、health=Good）、`usb`（online=1、usb_type=`[PPS] PD`、
voltage_now=9000000、current_now=2000000、input_current_limit=3000000）、
`nu1669-wireless`（online=1、tx_enable=1、tx_state=0）、`thermal_zone0`（type=battery、temp=32000）、
`cooling_device0`（type=battmgr、cur_state=1、max_state=10）、`sys/module/qcom_battmgr/`。

```sh
PHONE_CHARGE_ROOT=$PWD/fakeroot sh only0021/tools/phone-charge --local
# rc=0
# == kernel
# 6.6.114.1-microsoft-standard-WSL2
# == power supplies
# -- battery
#    status: Charging
#    capacity: 84
#    charge_type: Fast
#    health: Good
#    voltage_now: 4200000
#    current_now: 1500000
#    temp: 315
# -- nu1669-wireless
#    online: 1
# -- usb
#    online: 1
#    usb_type: [PPS] PD
#    voltage_now: 9000000
#    current_now: 2000000
#    input_current_limit: 3000000
# == wireless transmitter
#    nu1669-wireless/tx_enable: 1
#    nu1669-wireless/tx_state: 0
# == charging thermals
#    zone thermal_zone0 battery 32000
#    cooling cooling_device0 battmgr 1/10
# == charger modules
#    qcom_battmgr
# == charger log
# [    0.294512] ACPI: bus type drm_connector registered

PHONE_CHARGE_ROOT=$PWD/fakeroot sh only0021/tools/phone-charge --local 1
# rc=0
# # time cap status I_uA V_uV T_dC usb usb_V_uV usb_I_uA limit_uA wls tx
# 21:03:14 84 Charging 1500000 4200000 315 PPS 9000000 2000000 3000000 1 0
```

说明：`[PPS] PD` 的 `usb_type` 在逐秒行中被消解为活动项 `PPS`；`charger log` 在 WSL 上只匹配到
一条 `drm_connector` 内核日志（`dmesg` 可用，非错误）。

### 4.3 `phone-display-color` 合成 QDCM 测试（0024）

没有真实 ODM QDCM 文件，使用合成的测试夹具（不是真实面板校准数据）验证选择/解码路径：
`dcroot/sys/kernel/oplus_display/panel_id` 内容 `67 04 00`；`dcroot/odm/etc/display/` 下放
`qdcm_calib_data_AD296_mode_panel.json`，包含 `Common.PostBlendGC`（`lutR/G/B` 各 1024 项，
值为 10-bit 的 `0..1023`，以 JSON 的十六进制字符串编码）、`Common.PostBlendIGC`（12 项）、
`Common.PostBlendGamut`（30 个值）及两个模式 `AD296_qdcm_sRGB` / `AD296_qdcm_P3`。

```sh
DISPLAY_COLOR_ROOT=$PWD/dcroot sh all/tools/phone-display-color --local
# rc=0；panel: PLK110_TEST；modes: 2；自动选中 AD296_qdcm_sRGB；
# common tables: GC custom[0]: lutR=1024, lutG=1024, lutB=1024；
# IGC predefined[P0]: 12 entries；Gamut custom[0]: 30 values (10 12-bit RGB triples)

DISPLAY_COLOR_ROOT=$PWD/dcroot sh all/tools/phone-display-color --local --mode P3 --gamma-lut lut.bin
# rc=0；selected: AD296_qdcm_P3；
# wrote lut.bin: 1024 DRM colour LUT entries (8192 bytes, 10-bit values << 6)
# lut.bin 校验：8192 bytes / 1024 entries；首项 (0, 0, 0, 0)，末项 (65472, 65472, 65472, 0)

sh all/tools/phone-display-color --file dcroot/odm/etc/display/qdcm_calib_data_AD296_mode_panel.json --mode sRGB
# rc=0，输出面板/模式/公共表

# panel_id 未映射（99 99 99）且有两个候选（AA601、AD296、ZZ999）：
DISPLAY_COLOR_ROOT=$PWD/dcroot sh all/tools/phone-display-color --local
# rc=1
# phone-display-color: several QDCM files and panel ID '999999' is not mapped;
# pass --panel NAME (candidate panels: AA601 AD296 ZZ999 )

DISPLAY_COLOR_ROOT=$PWD/dcroot sh all/tools/phone-display-color --local --panel AD296
# rc=0，选中 AD296 文件

DISPLAY_COLOR_ROOT=$PWD/emptyroot sh all/tools/phone-display-color --local
# rc=1：phone-display-color: no QDCM calibration found

sh all/tools/phone-display-color --file <AD296.json> --mode nope
# rc=1：phone-display-color: mode not found; choose one of: qdcm_sRGB
```

额外观察：当合成表值超出 10-bit（例如我最初误用 `i * 64`，最大 65472）时，`--gamma-lut` 在
`python3` 的 `struct.pack("<4H", r << 6, ...)` 处抛出 `struct.error: ushort format requires ...`
traceback，rc=1，且已写入的 `lut.bin` 留下 128 B 半成品（未删除）。真实 QDCM 10-bit 表不会越界；
如需更稳健可在写文件前校验范围并移除失败输出，见 finding。

### 4.4 `usb-gadget` 伪造根与 `image/tests/*`

`usb-gadget --root` 伪造根直接检查（无 gadget 状态）：

```sh
sh only0025/image/rootfs/usr/lib/phonewave-system/usb-gadget --root $PWD/utroot list
# default    ACM serial and ECM network
# rndis      ACM serial and RNDIS network (Windows hosts)
# serial     ACM serial only
# storage    ACM serial, ECM network and mass storage (needs STORAGE_FILE)
# rc=0

sh only0025/image/rootfs/usr/lib/phonewave-system/usb-gadget --root $PWD/utroot status
# gadget: none
# rc=0
```

各副本运行 `image/tests/*`（在副本根目录执行 `sh image/tests/<name>`）：

| 副本 | `phonewave-system-programs` | `phonewave-tail` | `phonewave-usb-gadget` | `stock-firmware-lp` |
| --- | --- | --- | --- | --- |
| `base` | rc=0 all checks pass | rc=0 all checks pass | （不存在） | rc=0 all passed |
| `only0021` | rc=0 | rc=0 | （不存在） | rc=0 |
| `only0024` | rc=0 | rc=0 | （不存在） | rc=0 |
| `only0025` | rc=0 | rc=0 | rc=0 `phonewave usb-gadget: all checks pass` | rc=0 |
| `all` | rc=0 | rc=0 | rc=0 `phonewave usb-gadget: all checks pass` | rc=0 |

`image/tests/phonewave-usb-gadget` 覆盖：`usb-gadget.service` 存在且预设被 `50-phonewave.preset` 显式
`disable`、`list/start/status/stop`、默认 ACM+ECM、重复 start 报 already active 并保留 UDC、storage
缺 `STORAGE_FILE` 失败但保留现有 gadget、storage 只读 LUN + `usb_f_ecm_auto_enable` 置 1、重建
storage 改文件/RO、stop 清 gadget 与状态、rndis/serial 组合、路径穿越与未知 preset 被拒绝。

## 5. 冲突与缺失文件检查

- **补丁间冲突**：无。三个补丁改动文件互不重叠（0021：`README.md` + `tools/phone-charge`；
  0024：`tools/phone-display-color`；0025：`image/README.md`、`image/rootfs/...` 新文件与
  `50-phonewave.preset` 追加行），正序/逆序组合应用均干净。
- **基线文件依赖**：0021 所需 `README.md` 上下文、0024 纯新增文件、0025 所需 `image/README.md`
  上下文、`image/rootfs/usr/lib/phonewave-system/` 目录与
  `image/rootfs/usr/lib/systemd/system-preset/50-phonewave.preset` 在 `eb8a16e` 均存在。
  `image/rootfs/etc/phonewave-system/` 在基线不存在，由 0025 新建（`image/rootfs/etc/phonewave-system/usb-gadget.conf`），
  属预期，不是缺失文件。
- **WIP 兼容**：对共享树 13 项未提交 WIP 副本无冲突；但注意这些补丁尚未应用到共享工作树。
- **打包路径**：`image/rootfs` 由 `image/recipes/phonewave-system/PKGBUILD` 打包安装；0025 的
  `usb-gadget` / preset / unit 需重打 `phonewave-system`（`image/pack phonewave-system`）后才进入 rootfs，
  当前 releases 镜像中尚无这些文件。属后续打包步骤，不是补丁缺文件。
- **脚本问题（不影响应用）**：0024 的 `--help` 多打印 `set -eu`（§4.1）；`--gamma-lut` 对非 10-bit
  表值无显式校验（§4.3）。其余 0021/0025 未发现问题。

## 6. 复现命令清单

```sh
# WSL 侧；补丁先复制到 $WORKSPACE/tmp-m39/patches/
mkdir -p $WORKSPACE/tmp-m39 && cd $WORKSPACE/tmp-m39
git clone -q --no-hardlinks --branch main $WORKSPACE/phonewave base
cp -a base all
git -C all apply patches/0021-phonewave-phone-charge.patch \
    patches/0024-phonewave-phone-display-color.patch \
    patches/0025-phonewave-usb-gadget-presets.patch
sh -n all/tools/phone-charge
sh -n all/tools/phone-display-color
sh -n all/image/rootfs/usr/lib/phonewave-system/usb-gadget
sh -n all/image/tests/phonewave-usb-gadget
(cd all && for t in image/tests/*; do sh "$t" || echo "FAIL $t"; done)
# 伪造 PHONE_CHARGE_ROOT 根见 §4.2；合成 QDCM 见 §4.3
# 结束后清理：rm -rf $WORKSPACE/tmp-m39
```

## 7. 后续动作

1. 修复 0024 `tools/phone-display-color:12` 的 `usage()` 行范围（`2,8p`），重新生成补丁并复跑
   `--help`；可选地在 `--gamma-lut` 写出前校验表值在 10-bit 内。
2. 在共享 phonewave 树按需 `git am`/应用 0021、0024、0025（三者可独立、可任意顺序组合）；
   随后重打 `phonewave-system` 包与相关镜像以进入 rootfs。
3. 真机阶段分别验证 `phone-charge`（只读）、`phone-display-color --local --gamma-lut` 与
   USB gadget 预设切换（注意切换会重新枚举 USB，SSH over usb0 会短暂断开）。
4. 共享树与真机均未在本轮修改；所有临时副本与测试产物已清理。
