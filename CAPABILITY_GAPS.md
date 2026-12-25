# 能力缺陷与未验证项清单

最后更新：2026-12-25

范围：OnePlus 15（PLK110 / infiniti）Denial Mobile 适配中，当前已识别的能力缺陷、设计限制和必须真机/外部条件才能关闭的项目。状态以静态检查和公开参考实现为依据；已由 phonewave `FEATURES.md` 记录的真机结果在表中标注，未真机验证的项目不标为可用。本轮依据 `notes/{touch-input,wireless,audio,peripherals,panel-universal,fastcharge,ad296-refresh-rate-capture}.md` 与 `patches/0017a`–`0021` 更新。

## 1. 基带 / 移动通信

| 能力项 | 类型 | 当前状态 | 原因 / 缺口 | 离线能否补 |
| --- | --- | --- | --- | --- |
| 2G / 3G / 4G / 5G 驻网、频段与载波聚合 | 未验证 + 外部依赖 | 🟡 未真机验证 | 取决于 modem 固件、SIM、运营商、区域网络与射频校准；dmail 支持网络类型设置（含 5G SA/NSA 判定），但无法软件保证所有频段/运营商 | 只能补配置/诊断，实际能力必须真机与 SIM/网络验证 |
| 移动数据（rmnet + IPA） | 未验证 | 🟡 配置已补，待真机 | `dmail/device.toml`（IPA/DPM/QMAP）与 `modem=dmail` 已加入 boot tail；尚未真机验证 IPA/rmnet 通路 | 配置已离线补；最终连通性需真机 |
| 短信 SMS | 未验证 | 🟡 配置已补，待真机 | dmail 的 WMS 已实现，`dmail/device.toml` 与 `modem=dmail` 已补入 tail；依赖 SIM 解锁与驻网 | 配置已离线补；需真机收发验证 |
| 语音通话（CS/VoLTE） | 外部依赖 + 音频缺口 | 🟡 基带配置已补，待真机 | `dmail/device.toml` 与 `modem=dmail` 已补；VoLTE 依赖运营商 PDC/IMS 支持、modem 固件与正确的 `[ims]` 字段；通话音频另见下行 | 基带配置可离线补；VoLTE 注册依赖运营商；通话音频需 voice profile/UCM |
| 通话音频（听筒/扬声器/麦克风/免提） | 能力缺口 | ⬜ 当前不可用 | 补丁 `0018` 已补 HPH/耳机/MBHC/USBSS 与 AMIC/DMIC（VA Capture）内核链路，但仍缺 `devices/infiniti/audio/voice.toml`、`OnePlus-15-voice.bin`（依赖原厂 ACDB，当前不在 vault）与 UCM `Voice Call` verb；`callaudio` 无可切换 profile；听筒走顶部 TFA9865 还是 WCD939x EAR 未确认 | 可离线准备 topology/UCM 草稿与 voice profile 生成链；实际路由、回声消除和音量需真机调试 |
| 双卡双待 | 设计限制 | 🟡 仅单卡激活 | dmail 设计为一次启用一张 SIM，可通过设置切换卡槽，不支持同时双卡待机 | 需 dmail/用户态架构开发，非当前配置可补 |
| eSIM / eUICC | 未实现 | ⬜ 不可用 | 需要 LPA/eUICC 用户态服务与 modem 侧配置，当前未实现/未验证 | 不能仅靠当前离线配置补齐 |
| GNSS / 定位 | 能力缺陷/阻塞 | ❌ 当前不可用 | 见下方 §3.1：OnePlus 15 上 dmail 的 LOC session 被 modem 以 GeneralError 拒绝 | 需 QMI LOC 适配，离线配置不能解决 |
| 基带内核/DTS 链路（MPSS remoteproc、IPA、QRTR、rmnet） | 未验证 | 🟡 静态审查无缺口 | 设备树和模块已配置 `remoteproc_mpss`、`ipa`、`rmtfs_mem`、`rmnet`、`qrtr`、`q6v5_pas`、`CONFIG_QCOM_OPLUS_PROJECT` 等；与同 SoC 参考一致，PAS 认证与 modem 固件行为需真机 | 无需离线改 DTS；真机验证 |
| IMEI / modem feature map（`oplus-project`） | 集成缺口（已离线补，待真机） | 🟡 服务已加入 tail | `oplus-project` 只分配 SMEM item，不填充 XML `<Feature>`；无内容会导致 modem 无 IMEI。已加 `dmail/feature-map` + `oplus-feature-map.service`，启动 modem 前从 `oplusreserve1` 提取 XML 写入 sysfs | 离线逻辑已补；实际写入/IMEI 识别需真机 |

## 2. 蓝牙与蓝牙音频

| 能力项 | 类型 | 当前状态 | 原因 / 缺口 | 离线能否补 |
| --- | --- | --- | --- | --- |
| 蓝牙控制器（WCN7860 / hci_qca） | 未验证 | 🟡 配置就绪（当前镜像待验证） | 固件 `brhbtfw20.tlv`/`brhbtnv20.bin` 已打包，`radio-addr` 设置地址；补丁 `0017a` 补 WCN7860 PMU PDC（HEAD 已含）；tail 使用通用 `brhbtnv20.bin`，board id 特定 NVM 待确认；当前构建未真机验证 | 需真机 |
| 蓝牙 UART 端口（WCN7860） | 已核实 | ✅ `uart18` 正确 | 2026-12-25 Android 运行时只读核实：Bluetooth HAL 打开 `/dev/ttyHS0` → `1994000`（SE18/`uart18`）；主线现有 `&uart18` 正确，`patches/0017b`（迁移到 SE20/`uart20`）不应应用 | — |
| SBC | 软件已支持 | 🟡 未真机协商验证 | PipeWire 基础 A2DP codec | 需耳机真机验证 |
| AAC | 软件已支持 | 🟡 未真机协商验证 | PipeWire/BlueZ AAC 支持，取决于耳机支持 | 需耳机真机验证 |
| aptX / aptX HD | 软件已支持 | 🟡 未真机协商验证 | PipeWire + libfreeaptx 提供 aptX/aptX HD/aptX LL 系列 | 需耳机真机验证 |
| LDAC | 软件已支持 | 🟡 未真机协商验证 | PipeWire + libldac；取决于耳机支持 | 需耳机真机验证 |
| **aptX Adaptive** | **能力缺陷** | ❌ 不支持 | 当前 PipeWire/libfreeaptx 无可用开源 Adaptive 编解码实现，镜像未包含对应插件 | 不能靠内核配置补；需要引入可用的编解码库/插件（受许可与实现限制） |
| **LHDC** | **能力缺陷** | ❌ 不支持 | 镜像和 PipeWire 未包含 LHDC 编解码库/插件，手机不会提供该 A2DP endpoint | 不能靠内核配置补；需要额外编解码实现与打包 |
| mSBC / LC3（HFP / LE Audio） | 软件已包含，硬件未验证 | 🟡 未验证 | HFP mSBC 和 LC3 软件 codec 已包含；LE Audio/LC3 实际可用性取决于 WCN7860 控制器与耳机 | 需真机验证 |

## 3. USB-C DisplayPort 音视频

| 能力项 | 类型 | 当前状态 | 原因 / 缺口 | 离线能否补 |
| --- | --- | --- | --- | --- |
| DP 视频输出（USB-C Alt Mode） | 未验证 | 🟡 配置就绪 | `mdss_dp0`、QMP combo PHY、PMIC GLINK connector、`typec_dp_altmode`/`wcd939x-usbss` 配置齐全；上游参考已验证 dock 输出，当前构建未真机验证 | 需真机与显示器/扩展坞验证；视频链路本身无明显软件缺口 |
| **DP 音频输出** | **能力缺陷** | ❌ 当前不可用 | 内核 DAI link 已补（补丁 `0012`），`0018` 补 USB-C 模拟耳机（HPH/MBHC/USBSS）内核路径；但官方 rootfs 与 phonewave 尚未打包 OnePlus-15 的 AudioReach topology（`qcom/kaanapali/OnePlus-15-tplg.bin`）和 UCM（`OnePlus-15/HiFi.conf`）；草稿已离线编译但未打包/未真机验证 | 可离线完成 topology/UCM 草稿并打包；实际出声需真机与支持音频的 DP sink |
| DP 音频高规格/多声道 | 限制 | ⬜ 未支持 | `sc8280xp` 机器驱动当前将 BE 固定为 48 kHz / 2 声道；需扩展 convert 属性或调整机器驱动 | 后续可修改驱动/DTS；非当前首要缺口 |
| USB ACM 串口 + ECM 网卡同时启用 | 部分真机验证 | 🟡 ACM 已可用，ECM 未验证 | debug 镜像已在真机通过 rescue shell 验证 Type-C ACM 串口可用（2026-12-25）；ECM 网卡尚未真机枚举验证；两版均保留 ACM+ECM，debug 额外启用 ACM 内核 console | 需真机验证 ECM |

## 3.1 Wi-Fi 7 与 GNSS / GPS

| 能力项 | 类型 | 当前状态 | 原因 / 缺口 | 离线能否补 |
| --- | --- | --- | --- | --- |
| Wi-Fi（WCN7860 / ath12k） | 未验证 | 🟡 配置基本齐全，待真机 | `ath12k` + `ath12k_wifi7` 模块、`WCN7860/hw2.0` 固件（amss/m3/board/aux/regdb）和 PCIe 节点已打包；补丁 `0017a` 补 `wcn7860-pmu` AOSS PDC S2J1（HEAD 已含）；`board-2.bin` 缺失会回退通用 `board.bin`（slot B `bdwlan.elf`），非按 board id；`qcom,no-dbs` 未设置；当前构建未真机验证 | 需真机；可先用 `iw`/`nmcli` 验证 |
| Wi-Fi/BT 固件与校准（board.bin / brhbtnv20.bin） | 风险 | 🟡 通用文件 | tail 使用通用 `bdwlan.elf` 与 `brhbtnv20.bin`，非 `bdwlan.eXX`/`brhbtnv20.bXX`；可能影响射频校准/灵敏度，需真机确认 board id | 确认后替换为 board-id 特定文件并补入 tail |
| Wi-Fi 7（802.11be / EHT） | 硬件/驱动支持，特性未逐项验证 | 🟡 部分验证参考 | ath12k 支持 802.11be（wifi7 模块），同 WCN7860 参考设备验证过 160 MHz EHT 2x2；320 MHz、MLO、6 GHz 与 AP/路由器/地区 regdb 相关，当前未逐项验证 | 需真机、Wi-Fi 7 路由器与法规配置验证；不能声称所有 Wi-Fi 7 特性“完美” |
| GNSS / GPS（modem QMI LOC） | 能力缺陷/阻塞 | ❌ 当前不可用（OnePlus 15 已知 session 拒绝） | `dmail/device.toml` 已补，但 `services/modem/dmail/src/location.rs` / `DESIGN.md` 记录：OnePlus 15（SM8850）可注册 privileged client，随后 LOC session 返回 `GeneralError`；上游参考 GNSS 为 partial，等 `linux-perpetua #144` 与 modem 相关 PR | 需要 QMI LOC client/session 协议工作或 modem/用户态适配；仅靠当前离线配置无法解决 |
| GNSS 冷启动辅助（XTRA/粗定位） | 限制 | ⬜ 未验证 | 依赖数据网络下载 XTRA、时间同步与可选 Wi-Fi 定位；无粗定位时冷启动可能需要数分钟 | 需要真机与网络条件验证 |

## 4. 其他已明确的未完成项（非本轮提问，但同属能力缺陷）

| 能力项 | 类型 | 当前状态 | 原因 / 缺口 |
| --- | --- | --- | --- |
| 有线快充协议（PD/QC 12 V、PPS、UFCS、SuperVOOC 120 W） | 能力缺陷 | ❌ 未实现 | 主线仅支持 PD 固定 9 V/2 A（18 W 预算）与 5 V DCP；PD/QC 12 V（36 W）、PPS（11 V/5 A）、UFCS、SuperVOOC 需 ADSP 固件握手、认证与温控闭环；`notes/fastcharge.md` §4.3/§7 给出路线，需真实充电器与真机 |
| 无线快充（AirVOOC / AirSVOOC 50 W）、电池温度降流、无线 FOD / 磁吸对齐 | 能力缺陷 | ❌ 未实现 | mainline 支持 Qi BPP/EPP 与反向无线，但不发送厂商无线快充握手/FOD/CP 配置，也无电池温度到充电电流的链路；`magcvr_mkh100a` 未适配 |
| 已覆盖的充电能力 | 已验证（FEATURES 记录） | ✅ 主线已支持 | PD 固定 9 V/2 A、Qi BPP/EPP、反向无线、旁路（`charge_behaviour`）、75/80% 限充、连接器过温限流、OTG boost；`FEATURES.md` 记录 devices-4/devices-19 真机结果；`patches/0021` 新增只读诊断工具 `phone-charge`，当前新镜像待复核 |
| 音频用户态（topology / UCM / voice） | 能力缺口 | 🟡 草稿/部分 | `0018` 已补内核音频链路；topology/UCM 草稿离线编译通过但未打包；缺 `voice.toml`/`OnePlus-15-voice.bin`（原厂 ACDB 不在 vault）与 `VoiceCall` verb；TFA9865 I2S SD0/SD1、AMIC/DMIC 物理映射与增益、听筒路径待真机确认 |
| AD296 PWM mode2 / big-DC / 真实 gamma 校准数据；刷新率切换规则 | 能力缺陷 | ⬜ 未移植 | 缺少原厂校准数据与状态机；`notes/ad296-refresh-rate-capture.md` 记录原厂规则（165 Hz 走 compensation、部分 compensation 数组末尾多一包 `04 FF 5A A5 00`、切换后是否发送 `adfr-min-fps-5` 等），主线尚未按此修改；gamma 为全零占位，不建议启用 |
| 面板 AA601 / AC180 与运行时识别 | 未验证 | 🟡 代码就绪 | `0020` 已实现运行时 `oneplus,panel-name` 识别与 AC180 支持，DT model 改为 `OnePlus 15 (infiniti)`；仅 AD296 真机验证，AA601/AC180 未验证；AC180 无 AOD/低功耗/ULP |
| 相机标定与用户态 | 未验证/缺口 | 🟡 | Denial 使用 `braun` 相机栈；`0019` 已补 IMX906/IMX709/S5KJN5 的 sensor profile 与三颗后摄 role；三颗后摄 zoom/对焦/CCM/shading、前摄 role 与实拍调参需真机测量，设备标定值不入公开仓库 |
| 指纹用户态 | 未验证/缺口 | 🟡 内核就绪 / ⬜ 用户态 | DT/驱动/电源节点齐全，但缺 `fingerprint/sensor.conf`、签名 TA、`denial/fingerprint.json`、gatekeeper/secure-storage；传感器家族（Goodix 超声？）待确认 |
| 触摸 / 按键 / 振动 / IR / 霍尔及变体 | 部分已验证 | ✅/🟡 | `notes/touch-input.md`：S3910 触摸、侧键、PMIH0108 振动有真机记录（FEATURES 2026-12-13/14）；IR 发射、霍尔阈值检测与 17×38 触摸变体（panel_type 10）未验证；触摸固件更新/恢复不支持 |
| NFC 与无线前端 | 未验证/风险 | 🟡 | SN220T + `nxp-nci` i2c21 配置、`neard` 已在镜像，未在当前 mainline 镜像复核；stock `nxp,sn-vbat`/GPIO174 与 `nfc_bob1_cell` 未建模；Wi-Fi/BT 固件使用通用 board/NVM 文件 |
| 热管理 / BCL 早启 | 限制 | 🟡 | 热敏 ADC 模块在 rootfs 挂载后才加载，早启/救援阶段缺少 `skin`/`xo` critical 与口温限流；BCL `=m` 且主线每路 2 级（stock 3 级），阈值沿用 bootloader |
| 其他硬件模块（传感器服务、加密、Droidloom 等） | 未验证/部分缺口 | 🟡/⬜ | 详见 `HARDWARE_ADAPTATION.md`；需要真机逐项验证与后续修复 |

## 5. 说明

- 标为“未验证”的项目表示代码/配置存在但没有真机证据，不等于已知可用。
- 标为“能力缺陷/设计限制/未实现”的项目才是当前没有实施方案或在现有架构下不能直接支持的能力。
- 标为“FEATURES 记录”的项目有 phonewave `FEATURES.md` 的真机记录，但 2026-12-25 新镜像仍需复核。
- 清单只记录通用 PLK110/项目状态，不包含设备序列号、IMEI、MAC、私有固件或本地路径。
