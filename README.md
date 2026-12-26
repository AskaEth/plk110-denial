# OnePlus 15 (PLK110) Denial Mobile mainline port

[English](README.md) | [简体中文](README.zh-CN.md)

> **Before flashing, read [`docs/FLASHING.md`](docs/FLASHING.md) — OnePlus 15 (PLK110) Denial Mobile single-system flashing guide**
> (daily/debug images, official `init_boot` installer flow, Type-C serial console, log extraction on failed boot and recovery).
> For the advanced community dual-boot layout, see [`docs/DUALBOOT.md`](docs/DUALBOOT.md) (untested on PLK110).
>
> Test boot images and checksums are under [Releases](https://github.com/AskaEth/plk110-denial/releases) (current release: `v0.1.1`).

Working notes, patches and tooling for bringing **Denial Mobile** to the OnePlus 15
(PLK110, Qualcomm SM8850 / *kaanapali*, device codename *infiniti*), following the
official `init_boot` installer path:

- kernel: [`denialwm/linux-perpetua`](https://github.com/denialwm/linux-perpetua) (`perpetua/v7.3`)
- device integration / services: [`denialwm/phonewave`](https://github.com/denialwm/phonewave)
- compositor / mobile shell: [`denialwm/denial`](https://github.com/denialwm/denial)
- install guide: <https://manual.denialwm.org/docs/install-on-a-phone/>

## Status

Adaptation work is ongoing. A debug boot image has booted on real hardware
through the official `init_boot` rescue path: the PLK110 AD296 panel lights up
and displays correctly (DSC 1.2 native 4:2:2, default refresh rate). The
2026-12-25 local kernel branch (HEAD `55c180ba5`) adds audio paths (patch
`0018`), runtime panel detection for AA601/AD296/AC180 with DT model
`OnePlus 15 (infiniti)` (`0020`), AD296 refresh-rate switching rules (`0022`),
and the WCN7860 PMU PDC fix (`0017a`); the Bluetooth UART migration (`0017b`)
is rejected by Android runtime evidence. `devices/check` passes for the current
series after the `082c5e5fb` fix. New `boot-daily.img` (SHA-256 `1562eb59…`)
and `boot-debug.img` (`25844528…`) images were built and statically verified
on 2026-12-25 and await real-device verification. Installing a full Denial
root filesystem to `userdata` has not been tested yet. Only real-device
evidence is treated as verified; see [`HARDWARE_ADAPTATION.md`](HARDWARE_ADAPTATION.md)
for the status header, full per-module checklist, progress log and capability
gaps.

- Upstream `linux-perpetua` already contains `devices/infiniti` and
  `arch/arm64/boot/dts/qcom/kaanapali-oneplus-infiniti.dts`; the device is
  listed in the denialwm Perpetua device set (21 devices).
- Kernel built: `7.3.10+` (clang 19.0.1, Rust 1.99.1).
- Boot images: built from the PLK110 stock `boot` template with AVB/unpack
  static verification; the 2026-12-25 daily/debug images (built with `0022`)
  are not yet flashed.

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
  rate).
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
  kept as an override. Real-device switching is not verified yet; see
  [`notes/display.md`](notes/display.md).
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
  profile needs stock ACDB data; see `notes/audio.md`.
- Stock OnePlus 15 has no `denial` partition, so the official installer writes
  the root filesystem to `userdata`, erasing Android user data. The official
  installer and `flash.sh` do not create or resize partitions; early init tries
  `denial` then `userdata`, and `flash.sh` checks `partition-size:denial` and
  auto-selects `denial` when present (leaving Android `userdata`) or `userdata`
  otherwise. Upstream `devices/infiniti/README` assumes a `denial` partition
  beside Android `userdata`. A community dual-boot layout (shrink `userdata` +
  create a GPT partition named exactly `denial`, Android on one slot and Denial
  on the other) is documented separately in [`docs/DUALBOOT.md`](docs/DUALBOOT.md)
  and is **untested on PLK110**.

## Safety

- Flashing Denial through the official installer replaces the active slot's
  `boot` and `init_boot` and writes the root filesystem to `denial` if a
  partition named exactly `denial` exists, otherwise to `userdata` (erasing
  Android data). The official installer/`flash.sh` does not create or resize
  partitions; the install screen never writes the partition table or the other
  slot.
- Back up boot-chain partitions (`boot`, `init_boot`, `vendor_boot`, `dtbo`,
  `vbmeta`, `vbmeta_system`, `vbmeta_vendor`) and user data before flashing. The other A/B slot keeps its Android boot chain, but `userdata` may be erased and TrustZone changes may make its encrypted data unreadable.
- In the official flow, never flash bootloader, GPT, `modem`, `bluetooth`,
  `persist` or other firmware partitions; the official installer does not
  create or adjust the partition table. Community dual-boot repartitioning
  (shrinking `userdata` and adding a `denial` partition) is outside the official
  flow, involves high-risk GPT/FBE changes, and is **untested on PLK110** — see
  [`docs/DUALBOOT.md`](docs/DUALBOOT.md). Before flashing, disable vbmeta
  verification with a firmware-matching `flags=3` vbmeta after backing up the
  stock images (see `docs/FLASHING.md` §2.5).
- Stock `boot.img`, firmware, partition backups, device-specific serial data and
  tokens are private and must stay outside this repository.

## Files

- [`OUTLINE.md`](docs/archive/OUTLINE.md) — full adaptation outline, status and build notes.
- [`HARDWARE_ADAPTATION.md`](HARDWARE_ADAPTATION.md) — compact status header, 100% hardware/module adaptation workflow, progress log and capability gaps (§5).
- [`DT_DIFF_CHECKLIST.md`](docs/archive/DT_DIFF_CHECKLIST.md) — stock PLK110 DT/DTBO vs upstream device tree and firmware difference audit.
- [`STATIC_CHECKS.md`](docs/archive/STATIC_CHECKS.md) — static validation results (dt-schema, checkpatch, build).
- [`docs/FLASHING.md`](docs/FLASHING.md) — single-system flashing tutorial for daily and debug boot images (Type-C serial console, log extraction, recovery) and Appendix A first-boot verification checklist.
- [`docs/DUALBOOT.md`](docs/DUALBOOT.md) — advanced community dual-boot layout (shrink `userdata`, add `denial` partition, A/B slot switching; community/untested on PLK110).
- [`docs/PITFALLS.md`](docs/PITFALLS.md) — real-device bring-up pitfalls (AD296 white static, DSC 4:2:2, etc.) plus Appendix rescue-shell DSC debug commands.
- [`docs/BUILDING.md`](docs/BUILDING.md) — build prerequisites and boot-image workflow.
- `scripts/bringup-check.sh` — read-only post-flash diagnostic script.
- `scripts/build-boot-local.sh` — sanitized local build helper (emits daily + debug boot images).
- `scripts/infiniti-debug.config` — debug-variant kernel config fragment (pstore/ftrace + Type-C ACM serial console).
- [`notes/display.md`](notes/display.md) — AD296 display features, loading-effect/UIR/ADFR, refresh-rate capture and `0022` rules, decoded commands.
- [`notes/audio.md`](notes/audio.md) — audio paths, topology/UCM/voice gaps and USB-C DisplayPort audio.
- [`notes/hardware.md`](notes/hardware.md) — touch/keys/haptics/IR/fingerprint audit, cameras/sensors/charging/USB-C audit, display/camera factory colour calibration data and Android read-only baseline.
- [`notes/wireless.md`](notes/wireless.md) — Wi-Fi/BT/NFC audit, PMU PDC fix, firmware risks and Bluetooth UART18 verification.
- [`notes/baseband.md`](notes/baseband.md) — baseband/call adaptation notes, offline fixes and blockers.
- [`notes/panel-universal.md`](notes/panel-universal.md) — runtime panel detection and AC180 support.
- [`notes/fastcharge.md`](notes/fastcharge.md) — wired/wireless fast-charging audit and test plan.
- [`notes/usb-gadget.md`](notes/usb-gadget.md) — USB gadget presets (default off) and verification steps.
- [`notes/offline-validation.md`](notes/offline-validation.md) — offline validation record for the kernel branch and local boot images.
- [`notes/phonewave-offline-check.md`](notes/phonewave-offline-check.md) — phonewave/rootfs offline check and stock data availability.
- [`notes/upstream-pr-plan.md`](notes/upstream-pr-plan.md) — upstream PR readiness and patch grouping plan.
- [`notes/patch-hygiene.md`](notes/patch-hygiene.md) — checkpatch/applicability cleanup record.
- `patches/` — PLK110 patches for `linux-perpetua` and `phonewave` (including audio `0018`, camera profiles `0019`, panel universal `0020`, `phone-charge` `0021`, refresh-rate rules `0022`, display colour `0024` and USB gadget presets `0025`; `0017b` is rejected by Bluetooth UART evidence and must not be applied).
- [`vbmeta/`](vbmeta/README.md) — verification-disabled vbmeta images (A16/A17 sources and a fresh-key self-made image) with checksums and usage notes.

## References

- `infiniti-mainline/linux`, `infiniti-mainline/u-boot`, `infiniti-mainline/firmware-oneplus-infiniti`
- `mzakamin-hub/iceland-mainline` and `iceland-linux` (same SM8850 platform)
- `map220v/sm8850-mainline`
- `LineageOS/android_kernel_oneplus_sm8850-devicetrees`

## Feedback

Bugs found during testing can be reported through [GitHub Issues](https://github.com/AskaEth/plk110-denial/issues). Please include the device model, firmware/OS version, steps to reproduce and sanitized logs (remove serial numbers, MAC addresses, IMEI and similar identifiers). I will look into them as soon as time allows.
