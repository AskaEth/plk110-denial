# 静态检查记录

最后更新：2026-12-25

> 说明：本文件记录到补丁 `0012` 的阶段；后续 `0017a`–`0025` 的 checkpatch、`devices/check`（0020 修正后 HEAD `082c5e5fb` 全部 ok）与镜像静态验证见 [`notes/offline-validation.md`](../../notes/offline-validation.md) 与 [`HARDWARE_ADAPTATION.md`](../../HARDWARE_ADAPTATION.md) 第 1 节。

本文件记录不刷机即可完成的静态验证、脚本规范和设备树 schema 检查结果。

## 1. 设备树 schema 校验（devices/check）

### 环境

- `devices/check infiniti ../build-infiniti a3529d729`（在 Linux Perpetua 源码树运行）。
- 使用隔离虚拟环境安装 `dtschema 2026.12` 后执行；未改系统 Python 环境。

### 初次结果（修复前）

- 不带 dt-schema：**exit 0**，所有检查 `ok`，仅 `dt-schema` 步骤 `skip`。
- 带 dt-schema：**exit 1**，3 个 FAIL 均来自面板 compatible 与 binding 不一致：
  - DTS：`compatible = "oneplus,infiniti-ad296", "oneplus,infiniti-aa601";`
  - 原 binding `Documentation/devicetree/bindings/display/panel/oneplus,infiniti-aa601.yaml` 只允许 `const: oneplus,infiniti-aa601`
  - 驱动和数据都支持新 compatible，但 schema 未更新。

### 修复与复验

- 已将 binding 扩展为允许：
  - `oneplus,infiniti-aa601`
  - `oneplus,infiniti-ad296`
  - `["oneplus,infiniti-ad296", "oneplus,infiniti-aa601"]`
- 补丁：`patches/0005-dt-bindings-panel-oneplus-infiniti-allow-ad296.patch`
- 重新执行 `devices/check`（带 dt-schema）：**exit 0**，`dt-schema: no findings beyond devices/infiniti/dt-schema.known`，其余检查全部 `ok`。
- 未使用 `dt-schema.known` 白名单绕过问题。

## 2. 编译与 boot 镜像静态验证

- `make -j8 ARCH=arm64 LLVM=1 O=../build-infiniti Image modules`：**exit 0**，无 warning/error。
- 使用 PLK110 原厂 boot 模板重新打包 `boot.img`：96 MiB，`avbtool verify_image` 通过（NONE hash footer）。
- 设备树内置到 Image；解包验证内核镜像与分区大小一致。
- `devices/check` 的 `no added board checks / no textual includes / no module params / Image carries this device tree` 均通过。

## 3. checkpatch.pl 结果

对 `patches/` 中全部补丁执行 `scripts/checkpatch.pl --no-tree`：

| 补丁 | 结果 | 备注 |
| --- | --- | --- |
| 0001 prjname 24831 | **0 errors, 0 warnings** | 已补 commit description / `Signed-off-by` |
| 0002 AD296 面板核心 | **0 errors, 0 warnings** | 已补 description / `Signed-off-by`，长行已按参数边界折行 |
| 0003 Phonewave VPU 路径 | **0 errors, 0 warnings** | 已补 description / `Signed-off-by`，`find` 行已续行拆分 |
| 0004 AD296 显示特性 | **0 errors, 0 warnings** | 通过 |
| 0005 dt-bindings | **0 errors, 0 warnings** | 已补 commit description |
| 0006 AD296 剩余显示特性 | **0 errors, 0 warnings** | 集成时修复编译问题后通过 |
| 0007 Type-C ACM 串口控制台 | 0 errors, 1 warning | DTS bootargs 一行 115 列超长（仅风格告警）；功能代码与编译通过 |
| 0008 ECM 延迟分配 | **0 errors, 0 warnings** | 新增 `CONFIG_USB_F_ECM_DEFER` 与 debugfs 开关 `usb_f_ecm_auto_enable` |
| 0009 ramoops 动态分配绑定 | **0 errors, 0 warnings** | 允许 `reg` 或 `size`/`alloc-ranges` 动态保留内存 |
| 0010 pstore/ram 动态区域支持 | **0 errors, 0 warnings** | 无 `reg` 时通过 `of_reserved_mem_lookup()` 取区域 |
| 0011 infiniti ramoops 节点 | **0 errors, 0 warnings** | 2×512 KiB crash dump、256 KiB console、1 MiB pmsg |
| 0012 DisplayPort 音频 DAI link | **0 errors, 0 warnings** | 新增 `mdss_dp0` ↔ `DISPLAY_PORT_RX_0` link；用户态 topology/UCM 待补 |

应用性校验与折行等价性核对详见 `notes/patch-hygiene.md`；本表补丁除 `0007` 的 1 条风格告警外均无 error/warning，后续补丁检查见 `notes/offline-validation.md`。

`devices/check infiniti ../build-infiniti a3529d729`（含 dt-schema 与新增代码 hygiene 规则）在加入 `0008`–`0011` 后通过，rc=0。

## 4. 其他静态发现

- WSL 私有补丁目录曾同时存在两个命名不同的 0001 补丁（内容相同）；已删除重复项，公开仓库只保留标准命名版本。
- `phonewave` 本地副本有环境适配改动 `image/boot-tail`（去掉 `mkfs.erofs -b4096`，兼容 Ubuntu 22.04 自带 erofs-utils 1.4）；该改动属于本地构建环境适配，未混入 `0003` 的 VPU 路径补丁。
- 原厂 `dtbo` 与上游设备树的差异见 [`DT_DIFF_CHECKLIST.md`](DT_DIFF_CHECKLIST.md)。
- 静态检查只能证明构建、DT 绑定和代码风格；所有硬件 probe 和功能仍需真机验证（见 [`HARDWARE_ADAPTATION.md`](../../HARDWARE_ADAPTATION.md)）。
