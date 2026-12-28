# Denial 用户态显示路径开关与零刷写 A/B 调研（M68）

最后更新：2026-12-28

范围与方法：纯离线只读调研，未接触设备、未刷写、未修改内核、未 push。输入为
`denial-mobile-2026.12.20` 的 `userdata.img`（Denial 0.7.6-1，解包后离线检查
`/usr/bin/deniald`、`/usr/bin/denialctl`、`/usr/bin/denial-session`、
`/usr/lib/denial-apps/settings`、`/etc/denial/{session.conf,outputs.conf}`、
`/usr/lib/systemd/system/denial.service`、`/etc/systemd/system/denial.service.d/user.conf`、
`/usr/share/doc/denial/README.md`、`/usr/share/denial/version`），以及仓库既有
`notes/display-color-hdr-offline.md`、`notes/display-upstream-survey.md`、
`notes/v74.md`、`notes/display.md`。对 `deniald` 做了 `strings` 提取和 AArch64
反汇编核对（stripped PIE，build-id `14d9e408…`）。不记录任何本机私有路径、
用户名或设备私有标识。

标记约定：**【确认】**= 配置模板、systemd unit、脚本或二进制反汇编直接证明；
**【推断】**= 由二进制字符串/控制流推导，尚未真机验证；**【假设】**= 需真机 A/B 才能判定。

## 1. 结论摘要

1. **没有文档化配置/环境变量可以强制 LINEAR、UBWC、DRM fourcc/modifier，或直接关闭
   direct scanout/overlay/underlay。** `outputs.conf` 模板与 parser 只有 connector 位置、
   `mode`、`scale`、`transform`、`disabled`、`vrr`、`scrolling_axis`、`primary`、
   `system_bar`、`maximize_padding` 这些字段；`session.conf` 注释和 systemd unit 也没有
   格式/修饰符/平面开关。
2. **最接近“关闭直通扫描”的隐藏开关是 `DENIAL_PLANES`（未文档化、内部实现）。** 二进制
   反汇编确认它只识别字符串 `off` 与 `observe`（未设置或其它值走默认路径）；镜像中同时
   存在日志串 `planes: direct frames are off for this session`、`planes: TEST_ONLY
   refuses direct ...`、`planes: overlay buffers`、`planes: registered hardware underlay
   buffer` 等。**【推断】** `DENIAL_PLANES=off` 会在本会话关闭 direct frame / 直通平面
   路径并回退到复制/普通合成；`observe` 更像是只观察/审计 direct 候选。它没有出现在任何
   模板或文档中，风险高于文档化变量，适合作为**零刷写诊断 A/B**，不建议当作正式修复。
3. **已确认的其它相关环境变量**：`DENIAL_NO_VULKAN=1` 让 shell 与输出帧走 GLES；
   `DENIAL_COMPOSER_CATCH_UP=copy|redraw` 控制合成器是复制上帧变化区还是重画；
   `DENIAL_RENDER_AHEAD=0|1` 控制输出调度器是否超前渲染；`DENIAL_NO_HARDWARE_CURSOR`
   为真时停用 DRM 硬件光标平面并回退（日志 `hardware cursor refused; using Stagecraft`）；
   `LIBGL_ALWAYS_SOFTWARE` 会被 `denial-session` 识别为 Mesa 软件渲染覆盖，Mesa 的
   EGL/GLES 走软件实现；`deniald` 在 `--software-rendering` 分支还会显式设置
   `LIBGL_ALWAYS_SOFTWARE=1` 与 `MESA_LOADER_DRIVER_OVERRIDE=kms_swrast`。
4. **建议的零刷写 A/B 顺序**：先做日志基线（journal 中 `allocated output pool` /
   `scanout imported` 的 fourcc+modifier）→ `DENIAL_NO_VULKAN=1`（GLES 渲染器）→
   叠加 `LIBGL_ALWAYS_SOFTWARE=1`（软件 Mesa EGL/GLES，潜在 LINEAR/8-bit 回退）→
   `DENIAL_PLANES=off`（关闭 direct frame，若推断成立）→ 叠加
   `DENIAL_RENDER_AHEAD=0`、`DENIAL_COMPOSER_CATCH_UP=redraw` 做渲染/调度对照；
   若只怀疑光标，单独试 `DENIAL_NO_HARDWARE_CURSOR=1`。
5. **是否需要改用户态代码**：若只是想切换渲染器/调度/诊断，改配置即可；若要**强制**
   特定 DRM format/modifier（例如强制 LINEAR XR30、强制 8-bit XR24/AR24、只禁 overlay
   或 underlay），**配置和现有环境变量都做不到**，必须修改 `deniald` 的 `denial_kms`
   （或 `stagecraft` / 内置 Smithay）源码并重新打包；内核侧 `0037-01` 已试过全 RGB 去压缩
   仍花屏，因此“用户态强制 LINEAR”首先是一个低成本隔离实验，不能保证就是修复。真正
   面板/DSC/10-bit/首次上电类根因仍需内核侧处理。

## 2. 配置与启动链路复核

### 2.1 `/etc/denial/session.conf` 与 systemd

- **【确认】** `/etc/denial/session.conf` 由 `/usr/bin/denial-session` 在启动时直接
  `source`（shell 脚本），因此可以写 `export VAR=value`；脚本随后读取
  `DENIAL_SHELL_PROFILE`、`DENIAL_NO_PREDECESSOR`、`DENIAL_XWAYLAND_SCALE_MODE`、
  `DENIAL_FLUTTER_BUNDLE`、`DENIAL_OUTPUT_CONFIG`、`DENIAL_SYSTEM_OUTPUT_CONFIG`、
  `DENIAL_SESSION_CONFIG`、`DENIAL_DRM_DEVICE`、`DENIAL_RENDER_DEVICE`、
  `DENIAL_DISPLAY_WAIT` 等，并把环境传给 `deniald`。
- **【确认】** `/usr/lib/systemd/system/denial.service` 默认
  `Environment=DENIAL_RENDER_AHEAD=1`（另有 `DENIAL_SHELL_PROFILE=mobile`、
  `DENIAL_CPU_PLACEMENT=1`、`DENIAL_UI_CPU_MIN=1024`）；`denial.service.d/user.conf`
  设置运行账号、`XDG_RUNTIME_DIR=/run/user/961`、D-Bus 与
  `DENIAL_FIRST_USER_HELPER`。新增 drop-in（例如
  `/etc/systemd/system/denial.service.d/10-display-ab.conf`）可用多行
  `Environment=...` 追加或覆盖这些变量（drop-in 的 Environment 覆盖主 unit）。
- **【确认】** `outputs.conf` 解析顺序：`DENIAL_OUTPUT_CONFIG` > 用户
  `$XDG_CONFIG_HOME/denial/outputs.conf`（存在时）> `/etc/denial/outputs.conf`；
  可写普通文件直接作为 live state；只读文件/符号链接同步到
  `$XDG_STATE_HOME/denial/outputs.conf`；当使用系统配置且
  `/etc/denial/outputs.conf.d/*.conf` 存在时，drop-in 按 C 排序合并，后面的同名
  output/setting 覆盖前面的，合并结果再写入 state。`/etc/denial/outputs.conf`
  为 root 0644，普通 `denial-setup` 会话不可写，因此 `outputs.conf.d` 可用。
- **【确认】** `outputs.conf` 支持的键（模板 + parser 错误串）：`<connector>=X,Y[,...]`、
  `mode=<OUT>,W,H,REFRESH_MILLIHZ`、`scale=`、`transform=`、`disabled=`、`vrr=`、
  `scrolling_axis=`、`primary=`、`system_bar=top|bottom,THICKNESS[,OUTPUT]|hidden`、
  `maximize_padding=`。parser 的错误/重复提示也只围绕这些键（`duplicate scale`、
  `duplicate transform`、`duplicate VRR output`、`duplicate mode`、
  `invalid persistent output scale` 等）。**没有** format、modifier、fourcc、UBWC、
  direct-scanout、overlay、underlay、renderer、plane 字段；写未知键会得到
  `invalid output config` 一类的拒绝。

### 2.2 `settings.json`、`denialctl` 与文档

- **【确认】** `/usr/bin/denialctl` 的 usage 只有：`status`、`outputs`、`windows [--json]`、
  `color`（`correction` / `hdr` / `icc` / `lut` / `apps` / `app` / `tune`）、
  `ui`（`status` / `setup` / `reload` / `auto-reload`）、`--json`、`--no-wait`、
  `--socket`。没有 plane/format/modifier/renderer/scanout 的运行时子命令。
  颜色相关命令（`color correction/icc/lut/hdr/tune`）只影响 ICC/LUT/CTM/gamma/HDR
  信号，不能改扫描格式或关闭压缩。
- **【确认】** `denial-settings`（35 MB Flutter 应用）和 `/usr/share/denial` 中未发现
  `DENIAL_PLANES`、`outputs.conf` 之外的新显示 scanout 设置；包 `/usr/share/doc/denial/README.md`
  只描述 “Direct scanout: opaque fullscreen games and video go straight to the display's
  primary plane, with shell overlays placed on a hardware overlay plane”，没有给出开关。
- **【确认】** 根文件系统内除 `deniald` 二进制外没有 `DENIAL_PLANES` 字符串（doc、脚本、
  配置均无）；因此所有 `DENIAL_*` 未文档化开关都只存在于二进制实现中。

## 3. `deniald` 环境变量逐项核对（二进制字符串 + 反汇编）

说明：`deniald` 的读取器对 `DENIAL_*` 名称还实现了旧拼写 `DENIA_*` 的回退查找
（二进制中可见 `DENIA_` 字面量，和 `denial-session` 中
`DENIAL_SHELL_PROFILE-${DENIA_SHELL_PROFILE-...}` 的兼容处理一致）；以下均以
`DENIAL_*` 为准。布尔型 helper 把大小写不敏感的 `1`、`on`、`yes`、`true` 视为真
（其它值/未设置视为假）。

| 变量 | 取值/解析（【确认】） | 作用与影响 | 证据/备注 |
| --- | --- | --- | --- |
| `DENIAL_NO_VULKAN` | 布尔；`=1`（模板示例） | 强制 shell 和输出帧用 GLES 渲染；日志 `DENIAL_NO_VULKAN: the shell and output frames render with GLES`；Stagecraft/Vulkan 路径不可用时回退 `Stagecraft unavailable; composing with GLES` | `session.conf` 有注释文档；二进制读取处附近有上述日志串，并保存 `!value` 到 Vulkan 开关 |
| `DENIAL_COMPOSER_CATCH_UP` | 字符串，只接受 `copy` 或 `redraw`（默认 `copy`）；其它值警告 `... is copy or redraw; copying` | `copy` 复制上帧变化区，`redraw` 重新绘制变化区；改变合成器合帧方式，不改 DRM fourcc/modifier | `session.conf` 文档 + 反汇编比较字面量 `copy`/`redraw` |
| `DENIAL_RENDER_AHEAD` | 只接受字符串 `0` 或 `1`；非法值告警 `DENIAL_RENDER_AHEAD must be 0 or 1; rendering ahead disabled` | 输出调度器是否超前渲染；systemd unit 默认注入 `=1`，`=0` 可作零刷写对照 | unit 默认值 + 反汇编比较 `'0'`/`'1'`；日志还有 `outputs render ahead unconditionally (DENIAL_RENDER_AHEAD=1)` |
| `DENIAL_PLANES` | **未文档化内部项**；只识别 `off`、`observe`，未设置/其它值走默认状态 | **【推断】** `off` 关闭本会话 direct frame/直通平面路径，日志 `planes: direct frames are off for this session`；`observe` 推测为只观察/审计 direct 候选；会影响 direct/overlay/underlay 尝试，但具体回退形态未真机确认 | 二进制字符串 0x12a738 + 解析函数只比较 `off`/`observe`；附近还有 `planes: TEST_ONLY refuses direct`、`no overlay plane was tried`、`direct-bypass output pipeline` 等日志 |
| `DENIAL_NO_HARDWARE_CURSOR` | 布尔（未文档化） | 为真时跳过硬光标平面发现/使用，回退到 Stagecraft/软件光标；日志 `hardware cursor refused; using Stagecraft`；只影响光标平面，不改主扫描格式 | 二进制 0x20b4cf；`env_bool` 后直接跳过硬光标分支 |
| `DENIAL_OUTPUT_FRAME_TRACE` | 布尔（未文档化） | 开启输出帧时间戳/跟踪（进入 `clock_gettime` 记录路径），仅诊断日志，不改变显示路径 | 二进制 0x20e998；`env_bool` 后调用时钟读取并走 trace 字段 |
| `DENIAL_RENDER_AUDIT` | 布尔（未文档化） | 开启渲染审计/诊断日志（CPU 选择、frame audit 等），不改变 scanout 格式或平面拓扑 | 二进制 0x12a725；`env_bool` |
| `DENIAL_STAGECRAFT_FRAME_LOG` | 非空且不等于 `0` 的字符串视为开启（未文档化） | Stagecraft 每帧日志；诊断用 | 二进制 0x134094；解析逻辑比较长度为 1 且字符为 `'0'` |
| `DENIAL_COMPOSER_UNSPECIALIZED` | 存在/真值（【推断】未文档化；未逐项反汇编确认解析细节） | 强制 Stagecraft pipeline 不特化（`Stagecraft pipeline compile thread did not start; the compose and glass programs stay unspecialized`），改变 Stagecraft 渲染/编译路径，诊断用 | 二进制 0x133f51；字符串含 `DENIAL_COMPOSER_UNSPECIALIZED` |
| `DENIAL_COMPOSER_NO_PINS` | 非空且非 `0`（【确认】未文档化） | Stagecraft 禁用 pins 的诊断开关 | 二进制 0x134174；与 `STAGECRAFT_FRAME_LOG` 相同解析形态 |
| `DENIAL_COMPOSER_GPU_TIMING` | 存在/真值（【推断】未文档化；未逐项反汇编确认解析细节） | 记录 Stagecraft GPU 时间（`Stagecraft GPU time per submission`） | 二进制 0x13678e |
| `DENIAL_VULKAN_VALIDATION` | 存在/真值（【推断】未文档化；未逐项反汇编确认解析细节） | 启用 Vulkan validation layer（`Vulkan shell needs VK_KHR_swapchain` 附近） | 二进制 0x136753 |
| `DENIAL_VULKAN_FORCE_FALLBACK` | 有符号十进制整数（`parse int`；非布尔） | 内部 Vulkan fallback 调试/强制参数；具体含义未从字符串确认，不建议用于正式 A/B | 二进制 0x2060d7；解析器支持可选 `+`/`-` 并按十进制累加 |
| `DENIAL_OPAQUE_WINDOWS` | 布尔（【推断】未文档化；未逐项反汇编确认解析细节） | 强制窗口按不透明处理以省内存/带宽（`windows stay opaque: too little memory for translucent ones`），不改变输出格式 | 二进制 0x20677d |
| `LIBGL_ALWAYS_SOFTWARE` | Mesa 标准环境变量；`denial-session` 检测并记录，`deniald` 在 `--software-rendering` 分支会显式写入 `LIBGL_ALWAYS_SOFTWARE=1` 与 `MESA_LOADER_DRIVER_OVERRIDE=kms_swrast` | 让 Mesa EGL/GLES 走软件渲染；`denial-session` 的 `--check` 显示 `Mesa rendering environment override`；`deniald` 日志 `using Mesa software rendering`。注意：只设置它而不同时设 `DENIAL_NO_VULKAN=1` 时，Vulkan 渲染（Stagecraft）仍可能使用硬件 Vulkan | `session.conf` 注释 + 二进制 0x20669d / 0x2066b2 / 0x2066cd；`denial-session` 仅对 `vmwgfx` 自动传 `--software-rendering`，所以用户在 `session.conf` 设置 `LIBGL_ALWAYS_SOFTWARE=1` 时不经过 `deniald` 的 `kms_swrast` 覆盖分支，由 Mesa 自身选择软件实现 |
| `DENIAL_REFRESH_FLOOR` | 正整数 Hz（【确认】文档+日志 `is not a rate in Hz; ignored`） | 限制 fullscreen 内容自动降低刷新率的下限；前提是面板支持无 modeset 切换；不影响格式/平面 | `session.conf` 注释；见 `display-color-hdr-offline.md` §3.5 |
| `DENIAL_RUST_LOG` | 字符串（默认 `denial=info,smithay=warn`） | 设置 tracing 日志级别；`denial=debug,smithay=info` 可拿到 `kms_state` 的 `allocated output pool` / `TEST_ONLY` 等详细行 | `denial-session` 的 `export RUST_LOG="${DENIAL_RUST_LOG:-...}"`；journal 中 `deniald` 日志 |

### 3.1 二进制中没有发现的开关

- **【确认】** 枚举 `deniald` 全部 `DENIAL_*` 字符串后，没有 `DENIAL_LINEAR`、
  `DENIAL_NO_UBWC`、`DENIAL_FORCE_*FORMAT*`、`DENIAL_DIRECT_SCANOUT`、
  `DENIAL_NO_OVERLAY`、`DENIAL_NO_UNDERLAY` 等变量。除 `DENIAL_PLANES` 外，没有
  发现控制 DRM plane/modifier 的运行时入口。
- **【确认】** 扫描池格式逻辑只在失败时回退 LINEAR：
  - `scanout allocation received no usable DRM modifier`
  - `could not allocate a tiled/compressed scanout pool; falling back to LINEAR`
  - `optimized scanout allocation failed (...)` / `LINEAR fallback failed (...)`
  - `no overlay plane takes AR24: no overlay buffers`
  - `lazily allocated hardware underlay buffer` / `lazy hardware underlay allocation ...`
  - `scene imported output-local scanout directly; retaining direct Flutter pool`
  - `Stagecraft: storage import failed; trying another modifier` / `no ABGR8888 modifier both EGL renders and Vulkan samples`
  这些是内部错误/回退路径，不是用户可配置的“强制 LINEAR”开关。

## 4. 零刷写 A/B 配置片段

以下均为**设备端配置**；修改前建议先备份原文件。除 `outputs.conf` drop-in 外，环境变量
改变都需要重启 Denial 会话（`systemctl restart denial.service`）才生效；重启会中断当前
图形会话，请通过 SSH/串口/调试控制台执行。所有 A/B 都不刷写 boot/kernel，属于零刷写。

### 4.1 日志基线与验证命令

重启后先记录当前输出池格式/修饰符与是否走 direct/overlay/underlay：

```sh
# 1) 当前 Denial 会话日志（denial-session 用 systemd-cat -t deniald 写 journal）
journalctl -b -u denial.service --no-pager | grep -Ei 'deniald|denial_kms|output pool|scanout|DrmFourcc|Qcom_compressed|Linear|XR30|XR24|planes:|TEST_ONLY|underlay|overlay|GLES|Vulkan|Stagecraft|software rendering|DENIAL_' | tail -n 200

# 2) 控制面状态（denial-setup 会话中，或加 --socket）
denialctl --json status
denialctl outputs
denialctl color

# 3) 如果 journal 里看不到细节，在 drop-in 加 RUST_LOG 级别（见 4.2）
```

重点看这些日志字段组合：

- `allocated output pool output=DSI-1 format=DrmFourcc(XR30) scanout=Some(DrmFormat { code: DrmFourcc(XR30), modifier: Qcom_compressed })`
- `scene imported output-local scanout directly; retaining direct Flutter pool`
- `lazily allocated hardware underlay buffer output="DSI-1" format=DrmFourcc(...) modifier=...`
- `planes: TEST_ONLY accepts direct ...` / `planes: TEST_ONLY refuses direct ...`
- `planes: direct frames are off for this session`（若 `DENIAL_PLANES=off` 生效）

### 4.2 环境变量方案 A：systemd drop-in（推荐，便于整组回退）

创建 `/etc/systemd/system/denial.service.d/10-display-ab.conf`：

```ini
[Service]
# 打开调试日志，确认实际格式/修饰符/平面路径
Environment=DENIAL_RUST_LOG=denial=debug,smithay=info
# 对照 1：强制 GLES 渲染（shell + 输出帧）
Environment=DENIAL_NO_VULKAN=1
# 对照 2：叠加 Mesa 软件渲染（与 GLES 一起用，避免 Vulkan/Turnip 仍走硬件）
#Environment=LIBGL_ALWAYS_SOFTWARE=1
# 对照 3：内部开关，推断关闭 direct frame/直通平面（先单独试 off，再试 observe）
#Environment=DENIAL_PLANES=off
#Environment=DENIAL_PLANES=observe
# 对照 4：关闭超前渲染、改重画 catch-up
#Environment=DENIAL_RENDER_AHEAD=0
#Environment=DENIAL_COMPOSER_CATCH_UP=redraw
# 对照 5：关闭硬件光标平面（只影响光标）
#Environment=DENIAL_NO_HARDWARE_CURSOR=1
# 诊断日志（按需单项开，不要同时全开）
#Environment=DENIAL_OUTPUT_FRAME_TRACE=1
#Environment=DENIAL_RENDER_AUDIT=1
#Environment=DENIAL_STAGECRAFT_FRAME_LOG=1
#Environment=DENIAL_COMPOSER_GPU_TIMING=1
```

应用与回退：

```sh
systemctl daemon-reload
systemctl restart denial.service
# 回退：删除该 drop-in 或注释对应 Environment 行后再次 daemon-reload + restart
# rm /etc/systemd/system/denial.service.d/10-display-ab.conf
# systemctl daemon-reload && systemctl restart denial.service
```

### 4.3 环境变量方案 B：写入 `/etc/denial/session.conf`

`session.conf` 会被 `denial-session` 直接 `source`，所以必须用 `export`（只写
`VAR=...` 不会传给 `deniald`）。在文件末尾追加一小段独立注释块，便于整体删除：

```sh
# === display A/B (M68) ===
export DENIAL_RUST_LOG=denial=debug,smithay=info
export DENIAL_NO_VULKAN=1
# export LIBGL_ALWAYS_SOFTWARE=1
# export DENIAL_PLANES=off
# export DENIAL_RENDER_AHEAD=0
# export DENIAL_COMPOSER_CATCH_UP=redraw
# export DENIAL_NO_HARDWARE_CURSOR=1
```

注意：`session.conf` 中的 `LIBGL_ALWAYS_SOFTWARE=1` 只通过 Mesa 环境变量生效；
`denial-session` 的 `software_rendering` 只针对 `vmwgfx` 自动触发
`--software-rendering`，不会因为该变量传 CLI 参数。与 `DENIAL_NO_VULKAN=1` 组合
才能保证 shell 渲染走 GLES 软件路径。

### 4.4 `outputs.conf` drop-in（只影响模式/布局，不能改格式）

如需固定启动刷新率或做模式对照，可创建
`/etc/denial/outputs.conf.d/10-display-ab.conf`（注意：若用户存在可写的
`~/.config/denial/outputs.conf`，会优先于系统配置；本镜像系统配置为只读 root 文件，
drop-in 会生效）：

```conf
# 固定 60 Hz 模式（与当前 image/phonewave 默认一致）
mode=DSI-1,1272,2772,60000
# 可选：其他面板模式做对照（按 AD296 支持列表选择，需真机验证）
# mode=DSI-1,1272,2772,120000
# 可选：布局/缩放对照（与花屏格式无关）
# scale=DSI-1,1.0
```

**不要**在 `outputs.conf` 里写 `format=`、`modifier=`、`linear=`、`ubwc=` 等键：
parser 只认识模板列出的键，未知行会被当作配置错误/忽略。

### 4.5 推荐 A/B 矩阵

| 组 | 配置 | 想隔离的变量 | 期望观察 |
| --- | --- | --- | --- |
| 基线 | 默认（`DENIAL_RENDER_AHEAD=1`，无其它覆盖） | Denial Vulkan/Stagecraft + XR30+Qcom_compressed | 复现花屏；记录 `allocated output pool` / `direct scanout` / `underlay` 日志 |
| A1 | `DENIAL_NO_VULKAN=1` | Vulkan/Stagecraft ↔ GLES 渲染器 | 是否仍花屏；journal 是否出现 GLES/Stagecraft unavailable；format 是否仍 XR30+Qcom_compressed |
| A2 | `DENIAL_NO_VULKAN=1` + `LIBGL_ALWAYS_SOFTWARE=1` | GPU 渲染/GBM 分配器 ↔ Mesa 软件 EGL/GLES | 是否花屏变化；是否出现 `using Mesa software rendering`、scanout 回退 LINEAR/8-bit（【假设】） |
| A3 | `DENIAL_PLANES=off`（内部变量，单独试） | direct frame/overlay/underlay 直通平面 ↔ 复制/普通合成 | journal 是否出现 `planes: direct frames are off for this session`、`no overlay plane was tried`；画面是否变化 |
| A4 | `DENIAL_RENDER_AHEAD=0` + `DENIAL_COMPOSER_CATCH_UP=redraw` | 输出调度/帧复制 ↔ 同步重画 | 是否改变花屏/闪烁形态；不改格式 |
| A5 | `DENIAL_NO_HARDWARE_CURSOR=1` | 硬件光标平面 ↔ Stagecraft/软件光标 | 只应在光标相关区域有差异；整屏花屏基本不变 |
| A6 | `DENIAL_PLANES=observe` | 内部观察模式 | 不改画面；看是否输出额外 `planes:` 审计日志，用于确认 direct 候选/拒绝原因 |

每做完一组都要对比 journal 中的 fourcc/modifier 与画面；A1–A5 都无需改内核或刷写。
A3/A6 是未文档化内部变量，建议只在调试 drop-in 中使用，验证后删除。

## 5. 是否存在需要改用户态代码的修复方向

### 5.1 配置/环境变量能做到的边界

- **【确认】** 用户态配置能改的只有：
  1. 渲染器/合成器路径：`DENIAL_NO_VULKAN`（GLES）、`LIBGL_ALWAYS_SOFTWARE`
     （Mesa 软件 GL），以及诊断性的 Stagecraft/Vulkan 开关；
  2. 输出调度/合成策略：`DENIAL_RENDER_AHEAD`、`DENIAL_COMPOSER_CATCH_UP`；
  3. 光标平面：`DENIAL_NO_HARDWARE_CURSOR`；
  4. 输出模式/布局/缩放/旋转/VRR/启用：`outputs.conf`；
  5. 颜色/HDR：`denialctl color` / `settings.json` color 设置（见 M57 文档）；
  6. （推断）直通平面关闭：未文档化 `DENIAL_PLANES=off|observe`。
- **【确认】** 用户态没有可配置入口去：
  - 强制某个 DRM fourcc（例如强制 `XRGB8888/ARGB8888` 8-bit，或禁止 `XR30`）；
  - 强制 modifier（LINEAR / Qcom_compressed）或关闭 UBWC；
  - 单独关闭 overlay 平面或硬件 underlay 平面（`DENIAL_PLANES` 是整体 direct 开关，
    且语义未文档化）；
  - 强制单平面/关闭多平面合成拓扑或指定 DPU mixer/DSC 配置（后者属于内核）。

### 5.2 用户态代码级选项（需要改 `deniald`/相关 crate）

Denial 包元数据显示版本 `0.7.6-1`、URL
`https://github.com/denialwm/denial`；`denialctl` UI 开发路径也引用
`https://github.com/denialwm/denial.git`。离线镜像内**没有** Denial 源码树/源码包，
只有 stripped 二进制；二进制调试字符串显示内部 crate/文件包括
`denial_kms`（`kms/src/kms_state.rs`、`kms/src/gpu_transfer/mod.rs`、
`kms/src/gpu_transfer/vulkan.rs`、`kms/src/egl_context.rs`、`kms/src/drm_vulkan.rs`）、
`denial_stagecraft`（`stagecraft/src/lib.rs`、`plane_candidates.rs`、`slice_pool.rs`、
`convert.rs` 等）、`denial_color`，以及内置的 Smithay fork（DRM 后端路径可见
`src/backend/drm/...`、`src/backend/renderer/gles/...`、`src/backend/allocator/...`）。
若网络可用，公开源码仓库是后续补丁的前提；本次未联网、未获取源码。

如果要做用户态强制策略，建议按以下优先级改：

1. **强制 LINEAR / 指定 fourcc 的扫描池（最贴近本次花屏诊断）**
   - 位置：`denial_kms` 的扫描池分配与 modifier 选择逻辑（对应日志
     `no output pool format allocated`、`scanout allocation received no usable DRM
     modifier`、`could not allocate a tiled/compressed scanout pool; falling back to
     LINEAR`、`lazily allocated hardware underlay buffer`）。
   - 改法：在候选 DRM format/modifier 列表构建时增加环境变量（例如
     `DENIAL_FORCE_SCANOUT_LINEAR=1`，或 `DENIAL_FORCE_SCANOUT_FOURCC=xr24|xr30`），
     过滤 GBM 返回的 modifiers 只保留 `DRM_FORMAT_MOD_LINEAR`，或在 SDR/非 HDR 时
     把候选 fourcc 限制为 `XRGB8888/ARGB8888`；保留现有失败回退和日志。
   - 效果评估：这属于**不刷内核**即可验证 “XR30+UBWC / XR30 linear / XR24 linear”
     三态的路径；但 `notes/display-upstream-survey.md` 已记录 `0037-01` 内核侧强制
     去掉压缩后仍花屏，说明即使 Denial 用 LINEAR 也可能仍花屏；若 LINEAR 无效再强制
     8-bit XR24 可区分 10-bit 线性→DSC/面板路径问题。**能隔离变量，不保证修复**。
2. **显式关闭 direct scanout / overlay / underlay（若 `DENIAL_PLANES=off` 语义不满足）**
   - 位置：`stagecraft/src/plane_candidates.rs` 与 `denial_kms` 的直通帧/平面选择
     （日志 `planes: direct frames are off for this session`、`planes: overlay plane
     limit`、`no overlay plane takes AR24: no overlay buffers`、`lazily allocated
     hardware underlay buffer`、`direct-bypass output pipeline`）。
   - 改法：增加独立开关（`DENIAL_NO_DIRECT_SCANOUT` / `DENIAL_NO_OVERLAY` /
     `DENIAL_NO_UNDERLAY`）在候选生成阶段返回空列表，迫使走 GPU 复制/合成；若现有
     `DENIAL_PLANES=off` 已实现整体关闭，可把它正式文档化/暴露为配置项，避免再改代码。
3. **在 Stagecraft/EGL 侧约束 format/modifier 协商**
   - 位置：`stagecraft` 的 storage/modifier 选择与 `kms/src/egl_context.rs`、
     `gpu_transfer/vulkan.rs`（日志 `Stagecraft storage import failed; trying another
     modifier`、`no ABGR8888 modifier both EGL renders and Vulkan samples`、
     `using Vulkan driver for the selected DRM node`）。
   - 改法：如果强制 LINEAR/8-bit 后 Stagecraft 仍因 EGL/Vulkan 双端 modifier 交集
     找不到可用格式，需要在 Stagecraft 候选交集处只接受 LINEAR/8-bit，或临时禁用
     Stagecraft 让 GLES 合成（配置 `DENIAL_NO_VULKAN=1` 可先验证）。
4. **渲染器默认路径调整（无需改代码即可先验）**
   - 若能确认 Vulkan/Stagecraft 路径是花屏触发条件，长期可以把 `DENIAL_NO_VULKAN=1`
     写入 `session.conf`/unit drop-in 作为临时规避；软件渲染 `LIBGL_ALWAYS_SOFTWARE=1`
     仅作诊断，不适合长期（带宽/性能代价大）。
5. **颜色/LUT/HDR（无需改内核的部分）**
   - 颜色管理已可通过 `denialctl color icc/lut/tune` 与 `settings.json` 做；
     若要强制 sRGB/关闭广色域以改变输出格式，当前无配置入口，只能在第 1 项的格式
     选择逻辑里加策略（例如非 HDR 强制 8-bit），或由内核侧限制 10-bit 格式。
6. **需要内核侧处理、用户态无法真正修复的方向**
   - DPU 10-bit/DSC/格式取帧路径、DSI 首次上电/PHY reset、面板 reset/初始化时序、
     UBWC 解码/带宽/DSC decoder 配置、HDR connector 属性等，属于 `linux-perpetua`
     内核/DTB/面板驱动范围；用户态改 format 选项只能改变输入平面格式和平面拓扑，
     不能修复错误的硬件/面板/DSC 行为。详见 `notes/display-upstream-survey.md`
     （PR #341 的首次上电 reset/boot PHY timing、`qcom,dpu-disable-multirect`、
     面板 warm-start 等）。
   - 特别提醒：`0037-01` 真机仍花屏说明 “任意 RGB 压缩路径” 不是唯一原因；
     在用户态强制 LINEAR/8-bit 只是把变量从 Denial 侧拿掉，若结果是 8-bit 线性正常
     而 10-bit 线性花屏，或 8-bit 也花屏，结论分别指向 10-bit/DSC 输入路径或
     面板/首次上电/多平面拓扑，仍要回到内核/DTS A/B。

## 6. 确认 / 推断 / 假设汇总

- **【确认】** Denial 0.7.6 的 `outputs.conf` schema、`session.conf` 加载方式、
  systemd unit 默认 `DENIAL_RENDER_AHEAD=1`、`denialctl` 子命令集合、无公开
  format/modifier/direct-scanout 配置项。
- **【确认】** `DENIAL_PLANES` 只接受 `off`/`observe`；`DENIAL_NO_VULKAN`、
  `DENIAL_COMPOSER_CATCH_UP`、`DENIAL_RENDER_AHEAD`、
  `DENIAL_NO_HARDWARE_CURSOR`、`DENIAL_OUTPUT_FRAME_TRACE`、
  `DENIAL_RENDER_AUDIT`、`DENIAL_STAGECRAFT_FRAME_LOG` 等存在且其解析/真值语义
  如上；`LIBGL_ALWAYS_SOFTWARE` 在 `deniald` 的 `--software-rendering` 分支会写入
  `LIBGL_ALWAYS_SOFTWARE=1` 和 `MESA_LOADER_DRIVER_OVERRIDE=kms_swrast`。
- **【推断】** `DENIAL_PLANES=off` 关闭 direct frame / direct scanout 路径并回退
  复制/普通合成；`DENIAL_PLANES=observe` 只做观察/审计。需真机观察 `planes:` 日志
  和画面确认。
- **【假设】** `DENIAL_NO_VULKAN=1` + `LIBGL_ALWAYS_SOFTWARE=1` 可能促使 Denial
  输出池走 LINEAR/8-bit 并暴露不同花屏形态；具体是否回退到 LINEAR 取决于 Mesa
  kms_swrast/GBM 暴露的 modifier 列表与 Denial 的候选逻辑，需真机 journal 核实。
- **【假设】** 若用户态强制 LINEAR/8-bit 或关闭 direct 平面后画面恢复，可定位到
  Denial 内部格式/平面路径；若仍花屏，则更支持内核/面板/首次上电/DSC 方向
  （与上游调研一致）。

## 7. 证据索引（可追溯）

- Denial 根文件系统（`denial-mobile-2026.12.20/userdata.img`，Denial 0.7.6-1）：
  - `/etc/denial/session.conf`：文档化环境变量列表、`DENIAL_NO_VULKAN`、
    `DENIAL_COMPOSER_CATCH_UP`、`DENIAL_REFRESH_FLOOR`、`LIBGL_ALWAYS_SOFTWARE` 说明。
  - `/etc/denial/outputs.conf`：字段模板；`/usr/bin/denial-session`：`source
    session.conf`、drop-in 合并、`--output-config` 传递、`LIBGL_ALWAYS_SOFTWARE`
    日志判定。
  - `/usr/lib/systemd/system/denial.service`：`Environment=DENIAL_RENDER_AHEAD=1`、
    `ExecStart=/usr/bin/denial-session`。
  - `/usr/bin/denialctl`：usage/子命令列表、控制协议方法名。
  - `/usr/bin/deniald`：字符串与反汇编；`DENIAL_PLANES` 解析器（仅 `off`/`observe`）、
    `DENIAL_RENDER_AHEAD` 仅 `0`/`1`、`DENIAL_COMPOSER_CATCH_UP` 仅 `copy`/`redraw`、
    `DENIAL_NO_HARDWARE_CURSOR`/`DENIAL_NO_VULKAN`/`DENIAL_OUTPUT_FRAME_TRACE`/
    `DENIAL_RENDER_AUDIT` 布尔 helper、`LIBGL_ALWAYS_SOFTWARE`+
    `MESA_LOADER_DRIVER_OVERRIDE=kms_swrast` 写入分支、scanout 回退日志串。
  - `/usr/share/denial/version`：`0.7.6`；pacman 包元数据：`denial 0.7.6-1`，
    `URL=https://github.com/denialwm/denial`。
- 既有记录：`notes/display-color-hdr-offline.md`（M57：outputs.conf schema、
  DENIAL_* 初始枚举、颜色/HDR 接口）、`notes/display-upstream-survey.md`（M66：
  0037-01 真机仍花屏、内核侧候选方向）、`notes/v74.md` Part 3（花屏日志基线）、
  `notes/display.md`（面板/DSC/刷新率适配背景）。
