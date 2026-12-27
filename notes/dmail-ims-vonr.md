# dmail IMS/VoNR 移植（Akenari011 → phonewave）：0029 候选补丁

日期：2026-12-27

范围：纯离线移植与验证，不推送、不改共享 phonewave 树、不接触真机。基线为 WSL
`$WORKSPACE/phonewave` 本地 `main` HEAD
`eb8a16e45bdb31b9ed2b04bc607d8cf63891a3ee`（`infiniti: include VPU firmware in boot tail`），
所有实验在 `$WORKSPACE/tmp-m50/` 的临时克隆与副本中进行；共享工作树
（13 项未提交 WIP）仅作只读 `git apply --check` 兼容性检查。

产物：
- `patches/0029-phonewave-dmail-ims-vonr.patch`
  - sha256：`228304082eaab789e1f34f0b4a5467487f093910e3eb3f2c2c3712b23f4fab2e`
  - 2901 行 / 116046 字节；单提交格式，修改 6 个文件，`2219 insertions(+), 160 deletions(-)`
  - 改动路径仅限 `services/modem/dmail/{DESIGN.md,src/bin/dmailctl.rs,src/daemon.rs,src/data.rs,src/ims.rs,src/network.rs}`
- 来源：`https://gh-proxy.com/https://github.com/Akenari011/phonewave.git`（临时克隆，未改远端）。

## 1. 结论摘要

| 项 | 结果 |
| --- | --- |
| 目标分支获取 | ✅ 通过 gh-proxy 克隆，抓取 `bixi-dmail-{66,68,71,73,74,75,77,83,84,85,86-dsds,87-dsds}` |
| 补丁在干净 `eb8a16e` 上 `git apply --check` | ✅ rc=0（副本 `verify-base`） |
| 补丁在干净 `eb8a16e` 上 `git am` | ✅ rc=0，生成提交 `643eb71`；应用后 `services/modem/dmail` 与临时移植树逐字节一致 |
| 共享 WIP 工作树 `git apply --check` | ✅ rc=0（WIP 未触及 dmail 文件） |
| `cargo test`（WSL，cargo/rustc 1.99.1） | ✅ 199 passed / 0 failed（lib 199；两个 bin 与 doc 各 0 tests） |
| `cargo fmt --check` | ✅ 通过（对 `ims.rs` 运行 rustfmt 后重跑） |
| bixi 专属路径/引用 | ✅ 补丁正文 0 处（已移除原注释中的设备名提及） |
| 真机验证 | ⏳ 未执行，见 §6 清单 |

## 2. 来源提交与取舍

Akenari011 的分支基于上游 `452024e`（2026-12-17），我们的 `eb8a16e`（2026-12-24）在其后包含上游
`31f0e0a`（QMAPv4/v5）、`90e1c00`（锁屏消息库）、`39c3d3b`/`5bc8843`（GNSS）等提交。目标文件的重叠只有
`ims.rs`/`data.rs`/`dmailctl.rs` 的 QMAPv4 参数，以及 `daemon.rs` 的其余上下文；`daemon.rs`/`network.rs`
的语音偏好 API 仍为旧的两元组版本（尚未包含 Akenari 的 `1ba36b0` 网络/NSA 报告重构）。

### 2.1 已纳入（最终压缩为一个候选提交）

| 原始提交 | 所在分支/位置 | 内容 | 移植处理 |
| --- | --- | --- | --- |
| `0384237` | bixi-dmail-66 及之后（作为祖先） | `configure()` 改用 `VOICE_PS_PREFERRED` | 干净应用 |
| `fce621c` | bixi-dmail-66 及之后 | `hold_voice_preference()` 保留 `VOICE_PS_PREFERRED` | 干净应用（后续被 `a848fbf` 重构） |
| `5cc1f3f` | bixi-dmail-68 | NAS `SERVICE_DOMAIN_PS_ONLY`（TLV 0x18=1）、`VoicePreference`、dmailctl/DESIGN | 手动适配到旧 `network.rs`/`daemon.rs`（见 §3） |
| `3e76986` | bixi-dmail-71 | IMSA 0x0020 状态查询、0x0023 TLV 0x11 注册/回退 TLV 0x01、0x0024 语音/SMS 服务订阅、DCM 日志 | 干净应用 |
| `b8b5eb6` | bixi-dmail-72 | IPv6 拒绝原因/req_id/DCM/IMSA TLV 形状日志，`tlv_shapes()` | 纳入（`9abf71d` 依赖其辅助函数；任务列表未单列） |
| `9abf71d` | bixi-dmail-73 | HELLO_REPLY 1.5s 超时后发送 properties 回退、DCM 0x23 摘要 | 干净应用 |
| `b5534a7` | bixi-dmail-74 | 按 req_id（4 字节 token）多并发 IMS bearer，独立 mux/WDS 客户端 | 干净应用 |
| `cddfbcf` | bixi-dmail-75 | WDS internal 235 时改用显式 APN 重试一次 | 干净应用 |
| `fd73f2a` | bixi-dmail-77 | 复用仍活跃的重复 IMS 激活（token+完整 TLV 相同，忽略 txn） | 干净应用 |
| `ba70e74` | bixi-dmail-83 | WDS internal 236 共享活跃 bearer、引用计数租约、多租约失活广播 | 干净应用 |
| `a848fbf` | bixi-dmail-84 | IMS 注册中保持 `DATA_CENTRIC`、2s 去抖、alias 复用修复、WDA/P-CSCF 日志 | 与 `5cc1f3f` 合并手动适配（见 §3） |
| `c5f4bc4` | bixi-dmail-85 | 动态 WDS 3GPP IMS profile 发现（APN=`ims`），无匹配/235 回退 APN-only | 干净应用 |
| `c7e4870` | bixi-dmail-87-dsds | 注册/bearer 丢失后 20/60/180s 重建 IMS 会话、跨 IP family 236 共享 | 仅 `run()` 中 `Ims::open(..., qmap)` 一处冲突，已保留 qmap |

### 2.2 部分纳入 / 排除（含原因）

| 提交/分支 | 处理 | 原因 |
| --- | --- | --- |
| `1ba36b0`（bixi-dmail-66 头）`dmail: report serving radios and NSA availability separately` | **部分纳入**：仅移植语音偏好辅助子集（`wanted_voice_preference`、`usage_name`、`voice_domain_name`、`parse_voice_preference`、`voice_preference_request` 等，供 `5cc1f3f` 使用）；其 radio/NSA 报告（`radio_names`、`Nr5g`、`Shown`、`shown_network`、system-info 订阅、dmailctl `network_line` 改动）未纳入 | 属于独立的 Radio/NSA 诊断功能，非本次 IMS/VoNR 任务必需；保留可降低与上游当前 `network.rs` 的冲突面 |
| `23d61cf`（`0384237` 父提交，bixi-dmail-66 祖先）`decode non-UTF-8 PLMN names + NR5G signal TLV 0x17` | 排除 | 与 IMS/VoNR 无关的网络名/信号解析；`0384237`/`fce621c` 在其上仍可干净应用，不需要它 |
| `08ed627`（bixi-dmail-86-dsds）`Phase 1 DSDS` | 排除 | 双卡 DSDS 大幅改动（daemon/bus/sim/sms/voice 等 7 文件 1170+ 行）；`c7e4870` 仅改 `ims.rs`，不依赖它，已验证可独立应用 |
| 远端 `bixi-dmail-88/89/90`、`bixi-dmail-fix`、`upstream-dmail-ims-5gsa` | 排除 | 不在任务指定分支范围；`upstream-dmail-ims-5gsa`（`3823ce0`）是另一条基于更新上游的后续分支，未纳入，避免范围扩大 |

## 3. 冲突与适配

1. **QMAPv4/v5 兼容**：`eb8a16e` 的 `ims::run`/`Ims::open`/`Link::create`、`data::set_format`、`dmailctl data_up`
   带 `Qmap` 参数。`a848fbf` 的 `data.rs` 日志改动保留了 `match qmap` 的聚合选择与 `set_format(..., qmap, ...)`
   签名，仅把 `wda.call` 的返回用于解析 `DataFormat` 并记录 `WDA data format negotiated`；`c7e4870` 与
   `run()` 的唯一冲突按保留 `qmap` 解决。`ims.rs` 的 `Qmap` 导入/`Link::create(parent, qmap)`/`rmnet_flags(qmap)`
   保持原样。
2. **`network.rs` / `daemon.rs` 旧 API 适配**：未拉取 `1ba36b0` 的整份 network 重构，因此在原 `network.rs`
   上新增 `VOICE_CS_ONLY`/`VOICE_PS_ONLY`、`SERVICE_DOMAIN_*`、`VoicePreference`、`wanted_voice_preference`
   （参数语义为 IMS 是否已注册：仅注册后 voice-centric；未注册/注册中 data-centric）、`usage_name`/
   `voice_domain_name`/`service_domain_name`/`voice_preference_text`、`parse_voice_preference`（读取
   TLV 0x18 service domain）、`voice_preference_request`（service domain 未设时默认 PS_ONLY）、
   `set_voice_preference(&VoicePreference)`；并补上对应单元测试。
3. **`daemon.rs`**：`configure()` 用 `wanted_voice_preference(false)` 并记录偏好日志；`Life` 增加
   `voice_pref_sent: Option<(Instant, network::VoicePreference)>`；新增 `VOICE_PREF_DEBOUNCE`、
   `voice_preference_for_ims()`、`should_send_voice_preference()`；`hold_voice_preference()` 改为 `&mut self`，
   在 IMS 注册中保持 data-centric、仅在 `Registration::Registered` 时 voice-centric，并做 2s 去抖；未引入
   `1ba36b0` 的 `shown` 字段与 radio/NSA 测试。补充两项单元测试。
4. **`dmailctl.rs`**：`status` 与 `volte on/off` 改用 `VoicePreference` 文本输出（含 service domain），
   保留原 `shown_technology`/`network_line` 输出不变。
5. **`DESIGN.md`**：Boot 第 4 步与 VoLTE 章节更新为 PS preferred + PS-only service domain、
   DATA_CENTRIC while registering、WDS profile 发现/APN 回退、多 bearer/别名租约、236 共享与 20/60/180s 重建
   行为；代码注释中删去设备名日期标注，保持通用。
6. **格式**：原系列 `ims.rs` 未完全 rustfmt；对 `ims.rs` 运行 `cargo fmt` 后 `cargo fmt --check` 通过。
7. **未改动**：未修改共享 phonewave/repo，未改 `patches/README.md`（超出本任务允许改动的两个文件范围），
   未 push，未触碰真机。

## 4. 行为变更与风险

- **PS_ONLY service domain（TLV 0x18=1）**：每次 `SetSystemSelectionPreference` 都会带 PS only，抑制
  5G SA/NSA 回落到 LTE；代价是**移除 CS fallback/CS 语音能力**。在无 VoLTE/IMS 或 IMS 注册失败时，
  CS 语音、紧急呼叫及依赖 CS 域的网络行为可能失败；若某些 modem 拒绝 TLV 0x18，`configure()` 会把
  `voice preference` 当作错误返回并影响启动。真机必须优先验证开机与呼入/呼出/紧急呼叫路径。
- **IMS 注册中保持 DATA_CENTRIC**：`a848fbf` 基于 bixi 观察将 `Registering` 也设为 data-centric 以阻止
  SA→LTE 回落；旧版 DESIGN 曾记录部分 modem 只有 voice-centric 才会请求 IMS bearer。若 PLK110 的
  modem 在 data-centric 下不请求 bearer，注册可能停滞；需对比验证（必要时把 `voice_preference_for_ims`
  条件改回 `ims != Off`）。
- **动态 WDS IMS profile 发现**：不再硬编码 profile 2；查询 Profile List/Settings（只读）按 APN `ims`
  匹配，找不到或遇到 internal 235 时退到 APN-only。若特定 modem 的 Profile List 响应结构不符预期，
  会退化为 APN-only；可能影响要求 profile TLV 的 modem。日志会打印各 3GPP profile 与最终 mode。
- **多 bearer / mux 池**：mux 池为 3、5..12（避开 data mux 1 与 link-local mux 4），最多 9 个并发；
  按 4 字节 req_id 管理租约。236 共享优先同 IP family，两个 family 均失败后跨 family 兜底；租约释放/
  bearer 掉线会向所有 lease 发送 down indication。若 modem 的 req_id 语义或 236 行为不同，可能出现
  误复用/共享或 bearer 生命周期异常，需用多通话/多 PDN 场景验证。
- **重复激活复用**：要求 4 字节 token、完整请求 TLV 相同（忽略 txn）且 WDS 查询到的地址与启动时一致
  且非 unspecified；否则重新建 bearer。验证 modem 是否在重复激活时改变 TLV。
- **2s 偏好去抖**：同值写入 2s 内被抑制；若 modem 在 2s 内连续载入 carrier profile 并反复改偏好，
  最坏延迟 2s 才纠正。
- **IMS 重建退避**：注册丢失且无 bearer 时按 20→60→180s（封顶）重建，重建前 settle 2s；恢复注册会
  重置退避。可能比旧版 60s 固定重试更频繁或更慢，需观察对 modem/网络注册信令的影响。
- **日志**：新增 IMSA/DCM/WDS/WDA/bearer P-CSCF/DNS/req_id/APN 输出，便于真机排查，但日志量明显增加，
  且包含网络地址（P-CSCF/DNS）与 APN；不包含鉴权密钥。
- **未纳入项**：PLMN 非 UTF-8 名称与 NR5G 信号 TLV、serving radios/NSA 状态日志、DSDS 均不在补丁内；
  真机若观察到 5G 回落，只能依靠本补丁已有的 IMSA/DCM/WDS 日志判断。

## 5. 编译与测试证据

WSL：`cargo 1.99.1` / `rustc 1.99.1`（`/root/.cargo/bin`）；
临时克隆 `$WORKSPACE/tmp-m50/akenari-phonewave`，移植分支基于 `eb8a16e`：

```sh
# 首次 cargo test 会从配置的 ustc 镜像拉取缺失 crate，之后编译成功
cargo test                 # lib: 199 passed; 0 failed; bin 0 tests x2; doc 0 tests
cargo fmt --check          # rc=0
```

应用性验证（干净基线副本 `verify-base` 由
`git clone --no-hardlinks --branch main $WORKSPACE/phonewave` 得到，HEAD `eb8a16e`）：

```sh
git -C verify-base apply --check 0029-phonewave-dmail-ims-vonr.patch   # rc=0
git -C verify-am3 am --quiet 0029-phonewave-dmail-ims-vonr.patch       # rc=0, 提交 643eb71
diff -rq --exclude=.git --exclude=target verify-am3/services/modem/dmail <port 树>/services/modem/dmail  # 无差异
git -C wip-check apply --check 0029-phonewave-dmail-ims-vonr.patch     # rc=0（共享树 WIP 副本）
```

`cargo test` 结果确认新增测试均通过：`network` 语音偏好 2 项、`daemon` 语音偏好/去抖 2 项、`data`
WDA 格式 1 项、`ims` 新增 17 项（IMSA/WDS/租约/236/重建等，`ims` 合计 22 项；全套 199 项）。

## 6. 真机验证清单

构建/部署前确认：先将 0029 应用到 phonewave（或用 `git am`），重打包含 dmail 的包/镜像；不做自动应用。

1. **启动与偏好**：开机后 `dmailctl status`（或对应命令）显示 `voice preference: ... PS preferred,
   service domain: PS only`；`configure()` 未报 `voice preference` 错误。测试 `dmailctl volte on/off`
   后偏好文本与 modem 返回值正确切换（均为 PS-only）。
2. **5G SA/NSA 稳定性**：驻留 5G SA 网络数分钟，观察是否保持 NR5G（对比旧版是否有 SA→LTE 回落）；
   查看 `dmail: VoLTE: IMSA initial/reg ind/svc ind` 与 `Modem1.Ims` 状态。
3. **IMS bearer 建立**：查看日志 `WDS 3GPP profiles: ...`、`IMS bearer up (... mode=profile(N)|apn ... mux=...
   req_id=... handle=...)`、`IMS bearer ... settings: pcscf4... dns4...`；确认 rmnet_ims0 与地址正常，
   IPv6/IPv4 拒绝路径日志符合网络情况。
4. **235/236/重复激活路径**：若设备触发 WDS internal 235，确认记录 `retrying with APN` 且 bearer 仍建立；
   触发 236 时确认 `sharing live call ... leases=` 且不停止现有 handle；重复 Activate 确认 `reused`；
   Deactivate 一个 req_id 时确认租约计数递减、最后一个租约才停 bearer，bearer 掉线时所有 lease 收到 down。
5. **多 bearer**：若 modem 请求多个 req_id，确认分配不同 mux（3/5..12）且互不覆盖；数据业务 rmnet_data0
   与 link-local mux 4 不受影响。
6. **HELLO 回退**：抓 UDP/日志确认无 HELLO_REPLY 时 1.5s 后发送 properties 并打印
   `no HELLO_REPLY in 1.5s, sending properties fallback`；有 HELLO_REPLY 时仅发送一次。
7. **注册/bearer 丢失重建**：飞行模式/信号丢失/停用网络触发注册丢失且 bearer 清空，确认按
   20s→60s→180s 记录 `reopening IMS session`；恢复注册/新 bearer 时计时取消；PS refused 场景确认不误触发。
8. **语音/SMS/紧急呼叫**：VoLTE MO/MT、SMS MO/MT、IMS 关闭时的 CS 呼叫（评估 PS_ONLY 风险）、
   无 IMS 时的紧急呼叫测试（谨慎）；验证 `hold_voice_preference` 在 modem 改偏好后能恢复且 2s 去抖
   不会造成持续偏离。
9. **数据/QMAP**：QMAPv4 与 v5 设备分别验证数据上网、`WDA data format negotiated` 日志、`dmailctl data up`
   与断网重连；确认 rmnet flags 与旧版一致。
10. **异常场景**：modem 重启、SIM 缺失/锁定、无线电关闭、长时间待机后 IMS 恢复；检查日志无敏感信息
    泄露、无 panic/任务退出。
11. **回退方案**：如真机出现无 CS fallback/注册停滞等回归，可通过回退此补丁或仅关闭 service domain
    TLV / 恢复 `ims != Off` 条件快速定位（需另行补丁）。

## 7. 复现命令与清理

```sh
mkdir -p $WORKSPACE/tmp-m50 && cd $WORKSPACE/tmp-m50
git clone -q https://gh-proxy.com/https://github.com/Akenari011/phonewave.git akenari
# 抓取各 bixi-dmail 分支到 origin/bixi-dmail-*；从 eb8a16e 起依次 cherry-pick：
# 0384237 fce621c 3e76986 b8b5eb6 9abf71d b5534a7 cddfbcf fd73f2a ba70e74
# 5cc1f3f + a848fbf（按 §3 手动适配 daemon/network/data/dmailctl/DESIGN）
# c5f4bc4 c7e4870（run() qmap 冲突手动解决）；cargo fmt
# cargo test && cargo fmt --check
git clone -q --no-hardlinks --branch main $WORKSPACE/phonewave verify-base
git -C verify-base apply --check 0029-phonewave-dmail-ims-vonr.patch
# 结束后清理：rm -rf $WORKSPACE/tmp-m50（共享 phonewave/repo 未修改）
```
