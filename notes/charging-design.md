# 充电离线设计草图：PD 12 V / 电池温度降流 / 无线诊断

最后更新：2026-12-25

状态：离线设计草稿（只读调研产出）。所有 stock 数值仅作为行为证据，不得直接照抄为写值；不含未经真机验证的电流/电压/温度常量。内核树、phonewave 与设备状态均未修改。

审计输入（只读）：

- mainline `linux-perpetua` `perpetua/v7.3`（HEAD `18f06e51`）：`drivers/power/supply/qcom_battmgr.c`、`drivers/power/supply/nu1669-charger.c`。
- stock OSS：`OnePlusOSS/android_kernel_modules_and_devicetree_oneplus_sm8850` 分支 `oneplus/sm8850_b_16.0.0_oneplus_15`（`oplus-chg-24831.dtsi`、`oplus_hal_adsp.c`、`oplus_pmic_glink_id.h`）。
- mainline DT：`arch/arm64/boot/dts/qcom/kaanapali-oneplus-infiniti.dts`。
- 既有笔记/补丁：`notes/fastcharge.md`、`notes/phonewave-offline-check.md`、`patches/0021-phonewave-phone-charge.patch`；本地 `Project/kernel_common-6.12.81-android16-6/drivers/power/supply/power_supply_core.c:1503-1558`（thermal zone 机制）。

## 0. 总则与安全边界

- 只做离线设计：不写 ADSP/pmic-glink 任意私有属性值，不写 NU1669 I2C 寄存器，不写 SDAM。
- 主线的输入预算受板级 DT 约束：OnePlus 15 当前 `oneplus,wall-input-limit-microamp = <2000000>`、`oneplus,pd-9v-input-limit-microamp = <2000000>`（`kaanapali-oneplus-infiniti.dts:335-401`，2 A / 9 V ≈ 18 W）。stock 的 3 A ICL、PD/QC 12 V 36 W、PPS/UFCS/VOOC 曲线都依赖 `oplus_chg_v2` 的认证/曲线/温控闭环；主线没有这些闭环，不能直接启用。
- 保护层不可被绕过或替代：PMIH0108/PMH0101 BCL、电池/连接器 NTC、`qcom-battmgr-input` 冷却、`charge_behaviour`/限充、固件自身 OCP/OVP/OTP/FOD。任何新增策略只能是“额外收紧”，不能放宽。
- 所有温度/电流常数最终都应由板级 DT + 真机标定给出；本文只给结构与验证门槛，不发明安全数值。

## 1. PD 12 V 请求路径（`qcom_battmgr_oplus_pd_9v` 扩展）

### 1.1 现状（`perpetua/v7.3` 行号来自既有审计）

- `qcom_battmgr.c:4392-4394`：`OPLUS_PD_9V_LIMIT_MA 1500`（offer 读不到时的保守回退）、`OPLUS_PD_9V_MAX_MA 3000`（上限）、`OPLUS_PD_9V_MIN_UV 7500000`（判定“已升到 9 V”的 VBUS 下限）。
- `qcom_battmgr.c:4439`：`OPLUS_VBUS_VALID_UV 4500000`（有效 5 V 源下限）。
- `qcom_battmgr_oplus_pd_9v_limit_ma()`（`:4396-4436`）：用 `BATTMGR_OPLUS_READ_BUFFER`（0x10004，512 字节）读取至多 7 个 source PDO（`OPLUS_SOURCE_PDOS = 7`）；只解析固定电源 PDO：`pdo >> 30 == 0`（type 0），电压 `((pdo >> 10) & 0x3ff) * 50 mV == 9000`，电流 `(pdo & 0x3ff) * 10 mA`；返回 `min(offer, pd_9v_max_ma)`，offer ≤ 500 mA 或读失败则回退 `1500`。会打印全部 7 个 PDO。不解析 PPS APDO（type 3）。
- `qcom_battmgr_oplus_pd_5v()`（`:4455`）：降回 5 V；只对 VBUS ≥ 7.5 V 的源下发 `OPLUS_SET_PDO 5000`（`:4459` 附近）。
- `qcom_battmgr_oplus_pd_9v()`（`:4466-4529`）：持 `battmgr->lock`；先查 `USB_VOLT_NOW` 与 `input_suspended`；`raised = voltage_now >= 7.5V`、`vbus = voltage_now >= 4.5V`；最多等 20×100 ms 等 VBUS 有效；若已 raised 则返回；否则先 `set_input_limit(500000)`，再 `qcom_battmgr_oplus_set_pdo(battmgr, 9000)`（Kaanapali 写 `OPLUS_SET_PDO`=71，SM8750 写 `BATT_OPLUS_SET_PDO`=25），解锁后最多 30×100 ms 等 VBUS ≥ 7.5 V；成功返回 true；失败时若 VBUS 仍 ≥ 4.5 V 则 `set_pdo(5000)`，返回 false。
- `qcom_battmgr_oplus_set_pdo()` / `set_input_limit()`（`:~2400` 区域，见摘录）：Kaanapali 走 `BATTMGR_OPLUS_PROPERTY_SET`（0x300）+ `OPLUS_SET_PDO`(71) / `OPLUS_USB_INPUT_CURRENT_LIMIT`(5)；SM8750 走标准 battery/USB property。
- `qcom_battmgr_oplus_ramp_input()`（`:4679-4788`）：
  - 先 `qcom_battmgr_oplus_cool_input()`（`:4532`）按连接器冷却状态得到 `cap_ma`；`cap_ma == 0` 时直接 `pd_5v()` 并返回。
  - 读 `USB_ONLINE`、`oplus_charger_type()`；`min_uv` 初始为 4.5 V 或 4.55 V（按最高电芯电压是否 > 4.1 V 的 AICL 点）。
  - 对 `PD/PD_DRP/PD_PPS`：若 `oplus.input_state` 非 0（连接器冷却中）→ `pd_5v()`；否则 `pd_9v()` 成功 → `limit_ma = pd_9v_limit_ma()`、`min_uv = 7.5V`、日志 `PD source at 9 V, input up to %u mA`；DRP dock 另有 probe。
  - 然后按 `qcom_battmgr_oplus_input_steps_ma[] = {500, 900, 1200, 1350, 1500, 1750, 2000, 2500, 3000}`（`:4382`）逐级 50 ms 升输入；每级检查 `vbus_collapsed` 或 `voltage_now < min_uv`，塌陷则回退一级。
  - `qcom_battmgr_oplus_charging_worker()`（`:4791`，`:4821`）调用 `ramp_input`。
- 输入上限：`qcom_battmgr_oplus_input_limit_ma()`（`:4349`）对 PD/PD_DRP/PD_PPS 返回 2000 mA，对 DCP/墙充返回 `wall_max_ma`（Kaanapali 默认 3000，OnePlus 15 DT clamp 到 2 A），但 PD 9 V 成功后由 `pd_9v_limit_ma()` 覆盖为 `min(offer, pd_9v_max_ma)`；`pd_9v_max_ma` 在 probe 中由 `oneplus,pd-9v-input-limit-microamp` 设定（`:5424-5432`，clamp 500..3000 mA）。
- stock 证据（仅作参考）：`oplus,wired` 声明 `oplus,pdqc12v-support`、`oplus_spec,pd-iclmax-ma = <3000>`、`qc-iclmax-ma = <3000>`，`input-power-mw`：PD = 18000、PD12V = 36000、QC12V = 36000；`vbatt_pdqc_to_5v_thr = <5100>`、`vbatt_pdqc_to_9v_thr = <5000>`（`oplus-chg-24831.dtsi:770-791`）；stock `oplus_hal_adsp.c:9141` 用 `write_property_id(..., OPLUS_SET_PDO, vol_mv)` 请求 PDO。mainline 目前没有 12 V 请求，也没有 QC 请求（`qcom_battmgr_oplus_usb_type()` 把 0x80..0x82 映射为 DCP）。

### 1.2 设计草图（最小、可回退的 12 V 固定 PDO 路径）

目标：在现有固定 9 V 路径之上增加“按板级 DT opt-in 的固定 12 V PDO 请求”；默认关闭；不支持 PPS/UFCS/VOOC/QC。所有切换必须可逐级回退到 9 V / 5 V。

1. **通用化 PDO 查询与申请（不新增固件接口）**
   - 把 `qcom_battmgr_oplus_pd_9v_limit_ma()` 重构成 `qcom_battmgr_oplus_pd_limit_ma(battmgr, u32 target_mv)`：复用同一次 `BATTMGR_OPLUS_READ_BUFFER` 读到的 PDO 数组，按固定 PDO 的 voltage field 匹配目标电压；返回 `min(offer_ma, board_max_ma)`，读不到/offer 不足时返回该目标的保守回退值（回退值必须由板级 DT 或既有 9 V 规则给出，不硬编码 12 V 不安全数值）。
   - 把 `qcom_battmgr_oplus_pd_9v()` 重构成 `qcom_battmgr_oplus_pd_request(battmgr, target_mv, min_uv)`（或保留 `pd_9v()` 为薄封装，新增 `pd_12v()`）：逻辑保持“先降到 500 mA → 发 `OPLUS_SET_PDO target_mv` → 等 VBUS 达到目标判定门槛 → 失败回到 5 V”。
   - **关键陷阱**：`pd_9v()` 目前用 `voltage_now >= 7.5V` 判断“已经升压成功”，这在 12 V 下也会为真，无法区分 9 V 与 12 V 合约；`pd_5v()` 同样用 ≥7.5 V 作为需降回 5 V 的条件。设计上应在 `struct qcom_battmgr_oplus` 记录“主机最后一次请求的 PDO 电压”（如 `pd_mv`，或按 VBUS 带 + 滞回推断当前合约），12 V 状态下的“raised”判定门应以目标电压为准（例如目标电压附近的阈值，具体值需真机确认），降回 5 V 也应按记录状态而不是固定 7.5 V 门限。
2. **DT 开关与预算**
   - 新增板级可选属性（名称建议，最终以 binding 为准）：`oneplus,pd-12v-input-limit-microamp`，在 `qcom,pmic-glink.yaml` 中声明；未提供或为 0 表示禁用 12 V。read 后按 `clamp(ua/1000, 500, OPLUS_PD_12V_MAX_MA)` 存入 `oplus.pd_12v_max_ma`。`OPLUS_PD_12V_MAX_MA` 只是该路径的硬上限，不得直接当成默认值；OnePlus 15 在未完成温控闭环与真机验证前，12 V 的输入预算不得高于现有板级预算（2 A），stock 的 3 A/36 W 不应在离线补丁中启用。
   - `oneplus,pd-12v-input-limit-microamp` 不能替代 `wall-input-limit-microamp`/`pd-9v-input-limit-microamp`；三者取 min 进入 `limit_ma`，并继续被 `cap_ma`（连接器冷却）截断。
3. **来源能力检查（先解析 PDO，再决定是否提压）**
   - 仅当充电类型映射为 `PD/PD_DRP/PD_PPS` 时进入；先调用 `pd_limit_ma(battmgr, 12000)`，若 source 未提供固定 12 V PDO（offer 缺失/≤ 阈值）则停留在现有 9 V 或 5 V 路径。PPS APDO 不应被当作 12 V 固定 PDO。
   - 请求顺序建议：5 V →（已验证的）9 V → 12 V 两段式；若源同时提供 12 V，也不直接从 5 V 跳 12 V，保留 9 V 中间态便于失败回退（或按真机验证结果决定，但回退链必须存在）。
4. **策略门禁（与现有 9 V 一致，且更严）**
   - `oplus.input_suspended` 为真：不升压（沿用现有）。
   - 连接器冷却 `oplus.input_state != 0`：不升 12 V，并沿用 `qcom_battmgr_oplus_pd_5v()` 降到 5 V（现有 9 V 行为是冷却即回 5 V）。
   - 充电被 hold（`charge_behaviour=inhibit-charge`、`charge_control_end_threshold` 到达、`threshold_hold`、`charging=false`）：不升压并回退 5 V（沿用现有 `follow_policy`/worker 行为）。
   - 电池温度链（见 §2）：12 V 路径应要求电池温度有效且处于正常档；温度不可用/过高时不得进入 12 V（在 §2 落地前，12 V 不应在任何公开补丁中启用）。
   - 充电器类型/能力不满足、PDO 解析失败、VBUS 未达到确认门槛：一律回退 5 V，并记录日志（类似现有 `PD source stayed at %u uV, keeping 5 V`）。
5. **升压后 ramp 与回退**
   - `ramp_input()` 在 12 V 合约下必须使用更高的 `min_uv` 下限（目标合约电压减去真机确认的裕量，具体值 VERIFY），而不是 `OPLUS_PD_9V_MIN_UV`；每级仍按 50 ms 步进并检查 `vbus_collapsed`/`voltage_now < min_uv`。
   - VBUS 塌陷/跌破 9 V 下限：先回退到 9 V（如果源有 9 V PDO）或 5 V，不能停留在 12 V 欠压状态；已升压后输入触发的冷却/拔出/固件重启需能触发降回 5 V（现有 `pd_5v()` 路径 + `oplus_charging_worker` 重新调度）。
   - 拔线/重插、firmware PDR 重启后的状态恢复由现有 poll/notification 重新走 `ramp_input`，12 V 路径必须可重入且幂等。
6. **伪代码结构（设计草图，不包含写死数值）**

   ```c
   /* 目标电压/回退值来自 DT + 既有常量，不在此硬编码 */
   static int qcom_battmgr_oplus_pd_raise(struct qcom_battmgr *battmgr,
                                          u32 target_mv, u32 min_uv)
   {
       /* 1. 记录/检查当前合约与 input_suspended/cooling/hold/temp 门禁 */
       /* 2. 解析 source PDO，确认固定 target_mv 存在，得到 limit_ma */
       /* 3. set_input_limit(500 mA)，set_pdo(target_mv) */
       /* 4. 等待 VBUS 达到目标判定门限；失败则 set_pdo(5 V) 并返回 false */
       /* 5. 成功返回 true，由 ramp_input 负责逐级升流与 sag 回退 */
   }
   ```

### 1.3 安全限制（实现时必须遵守）

- 不接受任何“离线写 12 V/3 A”的补丁；12 V 的能力、预算与回退必须由实机实测确认。
- 12 V 下同样电流的功率更高：现有 2 A 预算在 12 V 为 24 W，stock 3 A/36 W 依赖完整曲线/温控/认证；在 §2 温控链与真机验证完成前，12 V 开关保持关闭，或最高只使用不高于现有板级 9 V/2 A 功率预算的保守上限。
- `qcom_battmgr_oplus_pd_5v()` / `pd_9v()` 的 7.5 V 判定门限对 12 V 合约不充分；必须引入目标电压状态或带区间判定，避免把 12 V 误认为“已 9 V”而不做回退。
- `ramp_input()` 的 sag 判定必须按目标合约抬高 `min_uv`；否则 12 V 下 VBUS 跌到 8 V 会被 7.5 V 门限放过，造成输入塌陷/反复重启。
- 连接器冷却、charge hold、`input_suspended` 任一成立时强制回 5 V；不得只降电流仍保持 12 V。
- 不要通过改 `input_current_limit` 绕过 DT 预算；不要在主线实现 QC 12 V（`OPLUS_SET_QC`）或 PPS APDO——那是 §4 的独立工作。

### 1.4 必须真机 + 固件验证的事项

1. 当前 SoCCP 固件接受 `OPLUS_SET_PDO 12000` 吗？是否只接受 5/9 V？stock `oplus_hal_adsp.c:9141` 只是写 `vol_mv`，固件内部白名单未公开。
2. 目标电压判定门限、升压等待时间、VBUS 塌陷阈值（需实测 12 V 合约下的稳态与负载瞬态）。
3. 12 V PDO 存在性检查是否覆盖所有 charger type（PD/PD_DRP/PD_PPS）；PPS-only 源是否会被误判。
4. stock 的 `vbatt_pdqc_to_5v_thr = <5100>` / `vbatt_pdqc_to_9v_thr = <5000>` 是按单cell 还是 2S pack 计？mainline gauge 读的是 2S pack 电压；未确认单位前不要实现高压回退阈值。
5. 12 V 下连接器/线缆/C 口温升与 BCL 行为；2 A 与更高电流实测；需配合 `phone-charge` 采样。
6. 拔出/重插、固件重启（PDR）、充电 hold、连接器冷却状态切换时能否稳定降回 5 V 并恢复。
7. 12 V 请求是否影响 `qcom_battmgr_oplus_input_limit_ma()` 的 2 A 与 `pd_9v_limit_ma()` 的 offer 解析（12 V PDO 与 9 V PDO 同时存在时的取用顺序）。

## 2. 电池温度 → 充电电流热链提案

### 2.1 现状与关键约束

- **电池温度来源**：Kaanapali Oplus 固件通过 `BATTMGR_OPLUS_GAUGE_BUFFER`（opcode 0x10000，512 字节）提供 gauge buffer；`OPLUS_GAUGE_TEMP` 索引 0，单位 0.1 °C；`OPLUS_GAUGE_NO_TEMP = -400` 为无效标记，`qcom_battmgr_oplus_gauge_property()` 在 temperature == -400 时返回 `-ENODATA`（`qcom_battmgr.c:221-232`、`:826-880` 区域）；缓存刷新周期 `OPLUS_GAUGE_AGE = HZ/2`（0.5 s）。非 gauge 路径读固件 `BATT_TEMP`（`BATT_TEMP` → `battmgr->status.temperature`，0.1 °C）。`qcom_battmgr-bat` 通过 `POWER_SUPPLY_PROP_TEMP` 暴露该温度。
- **已有 battery thermal zone**：`power_supply_core.c:1503-1558` 对所有声明 `POWER_SUPPLY_PROP_TEMP` 的 power supply 自动注册 **tripless** thermal zone，名称为 power supply 名（即 `qcom-battmgr-bat`），`get_temp` 返回 `POWER_SUPPLY_PROP_TEMP * 100`（m°C）。FEATURES 的 Cooling 记录也列出了 `qcom-battmgr-bat` zone。该 zone 默认没有 trips/cooling-maps，只是温度源。
- **已有 charge cooling device**：`qcom_battmgr_charge_limit_init()`（`qcom_battmgr.c:3683-3760`）仅在 DT 存在 `qcom,charge-current-limits-microamp` 时注册 `qcom-battmgr-charge` cooling device；表为正且严格递减的 uA 列表（**不允许 0 项**），state 0 = 固件 max，state N = 第 N 项上限。OnePlus 15 mainline DT 未设置该属性，故当前**没有** `qcom-battmgr-charge`。
- **host 侧限流/保持**：`qcom_battmgr_apply_charge_limit()`（`:3499-3570`）在 hold 时发送 `BATT_CHG_CTRL_LIM = 0`；否则先读固件 `BATT_CHG_CTRL_LIM_MAX`（读到 0 则 `-ENODATA`，state>0 无法应用），再取 `min(max_ua, state level, host_ua)` 写入 `BATT_CHG_CTRL_LIM`。`qcom_battmgr_charge_set_cur_state()`（`:3654-3671`）更新 state、调用 `apply_charge_limit`，并在 `qcom_battmgr_has_charge_hold()` 为真时重排 `hold_work`（`CHARGE_LIMIT_RESEND`）以对抗固件在重插时丢弃限流/忽略相同值的行为（见 `apply_charge_limit` 上方注释与 `hold_worker`）。
- **连接器温度链已存在**：`usb-conn-l/r-thermal`（`kaanapali-oneplus-infiniti.dts:583-660`）50 °C 起限流、60 °C 暂停、70 °C critical；cooling device `&pmic_glink 0 3` / `4 4`；DT 表 `oneplus,input-current-limits-microamp = <1500000 900000 500000 0>`；`qcom_battmgr_input_limit_init()`（`:4626-4677`）注册 `qcom-battmgr-input`。已验证状态 0–4 落在 2000/2000/1500/900/500 mA、状态 5 暂停（PR #102 描述）。
- **互斥约束**：`qcom_battmgr_input_limit_init()` 在 `qcom_battmgr_oplus_host_charging() && battmgr->charge_limit.num_levels` 时返回 `-EINVAL`（`:4637`）。两处 cooling device 都注册在同一 pmic-glink `dev`（`:3715` 与 `:4663`，`devm_thermal_of_cooling_device_register(dev, 0, ...)`）；DT cooling-map 按 node/引用匹配，两个 cooling device 共用同一节点会导致映射/绑定歧义，且语义上连接器热链已专门由 `qcom-battmgr-input` 负责。因此**不能直接在 OnePlus 15 DT 加 `qcom,charge-current-limits-microamp`**，否则 input_limit_init 会让 probe 失败。
- **锁顺序历史**：之前 `case_temp` 把 battery zone 作为 `weighted-thermal-sensor` 输入（按 zone 名查找）时，与 `qcom_battmgr` 注册 cooling device 形成反向锁顺序并死锁，后来改为 board + coil IIO 加权平均（`kaanapali-oneplus-infiniti.dts:282-315`，45% board / 55% coil）。任何“用 zone 名引用 `qcom-battmgr-bat`”的方案都必须避开这一锁顺序问题。
- **stock 参考曲线（仅证据，不得照抄）**：VOOC `general_strategy_data` 38 °C 以下 11 A、37–40 °C 7 A、39–42 °C 5 A、41–43 °C 4 A、42–44 °C 3 A，fastchg 上限 44 °C；PPS `pps_strategy_batt_high_temp` 41/42/43/40/41/42 °C 对应 5000/4000/3000/5000/5000/4000 mA；UFCS 50→44 °C；无线 `wls-fast-chg-led-off-strategy-data` 0–41 °C 5000 mA / 39–45 °C 2400 mA、`fastchg-max-temp = 44` °C、`fastchg-max-soc = 95`；`poweroff_high_batt_temp = <720>`（72 °C）、`poweroff_emergency_batt_temp = <770>`（77 °C）。这些是 stock 2S 高功率直充曲线与 `oplus_chg_v2` 全闭环配套值。`case_temp`/`skin_temp` 不是电池温度，不得用来代替 gauge 温度。

### 2.2 目标热链

`gauge/BATT_TEMP → status.temperature (0.1 °C) → 温度分档（滞回）→ 充电电流上限 → BATT_CHG_CTRL_LIM → SoCCP 固件`，作为**只收紧不放宽**的保护层，与固件自身 OTP/BCL 和连接器输入链并联取 min。

第一阶段不引入任何快充曲线；只是在现有 5 V / 9 V 预算下，把电池温度变成一个可验证的“降流/保持”安全链，为后续 PPS/UFCS/VOOC 提供基础。

### 2.3 方案 A1（推荐第一阶段）：驱动内温度守护 + 现有 `BATT_CHG_CTRL_LIM`

- **数据路径**：Oplus poll worker（`qcom_battmgr_oplus_poll_worker`，在线时周期约 5 s；电量/温度已通过 gauge 缓存 0.5 s 刷新）或 `oplus_charging_work` 中读取 `status.temperature`（必要时在持锁下刷新 `BATT_TEMP`/gauge）；按 DT 温度分档表计算 `thermal_ua`；在 `qcom_battmgr_apply_charge_limit()` 中增加 `thermal_ua` 维度，与 `max_ua`、`levels_ua[state-1]`、`host_ua` 取 min 后写 `BATT_CHG_CTRL_LIM`。
- **DT 表**：新增板级可选属性（名称/格式待 binding 评审，例如 `oplus,batt-temp-charge-limits = <temp_deciC current_uA ...>`，温度升序、电流非增、最后可为 0/保持；或与 `qcom,charge-current-limits-microamp` 分开）。未配置时完全保持现有行为。表项必须是保守上限，不能高于固件 `BATT_CHG_CTRL_LIM_MAX`。
- **滞回**：进入某档用较高温度，退出该档用较低温度（差值按真机与 stock 表验证）；避免在档位边界抖动反复下发不同限流导致固件/电源事件风暴（参考 FEATURES 中 hold 曾出现每秒约 17 次 power_supply 事件的记录）。
- **无效/失败语义**：`OPLUS_GAUGE_NO_TEMP (-400)` → `-ENODATA`；固件读失败/超时/服务未就绪 → 温度无效。无效时**不得提高**限流（保持上一有效档；若尚未有有效读数，则不进入任何快充路径/不启用 12 V，保持现有固件保护）。不要在温度无效时当作低温放开。
- **重发与重插**：固件在 source 插入/识别后会丢弃或忽略相同值的限流（见 `apply_charge_limit` 注释与 `hold_worker`）。温度档变化必须触发一次“不同值”的下发（类似 hold 的 `0 → 目标` 或 `旧档 → 新档`），并在 source 在线时通过 `hold_work`/poll 周期重发；重插、firmware PDR 后重新应用。
- **与 host 策略的组合**：`charge_behaviour=inhibit-charge` / 阈值 hold 仍然走 `held`（0 uA）；温度档只在其上取 min，不能解除 hold 或放宽阈值。`host_ua`（top-up 等）同样取 min。
- **冷却设备**：A1 可不注册新 cooling device（策略在驱动内），这样不触发 `input_limit_init` 的互斥，不与 `qcom-battmgr-input` 共用 DT 节点；同时避免 thermal zone 锁顺序问题。`qcom-battmgr-bat` tripless zone 继续作为温度源/观测点。

### 2.4 方案 A2（目标标准 thermal framework）：battery zone trips → `qcom-battmgr-charge`

- 在 A1 验证策略和固件行为后，再把同一策略接入 thermal framework：把电池温度做成带 trips 的 thermal zone（或扩展 power_supply tripless zone 的 trip 能力），trip 绑定 `qcom-battmgr-charge` cooling device。
- 必须同时解决：
  1. `qcom-battmgr-bat` 由 power_supply core 注册为 tripless zone，DT 无法直接给它配置 trips；用 zone-name 把该 zone 接入 `weighted-thermal-sensor` 会重现已知锁顺序死锁（PR #102 已因此改为 IIO 加权）。
  2. `qcom-battmgr-charge` 与 `qcom-battmgr-input` 目前都挂在同一个 `dev`/节点（`devm_thermal_of_cooling_device_register(dev, 0, ...)`），而 DT cooling-map 按节点匹配，`<&pmic_glink 0 3>` 会歧义；必须给 charge cooling device 独立 DT 节点/绑定方式，或改为在驱动内用 `thermal_zone_bind_cooling_device` 显式绑定，并去掉 `input_limit_init` 的互斥前提前先验证不会错绑。
  3. `qcom,charge-current-limits-microamp` 表当前不允许 0 项；需要“停止充电/保持”的场景仍应走 hold（0 uA），或扩展表语义。
- 在此方案完成前，A1 是唯一不触碰这三处约束的安全落地路径。

### 2.5 安全限制

- 温度链只能限制、不能放宽当前电流；任何档位不得高于固件报告的最大充电电流（读不到最大值得 fail-closed，不应用非零限流）。
- 第一版表只覆盖现有主线的 5 V/2 A、9 V/2 A 预算；在真机验证前不得与 PD 12 V / PPS / UFCS / VOOC 组合启用。
- 温度源必须来自 gauge `OPLUS_GAUGE_TEMP` 或固件 `BATT_TEMP`；禁止用 `case_temp`/`skin_temp`/`board_temp` 代替电池温度。
- 不得修改/停用 BCL（`pmih0108-bcl`/`pmh0101-bcl`）、连接器 NTC cooling（`qcom-battmgr-input`）、固件 OTP。
- 温度读取不得放在 thermal zone/锁内做 pmic-glink 往返（锁顺序/睡眠上下文风险）；使用已缓存温度或锁外读取。

### 2.6 必须真机 + 固件验证

1. Kaanapali SoCCP 固件是否接受非零 `BATT_CHG_CTRL_LIM`？`BATT_CHG_CTRL_LIM_MAX` 是否可读、返回单位/量程？现网 Kaanapali 只验证过 hold=0 路径。
2. 写入非零限流后 `battery/current_now` 是否按预期下降；0 ↔ 非零切换、重插/重载驱动/固件重启后的行为；是否需要 `0 → 目标` 的 resend 技巧。
3. gauge `OPLUS_GAUGE_TEMP` 在 2S 电池上的单位/更新频率/无效值行为；`-400` 是否确实出现；`BATT_TEMP` 与 gauge 温度是否一致。
4. 固件自身是否已按温度降流（stock `oplus_chg_v2` 有完整表，但主线没有 `oplus_chg_v2`；SoCCP 固件内部保护到什么程度需确认），避免与 host 限流叠加造成不可预期行为。
5. 测试时不能用 `emul_temp` 伪造电池高温做破坏性测试；应使用低功率充电 + 观测真实温度，或在实验内核中设保守档位并在有人看护下测试。需验证档位边界滞回、连接器与电池热区同时触发、拔出/重插。
6. 需确认温度变化触发的 `power_supply`/thermal 事件频率不会造成前面提到的日志/事件风暴。

## 3. `phone-charge` 无线 / 反向无线诊断扩展

### 3.1 现状（`patches/0021-phonewave-phone-charge.patch`，`tools/phone-charge`，128 行）

- 快照段：`== kernel`；`== power supplies`（遍历 `/sys/class/power_supply/*`，打印 online/present/status/capacity/charge_type/health/usb_type/voltage_now/voltage_min/voltage_max/current_now/current_max/input_current_limit/voltage_ocv/power_now/temp/cycle_count/charge_behaviour/charge_control_start_threshold/charge_control_end_threshold）；`== wireless transmitter`（`nu1669-wireless` 或 `wireless` 的 `tx_enable/tx_state/tx_stop_reason/tx_idle_timeout/tx_power_now`）；`== charging thermals`（zone type 匹配 `*usb*|*charg*|*batt*|*conn*|*skin*|*board*|*case*`；cooling 匹配 `*battmgr*|*charg*|*bcl*`）；`== charger modules`；`== charger log`（`dmesg` 过滤 `battmgr|pmic.?glink|nu1669|ucsi|charger|PD source|connector` 最近 30 行）。
- 逐秒模式字段：`time cap status I_uA V_uV T_dC usb usb_V_uV usb_I_uA limit_uA wls tx`（battery、usb 电压/电流/限流、active usb_type、`nu1669-wireless` 或 `wireless` 的 online、`tx_state`）。
- 支持 `phone-charge HOST [SECONDS]`、`--local [SECONDS]`、`PHONE_CHARGE_ROOT` 伪造根；`sh -n` 与伪造 sysfs 已验证（`notes/phonewave-offline-check.md:112-121`）。
- 驱动侧可观测点（`nu1669-charger.c`）：
  - 寄存器窗口（`:45-101`）：`REG_MBOX_LEN 0x0000`、`REG_CHIP_ID 0x2100`、`REG_FW_VER 0x2104`、`REG_RPP_TYPE 0x2111`、`REG_TX_POWER_CAP 0x2112`、`REG_INT_FLAG 0x2120`、`REG_VOUT 0x2134`、`REG_IOUT 0x2136`、`REG_TJ 0x213e`；`NU1669_CMD_TX_ENABLE BIT(0)`、`TX_PING BIT(1)`；TX 事件位 `Vrect OVP BIT(1) / TRANSFER 21 / PING 22 / READY 23 / RX_AC 24 / OCP 25 / OVP 26 / LVP 27 / FOD 28 / OTP 29 / CEP_TIMEOUT 30 / EPT 31`，faults 掩码 `BIT(1)|BIT(24..29)`；`TX_SUPPLY_UV 7000000`（7 V）、`TX_READY_US 2s`、`TX_POLL HZ`、`TX_TJ_MAX 75`、`TX_IDLE_TIMEOUT 90`、`TX_IDLE_TIMEOUT_MAX 3600`；`RPP_BPP 0x04`、`RPP_EPP 0x31`。
  - 状态/原因（`:103-133`）：tx state `off/ping/transfer`；stop reason `none/user/idle/receiver/supply/thermal/fault`。
  - sysfs（`:480-568`）：`tx_enable`（RW，写 start/stop；show 为 state!=off）、`tx_state`（RO）、`tx_stop_reason`（RO）、`tx_idle_timeout`（RW，0..3600）、`tx_power_now`（RO，`nu->tx_power = vout * iout`，单位 µW，`VOUT/IOUT` 原始 mV/mA）。
  - RX（`:607-672`）：`nu1669-wireless` 只有 `ONLINE/VOLTAGE_NOW/CURRENT_NOW`；TX 运行期间 `online` 强制为 0；`nu1669_log_link()` 读 SRAM 在 PG 中断时打印 `on a EPP/BPP pad, X.Y W, firmware 0x..`（cap 为半瓦单位）。
  - TX 状态机：`tx_start`（`:289` 起）：拉高 `force_pd_gpio` 切断接收→20 ms→`regulator_set_voltage(tx_supply, 7V)`→使能→500 ms→写 `SP_CTRL0 NO_STANDBY`→校验 chip id→`TX_ENABLE`→等 `READY` 事件（最多 2 s）→清事件；有 FAULT 则 `-EIO`；再发 `TX_ENABLE|TX_PING`。`tx_poll`（`:418` 起）：读 `TJ` ≥ 75 °C 则 stop THERMAL；PINGING 且空闲超时（默认 90 s）stop IDLE；读 VOUT/IOUT 更新 tx_power；重排 1 s。`tx_stop`（`:263`）先发 0 命令、禁 supply、切回接收输入。
- `wls_boost`（`qcom_battmgr.c:3749`/`:5014`）：regulator 5–7 V（50 mV 步进，101 档）、0.5–1.5 A；`wls_boost_allowed()` 在 OTG、USB 源、电池 ≥45 °C、任一电芯 <3.5 V 或读失败时拒绝；运行中每次 poll（5 s）/通知重查；停止时向 consumer 发 `REGULATOR_EVENT_FORCE_DISABLE`/FAIL；固件启动/关机时强制关闭。

### 3.2 扩展设计（保持只读、POSIX `sh`、`--local` 可测）

1. **快照新增 `== wireless receiver`**
   - 对 `nu1669-wireless`（或 stock `wireless`）：输出 `online/present/status/voltage_now/current_now` 与由 V×I 计算的功率（若 `power_now` 不存在）；打印 `type`（如存在）。
   - 从只读 `dmesg` 解析最近的 NU1669 link 信息：`on a (BPP|EPP) pad`、pad 功率、`firmware 0x..`；以及最近 `transmitter off: <reason>`、`transmitter: <state>`。仅日志解析，不新增 I2C/SRAM 读取（`nu1669` 目前不在 sysfs 暴露 RPP_TYPE/FW_VER）。
   - 可选：若 `/sys/class/oplus_chg/wireless` 存在（stock 基线），只读打印 `wireless_type`、`wireless_mode`、`wls_debug_info`（字段多，可只截取/直接输出原行）；不存在则跳过。此段仅用于同一充电板下 stock vs mainline 对比。
2. **`== wireless transmitter` 增强**
   - 保留现有 5 个属性；`tx_power_now` 同时显示原始 µW 与 mW/W（`vout * iout` 的单位为 µW，需在输出注释/字段名标明）；打印 `tx_enable` 与 `tx_state` 对照，说明 TX 期间 `nu1669-wireless online` 预期为 0。
   - 若存在 `wls_boost` regulator：遍历 `$root/sys/class/regulator/regulator.*`，读 `name` 等于 `wls_boost` 的 `state/microvolts/microamps`（存在才打印）；读不到目录/属性时静默跳过。也可在可读时打印 `/sys/kernel/debug/regulator/regulator_summary` 中 `wls_boost` 行（仅只读、可选）。
   - 把 `tx_idle_timeout` 与 stop reason 列在显眼处，便于观察 75 °C/90 s/人为关闭/host 供源中断等保护。
3. **`== charging thermals` 过滤扩展**
   - zone type 过滤增加 `*wls*|*wireless*|*coil*`；冷却设备过滤已有 `*battmgr*|*charg*|*bcl*`（会覆盖 `qcom-battmgr-input`/`qcom-battmgr-charge`/`qcom-battmgr-bat` 类型）。注意当前 NU1669 线圈热敏是 IIO 通道（DT label `wls_therm`，`kaanapali-oneplus-infiniti.dts:1755`），被 `case_temp`（45% board + 55% coil）使用，**不一定存在名为 coil/wls 的 thermal zone**；若无对应 zone 则不必强求，`case-thermal` 已被现有 `*case*` 匹配。
4. **逐秒采样扩展**
   - 建议头部：`time cap status I_uA V_uV T_dC usb usb_V_uV usb_I_uA limit_uA wls wls_V_uV wls_I_uA wls_mW tx tx_mW tx_stop`（字段可再精简，缺失值补 `-`；保持 POSIX `sh` 与既有 `val()`/`active_type()` 逻辑）。
   - `wls` 取 `nu1669-wireless/online` 或 `wireless/online`；新增 `wls_V_uV/wls_I_uA` 来自同 supply 的 `voltage_now/current_now`；`wls_mW` 由电压电流计算（整数运算，除 1000 注意单位：µV×µA = pW? 实际 power_supply 单位是 µV/µA，乘积 µW；可在 sh 用算术 $((v*i/1000000)) 得 µW? 需仔细：µV*µA = pW；除以 1e6 得 µW，除以 1000 得 mW；建议先以计算值注释清楚或直接显示 V/A 原始值，避免 shell 整数溢出。设计上先输出原始 V/I 即可，功率可选）。
   - `tx` 保持 `tx_state`；新增 `tx_stop_reason`、`tx_power_now`（µW 原始值或换算 mW）；`tx_enable` 可选。反向无线测试时一行即可看到 battery 电流/温度下降/上升、`wls online=0`、`tx=ping/transfer`、stop reason。
   - 采样循环里对新增属性统一用 `val()`（读失败返回 `-`），保持 `set -eu` 下不中止。
5. **`== charger log`**
   - 现有 `dmesg` 正则已覆盖 `nu1669`/`battmgr`，可捕获 `on a BPP/EPP pad`、`transmitter off: ...`、`no wireless boost: ...`；可补充 `wls|regulator` 关键字与把最近 30 行仍保持为上限。
6. **帮助与测试**
   - 更新 `--help` 说明无线 RX/TX 新字段；保持 `PHONE_CHARGE_ROOT` 对新增 `/sys/class/regulator`、thermal、power_supply 路径生效（dmesg 仍是本机，需在文档注明）；在伪造根中新增 `nu1669-wireless`、`wls_boost` regulator、`case-thermal` 与 `tx_stop_reason` 等文件，运行 `sh -n`、快照和 1 秒采样，验证缺失字段输出 `-` 且退出码 0。
7. **可选的内核侧只读补充（后续/超出本工具范围）**
   - `nu1669-charger.c` 目前只在 PG 中断打印 `on a BPP/EPP pad, ... firmware ...`；可在 sysfs 暴露只读的 `pad_type`/`fw_version`/`tx_power_cap`（只读 SRAM 窗口），避免 `dmesg` 解析依赖。这属于驱动 ABI 提案，需真机验证且不得引入任何写接口；本任务的 `phone-charge` 扩展不依赖它。

### 3.3 只读与安全边界

- 工具保持严格只读：不得写 `tx_enable`/`tx_idle_timeout`、不得写 regulator、不得写 debugfs、不得碰 `/sys/class/oplus_chg`。反向无线测试仍由用户按 `notes/fastcharge.md` §6.6 单独操作。
- 只读解析缺失文件必须容错（`2>/dev/null || true`），因为脚本使用 `set -eu`。
- 不在脚本中伪造或修正温度/电流；仅采样与展示。
- 反向无线已有限制由驱动保证（75 °C、90 s 空闲、无接收器、供源/OTG/USB 源/低电芯/≥45 °C 拒绝）；工具只展示 `tx_state`/`tx_stop_reason`，不得建议绕过。

### 3.4 必须真机验证

1. `wls_boost` regulator 的 sysfs 名称/属性（`/sys/class/regulator/regulator.*` 的 `name/state/microvolts/microamps` 与 debugfs `regulator_summary` 的实际格式）；不同内核对 regulator 属性和 debugfs 可读性不同。
2. `nu1669` 日志格式与触发时机（BPP/EPP 识别、firmware 版本 0x7d、pad 功率、`transmitter off: <reason>`）；是否每次传输都有这些日志。
3. `tx_power_now` 单位（驱动为 `vout * iout`，mV×mA=µW）以及实测 5–6 W 对应读数。
4. TX 期间 `nu1669-wireless online=0` 的行为（驱动有意为之）；避免采样列被误读为接收失败。
5. 伪根测试与真机 `/sys/class/thermal` 中是否存在 coil/wls zone（实际线圈热敏是 IIO，不是 zone）。
6. stock Android 下 `/sys/class/oplus_chg/wireless/*` 字段名与可读性（可选基线段）。
7. 在 OnePlus 15 真机上对 BPP/EPP 板、AirVOOC 板、反向无线接收设备分别采样，验证新增字段与驱动状态一致，且脚本无写入。

## 4. 开放问题与已知不一致

1. 本机没有 WSL 内核树：`qcom_battmgr.c`/`nu1669-charger.c` 行号与片段来自既有只读审计摘录，落地补丁前需在 `perpetua/v7.3` 原文核对（尤其是 `pd_5v()`、`follow_policy()`、`hold_worker()` 的完整实现）。
2. `devm_thermal_of_cooling_device_register(dev, 0, ...)` 在现有树中的第二参数语义（`np` vs id）需在目标内核核对；两份 cooling device 共用同一 DT 节点的绑定/互斥问题会直接影响 §2 A2。
3. `qcom,charge-current-limits-microamp` 与 `oneplus,input-current-limits-microamp` 的互斥是设计刻意还是历史限制；若要在 §2 中同时保留连接器输入链与电池温度充电链，需要先决定 A1（驱动内策略）还是重构 cooling device 绑定（A2）。
4. Kaanapali 固件对非零 `BATT_CHG_CTRL_LIM`、`BATT_CHG_CTRL_LIM_MAX` 的可读性/可写性未验证；若固件只支持 0（hold），§2 需要改用电源输入限流或 firmware property 其他路径（仍需真机）。
5. stock `vbatt_pdqc_to_5v_thr = <5100>` / `to_9v_thr = <5000>` 与 2S pack 的单位映射未确认；不要照抄到主线 gauge 电压判断。
6. stock 12 V / PPS / UFCS / VOOC 曲线与认证、CP、看门狗全在 `oplus_chg_v2`/ADSP 固件中；本文的 12 V 与电池温度链是主线的保护性基础，不等于实现完整快充。
7. 当前手机处于 stock Android 17 且仅接 USB SDP（`notes/fastcharge.md` §8），没有 PD 12 V/PPS/UFCS/AirVOOC 充电器；本文所有动态行为均未在 mainline 真机复测。

## 5. 参考索引

- mainline `linux-perpetua` `perpetua/v7.3` `drivers/power/supply/qcom_battmgr.c`：`2387-2399`（usb type 映射）、`2425`（host charging）、`3499-3570`（apply charge limit / hold resend 注释）、`3654-3671`（charge cooling set state）、`3683-3760`（charge limit cooling device）、`3749`（wls boost allowed）、`4349`（input limit）、`4382`（input steps）、`4392-4439`（PD 9V 常量/PDO 解析/valid VBUS）、`4455`（pd_5v）、`4466-4529`（pd_9v）、`4532`（cool input）、`4626-4677`（input limit init 与互斥）、`4679-4788`（ramp input）、`4791`（charging worker）、`5014`（wls boost init）、`5424-5432`（DT 输入预算 clamp）。
- `nu1669-charger.c`：`45-101`（寄存器/常量）、`103-133`（state/stop）、`263-286`（tx_stop）、`289-350`（tx_start）、`418-458`（tx_poll/tx_lost/tx_supply_event）、`480-568`（tx sysfs）、`607-672`（RX props/log_link）、`744-840`（probe）。
- mainline DT `arch/arm64/boot/dts/qcom/kaanapali-oneplus-infiniti.dts`：`282-315`（battery/case_temp/thermistors）、`335-401`（pmic_glink、输入预算、wls_boost）、`583-660`（usb-conn 热区）、`1615-1629`（wls_rx）、`1755`（wls_therm IIO label）、`1037-1050`/`2112-2122`（BCL）。
- `power_supply_core.c:1503-1558`（POWER_SUPPLY_PROP_TEMP 自动 tripless thermal zone，`qcom-battmgr-bat`）。
- stock OSS：`oplus-chg-24831.dtsi:770-791`（PD/QC 12V 预算）、`:2466-2560`/`:2864-2934`（无线 boost/策略）、`:1238-1310`/`:1983-2022`（UFCS/PPS 温区）、`oplus_hal_adsp.c:9141`（OPLUS_SET_PDO）、`:13852-13876`（PPS）、`oplus_pmic_glink_id.h:4-148`（属性 ID）。
- phonewave：`patches/0021-phonewave-phone-charge.patch`（tools/phone-charge）、`notes/fastcharge.md` §5/§6、`notes/phonewave-offline-check.md:112-121`。
