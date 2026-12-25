# OnePlus 15 (PLK110) 设备树 / 固件差异清单

最后更新：2026-12-24

用途：把原厂 PLK110 的 `dtbo` / `vendor_boot` 信息与上游 `linux-perpetua` 的 `kaanapali-oneplus-infiniti.dts` 做静态对照，列出已知差异、已处理项和待真机/待补项。本文档不替代真机验证。

> 说明：本清单为 2026-12-24 的静态对照记录；AD296 显示/刷新率等后续移植状态见 [`notes/display.md`](../../notes/display.md)，触控/音频/充电/摄像头等状态见 [`notes/hardware.md`](../../notes/hardware.md) 与 [`HARDWARE_ADAPTATION.md`](../../HARDWARE_ADAPTATION.md)。后续进展：AD296 的 AOD/low-power/HBM/loading-effect/UIR/ADFR 已由 `0004`/`0006` 接入（gamma/PWM mode2 仍待补，均未真机验证）；运行时面板识别由 `0020` 实现；dt-schema 与 checkpatch 已完成（见 [`notes/offline-validation.md`](../../notes/offline-validation.md) 与 [`notes/patch-hygiene.md`](../../notes/patch-hygiene.md)）。

## 1. 调研来源与方法

- 原厂侧：从原厂 `dtbo` 分区反编译得到的 DT overlay（含 `/fragment@146/.../qcom,mdss_dsi_panel_AD296_P_3_A0020_dsc_cmd`、`/fragment@150/.../qcom,mdss_dsi_panel_AA601_P_7_A0020_dsc_cmd` 等节点），以及 bootloader `/chosen/bootargs`、`/proc/device-tree` 的根节点信息。
- 上游侧：`linux-perpetua` 的 `arch/arm64/boot/dts/qcom/kaanapali-oneplus-infiniti.dts` 及其引用节点。
- 方法：按启动身份、面板、外设子系统、固件名逐项对照；vendor 私有框架与主线标准框架只做功能差异归类，不要求节点逐一对应。

## 2. 启动链与根身份

| 项目 | 原厂 / PLK110 实测 | 上游 / 当前适配 | 状态 |
| --- | --- | --- | --- |
| 根 model | `Qualcomm Technologies, Inc. Canoe MTP,infiniti` | DT 中 `stock-model` 匹配 | ✅ 静态匹配 |
| 根 compatible | `qcom,canoe-mtp qcom,canoe qcom,canoep-mtp qcom,canoep qcom,mtp` | DT 中 `stock-compatible = "qcom,canoe"` | ✅ 静态匹配 |
| bootargs 项目号 | `oplusboot.prjname=24831` | 原来仅有 `24863` | ✅ 补丁 `0001` 已加入 `24831`；待真机确认 handoff |
| 根分区 / slot | 无 `denial` 分区；A/B 槽位 | 官方安装器写入 `userdata` 或 `denial` | ⚠️ 刷机会清空 Android 数据 |
| boot 模板 | PLK110 原厂 `boot` 签名级 boot，header v4、kernel-only、无 ramdisk | `devices/boot/android-gki` 使用 PLK110 stock 模板 | ✅ 已生成并静态验证 |
| AVB | 原厂 `SHA256_RSA4096` footer | 重新打包后保留 header/salt/props，生成 `Algorithm: NONE` hash footer | ✅ 静态验证通过 |

## 3. 面板：AD296 P-3-A0020 vs AA601 P-7-A0020

原厂节点：`qcom,mdss_dsi_panel_AD296_P_3_A0020_dsc_cmd`（BOE，PanelID `0x00670400`）。
上游原有：`panel-oneplus-infiniti-aa601.c` + `oneplus,infiniti-aa601`。

| 属性/能力 | AD296 | 与 AA601 对比 | 当前适配状态 |
| --- | --- | --- | --- |
| 面板名称 | `AD296 P 3 A0020` | 不同 | 已按 AD296 命名处理 |
| 分辨率 | 1272 × 2772（`0x4f8 × 0xad4`） | 相同 | 静态一致 |
| 刷新率 | 60 / 90 / 120 / 144 / 165 Hz | 相同 | 共用 rate 表 |
| 面板时钟 | `0x4250edc0`（60/90/120）、`0x5140c800`（144/165） | 相同 | 静态一致 |
| `qcom,mdss-dsi-off-command` | 相同 | 相同 | 复用 |
| DSC 参数 | 8 bpp、slice height 0x16、slice width 0x27c、2 encoders 等 | 相同 | 静态一致 |
| PHY timings | `[00 24 0a 0a 1a 18 0a 0a 09 02 04 00 1e 0f]` | 相同 | 静态一致 |
| timing-switch 命令 | 各刷新率命令与 AA601 一致 | 相同 | 复用现有 rate switch |
| `on-command` | 与 AA601 不同；AD296 各刷新率之间只在 rate 设置块有少量差异 | 不同 | ✅ 核心初始化已从 `dtbo` 的 `timing@sdc_fhd_120` 提取并接入；待真机验证 |
| AOD / lp1 / nolp / ultra-low-power | 有独立命令和属性 | 与 AA601 序列不同 | ⬜ 尚未移植，当前 low-power 路径仍是 AA601 逻辑 |
| gamma compensation | AD296 节点有独立 `oplus,dsi-panel-gamma-compensation-*` | 与 AA601 不同 | ⬜ 待移植 |
| PWM / DC 调光 | AD296 节点有独立 `pwm-switch-*`、`pwm-mode2-*` | 与 AA601 不同 | ⬜ 待移植 |
| HBM / loading-effect / dynamic float TE | AD296 节点有独立属性和命令 | 部分仅一侧存在或命令不同 | ⬜ 待移植 |
| 亮度和背光范围 | `bl-max-level=0xffe`、默认亮度 `0x666` | 与现有驱动常量一致 | ✅ 静态匹配 |

> 结论：AD296 的核心点亮序列已接入并编译通过；AOD / gamma / HBM / PWM-DC 等显示特性仍需要在真机前继续从 AD296 节点移植。

## 4. 外设子系统差异（vendor DT vs 主线 DT）

| 子系统 | 原厂 vendor 侧 | 上游 / 当前主线侧 | 差异与待办 | 优先级 |
| --- | --- | --- | --- | --- |
| 触摸 | `synaptics-s3910` / `synaptics-tcm` / `synaptics,tcm-spi-hbp` 多套 vendor 绑定；含 `firmware_name = "AA601"`、TX/RX 18×39、坐标缩放、曲面/防误触参数 | `syna,s3910`（SPI19、IRQ 158、reset 159、vdd/avdd、`report-rate=3`） | 主线驱动不包含 vendor 曲线/防误触调参；需验证触摸固件加载、坐标和边缘行为。若 `AA601` 触摸固件名对 AD296 有影响需确认 | P0（首启验证） |
| 音频 | OPlus vendor 音频栈：`oplus,asoc-audio`、`qcom,wcd939x-codec`、`nxp,tfa98xx` 等，拓扑/校准来自 vendor | `qcom,kaanapali-sndcard`、`qcom,wcd9395-codec`、`nxp,tfa9865`、AudioReach/SWR | 主线驱动与 vendor 框架不同；需验证 speaker amp、拓扑、UCM、通话音路由和麦克风 | P1 |
| 充电 / 电池 | 大套 OPlus 平台：`oplus,adsp-voocphy`、`oplus,vooc`、`oplus,mms_gauge`、`oplus,virtual_gauge`、`oplus,chg_wls`、`oplus,rx-nu1669` 等 | `simple-battery` + 通用 charger + `nuvolta,nu1669` 无线充电 DT 节点 | SuperVOOC、旁路充电、温控限流、电池日志、无线充电对齐等功能未必与 vendor 完全等价，需真机验证 | P1 |
| 无线充电 / 磁吸 | `oplus_magcvr_mkh100a`、`oplus,rx-nu1669`、`oplus,virtual_rx` | `nuvolta,nu1669`；磁吸/对齐传感器无上游节点 | 磁吸/对齐检测暂缺；无线充电基础功能需验证 | P2 |
| 传感器 | `oplus,sensor-devinfo`、vendor sensor 配置/校准在 ADSP 下 | ADSP + `hexagonrpcd` + `steinerd`；读取 stock `vendor`/`odm`/`persist` 配置 | 传感器节点本身由 ADSP 提供，需确认 stock 配置可被 Phonewave 服务读取；核对加速度计/陀螺仪/磁力计/距离/色温 | P1 |
| 摄像头 | vendor `camera_*` 兼容串、OPlus camera 框架、多个 sensor 配置 | 主线 `ovti,ov50d40` / `sony,imx906` / `samsung,s5kjn5` / `sony,imx709` + AF/EEPROM/flash | 无 vendor camera HAL 栈；CAMSS/libcamera 出流、寄存器/时钟/供电和校准需真机验证 | P1 |
| 指纹 | `oplus,fp_spi`（GPIO/中断/LDO 配置） | `oneplus,infiniti-fingerprint` + `CONFIG_OPLUS_UFF_FP` | 需验证指纹供电、SPI、QTEE/用户态 UFF 服务与解锁流程 | P1 |
| NFC | `oplus-nfc-chipset` + NXP vendor 节点 | `nxp,nxp-nci-i2c` | 安全元件/eSE 与 NFC 固件行为需验证 | P2 |
| 红外 | `oplus,kookong_ir_core` + `oplus,kookong_ir_spi` | `ir-spi-led`（DRM/红外节点） | 两边绑定名不同；需验证 IR 发射与 LIRC 输入映射 | P2 |
| Wi-Fi / 蓝牙 | `qcom,wcn786x` 等 vendor 节点 | `pci17cb,110e` + ath12k、`qcom,wcn7860-bt` + hci_qca | 固件名与文件已核对；需验证 board/regdb、BT NVM、Wi-Fi 休眠重连 | P1 |
| 基带 / ADSP / CDSP / IPA | modem 分区内含 ADSP/CDSP/modem/IPA 固件；vendor remoteproc 节点 | mainline remoteproc 节点，固件名 `qcom/kaanapali/oneplus/infiniti/*` | 必需 `.mdt` 已在原厂 modem 分区；PLK110 固件哈希与上游 CPH2747 基线不同（仅警告）；需验证驻网/通话/数据 | P1 |
| GPU / GPU 固件 | vendor GPU 微码 / zap | Adreno gen80200 微码 + `gen80200_zap.mbn` | 已从原厂提取并放入 tail；需验证 Mesa/turnip 与 suspend | P1 |
| VPU / 视频编解码 | vendor `vpu40_2v.mbn`（SoC revision 2） | DT `&iris` 需要 `qcom/kaanapali/oneplus/infiniti-vendor/vpu40_2v.mbn` | 曾发现 tail 缺失该文件，已补齐；需验证视频编解码 | P1 |
| Hall / 磁吸按键 | `oplus_magic_buttom`、`oplus,oplus-gpio`、`oplus_magcvr_mkh100a` | `gpio-keys` 中的 `event-hall-sensor`；无 magcvr 节点 | 霍尔开合已有主线节点；磁吸对齐/配件检测暂缺 | P2 |
| 卫星通信 | `oplus,702_satellite`、`oplus,satellite_hl7603` | 无对应上游节点 | 未适配，属于 vendor 专有功能 | P2（可选） |
| USB / DP / PD | vendor USB/Type-C/DP 节点 | `usb-c-connector`、`qcom,wcd9395-usbss`、QMP PHY 等 | 需验证 OTG/Device、DisplayPort、PD 和 runtime PM | P2 |
| UFS / 存储 | vendor UFS/PHY 节点 | mainline UFS 节点 | 需验证 UFS 4.1 启动、读写、trim/健康 | P2 |
| GMU / 安全启动固件 | vendor GPU/SoC 固件 | `gen80200_zap.mbn` 等 | 文件已核对；需验证 GPU 初始化与 suspend | P1 |

## 5. 固件清单（按 DT `firmware-name` 核对）

| 固件路径 / 名称 | 来源 | 当前状态 |
| --- | --- | --- |
| `qcom/kaanapali/OnePlus/Infiniti/gen80200_zap.mbn` | 原厂 `/vendor/firmware` | ✅ 已放入 tail |
| `qcom/kaanapali/oneplus/infiniti-vendor/vpu40_2v.mbn` | 原厂 `/vendor/firmware/vpu40_2v.mbn` | ✅ 已补入 tail（此前缺失） |
| `qcom/kaanapali/oneplus/infiniti/adsp.mdt`、`adsp_dtb.mdt` | 原厂 `modem` 分区 `image/`，由 `stock-firmware` 只读提供 | ✅ 必需文件存在；需真机验证加载 |
| `cdsp.mdt`、`cdsp_dtb.mdt`、`modem.mdt`、`modem_dtb.mdt`、`ipa_fws.mdt` | 同上 | ✅ 文件存在；PLK110 哈希清单已生成；上游 CPH2747 哈希不匹配仅警告 |
| `brhbtnv20.bin`、`brhbtfw20.tlv` | 原厂 `bluetooth` 分区，按 `qca/` 路径放入 tail | ✅ 已放入 tail；需验证蓝牙 Bring-up |
| `ath12k/WCN7860/hw2.0/{amss,aux_ucode,m3,board,regdb}.bin`、`qdss.cfg` | 原厂 `modem` 分区 `image/peach/*` | ✅ 已放入 tail；需验证 Wi-Fi 扫描/连接 |
| `qcom/gen80200_{aqe,gmu,sqe}.{fw,bin}` | 原厂 `/vendor/firmware` | ✅ 已放入 tail |
| AudioReach 拓扑、传感器配置、摄像头校准数据 | 原厂 `vendor` / `odm`（`super`）及 `persist`，由 Phonewave 用户态服务按需读取 | ⬜ 属于用户态/私有配置，不在 tail；首次启动后验证服务是否找到 |

其他注意：

- 上游 `phonewave/devices/infiniti/boot/build-boot.sh` 的 tail 打包 `find` 列表原先未包含 `qcom/kaanapali/oneplus/infiniti-vendor`，会漏掉 VPU 固件；已在本次清单中补出补丁 `0003`。
- `stock-firmware` 的哈希校验在 PLK110 上会打印“固件不同于上游测试版本”的警告，但不会阻止启动；后续应使用 PLK110 自己的 `stock-firmware.sha256`。

## 6. 已处理项 / 待办项

### 已处理

- `oplusboot.prjname=24831`：补丁 `patches/0001-...` 已加入 `stock-bootargs`，DTB 静态验证通过。
- AD296 面板核心 `on-command`：从原厂 `dtbo` 提取并接入驱动，DT compatible 更新为 `oneplus,infiniti-ad296` 优先；编译通过。
- VPU 固件 `vpu40_2v.mbn`：发现 tail 缺失后已补入私有 vault，重建 boot 镜像并静态验证。
- 上游 Phonewave tail 打包脚本的 VPU 路径遗漏：已生成补丁 `patches/0003-phonewave-infiniti-include-vpu-firmware-in-boot-tail.patch`。
- `devices/check infiniti` 静态检查：除当时环境缺少 `dt-schema` 外，其余检查通过（后续已安装并跑通，含 `0020` 修正后的 `082c5e5fb` 全部 ok）。

### 待离线/待真机（2026-12-24 记录；dt-schema/checkpatch 与 AOD/HBM/loading-effect 已由后续完成，见上）

- [ ] 从 AD296 节点继续移植 gamma / PWM mode2 / big-DC 等剩余序列（AOD/low-power/HBM/loading-effect/UIR/ADFR 已由 `0004`/`0006` 接入）。
- [x] 安装 `dt-schema` 后运行完整 `devices/check` 并处理 schema 告警（已完成；`0020` 修正后 `082c5e5fb` 全部 ok）。
- [x] 处理 `checkpatch` 告警（已完成，见 `notes/patch-hygiene.md` 与 `notes/offline-validation.md`）。
- [ ] 需要真机确认触摸/音频/充电/传感器/摄像头/基带/USB/NFC/IR 等子系统在主线驱动下的实际表现。
- [ ] 生成 PLK110 的 `stock-firmware.sha256` / release 标签，并评估是否上游化。
- [ ] 编写首启诊断脚本与逐模块验收脚本，刷机后直接执行并回填结果。

## 7. 复核方法

如需重新生成面板/固件差异：

1. 解析原厂 `dtbo`：DTBO header 为大端，entry 为 DTB overlay；按 entry 提取后用 `dtc -I dtb -O dts` 反编译。
2. 在反编译结果中定位面板节点，解析 `qcom,mdss-dsi-*` 和 `oplus,*` 命令属性，与驱动生成序列逐条比对。
3. 从内置 DTB 反编译结果提取所有 `firmware-name`，对照私有 tail 与 `stock-firmware` 配置，确认无遗漏。
4. 任何真机结论更新到 `HARDWARE_ADAPTATION.md` 的进度表和本清单的状态栏。
