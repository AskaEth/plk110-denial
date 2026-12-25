# 反向无线控制工具 phone-wls（phonewave patch 0026）

最后更新：2026-12-25

范围：OnePlus 15（PLK110 / infiniti，Kaanapali / SM8850），mainline linux-perpetua
的 `nu1669-charger` + `qcom_battmgr`；只做离线设计与静态验证，未在真机运行、未 push、
未修改 WSL 共享仓库。

基线：

- 内核/DTS：`linux-perpetua/`（`drivers/power/supply/nu1669-charger.c`、
  `drivers/power/supply/qcom_battmgr.c`、`kaanapali-oneplus-infiniti.dts`）。
- Phonewave：`origin/main` `c06e7ea5405cdc186bf553bb2e80a422e4197843`；
  补丁另验证可干净应用到本地 `main` `eb8a16e`，以及与 `0021`、`0025` 顺序组合应用。
- 产出：`patches/0026-phonewave-reverse-wireless.patch`，新增 `tools/phone-wls`、
  `image/tests/phonewave-wls`，并更新 phonewave `README.md`（说明段落放在 Layout
  表后的正文，**不碰 0021 修改的 `tools/` 表格行**，两个补丁互不冲突）。

## 1. 结论

- 新增 `tools/phone-wls HOST [status | on | off]`，以及 `--local`（配合
  `PHONE_WLS_ROOT` 指向伪造 sysfs 根做离线测试；SSH 模式不转发该变量）。
  `status` 是默认动作；`--help` 打印用法并返回 2（与 `phone-charge`、
  `phone-display-color` 一致）。
- 工具只写一个节点：`/sys/class/power_supply/nu1669-wireless/tx_enable`（没有时回退
  `wireless`，但要求 `tx_enable` 与 `tx_state` 同时存在）。
  - `on`：先检查守卫，全部通过才写 `1`；写完复核 `tx_enable == 1`，失败打印内核/shell
    错误和 EBUSY/ERANGE/EIO 的含义。
  - `off`：无条件写 `0`（不要求守卫通过，紧急停止不应被任何检查挡住）。
  - 不改 `tx_idle_timeout`、不改 DT/regulator/ADSP，也不提供后台守护或自动延时关闭。
- 守卫在用户态镜像内核已有的拒绝条件，并采用保守的 fail-closed 策略：缺少电量/电压/
  温度读数也拒绝开启。
- 状态输出包含任务要求的全部字段：`tx_enable`、`tx_state`、`tx_stop_reason`、
  `tx_idle_timeout`、`tx_power_now`，并附带 USB、OTG、无线接收、电池读数和
  `guard: ok | blocked: ...` 结论。
- 离线测试 `image/tests/phonewave-wls` 全部通过；补丁可干净应用到 phonewave
  `c06e7ea` 与 `eb8a16e`，并与 `0021`/`0025` 组合应用后 `phonewave-usb-gadget` 测试
  仍通过。

## 2. 内核接口事实（工具依据）

`nu1669-charger.c`：

| sysfs 节点 | 权限 | 行为 |
| --- | --- | --- |
| `tx_enable` | RW | 读：`tx_state != off` 时为 `1`，否则 `0`（`tx_enable_show` 480–486）。写 `1` 调 `nu1669_tx_start`（289–362）：`tx_gone` 返回 `-ENODEV`；已开返回 0；接收端 `online`（手机放在充电板上）返回 `-EBUSY`；打开 `wls-boost` regulator 失败时把其 errno 返回（`-EBUSY`/`-ERANGE` 等）；读芯片 ID、发 `TX_ENABLE`、2 s 内等 `TX_READY`，失败或 `NU1669_TX_FAULTS` 返回 `-EIO` 并 `nu1669_tx_stop(FAULT)`。写 `0` 调 `nu1669_tx_stop(USER)`（263–287）；已关时直接返回，保留上一次 `tx_stop_reason`。 |
| `tx_state` | RO | `off` / `ping` / `transfer`（103–113）。 |
| `tx_stop_reason` | RO | `none` / `user` / `idle` / `receiver` / `supply` / `thermal` / `fault`（115–132）。 |
| `tx_idle_timeout` | RW | 默认 90 s，范围 0–3600（96–98、540–557）；**只在 `state == ping` 时检查**（`nu1669_tx_poll` 418–443），`transfer` 中不会因空闲超时停止。 |
| `tx_power_now` | RO | 单位 µW：`vout(mV) * iout(mA)`（`tx_power` 注释 `uW`，444–447）；关闭时清 0。 |

驱动自带保护：芯片结温 `tj >= 75 °C` 停止（`NU1669_TX_TJ_MAX`，96、432–436）；
`wls-boost` regulator 的 `FORCE_DISABLE/FAIL` 事件触发 `nu1669_tx_lost` → stop reason
`supply`（466–501）；发送期间系统 suspend 返回 `EBUSY`（`nu1669_suspend`）；模块
shutdown 调用 `tx_stop(USER)`。

`qcom_battmgr.c` 的 `wls-boost`（`qcom_battmgr_wls_boost_allowed`，3749–3779；阈值
204–207）：

- OTG 正在使用（`otg_state || otg_on`）或 `OPLUS_USB_IN_STATUS` 非 0 → `-EBUSY`；
- 电池温度 `>= 45 °C`（450 deci°C）→ `-ERANGE`；
- 电芯最低电压 `< 3500 mV` → `-ERANGE`；
- 供电过程中不满足条件时 `wls_boost_worker` 关闭 boost 并通知驱动停止发送（stop
  reason `supply`）。DT 中 `nu1669` 的 `tx-supply = <&wls_boost>`，boost 最大 7 V /
  1.5 A（`regulator-wls-boost`，381–386）。

工具不直接读电芯最低电压（mainline sysfs 未暴露 gauge 的 cell min）；Kaanapali 为
2 串（`oneplus,series-cells = <2>`），`qcom-battmgr-bat/voltage_now` 返回的是整包电压
（2 串约 7.6 V）。工具按整包电压推断串数：>4.6 V 视为 2 串、>8.9 V 视为 3 串，再要求
每串至少 3.5 V（2 串即 `>= 7,000,000 µV`）。真正的 cell-min 检查仍由内核
`wls_boost_allowed` 完成。

## 3. 工具行为

用法：

```sh
phone-wls HOST [status | on | off]     # 经 SSH 在手机上执行；默认 status
phone-wls --local [status | on | off]  # 本机执行；PHONE_WLS_ROOT 覆盖 /
phone-wls --help
```

守卫（`on` 前全部检查，任何一项不满足即拒绝且不写 `tx_enable`）：

- **USB 源**：`/sys/class/power_supply/*` 中名字匹配 `usb`、`qcom-battmgr-usb`、
  `usb-*`、`ucsi-source-psy*` 的 supply，`online=1` 或 `present=1` 即阻止。
- **OTG**：`/sys/class/typec/port*/data_role` 的活动项为 `host`，或 `power_role` 的
  活动项为 `source`；或 `/sys/class/usb_role/*/role` 为 `host` 即阻止。
- **无线接收**：`nu1669-wireless/online=1`（或 `wireless/online=1`）表示手机正放在
  充电板上，阻止（内核 `nu1669_tx_start` 同样返回 `EBUSY`）。
- **电池**：按 `qcom-battmgr-bat` → `battery` → `bat` → 任意同时有
  `capacity/voltage_now/temp` 的 supply 顺序选择；要求
  - `capacity >= 30`（%），
  - `0 <= temp < 450`（0.1 °C，即 0–44.9 °C；上限与 `WLS_BOOST_MAX_DECIDEGC` 一致，
    0 °C 下限为工具额外保守限制），
  - `voltage_now >= 3.5 V × 串数`（见 §2 的串数推断）；
  - 任一读数缺失或非数字 → 视为不通过。
- `on` 时若 `tx_state != off`，直接报告 `transmitter already on` 并返回 0，不重复写。
- `off` 不检查守卫，写 0；`tx_enable` 不可写时打印错误并返回 1。
- 不使用 `tx_idle_timeout=0` 或延时远程 `sleep` 自动关闭：SSH 断开可能杀死远端定时
  进程，而 `transfer` 状态不受 idle timeout 保护；安全依赖驱动的 75 °C / 故障 /
  supply 停止以及显式 `off`。

状态输出示例（fake root 下）：

```text
== wireless transmitter
   tx_enable: 0
   tx_state: off
   tx_stop_reason: none
   tx_idle_timeout: 90
   tx_power_now: 0
== guards
   usb: none
   otg: none
   wireless receiver: off
   battery: qcom-battmgr-bat capacity=52 temp=285 voltage=7600000
   guard: ok
```

## 4. 离线验证

所有实验在 WSL 临时目录 `$WORKSPACE/tmp-m38` 的干净克隆中进行，未修改共享
`phonewave/`、`linux-perpetua/`；验证后已删除临时目录。

- `git apply --check 0026.patch`：phonewave `c06e7ea`、`eb8a16e` 均通过；
  在 `c06e7ea` 上 `git am` 成功生成提交。
- 组合应用：`0021` + `0025` + `0026`（`c06e7ea`）`apply --check` 与 `apply` 均无冲突；
  应用后 `sh -n tools/phone-wls`、`sh -n tools/phone-charge` 通过，
  `sh image/tests/phonewave-wls`（`phone-wls: all checks pass`）与
  `sh image/tests/phonewave-usb-gadget`（`phonewave usb-gadget: all checks pass`）通过。
- `image/tests/phonewave-wls` 覆盖：
  - `--help` 输出用法并返回 2；未知动作、`--local` 多带 host、多余参数均返回 2；
  - 默认/显式 `status` 输出 5 个 transmitter 字段和 `guard: ok`；
  - USB `online`、USB `present`、typec `power_role=source`、typec `data_role=host`、
    `usb_role/*/role=host`、无线接收 `online=1`、电量 20%、整包 6.0 V、单串 3.4 V、
    电池 45.0 °C、负温度、温度缺失、无电池 supply 各守卫均拒绝且不改 `tx_enable`；
  - `on` 写 `tx_enable=1` 并复核输出，`off` 写 0；已开启时返回 already on；
  - `tx_enable` 不可写（目录）时报错返回非 0；无 NU1669 supply 时报错；
  - fake `ssh` 验证参数为 `HOST sh -s -- ACTION ""`，`PHONE_WLS_ROOT` 不会转发到远端。
- 未做：真机运行（本环境无 PLK110），未做整镜像构建。

## 5. 真机验证计划（仅在 mainline 上执行，当前未执行）

```sh
# 主机侧；先拔掉 USB/OTG，确认没有金属异物在手机背面
phone-wls HOST status
phone-wls HOST on
phone-wls HOST status          # tx_state off -> ping -> transfer；tx_power_now 单位 µW
# 另一台设备放到手机背面后观察 tx_power_now、tx_state、tx_stop_reason；
# 正常情况下 5–6 W 对应 tx_power_now ≈ 5000000–6000000
phone-wls HOST off             # tx_state=off，tx_stop_reason=user
```

- 预期拒绝路径：插着 USB 源/OTG 或放在充电板上时 `phone-wls HOST on` 在用户态直接
  拒绝（`guard: blocked: ...`）；即使绕过工具手工写 `tx_enable`，内核 `wls-boost` /
  `nu1669` 也应返回 `EBUSY`/`ERANGE`。
- 传输中观察 `tx_stop_reason`：`thermal`（≥75 °C）、`fault`（FOD/OCP/OVP/OTP 等）、
  `receiver`（接收端结束）、`supply`（USB/OTG/boost 被关）都应立即停止；出现 `fault`
  不要重试。
- 安全：不要通过手工写 `tx_idle_timeout=0` 绕过空闲保护（该保护只覆盖 ping，不覆盖
  transfer，传输时必须人工 `off`）；不要放置银行卡、钥匙等金属/FOD 敏感物；持续观察
  电池温度与 `tx_power_now`；发送期间 `echo mem > /sys/power/state` 预期返回 `EBUSY`。

## 6. 后续

- 真机确认 2 串电压推断与电池保护阈值；如需覆盖更多机型，可改用更精确的电芯信息
  （例如内核导出 cell min 或按机型配置）。
- `patches/README.md` 的 Phonewave 补丁表尚未加入 0026（不在 M38 文件范围内，交由
  coordinator/后续共享文件更新处理）。
- 暂无自动开启、UI 集成或 AirVOOC 协议扩展；本工具只负责安全开关与诊断。
