# 充电与相机离线准备（charging-camera-offline-prep）

最后更新：2026-12-29（修正旧文件名/行号引用与已解决的 LSC 待办）

范围：OnePlus 15（PLK110 / infiniti，SM8850 / kaanapali）充电协议与相机
EEPROM/LSC/braun 标定的**纯离线准备**。未连接设备、未刷写、未 push、未修改
内核/phonewave/分区；所有 stock 数值只作为行为证据，不直接作为写入值。

## 0. 输入与验证边界

- 既有只读审计（本文直接引用其结论与行号，不重复全部原始日志）：
  - 充电：[`fastcharge.md`](fastcharge.md)（Part 2 原 `charging-design.md`、Part 3 原 `wireless-charge-tool.md`）、
    [`hardware.md`](hardware.md)
    Part 2（充电/电池/无线/BCL/热管理）与 [`../HARDWARE_ADAPTATION.md`](../HARDWARE_ADAPTATION.md)。
  - 相机：[`hardware.md`](hardware.md) Part 5（原 `camera-lsc.md`）与 Part 2 §3/Part 3。
  - 补丁：`patches/0019-phonewave-braun-infiniti-camera-profiles.patch`、
    `patches/0021-phonewave-phone-charge.patch`、
    `patches/0026-phonewave-reverse-wireless.patch`。
- 本次本地补充复核（Termux 内可访问的树）：
  - `Project/kernel_common-6.12.81-android16-6/drivers/power/supply/qcom_battmgr.c`
    中 `grep -n "OPLUS\|oplus"` 无匹配；该树也没有 `nu1669`/`ufcs`/`oplus` 充电驱动。
    结论：Android common kernel 的通用 `qcom_battmgr` 不包含 OnePlus 15 的 Oplus
    pmic-glink/充电路径，相关支持全部位于 `linux-perpetua` 分支与 phonewave。
  - `notes/v74.md` Part 1（原 `notes/v74-migration.md:88-91`，该文件现为 3 行重定向）：`perpetua/v7.4` 已包含 `qcom_battmgr` 的 USB
    uevent storm delay、GLINK client 退出时失败请求，以及 Kaanapali 无线充电 boost
    提交；后续充电补丁应以 v7.4 树核对行号后再落地。
- 资产访问限制：任务列出的备份镜像（`dtbo_a/b.img`、`vendor_boot_a/b.img`、
  `persist.img`、`boot_a/b.img`）对应 `device-backup/backup/` 下的资产；本轮离线
  环境无法读取该共享存储目录，未能在本轮重新做字节级 dump。本文的 DTBO/persist
  事实来自 `fastcharge.md`、`hardware.md` Part 5（原 `camera-lsc.md`）对同一批镜像的既有只读
  审计记录；本轮没有重新从镜像提取或修改任何数据。`patches/0035` 的解析器验证使用
  合成 EEPROM 夹具（合成字节，无设备标定值）。
- 本环境没有 WSL `phonewave-main`/`linux-perpetua-v74` 检出；0035 补丁只新增文件，
  已在临时 git 仓库验证 `git am` 后可直接应用。

## 1. 结论摘要

- **充电硬件/固件能力完整，缺口全部在主机协议层**：stock DT/DTBO 与运行时平台设备
  存在 `oplus,adsp-voocphy`（SuperVOOC/VOOC 5.0，`vooc_project = 14`，120 W）、
  `oplus,adsp_ufcs`、`oplus,adsp_pps`、`oplus,wired`（PD/QC 12 V 36 W、3 A ICL 预算）
  与 `oplus,chg_wls`（AirVOOC/AirSVOOC 50 W）等节点；用户实测 stock/crDroid 可
  SuperVOOC 握手 88 W 且正常充电，证明硬件与 SoCCP 固件路径在 Android 下工作。
  mainline 目前只实现 PD 固定 9 V/2 A、5 V DCP、Qi BPP/EPP、反向无线、旁路/限充、
  连接器过温限流与 OTG boost。
- **可离线落地的充电工作**：PD 12 V 请求路径的目标电压通用化（DT opt-in，默认关闭）、
  电池温度→限流的驱动内守护（A1，不新建 cooling device）、`phone-charge` 无线/热区
  诊断扩展，以及 PPS/UFCS/SuperVOOC/AirVOOC 的属性与状态机资料整理。**所有高功率
  协议本身（PPS/UFCS/SuperVOOC/AirVOOC、PD/QC 12 V 3 A、QC）仍必须真机+充电器+
  固件闭环验证，不在离线补丁中启用任何未经实测的电压/电流写值。**
- **相机侧离线可证明 LSC 结构，不能离线确定颜色语义**：四颗 EEPROM 的 10-bit LSC
  块（`0xd0` 起，13×17×4 通道，5 字节/节点，高 2 位 **MSB-first**，每 3 行后 1 字节
  `0xff` 页填充）与 13×17 u16 增益样表（tele/ultrawide/front `0x600`，main A/B/C
  三组）几何与 braun 的 17×13=221 节点一致；但 4 通道↔RGGB、行列方向、u16 表是
  通道还是光照分组、stock 实际消费哪张表均无法离线确定，因此**不生成设备专属
  `braun/<id>.toml` 标定值**。
- **离线可交付**：本笔记 + `patches/0035-phonewave-phone-camcal.patch`（只读 EEPROM
  LSC/13×17 网格解码与校验工具 `tools/phone-camcal` + 合成测试
  `image/tests/phonewave-camcal`；不输出 braun 标定，避免在映射未确认前产生猜测数据）。

## 2. 充电：离线证据盘点

### 2.1 硬件/固件/stock DT 证据（来自既有只读审计）

| 协议/能力 | stock DT/固件/模块证据 | mainline（当前 v7.4 基线；行号对照 v7.3 审计）状态 |
| --- | --- | --- |
| SuperVOOC / SVOOC 120 W | `soc:oplus,adsp-voocphy`（VOOC 5.0，`oplus,vooc_project = 14`）、`oplus,vooc`、`oplus,wired`；`vooc_power_max_w = 120`、`curr_max` 11 A、`general_strategy_data` 38 °C 以下 11 A；`oplus_chg_v2.ko`（4.8 MB） | ❌ 仅按普通墙充 2 A；无 ADSP voocphy 驱动、曲线/温控/认证；`sc8547_svooc.c` 不适用（本机无 SC8547） |
| UFCS | `soc:oplus,ufcs_charge` + `virtual_platufcs` + `adsp_ufcs`；`target_vbus_mv = 11000`，Oplus 10.9 A / 第三方 5.4 A；`ufcs_class.ko` | ❌ 无 ADSP UFCS 驱动、无 `ufcs_class`/主机状态机 |
| USB PD PPS | `soc:oplus,pps_charge` + `virtual_pps` + `adsp_pps`；`target_vbus_mv = 11000`，5 A，温区策略与 CP；`usb_type` 可为 `PD_PPS` | ❌ 只解析固定 9 V PDO；无 APDO 解析、无 `SET_PPS_VOLT/CURR`/看门狗/认证 |
| PD / QC 12 V（36 W） | `oplus,wired`：`oplus,pdqc12v-support`、`pd-iclmax-ma = 3000`、`qc-iclmax-ma = 3000`，`input-power-mw` PD=18000 / PD12V=36000 / QC12V=36000 | ❌ 仅固定 9 V PD/2 A（`oneplus,pd-9v-input-limit-microamp = 2000000`）与 5 V DCP |
| QC / HVDCP | 固件上报 type `0x80..0x82`（HVDCP/3/3.5）；`OPLUS_SET_QC` 属性存在 | 🟡 `qcom_battmgr_oplus_usb_type()` 映射为 DCP；无 QC 请求 |
| Qi BPP/EPP | NU1669（I2C `24-0036`，fw `0x7d`，customer 4）；驱动/DT 匹配 | ✅ `nu1669-charger` 只读状态 + `qcom_battmgr` 无线输入；FEATURES 真机记录 |
| AirVOOC / AirSVOOC 50 W | `soc:oplus,chg_wls`：`wls_power_mw = 50000`、`fastchg_curr_max_ma = 5000`、match-q/FOD/温区、NU1669 CP | ❌ 只做普通 Qi 接收；不快充、不下发 FOD/match-q/CP |
| 反向无线 10 W | `wls_boost` 7 V/1.5 A；`OPLUS_DC_BOOST_EN/VOLTAGE/CURRENT`（114/117/120） | ✅ `qcom_battmgr` `wls-boost` + NU1669 TX sysfs；`patches/0026` 提供安全开关 |
| 旁路 / 75-80% 限充 | 固件 SDAM 保存但 OnePlus 15 不保留宿主阈值 | ✅ 主机侧 `charge_behaviour`/`charge_control_*_threshold`；PR #102/FEATURES |
| 连接器过温 / BCL | 双 NTC、PMIH0108/PMH0101 BCL | ✅ `qcom-battmgr-input` 4 档（50/60/70 °C 热区）；🟡 BCL `=m`、2 级 vs stock 3 级 |
| 电池温度→充电电流 | stock `cgcl`/`general_strategy_data`/PPS/UFCS/WLS 温区表 | ❌ 主线只有连接器温度限流，无电池温度→`BATT_CHG_CTRL_LIM` 桥接 |
| 固件/配置 | `qcom,wireless-fw-name = "cps4061.bin"`、`magcvr_mkh100a`、NU1669 `oplus,fw_data` | ⚠️ 主线不加载 `oplus,fw_data`，无 CPS4061/magcvr 驱动；当前 fw `0x7d` 正常识别 |

分层要点（`fastcharge.md` §2.3）：stock 快充是 **AP 主机策略（`oplus_chg_v2`）+ SoCCP
固件协议引擎**。pmic-glink 私有属性 owner `0x0300/0x0301`，属性 ID：
VOOC/SuperVOOC 10/11/21/23/74/75/92/93/121；PPS 27–37/43/44；UFCS 49–58/61；
无线 boost 114/117/120。mainline `qcom_battmgr` 只处理 OTG、插件/APSD、PD 源、
CID 与 0x73 空操作通知，不处理 VOOC/PPS/UFCS 通知，也不读取 `OPLUS_GET_PD_SVOOC`
（见 `fastcharge.md:82-89`）。

### 2.2 mainline 对照与设计边界

- 主线的 `qcom_battmgr_oplus_pd_9v()` 是唯一有线提压路径：先 `set_input_limit(500 mA)`，
  再发 `OPLUS_SET_PDO = 9000`，等待 `VBUS >= 7.5 V`，失败回 5 V；`pd_9v_limit_ma()`
  只读 `BATTMGR_OPLUS_READ_BUFFER` 的 7 个 source PDO，匹配固定 9 V（type 0），
  不解析 PPS APDO（type 3）（`fastcharge.md` Part 2，原 `charging-design.md:23-38`）。
- 输入预算由板级 DT 约束：OnePlus 15 `wall-input-limit` 与 `pd-9v-input-limit`
  均为 2 A；stock 的 3 A/36 W 依赖 `oplus_chg_v2` 的认证/曲线/温控闭环。
- 连接器热链占用了 `pmic-glink` 节点上的 `qcom-battmgr-input` cooling device
  （`oneplus,input-current-limits-microamp = <1500000 900000 500000 0>`），
  `qcom_battmgr_input_limit_init()` 与 `qcom,charge-current-limits-microamp`
  （`qcom-battmgr-charge`）存在互斥（`-EINVAL`）且共用同一 DT 节点会歧义；
  `weighted-thermal-sensor` 按 zone 名引用 `qcom-battmgr-bat` 曾造成锁顺序死锁
  （`fastcharge.md` Part 2，原 `charging-design.md:100-142`）。
- 电池温度来源为 gauge buffer `OPLUS_GAUGE_TEMP`（0.1 °C，`-400` 无效）或固件
  `BATT_TEMP`；`power_supply_core` 自动为 `qcom-battmgr-bat` 注册 tripless thermal
  zone。`case_temp`/`skin_temp`/`board_temp` 不是电池温度，不能替代。

### 2.3 具体离线方案（按可实施性）

#### A. 可离线完成且不改变当前充电行为

1. **PD 固定 12 V 请求路径（默认关闭，DT opt-in）** — 详见 `fastcharge.md` Part 2 §1（原 `charging-design.md`）：
   - 将 `qcom_battmgr_oplus_pd_9v_limit_ma()` 重构为
     `qcom_battmgr_oplus_pd_limit_ma(battmgr, target_mv)`：复用一次 source PDO
     读取，按固定 PDO 的电压字段匹配目标电压；PPS APDO（type 3）不当作固定 12 V；
     读失败/offer 不足返回保守回退值。
   - 将 `qcom_battmgr_oplus_pd_9v()` 重构为按目标电压的 `pd_raise(target_mv,
     min_uv)`；在 `struct qcom_battmgr_oplus` 记录最后一次请求的 PDO 电压
     （`pd_mv`），修正 12 V 下“`voltage_now >= 7.5 V` 即已升压”和 `pd_5v()` 回退
     判定的歧义；实现 5 V→9 V→12 V 两段式/可回退链，失败回 9 V 或 5 V。
   - `ramp_input()` 在 12 V 合约下使用按目标合约计算的 `min_uv`（具体裕量需真机
     确认），保留 50 ms 逐级升流与 VBUS sag 回退；连接器冷却、
     `input_suspended`、charge hold/限充阈值、温度无效/过高任一成立时强制回 5 V。
   - DT 新增可选属性 `oneplus,pd-12v-input-limit-microamp`（在
     `qcom,pmic-glink.yaml` 与 `kaanapali-oneplus-infiniti.dts` 中默认不提供/禁用）；
     未提供即完全不进入 12 V。在温控闭环与真机验证前，OnePlus 15 即使启用也不得
     超过现有 2 A 预算，stock 的 3 A/36 W **不得离线启用**。
   - 需要真机确认：SoCCP 固件是否接受 `OPLUS_SET_PDO 12000`、12 V 判定门限/塌陷
     阈值、2S pack 电压与 stock `vbatt_pdqc_to_5v/9v_thr` 单位对应、12 V 温升与 BCL。
2. **电池温度→充电电流守护（A1：驱动内策略）** — 详见 `fastcharge.md` Part 2 §2.3（原 `charging-design.md`）：
   - 在 `qcom_battmgr` 内用已缓存 gauge 温度（或 `BATT_TEMP`），按可选板级 DT 表
     `oplus,batt-temp-charge-limits`（温度升序、电流非增、带滞回）算 `thermal_ua`，
     在 `qcom_battmgr_apply_charge_limit()` 与固件 `BATT_CHG_CTRL_LIM_MAX`、冷却
     state、host 限流/hold **取 min** 后写 `BATT_CHG_CTRL_LIM`。温度无效（`-400`
     或读失败）必须 fail-closed：不提高限流，未获得有效温度前不进入 12 V/快充。
   - 不注册新 cooling device，避开 `qcom-battmgr-input` 的互斥与同一 DT 节点
     歧义；温度读取用缓存值、不做锁内 pmic-glink 往返。重插/固件 PDR 后通过现有
     `hold_work`/poll 重发。
   - A2（标准 thermal framework：带 trips 的 battery zone + `qcom-battmgr-charge`）
     需先解决 tripless zone、cooling device 独立绑定和 lock order 三个阻塞项，
     列为后续工作。
3. **用户态只读诊断扩展**（`phonewave/tools/phone-charge`，在 `0021` 基础上）：
   - 按 `fastcharge.md` Part 2 §3.2（原 `charging-design.md`） 增加 `== wireless receiver`（V/I/功率、dmesg
     BPP/EPP/firmware 行）、`wls_boost` regulator 状态、`tx_stop_reason`/dB、
     thermal 过滤 `*wls*|*wireless*|*coil*`、逐秒采样 `wls_V/I`、`tx_mW`、
     日志关键字 `wls|regulator`；保持只读、POSIX `sh`、`PHONE_CHARGE_ROOT` 可测。
   - 反向无线开关已有 `patches/0026`（`tools/phone-wls` + 守卫 + 测试），无需重复；
     真机测试计划见 `fastcharge.md` §6 与 `fastcharge.md` Part 3 §5（原 `wireless-charge-tool.md`）。
   - 可选新增：把电池温度档位/连接器冷却状态也加入快照，便于真机验证 A1。
4. **协议资料与可观测性预置（不写属性）**：
   - 在文档/注释/日志中固化 PPS/UFCS/SuperVOOC/AirVOOC 的属性 ID、通知 ID、
     目标电压/电流的 stock 证据与安全门禁（`fastcharge.md` §2/§4 与 Part 2（原 `charging-design.md`））；
   - `qcom_battmgr_oplus_usb_type()` 对 `0x80..0x82` 目前按 DCP；可在不改变请求
     行为前提下记录原始固件 type/`OPLUS_USB_SUBTYPE`，为 QC/UFCS 调试建立基线；
     不要发 `OPLUS_SET_QC`/`SET_UFCS_*`/`SET_PPS_*`/`VOOCPHY_ENABLE`。
   - 可离线写单元测试/解析函数（PDO 遍历、温度分档滞回、fail-closed）和伪 sysfs
     测试；必须与真机测试计划配套。

#### B. 必须真机 + 固件/充电器配合（当前不做盲改）

优先级从低风险到高风险（与 `fastcharge.md` §7 一致）：

1. **PPS 主机支持**：解析 PPS APDO、`SET_PPS_VOLT/CURR`（29/30）、`GET_PPS_STATUS`
   与 3 s 看门狗/100 ms 变更间隔、VBUS collapse 回退 5 V；需要 PPS 充电器。
   认证/CP（`PPS_CHECK_AUTHENTICATE`、`PPS_MOS_CTRL`、`PPS_CP_MODE_INIT`）可先
   只做无认证第三方 PPS，逐步验证 5 V/1 A 起步。
2. **UFCS**：需 `oplus_adsp_ufcs` 主机状态机、属性 49–58/通知 0x70–0x77、阻抗/温控；
   需要 UFCS 充电器与固件版本确认；不得直接跳 11 V/10.9 A。
3. **SuperVOOC / SVOOC 120 W**：需 `adsp-voocphy` 使能/`AP_FASTCHG_ALLOW`/`cool_down`/
   `match_temp`/曲线/认证/复位路径，且 120 W 失败模式（BTB/电池过温、假适配器、
   VBUS 塌陷）必须逐项覆盖；OnePlus 15 无 SC8547，不能复用 `sc8547_svooc.c`。
4. **AirVOOC / AirSVOOC 50 W**：需原厂磁吸/AirVOOC 板、NU1669 CP、`match-q`/FOD
   与温控；先做只读诊断，再评估 CP 使能。
5. **PD/QC 12 V（3 A/36 W）与 QC/HVDCP**：需 12 V PD/QC 充电器实测，先验证
   `OPLUS_SET_PDO 12000` 与 3 A ICL/温控，不启用 3 A 预算。QC 需固件 type 映射与
   `OPLUS_SET_QC` 实测。
6. **电池温度链路/固件行为**：验证 Kaanapali SoCCP 固件是否接受非零
   `BATT_CHG_CTRL_LIM`、`BATT_CHG_CTRL_LIM_MAX` 可读性与量程、gauge 温度更新/
   无效值、与固件自身 OTP 的叠加；这是 A1 与所有快充的前置安全条件。
7. **NU1669 固件/CPS4061/magcvr**：确认芯片是否需主机下发 `oplus,fw_data`（当前
   fw `0x7d` 可识别）、CPS4061 角色、磁吸 `magcvr_mkh100a`；不涉及当前 Qi/反向无线
   基本路径。

### 2.4 安全门禁（离线补丁必须遵守）

- 不向 `input_current_limit`/`OPLUS_USB_INPUT_CURRENT_LIMIT` 写入超过板级 DT 的值；
  不放宽 `qcom-battmgr-input` 连接器冷却、BCL、电池/连接器 NTC、固件 OCP/OVP/OTP/FOD。
- 不写任意 ADSP/pmic-glink 高压/大电流值（11 V、10.9 A、5 A、12 V/3 A）或 NU1669
  I2C 寄存器/SDAM；任何策略只能是“额外收紧”，并保留失败回退到 5 V/停止充电。
- 高功率测试只用原装/认证充电器与线缆，用 `phone-charge` 持续采样温度/VBUS/限流；
  出现异常发热/鼓包/FOD 告警立即停止。

## 3. 相机：EEPROM/LSC 结构与 braun 建议

### 3.1 离线已确定的结构（来自 `hardware.md` Part 5，原 `camera-lsc.md`，sanitized）

- 文件尺寸/镜像（四颗）：main 32 767 B、tele 32 767 B、ultrawide 16 383 B、
  front 8 447 B；`rear_camera_eeprom_data.bin` 等四个镜像与主文件 SHA-256 相同。
- 模组头 `0x00–0xcf`：版本/VCM/Lens 字段与 QR/模组字符串（私有，不解析/不公开）。
- **10-bit LSC 块 `0xd0–0x524`**（四颗同偏移）：
  - 13 行 × 17 列 × 4 通道，共 221 节点；每节点 5 B = 4 个低 8 位 + 1 打包高 2 位；
  - 高 2 位按 **MSB-first**：
    `value[c] = node[c] | (((node[4] >> (6 - 2*c)) & 3) << 8)`（`c = 0..3`）；
  - 行宽 `17×5 = 85 B`；每 3 行后 1 字节 `0xff` 页填充，位于
    `0x1cf, 0x2cf, 0x3cf, 0x4cf`（行首 `0xd0, 0x125, 0x17a, 0x1d0, ... 0x4d0`）；
  - `0x525` 为 `0xff`；`0x526–0x527` 为 `01 XX` trailer（XX 含义未解）；
  - 全部节点 0–1023，水平镜像对称（平均镜像误差约满量程 0.2–2%），垂直中心
    （第 7 行）与光轴中心达 1023；四通道均值差仅约 1–3%（近似灰度）。
- **次级 13×17 u16 网格（Q8.8 增益样表假设）**：
  - tele/ultrawide/front：`0x600` 为 3×u16 头（10/9, 17, 13），
    `0x606` 与 `0x7c0` 各 442 B 网格，trailer `0x97a`（`01 XX`）；
  - main：元数据 `0x530–0x541`（u16: 10,2,17,13,4,8,6,2）；pair A `0x550/0x70a`
    （trailer `0x8c4`），pair B `0x940/0xafa`（trailer `0xcb4`），pair C 头
    `0x2fb0` + 网格 `0x2fb6/0x3170`（trailer `0x332a`）；
  - 数值中心约 256（≈1.0）、边缘/角更高，与 10-bit LSC 强负相关
    （Pearson r ≈ −0.78…−0.92）；main pair A/B 近似重复，pair C 差约 6%；tele/
    ultrawide 两阵列差异较大（约 13%/24%），front/main 接近。
- **其他已知块**：8×6 u16 小网格（header `04 00 08 00 06 00`）；6×8 float32
  网格（ultrawide 为大端）；main 的 98 B 块；主摄 QSC `0x2210–0x2e0f`（0xc00 B，
  对应 DT `qsc@2210`，由主线 `imx906.c` nvmem 读取）；其余 AWB/AF/PD/MTF/模组块
  未解析。
- **braun 现状**：`services/camera/braun` 固定 shading 17 列×13 行=221 节点；
  `patches/0019` 已补 `imx906`/`imx709`/`s5kjn5` sensor profile 与三颗后摄 role：
  - IMX906/IMX709：`gain = 16384 / (16384 - code)`，1x–16x；
  - S5KJN5：`gain = code / 32`（0x20 起），AE `max_gain = 16`；
  - `black = 64`、`white = 1000` 仍为 braun 默认，待真机标定；
  - 当前没有 `[focus]`/`[[locus]]`/`[[ccm]]`/`[[shading]]` 设备值；无标定文件时
    braun 用灰世界白平衡、无 LSC、原始颜色。`/etc/braun/<id>.toml` 可按设备覆盖
    tail 文件；每机私有标定应只写本机 `/etc/braun/`，不进公开仓库。

### 3.2 离线可证明 vs 硬件/实测依赖

| 项 | 离线可证明 | 需真机/受控光源 |
| --- | --- | --- |
| LSC 10-bit 偏移/打包/填充/范围 | ✅ 已由四镜 EEPROM 验证（`hardware.md` Part 5，原 `camera-lsc.md`） | — |
| 13×17 u16 网格偏移/大小/范围 | ✅ 结构已解析 | 语义：通道 vs 光照 vs 重复？main C 含义？ |
| 4 通道 ↔ RGGB 对应 | ❌ 数据近灰度且对称，无法判断 | 受控光/颜色滤片或 stock 输出对照 |
| 行/列方向（翻转/转置） | ❌ 数据左右对称，方向不可区分 | 实测/stock 输出对照 |
| stock 消费 10-bit 还是 u16 表 | ❌ vendor HAL 不在本仓库 | 抓 stock 行为/对照算法 |
| 多个光照分组/CT 映射 | ❌ 未找到 CT 标签 | 实测多色温 / HAL 解析 |
| 10-bit/u16 转换到 braun shading | 公式与归一化可写离线工具 | 需确认 braun 字段单位/格式与实拍效果 |
| `[focus] travel/start` | 字段存在 `*_camera_info.bin`/`af_code.json`，可离线提取候选 | 方向、范围、夹取需真机 AF 扫频 |
| `[[ccm]]`/`[[locus]]`/`zoom` | DNG ColorMatrix1/2 存在但不可直接当 CCM | 灰卡/ColorChecker ≥2 光源实测与 FOV 校验 |
| QSC 主摄 | ✅ DT/驱动/EEPROM 偏移一致，已由内核处理 | — |

### 3.3 具体 braun/标定修复建议

1. **保留 `patches/0019` 的 sensor profile/role，不加入猜测的设备标定值**：
   - `imx906`/`imx709`/`s5kjn5` profile 与三颗后摄 role 保持现状；前摄 role 是否
     需要由 braun 的 DT `orientation = <0>` 自动判定，在真机 `braunctl list` 确认后
     再决定是否补 `devices/infiniti/boot/tail/braun/imx709.toml`。
   - `black`/`white`、`max_gain`、曝光/对焦/颜色等待真机实拍调整。
2. **新增离线只读解析器 `patches/0035-phonewave-phone-camcal.patch`**：
   - `tools/phone-camcal --file EEPROM --role main|tele|ultrawide|front [--json FILE]`，
     或 `--local ROLE`（`PHONE_CAMCAL_ROOT` 覆盖根），或 `HOST ROLE`（经 SSH 只读
     `/mnt/vendor/persist/camera/eeprom_infiniti<role>_eeprom.bin`）。
   - 按 MSB-first 解码 10-bit LSC、校验每 3 行 `0xff` 填充与 trailer、输出通道均值/
     中心/镜像误差/行均值，按角色解码 13×17 u16 网格（header/endianness 自动核对、
     min/max/中心/边缘比/双阵列差）；默认输出仅统计（不转储私有标定值），
     `--json` 才把解码网格写到用户指定本地文件。
   - 明确打印“不生成 braun shading”的警告；测试
     `image/tests/phonewave-camcal` 用合成 EEPROM 覆盖四颗 role、MSB-first 高位
     解码、填充/trailer、JSON、截断/缺失文件、`--local` 与 SSH 参数，离线验证通过
     （`phone-camcal: all checks pass`）。
   - 用途：真机上先确认实际 EEPROM 与笔记结构一致，再用 `--json` 在本地做后续
     转换；不涉及写分区/设备。
3. **后续标定生成（需真机，不在本补丁）**：
   - **shading**：确认通道映射/方向/使用表与 CT 分组后，离线转换可由 `--json` 输出
     生成 braun `[[shading]]`（`ct` + `red/green/blue` 各 221 个增益）。若用 10-bit
     原始 LSC：以中心/最大值为基准取校正增益（如 `centre_value / value`，中心归一化
     为 1.0，或按 braun 要求归一化）；若用 u16 Q8.8 网格：`value/256` 后归一化。
     **必须先确认 braun 字段期望的数值类型/归一化与映射**，再写入本机
     `/etc/braun/<id>.toml`；不同光照温度可提供多组 `ct`。
   - **focus**：从 `Rear_camera_info.bin` 的 `Macro/Inf/Middle Position` 与
     `rear_*_af_code.json` 的 DAC 字段提取候选 `[focus] travel/start`，在本机生成
     `/etc/braun/<id>.toml`，用 AF 扫频确认方向/夹取后使用；不提交这些逐机数值。
   - **CCM/locus**：用灰卡/ColorChecker 在至少两个光源（如 2800 K、6500 K）实测；
     `/odm/etc/camera/dng/ColorMatrix1/2` 是相机→XYZ D50 矩阵，不能直接当 braun
     CCM；`config/infiniti*` 的 `SUPER_NIGHT_CCM` 只是占位。`[[locus]]` 同样需实测
     灰点 R/G、B/G。
   - **zoom**：按 `*_camera_info.bin` 的 EFL/视场候选计算并真机取景校验。
4. **文档清理（已解决）**：`notes/hardware.md:633` 的示例已改为 MSB-first `>> (6 - 2*i)`，
   与 §3.2 / Part 5（原 `camera-lsc.md`）的 MSB-first、页填充描述一致（`camera-lsc.md` §5
   原记录该 finding；M98 已核对并确认不再存在旧 LSB-first 表述）。

## 4. 离线可验证 vs 硬件依赖总表

| 工作项 | 离线可完成（本轮/下一步） | 必须真机/充电器/受控光源 |
| --- | --- | --- |
| PD 12 V 请求路径通用化 | 代码重构、binding、DT opt-in、PDO 解析/回退逻辑、伪数据测试 | SoCCP 固件是否接受 12000；12 V 判定/塌陷阈值；温升/BCL |
| 电池温度→限流 A1 | 驱动内策略、DT 温区表、fail-closed/滞回逻辑与测试 | 非零 `BATT_CHG_CTRL_LIM`/`MAX`；gauge 温度；固件保护叠加 |
| PPS / UFCS / SuperVOOC / AirVOOC | 属性/通知清单、状态机草图、诊断工具与安全门禁 | 对应充电器/充电板、ADSP 固件握手、认证/CP/FOD、温控闭环 |
| PD/QC 12 V 3 A、QC HVDCP | 类型映射/日志设计 | 12 V/QC 充电器、3 A 预算与回退、认证 |
| `phone-charge`/`phone-wls` 诊断 | 补丁/伪 sysfs 测试（0021/0026 及 §2.3 扩展） | mainline 真机采样（PD/PPS/UFCS/VOOC/无线） |
| 相机 LSC 格式与解析 | ✅ MSB-first 解码器/校验/合成测试（0035）；结构审计 | 受控光验证通道/方向/表/CT 映射与实拍效果 |
| braun shading/focus/ccm/locus/zoom | 候选提取公式、转换器（映射确认后） | 每机 `/etc/braun/<id>.toml` 生成与真机 AF/色彩/取景验证 |
| 相机 0019 sensor profile/role | ✅ 已应用补丁；格式/增益公式离线核对 | 真机预览/拍照、黑/白电平与 max_gain 调参 |

## 5. 本轮交付物与验证

- `notes/charging-camera-offline-prep.md`（本文件）：充电/相机离线证据、方案与
  offline-vs-hardware 分界。
- `patches/0035-phonewave-phone-camcal.patch`（新增两个文件，不改现有 phonewave 文件）：
  - `tools/phone-camcal`（271 行）：只读 EEPROM LSC/13×17 u16 网格解码、校验与
    可选 JSON 导出；`--file`/`--local`/SSH 模式；不生成 braun 标定。
  - `image/tests/phonewave-camcal`（161 行）：合成 EEPROM 夹具测试；覆盖 `--help`/
    参数错误、MSB-first 高 2 位、0xff 页填充、trailer、四颗 role 网格与 header、
    `--json` 精确值、截断/缺失文件、`--local`、SSH 参数与远程路径。
- 离线验证（本 Termux 树，不接触设备）：
  - `sh -n tools/phone-camcal`、`sh -n image/tests/phonewave-camcal` 通过；
  - 在临时 git 仓库 `git am patches/0035-phonewave-phone-camcal.patch` 成功；
  - 应用后运行 `sh image/tests/phonewave-camcal` → `phone-camcal: all checks pass`。
  - 充电侧本轮未改内核/DT/phonewave（既有 `0021`/`0026` 与 `fastcharge.md`/
    `fastcharge.md` Part 2（原 `charging-design.md`）的设计保持有效；未做整机内核构建）。

## 6. 开放问题与后续

1. 真机/备份镜像重新可取时，用 `dtbo_a.img`/`vendor_boot_a.img` 复核 stock 充电节点
   与 `oplus,chg_wls`/`adsp_*` 属性，并用 `persist.img` 实跑 `phone-camcal --file`
   验证四颗 EEPROM 的真实 header/offset/trailer（当前仅基于既有审计镜像记录）。
2. 相机需先做受控光或 stock 对照确定：通道↔RGGB、行列方向、10-bit vs u16 表选择、
   u16 两阵列/主摄 pair C 语义、CT 分组；确认后基于 `phone-camcal --json` 生成本机
   `/etc/braun/<id>.toml`（不提交逐机标定）。
3. 充电优先顺序：PPS 主机支持 → UFCS → SuperVOOC → AirVOOC；在任何快充/12 V
   启用前，先完成电池温度 A1 与真机温控/固件验证；`patches/0035` 不涉及充电写入。
4. `hardware.md:633` 旧 LSB-first 示例已修正（见 §3 第 4 条）；`fastcharge.md`/`HARDWARE_ADAPTATION.md`
   如有新真机结果需同步；`patches/README.md` 需登记 `0035`（本任务范围外，交由
   coordinator/后续共享文件更新）。

## 7. 参考索引

- 充电笔记：`notes/fastcharge.md`（§1 结论、§2 协议证据、§3 覆盖矩阵、§4 缺口、
  §6 真机计划、§7 路线、§8 开放问题）；`notes/fastcharge.md` Part 2（原 `charging-design.md`：§1 PD12V、
  §2 电池温度链、§3 phone-charge 扩展）；`notes/fastcharge.md` Part 3（原 `wireless-charge-tool.md`）；
  `notes/hardware.md` Part 2 §3.3–3.4/§5.3；`notes/v74.md` Part 1（原 `v74-migration.md:88-91`）。
- stock OSS/DT 引用（既有审计）：`oplus-chg-24831.dtsi`（17–21、728–758、770–791、
  965–1011、1238–1310、1983–2022、2466–2736、2864–2934、3632–3663）、
  `oplus_hal_adsp.c`（9141、13852–13876）、`oplus_pmic_glink_id.h:4-148`；
  mainline `kaanapali-oneplus-infiniti.dts`（282–315、335–401、583–660、1037–1050、
  1615–1629、1755、2112–2122）、`qcom_battmgr.c` 与 `nu1669-charger.c` 行号见
  `fastcharge.md` §9 与 Part 2 §5（原 `charging-design.md` §5）。
- 相机：`notes/hardware.md` Part 5（原 `camera-lsc.md`：§1 EEPROM 布局、§2 10-bit LSC、§3 u16 网格、
  §5 对 `hardware.md` 的纠正、§6 开放问题）；`notes/hardware.md` Part 2 §3/
  Part 3（persist 清单、QSC、ODM DNG、braun profile/role 现状）；
  `patches/0019`、`patches/0035`；`services/camera/braun` 的 `profile.rs`/`camera.rs`
  固定 17×13 节点与 `/etc/braun/<id>.toml` 覆盖路径。
- 本地复核：`Project/kernel_common-6.12.81-android16-6/drivers/power/supply/`
  （generic `qcom_battmgr.c` 无 Oplus 代码，无 `nu1669`/`ufcs`/`oplus` 充电驱动）。
