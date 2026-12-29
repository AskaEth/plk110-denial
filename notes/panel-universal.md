# OnePlus 15 面板运行时识别与区域 prjname 说明

最后更新：2026-12-29（补日期行与 v6 真机结论指针；原 M25 说明）

对应补丁：`patches/0020-panel-universal.patch`（基于 `linux-perpetua` 提交 `e82798fd6`，已包含 `0001`–`0015` 的本地 `plk110` 状态）。补丁只修改内核面板驱动、设备树与两个 binding，不包含固件、设备数据或真机序列号。

## 1. 目标

OnePlus 15 同一块主板会装配三种 A0020 家族面板：

| 面板 | 分辨率 / 刷新率 | DSC | slice | 初始化来源 |
| --- | --- | --- | --- | --- |
| AA601 P-7-A0020 | 1272x2772，60/90/120/144/165 Hz | RGB 4:4:4，8 bpp | 636x22 | 上游/厂商 AA601 `on-command` |
| AD296 P-3-A0020 | 1272x2772，60/90/120/144/165 Hz | 原生 4:2:2，16 bpp 字段 | 636x22 | 厂商 AD296 `timing@sdc_fhd_60/120` |
| AC180 P-3-A0020 | 1264x2780，仅 120 Hz | RGB 4:4:4，8 bpp | 632x20 | 厂商 AC180 `timing@sdc_fhd_120` |

AD296 与 AA601 的 DDIC 身份读取（RDID/序列号）完全相同，不能靠读寄存器区分；厂商触摸固件本身也是用 bootloader 传入的 `msm_drm.dsi_display0=` 面板名匹配。因此运行时识别以 bootloader 命令行为准，DT compatible 只作为回退。

## 2. 面板名传递：fdt-handoff `*-string`

### 2.1 不直接使用 `keep-bootargs`

真机 bootloader 的 `/proc/cmdline` 中面板词形如：

```
msm_drm.dsi_display0=qcom,mdss_dsi_panel_AD296_P_3_A0020_dsc_cmd:PanelID-0x00670400:PanelSN-<serial>:PcbVersion-0x28:
```

`keep-bootargs` 会保留**整个词**（到空格为止），从而把 `PanelID` 和 `PanelSN` 序列号带进内核命令行和 `/proc/cmdline`。按项目约束，PanelSN 不得记录或暴露，因此不采用该方案。

### 2.2 新增 fdt-handoff `*-string` 子节点

在 `arch/arm64/kernel/fdt-handoff.c` 中扩展现有 `import` 机制（原先只支持 `*-address` 的 6 字节 MAC 地址）：

- 子节点名以 `-string` 结尾时，读取 `stock-path` / `stock-property` 指定的 bootloader 属性；
- 找到以 `stock-key` 开头的词后，取其后的文本；
- 文本在 `stock-delimiter` 的第一个字符处**或词尾（空格/换行）处**截断，取两者中较早的位置；`stock-delimiter` 可选，省略时截到词尾。binding 与代码注释均明确要求：词中若在目标值之后还带有不得复制的敏感字段（如序列号），必须提供 `stock-delimiter`；
- 写入 `target` phandle 指向节点（本树内）的 `target-property`，以 NUL 结尾的字符串属性；
- bootloader 没有该词、值为空或超过 256 字节时直接跳过，目标节点保留自身属性，不影响启动。

对应 binding `Documentation/devicetree/bindings/arm/fdt-handoff.yaml` 增加 `".*-string$"` pattern 与字段说明（pattern 以 `.*` 开头，是合法正则；不能用 `"*-string$"`，否则 dtschema 的 `dt-mk-schema` 会报 `re.error: nothing to repeat`）。同时更新 `devices/check`：`/chosen/fdt-handoff` 子节点校验同时接受 `-address` 与 `-string`，`-address` 要求 `stock-path`/`stock-property`/`target`/`target-property`（`stock-key` 可选），`-string` 额外要求 `stock-key`，target phandle 校验保持不变。

### 2.3 infiniti 设备树节点

`arch/arm64/boot/dts/qcom/kaanapali-oneplus-infiniti.dts` 的 `/chosen/fdt-handoff` 新增：

```dts
panel-name-string {
    stock-path = "/chosen";
    stock-property = "bootargs";
    stock-key = "msm_drm.dsi_display0=";
    stock-delimiter = ":";
    target = <&display_panel>;
    target-property = "oneplus,panel-name";
};
```

- 只复制第一个 `:` 之前的面板节点名（如 `qcom,mdss_dsi_panel_AD296_P_3_A0020_dsc_cmd`），`PanelID` / `PanelSN` 留在 bootloader 的树中，不进入主线内核 DT 或命令行；
- 面板 binding `oneplus,infiniti-aa601.yaml` 增加可选的 `oneplus,panel-name` 字符串属性，并允许新的 compatible 组合；
- 在 `fdt-handoff` 匹配成功后（`fdt_handoff_write_chosen()` 逐个遍历 handoff 子节点）写入；如果 bootloader 直接启动内置树（`fdt_handoff_own_tree()`），内置 bootargs 中没有该词，属性不会被设置，驱动自动回退到 compatible。

## 3. 驱动面板选择逻辑

`drivers/gpu/drm/panel/panel-oneplus-infiniti-aa601.c`：

1. probe 调用 `oneplus_panel_detect()`：
   - 先读 `oneplus,panel-name`，按子串匹配 `AC180` / `AD296` / `AA601`；
   - 属性缺失或无法识别时先打印 `dev_warn`（`missing/unknown oneplus,panel-name, using the compatible string`），再回退 DT compatible：`oneplus,infiniti-ad296` → AD296；仅当 compatible 含 `oneplus,infiniti-ac180` 且不含 `oneplus,infiniti-aa601`（即单独声明 AC180 的板级 DT）时 → AC180；否则 AA601；
   - 由于通用 DT 的 compatible 列表同时包含三种面板（且以 ad296 开头），compatible 无法区分实际面板，`oneplus,panel-name` 是 AC180/AA601 可靠选择的**必需**属性；缺失时不会静默，会有明确警告，并按上述顺序回退到 AD296；
   - 只打印 `panel model: <AA601|AD296|AC180>`，不打印完整面板名或序列号。
2. 依据 `ctx->model` 选择配置与初始化：
   - **AD296**：保持已验证配置完全不变（切片 636x22、`bits_per_pixel = 16 << 4`、`native_422 = true`、原生 4:2:2 PPS、5 个刷新率、厂商 AD296 on-command、首次 prepare 的 `0x28`/`0x10` 热启动 DDIC 掉电），仅识别来源变为运行时优先、compatible 回退；当前 DT compatible 仍以 ad296 开头，因此缺少 `oneplus,panel-name` 时会先告警再回退为 AD296，与原有行为一致。
   - **AA601**：保持不变（切片 636x22、RGB DSC 8 bpp、AA601 on-command、5 个刷新率）。
   - **AC180**：新增 `oneplus_ac180_rates[]`（单一 1264x2780@120 Hz，vtotal 2882，`clock = (1264+26+2+26)*2882*120/1000`）、DSC 切片 632x20、`bits_per_pixel = 8 << 4`（`dsi_populate_dsc_params()` 在 `native_422 = false` 时自动给 4:4:4 RC 参数与 `convert_rgb = 1`），以及从厂商 `dsi-panel-AC180-P-3-A0020-dsc-cmd.dtsi` `timing@sdc_fhd_120` 逐条转写的 63 条 on-command（含 `2ms`/`120ms`/`20ms` 延时）。其中 `0xb2/0xb3/0xb4/0xb5` 为两参数短写，按厂商原始数据发送 `b2 02 00`、`b3 04 00`、`b4 08 00`、`b5 11 00` 三个字节（此前缺少末尾 `0x00` 的问题已修正）。修正后已用脚本将驱动函数中的 63 条命令与延时逐条与厂商 dtsi 解码结果比对：63/63 命令字节序列一致，延时 `[2, 120, 20]` 一致。首次 prepare 同样发送热启动 `display_off`/`sleep_in` 再复位。
   - AC180 的链路速率：驱动保持 `MIPI_DSI_FMT_RGB101010`（link_bpp=30，与厂商 `qcom,mdss-dsi-bpp = <30>` 一致）。按 `dsi_adjust_pclk_for_compression()` 计算得 1016.8 Mbps/lane，较厂商 `qcom,mdss-dsi-panel-clockrate = <1012000000>` 高约 0.47%，处于同一工作点。
3. 设备树 `display_panel` 的 compatible 更新为 `"oneplus,infiniti-ad296", "oneplus,infiniti-ac180", "oneplus,infiniti-aa601"`，驱动 `of_match_table` 增加 `oneplus,infiniti-ac180`，binding 允许三种单独 compatible 及组合。
4. DT 根节点 `model` 由 `"OnePlus 15 (CPH2747)"` 改为 `"OnePlus 15 (infiniti)"`。

### 3.1 AC180 未提供的能力

- AC180 没有实现 AOD / 低功耗 / ULP 流程；`ambient`、`ambient_brightness`、`ambient_low_power` 在 AC180 上返回 `-EOPNOTSUPP`，不会进入低功耗路径（`disable()` 只在 `ambient` 为真时进入，AC180 不会被置位）。
- AC180 只有 120 Hz 单模式，没有 retained 刷新率切换；`prepare()` 的 retained 速率切换分支对 AC180 跳过。
- AD296 专属的 `dynamic_float`、`hbm`、`gamma_compensation`、`loading_effect`、`uir_loading_effect`、`timing_switch_compensation`、`adfr_min_fps` 在 AC180 上保持 `-EOPNOTSUPP`（原有 `ctx->model != ONEPLUS_PANEL_AD296` 判断覆盖）。

## 4. 区域 prjname 调研

本次在可用的厂商与上游参考物中重新检索：

- `refs/op15-modules/vendor/qcom/opensource/display-devicetree/oplus/`：只存在 `infiniti-24831-display-canoe-overlay.dts(i)`；无其他 `infiniti-*` 项目号 overlay。
- 全量 `grep prjname` 覆盖 `refs/`、`panel-dtbo/`、`inspect/`、`linux-perpetua`：OnePlus 15 只出现 `oplusboot.prjname=24831`（PLK110 / CPH2745）与 `oplusboot.prjname=24863`（CPH2747，上游原值）；其余 prjname 属于其他机型（erhai、iceland、aston 等）。
- `refs/freak-kernel/drivers/gpu/drm/panel/panel-oneplus-ac180.c` 注释提到 AC180/AD296/AA601 来自 `CPH2749_16.0.0.205` dtbo，但该参考物没有提供新的 `oplusboot.prjname` 值，也没有对应 overlay 可核对。

结论：现有资料不足以确认 24831、24863 之外的其他 OnePlus 15 区域项目号，因此**不新增猜测值**；DT 的 `stock-bootargs` 保持 `24831` / `24863` 两项。面板差异由运行时 `oneplus,panel-name` 覆盖，与 prjname 无关；若后续从新区域固件中得到新的 `oplusboot.prjname=<id>`，只需追加到 `stock-bootargs` 列表。

## 5. 静态检查与编译验证

均在临时副本/临时对象目录中执行，未修改共享 WSL 源码树与 `build-infiniti` 输出目录：

- 面板驱动单对象编译（使用 `build-infiniti` 中 `.panel-oneplus-infiniti-aa601.o.cmd` 的完整 clang 参数，仅替换源文件与输出到 `/tmp/m25src/panel.o`）：退出码 0，无 warning/error。
- `fdt-handoff.c` 单对象编译（使用 `build-infiniti` 中 `.fdt-handoff.o.cmd` 参数，输出到 `/tmp/m25src/fdt-handoff.o`）：退出码 0，无 warning/error。
- 设备树：使用 `build-infiniti` 同款 clang 预处理 + `scripts/dtc/dtc` 编译修改后的 `kaanapali-oneplus-infiniti.dts` 到 `/tmp/m25src/panel.dtb`：通过；目标 phandle `0x95` 确认解析到 `panel@0`，`model = "OnePlus 15 (infiniti)"`、三 compatible 与 `panel-name-string` 节点均在 DTB 中。
- AC180 on-command 比对：临时脚本解析厂商 `dsi-panel-AC180-P-3-A0020-dsc-cmd.dtsi` 的 `qcom,mdss-dsi-on-command` 与驱动 `oneplus_ac180_on()`，结果 63/63 命令字节序列一致、延时 `[2, 120, 20]` 一致，`b2/b3/b4/b5` 均带末尾 `0x00`。
- 两个 YAML binding 通过 Python `yaml.safe_load` 解析；系统 WSL 环境未安装 dtschema，完整 dt-schema 校验改用临时 `venv-dtschema` 环境完成（见下条）。
- binding 正则与 schema：`yaml.safe_load` + `re.compile` 通过（`fdt-handoff.yaml` 的 pattern `-address$`、`.*-string$`；`oneplus,infiniti-aa601.yaml`）；使用 `venv-dtschema` 的 `dt-doc-validate` 通过；用全部 bindings 列表替换本文件后执行 `dt-mk-schema -j` 通过并产出合法 processed-schema JSON（仅有仓库既有的 `novatek,nt36536` 重复 compatible 告警）。`devices/check` 通过 `python3 -m py_compile`。
- 补丁可应用性（历史记录）：新补丁（commit `4e50baefa`，sha256 `dfe306809e3eaeb310e57a273826287155b1bd670dca252ef6d42da67ef5c883`）`git apply --cached --check` 在基于 `e82798fd6` 的干净临时索引上通过。当时 WSL HEAD `3b0553505` 含本补丁的旧版本 `e8b41e959`，直接对新补丁执行 `git apply --check` 会因文件已修改而失败（重复应用）；在临时副本中先 `git apply -R` 撤销旧 `e8b41e959` 改动（保留 `c9c2de066`/`3b0553505` 等其他提交）后，新补丁 `git apply --check` 通过，应用后 6 个文件与预期完全一致。该修正版 `0020` 已合入内核树（`082c5e5fb`），当前 `plk110` HEAD 为 `55c180ba5`（另含 `0022`）。
- `scripts/checkpatch.pl --strict --no-tree patches/0020-panel-universal.patch`：**0 errors, 1 warning**。唯一 warning 为 “DT binding docs and includes should be a separate patch”，源于单个补丁同时包含 binding 与驱动/DTS 改动；其余 0 errors / 0 checks。

## 6. 安全与回归注意

- AD296 为当前唯一真机验证过的面板（2026-12-29 v6 bringup 再次在真机确认 `panel model: AD296` 与 DSI-1 接管，见 [`extroot-v6-bringup.md`](extroot-v6-bringup.md)；该次同时观察到颜色映射异常、开机动画花屏停末帧与 165 Hz 缺失——165 Hz 是 `AA601_MODE(165,2796)` vsync_start < vdisplay 被 DRM mode validation 剪掉，与识别入口无关）；本补丁不改变 AD296 的 DSC/时序/初始化数值，仅改变识别入口。仍建议在 AD296 真机回归一次开机、刷新率切换、AOD/亮度。
- AA601 路径数值保持原样，但新增了运行时识别分支与 AC180 代码，建议在 AA601 真机回归。
- **AC180 尚未真机验证**：模式、DSC 与 on-command 均转写自厂商 DTBO 与 Freak 参考驱动；若出现无法点亮/花屏，优先核对 AC180 的链路速率（1016.8 vs 1012 Mbps）、on-command 顺序及供电时序。
- 如果 bootloader 不传 `msm_drm.dsi_display0=`，`oneplus,panel-name` 缺失，驱动会打印 `missing oneplus,panel-name, using the compatible string` 告警后按 compatible 回退；通用 DT 的 compatible 以 `oneplus,infiniti-ad296` 开头，故 AC180 设备在缺少该命令行词时会被当作 AD296 初始化（会失败）。AC180 必须依赖 `oneplus,panel-name`（或单独声明 `oneplus,infiniti-ac180` 的板级 compatible）；正常 OnePlus 15 bootloader 均会传入该词，真机首次启动应检查 dmesg `panel model: ...`。
- `oneplus,panel-name` 只保存第一个 `:` 之前（且不越过词尾）的面板节点名，不含 PanelID/序列号；驱动日志只输出型号 token。`*-string` 若用于可能携带敏感尾随文本的词，必须在 binding 中提供 `stock-delimiter`（当前 DTS 使用 `":"`）。
- fdt-handoff `*-string` 只影响带 `-string` 后缀的 handoff 子节点；现有 `*-address` 导入、`keep-bootargs`、`keep-chosen` 逻辑未改动。
