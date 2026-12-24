# 能力缺陷与未验证项清单

最后更新：2026-12-24

范围：OnePlus 15（PLK110 / infiniti）Denial Mobile 适配中，当前已识别的能力缺陷、设计限制和必须真机/外部条件才能关闭的项目。状态以静态检查和公开参考实现为依据，未真机验证的项目不标为可用。

## 1. 基带 / 移动通信

| 能力项 | 类型 | 当前状态 | 原因 / 缺口 | 离线能否补 |
| --- | --- | --- | --- | --- |
| 2G / 3G / 4G / 5G 驻网、频段与载波聚合 | 未验证 + 外部依赖 | 🟡 未真机验证 | 取决于 modem 固件、SIM、运营商、区域网络与射频校准；dmail 支持网络类型设置（含 5G SA/NSA 判定），但无法软件保证所有频段/运营商 | 只能补配置/诊断，实际能力必须真机与 SIM/网络验证 |
| 移动数据（rmnet + IPA） | 未验证 | 🟡 配置已补，待真机 | `dmail/device.toml`（IPA/DPM/QMAP）与 `modem=dmail` 已加入 boot tail；尚未真机验证 IPA/rmnet 通路 | 配置已离线补；最终连通性需真机 |
| 短信 SMS | 未验证 | 🟡 配置已补，待真机 | dmail 的 WMS 已实现，`dmail/device.toml` 与 `modem=dmail` 已补入 tail；依赖 SIM 解锁与驻网 | 配置已离线补；需真机收发验证 |
| 语音通话（CS/VoLTE） | 外部依赖 + 音频缺口 | 🟡 基带配置已补，待真机 | `dmail/device.toml` 与 `modem=dmail` 已补；VoLTE 依赖运营商 PDC/IMS 支持、modem 固件与正确的 `[ims]` 字段；通话音频另见下行 | 基带配置可离线补；VoLTE 注册依赖运营商；通话音频需 voice profile/UCM |
| 通话音频（听筒/扬声器/麦克风/免提） | 能力缺口 | ⬜ 当前不可用 | 缺少 `devices/infiniti/audio/voice.toml`、`OnePlus-15-voice.bin` 与 UCM `Voice Call` verb；`callaudio` 无可切换 profile；voice profile 依赖 stock ACDB 数据 | 可离线准备 topology/UCM 草稿与 voice profile 生成链；实际路由、回声消除和音量需真机调试 |
| 双卡双待 | 设计限制 | 🟡 仅单卡激活 | dmail 设计为一次启用一张 SIM，可通过设置切换卡槽，不支持同时双卡待机 | 需 dmail/用户态架构开发，非当前配置可补 |
| eSIM / eUICC | 未实现 | ⬜ 不可用 | 需要 LPA/eUICC 用户态服务与 modem 侧配置，当前未实现/未验证 | 不能仅靠当前离线配置补齐 |
| GNSS / 定位 | 能力缺陷/阻塞 | ❌ 当前不可用 | 见下方 §3.1：OnePlus 15 上 dmail 的 LOC session 被 modem 以 GeneralError 拒绝 | 需 QMI LOC 适配，离线配置不能解决 |
| 基带内核/DTS 链路（MPSS remoteproc、IPA、QRTR、rmnet） | 未验证 | 🟡 静态审查无缺口 | 设备树和模块已配置 `remoteproc_mpss`、`ipa`、`rmtfs_mem`、`rmnet`、`qrtr`、`q6v5_pas`、`CONFIG_QCOM_OPLUS_PROJECT` 等；与同 SoC 参考一致，PAS 认证与 modem 固件行为需真机 | 无需离线改 DTS；真机验证 |
| IMEI / modem feature map（`oplus-project`） | 集成缺口（已离线补，待真机） | 🟡 服务已加入 tail | `oplus-project` 只分配 SMEM item，不填充 XML `<Feature>`；无内容会导致 modem 无 IMEI。已加 `dmail/feature-map` + `oplus-feature-map.service`，启动 modem 前从 `oplusreserve1` 提取 XML 写入 sysfs | 离线逻辑已补；实际写入/IMEI 识别需真机 |

## 2. 蓝牙与蓝牙音频

| 能力项 | 类型 | 当前状态 | 原因 / 缺口 | 离线能否补 |
| --- | --- | --- | --- | --- |
| 蓝牙控制器（WCN7860 / hci_qca） | 未验证 | 🟡 配置就绪 | 固件 `brhbtfw20.tlv`/`brhbtnv20.bin` 已打包，`radio-addr` 设置地址；上游参考已工作，当前构建未真机验证 | 需真机 |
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
| **DP 音频输出** | **能力缺陷** | ❌ 当前不可用 | 内核 DAI link 已补（补丁 `0012`），但官方 rootfs 与 phonewave 尚未接入 OnePlus-15 的 AudioReach topology（`qcom/kaanapali/OnePlus-15-tplg.bin`）和 UCM（`OnePlus-15/HiFi.conf`）；草稿已离线编译但未打包/未真机验证 | 可离线完成 topology/UCM 草稿并打包；实际出声需真机与支持音频的 DP sink |
| DP 音频高规格/多声道 | 限制 | ⬜ 未支持 | `sc8280xp` 机器驱动当前将 BE 固定为 48 kHz / 2 声道；需扩展 convert 属性或调整机器驱动 | 后续可修改驱动/DTS；非当前首要缺口 |
| USB ACM 串口 + ECM 网卡同时启用 | 已验证配置，未真机 | 🟡 配置就绪 | 两版均保留 ACM+ECM；debug 额外启用 ACM 内核 console 与 ECM 自动启用；尚未真机枚举验证 | 需真机 |

## 3.1 Wi-Fi 7 与 GNSS / GPS

| 能力项 | 类型 | 当前状态 | 原因 / 缺口 | 离线能否补 |
| --- | --- | --- | --- | --- |
| Wi-Fi（WCN7860 / ath12k） | 未验证 | 🟡 配置就绪 | `ath12k` + `ath12k_wifi7` 模块、`WCN7860/hw2.0` 固件（amss/m3/board/aux/regdb）和 PCIe 节点已打包；上游参考 Wi-Fi 工作，当前构建未真机验证 | 需真机；可先用 `iw`/`nmcli` 验证 |
| Wi-Fi 7（802.11be / EHT） | 硬件/驱动支持，特性未逐项验证 | 🟡 部分验证参考 | ath12k 支持 802.11be（wifi7 模块），同 WCN7860 参考设备验证过 160 MHz EHT 2x2；320 MHz、MLO、6 GHz 与 AP/路由器/地区 regdb 相关，当前未逐项验证 | 需真机、Wi-Fi 7 路由器与法规配置验证；不能声称所有 Wi-Fi 7 特性“完美” |
| GNSS / GPS（modem QMI LOC） | 能力缺陷/阻塞 | ❌ 当前不可用（OnePlus 15 已知 session 拒绝） | `dmail/device.toml` 已补，但 `services/modem/dmail/src/location.rs` / `DESIGN.md` 记录：OnePlus 15（SM8850）可注册 privileged client，随后 LOC session 返回 `GeneralError`；上游参考 GNSS 为 partial，等 `linux-perpetua #144` 与 modem 相关 PR | 需要 QMI LOC client/session 协议工作或 modem/用户态适配；仅靠当前离线配置无法解决 |
| GNSS 冷启动辅助（XTRA/粗定位） | 限制 | ⬜ 未验证 | 依赖数据网络下载 XTRA、时间同步与可选 Wi-Fi 定位；无粗定位时冷启动可能需要数分钟 | 需要真机与网络条件验证 |

## 4. 其他已明确的未完成项（非本轮提问，但同属能力缺陷）

| 能力项 | 类型 | 当前状态 | 原因 / 缺口 |
| --- | --- | --- | --- |
| AD296 PWM mode2 / big-DC / 真实 gamma 校准数据 | 能力缺陷 | ⬜ 未移植 | 缺少原厂校准数据与亮度/DC 状态机；gamma 为全零占位，不建议启用 |
| 全硬件模块（摄像头 HAL、指纹、传感器服务、加密、Droidloom 等） | 未验证/部分缺口 | 🟡/⬜ | 详见 `HARDWARE_ADAPTATION.md`；需要真机逐项验证与后续修复 |

## 5. 说明

- 标为“未验证”的项目表示代码/配置存在但没有真机证据，不等于已知可用。
- 标为“能力缺陷/设计限制/未实现”的项目才是当前没有实施方案或在现有架构下不能直接支持的能力。
- 清单只记录通用 PLK110/项目状态，不包含设备序列号、IMEI、MAC、私有固件或本地路径。
