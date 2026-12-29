# PLK110 启动动画交接时刻显示调研（M77）

最后更新：2026-12-29

范围与方法：纯离线只读调查，未接触设备、未刷写、未改写任何分区。解包的 init_boot ramdisk、
对比用的内核源码与日志检查均在 WSL scratch 临时目录进行，检查后已清理；以下 WSL 工作区路径统一写作
`$WORKSPACE`。读取的资产：官方 `init_boot.img`（`images/denial-mobile-2026.12.20/.../init_boot.img`，
SHA-256 `0ddacba4928ccb7b0d6cfd12dd2b625e1975f86a3e2758effd6ec0572068df70`）、
`init_boot-extroot.img`（SHA-256 `32e7574739fb1b2303fd8acd31a2d4ac9de1507f0de24c45400a7d2df4c43f9c`）、
`phonewave-main` 的 `image/fastboot/boot-animation.c`、`image/initramfs/init` 与 `image/init-boot`、
`linux-perpetua-v74`（分支 `plk110`，基线 HEAD `96936b752`）、
`tmp-m56/v2.log`（v2 extroot 启动 system journal）、以及仓库内 `notes/display*.md`、`extroot-v3/v4/v5-build.md`、
补丁 `0013`、`0037-01`、`0037-02`、`0038-v5*`。

用户澄清的术语：屏 1 = splash（bootloader 画面）；屏 2 = boot-animation（`init_boot` initramfs 早期
用户态启动）；boot-animation 运行中某一时刻颜色变化或花屏，之后用户称为“阶段 2”。本笔记只讨论这一
交接时刻，不把它等同于 systemd/Denial 桌面阶段。

## 1. 结论摘要

- **已确认：boot-animation 只通过 fbdev（`/dev/fb0`）绘制，不直接使用 DRM/KMS。**
  源码 `phonewave-main/image/fastboot/boot-animation.c` 用 `openat(dev, "fb0")` +
  `FBIOGET_VSCREENINFO/FBIOGET_FSCREENINFO` 获取格式，`pwrite` 写行；`FBIOBLANK/UNBLANK` 负责点亮；
  用 `FBIOPUTCMAP` 探测 DRM master 是否占用。它先由 `init_boot` 的 `/init` 第 45 行
  `boot-animation &` 在后台启动，一直运行到 Denial（`denial-session`）写 `/run/boot-animation`
  播放结束动画并取得 DRM master。
- **已确认：官方 `init_boot.img` 里的 boot-animation 构建于 phonewave `7e31e6a`（2026-12-20），
  早于 `932acc9`“simplefb -> DRM handover 保持 logo 尺寸”修复。** 两个镜像的
  `bin/boot-animation` SHA-256 均为 `5e58aa0c1b0064fb6c97cfd6a0465d3e4e712dfc2291c32e036f29cbbfc953df`；
  `init_boot-extroot.img` 只替换了 `./init`，boot-animation 与官方镜像逐字节相同。
  因此在 `1272x2772` 面板上，simplefb 阶段 logo 边长按 `2/5 * 1272 = 508 px` 计算；切到
  `msmdrmfb` 后 `var.width` 从 `-1` 变为 `71 mm`，旧版会重新计算为 `1272*28/71 = 501 px`，
  并在交接时重新光栅化遮罩（这是可见的尺寸/重绘变化，见 §3）。
- **已确认：simplefb 与 msmdrmfb 的 RGB 位域一致，不会造成 R/B 反色。**
  simplefb DT 为 `a8r8g8b8`（32bpp，R16/G8/B0，A24，line_length 5088）；
  msm fbdev 由 `drm_fb_helper_prepare(preferred_bpp=32)` 选中 `DRM_FORMAT_XRGB8888`
  （depth 24，R16/G8/B0，transp length 0，pitch 按 32 像素对齐为 `1280*4=5120`）。
  两者差异只有 alpha/transp 位域（`fb.opaque` 从 `0xff000000` 变 `0x00000000`）与行跨度；
  `boot-animation` 每次都按新 `fb.var` 重算 `channel[]` 并用 `fix.line_length` 写行，
  `XRGB8888` 在 DPU `mdp_format` 中 `alpha_enable=false`，alpha 字节不参与显示。
- **已确认：真正改变画面的事件是 `msmdrmfb` 注册 + boot-animation 触发的首次 atomic modeset，而不是
  boot-animation 自己改像素格式。** PLK110 DT 的 `mdss` 节点没有 `memory-region`，
  `msm_mdss_boot_display()` 返回假，`msm_drm_kms_init()` 走 `msm_kms_restart_display()`：
  `aperture_remove_all_conflicting_devices()` 注销 simplefb，并由 `msm_mdss_takeover()`
  对 MDSS 核心复位（assert 20 ms + deassert 20 ms）后重新写 UBWC 静态配置。随后 `msmdrmfb`
  注册；`drm_fb_helper_initial_config()` 只注册 fbdev 不做 modeset，内核又未启用
  `CONFIG_FRAMEBUFFER_CONSOLE` / `CONFIG_VT_HW_CONSOLE_BINDING`，所以是 boot-animation 打开新
  `fb0` 后调用 `FBIOBLANK(FB_BLANK_UNBLANK)`，经 `drm_fb_helper_blank()` →
  `drm_client_modeset_dpms()` 触发首次 atomic modeset 和 AD296 面板首次 `prepare`。
- **已确认的可见时间线（v2 journal 相对顺序）**：kernel 早期注册 simplefb、探测到
  `panel model: AD296` → `phone-init: started` 后启动 boot-animation → 约 1 s 后（`phone-init`
  等待 extroot 并启动 systemd 期间）`[drm] Initialized msm 1.13.0` / `msmdrmfb frame buffer device`
  → 同秒 `systemd-backlight` 的 Load/Save 服务启动 → 约 4 s 后 `denial-session` 启动并接管显示。
  因此用户看到的“阶段 2”正好落在 boot-animation 存活期间、simplefb→msmdrmfb 交接之后。
- **假设（未真机确认）**：交接时的颜色变化/花屏有三种主要来源，需用画面形态和日志区分：
  1. **面板 DDIC 重初始化带来的色彩/亮度变化（最可能解释“颜色变了但图形完整”）**：
     首次 `prepare` 会对 AD296 做 display-off 20 ms + sleep-in 120 ms + reset + 完整 init 序列 +
     PPS，并延迟 120 ms 退出 sleep；主line 初始化不启用 stock 的 gamma compensation、demura、
     Oplus color mode，DPU 首次 modeset 还会把 PCC/GC/LTM 全部关闭（线性直通）；
     `systemd-backlight` 在交接附近恢复保存的亮度值。这些都会让 logo/背景颜色或亮度与
     bootloader 阶段不同。
  2. **DPU/DSC/DSI 首帧路径缺陷（解释“花屏/色彩异常但尺寸正常”）**：若首次 modeset 后 DPU 对
     线性 `XRGB8888` 的 fetch/打包→DSC 4:2:2→DSI 链路或 AD296 初始化时序有问题，阶段 2 就会
     花屏；这与 Denial 阶段花屏同属 DPU/DSI/面板方向，且可发生在 Denial 启动之前，说明问题
     不限于 Denial 或 10-bit XR30+UBWC。
  3. **交接瞬态/重绘空窗（解释“闪一下黑/一闪花/logo 缩小”）**：MDSS 复位停掉 bootloader 扫描
     输出，命令模式面板保持最后一帧；simplefb 注销到新 fb0 之间 boot-animation 会 `forget()`
     并每 50 ms 重试；首次 `FBIOBLANK` 内部完成约 300 ms 面板熄灭-复位-初始化后，boot-animation
     才写入全黑与 logo。旧版还要在 unblank 后重算 layout/遮罩，空窗更长；若 msmdrmfb 的 GEM
     缓冲未清零，unblank 后可能短暂显示未初始化内容。

## 2. boot-animation 源码与镜像分析

### 2.1 渲染与生命周期（源码确认）

`phonewave-main/image/fastboot/boot-animation.c`（当前 HEAD 含 `932acc9`）：

- 入口 `main()`（802 行）打开 `/dev`、`/run`、`/sys/class/vtconsole`，解析内置 SVG 路径（月牙 +
  两条白色笔画），创建 `/run/boot-animation` FIFO 并加 `flock` 独占锁；每帧按 `FRAME_NS=1e9/60`
  （60 fps）循环。
- 屏幕探测 `master()`（741 行）→ `attach()`（670 行）：
  - 打开 `/dev/fb0`，要求 `bits_per_pixel` 为 16/24/32、`xres/yres >= 16`、
    `line_length >= xres * bytes`，否则 `forget()` 关 fd；
  - `FBIOGETCMAP` 只读探测 palette 首项（用于后面判断 master）。
- `held()`（719 行）：对当前 fb 调 `FBIOPUTCMAP` 写回探测调色板。
  - simplefb 无 `fb_setcmap`，走通用路径返回 0；
  - msmdrmfb 的 `DRM_FB_HELPER_DEFAULT_OPS` 带 `drm_fb_helper_setcmap()`：无 master 时
    `drm_master_internal_acquire()` 成功、TRUECOLOR 走 `setcmap_pseudo_palette()` 返回 0；
    Denial 持有 master 后内部获取失败返回 `EBUSY`，`held()` 返回 1；fb 消失返回 `ENODEV` → -1。
  - main 循环在 `held()>0` 持续 250 ms 后退出；因此 Denial 取得 master 后 boot-animation 会在
    约 0.25 s 内停止绘制并离开。
- `take()`（694 行）：首次接管新 fb 时调用。
  1. `console(0)` 尝试把名字含 `frame buffer` 的 vtconsole `bind` 写 0（在 Denial 内核上是空操作，
     见 §2.3）；
  2. `ioctl(fb.fd, FBIOBLANK, FB_BLANK_UNBLANK)`；
  3. `layout()` 重新计算 logo 尺寸/位置、通道表、遮罩；
  4. 分 64 行块把整屏写成 `fb.opaque`（背景黑），成功后置 `fb.taken = 1`。
- `render()`（541 行）按时间 `t`（开始/循环/结束动画）计算月牙与笔画的遮罩，把像素写入
  `fb.band`；`put()` 只把 logo 所在方形区域 `pwrite` 到 fb 的 `y0` 行。像素通道由 `channel(v,
  &fb.var.red/green/blue)` 按当前 fb 的位域映射。
- `layout()`（417 行）：宽度计算规则 `n = w * 28 / fb.var.width`（仅当
  `fb.var.width > 0 && < 1000`），否则肖像屏 `shorter * 2 / 5`，并夹在 `[shorter/4, shorter*9/20]`。
  当前 HEAD 版（`932acc9` 起）在“第二个 fb 像素尺寸相同”时复用 `fb.size` 与已光栅化遮罩；
  官方镜像的 `7e31e6a` 版没有这个复用，每次切换 fb 都重新计算并重新跑 `rasterize()`/`distances()`。

### 2.2 官方镜像中的版本与内容

解包官方 `init_boot.img`（LZ4 legacy ramdisk，cpio newc）：

- `/etc/init-boot-release`：`id=2026-12-20-7e31e6a`、`date=2026-12-20`、`version=7e31e6a`、
  `access=none`。
- `/init` SHA-256 `3fc4c6aeb7bddb3b746f60edf68f7b0a018c1934c32c9f256dfcd279b7e8ae8d`；第 45 行
  `boot-animation &` 在挂载 proc/sys/devtmpfs、tmpfs `/run`、configfs 后立刻后台启动，之后才建
  USB gadget、等待 `denial`/`userdata` 分区、挂根并 `switch_root` 到 systemd。
- `/bin/boot-animation` SHA-256 `5e58aa0c1b0064fb6c97cfd6a0465d3e4e712dfc2291c32e036f29cbbfc953df`。
- `init_boot-extroot.img` 解包后 `bin/boot-animation` 哈希相同，仅 `./init` 不同（extroot 等待
  `PARTNAME=denial` 逻辑），说明 v2/v3/v4/v5 的 boot-animation 与官方版一致。

`phonewave-main` 中 `boot-animation.c` 的相关提交（最新在前）：

| 提交 | 日期 | 内容 |
| --- | --- | --- |
| `210388f` | 2026-12-21 | init/phonewave-boot 更新，未改 boot-animation |
| `932acc9` | 2026-12-20 17:11 -0500 | 修复 simplefb → DRM handover 时 logo 尺寸跳变；复用同尺寸 fb 的尺寸/遮罩 |
| `7e31e6a` | 2026-12-20 18:35 +0100 | 官方 init_boot 打包时的源码提交（**不含** `932acc9`） |
| `1e1d255` | 2026-12-19 | 循环月牙追逐动画 |
| `0998b49` | 2026-12-19 | 通过持有的 /run 目录访问 /run |
| `8c0060e` | 2026-12-19 | Denial launcher 通过 FIFO 请求结束 |
| `cc87740` | 2026-12-19 | 开始/循环/结束三段动画 |
| `1da2b3e` | 2026-12-19 | 初版 boot-animation（early userspace 到 Denial） |

`932acc9` 的提交说明本身确认了交接现象：simplefb 的 `fb_var_screeninfo.width` 保持 `-1`，
layout 退回按较短边比例；DRM 驱动替换 `/dev/fb0` 后报告真实物理宽度，导致 logo 缩小。
在本机 1272x2772 面板上：

- simplefb 阶段：`width = 0xffffffff`（-1，u32），不满足 `<1000` → `n = 1272*2/5 = 508 px`；
- msmdrmfb 阶段：`connector->display_info.width_mm = 71` → `n = 1272*28/71 = 501 px`；
- 旧版（官方镜像实际运行）在交接后把 logo 从 508 px 缩成 501 px 并重新生成遮罩；
  新版（`932acc9` 及以后）保持 508 px。这不是花屏，但会在交接瞬间形成可见的尺寸/重绘变化。

### 2.3 控制台行为（内核配置确认）

v7.4 extroot 内核配置（`releases/local-infiniti-v74-extroot-v4/debug-extroot-v4/artifacts/kernel.config`）：

- `# CONFIG_FRAMEBUFFER_CONSOLE is not set`
- `# CONFIG_VT_HW_CONSOLE_BINDING is not set`

因此系统中不存在 fbcon 驱动，`/sys/class/vtconsole` 只有 dummy 控制台；boot-animation 的
`console(0)` 找不到名字含 `frame buffer` 的 vtconsole（且即使有，没有 `VT_HW_CONSOLE_BINDING`
也无法从用户态 unbind）。屏幕上不会出现 fbcon 文本或登录提示，交接时的画面完全由 boot-animation
的 `pwrite` 内容与 DPU/面板输出决定。

## 3. simplefb → msmdrmfb 渲染路径与交接机制

### 3.1 simplefb（阶段 1 / splash 及 boot-animation 前半段）

- DT `framebuffer@fc800000`（`arch/arm64/boot/dts/qcom/kaanapali-oneplus-infiniti.dts`）：
  `compatible = "simple-framebuffer"`，`width=1272`、`height=2772`、`stride=5088`、
  `format = "a8r8g8b8"`，并持有 bootloader 显示相关时钟。
- `drivers/video/fbdev/simplefb.c`：
  - `a8r8g8b8` = 32bpp、red `{offset 16,len 8}`、green `{8,8}`、blue `{0,8}`、transp `{24,8}`；
  - `simplefb_var.width/height` 初始为 `-1`，probe 只填 `xres/yres/bits_per_pixel/位域/stride`，
    不填物理尺寸；
  - `fix.line_length = stride = 5088`；
  - `simplefb_ops` 只有 `fb_setcolreg`/`fb_destroy`，无 `fb_blank`、无 `fb_setcmap`、无 DRM master。
- 内核日志：`simple-framebuffer fc800000.framebuffer: format=a8r8g8b8, mode=1272x2772x32,
  linelength=5088`、`fb0: simplefb registered!`。此时 simplefb 只是让 boot-animation 往
  bootloader 已经点亮的 framebuffer 内存里写图，扫描由 bootloader 配好的 MDSS/MDP 流水线完成。

### 3.2 msm_drm bind 与 MDSS 接管（时间线上的分界点）

`linux-perpetua-v74` PLK110 相关路径：

- `drivers/gpu/drm/msm/msm_mdss.c`：`kaanapali-mdss` 属于 `late_reset` 平台
  （`msm_mdss_init()` 第 463 行判断）；MDSS probe 不立刻复位核心，而是保存 `takeover_reset`，
  以便在 rescue 等不启动 msm 的场景下让命令模式面板保留最后一帧。注释明确说明：
  `Kaanapali's command-mode panels show only the frames the MDSS sends them: a reset here stopped
  the bootloader's scanout, and the panel kept its last frame`。
- `msm_drm_kms_init()`（`drivers/gpu/drm/msm/msm_kms.c:298`）：
  - `msm_mdss_boot_display(dev)`（`msm_mdss.c:745`）只检查父节点 `mdss` 是否有
    `memory-region`；PLK110 DTS 的 `mdss` 节点没有该属性 → 返回 false（`running = false`）。
  - 因此先执行 `msm_kms_restart_display()`（`msm_kms.c:284`）：
    1. `aperture_remove_all_conflicting_devices(drv->name)` 移除 simple-framebuffer 平台设备，
       注销 simplefb（旧 `/dev/fb0` 的持有者会看到 ENODEV）；
    2. `msm_mdss_takeover(dev)`（`msm_mdss.c:716`）：assert `DISP_CC_MDSS_CORE_BCR` 20 ms →
       deassert → 再等 20 ms → `msm_mdss_setup_ubwc()`。至此 bootloader 的扫描输出停止，
       命令模式面板保持最后一帧。
  - 随后 `priv->kms_init()`、`kms->funcs->hw_init()`、`drm_helper_move_panel_connectors_to_head()`、
    `drm_dev_register()`、`msm_drm_kms_post_init()`，最后 `pm_runtime_put(dev)`。
- 随后的 fbdev 注册发生在 `msm_drm_kms_post_init()`（`msm_kms.c:436`）里：
  `drm_client_setup(ddev, NULL)` → `drm_fbdev_client_setup()` → `drm_client_register()` 触发的
  initial hotplug 完成 `msm_fbdev_driver_fbdev_probe()` 与 `register_framebuffer()`，打出
  `fb0: msmdrmfb frame buffer device`。这里同样**只注册、不提交原子状态**。
- 显示驱动探测相对靠后：v2 journal 中 simplefb 在 kernel 早期注册，`panel model: AD296` 很早
  出现，但 `[drm] Initialized msm 1.13.0` 与 `msmdrmfb frame buffer device` 直到 05:32:15
  才出现（`phone-init started` 之后约 1 s），此时 boot-animation 已经在 simplefb 上画了
  1 s 多。

### 3.3 msmdrmfb 的 fbdev 参数（源码确认）

`drivers/gpu/drm/msm/msm_fbdev.c:88` 与 DRM fb helper：

- `drm_fbdev_client_setup()`：`dev->mode_config.preferred_depth` 为 0 → `color_mode = 32`。
- `drm_fb_helper_find_format()` → `drm_driver_color_mode_format(dev, 32)` →
  `drm_driver_legacy_fb_format(dev, 32, 24)` → `DRM_FORMAT_XRGB8888`；msm primary plane 支持
  `XRGB8888`（`XR24`），选中该格式，`surface_bpp = 32`、`surface_depth = 24`。
- `msm_fbdev_driver_fbdev_probe()`：
  - `pitch = min_pitch(ALIGN(surface_width, 32))`：`ALIGN(1272, 32) = 1280` 像素，
    `pitch = 1280 * 4 = 5120` 字节（simplefb 为 5088）；
  - 分配 `msm_gem_new(..., MSM_BO_SCANOUT | MSM_BO_WC | MSM_BO_STOLEN, ...)`，失败回退普通
    `SCANOUT|WC`；`msm_gem_object_set_name(bo, "stolenfb")`；
  - `drm_fb_helper_fill_info()` 填 `fb_var`：`drm_fb_helper_fill_pixel_fmt()` 对 depth 24
    设置 R16/G8/B0/V0 length 8/8/8/0；`line_length = fb->pitches[0] = 5120`。
- `drm_fb_helper_initial_config()`（`drivers/gpu/drm/clients/drm_fbdev_helper.c`）：
  `drm_client_modeset_probe()` 选择面板 preferred mode（`oneplus_aa601_get_modes()` 把数组第 0 项
  60 Hz 60 标记 `DRM_MODE_TYPE_PREFERRED`）→ `drm_fb_helper_single_fb_probe()` →
  `msm_fbdev_driver_fbdev_probe()` → `drm_setup_crtcs_fb()` 将 `info->var.width/height` 设为
  connector 的 `display_info.width_mm/height_mm = 71/157`；
  最后 `register_framebuffer(info)` 输出 `fb0: msmdrmfb frame buffer device`。
- **注意：此处只注册 fbdev，不做 atomic modeset/面板 prepare**；`drm_fb_helper_set_par()` 没有在
  initial_config 里被调用。

### 3.4 首次 modeset 的实际触发者：boot-animation 的 FBIOBLANK

由于没有 fbcon、没有其他 DRM client，`msmdrmfb` 注册后屏幕仍保持最后一帧，直到 boot-animation
下一次循环（≤50 ms）发现旧 fb0 失效、重新 `attach()` 新 fb0，并在 `take()` 中调用
`ioctl(fd, FBIOBLANK, FB_BLANK_UNBLANK)`：

1. `fbmem.c` `fb_blank_from_user()` → `msm_fb_ops.fb_blank` = `drm_fb_helper_blank()`
   （`drm_fbdev_helper.c:158`）；
2. `drm_fb_helper_blank(FB_BLANK_UNBLANK)` → `drm_fb_helper_dpms(info, DRM_MODE_DPMS_ON)` →
   `drm_client_modeset_dpms()` → 因 msm 使用 atomic modeset，走
   `drm_client_modeset_commit_atomic(client, active=true, check=false)`；
3. 该首次 atomic commit 触发 AD296 面板 `oneplus_aa601_prepare()`（`panel-oneplus-infiniti-aa601.c:2083`）：
   - `ctx->first_prepare_done` 初始为 false、`powered` 为 false：
     `oneplus_aa601_power_on()` 打开 VDDIO/VDD/enable/VDDR/VCI（bootloader 已上电时 regulator
     使能是幂等/短延时）；
   - 非 AA601（AD296）且首次 prepare：HS 模式发 display-off，`msleep(20)`，发 enter sleep，
     `msleep(120)`；
   - `oneplus_aa601_reset()`：reset GPIO 拉低 → 2–3 ms → 拉高保持 5–6 ms → 拉低，`msleep(25)`；
   - `oneplus_ad296_on()`（1239 行）：发送来自 vendor DT 的长初始化序列（含 gamma/亮度/
     loading 相关寄存器页）→ exit sleep → `msleep(120)` → display-on → `msleep(20)`；
   - `drm_dsc_pps_payload_pack()` + `mipi_dsi_picture_parameter_set()` 发送 AD296 DSC PPS
     （10bpc、native 4:2:2、slice 636x22 ×2、bpp 16<<4）；
   - 之后 `oneplus_aa601_enable()` 运行，然后 DPU 首次 atomic flush 扫描 `msmdrmfb` 的
     线性 `XRGB8888` 缓冲，DSI 输出 RGB101010+DSC 4:2:2。
4. 该 commit 中 DPU 颜色块状态（`dpu_crtc.c` `_dpu_crtc_setup_cp_blocks()`）：
   `needs_modeset=true` 且 `state->ctm`/`state->gamma_lut` 均为空 → `setup_pcc(NULL)` 写
   `PCC_DIS`、`setup_gc(NULL)` 写 `GC_DIS`，LTM `setup_ltm(NULL)` 写 `LTM_MODE=0`。
   即 DPU 首次扫描是**线性直通**，未加载任何 CTM/gamma LUT；`drm_crtc` 的 gamma/CTM 由后续
   Denial 使用（v2 journal 中 deniald 日志 `crtc_matrix=true crtc_curves=true`）。
5. 返回用户态后 `take()` 继续：`layout()`（旧版重算 501 px + 重跑 rasterize/distances）、
   整屏写黑、然后主循环 `render()` 写 logo 方块。`FBIOBLANK` 内部的面板熄灭-初始化占时约
   `power_on 约22 + display-off 20 + sleep-in 120 + reset 约33 + init 期间 sleep 120 + 20
   ≈ 335 ms`（不含 DSI 命令传输/DPU commit 时间），这是阶段 2 开始前最明显的黑屏/切换窗口。
6. 同时期 systemd 的 `systemd-backlight@backlight:9ac0000.dsi.0` 在 v2 journal 05:32:15
   启动并完成，向 `backlight` sysfs 写入保存的亮度；`oneplus_aa601_bl_update_status()` 在
   `panel.prepared` 为真后通过 `mipi_dsi_dcs_set_display_brightness_large()` 发亮度命令。
   这会与首次 prepare 的初始化/点亮交错，可能造成亮度跳变。

### 3.5 后续 Denial 接管（对照时间线）

v2 journal 05:32:19 起 `denial-session` 启动：`unable to become drm master, assuming unprivileged
mode`（先探测）→ `connected KMS output DSI-1 ... refresh_millihz=60000` →
`allocated output pool ... XR30 + Qcom_compressed` → `TEST_ONLY accepted` → 启动 Flutter/Stagecraft。
Denial 的 launcher 在真正启动 Denial 前写 `/run/boot-animation`，boot-animation 播放 0.9 s 结束
动画到黑屏；Denial 取得 DRM master 后 `FBIOPUTCMAP` 返回 EBUSY，boot-animation 在 250 ms 内退出。
也就是说 boot-animation 从 simplefb 一直画到 Denial 接管，**阶段 2 的屏幕内容持续约 3–4 秒**。

## 4. 为什么交接时会出现颜色变化或花屏

### 4.1 已排除/已确认的格式因素

- **不是 RGB 通道顺序错位**：simplefb `a8r8g8b8` 与 msmdrmfb `XRGB8888` 均为 R16/G8/B0、
  32bpp、小端内存序一致；boot-animation 按 `fb.var` 重新计算 `channel[]`。
- **alpha/transp 差异不改变显示**：simplefb `transp={24,8}` → `fb.opaque=0xff000000`；
  msmdrmfb `XRGB8888` depth 24 → `transp={0,0}` → `fb.opaque=0x00000000`。DPU 的
  `mdp_formats` 对 `XRGB8888` 使用 `INTERLEAVED_RGBX_FMT`（`alpha_enable=false`），
  `dpu_hw_setup_format_impl()` 不置 `SRCC3_EN`，alpha 字节不参与混合；DPU plane 默认
  plane alpha 为 0xffff（DRM 文档无 alpha 格式按 1.0 处理）。
- **行跨度差异已被正确处理**：simplefb `line_length=5088`，msmdrmfb `pitch=5120`；
  boot-animation 始终用 `fb.fix.line_length` 定位每行并检查 `line_length >= xres*bytes`，
  不会把 5088 的行布局误写到 5120 的缓冲（若未来有人手写 fb 访问才需注意）。
- **不是 fbcon 文本覆盖**：内核未启用 fbcon，且 `VT_HW_CONSOLE_BINDING` 未启用，
  `/sys/class/vtconsole` 无 frame buffer 控制台可绑定。
- **logo 尺寸会变**：官方 init_boot 使用的 `7e31e6a` 版在交接时把 logo 从 508 px 改为
  501 px 并重算遮罩；新版 `932acc9` 已避免。用户若看到只是“logo 突然小了/重绘一下”，
  这是已知 minor 行为，更新 init_boot 即可；若看到颜色/花屏需继续按下面假设排查。

### 4.2 假设 H1：面板 DDIC 重初始化 → 颜色/亮度/色域变化（“图形完整、颜色变了”）

- bootloader 阶段：MDSS/MDP 由 ABL/bootloader 配置，面板可能运行在 stock 显示驱动设置的
  color mode（vivid/sRGB/calibrated）、gamma compensation、loading effect、demura 等状态，
  亮度由 bootloader 写入。
- 主line 首次 `prepare`：AD296 被 display-off/sleep-in/reset/完整 init 重新初始化。
  `oneplus_ad296_on()` 的初始化序列来自 vendor DT，但：
  - 主line 没有启用 `oneplus_ad296_set_gamma()`（`gamma_compensation` sysfs 默认关；
    `ctx->gamma=false`，且 DT 中真实 gamma payload 是全 0 占位，见 `display-color-hdr-offline.md` §4.3）；
  - 没有 demura（mainline DPU 无 `SDE_FEATURE_DEMURA`，不读取 persist 校准，见同笔记 §4.4）；
  - 没有 Oplus stock 的 color mode 控制（vivid/sRGB/calibrated 能力只有 DT flag，
    用户态/DDIC 具体命令不在 mainline）；
  - loading effect 未显式开启（`ctx->loading_effect = NONE`）；
  - 亮度：`oneplus_ad296_on()` 不发送亮度命令，DDIC 复位/init 后亮度寄存器回到面板默认值；
    随后 `systemd-backlight` 在交接同秒恢复已保存亮度。
- DPU 首次 modeset 同时把 PCC/GC/LTM 设为 disabled（线性直通），不会补偿面板 gamma。
- **预期表现**：logo 形状、边缘和位置清晰，但整体色调（偏饱和/偏白/偏灰）、白平衡或亮度
  与阶段 1 可见地不同；切换瞬间有约 0.3 s 的黑屏/重初始化。若把 logo 颜色（#c7b7fa 淡紫、
  #ffffff 白）拍下来对比阶段 1，能看出是亮度/色调变化而非通道错位。

### 4.3 假设 H2：DPU/DSC/DSI 首帧扫描路径异常（“花屏/横纹/色块/整屏异常”）

- 阶段 1 的扫描输出由 bootloader 的 MDP 流水线完成；阶段 2 起由 mainline DPU 自行 fetch
  `msmdrmfb` 的线性 `XRGB8888`（8-bit RGB），经 mixer→DSPP（GC/PCC/LTM 关闭）→DPU INTF→
  DSC encoder（AD296 10bpc native 4:2:2）→DSI controller/PHY（RGB101010，DSC PPS）→面板。
  这是与阶段 1 完全不同的主机侧显示管线。
- 若这条管线在 PLK110 上有错（DSC 参数/4:2:2 打包、DSI 时序/PHY handover、首次上电复位、
  DPU 线性 fetch 格式打包等），阶段 2 就会出现空间花屏、横纹、色块或颜色异常。
- 这与 Denial 阶段花屏的关系：
  - Denial 的 `XR30 + Qcom_compressed`（UBWC）问题只影响 Denial 的 10-bit 压缩路径；
    `0031-dpu`/`0037-01` 试图修复但真机仍花屏（见 `display-upstream-survey.md`）。
  - boot-animation 的 msmdrmfb 路径固定是 **8-bit 线性 XRGB8888**（`0037-01` 移除所有 RGB
    压缩格式也不影响它，因为它本来就不压缩）。**如果阶段 2 在 msmdrmfb 就花屏，说明问题在
    Denial 启动前、8-bit 线性路径上就已存在，与 10-bit UBWC/Denial 用户态无关**，会把根因
    范围收敛到 DPU/DSI/DSC/面板初始化/首次上电 handover。
  - 反之，如果阶段 2 在同样的内核上正常而 Denial 桌面花屏，则说明 fbdev 的 8-bit 线性单平面
    路径正常，问题更偏向 Denial 使用的 10-bit/UBWC/多平面/Stagecraft 或 Denial 颜色管线。
- 因此阶段 2 是否花屏是一条非常有价值的二分证据；现有 v3/v4/v5 真机反馈如果只描述“进系统
  花屏”，需要补问/补拍阶段 2 本身。

### 4.4 假设 H3：MDSS 复位/首次上电 DSI PHY 时序（与 v5 变体直接相关）

- PLK110 的 `msm_mdss_boot_display()` 为假，msm bind 时执行 `msm_mdss_takeover()` 核心复位；
  同时 DSI host 在 `msm_dsi_host_register()` 置 `splash=true`，`boot_stream=false`（DT 无
  memory-region，且 `pll->handover` 走非 boot_stream 分支）。首次 `msm_dsi_host_power_on()`
  因 `splash` 跳过 `dsi_sw_reset()`，`msm_dsi_host_reset_phy()` 也因 `splash` 提前返回；
  PHY 启用时的 bootloader PHY lane timing 保存/加载路径在 PLK110 不成立（见
  `extroot-v5-build.md` §1、`display-upstream-survey.md` PR #341 条目）。
- 这些状态在阶段 2 第一次 DSI power-on/DPU commit 时生效；如果首次上电复位/PHY lane timing
  不对，阶段 2 就可能出现时序/数据错误导致花屏。v5 各变体的日志特征直接对应本假设：
  - v5a：`dsi-reset: splash=0 boot_stream=0 sw_reset=1` —— 阶段 2 强制走 controller/PHY reset；
    若阶段 2 花屏变化，指向首次上电 reset 旁路。
  - v5b：`dsi-phy: handover save+load boot timing t_lpx=...` —— 使用 bootloader PHY lane timing；
    若阶段 2 变化，指向 PHY timing handover。
  - v5f：`panel reset: 250 ms hold` —— 延长 AD296 首次 prepare 复位保持时间；若阶段 2 变化，
    指向 DDIC 复位时序。
  - v5e：`mdss: post-splash power-cycle quirk` —— 在 MDSS probe 时释放 boot-on 并重新上下电；
    若阶段 2 变化，指向 MDSS 域残留状态。
  - v5c（移除全部 10-bit RGB 格式）理论上**不应影响阶段 2**：msmdrmfb 用 `XRGB8888` 8-bit
    线性，`plane_formats` 仍保留 XR24；若 v5c 下阶段 2 发生变化，说明观察点/配置与预期不符
    （例如 fbdev 选了别的格式或日志抓取错误），需要先核对 `dpu-plane` 日志。
  - v5d（禁用 multirect）：fbdev 是单个全屏 primary plane，通常走 SSPP solo，理论上也不会改变
    阶段 2；可通过 `dpu-sspp ... multirect=0/0` 日志确认。

### 4.5 假设 H4：交接瞬态与重绘窗口（“闪一下/黑一下/未初始化内容”）

- MDSS 复位到首次 modeset 之间，面板保持最后一帧（命令模式 GRAM 静态保持），旧 fb0 被注销；
  boot-animation `held()` 得到 `ENODEV` → `forget()`，关闭旧 fd，之后每 50 ms 重试打开新 fb0。
- 首次 `FBIOBLANK` 返回前，面板经历 display-off/sleep/reset/init，屏幕会熄灭/变黑约 300 ms。
- `FBIOBLANK` 返回后、boot-animation 第一次 `pwrite` 前，DPU 已经在扫描 `msmdrmfb` 的
  fbdev buffer；该 buffer 来自 `MSM_BO_STOLEN`（失败回退普通 GEM），是否为零初始化取决于
  stolen 池内存来源（**未离线确认**）。若未清零，可能短暂显示旧内存内容/乱码，随后才被
  `take()` 的全屏黑与 logo 覆盖。官方镜像旧版还会在 `take()` 里先重算 layout/遮罩
  （501 px 的 `rasterize()`+两次 `distances()` 迭代），延长这个窗口；新版 `932acc9` 复用已有
  遮罩可缩短窗口。
- 若画面只是交接瞬间闪黑/闪一下后恢复正常的 logo，属于这一类；若持续花屏到 Denial 启动，
  则不属于单纯瞬态，回到 H1/H2/H3。

### 4.6 假设 H5：bootloader 与 mainline 的 DPU 色彩管线/面板颜色模式差异

- DPU 首次 modeset 将 PCC/GC/LTM 关闭，linear passthrough；如果 bootloader 的 MDP 在 splash/
  splash 后对 simplefb 做了 gamma/color-space 处理（或面板颜色模式被 stock 设为 vivid），而
  mainline 没有等价处理，就会看到阶段 2 颜色与阶段 1 不同。由于缺少 bootloader 侧源码和
  DDIC 寄存器读回，**离线无法确认 bootloader 是否做过这些处理**；但主line 首次 modeset 确实
  没有加载任何 CTM/gamma/LUT，且面板被完整重置，因此 H1/H5 共同构成“颜色变化”的最可能解释。
- 另外 HDR/gamut 相关：AD296 DT 声明 DCI-P3 HDR，但 mainline DSI connector 没有
  `HDR_OUTPUT_METADATA`/`Colorspace`/`max_bpc`，Denial 日志 `hdr=false`；boot-animation 阶段
  也没有 HDR 切换。因此阶段 2 的异常不是 HDR 模式切换触发；EDID/ICC 也只在 Denial 用户态生效。

## 5. 与现有笔记、补丁和真机现象的关系

- `notes/display-color-hdr-offline.md` 认为“boot animation 正常、deniald 接管后花屏”，并把
  `simplefb a8r8g8b8 正常` 作为论据；本笔记确认 boot-animation 实际上在运行中途切到了
  `msmdrmfb`（`XRGB8888` 线性），不再是 simplefb 路径，而且阶段 2 已是 DPU 扫描。
  如果用户在阶段 2 观察到花屏/颜色异常，那么“boot animation 正常”只对阶段 1（simplefb）
  成立，不能推出 DPU 线性 8-bit 路径或 Denial 格式表正常。
- `0037-01`（全 RGB 去压缩）仍花屏、`0031-dpu` 仍花屏：若阶段 2 也花屏，这两个补丁只排除了
  RGB UBWC 的影响，主因应转向 DPU linear XR24/DSC/DSI/面板首次上电交接；若阶段 2 正常，
  则问题仍在 Denial 的 10-bit/UBWC/多平面/Stagecraft 方向。
- v5 6 个变体都保留 0037-02 显示日志；测试时除了看系统阶段，请同时记录 boot-animation 阶段 1
  （simplefb）与阶段 2（交接后）是否花屏、颜色是否变化、logo 是否缩小，并抓取完整启动日志
  的时间顺序，这样才能确认哪一段对应哪个驱动路径。
- 旧版 boot-animation 的 logo 尺寸跳变（508→501 px）已在 phonewave `932acc9` 修复；若想让
  init_boot 里的 boot-animation 与新源码一致，可在 WSL 重新跑 `phonewave-main/image/init-boot`
  生成新的 init_boot ramdisk（本次未构建/未刷写，仅记录）。

## 6. 日志与诊断方案（离线准备，未执行）

### 6.1 现有日志能确认什么

在设备上抓取完整启动日志时，按单调时间排序查看以下事件（0 秒基准为内核启动）：

```sh
dmesg -t | grep -E 'simple-framebuffer|simplefb|panel model|Initialized msm|msmdrmfb|phone-init|dpu-plane:|dpu-sspp|dpu-vid:|dpu-dsc:|dsi-mode:|dsi-timing:|dsi-dsc:|dsi-reset:|dsi-phy:|mdss:|panel reset:|backlight'
journalctl -k -b -o short-monotonic --no-pager | grep -E 'simple-framebuffer|msmdrmfb|Initialized msm|dpu-|dsi-|panel|backlight'
```

v2 baseline 中应出现：

- 早期：`Console: colour dummy device 80x25`（无 fbcon 切换日志）、
  `simple-framebuffer fc800000.framebuffer: format=a8r8g8b8, mode=1272x2772x32, linelength=5088`、
  `fb0: simplefb registered!`、`panel-oneplus-infiniti-aa601 ... panel model: AD296`；
- `phone-init: started on ...`；
- 约 1 s 后：`[drm:dpu_kms_hw_init...] dpu hardware revision:...`、
  `[drm] Initialized msm 1.13.0`、`msm_dpu ... [drm] fb0: msmdrmfb frame buffer device`；
  `systemd-backlight` 服务启动/完成；
- 约 4 s 后：`denial-session` 启动、`connected KMS output DSI-1`、`allocated output pool ...`。

带 0037-02 的 v4/v5 内核还会在**首次 msmdrmfb atomic commit**时打印：

- `dpu-plane: prepare_fb [PLANE:...] fb[...] 1272x2772 fmt=XR24(0x34325258) mod=0x0(LINEAR) ubwc=0`
  （注意 0037-02 的 `fmt=%p4cc` 打印为 4 字符，XRGB8888 即 `XR24`）；
- `dpu-plane: check [PLANE:...] ... src=... dst=... crtc0`；
- `dpu-sspp: <SSPP> fmt=XR24 fetch_mode=0x0 ubwc=0 yuv=0 ...`；
- `dpu-sspp: ... multirect=0/0`（若出现非 0/0 需排查多 rect）；
- `dpu-vid: intf0 mode=... 1272x2772@60 wide_bus=... compression_en=1 dce_bytes_per_line=...`；
- `dpu-dsc: intf0 mode=... dsc=1.2 bpp=16 bpc=10 slice=636x22 count=2 chunk=... native_420=0 native_422=1 ...`；
- `dsi-mode: set ...`、`dsi-timing: mode=...`、`dsi-dsc: params ...`。

若阶段 2 花屏但日志中上述首次 commit 的 `fmt=XR24 mod=LINEAR ubwc=0` 和 DSC/DSI 参数正常，
说明格式表/参数层面无错，问题更偏向 DSI/PHY/面板时序或数据链路；若日志显示 `fmt` 不是 XR24
或 `ubwc=1`，则与预期不符，先查 fbdev 格式选择。

### 6.2 建议新增的内核诊断日志（不改逻辑，只加 pr_info）

在 WSL `linux-perpetua-v74` 的隔离 worktree 中加临时日志（与 0037-02 同模式，`pr_info_ratelimited`）：

1. `msm_kms.c`：
   - `msm_kms_restart_display()` 进入/退出时间戳、`aperture_remove_all_conflicting_devices()` 返回码；
   - `msm_mdss_takeover()` 复位 assert/deassert 前后时间戳；
   - `msm_mdss_boot_display()` 返回值和是否存在 `memory-region`。
2. `msm_mdss.c`：`mdss_probe()` 的 `late_reset` 值与 `takeover_reset` 是否取得。
3. `msm_fbdev.c`：`msm_fbdev_driver_fbdev_probe()` 打印 `surface_width/height/bpp/depth`、
   最终 `fourcc/pitch/size`、`fb_var` 的宽高/stride/transp。
4. `drm_fbdev_helper.c`：`drm_fb_helper_blank()` 打印 blank 参数与结果；`drm_client_modeset_dpms()`
   打印 active 与 commit 返回码（确认是 boot-animation 的 FBIOBLANK 触发首次 commit）。
5. `panel-oneplus-infiniti-aa601.c`：
   - `oneplus_aa601_prepare()` 入口/出口时间戳、`first_prepare_done`、`retained`、`rate_sent`；
   - `oneplus_ad296_on()` 前后、PPS 发送结果、`accum_err`；
   - `oneplus_aa601_bl_update_status()` 打印 `brightness`、`panel.prepared`、是否发送命令；
   - 记录 `ctx->gamma`、loading effect、hbm 状态，确认首次 stage2 未启用 gamma compensation。
6. `dpu_crtc.c`：首次 `dpu_crtc_atomic_begin/commit` 打印是否 `needs_modeset`、GC/PCC/LTM 关闭状态。
7. `dsi_host.c`：首次 `msm_dsi_host_power_on()` 打印 `splash`、`boot_stream`、`power_on`、
   PHY enable 返回；可选读取 DSI 错误/FIFO 状态寄存器并打印（确认有无 ECC/CRC/underflow）。

拿到日志后按时间线对齐：`simplefb registered` → `msmdrmfb registered` → `drm_fb_helper_blank(UNBLANK)`
→ `panel prepare start/end` → `first atomic commit` → `systemd-backlight write` → `Denial master`。

### 6.3 boot-animation 侧诊断（只改 init_boot，无需改内核/刷 boot）

可在 WSL 用 `phonewave-main/image/init-boot` 打包调试用 init_boot（仅测试）：

1. **加时间戳日志**：在 `attach()`/`held()`/`take()`/`forget()`/`main()` 首帧写入
   `/dev/kmsg` 或 stderr（init 已 `exec >>/dev/kmsg`，boot-animation 继承 stderr，但当前仅错误时
   打印）。记录每次打开 fb0 的时间、`fb_var`（`xres/yres/bpp/red/green/blue/transp`、
   `width/height`）、`fix.line_length`、`FBIOBLANK` 返回结果、旧 fb `ENODEV` 时刻、第一帧写入
   时刻。这能把阶段 2 的屏幕事件与内核日志精确对齐，并确认 `fb_var.transp`/`width` 实际值。
2. **图案诊断版本**：测试时把 logo 替换成全屏 RGB 条/灰阶渐变/纯色块（或同时叠加），拍下阶段 1
   与阶段 2 画面：
   - 红蓝互换 → 通道顺序问题（当前源码推断不会发生）；
   - 灰阶断阶/偏色但图案完整 → 面板 gamma/颜色模式/亮度（H1/H5）；
   - 横纹、错位、块状 → DPU/DSC/DSI 数据链路或面板初始化（H2/H3）。
3. **停止绘制对照版本**：在 `master()` 检测到 `fb0` 名称从 `simple` 变为 `msmdrmfb` 后先不写
   logo（或延迟 2 s 再写），观察阶段 2 初期的 msmdrmfb 缓冲是黑屏还是花屏：
   - 不绘制时也花屏 → 问题不在 boot-animation 写像素，而在 DPU/DSI/面板（H2/H3）；
   - 不绘制时黑屏正常，绘制后花屏 → 问题在 boot-animation 的 fb 写入/格式/时序（可继续查
     `fb.var`/pitch/内存一致性）；
   - 同时可观察 `take()` 中 `FBIOBLANK` 是否立即触发面板熄灭/重初始化，确认 300 ms 窗口。
4. **FBIOBLANK 时序记录**：在 `FBIOBLANK` 前后记录 CLOCK_MONOTONIC 时间，确认首次面板初始化
   耗时；若屏上黑屏时间过长/过短可作为 H4 证据。

### 6.4 用户态/根文件系统 A/B（无需内核改动，仅诊断）

- **亮度因素隔离**：在 extroot rootfs 临时 mask `systemd-backlight@backlight:9ac0000.dsi.0`
  （或比较 v2 journal 中 `systemd-backlight` 完成时刻与阶段 2 颜色变化是否同刻），看阶段 2
  亮度/色调变化是否消失。若消失，说明变化来自保存亮度恢复而非面板 init/gamma。
- **确认 fb0 交接属性**：在 init_boot 早期（`phone-init` 等待 extroot 期间）或 systemd 早期加
  一个只读轮询脚本，每 100 ms 记录 `/sys/class/graphics/fb0/{name,stride,virtual_size,bits_per_pixel}`
  与 `/proc/fb` 到 `/dev/kmsg`；可确认 simplefb→msmdrmfb 的准确时刻与属性（`msmdrmfb` 应在
  `drm_dev_register` 后出现）。注意 Denial 启动后会接管 DRM，查询 `fb0` 可能受影响，轮询只需
  覆盖前 5 s。
- **比较面板初始化与 stock**：对照 vendor DT 的 AD296 on-command/loading/gamma 序列与本机
  `oneplus_ad296_on()`（已知一致的部分见 `notes/display.md`），确认 bootloader 是否在 splash 后
  额外写入了 color mode/gamma/亮度；离线无法从 stock 用户态取证的部分列为真机/私有资产待查。
- **确认 init_boot 版本**：读取 `/run/phonewave-boot/init-boot`（`init` 会把
  `/etc/init-boot-release` 复制到 `/run/phonewave-boot/init-boot`，root 切换后仍可读）或从镜像
  解包确认 `version=7e31e6a`；测试新版 boot-animation 时，仅重打包 init_boot 并明确烧写范围，
  验证 logo 尺寸跳变是否消失。

## 7. 仅真机可确认的事项

1. 用户所说的“阶段 2 花屏/颜色变化”的精确画面形态：是黑屏闪烁/logo 尺寸变化、颜色/亮度偏移，
   还是持续空间花屏/横纹/色块？这决定 H1/H4 与 H2/H3 的主次。
2. v3/v4/v5a–v5f 各内核版本下阶段 2 是否花屏、颜色是否变化；尤其阶段 2 在 v5a/v5b/v5e/v5f
   是否随变体变化，以及 v5c/v5d 下阶段 2 是否保持原样。
3. 首次 msmdrmfb commit 的实际 `dpu-plane/dpu-sspp/dpu-dsc/dsi-dsc` 日志（XR24 linear、DSC
   1.2/10bpc/native 4:2:2/636x22/2 slice/bpp16）与阶段 2 画面是否对应；DSI 错误/underflow
   状态。
4. 面板首次 `prepare` 的 display-off/sleep-in/reset/init 是否成功（`accum_err`、复位保持时间），
   以及 `systemd-backlight` 恢复亮度是否与阶段 2 颜色变化同时发生。
5. bootloader 在 splash/boot-animation 阶段是否启用了 stock color mode/gamma/demura，以及
   DDIC 复位后的默认颜色/亮度状态；离线缺少 ABL/Oplus HAL/DDIC 状态读回，无法静态确认。
6. msmdrmfb 的 `MSM_BO_STOLEN` 缓冲在首次 unblank 前是否保证清零；若不保证，是否会造成阶段 2
   初期的短暂乱码（H4），需在真机用“不立即写屏”的 boot-animation 测试版本确认。
7. `932acc9` 之后的 boot-animation 更新到 init_boot 后，阶段 2 的 logo 尺寸跳变是否消失；
   以及是否应把该更新纳入后续 init_boot 构建（本次未构建/未刷写）。
