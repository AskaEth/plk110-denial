# v7.4 migration: PLK110 kernel patch port

Date: 2026-12-27

Scope: port the OnePlus 15 (PLK110 / infiniti) kernel patch series from
`perpetua/v7.3` to upstream `denialwm/linux-perpetua` `perpetua/v7.4`
(kernel 7.4.0), preserving upstream fixes, validating the result, and
regenerating the kernel patch files for the v7.4 series. No device access,
no pushes, and the existing v7.3 tree was left untouched.

## 1. Target and work trees

| Item | Value |
| --- | --- |
| Upstream v7.3 head | `18f06e51ea76794046fc8ad9c080e6f0d93037ef` |
| Upstream v7.4 head | `2d4313f7f7583fba003ca2ff3f53b472da225dd9` (`21644afe41` is the `Merge tag 'v7.4' into perpetua/v7.4` commit) |
| Fresh v7.4 tree | `$WORKSPACE/linux-perpetua-v74`, branch `plk110`, 17 ported commits on `2d4313f7f`, HEAD `96936b752` |
| Old v7.3 tree | `$WORKSPACE/linux-perpetua` (branch `plk110`, v7.3-based): working tree and branch untouched |
| Build directory | `$WORKSPACE/build-infiniti-v74` (new; old `build-infiniti`/`build-infiniti-debug` untouched) |

The v7.4 tree is a fresh shallow clone via the gh-proxy remote
(`git clone --depth=1 --single-branch --branch perpetua/v7.4
https://gh-proxy.com/https://github.com/denialwm/linux-perpetua.git`).
A full-history fetch of v7.4 was tried first and stopped: the branch is
~25,929 commits ahead of v7.3 (the Linux 7.4 merge), so the non-shallow
fetch started pulling ~11.9M objects; the aborted temporary pack was removed
and the old tree's `plk110` branch/working tree were not changed. Upstream
commit lookups were done read-only through the GitHub API; the v7.3 tree
already had only shallow history as well.

## 2. v7.3 -> v7.4 deltas relevant to PLK110

The PLK110 series touches 16 files. Comparing upstream `perpetua/v7.3`
against `perpetua/v7.4` for those files found only the following deltas:

- **`0001` prjname is already upstream.** Commit `ffeb6dc967` ("arm64: dts:
  qcom: kaanapali-oneplus-infiniti: accept PLK110 prjname 24831", PR #302)
  made `stock-bootargs = "oplusboot.prjname=24831",
  "oplusboot.prjname=24863";` in `kaanapali-oneplus-infiniti.dts`. `0001`
  is therefore skipped for v7.4 and not regenerated; the v7.3 copy of
  `patches/0001-...patch` remains for reference.
- **Panel driver unchanged.** `drivers/gpu/drm/panel/
  panel-oneplus-infiniti-aa601.c` is byte-identical between v7.3 and v7.4
  (top commit `a1e08c21c`), so the AD296, AC180 and refresh-rate patches
  need no source changes.
- **`dsi_host.c` carries the bootloader-stream fix.** v7.4 has
  `1b7d34b704` ("drm/msm/dsi: keep the display controller up for the
  bootloader's stream"; same fix as v7.3 head `18f06e51e`). The local v7.3
  branch was based on an earlier commit (`a3529d729`) and did not have the
  `boot_kms` hold/resume bookkeeping or `devm_kzalloc_obj()` probe change;
  v7.4 does. The ported `0013`/`0014` hunks do not conflict with either and
  the upstream stream-fix code is preserved.
- **`dpu_encoder.c`**: v7.4 adds `#include <drm/drm_panel.h>` only; `0014`
  still applies cleanly.
- **`dpu_hw_catalog.h`**: v7.4 adds `DPU_DSPP_LTM` and `ltm_base` (LTM
  support); `0015` appends `DPU_DSC_FULL_ICH_PREC` next to the existing DSC
  feature enum. Both are preserved.
- **`devices/check` conflict.** v7.4 commit `1f92e89230` ("devices: add
  UEFI boot adapter and devices/check support") moved the
  `/chosen/fdt-handoff` sub-node loop into an `else:` block with four more
  spaces of indentation and added UEFI-specific checks. `0020`'s
  `devices/check` hunk therefore failed to apply and was manually rebased
  (same logic, v7.4 indentation; see section 4).
- **`kaanapali-oneplus-infiniti.dts`**: v7.4 differs from the v7.3 head
  only by the merged prjname line; the remaining DTS patches apply with
  line offsets.
- **Unchanged files**: `Documentation/devicetree/bindings/arm/
  fdt-handoff.yaml`, `Documentation/devicetree/bindings/display/panel/
  oneplus,infiniti-aa601.yaml`, `arch/arm64/kernel/fdt-handoff.c`,
  `Documentation/devicetree/bindings/reserved-memory/ramoops.yaml`,
  `fs/pstore/ram.c`, `drivers/usb/gadget/Kconfig`,
  `drivers/usb/gadget/function/f_acm.c`,
  `drivers/usb/gadget/function/f_ecm.c`, `dpu_hw_dsc_1_2.c`, and
  `catalog/dpu_13_0_kaanapali.h` are identical between v7.3 and v7.4.

Upstream fixes in other files are preserved because no PLK110 patch touches
them; the v7.4 tree includes, among others:

- **ath12k WCN7860 SBS/resume**: `08756f3a00` (keep WCN7860 firmware out of
  asynchronous SBS), `2878760fd5` (do not wait in resume for a reset that
  cannot finish there), `3eb611cfbc` (track firmware generation across
  recovery), `9cd05c0d74` (prevent scan during firmware recovery).
- **hci_qca wake/recovery**: `f1446d1ddb` (answer controller wake requests
  during setup), `307edb853a` (do not recover from our own recovery),
  `4cff8d9b27` (acquire M.2 connector pwrseq for serdev controllers),
  `e1c7f0872d` (do not use the serdev port after a failed reopen),
  `8800212629` (QCC2072 support).
- **qcom_battmgr**: `fb59c41eff` / `fae888e090` (USB uevent storm delay),
  `8d33152820` (fail requests once the GLINK client is going away), plus
  the Kaanapali wireless charging boost commits.
- **`dsi_host.c`**: `1b7d34b704` bootloader-stream keep-alive described
  above.

`0017b` (Bluetooth UART move to SE20/uart20) remains rejected and is not
applied. Phonewave patches (`0003`, `0019`, `0021`, `0024`-`0029`) are out
of this kernel port's scope and untouched.

## 3. Patches ported to v7.4

All patches were applied in order with `git am --keep-cr` on `2d4313f7f`,
after skipping `0001`. The ported commits in
`$WORKSPACE/linux-perpetua-v74` (branch `plk110`) are:

| Patch / commit | Result on v7.4 |
| --- | --- |
| `0002` `16b0c7f29` AD296 panel support | clean; regenerated |
| `0004` `ef930c05a` AD296 AOD/HBM/gamma/dynamic-float | clean |
| `0005` `0a39f67b2` AD296 dt-binding | clean |
| `0006` `d5e25fe4e` AD296 remaining display controls | clean |
| `0007` `8e31f4584` Type-C ACM console + ttyGS0 bootargs | clean |
| `0008` `b7cb5da67` f_ecm defer allocation | clean |
| `0009` `6c43879b1` ramoops binding dynamic allocation | clean |
| `0010` `e8d39dbf7` pstore/ram dynamic reserved-memory | clean; commit description re-wrapped |
| `0011` `9e7e8ca02` infiniti ramoops region | clean |
| `0012` `0fca6c441` DisplayPort audio link | clean; `Signed-off-by` added (was missing) |
| `0013` `bfdfa070e` AD296 native 4:2:2 DSC | clean; upstream `dsi_host.c` kept |
| `0014` `bfe2245c8` native 4:2:2 DPU/DSI fix and link rate | clean; v7.4 `drm_panel.h`/`boot_kms` kept |
| `0015` `a7b47f1c7` DPU FULL_ICH_PREC | clean; commit description re-wrapped |
| `0017a` `6fc70c05f` WCN7860 PMU PDC config | clean |
| `0018` `e83cce470` headset and DMIC audio paths | clean |
| `0020` `47068d204` runtime panel detection / AC180 / fdt-handoff `*-string` | clean except `devices/check` hunk rebased to v7.4 UEFI layout |
| `0022` `96936b752` AD296 refresh-rate switching rules | clean |

Total relative to v7.4: 16 files changed, +2326 / -79. `0012` (DP audio
link, upstream PR #303) is not in v7.4, so it stays in the ported series.

## 4. Conflicts and adaptations

- **`0020` `devices/check`**: the v7.3 patch expected the old unindented
  handoff loop. Re-applied against v7.4's structure:

  ```python
  for name, node in handoff.get('/nodes', {}).items():
      # stock-key is optional for an address, required for text.
      if name.endswith('-string'):
          required = ['stock-path', 'stock-property', 'stock-key',
                      'target', 'target-property']
      elif name.endswith('-address'):
          required = ['stock-path', 'stock-property', 'target',
                      'target-property']
      else:
          required = None
      missing = [p for p in required if p not in node] if required else []
      target = node.get('target', '').strip('<>')
      check(required is not None and not missing and target and
            int(target, 0) in known, f'fdt-handoff: {name}',
            f'missing {" ".join(missing)}' if missing else 'bad name or target')
  ```

  UEFI-specific checks from `1f92e89230` are untouched; `python3 -m
  py_compile devices/check` passes.
- **Commit-message hygiene fixes while replaying**: `0012` gained the
  missing `Signed-off-by: AskaEth <i@yeij.top>` (fixes a checkpatch ERROR
  on the v7.3 patch); `0010` and `0015` descriptions were re-wrapped to 75
  columns. Code/tree content is unchanged (verified by diffing the replay
  against the original ported branch: identical trees).
- **Hunk offsets**: regenerated patch files carry v7.4 `index`/`@@` line
  numbers (DTS prjname line, prior series commits); no other content
  changes beyond the `devices/check` adaptation above. The folded long
  lines from the earlier `0002` whitespace cleanup are preserved; the
  resulting panel driver is token-identical to the v7.3 branch.

## 5. Verification evidence

All commands were run in `$WORKSPACE/linux-perpetua-v74` with
`. $HOME/kernel-env.sh` (clang 19.0.1 / LLD, Rust 1.82, `ARCH=arm64
LLVM=1`), except the Termux-side patch checks.

### 5.1 checkpatch

For every ported commit:

```sh
git format-patch -1 --stdout <sha> | scripts/checkpatch.pl --no-tree -
```

Result: 15 commits are `0 errors, 0 warnings`. Two retain pre-existing
warnings:

- `0007` (`8e31f4584`): 0 errors, 1 warning - `line length of 115 exceeds
  100 columns` on the DTS `bootargs = "... console=ttyGS0 ...";` line (the
  string cannot be split without changing bootargs semantics).
- `0020` (`47068d204`): 0 errors, 1 warning - `DT binding docs and
  includes should be a separate patch` (the patch intentionally keeps
  fdt-handoff/panel binding, driver and DTS changes together, as on v7.3).

### 5.2 Configuration and DTBs

```sh
ARCH=arm64 LLVM=1 devices/config infiniti $WORKSPACE/build-infiniti-v74
make ARCH=arm64 LLVM=1 O=$WORKSPACE/build-infiniti-v74 -j12 dtbs
```

- `devices/config`: exit 0. `CONFIG_BUILTIN_DTB_NAME=
  "qcom/kaanapali-oneplus-infiniti"`, `CONFIG_DRM_PANEL_ONEPLUS_INFINITI_AA601=y`,
  `CONFIG_PSTORE_RAM=y`, `CONFIG_USB_F_ACM=y`, `CONFIG_USB_F_ECM=y`;
  debug options (`CONFIG_USB_F_ACM_CONSOLE`, `CONFIG_USB_F_ECM_DEFER`) are
  unset in the daily config as intended.
- `make dtbs`: exit 0; built
  `$WORKSPACE/build-infiniti-v74/arch/arm64/boot/dts/qcom/
  kaanapali-oneplus-infiniti.dtb` (169,319 bytes) along with the other
  enabled DTBs.

### 5.3 devices/check

```sh
PATH=$WORKSPACE/venv-dtschema/bin:$PATH \
  devices/check infiniti $WORKSPACE/build-infiniti-v74 2d4313f7f
```

All checks `ok`, including `dt-schema: no findings beyond
devices/infiniti/dt-schema.known`, `fdt-handoff: panel-name-string`,
`identity differs from ...` for the other devices, and the added-code
hygiene checks (`no added board checks in drivers`, `no added textually
included code`, `no added module parameters that enable hardware`, `no
added .inc files`). The Image built-in tree check is re-run after the
full build (see section 5.5).

### 5.4 devices/handoff/test

The stock GKI `boot.img` carries only the kernel and no DTB, and there is
no `/sys/firmware/fdt` dump in the workspace, so a synthetic bootloader
tree was built from the stock identity strings
(`model = "Qualcomm Technologies, Inc. Canoe MTP,infiniti"`, compatible
list containing `qcom,canoe`, `bootargs` with `oplusboot.prjname=24831`
and a `msm_drm.dsi_display0=qcom,mdss_dsi_panel_AD296_P_3_A0020_dsc_cmd:
PanelID-0x00000000:PanelSN-REDACTED:PcbVersion-0x00:` word), plus memory,
empty reserved-memory and initrd bounds:

```sh
devices/handoff/test \
  $WORKSPACE/build-infiniti-v74/arch/arm64/boot/dts/qcom/kaanapali-oneplus-infiniti.dtb \
  $WORKSPACE/tmp-m51/handoff/stock.dtb 0x80000000 0x86000000 out.dtb
```

Result: exit 0, `ready: the kernel boots its built-in tree`; `model:
OnePlus 15 (infiniti)`; bootargs preserved; `panel-name-string` imported
as the panel node name `qcom,mdss_dsi_panel_AD296_P_3_A0020_dsc_cmd`
(hex `71:63:6f:6d:...`); output DTB has `oneplus,panel-name` with no
PanelID/PanelSN. (Use of a synthetic stock tree is a limitation: real
device `/sys/firmware/fdt` should be used when available.)

### 5.5 Full kernel build

Command:

```sh
make ARCH=arm64 LLVM=1 O=$WORKSPACE/build-infiniti-v74 -j12 Image modules
```

Result: exit 0. Built
`arch/arm64/boot/Image` (51,923,456 bytes) with
`include/config/kernel.release` = `7.4.0`, and 996 `*.ko` modules under
the object directory. `devices/check` re-run after the build adds `ok
Image carries this device tree` alongside the checks in section 5.3.
Debug fragment sanity: a separate `devices/config` + `scripts/kconfig/
merge_config.sh ... scripts/infiniti-debug.config` in a temporary object
directory exited 0 with `CONFIG_USB_F_ACM_CONSOLE=y`,
`CONFIG_U_SERIAL_CONSOLE=y`, `CONFIG_PSTORE_RAM=y`, and
`# CONFIG_USB_F_ECM_DEFER is not set`; the debug variant full build was
not run.

### 5.6 Regenerated patch replay

The 17 regenerated files in `Project/PLK110-denial/patches/` (v7.4
series, `git format-patch` style, no local paths/private data; checked
with `grep -rn "/root\|/home\|/tmp\|PanelSN-\|REDACTED"`) were applied to
a clean detached v7.4 worktree at `2d4313f7f` in order with `git apply
--index`; the resulting tree is
`44ee7ebb07130a83639583d8d96a53ef7c133c89`, identical to the ported
branch tree. `0001` stays unmodified (skipped for v7.4; already upstream).

## 6. Remaining build/flash steps

- **Debug variant / boot images**: the daily `Image` + `modules` were
  built in `build-infiniti-v74`; the debug variant
  (`scripts/infiniti-debug.config`: `CONFIG_USB_F_ACM_CONSOLE`,
  `CONFIG_PSTORE*` debug logging) and boot-image packaging through
  `scripts/build-boot-local.sh` (with `KERNEL_SRC=$WORKSPACE/
  linux-perpetua-v74`, `BUILD_DIR=$WORKSPACE/build-infiniti-v74`,
  and phonewave tail) were not run in this round and should be built
  before flashing.
- **Real device**: flash `boot.img`/`init_boot` via the documented
  `init_boot` flow only after building; verify boot, AD296 panel
  on/refresh-rate/AOD, AA601/AC180 runtime detection, audio/DMIC/DP,
  Type-C ACM console, ramoops/pstore, Wi-Fi/BT with the preserved v7.4
  ath12k/hci_qca fixes.
- **Repo notes outside scope**: `patches/README.md` (patch status index)
  and `patches/0001-...patch` were intentionally left unchanged; update
  the index to note that `0001` is merged in v7.4 (`ffeb6dc967`) and that
  the kernel patches are generated against `perpetua/v7.4`.
- **Current temporary artifacts**: `$WORKSPACE/build-infiniti-v74`
  holds the build output; `$WORKSPACE/tmp-m51` holds temporary
  verification files and should be removed after review.
