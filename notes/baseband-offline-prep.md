# 基带离线准备：0029 复核与 SMS/紧急呼叫/双卡/eSIM 缺口分析

日期：2026-12-28

范围：纯离线研究与验证，不接触真机、不刷机、不 push、不修改共享 `phonewave`/`phonewave-main`
工作树。基线为 WSL `$WORKSPACE/phonewave-main` 的 `infiniti-main` 分支（`8b505d8`，父提交
`a111eae`），以及由同一仓库 `main` 干净克隆的临时副本 `$WORKSPACE/tmp-m60/`。所有编译、
`cargo test`、补丁应用实验均在 `tmp-m60` 中进行，实验后已清理；Termux 侧只写
`notes/baseband-offline-prep.md` 与 `patches/0034-phonewave-dmail-sms-on-ims.patch`。

## 1. 结论摘要

| 项 | 结果 | 关键证据 |
| --- | --- | --- |
| 0029 对当前 `main`（`a111eae`） | ✅ 可干净应用并 `git am` | `git apply --check` rc=0；`git am` 生成 `392bb92`；`infiniti-main` `8b505d8` 已含 0029 |
| 0029 `cargo test` | ✅ 213 passed / 0 failed，`cargo fmt --check` 通过 | `--locked --offline`，隔离 `CARGO_TARGET_DIR` |
| 0034 候选补丁（SMS on IMS） | ✅ 已产出并验证；`main` 与 `main+0029` 均可应用 | 单独 `main`：192 passed；`main+0029+0034`：214 passed / 0 failed；fmt 通过 |
| SMS | 🟡 收/ack 支持 `on_ims`；**发送强制 TLV 0x13=0（不走 IMS）** | `src/sms/wms.rs`；0034 候选补丁改为 IMS 注册时走 IMS |
| 紧急呼叫 | ❌ 无紧急号码识别、无紧急呼叫特判；**PS_ONLY 移除了 CS fallback** | `src/voice.rs`、`network.rs`、`daemon.rs::configure`、DESIGN.md |
| 双卡 | 🟡 仅单卡激活、启动/运行时切换卡槽；无 DSDS/双待、无按消息选卡 | `daemon.rs::open_sim/switch_sim`；0029 明确排除了 DSDS 分支 |
| eSIM/eUICC | ❌ 无 LPA、无 eUICC profile 管理、无 UIM slot/eUICC 状态 | `sim.rs` 只用 UIM 0x2f/0x38 等；`qmi-status slots` 可只读查 eUICC 标志；SIT 直接拒绝 slot 2 |
| 通话音频 profile | ❌ OnePlus 15 仍缺 `voice.toml`/`OnePlus-15-voice.bin`/`VoiceCall.conf`/`audio-pd=adsp` | `services/audio/ucm/ucm2/conf.d/kaanapali/OnePlus-15.conf` 只有 HiFi |
| 配置/QA | ⚠️ `[ims]` 身份与设备 README 不一致；APN 数据库未显式列入镜像包；无 dmail 配置离线测试 | `devices/infiniti/boot/tail/dmail/device.toml` vs `devices/infiniti/README.md`；`image/packages/*` |

## 2. 0029 集成与评审

### 2.1 离线集成验证

- 补丁：`patches/0029-phonewave-dmail-ims-vonr.patch`
  - sha256：`9d1007ebd9f41c44aa2ca072f01800ae858837e559606c5c74d246fffae0d25a`
- 目标：`phonewave-main` 的干净 `main` 克隆（HEAD `a111eae5a`，与 `infiniti-main` 的父提交一致）。
- 验证（`tmp-m60/base`）：

```sh
git apply --check 0029.patch        # rc=0
git am -q 0029.patch                # rc=0，提交 392bb92
cargo test --locked --offline       # 213 passed; 0 failed
cargo fmt --check                   # rc=0
```

- 结论：0029 可在当前主线干净应用，编译、单测与格式检查全部通过；`phonewave-main` 的
  `infiniti-main`（`8b505d8`，含 M52 合并的 9 个候选补丁）已经包含 0029 的改动。

### 2.2 评审发现（按优先级）

1. **P1 — IMS 注册期间强制 data-centric，与 DESIGN 自身描述冲突，可能卡死 VoLTE 注册**
   - 0029 前（当前 `main`）：`daemon.rs::hold_voice_preference` 用 `self.ims != Registration::Off`
     判断，IMS 注册中保持 voice-centric + VoLTE preferred；`configure()` 初始也是
     `DATA_CENTRIC + VOICE_CS_PREFERRED`。
   - 0029 后：`voice_preference_for_ims(ims)` 只在 `Registration::Registered` 时 voice-centric，
     `Off`/`Registering` 一律 `DATA_CENTRIC + VOICE_PS_PREFERRED + SERVICE_DOMAIN_PS_ONLY`。
   - 但 DESIGN.md（0029 改后的 VoLTE 段）仍写着：*"The modem only starts IMS while it is
     voice-centric with VoLTE preferred: data-centric it never asked for the bearer
     (nx809j, 2026-11-02)."* `src/ims.rs:1011` 的注释也还写 "while IMS is registered, and
     while an attempt to register lasts"（实现已不一致，属文档/注释漂移）。
   - 风险：如果 PLK110 的 modem 与 nx809j 一样在 data-centric 下不主动请求 IMS bearer，
     0029 会在启动/重试期间压制 bearer 请求，形成注册停滞。真机可对比两种策略，必要时把
     `voice_preference_for_ims` 改为 `ims != Registration::Off`，或注册中保持 voice-centric。
2. **P1 — PS_ONLY 移除 CS fallback / CS 语音，且 `configure()` 把该设置失败当致命错误**
   - `network::wanted_voice_preference` 固定 `SERVICE_DOMAIN_PS_ONLY`（TLV 0x18=1）；
     `configure()` 中 `set_voice_preference` 出错会返回 `("voice preference", e)`，使 dmail
     启动失败。若 PLK110 modem 拒绝 TLV 0x18，设备会卡在 `failed`。
   - PS-only 会抑制 CS fallback；在 IMS 未注册、VoLTE 被运营商拒绝或 IMS 注册失败时，
     CS 语音、紧急呼叫以及依赖 CS 域的行为可能失败（DESIGN 也说紧急呼叫没有 IMS bearer，
     走 2G/3G）。见 §3.2。
3. **P2 — 动态 WDS IMS profile/多 bearer/235/236 逻辑在 PLK110 上未验证**
   - 0029 改为只读查询 3GPP profile 列表按 APN=`ims` 匹配，235 时回退 APN-only；mux 池
     3、5..12，4 字节 req_id 租约，236 共享同/跨 IP family，20/60/180s 重建。PLK110 的
     modem/运营商行为未知，需要真机日志验证；日志量增大并含 P-CSCF/DNS/APN（无鉴权密钥）。
4. **P2 — IMSA 的 voice/SMS 服务状态只打日志，未暴露/未驱动行为**
   - `ims.rs` 解析 `IMSA_SERVICES_CHANGED`（voice/sms 状态+技术）只写日志，没有 D-Bus 属性，
     也没有用于 SMS-on-IMS 路由判断。0034 候选补丁先用 IMS 注册状态；后续可改为按 IMSA
     SMS 服务状态门控。
5. **P2 — `dmailctl volte on/off` 直接改 QMI NAS 偏好，可能与运行中的 dmail 竞争**
   - `dmailctl` 是不经 daemon 的直接 QMI 工具；dmail 运行时 `hold_voice_preference` 会根据
     indication 重新写偏好，两者可能互相覆盖。仅作 bring-up/停 daemon 时使用。

## 3. dmail DESIGN/源码缺口分析

基线代码：`services/modem/dmail`（`infiniti-main`，含 0029）。PLK110 走 QMI/QRTR 路径
（`device.toml` 无 `[sit]`/`[at]`）；SIT/AT 路径仅作对照。

### 3.1 SMS / VoLTE

- **接收**：`wms::parse_event` 解析 `Transfer Route MT Message`（TLV 0x11）与 `SMS on IMS`
  （TLV 0x16），`wms::ack` 回 `SMS on IMS`（TLV 0x12），接收侧路径基本完整。
- **发送**：`wms::raw_send` 构造 `Raw Send` 时 `.with(0x13, [0])`，即 **SMS on IMS 恒为 false**。
  libqmi `qmi-service-wms.json` 确认 Raw Send TLV 0x13 为 `SMS on IMS`（gboolean）；当前代码在
  IMS 已注册、VoLTE/PS-only 或纯 IMS 网络上仍把短信强制走 GSM/UMTS。
- **0034 候选补丁**已修正此点：IMS 注册时传 `on_ims=true`，未注册时保持 false；`dmailctl`
  的直接发送仍为 false；并新增单测验证 TLV 0x13。
- **遗留**：没有按 IMSA `sms` 服务状态判断（运营商/终端可能 IMS 已注册但 SMS 走 CS）；
  没有发送失败后的回落/重试策略；`raw_send` 没有 IMS 发送的模拟/真机测试。
- 其他 SMS：PDU 编解码、分段、存储、投递报告在 `main` 已有测试覆盖；PLK110 无额外 SMS 配置。

### 3.2 紧急呼叫

- **QMI 拨号**：`voice::dial`（`src/voice.rs`，消息 0x20）只带 TLV 0x01 Calling Number，
  libqmi `qmi-service-voice.json` 的 Dial Call 输入也只有该 TLV（没有紧急呼叫类型 TLV）。
  紧急呼叫识别/路由依赖 modem 与网络侧，或需要额外商专/IMS 能力。
- **dmail 没有紧急号码识别**：未读取 SIM 的 EF_ECC/运营商紧急号码列表，也没有本地紧急号码
  配置；`Voice1.Dial` 只校验字符，不区分普通/紧急号码；`calls-manager` 与 UI 层也没有
  emergency 标记的 D-Bus 接口。
- **最大风险是 0029 的 PS_ONLY + 无 CS fallback**：DESIGN 明确写 "There is no bearer for
  emergency calls; they go over 2G/3G"，但 PS-only service domain 会移除 CS fallback。
  一旦 VoLTE/IMS 不可用，紧急呼叫路径不可靠。另外 `configure()` 若 modem 拒绝 TLV 0x18
  会直接启动失败。
- SIT 对照：`src/sit/calls.rs` 的 Dial 固定 call type 1（voice），状态解析忽略 emergency 字段；
  AT 路径直接 `ATD<number>;`。均无专门紧急呼叫逻辑。

### 3.3 双卡（Dual SIM）

- `config::SIM_SLOTS` 为 `1..=2`；`Modem1.SetSimSlot` 可切 1/2，`daemon.rs::open_sim` 只打开
  选中卡槽的 primary provisioning session（`sim::activate`），若另一卡槽占 secondary 则先
  `deactivate(SESSION_SECONDARY_GW)`；`switch_sim` 清掉数据会话/APN/电话簿/号码后重开。
- `WDS` 客户端绑定 `SUBSCRIPTION_PRIMARY=1`；NAS/WMS/Voice 客户端按默认 subscription 1，
  不支持同时绑定到两张卡；没有双待（DSDS）、没有按消息/联系人选择卡槽、没有数据订阅切换
  （DDS）、没有双卡同时在线状态/信号。
- 0029 明确排除了 Akenari 的 `bixi-dmail-86-dsds`（Phase 1 DSDS，7 文件 1170+ 行）。
- 现状结论：只能“单卡激活 + 切换卡槽”，不是双卡双待；PLK110 双实体卡/一实体+eSIM 组合未验证。
- 只读 QA：`services/modem/qmi-tools/qmi-status slots NODE PORT` 会发 UIM 0x47 并输出物理槽
  `card-state/slot-state/logical-slot`，以及 TLV 0x11 的 `eUICC` 标志（不打印 ICCID）。

### 3.4 eSIM / eUICC

- dmail 的 UIM 只实现 Card Status（0x2f/0x32）、Read/Write/Transparent、Verify PIN、
  Change Provisioning Session（0x38）；**没有** Get Slot Status（0x47），不暴露 eUICC 标志，
  没有 eUICC profile 管理/APDU 通道（ISD-R/ES10x）或 LPA 服务。
- `at_daemon.rs` 只识别/忽略 `+ESIMIND:`/`+ESIMECC:`/`+ESIMAPP:` 等 URC，`AT+ESIMS?` 仅用于
  卡存在判断，不是 LPA。SIT 路径 `SetSimSlot(2)` 直接返回 `NotSupported("the eSIM")`。
- 离线可做：补只读槽位/eUICC 查询与 QA 文档；完整 eSIM 下载/启用 profile 需要 LPA（APDU 或
  QMI eUICC 服务）+ 真机 eUICC 与运营商 profile，当前不可离线完成。

### 3.5 通话音频 / voice profile

- `callaudio` 已在所有镜像的 user preset 启用，依赖声卡存在 `Voice Call` UCM verb；没有该
  verb 时 `callaudio` 等待且不接管通话音频。
- OnePlus 15（infiniti）现状：`services/audio/ucm/ucm2/conf.d/kaanapali/OnePlus-15.conf`
  只有 `HiFi`；`HiFi.conf` 无 Voice Call；`devices/infiniti/audio/` 下只有
  `topology/OnePlus-15.m4`，没有 `voice.toml`；`devices/infiniti/boot/build-boot.sh` 只生成
  `OnePlus-15-tplg.bin`，不调用 `voiceprofile.py`；`phone.conf` 无 `audio-pd=adsp`。
- `devices/infiniti/README.md` 也明确说明 `OnePlus-15-voice.bin`、`VoiceCall.conf`、
  `audio-pd=adsp` 未包含，缺 stock ACDB；`notes/audio.md` 有草稿（含 `hw,13` 策略 PCM、
  `Voice Call UCM Switch`、Speaker/听筒候选）。
- `FEATURES.md` 的 infiniti 行仍写 Call audio partial（2026-12-13 board kernel），与当前
  tail 不含 Voice Call profile 的事实不一致；需要真机/ACDB 后再对齐。
- 离线不能伪造 `voice.bin`；仅能在拿到 stock ACDB 后用 `services/audio/voicegen` 生成，并补
  `VoiceCall.conf` / `SectionUseCase."Voice Call"` / `audio-pd=adsp`。

### 3.6 网络设置、APN 与 `[ims]` 配置

- **D-Bus 设置缺口**：`Modem1` 有 `SimSlot`/`SetSimSlot`/`UnlockPin`/`SetRadioPower`/
  `RestartRadio`/`Restart` 与只读 `Technology`/`Ims`/`LastReject` 等，但**没有** VoLTE 开关、
  RAT/网络类型（2G/3G/4G/5G）设置、APN 设置或紧急呼叫标记；`Data1` 只有数据开关/重连。
  `dmailctl` 提供 `volte on|off`（直接 QMI）、`radio cycle`、`data up APN` 等 bring-up 命令，
  但非 D-Bus/UI 设置路径。
- **APN**：`config.rs` 支持 `/etc/dmail/apn.toml`，否则读
  `/usr/share/mobile-broadband-provider-info/serviceproviders.xml`，再否则用 modem 默认 profile。
  当前 `image/packages/base` 与 `image/packages/phonewave` 都没有显式列出
  `mobile-broadband-provider-info`，infiniti tail 也没有 `apn.toml`。需要确认镜像实际是否由其他
  包带入该数据库；若没有，PLK110 的数据 APN 完全依赖 modem 默认 profile，国内运营商可能不匹配。
- **`[ims]` 身份不一致**：
  - `devices/infiniti/boot/tail/dmail/device.toml` 的 `[ims]` 写的是 PLK110、
    `build = "CP2A.260605.016"`、`release = "17"`、`sdk = "37"`，注释说明 CPH2747/Android 16
    需用 `/etc/dmail/device.toml` 覆盖。
  - 但 `devices/infiniti/device.toml` 与 `devices/infiniti/README.md` 写的是 CPH2747（项目
    24863）、stock boot `CPH2747_16.0.3.503(EX01)`。
  - tail 没有随带 `/etc/dmail/device.toml`；若真机 stock 属性是 CPH2747/Android 16，IMS 握手
    会发送错误的 manufacturer/model/build/release/sdk，可能影响 IMS 注册/兼容性。上线前必须
    以真机 stock `getprop` 值确认并修正一处。
- **feature-map / modem tail**：`devices/infiniti/boot/tail/dmail/feature-map`、
  `systemd/system/oplus-feature-map.service`、`dmail.service.d/10-feature-map.conf` 与
  `phone.conf modem=dmail` 均在；服务在 dmail 之前运行并从 `oplusreserve1` 写
  `/sys/devices/platform/project-info/feature_map`。静态上自洽，但 IMEI/feature_map 实际写入
  仍只能真机验证。

## 4. QA / UI 工具与配置盘点

| 工具/配置 | 现状与缺口 |
| --- | --- |
| `dmailctl`（`src/bin/dmailctl.rs`） | `services`、`status`（含两张卡状态、IMEI valid/missing、voice preference）、`number`、`unlock`、`sms routes/listen/send`、`data up`、`watch`、`radio cycle`、`volte on|off`、`location [raw]`、`xtra [FILE]`。缺口：无 SIM slot/eUICC 信息、无 IMS SMS 状态、无网络 RAT/APN 设置、`sms send` 固定 CS（候选 0034 未改 bring-up 工具）；daemon 运行时勿与 UI 并发改偏好 |
| `services/modem/qmi-tools` | `qmi-status uim|dms|slots|nas`、`qmi-ids`、`qmi-nas-reject`、`qmi-online`、`qmi-provision`、`qmi-verify-pin`。`qmi-status slots` 可只读查看物理槽/逻辑槽/eUICC 标志，适合 eSIM/双卡初查 |
| D-Bus `org.dmail.*` | `Modem1`、`Data1`、`Messages1`、`Voice1`、`Contacts1`、`Location1`；无 VoLTE/网络模式/紧急呼叫/eSIM 接口；`Ims` 只有 off/registering/registered |
| `services/modem/calls-manager` | 来电铃声/振动/通知/锁屏接听，跟 `Voice1.Calls`；不处理紧急号码或通话音频路由 |
| `services/audio/callaudio` | 跟 `Voice1.Calls` 切 `Voice Call` UCM verb、音量、静音、免提；OnePlus 15 无该 verb 时不会生效 |
| `tools/phone-denial-settings` / `phone-denial-shell` | 从外部 denial-apps/gpui 当前源码构建并覆盖手机上的 Settings/Denial shell；本工作区没有 denial-apps 源码，Settings 的移动网络/APN/VoLTE/SIM/eSIM 页面无法离线审计 |
| `tools/phone-shot` / `phone-notifications` / `phone-backup` 等 | 真机/SSH 诊断工具，需要设备；不用于离线基带验证 |
| `tools/phone-slot-check` / `phone-slot-switch` | **A/B 启动分区**工具，不是 SIM 卡槽；勿与 `Modem1.SimSlot` 混淆 |
| `image/tests/*` | 仅 `phonewave-system-programs`、`phonewave-tail`、`stock-firmware-lp`、`phonewave-usb-gadget`、`phonewave-wls`、`phonewave-hotspot`；**无 dmail/device.toml/基带配置测试**。`phonewave-tail` 只验证 `phone.conf`/tail 链接 |
| `devices/infiniti/boot/tail/dmail/device.toml` | `[data]` Kaanapali IPA（embedded/1/rx2/tx24/QMAPv5/MTU1492）+ `[ims]`；无 `apn.toml`；`[ims]` 身份待与真机核对 |
| `image/packages/*` | `dmail` 依赖 `qrtr rmtfs tqftpserv curl`；未显式列 `mobile-broadband-provider-info`；`callaudio`/`calls-manager` 在 `phonewave` 包列表，user preset 已启用 |
| `FEATURES.md` / `REMINDERS.md` | infiniti 的 Mobile data/SMS/Calls/Call audio/VoLTE/GNSS 仍标 "partial，等 linux-perpetua #144 与 modem PR"（2026-12-13），与当前 M52/0029 tail 状态需在真机后更新 |

## 5. 0034 补丁候选与后续离线任务

### 5.1 已产出：`patches/0034-phonewave-dmail-sms-on-ims.patch`

- 文件：`patches/0034-phonewave-dmail-sms-on-ims.patch`
  - sha256：`4359cccba2a1bfd0de333c4acc027c0e9ee67627c8d81d6b646436b13005de9b`
  - 4 文件，48 insertions(+), 12 deletions(-)；基于 `phonewave-main` `main`（`a111eae`），在
    `main` 与 `main+0029` 上 `git apply --check` 均 rc=0。
- 内容：
  - `src/sms/wms.rs`：抽出 `raw_send_request(pdu, on_ims)`，Raw Send TLV 0x13 改为
    `[on_ims as u8]`；`raw_send` 增加 `on_ims` 参数；新增单测
    `raw_send_marks_sms_on_ims`。
  - `src/daemon.rs`：`Life` 处理 `Command::Send` 时按 `self.ims == Registration::Registered`
    传入 `on_ims`，经 `send`/`send_parts` 传到 `wms::raw_send`。
  - `src/bin/dmailctl.rs`：直接发送仍传 `false`（bring-up 工具保持 CS 路径）。
  - `DESIGN.md`：SMS 段补记 IMS 注册时 Raw Send 标记 SMS on IMS（TLV 0x13）。
- 验证：
  - `main` 干净克隆 + 0034：`cargo test --locked --offline` 192 passed / 0 failed，
    `cargo fmt --check` 通过。
  - `main+0029+0034`：`cargo test --locked --offline` 214 passed / 0 failed，
    `cargo fmt --check` 通过。
- 风险/限制：真机上需确认运营商/PLK110 modem 在 IMS 注册时接受 TLV 0x13=1 并能通过 IMS
  发出短信；若某些运营商 IMS 注册但不支持 SMS over IMS（IMSA 服务状态非 full），应改为由
  0029 解析的 IMSA `sms` 服务状态门控，或失败时回退 CS（需避免重复发送）。

### 5.2 后续离线任务（建议按优先级）

1. **0034 后续/P1 — IMS 注册中 voice-centric 策略**：对照 `main` 旧行为与 0029，评估把
   `voice_preference_for_ims` 的 `Registering` 状态改回 voice-centric（`ims != Off`），或让
   PLK110 真机日志决定；同时修正 DESIGN 自相矛盾与 `ims.rs:1011` 过时注释。
2. **0034 后续/P1 — 紧急呼叫与 PS_ONLY**：离线实现 SIM EF_ECC（USIM DF_TELECOM/ADF 下
   0x6FB7）读取与紧急号码匹配单元测试；拨紧急号码时临时把 service domain 设为 CS+PS 或
   CS preferred（或至少在 IMS 未注册/失败时不用 PS_ONLY），紧急呼叫结束后恢复；评估
   `Voice1.Dial` 是否需要显式 emergency 标志（QMI Dial 本身无该 TLV）。需谨慎真机验证。
3. **0034 后续/P1 — `configure()` 语音偏好失败容错**：把 `voice preference` 写入失败从致命
   启动失败降级为日志+继续（或按 modem 能力回退 CS_PS/CS preferred），避免 modem 拒绝
   TLV 0x18 导致整机无基带。
4. **0034 后续/P2 — 配置/QA**：
   - 核对并统一 `[ims]` 身份（PLK110 vs CPH2747/Android 16/17），确保与目标机 stock
     `ro.product.manufacturer/model`、`ro.build.id`、release/SDK 一致；必要时随 tail 提供
     `/etc/dmail/device.toml`。
   - 确认镜像是否安装 `mobile-broadband-provider-info`；否则加入包列表或为国内运营商提供
     `/etc/dmail/apn.toml`（数据 APN 不再只靠 modem 默认 profile）。
   - 新增离线测试（如 `image/tests/dmail-device` 或在 `phonewave-tail` 扩展）：校验每个
     `devices/*/boot/tail/dmail/device.toml` 可解析、`[data]`/`[sit]`/`[at]` 与 `[ims]` 字段
     非空/合法、`phone.conf modem=dmail` 时 tail 有 `dmail/device.toml`；校验 PLK110 IPA
     端点与 `[ims]` 非空。
5. **0034 后续/P2 — IMSA 服务状态上总线/日志门控**：0029 的 `parse_services_changed`
   目前只记日志；可把 voice/sms 状态（full/limited/none）纳入 `Modem1` 诊断属性或日志摘要，
   并用于 SMS-on-IMS 门控与紧急呼叫后备判断。
6. **双卡 DSDS（离线大项）**：从 Akenari011 仓库获取并评估 `bixi-dmail-86-dsds`（Phase 1
   DSDS），与 0029 合并；补齐 NAS/WMS/Voice/WDS 多 subscription 绑定、双卡状态/信号、按卡槽
   选择与 DDS 切换；需要双 SIM 真机验证。当前工作区无该分支克隆，需先只读获取并做
   `git apply --check`/`cargo test`。
7. **eSIM/eUICC（离线可先做只读）**：在 `dmail` 增加 UIM Get Slot Status（0x47）只读解析
   （eUICC 标志、logical slot、slot state）和 `dmailctl`/QA 输出；LPA（ISD-R APDU/ES10x、
   profile 下载/启用/删除）需要 eUICC 硬件与运营商 profile，暂不可离线完成。
8. **通话音频（依赖外部数据）**：拿到 OnePlus 15 stock ACDB 后，用 `voicegen` 生成
   `OnePlus-15-voice.bin`；补 `devices/infiniti/audio/voice.toml`、UCM `VoiceCall.conf`、
   `conf.d` 的 `SectionUseCase."Voice Call"`、`build-boot.sh` 的 voiceprofile 构建与
   `phone.conf audio-pd=adsp`；在此之前不要给 HiFi 加依赖 voice profile 的 cswitch。
9. **UI/API（依赖 denial-apps）**：Settings/Phone 在外部仓库；必要时增加 D-Bus 设置项
   （VoLTE 开关、网络模式偏好、SIM 槽/eSIM 状态、紧急呼叫标记）；在此之前 UI 只能通过现有
   `Modem1`/`Data1`/`Messages1`/`Voice1` 读写。

## 6. 必须真机/外部条件的未知项

- PLK110 modem 对 0029 各项的实际反应：启动时 PS_ONLY/PS preferred 是否被接受，
  data-centric 下是否请求 IMS bearer（注册停滞与否），5G SA/NSA 是否不再回落，VoLTE/VoNR
  注册与通话，WDS IMS profile 匹配、235/236、多 bearer、20/60/180s 重建，异常/重启恢复。
- 紧急呼叫：PS_ONLY 下紧急呼叫是否可用、是否需要 CS+PS/CS preferred；不要在未准备的情况下
  随意拨打真实紧急号码，需按运营商测试号码/受控条件验证。
- SMS：VoLTE/IMS 注册时 TLV 0x13=1 的发送结果（0034 候选）、IMSA `sms` 服务状态、CS 回落
  行为、接收/投递报告；PLK110 国内运营商组合。
- 双卡：两张实体 SIM 或实体+eSIM 的逻辑槽/主副卡/DDS/切换行为、NAS/WMS/Voice 绑定；
  `qmi-status slots` 的 eUICC 标志在真机的表现。
- eSIM：是否有 eUICC、运营商 profile 下发/LPA 服务端、APDU 通道与 ISD-R 访问权限。
- 通话音频：stock ACDB/voice profile、听筒（顶部 TFA9865 还是 WCD939x EAR）、麦克风/回声
  消除、`Voice Call Volume`/免提切换；`Notes/audio.md` 的草稿仍需真机核对。
- 配置：实机 stock `getprop` 与 `[ims]` 是否一致；镜像中 `mobile-broadband-provider-info`
  是否实际存在、默认 APN 是否匹配；`oplusreserve1` feature_map/IMEI 写入、rmtfs/tqftpserv
  服务与 modem PAS 认证；`audio-pd=adsp` 对 ADSP 的影响。
- `FEATURES.md`/`notes/baseband.md` 中历史 "works on board kernel" 与当前主线 tail 的差异
  需要在真机回归后更新。

## 7. 复现命令与清理

在 WSL（`$WORKSPACE` 为工作区根目录）只读共享树、临时副本中执行：

```sh
mkdir -p $WORKSPACE/tmp-m60/patches && cd $WORKSPACE/tmp-m60
# 将项目工作树的 patches/0029-*.patch、patches/0034-*.patch 复制到 tmp-m60/patches/
git clone -q --no-hardlinks --branch main $WORKSPACE/phonewave-main base
# 0029 验证
git -C base apply --check ../patches/0029-phonewave-dmail-ims-vonr.patch
git -C base am -q ../patches/0029-phonewave-dmail-ims-vonr.patch
(cd base/services/modem/dmail && CARGO_TARGET_DIR=$PWD/../../target cargo test --locked --offline && cargo fmt --check)
# 0034 单独 main 验证
git clone -q --no-hardlinks --branch main $WORKSPACE/phonewave-main smsims
git -C smsims apply ../patches/0034-phonewave-dmail-sms-on-ims.patch
(cd smsims/services/modem/dmail && CARGO_TARGET_DIR=$PWD/../../target2 cargo test --locked --offline && cargo fmt --check)
# 0034 叠加 0029 验证（在 base 上再 apply 0034）
git -C base apply ../patches/0034-phonewave-dmail-sms-on-ims.patch
(cd base/services/modem/dmail && CARGO_TARGET_DIR=$PWD/../../target3 cargo test --locked --offline && cargo fmt --check)
# 清理
rm -rf $WORKSPACE/tmp-m60
```

共享 `$WORKSPACE/phonewave-main`、`$WORKSPACE/phonewave` 未修改（`git status` 干净）；未执行任何
设备命令、刷机、push 或 modem/persist 分区操作。
