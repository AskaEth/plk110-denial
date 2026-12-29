# 补丁卫生检查记录

日期：2026-12-24

> **历史快照（2026-12-29 标注）**：本记录仅反映 2026-12-24 对 `0001`/`0002`/`0003`/`0005` 的 checkpatch 状态；后续补丁号与状态以 `patches/README.md` 与本目录 [`README.md`](README.md) 为准。

范围：`patches/0001`、`0002`、`0003`、`0005`；`0004-ad296-display-features.patch` 保持未修改（原本即为 0 errors / 0 warnings）。

检查工具：`linux-perpetua` 中的 `scripts/checkpatch.pl --no-tree`（修改前加 `--terse`）。所有应用性检查均在临时副本中进行，未修改共享仓库工作树。

## 1. checkpatch 修改前后对比

| 补丁 | 修改前 | 修改后 |
| --- | --- | --- |
| `0001-arm64-dts-qcom-kaanapali-oneplus-infiniti-accept-plk110-prjname.patch` | 1 error（缺少 `Signed-off-by`），1 warning（缺少 commit description） | 0 errors / 0 warnings（9 行） |
| `0002-drm-panel-oneplus-infiniti-Add-AD296-panel-support.patch` | 1 error（缺少 `Signed-off-by`），11 warnings（缺少 commit description；10 行超长：9 行 114 列、1 行 103 列） | 0 errors / 0 warnings（385 行） |
| `0003-phonewave-infiniti-include-vpu-firmware-in-boot-tail.patch` | 1 error（缺少 `Signed-off-by`），2 warnings（缺少 commit description；`find` 行 185 列） | 0 errors / 0 warnings（10 行） |
| `0004-ad296-display-features.patch` | 0 errors / 0 warnings（539 行） | 未修改（0 errors / 0 warnings，539 行） |
| `0005-dt-bindings-panel-oneplus-infiniti-allow-ad296.patch` | 0 errors / 1 warning（缺少 commit description） | 0 errors / 0 warnings（21 行） |

## 2. 修改内容

- `0001`/`0002`/`0003`/`0005`：补充 commit description 正文，并添加 `Signed-off-by: AskaEth <i@yeij.top>`。`0005` 原有 Sign-off 保留为单行。
- `0002`：将 AD296 面板初始化序列中超过 100 列的生成参数行（`0x81`、`0x83`、`0x8f`、`0x82` 写序列）按参数边界折行，最长新增行 96 列（tab 按 8 列计），并同步更新该 hunk 的新增行计数（`@@ -335,11 +342,333 @@`）。折行只改空白，不改参数顺序或数值；应用后的 C 文件与来源提交 `d77f54d5d` 去除空白后逐 token 一致。
- `0003`：将 `build-boot.sh` 中 185 列的 `find` 行用反斜杠续行拆为 3 行（最长 80 列），同步更新 hunk 行数（`@@ -38,7 +38,9 @@`）。脚本使用 zsh，`zsh -n` 通过；续行归一化后与来源提交 `eb8a16e` 完全一致。
- `0004`：未修改。

## 3. 应用性验证

| 补丁 | 目标仓库 | 基准提交 | `git apply --check` | 应用结果核对 |
| --- | --- | --- | --- | --- |
| `0001` | `linux-perpetua` | `a3529d729`（`d7d8fe586` 的父提交） | 通过 | DTS 与来源提交 `d7d8fe586` 字节一致 |
| `0002` | `linux-perpetua` | `d7d8fe586` | 通过 | DTS 字节一致；C 文件逐 token 与 `d77f54d5d` 一致 |
| `0003` | `phonewave` | `c06e7ea` | 通过 | 脚本与 `eb8a16e` 归一化后一致，`zsh -n` 通过 |
| `0005` | `linux-perpetua` | `65063a573`（已含 `0004`） | 通过 | binding 与来源提交 `b911d92f5` 字节一致 |

另在临时仓库上确认 `git apply --index --check` 对 `0002`、`0003` 同样通过。

## 4. 剩余事项

- `checkpatch.pl --no-tree` 当前对 `0001`/`0002`/`0003`/`0004`/`0005` 均无 error 或 warning。
- 本轮只做补丁文本与静态应用性校验；`0002` 的折行等价性已通过 token 比对确认，`0003` 通过 zsh 语法检查与归一化比对确认。补丁系列在完整内核/phonewave 树上的构建与真机行为仍需在后续构建流程中验证。
