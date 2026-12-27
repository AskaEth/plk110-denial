# Phonewave mainline 迁移：infiniti WIP 与候选补丁（0003/0019/0021/0024–0029）

日期：2026-12-27

范围：纯离线迁移与验证，不推送、不接触真机、不修改共享 `phonewave` 树。把共享树中的
infiniti 工作改动（13 项 WIP）和候选补丁合并到当前上游 `denialwm/phonewave` `main`，
逐项核对上游新增内容，重基受影响的补丁，并运行仓库自带测试、shell 语法与 Rust 单测。

## 1. 结论摘要

| 项 | 结果 | 关键证据 |
| --- | --- | --- |
| 上游基线 | `a111eae5a5411f570d7da410e5da78fb593b4150`（2026-12-27 00:08:56 +0100） | 比候选补丁旧基线 `01f2aba` 前进 70 个提交 |
| 共享树 | 未改动 | `$WORKSPACE/phonewave` 仍在 `eb8a16e`，`git status` 13 项 dirty（11 个已跟踪修改/新增 + feature-map/systemd 3 个未跟踪文件） |
| 新克隆与分支 | `$WORKSPACE/phonewave-main`，gh-proxy 克隆，分支 `infiniti-main` 提交 `8b505d8` | 基于 `origin/main` `a111eae5a`，工作树干净；合并 WIP + 全部 9 个候选补丁 |
| 可原样应用的补丁 | `0003`、`0019`、`0024`、`0025`、`0026`、`0027` | 在干净 `a111eae5a` 上单独及组合 `git apply --check` 均 rc=0 |
| 需重基的补丁 | `0021`、`0028`、`0029` | 已按新上游上下文重新生成，内容变更不变；新 sha 见 §4 |
| 组合应用 / `git am` | 9 个补丁依次 `git apply` 与 `git am` 全部成功 | `git am` 生成 9 个提交，rc=0 |
| 仓库测试 `image/tests/*` | 6 项全部通过（新 main + 补丁；合并分支） | 基线 3 项 + 0019/0025/0026/0028 相关测试；`phonewave-tail` 需 tomllib shim，见 §5.2 |
| Rust 单测 | dmail 213 passed / 0 failed；braun 15 passed / 0 failed | `cargo test --locked --offline`（WSL cargo 1.99.1） |
| 语法/拓扑 | shell 语法全部通过；m4 生成 2493 行、无 stderr | `alsatplg` 不在 WSL，未生成 `OnePlus-15-tplg.bin` |
| 真机 | ⏳ 未验证 | 见 §6 |

## 2. 上游变化与保留项

共享树基线 `eb8a16e` 的上游父提交是 `c06e7ea`；新上游 `a111eae5a` 在 `c06e7ea` 之后有 71 个
提交（相对 `01f2aba` 为 70 个）。合并分支从 `origin/main` 出发，只改自己需要的 44 个路径，
以下上游新增内容全部保留：

- `a510607`（tail: front camera for Denial's island）：新增的
  `devices/infiniti/boot/tail/denial/front-camera.json` 未被改动，仍为
  `{"panel_width":1272,"panel_height":2772,"center_x":636,"center_y":83}`；`phonewave-tail`
  测试验证该文件与面板配置一致。
- `485a1a0`（braun: Sony IMX663/IMX766 sensor profiles）与 `be0b33e`（ai2202 braun roles）：
  上游新增的 `services/camera/braun/sensors/imx663.toml`、`imx766.toml` 及 ai2202 角色文件
  保留；0019 只补齐缺失的 imx709/imx906/s5kjn5 profile 与 infiniti 角色，无内容重叠。
- `53274a1`（dmail: read and change the contacts on the SIM）、`e27b465`（nx809j SIM
  contacts）、`04e3e61`（denial-app-phone replaces denial-app-calls and
  denial-app-messages）：dmail 上游 SIM contacts/`phonebook` 改动与调用方保留；0029 的
  `daemon.rs` Life 初始化 hunk 已在 `phonebook: None` 两侧适配（详见 §4）。
- `9fd3e0c`（audio topology: legacy TDM log code for Audio IF playback）：只改
  `subgraph-device-audio-if-playback.m4`，不涉及 OnePlus-15 使用的模板；0027 干净应用。
- 其余上游改动（UEFI/通用 DenialOS 镜像、`README.md` 的 `image/` 说明、calls-manager、
  denial-sounds/tone-decoder、GNSS、keymint/qseecom/指纹/时钟等）保留在基线中，未改动。
- `git diff --name-only origin/main..infiniti-main` 共 44 个路径，全部属于预期范围：
  `devices/infiniti/**`、`services/{audio,modem/dmail,camera/braun}/**`、
  `image/{README.md,boot-tail,packages/base,rootfs/**,tests/**}`、`tools/phone-*`、`README.md`。
- `git diff --check origin/main..HEAD` 通过（无空白错误）。

## 3. 共享树 WIP 迁移明细

共享树 `$WORKSPACE/phonewave` 有 13 项 WIP：11 个已跟踪文件改动
（含 3 个新增文件）+ 3 个未跟踪文件（位于 `feature-map` 与 `systemd/` 路径）。迁移处理：

| 共享树 WIP 项 | 在 `infiniti-main` 的处理 |
| --- | --- |
| `devices/infiniti/audio/topology/OnePlus-15.m4` | 使用更新的候选补丁 0027 版本（135 行，4 个 FE PCM，含 MultiMedia4 耳机与 RX/VA 设备子图），取代共享树 103 行旧草稿 |
| `services/audio/ucm/ucm2/Qualcomm/kaanapali/OnePlus-15/HiFi.conf`、`.../conf.d/kaanapali/OnePlus-15.conf` | 使用 0027 版本（501 行 HiFi，含 Speaker/HDMI/Headphones/Headset/DMIC0..3），取代共享树 228 行旧草稿 |
| `services/audio/ucm/README.md` | 0027 已添加 `kaanapali/OnePlus-15` 行，未重复添加 |
| `devices/infiniti/boot/build-boot.sh` | 合并两半：0003 的 `qcom/kaanapali/oneplus/infiniti-vendor` find 行 + 0027 的 m4/alsatplg 拓扑构建段（过滤 5 个 kernel DAI widget 名）；两处各保留一份 |
| `devices/infiniti/README.md` | 合并 WIP 的 tail 表 dmail 行、phone.conf 描述及 `## Modem` 段与 0027 的 `## Audio` 段 |
| `devices/infiniti/boot/tail/dmail/device.toml` | 新增（IPA 数据路径 + PLK110 `[ims]` 身份） |
| `devices/infiniti/boot/tail/dmail/feature-map` | 新增，权限 0755 |
| `devices/infiniti/boot/tail/systemd/system/dmail.service.d/10-feature-map.conf`、`oplus-feature-map.service` | 新增 |
| `devices/infiniti/boot/tail/phone.conf` | 增加 `modem=dmail`；`sensors=adsp` 与 `runtime-pm-auto=` 保留 |
| `devices/infiniti/boot/tail/stock-firmware.conf` | 注释更新为 PLK110 基线；`required` 增加 `modem.mdt modem_dtb.mdt ipa_fws.mdt` |
| `devices/infiniti/boot/tail/stock-firmware.sha256` | 7 个固件哈希更新为 PLK110 基线值 |
| `image/boot-tail` | 采用 WIP 改动：`mkfs.erofs` 去掉 `-b4096`（`--quiet -zlz4hc --all-root -T0`）；用现有 daily release 实测打包见 §5.4 |

WIP 中的音频草稿被候选补丁 0027 取代，未直接采用旧版本；其余 WIP 项原样移植并在合并
分支提交中保留。

## 4. 候选补丁逐项评估与重基

| 编号 | 在干净 `a111eae5a` 上的应用 | 处理与说明 | 新 sha256 |
| --- | --- | --- | --- |
| 0003 | ✅ 单独/组合均通过 | **仍需要**：上游 `build-boot.sh` 还没有 `qcom/kaanapali/oneplus/infiniti-vendor`。共享树 `eb8a16e` 已提交该改动，因此在共享树/合并分支上属于重复；对新 main 不是已合并。内容未改 | `100e8525…`（不变） |
| 0019 | ✅ 通过 | **仍需要，未被上游取代**：上游只加了 imx663/imx766 profile 与 ai2202 角色，缺 imx709/imx906/s5kjn5 与 infiniti 角色。内容未改 | `25dfc051…`（不变） |
| 0021 | ⚠️ 旧补丁仅 `README.md:22` 上下文失败 | 上游更新了 `README.md` 的 `image/` 描述及布局上下文；按新上下文重生成，改动内容仍仅在 `tools/` 行加入 `phone-charge` 与新增 `tools/phone-charge` | `a040a7136b3a732aa6dbd7dc85ef952f1ec4637f93309827bb357fbb27b8b67d`（旧 `2e7d51ff…`） |
| 0024 | ✅ 通过 | 无上游冲突；内容未改 | `f189bc57…`（不变） |
| 0025 | ✅ 通过 | 无上游冲突；内容未改 | `686b81fb…`（不变） |
| 0026 | ✅ 通过 | 无上游冲突；内容未改 | `3b72d4da…`（不变） |
| 0027 | ✅ 通过 | 无上游冲突；内容未改；其音频版本取代共享树 WIP 草稿 | `eaf8b247…`（不变） |
| 0028 | ⚠️ 旧补丁仅 `README.md:26` 上下文失败 | 同样因上游 `README.md` 的 `image/` 行变化；重生成后仅更新 README 上下文，`tools/phone-hotspot`、`image/packages/base`、测试不变 | `9770a699591919cef4f9333acae22fc4f21c68c1c4091ac95d2f6c865c5a7232`（旧 `d3f342d5…`） |
| 0029 | ⚠️ 旧补丁仅 `daemon.rs:405` Life 初始化 hunk 失败 | 上游 SIM contacts 在 `Life` 初始化插入 `phonebook: None`；重生成时在 `gnss: None` 前保留 `voice_pref_sent: None`，并保留 `phonebook: None`。其余 6 个 hunk（含 DESIGN.md offset +36、daemon.rs 其余 hunk）按新基线自动重排；改动文件与统计仍为 6 files, 2219 insertions(+), 160 deletions(-) | `9d1007ebd9f41c44aa2ca072f01800ae858837e559606c5c74d246fffae0d25a`（旧 `22830408…`） |

重生成的 3 个补丁保留了原提交的 `From`/`Date`/`Subject`/正文与 `Signed-off-by`（由
`git format-patch` 生成，WSL git 2.34.1，补丁尾部版本行相应为 `2.34.1`）。0029 重基后
daemon.rs 中可见：

```text
            ims: Registration::Off,
            voice_pref_sent: None,
            gnss: None,
            events,
            phonebook: None,
            _tasks: tasks,
```

## 5. 应用性与测试证据

### 5.1 补丁应用性

在 `$WORKSPACE/tmp-m52/verify2`（基于 `a111eae5a` 的干净克隆）验证：

```sh
# 新 0021 / 0028 / 0029 分别单独 --check
git apply --check 0021-phonewave-phone-charge.patch        # rc=0
git apply --check 0028-phonewave-wifi-hotspot.patch         # rc=0
git apply --check 0029-phonewave-dmail-ims-vonr.patch       # rc=0
# 9 个补丁按 0003 0019 0021 0024 0025 0026 0027 0028 0029 顺序 apply
# 全部 rc=0；随后 git am 同一顺序 rc=0，生成 9 个提交：
# e28f0d8 0003, 491ae6a 0019, ad73cd4 0021, 37240bd 0024, a539524 0025,
# 14c00bd 0026, 26367e7 0027, 2b95093 0028, 87c22d2 0029
```

合并分支 `infiniti-main`（`8b505d8`）已包含全部 9 个补丁的改动。对合并分支做反向检查：
`0003`、`0019`、`0021`、`0024`、`0025`、`0026`、`0028`、`0029` 均 `git apply -R --check`
通过；`0027` 的反向检查因合并分支在其 Audio 段前插入了 WIP 的 `## Modem` 段而上下文不匹配
（正向内容已在分支中，且对干净新 main 单独 `git apply --check` 通过）。

补丁-only 树与新 main 上的 9 补丁组合树（`verify2`）对比合并分支（`mergedtest`），差异只有
预期 WIP 附加项：`devices/infiniti/README.md`、`devices/infiniti/boot/tail/{dmail,systemd}`、
`phone.conf`、`stock-firmware.conf/.sha256`、`image/boot-tail`（以及 Rust 构建产生的 ignored
`target/`，未进入提交）。

### 5.2 仓库离线测试 `image/tests/*`

WSL 默认 Python 3.10.12 没有标准库 `tomllib`，`phonewave-tail` 在基线和所有树上都会以
`ModuleNotFoundError: No module named 'tomllib'` 失败（这是环境限制，不是本次改动引入）。
临时安装 `tomli 2.5.0` 到 `tmp-m52/pydeps` 并提供 `tomllib.py`，仅通过 `PYTHONPATH` 注入后：

| 测试 | 基线 `a111eae5a` | 新 main + 9 补丁 (`verify2`) | 合并分支 (`infiniti-main`) |
| --- | --- | --- | --- |
| `phonewave-system-programs` | ✅ all checks pass | ✅ all checks pass | ✅ all checks pass |
| `phonewave-tail` | ✅ all checks pass（加 shim） | ✅ all checks pass | ✅ all checks pass |
| `stock-firmware-lp` | ✅ all passed | ✅ all passed | ✅ all passed |
| `phonewave-usb-gadget` | —（补丁 0025 新增） | ✅ all checks pass | ✅ all checks pass |
| `phonewave-wls` | —（补丁 0026 新增） | ✅ all checks pass | ✅ all checks pass |
| `phonewave-hotspot` | —（补丁 0028 新增） | ✅ all checks pass | ✅ all checks pass |

### 5.3 语法、拓扑与工具

```text
zsh -n devices/infiniti/boot/build-boot.sh                 rc=0
sh -n devices/infiniti/boot/tail/dmail/feature-map         rc=0
sh -n tools/phone-charge                                   rc=0
sh -n tools/phone-display-color                            rc=0
sh -n tools/phone-wls                                      rc=0
sh -n tools/phone-hotspot                                  rc=0
m4 -I services/audio/topology devices/infiniti/audio/topology/OnePlus-15.m4 \
  > /tmp/m52-op15.conf                                      rc=0, 2493 行, stderr 0 字节
grep -c 'Primary MI2S Playback\|RX_CODEC_DMA_RX_0 Playback\|VA_CODEC_DMA_TX_0 Capture\|TX_CODEC_DMA_TX_3 Capture\|DISPLAY_PORT_RX_0 Playback' /tmp/m52-op15.conf
  # 9 处（5 个 build-boot.sh 过滤 widget 名均存在）
sh tools/phone-charge --help                               rc=2（预期用法）
sh tools/phone-display-color --help                        rc=2（预期用法）
sh tools/phone-wls --help                                  rc=2（预期用法）
sh tools/phone-hotspot --help                              rc=2（预期用法）
```

WSL 无 `alsatplg`，因此未生成 `OnePlus-15-tplg.bin`，未运行 `build-boot.sh` 完整构建；
UCM 文件未做额外语法工具校验（`image/tests` 与 m4 已验证相关配置路径）。

### 5.4 Rust 单元测试与 boot tail 打包

```text
cd services/modem/dmail && cargo test --locked --offline
  running 213 tests ... test result: ok. 213 passed; 0 failed; 0 ignored
  （含 voice_preference_uses_voice_centric_only_when_registered、
    voice_preference_debounce_suppresses_identical_writes_within_two_seconds 等）
  cargo fmt --check rc=0
cd services/camera/braun && cargo test --locked --offline
  running 15 tests ... test result: ok. 15 passed; 0 failed; 0 ignored
  （含 sensor_profiles_parse、device_calibrations_parse）
  cargo fmt --check rc=0
```

`image/boot-tail` 的 WIP 改动（去掉 `mkfs.erofs -b4096`）用现有
`$WORKSPACE/releases/local-infiniti/daily` 与合并分支
`devices/infiniti/boot/tail` 实测打包：

```text
bash image/boot-tail $WORKSPACE/releases/local-infiniti/daily \
    devices/infiniti/boot/tail tmp-m52/test-tail.erofs
  tmp-m52/test-tail.erofs: 7.3.10, 17 MiB  (18,309,120 bytes, rc=0)
dump.erofs -s tmp-m52/test-tail.erofs
  Filesystem magic number: 0xE0F5E1E2; inode count: 1263; blocks: 4470
```

即去除 `-b4096` 后 `mkfs.erofs` 可正常生成有效 EROFS 镜像（真机启动仍需验证）。

## 6. 剩余真机与环境事项

- **音频**：`OnePlus-15.m4` 的 m4 成功但 `alsatplg` 缺失，仍需在带 `alsatplg` 的环境生成
  `OnePlus-15-tplg.bin` 并校验拓扑；真机确认扬声器 I2S 数据线 SD0/SD1、TFA9865 槽位、
  AMIC/DMIC 物理对应与增益、USB-C 耳机/MBHC、DP 音频；`OnePlus-15-voice.bin`、
  `VoiceCall.conf`、`audio-pd=adsp` 仍缺 stock ACDB。
- **相机（braun）**：0019 的 3 个 sensor profile 与 infiniti roles 可离线落地；每颗相机的
  zoom/focus/CCM/LSC 标定仍待真机测量；上游 485a1a0 的 imx663/imx766 与 ai2202 角色不受影响。
- **dmail / 基带**：0029 的 IMS/VoNR 逻辑通过 dmail 213 项单测；仍需真机验证 VoLTE/VoNR、
  与上游 SIM contacts（`phonebook`）共存、feature-map 从 `oplusreserve1` 读取及 IMEI 出现；
  `stock-firmware.sha256` 对应 PLK110 stock 版本需以真机 modem 分区的实际文件确认。
- **tail/镜像**：`image/boot-tail` 去掉 `-b4096` 后打包结果需确认真机 boot 分区可启动；
  `devices/infiniti/boot/tail/dmail/feature-map`、`systemd` 单元与 `phone.conf modem=dmail`
  需在真机 tail/early userspace 中验证；`build-boot.sh` 在缺少 `alsatplg` 的主机上会失败，
  需确认构建环境具备 alsatplg。
- **工具类补丁**：0021 phone-charge、0024 phone-display-color、0025 USB gadget preset、
  0026 phone-wls、0028 phone-hotspot 已通过仓库测试/静态检查，真机行为（充电协议、QDCM
  面板、gadget 组合、反向无线/热点 AP/DFS）仍需真机确认。
- **环境限制**：WSL 的 Python 3.10 无 `tomllib`（本次用临时 tomli shim 跑通
  `phonewave-tail`）；WSL 无 `alsatplg`；未推送、未改共享树、未接触真机。验证用的
  `tmp-m52/` 临时克隆与构建产物已清理，仅保留 `$WORKSPACE/phonewave-main`
  的 `infiniti-main` 分支。
