# v7.4 extroot：开机动画后 Denial/KMS 花屏诊断（M56）

日期：2026-12-28

范围：离线只读调查，无真机接触、无构建、无推送。对象是 `boot-debug-extroot-v2.img` + `init_boot-extroot.img`（kernel 7.4.0，linux-perpetua-v74 + 0002–0022 + 0030 + extroot config）从外置 SSD 启动 Denial 后，开机动画正常播完、Denial 接管显示即花屏的现象。本文件只记录分析与后续排查方案；未修改内核、补丁或构建脚本。

> **证据来源**：
> - 用户真机反馈（2026-12-28，verbatim 见任务上下文）：开机第 2 屏 Denial 开机动画正常播完，之后屏幕花屏；点按/长按电源键有反应；后经 tower 确认触摸、长按电源键正常，花屏画面上仍能看到 UI 动画，用户已回到 Android，SSD 仍连接。
> - tower 提供的 SSD system journal 摘录（WSL `$WORKSPACE/tmp-m56/system.journal`，约 8 MB；`$WORKSPACE` 为 WSL 工作区根）。
> - 仓库内 `patches/0002`–`0022`、`0030`、`scripts/infiniti-external-root.config`、`notes/display.md`、`notes/v74-migration.md`、`notes/external-usb-root.md`、`docs/PITFALLS.md`。
> - 通过 gh-proxy 只读取得的公开源码：`denialwm/linux-perpetua` 的 `a3529d729`（v7.3 本地基线）与 `perpetua/v7.4`；`denialwm/phonewave` 分支 `main`（`b9f1cb97`，2026-12-28 浅克隆）。本机无法直接读取 WSL 内核树，因此 v7.3/v7.4 对比以公开仓库相同文件 + 项目补丁为准。

## 1. 已知现场

### 1.1 SSD journal 关键证据

- `panel-oneplus-infiniti-aa601 9ac0000.dsi.0: panel model: AD296`：面板识别为 AD296，0020 运行时候选正常。
- `simple-framebuffer fc800000.framebuffer: format=a8r8g8b8, mode=1272x2772x32, linelength=5088`：bootloader 的 simplefb 是 1272×2772 线性 8-bit。
- `msm_dpu [drm] fb0: msmdrmfb frame buffer device`：DRM fbdev 已注册并替换 simplefb。
- `deniald` 连接 KMS 输出 `DSI-1`，CRTC `1272x2772 refresh=60000`；`initial atomic TEST_ONLY accepted plane=46 refresh=60000`。
- `denial_kms` 直接扫描输出：
  - `scene imported output-local scanout directly; format XR30 with modifier Qcom_compressed`
  - `allocated output pool XR30 Qcom_compressed`
  - `hardware underlay XR30 Qcom_compressed`
  - `overlay planes/lazily allocated transparent overlay buffers Qcom_compressed`
  - `TEST_ONLY accepts direct XR30 Qcom_compressed overlays=[70] underlay=true`
- 刷新率提示：`refresh_switch warning: display refused switching to [144,120,90] without a modeset`。
- `screenshot` 路径有日志但文件 0 字节（不作为画面证据）。
- journal 中无 DRM/DSI/DPU/SMMU 错误，唯一显眼告警是无关的 `u_serial gs_close`。

这里的 `XR30` 即 `DRM_FORMAT_XRGB2101010`（30-bit/10bpc RGB，无 alpha）；`Qcom_compressed` 即 `DRM_FORMAT_MOD_QCOM_COMPRESSED`（UBWC 压缩）。

### 1.2 已证明能正常的路径

从 simplefb 的 `a8r8g8b8`、DRM fbdev `msmdrmfb` 和“开机动画正常播完”可以确认：

- AD296 面板初始化、4:2:2 native DSC、DPU、DSI 4 lane、背光、60 Hz 时序在**线性 8-bit、单平面 fbdev** 路径上是通的；
- `panel model: AD296` 说明 0020 的 `fdt-handoff` `panel-name-string` 与 compatible 回退没有选错面板；
- DRM fbdev 的 1272×2772×32 线性帧缓冲由 `msm_kms`/DPU 扫描出去正常（boot-animation 在 simplefb 后重新打开新的 `/dev/fb0`，即 msmdrmfb；即使只用到 simplefb，线性 8-bit 路径本身也已被证明能显示）。

真正第一次改变的是 **Denial 的第一帧 KMS 提交**：输入平面从线性 8-bit 变为 `XRGB2101010 + UBWC`（10-bit、压缩、多平面 direct scanout/underlay/overlay）。

### 1.3 该路径此前没有真机基线

- 仓库根目录 `HARDWARE_ADAPTATION.md` 的 §2.1（第 78 行附近，“启动动画 / 显示交接”行）明确把“启动动画与进入 Denial 后的显示交接”列为**待验证**；AD296 在 v7.3/7.3.10 上只验证过点亮/显示正常（rescue、fbcon、默认刷新率），没有验证过 Denial 桌面。
- phonewave `FEATURES.md` 的 `infiniti`（OnePlus 15）Display 行记录的是 2026-12-13 `devices-1` 的 **AA601** 面板（“AA601, DSI command mode with DSC 1.2, 60/90/120/144/165 Hz”），不是 AD296；并且其测试机与本次 PLK110（AD296）不是同一块面板。
- 同 SoC（SM8850，Adreno 840）的 `nx809j` 在 phonewave `FEATURES.md` 的 Display 行记录过“Two boots came up with a corrupted screen (devices-130, 2026-10-28); cause unknown”（同平台现象，原因未查明）。另外，**barbet（Google Pixel 5a，SM7250，Adreno 620，不同平台）** 的 FEATURES 记录过 Droidloom 的 Turnip 在 UBWC 图像上渲染错误并用 `droidloom-noubwc.service` 规避，以及 Denial 的 GL 渲染器可运行（`DENIAL_NO_VULKAN=1`）；这些属于其他平台的渲染/UBWC 排查线索，不能作为 SM8850 同平台证据。

因此：**现有证据不能把本次花屏归因于 v7.4 迁移引入的回归；更可能是 AD296 + Denial XR30/UBWC 扫描输出路径第一次被实际使用而暴露的问题。** 下面仍逐项核对 v7.3→v7.4 的显示栈差异。

## 2. v7.3 工作基线 vs v7.4 显示栈对比

对比方式：以 `denialwm/linux-perpetua` 的 `a3529d729`（v7.4 迁移记录中本地 v7.3 分支的基线）与 `perpetua/v7.4` 的对应文件逐一 diff；项目补丁 0002–0022 在两个基线上均存在且 AD296 驱动代码一致（`notes/v74-migration.md`）。

### 2.1 v7.4 相对旧 v7.3 基线的显示相关差异

| 文件 | 差异 | 对本次现象的意义 |
| --- | --- | --- |
| `drivers/gpu/drm/msm/dsi/dsi_host.c` | 仅新增 `boot_kms` 持有：`msm_dsi_host_hold_boot_stream()` 在 `(ctrl & DSI_CTRL_ENABLE) && (ctrl & DSI_CTRL_VID_MODE_EN)` 成立时额外 `pm_runtime_get_noresume(kms)`，drop 时 `pm_runtime_put(boot_kms)`；另有 `devm_kzalloc_obj()` | **对 AD296 预期不生效**：AD296 是 DSI command mode（`dsi->mode_flags = MIPI_DSI_MODE_DSC_ALL_SLICES_IN_PKT`，无 `MIPI_DSI_MODE_VIDEO`），条件中的 `VID_MODE_EN` 为 0。仅当 bootloader 实际把 AD296 配成 video mode 时才会进入（需用日志/寄存器确认，见 §5.1）。 |
| `drivers/gpu/drm/msm/dsi/dsi_manager.c` | 仅空白/缩进差异 | 无 |
| `drivers/gpu/drm/msm/dsi/dsi.c` | 加 `#include <drm/drm_panel.h>`、`devm_kzalloc_obj` | 无 |
| `drivers/gpu/drm/msm/disp/dpu1/dpu_encoder.c` | 仅 `#include <drm/drm_panel.h>` | 无 |
| `drivers/gpu/drm/msm/disp/dpu1/dpu_kms.c` | 仅两处 `devm_kzalloc_obj` | 无 |
| `drivers/gpu/drm/msm/disp/dpu1/dpu_plane.c` / `dpu_crtc.c` / `dpu_hw_ctl.c` | `reset` → `atomic_create_state`/`__drm_atomic_helper_*_state_init` 迁移；`dpu_crtc.c` 新增 DSPP LTM 属性与 `ltm_commit`；其余 UBWC/SSPP/plane 逻辑未变 | 不改变 XR30/UBWC 平面编程；LTM 仅新增，本次 journal 未见 LTM/颜色管理相关配置 |
| `drivers/gpu/drm/msm/disp/dpu1/dpu_hw_sspp.c`、`dpu_formats.c`、`disp/mdp_format.c`、`dpu_hw_dsc*.c`、`catalog/dpu_13_0_kaanapali.h` | 两基线**字节相同** | DPU UBWC 解码、SSPP 格式表、DSC 寄存器/格式定义没有 v7.4 回归；0013–0015 的 AD296 DSC 修复仍是同一套 |
| `drivers/gpu/drm/msm/msm_mdss.c` | 新增 `msm_count_mdss()`、`samsung,atna33xc20` 的 quiesce、SC7280 boot display reset 分支、`devm_kzalloc_*`；`msm_mdss_setup_ubwc()`/`msm_mdss_takeover()`/`msm_mdss_boot_display()` 逻辑未变 | 与 OnePlus 15/AD296 无关 |
| `drivers/gpu/drm/msm/msm_drv.c` | `separate_gpu_kms` 由 bool 改为 tristate（默认 `-1` 自动）；THP 初始化抽成 helper；均保留单 GPU/单 MDSS 时单 DRM 设备行为 | PLK110 只有一个 GPU、一个 MDSS，仍为单 `card0`；journal 也显示单 DRM 设备正常工作 |
| `drivers/gpu/drm/drm_panel.c` / `drivers/gpu/drm/bridge/panel.c`（v7.4 合并进 `drm_panel.c`） | 面板 bridge 内嵌进 `struct drm_panel`；bridge 生命周期、`drm_panel_bridge_can_set_refresh()`/`set_refresh()` 等接口随 Linux 7.4 DRM 重构；`drm_fbdev_client.c` 新增 `acquire_outputs` | v7.3→v7.4 的 DRM 框架层最大改动；已核对 `panel_bridge_atomic_pre_enable/enable/disable/post_disable` 在两边都直接调用 `drm_panel_prepare/enable/disable/unprepare`，顺序等价。未见会直接破坏 XR30 平面的调用。 |
| 面板驱动 `panel-oneplus-infiniti-aa601.c` | 上游文件 v7.3/v7.4 字节相同；项目 0002/0004/0006/0013/0014/0020/0022 代码在两个基线一致 | AD296 初始化序列、PPS、DSC 配置、warm-start `0x28`/`0x10`、刷新率规则均与“0015 验证正常”的 v7.3 代码相同 |

### 2.2 显示链路中“确实不同”的地方

1. **输入平面的格式/修饰符从 fbdev linear 8-bit 变为 Denial 的 XR30 + UBWC（10-bit + 压缩）**。这是目前唯一的画面数据路径差异，也是 §3 的首要假设。
2. **刷新率无 modeset 切换被拒绝**：`dpu_encoder_can_set_refresh()` 对 command mode 先要求 `num_phys_encs == 1` 且新旧模式几何满足 `clock`/`hsync_start`/`hsync_end`/`htotal`/`hskew` 相同而 `vtotal` 不同，随后才经 `drm_panel_bridge_can_set_refresh()` 检查面板 `funcs->set_refresh`/`can_set_refresh`；当前 AD296 面板驱动 `.panel_funcs` 没有实现这两个回调，且模式几何也不一定满足前一组条件，因此 Denial 请求 90/120/144 Hz 无 modeset 切换时被拒（journal 已记录）。初始 `refresh=60000` 与 `outputs.conf`（`devices/infiniti/boot/tail/denial/outputs.conf`：`mode=DSI-1,1272,2772,60000`）一致，且 fbdev 默认所选也是 60 Hz；该告警本身不应造成花屏，但需要确认 Denial 是否因此回退到一次 modeset/重配。
3. **v7.4 的 `boot_kms` hold**：只对 video mode boot stream 生效。需要确认 bootloader 的 DSI 配置；若是 command mode，可基本排除。
4. **extroot 变体本身的差异**：`0030` extroot DTB 只 `#include` 主 DTS 并追加 `&usb { role-switch-default-mode = "host"; }`；`infiniti-external-root.config` 是独立片段，在 `infiniti-debug.config` 之后合并，`notes/external-usb-root.md` §1.2/§10.4 记录的 9 行差异是**构建出的 kernel `.config`**（正常 v7.4 debug 与 `debug-extroot-v2` 之间）的实测 diff（`BUILTIN_DTB_NAME` 加 USB/SOCCP 相关 8 项 `m→y`），不是片段文件本身的 diff；`init_boot-extroot.img` 只替换 `/init` 等待逻辑；均不涉及显示节点、GPU 固件或 Denial 用户态。**没有证据表明 extroot 本身导致花屏**，但需要用正常 v7.4 debug 镜像/内部根做对照确认。

## 3. 可能原因（按优先级）

### H1（最高）：UBWC（Qcom_compressed）扫描输出路径问题，或 XR30 + UBWC 的格式/解码配置不一致

依据：

- fbdev 线性 8-bit 正常；Denial 第一帧起全部使用 `XR30 + Qcom_compressed`（scene output、underlay、overlay 均如此），journal 的 TEST_ONLY 全部接受、无硬件错误，但画面花屏，且有 UI 动画更新 → 硬件持续取帧，问题在“取到的数据被错误解释/排列”，而非 DSI/DSC 停摆或帧超时。
- 具体可疑点（主线和旧 v7.3 都存在，不是 v7.4 新引入）：
  - `drivers/gpu/drm/msm/disp/mdp_format.c` 的 `mdp_formats_ubwc[]` 中 `XRGB2101010` 条目用 `INTERLEAVED_RGBA_DX_FMT_TILED`（`alpha_enable = true`，元素顺序 `C2_R / C0_G / C1_B / C3_ALPHA`，与 `ARGB2101010` UBWC 共用注释“hardware only supports ARGB2101010 UBWC natively”），而同一文件的线性 `XRGB2101010` 用 `INTERLEAVED_RGBX_DX_FMT`（`alpha_enable = false`，元素顺序 `C1_B / C0_G / C2_R / C3_ALPHA`）。XR30 的 X/alpha 位与 R/B 通道顺序在 UBWC 路径上是否与 Turnip/Denial 写出的 buffer 一致，需要实测核对。
  - `dpu_hw_sspp.c` 的 `dpu_hw_setup_format_impl()` 对 `fetch_mode != LINEAR` 写 `SSPP_UBWC_STATIC_CTRL`（0x44）；`dpu_plane.c` 的 `qcom_compressed_supported_formats[]` 明确包含 `DRM_FORMAT_XRGB2101010`。如果该寄存器/格式描述符或 UBWC 布局与 GPU 端不一致，线性 fbdev 仍然正常，只有压缩平面花屏。
  - GPU 侧 `a6xx_set_ubwc_config()` 使用 `adreno_gpu->ubwc_config`；DPU/MDSS 使用 `qcom_ubwc_config_get_data()` / `dpu_kms->mdss`。两者应取同一份 `ubwc_6_0_hbb16`（`drivers/soc/qcom/ubwc_config.c`），但 `qcom_smem_dram_get_hbb()` 会用 SMEM 的 HBB 覆盖 DT 值；仍需确认 GPU 与 DPU 实际写入/使用的 UBWC 参数一致。
  - 启动交接路径：`msm_drm_kms_init()` 在 `msm_mdss_boot_display()` 为真时跳过 `msm_kms_restart_display()`（因此不走 `msm_mdss_takeover()` 的 reset+`msm_mdss_setup_ubwc()`）；但 `dpu_kms_take_over()` 会 `pm_runtime_resume_and_get(dev->parent)`，经 `msm_mdss_enable()` 调 `msm_mdss_setup_ubwc()`。需要确认该路径确实执行、且寄存器值与 bootloader/GPU 期望一致；如果 MDSS 的 UBWC 全局寄存器在 boot-display 路径下沿用了 bootloader 的旧值，就只会影响压缩平面。
- 其他设备的旁证：phonewave FEATURES 的 `nx809j`（同 SM8850）记录过两次原因不明的 corrupted screen（`devices-130`，2026-10-28），是现象层面的同平台旁证（原因未查明）；`barbet`（SM7250，其他平台）记录过 Turnip 在 UBWC 图像上的渲染错误与 `droidloom-noubwc` 规避，只能作为 UBWC/Turnip 排查思路的参考，不是 SM8850 证据。

可区分测试：分别强制 `线性 XRGB8888`、`UBWC XRGB8888`、`线性 XR30`、`UBWC XR30`。若只有 UBWC 花屏，指向 UBWC（MDSS/SSPP/GPU 编码或格式表）；若线性 XR30 也花屏，指向 10-bit/XRGB2101010 格式或 DPU plane/DSC 输入路径；若强制线性后仍花屏，需转向 GPU 渲染/合成器。

### H2：XR30（10-bit）平面在 DPU/DSC 路径上的格式处理问题

- fbdev 使用 `a8r8g8b8`（8-bit），DPU 可能会将其扩展/打包为 10bpc 送入 DSC；Denial 直接以 10bpc `XR30` 取帧。若 DPU 的 `XR30` 平面格式/UBWC 解包或 10-bit 输入到 DSC 的路径与 8-bit 不同，可能只在 Denial 时花屏。
- 相关验证：`mdp_format.c` 的 `XRGB2101010` 线性/UBWC 条目差异（见 H1）、`dpu_hw_sspp.c` 的 `src_format`/`unpack` 计算、`dpu_hw_dsc_1_2.c` 的 10bpc 配置（0015 已验证 10bpc DSC 本身在 fbdev 下工作）。强制 Denial/DRM 用 8-bit `XRGB8888` 可快速区分。

### H3：Denial 的直接扫描输出/underlay/overlay 多平面拓扑与 2:2:1 DSC（2 DSC + 2 LM → 1 INTF）的组合

- 开机动画是单平面、`1280`/636 slice 分屏；Denial 使用输出 underlay + overlay（plane=70）、多平面 direct scanout。AD296 是 2 slice、1272 宽拆成 2 个 mixer 的拓扑。
- 如果 mainline DPU 的 multirect/并行双 SSPP 或 plane 分配在 UBWC/XR30 且跨 mixer 拆分时存在缺陷，可能表现为局部/整体花屏，而线性 framebuffer 因不同的 tile_height/stride 计算而正常。
- 测试：关闭 Denial direct scanout/underlay/overlay（若 Denial 有配置/环境开关），或只让单平面线性输出，观察是否恢复。

### H4：`refresh_switch` / 刷新率切换与面板 `set_refresh` 缺失

- journal 明确出现 `display refused switching to [144,120,90] without a modeset`。`dpu_encoder_can_set_refresh()` 对 command mode 的要求包括：`num_phys_encs == 1`、新旧模式的 `clock`/`hsync_start`/`hsync_end`/`htotal`/`hskew` 相同且 `vtotal` 不同，并且 `drm_panel_bridge_can_set_refresh()` 通过（面板需提供 `funcs->set_refresh`/`can_set_refresh`）。当前 AD296 面板驱动未实现这两个回调（0022 只实现了 `prepare()` 中 retained 路径的 rate 切换，不提供 DRM refresh 回调），且这 5 档 timing 本身也未必满足上述几何条件，因此被拒。
- 这本身很可能只是 Denial 日志里的警告；但若 Denial 在拒绝后进行了额外 modeset（隐藏日志），需要核对时间线。建议从 journal 取警告前后 20 行，并确认最终 CRTC mode 仍为 60000；若 Denial 想要更高刷新率，后续可给面板驱动补 `.set_refresh`/`.can_set_refresh`（复用 `oneplus_ad296_rate_multi`），但无 modeset 切换仍需满足 `dpu_encoder_can_set_refresh()` 的 `num_phys_encs == 1` 与 timing 几何条件，且不应把它当作本次花屏的直接修复。

### H5：v7.4-only 显示交接差异（低概率）

- `dsi_host.c` 的 `boot_kms` 仅对 `DSI_CTRL_VID_MODE_EN` 生效；AD296 command mode 预期不进入。若 bootloader 实际以 video mode 启动 AD296，才需要检查 `boot_kms` 的 `pm_runtime_get_noresume/put` 时序。
- v7.4 DRM panel bridge 重构、plane/crtc `atomic_create_state` 迁移和 `msm_drv.c` `separate_gpu_kms` 自动判断：源码语义等价，当前症状（平面已接受、无错误、仅画面数据错）也不像这些生命周期改动。保留为“用日志确认排除”的项，而不是首要修复方向。

## 4. 需要采集的日志/命令

### 4.1 已有 SSD journal 的细读（WSL 侧）

```sh
cd "$WORKSPACE/tmp-m56"    # $WORKSPACE 为 WSL 工作区根，system.journal 所在目录
journalctl --file=system.journal --no-pager --list-boots
journalctl --file=system.journal --no-pager -b -o short-monotonic > journal.txt
journalctl --file=system.journal --no-pager -k -b > kernel.txt
grep -nEi 'boot-animation|denial-session|deniald|denial_kms|panel model|simple-framebuffer|msmdrmfb|DSI-1|TEST_ONLY|Qcom_compressed|XR30|refresh_switch|modeset|modifier|underlay|overlay|failed|error|timeout|fault|drm|dpu|dsi' journal.txt
grep -n -C 25 'refresh_switch' journal.txt
grep -nEi 'renderer|vulkan|turnip|freedreno|mesa|gl |version|deniald' journal.txt | head -100
```

若 `--list-boots` 显示多个启动，把 `-b` 换成对应序号（最后一次可能是 `-b -1`）。

同时在 SSD 根文件系统只读挂载（Linux/WSL，不要在 Android 里接受格式化/修复提示，不写 rw）确认用户态与配置版本：

```sh
lsblk -o NAME,SIZE,MODEL,TRAN,PARTLABEL
sudo mkdir -p /mnt/denial && sudo mount -o ro /dev/sdX1 /mnt/denial
cat /mnt/denial/etc/denial/outputs.conf /mnt/denial/etc/denial/outputs.conf.d/50-phonewave.conf 2>/dev/null
ls -l /mnt/denial/var/log/journal/*/ 2>/dev/null
grep -h '^pkgver\|^pkgname' /mnt/denial/var/lib/pacman/local/*/desc 2>/dev/null | grep -iE 'denial|mesa|wayland|libdrm' -A1
sudo umount /mnt/denial
```

（如 SSD 接在 Android/WSL 上不方便，保持只读，使用 tower 已提取的 `system.journal` 也可完成第一轮。）

### 4.2 下一次启动（Denial 可达时）的 DRM/DPU 现场

host 模式下 USB gadget 不可用，若有 Wi-Fi SSH 或串口/控制台登录，花屏状态下执行（root；debug 内核有 `CONFIG_DEBUG_FS=y`、`CONFIG_DYNAMIC_DEBUG=y`）：

```sh
mount -t debugfs none /sys/kernel/debug 2>/dev/null || true
ls -l /sys/kernel/debug/dri/0
cat /sys/kernel/debug/dri/0/state > /tmp/dri-state.txt 2>&1    # DRM 原子状态（若存在）
cat /sys/kernel/debug/dri/0/kms   > /tmp/dri-kms.txt   2>&1    # DPU/DSI/SSPP/DSC/VBIF 同步寄存器快照
cat /sys/kernel/debug/dri/0/fb    > /tmp/dri-fb.txt    2>&1    # fbdev 与 user framebuffer 列表、格式/stride
cat /sys/kernel/debug/dri/0/gpu   > /tmp/dri-gpu.txt   2>&1    # GPU 状态/寄存器
find /sys/kernel/debug/dri/0 -maxdepth 3 -type f -print > /tmp/dri-files.txt
cat /sys/class/drm/card0-DSI-1/status /sys/class/drm/card0-DSI-1/enabled /sys/class/drm/card0-DSI-1/modes 2>/dev/null
cat /sys/class/graphics/fb0/virtual_size /sys/class/graphics/fb0/bits_per_pixel 2>/dev/null
dmesg > /tmp/dmesg.txt
journalctl -b -k --no-pager > /tmp/kjournal.txt
```

重点检查：

- `/tmp/dri-kms.txt` 中 DSC 配置是否仍为 2026-12-25 真机验证通过的值：`DSC_MAIN_CONF=0x205402ca`、`ENC_DF_CTRL=0x12bc1004`（含 BIT(12)）、`DSC_CFG=0x23501`（含 BIT(17)）、`bpp=0x100`、`initial_lines=4`。若这些值在 Denial 提交后改变，优先查 DPU/DSC 重配；若保持，重点转 SSPP/UBWC/格式。
- `/tmp/dri-kms.txt` / `/sys/kernel/debug/dri/0/debug/sspp/*` 中 SSPP 的 `SSPP_UBWC_STATIC_CTRL`、`SRC_FORMAT`/`OP_MODE`、UBWC base/stride；`/tmp/dri-fb.txt` 中每个 user FB 的 `%p4cc` 格式、stride、DMA 地址。
- `/tmp/dri-state.txt` 中 plane 的 `pixel format`/`modifier`/`src`/`dst`、`fb->modifier`、CRTC mode、mixer 数量；确认 Denial 只改变了 plane 格式/修饰符，还是也触发了 modeset。
- `/tmp/dri-gpu.txt` 中 GPU 状态，以及 GPU 的 UBWC 参数（见 §5.2）。

在花屏现场抓动态调试日志（复现一次 commit 后再读）：

```sh
echo 'file drivers/gpu/drm/msm/* +p' > /sys/kernel/debug/dynamic_debug/control
echo 'file drivers/gpu/drm/drm_atomic* +p' > /sys/kernel/debug/dynamic_debug/control
echo 0x1ff > /sys/module/drm/parameters/debug    # 或仅 0x10（DRM_UT_ATOMIC）/0x40（STATE）
# 触发一次重新提交/重启会话（或在下一轮启动前就设置好）
systemctl restart denial.service    # 需 root；若担心断连可改为屏幕开关/打开应用
dmesg > /tmp/dmesg-debug.txt
journalctl -b -k --no-pager > /tmp/kjournal-debug.txt
grep -iE 'dpu|dsi|dsc|ubwc|panel|drm|atomic|plane|format|modifier|failed|timeout|fault|error' /tmp/dmesg-debug.txt | tail -n 300
```

`dpu_plane.c` 的 `DPU_DEBUG_PLANE` 会打印 plane 的 `%p4cc`、`ubwc %d`、src/dst 等；`dpu_crtc` 的 `crtc-0/status` 与 `crtc-0/state` 可看 mixer/SSPP/multirect 分配（确切目录名可用 `find /sys/kernel/debug/dri/0 -maxdepth 2 -type f` 确认）。

### 4.3 pstore / ramoops

extroot debug 内核开启 `CONFIG_PSTORE_RAM`/`CONFIG_PSTORE_CONSOLE`/`CONFIG_PSTORE_PMSG`；ramoops 位于手机内部保留内存（不是 SSD），后续启动可能逐步覆盖，应尽快读取：

```sh
ls -l /sys/fs/pstore
cat /sys/fs/pstore/console-ramoops* 2>/dev/null | tail -n 200
cat /sys/fs/pstore/dmesg-ramoops-* 2>/dev/null | tail -n 200
grep -iE 'phone-init:|dpu|dsi|dsc|msm|panel|drm|ubwc|fault|timeout|error' /sys/fs/pstore/console-ramoops* 2>/dev/null | tail -n 200
```

若 Denial 不可达，重启到 rescue 时 `phonewave/init` 会挂载 `/sys/fs/pstore`（见 `notes/external-usb-root.md` §7.2）；也可在花屏状态通过 Wi-Fi SSH 直接读取。注意 host 模式下 SSD 占用 Type-C，USB ACM/SSH gadget 不可用。

### 4.4 用户态/配置与对照信息

- `journalctl -b -u denial.service`、`ps aux | grep -E 'deniald|denial-session'`、`cat /etc/denial/outputs.conf /etc/denial/outputs.conf.d/50-phonewave.conf`。
- Denial/mesa 版本：`pacman -Q denial mesa-denial wayland libdrm`（名称按 rootfs 实际包名调整）、`deniald --version`（若支持），以及 `/usr/bin/deniald` 的配置/环境开关列表（见 §5.1/§5.3）。
- 若用户能描述/拍照花屏形态（整屏横纹/彩色块/错位/雪花/颜色反转），也有助于判断是 UBWC 布局、通道交换还是 GPU 渲染问题。

## 5. 后续最小候选修复/调试变体

以下均作为后续 mission 的候选，不在本笔记任务中修改代码；所有临时调试参数/日志应在验证后移除。

### 5.1 先验证 bootloader DSI 模式与 v7.4 `boot_kms` 是否相关（低成本日志）

- 在 `dsi_host.c` `msm_dsi_host_hold_boot_stream()`/`msm_dsi_host_drop_boot_stream()` 临时加 `dev_info`（输出 `ctrl`、`VID_MODE_EN`、是否设置 `boot_stream`/`boot_kms`）；在 `dpu_kms_take_over()` 输出 `ctl`/`intf` 判定结果和 `msm_mdss_setup_ubwc()` 调用。
- 预期：AD296 为 command mode，`VID_MODE_EN=0`，`boot_kms` 未持有 → 排除 1b7d34b704。若意外为 video mode，再做最小回退变体（去掉 `pm_runtime_get_noresume/put(kms)`，保留其他 v7.4 代码）对比。
- 也可直接看 `/sys/kernel/debug/dri/0/kms` 的 `DSI_CTRL`/`CTRL` 寄存器与 `DSI_CMD_MODE` 状态确认。

### 5.2 H1/H2 的隔离变体（建议优先做，一次构建可带三个只读/可写 module_param）

临时在 `drivers/gpu/drm/msm/disp/dpu1/dpu_plane.c`（或 `dpu_kms.c`）加入调试开关（默认关闭，验证后删除）：

- `plane_no_ubwc=1`：在 `dpu_plane_format_mod_supported()`/`dpu_plane_atomic_check()` 拒绝 `DRM_FORMAT_MOD_QCOM_COMPRESSED`（或拒绝 `MSM_FORMAT_IS_UBWC(fmt)`），让 Denial 只能走线性缓冲。
- `plane_no_xr30=1`：在同一个原子检查/格式支持路径拒绝 `DRM_FORMAT_XRGB2101010`/`ARGB2101010`，迫使 Denial 回退 8-bit `XRGB8888`。
- 也可做组合：仅拒绝 `XRGB2101010 + COMPRESSED`，保留 `XRGB8888 + COMPRESSED` 和 `XRGB2101010 + LINEAR`。

按结果判定：

| XR30 linear | XR30 UBWC | XRGB8888 linear/UBWC | 结论方向 |
| --- | --- | --- | --- |
| 正常 | 花屏 | 正常 | UBWC 路径（H1）：查 MDSS/SSPP UBWC、`mdp_formats_ubwc[]` XRGB2101010 条目/GPU UBWC 编码 |
| 正常 | 花屏 | XRGB8888 UBWC 正常 | 10-bit UBWC 专用格式/布局问题（重点 `XRGB2101010` UBWC 表项、通道/alpha 位） |
| 花屏 | 花屏 | 正常 | 10-bit/XRGB2101010 平面/DSC 输入路径（H2），与压缩无关 |
| 花屏 | 花屏 | 花屏 | 转向 Denial 渲染/多平面/GPU 输出或刷新率/modeset（H3–H5） |

**候选最小正式修复（若 H1 为 UBWC）**：
- 若只是 XR30 UBWC 格式表问题，优先在 `mdp_format.c` 对比厂商/硬件要求，给 `XRGB2101010` 使用 `alpha_enable=false` 的 RGBX DX tiled 条目（与线性/其他格式对齐）并实测；或若暂不能修，先把 `qcom_compressed_supported_formats[]` 里的 `XRGB2101010` 去掉，使 Denial 用线性/8-bit 路径作为临时规避。
- 若 MDSS UBWC 全局寄存器在 boot-display 路径上未按内核配置写入，补一个在 `msm_kms_init()` boot-display 成功后（或 `msm_drm_kms_post_init()`）的 `msm_mdss_setup_ubwc()` 显式调用/日志确认；但注意 `msm_mdss_setup_ubwc()` 是 `msm_mdss.c` 静态函数，需要小范围导出或在 `mdss` 内部提供 helper。

同时加日志确认 UBWC 两端参数一致：
- 在 `msm_mdss_setup_ubwc()` / `msm_mdss_enable()` 打印 `hw_rev`、`qcom_ubwc_*`（version/flags/hbb）与 `REG_MDSS_UBWC_STATIC`、`UBWC_CTRL_2`、`PREDICTION_MODE` 值。
- 在 `a6xx_set_ubwc_config()` 打印 `cfg->ubwc_enc_version/flags/highest_bank_bit` 与写入的 `RB_NC_MODE_CNTL/TPL1_NC_MODE_CNTL/SP_NC_MODE_CNTL/UCHE_MODE_CNTL/RBBM_NC_MODE_CNTL`；对比 GPU 与 DPU 看到的 `qcom_ubwc_config_get_data()`（注意 `qcom_smem_dram_get_hbb()` 会覆盖 HBB）。
- 在 `dpu_hw_setup_format_impl()` 对 UBWC 平面打印 `fmt->pixel_format`、`fetch_mode`、`bpp`、`flags`、`tile_height`、写出的 `SSPP_UBWC_STATIC_CTRL`。

### 5.3 GPU/Turnip 渲染路径隔离

- 先用可配置的环境开关 `DENIAL_NO_VULKAN=1`（phonewave FEATURES 的 **barbet（Pixel 5a，SM7250）** 记录过该开关用于 Denial 的 GL 渲染器可运行；`denial.service` 可通过 drop-in 设置）对比 Vulkan/Turnip 与 GL 渲染；这是其他平台的线索，需在 PLK110（SM8850）上实测确认。若 GL 正常，优先查 `mesa-denial`/Turnip 在 SM8850 上的 UBWC/XR30 输出（barbet 的 `droidloom-noubwc` 仅是同类的其他平台禁用 UBWC 先例，不能当作 SM8850 证据）。
- 在 SSD rootfs 中确认 `deniald`/`mesa-denial` 包版本；用 `strings /usr/bin/deniald | grep -iE 'ubwc|compressed|linear|scanout|underlay|overlay|format|NO_VULKAN'` 或 `deniald --help` 找关闭 direct scanout/underlay/压缩输出的配置（若有，优先不用改内核即可二分）。

### 5.4 H3 多平面/直接扫描输出

- 若能找到 Denial 的配置开关，分别关闭 direct scanout / underlay / overlay（或切到软件合成/单平面）观察是否恢复正常；若单平面 XR30+UBWC 正常而多平面花屏，问题在 DPU 多 SSPP/multirect/plane 拓扑（H3）。
- 记录 `dri-kms.txt` 中 2 mixer/2 DSC 拓扑与每个 plane 的 SSPP/multirect；检查是否只有 overlays/main 使用不同路径。

### 5.5 H4 刷新率与面板 callback

- 检查 `refresh_switch` 警告前后 journal，确认 Denial 是否尝试额外 modeset、最终 CRTC 是否仍 60 Hz；测试把 `outputs.conf` 改成其他面板已支持模式（如 120 Hz）观察花屏是否与 mode 相关。
- 后续可为 AD296 面板驱动增加 `.set_refresh`/`.can_set_refresh`（复用 `oneplus_ad296_rate_multi()` 与 0022 规则），使 v7.4 的 `dpu_encoder_can_set_refresh()` 的面板回调检查通过；仍需同时核对 `num_phys_encs == 1` 与各档 timing 几何（`clock`/hsync/hskew/htotal 相同、`vtotal` 不同）是否满足，才能消除该警告并支持无 modeset 切换。该改动应与花屏修复分开验证。

### 5.6 若 H1/H2 均排除后的 DSC/面板核查

- 若 `dri-kms.txt` 中 DSC 寄存器与验证值不同，或 Denial 提交触发了第二次 panel prepare/rate 切换：在面板驱动 `oneplus_aa601_prepare()` / `oneplus_ad296_on()` / `oneplus_ad296_rate_multi()` 加临时 `dev_info`（打印 `first_prepare_done`、`rate`、`prev`、`rate_sent`、是否 retained），并在 `dpu_encoder` 加 modeset 标记日志；与 0015 真机成功日志对比。
- 若出现第二次 modeset（例如由 CTM/LTM/颜色管理或 refresh 回退触发），先确认是否是 DPU 重入/重配导致，而非初始平面格式本身。

## 6. 结论摘要

1. **已排除/低优先级**：面板运行时识别（journal 显示 AD296）、0022 的初始 60 Hz 冷启动路径、0030 extroot DTB/配置与显示节点、v7.4 的 DPU/UBWC/DSC 代码（与旧 v7.3 基线字节基本相同）、`boot_kms`（command mode 预期不触发，需日志最终确认）、DRM panel bridge 重构（语义等价）。extroot 不是当前证据指向的原因。
2. **首要问题范围**：唯一在 fbdev 动画后改变的是 Denial 的第一帧 KMS 输入：`XRGB2101010 (XR30) + DRM_FORMAT_MOD_QCOM_COMPRESSED (UBWC)`，含 direct scanout/underlay/overlay 多平面；而线性 8-bit fbdev 已证明 DPU/DSI/AD296 DSC 基础链路正常。优先怀疑 UBWC 路径或 XR30+UBWC 格式/布局与 GPU/DPU 解码不一致（H1/H2），其次多平面/DSC 拓扑（H3）和刷新率回调（H4）。
3. **下一步最有价值的一步**：采集花屏现场 `/sys/kernel/debug/dri/0/{state,kms,fb,gpu}` 与动态调试日志，并做一个带 `plane_no_ubwc` / `plane_no_xr30` 临时参数的调试内核，按 §5.2 的 2×2 表定位是 UBWC、10-bit 还是渲染路径问题。若用户态提供关闭 direct scanout/UBWC 或 `DENIAL_NO_VULKAN=1`（barbet 记录过的参考开关，需在 PLK110 实测）的对照，可先无风险做用户态二分。
