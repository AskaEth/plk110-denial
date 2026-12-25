# OnePlus 15 (PLK110) — 100% 全硬件 / 全模块适配流程与进度

本文档用于跟踪 OnePlus 15（PLK110，SM8850 / kaanapali / infiniti）在 **Denial Mobile（Linux Perpetua + Phonewave + 官方 init_boot 安装器）** 上的全硬件适配进度。

> 状态只按“有真机证据”更新；仅编译通过或配置存在不算完成。

最后更新：2026-12-24

## 0. 完成定义（Definition of Done）

一个硬件模块标记为 ✅，需要同时满足：

1. 内核/设备树必要驱动已编译进内核或模块，启动日志无对应 probe 错误。
2. 设备节点、sysfs、总线或用户态服务可见并可被 Denial / Phonewave 正常识别。
3. 真实功能测试通过（含输入输出、热插拔/重连等基本场景）。
4. 休眠/唤醒（s2idle）后功能保持可用，或已记录明确的例外。
5. 记录验证命令、结果、日志位置和已知限制；不把私有固件、设备备份或设备专属数据提交到公开仓库。

全机型 100% 适配完成还需满足：以上所有模块通过、无阻塞启动的回归问题、系统可正常升级/回滚、公开文档与实际状态一致。

状态图例：

- ✅ 真机已验证通过
- 🟡 代码/配置已准备好，等待真机验证
- ⚠️ 部分可用或有已知限制
- ⬜ 尚未开始或尚未验证
- ❌ 当前不可用

## 1. 当前总体进度

| 项目 | 状态 | 说明 |
| --- | --- | --- |
| 只读调研与恢复准备 | ✅ | 已确认 PLK110 分区、slot、设备树和关键差异；备份 boot chain / modem / bluetooth / persist / modemst 等并校验 |
| 内核与设备树构建 | ✅ | Linux Perpetua `7.3.10` 构建成功；`prjname=24831`、AD296 面板补丁 `0002`/`0004` 与 dt-binding 补丁 `0005` 已提交到本地 `plk110` 分支；`devices/check`（含 dt-schema）通过 |
| boot.img 打包与静态校验 | 🟡 | 使用 PLK110 原厂 boot 模板生成 `boot.img`，AVB/解包校验通过；尚未真机启动 |
| Denial 通用镜像 | ✅ | `denial-mobile-2026.12.20.zip` 校验并解压，含 `userdata.img`、`init_boot.img`、`flash.sh` |
| AD296 面板核心初始化 | 🟡 | 已从原厂 `dtbo` 提取初始化序列并接入驱动，编译通过；尚未真机验证显示 |
| AD296 AOD / low-power / HBM / gamma / dynamic-float | 🟡 | 补丁 `0004` 已接入 AD296 的 lp1/nolp、aod high/low、ulp、HBM、gamma 占位与 dynamic-float 序列并编译通过；尚未真机验证 |
| AD296 剩余显示特性（loading-effect/UIR、ADFR、timing-switch-compensation） | 🟡 | 补丁 `0006` 已接入精确命令表与可选 sysfs 控制；编译/静态校验通过；尚未真机验证 |
| AD296 PWM mode2 / bigdc / gamma 校准数据 | ⬜ | PWM mode2、big-DC 及真实 gamma 校准数据尚未移植；gamma 当前仅为 DTBO 全零占位，不建议启用 |
| 首启诊断与构建脚本 | ✅ | `scripts/bringup-check.sh`、`docs/FIRST_BOOT_CHECKLIST.md`、`docs/BUILDING.md`、`scripts/build-boot-local.sh` 已就绪并通过脚本语法/端到端静态验证 |
| 全硬件功能验证 | ⬜ | 尚未刷入真机，所有硬件模块均待逐项验证 |
| 公开文档与仓库 | ✅ | 中英文 README、OUTLINE、补丁与本文档整理在 `AskaEth/plk110-denial`（远端只保留脱敏版本） |

当前最近一次构建产物：`boot.img` 已通过 `avbtool verify_image` 与 `unpack_bootimg` 静态验证，大小 96 MiB；真机启动前仍需用户数据备份与确认。

## 2. 全硬件 / 全模块清单

下表按模块列出当前上游/本地准备状态与验证目标。所有“待真机”项目必须在首次启动后有实际日志或功能证据。

### 2.1 启动链、系统基础与存储

| 模块 | 当前状态 | 待做 / 风险 | 验证目标 |
| --- | --- | --- | --- |
| 原厂 ABL / A/B 槽位 | 🟡 | 只在活动槽写 `boot`/`init_boot`；保留另一槽 Android | `fastboot getvar current-slot`、两槽重启测试 |
| FDT handoff（内置 DT） | 🟡 | PLK110 bootargs 为 `oplusboot.prjname=24831`，补丁已加入；需确认启动后确实切换内置 DT | `/proc/device-tree/model`、dmesg 中 handoff 记录 |
| `boot.img` / `init_boot.img` | 🟡 | 用 PLK110 stock boot 模板打包；官方 `init_boot.img` 为通用安装器 | 启动进入安装屏、`fastboot getvar denial-install` |
| 官方 `init_boot` 安装器 / rescue | 🟡 | 根文件系统会写入 `userdata`（无 `denial` 分区），会清空 Android 数据 | 安装屏、卷键进 rescue、`fastboot oem restore boot` |
| 启动动画 / 显示交接 | 🟡 | 依赖面板核心初始化成功 | 启动过程无黑屏卡死，Denial 启动后接管显示 |
| UFS 4.1 / 分区解析 / ext4 | 🟡 | 上游 `devices/infiniti` 已配置；需验证根挂载 | 挂载 `/`、读写与 trim/健康检查 |
| RTC / 时钟保持 | 🟡 | 依赖 PMK8850 SDAM 偏移；需验证跨重启时间 | 重启前后时间一致性 |
| watchdog / panic / pstore / 日志 | 🟡 | ramoops 动态保留内存节点与 debugfs/日志配置已就绪；待真机验证 | panic 恢复、pstore 日志可读 |
| zram / swap / 内存 | 🟡 | Phonewave 提供 zram-swap 服务 | `zramctl`、内存压力测试 |
| Denial 更新与回滚 | 🟡 | 依赖 `phonewave-boot` 的 trial 与保留镜像 | 更新失败自动回滚、`restore boot` |

### 2.2 显示、图形与输入

| 模块 | 当前状态 | 待做 / 风险 | 验证目标 |
| --- | --- | --- | --- |
| 面板 AD296 P-3-A0020 核心点亮 | 🟡 | 已从 `dtbo` 提取 `qcom,mdss-dsi-on-command` 并接入驱动；patch `0004` 已加 AOD/HBM/gamma/dynamic-float 序列；待真机验证 | 开机亮屏、颜色/分辨率正确、无花屏 |
| 面板 AA601 P-7-A0020 兼容 | 🟡 | 保留原 AA601 compat 与初始化路径 | 不影响国际版分支 |
| DSI / DSC / 60–165 Hz | 🟡 | native 4:2:2 DSC 已在真机正常显示（默认刷新率）；`0006` 的 per-rate timing-switch/ADFR 与 60/90/120/144/165Hz 切换尚未逐档真机验证 | `modetest` 列出模式、关键刷新率切换 |
| 背光与亮度 | 🟡 | 沿用现有 DCS 背光控制；需确认 AD296 亮度范围 | 亮度调节、最低/最高亮度 |
| HBM / DC 调光 / gamma / 色彩 | 🟡 | HBM、gamma 占位、dynamic-float（`0004`）与 loading-effect/UIR（`0006`）已接入；PWM/DC mode2、big-DC 与真实 gamma 校准数据待补 | 各亮度与色彩模式验证 |
| AOD / 息屏显示 | 🟡 | AD296 lp1/nolp、aod high/low、ulp 序列已加入 `0004`；`0006` 增加可选 timing-switch-compensation/ADFR 控制；pwm-mode2 AOD 路径待补；未真机验证 | 锁屏息屏、唤醒恢复 |
| HDR / 色彩管理 | ⬜ | 面板节点含 HDR 属性；Denial 合成器侧需验证 | HDR 内容与 EDID/10-bit 输出 |
| GPU Adreno 840 | 🟡 | 需要内核 GPU 驱动 + Mesa/turnip + GPU 固件（已准备 tail 固件） | `glxinfo`/`vulkaninfo`、渲染与 suspend |
| 视频硬件编解码 | 🟡 | 依赖 Venus/视频驱动与固件 | H.264/HEVC/VP9/AV1 解码与编码 |
| DisplayPort over USB-C | 🟡 | 依赖 USB-C/DP PHY 与面板/合成器 | 外接显示器、MST dock |
| 触摸 Synaptics S3910 (SPI) | 🟡 | 上游配置启用 `TOUCHSCREEN_SYNAPTICS_TCM_SPI`；需验证触摸固件加载 | 单点/多点、边缘、休眠唤醒 |
| 电源键 / 音量键 / 组合键 | 🟡 | GPIO/PMIC 按键配置已有 | 按键事件、长按、恢复组合键 |
| 指纹（光学 UFF / SPI） | 🟡 | 内核配置 `OPLUS_UFF_FP`；依赖 QTEE/用户态支持 | 录入、解锁、失败重试 |
| 振动 / 线性马达 | 🟡 | PMIH0108 LRA + `hapticd` | 触感反馈与强度 |
| 手写笔 / 触控笔（若适用） | ⬜ | 手机端通常无此配件；保持上游行为 | 如使用需验证 |

### 2.3 音频

| 模块 | 当前状态 | 待做 / 风险 | 验证目标 |
| --- | --- | --- | --- |
| WCD939x 音频编解码器 | 🟡 | 上游配置与 DT 节点已有 | `aplay -l`、录音与耳机 |
| TFA9865 扬声器功放 | 🟡 | `SND_SOC_TFA9865`、两台功放与 I2C 配置 | 立体声播放、音量、无破音 |
| AudioReach / UCM / 拓扑 | 🟡 | 依赖拓扑与 UCM 配置 | PipeWire/ALSA 播放、录音 |
| 麦克风 / 降噪 | 🟡 | 依赖音频拓扑与 DSP | 通话/录音/回声消除 |
| 通话音路由（callaudio） | 🟡 | Phonewave `callaudio` + 基带音频 | 主听筒/免提/耳机切换 |
| USB-C / DisplayPort 音频 | 🟡 | 内核 DAI link 已加（补丁 `0012`）；topology/UCM 用户态路由待补 | 外接显示器音频路由验证 |

### 2.4 无线连接、USB 与基带

| 模块 | 当前状态 | 待做 / 风险 | 验证目标 |
| --- | --- | --- | --- |
| Wi-Fi WCN7860 (ath12k) | 🟡 | 固件已从 `modem` 分区 `image/peach` 提取并打包；需验证 board/regdb | 扫描、连接、2.4/5/6 GHz、吞吐、休眠重连 |
| Bluetooth WCN7860 (hci_qca) | 🟡 | 已提取 `brhbtfw20.tlv` / `brhbtnv20.bin`；依赖 `radio-addr` | 扫描、配对、音频、休眠重连 |
| NFC NXP SN220T | 🟡 | 上游配置与节点已有；依赖 NFC 固件/服务 | 读卡、开关、nfcpy/服务测试 |
| GNSS / GPS | 🟡 | 依赖 modem QMI location / memshare | 冷/热启动定位 |
| IR 红外发射 | 🟡 | `LIRC` + `IR_SPI` + `oplus,kookong_ir_spi` | 发射与接收设备验证 |
| USB Device / Host / OTG | 🟡 | DWC3 + QMP USB3/DP PHY；需 runtime PM 验证 | ADB/SSH gadget、U 盘、键盘、DP |
| USB PD / 充电协议 | 🟡 | 依赖 USB-C 与充电驱动 | PD 档位、边充边用 |
| Modem X85（QRTR/QMI/MBIM） | 🟡 | `modem` 固件由手机自身分区提供；`dmail/device.toml` 与 `modem=dmail` 已加入 boot tail；待真机验证 | 驻网、信号、SIM PIN |
| 通话 / 短信 / 移动数据 | 🟡 | 基带用户态配置已补入 tail；通话音频仍缺 voice profile 与 `Voice Call` UCM | 主/被叫、短信、上下行数据 |
| SIM / 双卡 / 区域配置 | ⬜ | 固件与运营商配置需按区域验证 | 双卡切换、各卡数据 |
| eSIM | ⬜ | eUICC/modem 侧与用户态服务验证 | 配置文件下载与启用 |
| NFC / 安全元件 / eSE | ⬜ | 视系统服务与固件而定 | 安全支付/读卡场景 |

### 2.5 传感器、电源与散热

| 模块 | 当前状态 | 待做 / 风险 | 验证目标 |
| --- | --- | --- | --- |
| 加速度计 / 陀螺仪 (lsm6dsv) | 🟡 | ADSP + `hexagonrpcd` + `steinerd` | 数据上报、自动旋转、休眠 |
| 磁力计 (ak09919) | 🟡 | 同上 | 指南针/方向数据 |
| 距离 / 屏下色温 (tcs3760) | 🟡 | 同上；环境光由 `wise_rgb` 提供 | 贴近熄屏、亮度联动 |
| 环境光 | 🟡 | 依赖面板点亮后的 `wise_rgb` | 自动亮度响应 |
| Hall / 皮套 / 磁吸检测 | 🟡 | 上游 DT/GPIO 配置 | 开合皮套事件 |
| 电池电量 / 健康 | 🟡 | `oplus,mms_gauge` / `virtual_gauge` | 电量、温度、充电状态 |
| 有线充电 / VOOC / 旁路充电 | 🟡 | `oplus,adsp-voocphy`；SuperVOOC 需原厂兼容验证 | 各档位、旁路供电、限充 |
| 无线充电 NU1669 | 🟡 | 驱动模块在本项目构建中启用；需硬件验证 | 无线充电功率与热管理 |
| 充电限流 / 温度保护 | 🟡 | `SENSORS_QCOM_SPMI_BCL`、热区配置 | 过温/限流策略 |
| 机身温度 / 热管理 | 🟡 | 多路热敏 + 加权热传感器 | 压力测试、降频策略 |
| 振动反馈驱动 | 🟡 | PMIH0108 haptics + `hapticd` | 强度、频率、锁屏反馈 |
| 深睡 / s2idle | 🟡 | 依赖各模块 runtime PM 与固件 | 熄屏待机功耗、唤醒成功率 |

### 2.6 摄像头

| 模块 | 当前状态 | 待做 / 风险 | 验证目标 |
| --- | --- | --- | --- |
| 主摄 Sony IMX906 | 🟡 | `VIDEO_IMX906` + CAMSS + libcamera；启动探测需验证 | 预览、拍照、对焦 |
| 超广角 OmniVision OV50D40 | 🟡 | `VIDEO_OV50D40` | 预览、拍照 |
| 长焦 Samsung S5KJN5 | 🟡 | `VIDEO_S5KJN5` | 3.5x 光变、对焦 |
| 前摄 Sony IMX709 | 🟡 | `VIDEO_IMX709` | 预览、拍照、录像 |
| 对焦马达 AK7375 / DW9719 | 🟡 | 驱动已配置 | 自动对焦 |
| 主摄 EEPROM AT24 | 🟡 | 模组校准数据读取 | 模组信息/校准 |
| 闪光灯 / 手电筒 | 🟡 | `pmh0101-flash-led` / `spmi-flash-led` | 闪光灯、手电筒 |
| 相机 HAL / libcamera 拓扑 | ⬜ | 上游主线相机出流仍需验证/补齐 | 四摄分别出流与切换 |

### 2.7 Android 兼容 / 加密 / 用户态

| 模块 | 当前状态 | 待做 / 风险 | 验证目标 |
| --- | --- | --- | --- |
| Droidloom Android 应用 | ⬜ | 依赖官方镜像与 Android 运行时组件 | 启动、窗口、通知、键盘 |
| Google 服务（如需要） | ⬜ | 由官方镜像对应包提供 | Play Store / 登录 |
| TrustZone 加密 / PIN | ⬜ | 依赖 `phonewave-encryption` / KeyMint 支持 | 重启解锁、恢复密钥 |
| 指纹解锁 / 锁屏 | ⬜ | 依赖指纹驱动与用户态 | PIN+指纹解锁 |
| 手动安装/更新/回滚 | ⬜ | 官方安装器与 `phonewave-boot` | 升级、回滚、恢复 |

## 3. 标准适配流程（每个模块按此执行）

### 阶段 0：只读调研与恢复

入口：设备可进入 bootloader / fastboot，有完整备份。

- 记录型号、当前 slot、bootloader 状态、系统基线。
- 备份 boot chain（`boot`、`init_boot`、`vendor_boot`、`dtbo`）并校验 SHA-256。
- 只读提取 `modem`、`bluetooth`、`persist` 等分区中需要的固件与配置，不写入这些分区。
- 确认是否存在 `denial` 分区；没有则确认授权清空/备份 `userdata`。

出口标准：存在已验证的恢复路径，所有私有材料已放入私有存放位置，未进入公开仓库。

### 阶段 1：设备树与驱动静态适配

- 从原厂 `dtbo` / `vendor_boot` 提取设备相关节点（面板、触摸、传感器、电源等）并对照上游 `devices/infiniti`。
- 只把设备真正需要的差异做成补丁；不引入板级 `of_machine_is_compatible()` 驱动判断、vendor 私有框架或树外模块。
- 更新 DT compatible、Kconfig/Makefile、设备配置片段（如 `devices/infiniti/kernel.config`）。
- 编译 `Image` 与 `modules`，检查无 error/warning，检查 DTB 中节点和 compatible 正确。

出口标准：内核与 DTB 编译通过，DT 节点、驱动 bind 设备和配置项均可在静态检查中确认。

### 阶段 2：boot 镜像与安装介质

- 使用 PLK110 原厂 `boot.img` 作为模板，保持 header/AVB 属性，不放宽分区表。
- 打包 `tail.erofs`（模块、必要的非私有固件与设备配置）；需要时对模块执行 `INSTALL_MOD_STRIP=1`。
- 生成并静态校验 `boot.img`：`avbtool verify_image`、`unpack_bootimg`、DTB 检查。
- 校验 Denial 通用镜像（`userdata.img`、`init_boot.img`、`flash.sh`）。

出口标准：安装文件哈希校验通过，boot 镜像大小不超过分区大小，AVB hash footer 通过验证。

### 阶段 3：首次启动与基础链路

- 刷入活动 slot 的 `boot` / `init_boot`，通过官方安装器写入根文件系统。
- 验证 rescue、SSH、串口/日志、启动动画和 Denial 服务启动。
- 采集首次启动完整日志，确认没有 panics、probe defer 循环或固件加载错误。

出口标准：系统稳定启动到 Denial，能够 SSH 登录，重启/回滚路径可用。

### 阶段 4：按依赖顺序逐模块点亮

推荐顺序：显示 → 触摸/按键 → 存储/根文件系统 → 充电/电池/热管理 → Wi-Fi/蓝牙 → 音频 → 基带/通话/数据 → 传感器/马达/指纹 → GPU/视频 → 摄像头 → NFC/GPS/IR/USB/DP → 休眠/功耗 → Droidloom/加密。

每个模块严格按以下 gate 执行：

1. 内核配置/DT 存在且 probe 成功（dmesg、sysfs、`lsmod`）。
2. 设备节点或服务接口可见。
3. 功能测试通过（含边界场景和错误路径）。
4. 平板/手机差异项单独验证（如有）。
5. 更新本文件的模块状态与验证记录。

### 阶段 5：稳定性、功耗与回归

- s2idle 多次循环、插拔、开关无线电、温控压力测试。
- 关键模块在 suspend/resume 后的恢复。
- 回归：重启、OTA/更新、rescue、回滚、双槽切换。
- 记录剩余问题与可接受的限制，更新已知风险。

### 阶段 6：上游化与文档

- 将可复用的 PLK110 差异拆成最小补丁，向 Perpetua/Phonewave 上游提交 issue/PR。
- 保留私有固件、stock boot 模板和设备备份在私有位置，不进入公开仓库。
- 每次状态变化同步更新本文档、`OUTLINE.md`、英文/中文 README 和相关补丁说明。

## 4. 当前关键差异与已知风险（PLK110）

- **项目号差异**：PLK110 bootloader 为 `oplusboot.prjname=24831`，上游 DT 原只接受 `24863`；已在 `patches/` 提供补丁。需真机确认 FDT handoff 确实生效。
- **面板差异**：PLK110 面板节点为 `AD296_P_3_A0020`（BOE，PanelID `0x00670400`），上游原驱动只有 `AA601 P-7-A0020`。已从 `dtbo` 的 `timing@sdc_fhd_120` 提取 `on-command`，加入 AD296 初始化路径并编译通过；尚未真机验证显示。
  - 当前 AD296 与 AA601 的 off-command、时序、DSC、PHY timings 和 timing-switch 命令一致；
  - on-command 不同，且 60/90/120/144/165 各 timing 的差异集中在 rate 设置命令块；
  - 补丁 `0004` 已接入 AD296 的 AOD / low-power / HBM / gamma 占位 / dynamic-float 序列；补丁 `0006` 已接入 loading-effect/UIR、ADFR min-fps、per-rate timing-switch 与可选 timing-switch-compensation；**PWM mode2 / big-DC / 真实 gamma 校准数据仍未移植**，其中 gamma 序列在 DTBO 中为全零占位，拿到真实校准数据前不要启用。
- **固件基线**：PLK110 `modem` 分区固件哈希与上游 CPH2747 基线不同；`stock-firmware` 只警告不阻止，但应生成 PLK110 自己的 `stock-firmware.sha256`。
- **数据丢失风险**：原厂没有 `denial` 分区，官方安装器会把根文件系统写入 `userdata`；刷机前必须备份并确认。
- **安装器兼容性**：当前使用官方通用 `init_boot.img` 与 `userdata.img`；如后续自建 `userdata.img`，需在独立 Linux 环境按 Phonewave 镜像流程构建。
- **构建环境注意**：`erofs-utils 1.4` 不支持 `-b4096` 时需去掉该参数；模块必须 strip（`INSTALL_MOD_STRIP=1`），否则 tail 超出 boot 分区。
- **上游状态**：官方支持设备表尚未列出 OnePlus 15，安装介质与设备配置仍属于适配中状态；任何真机变化都要有日志与恢复证据。

## 5. 进度日志

### 2026-12-25

- **真机首次启动**：仅刷入 `boot-debug.img`（kernel `7.3.10 #4`，2026-12-24 21:46 CST）+ 官方 `init_boot.img`（未刷 `userdata`），内核与 `init_boot` 正常启动到 rescue shell，Type-C ACM 串口可用；开机第一屏（bootloader splash）之后屏幕花屏（彩色条纹/雪花噪点，隐约可见 UI 轮廓）。原 Android 数据未改动。
- **第一次修复（失败）**：误判为 AD296 厂商 4:2:2 PPS 与主线 RGB 4:4:4 冲突，补丁 `0013-ad296-rgb-dsc-init.patch`（`2afe28eed`）按 AA601 上游方案裁剪初始化并换成 `0x80` RGB PPS，构建身份改为 `AskaEth@perpetua`；真机复测（kernel `#5`，串口全量日志已保存）仍然花屏，`dmesg`/`kms` 显示 DSI 命令模式与 DSC command-mode 配置正常但无效。
- **最终定位**：通过 GitHub 调研（`Freak21227/kernel` `dffa565`/`6e774c5be5`、`Sunshineix/pma120-uefi-build` panel XML）确认 AD296/AA601 原厂 PPS 为 **DSC 1.2 native 4:2:2**，主线 `dsi_populate_dsc_params()` 强制 `convert_rgb=1` 与 4:4:4 RC 表导致主机编码与面板解码不一致；同时 bootloader 留下的暖屏 DDIC 直接初始化会确定性白雪花屏，首次 prepare 需先发 DCS `0x28`(20 ms)+`0x10`(120 ms, HS) 再复位。回退 RGB 补丁，替换为 `0013-ad296-native-422-dsc.patch`（WSL `8500b18ff`）：AD296 使用 `bits_per_pixel=16<<4`、`native_422=1`，`dsi_host` 按 `DRM_DSC_1_2_422`（有效 bpp 查表）生成 PPS，离线生成的 94 字节 PPS 与原厂 `0x81` 完全一致；首次 prepare 增加暖屏下电步骤。详见 `notes/ad296-display-features.md` 第 6 节与 `docs/PITFALLS.md`。
- **重编**：daily/debug 两版镜像已重新构建（kernel `7.3.10`，`AskaEth@perpetua`）并通过 AVB/解包静态校验；`boot-daily.img` SHA256 `82d36503…`、`boot-debug.img` SHA256 `7d69a08d…`。待真机复测花屏是否消除；同时构建脚本已增加多硬件 profile（`profiles/infiniti-universal.conf`）用于 OnePlus 15 通用镜像，详见 `docs/BUILDING.md`。
- **第二次真机（失败）**：刷入 `0013` 镜像（kernel `#6`，2026-12-25 00:53 CST）+ 官方 `init_boot.img`，仍为花屏且更彻底（无 UI 轮廓，中上部偏紫）；串口日志 `串口日志` 出现 `enc35 frame done timeout` / `wait_for_idle ret:-110`，`dsi0_ctrl` 快照显示 `STATUS0=0x5`（CMD engine + MDP busy）、FIFO 全空，DSI 流几何正确但等不到 DPU 压缩数据。
- **第二轮定位（厂商源码对照）**：从 `OnePlusOSS/android_kernel_modules_and_devicetree_oneplus_sm8850`（`oneplus/sm8850_b_16.0.0_oneplus_15`）取得 AD296 panel dtsi 与 `sde_hw_dsc_1_2.c` / `sde_encoder_dce.c` / `dsi_panel.c`，确认 AD296 为 native 4:2:2、`qcom,mdss-dsc-bit-per-pixel=<8>`、`qcom,src-chroma-format=<1>`、topology `<2 2 1>`、链路 1112.6/1363.2 Mbps/lane。厂商在 `drm_dsc_config` 存 8<<4 后在 PPS/寄存器乘 2；主线 DRM 存 16<<4 而 DPU/DSI 仍按下游语义再乘 2，导致 `DSC_MAIN_CONF` bpp 32.0（厂商 16.0）、`initial_lines` 2（厂商 4）、DSI 链路 2.587 Gbps（厂商 1.1126）。
- **`0014` 修复**：新增 `patches/0014-ad296-native422-dpu-dsi-fix.patch`（WSL `3183069e3`，checkpatch 0/0）：`dpu_hw_dsc_1_2.c` 仅对 420 加倍、`dpu_encoder.c` 2 DSC→1 INTF 走 merge initial_lines 且不再二次加倍、`dsi_host.c` 对 422 使用有效 8 bpp、面板 5 档 vtotal 对齐厂商链路率。已重新构建 daily/debug 镜像（daily `7.3.10 #13 (AskaEth@perpetua)`，debug `7.3.10 #7 (AskaEth@perpetua)`）并通过 AVB/解包静态校验：`boot-daily.img` SHA256 `76089a43…`、`boot-debug.img` SHA256 `cdab2f51…`；已放到 Windows `Windows 测试目录`，待真机复测。详见 `notes/ad296-display-features.md` 第 7 节与 `docs/PITFALLS.md`。
- **第三次真机（0014，仍花屏）**：刷入 `0014` 镜像（kernel `#7`）后 `frame done timeout`/`wait_for_idle` 全部消失，DSI `STATUS0=0x0`，确认 DPU→DSI 取帧链路已通；画面仍错乱，屏幕上部呈横向花纹。日志 `串口日志`。
- **`0015` 修复与黑屏排查**：拉取一加 OSS 完整 `display-drivers/msm` 逐寄存器对比，0014 后仅剩 `ENC_DF_CTRL` BIT(12)（`FULL_ICH_PREC`，厂商对 bpc>8 置位）和 `DSC_CFG` BIT(17)（主线命令模式置位）两处差异。首次 0015（`d22c98bfa`）同时补 BIT(12) 并去掉 BIT(17)，真机刷入后全黑屏（无 frame done 超时、DSI 空闲），判定 BIT(17) 在主线命令模式不能去掉；恢复 BIT(17)、保留 FULL_ICH_PREC。真机验证使用带临时参数与日志的调试提交 `045d6de2e`（daily `#16`/debug `#10`），随后整理为最终提交 `e82798fd6` 移除临时 `module_param` 与日志；`patches/0015-dpu-dsc-full-ich-prec.patch` 已更新为干净版本。调试命令记录保留在 `docs/RESCUE_DSC_DEBUG.md`。详见 `notes/ad296-display-features.md` 第 7、8 节。

- **真机成功（显示正常）**：刷入 0015 调试构建（debug `7.3.10 #10` / daily `#16`），无需任何运行时参数，屏幕正常点亮并正常显示；日志显示 `dpu-dsc0/1: mode=0x3 bpp=0x100 lines=4 main_conf=0x205402ca enc_df=0x12bc1004 cfg=0x00023501`，无 frame done 超时/DPU 错误。结论：`FULL_ICH_PREC`（ENC_DF_CTRL bit12）与命令模式 `DSC_CFG BIT(17)` 两者都必须置位。随后移除临时调试参数/日志，重建最终干净镜像：daily `7.3.10 #17`（SHA256 `b653fdbb…`）/ debug `7.3.10 #11`（SHA256 `4ed15b5f…`），并整理文档、补丁与公开仓库。详见 `notes/ad296-display-features.md` 第 9 节。
### 2026-12-24

- 完成设备只读调研、boot chain / 固件 / 持久分区备份并校验。
- 完成 Perpetua `infiniti` 内核配置、`Image + modules` 编译（版本 `7.3.10`），补丁加入 `oplusboot.prjname=24831`。
- 使用 PLK110 原厂 boot 模板生成 `boot.img`，AVB/解包验证通过；整理私有 tail 固件（GPU、WiFi、蓝牙）。
- 校验并解压 Denial 官方 `denial-mobile-2026.12.20` 镜像。
- 补齐 DT 要求的 `qcom/kaanapali/oneplus/infiniti-vendor/vpu40_2v.mbn`（来自原厂 `/vendor/firmware`），更新 tail 并重新生成、静态校验 boot 镜像。
- 生成原厂 `dtbo` vs 上游设备树的差异清单 `DT_DIFF_CHECKLIST.md`，并补出 Phonewave tail 打包遗漏 VPU 路径的补丁 `0003`。
- 并行完成并集成：AD296 AOD/HBM/gamma/dynamic-float 驱动补丁 `0004` + notes；首启诊断脚本 `scripts/bringup-check.sh` 与 `docs/FIRST_BOOT_CHECKLIST.md`（已修复 FDT 路径及告警级别）；脱敏构建脚本 `scripts/build-boot-local.sh` 与 `docs/BUILDING.md`；dt-bindings 扩展补丁 `0005`；静态检查记录 `STATIC_CHECKS.md`。
- `devices/check` 启用 dt-schema 后已通过；重新编译并打包 `boot.img`，AVB 静态校验通过。
- 同步更新进度表：AD296 核心显示、AOD/low-power/HBM/gamma/dynamic-float 标为 🟡（代码就绪待真机），PWM mode2/loading-effect/ADFR/gamma 校准数据标为 ⬜；首启诊断与构建脚本标为 ✅。
- 第二轮并行完成并集成：`0006` AD296 剩余显示特性（loading-effect/UIR、ADFR、timing-switch-compensation、per-rate timing-switch），集成时修复编译问题（`adfr_reg` 改用 `mipi_dsi_dcs_write_var_seq_multi`）后编译通过；`0001`/`0002`/`0003`/`0005` 补丁完成 commit description/Signed-off-by 与超长行清理，checkpatch 全部 0 errors / 0 warnings；`notes/patch-hygiene.md`、`notes/ad296-remaining-display.md` 已入库。
- 重新编译 `Image + modules` 并打包 `boot.img`，`devices/check`（含 dt-schema）与 AVB 静态校验均通过。
- 构建策略更新：每次构建启动镜像默认生成 **daily（日用）** 与 **debug（调试）** 两版，输出 `boot-daily.img` / `boot-debug.img`；debug 版合并 `scripts/infiniti-debug.config`，额外启用 pstore/ftrace/printk caller/更大 log buffer，以及 `CONFIG_USB_F_ACM_CONSOLE`，通过通用 `init_boot` 创建的 `acm.usb0` 把 Type-C USB 端口作为内核串口控制台输出（`console=ttyGS0`）。补丁 `0007` 已加入；daily 版不自动开启 ACM 控制台。
- 按需求调整 debug 的 USB 策略：两个版本保留全部模块，驱动配置一致，开机均自动启用 ACM 串口与 ECM USB 网卡；debug 额外启用 `CONFIG_USB_F_ACM_CONSOLE=y` 将 ACM 注册为内核 console。补丁 `0008` 的延迟分配功能保留为可选（`CONFIG_USB_F_ECM_DEFER`，debugfs 开关 `usb_f_ecm_auto_enable`），但 daily/debug 默认均不启用该延迟。刷机教程见 `docs/FLASHING.md`。
- 从原厂 `dtbo` 提取 AD296 面板节点，比较 AD296/AA601 差异，生成 AD296 核心初始化序列并接入现有面板驱动；增量编译通过，生成 `patches/0002-drm-panel-oneplus-infiniti-Add-AD296-panel-support.patch`。
- 建立中英文 README、OUTLINE 与本进度文档，公开仓库只保留脱敏内容。
- 对照 Denial 官方手册 `install-on-a-phone` 校对 `docs/FLASHING.md`，补充官方安装屏命令边界、SSH 公钥/加密/恢复密钥、系统更新与 Packages 内核回滚细节；通用化槽位、分区、固件校验与自定义镜像更新说明：以 `current-slot` 动态判断槽位、按设备分区表选择 `denial`/`userdata`、保持 bootloader 解锁、启动槽 `modem` 固件校验语义，以及自定义 boot 不在官方签名更新源中。
- 新增 [`CAPABILITY_GAPS.md`](CAPABILITY_GAPS.md)：集中记录基带、蓝牙音频、USB-C DP 音视频及其他方面的能力缺陷、设计限制与未验证项。
- 离线收尾：补丁 `0009`（dt-bindings 允许 ramoops 动态保留内存）、`0010`（pstore/ram 支持动态 reserved-memory 区域）、`0011`（infiniti 增加 stock 布局的 ramoops 节点：2×512 KiB crash dump、256 KiB console、1 MiB pmsg）；补丁 `0008` 改用 debugfs 开关 `usb_f_ecm_auto_enable`，不再使用 module_param；debug 配置不启用该延迟，ACM 串口 console 与 ECM 同时自动启用。`devices/check`（含 dt-schema 与 hygiene）通过；daily/debug 两版镜像重编并通过 AVB/解包静态校验，模块清单一致（各 969 个模块）；`bringup-check.sh` 与 `FIRST_BOOT_CHECKLIST.md` 增加 ramoops / ECM 开关检查。
- 补充 DisplayPort 音频内核链路：补丁 `0012` 在 `sound` 节点增加 `DisplayPort Playback` DAI link（`mdss_dp0` ↔ `q6apmbedai DISPLAY_PORT_RX_0`），checkpatch 与 `devices/check` 通过，两版镜像重编通过 AVB/解包校验；用户态 AudioReach topology 与 UCM 路由待补。 另已完成用户态调研与 OnePlus-15 topology/UCM 草稿（m4 展开及 `alsatplg` 离线编译通过，尚未接入正式镜像/根文件系统），详见 `notes/dp-audio.md`。
- 基带离线补全：`phonewave/devices/infiniti/boot/tail/dmail/device.toml` 与 `phone.conf` 的 `modem=dmail` 已加入工作副本，`phonewave-tail` 检查通过；两版 boot 镜像已重新打包并包含该配置；GNSS 的 OnePlus 15 LOC session 拒绝（`GeneralError`）与通话 voice profile/UCM 列为待适配缺陷。
- 基带补充：新增 `dmail/feature-map` + `oplus-feature-map.service`，启动 modem 前把 `oplusreserve1` 中的 XML `<Feature>` 写入 `/sys/devices/platform/project-info/feature_map`（规避无 IMEI）；同步 PLK110 `stock-firmware.sha256` 并扩展 `required`；`bringup-check.sh`/首启清单改用 `dmailctl` 与 feature_map/rmtfs 检查；内审确认内核/DTS 基带链路无缺口（无需改 DTS，memshare 等下游节点不需要）。
- 上游 PR：`denialwm/linux-perpetua` 提交 PLK110 `prjname 24831`（PR #302）与 infiniti DisplayPort 音频 DAI link（PR #303）；`denialwm/phonewave` 提交 Draft PR #127（infiniti dmail 配置 + `oplusreserve1` feature map 写入）。DP 音频 topology/UCM 草稿因仍需真机确认 speaker/麦克风映射，暂未提交上游。
- **尚未执行真机刷机与硬件验证；AD296 PWM mode2/big-DC 与真实 gamma 校准数据仍需原厂数据/状态机，暂无法离线补齐。**

## 6. 进度更新规则

- 每个模块状态更新必须附带：日期、真机或静态验证方式、关键日志/命令结果摘要、剩余限制。
- 未在真机验证的项目一律保持 🟡/⬜，不提前标记 ✅。
- 公开文档不写入设备序列号、令牌、私有备份路径或本地开发环境细节。
- 任何会写入非易失分区的操作必须先在日志中写出分区、镜像、目标 slot、原因与恢复方法。
