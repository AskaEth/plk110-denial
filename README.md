# OnePlus 15 (PLK110) Denial Mobile mainline port

[English](README.md) | [简体中文](README.zh-CN.md)

> **Before flashing, read [`docs/FLASHING.md`](docs/FLASHING.md) — OnePlus 15 (PLK110) Denial Mobile single-system flashing guide**
> (daily/debug images, official `init_boot` installer flow, Type-C serial console, log extraction on failed boot and recovery).
> Verified dual-slot coexistence (2026-12-29): slot A keeps Android (crDroid 13.2 / Android 17) and slot B boots Denial from an external USB SSD (extroot); canonical layout, switching and `vbmeta` steps are in [`docs/FLASHING.md`](docs/FLASHING.md) §1.2/§2.5.
> For the separate external USB SSD root prototype (extroot, already booted to Denial OOBE), see
> [`notes/external-usb-root.md`](notes/external-usb-root.md), [`notes/extroot-v6-bringup.md`](notes/extroot-v6-bringup.md) and [`rootfs/extroot-udev/README.md`](rootfs/extroot-udev/README.md).
> For the advanced community dual-boot layout (internal GPT, untested on PLK110), see [`docs/DUALBOOT.md`](docs/DUALBOOT.md).
>
> Test boot images and checksums are under [Releases](https://github.com/AskaEth/plk110-denial/releases)
> (latest published release: `v0.1.1`; release `v0.2.0` is pending). Non-extroot 0.2.0 daily/debug
> images are being built; the verified extroot debug pair is listed under Status below.

Working notes, patches and tooling for bringing **Denial Mobile** to the OnePlus 15
(PLK110, Qualcomm SM8850 / *kaanapali*, device codename *infiniti*), following the
official `init_boot` installer path:

- kernel: [`denialwm/linux-perpetua`](https://github.com/denialwm/linux-perpetua) (`perpetua/v7.4`, kernel `7.4.0`; patches were migrated to v7.4 on 2026-12-27, see [`notes/v74.md`](notes/v74.md) Part 1. The earlier `perpetua/v7.3` work is historical)
- device integration / services: [`denialwm/phonewave`](https://github.com/denialwm/phonewave)
- compositor / mobile shell: [`denialwm/denial`](https://github.com/denialwm/denial)
- install guide: <https://manual.denialwm.org/docs/install-on-a-phone/>

## Status

Status header and per-module details live in [`HARDWARE_ADAPTATION.md`](HARDWARE_ADAPTATION.md)
(`2026-12-29`); only real-device evidence counts as verified.

- **Extroot (external USB SSD root, debug prototype) — reached Denial OOBE.**
  On 2026-12-29 the v6-nodp kernel `boot-debug-extroot-v6-nodp.img`
  (SHA-256 `6a002fc3…`, kernel `7.4.0`, commit `24acf19e0`, patch `0039`
  disabling `mdss_dp0`) with `init_boot-extroot-earlylog.img`
  (SHA-256 `fb1f9af7…`) and a custom udev-probe rootfs booted from an external
  USB SSD and entered the Denial OOBE/desktop: `/dev/dri/card0`, `msmdrmfb`,
  touch/power key, Wi-Fi, LTE/5G/VoLTE data and most sensors work. See
  [`notes/extroot-v6-bringup.md`](notes/extroot-v6-bringup.md),
  [`notes/extroot-v6-build.md`](notes/extroot-v6-build.md) and
  [`notes/extroot-early-logging.md`](notes/extroot-early-logging.md).
- **Extroot open issues (2026-12-29):** Display colour mapping shows only
  purple/black/green (greyscale fine); the boot animation starts corrupted and
  stops on its last frame (a single power-key screen-off/on redraws and enters
  OOBE); 165 Hz is missing (the 165 timing is not exposed); audio is disabled
  because the `audio-codec` udev trigger resets the `wcd939x-usbss` USB-C
  switch and can disconnect the USB-C SSD root (probe skips `audio-codec`, and
  standard `systemd-udev-trigger` coldplug is still unusable); `0039` keeps
  `mdss_dp0` disabled as a temporary workaround so DisplayPort/DP audio are
  unavailable. Details and next steps: [`notes/extroot-v6-bringup.md`](notes/extroot-v6-bringup.md) §4.
- **Dual-slot coexistence (2026-12-29, verified).** Both slots boot on PLK110:
  slot A keeps Android (crDroid 13.2 / Android 17) and slot B holds the Denial
  extroot boot chain (`boot_b` v6-nodp, `init_boot_b`
  `init_boot-extroot-earlylog.img`, matching `dtbo_b`/`vendor_boot_b`,
  `vbmeta_b` `flags=3`) with its root on the external USB SSD
  (`PARTNAME=denial`). Switching via `fastboot --set-active a`/`b` or TWRP
  `recovery_a` is validated on device; the custom `recovery_b` slot-switcher is
  not working yet (M100 LZ4 fix in progress). Android `userdata` stays on
  internal storage and is untouched by the extroot path. This layout is
  distinct from the official single-system flow and from the community
  internal-GPT dual-boot layout ([`docs/DUALBOOT.md`](docs/DUALBOOT.md), still
  untested on PLK110); writing the non-active slot outside this validated
  extroot layout remains risky and unverified. Canonical details:
  [`docs/FLASHING.md`](docs/FLASHING.md) §1.2/§2.5.
- **Official single-system flow (internal `userdata`/`denial`).** Installing a
  full Denial root filesystem through the official `init_boot` installer and
  writing it to internal `userdata` (or a `denial` partition) is still
  unverified end-to-end; the extroot path above does not change the phone GPT
  and needs host-side SSD preparation plus an Android vold eject before boot.
  The daily/debug 0.2.0 images for the non-extroot flow are being built and
  release `0.2.0` is pending.
- **Kernel baseline.** Linux Perpetua `7.4.0` (clang 19.0.1 / Android clang
  r536225, Rust 1.99.1). The historical 2026-12-25 local `plk110` branch (HEAD
  `55c180ba5`, kernel `7.3.10+`) added audio (`0018`), runtime panel detection
  for AA601/AD296/AC180 (`0020`), AD296 refresh-rate rules (`0022`) and the
  WCN7860 PMU PDC fix (`0017a`); the Bluetooth UART migration (`0017b`) is
  rejected by Android runtime evidence. `devices/check` passed at `082c5e5fb`.
  Patch status through `0039`: [`patches/README.md`](patches/README.md).
- **Kernel / boot images.** Upstream `linux-perpetua` already contains
  `devices/infiniti` and `arch/arm64/boot/dts/qcom/kaanapali-oneplus-infiniti.dts`
  (21 devices in the denialwm Perpetua set). Boot images are built from the
  PLK110 stock `boot` template with AVB/unpack static verification. Verified
  on-device: the 2026-12-29 extroot pair above. Historical: the 2026-12-25
  `boot-daily.img` (`1562eb59…`) / `boot-debug.img` (`25844528…`, kernel
  `7.3.10`) were built and statically verified but never flashed; normal v7.4
  daily/debug images (`1d93e85d…` / `c535ecca…`) were built and statically
  verified on 2026-12-27 (see [`notes/v74.md`](notes/v74.md) Part 2) and still
  await real-device verification. The full artifact table is kept in
  [`HARDWARE_ADAPTATION.md`](HARDWARE_ADAPTATION.md) §1 and the extroot build
  notes; this README only summarizes.

## PLK110 findings

- All OnePlus 15 regional variants share the same hardware; only model/codename
  and firmware baselines differ.
- The PLK110 bootloader passes `oplusboot.prjname=24831`, while upstream only
  accepts `24863` in the DT `fdt-handoff` node. Without adding `24831`, the
  built-in device tree is not selected. See the patch in `patches/`.
- The OnePlus 15 ships with an AA601, AD296 or AC180 panel. The bootloader
  passes the panel name in the `msm_drm.dsi_display0=` command-line word, and
  patch `0020` carries that name into `oneplus,panel-name` to select the panel
  at runtime; the DT model is `OnePlus 15 (infiniti)`. AD296 support comes from
  patches `0002`/`0004`/`0006` plus the native 4:2:2 DSC fixes `0013`–`0015`;
  AD296 was verified on real hardware (debug `7.3.10 #10` build, default refresh
  rate) and again on 2026-12-29 with the v6-nodp extroot boot (`panel model: AD296`,
  DRM/`msmdrmfb` bound; colour mapping still open).
  AA601 and the new AC180 path (1264x2780@120 Hz, RGB DSC, no AOD/low-power)
  are not yet verified on real hardware.
- Bluetooth runs on UART18 (SE18, `1994000`): an Android runtime check
  confirmed the Bluetooth HAL opens `/dev/ttyHS0` → `1994000.qcom,qup_uart`.
  Patch `0017b` (moving Bluetooth to SE20/`uart20`) is not applied; patch
  `0017a` adds the WCN7860 PMU PDC rail configuration included in the current
  kernel branch.
- AD296 refresh-rate switching follows the vendor Android rules in patch
  `0022`: any switch involving 165 Hz uses the target
  `timing-switch-compensation-command`, other switches use the target
  `timing-switch-command`; the `timing_switch_compensation` sysfs control is
  kept as an override. Real-device switching is not verified yet: the
  2026-12-29 v6 extroot boot reads 60–144 Hz in the Denial display settings and
  exposes no 165 Hz mode (open issue, see `notes/extroot-v6-bringup.md` §4.3);
  see also [`notes/display.md`](notes/display.md).
- PLK110 `modem` partition firmware differs from the upstream baseline; the
  stock-firmware hash mismatch is a warning only, but a PLK110-specific
  `stock-firmware.sha256` should be used. The Wi-Fi/BT tail currently uses the
  generic slot-B `board.bin` (`bdwlan.elf`) and `brhbtnv20.bin`; board-ID
  specific files may be needed after real-device checks.
- Mainline covers USB PD fixed 9 V/2 A, NU1669 Qi BPP/EPP and reverse wireless,
  bypass/charge limits, connector over-temperature limiting and OTG boost;
  PD/QC 12 V, PPS, UFCS, SuperVOOC 120 W, AirVOOC 50 W and battery-temperature
  derating need firmware handshake and real-device work. Patch `0021` adds the
  read-only `phone-charge` diagnostic tool; see `notes/fastcharge.md`.
- Audio patch `0018` adds WCD939x HPH/headset/MBHC/USBSS paths and AMIC/DMIC
  (VA Capture) links. Topology/UCM drafts are not packaged yet and the voice
  profile needs stock ACDB data; on the external-SSD extroot path the
  `audio-codec` udev trigger is skipped because WCD9395 codec probe re-probes
  `wcd939x-usbss`, resets the USB-C switch and can drop the SSD root. See
  `notes/audio.md` and `notes/extroot-v6-bringup.md` §4.4.
- Stock OnePlus 15 has no `denial` partition, so the official single-system
  installer writes the root filesystem to `userdata` (erasing Android data)
  unless a partition named exactly `denial` exists; `flash.sh` checks
  `partition-size:denial` to pick the target. Neither creates or resizes
  partitions. The canonical explanation, safety boundary and backup steps are
  in [`docs/FLASHING.md`](docs/FLASHING.md) §3.2/§2.4. Verified dual-slot
  coexistence (2026-12-29: slot A Android crDroid 13.2, slot B Denial extroot
  on an external USB SSD, switching via `fastboot --set-active`/TWRP
  `recovery_a`; custom `recovery_b` not working yet) keeps the phone GPT
  unchanged and leaves Android `userdata` on internal storage; see
  [`docs/FLASHING.md`](docs/FLASHING.md) §1.2/§2.5. A separate community
  internal-GPT dual-boot layout is in [`docs/DUALBOOT.md`](docs/DUALBOOT.md)
  (**untested on PLK110**). The external USB SSD extroot prototype prepares the
  SSD on a host; it is a separate debug path, not the official installer flow
  (see [`notes/external-usb-root.md`](notes/external-usb-root.md) §6
  and [`rootfs/extroot-udev/README.md`](rootfs/extroot-udev/README.md)).

## Safety

- Canonical install/safety/backup steps are in [`docs/FLASHING.md`](docs/FLASHING.md)
  (§2.4 data/safety boundary, §2.5 `flags=3` vbmeta, §3.2 root-filesystem target):
  the official installer writes the active slot's `boot`/`init_boot` and writes
  the root filesystem to `denial` if it exists, otherwise to `userdata`
  (erasing Android data); it never creates or resizes partitions or writes the
  partition table or the other slot.
- Back up the boot chain (`boot`, `init_boot`, `vendor_boot`, `dtbo`, `vbmeta`,
  `vbmeta_system`, `vbmeta_vendor`) and user data before flashing; the other
  A/B slot keeps its Android boot chain, but in the official flow `userdata`
  may be erased and TrustZone changes may make its encrypted data unreadable.
  In the verified extroot dual-slot layout Android `userdata` stays on internal
  storage untouched ([`docs/FLASHING.md`](docs/FLASHING.md) §1.2).
- Never flash bootloader, GPT, `modem`, `bluetooth`, `persist` or other firmware
  partitions; `persist` is read-only (backup only). Community internal-GPT
  dual-boot repartitioning is high-risk and **untested on PLK110**
  ([`docs/DUALBOOT.md`](docs/DUALBOOT.md)); the verified external-SSD extroot
  dual-slot layout only configures slot B's matching
  `boot`/`init_boot`/`dtbo`/`vendor_boot`/`vbmeta` and prepares the SSD on a
  host, and writing the non-active slot outside this validated layout remains
  unverified.
- Stock `boot.img`, firmware, partition backups, device-specific serial data and
  tokens are private and must stay outside this repository.

## Files

The complete notes index (with dates and status) is [`notes/README.md`](notes/README.md);
status values and per-module evidence live in
[`HARDWARE_ADAPTATION.md`](HARDWARE_ADAPTATION.md).

- [`docs/FLASHING.md`](docs/FLASHING.md) — canonical single-system flashing guide (official `init_boot` installer, safety/data boundary, vbmeta, Type-C console, log extraction, recovery, first-boot checklist in Appendix A).
- [`docs/BUILDING.md`](docs/BUILDING.md) — canonical build prerequisites, 7.4 baseline, extroot build/artifact reference, hardware profiles.
- [`docs/DUALBOOT.md`](docs/DUALBOOT.md) — internal-GPT community dual-boot layout (untested on PLK110); distinct from the external-SSD extroot path and the verified dual-slot coexistence described in [`docs/FLASHING.md`](docs/FLASHING.md) §1.2/§2.5.
- [`docs/PITFALLS.md`](docs/PITFALLS.md) — dated real-device pitfalls (AD296 white static, DSC 4:2:2, v6 `mdss_dp0`/`audio-codec`, colour/boot-animation/165 Hz) plus rescue-shell DSC debug commands.
- [`HARDWARE_ADAPTATION.md`](HARDWARE_ADAPTATION.md) — status header, §1 current artifacts, per-module checklist (§2), capability gaps (§5) and progress log (§6).
- [`rootfs/extroot-udev/README.md`](rootfs/extroot-udev/README.md) — userspace changes for the external USB SSD extroot rootfs (verified with v6-nodp + earlylog images; not for the internal official rootfs).
- `patches/` — PLK110 patches for `linux-perpetua` and `phonewave` (index and status in [`patches/README.md`](patches/README.md), through `0039`; `0017b` is rejected and lives in `patches/rejected/`).
- [`vbmeta/`](vbmeta/README.md) — verification-disabled vbmeta images with checksums and usage notes.
- `scripts/bringup-check.sh` — read-only post-flash diagnostic script.
- `scripts/build-boot-local.sh` — sanitized local build helper (emits daily + debug boot images; supports `--extra-config`, `--variant-suffix`, hardware profiles).
- `scripts/infiniti-debug.config` / `scripts/infiniti-external-root.config` — debug variant and extroot kernel config fragments.
- `scripts/initramfs-init-extroot`, `scripts/build-init-boot-extroot.sh` — extroot initramfs and init_boot repack (with static `/early-kmsg-reader`).
- Archived background: [`OUTLINE.md`](docs/archive/OUTLINE.md), [`DT_DIFF_CHECKLIST.md`](docs/archive/DT_DIFF_CHECKLIST.md), [`STATIC_CHECKS.md`](docs/archive/STATIC_CHECKS.md).

Key notes (see [`notes/README.md`](notes/README.md) for all):

- [`notes/extroot-v6-bringup.md`](notes/extroot-v6-bringup.md) — 2026-12-29 v6-nodp extroot bringup and Denial OOBE; open issues (§4).
- [`notes/extroot-v6-build.md`](notes/extroot-v6-build.md) / [`notes/extroot-early-logging.md`](notes/extroot-early-logging.md) / [`notes/external-usb-root.md`](notes/external-usb-root.md) — extroot build, artifact hashes, SSD preparation and early-kmsg logging.
- [`notes/v74.md`](notes/v74.md) — v7.4 migration, normal daily/debug build and display regression notes.
- [`notes/display.md`](notes/display.md) — AD296 display features, refresh rates, `0022` rules.
- [`notes/boot-animation-transition.md`](notes/boot-animation-transition.md), [`notes/display-community-survey-2.md`](notes/display-community-survey-2.md), [`notes/display-color-hdr-offline.md`](notes/display-color-hdr-offline.md), [`notes/display-upstream-survey.md`](notes/display-upstream-survey.md) — boot animation / display colour and survey notes.
- [`notes/audio.md`](notes/audio.md), [`notes/hardware.md`](notes/hardware.md), [`notes/wireless.md`](notes/wireless.md), [`notes/baseband.md`](notes/baseband.md), [`notes/panel-universal.md`](notes/panel-universal.md), [`notes/fastcharge.md`](notes/fastcharge.md), [`notes/usb-gadget.md`](notes/usb-gadget.md) — per-subsystem audits and gaps.
- [`notes/slot-switcher.md`](notes/slot-switcher.md), [`notes/slot-switcher-incident-analysis.md`](notes/slot-switcher-incident-analysis.md), [`notes/phonewave-offline-check.md`](notes/phonewave-offline-check.md), [`notes/upstream-pr-plan.md`](notes/upstream-pr-plan.md), [`notes/patch-hygiene.md`](notes/patch-hygiene.md) — tooling/offline validation, migration history and upstream plan.
- Offline prep notes (`audio-voice-offline-prep.md`, `baseband-offline-prep.md`, `charging-camera-offline-prep.md`, `fingerprint-offline-prep.md`, `wireless-gnss-offline-prep.md`, `fingerprint-offline.md`) are listed in [`notes/README.md`](notes/README.md).

## References

- `infiniti-mainline/linux`, `infiniti-mainline/u-boot`, `infiniti-mainline/firmware-oneplus-infiniti`
- `mzakamin-hub/iceland-mainline` and `iceland-linux` (same SM8850 platform)
- `map220v/sm8850-mainline`
- `LineageOS/android_kernel_oneplus_sm8850-devicetrees`

## Feedback

Bugs found during testing can be reported through [GitHub Issues](https://github.com/AskaEth/plk110-denial/issues). Please include the device model, firmware/OS version, steps to reproduce and sanitized logs (remove serial numbers, MAC addresses, IMEI and similar identifiers). I will look into them as soon as time allows.
