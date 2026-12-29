# Building `boot.img` locally (OnePlus 15 / PLK110)

This document describes the pre-flash build workflow for the device-specific
`boot.img` on OnePlus 15 (PLK110, SM8850 / *kaanapali*, codename *infiniti*).
The helper [`../scripts/build-boot-local.sh`](../scripts/build-boot-local.sh)
packages a Linux Perpetua kernel build plus private firmware into GKI boot
images using the phone's own stock `boot.img` as template, and verifies each
result statically. It never talks to the device and is safe to run before
flashing.

Every normal build produces **two variants**:

- **daily**: normal configuration; output `boot-daily.img` for everyday use.
- **debug**: daily configuration plus
  [`../scripts/infiniti-debug.config`](../scripts/infiniti-debug.config);
  output `boot-debug.img` with extra kernel logging and a Type-C USB ACM
  serial console for bring-up/debugging.

On top of the variants, **hardware profiles** are an optional second build
dimension for the different OnePlus 15 hardware combinations (regional
variants, panel sources such as AD296 / AA601, per-unit private inputs). With
no profile selected the single-device flow and output layout above are
unchanged. See [section 4.1](#41-hardware-profiles) and
[`../profiles/infiniti-universal.conf`](../profiles/infiniti-universal.conf).

For current hardware status see [`../HARDWARE_ADAPTATION.md`](../HARDWARE_ADAPTATION.md)
and [`../README.md`](../README.md); the original adaptation plan is archived in
[`archive/OUTLINE.md`](archive/OUTLINE.md).

## 1. What the workflow produces

- `boot-daily.img`: daily variant, carrying the normal Perpetua kernel and an
  erofs tail with modules, boot-tail configuration and firmware overrides.
- `boot-debug.img`: debug variant, same structure with the debug kernel
  configuration (pstore/ftrace/printk caller/larger log buffer and Type-C ACM
  serial console enabled).
- Both images use the PLK110 stock boot header/AVB template.
- Install media (`init_boot.img`, `userdata.img`, `flash.sh`) are the Denial
  official generic images and are not built here.

## 1.1 Debug variant and Type-C serial console

The debug variant merges `scripts/infiniti-debug.config` on top of the daily
kernel configuration. It enables:

- `CONFIG_PSTORE`, `CONFIG_PSTORE_RAM`, `CONFIG_PSTORE_CONSOLE`,
  `CONFIG_PSTORE_PMSG`, `CONFIG_PSTORE_FTRACE`, larger
  `CONFIG_PSTORE_DEFAULT_KMSG_BYTES` and `CONFIG_LOG_BUF_SHIFT=19`
- `CONFIG_PRINTK_CALLER`, `CONFIG_DYNAMIC_DEBUG`, `CONFIG_MAGIC_SYSRQ`
- `CONFIG_U_SERIAL_CONSOLE` and `CONFIG_USB_F_ACM_CONSOLE`
- keeps the full set of modules built in (no driver is removed) and, like
  daily, enables ECM and the ACM gadget automatically at boot, so the host
  sees both a USB serial console and a USB Ethernet interface. The tree also
  carries an optional `CONFIG_USB_F_ECM_DEFER` (debugfs switch
  `usb_f_ecm_auto_enable`), but the debug variant leaves it disabled

The bootargs include `console=ttyGS0` and patch `0007` registers the first ACM
serial function as a kernel console automatically when the generic `init_boot`
creates its `acm.usb0` gadget. Plug the phone into a computer over USB-C and
use the host's CDC ACM device (Linux `/dev/ttyACM0`, Windows COM port), for
example:

```sh
sudo picocom -b 115200 /dev/ttyACM0
# or
screen /dev/ttyACM0 115200
```

Kernel logs start appearing when `init_boot` sets up the ACM gadget during
early userspace; logs before that remain in the kernel ring buffer / pstore
and are visible via `dmesg` or the rescue shell on `ttyGS0`. A userspace
login shell on `ttyGS0` is provided by the rescue environment; normal boot
primarily streams kernel console output. The daily variant leaves
`CONFIG_USB_F_ACM_CONSOLE` disabled and does not enable the ACM console
automatically.

The `kaanapali-oneplus-infiniti` device tree includes a dynamically allocated
`ramoops` reserved-memory node (patch `0011`), with crash dump, console and
pmsg zones sized from the stock region; persistent logs still need hardware
verification.

## 2. Prerequisites

Use an x86_64 Linux host or WSL2. Building on the phone is not supported; the
phone is only for testing and flashing.

### Sources

- [`denialwm/linux-perpetua`](https://github.com/denialwm/linux-perpetua),
  branch `perpetua/v7.4` (kernel `7.4.0`; migrated from `perpetua/v7.3` on
  2026-12-27, see [`../notes/v74.md`](../notes/v74.md) Part 1), with the PLK110
  kernel patches in [`../patches/`](../patches/) applied as listed in
  [`../patches/README.md`](../patches/README.md). That index covers the whole
  series through `0039`: `0013`–`0015`/`0017a`/`0018`/`0020`/`0022`,
  `0030` (external-root DTB variant), `0031` (two variants: 10-bit UBWC
  restriction and modeset-free refresh switch), `0037-01`/`0037-02` and
  `0038-v5a`–`v5f` (temporary display diagnostics; `0037-01`/`0037-02`/`0038-v5d`
  are in the v6-nodp baseline), and `0039` (`mdss_dp0` disabled for the
  v6-nodp DRM-bind workaround). `0017b` is rejected and lives in
  `patches/rejected/`. Checkpatch/merge evidence per patch is in the index and
  the linked notes.
- [`denialwm/phonewave`](https://github.com/denialwm/phonewave), branch `main`,
  with `0003` applied if the upstream tail does not yet include the VPU
  firmware path. Phonewave patches `0019`, `0021`, `0024`–`0029` and
  `0032`–`0036` are drafts/pending application unless noted in
  [`../patches/README.md`](../patches/README.md). The helper uses
  `image/boot-tail`.

A clean kernel build and module install need several GB of free disk space;
leave room for the official `userdata.img` (about 4.88 GB; check the actual
image size) as well.

### Toolchain

- **clang/LLVM** >= 17 (reference build used clang 19.0.1 / Android clang
  `r536225`) with `ld.lld`, plus GNU `make`.
- **Rust** >= 1.85 and `bindgen` for the kernel's Rust support (reference build
  used Rust 1.99.1). `LLVM=1` selects clang and LLVM binutils.
- **python3** (used by `android-gki` and the helper's verification steps).
- Coreutils `sha256sum`, `awk`, `cmp`, `mktemp`, `stat`.

### Boot image tools

- **`avbtool`**: inspects the stock template, adds the unsigned AVB hash footer
  and verifies the result.
- **`unpack_bootimg`**: unpacks the generated image for header and kernel
  verification.
- **`mkfs.erofs`** from **erofs-utils** with lz4hc support, used by
  `phonewave/image/boot-tail`.
- **`lz4`** and GNU **`cpio`** (with `--reproducible`), used by
  `scripts/build-init-boot-extroot.sh` to repack the init_boot ramdisk.

These tools are often not in the distro repositories. Put them in a directory
and expose it through `TOOLS_PATH`; expose the clang/cargo binaries through
`TOOLCHAIN_PATH`. Both variables are colon-separated directory lists prepended
to `PATH`.

### erofs-utils 1.4 compatibility note

`image/boot-tail` calls:

```sh
mkfs.erofs --quiet -zlz4hc --all-root -T0 OUTPUT STAGE
```

erofs-utils 1.4 supports this form (including `-zlz4hc`), but it does **not**
accept `-b4096`. If you invoke `mkfs.erofs` directly, or use a wrapper that
passes `-b4096`, remove that option on 1.4: the default block size is already
4 KiB, so the image remains compatible. Upgrade erofs-utils if you need
explicit block-size options. This helper does not pass `-b4096`.

## 3. Private vault layout

Everything in the vault is private material and must stay outside git: stock
firmware, the stock `boot.img` and anything derived from the device. The helper
reads it from `VAULT_DIR` (default `$WORKDIR/vault/infiniti`).

```text
vault/infiniti/
├── stock/
│   └── boot.img                 # stock boot.img of this phone's active slot
├── firmware/
│   └── tail/                    # firmware overrides not in linux-firmware
│       ├── SHA256SUMS           # verified by the helper before packing
│       ├── ath12k/WCN7860/hw2.0/{amss,board,m3,aux_ucode,regdb}.bin
│       ├── ath12k/WCN7860/hw2.0/qdss.cfg
│       ├── qca/{brhbtfw20.tlv,brhbtnv20.bin}
│       ├── qcom/{gen80200_aqe.fw,gen80200_gmu.bin,gen80200_sqe.fw}
│       ├── qcom/kaanapali/OnePlus/Infiniti/gen80200_zap.mbn
│       └── qcom/kaanapali/oneplus/infiniti-vendor/vpu40_2v.mbn
└── stock-firmware.sha256        # hashes for firmware on the phone's modem partition
```

Where the pieces come from (read-only extraction only):

- `stock/boot.img`: backup of this phone's `boot` partition. Do not use the
  upstream CPH2747 template; use the unit's own stock image so header, partition
  size and AVB properties match.
- `firmware/tail/ath12k`: Wi-Fi firmware and board data from the `modem`
  partition (`image/peach` in stock vendor layout), placed at the names ath12k
  expects.
- `firmware/tail/qca`: Bluetooth patch and NVM from the `bluetooth` partition.
- `firmware/tail/qcom`: GPU microcode and zap shader from vendor firmware
  (`super`), plus the VPU firmware required by the PLK110 device tree.
- `firmware/tail/SHA256SUMS`: one line per firmware file. List each file
  relative to `firmware/tail`; do not include a self entry for `SHA256SUMS`
  (the helper ignores one if present).
- `stock-firmware.sha256`: SHA-256 of ADSP/CDSP/modem/IPA `.mdt` files taken
  from the phone's `modem` partition. The upstream CPH2747 hash list differs
  from PLK110 firmware; mismatches only warn at runtime, but a PLK110-specific
  list is recommended. The file is optional here if the public phonewave tail
  already carries one.

The public tail files (`phone.conf`, `denial/outputs.conf`,
`stock-firmware.conf`) come from `phonewave/devices/infiniti/boot/tail` and are
staged automatically.

## 4. Configuration

All paths are optional environment variables with generic defaults; nothing is
hardcoded to a particular machine.

| Variable | Default | Purpose |
| --- | --- | --- |
| `WORKDIR` | `$PWD` | Base directory for the other defaults |
| `DEVICE` | `infiniti` | Device name passed to `devices/config` |
| `VARIANTS` | `daily debug` | Variants to build (`daily`, `debug`, or `both`) |
| `DEBUG_BUILD_DIR` | `$WORKDIR/build-$DEVICE-debug` | Out-of-tree build for debug variant |
| `DEBUG_CONFIG` | `$SCRIPT_DIR/infiniti-debug.config` | Debug kernel config fragment |
| `EXTRA_CONFIG` | unset | Optional kernel config fragment merged on top of every selected variant (e.g. `scripts/infiniti-external-root.config`) |
| `VARIANT_SUFFIX` | unset | Optional suffix appended to variant labels, output names, per-variant dirs and manifest variant (e.g. `-extroot`) |
| `JOBS` | `nproc` | Parallel kernel build jobs |
| `KERNEL_SRC` | `$WORKDIR/linux-perpetua` | `linux-perpetua` checkout |
| `BUILD_DIR` | `$WORKDIR/build-$DEVICE` | Out-of-tree kernel build (`O=`) |
| `PHONEWAVE_DIR` | `$WORKDIR/phonewave` | `phonewave` checkout |
| `VAULT_DIR` | `$WORKDIR/vault/$DEVICE` | Private vault root |
| `STOCK_BOOT` | `$VAULT_DIR/stock/boot.img` | Stock boot template |
| `STOCK_BOOT_SHA256` | unset | Optional expected SHA-256 of the template |
| `OUTPUT_DIR` | `$WORKDIR/releases/local-$DEVICE` | Release output directory |
| `FIRMWARE_TAIL_DIR` | `$VAULT_DIR/firmware/tail` | Private firmware overrides |
| `STOCK_FIRMWARE_SHA256` | `$VAULT_DIR/stock-firmware.sha256` | Device firmware hash list |
| `TAIL_DIR` | `$PHONEWAVE_DIR/devices/$DEVICE/boot/tail` | Public phonewave tail |
| `BOOT_TAIL` | `$PHONEWAVE_DIR/image/boot-tail` | Erofs tail packer |
| `ANDROID_GKI` | `$KERNEL_SRC/devices/boot/android-gki` | GKI boot image writer |
| `TOOLCHAIN_PATH` | unset | Colon list prepended to `PATH` (clang, cargo) |
| `TOOLS_PATH` | unset | Colon list prepended to `PATH` (`avbtool`, `unpack_bootimg`) |
| `BUILD_KERNEL` | `0` | `1` to configure and build the kernel first |
| `ARCH` | `arm64` | Kernel architecture |
| `LLVM` | `1` | Kernel `LLVM=` setting |
| `PROFILE_DIR` | `$SCRIPT_DIR/../profiles` | Directory holding `<profile>.conf` hardware profiles |
| `HW_PROFILES` | unset | Comma/space-separated hardware profile names (empty = legacy single-device flow) |
| `HW_DESC` | unset | Human-readable hardware description; set by profiles, written to `manifest.json` |

`OUTPUT_DIR` may also be passed as `--output DIR` or as the single positional
argument; `--build-kernel` is equivalent to `BUILD_KERNEL=1`.
`STOCK_BOOT_SHA256` can be set to pin the template, for example from your own
backup checksums.

`--hw-profile LIST` is equivalent to `HW_PROFILES=LIST`; when both are given
the command-line option wins.

`--extra-config FILE` is equivalent to `EXTRA_CONFIG=FILE`. The fragment is
merged after `devices/config` (and after `DEBUG_CONFIG` for the debug variant)
followed by `olddefconfig`; the manifest records `extra_config` when in use.
Relative `EXTRA_CONFIG`/`DEBUG_CONFIG` paths are resolved against the caller's
working directory and normalized to absolute paths before the kernel merge step
changes into `KERNEL_SRC`.
`--variant-suffix SUFFIX` is equivalent to `VARIANT_SUFFIX=SUFFIX` and changes
the variant label used for the top-level image, the per-variant directory,
per-variant SHA256SUMS and `manifest.json` (`<variant><suffix>`).

Build opt-in variants with separate `BUILD_DIR`/`DEBUG_BUILD_DIR` and
`OUTPUT_DIR` so the normal daily/debug artifacts stay untouched. The bundled
`scripts/infiniti-external-root.config` builds in USB UAS, the SOCCP/PMIC
GLINK stack (`CONFIG_QCOM_Q6V5_PAS=y`, so UCSI and the Oplus charger attach
before root) and selects the dedicated host-role DTB from patch `0030`
(`qcom/kaanapali-oneplus-infiniti-extroot`, a copy of the infiniti DTS with
`role-switch-default-mode = "host"`; the normal infiniti DTS and DTB are
unchanged). The external-root line is a separate debug-only variant (built
into its own `OUTPUT_DIR` and `DEBUG_BUILD_DIR` so `--build-kernel --variant
debug` does not reconfigure the normal `$WORKDIR/build-infiniti-debug` tree):

```sh
DEBUG_BUILD_DIR="$WORKDIR/build-infiniti-v74-extroot-v6-debug" \
EXTRA_CONFIG=Project/PLK110-denial/scripts/infiniti-external-root.config \
  ./Project/PLK110-denial/scripts/build-boot-local.sh \
  --build-kernel --variant debug --variant-suffix -extroot-v6-nodp \
  --output "$WORKDIR/releases/local-infiniti-v74-extroot-v6"
```

The early userspace must also wait for the USB disk instead of stopping at
internal `userdata`, so the extroot line uses a modified init_boot too:
`scripts/initramfs-init-extroot` is a patched copy of the official
2026-12-20 `/init` that waits up to 45 s for `PARTNAME=denial`, forces the
DWC3 role switch to host, logs USB/typec/remoteproc state to `/dev/kmsg`,
and restarts ADSP/CDSP once the boot-tail firmware is bound. The current
verified variant also adds the static `/early-kmsg-reader` (initramfs early
kernel log to the SSD root, debug-only; root stays rw so root fsck is skipped
— see [`../notes/extroot-early-logging.md`](../notes/extroot-early-logging.md) §6).
Pack it over an official `init_boot.img` with
`scripts/build-init-boot-extroot.sh`:

```sh
TOOLS_PATH="$WORKDIR/tools" KERNEL_SRC="$WORKDIR/linux-perpetua" \
  ./Project/PLK110-denial/scripts/build-init-boot-extroot.sh \
  --template /path/to/denial-mobile-.../init_boot.img \
  --evidence "$WORKDIR/releases/local-infiniti-v74-extroot-v6/init-boot-extroot-earlylog" \
  --output "$WORKDIR/releases/local-infiniti-v74-extroot-v6/init_boot-extroot-earlylog.img"
```

The script replaces `/init` (and adds `/early-kmsg-reader` for the earlylog
build), keeps the template header version, AVB salt/properties and every
other ramdisk file, verifies the result (AVB verification, unpacked ramdisk,
changed/added files must be `./init` and `./early-kmsg-reader`) and normalizes
ramdisk timestamps so repeated builds are byte-identical. The template is the
official Denial `init_boot.img` (2026-12-20, SHA-256
`0ddacba4928ccb7b0d6cfd12dd2b625e1975f86a3e2758effd6ec0572068df70`).

**Current verified extroot artifacts (2026-12-29)** — canonical table with
sizes and all hashes is in [`../notes/extroot-v6-build.md`](../notes/extroot-v6-build.md) §4
and [`../notes/extroot-early-logging.md`](../notes/extroot-early-logging.md) §4:

- `boot-debug-extroot-v6-nodp.img` (`6a002fc3bd2c93b7d82f535bce685e98f076571a037d8d648e300a14f91fa211`,
  kernel `7.4.0`, commit `24acf19e0` = v5d + patch `0039` disabling
  `mdss_dp0`) with `init_boot-extroot-earlylog.img`
  (`fb1f9af7921ccf6030f81fe6f80d437e97930eb28b6635afe63c320c14d991e4`).
- The rootfs userspace changes these images were tested with are in
  [`../rootfs/extroot-udev/README.md`](../rootfs/extroot-udev/README.md)
  (mask `systemd-udev-trigger`, heartbeat + udev probe; debug/extroot only).
- Flash only the current slot: `fastboot flash boot boot-debug-extroot-v6-nodp.img`
  and `fastboot flash init_boot init_boot-extroot-earlylog.img`; after the
  test restore the official `init_boot.img`. See
  [`../notes/extroot-v6-build.md`](../notes/extroot-v6-build.md) §6 and
  [`../notes/extroot-v6-bringup.md`](../notes/extroot-v6-bringup.md).

Earlier extroot artifacts (historical, superseded): v2
`boot-debug-extroot-v2.img` (`f1d84635…`) and the v2–v5
`init_boot-extroot.img` (`32e75747…`); v3/v4/v5 diagnostic builds are in
`notes/extroot-v3-build.md`, `extroot-v4-build.md`, `extroot-v5-build.md`.
The complete artifact hashes, root-cause analysis, GPT/`userdata.img`
preparation, USB host/VBUS caveats (including ejecting/unmounting the
`denial` partition in Android before booting) and device test/recovery steps
are in [`../notes/external-usb-root.md`](../notes/external-usb-root.md) (§10
for the M55 host/VBUS/init-wait fix). Keep the normal `boot-daily.img` /
`boot-debug.img` release line (v7.4 normal images `1d93e85d…` /
`c535ecca…` are in [`../notes/v74.md`](../notes/v74.md) Part 2; 0.2.0 non-ext
daily/debug images are being built and release `0.2.0` is pending) and earlier
extroot outputs unchanged.

### 4.1 Hardware profiles

OnePlus 15 units come in several hardware combinations (regional variants and
panel sources such as AD296 / AA601, plus per-unit private inputs). Hardware
profiles let one invocation build several targets without duplicating the
script: each profile is a small `PROFILE_DIR/<name>.conf` file sourced by bash
and may override the following variables:

```text
DEVICE, BUILD_DIR, DEBUG_BUILD_DIR, DEBUG_CONFIG, VAULT_DIR, STOCK_BOOT,
STOCK_BOOT_SHA256, FIRMWARE_TAIL_DIR, STOCK_FIRMWARE_SHA256, TAIL_DIR,
PHONEWAVE_DIR, HW_DESC
```

Profile names use letters, digits, `.`, `_` and `-` (starting with a letter or
digit); missing or invalid profiles fail before any build starts. All other
script state (`OUTPUT_DIR`, `KERNEL_SRC`, `WORKDIR`, `ARCH`, `LLVM`, `JOBS`,
`PATH`, `BOOT_TAIL`, `ANDROID_GKI`) cannot be changed by a profile.

Precedence is **explicit caller environment > profile > script defaults**.

- A variable exported by the caller wins even if the profile assigns it.
- Path defaults are re-derived from the resolved values after a profile is
  loaded. For example, a profile that sets only `VAULT_DIR` gets `STOCK_BOOT`,
  `FIRMWARE_TAIL_DIR` and `STOCK_FIRMWARE_SHA256` from that vault; a profile
  that sets `DEVICE` gets `BUILD_DIR`, `DEBUG_BUILD_DIR`, `VAULT_DIR` and
  `TAIL_DIR` defaults for that device.
- Every input (profile file, required dirs/files, optional
  `STOCK_BOOT_SHA256`, firmware `SHA256SUMS`, tools) is validated per profile
  before the first build; static image verification still runs per
  profile/variant.

Usage:

```sh
# one named profile: keeps the single-device output layout
./Project/PLK110-denial/scripts/build-boot-local.sh --hw-profile infiniti-universal

# several profiles: build every profile x variant
HW_PROFILES="infiniti-universal alt-hw" \
  ./Project/PLK110-denial/scripts/build-boot-local.sh --variant daily debug
```

**`infiniti-universal`** is the default OnePlus 15 profile: `DEVICE=infiniti`,
with no private paths, intended for all regional variants and panel sources
that share the PLK110 stock partition layout and firmware baseline. It leaves
`VAULT_DIR` and the other private inputs at their defaults
(`$WORKDIR/vault/infiniti`, phonewave `devices/infiniti`, ...). Add further
profiles only where a hardware combination really needs different private
inputs (for example a different vault or stock template).

> **Scope limit**: this profile layer is build-time only. The kernel series
> now covers the PLK110 `oplusboot.prjname=24831` (plus `24863`) and runtime
> panel detection for AD296/AA601/AC180 via `0020` (`oneplus,panel-name` in
> `fdt-handoff`), with AD296 refresh-rate rules in `0022`. `oplusboot.prjname`
> coverage is still limited to `24831`/`24863`, so new regional values would
> still need adding; hardware profiles remain build-time inputs (different
> vaults/templates), not kernel feature switches. Verify display/boot on each
> hardware combination after flashing.

**Kernel build deduplication**: with `--build-kernel`, profiles that resolve to
the same device, build directory and debug config (for the debug variant) share
one kernel build per invocation; packaging (modules install, tail, boot image,
manifest, verification) still runs separately for every profile/variant using
that profile's tail and firmware.

**Output layouts**:

| Profiles selected | Per-variant dir | Top-level boot copy | Manifest fields |
| --- | --- | --- | --- |
| none (legacy) | `$OUTPUT_DIR/<variant>/` | `$OUTPUT_DIR/boot-<variant>.img` | `release`, `device`, `variant` |
| one profile `<p>` | `$OUTPUT_DIR/<variant>/` (same as legacy) | `$OUTPUT_DIR/boot-<variant>.img` | plus `hardware_profile`, `hw_description` |
| several profiles | `$OUTPUT_DIR/<p>/<variant>/` | `$OUTPUT_DIR/boot-<variant>-<p>.img` | plus `hardware_profile`, `hw_description` |

Top-level `SHA256SUMS` covers every top-level boot image written by the run.
If `OUTPUT_DIR` is not set by the caller, a run with profiles defaults it to
`$WORKDIR/releases/local-<DEVICE of first profile>`.

`VARIANT_SUFFIX` (or `--variant-suffix`) replaces `<variant>` with
`<variant><suffix>` in the output layouts above, for example `--variant debug
--variant-suffix -extroot` writes `boot-debug-extroot.img` and
`debug-extroot/` (per-variant image `debug-extroot/boot-debug-extroot.img`).

## 5. Build steps

1. Apply the PLK110 patches to the checkouts as listed in
   [`../patches/README.md`](../patches/README.md) (kernel series through
   `0039` plus `0003` in `phonewave` when needed; `0017b` is rejected and must
   not be applied; temporary display diagnostics `0037-*`/`0038-v5*` and the
   `0039` workaround are only for diagnostic/extroot builds).

2. Configure and build the kernel. This can be done manually:

   ```sh
   cd "$KERNEL_SRC"
   ARCH=arm64 LLVM=1 devices/config infiniti ../build-infiniti
   make ARCH=arm64 LLVM=1 O=../build-infiniti Image modules
   ```

   or by passing `BUILD_KERNEL=1` / `--build-kernel` to the helper. With
   `--build-kernel` the helper configures and builds both variants (`daily`
   in `BUILD_DIR`, `debug` in `DEBUG_BUILD_DIR` after merging
   `scripts/infiniti-debug.config`). The first full build takes roughly
   13 minutes per configuration; incremental builds are much faster.

3. Populate the private vault (section 3) and make sure
   `firmware/tail/SHA256SUMS` matches its files. Verify manually if you like:

   ```sh
   (cd "$VAULT_DIR/firmware/tail" && sha256sum -c --quiet SHA256SUMS)
   ```

4. Run the helper, for example:

   ```sh
   export WORKDIR="$PWD"
   export TOOLCHAIN_PATH="/opt/android-clang/bin:$HOME/.cargo/bin"
   export TOOLS_PATH="/opt/android-kernel-tools"
   export KERNEL_SRC="$WORKDIR/linux-perpetua"
   export BUILD_DIR="$WORKDIR/build-infiniti"
   export PHONEWAVE_DIR="$WORKDIR/phonewave"
   export VAULT_DIR="$WORKDIR/vault/infiniti"
   export STOCK_BOOT="$VAULT_DIR/stock/boot.img"
   export OUTPUT_DIR="$WORKDIR/releases/local-infiniti"

   ./Project/PLK110-denial/scripts/build-boot-local.sh
   ```

   By default it packages both `daily` and `debug`. For a quick single-variant
   run use `--variant daily` or `--variant debug`; `VARIANTS=...` has the same
   effect. Add `--hw-profile infiniti-universal` (or several names, see section
   4.1) to build through hardware profiles.

The helper performs these steps:

- validates every input path and required tool;
- checks the optional template hash and verifies `firmware/tail/SHA256SUMS`;
- copies `Image`, `.config`, `System.map` and `Module.symvers` into
  `artifacts/` and writes `manifest.json` with the kernel release (plus
  `hardware_profile` and `hw_description` when profiles are selected);
- installs modules with `INSTALL_MOD_STRIP=1` (unstripped modules make the
  tail exceed the boot partition);
- stages `phonewave/devices/infiniti/boot/tail`, the private firmware tail and
  `stock-firmware.sha256`, then packs `tail.erofs` with `image/boot-tail`;
- writes `boot-daily.img` and `boot-debug.img` with
  `devices/boot/android-gki boot` from the stock template, saving `avbtool`
  output, the unpacked header and unpacked payload under each variant's
  `evidence/`;
- verifies each result statically and writes per-variant and top-level
  `SHA256SUMS`.

## 6. Outputs and static verification

The output directory contains:

```text
boot-daily.img                # daily variant (top-level convenience copy)
boot-debug.img                # debug variant (top-level convenience copy)
SHA256SUMS                    # checksums of the boot-<variant>.img files
daily/
  artifacts/Image, kernel.config, System.map, Module.symvers
  modules-root/lib/modules/<release>/
  manifest.json               # has release, device, variant=daily
  tail.erofs
  boot-daily.img
  evidence/
    boot-verification.txt     # avbtool verify_image from android-gki
    boot-header.txt           # unpack_bootimg header dump
    boot-unpacked/            # payload unpacked by android-gki
    boot.img-verify.txt       # explicit avbtool verify_image run
    verify-header.txt         # explicit unpack_bootimg run
    verify-unpacked/          # explicit unpack of boot-daily.img
  SHA256SUMS
debug/                        # same layout, variant=debug, boot-debug.img
```

With several hardware profiles the same tree contains one subdirectory per
profile, and top-level copies are named `boot-<variant>-<profile>.img`:

```text
boot-daily-infiniti-universal.img
boot-daily-alt-hw.img
SHA256SUMS                    # checksums of all top-level boot-<variant>-<profile>.img files
infiniti-universal/
  daily/                      # same per-variant layout as above, manifest hardware_profile=infiniti-universal
  debug/
alt-hw/
  daily/
  debug/
```

With a single named profile the single-device layout above is used unchanged;
only `manifest.json` gains the `hardware_profile` / `hw_description` fields.
`HW_PROFILES` unset keeps the original manifest fields and checksums layout.

Static verification performed by the helper:

- `avbtool verify_image` succeeds for the new image;
- `unpack_bootimg` reads the header and the unpacked kernel is byte-identical
  to `artifacts/Image`;
- `boot.img` size equals the stock template partition size, so header and AVB
  footer match the partition;
- `tail.erofs` is present at the page-aligned offset after kernel and ramdisk
  in `boot.img`;
- `SHA256SUMS` records the image, tail, kernel and config hashes.

Reference sizes on the current PLK110 build: `boot.img` 96 MiB, stripped
modules about 19 MB, `tail.erofs` about 23–24 MiB. `android-gki` rejects a
tail that does not fit the template partition.

## 7. Safety rules

- This workflow only builds images and never flashes, writes or reboots the
  device.
- In the official flow only the active slot's `boot` and `init_boot` are
  written when installing. Keep the other A/B slot intact as the Android
  recovery path. The community dual-boot layout uses both slots and switches
  via `set_active` — see `DUALBOOT.md` (untested on PLK110).
- Before flashing, back up `boot`, `init_boot`, `vendor_boot`, `dtbo`, `vbmeta`,
  `vbmeta_system` and `vbmeta_vendor` for both slots and verify their SHA-256. Record partition, image, slot, reason
  and recovery method for every write.
- In the official flow never flash or write `abl`, `xbl`, `aop`, `tz`, `hyp`,
  `keymaster`, `modem`, `bluetooth`, `persist`, `modemst` or the partition
  table; the official installer does not create or resize partitions. Community
  dual-boot repartitioning (shrinking `userdata` and adding a `denial` GPT
  partition) is outside the official flow, is high risk, and is untested on
  PLK110 — see `DUALBOOT.md`. Flash a
  firmware-matching `flags=3` vbmeta only after backing up the stock vbmeta to
  disable verification (see `FLASHING.md` §2.5). Extract
  firmware from `modem`, `bluetooth` and `super` read-only.
- Use the unit's own stock `boot.img` as template. The generated AVB hash
  footer is unsigned (`Algorithm: NONE`), which an unlocked bootloader accepts.
- Stock firmware hash mismatches only warn at runtime, but generate a
  PLK110-specific `stock-firmware.sha256` from the phone's `modem` partition.
- Stock PLK110 has no `denial` partition; the official installer and `flash.sh`
  do not create or resize partitions and write the root filesystem to `denial`
  if a partition named exactly `denial` exists, otherwise to `userdata`
  (erasing Android data). The canonical explanation, install-screen command
  boundary and backup steps are in [`FLASHING.md`](FLASHING.md) §2.4/§3.2; the
  internal-GPT community layout is in `DUALBOOT.md` (untested on PLK110), and
  the external-SSD extroot preparation in
  [`../notes/external-usb-root.md`](../notes/external-usb-root.md) §6 (it does
  not modify the phone GPT). Back up user data and confirm before flashing.
- Prefer a RAM boot (`fastboot boot`) to validate the kernel before writing
  partitions, if the bootloader supports it.
- Stock `boot.img`, firmware, partition backups, serial numbers and tokens are
  private: keep them in the vault or local backups, never in this repository.
  Keep `STOCK_BOOT_SHA256` and checksums free of any device-identifying data.

## 8. Troubleshooting

- **`mkfs.erofs: unrecognized option '-b4096'`**: erofs-utils 1.4 limitation;
  drop `-b4096` (default block size is 4 KiB). `image/boot-tail` already does.
- **Tail too large / `avbtool add_hash_footer` partition size error**: confirm
  `INSTALL_MOD_STRIP=1` was used and that the vault firmware is not duplicated.
- **`required tool not found in PATH`**: export `TOOLCHAIN_PATH` for clang and
  cargo, `TOOLS_PATH` for `avbtool` and `unpack_bootimg`.
- **Built-in DT not used after boot**: make sure patch `0001` is applied so
  `fdt-handoff` accepts `oplusboot.prjname=24831`.
- **Firmware hash warnings at boot**: expected when using the upstream CPH2747
  `stock-firmware.sha256`; generate the PLK110 list instead.
