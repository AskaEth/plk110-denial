# 相机与显示原厂校色数据调查

最后更新：2026-12-25

适用范围：OnePlus 15（PLK110 / infiniti，SM8850 / kaanapali），AD296 面板（BOE，PanelID `0x00670400`）与四摄（IMX906 / OV50D40 / S5KJN5 / IMX709），mainline linux-perpetua + phonewave。

调查方式（全部只读，未修改分区或设置）：

- 运行中的 stock Android：`su -c` 只读查看 `/mnt/vendor/persist`、`/vendor`、`/odm`、`/sys/kernel/oplus_display`，以及 `dumpsys display` / `SurfaceFlinger`；需要解析的文件只复制到 `$TMPDIR` 临时目录，原位置不改动。
- WSL 离线材料：`device-backup/backup/persist.img`、`panel-dtbo/entry0.dts`（DTBO 反编译）、`refs/op15-modules`（vendor display-driver / display-devicetree）、`linux-perpetua`、`phonewave`。
- 设备唯一数据（面板序列号、CameraSN、QR/SN、persist 原始标定二进制）只在临时副本中检查格式，不写入本仓库；本笔记只记录路径、格式、数量、可用性与方法。

对应补丁：`patches/0024-phonewave-phone-display-color.patch`（phonewave，基于 `eb8a16e`；新增主机端 `tools/phone-display-color`，只解码 QDCM JSON 并在需要时输出 DPU 可用的 DRM gamma LUT，按 `panel_id` 选择面板对应的 QDCM 文件，不含任何设备或面板校准数据）。

## 1. 结论摘要

### 1.1 显示（AD296）

- **真正可用的静态显示校色数据在 ODM**：`/odm/etc/display/qdcm_calib_data_AD296_P_3_A0020_dsc_cmd_mode_panel.json`（964 567 B，模型级文件，所有 PLK110 相同）。里面是 23 个 QDCM 模式及 `Common` 公共表：
  - `Common.PostBlendGC`：3 通道各 1280 项伽马修正表；前 1024 项是单调的 10-bit 输入→10-bit 输出表（R/G 最大 1023，B 最大 1001），正好匹配 mainline DPU GC 的 1024 项硬件 LUT；后 256 项为 HPM 附加表（0…约 90），DPU GC 不使用。
  - `Common.PostBlendGamut`：17×17×17（4913 节点）三维色域 LUT，每节点 3 个 12-bit（0–4095）R/G/B 输出值，共 14 739 个数值，R 维最快。
  - `Common.PostBlendIGC`：385 项逆伽马表（预定义 `Rec601`）；各模式另有 `Predefined: "sRGB"`/`"Rec601"` 与 385 项元数据。
  - `qdcm_sRGB`/`qdcm_P3` 与所有 HDR 模式显式启用 GC/Gamut/IGC；AD296 的 PCC（3×3 CTM）、DE、Dither、PA（记忆色）在 JSON 中均为关闭。
  - **待确认**：当前 stock 的 SurfaceFlinger 颜色模式为 SRGB（7），`DisplayColorSetting` 显示 303，对应 JSON 里的 `DefaultSRGB`（intent 303），但该模式在 JSON 中 GC/Gamut/IGC 为关闭。因此 stock 日常 SDR 路径究竟由 `Common` 表还是 OPlus displaycolorfeature 生效需实测确认；`Common.PostBlendGC` 仍是唯一可直接对应主线 DPU GC 的实测伽马表。
- **主线无需新内核补丁即可应用 GC 与 CTM**：`linux-perpetua` 的 `sm8750_dspp_sblk` 已定义 PCC 与 GC 两个 DSPP 子块（`drivers/gpu/drm/msm/disp/dpu1/dpu_hw_catalog.c:428-433`），`dpu_crtc.c:2116-2119` 在 `gc.base` 存在时调用 `drm_crtc_enable_color_mgmt(crtc, 0, true, 1024)`，即 CRTC 暴露标准 DRM `CTM` 与 1024 项 `GAMMA_LUT`；`dpu_crtc.c:839-871` 把每项按 10-bit 写入 GC。`patches/0024` 的 `phone-display-color --gamma-lut FILE` 会输出可直接加载的 `struct drm_color_lut[1024]`（每项 `r/g/b/0` 的 10-bit 值左移 6 位）。
- **逐面板数据在 persist，属于设备私有**：
  - `/mnt/vendor/persist/display/demura_config_<panel-hash><bin-id>` 共 5 个（每个 5 301 784 B）、`demura_merged_config_*`（7 680 B）、签名/公钥/校验日志、`demura_product_info.json`、`panel_id`（时间戳字符串）。文件头为 LE u32 `0x4d555241`（"MURA"）、u16 版本 3、u16 bin ID；5 个 bin 与 `BinNum: 5` 对应；数据区尺寸与 636×2772×3（1272 半宽 × 2772 × 3 通道）吻合，属于面板 mura 补偿表，不能提交到公开仓库。
  - `/mnt/vendor/persist/display/Loading_ON_*.odf` 共 5 个（各 510 B，变体 1/2 × 2nit/100nit/max）：4 B 标量 `1.0f` + 21 组（3×u32 RGB 码 + 3×float RGB 亮度 nits）+ 2 B 校验；覆盖白 255、灰 224…0（步长 32）与 Y/C/G/M/R/B 各两档，是面板 loading-effect/APL 相关亮度标定，同样按面板唯一处理。
- **厂商静态配置只在 vendor 镜像**：`/vendor/etc/display_apollo_list_AD296...xml`、`spr_cfg_*`、`ltm_config_*`、`/vendor/etc/displayconfig/display_id_*.xml`（122 点 `screenBrightnessMap`，实测亮度曲线到约 800 nits）以及 `refs/op15-modules/.../display-devicetree/oplus/panel/dsi-panel-AD296-P-3-A0020-*.dtsi`。后者含 loading-effect 页 1E/1F 命令、`oplus,pwm-switch-config = <0x06000067>`，而 `dsi-panel-gamma-compensation-command` 仍是全零占位。

### 1.2 相机

- **persist 每机标定齐全但为私有/未文档化格式**：`/mnt/vendor/persist/camera/` 有 4 颗摄像头的 EEPROM 镜像（主/长焦各 32 767 B、超广角 16 383 B、前摄 8 447 B）及 `rear_*_camera_eeprom_data.bin` 镜像副本、AF/对焦 DAC、模组信息与二维码、LED、立体视觉/防抖、光谱与 ToF 等标定。原始文件与二维码/SN 都不得公开。
  - EEPROM 头之后（四颗均在 `0xd0` 起）可识别出 17 列镜头阴影（LSC）节点：每节点 5 字节 = 4 个低 8 位 + 1 个高 2 位打包字节（4 路 10-bit，约 0–1023），首行/次行呈对称的亮度渐变；行间及后续还有多个标定块与分隔字节，完整布局与各光照分块仍需对照厂商 HAL 或实测确认。
  - 主摄 QSC 在 `eeprom_infinitimain_eeprom.bin` 偏移 `0x2210`、长度 `0xc00`（3072 B），对应 DTBO `qsc_reg_addr = <0x2210>`、`qsc_data_size = <0xc00>`、`write_qsc_addr = <0x1000>`、`eeprom_slave_addr = <0xa0>`；主线 `imx906.c:67-69,1975-2004` 通过 DTS `qsc@2210` nvmem cell 读取并在 remosaic 模式写入 sensor `0x1000`（`imx906.c:1702-1705`）。其余三摄 DTBO 无 QSC 配置，主线 DTS 也只给主摄 `qsc` cell。QSC 是四合一像素灵敏度修正，**不是** CCM/白平衡表。
- **模型级静态调色在 ODM**：`/odm/etc/camera/dng/ColorMatrix1/2_{infinitimain,infinititele,infinitiultrawide}.txt`（各 92 B，9 个浮点的 3×3 相机→XYZ D50 矩阵）、`ToneCurve_*`（256 对曲线点）、`D28HUESATMap_*`/`D65HUESATMap_*`（各 43 200 个数的色相/饱和度表）；`/odm/etc/camera/config/infiniti*`（JSON 调参，含 `SUPER_NIGHT_CCM`、`SUPER_NIGHT_GAMMA/GAMMAY`、`NIGHT_AI_PURERAW_ENABLE_LSC`、`SHADING_TABLE_FIX_NUM_PARAM` 等 104 项）；`CameraHWConfiguration.config`（项目 24831，预映射 `awb_parameter_infiniti*.bin` 等）；`/odm/lib64/camera/` 的 `awb_parameter_infiniti*.bin`（10–46 MB）、`com.qti.tuned.inf*.bin`（4–18 MB）、`lib{aec,af,pd}CustomParam_Cam*.bin` 等 Qualcomm/OPlus 二进制调参。
- **DNG ColorMatrix 不能直接当 braun CCM**：它按 DNG 规范需要 `AsShotNeutral`/`ForwardMatrix` 的完整白平衡与标定流程；直接乘 XYZ→sRGB 得到的矩阵行和不为 1、非对角项过大（物理上不成立）。braun 的 `[[ccm]]` 需要白平衡后的相机 RGB→线性 sRGB 矩阵，应由实测或完整 DNG 流程推导。
- **braun 现状**：`services/camera/braun/src/profile.rs` 的校准文件为 `/etc/braun/<id>.toml`（否则取 `/usr/lib/modules/<release>/braun/<id>.toml`），支持 `role/zoom/rotation/[focus] travel/start/[[locus]] ct,rg,bg/[[ccm]] ct,m[9]/[[shading]] ct,red/green/blue[221]`；`camera.rs:171-221` 固定 `SHADING_COLUMNS=17`、`SHADING_ROWS=13`、`SHADING_NODES=221`；`isp.rs:889-901` 按 mired 插值 CCM。现有 `patches/0019` 只补了 sensor profile 与 role，没有 focus/CCM/locus/shading；本次没有在仓库写入任何设备标定值。

## 2. 显示校色数据

### 2.1 QDCM 校准 JSON（ODM，模型级）

| 项目 | 内容 |
| --- | --- |
| 路径 | `/odm/etc/display/qdcm_calib_data_AD296_P_3_A0020_dsc_cmd_mode_panel.json`（AA601 对应文件 `..._AA601_P_7_A0020_...`，963 875 B） |
| 大小/格式 | 964 567 B，JSON；顶层为面板名、`Common`、`Version: 3`；各模式含 `Applicability`、`DynamicRange`、`WhitePoint: 6500` 及 `PostBlend*` 字段 |
| 编码 | 各 `PostBlend*` 的十六进制字符串是**按字节对交换**后的 UTF-8 JSON（偶数偏移，个别表为保留首字节后奇数偏移），补丁 0024 的工具同时尝试两种；少数字段是直接 JSON 或二进制 blob |
| 模式 | 23 个：SDR（`CWB_NO_effect`、`Standard/Default/Enhance` × `SRGB/P3`、`GameColorEnhance_*`、`qdcm_sRGB`、`qdcm_P3`、`native`）与 HDR（`d65_hdr*`、`dolby_d65_P3`、`hdr_d73*`） |
| 公共表 | `Common.PostBlendGC`：`Custom.0.lutR/G/B` 各 1280 项；`Common.PostBlendGamut`：`Custom.0` 14 739 个 12-bit 值（4913×3）；`Common.PostBlendIGC`：`Predefined.Rec601` 385 项 |
| 模式开关 | `qdcm_sRGB`（sRGB/Standard）、`qdcm_P3`（P3/Standard）和全部 HDR 模式：GC/Gamut/IGC `enable=true`；`DefaultSRGB`/`StandardSRGB`/`DefaultP3` 等：三者 `enable=false`（可能由 OPlus displaycolorfeature 或其他路径接管，见 §1.1 待确认项） |
| 其他后处理 | `PostBlendPCC`、`PostBlendDE`、`PostBlendDither`、`PostBlendPa`（记忆色肤色/天空/植被均 `enable=false`）、`PostBlendGameBlob`/`HdrBlob` 在 AD296 上无需套用；PCC 无可用 3×3 矩阵 |

QDCM 数据由 stock 的 `vendor.qti.hardware.display.color-service` / `libsdm-color.so`（字符串含 `/mnt/vendor/persist/display`、`qdcm_calib_data`、`Calib_Data`、`disp_user_calib_data`）与 `/odm/lib64/libstc_color_feature.so`（PostBlend Gamma/InverseGamma 配置）消费；`libsnapdragoncolor-manager.so` 读取 `/vendor/etc/snapdragon_color_libs_config.xml`。

### 2.2 demura 校准（persist，面板唯一）

`/mnt/vendor/persist/display/`：

| 文件 | 大小/数量 | 说明 |
| --- | --- | --- |
| `demura_config_<panel-hash><bin-id>` | 5 个 × 5 301 784 B | 头 8 B：LE u32 `0x4d555241`（"MURA"）、u16 version=3、u16 bin ID；文件名后缀即 bin ID；数据区符合 636×2772×3 的半宽 mura 表尺寸；5 个 bin 对应 `BinNum: 5` |
| `demura_merged_config_*` | 1 个 × 7 680 B | 合并/打包后的参数块（对应所选 bin） |
| `demura_product_info.json` | 189 B | `TimeStamp`、`CameraSN`、`PannelID`、`ManuTime`、`BinNum`、`CheckSum`；含设备/面板唯一标识，私有 |
| `demura_publickey_*`/`demura_signature_*` | 各 5 个 | ECDSA P-256 公钥（PEM 文本）与签名，用于验证 config 文件 |
| `demura_calib_file_journal_*.xml` | 5 个 × 508 B | 含 Qualcomm 版权头的 `DemuraPanelInfo` 记录；私有 |
| `panel_id` | 25 B | 标定时间戳字符串（不是 DDIC panel ID）；私有 |

消费方（stock）：`vendor.oplus.hardware.displaypanelfeature-service`（字符串含 `/mnt/vendor/persist/display/demura_product_info.json`、`/sys/kernel/oplus_display/panel_id`、`/sys/kernel/oplus_display/spr`、`GetDisplayDemuraConfig`、`SetDisplayDemuraConfig`、`demura btb SN`/`demura camera SN`、`APOLLO_BACKLIGHT`）、`vendor.qti.hardware.display.demura-service`（向 `vendor.qti.hardware.display.demura.IDemuraFileFinder` 提供 config/signature/publickey 路径）与 `/vendor/lib64/libdemura_oem_plugin.so`（Demura XML/dbvgain 解析、按 DBV 的增益处理）。

主线当前：DPU 驱动没有暴露 demura LUT 的 DRM 属性或 DSPP demura 块；`refs/op15-modules/.../display-drivers/msm` 中的 demura 支持属于 Qualcomm SDE 侧（`sde_kms.c` splash demura / `iris` PQ），不在 mainline DPU 路径。因此 demura 只能先作为本地私有数据保留，待后续决定是否实现 DPU/demura 加载。

### 2.3 loading-effect 标定（persist，面板唯一）

`/mnt/vendor/persist/display/Loading_ON_{1,2}_{2nit,100nit,max}.odf`：5 个文件，每个 510 B（`1_100nit`、`1_max`、`2_2nit`、`2_100nit`、`2_max`；变体 1 只有 100nit/max 两档，变体 2 有 2nit/100nit/max 三档）。

格式：4 B `float 1.0`，后接 21 组 24 B（3×u32 小端 RGB 码，后跟 3×float RGB 亮度 nits）以及末尾 2 B 校验。21 组为：

- 全白 255；
- 8 档灰阶 224、192、160、128、96、64、32、0（亮度随档位单调下降）；
- 12 档颜色：Y/C/G/M/R/B 各 255 与 128 两档。

这是按面板亮度点（2nit/100nit/max）测得的 loading-effect/APL 亮度标定，应与 DTBO/`display-devicetree` 的 `qcom,mdss-dsi-loading-effect-*`（页 1E/1F 命令，`dsi-panel-AD296-P-3-A0020-loading-effect.dtsi`）配套使用。主线面板驱动（`0006`）已移植 loading-effect DSI 命令表，但尚无用户态 APL 补偿使用这些 ODF 数据；数据本身面板唯一，保持私有。

### 2.4 厂商静态面板配置与 sysfs

| 路径 | 大小/格式 | 用途/可用性 |
| --- | --- | --- |
| `/vendor/etc/display_apollo_list_AD296_P_3_A0020_dsc_cmd_mode_panel.xml` | 533 567 B | `Levels apollo="primary" range="1162"`，4675 行 `<Level>`，每行 10 个逗号数值（索引、DBV/电平、6 个归一化系数、末列为亮度值，最高 1800 nits）；APOLLO 背光/亮度表，模型级；主线未实现 |
| `/vendor/etc/spr_cfg_AD296_P_3_A0020_dsc_cmd_mode_panel.xml` | 3 258 B | 4 个 SPR 模式的 `SprConfig`（YYGM、2DAvgPhase1、相位/颜色相位偏移、PBA）；模型级；主线面板驱动不配置 SPR（stock 当前 `spr=0`） |
| `/vendor/etc/ltm_config_AD296_P_3_A0020_dsc_cmd_mode_panel.xml` | 1 789 B | LTM（局部对比/背光控制）参数表；模型级；主线未实现 LTM |
| `/vendor/etc/display_apollo_list_AA601...xml`、`spr_cfg_AA601...xml`、`ltm_config_AA601...xml` | 同上 | AA601 对应文件，AD296 不使用 |
| `/vendor/etc/displayconfig/display_id_*.xml` | 2 个 × 7 273 B | `screenBrightnessMap` 122 点（`value`→`nits`，约 1.0–800 nits），density mapping 等；当前显示 ID 对应文件可由 `dumpsys display` 的 `uniqueId` 匹配；模型级，可作为亮度曲线参考 |
| `/vendor/etc/display/DPU*.xml`、`pipe_config_DPU*.xml` 等 | 若干 | DPU 资源配置，不是色彩校准 |
| `/sys/kernel/oplus_display/*` | sysfs | `panel_id` 读为 3 字节 DDIC ID（`67 04 00`）；`spr=0`、`dither=1`、`high_precision_rscc_set=1`、`hbm=0`、`max_brightness=3515`、`adfr_config=0x6e41`、`temp_compensation_config=0`、`pwm_turbo=0`、`pwm_onepulse=0`、`aor=0`、`dim_alpha=0`。`panel_serial_number`、`panel_btb_sn`、`seed`、`dump_info` 等含设备/面板相关信息，私有 |
| DTBO 反编译 `panel-dtbo/entry0.dts` / `AD296_P_3_A0020.dts` | 文本 | `oplus,dsi-panel-gamma-compensation-command` 为全零占位（`entry0.dts` 对应 0004 说明）；`oplus,pwm-switch-config=0x06000067`、`pwm-switch-mode1-states-info=<2 1162 0>`；loading-effect 命令与 vendor dtsi 一致 |

**主线应用方式**：

1. **SDR 伽马（可立即使用）**：用 `patches/0024` 的 `phone-display-color` 从 ODM QDCM JSON 取出 `Common.PostBlendGC.Custom.0` 的前 1024 项，写为 `struct drm_color_lut[1024]`（每项小端 `r,g,b,0`，10-bit 值 `<< 6`）；在合成器或 DRM 工具中设置主 CRTC 的 `GAMMA_LUT` 属性即可由 DPU GC 生效。主线 DPU 对 1024 项按 `drm_color_lut_extract(..., 10)` 取 10-bit，与 QDCM 表位深一致。
2. **CTM（可选）**：DPU PCC 接受 3×3 矩阵，DRM `CTM` 元素为 S31.32 定点、驱动转成 18-bit S3.15（`dpu_crtc.c:811-835`）。AD296 的 QDCM PCC 未启用，JSON 只有 `WhitePoint: 6500`；如后续实测白点/色域偏差，可测出校正矩阵后通过同一 `CTM` 属性加载。
3. **面板内部 gamma**：主线面板驱动的 `gamma_compensation` sysfs（`0004`）仍然发送 DTBO 全零占位序列，不要启用；DPU GC 是独立的 post-blend 路径，不依赖该面板命令。
4. **SPR/LTM/demura/loading-effect**：主线 DPU 目前只暴露 PCC(CTM)+GC(GAMMA_LUT)，没有 IGC、3D LUT、demura、LTM 或 APL 补偿属性；这些表暂不接入。QDCM 的 `PostBlendGamut`（17³）/`PostBlendIGC` 可在以后补 DSPP 子块，或由合成器做 3D LUT 映射。

## 3. 相机校色数据

### 3.1 persist 标定清单（`/mnt/vendor/persist/camera/`，只读可得，均为设备私有/需按字段判断）

| 文件 | 大小 | 格式/内容 | 主线可用性 |
| --- | --- | --- | --- |
| `eeprom_infinitimain_eeprom.bin` | 32 767 B | 模组头 + QR/SN + 多块标定；`0x2210` 起 0xc00 B QSC；`0xd0` 起为 4 通道 10-bit 打包的 17 列 LSC 行（见 §3.2） | 主摄 QSC 已由 `imx906.c` nvmem 读取；LSC 待解析/验证 |
| `eeprom_infinititele_eeprom.bin` | 32 767 B | 同上结构（无 QSC）；含 LSC 与模组标定 | LSC 待解析；其余为私有 |
| `eeprom_infinitiultrawide_eeprom.bin` | 16 383 B | 同上结构（无 QSC） | 同上 |
| `eeprom_infinitifront_eeprom.bin` | 8 447 B | 同上结构（无 QSC）；LSC 行在 `0xd0` 起连续可辨 | 同上 |
| `rear_camera_eeprom_data.bin`、`rear_second_camera_eeprom_data.bin`、`rear_third_camera_eeprom_data.bin`、`front_camera_eeprom_data.bin` | 32 767 / 16 383 / 32 767 / 8 447 B | 与上述 4 个 eeprom 文件头部/大小对应（镜像副本） | 同上 |
| `Rear_camera_info.bin`、`Rear_second_camera_info.bin`、`Rear_third_camera_info.bin`、`Front_camera_info.bin` | 240 / 246 / 238 / 238 B | 文本键值：`SensorName`、`EepromName`、`SensorVersion`、`VCM Id`、`Lens Id`、`QrCode`、`Macro/Inf/Middle Position`、`EFL`、`Macro/Inf Distance` | `Macro/Inf Position` 可生成 braun `[focus] travel`（需按单位换算/方向验证）；`QrCode` 私有 |
| `rear_camera_af_code.json`、`rear_second_camera_af_code.json`、`rear_third_camera_af_code.json` | 464 / 455 / 463 B | JSON：`mCameraId`（2/3/4）、`mModuleInfDac`、`mModuleMacroDac`、`mPhoneInfDac`、`mPhoneMacroDac`、重力/温度补偿、`mQrCode` | 对焦行程/温漂标定来源；设备私有，仅本机使用 |
| `DAC_code.bin`、`mtDAC_code.bin`、`mwDAC_code.bin`、`mtDAC105_code.bin` | 各 8 B | 两个 u16（双/多摄 AF DAC 基准） | 私有，AF 调参参考 |
| `mas_calibration.txt`、`cam_tele_gyro_offset.txt`（及 `_bak`） | 各 85 B | NUL 分隔的 17 个 16-bit 值（OIS/陀螺/磁校准相关） | 私有；主线 OIS/防抖尚未接入 |
| `LEDCalibrationData_back.bin`、`rear_camera_1_dual_led_calibration.bin`、`rear_camera_2_dual_led_calibration.bin` | 各 16 B | u32 + 3×float（LED 颜色/增益校准） | 私有；闪光灯白平衡参考 |
| `mwStereoParams*.bin`、`mtStereoParams*.bin`、`stereoParams_aftersale.bin` | 3 230 / 2 578 B | 双摄立体标定（主-超广/主-长焦），/odm 有同名副本 | 私有；braun 未做立体 |
| `spectrum_cali_data` | 2 996 B | JSON：`cali_3000k_data`/`cali_6000k_data`/`cali_gold_*` 全为零，`cali_average_data` 有 28 个非零 gain 值（F1..F8 光谱通道） | 仅光谱传感器（TCS3449）校准，不是相机 CCM/LSC |
| `spectrum_sn.json`、`spectrum_test_data`、`spectrum_sensor_sn.json` | 33 / 1 844 / 10 B | 光谱传感器 SN/测试/校准数据 | 私有 |
| `rear_camera_SN.bin`、`rear_second_camera_SN.bin`、`rear_third_camera_SN.bin`、`front_camera_SN.bin` | 各 23 B | 摄像头 SN | 私有，禁止公开 |
| `master.bin`、`wide.bin`、`tele.bin`、`*_aftersale.bin` | 各 42 B | 文本行（版本、模组 ID、VCM/AF 与 QR 字符串） | 私有 |
| `tof8801_clock_trim.bin`、`tof8801_fac_calib.bin`、`tof_result.json`、`laser_*.txt`、`cam_tele_gyro_offset.txt` | 5–843 B | ToF/激光/防抖标定 | 私有；未接入 |
| `dual_calibration/`、`front_dual_calibration/`、`megvii/` | 空目录 | — | — |

另 `/mnt/vendor/persist/engineermode/test_record/` 有 `DE_MURA_PANEL_TEST`、`DE_MURA_PHONE_TEST`、`LCD_COLOR_TEST`、`LCD_BACKLIGHT_TEST`、`CAMERA_TEST`、`*_FLASH_CALIBRATE_TEST` 等工厂测试记录（测试结果，不是标定表）。

### 3.2 EEPROM 结构要点

- 文件头（约 `0x00–0xcf`）：版本/模组字段、`VCM Id`/`Lens Id`（与 `*_camera_info.bin` 对应）、镜头/对焦相关小端 u16 表；`0xb0` 附近是 QR/模组二维码字符串（私有）；四颗摄像头布局相似。
- 从 `0xd0` 起可解出 **17 列、4 通道 10-bit** 打包的 LSC 节点，每节点 5 字节：

  ```text
  byte0..3 = 通道 0..3 的低 8 位
  byte4    = 通道 0..3 的高 2 位，依次位于 bit0-1 / 2-3 / 4-5 / 6-7
  value[c] = byte[c] | (((byte4 >> (2*c)) & 3) << 8)
  ```

  例如前摄 `0xd0`、主摄 `0xd0` 起的前 3 行可连续解码为左右对称、中心亮边缘暗的平滑 17 点行（值域约 150–1023）；前摄后续行在 `0x125`、`0x17a`、`0x1d0`、`0x225` 等位置延续，到中亮行附近出现个别分隔/标定字节后继续，说明 LSC 表在 EEPROM 中与其它块按行/段交错。**尚未确认**：每颗摄像头有多少组 LSC（按色温/光照索引）、行间分隔符的精确含义、4 通道与 RGGB 的对应关系；在解析器完成并与 stock 效果/实测对照前，不要直接按固定偏移量产。
- 主摄 QSC：`eeprom_infinitimain_eeprom.bin[0x2210:0x2e10]`（3072 B）。`panel-dtbo/entry0.dts:21349-21692` 的 `qcom,eeprom0`/`cam-sensor0` 给出 `enable_qsc_write_in_advance=1`、`qsc_reg_addr=0x2210`、`eeprom_slave_addr=0xa0`、`qsc_data_size=0xc00`、`write_qsc_addr=0x1000`；`linux-perpetua/arch/arm64/boot/dts/qcom/kaanapali-oneplus-infiniti.dts:1306-1342` 的 `eeprom@50` + `camera_main_qsc: qsc@2210` 与之对应。QSC 是 sensor 内部四像素灵敏度修正，不是色彩矩阵，已由主线 `imx906.c` 处理。
- 其余标定块（AWB/CCM/PD/AF 等）在 EEPROM 后的位置与编码未在 vendor OSS 中定义；Qualcomm/OPlus 的 `libmmcamera_*`/`com.qti.sensormodule.*` 与 `awb_parameter_*` 二进制才是其消费方。

### 3.3 ODM/vendor 静态调色（模型级，不是逐机标定）

| 路径 | 格式/规模 | 说明与可用性 |
| --- | --- | --- |
| `/odm/etc/camera/dng/ColorMatrix1/2_{infinitimain,infinititele,infinitiultrawide}.txt` | 各 92 B，9 个逗号浮点 | DNG 3×3 相机→XYZ D50 矩阵（1/2 对应两个标定光源）；无前摄；不能直接作为 braun CCM（需完整 DNG 白平衡/前向矩阵或实测校准） |
| `/odm/etc/camera/dng/{D28,D65}HUESATMap_*`、`ToneCurve_*` | HUESAT 各 43 200 个数；ToneCurve 256 对（2 302 B） | DNG 渲染用色相/饱和度表与色调曲线；模型级参考 |
| `/odm/etc/camera/config/infiniti{main,tele,ultrawide,front}` | JSON，各 20–35 KB | 104 项调参：`SUPER_NIGHT_CCM`（程序默认单位阵）、`SUPER_NIGHT_GAMMA/GAMMAY`、`NIGHT_AI_PURERAW_ENABLE_LSC`、`SHADING_TABLE_FIX_NUM_PARAM`、`TR_SUPPORT_SET_FACECCM_PARAMS`、`HYBRIDRAW_SR_GAMMA_X` 等；模型级，含少量标量/曲线，不等于完整 CCM/LSC 表 |
| `/odm/etc/camera/CameraHWConfiguration.config` | 312 KB 文本 | `[Project Info] Project = 24831`、`SensorNameList`、`[PreMmapRanges]` 列出 `awb_parameter_infiniti*.bin`、`libaec/af/pdCustomParam_Cam*.bin` 等路径与区间；模型级 |
| `/odm/etc/camera/OplusSingleDefault.xml`、`OplusMultiDefault.xml`、`OplusSATPortrait.xml` | 22–34 KB XML | OPlus CHI 管线描述（节点/端口/PruneRule，含 `3DLutPreview`/`3DLutVideo` 开关）；模型级；不含具体 LUT 数据 |
| `/odm/etc/camera/DitherTabU8`、`neon_yuv_LUT_64.bin`、`*_mapxy_33x25.bin`、`distortionParams.bin`、`mtStereoParams*.bin`、`mwStereoParams*.bin`、`video_facelut*.json`、`video_MLFT_Post_*.json` | 6.6 KB–819 KB / 1–2 MB | 抖动、YUV 转换 LUT、畸变网格（33×25×2 float）、立体参数、视频 AI LUT 等；模型级/二进制，braun 目前不使用 |
| `/odm/lib64/camera/awb_parameter_infiniti{main,ultrawide,tele,front}.bin` | 10 657 764–45 693 096 B | Qualcomm AWB 参数二进制（PreMmapRanges 预映射）；模型级，需 QCOM AWB 算法解析；不可直接用于 braun |
| `/odm/lib64/camera/com.qti.tuned.{infmain,inftele,infultrawide,inffront}.bin`、`com.qti.sensormodule.infiniti*.bin`、`lib{aec,af,pd}CustomParam_Cam*.bin` | 0.4–17.7 MB / 3.9–17.8 MB | QCOM/OPlus 调参/模组/3A 参数二进制；模型级；不可直接读成 CCM/LSC |
| `/vendor/lib64/camera/com.qti.tuned.default.canoe.bin` 等 | 1–1.3 MB | QCOM 默认调参（非 PLK110 专用） |

### 3.4 与 braun 的对应关系

- braun 需要的每机数据与来源：
  - `role`/`zoom`/`rotation`：`patches/0019` 已补 role；`zoom` 与 `rotation` 可按 `*_camera_info.bin` 的 EFL/视场或 DT `orientation`/`rotation` 核对。
  - `[focus] travel`/`start`：`Rear_camera_info.bin` 的 `Inf Position`/`Macro Position`/`Middle Position` 及 `rear_*_af_code.json` 的 `mModule*Dac`/`mPhone*Dac` 是逐机对焦 DAC；可在本机生成 `/etc/braun/<id>.toml` 的 `travel`/`start`，并做 AF 扫频验证方向与夹取范围。不要把这些数值写进 `devices/infiniti/boot/tail/` 公共文件。
  - `[[shading]]`：来源应为 EEPROM 的 17×13 四通道 LSC（§3.2）或本机实测；braun 需要 `red/green/blue` 各 221 个增益（通常以中心/最大值为基准取倒数并归一化），并可按多组光照分块提供多个 `ct`。解析器完成前只记录方法，不生成猜测数据。
  - `[[ccm]]` 与 `[[locus]]`：ODM DNG 矩阵不能直接换算为 braun CCM（§1.2）；locus（灰点 R/G、B/G 随色温）与 CCM 需用灰卡/ColorChecker 在至少两个光源（如 2800 K、6500 K）实测，或用完整 DNG 流程推导后验证。`config/infiniti*` 的 `SUPER_NIGHT_CCM` 只是程序占位，不是标定 CCM。
  - QSC 已由内核 `imx906` 处理，无需 braun 配置。
- 现状：braun 在无校准文件时使用灰世界白平衡 + 原始颜色 + 无 LSC（`camera.rs:194-205`），`/etc/braun/<id>.toml` 覆盖 tail 文件。建议本机先补 focus，再测 shading/CCM/locus 后写入私有 `/etc/braun/` 或私有 tail 数据，仓库只保留 role/profile（`0019`）。

## 4. 提取与验证命令

以下命令只读；输出先写入 `$TMPDIR`（Termux 的临时目录），检查完删除，`panel_serial_number`/`panel_btb_sn`/`demura_product_info.json`/`camera/*_SN.bin`/`af_code.json` 不打印到公开日志。

```sh
# 显示：persist 与 vendor/odm 清单（不打印序列号/标定内容）
su -c 'ls -la /mnt/vendor/persist/display /odm/etc/display /vendor/etc/displayconfig'
su -c 'cat /sys/kernel/oplus_display/panel_id; cat /sys/kernel/oplus_display/spr; cat /sys/kernel/oplus_display/max_brightness'

# 取一份临时副本（面板唯一文件留在 $TMPDIR，不提交）
D=$TMPDIR/colormatch; mkdir -p "$D"
su -c 'cat /odm/etc/display/qdcm_calib_data_AD296_P_3_A0020_dsc_cmd_mode_panel.json' > "$D/qdcm_AD296.json"
su -c 'cd /mnt/vendor/persist/display && tar cf - demura_config_* demura_merged_config_* Loading_ON_*.odf' | tar xf - -C "$D"

# 显示：解码 QDCM 并生成 DPU GC 1024 项 DRM gamma LUT（需补丁 0024）
tools/phone-display-color --file "$D/qdcm_AD296.json" --mode qdcm_sRGB --gamma-lut "$D/gc.lut"
# 或直接从 stock Android 读取（只读 SSH；按 /sys/kernel/oplus_display/panel_id 选择：
#   67 04 00 → 匹配文件名中的 AD296，避免与同时存在的 AA601 QDCM 文件混淆）
tools/phone-display-color HOST --mode qdcm_sRGB --gamma-lut "$D/gc.lut"
# 多个候选且 panel_id 未知/无匹配时工具会报错退出，需显式指定 --panel AD296/AA601：
tools/phone-display-color HOST --panel AD296 --mode qdcm_sRGB --gamma-lut "$D/gc.lut"
# 本地模拟多文件选择（不依赖手机）：root 内含 sys/kernel/oplus_display/panel_id 与
# odm/etc/display/qdcm_calib_data_{AA601,AD296}_...json，DISPLAY_COLOR_ROOT 指向该 root
DISPLAY_COLOR_ROOT="$D/mockroot" tools/phone-display-color --local \
  --mode qdcm_sRGB --gamma-lut "$D/gc.lut"
# 校验：8192 B = 1024 × struct drm_color_lut(4×u16)
stat -c '%s' "$D/gc.lut"; xxd -l 32 "$D/gc.lut"

# 相机：persist 清单（只列大小/格式，不输出内容）
su -c 'ls -la /mnt/vendor/persist/camera'
su -c 'for f in /mnt/vendor/persist/camera/eeprom_infiniti*eeprom.bin; do s=$(stat -c%s "$f"); echo "$f $s"; done'

# 主摄 QSC 偏移与长度（只读样本，不打印整表）
su -c 'xxd -s 0x2210 -l 16 /mnt/vendor/persist/camera/eeprom_infinitimain_eeprom.bin'
# 解码一个 EEPROM LSC 节点（5 字节 → 4×10-bit；合成示例，实际从本地文件读取）
python3 - <<'EOF'
b = bytes([0x12, 0x34, 0x56, 0x78, 0x9b])   # 合成字节，非设备数据
v = [b[i] + (((b[4] >> (2*i)) & 3) << 8) for i in range(4)]
print(v)                                      # [786, 564, 342, 584]
EOF

# 当前 stock 颜色模式/亮度映射（只读）
su -c 'dumpsys display | grep -i -E "ColorMode|mActiveColorMode|mNits|mSupportedColorModes"'
su -c 'dumpsys SurfaceFlinger | grep -i -A8 "color modes"'
```

补丁验证（离线）：`git apply --check` 在 phonewave `eb8a16e` 通过；`sh -n tools/phone-display-color` 通过；在临时副本的 AD296 QDCM JSON 上运行 `--mode qdcm_sRGB --gamma-lut` 输出 8192 B，LUT 前 1024 项与源表相等（10-bit 左移 6 位）；模式选择/空模式错误路径已验证。多面板选择用本地模拟 root 验证：同时放置 AA601 与 AD296 两个 QDCM JSON、`panel_id` 为 `67 04 00` 时 `--local` 选中 AD296；`--panel AA601` 选中 AA601；`panel_id` 未映射且有多个候选时报错退出（rc=1）；只有一个候选时自动选中；`panel_id` 为 AD296 但没有 AD296 文件时报错退出（rc=1）。

## 5. 隐私规则

**禁止提交到公开仓库**：

- persist/display：`demura_config_*`、`demura_merged_config_*`、`demura_signature_*`、`demura_publickey_*`（公钥本身虽非秘密，但文件名/内容与面板哈希关联）、`demura_calib_file_journal_*.xml`、`demura_product_info.json`、`panel_id`、`Loading_ON_*.odf`；
- 运行时 sysfs：`panel_serial_number`、`panel_btb_sn`、`seed` 等可能关联面板的字段不要整段粘贴日志；
- persist/camera：全部原始 EEPROM/QSC、`*_camera_info.bin`（含 QrCode）、`rear_*_af_code.json`、`*_SN.bin`、`master/wide/tele*.bin`、`mas_calibration.txt`、`cam_tele_gyro_offset.txt`、`LEDCalibrationData*`、`spectrum_*`、`tof*`、`laser_*`、`*StereoParams*`；`distortionParams.bin`/`*_mapxy_*` 若来自本机测量也不公开；
- 面板/相机二维码字符串、CameraSN、PannelID、IMEI/IMSI/ICCID/MAC 等任何标识。

**可以公开**：文件路径、大小、魔数/头结构、字段名、表项数/位深/范围、模式名、格式说明、无数据的解析/应用工具代码（如 `patches/0024`）、静态 OSS/vendor 配置的路径与用途。需要保存本机原始副本时放在私有 `.summary`/vault（不纳入 git），分析用 `$TMPDIR` 临时副本并在结束前删除；提交前用 `git status` 检查没有临时产物。

## 6. 后续步骤

1. **显示 SDR 校准落地**：用 `patches/0024` 的 `phone-display-color` 生成 `gc.lut`；在 Denial 合成器或 DRM 测试工具中把它设到主 CRTC 的 `GAMMA_LUT`，与 stock 同亮度、同测试图对比灰阶/色块，并用亮度计/色度计测量验证；确认 stock 默认 `DefaultSRGB` 路径是否与 `Common.PostBlendGC` 一致（§1.1）。如果白点或色域偏差明显，再按实测求 3×3 CTM 通过 `CTM` 加载。
2. **braun 本机校准**：
   - 先用 `Rear_camera_info.bin`/`af_code.json` 生成四颗摄像头的 `[focus] travel/start`，在真机验证 AF 扫频；
   - 完成 EEPROM 4×10-bit 17×13 LSC 解析（或在受控光源下实测 shading），转换为 braun `[[shading]]`（17×13，按色温）并先写入私有 `/etc/braun/<id>.toml` 验证；
   - 用灰卡/ColorChecker 在两个以上色温下测 locus 与 CCM，写入私有校准文件；不要把 ODM DNG ColorMatrix 直接当 CCM。
3. **demura / loading-effect**：目前仅有私有原始数据，主线无 DPU 消费接口；如需移植，先研究 `demura_config`（"MURA" v3、5 bin、636×2772×3 数据区与签名验证）和 ODF/loading-effect 状态机，只在本地加载面板对应 bin，不能提交或跨设备共用。`Loading_ON_*.odf` 与 `oplus_display` 的 loading-effect/APL 路径可结合 `0006` 的 DSI loading-effect 命令做后续实现。
4. **QDCM HDR/3D LUT/IGC**：`PostBlendGamut`（17³ 12-bit）与 `PostBlendIGC`（预定义 sRGB/Rec601）暂无主线 DSPP 子块，保留为后续 DPU/IRIS 或合成器 3D LUT 的数据来源；HDR 模式还有 `HdrBlob`/GameBlob，当前不适用。
5. **相机模型调参**：`config/infiniti*` 与 ODM 二进制（`awb_parameter_*`、`com.qti.tuned.*`）属于 QCOM/OPlus 算法格式，主线 braun 不解析；若要复用其中静态 AWB/CCM 趋势，需要先确定文件格式与许可证，且仍不能替代逐机 CCM/LSC 校准。

## 7. 剩余缺口与风险

- **QDCM 生效模式未实测**：JSON 中 `DefaultSRGB`（当前 SF 显示 303）关闭了 GC/Gamut/IGC，而 `qdcm_sRGB`/`qdcm_P3` 开启；需在真机确认 stock 实际生效的表，避免把 `Common` 表当作与 stock 完全一致的默认伽马。
- **DPU 能力限制**：主线 DPU 只支持 PCC+GC（`sm8750_dspp_sblk`），无 IGC/3D LUT/demura/LTM/APL；`GAMMA_LUT`/`CTM` 需由合成器或一个显式的 DRM 设置路径加载，当前仓库尚无自动加载服务（0024 只提供主机端解码/LUT 生成）。
- **面板内部 gamma 占位**：DTBO 的 `oplus,dsi-panel-gamma-compensation-command` 全零，0004 的 `gamma_compensation` sysfs 不要开启；真正面板 gamma 校准可能要通过 DPU GC/实测完成。
- **EEPROM 完整布局未公开**：LSC 只确认了 17 列、4×10-bit 打包格式与前几行；各光照组、行间分隔和后续 AWB/CCM/PD/AF 块未完全反解，需厂商 HAL 参考或逐项对照/实测，不能凭偏移直接产出 braun 文件。
- **DNG ColorMatrix 不是 braun CCM**：缺少 `AsShotNeutral`/`ForwardMatrix`，直接换算结果非物理；不能作为现成 CCM 提交。
- **未验证项**：本次只做静态/只读检查，未在 mainline 真机上加载 GC LUT 或写入 braun 校准；所有数值/格式需真机验证后再使用。
