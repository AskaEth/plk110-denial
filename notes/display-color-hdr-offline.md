# Denial 离线调研：显示颜色/色域、HDR 与刷新率适配（M57）

最后更新：2026-12-29（补时效横幅；原离线调研日期 2026-12-28）

> **时效更新（2026-12-29）**：本文是 M57 时点的离线调研，`0031-dpu-restrict-10bit-ubwc-to-vendor-formats.patch` 的“需真机 A/B 确认”已完成：v3（`extroot-v3-build.md`）应用该补丁后真机仍花屏；v4（RGB 全 LINEAR）与 v5a–d 真机仍花屏；v5e/v5f 尚未真机验证。v6 真机 bringup 表明 DRM 绑定真正阻塞是 deferred 的 `mdss_dp0`（`patches/0039` 禁用后 `msm_drm`/`msmdrmfb` 绑定成功，见 [`extroot-v6-build.md`](extroot-v6-build.md) 与 [`extroot-v6-bringup.md`](extroot-v6-bringup.md)）；当前剩余问题是颜色映射仅紫/黑/绿（红色通道像是缺失，灰度正常）、开机动画起始花屏并停在末帧、165 Hz 被 DRM mode validation 剪掉（`AA601_MODE(165,2796)` vsync_start < vdisplay）以及 `audio-codec` 触发 USBSS 断开 USB-C SSD。本文的颜色/HDR/面板能力数据仍有效，正文“需真机 A/B 确认”等表述保留作当时记录。

范围与方法：纯离线只读调查，未接触设备、未刷写、未 push。读取的 WSL 资产（路径以 `$WORKSPACE` 表示）：`images/denial-mobile-2026.12.20/.../userdata.img`（稀疏 4,875,996,288 B，`simg2img` 到 scratch 转 raw 7,745,830,912 B 后用 `debugfs` 检查）、`tmp-m56/{system.journal,denial-settings.json,denial-outputs.conf}`、`device-backup/backup/{dtbo_a.img,persist.img,vendor_boot_a.img}`、`refs/op15-modules`（vendor DPU/DTBO 源码）、`linux-perpetua-v74`（分支 `plk110`，HEAD `96936b752`）、`panel-dtbo/AD296_P_3_A0020.dts` 与仓库既有 `notes/display*.md`、`patches/0022/0024`。所有解包/对比产物只放在 WSL scratch 临时目录，检查后已清理；设备私有标识（面板 ID、序列号、CameraSN、persist 标定内容）不记录。

## 1. 结论摘要

- **当前 v7.4 extroot Denial 桌面花屏的最近因假设**：Denial 在 DSI-1 上选择 `DRM_FORMAT_XRGB2101010`（XR30）+ `DRM_FORMAT_MOD_QCOM_COMPRESSED`（UBWC）direct scanout/underlay；但 stock vendor DPU 的 10-bit UBWC 格式表只有 **ABGR2101010 / XBGR2101010**，XRGB2101010（XR30）在 vendor 表中是 **linear-only**（无 UBWC）。mainline `qcom_compressed_supported_formats[]` 却正好宣告 `ARGB2101010` / `XRGB2101010`、漏掉 `ABGR2101010` / `XBGR2101010`，`mdp_formats_ubwc` 还把 XRGB/ARGB2101010 按 ABGR/XBGR 的元素序映射。Denial 选中了 stock 不支持的 XR30+UBWC 组合，和 boot animation（simplefb 线性 `a8r8g8b8`）正常、deniald 接管后花屏的时间线吻合。
- **已提供补丁 `0031-dpu-restrict-10bit-ubwc-to-vendor-formats.patch`**：按 vendor 表把 10-bit 压缩格式改为 ABGR2101010/XBGR2101010，并删除 XRGB/ARGB2101010 的 UBWC 表项；Denial 的 XR30 modifier 查询会回退到 LINEAR。需真机 A/B 确认（后续已在 v3 真机验证：仍花屏，见文首时效更新）。
- **Denial 用户态没有开关可强制 LINEAR/XRGB/关闭 UBWC**：`outputs.conf` 没有格式/modifier/scanout 字段，`session.conf`/二进制的 `DENIAL_*` 环境变量也没有该开关。可先试 `DENIAL_NO_VULKAN=1`（GLES 路径）做零内核改动的对照；真正强制 linear 需内核格式表补丁。
- **Denial 颜色/HDR 接口完整可脚本化**：`denialctl color ...` 支持 gamut correction、ICC、`.cube` 桌面/单应用 LUT、调色、以及 `color hdr OUTPUT on [WHITE] [srgb|bt2020]`；`settings.json` 的 `color.correction/appLuts/desktopLut/appGrades/desktopGrade/hdr/icc` 对应持久化。当前 DSI 面板没有 EDID，日志显示 `gamut_correction=false icc_profile=false hdr=false desktop_look=false plane_colored=false`，但 `crtc_matrix=true crtc_curves=true`（CRTC CTM + 1024 项 gamma LUT 可用）。
- **HDR 现状**：stock AD296 DT 声明 `qcom,mdss-dsi-panel-hdr-enabled`，primaries 解出为 DCI-P3 + D65，peak 20,000,000 / average 2,000,000 / blackness 4000（按 qcom 10000/nit 单位约为 2000/200/0.4 nit）；mainline msm 未在 DSI connector 上挂 `HDR_OUTPUT_METADATA`、`Colorspace`、`max_bpc`，也没有面板 EDID/HDR sink metadata，Denial 只能显示 SDR。
- **刷新率**：日志 `refresh: the display refused switching to these rates without a modeset ... refused=[144, 120, 90]` 的两个直接原因已定位：(1) `drm_panel_bridge_can_set_refresh()` 要求面板实现 `.set_refresh`，而 `panel-oneplus-infiniti-aa601.c` 没有；(2) `dpu_encoder_can_set_refresh()` 对 command-mode 要求 old/new `mode->clock` 相等、htotal/hsync 相同、仅 vtotal 不同，而现有五个 mode 的 `vtotal*fps` 取整后时钟各不相等（60: 499239、90: 499199、120: 499318、144: 611784、165: 611736 kHz）。**补丁 `0031-panel-ad296-modeset-free-refresh-switch.patch`** 统一同一 link profile 的时钟（499258 / 611710 kHz，对应 stock 1112.6 / 1363.2 Mbps/lane）并实现 `.set_refresh`/`.can_set_refresh`。60/90/120 之间、144/165 之间可无 modeset 切换；跨 profile 切换会改变 DSI link 速率，仍需完整 modeset。
- **stock 校准数据**：`persist.img:/display` 有签名 demura 校准（5 份 5.3 MB `demura_config_*` + 7,680 B merged config + 公钥/签名）和 `Loading_ON_*.odf` 等；vendor SDE 有 DSPP demura 支持，mainline DPU **没有** demura，且不读取 persist。DTBO 的 gamma-compensation 命令 payload 全为 0 占位（vendor dtsi 同样），真实校准值不在 DT；不要启用 `gamma_compensation`。

## 2. 当前 v7.4 extroot Denial 花屏：证据与根因假设

### 2.1 启动日志证据（`tmp-m56/system.journal`，systemd 262 journal 含 keyed_hash 标志，host journalctl 249 不识别，按 strings 提取 MESSAGE）

- `simple-framebuffer fc800000.framebuffer: format=a8r8g8b8, mode=1272x2772x32, linelength=5088`，`simplefb registered!`；boot animation 路径正常。
- `panel-oneplus-infiniti-aa601 9ac0000.dsi.0: panel model: AD296`；`msm_dpu ... dpu hardware revision:0xd0000000`；`[drm] Initialized msm 1.13.0`；`msm_drmfb frame buffer device`；无 DRM error。
- deniald：`connected KMS output output="DSI-1" ... width=1272 height=2772 refresh_millihz=60000 configured_refresh_millihz=60000 vrr_enabled=false`；scale 2.0。
- `denial_kms::kms_state: scene imported output-local scanout directly; retaining direct Flutter pool format=DrmFormat { code: DrmFourcc(XR30), modifier: Qcom_compressed }`
- `allocated output pool output=DSI-1 format=DrmFourcc(XR30) scanout=Some(DrmFormat { code: DrmFourcc(XR30), modifier: Qcom_compressed }) scene=None gamut_correction=false icc_profile=false hdr=false desktop_look=false plane_colored=false crtc_matrix=true crtc_curves=true`
- `lazily allocated hardware underlay buffer output="DSI-1" format=DrmFormat { code: DrmFourcc(XR30), modifier: Qcom_compressed } underlay_bytes=14680064`；`TEST_ONLY accepts direct DrmFourcc(XR30) Qcom_compressed 1272x2772 ... overlays=[70] underlay=true`。
- `WARN deniald::output_scheduler::refresh_switch: refresh: the display refused switching to these rates without a modeset output="DSI-1" refused=[144, 120, 90]`
- `deniald::gamma_control: registered DRM gamma-LUT control output="DSI-1" gamma_size=1024`

### 2.2 主因假设：XR30 + UBWC 是 stock 不支持的 10-bit 组合

证据（vendor 源码 `refs/op15-modules/vendor/qcom/opensource/display-drivers/msm/sde/sde_formats.c`，与 mainline `linux-perpetua-v74` 对比）：

- Vendor `sde_format_map_ubwc[]`（压缩/UBWC 表）10-bit RGB 只有 `ABGR2101010`、`XBGR2101010`（元素序 `[C2_R_Cr, C0_G_Y, C1_B_Cb, C3_ALPHA]`，alpha_enable=true，`SDE_FORMAT_FLAG_DX | COMPRESSED`）。`XRGB2101010` 只在 linear 表 `sde_format_map` 中出现（`SDE_FETCH_LINEAR`，sde_formats.c:390）；`ARGB2101010` 也不在 UBWC 表。
- Mainline `drivers/gpu/drm/msm/disp/dpu1/dpu_plane.c:61` `qcom_compressed_supported_formats[]` 10-bit 项是 `DRM_FORMAT_ARGB2101010`、`DRM_FORMAT_XRGB2101010`，**没有** `ABGR2101010`/`XBGR2101010`；`mdp_format.c` 的 `mdp_formats_ubwc[]` 却把 XRGB2101010/ARGB2101010 用与 ABGR/XBGR 相同的元素序加入。结果是 Denial 查询 XR30 的 modifier 时得到 `Qcom_compressed` 并被接受，而 stock 硬件/参考表并不支持该压缩组合。
- 其他 UBWC 6.0 配置逐项对比后**一致**，不是全局 UBWC 初始化错误：Kaanapali 使用 `ubwc_6_0_hbb16`（`ubwc_config.c`），`msm_mdss_6x_setup_ubwc()` 写 UBWC_STATIC swizzle 0x6 | hbb(16-13=3)<<4 | BANK_SPREAD(bit3, 对应 vendor `qcom,sde-ubwc-static=<1>` 的 bit3) | MACROTILE bit12，UBWC_CTRL_2 version tag=5，PREDICTION_MODE=1；SSPP `SETUP_UBWC` 对 RGB DX 写 `BIT(30)|BIT(31)`，与 vendor `sde_hw_sspp_setup_ubwc()` >= UBWC 5.0 分支一致；DTBO `qcom,sde-highest-bank-bit = <0x08 0x03 0x07 0x02>` 按 DDR type 选择后 hbb=3，与 mainline `16-13` 等价。
- 因此优先用补丁 `0031-dpu-restrict-10bit-ubwc-to-vendor-formats.patch` 让 XR30 modifier 查询落到 LINEAR；这同时保留 vendor 支持的 ABGR/XBGR 10-bit 和 8-bit UBWC，影响面小。

### 2.3 排除项与仍待硬件验证

- 不能离线断定花屏一定由 UBWC 引起：也可能是 DPU takeover（bootloader MDP → msm_dpu）、linear XR30 路径、DSC/4:2:2、或 Denial 的 Stagecraft/Vulkan 直写路径问题。journal 中 `TEST_ONLY` 接受说明 KMS 状态校验通过，不是格式参数错误。
- 若 XR30 改 LINEAR 后仍花屏：下一步可把 `DRM_FORMAT_XRGB8888`/`ARGB8888` 也从 `qcom_compressed_supported_formats[]` 去掉（强制 Denial XR24 也走 LINEAR），或临时用 `DENIAL_NO_VULKAN=1`/`DENIAL_RENDER_AHEAD=0` 改变渲染与 scanout 路径；这两种诊断未包含在 0031 补丁中。
- `persist` demura 校准/加载缺失只影响均匀性/色彩精度，不会产生整屏花屏；boot animation 正常也说明面板 DSC 基本链路可用。

## 3. Denial 根文件系统离线分析（userdata.img）

### 3.1 启动链路与配置文件

- systemd unit：`/usr/lib/systemd/system/denial.service`（`Type=simple`、`TTYPath=/dev/tty1`、`Environment=XDG_SESSION_TYPE=wayland`、`DENIAL_SHELL_PROFILE=mobile`、`DENIAL_CPU_PLACEMENT=1`、`DENIAL_UI_CPU_MIN=1024`、`DENIAL_RENDER_AHEAD=1`、`ExecStart=/usr/bin/denial-session`、`AmbientCapabilities=CAP_SYS_NICE`）。
- Drop-in：`/etc/systemd/system/denial.service.d/user.conf` 设置 `User=denial-setup`、`Group=denial-setup`、`XDG_RUNTIME_DIR=/run/user/961`、`DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/961/bus`、`DENIAL_FIRST_USER_HELPER=/usr/lib/phonewave-system/first-user`。新增 drop-in（如 `/etc/systemd/system/denial.service.d/10-display-debug.conf`）可用 `Environment=...` 追加变量。
- `/usr/bin/denial-session`：解析 `DENIAL_SESSION_CONFIG`（默认 `/etc/denial/session.conf`）并在运行时 `source "$CONFIG_FILE"`（脚本 452-455 行）；所以 `/etc/denial/session.conf` 不是纯注释文件，可直接放 `export VAR=...`（脚本中变量带默认值，注意用 `:=`/`:-` 语义）。
- 输出配置解析：`DENIAL_OUTPUT_CONFIG` > `$HOME/.config/denial/outputs.conf`（存在时）> `/etc/denial/outputs.conf`；可写普通文件作为实时 state，只读文件/符号链接作为 declarative source 同步到 `$XDG_STATE_HOME/denial/outputs.conf`（通常 `/var/lib/denial-setup/.local/state/denial/outputs.conf`）；系统配置的 drop-in 目录 `/etc/denial/outputs.conf.d/*.conf` 会按 C 顺序合并，后出现的同名 output/setting 覆盖前面的。`deniald` 通过 `--output-config` 接收最终路径。
- `DENIAL_DRM_DEVICE`/`DENIAL_RENDER_DEVICE` 自动发现 `/sys/class/drm`；`DENIAL_DISPLAY_WAIT` 默认 30 秒等待有连接输出的 card。
- 默认 settings 模板 `/var/lib/denial-setup/.config/denial/settings.json`（`version: 30`, `revision: 1`，1598 B）；M56 实机抓取的用户 settings（`tmp-m56/denial-settings.json`，322 B，`revision: 2`）只有 `appearance`/`apps`/`lockScreen`/`power`，没有 color 覆盖项，因此采用默认 `color.correction=true`、`color.hdr={}` 等。journal 显示监听路径 `/var/lib/denial-setup/.config/denial/settings.json`。

### 3.2 `outputs.conf` schema（来自 `/etc/denial/outputs.conf` 模板 + denial-session 合并逻辑 + deniald parser 字符串）

- 连接器位置：`<connector>=X,Y[,REFRESH_HZ]`（例如 `eDP-1=0,0`；可选第三项为 Hz，非 mHz）。
- `mode=NAME,WIDTH,HEIGHT,REFRESH_MILLIHZ`（精确 mode；刷新率单位是 mHz，60000 = 60 Hz）。
- `scale=NAME,SCALE`（支持 fractional scale，如 `scale=eDP-1,1.5`）。
- `transform=NAME,normal|90|180|270|flipped|flipped-90|flipped-180|flipped-270`。
- `disabled=NAME`；`vrr=NAME`；`scrolling_axis=NAME,axis`（合并逻辑列出，模板未给示例）。
- `primary=NAME`；`system_bar=top|bottom,THICKNESS[,NAME]` 或 `system_bar=hidden`；`maximize_padding=N`。
- 无 connector 条目时，Denial 自动发现已连接输出、自动布局，并选择每个原生分辨率下最高刷新率模式。
- parser 报错字符串同时确认重复项/未知 connector/空输出名等校验；不支持格式/modifier/UBWC/direct-scanout 字段。

### 3.3 `session.conf` 与二进制 `DENIAL_*` 环境变量（显示相关）

- `session.conf` 注释/launcher/二进制确认：`DENIAL_DRM_DEVICE`、`DENIAL_RENDER_DEVICE`、`DENIAL_DISPLAY_WAIT`、`DENIAL_SESSION_CONFIG`、`DENIAL_SYSTEM_OUTPUT_CONFIG`、`DENIAL_OUTPUT_CONFIG`、`DENIAL_NO_PREDECESSOR`、`DENIAL_NO_VULKAN`、`DENIAL_COMPOSER_CATCH_UP=copy|redraw`、`DENIAL_REFRESH_FLOOR=<hz>`、`DENIAL_XWAYLAND_SCALE_MODE=fractional|integer`、`DENIAL_RENDER_AHEAD=0|1`、`DENIAL_SHELL_PROFILE=mobile|desktop`、`DENIAL_FLUTTER_BUNDLE`、`DENIAL_NO_RT`、`DENIAL_POLKIT_AGENT`、`DENIAL_RUST_LOG`、`LIBGL_ALWAYS_SOFTWARE` 等；模板说明 `DENIAL_NO_VULKAN=1` 让 shell 与输出帧都用 GLES 渲染，`DENIAL_COMPOSER_CATCH_UP=redraw` 改为重画而不是复制上帧变化区，`DENIAL_REFRESH_FLOOR=60` 限制 fullscreen 内容自动降低刷新率的下限（只有在面板支持 modeset-free 切换时生效）。
- 二进制字符串还出现内部诊断变量：`DENIAL_PLANES`、`DENIAL_NO_HARDWARE_CURSOR`、`DENIAL_VULKAN_FORCE_FALLBACK`、`DENIAL_VULKAN_VALIDATION`、`DENIAL_COMPOSER_UNSPECIALIZED`、`DENIAL_COMPOSER_NO_PINS`、`DENIAL_COMPOSER_GPU_TIMING`、`DENIAL_OUTPUT_FRAME_TRACE`、`DENIAL_RENDER_AUDIT`、`DENIAL_STAGECRAFT_FRAME_LOG` 等；但镜像文档/模板**没有**给出能强制 LINEAR/XRGB 或关闭 UBWC/direct scanout/underlay 的变量或取值，`DENIAL_PLANES` 语义无法从已发布脚本确认，不建议作为正式修复依赖。
- `DENIAL_NO_VULKAN=1` 是唯一有模板文档、且可能改变 scanout 池/渲染路径的零内核改动对照项；可在 `/etc/denial/session.conf` 加 `export DENIAL_NO_VULKAN=1`，或 systemd drop-in `Environment=DENIAL_NO_VULKAN=1`。修改后从 journal 看是否仍出现 `format=DrmFourcc(XR30), modifier: Qcom_compressed`。

### 3.4 `settings.json` 的 color 设置 schema

默认模板 color 对象：

```json
"color": {
  "appGrades": {}, "appLuts": {}, "correction": true,
  "desktopGrade": null, "desktopLut": null, "hdr": {}
}
```

从 deniald/denial-settings 的序列化/报错字符串可确认：
- `color.correction`：布尔，自动 gamut correction（无 EDID 的 DSI 面板上日志显示 `gamut_correction=false`）。
- `color.desktopLut`（string，`.cube` 路径）、`color.appLuts`（map app_id → LUT）；`color.desktopGrade`、`color.appGrades`（per-app grade，`GradeParams` 3 字段：`saturation`/`temperature`/`gamma`）。报错提示 `color.appLuts exceeds <N> apps`、`color.appGrades exceeds <N> apps`。
- `color.hdr`：map output → `HdrMode`（struct 2 字段；`color.hdr exceeds <N> outputs`，含 `SDR white ... is outside ... cd/m²` 校验）。
- `color.icc`：map display → ICC profile 路径（`color.icc exceeds <N> displays`；denialctl `color icc` 可管理）。

### 3.5 Denial 颜色/HDR/刷新 hooks（日志字段与字符串）

- `denial_kms::kms_state` 输出池状态字段：`format/scanout/scene/icc_profile/hdr/desktop_look/plane_colored/crtc_matrix/crtc_curves`；当前值 `crtc_matrix=true crtc_curves=true` 对应 mainline DPU 的 CRTC CTM + gamma LUT；`plane_colored=false` 对应 mainline DPU 没有 plane color pipeline 属性。
- 颜色相关日志/字符串：`scaled + strip BT601 BT709 BT2020 Stagecraft ...`、`Gamma 2.2 both ways keeps neutrals exact; only the gamut moves`、`gamut_correction`、`desktop_look` 等；Settings UI 字符串有 “Color profile / output-icc / Choose an ICC profile / Gamut and tone curves measured from its lookup table / The display shows HDR; the profile applies in SDR / This display has no gamma table for its calibration curves / Color correction is off.”。
- HDR 实现：Denial 日志 `switched the display signal SDR/BT.2100 PQ/bt2020`；错误串 `the connector has no HDR_OUTPUT_METADATA or Colorspace`、`the display did not take the HDR signal; showing SDR`、`is not a connected HDR display`、`HDR metadata blob has the wrong type`。即 Denial 依赖 connector 的 DRM `HDR_OUTPUT_METADATA` + `Colorspace` 属性发送 BT.2020 PQ 信号。
- 刷新切换：`refresh: rates the output switches between without a modeset`、`refresh: output switched without a modeset`、`refresh: the display refused switching to these rates without a modeset`；`DENIAL_REFRESH_FLOOR` 仅过滤目标刷新率是否在允许集合内。

### 3.6 离线准备好的设备端命令/配置（未执行，待真机）

以下命令仅作为后续真机验证步骤记录，本次未执行：

- 查看当前状态：`denialctl status`、`denialctl outputs`、`denialctl color`、`denialctl color hdr`、`denialctl color icc`、`denialctl color apps`（需要 `XDG_RUNTIME_DIR`/`DENIAL_SOCKET`，在 denial-setup 会话中）。
- 颜色配置：
  - `denialctl color correction [on|off]`
  - `denialctl color icc DSI-1 load /path/to/ad296-p3.icc` / `denialctl color icc DSI-1 clear`
  - `denialctl color lut load /path/to/desktop.cube` / `denialctl color lut clear`
  - `denialctl color app APP_ID lut load FILE` / `clear`
  - `denialctl color tune`
  - `denialctl color hdr DSI-1 on 203 bt2020`（或 `srgb` 兼容面板把 BT.2020 PQ 当 sRGB 显示；默认白点 203 cd/m²）；`denialctl color hdr DSI-1 off`。
- 花屏 A/B（用户态）：在 `/etc/denial/session.conf` 加 `export DENIAL_NO_VULKAN=1`（或 systemd drop-in `Environment=DENIAL_NO_VULKAN=1`），重启 denial；对比 journal 里 `output pool` 的 `format/modifier` 与画面。可同时试 `export DENIAL_RENDER_AHEAD=0`、`export DENIAL_COMPOSER_CATCH_UP=redraw`。
- 花屏 A/B（内核）：把 `0031-dpu-restrict-10bit-ubwc-to-vendor-formats.patch` 应用进 `linux-perpetua` 重新构建 boot、启动后确认 journal 中 output pool 不再是 `XR30 + Qcom_compressed`（应为 `XR30 + Linear` 或 `XR24`），对比画面；若仍花屏再试 `XRGB8888` 也禁用压缩/`DENIAL_NO_VULKAN`。（历史记录：v3 已执行并仍花屏；当前路径见 [`extroot-v6-bringup.md`](extroot-v6-bringup.md)。）
- 刷新率：应用 `0031-panel-ad296-modeset-free-refresh-switch.patch` 后，从 journal 检查 `refresh: rates the output switches between without a modeset` 是否包含 90/120（同一 link profile）；在 `/etc/denial/session.conf` 可加 `export DENIAL_REFRESH_FLOOR=60`；启动固定 mode 可在 `/etc/denial/outputs.conf.d/10-panel.conf` 写 `mode=DSI-1,1272,2772,60000`（或 120000/144000 做对照，启动即一次性 modeset）。

## 4. Stock AD296 颜色/Gamma/HDR/刷新能力（DTBO / persist / vendor）

输入：`device-backup/backup/dtbo_a.img` 解出的面板节点 `qcom,mdss_dsi_panel_AD296_P_3_A0020_dsc_cmd`（工作区 `panel-dtbo/AD296_P_3_A0020.dts`）；vendor OSS `refs/op15-modules/vendor/qcom/opensource/display-devicetree/oplus/panel/dsi-panel-AD296-P-3-A0020-{common,dsc-cmd,loading-effect}.dtsi`；`persist.img`（ext4，只读检查）；`vendor_boot_a.img`（只列 ramdisk，与显示色校准相关的面板数据未在 ramdisk 中找到额外内容）。

### 4.1 HDR

- DTBO：`qcom,mdss-dsi-panel-hdr-enabled`；`qcom,mdss-dsi-panel-hdr-color-primaries = <0x3d13 0x4042 0x84d0 0x3e80 0x33c2 0x86c4 0x1d4c 0xbb8>` = `<15635 16450 34000 16000 13250 34500 7500 3000>`；peak `0x1312d00` = 20,000,000；average `0x1e8480` = 2,000,000；blackness `0xfa0` = 4000。注释提示为通过 Android `PerformanceClassTest#testDisplayHdr`。
- 换算：8 个 primaries 值按 qcom 常见 1/50000 xy 单位解出 white D65 `(0.3127, 0.3290)`、R `(0.680, 0.320)`、G `(0.265, 0.690)`、B `(0.150, 0.060)`，即 **DCI-P3 + D65**；peak/avg/blackness 按 qcom 10000/nit 单位约为 **2000 / 200 / 0.4 cd/m²**（该单位换算是依据 qcom 惯例的推断，需 HDR 真机/仪器确认）。
- DT 中没有 HDR 专用 DDIC 命令；`qcom,mdss-dsi-hbm-max-command = 39 00 00 00 00 00 03 51 10 ed`、`hbm-exit-max = ... 51 0f fe` 已经由 0004 的 `hbm` sysfs 实现。主line 面板驱动设置 `dsi->format = MIPI_DSI_FMT_RGB101010`、DSC 10bpc/native 4:2:2（0004/0013–0015），具备 10-bit 输出通路。
- 主line缺口：`msm_dsi_manager_connector_init()`（`drivers/gpu/drm/msm/dsi/dsi_manager.c:489`）只挂 `vrr_capable`（非 cmd mode）；全 `drivers/gpu/drm/msm` 搜索不到 `HDR_OUTPUT_METADATA`/`Colorspace`/`max_bpc`/`hdr_metadata`/`edid` 相关属性或面板 primaries 暴露；面板 `get_modes()` 只填 `width_mm/height_mm`（`aa601.c:2297-2298`）。因此 Denial 日志 `hdr=false`，且 `color hdr` 无法真正切到 HDR。

### 4.2 颜色模式 / 亮度 / PWM / HBM

- DTBO 能力标志（76-81 行）：`oplus,color_vivid_status`、`oplus,color_srgb_status`、`oplus,color_oplus_calibrate_status`、`oplus,color_dual_brightness_status`、`oplus,color_2nit_status`、`oplus,color_loading_status`；这些是 Oplus 显示驱动/用户态的能力开关，`refs/op15-modules` 的 partial checkout 不含 Oplus display 源文件（只看到 `iris/.../oplus_display_ext.h` 引用），无法离线还原 vivid/sRGB/校准模式的具体 DDIC 或 DPU 寄存器步骤。DTBO 本身没有额外的 color-mode DSI 命令表，说明 stock 颜色模式主要由 DPU 颜色处理（PCC/IGC/GC/LTM 等）与 Oplus HAL/用户态完成。
- 亮度：DTBO `qcom,mdss-dsi-bl-max-level = 0xffe`、`qcom,mdss-brightness-max-level = 0xffe`、`oplus,dsi-bl-normal-max-level = 0xdbb`、`oplus,dsi-brightness-normal-max-level = 0xdbb`、`oplus,dsi-brightness-default-level = 0x666`；PWM：`oplus,pwm-switch-config = 0x6000067`、`pwm-switch-mode1-states-info = <0x02 0x48a 0x00>`、`pwm-mode2-states-info = 0x00`、mode1/mode2/aod/panel-on 命令及 `pwm-mode2-cmd-switch-map`（详见 DTBO 112-117、236-239 行；0004 未接入 PWM mode2，见 `notes/display.md`）。
- HBM max/exit 命令两档（`51 10 ed` / `51 0f fe`）已映射到 `hbm` sysfs；主line DPU/panel 没有 `SDE_FEATURE_DEMURA`（见 4.4）。

### 4.3 Gamma compensation

- DTBO/vendor dtsi：`oplus,gamma-compensation-support`；`oplus,dsi-panel-gamma-compensation-page0/1-command`（切 page `0x2f`、`0x99`）；`oplus,dsi-panel-gamma-compensation-command` 共 16 包/198 B，向 page `0x2f`、`0x99=0x8b` 与 `0xbb` 两组写入 `0x84..0x80` 各 6 字节 payload，**DTBO 与 vendor dtsi 中 payload 全为 0 占位**。
- 主line `oneplus_ad296_gamma_compensation_cmds[]` 与 `gamma_compensation` sysfs 精确复现该占位序列（0004），但真实 gamma 数值不在 DT；`notes/display.md` 已警告在拿到真实校准前不要启用。真实值可能由 Oplus HAL/用户态运行时写入，离线资产中没有可用的非零 gamma 表；`persist /display` 的 demura 数据是另一条 mura 校准管线（4.4）。

### 4.4 persist `/display` 校准数据（设备私有，未导出内容）

- 目录含：`demura_config_<panelid>` ×5（各 5,301,784 B）、`demura_merged_config_<panelid>`（7,680 B）、`demura_publickey_<panelid>`（220 B）×5、`demura_signature_<panelid>`（~103 B）×5、`demura_calib_file_journal_<panelid>.xml`（508 B）×5、`demura_product_info.json`（含 `BinNum: 5` 及设备私有序列号/校验字段，不记录）、`panel_id`（日期时间字符串）、`Loading_ON_{1,2}_{100nit,max,2nit}.odf`（各 510 B）。
- 推断：签名 demura（面板 mura/均匀性补偿）校准按 5 个 bin 存储，merged config 供 DPU DSPP demura block 加载；ODF 为 loading-effect/亮度相关校准数据。vendor SDE 源中有 `SDE_FEATURE_DEMURA`、`dspp_demura` 与 `sde_hw_dspp.c` 多版本 demura 逻辑（`sde_hw_top.c`/`sde_kms.c`），但完整 Oplus demura 加载/签名校验源码不在 partial checkout。主line `linux-perpetua-v74` 中 `grep -i demura drivers/gpu/drm/msm` 为空，DPU 无 demura 支持，也不读取 persist。
- 对当前目标的影响：demura 缺失主要影响面板均匀性/色准，不是花屏原因；若未来需要 1:1 stock 色准，需要在 DPU DSPP 实现 demura block + 签名校验/从 persist 加载，工作量大；更现实的路线是用 Denial ICC/3D LUT 做参数化校准。

### 4.5 Loading effect

- DT `dsi-panel-AD296-P-3-A0020-loading-effect.dtsi`：`loading-effect-1/2-command` 相同（page 0x1E/0x1F C3 表，110% 档；3/4 为空），`loading-effect-off-command`（130% 档），以及 `uir-loading-effect-{1..3}` / `uir-on/off-loading-effect-{1..3}` 命令；状态均为 `dsi_hs_mode`。0006 已映射为 loading_effect/uir_loading_effect sysfs（见 `notes/display.md`）。
- persist 的 `Loading_ON_*.odf` 是 stock 数据文件（510 B 二进制含 float 表），不一定被 mainline 静态命令需要；离线未反解其数值，记录为 stock-only 校准资产。

### 4.6 刷新率

- DTBO 5 个 timing 节点：`timing@sdc_fhd_120`/`_90`/`_60`/`_144`/`_165`（vendor dtsi 另有 `timing@oplus_fhd_120`）；`qcom,mdss-dsi-panel-clockrate = 0x4250edc0` = 1,112,600,000（60/90/120）与 `0x5140c800` = 1,363,200,000（144/165）；vtotal/fps 与 mainline `oneplus_aa601_rates[]` 对应。
- 命令/能力：60/90/120/144 有 `qcom,mdss-dsi-timing-switch-command`，165 没有（只靠 compensation）；五个 timing 都有 `qcom,mdss-dsi-timing-switch-compensation-command`（末尾包为 `04 ff 5a a5 00` + flags `0x20` 的 `CMD_DMA_SCHED`，主line 数组与 DT 逐字节一致，见 `notes/display-refresh-rate-audit.md`）；`qcom,qsync-enable` + `qsync-min-refresh-rate = 30`；ADFR `oplus,adfr-min-fps-mapping-table = <120 60 30 20 10 1>` 与 min-fps-0..5 命令（另有 hpwm/bigdc 变体）；`oplus,dynamic-float-te-support`；`oplus,panel-60hz-timing-switch-frame-delay`；PWM mode2 与 timing-switch 联动映射。
- mainline 现状：0022 已实现切换规则（涉及 165 则 compensation，否则 timing-switch；165 无 timing-switch），`get_modes` 发布 5 个 mode；`adfr-min-fps-5` 追加、HS/LP 批处理与末包 DMA 调度仍是真机待验项（`display-refresh-rate-audit.md`）。
- 本次新增定位的 Denial 拒绝原因（`refused=[144,120,90]`）：
  1. `drm_panel_bridge_can_set_refresh()`（`drivers/gpu/drm/drm_panel.c:247-274`）要求 panel bridge 的 `drm_panel_funcs.set_refresh` 非空；`panel-oneplus-infiniti-aa601.c` 的 `oneplus_aa601_panel_funcs` 之前没有 `.set_refresh`/`.can_set_refresh`，所以任何无 modeset 切换都被拒绝。
  2. `dpu_encoder_can_set_refresh()`（`dpu_encoder.c:799-820`）对 cmd-mode 要求 `old->clock == new->clock && hsync/htotal 相同 && vtotal 不同`。现有模式按 `(1326 * vtotal * fps / 1000)` 计算 clock，取整后 60=499239、90=499199、120=499318、144=611784、165=611736 kHz，任意两档都不相等；即便补上 `.set_refresh`，也会因 clock 不等被 DPU 拒绝。
  3. 日志 `refused=[144,120,90]` 未列出 165，Denial 的探测筛选逻辑不在已发布文件/字符串中，离线无法解释为何跳过 165；可能与其探测策略有关，需真机加日志/补丁后确认。
- 补丁 `0031-panel-ad296-modeset-free-refresh-switch.patch`：使用 stock 两个 link profile 的固定 mode clock `499258` / `611710` kHz（按 RGB101010 + 8bpp DSC 计算，分别对应 1112.6/1363.2 Mbps/lane；与 DTBO 值 `0x4250edc0`/`0x5140c800` 一致），使同 profile 内 60/90/120、144/165 满足 DPU refresh-only 条件；实现 `.set_refresh`（在运行时发送与 retained prepare 相同的 timing-switch/compensation 序列，LP 模式包裹，失败回滚 rate_sent）和 `.can_set_refresh`（要求 old/new 同 clock 且都在速率表内）。跨 profile（60/90/120 ↔ 144/165）会改变 DSI link rate，DPU 当前 refresh-only 不允许 clock 改变，仍需完整 modeset（或用 `outputs.conf` 选择启动 mode）。

### 4.7 stock → mainline 映射状态

| 能力 | stock AD296 证据 | mainline 现状 | 本次/后续动作 |
| --- | --- | --- | --- |
| HDR panel 声明 | `panel-hdr-enabled`、P3 primaries、peak/avg/blackness | 面板驱动无 HDR/EDID 属性；DSI connector 只挂 vrr | 后续挂 `HDR_OUTPUT_METADATA`/`Colorspace`/`max_bpc`，补 EDID/静态元数据 |
| 10-bit 输出 | DSI `RGB101010` + DSC 10bpc/4:2:2 | 0013/0015 已实现 | 保持；HDR 时验证 PQ/XRGB30 路径 |
| 10-bit UBWC | vendor 仅 ABGR/XBGR2101010 | mainline 宣告 ARGB/XRGB2101010（无 ABGR/XBGR） | **0031-dpu 补丁**对齐 vendor |
| 颜色模式 vivid/sRGB/calibrate | DT capability flags（无命令表） | 无对应接口；Denial 走 CRTC CTM/gamma + GPU LUT | 用 Denial ICC/.cube；stock 模式源码缺失 |
| gamma compensation | DT 占位全 0；sysfs 已实现 | 0004 已映射（占位） | 不要启用；需真实校准值 |
| demura | persist 签名 5-bin 校准 + DPU DSPP demura | 无 demura 支持 | 低优先级；用 Denial 校准替代 |
| HBM | DT hbm-max/exit 命令 | 0004 已实现 hbm sysfs | 真机验证亮度/HDR |
| 刷新率切换 | 6 timing、clockrate 1112.6/1363.2、timing-switch/compensation | 0022 规则 + 5 modes；缺 set_refresh/clock 相等 | **0031-panel 补丁**实现同 profile 无 modeset；跨 profile 待评估 |
| PWM mode2 | DT pwm-switch-config/mode2 命令 | 未接入 | 低优先级（见 display.md） |

## 5. 适配路线图

### 5.1 当前花屏（最高优先）

1. 先做 zero-kernel A/B：`/etc/denial/session.conf` 加 `export DENIAL_NO_VULKAN=1`（可选叠加 `DENIAL_RENDER_AHEAD=0`、`DENIAL_COMPOSER_CATCH_UP=redraw`），重启 denial，比较画面并核对 journal 输出池 `format/modifier`。
2. 应用 `patches/0031-dpu-restrict-10bit-ubwc-to-vendor-formats.patch` 到 `linux-perpetua` `plk110`，构建 boot（仅内核对象变化），启动后看 journal 是否出现 `DrmFourcc(XR30), Linear`（或 XR24）以及画面是否恢复正常。若恢复，基本确认 XR30+UBWC 是根因；可将该对齐提交上游/并入面板补丁线。
3. 若仍花屏，做第二层 A/B：临时移除 `DRM_FORMAT_XRGB8888`/`ARGB8888` 的 UBWC 宣告（强制 XR24 linear），或切 GLES/Vulkan、关闭 `DENIAL_RENDER_AHEAD`；再排查 DPU handoff/DSI DSC/Stagecraft 路径。保留 journal 中 `simplefb`/`msm_dpu`/`deniald` 关键行作为证据。
4. 长期：让 mainline 10-bit UBWC 与 vendor 能力一致（本补丁），并为 Denial 选择是走 XR30 linear（带宽/功耗代价）还是 ABGR/XBGR2101010+UBWC（需 Denial/Stagecraft 支持对应 fourcc）。

### 5.2 色彩配置/色域（用户态可先落地）

- 用 stock DTBO 的 P3 primaries/D65 生成面板 ICC profile，在 Denial 中用 `denialctl color icc DSI-1 load FILE`（会持久化到 settings `color.icc`），或生成 3D `.cube` LUT 用 `denialctl color lut load FILE`；逐应用用 `denialctl color app APP_ID lut load FILE`，白平衡/饱和/对比用 `color tune`/grade 设置。当前 CRTC `crtc_matrix=true crtc_curves=true`，不需要内核改动即可做这些。
- `color.correction`/`gamut_correction` 依赖 EDID/ICC；DSI 面板无 EDID，所以自动 gamut correction 为 false，加载明确 ICC 后 `icc_profile` 才为 true。若希望系统级自动 gamut correction 与 HDR 识别，需要内核暴露 EDID（见 5.3）。

### 5.3 HDR（需内核属性 + 真机验证）

1. 在 `msm_dsi_manager_connector_init()` 为 DSI connector 挂 `drm_connector_attach_hdr_output_metadata_property()`，创建并 `drm_connector_attach_colorspace_property()` 支持至少 `DEFAULT` + `BT2020_RGB`（drm core 目前只有 HDMI/DP 的 colorspace 创建 helper，需新增 DSI helper 或导出内部 helper），并 `drm_connector_attach_max_bpc_property(connector, 8, 10)`。
2. 暴露面板 HDR sink 信息：按 DTBO primaries/peak/avg/blackness 构造 EDID CTA-861 HDR Static Metadata + 色域块，或扩展 panel/bridge 让 `drm_bridge_connector` 拿到带 HDR 块的 EDID；注意 `drm_bridge_connector_get_modes_edid()` 走 EDID 模式时会替换面板 `get_modes` 的 5 档模式，需让 EDID 包含全部 5 档 timing/DTimings 或另设独立属性，避免丢掉刷新率模式。
3. 真机验证：Denial 日志应能记录 `switched the display signal ... BT.2100 PQ bt2020`、`hdr=true`；用 `denialctl color hdr DSI-1 on 203 bt2020`（或 `srgb`）测试。面板本身是 DCI-P3，BT.2020 内容会按 P3 裁剪/映射，必要时配合 ICC/3D LUT；注意 HDR 最大亮度与 `hbm` 联动、ABL/亮度策略和实际峰值亮度需要硬件测量。当前 Denial 日志/normal 流程未注册任何 HDR 属性前会保持 SDR。

### 5.4 刷新率

- 应用 `0031-panel-ad296-modeset-free-refresh-switch.patch` 并构建 boot；预期 Log 中 `refused` 至少减少为跨 profile 模式（60 ↔ 144/165）；可在 `/etc/denial/session.conf` 加 `export DENIAL_REFRESH_FLOOR=60`，避免 fullscreen 自动切到更低 Hz。
- 同 profile 内（60↔90↔120、144↔165）验证自动切换时 DSI/DDIC 命令是否被面板正确接受（`.set_refresh` 在原子提交帧边界执行，发送与 retained prepare 相同的 LP 模式命令）；若面板在 LP 命令下有异常，参考 `display-refresh-rate-audit.md` 的 HS/批处理/DMA_SCHED 待验证项，不要盲目删除 compensation 末尾包。
- 跨 profile 若要无 modeset 切换，需要扩展 `dpu_encoder_can_set_refresh()`/`msm_dsi_host_set_refresh()` 在 refresh-only 路径重配 DSI PHY/link 时钟，并验证面板 timing-switch 与 PHY rate 同步；离线无法证明安全，暂保留完整 modeset（或启动 `outputs.conf` mode 固定）。
- 保留已知待验证项：`adfr-min-fps-5` 追加、HS/LP 发送方式、时长/compensation 末包 `CMD_DMA_SCHED`、165→144/冷启动抓取。

### 5.5 demura/校准（低优先级，stock 一致性）

- 解析 persist 签名 demura config/merged config 的格式并在 DPU DSPP 实现 demura block 是长期工程；离线缺少 Oplus 加载/签名校验源码，且涉及面板校准私有数据，不应在公开仓库塞数据。先用 Denial ICC/LUT 做参数化色准，记录 persist 资产存在与格式概览即可。

## 6. 补丁与验证记录

新增补丁（均基于 `linux-perpetua-v74` 分支 `plk110` HEAD `96936b752`）：

- `patches/0031-dpu-restrict-10bit-ubwc-to-vendor-formats.patch`（2 文件，+6/-13）：
  - `drivers/gpu/drm/msm/disp/dpu1/dpu_plane.c`：`qcom_compressed_supported_formats[]` 的 10-bit 项由 `ARGB2101010`/`XRGB2101010` 改为 `ABGR2101010`/`XBGR2101010`；
  - `drivers/gpu/drm/msm/disp/mdp_format.c`：`mdp_formats_ubwc[]` 删除 `XRGB2101010`/`ARGB2101010` 表项，保留 vendor 支持的 ABGR/XBGR 项。
- `patches/0031-panel-ad296-modeset-free-refresh-switch.patch`（1 文件，+96/-15）：
  - `panel-oneplus-infiniti-aa601.c`：mode clock 改为 `(_fps) <= 120 ? 499258 : 611710` kHz（同 link profile 相等，符合 stock `0x4250edc0`/`0x5140c800`），新增 `oneplus_aa601_lookup_rate()`、`oneplus_aa601_set_refresh()`、`oneplus_aa601_can_set_refresh()` 并挂到 `drm_panel_funcs`；165 Hz/AD296 compensation 规则与现有 retained prepare 路径复用。

离线验证（WSL `linux-perpetua-v74`，scratch 中临时应用，验证后已还原，工作树干净）：

- `git apply --check 0031-dpu-... 0031-panel-...`（顺序/合并）：通过。
- `scripts/checkpatch.pl --no-tree` 两补丁：0 errors / 0 warnings（exit 0）。
- `make -s -C linux-perpetua-v74 ARCH=arm64 LLVM=1 O=build-infiniti-v74 ...` 编译受影响对象 `panel-oneplus-infiniti-aa601.o`、`dpu_plane.o`、`mdp_format.o`：exit 0，无警告；之后用未修改源重新构建这些对象恢复 build 目录一致。
- 未运行真机、未刷写、未 push；未修改 Denial 镜像本身。

## 7. 仅真机可确认的事项

1. `0031-dpu` 是否修复当前花屏（XR30+UBWC 假设）；linear XR30 在 mainline DPU/DSI DSC 上是否正常；若否，再区分 XR24/linear、Stagecraft/Vulkan、DPU handoff。
2. `0031-panel` 后 Denial 实际探测到的 rates 列表（预期同 profile 90/120、144/165；跨 profile 仍 refused）、`.set_refresh` LP 命令在帧边界被 DDIC 接受的行为、以及为何此前 refused 列表不含 165。
3. DSI connector 挂 HDR/Colorspace/max_bpc + EDID 后 Denial 是否识别 HDR、`bt2020`/`srgb` 信号的实际观感、P3 面板 HDR 亮度/ABL/HBM 行为。
4. Denial ICC/.cube 在 DSI 面板的实际色准效果；是否需要把 DTBO primaries 写进 EDID 或仅用 ICC。
5. stock gamma compensation 真实表来源、demura 加载/签名校验与 DPU DSPP demura 实现（离线源码缺失）。
6. 既有 refresh-rate 审计未决项：`adfr-min-fps-5`、HS/LP 批处理、compensation 末包 DMA 调度、165→144/冷启动。
