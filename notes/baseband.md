# 基带与通话适配说明

最后更新：2026-12-24

适用范围：OnePlus 15（PLK110 / infiniti，SM8850 / kaanapali），Denial Mobile + Linux Perpetua。

## 1. 架构

- 固件：ADSP/CDSP/modem/IPA 固件从启动槽的 `modem` 分区只读提供（`stock-firmware`，内核固件路径 `qcom/kaanapali/oneplus/infiniti/`）。
- 内核：`qcom_q6v5_pas`/`qcom_q6v5_mss` remoteproc、`ipa`、`rmnet`、`QRTR`、`MHI` 等；设备树包含 `&remoteproc_mpss`、`&ipa`、ADSP/CDSP 节点。
- 用户态：
  - `dmail`：QMI over QRTR，负责 SIM/PIN、注册/信号/网络类型、rmnet 数据、SMS、Voice、IMS/VoLTE、GNSS；
  - `linux-msm`：`rmtfs` / `tqftpserv`（modem 文件/固件服务）；
  - `calls-manager`：来电通知、铃声、锁屏接听；
  - `callaudio`：通话期间切换声卡到 `Voice Call` UCM verb 并处理通话音量/静音/免提。

## 2. 当前状态

| 能力 | 状态 | 说明 |
| --- | --- | --- |
| modem 固件/remoteproc/IPA/QRTR | 🟡 | 配置与固件准备完成；未真机验证 |
| SIM / PIN | 🟡 | dmail UIM 支持；`dmail/device.toml` 与 `modem=dmail` 已补入 tail；待真机测试 |
| 2G / 3G / 4G / 5G 驻网 | 🟡 | dmail 支持网络类型切换与 SA/NSA 判定；实际频段/运营商/固件未验证 |
| 移动数据 | 🟡 | dmail WDS -> rmnet + IPA；`dmail/device.toml`（IPA/DPM/QMAP）与 `modem=dmail` 已加入 boot tail；未真机验证 |
| 短信 SMS | 🟡 | dmail WMS 已实现；设备配置已加入 tail；OnePlus 15 待真机 |
| 语音通话 | 🟡 | dmail Voice 已实现；通话音频仍缺 voice profile 与 `Voice Call` UCM |
| VoLTE / IMS | 🟡 | dmail 内置 IMS/VoLTE；需要 `[ims]` 设备配置与运营商 profile |
| 通话音路由（听筒/免提/麦克风） | ⬜ | 缺 OnePlus 15 voice profile（`voice.toml`/`OnePlus-15-voice.bin`）与 UCM `Voice Call` verb |
| 双卡 | 🟡 | dmail 一次只启用一张 SIM，可切换卡槽；非双卡双待 |
| eSIM | ⬜ | 未实现/未验证 |

## 3. 离线已补 / 可补的项

已补（待真机验证）：

- `phonewave/devices/infiniti/boot/tail/dmail/device.toml`：Kaanapali IPA/DPM/QMAP/MTU 配置 + `[ims]` 字段（按目标机 stock 的 `ro.product.*`、`ro.build.id`、Android release/SDK 可在 `/etc/dmail/device.toml` 覆盖）。
- `phonewave/devices/infiniti/boot/tail/phone.conf`：增加 `modem=dmail`，确保 tail 生成 `dmail.service`。
- `phonewave/devices/infiniti/boot/tail/dmail/feature-map` + `systemd/system/oplus-feature-map.service` + `dmail.service.d/10-feature-map.conf`：在 dmail 启动 modem 前，从 `oplusreserve1` 读取 XML `<Feature>` 记录并写入 `/sys/devices/platform/project-info/feature_map`，避免 modem 无 IMEI / illegal ME（`oplus-project` 驱动只分配 SMEM item，不负责填充）。
- 同步 `stock-firmware.sha256` 为 PLK110 启动槽基线，并在 `stock-firmware.conf` 的 `required` 中加入 `modem.mdt`、`modem_dtb.mdt`、`ipa_fws.mdt`，缺失时在救援屏提前拦截。
- `scripts/bringup-check.sh` 与 `docs/FIRST_BOOT_CHECKLIST.md` 的 modem 检查改为 `dmailctl`/dmail/rmtfs/tqftpserv/`feature_map`，不再以 ModemManager/mmcli 为主。
- 内核/DTS 基带审查：`remoteproc_mpss`、`ipa`、`rmtfs_mem`、QRTR/glink/rpmsg、`CONFIG_QCOM_OPLUS_PROJECT` 与固件路径齐全，无需额外 DTS 修改；memshare/下游 msm-imem 节点不是主线必需。
- 验证：`phonewave-tail: all checks pass`；feature_map XML 提取逻辑在本机只读验证通过；两版 boot tail 已重新打包并包含上述配置。

可继续离线补：

- 音频 topology/UCM 基础与 `Voice Call` verb（与 DP 音频共用音频适配；仍缺 `devices/infiniti/audio/voice.toml`、`OnePlus-15-voice.bin` 与 `VoiceCall.conf`）。

## 4. 无法离线完成、必须真机/外部条件的项

- IMEI / `feature_map` 实际写入与 modem `GeneralError`/illegal ME 行为、PAS 对 PLK110 签名固件的认证：虽有服务写入 feature map，仍必须真机确认。
- 实际射频驻网、2G/3G/4G/5G 频段与载波聚合：取决于天线、modem 固件、SIM、运营商与地区网络。
- VoLTE/IMS 注册与 PDC 载波配置：取决于运营商是否下发/支持以及 modem 固件行为；`[ims]` 字段需与目标机 stock 属性一致。
- 通话双向音频：除基础 topology/UCM 外，还需要 OnePlus 15 stock ACDB/voice profile、`Voice Call` policy PCM/听筒/扬声器/麦克风路由与回声消除调参。
- GNSS/GPS：dmail 的 Location1 在 OnePlus 15 上存在 modem 以 `GeneralError` 拒绝 LOC session 的已知阻塞，需要 QMI/modem 侧适配或上游 PR。
- eSIM/eUICC：需要 eUICC 与用户态 LPA 服务。
- 双卡双待：dmail 设计为单卡激活。
- 基带固件兼容性与 modem crash/重启恢复：需要真机日志。

## 5. 真机验证顺序

1. `systemctl status dmail` / `busctl` 查看 Modem1 是否上总线；
2. `dmesg | grep -iE 'remoteproc|mpss|modem|ipa|qrtr|rmnet'`；
3. SIM PIN 解锁、`dmail` 状态与信号；
4. 2G/3G/4G/5G 网络类型切换、移动数据连通性；
5. SMS 收发；
6. 主叫/被叫、VoLTE 状态、通话音频切到 `Voice Call` verb（`callaudio`）。
