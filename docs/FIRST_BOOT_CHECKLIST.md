# OnePlus 15 (PLK110) Denial Mobile 首次启动验证清单

最后更新：2026-12-24

配套脚本：[`scripts/bringup-check.sh`](../scripts/bringup-check.sh)

相关文档：[`OUTLINE.md`](../OUTLINE.md)、[`HARDWARE_ADAPTATION.md`](../HARDWARE_ADAPTATION.md)、[`DT_DIFF_CHECKLIST.md`](../DT_DIFF_CHECKLIST.md)

用途：在 OnePlus 15（PLK110，SM8850 / kaanapali / infiniti）按官方 `init_boot` 安装器路线刷入 Denial Mobile 后，按本清单逐项采集证据并判定通过/失败。本清单与诊断脚本只做只读检查；刷机、RAM 启动和回滚操作属于真机现场步骤，不在本仓库任务范围内执行。

> 状态更新原则与 `HARDWARE_ADAPTATION.md` 第 0 节一致：只有拿到真机证据的检查项才能标记通过；编译通过、DT 存在或脚本静默不算通过。

## 0. 使用方式与判定规则

- 在设备上运行诊断脚本（把脚本拷贝到设备或从仓库路径运行均可），建议用 root 以便读取 `dmesg` 与 debugfs：

  ```sh
  sudo bash bringup-check.sh
  ```

  如设备上尚无 root 登录，可先用普通用户运行；脚本会把不可读项标为 `SKIP`，不要当作通过。

- 脚本按 11 个章节输出 `[PASS]`、`[WARN]`、`[FAIL]`、`[SKIP]` 和末尾汇总：
  - `PASS`：观察到预期证据。
  - `WARN`：需要人工复核或记录已知限制，不能直接视为通过。
  - `FAIL`：与预期不符或出现错误，必须调查后再继续该模块验收。
  - `SKIP`：缺少工具、权限或未挂载；必须用下方手动命令补测或记录为未验证。
- 退出码：`0` 表示没有 `FAIL`（允许 `WARN`/`SKIP`）；`2` 表示至少一个 `FAIL`；`64` 表示参数错误。
- 脚本完全只读：不写 sysfs/procfs、不加载/卸载模块、不重启服务、不重启设备。需要写入或改变状态的功能测试（播放声音、拍照、切射频、挂起唤醒等）在下方标注为“手动功能测试”，按对应步骤单独执行。
- 脚本不查询设备序列号、MAC/蓝牙地址、IMEI/IMSI/ICCID 等标识；显示的内核日志行会对 MAC 形式和 15 位数字串做脱敏。手动采集日志时也要先删除这些私有信息再提交到仓库。
- 建议把脚本输出存到设备上的临时位置供现场比对；不要提交到公开仓库：

  ```sh
  sudo bash bringup-check.sh 2>&1 | tee "/var/tmp/bringup-check-$(date +%Y%m%d-%H%M).log"
  ```

  若设备没有 `/var/tmp`，改用 `$TMPDIR` 或用户自定义目录；分享前删除序列号、MAC、IMEI、运营商账号等信息。

## 1. 首次启动前的前提与安全边界

这些项目在刷机和首次启动前完成（参见 `OUTLINE.md` 阶段 0/5 与 `HARDWARE_ADAPTATION.md` 阶段 0），首次启动后只复核：

- [ ] 已记录设备型号、当前 active slot、bootloader 解锁状态；boot chain（`boot_a/b`、`init_boot_a/b`、`vendor_boot_a/b`、`dtbo_a/b`）备份存在且 SHA-256 校验通过。
- [ ] 只操作 active slot 的 `boot` 与 `init_boot`；另一个 slot 保留完整 Android 作为退路。
- [ ] 明确已知：PLK110 没有 `denial` 分区，官方安装器会把根文件系统写入 `userdata`，**会清空 Android 数据**；操作前已备份并取得确认。
- [ ] 未刷写且后续也不得刷写 `abl`、`xbl`、`aop`、`tz`、`hyp`、`keymaster`、`vbmeta`、`modem`、`bluetooth`、`persist`、`super` 等底层分区；`modem`/`bluetooth` 只读提取固件。
- [ ] 安装介质（`boot.img`、`init_boot.img`、`userdata.img`）与官方 `flash.sh` 的 SHA-256 已校验；本机 `boot.img` 由 PLK110 原厂 `boot` 模板生成并完成 AVB/解包静态验证。
- [ ] 已确认进入 fastboot/救援屏/安装屏的方式，以及官方恢复命令（见第 13 节）。

首次启动后可通过以下命令复核当前槽位与安装器状态（在主机 fastboot 下执行）：

- 命令：`fastboot getvar current-slot`、`fastboot getvar denial-install`
- 预期证据：`current-slot` 与刷入时记录一致；安装屏阶段可识别 `denial-install`。
- 通过：槽位一致且能进入安装屏/救援屏/Denial。
- 失败：槽位与记录不一致、无法进入安装屏或无法进入 rescue。

## 2. 启动与 FDT handoff

脚本对应：第 1 节（`1. Boot / FDT handoff`）。

### 2.1 主线内置 DT 是否生效

- 命令：
  - `tr '\0' '\n' < /sys/firmware/devicetree/base/model`
  - `tr '\0' '\n' < /sys/firmware/devicetree/base/compatible`
  - `ls /sys/firmware/devicetree/base/chosen/fdt-handoff | grep -E '^stock-'`（等价于 `/proc/device-tree/chosen/fdt-handoff/stock-*`）
  - `tr '\0' '\n' < /sys/firmware/devicetree/base/chosen/fdt-handoff/stock-bootargs`
  - `dmesg | grep -iE -e 'fdt' -e 'handoff' -e 'stock-bootargs'`
- 预期证据：
  - 在 `chosen/fdt-handoff/` 节点下存在 `stock-model` / `stock-compatible` / `stock-bootargs` 等 handoff 属性（这些属性只存在于 Perpetua 内置 DTB，是内置 DT 已生效的最直接证据；位置见 `patches/0001` 的 `chosen { fdt-handoff { ... } }`）。
  - `stock-bootargs` 包含 `oplusboot.prjname=24831`（补丁 `0001` 加入）以及 `oplusboot.prjname=24863`。
  - `model` / `compatible` 为主线 OnePlus/infiniti 身份，不再是原厂 `Qualcomm Technologies, Inc. Canoe MTP,infiniti` / `qcom,canoe-mtp`。
  - `dmesg` 无 handoff/FDT 错误（匹配 `fail`、`error`、`mismatch` 等关键字视为异常）。
- 通过：`chosen/fdt-handoff/stock-*` 属性存在（且 `stock-bootargs` 含 `24831`），内核日志无 handoff 错误。
- 失败：
  - 根 `model` 仍含 `Canoe` 或 `compatible` 仍为 `qcom,canoe*`：说明 FDT handoff 未切换到 Perpetua DTB。
  - 内核日志出现 handoff 失败/不匹配错误，或 `chosen/fdt-handoff/stock-*` 属性完全缺失。
- 备注：若缺少 `chosen/fdt-handoff/stock-*` 属性但 `model`/`compatible` 已含 OnePlus/infiniti，按 `WARN` 处理并人工核对补丁与 DTB 内容。

### 2.2 项目号 `24831` 与启动参数

- 命令：`tr ' ' '\n' < /proc/cmdline | grep -E -e 'oplusboot\.prjname=' -e 'androidboot\.slot_suffix=' -e 'msm_drm\.dsi_display0='`
- 预期证据：存在 `oplusboot.prjname=24831`（PLK110 bootloader 传入值）；`androidboot.slot_suffix` 与刷入槽位一致；`msm_drm.dsi_display0` 可见原厂面板参数（AD296 相关）。
- 通过：`oplusboot.prjname=24831` 存在，且第 2.1 项通过。
- 失败 / 告警：缺少 `oplusboot.prjname` 或值不是 `24831` 时为 `WARN`/失败线索，先确认 `patches/0001` 已进入 DTB；若同时 2.1 失败则按 FDT handoff 失败处理。
- 备注：`/proc/cmdline` 可能含其他设备标识，脚本只筛选上述白名单字段；手动复制时不要整行上传。

### 2.3 内核版本与架构

- 命令：`uname -r`、`uname -m`
- 预期证据：Perpetua `7.3.x`（本仓库构建基线为 `7.3.10+`），架构 `aarch64`。
- 通过：版本号以 `7.3.` 开头且架构为 `aarch64`。
- 失败 / 告警：不是 `7.3.x` 或架构不符 → `WARN`/`FAIL`，确认刷入的确实是新打包的 `boot.img`。

### 2.4 启动到用户态与显示交接

- 命令：`systemctl --failed --no-pager`（若使用 systemd）；结合第 10 节服务与第 4 节显示检查；`uptime`。
- 预期证据：系统进入 Denial Mobile，无反复重启；启动过程无黑屏卡死；Denial/Phonewave 关键服务启动；`uptime` 持续增长。
- 通过：稳定进入 Denial 并可 SSH（`10.77.71.2`）或 USB 串口 `ttyGS0` 登录；重启一次后仍可启动到同一状态（重启属于现场人工步骤，脚本不执行）。
- 失败：panic/黑屏卡死/自动重启循环/无法进入登录界面；先保留日志再按第 13 节回滚。

## 3. 内核 probe 与固件错误

脚本对应：第 2 节（`2. Kernel probe / firmware errors`）。

### 3.1 Oops / BUG / panic / lockup

- 命令：`dmesg | grep -iE -e 'Oops' -e 'kernel BUG' -e 'BUG:' -e 'general protection fault' -e 'Unable to handle kernel' -e 'soft lockup' -e 'hard LOCKUP'`
- 预期证据：无输出。
- 通过：无匹配行。
- 失败：出现任意匹配行；记录完整上下文并停止该模块验收。

### 3.2 固件加载失败

- 命令：`dmesg | grep -iE -e 'firmware' -e 'Direct firmware load' | grep -iE -e 'fail' -e 'error' -e 'timeout'`
- 预期证据：无固件加载失败行。
- 通过：无匹配行。
- 失败 / 告警：
  - 涉及 `qcom/kaanapali`、`adsp`、`cdsp`、`modem`、`ipa_fws`、`ath12k`、`brhbtfw`/`brhbtnv`、`gen80200`、`zap`、`vpu40`、`tfa9865`、`wcn7860` 或摄像头传感器的失败行 → `FAIL`。
  - 其他非关键固件加载失败 → `WARN`，需逐条确认是否可忽略并记录。
- 备注：PLK110 的 `modem` 固件哈希与上游 CPH2747 基线不同，`stock-firmware` 会打印哈希不匹配警告但继续启动；**该警告本身不是固件加载失败**。若 `required` 固件缺失或加载报错，才判失败；建议使用 PLK110 自己的 `stock-firmware.sha256`。

### 3.3 probe 失败与 deferred probe

- 命令：
  - `dmesg | grep -iE 'probe' | grep -iE -e 'fail' -e 'error' -e 'denied'`
  - `dmesg | grep -iE -e 'deferred probe' -e 'EPROBE_DEFER'`
  - `cat /sys/kernel/debug/devices_deferred`（需要 root/debugfs）
- 预期证据：无 probe 失败；deferred 列表为空，或只有 boot 早期随后已解决的历史 defer 消息。
- 通过：无 probe 失败行，且当前 deferred 列表为空。
- 失败 / 告警：明确的 probe 失败 → `FAIL`；deferred 消息或仍留在 `devices_deferred` 的设备 → `WARN`，记录设备名并确认对应子系统（显示/触摸/传感器/音频等）是否缺失。

### 3.4 模块符号与内核 taint / pstore

- 命令：
  - `dmesg | grep -iE -e 'Unknown symbol' -e 'disagrees about version of symbol' -e 'module verification failed'`
  - `cat /proc/sys/kernel/tainted`
  - `cat /sys/module/ramoops/parameters/mem_size`（ramoops 后端是否注册）
  - `ls -l /sys/fs/pstore`
  - 仅 debug 版：`cat /sys/kernel/debug/usb_f_ecm_auto_enable`（预期 `1`，表示 ECM 开机自动启用）
- 预期证据：无模块符号/版本错误；`tainted=0`；ramoops `mem_size` 大于 0（补丁 `0011` 的保留内存节点生效）；`pstore` 为空；debug 版 ECM auto-enable 为 1（且主机侧同时出现 USB 串口与网卡接口）。
- 通过：以上均符合预期。
- 失败 / 告警：模块符号/版本错误 → `FAIL`；`tainted` 非 0 或 `pstore` 非空 → `WARN`，说明存在过异常或/warning；若同时有 Oops/panic 记录则升级为 `FAIL` 并保留日志。

## 4. DRM / 面板 / 背光 / GPU

脚本对应：第 3 节（`3. DRM / panel / backlight`）。

### 4.1 DRM 设备与驱动绑定

- 命令：`ls /sys/class/drm`；`readlink -f /sys/class/drm/card0/device/driver`
- 预期证据：存在 `card0`（及 connector `card0-DSI-*`、`renderD128` 等）；驱动为 `msm` / `msm_drm`。
- 通过：存在 DRM card 且绑定到 msm 驱动。
- 失败：没有 DRM card，或绑定到非预期驱动。

### 4.2 DSI connector、模式与分辨率

- 命令：
  - `ls /sys/class/drm | grep -E '^card[0-9]+-DSI-'`
  - `cat /sys/class/drm/card0-DSI-1/status`（按实际 connector 名替换）
  - `cat /sys/class/drm/card0-DSI-1/enabled`
  - `cat /sys/class/drm/card0-DSI-1/modes`
- 预期证据：DSI connector 状态 `connected`、`enabled`（合成器完成 modeset 后）；`modes` 包含 `1272x2772` 及 60/90/120/144/165 Hz 模式。
- 通过：connector 存在且 `connected`，模式含 1272x2772；合成器运行后 `enabled`。
- 失败 / 告警：无 DSI connector 或 `status` 非 `connected` → `FAIL`；`enabled` 非 `enabled` 或缺少 1272x2772 模式 → `WARN`，确认 Denial 合成器是否已启动并点亮面板。
- 备注：面板核心点亮依赖 AD296 初始化序列；AD296 的 AOD/gamma/HBM/PWM-DC 尚未从原厂节点完整移植，这些显示特性暂不作为首次点亮失败项，但要单独记录为已知限制（见 `HARDWARE_ADAPTATION.md` 与 `DT_DIFF_CHECKLIST.md`）。

### 4.3 面板探测与显示错误日志

- 命令：`dmesg | grep -iE -e 'msm_drm' -e 'drm_panel' -e 'dsi_' -e 'panel-oneplus' -e 'AD296' -e 'AA601' | tail -n 30`
- 预期证据：面板驱动 probe/初始化成功，无 `fail`/`error`/`timeout` 行；真机亮屏，颜色与分辨率正常，无花屏/闪屏。
- 通过：日志无面板/DSI 错误且显示正常。
- 失败：面板/DSI 错误行（`msm_drm`、`drm_panel`、`dsi_`、`panel-oneplus` 等）或黑屏/花屏；记录 `dmesg` 并复核 `panel-oneplus-infiniti` 的 compatible 匹配（`oneplus,infiniti-ad296` / `oneplus,infiniti-aa601`）。

### 4.4 背光与亮度

- 命令：`ls /sys/class/backlight`；对每个设备读取 `max_brightness`、`brightness`、`actual_brightness`、`bl_power`（只读，不写入）。
- 预期证据：存在背光设备；`max_brightness > 0`（AD296 预期 `0xffe`，与现有驱动常量一致）；`bl_power=0`；亮度可调。
- 通过：背光设备存在、`max_brightness` 有效且非 0；手动调亮度可见变化。
- 失败 / 告警：无背光设备或 `max_brightness` 无效 → `FAIL`；`brightness=0`（屏幕可能被 blank）→ `WARN`，在确认显示已点亮后复测。

### 4.5 GPU / 渲染节点

- 命令：`ls -l /dev/dri/renderD*`；`dmesg | grep -iE -e 'adreno' -e 'gen80200' -e 'zap' -e 'gmu'`
- 预期证据：存在 render node；GPU/固件（`gen80200_zap.mbn` 等）初始化无错误。
- 通过：render node 存在且无 GPU 相关错误日志。
- 失败 / 告警：缺少 render node 或 GPU 错误 → `WARN`/`FAIL`；渲染功能（`glxinfo`、`vulkaninfo`）作为后续手动功能测试，结果回填 `HARDWARE_ADAPTATION.md`。

## 5. 触摸 / 按键 / 输入

脚本对应：第 4 节（`4. Touch / input`）。

### 5.1 触摸输入设备

- 命令：`grep -E '^N: Name=' /proc/bus/input/devices`；`grep -iE -e 'synaptics' -e 's3910' -e 'tcm' /proc/bus/input/devices`
- 预期证据：存在 Synaptics S3910 / tcm 触摸输入设备（SPI 总线）。
- 通过：匹配到触摸输入设备名。
- 失败：没有任何 Synaptics/touch 输入设备。

### 5.2 触摸驱动绑定与固件

- 命令：
  - `for d in /sys/bus/spi/devices/*/driver /sys/bus/i2c/devices/*/driver; do [ -e "$d" ] && printf '%s -> %s\n' "${d%/driver}" "$(basename "$(readlink -f "$d")")"; done`
  - `dmesg | grep -iE -e 'syna' -e 's3910' -e 'tcm' -e 'touchscreen' | tail -n 30`
- 预期证据：驱动绑定到 synaptics/tcm 驱动；日志无触摸固件加载失败或 probe 错误。
- 通过：sysfs 可见绑定且日志无错误。
- 失败 / 告警：找不到绑定 → `WARN`（结合日志确认）；触摸固件加载/probe 错误 → `FAIL`。
- 备注：原厂触摸固件名为 `AA601` 等参数；主线驱动不含 vendor 防误触/曲面调参，首次启动只要求坐标与多点正常，调参差异记录为已知限制。

### 5.3 输入节点与权限

- 命令：`ls -l /dev/input/event*`；`ls -l /dev/input`
- 预期证据：存在 `/dev/input/event*`；当前用户可读（或明确使用 root/加入 `input` 组）。
- 通过：event 节点存在且可读。
- 失败 / 告警：没有 event 节点 → `FAIL`；仅有权限不足 → `WARN`，用 root 复测。

### 5.4 按键 / 霍尔输入

- 命令：`grep -E '^N: Name=' /proc/bus/input/devices | grep -iE -e 'gpio-keys' -e 'hall' -e 'volume' -e 'power' -e 'pmic' -e 'key'`
- 预期证据：电源键、音量键、Hall（皮套开合）等输入设备存在。
- 通过：匹配到按键/霍尔设备。
- 告警：未匹配到 → `WARN`，手动按电源键/音量键确认事件与恢复组合键可用。

### 5.5 触摸手动功能测试

- 操作：在触屏界面单点、多点、边缘滑动，锁屏/唤醒后复测；可选 `evtest`（需要输入设备权限，属于人工交互步骤）。
- 预期证据：触摸坐标正确、无断触/粘点，多点与边缘可用，休眠唤醒后触摸恢复。
- 通过：上述全部正常且第 5.2 项无日志错误。
- 失败：坐标错位、无响应、粘点或唤醒后失效；记录现象和 `dmesg`。

## 6. 传感器 / ADSP

脚本对应：第 5 节（`5. Sensors / ADSP`）。

### 6.1 ADSP / CDSP remoteproc 状态

- 命令：`for r in /sys/class/remoteproc/remoteproc*; do printf '%s name=%s state=%s\n' "$r" "$(cat "$r/name" 2>/dev/null)" "$(cat "$r/state" 2>/dev/null)"; done`
- 预期证据：`adsp` 与 `cdsp` 均为 `running`（`modem` 在第 8 节单独判定）。
- 通过：ADSP 运行中；CDSP 运行中。
- 失败 / 告警：ADSP 缺失/非 running → `FAIL`；CDSP 非 running → `WARN`。

### 6.2 IIO 传感器设备

- 命令：`for f in /sys/bus/iio/devices/iio:device*/name; do [ -r "$f" ] && printf '%s: %s\n' "$f" "$(cat "$f")"; done`
- 预期证据：出现 `lsm6dsv`（加速度计/陀螺仪）、`ak09919`（磁力计）、`tcs3760`（距离/色温）、`wise_rgb`（环境光）等传感器名称。
- 通过：至少匹配到预期的传感器 IIO 设备名称。
- 失败 / 告警：没有任何 IIO 设备或名称不匹配 → `WARN`（先确认 6.1 ADSP 与 6.4 用户态服务），并记录缺失项。

### 6.3 FastRPC 设备与日志

- 命令：`ls -l /dev/fastrpc* /dev/adsprpc* 2>/dev/null`；`dmesg | grep -iE -e 'adsp' -e 'hexagon' -e 'fastrpc' -e 'steiner' -e 'iio' | tail -n 30`
- 预期证据：存在 FastRPC 设备节点；日志无 ADSP/fastrpc/iio 相关错误。
- 通过：节点存在且日志无错误。
- 失败 / 告警：缺少节点 → `WARN`；相关日志错误 → `FAIL`。

### 6.4 传感器用户态服务

- 命令：`pgrep -a hexagonrpcd`、`pgrep -a steinerd`；如使用 systemd：`systemctl is-active hexagonrpcd steinerd`
- 预期证据：`hexagonrpcd` 与 `steinerd` 正常运行。
- 通过：两个服务均在运行。
- 失败 / 告警：任一未运行 → `WARN`，确认 Phonewave 服务是否已安装并读取原厂 `vendor`/`odm`/`persist` 传感器配置。

### 6.5 传感器手动功能测试

- 操作：移动/旋转设备观察加速度计与陀螺仪数据变化；测试指南针（磁力计）、贴近测试（距离）、遮挡环境光；皮套开合触发 Hall 事件。
- 预期证据：各传感器有数据上报且事件可用；休眠唤醒后仍可用。
- 通过：各项有实际数据/事件且与操作对应。
- 失败：无数据或数据异常；记录对应 IIO 设备/服务日志。

## 7. Wi-Fi / 蓝牙

脚本对应：第 6 节（`6. Wi-Fi / Bluetooth`）。

### 7.1 无线接口与驱动

- 命令：
  - `ls /sys/class/net`；`cat /sys/class/net/wlan0/operstate`（接口名按实际 `wlan*`/`wlp*` 替换）
  - `ls /sys/class/ieee80211`；`readlink -f /sys/class/ieee80211/phy0/device/driver`
  - `iw dev`（不要复制 `addr`/`ssid` 行到公开记录）
- 预期证据：存在 `wlan*`/`wlp*` 接口；`phy0` 绑定 `ath12k`；未连接时 `operstate` 可为 `down`，连接后为 `up`。
- 通过：接口存在且驱动为 `ath12k`；连接后 `up`。
- 失败 / 告警：无接口或无 phy → `FAIL`；接口存在但驱动不是 `ath12k` 或掉线未关联 → `WARN`。

### 7.2 rfkill 阻断状态

- 命令：`for r in /sys/class/rfkill/rfkill*; do printf '%s name=%s type=%s soft=%s hard=%s\n' "$r" "$(cat "$r/name" 2>/dev/null)" "$(cat "$r/type" 2>/dev/null)" "$(cat "$r/soft" 2>/dev/null)" "$(cat "$r/hard" 2>/dev/null)"; done`（或 `rfkill list`）
- 预期证据：Wi-Fi/蓝牙对应项 `soft=0`、`hard=0`。
- 通过：无任何硬/软阻断。
- 失败 / 告警：存在阻断 → `WARN`（`soft` 可通过用户态解除；`hard` 需硬件/固件排查）。

### 7.3 固件文件存在性

- 命令：`ls /lib/firmware/ath12k/WCN7860/hw2.0/ /lib/firmware/qca/ 2>/dev/null`（Arch 上 `/lib` 可能链接到 `/usr/lib/firmware`，两边都可查）
- 预期证据：存在 `ath12k/WCN7860/hw2.0/{board,regdb,amss,aux_ucode,m3}.bin` 与 `qca/brhbtfw20.tlv`、`qca/brhbtnv20.bin`（来自 boot tail 与原厂分区只读提取）。
- 通过：上述文件齐全，且第 3.2 项无固件加载失败。
- 失败 / 告警：缺失 → `WARN`，核对 tail 打包路径（含 `patches/0003` 的 VPU 路径补丁背景）与 `stock-firmware` 服务；若日志已有加载失败则按 `FAIL` 处理。

### 7.4 蓝牙 HCI 与用户态服务

- 命令：`ls /sys/class/bluetooth`；`pgrep -a bluetoothd`；`dmesg | grep -iE -e 'hci_qca' -e 'bluetooth' -e 'brhbtfw' -e 'brhbtnv' | tail -n 30`
- 预期证据：存在 `hci0`；`bluetoothd` 运行；日志无 `hci_qca`/蓝牙固件加载错误。
- 通过：HCI 设备存在、日志无错误；`bluetoothd` 运行。
- 失败 / 告警：无 `hci*` → `FAIL`；`bluetoothd` 未运行 → `WARN`（确认 Phonewave 的蓝牙管理方式）；日志错误 → `FAIL`。

### 7.5 Wi-Fi / 蓝牙手动功能测试

- 操作（按用户态网络/蓝牙工具执行，脚本不执行这些会改变射频状态的操作）：
  - Wi-Fi：扫描、连接 2.4/5/6 GHz 网络、传输数据、开关射频、休眠重连。
  - 蓝牙：扫描、配对、音频设备连接、开关、休眠重连。
- 预期证据：扫描列表非空、能连接并收发数据/音频、休眠唤醒后自动或手动重连。
- 通过：上述功能正常且日志无固件/超时错误。
- 失败：无法扫描/连接、频繁掉线或唤醒后不可用；记录日志。
- 注意：公开记录中不要写入 MAC 地址、蓝牙地址或 SSID。

## 8. 基带 / modem

脚本对应：第 7 节（`7. Modem`）。

### 8.1 modem remoteproc

- 命令：`for r in /sys/class/remoteproc/remoteproc*; do printf '%s name=%s state=%s\n' "$r" "$(cat "$r/name" 2>/dev/null)" "$(cat "$r/state" 2>/dev/null)"; done`
- 预期证据：存在 `modem` 且 `state=running`。
- 通过：modem remoteproc 运行中。
- 失败：缺失或非 running；结合第 3.2 项排查 `modem.mdt` 等固件加载。

### 8.2 modem / DSP 固件与设备节点

- 命令：
  - `ls /lib/firmware/qcom/kaanapali/oneplus/infiniti/ 2>/dev/null`（或 `/usr/lib/firmware/...`）
  - `ls -l /dev/wwan* /dev/cdc-wdm* /dev/qrtr* 2>/dev/null`
- 预期证据：`adsp.mdt`、`cdsp.mdt`、`modem.mdt`、`ipa_fws.mdt` 等可从固件搜索路径读取（由 `stock-firmware` 服务只读提供）；对应设备节点按驱动配置出现。
- 通过：必需的 `*.mdt` 文件存在，且第 3.2 项无 modem/DSP 固件加载失败。
- 失败 / 告警：文件缺失 → `WARN`，先确认 `stock-firmware` 服务是否已运行/挂载（PLK110 固件哈希清单与上游不同只产生警告）。

### 8.3 dmail / modem 用户态状态

- 命令：
  - `systemctl status dmail rmtfs tqftpserv`（失败时查 `journalctl -u dmail -b`）
  - `dmailctl status`（**完整输出含 IMEI 状态、SIM 与运营商等信息，禁止原样粘贴到仓库或 issue**；只摘取 modem/sim/network/signal 等安全字段）
  - `dmailctl services` 或 `qrtr-lookup`（确认 QRTR 服务可用）
  - 可选保留 `mmcli -L` / `mmcli -m 0` 作为 ModemManager 环境对照，但本项目镜像由 `dmail` 替代 ModemManager
- 预期证据：`dmail` 运行；`modem: online`；`imei 1/2: valid`；SIM 为 `usim ready`（PIN 解锁后）；`network:` 显示 registered 及接入技术（2G/3G/4G/5G 视网络）；`signal:` 有值。
- 通过：dmail 正常运行且驻网（registered/home/roaming）。
- 失败 / 告警：`dmail` 未运行/无输出 → `FAIL`（确认 tail 的 `phone.conf` 含 `modem=dmail` 且 `dmail/device.toml` 存在）；有 modem 但未注册 → `WARN`，检查 SIM、PIN、频段/区域配置与天线；仅 ModemManager 而 dmail 未运行需确认是否使用正确镜像包。

### 8.4 用户态进程、feature_map 与日志

- 命令：
  - `pgrep -a dmail`、`pgrep -a rmtfs`、`pgrep -a tqftpserv`
  - `ls -l /sys/devices/platform/project-info/feature_map`，`tr -d '\0' < /sys/devices/platform/project-info/feature_map | head -c 200`（只看是否包含 `<Feature>`，不要粘贴序列号/IMEI）
  - `dmesg | grep -iE -e 'remoteproc' -e 'q6v5' -e 'mdt' -e 'modem' -e 'qrtr' -e 'ipa' -e 'oplus-project' | tail -n 30`
- 预期证据：`dmail`（以及 rmtfs/tqftpserv）运行；`feature_map` 非空并包含 `<Feature>` 记录（来自 `oplusreserve1`）；日志无 remoteproc/QMI/modem 固件错误。
- 通过：dmail 运行、feature_map 有内容且日志无错误。
- 失败 / 告警：dmail 未运行 → `WARN`/`FAIL`（结合系统服务节）；`feature_map` 为空或缺失 → `WARN`，modem 可能没有 IMEI（检查 `oplus-feature-map.service` 与 `oplusreserve1` 分区）；日志错误 → `FAIL`。

### 8.5 基带手动功能测试

- 操作：SIM PIN 解锁、驻网、主叫/被叫、短信、移动数据上下行、双卡切换/区域运营商配置（按 PLK110 实际固件验证）。
- 预期证据：注册网络、通话双向音频正常、短信收发成功、数据可通；双卡/运营商配置与硬件匹配。
- 通过：每项实测成功并记录证据；eSIM/双卡等区域相关项如未准备测试条件则标为未验证，不提前记 ✅。
- 失败：无法驻网、通话无音频或数据不通；区分 modem 固件（第 8.1/8.2/8.4）与音频路由（第 9 节）问题后再回填文档。
- 注意：公开记录不得包含 IMEI、IMSI、ICCID、手机号或运营商账号。

## 9. 音频

脚本对应：第 8 节（`8. Audio`）。

### 9.1 ALSA 声卡与设备节点

- 命令：`cat /proc/asound/cards`；`ls /sys/class/sound`；`ls -l /dev/snd`；如已安装：`aplay -l`
- 预期证据：至少一个 ALSA 声卡（主线 `qcom,kaanapali-sndcard` 相关）；存在 `/dev/snd/*`；`aplay -l` 可列出播放设备。
- 通过：声卡与 `/dev/snd` 节点存在。
- 失败 / 告警：无声卡或无 `/dev/snd` → `FAIL`；`aplay` 缺失或未列出设备 → `WARN`/`SKIP`，结合驱动日志判断。

### 9.2 音频驱动与日志

- 命令：`dmesg | grep -iE -e 'wcd939' -e 'tfa9865' -e 'q6apm' -e 'AudioReach' -e 'snd_soc' -e 'asoc' -e 'qcom-snd' -e 'soundwire' -e 'swr' | tail -n 30`
- 预期证据：WCD939x codec、TFA9865 功放、AudioReach/拓扑初始化日志，无失败/超时。
- 通过：日志无匹配错误。
- 失败：出现上述子系统的 `fail`/`error`/`timeout` 行；排查拓扑、固件与 DT 节点。

### 9.3 音频用户态服务

- 命令：`pgrep -a pipewire`、`pgrep -a wireplumber`（或 `pulseaudio` 若镜像使用）
- 预期证据：PipeWire 与 WirePlumber 运行（或镜像采用的音频服务）。
- 通过：音频服务进程在运行。
- 失败 / 告警：未检测到 → `WARN`，确认服务名后复测。

### 9.4 音频手动功能测试

- 操作：扬声器播放（立体声、音量档位、无破音/破音）、麦克风录音、通话音路由（听筒/免提/耳机）、USB-C/DisplayPort 音频（如外接设备可用）。
- 预期证据：播放/录音/通话路由与设备切换正常；休眠唤醒后音频仍可用。
- 通过：各项实测成功；记录 TFA9865/麦克风/通话路由结果。
- 失败：无声、单声道、破音、麦克风无输入或路由错误；区分内核驱动（9.2）与 UCM/拓扑/用户态配置。

## 10. 摄像头

脚本对应：第 9 节（`9. Cameras`）。

> 已知上游状态：主线摄像头捕获（CAMSS/libcamera 拓扑与四摄出流）仍属待验证/待补齐项；首次启动先以设备注册和 probe 证据为主，功能缺失按已知限制记录。

### 10.1 V4L2 与 media 节点

- 命令：`for f in /sys/class/video4linux/video*/name; do printf '%s: %s\n' "$f" "$(cat "$f")"; done`；`ls -l /dev/media* 2>/dev/null`
- 预期证据：存在 V4L2 video 节点；media controller 节点按驱动配置出现。
- 通过：至少注册了 V4L2 video 设备。
- 失败：没有任何 V4L2 节点 → `FAIL`，检查 CAMSS/CAMCC 驱动与时钟/供电。

### 10.2 摄像头 sensor / VCM / EEPROM 设备

- 命令：
  ```sh
  for n in /sys/bus/i2c/devices/*/name; do
    [ -r "$n" ] || continue
    printf '%s: %s\n' "${n%/name}" "$(cat "$n")"
  done | grep -iE -e 'imx906' -e 'ov50d40' -e 's5kjn5' -e 'imx709' -e 'ak7375' -e 'dw9719' -e 'at24'
  ```
- 预期证据：匹配主摄 IMX906、超广角 OV50D40、长焦 S5KJN5、前摄 IMX709、对焦马达 AK7375/DW9719、主摄 EEPROM AT24 等设备。
- 通过：至少匹配到一个摄像头相关设备。
- 失败 / 告警：一个都没有 → `WARN`，确认 sensor 是否在其他总线、驱动是否 probe 或校准/供电是否缺失。

### 10.3 摄像头日志与工具

- 命令：
  - `dmesg | grep -iE -e 'imx906' -e 'ov50d40' -e 's5kjn5' -e 'imx709' -e 'ak7375' -e 'dw9719' -e 'camss' -e 'camcc' -e 'cci' | tail -n 30`
  - `command -v cam libcamera-still libcamera-hello`
- 预期证据：sensor/CAMSS probe 无错误；存在 libcamera 工具（如 `cam`）。
- 通过：日志无匹配错误且工具可用。
- 失败 / 告警：日志错误 → `FAIL`；无 libcamera 工具 → `WARN`，手动功能测试需先安装/确认用户态工具。

### 10.4 摄像头手动功能测试

- 操作：通过 libcamera 预览/拍照，逐摄测试主摄/超广角/长焦/前摄，测试自动对焦、闪光灯/手电筒、EEPROM 模组信息读取。
- 预期证据：四摄分别出流、对焦/闪光灯可用、模组校准数据可读。
- 通过：每项实测成功并记录；未通过项按 `HARDWARE_ADAPTATION.md` 保持 🟡/⬜，不提前标记 ✅。
- 失败：无预览/无法出图/对焦失败；记录 sensor 与 CAMSS 日志。

## 11. 服务与系统基础

脚本对应：第 10 节（`10. Services / system`）。

### 11.1 systemd 失败单元

- 命令：`systemctl --failed --no-pager`（若系统使用 systemd）
- 预期证据：无失败单元。
- 通过：输出无失败 unit。
- 失败：存在 failed unit；记录单元名与 `systemctl status <unit>` 摘要。

### 11.2 关键服务与进程

- 命令：
  - `systemctl is-active phonewave phonewave-boot denial hexagonrpcd steinerd dmail hapticd callaudio zram-swap ModemManager NetworkManager bluetooth wpa_supplicant iwd pipewire wireplumber sshd`（按实际安装的单元）
  - `pgrep -a phonewave`、`pgrep -a denial`、`pgrep -a dmail`、`pgrep -a hexagonrpcd`、`pgrep -a steinerd`、`pgrep -a hapticd`、`pgrep -a callaudio`、`pgrep -a sshd`
- 预期证据：核心 Phonewave/Denial 服务与系统服务处于 active/running；已加载但未激活的候选单元（如 iwd 与 wpa_supplicant 二选一）被明确记录。
- 通过：无失败单元，且核心进程/服务处于运行状态。
- 失败 / 告警：核心服务（`phonewave` / `denial` 无 active unit 且无运行进程）未运行 → `FAIL`（登录与各模块验收受影响）；仅候选单元未激活 → `WARN`/记录实际管理方式。

### 11.3 根文件系统与存储

- 命令：`findmnt -no FSTYPE,OPTIONS /`；`df -h /`；`mount | grep -E ' / '`
- 预期证据：根文件系统挂载自 `userdata`（无 `denial` 分区时的官方安装器路线），文件系统类型符合镜像设计（通常 ext4），挂载选项含 `rw`。
- 通过：根分区正常读写、空间充足。
- 失败 / 告警：根挂载只读或无法读取挂载信息 → `FAIL`；根文件系统来源与预期不符 → 人工复核刷机步骤与 slot。

### 11.4 登录通道

- 命令：从主机 SSH `10.77.71.2`（按官方默认）或通过 USB 串口 `ttyGS0` 登录；在设备上运行 `id`。
- 预期证据：SSH 或串口可登录；能够执行 `sudo` 或 root 诊断。
- 通过：至少一种通道可用且可执行只读诊断。
- 失败：无法登录；通过救援屏/安装器处理（第 13 节）。

### 11.5 时间与 RTC（复核）

- 命令：`date -u`；重启前后各记录一次（重启为现场人工步骤，脚本只读取当前时间）。
- 预期证据：时间合理，重启后时间保持一致/可同步（依赖 PMK8850 SDAM 偏移配置）。
- 通过：重启前后时间一致或经 NTP 正常同步。
- 失败 / 告警：重启后时间明显跳变 → `WARN`/记录 RTC 适配问题。

## 12. 休眠 / s2idle

脚本对应：第 11 节（`11. Suspend / s2idle`）。

### 12.1 休眠模式配置

- 命令：`cat /sys/power/mem_sleep`；`cat /sys/power/state`
- 预期证据：`mem_sleep` 中 `[s2idle]` 为默认选中项；`state` 列出支持的休眠状态。
- 通过：默认选中 `s2idle`。
- 失败 / 告警：未选中 `s2idle` → `WARN`，确认内核参数/配置；重启后应保持不变。

### 12.2 suspend 统计与唤醒锁

- 命令：
  - `ls /sys/power/suspend_stats`；读取 `success`、`fail`、`last_failed_dev`、`last_failed_errno`、`last_failed_step`（或 root 读取 `/sys/kernel/debug/suspend_stats`）
  - `cat /sys/power/wake_lock`（只读；列出当前活动 wake lock 名称）
  - `cat /sys/power/wakeup_count`
- 预期证据：空闲时 `fail=0`；`wake_lock` 为空；`wakeup_count` 可读。
- 通过：`fail=0` 且无异常活动 wake lock。
- 失败 / 告警：`fail>0` → `FAIL`，记录 `last_failed_*` 定位失败设备/阶段；有活动 wake lock → `WARN`，确认唤醒源是否阻止进入 s2idle；尚未测试过休眠时 `success=0`/`fail=0` → `WARN`（尚未验证），必须完成 12.4 手动测试。

### 12.3 休眠/唤醒日志

- 命令：`dmesg | grep -iE -e 'PM: suspend' -e 'PM: Some devices failed' -e 'suspend entry' -e 'suspend exit' -e 's2idle' -e 'Freezing user space' -e 'resume from' | tail -n 30`
- 预期证据：可看到 suspend entry/exit、freeze/resume 记录；无 `failed`/`error`/`abort` 行。
- 通过：无休眠/恢复错误行。
- 失败：出现失败/中止/设备挂起失败日志 → `FAIL`，按 `last_failed_dev` 排查驱动。

### 12.4 手动休眠测试（现场步骤）

- 操作：确认可唤醒的前提下，手动触发挂起并唤醒，至少重复 3 次；记录 `suspend_stats` 前后变化与各模块是否恢复：
  - 若使用 systemd：`systemctl suspend`
  - 或写入 `/sys/power/state`（例如 `echo mem | sudo tee /sys/power/state`，仅在已启用 s2idle 且明确可唤醒时执行）
- 预期证据：3 次均能挂起并唤醒；`success` 递增、`fail` 不变；显示/触摸/Wi-Fi/蓝牙/音频/传感器在唤醒后恢复（或已记录明确例外）。
- 通过：唤醒成功率 100%，无新增 `fail`，关键模块恢复。
- 失败：无法挂起、无法唤醒、`fail` 递增或模块失效；记录日志并使用按键强制重启/救援后回填问题。
- 注意：脚本本身不触发休眠；该步骤会改变电源状态，属于现场人工功能测试。

## 13. 安全回退与回滚提醒

### 13.1 通用原则

- 只操作 active slot 的 `boot` / `init_boot`；保留另一 slot 的 Android。不得把 `_a`/`_b` 两个槽位同时覆盖。
- 任何写分区前先写清：分区名、镜像路径、目标 slot、原因、恢复方法；先备份并校验 SHA-256。
- 绝不为了“修好某个模块”而刷写 `abl`、`xbl`、`aop`、`tz`、`hyp`、`keymaster`、`vbmeta`、`modem`、`bluetooth`、`persist`、`super` 等分区；不重新锁定 bootloader。
- 私有材料（原厂 `boot.img`、固件、分区备份、序列号/令牌）留在私有位置，不提交到本仓库。

### 13.2 无法启动 / 黑屏 / 启动循环时的恢复路径

1. **进入 rescue / fastboot**：用设备按键组合进入 bootloader/fastboot，或在安装屏阶段使用救援屏；主机执行 `fastboot getvar current-slot` 确认槽位（不要切换或误写另一槽）。
2. **官方安装器恢复**（若当前 `init_boot` 仍为官方安装器且可识别）：
   - `fastboot getvar denial-install` 确认安装器存在。
   - `fastboot oem restore boot`、`fastboot oem restore init_boot` 恢复该安装器保存/保留的镜像。
3. **从已验证备份恢复 active slot**（仅在确认分区名与槽位后）：
   - 核对备份 SHA-256 与记录一致，再只写 active slot 的 `boot` / `init_boot`（例如 `boot_b` / `init_boot_b`，以 `current-slot` 实际结果为准）。
   - 不触碰另一 slot，不写 `vendor_boot` / `dtbo` / 分区表等未改动分区。
4. **回到 Android 退路**：若另一槽仍是完整 Android 且 bootloader 允许，可通过标准 fastboot/bootloader 方式切到另一槽启动（仅在确认另一槽完整且已备份的前提下）。
5. **更新/回滚机制**：`phonewave-boot` 的 trial/自动回滚与保留镜像可用于内核更新失败场景；每次更新前保留当前可启动镜像与恢复说明。

### 13.3 日志与问题定位（按失败阶段）

> 完整步骤与命令见 [`FLASHING.md`](FLASHING.md) 第 6 节“开机失败时的日志获取与导出”。

- **阶段 A：内核已启动并进入 `init_boot` / rescue**（能看到安装屏、rescue、或 `denial-install: yes`）
  - 用 USB-C 连接主机并抓取 `ttyGS0` 串口日志（`picocom -b 115200 -g <logfile> /dev/ttyACM0` 或 `screen -L`）。
  - rescue shell 可直接读取 `/sys/fs/pstore/*`（rescue 已自动挂载 pstore）；系统可进入时把 pstore 复制到 `/var/tmp` 后再通过 SSH/scp 导出。
- **阶段 B：内核 oops / panic，但 ramoops 已注册**
  - `panic=0` 时不自动重启，先保存串口现场输出，再强制重启。
  - 下次启动检查 `cat /sys/module/ramoops/parameters/mem_size`（>0 表示 ramoops 生效）与 `/sys/fs/pstore`；在 daily/debug 镜像下均可读回上次日志，先复制保存，导出前不要 `rm` pstore 文件。
  - ramoops 仅跨热重启/短复位保留，完全断电时间过长可能丢失；动态分配与持久化仍需真机验证。
- **阶段 C：极早期失败**（无串口输出、无法进入安装屏，只能进 bootloader fastboot）
  - 设备内无可用日志通道；用 bootloader fastboot 重新刷入已验证可用的 `boot-daily.img` 或 `boot-debug.img` 恢复。
  - 再次尝试时优先使用 `boot-debug.img`，上电前接好 Type-C 串口并让主机持续记录；极早期问题通常只能靠重新构建带更多调试选项的内核复现定位。
- 不要反复盲目重启；恢复后记录日期、`current-slot`、现象、`dmesg` 关键行、执行的恢复命令与结果；公开文档中删除序列号、MAC、IMEI、IMSI、ICCID 与运营商账号。
- 仅模块功能不通过（系统仍正常启动）时，不要整体回滚；按模块 gate 记录并继续，回滚仅在启动链回归/无法启动时使用。

## 14. 记录与回填

首次启动验证完成后，在设备现场记录（提交到仓库前脱敏）：

- 日期、`uname -r`、`bringup-check.sh` 汇总行（`PASS/WARN/FAIL/SKIP` 计数与退出码）。
- 各章节结果：
  - 启动 / FDT handoff：`model`/`compatible` 摘要、是否存在 `chosen/fdt-handoff/stock-*` 属性、`prjname` 值。
  - 内核 / 固件：关键固件加载结果、probe 失败/延迟项、pstore/taint 状态。
  - 显示 / 触摸 / 传感器 / 无线 / 基带 / 音频 / 摄像头 / 服务 / 休眠：逐项通过/失败与关键证据摘要（不要粘贴带私有标识的完整原始日志）。
- 更新 `HARDWARE_ADAPTATION.md` 中对应模块状态（遵循其第 0 节 DoD 与第 6 节更新规则）：
  - 只有真机证据充分才可从 🟡/⬜ 改为 ✅；部分可用标记 ⚠️ 并写清限制；失败项保留原状态并记录原因。
  - 同步更新 `OUTLINE.md` 阶段 6 的相关勾选项（若适用）。
- 失败项按范围拆分：属于本仓库可修的补丁/配置进入后续任务；属于上游 Perpetua/Phonewave/Denial 的问题整理成 issue/PR 描述与脱敏日志。

### 脚本与清单章节对照

| 诊断脚本章节 | 本清单章节 | 主要对应 `HARDWARE_ADAPTATION.md` 模块 |
| --- | --- | --- |
| 1. Boot / FDT handoff | 第 2 节 | 2.1 启动链、FDT handoff、boot.img |
| 2. Kernel probe / firmware errors | 第 3 节 | 2.1 基础/日志、各模块 probe 前置 |
| 3. DRM / panel / backlight | 第 4 节 | 2.2 显示、面板、背光、GPU |
| 4. Touch / input | 第 5 节 | 2.2 触摸、按键、指纹供电前置 |
| 5. Sensors / ADSP | 第 6 节 | 2.5 传感器、ADSP/hexagonrpcd/steinerd |
| 6. Wi-Fi / Bluetooth | 第 7 节 | 2.4 WCN7860 Wi-Fi/蓝牙 |
| 7. Modem | 第 8 节 | 2.4 Modem/通话/短信/数据/SIM |
| 8. Audio | 第 9 节 | 2.3 音频编解码、TFA9865、通话路由 |
| 9. Cameras | 第 10 节 | 2.6 四摄、对焦、EEPROM、闪光灯 |
| 10. Services / system | 第 11 节 | 系统基础、存储、登录、服务 |
| 11. Suspend / s2idle | 第 12 节 | 2.5 深睡/s2idle、runtime PM |

> 脚本检查的是“静态可观测的启动状态与日志证据”，不能替代各模块的真实功能测试；二者都通过后才满足 `HARDWARE_ADAPTATION.md` 第 0 节的完成定义。
