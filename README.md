# OnePlus 15 (PLK110) Denial Mobile mainline port

[English](README.md) | [简体中文](README.zh-CN.md)

> **Before flashing, read [`docs/FLASHING.md`](docs/FLASHING.md) — OnePlus 15 (PLK110) Denial Mobile flashing guide**
> (daily/debug images, official `init_boot` installer flow, Type-C serial console, log extraction on failed boot and recovery).
>
> Test boot images and checksums are under [Releases](https://github.com/AskaEth/plk110-denial/releases) (current testing tag: `v0.1.0-testing.3`).

Working notes, patches and tooling for bringing **Denial Mobile** to the OnePlus 15
(PLK110, Qualcomm SM8850 / *kaanapali*, device codename *infiniti*), following the
official `init_boot` installer path:

- kernel: [`denialwm/linux-perpetua`](https://github.com/denialwm/linux-perpetua) (`perpetua/v7.3`)
- device integration / services: [`denialwm/phonewave`](https://github.com/denialwm/phonewave)
- compositor / mobile shell: [`denialwm/denial`](https://github.com/denialwm/denial)
- install guide: <https://manual.denialwm.org/docs/install-on-a-phone/>

## Status

Preliminary adaptation work is complete. Debug boot images have been booted on
real hardware through the official `init_boot` rescue path: the PLK110 AD296
panel now lights up and displays correctly (DSC 1.2 native 4:2:2).
Installing a full Denial root filesystem to `userdata` has not been tested
yet. See [`HARDWARE_ADAPTATION.md`](HARDWARE_ADAPTATION.md) for the full
per-module checklist and progress.

- Upstream `linux-perpetua` already contains `devices/infiniti` and
  `arch/arm64/boot/dts/qcom/kaanapali-oneplus-infiniti.dts`.
- Kernel built: `7.3.10+` (clang 19.0.1, Rust 1.99.1).
- Local `boot.img`: 96 MiB, AVB hash footer verified, built from the PLK110 stock
  `boot` template with a 22 MiB module/firmware tail.

## PLK110 findings

- All OnePlus 15 regional variants share the same hardware; only model/codename
  and firmware baselines differ.
- The PLK110 bootloader passes `oplusboot.prjname=24831`, while upstream only
  accepts `24863` in the DT `fdt-handoff` node. Without adding `24831`, the
  built-in device tree is not selected. See the patch in `patches/`.
- The PLK110 stock panel string is `AD296_P_3_A0020` (BOE, PanelID
  `0x00670400`). Upstream only matches `oneplus,infiniti-aa601`
  (`AA601 P-7-A0020`) and does not check a panel ID. AD296 support is added by
  patches `0002`/`0004`/`0006` plus the native 4:2:2 DSC fixes `0013`–`0015`;
  display was verified on real hardware (rescue shell, default refresh rate).
- PLK110 `modem` partition firmware differs from the upstream
  CPH2747 baseline; the stock-firmware hash mismatch is a warning only, but a
  PLK110-specific `stock-firmware.sha256` should be used.
- Stock OnePlus 15 has no `denial` partition, so the official installer writes
  the root filesystem to `userdata`, erasing Android user data.

## Safety

- Flashing Denial through the official installer replaces the active slot's
  `boot` and `init_boot` and writes the root filesystem to `userdata` or `denial`.
- Back up boot-chain partitions (`boot`, `init_boot`, `vendor_boot`, `dtbo`) and
  user data before flashing. The other A/B slot keeps its Android boot chain, but `userdata` may be erased and TrustZone changes may make its encrypted data unreadable.
- Never flash bootloader, GPT, `vbmeta`, `modem`, `bluetooth`, `persist` or other
  firmware partitions.
- Stock `boot.img`, firmware, partition backups, device-specific serial data and
  tokens are private and must stay outside this repository.

## Files

- [`OUTLINE.md`](OUTLINE.md) — full adaptation outline, status and build notes.
- [`CAPABILITY_GAPS.md`](CAPABILITY_GAPS.md) — known capability gaps, design limits and unverified items.
- [`HARDWARE_ADAPTATION.md`](HARDWARE_ADAPTATION.md) — 100% hardware/module adaptation workflow, status and checklist.
- [`DT_DIFF_CHECKLIST.md`](DT_DIFF_CHECKLIST.md) — stock PLK110 DT/DTBO vs upstream device tree and firmware difference audit.
- [`STATIC_CHECKS.md`](STATIC_CHECKS.md) — static validation results (dt-schema, checkpatch, build).
- [`docs/PITFALLS.md`](docs/PITFALLS.md) — pitfalls log from real-device bring-up (AD296 white static, DSC 4:2:2, etc.).
- [`docs/RESCUE_DSC_DEBUG.md`](docs/RESCUE_DSC_DEBUG.md) — rescue-shell DSC runtime debugging knobs and commands.
- [`docs/FIRST_BOOT_CHECKLIST.md`](docs/FIRST_BOOT_CHECKLIST.md) — first-boot verification checklist.
- [`docs/FLASHING.md`](docs/FLASHING.md) — flashing tutorial for daily and debug boot images (including Type-C serial console).
- [`docs/BUILDING.md`](docs/BUILDING.md) — build prerequisites and boot-image workflow.
- `scripts/bringup-check.sh` — read-only post-flash diagnostic script.
- `scripts/build-boot-local.sh` — sanitized local build helper (emits daily + debug boot images).
- `scripts/infiniti-debug.config` — debug-variant kernel config fragment (pstore/ftrace + Type-C ACM serial console).
- `notes/dp-audio.md` — USB-C DisplayPort audio adaptation notes and verification steps.
- [`notes/baseband.md`](notes/baseband.md) — baseband/call adaptation notes, offline fixes and blockers.
- `notes/ad296-display-features.md` — AD296 display feature porting notes.
- `notes/ad296-remaining-display.md` — AD296 loading-effect/UIR, ADFR, timing-switch compensation notes.
- `notes/patch-hygiene.md` — checkpatch/applicability cleanup record.
- `patches/` — patches against `linux-perpetua` for PLK110.

## References

- `infiniti-mainline/linux`, `infiniti-mainline/u-boot`, `infiniti-mainline/firmware-oneplus-infiniti`
- `mzakamin-hub/iceland-mainline` and `iceland-linux` (same SM8850 platform)
- `map220v/sm8850-mainline`
- `LineageOS/android_kernel_oneplus_sm8850-devicetrees`

## Feedback

Bugs found during testing can be reported through [GitHub Issues](https://github.com/AskaEth/plk110-denial/issues). Please include the device model, firmware/OS version, steps to reproduce and sanitized logs (remove serial numbers, MAC addresses, IMEI and similar identifiers). I will look into them as soon as time allows.
